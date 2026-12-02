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
# 응답 파싱은 공용 JSON 라이브러리(scripts/json.sh → json.awk, POSIX awk)다 — python·jq·node 가 필요 없다. 빈 응답이면 조용히 1,
# 잘못된 JSON 이면 stderr 한 줄로 끊는다(이슈 #7: 전엔 파싱 실패가 조용히 빈 값이 되어 say 재전송 같은 2차 사고가 났다).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/json.sh"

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

# 파이프 리더는 json.sh 의 jget/jrun: stdin JSON 이 비면(공백만이면) 조용히 exit 1 — 업스트림 에러는 이미 stderr 에 나와 있다.
# jrun '<awk 로직>' 인자…: json.awk 가 파싱을 끝낸 뒤 로직의 BEGIN 이 트리(NV/NC/NN/jc1 등, 도우미는 json.awk 머리말)와 인자 A[1..] 를 읽는다.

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
  # 기동 직후 첫 model.list 가 잠깐 비는 구간이 있다(#59) — 1초로 바로 '없음'을 단정하지 않고 TEAM_FETCH_TRIES 회 재조회한다.
  local tries="${TEAM_FETCH_TRIES:-3}" n=0
  while :; do
    src="$(api_try model.list)" || err "model.list 실패 — 모델 검증을 못 했습니다: $src"
    n="$(printf '%s' "$src" | jcount .data 2>/dev/null)" || n=0   # model.list 의 data 가 비었나(없어도 0)
    [ "$n" != 0 ] || [ "$tries" -le 1 ] || { tries=$((tries - 1)); sleep 1; continue; }
    break
  done
  [ "$n" != 0 ] || {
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
  out="$(printf '%s' "$src" | jrun "$MODEL_AWK" "$p" "$id" "$v" 2>&1)" || err "$out"
  printf '%s' "$out"
}

validate_agent() {
  local out rc=0 tries="${TEAM_FETCH_TRIES:-3}"
  while :; do
    rc=0; out="$(api agent.list | jrun "$AGENT_AWK" "$1" 2>&1)" || rc=$?
    [ "$rc" -ne 4 ] || [ "$tries" -le 1 ] || { tries=$((tries - 1)); sleep 1; continue; }   # 기동 직후 빈 목록(#59) — 재조회
    break
  done
  [ "$rc" -eq 0 ] && return 0
  # 빈 목록은 환경 탓인 경우가 많다(#55: --standalone/stdio 서버는 agent.list 가 항상 0) — 거절 대신 경고하고 생성한다(AGENT_AWK 의 exit 4).
  [ "$rc" -eq 4 ] && { echo "[team.sh] agent.list 가 비어 있습니다(재조회 ${TEAM_FETCH_TRIES:-3}회) — --agent 검증을 건너뜁니다(기동 직후면 잠시 뒤 재시도)" >&2; return 0; }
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

# ── 응답 로직(awk). jrun "$X_AWK" 인자… : json.awk 가 stdin 을 파싱한 뒤 BEGIN 이 트리를 읽는다(텍스트를 두 번 인코딩하지 않는다).
#    트리/도우미: NV NC NN jc1(노드,키) pyget(.get 의 print 모양·None) sval(값 또는 기본값) truthy num jstate jser cut8 fmt stripws vis — json.awk 머리말.
#    유닛 테스트(selftest_unit.sh)가 아래 변수들을 team.sh 에서 그대로 뽑아 실행한다 — 형식 유지: NAME=' 로 시작해 홀로 있는 ' 줄로 끝난다.

# 세션 목록: 자기(me) 빼고 id·상태·모델·제목(60자)
SESSIONS_AWK='
BEGIN {
    me = A[1]
    d = jc1(ROOT, "data")
    if (d < 0 || NT[d] != "array") exit 0
    for (i = 1; i <= NN[d]; i++) {
        s = NC[d, i]; idn = jc1(s, "id")
        if (idn >= 0 && NT[idn] == "string" && NV[idn] == me) continue
        m = jc1(s, "model")
        printf "%s %s %s %s\n", fmt(pyget(idn), 36), fmt(jstate(s), 8), fmt(sval(jc1(m, "providerID"), "") "/" sval(jc1(m, "id"), ""), 28), cut8(sval(jc1(s, "title"), ""), 60)
    }
}
'

# 앵커 메시지(A[1]) 이후의 메시지에서 추출(A[2] = 보낸 시각 ms). exit 0: assistant 텍스트 · 1: 실행 실패(사유 출력) · 2: 중단 · 3: 텍스트 없음
SAY_AWK='
BEGIN {
    anchor = A[1]; t0 = A[2] + 0
    d = jc1(ROOT, "data"); n = 0
    if (d >= 0 && NT[d] == "array") for (i = 1; i <= NN[d]; i++) { m = NC[d, i]; n++; IDX[n] = m; KEY[n] = num(jc1(jc1(m, "time"), "created")) }   # created 없으면 0
    for (i = 2; i <= n; i++) { k = KEY[i]; v = IDX[i]; for (j = i - 1; j >= 1 && KEY[j] > k; j--) { KEY[j + 1] = KEY[j]; IDX[j + 1] = IDX[j] }; KEY[j + 1] = k; IDX[j + 1] = v }   # 안정 정렬(python sorted)
    found = 0; start = 1
    if (anchor != "") for (i = 1; i <= n; i++) if (sval(jc1(IDX[i], "id"), "") == anchor) { found = 1; start = i + 1; break }   # 앵커가 목록에 있으면 그 다음부터
    texts = 0; idle = -1
    for (i = start; i <= n; i++) {
        if (!found && !(KEY[i] >= t0)) continue   # 앵커가 없으면 보낸 시각 이후의 메시지만
        m = IDX[i]; tv = sval(jc1(m, "type"), "")
        if (tv == "assistant") {
            c = jc1(m, "content")
            if (c >= 0 && NT[c] == "array") for (p = 1; p <= NN[c]; p++) { part = NC[c, p]; if (sval(jc1(part, "type"), "") == "text") { tx = jc1(part, "text"); if (vis(sval(tx, ""))) TXT[++texts] = stripws(sval(tx, "")) } }
        } else if (tv == "idle") idle = m
    }
    if (texts) { out = TXT[1]; for (i = 2; i <= texts; i++) out = out "\n" TXT[i]; print out; exit 0 }
    if (idle >= 0 && sval(jc1(idle, "outcome"), "") == "failed") { e = jc1(idle, "error"); printf "run failed: %s: %s\n", pyget(jc1(e, "type")), pyget(jc1(e, "message")); exit 1 }
    if (idle >= 0 && sval(jc1(idle, "outcome"), "") == "interrupted") { print "run interrupted"; exit 2 }
    exit 3
}
'

# 대화 읽기: A[1] mode(last|all) · A[2] 마지막 N개 · A[3] 도구 포함(1/0)
READ_AWK='
function jmeta(st,   j) {   # state 의 metadata (json.awk 의 KI[] 키 캐시가 같은 모양 객체가 반복되면 어긋나 jc1 이 못 찾는다 — #58)
    if (st < 0 || NT[st] != "object") return -1
    for (j = 1; j <= NN[st]; j++) if (NK[st, j] == "metadata") return NC[st, j]   # sval() 은 문자열 원소에서 빈 값을 준다(mawk)
    return -1
}
BEGIN {
    mode = A[1]; last = A[2] + 0; tools = (A[3] == "1")
    d = jc1(ROOT, "data"); n = 0
    if (d >= 0 && NT[d] == "array") for (i = 1; i <= NN[d]; i++) { m = NC[d, i]; n++; IDX[n] = m; KEY[n] = num(jc1(jc1(m, "time"), "created")) }
    for (i = 2; i <= n; i++) { k = KEY[i]; v = IDX[i]; for (j = i - 1; j >= 1 && KEY[j] > k; j--) { KEY[j + 1] = KEY[j]; IDX[j + 1] = IDX[j] }; KEY[j + 1] = k; IDX[j + 1] = v }
    no = 0; idle = -1
    for (i = 1; i <= n; i++) {
        m = IDX[i]; tv = sval(jc1(m, "type"), "")
        if (tv == "user") { no++; ROLE[no] = "user"; TXT[no] = sval(jc1(m, "text"), "") }
        else if (tv == "assistant") {
            parts = 0; c = jc1(m, "content")
            if (c >= 0 && NT[c] == "array") for (p = 1; p <= NN[c]; p++) {
                part = NC[c, p]; pt = sval(jc1(part, "type"), "")
                if (pt == "text") { tx = jc1(part, "text"); if (vis(sval(tx, ""))) PARTS[++parts] = stripws(sval(tx, "")) }
                else if (tools && pt == "tool") {   # 필드는 name (구버전은 tool)
                    nm = jc1(part, "name"); if (!truthy(nm)) nm = jc1(part, "tool")
                    inp = jc1(jc1(part, "state"), "input")
                    ln = "  [tool " pyget(nm) "] " cut8(inp < 0 ? "null" : jser(inp), 160)   # json.dumps(input)[:160]
                    # 도구 출력(실패 여부·내용 첫 줄)도 보여준다 — 결과 없는 대화는 워커 실패를 감사할 수 없다(#58)
                    so = jmeta(jc1(part, "state")); ex = pyget(jc1(so, "exit")); sc = jc1(so, "status")
                    if (truthy(sc)) ln = ln " → " pyget(sc)
                    if (ex != "None") ln = ln " exit " ex
                    oc = jc1(jc1(part, "state"), "content"); yt = ""   # 출력 첫 텍스트 블록(끝의 "Exit code: N" 은 exit 필드로 이미 보인다)
                    if (oc >= 0 && NT[oc] == "array") for (y = 1; y <= NN[oc]; y++) { q = NC[oc, y]
                        if (sval(jc1(q, "type"), "") == "text" && vis(sval(jc1(q, "text"), ""))) { yt = sval(jc1(q, "text"), ""); break } }
                    if (vis(yt)) ln = ln ": " cut8(stripws(yt), 160)
                    PARTS[++parts] = ln
                }
            }
            if (parts) { no++; ROLE[no] = "assistant"; TXT[no] = PARTS[1]; for (p = 2; p <= parts; p++) TXT[no] = TXT[no] "\n" PARTS[p] }
        } else if (tv == "idle") idle = m
    }
    if (mode == "all") for (i = 1; i <= no; i++) printf "--- %s\n%s\n", ROLE[i], TXT[i]
    else { na = 0; for (i = 1; i <= no; i++) if (ROLE[i] == "assistant") AS[++na] = i; for (i = (na - last > 0 ? na - last : 0) + 1; i <= na; i++) printf "--- %s\n%s\n", ROLE[AS[i]], TXT[AS[i]] }
    if (idle >= 0 && sval(jc1(idle, "outcome"), "") != "succeeded") {
        e = jc1(idle, "error"); es = ""
        if (e >= 0 && NT[e] == "object" && NN[e] > 0) es = " — " pyget(jc1(e, "type")) ": " pyget(jc1(e, "message"))
        printf "[last run: %s%s]\n", pyget(jc1(idle, "outcome")), es
    }
}
'

# session.get .data → info 표시(로딩 교착 표기 #51)
INFO_AWK='
BEGIN {
    d = jc1(ROOT, "data"); m = jc1(d, "model"); tk = jc1(d, "tokens")
    printf "id     : %s\n", pyget(jc1(d, "id"))
    printf "parent : %s\n", pyget(jc1(d, "parentID"))
    printf "title  : %s\n", pyget(jc1(d, "title"))
    printf "agent  : %s | model: %s/%s | variant: %s\n", pyget(jc1(d, "agent")), sval(jc1(m, "providerID"), ""), sval(jc1(m, "id"), ""), pyget(jc1(m, "variant"))
    printf "cwd    : %s\n", pyget(jc1(jc1(d, "location"), "directory"))
    st = jstate(d)
    if (st == "running" && !truthy(jc1(tk, "input"))) st = "loading(busy·tokens 0 — 교착 가능, #51)"   # busy 인데 입력 토큰 0 = 한 번도 안 돈 로딩 상태
    printf "state  : %s\n", st
    printf "tokens : %s\n", (tk < 0 ? "null" : jser(tk))
}
'

# info 둘째 호출: 마지막 idle 이벤트(outcome·error). 없으면 아무것도 안 찍는다. python 의 print("last run:", outcome, "— …") 와 같은 간격
INFO_LAST_AWK='
BEGIN {
    d = jc1(ROOT, "data")
    if (d < 0 || NT[d] != "array" || NN[d] == 0) exit 0
    m = NC[d, 1]; e = jc1(m, "error"); es = ""
    if (e >= 0 && NT[e] == "object" && NN[e] > 0) es = "— " pyget(jc1(e, "type")) ": " pyget(jc1(e, "message"))
    printf "last run: %s %s\n", pyget(jc1(m, "outcome")), es
}
'

# model.list 에서 --model provider/id[#variant] 검증 → Model.Ref JSON. 사유는 stderr + exit 1
MODEL_AWK='
BEGIN {
    SQ = sprintf("%c", 39); p = A[1]; id = A[2]; v = A[3]; ok = 0
    d = jc1(ROOT, "data"); hit = -1; ns = 0; ni = 0
    if (d >= 0 && NT[d] == "array") for (i = 1; i <= NN[d]; i++) {
        x = NC[d, i]; pv = jc1(x, "providerID")
        if (!(pv >= 0 && NT[pv] == "string" && NV[pv] == p)) continue
        ns++; a = jc1(x, "id"); b = jc1(x, "modelID")
        if (hit < 0 && ((a >= 0 && NV[a] == id) || (b >= 0 && NV[b] == id))) hit = x
        if (a >= 0 && NV[a] != "") IDS[++ni] = NV[a]
        if (b >= 0 && NV[b] != "") IDS[++ni] = NV[b]
    }
    if (hit < 0) {
        if (ns == 0) { printf "--model: provider 없음: %s\n", p > "/dev/stderr"; exit 1 }
        for (i = 2; i <= ni; i++) { k = IDS[i]; for (j = i - 1; j >= 1 && IDS[j] > k; j--) IDS[j + 1] = IDS[j]; IDS[j + 1] = k }   # sorted(집합)
        out = ""; for (i = 1; i <= ni && i <= 30; i++) if (i == 1 || IDS[i] != IDS[i - 1]) out = out (out == "" ? "" : ", ") IDS[i]
        printf "--model: %s/%s 없음 — 이 provider 의 모델: %s\n", p, id, out > "/dev/stderr"; exit 1
    }
    if (v != "") {
        vs = jc1(hit, "variants"); vn = 0
        if (vs >= 0 && NT[vs] == "array") for (i = 1; i <= NN[vs]; i++) { VID[++vn] = pyget(jc1(NC[vs, i], "id")); if (VID[vn] == v) ok = 1 }
        if (!ok) { lst = "["; for (i = 1; i <= vn; i++) lst = lst (i > 1 ? ", " : "") (VID[i] == "None" ? "None" : SQ VID[i] SQ); printf "--model: variant #%s 없음 (가능: %s])\n", v, lst > "/dev/stderr"; exit 1 }
        printf "{\"providerID\": \"%s\", \"id\": \"%s\", \"variant\": \"%s\"}\n", jesc(p, 1), jesc(id, 1), jesc(v, 1)
    } else printf "{\"providerID\": \"%s\", \"id\": \"%s\"}\n", jesc(p, 1), jesc(id, 1)
}
'

# agent.list 검증: 있으면 0 · 목록에 없으면 사유 + 1 · 목록이 비었으면 4(호출부가 경고로 넘긴다, #55)
AGENT_AWK='
BEGIN {
    d = jc1(ROOT, "data"); n = 0
    if (d >= 0 && NT[d] == "array") for (i = 1; i <= NN[d]; i++) { id = jc1(NC[d, i], "id"); if (id < 0) exit 1; n++; IDS[n] = NV[id]; if (NV[id] == A[1]) exit 0 }
    if (n == 0) exit 4
    out = ""; for (i = 1; i <= n; i++) out = out (i > 1 ? ", " : "") IDS[i]
    printf "agent 없음: %s (가능: %s)\n", A[1], out > "/dev/stderr"; exit 1
}
'

# --cwd 로케이션의 agent.list 검증: 있으면 0 · 없으면 사유 + 1 · 빈 목록이면 4(원래 validate_agent 결과를 믿음)
AGENT_CWD_AWK='
BEGIN {
    d = jc1(ROOT, "data"); n = 0
    if (d >= 0 && NT[d] == "array") for (i = 1; i <= NN[d]; i++) { id = jc1(NC[d, i], "id"); if (id < 0) exit 1; n++; IDS[n] = NV[id]; if (NV[id] == A[1]) exit 0 }
    if (n == 0) exit 4
    out = ""; for (i = 1; i <= n; i++) out = out (i > 1 ? ", " : "") IDS[i]
    printf "%s\n", "--agent: " A[1] " 가 --cwd(" A[2] ") 의 에이전트 목록에 없습니다 (가능: " out ")" > "/dev/stderr"; exit 1
}
'

# inbox: id type delivery | 텍스트(80자, 줄바꿈은 공백). payload.text 가 우선, 없으면 text
INBOX_AWK='
BEGIN {
    d = jc1(ROOT, "data")
    if (d < 0 || NT[d] != "array") exit 0
    for (i = 1; i <= NN[d]; i++) {
        x = NC[d, i]; tx = jc1(jc1(x, "payload"), "text"); if (!truthy(tx)) tx = jc1(x, "text")
        txt = cut8(sval(tx, ""), 80); gsub(/\n/, " ", txt)
        printf "%s %s %s | %s\n", pyget(jc1(x, "id")), pyget(jc1(x, "type")), pyget(jc1(x, "delivery")), txt
    }
}
'

# 백그라운드 잡: %-34s %-9s %-10s %-36s %s — 없는 값은 None, title 없으면 command(70자)
JOBS_AWK='
BEGIN {
    d = jc1(ROOT, "data")
    if (d < 0 || NT[d] != "array") exit 0
    for (i = 1; i <= NN[d]; i++) {
        j = NC[d, i]; ti = jc1(j, "title"); if (!truthy(ti)) ti = jc1(j, "command")
        printf "%s %s %s %s %s\n", fmt(pyget(jc1(j, "id")), 34), fmt(pyget(jc1(j, "kind")), 9), fmt(pyget(jc1(j, "status")), 10), fmt(pyget(jc1(j, "sessionID")), 36), cut8(sval(ti, ""), 70)
    }
}
'

# whoami: 내 id·부모(없으면 루트 표시)·제목
WHOAMI_AWK='
BEGIN {
    d = jc1(ROOT, "data"); if (d < 0) exit 1
    printf "me    : %s\n", pyget(jc1(d, "id"))
    printf "parent: %s\n", sval(jc1(d, "parentID"), "(root session)")
    printf "title : %s\n", pyget(jc1(d, "title"))
}
'

# say 의 앵커: 보내기 직전의 마지막 메시지 id(없으면 빈 값)
ANCHOR_AWK='
BEGIN { d = jc1(ROOT, "data"); if (d >= 0 && NT[d] == "array" && NN[d] > 0) print sval(jc1(NC[d, 1], "id"), ""); exit 0 }
'

# wait: running/idle(data 없음은 exit 1)
WAIT_AWK='
BEGIN { d = jc1(ROOT, "data"); if (d < 0) exit 1; print jstate(d) }
'

# siblings: 부모 id(없으면 빈 값 → 루트)
PARENT_AWK='
BEGIN { d = jc1(ROOT, "data"); if (d < 0) exit 1; print sval(jc1(d, "parentID"), ""); exit 0 }
'

# stop ①: interrupt 응답(평면 {"interrupted":…} 또는 {"data":{…}} 래핑)의 interrupted 가 false 면 "false", 아니면 "ok"
STOP_IC_AWK='
BEGIN { r = ROOT; dd = jc1(r, "data"); if (dd >= 0) r = dd; v = jc1(r, "interrupted"); print (v >= 0 && NT[v] == "boolean" && NV[v] == "false") ? "false" : "ok"; exit 0 }
'

# stop ②: time.busy 인데 time.idle 없음(로딩 교착)이면 exit 0
STOP_BUSY_AWK='
BEGIN { t = jc1(jc1(ROOT, "data"), "time"); exit (truthy(jc1(t, "busy")) && !truthy(jc1(t, "idle"))) ? 0 : 1 }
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
      b+=("location=${JMARK}$(jobj "directory=$d")")
      # agent.list 는 호출자 cwd 기준이라 --cwd 의 에이전트를 못 본다 — 로케이션을 실어 보낸다(이슈 #50).
      alc=0; agout="$(AGENT_LOC="$d" api agent.list --param "location[directory]=$d" | jrun "$AGENT_CWD_AWK" "${OPTS[--agent]:-general}" "$d")" || alc=$?
      [ "$alc" -eq 0 ] || [ "$alc" -eq 4 ] || err "$agout"
    fi
    body="$(jobj "${b[@]}")" || err "요청 본문 조립 실패"   # 실패를 삼키면 -d "" 로 요청이 나간다(이슈 #30)
    api session.create -d "$body" | jget .data.id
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
    printf '%s\n' "$out" | jget -s ' ' .data.id .data.delivery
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
      | jget .data.id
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
      | jrun "$ANCHOR_AWK")"
    try=0; maxtry="${TEAM_FREE_RETRY:-2}"
    while :; do
    "$0" send "$sid" "${POS[1]}" $( [ -n "${OPTS[--queue]:-}" ] && echo --queue ) >/dev/null
    rc=0; wait_idle "$sid" "$to" || rc=$?
    res=0; out="$(api session.message.list --param "sessionID=$sid" --param "limit=200" | jrun "$SAY_AWK" "$anchor" "$t0")" || res=$?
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
    api session.get --param "sessionID=$sid" | jrun "$WAIT_AWK"
    [ $rc -eq 0 ] || { echo "[team.sh] timeout after ${to}s" >&2; exit 124; }
    ;;

  read)
    parse_flags "--all --tools" "--last" "$@"; argc 1 1
    [ ${#POS[@]} -ge 1 ] || err "usage: read <ses_id> [--last N] [--all] [--tools]"
    guard_sid "${POS[0]}"
    last="${OPTS[--last]:-1}"
    [[ "$last" =~ ^[1-9][0-9]*$ ]] || err "--last 는 1 이상의 정수: $last"
    api session.message.list --param "sessionID=${POS[0]}" --param "limit=200" \
      | jrun "$READ_AWK" "$([ -n "${OPTS[--all]:-}" ] && echo all || echo last)" "$last" "$([ -n "${OPTS[--tools]:-}" ] && echo 1 || echo 0)"
    ;;

  inbox)
    parse_flags "" "" "$@"; argc 1 1
    [ ${#POS[@]} -ge 1 ] || err "usage: inbox <ses_id>"
    guard_sid "${POS[0]}"
    api session.inbox.list --param "sessionID=${POS[0]}" | jrun "$INBOX_AWK"    ;;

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
    api session.list "${args[@]}" | jrun "$SESSIONS_AWK" ""
    ;;

  whoami)
    parse_flags "" "" "$@"; argc 0 0
    sid="${OPENCODE_SESSION_ID:-}"
    [ -n "$sid" ] || err "OPENCODE_SESSION_ID 가 없습니다 — OpenCode 세션 안에서 실행하세요"
    api session.get --param "sessionID=$sid" | jrun "$WHOAMI_AWK"    ;;

  siblings)
    parse_flags "" "" "$@"; argc 0 0
    me="${OPENCODE_SESSION_ID:-}"
    [ -n "$me" ] || err "OPENCODE_SESSION_ID 가 없습니다 — OpenCode 세션 안에서 실행하세요"
    parent="$(api session.get --param "sessionID=$me" | jrun "$PARENT_AWK")"
    [ -n "$parent" ] || { echo "(root session — no siblings)"; exit 0; }
    api session.list --param "parentID=$parent" | jrun "$SESSIONS_AWK" "$me"
    ;;

  info)
    parse_flags "" "" "$@"; argc 0 1
    sid="${POS[0]:-${OPENCODE_SESSION_ID:-}}"
    [ -n "$sid" ] || err "usage: info <ses_id>"
    guard_sid "$sid"
    api session.get --param "sessionID=$sid" | jrun "$INFO_AWK"
    api session.message.list --param "sessionID=$sid" --param "type=idle" --param "limit=1" | jrun "$INFO_LAST_AWK"
    ;;

  jobs)
    parse_flags "" "" "$@"; argc 0 1
    args=()
    [ -z "${POS[0]:-}" ] || { guard_sid "${POS[0]}"; args+=(--param "sessionID=${POS[0]}" --param "descendants=true"); }
    api experimental.job.list "${args[@]}" | jrun "$JOBS_AWK"    ;;

  stop)
    parse_flags "--force" "" "$@"; argc 1 1
    [ ${#POS[@]} -ge 1 ] || err "usage: stop <ses_id> [--force]"
    guard_sid "${POS[0]}"
    guard_self "${POS[0]}"
    ic="$(api session.interrupt --param "sessionID=${POS[0]}" -d '{}' 2>/dev/null)" || ic=''   # 실패 사유는 아래 세션 상태로 판단한다
    # 응답 shape 이 환경마다 다르다: {"interrupted":true} 평면(실측 2.4.3) 또는 {"data":{"interrupted":…}} 래핑. interrupted=false 만 실패로 본다.
    # ic 가 비었거나(호출 실패) JSON 이 아니면 "ok" — 실패 사유는 어차피 아래 세션 상태로 판단한다.
    [ "$(printf '%s' "$ic" | jrun "$STOP_IC_AWK" 2>/dev/null)" != false ] \
      && { echo "interrupted"; exit 0; }
    # 로딩 중(assistant 0·tokens 0)에는 interrupt 가 "대상 없음"을 돌려준다 — 성공 exit 0 으로 보고하면 사용자가 중단됐다고 믿는다(#51).
    if api session.get --param "sessionID=${POS[0]}" | jrun "$STOP_BUSY_AWK" 2>/dev/null; then
      # 세션 삭제는 kill 의 역할이다 — --force 는 '자기 자신도 중단 허용'의 뜻 그대로(의미를 늘리지 않는다, 관리자 결정).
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
