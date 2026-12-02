#!/usr/bin/env bash
# selftest_swarm.sh — swarm.sh 오케스트레이션(발사·실패 격리·재실행·status·split·--chunk-dir)와 team.sh send 재시도·파서, graph.sh 를
# 가짜 opencode(selftest_fake_opencode.sh, 상태 디렉터리)로 검증한다. 서버·모델 호출 없음. python 이 필요 없다(공용 JSON 라이브러리만 쓴다).
# usage: bash scripts/selftest_swarm.sh <스킬 폴더>   → PASS/FAIL 줄 출력, 실패 시 exit 1
set -uo pipefail
skill="$(cd "$1" && pwd)"
T="$skill/scripts/team.sh"; SW="$skill/scripts/swarm.sh"; G="$skill/scripts/graph.sh"; fake="$skill/scripts/selftest_fake_opencode.sh"
work="$(mktemp -d "${TMPDIR:-/tmp}/opencode-selftest-swarm.XXXXXX")"; state="$work/state"
. "$skill/scripts/json.sh"
PASS=0; FAIL=0
check() {   # check <이름> <got> <want>
  if [ "$2" = "$3" ]; then PASS=$((PASS + 1)); echo "PASS  $1"; else FAIL=$((FAIL + 1)); echo "FAIL  $1 — want=[$3] got=[$2]"; fi
}
has() {   # has <이름> <needle> <got>
  if [[ "$3" == *"$2"* ]]; then PASS=$((PASS + 1)); echo "PASS  $1"; else FAIL=$((FAIL + 1)); echo "FAIL  $1 — [$2] not in [$(printf '%s' "$3" | head -c 300)]"; fi
}
run() {   # run [VAR=값 …] 명령… → RC OUT ERR. 가짜 서버를 OC_BIN 으로, 상태는 FAKE_STATE 로
  RC=0; OUT="$(timeout 120 env OC_BIN="$fake" FAKE_STATE="$state" "$@" 2>"$work/.err")" || RC=$?; ERR="$(cat "$work/.err")"
}
tf() { [ "$1" -gt 0 ] 2>/dev/null && echo True || echo False; }
# ── 상태 조회(가짜 서버의 파일을 그대로 읽는다. JSON 이면 라이브러리로) ──
sess_count() { ls "$state/sessions" | wc -l | tr -d ' '; }
sess_has() { [ -d "$state/sessions/$1" ]; }
sess_prefix_n() { ls "$state/sessions" | grep -c "^$1"; }
calls_n() { grep -c "^$1" "$state/calls"; }   # calls_n <접두> — 그 접두로 시작하는 호출 수
prompt_files() {   # prompt_files <sid> → 그 세션으로 간 프롬프트 파일(오래된 순)
  local f; for f in "$state"/prompts/[0-9]*; do [ -f "$f" ] && [ "$(head -n 1 "$f")" = "$1" ] && echo "$f"; done; return 0
}
prompt_n() { prompt_files "$1" | wc -l | tr -d ' '; }
prompt_first() { local f; f="$(prompt_files "$1" | head -n 1)"; [ -n "$f" ] && tail -n +2 "$f"; return 0; }
prompt_last() { local f; f="$(prompt_files "$1" | tail -n 1)"; [ -n "$f" ] && tail -n +2 "$f"; return 0; }
prompts_prefix_n() { local f n=0; for f in "$state"/prompts/[0-9]*; do [ -f "$f" ] && [[ "$(head -n 1 "$f")" == "$1"* ]] && n=$((n + 1)); done; echo "$n"; }
prompts_prefix_sids() { local f; for f in "$state"/prompts/[0-9]*; do [ -f "$f" ] && [[ "$(head -n 1 "$f")" == "$1"* ]] && head -n 1 "$f"; done; return 0; }
creates() {   # creates <run-id> → 호출 로그에서 그 run 의 워커 session.create 본문(-(d) 뒤)을 한 줄에 하나씩
  local c; while IFS= read -r c; do [[ "$c" == *"\"id\": \"ses_g$1_"* ]] && printf '%s\n' "${c#* -d }"; done < <(grep '^api session.create -d ' "$state/calls")
  return 0
}
creates_n() { creates "$1" | wc -l | tr -d ' '; }
cfield() { local v; v="$(jget "$2" 2>/dev/null <<<"$1")" || { echo None; return; }; echo "$v"; }   # 본문의 스칼라(없으면 None — python str(None))
cfield_all() { local b; while IFS= read -r b; do cfield "$b" "$1"; done < <(creates "$2") | LC_ALL=C sort; }
spf() { printf '%s' "$2" >"$work/$1"; echo "$work/$1"; }   # spf <이름> <내용> → 경로

chunks="$work/chunks.txt"; printf '# 주석\nA :: do alpha\n\nB :: do beta\nC :: do gamma\n' >"$chunks"
base=("$SW" spawn "$chunks" --models p/m1,p/m2 --parent ses_root)

# 1) 정상 발사: 결정적 id · 모델 라운드로빈 · 프롬프트 구성
run "${base[@]}" --tag t1 --background "배경 한 줄" --cap 5
check "spawn: exit 0" "$RC" 0
has "spawn: 행 출력에 결정적 id" "ses_swarm_t1_1" "$OUT"; has "spawn: #3 도 출력" "ses_swarm_t1_3" "$OUT"
check "spawn: 지정한 부모로 3개 생성" "$(for p in "$state"/sessions/*; do echo "$(cat "$p/parentID")"; done | LC_ALL=C sort | paste -sd' ')" '"ses_root" "ses_root" "ses_root"'
check "spawn: 모델 라운드로빈" "$(for i in 1 2 3; do jget .id <"$state/sessions/ses_swarm_t1_$i/model"; done | paste -sd' ')" "m1 m2 m1"
check "spawn: 투입 3건(빈 줄·주석 제외)" "$(prompts_prefix_n ses_swarm_t1_)" 3
p1="$(prompt_first ses_swarm_t1_1)"
has "spawn: 프롬프트 = 담당" "담당: A — do alpha" "$p1"; has "spawn: 프롬프트 = 배경" "배경: 배경 한 줄" "$p1"; has "spawn: 프롬프트 = 출력 캡" "5줄 이내" "$p1"
has "spawn: 요약 줄" "발사 3/3" "$ERR"
check "spawn: msg id 결정적" "$(tf "$(grep '^api session.prompt --param sessionID=ses_swarm_t1_2 ' "$state/calls" | grep -c msg_swarm_t1_2)")" True

# 2) 실패 격리: #2 의 send 만 실패 → #1·#3 은 발사, exit 1, 요약에 사유
run FAKE_FAIL_SEND=ses_swarm_t2_2 "${base[@]}" --tag t2
check "격리: 실패가 있으면 exit 1" "$RC" 1
has "격리: #1 발사" "ses_swarm_t2_1" "$OUT"; has "격리: #3 도 발사" "ses_swarm_t2_3" "$OUT"
check "격리: #2 는 발사 행 없음" "$(tf "$(printf '%s' "$OUT" | grep -c ses_swarm_t2_2)")" False
has "격리: 요약 발사 2/3" "발사 2/3" "$ERR"; has "격리: 실패 목록에 #2 사유" "#2 투입:" "$ERR"
check "격리: 세션은 3개 다 생성(재실행 때 바로 투입)" "$(sess_prefix_n ses_swarm_t2_)" 3
check "격리: 투입은 #1·#3" "$(prompts_prefix_sids ses_swarm_t2_ | LC_ALL=C sort | paste -sd' ')" "ses_swarm_t2_1 ses_swarm_t2_3"

# 3) 같은 tag 재실행: 빠진 #2 만 채우고 이미 투입된 #1·#3 은 깨우지 않는다
run "${base[@]}" --tag t2
check "재실행: exit 0" "$RC" 0
has "재실행: 이미 투입 표시" "이미 투입" "$OUT"
check "재실행: #1·#3 재투입 없음(각 1회씩만)" "$(( $(prompt_n ses_swarm_t2_1) + $(prompt_n ses_swarm_t2_3) ))" 2
check "재실행: #2 채워짐" "$(prompt_n ses_swarm_t2_2)" 1
has "재실행: 요약에 생략 수" "생략 2" "$ERR"
check "재실행: 세션 수 불변(6)" "$(sess_count)" 6
check "재실행: 다른 tag(t1) 는 그대로" "$(prompts_prefix_n ses_swarm_t1_)" 3

# 4) 생성 실패 격리: #2 의 new 만 실패
run FAKE_FAIL_CREATE=ses_swarm_t3_2 "${base[@]}" --tag t3
check "생성 실패: exit 1" "$RC" 1; has "생성 실패: 사유에 #2 생성" "#2 생성:" "$ERR"
check "생성 실패: #2 세션 없음" "$(tf "$(sess_has ses_swarm_t3_2 && echo 1)")" False
check "생성 실패: #1·#3 은 발사" "$(prompts_prefix_sids ses_swarm_t3_ | LC_ALL=C sort | paste -sd' ')" "ses_swarm_t3_1 ses_swarm_t3_3"

# 5) status: 미투입(send 실패) · 없음(생성 실패) 감지, 번호순
run FAKE_FAIL_SEND=ses_swarm_t4_2 "${base[@]}" --tag t4
run "$SW" status t4 --parent ses_root
check "status: exit 0" "$RC" 0
check "status: #2 줄에 미투입" "$(tf "$(printf '%s\n' "$OUT" | grep '^ses_swarm_t4_2 ' | grep -c 미투입)")" True
check "status: #1 줄엔 미투입 없음" "$(tf "$(printf '%s\n' "$OUT" | grep '^ses_swarm_t4_1 ' | grep -c 미투입)")" False
has "status: 요약 줄에 미투입 1" "미투입 1" "$OUT"
check "status: 번호순 정렬" "$(printf '%s\n' "$OUT" | awk '/^ses_/{print $1}' | paste -sd' ')" "ses_swarm_t4_1 ses_swarm_t4_2 ses_swarm_t4_3"
run "$SW" status t3 --parent ses_root
has "status: 없음(생성 실패) 감지" "없음(생성 실패) #2" "$OUT"
# 워커 0개 tag(오타·spawn 실패) — "완료 성공"으로 오인하지 않는다(#54)
run "$SW" status bhtst --parent ses_root
check "status: 워커 0개 tag → exit 1(#54)" "$RC" 1; has "status: 0개 안내" "에 해당하는 워커가 없습니다" "$ERR"
check "status: 워커 0개 요약에 0개" True "$(tf "$(printf '%s' "$OUT" | grep -c '워커 0개')")"
run "$SW" status bhtst --parent ses_root --allow-empty
check "status: --allow-empty 면 0(#54)" "$RC" 0
run "$SW" status t4 --parent ses_root
has "status: 정상 tag 총계 표시" "워커 3개" "$OUT"

# 6) --chunk-dir: 파일 1개 = 워커 1개, 본문 인라인, 빈 파일·숨김 파일 제외
d="$work/chunks"; mkdir -p "$d"
printf '첫째 내용\n둘째 줄\n' >"$d/chunk_01.txt"; printf '둘째 내용\n' >"$d/chunk_02.txt"; : >"$d/chunk_03.txt"; printf '숨김\n' >"$d/.hidden"
run "$SW" spawn --chunk-dir "$d" --task "3줄 요약" --models p/m1 --parent ses_root --tag c1
check "chunk-dir: exit 0" "$RC" 0
check "chunk-dir: 워커 2개(빈 파일·숨김 파일 제외)" "$(prompts_prefix_sids ses_swarm_c1_ | paste -sd' ')" "ses_swarm_c1_1 ses_swarm_c1_2"
has "chunk-dir: 본문 인라인" "첫째 내용
둘째 줄" "$(prompt_first ses_swarm_c1_1)"; has "chunk-dir: 담당 줄" "담당: chunks 조각 2/2 — 3줄 요약" "$(prompt_first ses_swarm_c1_2)"
has "chunk-dir: 증거 = 원문 인용" "원문 구절 1개를 인용부호로" "$(prompt_first ses_swarm_c1_2)"
check "chunk-dir: 제목" "$(jget . <"$state/sessions/ses_swarm_c1_2/title")" "[c1] #2 chunks (chunk_02.txt)"
has "chunk-dir: 빈 파일 경고" "빈 파일" "$ERR"
n0="$(sess_count)"
run "$SW" spawn --chunk-dir "$d" --task "요약" --models p/m1 --parent ses_root --tag dry --dry-run
check "dry-run: 세션 안 생김" "$(( $(sess_count) - n0 ))" 0; check "dry-run: exit 0" "$RC" 0; has "dry-run: 본문 출력" "둘째 내용" "$OUT"

# 7) 사용 오류: exit 1, 세션 변화 없음
n0="$(sess_count)"
while IFS=$'\t' read -r name cmd; do
  eval "run $cmd"
  check "오류: $name" "$RC" 1
done <<'CMDS'
chunk-dir: --task 없음	"$SW" spawn --chunk-dir "$d" --models p/m1 --parent ses_root --tag e1
chunk-dir: chunks 파일과 병용 금지	"$SW" spawn "$chunks" --chunk-dir "$d" --task x --models p/m1 --parent ses_root --tag e2
chunk-dir: 없는 디렉터리	"$SW" spawn --chunk-dir /nonexistent --task x --models p/m1 --parent ses_root --tag e3
spawn: 잘못된 tag	"$SW" spawn "$chunks" --models p/m1 --parent ses_root --tag "bad tag!"
spawn: 세션 밖 + --parent 없음	OPENCODE_SESSION_ID= "$SW" spawn "$chunks" --models p/m1 --tag e5
split: N=0	"$SW" split "$chunks" 0 "$work/s0"
split: 없는 파일	"$SW" split /nonexistent 3 "$work/s1"
CMDS
check "오류 경로에서 세션 안 생김" "$(( $(sess_count) - n0 ))" 0

# 8) split: 빈 줄 경계 우선, 내용 유실 없음, 문단 단위
src="$work/doc.md"; for i in $(seq 1 100); do if [ $((i % 10)) -eq 0 ] && [ "$i" -lt 100 ]; then echo; else printf 'line %02d\n' "$i"; fi; done >"$src"
run "$SW" split "$src" 10 "$work/out"
check "split: exit 0" "$RC" 0
check "split: 10개 파일" "$(ls "$work/out"/chunk_*.txt | wc -l | tr -d ' ')" 10
check "split: 경계는 빈 줄(9줄×9 + 10줄)" "$(wc -l "$work/out"/chunk_*.txt | head -n 10 | awk '{print $1}' | paste -sd' ')" "9 9 9 9 9 9 9 9 9 10"
check "split: 비어 있지 않은 줄 전부 보존·순서 유지" "$(grep -c . "$src")" "$(cat "$work/out"/chunk_*.txt | grep -c .)"
[ "$(cat "$work/out"/chunk_*.txt | grep . | md5sum)" = "$(grep . "$src" | md5sum)" ] && check "split: 내용 일치(md5)" True True || check "split: 내용 일치(md5)" False True
src3="$work/doc3.md"; { for p in 1 2 3; do for i in $(seq 1 10); do printf 'para%d line %d\n' "$p" "$i"; done; echo; done; } | sed '$d' >"$src3"
run "$SW" split "$src3" 3 "$work/out3"
check "split: 문단 3개 → 문단 단위로 3등분" "$(for f in "$work/out3"/chunk_*.txt; do head -n 1 "$f" | cut -c1-5; done | paste -sd' ')" "para1 para2 para3"

# 9) team.sh send: 30s 무응답은 --id 가 있을 때만 1회 재시도(같은 msg id = 중복 없음). 즉시 에러는 재시도 안 함.
sid=ses_swarm_t1_1; pre='api session.prompt --param sessionID=ses_swarm_t1_1 '; n0="$(calls_n "$pre")"
run FAKE_HANG_SEND="$sid" TEAM_TIMEOUT=0.5 "$T" send "$sid" x --id msg_r1
check "send 재시도: 끝내 실패 시 exit 1" "$RC" 1
check "send 재시도: --id 있으면 2회 호출" "$(( $(calls_n "$pre") - n0 ))" 2
n0="$(calls_n "$pre")"; run FAKE_HANG_SEND="$sid" TEAM_TIMEOUT=0.5 "$T" send "$sid" x
check "send 재시도: --id 없으면 1회만(중복 위험)" "$(( $(calls_n "$pre") - n0 ))" 1
n0="$(calls_n "$pre")"; run FAKE_HANG_SEND="$sid" TEAM_TIMEOUT=0.5 TEAM_SEND_RETRY=0 "$T" send "$sid" x --id msg_r2
check "send 재시도: TEAM_SEND_RETRY=0 이면 끔" "$(( $(calls_n "$pre") - n0 ))" 1
n0="$(calls_n "$pre")"; run FAKE_FAIL_SEND="$sid" "$T" send "$sid" x --id msg_r3
check "send 재시도: 즉시 에러는 재시도 안 함" "$(( $(calls_n "$pre") - n0 ))" 1; check "send 재시도: 즉시 에러 exit 1" "$RC" 1
run "$T" send "$sid" ok --id msg_ok
check "send: 정상 투입은 그대로 성공" "$RC $OUT" "0 msg_ok steer"

# 10) team.sh 파서: 값 플래그 공백 형태가 다음 플래그를 삼키지 않는다(#49)
X=ses_doesnotexist0000000000
run "$T" notify "$X" hi --label --no-resume
check "parse: --label --no-resume → 값 누락 에러(#49)" "$RC" 1; has "parse: --label 뒤 플래그 안내" "--label 에 값이 필요" "$ERR"
run "$T" read "$X" --last --all
check "parse: --last --all → 값 누락 에러(#49)" "$RC" 1; has "parse: --last 뒤 플래그 안내" "--last 에 값이 필요" "$ERR"
run "$T" send "$X" hi --id --queue
check "parse: --id --queue → 값 누락 에러(#49)" "$RC" 1; has "parse: --id 뒤 플래그 안내" "--id 에 값이 필요" "$ERR"
run "$T" notify "$X" hi --label=-x
has "parse: 공백 형태와 같은 결과 — '-' 값은 --k=-x 로" "session.synthetic 실패" "$ERR"   # 파서 통과(가짜 서버가 모르는 op 이라 전송에서 실패)
# 10b) new --cwd: agent.list 를 --cwd 로케이션 기준으로 조회(#50)
wdir="$work/cwdagent"; mkdir -p "$wdir"
run "$T" new cwd --cwd "$wdir" --model p/m1 --agent explore --id ses_cwd_a
check "new --cwd: 없는 agent 는 거절(#50)" "$RC" 1; has "new --cwd: --cwd 목록 안내" "의 에이전트 목록에 없습니다" "$ERR"
n0="$(wc -l <"$state/calls" | tr -d ' ')"
run "$T" new cwd --cwd "$wdir" --model p/m1 --id ses_cwd_b
check "new --cwd: 있는 agent 는 생성" "$RC $OUT" "0 ses_cwd_b"
has "new --cwd: agent.list 에 로케이션 파라미터" "agent.list --param location[directory]=$wdir" "$(tail -n +"$((n0 + 1))" "$state/calls" | paste -sd'\n')"
# 10c) new --model: model.list 가 비어도 CLI 모델 목록으로 검증(#50)
run TEAM_API_FLAGS=--standalone "$T" new std --model p/m1 --id ses_std
check "TEAM_API_FLAGS: api 호출에 플래그 전달(#50)" "$RC $OUT" "0 ses_std"
has "TEAM_API_FLAGS: 요청에 --standalone" "api --standalone session.create" "$(paste -sd'\n' <"$state/calls")"
run FAKE_MODEL_LIST_EMPTY=1 "$T" new empty --model p/m1 --id ses_el_a
check "new --model: model.list 비면 CLI 목록으로 검증(#50)" "$RC $OUT" "0 ses_el_a"
run FAKE_MODEL_LIST_EMPTY=1 "$T" new empty --model p/nope --id ses_el_b
check "new --model: 없으면 여전히 거절(#50)" "$RC" 1; has "new --model: CLI 기준 목록 안내" "이 provider 의 모델: m1, m2" "$ERR"
run FAKE_MODEL_LIST_EMPTY=1 "$T" new empty --model q/m1 --id ses_el_c
check "new --model: CLI 에 없는 provider 거절(#50)" "$RC" 1; has "new --model: provider 없음 안내" "provider 없음: q" "$ERR"

# 10d) agent.list 가 비어도(standalone 모드, #55) --agent 검증만 건너뛰고 생성한다
run FAKE_AGENT_EMPTY=1 "$T" new emptyagent --model p/m1 --id ses_ae
check "new: agent.list 0개 → 경고 후 생성(#55)" "$RC $OUT" "0 ses_ae"; has "new: 0개 안내에 policies 오진 없음" "agent.list 가 비어 있습니다" "$ERR"
check "new: 0개 안내에 policies 없음" "$(tf "$(printf '%s' "$ERR" | grep -c policies)")" False
# 10d2) 기동 직후 첫 model.list 가 잠깐 비어도(1~3초, #59) 재조회해서 성공 — 1초로 'provider 없음'을 단정하지 않는다
run FAKE_MODEL_LIST_EMPTY=1 "$T" new cold --model p/m1 --id ses_cold1
check "new --model: 첫 model.list 가 비어도 재조회 후 생성(#59)" "$RC $OUT" "0 ses_cold1"
run FAKE_MODEL_LIST_EMPTY=1 FAKE_AGENT_EMPTY_FIRST=1 "$T" new cold2 --model p/m1 --id ses_cold2
check "new: agent.list 첫 조회만 비어도 재조회 후 생성(#59)" "$RC $OUT" "0 ses_cold2"
check "new: 재조회로 성공하면 빈 목록 경고 없음(#59)" "$ERR" ""
# 10e) stop: interrupt 가 "대상 없음"인데 세션이 busy(로딩 교착)면 성공으로 보고하지 않는다(#51)
run FAKE_STUCK=ses_stuck "$T" new stuck --model p/m1 --id ses_stuck
run "$T" stop ses_stuck
check "stop: 로딩 교착이면 exit 1(#51)" "$RC" 1; has "stop: 아직 busy 안내" "로딩 중이라 중단할 수 없습니다" "$ERR"
run "$T" stop ses_stuck --force
check "stop --force: 로딩 교착이어도 세션을 지우지 않는다(삭제는 kill 의 역할)" "$RC $(sess_has ses_stuck && echo True || echo False)" "1 True"
has "stop --force: kill 안내 유지" "team.sh kill ses_stuck" "$ERR"
run FAKE_STUCK=ses_stuck2 "$T" new s2 --model p/m1 --id ses_stuck2
run "$T" new stuck4 --model p/m1 --id ses_fresh   # 실행이 있는 세션(이번에는 interrupt 가 성공 — 평면 응답)
run "$T" stop ses_fresh
check "stop: 평면 {interrupted:true} 도 성공(#51)" "$RC $OUT" "0 interrupted"
run "$T" info ses_stuck2
has "info: 로딩 교착 표기(#51)" "state  : loading(" "$OUT"

# 11) graph.sh: 자유 팬아웃/팬인 — lines → map → reduce(--group) + file → map(--repeat) → reduce(다이아몬드)
printf '첫째 할 일\n# 주석\n둘째 할 일\n셋째 할 일\n' >"$work/todo.txt"; printf '리뷰할 메모 본문\n' >"$work/note.txt"
head -c 70000 /dev/zero | tr '\0' x >"$work/big.txt"   # 70000 글자 x
spec="$work/spec.txt"
printf 'items = lines todo.txt\ns1 = map items "요약 {{n}}/{{N}}" --cap 2\nmid = reduce s1 "묶기" --group 2\none = file note.txt\nrev = map one "리뷰어 {{n}}/{{N}}" --repeat 2\nfinal = reduce mid rev "최종 보고"\n' >"$spec"
SPEC0="$(cat "$spec")"
gw="$work/g"; n0="$(sess_count)"
run "$G" plan "$spec" --work "$gw" --models p/m1,p/m2
check "graph plan: exit 0" "$RC" 0
check "graph plan: 노드별 항목 수(항목, 워커)" "$(printf '%s\n' "$OUT" | awk 'match($0, /[ ]+[0-9]+[ ]+[0-9]+ /) { split(substr($0, RSTART, RLENGTH), f, " "); print f[1], f[2] }' | paste -sd' ')" "3 0 3 3 2 2 1 0 2 2 1 1"
has "graph plan: 최종 노드 표시" "← 최종(메인에 출력)" "$OUT"; has "graph plan: 호출 합계" "워커 호출 합계 8회" "$OUT"
check "graph plan: 세션 안 생김" "$(sess_count)" "$n0"
run "$G" run "$spec" --work "$gw" --models p/m1,p/m2 --run-id t1
check "graph run: exit 0" "$RC" 0
has "graph run: 최종 출력 헤더" "## final (1개)" "$OUT"; has "graph run: 최종 출력 본문(입력 4개를 받은 리듀서)" "ACK results=4" "$OUT"
has "graph run: 요약 줄" "워커 8회 호출" "$OUT"; has "graph run: 실패 0" "실패 0" "$OUT"
check "graph run: 워커 8개 생성 후 전부 삭제" "$(creates_n t1) $(( $(sess_count) - n0 ))" "8 0"
check "graph run: 워커는 전부 루트(부모 없음 → 누구도 깨우지 않음)" "$(cfield_all .parentID t1 | paste -sd' ')" "None None None None None None None None"
check "graph run: 모델 라운드로빈(p/m2 는 각 노드의 짝수번)" "$(while IFS= read -r b; do [ "$(jget .id <<<"$(jjson .model <<<"$b")")" = m2 ] && jget .id <<<"$b"; done < <(creates t1) | LC_ALL=C sort | paste -sd' ')" "ses_gt1_mid_2 ses_gt1_rev_2 ses_gt1_s1_2"
check "graph run: 워커 제목" "$(cfield_all .title t1 | head -n 1)" "[g:t1] final #1"
sid() { printf 'ses_gt1_%s_%d' "$1" "$2"; }
pr() { prompt_last "ses_gt1_$1_$2"; }
has "graph map: {{n}}/{{N}} 치환" "요약 2/3" "$(pr s1 2)"; has "graph map: #2 는 둘째 줄" "둘째 할 일" "$(pr s1 2)"
t="$(pr s1 3)"; check "graph map: #3 는 셋째 줄(# 주석 제외)" "$(tf "$(printf '%s' "$t" | grep -c 셋째)") $(tf "$(printf '%s' "$t" | grep -c 주석)")" "True False"
has "graph map: --cap 반영" "출력은 2줄 이내" "$(pr s1 1)"
t="$(pr mid 1)"; check "graph reduce --group: #1 은 s1#1+s1#2" "$(tf "$(printf '%s' "$t" | grep -c 'ACK item: 첫째')") $(tf "$(printf '%s' "$t" | grep -c 'ACK item: 둘째')")" "True True"
t="$(pr mid 2)"; check "graph reduce --group: #2 는 s1#3 만" "$(tf "$(printf '%s' "$t" | grep -c 'ACK item: 셋째')") $(tf "$(printf '%s' "$t" | grep -c 'ACK item: 첫째')")" "True False"
t="$(pr rev 2)"; check "graph map --repeat: 같은 항목 2회 + 역할 번호" "$(tf "$(printf '%s' "$(pr rev 1)" | grep -c 리뷰할)") $(tf "$(printf '%s' "$t" | grep -c 리뷰할)") $(tf "$(printf '%s' "$t" | grep -c '리뷰어 2/2')")" "True True True"
check "graph reduce(다이아몬드): 입력 4개 라벨" "$(printf '%s\n' "$(pr final 1)" | awk '/^--- 결과 /{ sub(/ ---.*$/, ""); printf "%s%s", sep, $0; sep = " " }')" "--- 결과 1/4 (mid #1) --- 결과 2/4 (mid #2) --- 결과 3/4 (rev #1) --- 결과 4/4 (rev #2)"
check "graph 최종 파일" "$(cat "$gw/final/final.txt")" "ACK results=4"
run "$G" run "$spec" --work "${gw}k" --models p/m1 --keep --quiet --run-id t2
check "graph --keep --quiet: exit 0" "$RC" 0
check "graph --keep: 워커 8개 남고 전부 루트" "$(creates_n t2) $(cfield_all .parentID t2 | paste -sd' ')" "8 None None None None None None None None"
has "graph --quiet: 경로만" "최종 출력: ${gw}k/final/final.txt" "$OUT"
run FAKE_FAIL_SEND=ses_gt3_s1_2 "$G" run "$spec" --work "${gw}p" --models p/m1 --run-id t3
check "graph 부분 실패(기본): exit 1" "$RC" 1
check "graph 부분 실패(기본): 입력이 하나라도 없으면 reduce 도 띄우지 않음(이슈 #14, map 과 같은 정책)" "$(prompts_prefix_n ses_gt3_mid_)" 0
has "graph 부분 실패(기본): 실패 2개(워커 1 + 건너뛴 reduce 1)" "⚠ 실패 2개로 불완전" "$OUT"
has "graph 부분 실패(기본): 영향 없는 분기(rev)는 끝까지 진행" "ACK results=2" "$OUT"
if [[ "$OUT" == *"(없음 —"* ]]; then has "graph 부분 실패(기본): 센티널 없음" "(없음 —" "$OUT"; else has "graph 부분 실패(기전): 센티널 없음" "⚠" "$OUT"; fi
# --allow-partial: 남은 입력으로 진행, 빠진 건 센티널 없이 한 줄로만
printf '%s' "${SPEC0/--group 2/--group 2 --allow-partial}" >"$spec"
run FAKE_FAIL_SEND=ses_gt5_s1_2 "$G" run "$spec" --work "${gw}a" --models p/m1 --run-id t5
check "graph --allow-partial: exit 1(실패는 여전히 보고)" "$RC" 1; has "graph --allow-partial: 실패 1개" "⚠ 실패 1개로 불완전" "$OUT"
m1="$(prompt_first ses_gt5_mid_1)"
has "graph --allow-partial: 리듀서 출력이 최종까지 전달(final 은 mid 1 + rev 2 = 3개)" "ACK results=3" "$OUT"
check "graph --allow-partial: 빠진 입력은 프롬프트에 없음(센티널 없음)" "$(tf "$(printf '%s' "$m1" | grep -c '(없음')") $(tf "$(printf '%s' "$m1" | grep -c 'ACK item: 첫째')") $(tf "$(printf '%s' "$m1" | grep -c 'ACK item: 셋째')")" "False True True"
has "graph --allow-partial: 누락은 한 줄로만 알림" "원래 입력 3개 중 1개는 워커 실패로 빠져 있다" "$m1"
# #52: reduce --group + --allow-partial 에서 살아남은 수가 group 배수가 아니어도 크래시하지 않는다
printf '%s' "${SPEC0/--group 2/--group 3 --allow-partial}" >"$spec"
run FAKE_FAIL_SEND=ses_gt7_s1_2 "$G" run "$spec" --work "${gw}g3" --models p/m1 --run-id t7
check "graph #52: group 3 + 1개 누락 → unbound variable 없이 종료" "$(tf "$(printf '%s' "$ERR" | grep -c 'unbound variable')")" False
check "graph #52: exit 1(실패 보고)" "$RC" 1
check "graph #52: 살아남은 2개는 그룹 1개로" "$(tf "$(prompt_n ses_gt7_mid_1)")" True
m3="$(prompt_first ses_gt7_mid_1)"
if [ -n "$m3" ]; then check "graph #52: 리듀서가 살아남은 2개(첫째·셋째)만 받음" "$(tf "$(printf '%s' "$m3" | grep -c 'ACK item: 첫째')") $(tf "$(printf '%s' "$m3" | grep -c 'ACK item: 셋째')")" "True True"; fi
# #34: 실행 실패(outcome=failed)는 성공으로 세지 않고 오류 문구를 결과로 저장하지 않는다
printf '%s' "$SPEC0" >"$spec"
run FAKE_FAIL_RUN=ses_gt6_s1_2 "$G" run "$spec" --work "${gw}r" --models p/m1 --run-id t6
check "graph 실행 실패 감지: exit 1" "$RC" 1; has "graph 실행 실패 감지: 사유에 '워커 실행 실패'" "워커 실행 실패" "$OUT"
check "graph 실행 실패 감지: 오류 문구가 결과로 저장되지 않음" "$([ -e "${gw}r/out/s1/2.txt" ] && echo True || echo False)" False
has "graph 실행 실패 감지: 실패 2개(워커 1 + 그 입력을 기다리던 reduce 1)" "실패 2개" "$OUT"; has "graph 실행 실패 감지: 실패한 워커는 호출 수에서 빠짐(2+0+2+1=5회)" "워커 5회 호출" "$OUT"
run FAKE_FAIL_RUN=ses_gt7_s1_2 "$G" run "$spec" --work "${gw}q" --models p/m1 --run-id t7 --quiet
has "graph --quiet 실패: stdout 에도 흔적(이슈 #15)" "⚠ 실패 2개" "$OUT"
has "graph --quiet 실패: 최종 파일 끝에 실패 목록" "## 실패 목록" "$(cat "${gw}q/final/final.txt")"
# 파서·옵션 검증(이슈 #12 #16 #17 #18 #24 #31 #32)
f="$(spf bom.spec $'\xef\xbb\xbfa = file note.txt\nb = map a "q"\n')"; run "$G" plan "$f" --models p/m1; check "graph 파서: UTF-8 BOM 제거(#31)" "$RC" 0
f="$(spf nonl.spec 'a = file note.txt
b = map a "q"')"; run "$G" plan "$f" --models p/m1; has "graph 파서: 끝 개행 없는 마지막 노드(#16)" "b          map     a" "$OUT"
f="$(spf esc.spec 'a = file note.txt
b = map a "compare `x` with \"y\" --cap 2" --cap 3')"; run "$G" plan "$f" --models p/m1
check "graph 파서: 지시 안의 이스케이프된 큰따옴표(#17)" "$RC" 0
run "$G" run "$f" --work "${gw}e" --models p/m1 --run-id t8; p8="$(prompt_first ses_gt8_b_1)"
check "graph 파서: 이스케이프 지시 그대로 전달(--cap 2 는 지시의 일부, 실제 cap 은 3)" "$(tf "$(printf '%s' "$p8" | grep -cF 'compare `x` with "y" --cap 2')") $(tf "$(printf '%s' "$p8" | grep -c '출력은 3줄')")" "True True"
f="$(spf glob.spec 'a = file *.txt')"; run "$G" plan "$f" --models p/m1; check "graph 파서: 경로가 글롭으로 확장되지 않음(#32)" "$RC $(tf "$(printf '%s' "$ERR" | grep -cF '파일 없음: *.txt')")" "1 True"
f="$(spf unclosed.spec 'a = file note.txt
b = map a "q')"; run "$G" plan "$f" --models p/m1; has "graph 파서: 닫히지 않은 지시" "닫히지 않았다" "$ERR"
vcheck() {   # vcheck <이름> <스펙> <사유>: plan 이 exit 1 로 거절하고 그 사유를 말하는가
  local f; f="$(spf "$1.spec" "$2
")"; run "$G" plan "$f" --models p/m1; check "graph 검증: $1" "$RC $(tf "$(printf '%s' "$ERR" | grep -cF -- "$3")")" "1 True"
}
vcheck repeat0 'a = file note.txt
b = map a "q" --repeat 0' "--repeat 는 1 이상의 정수: 0"
vcheck group0 'a = file note.txt
b = map a "q"
c = reduce b "r" --group 0' "--group 는 1 이상의 정수: 0"
vcheck cap0 'a = file note.txt
b = map a "q" --cap 0' "--cap 는 1 이상의 정수: 0"
vcheck nopt 'a = file note.txt
b = map a "q" --bogus 1' "알 수 없는 노드 옵션 --bogus"
vcheck noval 'a = file note.txt
b = map a "q" --cap' "--cap 에 값이 필요합니다"
vcheck apmap 'a = file note.txt
b = map a "q" --allow-partial' "--allow-partial 은 reduce 전용"
vcheck hangul '한글 = file note.txt' "id 는 영문·숫자·_ 만"
vcheck fwd 'a = reduce b "q"
b = file note.txt' "전방 참조·순환은 안 된다"
vcheck cycle 'a = reduce a "q"' "전방 참조·순환은 안 된다"
run "$G" plan "$spec" --cap; has "graph 검증: 최상위 옵션 값 없음(#24)" "--cap 에 값이 필요합니다" "$ERR"
run "$G" plan "$spec" --cap=abc; has "graph 검증: --cap=abc" "1 이상의 정수" "$ERR"
run "$G" plan "$spec" --cap=2 --models p/m1; check "graph 검증: --k=v 형식" "$RC" 0
run "$G" plan "$spec" --bogus --models p/m1; has "graph 검증: 모르는 최상위 플래그" "unknown flag --bogus" "$ERR"
run "$G" plan -- "$spec" --models p/m1; has "graph 검증: '--' 뒤는 전부 위치 인자(2개라서 거절)" "위치 인자는 spec 파일 하나만" "$ERR"
run FAKE_FAIL_SEND='*' "$G" run "$spec" --work "${gw}f" --models p/m1 --run-id t4
check "graph 전부 실패: exit 1" "$RC" 1; has "graph 전부 실패: 7개 보고(3+2 워커 + 건너뛴 노드 2)" "실패 7개" "$OUT"
check "graph 전부 실패: 입력이 전부 없는 reduce 는 워커를 안 띄움(지어낸 결과 없음, 이슈 #11)" "$(( $(prompts_prefix_n ses_gt4_mid_) + $(prompts_prefix_n ses_gt4_final_) ))" 0
has "graph 전부 실패: 불완전 경고 배너" "⚠ 실패 7개로 불완전" "$OUT"
has "graph 전부 실패: 건너뜀 사유" "입력 3/3개 없음(상위 워커 실패) — reduce 워커 2개를 띄우지 않음" "$ERR"
check "graph 전부 실패: 세션 정리됨" "$(sess_prefix_n ses_gt4_)" 0
printf 'big = file big.txt\nm = map big "q"\n' >"$work/big.spec"
run "$G" run "$work/big.spec" --work "${gw}b" --models p/m1
check "graph: 60KB 초과 항목은 거절(exit 1)" "$RC" 1; has "graph: 거절 사유" "항목이 너무 큼" "$ERR"
printf 'x = map nope "q"\n' >"$work/bad.spec"
run "$G" run "$work/bad.spec" --models p/m1
check "graph: 정의 안 된 입력 노드 → exit 1" "$RC" 1; has "graph: 사유" "정의되지 않았다" "$ERR"
printf 'a = reduce b "q"\nb = file note.txt\n' >"$work/cycle.spec"
run "$G" plan "$work/cycle.spec" --models p/m1
check "graph: 입력이 뒤에 정의된 순서(전방 참조) 거절" "$RC" 1

# 12) 세션 추출 본문(INFO_AWK — 로딩 교착 표기, #51) 유닛은 selftest_unit.sh 로 옮겼다(모델 호출 없는 본문 테스트끼리 모은다).
echo "---- swarm unit: pass=$PASS fail=$FAIL"
[ "${KEEP:-0}" = 1 ] || rm -rf "$work"
[ "$FAIL" -eq 0 ]
