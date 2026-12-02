#!/usr/bin/env bash
# team.sh — OpenCode 멀티세션/서브에이전트 헬퍼 (`opencode api` 래퍼)
# 검증 환경: OpenCode v2.4.3 (2026-12). 서버 HTTP API 가 바뀌면 깨질 수 있다.
# https://github.com/pinion05/opencode-team   (회귀 테스트: scripts/selftest.sh)
set -euo pipefail

usage() {
  cat <<'EOF'
usage: team.sh <command> [args]
  new      <제목> [--agent general|explore|build|plan] [--model provider/model[#variant]]
                      [--parent ses_...] [--id ses_...] [--cwd dir]      세션 생성 → id 출력
  send     <ses_id> "<텍스트>" [--queue] [--no-resume] [--id msg_...]      메시지 전송 (기본 steer, 즉시 반환; --id 있으면 무응답 시 1회 재시도)
  notify   <ses_id> "<텍스트>" [--label "짧은라벨"] [--no-resume]            synthetic 통지 (사용자가 안 친 user-role 메시지)
  say      <ses_id> "<텍스트>" [--timeout 180] [--queue]                    send + wait + 응답 출력 (동기 질의; --queue 는 현재 실행이 끝난 뒤)
  wait     <ses_id> [--timeout 180]                                          idle 될 때까지 블록 → running/idle
  read     <ses_id> [--last N] [--all] [--tools]                             응답 읽기 (기본: 마지막 assistant 텍스트)
  inbox    <ses_id>                                                           아직 전달 안 된 항목
  cancel   <ses_id> <msg_id>                                                  inbox 항목 취소
  ls       [--parent ses_...] [--roots] [--search 텍스트] [--limit N]        자식(기본: 내 자식, 세션 밖이면 루트) 목록
  whoami                                                                내 세션 id + 부모 id
  siblings                                                              같은 부모를 둔 다른 세션 (서브에이전트용)
  info     [ses_id]                                                      id·parent·제목·모델·실행상태·마지막 실행 결과
  jobs     [ses_id]                                                      백그라운드 잡 (ses_id 주면 자식까지)
  stop     <ses_id> [--force]                                            실행 중단 (자기 자신은 --force 필요)
  kill     <ses_id> [--force]                                            세션 삭제(자식까지) (자기 자신은 --force 필요)
  model    [swarm|test|variant|free|worker|all] [N]                        model.config 의 모델 값 (N 번째: `model swarm 2`)
EOF
  exit 1
}

# 에러 출력 + exit 1. 메시지가 비면(업스트림 에러가 이미 출력된 경우) 조용히 종료.
err() { [ -n "${1:-}" ] && echo "[team.sh] $*" >&2; exit 1; }

# opencode 바이너리 해소: PATH 가 깨져도(~/.opencode/bin 누락, 실측 사고) 절대경로로 찾는다
OC_BIN="${OC_BIN:-$(command -v opencode || true)}"
[ -n "$OC_BIN" ] || for c in "$HOME/.opencode/bin/opencode" "$HOME/.local/bin/opencode" /usr/local/bin/opencode; do
  [ -x "$c" ] && OC_BIN="$c" && break
done
[ -n "$OC_BIN" ] || { echo "[team.sh] opencode 바이너리를 못 찾음 (PATH, ~/.opencode/bin)" >&2; exit 1; }
# 부모가 --standalone/--stdio 로 돌면 `opencode api` 가 사설 서비스 포트 충돌로 실패한다 — OC_BIN 을 래퍼로 바꾸는 대신
# TEAM_API_FLAGS 로 `api` 뒤에 플래그를 붙인다(예: TEAM_API_FLAGS=--standalone). 이슈 #50
API_FLAGS=(${TEAM_API_FLAGS:-})
# 응답 파싱은 전부 python3 다. 없으면 조용히 빈 값이 되어 say 재전송 같은 2차 사고가 난다(이슈 #7) — 시작에서 명확히 끊는다.
PY="${TEAM_PYTHON:-python3}"
command -v "$PY" >/dev/null 2>&1 || { echo "[team.sh] python3 가 필요합니다(응답 파싱) — 설치하거나 TEAM_PYTHON 으로 경로를 지정하세요: $PY" >&2; exit 1; }

# 모델 설정: 스킬 폴더의 model.config 가 유일한 지정 지점. 없으면 model.config.example (model 명령에서만 안내).
SKILL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cfg_load_silent() {   # model.config 만 (없으면 아무것도 안 함)
  [ -f "$SKILL_DIR/model.config" ] || return 0
  [ -z "${_CFG_SILENT:-}" ] || return 0; _CFG_SILENT=1
  set +u; . "$SKILL_DIR/model.config"; set -u
}
cfg_load() {
  [ -z "${_CFG_LOADED:-}" ] || return 0; _CFG_LOADED=1
  if [ -f "$SKILL_DIR/model.config" ]; then set +u; . "$SKILL_DIR/model.config"; set -u
  elif [ -f "$SKILL_DIR/model.config.example" ]; then set +u; . "$SKILL_DIR/model.config.example"; set -u
    [ -n "${TEAM_QUIET:-}" ] || echo "[team.sh] model.config 가 없어 model.config.example 값을 씁니다 - cp model.config.example model.config 후 편집하세요" >&2
  fi
}

# opencode api 래퍼: HTTP/CLI 에러를 한 줄 메시지로 바꾼다. 본문은 stdout. TEAM_TIMEOUT(기본 30s) 초과 시 중단.
api_try() {  # api 와 같지만 종료하지 않고 반환: 124=응답 없음, 1=에러(사유는 stderr 에 출력), 0=성공
  local out rc=0
  out="$(timeout "${TEAM_TIMEOUT:-30}" "$OC_BIN" api ${API_FLAGS[@]+"${API_FLAGS[@]}"} "$@" 2>&1)" || rc=$?
  if [ "$rc" -eq 124 ]; then echo "[team.sh] opencode api ${1:-} 응답 없음(${TEAM_TIMEOUT:-30}s)" >&2; return 124; fi
  if [ "$rc" -ne 0 ] || printf '%s\n' "$out" | grep -q '^HTTP [0-9]'; then
    echo "[team.sh] opencode api ${1:-} 실패: $(printf '%s\n' "$out" | tr '\n' ' ' | cut -c1-240)" >&2; return 1
  fi
  printf '%s\n' "$out"
}
api() {
  local rc=0; api_try "$@" || rc=$?
  [ "$rc" -ne 124 ] || err "opencode api ${1:-} 응답 없음(${TEAM_TIMEOUT:-30}s) — 세션 상태를 team.sh info 로 확인"
  [ "$rc" -eq 0 ] || exit 1
}

# 파이프 리더: pyin '<python 본문>' [args...] — stdin JSON 으로 본문 실행. 빈 입력이면 조용히 1.
pyin() {
  "$PY" -c 'import io, sys
body, args = sys.argv[1], sys.argv[2:]
raw = sys.stdin.read()
if not raw.strip():
    sys.exit(1)
sys.stdin = io.StringIO(raw)
sys.argv = [sys.argv[0]] + args
exec(body)' "$1" "${@:2}"
}

# 객체 조립: "key=value" 인자들을 JSON 객체로. 값이 프로세스별 무작위 토큰($JMARK)으로 시작하면 원본 JSON.
#   예전엔 고정 접두사 "@json:" 이라 그걸로 시작하는 사용자 텍스트가 객체로 변조됐다(이슈 #30). 사용자 텍스트는 항상 문자열로 간다.
JMARK="@json:$(head -c 6 /dev/urandom | od -An -tx1 | tr -d ' \n'):"
jobj() {
  JMARK="$JMARK" "$PY" - "$@" <<'PY'
import json, os, sys
out = {}
mark = os.environ["JMARK"]
for a in sys.argv[1:]:
    if not a:
        continue
    k, _, v = a.partition("=")
    out[k] = json.loads(v[len(mark):]) if v.startswith(mark) else v
print(json.dumps(out, ensure_ascii=False))
PY
}

# 플래그 파서: POS=위치 인자, OPTS[--x]=값 (값 없는 플래그는 1). '--k=v' 형식과 옵션 종결자 '--'(이후는 전부 위치 인자)를 지원.
#   parse_flags "값없는플래그 나열" "값플래그 나열" "$@" — 값 플래그 목록에 없는 --x 는 에러(조용히 버리지 않는다, 이슈 #27).
POS=(); declare -A OPTS=()
parse_flags() {  # parse_flags "<bools>" "<vals>" "$@"
  local bools=" $1 " vals=" $2 " k v end=0; shift 2
  while [ $# -gt 0 ]; do
    if [ "$1" = "--" ] && [ "$end" = 0 ]; then end=1; shift; continue; fi
    if [ "$end" = 0 ] && [[ "$1" == --* ]]; then
      k="${1%%=*}"
      if [[ "$1" == *=* ]]; then   # --k=v: 값은 '=' 뒤만 본다 — 다음 토큰을 값으로 삼키지 않는다(이슈 #48)
        v="${1#*=}"
        [ -n "$v" ] || err "$k 에 값이 필요합니다(--k= 처럼 비울 수 없다)"
        if [[ "$bools" == *" $k "* ]]; then err "$k 는 값 없는 플래그다 — 값을 줄 수 없다(이슈 #47)"
        elif [[ "$vals" == *" $k "* ]]; then OPTS["$k"]="$v"; shift; continue
        else err "unknown flag $k"; fi
      fi
      if [[ "$bools" == *" $k "* ]]; then OPTS["$k"]=1; shift; continue; fi
      if [[ "$vals" == *" $k "* ]]; then
        [ $# -ge 2 ] && [ -n "${2:-}" ] || err "$k 에 값이 필요합니다"
        # 공백 형태의 값이 다음 플래그를 삼키면 그 플래그가 조용히 사라진다(이슈 #49: notify --label --no-resume → resume).
        # '-' 로 시작하는 값은 --k=-x 처럼 '=' 형태로만 받는다(표준 getopt 동작).
        if [[ "${2:-}" == --?* ]]; then err "$k 에 값이 필요합니다 — '$2' 는 플래그로 보입니다. '-' 로 시작하는 값이면 $k=$2 형태로 주세요"; fi
        OPTS["$k"]="$2"; shift 2; continue
      fi
      err "unknown flag $k"
    fi
    POS+=("$1"); shift
  done
}
argc() {  # argc <최소> <최대> — 초과 위치 인자는 조용히 버리지 않는다(이슈 #27)
  [ ${#POS[@]} -ge "$1" ] && [ ${#POS[@]} -le "$2" ] || err "위치 인자는 $1~$2 개인데 ${#POS[@]}개가 왔다 — 텍스트가 '-' 로 시작하면 앞에 -- 를 붙이세요"
}

# wait_idle <sid> <timeout> → 0: idle 도달, 124: 타임아웃(아직 실행 중)
wait_idle() {
  local sid="$1" to="$2" rc=0
  timeout "$to" "$OC_BIN" api ${API_FLAGS[@]+"${API_FLAGS[@]}"} experimental.session.wait --param "sessionID=$sid" >/dev/null 2>&1 || rc=$?
  [ "$rc" -eq 0 ] || [ "$rc" -eq 124 ] || err "experimental.session.wait 실패 (세션 id 확인): $sid"
  return $rc
}

# --model provider/model[#variant] → 검증된 Model.Ref JSON
model_json() {
  local m="$1" p id v="" out src
  [[ "$m" == */* ]] || err "--model 은 provider/model[#variant] 형식: $m"
  p="${m%%/*}"; id="${m#*/}"
  if [[ "$id" == *"#"* ]]; then v="${id#*#}"; id="${id%%#*}"; fi
  src="$(api_try model.list)" || err "model.list 실패 — 모델 검증을 못 했습니다: $src"
  [ "$(printf '%s' "$src" | "$PY" -c 'import json,sys; print(len(json.load(sys.stdin).get("data", [])))' 2>/dev/null)" != 0 ] || {
    # model.list 가 비는 환경이 있다(#50: --standalone/stdio 서버). 단발 조회를 믿지 않고 CLI(oc models) 목록으로 검증한다.
    local cli; cli="$(timeout "${TEAM_TIMEOUT:-30}" "$OC_BIN" models ${API_FLAGS[@]+"${API_FLAGS[@]}"} 2>/dev/null || true)"
    [ -n "$cli" ] || err "--model: model.list 가 비어 있고 opencode models 도 응답 없음 — 서버 모드(--standalone/서비스 상태) 확인 후 다시 시도하세요"
    printf '%s\n' "$cli" | grep -qxF -- "$p/$id" || {
      if printf '%s\n' "$cli" | grep -qF -- "$p/"; then
        err "--model: $p/$id 없음 — opencode models 의 이 provider 모델: $(printf '%s\n' "$cli" | grep -o "^$p/[^[:space:]]*" | sed "s|^$p/||" | head -30 | tr '\n' ' ')"
      fi
      err "--model: provider 없음: $p (model.list 가 비어 opencode models 기준으로 검증했다)"
    }
    if [ -n "$v" ]; then [[ "$v" == low || "$v" == high ]] || err "--model: variant #$v 는 확인할 수 없습니다(model.list 가 빔)" ; print -r -- "{\"providerID\": \"$p\", \"id\": \"$id\", \"variant\": \"$v\"}"
    else printf '{"providerID": "%s", "id": "%s"}' "$p" "$id"; fi
    return 0
  }
  out="$(printf '%s' "$src" | pyin '
import json, sys
p, i, v = sys.argv[1:4]
data = json.load(sys.stdin).get("data", [])
same = [x for x in data if x.get("providerID") == p]
hit = [x for x in same if i in (x.get("id"), x.get("modelID"))]
if not hit:
    if not same:
        sys.exit("--model: provider 없음: %s" % p)
    ids = sorted({m for x in same for m in (x.get("id"), x.get("modelID")) if m})
    sys.exit("--model: %s/%s 없음 — 이 provider 의 모델: %s" % (p, i, ", ".join(ids[:30])))
if v:
    vs = [x.get("id") for x in (hit[0].get("variants") or [])]
    if v not in vs:
        sys.exit("--model: variant #%s 없음 (가능: %s)" % (v, vs))
    print(json.dumps({"providerID": p, "id": i, "variant": v}))
else:
    print(json.dumps({"providerID": p, "id": i}))
' "$p" "$id" "$v" 2>&1)" || err "$out"
  printf '%s' "$out"
}

validate_agent() {
  local out rc=0
  out="$(api agent.list | pyin '
import json, sys
ids = [a["id"] for a in json.load(sys.stdin).get("data", [])]
if sys.argv[1] not in ids:
    sys.exit("agent 없음: %s (가능: %s)" % (sys.argv[1], ", ".join(ids)))
' "$1" 2>&1)" || rc=$?
  [ "$rc" -eq 0 ] && return 0
  # 빈 목록은 환경 탓인 경우가 많다(#55: --standalone/stdio 서버는 agent.list 가 항상 0) — 거절 대신 경고하고 생성한다.
  if api agent.list | "$PY" -c 'import json,sys; sys.exit(0 if not json.load(sys.stdin).get("data") else 1)' 2>/dev/null; then
    echo "[team.sh] agent.list 가 비어 있어 --agent 검증을 건너뜁니다 — 이 서버 모드에서는 장기 서버(opencode serve)·agents 설정을 확인하세요" >&2; return 0
  fi
  err "$out"
}

# 세션 id 위치 인자 검증 (빈 값 또는 ses_ 접두 아님). 한 줄 함수로 쓰면 bash 파서가 깨지므로(실측) 여러 줄로.
guard_sid() {
  case "$1" in
    ses_*) return 0 ;;
  esac
  err "session id required (ses_...), got: [$1]"
}
guard_self() {  # $1 = 대상 세션 id
  if [ "$1" = "${OPENCODE_SESSION_ID:-}" ] && [ -z "${OPTS[--force]:-}" ]; then
    err "자기 자신($1)에게는 쓸 수 없습니다 — 현재 실행이 끊깁니다. 정 필요하면 --force"
  fi
}

SESSIONS_PY='
import json, sys
me = sys.argv[1]
for s in json.load(sys.stdin).get("data", []):
    if s.get("id") == me:
        continue
    t = s.get("time", {})
    b, i = t.get("busy"), t.get("idle")
    st = "running" if (b and (not i or b > i)) else "idle"
    m = s.get("model") or {}
    mid = (m.get("providerID") or "") + "/" + (m.get("id") or "")
    print("%-36s %-8s %-28s %s" % (s.get("id"), st, mid, (s.get("title") or "")[:60]))
'

# 앵커 메시지($1) 이후의 메시지에서 추출. exit 0: assistant 텍스트 · 1: 실행 실패(사유 출력) · 2: 중단 · 3: 텍스트 없음
SAY_PY='
import json, sys
def vis(t):  # 보이지 않는 문자(폭 없는 공백·BOM)만 있는 답은 텍스트가 아니다
    for c in "\u200b\u200c\u200d\ufeff\u2060":
        t = (t or "").replace(c, "")
    return bool(t.strip())
anchor, t0 = sys.argv[1], int(sys.argv[2])
ms = sorted(json.load(sys.stdin).get("data", []), key=lambda m: m.get("time", {}).get("created", 0))
if anchor and any(m.get("id") == anchor for m in ms):
    ms = ms[[m.get("id") for m in ms].index(anchor) + 1:]
else:
    ms = [m for m in ms if m.get("time", {}).get("created", 0) >= t0]
texts, idle = [], None
for m in ms:
    if m.get("type") == "assistant":
        texts += [p["text"].strip() for p in m.get("content", []) if p.get("type") == "text" and vis(p.get("text"))]
    elif m.get("type") == "idle":
        idle = m
if texts:
    print("\n".join(texts)); sys.exit(0)
if idle and idle.get("outcome") == "failed":
    e = idle.get("error") or {}
    print("run failed: %s: %s" % (e.get("type"), e.get("message"))); sys.exit(1)
if idle and idle.get("outcome") == "interrupted":
    print("run interrupted"); sys.exit(2)
sys.exit(3)
'

READ_PY='
import json, sys
def vis(t):  # 보이지 않는 문자(폭 없는 공백·BOM)만 있는 답은 텍스트가 아니다
    for c in "\u200b\u200c\u200d\ufeff\u2060":
        t = (t or "").replace(c, "")
    return bool(t.strip())
mode, last, tools = sys.argv[1], int(sys.argv[2]), sys.argv[3] == "1"
ms = sorted(json.load(sys.stdin).get("data", []), key=lambda m: m.get("time", {}).get("created", 0))
out, idle = [], None
for m in ms:
    t = m.get("type")
    if t == "user":
        out.append(("user", m.get("text", "")))
    elif t == "assistant":
        parts = []
        for p in m.get("content", []):
            if p.get("type") == "text" and vis(p.get("text")):
                parts.append(p["text"].strip())
            elif tools and p.get("type") == "tool":
                st = p.get("state", {})
                parts.append("  [tool %s] %s" % (p.get("name") or p.get("tool"), json.dumps(st.get("input"), ensure_ascii=False)[:160]))   # 필드는 name (구버전은 tool)
        if parts:
            out.append(("assistant", "\n".join(parts)))
    elif t == "idle":
        idle = m
if mode == "all":
    for role, text in out:
        print("--- %s\n%s" % (role, text))
else:
    for role, text in [o for o in out if o[0] == "assistant"][-last:]:
        print("--- %s\n%s" % (role, text))
if idle and idle.get("outcome") != "succeeded":
    e = idle.get("error") or {}
    print("[last run: %s%s]" % (idle.get("outcome"), (" — %s: %s" % (e.get("type"), e.get("message"))) if e else ""))
'

INFO_PY='
import json, sys
d = json.load(sys.stdin)["data"]
t = d.get("time", {})
b, i = t.get("busy"), t.get("idle")
st = "running" if (b and (not i or b > i)) else "idle"
m = d.get("model") or {}
print("id     :", d.get("id"))
print("parent :", d.get("parentID"))
print("title  :", d.get("title"))
print("agent  :", d.get("agent"), "| model:", (m.get("providerID") or "") + "/" + (m.get("id") or ""), "| variant:", m.get("variant"))
print("cwd    :", (d.get("location") or {}).get("directory"))
print("state  :", "loading(busy·tokens 0 — 교착 가능, #51)" if (b and (not i or b > i) and not d.get("tokens", {}).get("input")) else st)
print("tokens :", json.dumps(d.get("tokens")))
'

cmd="${1:-}"; [ -n "$cmd" ] || usage; shift

case "$cmd" in
  new)
    parse_flags "" "--agent --model --parent --id --cwd" "$@"; argc 1 1
    [ ${#POS[@]} -ge 1 ] && [ -n "${POS[0]}" ] || err "usage: new <제목> [--agent A] [--model provider/model] [--parent ses_] [--id ses_] [--cwd dir]"
    id="${OPTS[--id]:-}"
    [ -z "$id" ] || [[ "$id" == ses_* ]] || err "--id 는 ses_ 로 시작해야 합니다: $id"
    validate_agent "${OPTS[--agent]:-general}"
    b=("title=${POS[0]}" "agent=${OPTS[--agent]:-general}")
    if [ -n "${OPTS[--model]:-}" ]; then b+=("model=${JMARK}$(model_json "${OPTS[--model]}")")
    else cfg_load_silent; [ -z "${WORKER_MODEL:-}" ] || b+=("model=${JMARK}$(model_json "$WORKER_MODEL")"); fi
    [ -z "${OPTS[--parent]:-}" ] || b+=("parentID=${OPTS[--parent]}")
    [ -z "$id" ] || b+=("id=$id")
    if [ -n "${OPTS[--cwd]:-}" ]; then
      cw="${OPTS[--cwd]/#\~/$HOME}"   # ~ 확장. 상대경로는 현재 디렉터리 기준
      d="$(realpath -e -- "$cw" 2>/dev/null)" || err "--cwd: 디렉터리 없음: ${OPTS[--cwd]}"
      [ -d "$d" ] || err "--cwd: 디렉터리가 아님: $d"
      b+=("location=${JMARK}$("$PY" -c 'import json,sys; print(json.dumps({"directory": sys.argv[1]}))' "$d")")
      # agent.list 는 호출자 cwd 기준이라 --cwd 의 에이전트를 못 본다 — 로케이션을 실어 보낸다(이슈 #50).
      alc=0; agout="$(AGENT_LOC="$d" api agent.list --param "location[directory]=$d" | pyin '
import json, os, sys
ids = [a["id"] for a in json.load(sys.stdin).get("data", [])]
if not ids:   # 빈 목록(파라미터 무시·로케이션 미등록) — 검증하지 않는다(원래 validate_agent 결과를 믿음)
    sys.exit(4)
if sys.argv[1] not in ids:
    sys.exit("--agent: %s 가 --cwd(%s) 의 에이전트 목록에 없습니다 (가능: %s)" % (sys.argv[1], sys.argv[2], ", ".join(ids)))
' "${OPTS[--agent]:-general}" "$d")" || alc=$?
      [ "$alc" -eq 0 ] || [ "$alc" -eq 4 ] || err "$agout"
    fi
    body="$(jobj "${b[@]}")" || err "요청 본문 조립 실패"   # 실패를 삼키면 -d "" 로 요청이 나간다(이슈 #30)
    api session.create -d "$body" | pyin 'import json, sys; print(json.load(sys.stdin)["data"]["id"])'
    ;;

  send)
    parse_flags "--queue --no-resume" "--id" "$@"; argc 2 2
    [ ${#POS[@]} -ge 2 ] && [ -n "${POS[1]}" ] || err "usage: send <ses_id> \"<텍스트>\" [--queue] [--no-resume] [--id msg_]"
    guard_sid "${POS[0]}"
    b=("text=${POS[1]}")
    [ -z "${OPTS[--queue]:-}" ] || b+=("delivery=queue")
    [ -z "${OPTS[--no-resume]:-}" ] || b+=("resume=${JMARK}false")
    [ -z "${OPTS[--id]:-}" ] || b+=("id=${OPTS[--id]}")
    body="$(jobj "${b[@]}")" || err "요청 본문 조립 실패"
    # 응답 없음(30s)은 일과성 서버 정체가 많다(실측 2026-12-02: 같은 요청의 재전송이 0.2초에 성공).
    # 재시도는 메시지 중복이 없는 --id 가 있을 때만 1회(TEAM_SEND_RETRY 로 횟수, 0=끔). --id 없이는 첫 실패로 종료.
    [[ "${TEAM_SEND_RETRY:-1}" =~ ^[0-9]+$ ]] || err "TEAM_SEND_RETRY 는 0 이상의 정수"
    tries=1; [ -z "${OPTS[--id]:-}" ] || tries=$(( ${TEAM_SEND_RETRY:-1} + 1 ))
    n=0
    while :; do
      n=$((n+1)); rc=0; out="$(api_try session.prompt --param "sessionID=${POS[0]}" -d "$body")" || rc=$?
      [ "$rc" -eq 124 ] || break
      [ "$n" -lt "$tries" ] || err "opencode api session.prompt 응답 없음(${TEAM_TIMEOUT:-30}s) ×$n — team.sh info ${POS[0]} 로 확인한 뒤 같은 --id 로 재전송하세요(메시지 중복 없음)"
      echo "[team.sh] 응답 없음 — 재시도 $n/$((tries-1))" >&2
    done
    [ "$rc" -eq 0 ] || exit 1   # api_try 가 사유를 출력했다
    printf '%s\n' "$out" | pyin 'import json, sys; d = json.load(sys.stdin)["data"]; print(d["id"], d["delivery"])'
    ;;

  notify)
    parse_flags "--no-resume" "--label" "$@"; argc 2 2
    [ ${#POS[@]} -ge 2 ] && [ -n "${POS[1]}" ] || err "usage: notify <ses_id> \"<텍스트>\" [--label 라벨] [--no-resume]"
    guard_sid "${POS[0]}"
    b=("text=${POS[1]}")
    [ -z "${OPTS[--label]:-}" ] || b+=("description=${OPTS[--label]}")
    [ -z "${OPTS[--no-resume]:-}" ] || b+=("resume=${JMARK}false")
    body="$(jobj "${b[@]}")" || err "요청 본문 조립 실패"
    api session.synthetic --param "sessionID=${POS[0]}" -d "$body" \
      | pyin 'import json, sys; print(json.load(sys.stdin)["data"]["id"])'
    ;;

  say)
    parse_flags "--queue" "--timeout" "$@"; argc 2 2
    [ ${#POS[@]} -ge 2 ] && [ -n "${POS[1]}" ] || err "usage: say <ses_id> \"<텍스트>\" [--timeout N] [--queue]"
    guard_sid "${POS[0]}"
    sid="${POS[0]}"; to="${OPTS[--timeout]:-180}"
    [[ "$to" =~ ^[1-9][0-9]*$ ]] || err "--timeout 은 1 이상의 정수(초): $to"
    # --queue 는 "현재 실행이 끝난 뒤" 전달이다 — 실행 중인 사이에 앵커를 잡으면 직전 실행의 응답까지 새 답으로 출력된다(이슈 #33).
    if [ -n "${OPTS[--queue]:-}" ]; then rc0=0; wait_idle "$sid" "$to" || rc0=$?
      [ "$rc0" -eq 0 ] || { echo "[team.sh] 아직 실행 중입니다 (timeout ${to}s) — --queue 는 현재 실행이 끝난 뒤 보냅니다" >&2; exit 124; }; fi
    t0=$(( $(date +%s%3N) - 500 ))
    # 앵커: 보내기 직전의 마지막 메시지 id. 이 뒤의 assistant 텍스트만 출력한다(직전 응답 재출력 방지).
    anchor="$(api session.message.list --param "sessionID=$sid" --param "order=desc" --param "limit=1" \
      | pyin 'import json, sys; d = json.load(sys.stdin).get("data", []); print(d[0].get("id") if d else "")')"
    try=0; maxtry="${TEAM_FREE_RETRY:-2}"
    while :; do
    "$0" send "$sid" "${POS[1]}" $( [ -n "${OPTS[--queue]:-}" ] && echo --queue ) >/dev/null
    rc=0; wait_idle "$sid" "$to" || rc=$?
    res=0; out="$(api session.message.list --param "sessionID=$sid" --param "limit=200" | pyin "$SAY_PY" "$anchor" "$t0")" || res=$?
    # 사용 한도(free-limit / quota)는 잠시 후 풀린다 — 대기 후 재전송(새 메시지). TEAM_FREE_RETRY=0 이면 끔.
    if [ $res -eq 1 ] && [[ "$out" == *"provider.free-limit"* || "$out" == *"provider.quota"* ]] && [ "$maxtry" -gt "$try" ]; then
      try=$((try+1)); echo "[team.sh] 사용 한도 — ${TEAM_FREE_WAIT:-20}s 후 재시도 $try/$maxtry" >&2; sleep "${TEAM_FREE_WAIT:-20}"; continue
    fi
    break
    done
    if [ $res -eq 0 ]; then printf '%s\n' "$out"
    elif [ $res -eq 3 ] && [ $rc -eq 0 ]; then err "응답 텍스트가 없습니다 (도구 호출만 하고 끝났거나 아직 실행 중). team.sh info $sid · team.sh read $sid --all"
    elif [ $res -eq 3 ]; then :
    else err "${out:-응답을 읽지 못했습니다 — 세션 상태를 team.sh info $sid · team.sh read $sid --all 로 확인}"; fi
    [ $rc -eq 0 ] || { echo "[team.sh] 아직 실행 중입니다 (timeout ${to}s)" >&2; exit 124; }
    ;;

  wait)
    parse_flags "" "--timeout" "$@"; argc 1 1
    [ ${#POS[@]} -ge 1 ] || err "usage: wait <ses_id> [--timeout N]"
    guard_sid "${POS[0]}"
    sid="${POS[0]}"; to="${OPTS[--timeout]:-180}"
    [[ "$to" =~ ^[1-9][0-9]*$ ]] || err "--timeout 은 1 이상의 정수(초): $to"
    rc=0; wait_idle "$sid" "$to" || rc=$?
    api session.get --param "sessionID=$sid" | pyin '
import json, sys
d = json.load(sys.stdin)["data"]
t = d.get("time", {})
b, i = t.get("busy"), t.get("idle")
print("running" if (b and (not i or b > i)) else "idle")
'
    [ $rc -eq 0 ] || { echo "[team.sh] timeout after ${to}s" >&2; exit 124; }
    ;;

  read)
    parse_flags "--all --tools" "--last" "$@"; argc 1 1
    [ ${#POS[@]} -ge 1 ] || err "usage: read <ses_id> [--last N] [--all] [--tools]"
    guard_sid "${POS[0]}"
    last="${OPTS[--last]:-1}"
    [[ "$last" =~ ^[1-9][0-9]*$ ]] || err "--last 는 1 이상의 정수: $last"
    api session.message.list --param "sessionID=${POS[0]}" --param "limit=200" \
      | pyin "$READ_PY" "$([ -n "${OPTS[--all]:-}" ] && echo all || echo last)" "$last" "$([ -n "${OPTS[--tools]:-}" ] && echo 1 || echo 0)"
    ;;

  inbox)
    parse_flags "" "" "$@"; argc 1 1
    [ ${#POS[@]} -ge 1 ] || err "usage: inbox <ses_id>"
    guard_sid "${POS[0]}"
    api session.inbox.list --param "sessionID=${POS[0]}" | pyin '
import json, sys
for x in json.load(sys.stdin).get("data", []):
    p = x.get("payload") or {}
    txt = (p.get("text") or x.get("text") or "")[:80].replace("\n", " ")
    print(x["id"], x["type"], x.get("delivery"), "|", txt)
'
    ;;

  cancel)
    parse_flags "" "" "$@"; argc 2 2
    [ ${#POS[@]} -ge 2 ] || err "usage: cancel <ses_id> <msg_id>"
    guard_sid "${POS[0]}"
    api session.inbox.cancel --param "sessionID=${POS[0]}" --param "inboxID=${POS[1]}" >/dev/null && echo "cancelled ${POS[1]}"
    ;;

  ls)
    parse_flags "--roots" "--parent --search --limit" "$@"; argc 0 0
    if [ -n "${OPTS[--parent]:-}" ]; then parent="${OPTS[--parent]}"
    elif [ -n "${OPTS[--roots]:-}" ] || [ -z "${OPENCODE_SESSION_ID:-}" ]; then parent="null"
    else parent="$OPENCODE_SESSION_ID"; fi
    args=(--param "limit=${OPTS[--limit]:-50}" --param "parentID=$parent")
    [ -z "${OPTS[--search]:-}" ] || args+=(--param "search=${OPTS[--search]}")
    api session.list "${args[@]}" | pyin "$SESSIONS_PY" ""
    ;;

  whoami)
    parse_flags "" "" "$@"; argc 0 0
    sid="${OPENCODE_SESSION_ID:-}"
    [ -n "$sid" ] || err "OPENCODE_SESSION_ID 가 없습니다 — OpenCode 세션 안에서 실행하세요"
    api session.get --param "sessionID=$sid" | pyin '
import json, sys
d = json.load(sys.stdin)["data"]
print("me    :", d.get("id"))
print("parent:", d.get("parentID") or "(root session)")
print("title :", d.get("title"))
'
    ;;

  siblings)
    parse_flags "" "" "$@"; argc 0 0
    me="${OPENCODE_SESSION_ID:-}"
    [ -n "$me" ] || err "OPENCODE_SESSION_ID 가 없습니다 — OpenCode 세션 안에서 실행하세요"
    parent="$(api session.get --param "sessionID=$me" | pyin 'import json, sys; print(json.load(sys.stdin)["data"].get("parentID") or "")')"
    [ -n "$parent" ] || { echo "(root session — no siblings)"; exit 0; }
    api session.list --param "parentID=$parent" | pyin "$SESSIONS_PY" "$me"
    ;;

  info)
    parse_flags "" "" "$@"; argc 0 1
    sid="${POS[0]:-${OPENCODE_SESSION_ID:-}}"
    [ -n "$sid" ] || err "usage: info <ses_id>"
    guard_sid "$sid"
    api session.get --param "sessionID=$sid" | pyin "$INFO_PY"
    api session.message.list --param "sessionID=$sid" --param "type=idle" --param "limit=1" | pyin '
import json, sys
d = json.load(sys.stdin).get("data", [])
if d:
    m = d[0]; e = m.get("error") or {}
    print("last run:", m.get("outcome"), ("— %s: %s" % (e.get("type"), e.get("message"))) if e else "")
'
    ;;

  jobs)
    parse_flags "" "" "$@"; argc 0 1
    args=()
    [ -z "${POS[0]:-}" ] || { guard_sid "${POS[0]}"; args+=(--param "sessionID=${POS[0]}" --param "descendants=true"); }
    api experimental.job.list "${args[@]}" | pyin '
import json, sys
for j in json.load(sys.stdin).get("data", []):
    print("%-34s %-9s %-10s %-36s %s" % (str(j.get("id")), str(j.get("kind")), str(j.get("status")), str(j.get("sessionID")), str(j.get("title") or j.get("command") or "")[:70]))
'
    ;;

  stop)
    parse_flags "--force" "" "$@"; argc 1 1
    [ ${#POS[@]} -ge 1 ] || err "usage: stop <ses_id> [--force]"
    guard_sid "${POS[0]}"
    guard_self "${POS[0]}"
    ic="$(api session.interrupt --param "sessionID=${POS[0]}" -d '{}' 2>/dev/null)" || ic=''   # 실패 사유는 아래 세션 상태로 판단한다
    # 응답 shape 이 환경마다 다르다: {"interrupted":true} 평면(실측 2.4.3) 또는 {"data":{"interrupted":…}} 래핑. interrupted=false 만 실패로 본다.
    [ "$(printf '%s' "$ic" | "$PY" -c 'import json,sys; d = json.load(sys.stdin); d = d.get("data", d) if isinstance(d, dict) else {}; print("false" if isinstance(d, dict) and d.get("interrupted") is False else "ok")' 2>/dev/null)" != false ] \
      && { echo "interrupted"; exit 0; }
    # 로딩 중(assistant 0·tokens 0)에는 interrupt 가 "대상 없음"을 돌려준다 — 성공 exit 0 으로 보고하면 사용자가 중단됐다고 믿는다(#51).
    if api session.get --param "sessionID=${POS[0]}" | "$PY" -c 'import json,sys; t = json.load(sys.stdin)["data"].get("time", {}); sys.exit(0 if t.get("busy") and not t.get("idle") else 1)' 2>/dev/null; then
      [ -z "${OPTS[--force]:-}" ] || { api session.remove --param "sessionID=${POS[0]}" >/dev/null; echo "loading 교착 — kill(세션 삭제)로 중단: ${POS[0]}"; exit 0; }
      echo "[team.sh] 로딩 중이라 중단할 수 없습니다(interrupt 대상 없음) — team.sh kill ${POS[0]} 로 세션을 지우거나 서버를 재시작하세요" >&2; exit 1
    fi
    echo "[team.sh] 중단할 실행이 없습니다(세션 idle)" >&2; exit 1
    ;;

  kill)
    parse_flags "--force" "" "$@"; argc 1 1
    [ ${#POS[@]} -ge 1 ] || err "usage: kill <ses_id> [--force]"
    guard_sid "${POS[0]}"
    guard_self "${POS[0]}"
    api session.remove --param "sessionID=${POS[0]}" >/dev/null && echo "deleted ${POS[0]}"
    ;;

  model)
    parse_flags "" "" "$@"; argc 0 2
    cfg_load
    key="${POS[0]:-all}"; idx="${POS[1]:-}"
    case "$key" in
      swarm) v="${SWARM_MODELS:-}";;
      test|selftest) v="${SELFTEST_MODEL:-}";;
      variant) v="${VARIANT_MODEL:-}";;
      free) v="${FREE_MODELS:-}";;
      worker|default) v="${WORKER_MODEL:-}";;
      all)
        echo "config  : $([ -f "$SKILL_DIR/model.config" ] && echo "$SKILL_DIR/model.config" || echo "(model.config 없음 - example 값)")"
        echo "swarm   : ${SWARM_MODELS:-}"; echo "test    : ${SELFTEST_MODEL:-}"; echo "variant : ${VARIANT_MODEL:-}"
        echo "free    : ${FREE_MODELS:-}"; echo "worker  : ${WORKER_MODEL:-}"; exit 0;;
      *) err "usage: team.sh model [swarm|test|variant|free|worker|all] [N]";;
    esac
    if [ -n "$idx" ]; then
      [[ "$idx" =~ ^[1-9][0-9]*$ ]] || err "N 은 1 이상의 정수: $idx"
      set -- $v; [ $# -ge "$idx" ] || err "$key 모델이 $idx 개 미만입니다 ($# 개)"
      printf '%s\n' "${!idx}"
    else
      printf '%s\n' "$v"
    fi
    ;;

  *) usage;;
esac
