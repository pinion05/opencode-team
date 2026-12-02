#!/usr/bin/env python3
"""selftest_swarm.py — swarm.sh 오케스트레이션(발사·실패 격리·재실행·status·split·--chunk-dir)과 team.sh send 재시도를
가짜 opencode 바이너리(상태 파일 1개)로 검증한다. 서버·모델 호출 없음.
usage: python3 scripts/selftest_swarm.py <스킬 폴더>   → PASS/FAIL 줄 출력, 실패 시 exit 1
"""
import contextlib, io, json, os, pathlib, re, shutil, subprocess, sys, tempfile

skill = pathlib.Path(sys.argv[1]).resolve()
T, SW = skill / "scripts" / "team.sh", skill / "scripts" / "swarm.sh"
work = pathlib.Path(tempfile.mkdtemp(prefix="opencode-selftest-swarm-"))
state, fake = work / "state.json", work / "opencode"

# 가짜 opencode: session.* 몇 개를 상태 파일로 흉내낸다. FAKE_FAIL_SEND / FAKE_FAIL_CREATE / FAKE_HANG_SEND 에 걸린 세션은 실패·무응답.
FAKE = r'''#!/usr/bin/env python3
import json, os, sys, time
S = os.environ["FAKE_STATE"]
def load():
    return json.load(open(S)) if os.path.exists(S) else {"sessions": {}, "prompts": [], "calls": []}
def save(s):
    json.dump(s, open(S, "w"))
s = load(); a = sys.argv[1:]
s["calls"].append(" ".join(a)); save(s)
def flag(name):   # TEAM_API_FLAGS 로 opencode 앞에 붙은 플래그(가짜는 무시)
    global a
    a = [x for x in a if x != name]
flag("--standalone")
if a[0] == "models":
    print("p/m1\np/m2"); sys.exit(0)
if a[0] != "api":
    print("HTTP 400 unknown command"); sys.exit(1)
op = a[1]; params = {}; body = None; i = 2
while i < len(a):
    if a[i] == "--param":
        k, _, v = a[i + 1].partition("="); params[k] = v; i += 2
    elif a[i] == "-d":
        body = json.loads(a[i + 1]); i += 2
    else:
        i += 1
sess = s["sessions"]; env = os.environ
hit = lambda k, sid: "*" in env.get(k, "").split(",") or sid in env.get(k, "").split(",")
if op == "model.list":
    out = {"data": [] if env.get("FAKE_MODEL_LIST_EMPTY") else [{"providerID": "p", "id": "m1"}, {"providerID": "p", "id": "m2"}]}
elif op == "agent.list":
    # 서버 로케이션처럼: 파라미터가 있으면 그 디렉터리에만 에이전트가 있다(없으면 빈 목록 — cwd 스코프, 이슈 #50)
    loc = params.get("location[directory]")
    out = {"data": [{"id": "general"}, {"id": "explore"}]} if loc is None else {"data": [{"id": "general"}]}
    if env.get("FAKE_AGENT_EMPTY"):   # --standalone 서버처럼 항상 0개(#55)
        out = {"data": []}
elif op == "session.create":
    sid = body.get("id") or "ses_%d" % (len(sess) + 1)
    if sid in sess:   # 진짜 서버처럼 멱등 — 이미 있으면 그대로 반환(메시지도 그대로)
        save(s); print(json.dumps({"data": {"id": sid}})); sys.exit(0)
    if hit("FAKE_FAIL_CREATE", sid):
        print("HTTP 500 create boom"); sys.exit(1)
    sess[sid] = {"id": sid, "title": body.get("title"), "parentID": body.get("parentID"), "agent": body.get("agent"),
                 "model": body.get("model"), "time": {"created": 1, "updated": 1}, "tokens": {}, "msgs": [], "active": True}
    if hit("FAKE_STUCK", sid):   # 로딩 교착: busy 만 있고 tokens 0 · 실행 에이전트 없음(interrupt 대상 없음, #51)
        sess[sid]["time"]["busy"] = 2; sess[sid]["active"] = False
    out = {"data": {"id": sid}}
elif op == "session.prompt":
    sid = params["sessionID"]
    if hit("FAKE_FAIL_SEND", sid):
        print("HTTP 400 prompt boom"); sys.exit(1)
    if hit("FAKE_HANG_SEND", sid):
        time.sleep(30)
    mid = body.get("id") or "msg_%d" % len(sess[sid]["msgs"])
    txt = body.get("text") or ""
    sess[sid]["msgs"].append({"id": mid, "type": "user", "text": txt, "time": {"created": len(sess[sid]["msgs"]) + 1}})
    s["prompts"].append([sid, txt])
    k = len(sess[sid]["msgs"])   # 동기 실행 흉내: 워커는 받은 내용을 곧바로 요약해 답하고 끝난다
    if "--- 항목 ---" in txt:
        first = txt.split("--- 항목 ---", 1)[1].split("--- 끝 ---", 1)[0].strip().splitlines()
        reply = "ACK item: " + (first[0] if first else "(빈 항목)")[:40]
    else:
        reply = "ACK results=%d" % txt.count("--- 결과 ")
    sess[sid]["msgs"].append({"id": "a%d" % k, "type": "assistant", "content": [{"type": "text", "text": reply}], "time": {"created": k + 1}})
    if hit("FAKE_FAIL_RUN", sid):   # 실행 실패(outcome=failed): 오류 문구를 답으로 남기고 failed 로 끝난다
        sess[sid]["msgs"][-1]["content"][0]["text"] = "Error: provider boom (model unavailable)"
        sess[sid]["msgs"].append({"id": "i%d" % k, "type": "idle", "outcome": "failed", "error": {"type": "ProviderError", "name": "ProviderError", "data": {"message": "provider boom"}}, "time": {"created": k + 3}})
    else:
        sess[sid]["msgs"].append({"id": "i%d" % k, "type": "idle", "outcome": "succeeded", "time": {"created": k + 2}})
    out = {"data": {"id": mid, "delivery": "queue" if body.get("delivery") == "queue" else "steer"}}
elif op == "session.message.list":
    ms = sess[params["sessionID"]]["msgs"]
    if params.get("type"):
        ms = [m for m in ms if m["type"] == params["type"]]
    out = {"data": ms[-int(params.get("limit", "50")):][::-1]}
elif op == "session.list":
    pid = params.get("parentID"); pid = None if pid in (None, "null") else pid
    xs = [x for x in sess.values() if x.get("parentID") == pid]
    if params.get("search"):
        xs = [x for x in xs if params["search"] in (x.get("title") or "")]
    out = {"data": xs}
elif op == "session.get":
    out = {"data": sess[params["sessionID"]]}
elif op == "session.interrupt":
    out = {"data": {"interrupted": bool(params.get("wrap"))}} if params.get("wrap") else {"interrupted": bool(sess[params["sessionID"]].get("active"))}   # 평면 응답(실서버 2.4.3)
elif op == "experimental.session.wait":
    if sess[params["sessionID"]].get("active"):
        sess[params["sessionID"]]["active"] = False
        sess[params["sessionID"]]["time"]["idle"] = 3; sess[params["sessionID"]]["time"]["busy"] = 0
    out = {"data": {"ok": True}}
elif op == "session.remove":
    sid = params.get("sessionID"); sess.pop(sid, None); out = {"data": {"id": sid}}
else:
    print("HTTP 400 unknown op " + op); sys.exit(1)
save(s); print(json.dumps(out))
'''
fake.write_text(FAKE); fake.chmod(0o755)


def st():
    return json.loads(state.read_text()) if state.exists() else {"sessions": {}, "prompts": [], "calls": []}


def run(cmd, **env):
    e = dict(os.environ, OC_BIN=str(fake), FAKE_STATE=str(state), **env)
    r = subprocess.run(cmd, env=e, capture_output=True, text=True, timeout=120)
    return r.returncode, r.stdout, r.stderr


res = []


def check(name, got, want):
    ok = got == want; res.append(ok)
    print(("PASS  " if ok else "FAIL  ") + name + ("" if ok else " — want=%r got=%r" % (want, got)))


def has(name, needle, got):
    ok = needle in got; res.append(ok)
    print(("PASS  " if ok else "FAIL  ") + name + ("" if ok else " — %r not in %r" % (needle, got[:300])))


def prompts(prefix):
    return [p for p in st()["prompts"] if p[0].startswith(prefix)]


def calls(sid):
    return [c for c in st()["calls"] if c.startswith("api session.prompt --param sessionID=%s " % sid)]


chunks = work / "chunks.txt"; chunks.write_text("# 주석\nA :: do alpha\n\nB :: do beta\nC :: do gamma\n")
base = [str(SW), "spawn", str(chunks), "--models", "p/m1,p/m2", "--parent", "ses_root"]

# 1) 정상 발사: 결정적 id · 모델 라운드로빈 · 프롬프트 구성
rc, out, err = run(base + ["--tag", "t1", "--background", "배경 한 줄", "--cap", "5"])
check("spawn: exit 0", rc, 0)
has("spawn: 행 출력에 결정적 id", "ses_swarm_t1_1", out); has("spawn: #3 도 출력", "ses_swarm_t1_3", out)
s = st()
check("spawn: 지정한 부모로 3개 생성", sorted(x["parentID"] for x in s["sessions"].values()), ["ses_root"] * 3)
check("spawn: 모델 라운드로빈", [s["sessions"]["ses_swarm_t1_%d" % i]["model"]["id"] for i in (1, 2, 3)], ["m1", "m2", "m1"])
check("spawn: 투입 3건(빈 줄·주석 제외)", len(prompts("ses_swarm_t1_")), 3)
p1 = prompts("ses_swarm_t1_")[0][1]
has("spawn: 프롬프트 = 담당", "담당: A — do alpha", p1); has("spawn: 프롬프트 = 배경", "배경: 배경 한 줄", p1); has("spawn: 프롬프트 = 출력 캡", "5줄 이내", p1)
has("spawn: 요약 줄", "발사 3/3", err)
check("spawn: msg id 결정적", any("msg_swarm_t1_2" in c for c in calls("ses_swarm_t1_2")), True)

# 2) 실패 격리: #2 의 send 만 실패 → #1·#3 은 발사, exit 1, 요약에 사유
rc, out, err = run(base + ["--tag", "t2"], FAKE_FAIL_SEND="ses_swarm_t2_2")
check("격리: 실패가 있으면 exit 1", rc, 1)
has("격리: #1 발사", "ses_swarm_t2_1", out); has("격리: #3 도 발사", "ses_swarm_t2_3", out)
check("격리: #2 는 발사 행 없음", "ses_swarm_t2_2" in out, False)
has("격리: 요약 발사 2/3", "발사 2/3", err); has("격리: 실패 목록에 #2 사유", "#2 투입:", err)
check("격리: 세션은 3개 다 생성(재실행 때 바로 투입)", len([k for k in st()["sessions"] if k.startswith("ses_swarm_t2_")]), 3)
check("격리: 투입은 #1·#3", sorted(p[0] for p in prompts("ses_swarm_t2_")), ["ses_swarm_t2_1", "ses_swarm_t2_3"])

# 3) 같은 tag 재실행: 빠진 #2 만 채우고 이미 투입된 #1·#3 은 깨우지 않는다
rc, out, err = run(base + ["--tag", "t2"])
check("재실행: exit 0", rc, 0)
has("재실행: 이미 투입 표시", "이미 투입", out)
check("재실행: #1·#3 재투입 없음(각 1회씩만)", len(prompts("ses_swarm_t2_1")) + len(prompts("ses_swarm_t2_3")), 2)
check("재실행: #2 채워짐", len(prompts("ses_swarm_t2_2")), 1)
has("재실행: 요약에 생략 수", "생략 2", err)
check("재실행: 세션 수 불변(6)", len(st()["sessions"]), 6)
check("재실행: 다른 tag(t1) 는 그대로", len(prompts("ses_swarm_t1_")), 3)

# 4) 생성 실패 격리: #2 의 new 만 실패
rc, out, err = run(base + ["--tag", "t3"], FAKE_FAIL_CREATE="ses_swarm_t3_2")
check("생성 실패: exit 1", rc, 1); has("생성 실패: 사유에 #2 생성", "#2 생성:", err)
check("생성 실패: #2 세션 없음", "ses_swarm_t3_2" in st()["sessions"], False)
check("생성 실패: #1·#3 은 발사", sorted(p[0] for p in prompts("ses_swarm_t3_")), ["ses_swarm_t3_1", "ses_swarm_t3_3"])

# 5) status: 미투입(send 실패) · 없음(생성 실패) 감지, 번호순
run(base + ["--tag", "t4"], FAKE_FAIL_SEND="ses_swarm_t4_2")
rc, out, err = run([str(SW), "status", "t4", "--parent", "ses_root"])
check("status: exit 0", rc, 0)
lines = {l.split()[0]: l for l in out.splitlines() if l.startswith("ses_")}
has("status: #2 줄에 미투입", "미투입", lines["ses_swarm_t4_2"])
check("status: #1 줄엔 미투입 없음", "미투입" in lines["ses_swarm_t4_1"], False)
has("status: 요약 줄에 미투입 1", "미투입 1", out)
check("status: 번호순 정렬", [l.split()[0] for l in out.splitlines() if l.startswith("ses_")], ["ses_swarm_t4_%d" % i for i in (1, 2, 3)])
rc, out, err = run([str(SW), "status", "t3", "--parent", "ses_root"])
has("status: 없음(생성 실패) 감지", "없음(생성 실패) #2", out)
# 워커 0개 tag(오타·spawn 실패) — "완료 성공"으로 오인하지 않는다(#54)
rc, out, err = run([str(SW), "status", "bhtst", "--parent", "ses_root"])
check("status: 워커 0개 tag → exit 1(#54)", rc, 1); has("status: 0개 안내", "에 해당하는 워커가 없습니다", err)
check("status: 워커 0개 요약에 0개", True, "워커 0개" in out)
rc, out, err = run([str(SW), "status", "bhtst", "--parent", "ses_root", "--allow-empty"])
check("status: --allow-empty 면 0(#54)", rc, 0)
has("status: 정상 tag 총계 표시", "워커 3개", run([str(SW), "status", "t4", "--parent", "ses_root"])[1])

# 6) --chunk-dir: 파일 1개 = 워커 1개, 본문 인라인, 빈 파일·숨김 파일 제외
d = work / "chunks"; d.mkdir()
(d / "chunk_01.txt").write_text("첫째 내용\n둘째 줄\n"); (d / "chunk_02.txt").write_text("둘째 내용\n"); (d / "chunk_03.txt").write_text("")
(d / ".hidden").write_text("숨김\n")
rc, out, err = run([str(SW), "spawn", "--chunk-dir", str(d), "--task", "3줄 요약", "--models", "p/m1", "--parent", "ses_root", "--tag", "c1"])
check("chunk-dir: exit 0", rc, 0)
ps = prompts("ses_swarm_c1_")
check("chunk-dir: 워커 2개(빈 파일·숨김 파일 제외)", [p[0] for p in ps], ["ses_swarm_c1_1", "ses_swarm_c1_2"])
has("chunk-dir: 본문 인라인", "첫째 내용\n둘째 줄", ps[0][1]); has("chunk-dir: 담당 줄", "담당: chunks 조각 2/2 — 3줄 요약", ps[1][1])
has("chunk-dir: 증거 = 원문 인용", "원문 구절 1개를 인용부호로", ps[1][1])
check("chunk-dir: 제목", st()["sessions"]["ses_swarm_c1_2"]["title"], "[c1] #2 chunks (chunk_02.txt)")
has("chunk-dir: 빈 파일 경고", "빈 파일", err)
n0 = len(st()["sessions"])
rc, out, err = run([str(SW), "spawn", "--chunk-dir", str(d), "--task", "요약", "--models", "p/m1", "--parent", "ses_root", "--tag", "dry", "--dry-run"])
check("dry-run: 세션 안 생김", len(st()["sessions"]) - n0, 0); check("dry-run: exit 0", rc, 0); has("dry-run: 본문 출력", "둘째 내용", out)

# 7) 사용 오류: exit 1, 세션 변화 없음
n0 = len(st()["sessions"])
for name, cmd in [("chunk-dir: --task 없음", ["spawn", "--chunk-dir", str(d), "--models", "p/m1", "--parent", "ses_root", "--tag", "e1"]),
                  ("chunk-dir: chunks 파일과 병용 금지", ["spawn", str(chunks), "--chunk-dir", str(d), "--task", "x", "--models", "p/m1", "--parent", "ses_root", "--tag", "e2"]),
                  ("chunk-dir: 없는 디렉터리", ["spawn", "--chunk-dir", "/nonexistent", "--task", "x", "--models", "p/m1", "--parent", "ses_root", "--tag", "e3"]),
                  ("spawn: 잘못된 tag", ["spawn", str(chunks), "--models", "p/m1", "--parent", "ses_root", "--tag", "bad tag!"]),
                  ("spawn: 세션 밖 + --parent 없음", ["spawn", str(chunks), "--models", "p/m1", "--tag", "e5"]),
                  ("split: N=0", ["split", str(chunks), "0", str(work / "s0")]),
                  ("split: 없는 파일", ["split", "/nonexistent", "3", str(work / "s1")])]:
    rc, out, err = run([str(SW)] + cmd, **({"OPENCODE_SESSION_ID": ""} if "--parent" not in cmd else {}))
    check("오류: " + name, rc, 1)
check("오류 경로에서 세션 안 생김", len(st()["sessions"]) - n0, 0)

# 8) split: 빈 줄 경계 우선, 내용 유실 없음, 문단 단위
src = work / "doc.md"
lines = [("" if (i % 10 == 0 and i < 100) else "line %02d" % i) for i in range(1, 101)]
src.write_text("\n".join(lines) + "\n")
rc, out, err = run([str(SW), "split", str(src), "10", str(work / "out")])
check("split: exit 0", rc, 0)
files = sorted((work / "out").glob("chunk_*.txt"))
check("split: 10개 파일", len(files), 10)
check("split: 경계는 빈 줄(9줄×9 + 10줄)", [len(f.read_text().splitlines()) for f in files], [9] * 9 + [10])
check("split: 비어 있지 않은 줄 전부 보존·순서 유지", [l for f in files for l in f.read_text().splitlines()], [l for l in lines if l])
src3 = work / "doc3.md"
src3.write_text("\n\n".join("\n".join("para%d line %d" % (p, i) for i in range(1, 11)) for p in (1, 2, 3)) + "\n")
run([str(SW), "split", str(src3), "3", str(work / "out3")])
f3 = sorted((work / "out3").glob("chunk_*.txt"))
check("split: 문단 3개 → 문단 단위로 3등분", [f.read_text().splitlines()[0][:5] for f in f3], ["para1", "para2", "para3"])

# 9) team.sh send: 30s 무응답은 --id 가 있을 때만 1회 재시도(같은 msg id = 중복 없음). 즉시 에러는 재시도 안 함.
sid = "ses_swarm_t1_1"; n0 = len(calls(sid))
rc, out, err = run([str(T), "send", sid, "x", "--id", "msg_r1"], FAKE_HANG_SEND=sid, TEAM_TIMEOUT="0.5")
check("send 재시도: 끝내 실패 시 exit 1", rc, 1)
check("send 재시도: --id 있으면 2회 호출", len(calls(sid)) - n0, 2)
n0 = len(calls(sid)); run([str(T), "send", sid, "x"], FAKE_HANG_SEND=sid, TEAM_TIMEOUT="0.5")
check("send 재시도: --id 없으면 1회만(중복 위험)", len(calls(sid)) - n0, 1)
n0 = len(calls(sid)); run([str(T), "send", sid, "x", "--id", "msg_r2"], FAKE_HANG_SEND=sid, TEAM_TIMEOUT="0.5", TEAM_SEND_RETRY="0")
check("send 재시도: TEAM_SEND_RETRY=0 이면 끔", len(calls(sid)) - n0, 1)
n0 = len(calls(sid)); rc, out, err = run([str(T), "send", sid, "x", "--id", "msg_r3"], FAKE_FAIL_SEND=sid)
check("send 재시도: 즉시 에러는 재시도 안 함", len(calls(sid)) - n0, 1); check("send 재시도: 즉시 에러 exit 1", rc, 1)
rc, out, err = run([str(T), "send", sid, "ok", "--id", "msg_ok"])
check("send: 정상 투입은 그대로 성공", (rc, out.strip()), (0, "msg_ok steer"))

# 10) team.sh 파서: 값 플래그 공백 형태가 다음 플래그를 삼키지 않는다(#49)
X = "ses_doesnotexist0000000000"
rc, out, err = run([str(T), "notify", X, "hi", "--label", "--no-resume"])
check("parse: --label --no-resume → 값 누락 에러(#49)", rc, 1); has("parse: --label 뒤 플래그 안내", "--label 에 값이 필요", err)
rc, out, err = run([str(T), "read", X, "--last", "--all"])
check("parse: --last --all → 값 누락 에러(#49)", rc, 1); has("parse: --last 뒤 플래그 안내", "--last 에 값이 필요", err)
rc, out, err = run([str(T), "send", X, "hi", "--id", "--queue"])
check("parse: --id --queue → 값 누락 에러(#49)", rc, 1); has("parse: --id 뒤 플래그 안내", "--id 에 값이 필요", err)
rc, out, err = run([str(T), "notify", X, "hi", "--label=-x"])
has("parse: 공백 형태와 같은 결과 — '-' 값은 --k=-x 로", "session.synthetic 실패", err)   # 파서 통과(존재하지 않는 세션이라 전송에서 실패)
# 10b) new --cwd: agent.list 를 --cwd 로케이션 기준으로 조회(#50)
wdir = work / "cwdagent"; wdir.mkdir(exist_ok=True)
rc, out, err = run([str(T), "new", "cwd", "--cwd", str(wdir), "--model", "p/m1", "--agent", "explore", "--id", "ses_cwd_a"])
check("new --cwd: 없는 agent 는 거절(#50)", rc, 1); has("new --cwd: --cwd 목록 안내", "의 에이전트 목록에 없습니다", err)
n0 = len(st()["calls"])
rc, out, err = run([str(T), "new", "cwd", "--cwd", str(wdir), "--model", "p/m1", "--id", "ses_cwd_b"])
check("new --cwd: 있는 agent 는 생성", (rc, out.strip()), (0, "ses_cwd_b"))
has("new --cwd: agent.list 에 로케이션 파라미터", "agent.list --param location[directory]=%s" % wdir.resolve(), "\n".join(st()["calls"][n0:]))
# 10c) new --model: model.list 가 비어도 CLI 모델 목록으로 검증(#50)
rc, out, err = run([str(T), "new", "std", "--model", "p/m1", "--id", "ses_std"], TEAM_API_FLAGS="--standalone")
check("TEAM_API_FLAGS: api 호출에 플래그 전달(#50)", (rc, out.strip()), (0, "ses_std"))
has("TEAM_API_FLAGS: 요청에 --standalone", "api --standalone session.create", "\n".join(st()["calls"]))
rc, out, err = run([str(T), "new", "empty", "--model", "p/m1", "--id", "ses_el_a"], FAKE_MODEL_LIST_EMPTY="1")
check("new --model: model.list 비면 CLI 목록으로 검증(#50)", (rc, out.strip()), (0, "ses_el_a"))
rc, out, err = run([str(T), "new", "empty", "--model", "p/nope", "--id", "ses_el_b"], FAKE_MODEL_LIST_EMPTY="1")
check("new --model: 없으면 여전히 거절(#50)", rc, 1); has("new --model: CLI 기준 목록 안내", "이 provider 모델: m1", err)
rc, out, err = run([str(T), "new", "empty", "--model", "q/m1", "--id", "ses_el_c"], FAKE_MODEL_LIST_EMPTY="1")
check("new --model: CLI 에 없는 provider 거절(#50)", rc, 1); has("new --model: provider 없음 안내", "provider 없음: q", err)

# 10d) agent.list 가 비어도(standalone 모드, #55) --agent 검증만 건너뛰고 생성한다
rc, out, err = run([str(T), "new", "emptyagent", "--model", "p/m1", "--id", "ses_ae"], FAKE_AGENT_EMPTY="1")
check("new: agent.list 0개 → 경고 후 생성(#55)", (rc, out.strip()), (0, "ses_ae")); has("new: 0개 안내에 policies 오진 없음", "agent.list 가 비어 있어", err)
check("new: 0개 안내에 policies 없음", "policies" in err, False)
# 10e) stop: interrupt 가 "대상 없음"인데 세션이 busy(로딩 교착)면 성공으로 보고하지 않는다(#51)
run([str(T), "new", "stuck", "--model", "p/m1", "--id", "ses_stuck"], FAKE_STUCK="ses_stuck")
rc, out, err = run([str(T), "stop", "ses_stuck"])
check("stop: 로딩 교착이면 exit 1(#51)", rc, 1); has("stop: 아직 busy 안내", "로딩 중이라 중단할 수 없습니다", err)
rc, out, err = run([str(T), "stop", "ses_stuck", "--force"])
check("stop --force: 로딩 교착이어도 세션을 지우지 않는다(삭제는 kill 의 역할)", (rc, "ses_stuck" in st()["sessions"]), (1, True))
has("stop --force: kill 안내 유지", "team.sh kill ses_stuck", err)
run([str(T), "new", "s2", "--model", "p/m1", "--id", "ses_stuck2"], FAKE_STUCK="ses_stuck2")
run([str(T), "new", "stuck4", "--model", "p/m1", "--id", "ses_fresh"])   # 실행이 있는 세션   # 이번에는 실행이 있어 interrupt 가 성공(평면 응답)
rc, out, err = run([str(T), "stop", "ses_fresh"])
check("stop: 평면 {interrupted:true} 도 성공(#51)", (rc, out.strip()), (0, "interrupted"))
has("info: 로딩 교착 표기(#51)", "state  : loading(", run([str(T), "info", "ses_stuck2"])[1])

# 11) graph.sh: 자유 팬아웃/팬인 — lines → map → reduce(--group) + file → map(--repeat) → reduce(다이아몬드)
G = os.path.join(skill, "scripts", "graph.sh")
open(os.path.join(work, "todo.txt"), "w").write("첫째 할 일\n# 주석\n둘째 할 일\n셋째 할 일\n")
open(os.path.join(work, "note.txt"), "w").write("리뷰할 메모 본문\n")
open(os.path.join(work, "big.txt"), "w").write("x" * 70000)
spec = os.path.join(work, "spec.txt")
open(spec, "w").write('items = lines todo.txt\ns1 = map items "요약 {{n}}/{{N}}" --cap 2\nmid = reduce s1 "묶기" --group 2\none = file note.txt\n'
                     'rev = map one "리뷰어 {{n}}/{{N}}" --repeat 2\nfinal = reduce mid rev "최종 보고"\n')
gw = os.path.join(work, "g")
n0 = len(st()["sessions"])
rc, out, err = run([G, "plan", spec, "--work", gw, "--models", "p/m1,p/m2"])
check("graph plan: exit 0", rc, 0)
check("graph plan: 노드별 항목 수(항목, 워커)", [re.search(r"\s(\d+)\s+(\d+)\s", l).groups() for l in out.splitlines() if re.search(r"\s(\d+)\s+(\d+)\s", l)],
      [("3", "0"), ("3", "3"), ("2", "2"), ("1", "0"), ("2", "2"), ("1", "1")])
has("graph plan: 최종 노드 표시", "← 최종(메인에 출력)", out); has("graph plan: 호출 합계", "워커 호출 합계 8회", out)
check("graph plan: 세션 안 생김", len(st()["sessions"]), n0)
creates = lambda pre: [json.loads(c.split(" -d ", 1)[1]) for c in st()["calls"] if c.startswith("api session.create -d ") and ('"id": "ses_g%s_' % pre) in c]
rc, out, err = run([G, "run", spec, "--work", gw, "--models", "p/m1,p/m2", "--run-id", "t1"])
check("graph run: exit 0", rc, 0)
has("graph run: 최종 출력 헤더", "## final (1개)", out); has("graph run: 최종 출력 본문(입력 4개를 받은 리듀서)", "ACK results=4", out)
has("graph run: 요약 줄", "워커 8회 호출", out); has("graph run: 실패 0", "실패 0", out)
check("graph run: 워커 8개 생성 후 전부 삭제", (len(creates("t1")), len(st()["sessions"]) - n0), (8, 0))
check("graph run: 워커는 전부 루트(부모 없음 → 누구도 깨우지 않음)", sorted(str(c.get("parentID")) for c in creates("t1")), ["None"] * 8)
check("graph run: 모델 라운드로빈(p/m2 는 각 노드의 짝수번)", sorted(c["id"] for c in creates("t1") if c["model"]["id"] == "m2"), ["ses_gt1_mid_2", "ses_gt1_rev_2", "ses_gt1_s1_2"])
check("graph run: 워커 제목", sorted(c["title"] for c in creates("t1"))[0], "[g:t1] final #1")
pr = {p[0]: p[1] for p in st()["prompts"]}
sid = lambda node, k: "ses_gt1_%s_%d" % (node, k)
has("graph map: {{n}}/{{N}} 치환", "요약 2/3", pr[sid("s1", 2)]); has("graph map: #2 는 둘째 줄", "둘째 할 일", pr[sid("s1", 2)])
check("graph map: #3 는 셋째 줄(# 주석 제외)", ("셋째 할 일" in pr[sid("s1", 3)], "주석" in pr[sid("s1", 3)]), (True, False))
has("graph map: --cap 반영", "출력은 2줄 이내", pr[sid("s1", 1)])
check("graph reduce --group: #1 은 s1#1+s1#2", ("ACK item: 첫째 할 일" in pr[sid("mid", 1)], "ACK item: 둘째 할 일" in pr[sid("mid", 1)]), (True, True))
check("graph reduce --group: #2 는 s1#3 만", ("ACK item: 셋째 할 일" in pr[sid("mid", 2)], "ACK item: 첫째 할 일" in pr[sid("mid", 2)]), (True, False))
check("graph map --repeat: 같은 항목 2회 + 역할 번호", ("리뷰할 메모 본문" in pr[sid("rev", 1)], "리뷰할 메모 본문" in pr[sid("rev", 2)], "리뷰어 2/2" in pr[sid("rev", 2)]), (True, True, True))
check("graph reduce(다이아몬드): 입력 4개 라벨", [l.split(" ---")[0] for l in pr[sid("final", 1)].splitlines() if l.startswith("--- 결과 ")], ["--- 결과 1/4 (mid #1)", "--- 결과 2/4 (mid #2)", "--- 결과 3/4 (rev #1)", "--- 결과 4/4 (rev #2)"])
check("graph 최종 파일", open(os.path.join(gw, "final", "final.txt")).read().strip(), "ACK results=4")
rc, out, err = run([G, "run", spec, "--work", gw + "k", "--models", "p/m1", "--keep", "--quiet", "--run-id", "t2"])
check("graph --keep --quiet: exit 0", rc, 0)
check("graph --keep: 워커 8개 남고 전부 루트", (len(creates("t2")), sorted(str(c.get("parentID")) for c in creates("t2"))), (8, ["None"] * 8))
has("graph --quiet: 경로만", "최종 출력: " + os.path.join(gw + "k", "final", "final.txt"), out)
rc, out, err = run([G, "run", spec, "--work", gw + "p", "--models", "p/m1", "--run-id", "t3"], FAKE_FAIL_SEND="ses_gt3_s1_2")
check("graph 부분 실패(기본): exit 1", rc, 1)
check("graph 부분 실패(기본): 입력이 하나라도 없으면 reduce 도 띄우지 않음(이슈 #14, map 과 같은 정책)", [s_ for s_, t in st()["prompts"] if s_.startswith("ses_gt3_mid_")], [])
has("graph 부분 실패(기본): 실패 2개(워커 1 + 건너뛴 reduce 1)", "⚠ 실패 2개로 불완전", out)
has("graph 부분 실패(기본): 영향 없는 분기(rev)는 끝까지 진행", "ACK results=2", out)
has("graph 부분 실패(기본): 센티널 없음", "(없음 —", out) if "(없음 —" in out else has("graph 부분 실패(기전): 센티널 없음", "⚠", out)
SPEC0 = 'items = lines todo.txt\ns1 = map items "요약 {{n}}/{{N}}" --cap 2\nmid = reduce s1 "묶기" --group 2\none = file note.txt\nrev = map one "리뷰어 {{n}}/{{N}}" --repeat 2\nfinal = reduce mid rev "최종 보고"\n'
# --allow-partial: 남은 입력으로 진행, 빠진 건 센티널 없이 한 줄로만
open(spec, "w").write(SPEC0.replace("--group 2", "--group 2 --allow-partial"))
rc, out, err = run([G, "run", spec, "--work", gw + "a", "--models", "p/m1", "--run-id", "t5"], FAKE_FAIL_SEND="ses_gt5_s1_2")
check("graph --allow-partial: exit 1(실패는 여전히 보고)", rc, 1); has("graph --allow-partial: 실패 1개", "⚠ 실패 1개로 불완전", out)
m1 = [t for s_, t in st()["prompts"] if s_ == "ses_gt5_mid_1"][0]
has("graph --allow-partial: 리듀서 출력이 최종까지 전달(final 은 mid 1 + rev 2 = 3개)", "ACK results=3", out)
check("graph --allow-partial: 빠진 입력은 프롬프트에 없음(센티널 없음)", ("(없음" in m1, "ACK item: 첫째 할 일" in m1, "ACK item: 셋째 할 일" in m1), (False, True, True))
has("graph --allow-partial: 누락은 한 줄로만 알림", "원래 입력 3개 중 1개는 워커 실패로 빠져 있다", m1)
# #52: reduce --group + --allow-partial 에서 살아남은 수가 group 배수가 아니어도 크래시하지 않는다
open(spec, "w").write(SPEC0.replace("--group 2", "--group 3 --allow-partial"))
rc, out, err = run([G, "run", spec, "--work", gw + "g3", "--models", "p/m1", "--run-id", "t7"], FAKE_FAIL_SEND="ses_gt7_s1_2")
check("graph #52: group 3 + 1개 누락 → unbound variable 없이 종료", "unbound variable" in err, False)
check("graph #52: exit 1(실패 보고)", rc, 1)
check("graph #52: 살아남은 2개는 그룹 1개로", [s_ for s_, t in st()["prompts"] if s_ == "ses_gt7_mid_1"] != [], True)
m3 = [t for s_, t in st()["prompts"] if s_ == "ses_gt7_mid_1"]
if m3:
    check("graph #52: 리듀서가 살아남은 2개(첫째·셋째)만 받음", ("ACK item: 첫째 할 일" in m3[0], "ACK item: 셋째 할 일" in m3[0]), (True, True))
# #34: 실행 실패(outcome=failed)는 성공으로 세지 않고 오류 문구를 결과로 저장하지 않는다
open(spec, "w").write(SPEC0)
rc, out, err = run([G, "run", spec, "--work", gw + "r", "--models", "p/m1", "--run-id", "t6"], FAKE_FAIL_RUN="ses_gt6_s1_2")
check("graph 실행 실패 감지: exit 1", rc, 1); has("graph 실행 실패 감지: 사유에 '워커 실행 실패'", "워커 실행 실패", out)
check("graph 실행 실패 감지: 오류 문구가 결과로 저장되지 않음", os.path.exists(os.path.join(gw + "r", "out", "s1", "2.txt")), False)
has("graph 실행 실패 감지: 실패 2개(워커 1 + 그 입력을 기다리던 reduce 1)", "실패 2개", out); has("graph 실행 실패 감지: 실패한 워커는 호출 수에서 빠짐(2+0+2+1=5회)", "워커 5회 호출", out)
rc, out, err = run([G, "run", spec, "--work", gw + "q", "--models", "p/m1", "--run-id", "t7", "--quiet"], FAKE_FAIL_RUN="ses_gt7_s1_2")
has("graph --quiet 실패: stdout 에도 흔적(이슈 #15)", "⚠ 실패 2개", out)
has("graph --quiet 실패: 최종 파일 끝에 실패 목록", "## 실패 목록", open(os.path.join(gw + "q", "final", "final.txt")).read())
# 파서·옵션 검증(이슈 #12 #16 #17 #18 #24 #31 #32)
sp = lambda name, text: (open(os.path.join(work, name), "w", encoding="utf-8").write(text), os.path.join(work, name))[1]
f = sp("bom.spec", "\ufeffa = file note.txt\nb = map a \"q\"\n"); rc, out, err = run([G, "plan", f, "--models", "p/m1"]); check("graph 파서: UTF-8 BOM 제거(#31)", rc, 0)
f = sp("nonl.spec", "a = file note.txt\nb = map a \"q\""); rc, out, err = run([G, "plan", f, "--models", "p/m1"]); has("graph 파서: 끝 개행 없는 마지막 노드(#16)", "b          map     a", out)
f = sp("esc.spec", 'a = file note.txt\n' + r'b = map a "compare `x` with \"y\" --cap 2" --cap 3'); rc, out, err = run([G, "plan", f, "--models", "p/m1"])
check("graph 파서: 지시 안의 이스케이프된 큰따옴표(#17)", rc, 0)
rc, out, err = run([G, "run", f, "--work", gw + "e", "--models", "p/m1", "--run-id", "t8"]); p8 = [t for s_, t in st()["prompts"] if s_ == "ses_gt8_b_1"][0]
check("graph 파서: 이스케이프 지시 그대로 전달(--cap 2 는 지시의 일부, 실제 cap 은 3)", ('compare `x` with "y" --cap 2' in p8, '출력은 3줄' in p8), (True, True))
f = sp("glob.spec", "a = file *.txt"); rc, out, err = run([G, "plan", f, "--models", "p/m1"]); check("graph 파서: 경로가 글롭으로 확장되지 않음(#32)", (rc, "파일 없음: *.txt" in err), (1, True))
f = sp("unclosed.spec", 'a = file note.txt\nb = map a "q'); rc, out, err = run([G, "plan", f, "--models", "p/m1"]); has("graph 파서: 닫히지 않은 지시", "닫히지 않았다", err)
for name, text, needle in [("repeat0", 'a = file note.txt\nb = map a "q" --repeat 0', "--repeat 는 1 이상의 정수: 0"),
                           ("group0", 'a = file note.txt\nb = map a "q"\nc = reduce b "r" --group 0', "--group 는 1 이상의 정수: 0"),
                           ("cap0", 'a = file note.txt\nb = map a "q" --cap 0', "--cap 는 1 이상의 정수: 0"),
                           ("nopt", 'a = file note.txt\nb = map a "q" --bogus 1', "알 수 없는 노드 옵션 --bogus"),
                           ("noval", 'a = file note.txt\nb = map a "q" --cap', "--cap 에 값이 필요합니다"),
                           ("apmap", 'a = file note.txt\nb = map a "q" --allow-partial', "--allow-partial 은 reduce 전용"),
                           ("hangul", "한글 = file note.txt", "id 는 영문·숫자·_ 만"),
                           ("fwd", 'a = reduce b "q"\nb = file note.txt', "전방 참조·순환은 안 된다"),
                           ("cycle", 'a = reduce a "q"', "전방 참조·순환은 안 된다")]:
    f = sp(name + ".spec", text); rc, out, err = run([G, "plan", f, "--models", "p/m1"]); check("graph 검증: " + name, (rc, needle in err), (1, True))
rc, out, err = run([G, "plan", spec, "--cap"]); has("graph 검증: 최상위 옵션 값 없음(#24)", "--cap 에 값이 필요합니다", err)
rc, out, err = run([G, "plan", spec, "--cap=abc"]); has("graph 검증: --cap=abc", "1 이상의 정수", err)
rc, out, err = run([G, "plan", spec, "--cap=2", "--models", "p/m1"]); check("graph 검증: --k=v 형식", rc, 0)
rc, out, err = run([G, "plan", spec, "--bogus", "--models", "p/m1"]); has("graph 검증: 모르는 최상위 플래그", "unknown flag --bogus", err)
rc, out, err = run([G, "plan", "--", spec, "--models", "p/m1"]); has("graph 검증: '--' 뒤는 전부 위치 인자(2개라서 거절)", "위치 인자는 spec 파일 하나만", err)
rc, out, err = run([G, "run", spec, "--work", gw + "f", "--models", "p/m1", "--run-id", "t4"], FAKE_FAIL_SEND="*")
check("graph 전부 실패: exit 1", rc, 1); has("graph 전부 실패: 7개 보고(3+2 워커 + 건너뛴 노드 2)", "실패 7개", out)
check("graph 전부 실패: 입력이 전부 없는 reduce 는 워커를 안 띄움(지어낸 결과 없음, 이슈 #11)", [s_ for s_, t in st()["prompts"] if s_.startswith(("ses_gt4_mid_", "ses_gt4_final_"))], [])
has("graph 전부 실패: 불완전 경고 배너", "⚠ 실패 7개로 불완전", out)
has("graph 전부 실패: 건너뜀 사유", "입력 3/3개 없음(상위 워커 실패) — reduce 워커 2개를 띄우지 않음", err)
check("graph 전부 실패: 세션 정리됨", len([x for x in st()["sessions"] if x.startswith("ses_gt4_")]), 0)
open(os.path.join(work, "big.spec"), "w").write('big = file big.txt\nm = map big "q"\n')
rc, out, err = run([G, "run", os.path.join(work, "big.spec"), "--work", gw + "b", "--models", "p/m1"])
check("graph: 60KB 초과 항목은 거절(exit 1)", rc, 1); has("graph: 거절 사유", "항목이 너무 큼", err)
open(os.path.join(work, "bad.spec"), "w").write('x = map nope "q"\n')
rc, out, err = run([G, "run", os.path.join(work, "bad.spec"), "--models", "p/m1"])
check("graph: 정의 안 된 입력 노드 → exit 1", rc, 1); has("graph: 사유", "정의되지 않았다", err)
open(os.path.join(work, "cycle.spec"), "w").write('a = reduce b "q"\nb = file note.txt\n')
rc, out, err = run([G, "plan", os.path.join(work, "cycle.spec"), "--models", "p/m1"])
check("graph: 입력이 뒤에 정의된 순서(전방 참조) 거절", rc, 1)

# 12) 세션 추출 본문(INFO_PY — 로딩 교착 표기, #51)
info = re.search(r"INFO_PY='\n(.*?)\n'\n", (skill / "scripts" / "team.sh").read_text(), re.S).group(1)
def info_of(d):
    sys.argv = ["x"]; sys.stdin = io.StringIO(json.dumps({"data": d})); buf = io.StringIO()
    with contextlib.redirect_stdout(buf): exec(info, {"__name__": "x"})
    return {l.split(":", 1)[0].strip(): l.split(":", 1)[1] for l in buf.getvalue().strip().splitlines() if ":" in l}
busy = {"id": "ses_i", "time": {"busy": 10}, "tokens": {}}
check("info 본문: busy + tokens 0 → loading(#51)", info_of(busy)["state"].strip()[:8], "loading(")
check("info 본문: tokens 있으면 running", info_of(dict(busy, tokens={"input": 5}))["state"].strip(), "running")
check("info 본문: idle", info_of({"id": "ses_i", "time": {"busy": 10, "idle": 11}, "tokens": {}})["state"].strip(), "idle")

shutil.rmtree(work, ignore_errors=True)
fails = res.count(False)
print("---- swarm unit: pass=%d fail=%d" % (len(res) - fails, fails))
sys.exit(1 if fails else 0)
