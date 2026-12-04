#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
usage: team.sh <command> [args]
  new      <제목> [--agent general|explore|build|plan] [--model provider/model[#variant]]
                      [--parent ses_...] [--id ses_...] [--cwd dir]      세션 생성 → id 출력 (위치: --parent 는 부모 상속, --cwd 지정, 둘 다 없으면 호출자 cwd)
  send     <ses_id> "<텍스트>" [--queue] [--no-resume] [--id msg_...]      메시지 전송 (기본 steer, 즉시 반환; --id 있으면 무응답 시 1회 재시도)
  notify   <ses_id> "<텍스트>" [--label "짧은라벨"] [--no-resume]            synthetic 통지 (사용자가 안 친 user-role 메시지)
  say      <ses_id> "<텍스트>" [--timeout 180] [--queue]                    send + wait + 응답 출력 (동기 질의; --queue 는 현재 실행이 끝난 뒤)
  wait     <ses_id> [--timeout 180]                                          idle 될 때까지 블록 → running/idle
  read     <ses_id> [--last N] [--all] [--tools]                             응답 읽기 (기본: 마지막 assistant 텍스트 · --all 은 notify 통지도 [라벨] 원문 으로)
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

err() { [ -n "${1:-}" ] && echo "[team.sh] $*" >&2; exit 1; }

OC_BIN="${OC_BIN:-$(command -v opencode || true)}"
[ -n "$OC_BIN" ] || for c in "$HOME/.opencode/bin/opencode" "$HOME/.local/bin/opencode" /usr/local/bin/opencode; do
  [ -x "$c" ] && OC_BIN="$c" && break
done
[ -n "$OC_BIN" ] || { echo "[team.sh] opencode 바이너리를 못 찾음 (PATH, ~/.opencode/bin)" >&2; exit 1; }
API_FLAGS=(${TEAM_API_FLAGS:-})
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/json.sh"

SKILL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cfg_load_silent() {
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

api_try() {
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

POS=(); declare -A OPTS=()
parse_flags() {
  local bools=" $1 " vals=" $2 " k v end=0; shift 2
  while [ $# -gt 0 ]; do
    if [ "$1" = "--" ] && [ "$end" = 0 ]; then end=1; shift; continue; fi
    if [ "$end" = 0 ] && [[ "$1" == --* ]]; then
      k="${1%%=*}"
      if [[ "$1" == *=* ]]; then
        v="${1#*=}"
        [ -n "$v" ] || err "$k 에 값이 필요합니다(--k= 처럼 비울 수 없다)"
        if [[ "$bools" == *" $k "* ]]; then err "$k 는 값 없는 플래그다 — 값을 줄 수 없다(이슈 #47)"
        elif [[ "$vals" == *" $k "* ]]; then OPTS["$k"]="$v"; shift; continue
        else err "unknown flag $k"; fi
      fi
      if [[ "$bools" == *" $k "* ]]; then OPTS["$k"]=1; shift; continue; fi
      if [[ "$vals" == *" $k "* ]]; then
        [ $# -ge 2 ] && [ -n "${2:-}" ] || err "$k 에 값이 필요합니다"
        if [[ "${2:-}" == --?* ]]; then err "$k 에 값이 필요합니다 — '$2' 는 플래그로 보입니다. '-' 로 시작하는 값이면 $k=$2 형태로 주세요"; fi
        OPTS["$k"]="$2"; shift 2; continue
      fi
      err "unknown flag $k"
    fi
    POS+=("$1"); shift
  done
}
argc() {
  [ ${#POS[@]} -ge "$1" ] && [ ${#POS[@]} -le "$2" ] || err "위치 인자는 $1~$2 개인데 ${#POS[@]}개가 왔다 — 텍스트가 '-' 로 시작하면 앞에 -- 를 붙이세요"
}

wait_idle() {
  local sid="$1" to="$2" rc=0 t0=$SECONDS slice
  while :; do
    slice=$((to - (SECONDS - t0))); [ "$slice" -le 300 ] || slice=300
    rc=0; timeout "$slice" "$OC_BIN" api ${API_FLAGS[@]+"${API_FLAGS[@]}"} experimental.session.wait --param "sessionID=$sid" >/dev/null 2>&1 || rc=$?
    [ "$rc" -eq 0 ] && return 0
    [ "$rc" -eq 124 ] || err "experimental.session.wait 실패 (rc=$rc): $sid — team.sh info $sid 로 세션 상태를 확인하세요"
    [ $((SECONDS - t0)) -lt "$to" ] || return 124
  done
}

model_json() {
  local m="$1" p id v="" out src
  [[ "$m" == */* ]] || err "--model 은 provider/model[#variant] 형식: $m"
  p="${m%%/*}"; id="${m#*/}"
  if [[ "$id" == *"#"* ]]; then v="${id#*#}"; id="${id%%#*}"; fi
  local tries="${TEAM_FETCH_TRIES:-3}" n=0
  while :; do
    src="$(api_try model.list)" || err "model.list 실패 — 모델 검증을 못 했습니다: $src"
    n="$(printf '%s' "$src" | jcount .data 2>/dev/null)" || n=0
    [ "$n" != 0 ] || [ "$tries" -le 1 ] || { tries=$((tries - 1)); sleep 1; continue; }
    break
  done
  [ "$n" != 0 ] || {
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
    [ "$rc" -ne 4 ] || [ "$tries" -le 1 ] || { tries=$((tries - 1)); sleep 1; continue; }
    break
  done
  [ "$rc" -eq 0 ] && return 0
  [ "$rc" -eq 4 ] && { echo "[team.sh] agent.list 가 비어 있습니다(재조회 ${TEAM_FETCH_TRIES:-3}회) — --agent 검증을 건너뜁니다(기동 직후면 잠시 뒤 재시도)" >&2; return 0; }
  err "$out"
}

guard_sid() {
  case "$1" in
    ses_*) return 0 ;;
  esac
  err "session id required (ses_...), got: [$1]"
}
guard_self() {
  if [ "$1" = "${OPENCODE_SESSION_ID:-}" ] && [ -z "${OPTS[--force]:-}" ]; then
    err "자기 자신($1)에게는 쓸 수 없습니다 — 현재 실행이 끊깁니다. 정 필요하면 --force"
  fi
}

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

SAY_AWK='
BEGIN {
    anchor = A[1]; t0 = A[2] + 0
    d = jc1(ROOT, "data"); n = 0
    if (d >= 0 && NT[d] == "array") for (i = 1; i <= NN[d]; i++) { m = NC[d, i]; n++; IDX[n] = m; KEY[n] = num(jc1(jc1(m, "time"), "created")) }
    for (i = 2; i <= n; i++) { k = KEY[i]; v = IDX[i]; for (j = i - 1; j >= 1 && KEY[j] > k; j--) { KEY[j + 1] = KEY[j]; IDX[j + 1] = IDX[j] }; KEY[j + 1] = k; IDX[j + 1] = v }
    found = 0; start = 1
    if (anchor != "") for (i = 1; i <= n; i++) if (sval(jc1(IDX[i], "id"), "") == anchor) { found = 1; start = i + 1; break }
    texts = 0; idle = -1
    for (i = start; i <= n; i++) {
        if (!found && !(KEY[i] >= t0)) continue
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

READ_AWK='
function jmeta(st,   j) {
    if (st < 0 || NT[st] != "object") return -1
    for (j = 1; j <= NN[st]; j++) if (NK[st, j] == "metadata") return NC[st, j]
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
        else if (tv == "synthetic") { ds = sval(jc1(m, "description"), ""); no++; ROLE[no] = "synthetic"; TXT[no] = (vis(ds) ? "[" stripws(ds) "] " : "") stripws(sval(jc1(m, "text"), "")) }
        else if (tv == "assistant") {
            parts = 0; c = jc1(m, "content")
            if (c >= 0 && NT[c] == "array") for (p = 1; p <= NN[c]; p++) {
                part = NC[c, p]; pt = sval(jc1(part, "type"), "")
                if (pt == "text") { tx = jc1(part, "text"); if (vis(sval(tx, ""))) PARTS[++parts] = stripws(sval(tx, "")) }
                else if (tools && pt == "tool") {
                    nm = jc1(part, "name"); if (!truthy(nm)) nm = jc1(part, "tool")
                    inp = jc1(jc1(part, "state"), "input")
                    ln = "  [tool " pyget(nm) "] " cut8(inp < 0 ? "null" : jser(inp), 160)
                    so = jmeta(jc1(part, "state")); ex = pyget(jc1(so, "exit")); sc = jc1(so, "status")
                    if (truthy(sc)) ln = ln " → " pyget(sc)
                    if (ex != "None") ln = ln " exit " ex
                    oc = jc1(jc1(part, "state"), "content"); yt = ""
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

INFO_AWK='
BEGIN {
    d = jc1(ROOT, "data"); m = jc1(d, "model"); tk = jc1(d, "tokens")
    printf "id     : %s\n", pyget(jc1(d, "id"))
    printf "parent : %s\n", pyget(jc1(d, "parentID"))
    printf "title  : %s\n", pyget(jc1(d, "title"))
    printf "agent  : %s | model: %s/%s | variant: %s\n", pyget(jc1(d, "agent")), sval(jc1(m, "providerID"), ""), sval(jc1(m, "id"), ""), pyget(jc1(m, "variant"))
    printf "cwd    : %s\n", pyget(jc1(jc1(d, "location"), "directory"))
    st = jstate(d)
    if (st == "running" && !truthy(jc1(tk, "input"))) st = sprintf("starting(%ds · 첫 토큰 대기 — 수십 초 넘으면 #51 교착 의심)", (A[1] - num(jc1(jc1(d, "time"), "busy"))) / 1000)
    printf "state  : %s\n", st
    printf "tokens : %s\n", (tk < 0 ? "null" : jser(tk))
}
'

INFO_LAST_AWK='
BEGIN {
    d = jc1(ROOT, "data")
    if (d < 0 || NT[d] != "array" || NN[d] == 0) exit 0
    m = NC[d, 1]; e = jc1(m, "error"); es = ""
    if (e >= 0 && NT[e] == "object" && NN[e] > 0) es = "— " pyget(jc1(e, "type")) ": " pyget(jc1(e, "message"))
    printf "last run: %s %s\n", pyget(jc1(m, "outcome")), es
}
'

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
        for (i = 2; i <= ni; i++) { k = IDS[i]; for (j = i - 1; j >= 1 && IDS[j] > k; j--) IDS[j + 1] = IDS[j]; IDS[j + 1] = k }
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

AGENT_AWK='
BEGIN {
    d = jc1(ROOT, "data"); n = 0
    if (d >= 0 && NT[d] == "array") for (i = 1; i <= NN[d]; i++) { id = jc1(NC[d, i], "id"); if (id < 0) exit 1; n++; IDS[n] = NV[id]; if (NV[id] == A[1]) exit 0 }
    if (n == 0) exit 4
    out = ""; for (i = 1; i <= n; i++) out = out (i > 1 ? ", " : "") IDS[i]
    printf "agent 없음: %s (가능: %s)\n", A[1], out > "/dev/stderr"; exit 1
}
'

AGENT_CWD_AWK='
BEGIN {
    d = jc1(ROOT, "data"); n = 0
    if (d >= 0 && NT[d] == "array") for (i = 1; i <= NN[d]; i++) { id = jc1(NC[d, i], "id"); if (id < 0) exit 1; n++; IDS[n] = NV[id]; if (NV[id] == A[1]) exit 0 }
    if (n == 0) exit 4
    out = ""; for (i = 1; i <= n; i++) out = out (i > 1 ? ", " : "") IDS[i]
    printf "%s\n", "--agent: " A[1] " 가 --cwd(" A[2] ") 의 에이전트 목록에 없습니다 (가능: " out ")" > "/dev/stderr"; exit 1
}
'

INBOX_AWK='
BEGIN {
    d = jc1(ROOT, "data")
    if (d < 0 || NT[d] != "array") exit 0
    for (i = 1; i <= NN[d]; i++) {
        x = NC[d, i]; tx = jc1(jc1(x, "payload"), "text"); if (!truthy(tx)) tx = jc1(x, "text")
        txt = sval(tx, ""); gsub(/\n/, " ", txt); if (ulen(txt) > 80) txt = cut8(txt, 79) "…"
        printf "%s %s %s | %s\n", pyget(jc1(x, "id")), pyget(jc1(x, "type")), pyget(jc1(x, "delivery")), txt
    }
}
'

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

WHOAMI_AWK='
BEGIN {
    d = jc1(ROOT, "data"); if (d < 0) exit 1
    printf "me    : %s\n", pyget(jc1(d, "id"))
    printf "parent: %s\n", sval(jc1(d, "parentID"), "(root session)")
    printf "title : %s\n", pyget(jc1(d, "title"))
}
'

ANCHOR_AWK='
BEGIN { d = jc1(ROOT, "data"); if (d >= 0 && NT[d] == "array" && NN[d] > 0) print sval(jc1(NC[d, 1], "id"), ""); exit 0 }
'

WAIT_AWK='
BEGIN { d = jc1(ROOT, "data"); if (d < 0) exit 1; print jstate(d) }
'

SIG_AWK='
BEGIN {
    d = jc1(ROOT, "data"); t = jc1(d, "tokens")
    printf "%s %s\n", pyget(jc1(jc1(d, "time"), "updated")), (t < 0 ? "none" : jser(t))
}
'

PARENT_AWK='
BEGIN { d = jc1(ROOT, "data"); if (d < 0) exit 1; print sval(jc1(d, "parentID"), ""); exit 0 }
'

STOP_IC_AWK='
BEGIN { r = ROOT; dd = jc1(r, "data"); if (dd >= 0) r = dd; v = jc1(r, "interrupted"); print (v >= 0 && NT[v] == "boolean" && NV[v] == "false") ? "false" : "ok"; exit 0 }
'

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
    if [ -z "${OPTS[--cwd]:-}" ] && [ -z "${OPTS[--parent]:-}" ]; then OPTS[--cwd]="$PWD"; fi
    if [ -n "${OPTS[--cwd]:-}" ]; then
      cw="${OPTS[--cwd]/#\~/$HOME}"
      d="$(realpath -e -- "$cw" 2>/dev/null)" || err "--cwd: 디렉터리 없음: ${OPTS[--cwd]}"
      [ -d "$d" ] || err "--cwd: 디렉터리가 아님: $d"
      b+=("location=${JMARK}$(jobj "directory=$d")")
      alc=0; agl="$(AGENT_LOC="$d" api_try agent.list --param "location[directory]=$d" 2>/dev/null)" || alc=4
      [ "$alc" -eq 0 ] && { agout="$(printf '%s\n' "$agl" | jrun "$AGENT_CWD_AWK" "${OPTS[--agent]:-general}" "$d")" || alc=$?; }
      [ "$alc" -eq 0 ] || [ "$alc" -eq 4 ] || err "$agout"
    fi
    body="$(jobj "${b[@]}")" || err "요청 본문 조립 실패"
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
    [[ "${TEAM_SEND_RETRY:-1}" =~ ^[0-9]+$ ]] || err "TEAM_SEND_RETRY 는 0 이상의 정수"
    tries=1; [ -z "${OPTS[--id]:-}" ] || tries=$(( ${TEAM_SEND_RETRY:-1} + 1 ))
    n=0
    while :; do
      n=$((n+1)); rc=0; out="$(api_try session.prompt --param "sessionID=${POS[0]}" -d "$body")" || rc=$?
      [ "$rc" -eq 124 ] || break
      [ "$n" -lt "$tries" ] || err "opencode api session.prompt 응답 없음(${TEAM_TIMEOUT:-30}s) ×$n — team.sh info ${POS[0]} 로 확인한 뒤 같은 --id 로 재전송하세요(메시지 중복 없음)"
      echo "[team.sh] 응답 없음 — 재시도 $n/$((tries-1))" >&2
    done
    [ "$rc" -eq 0 ] || exit 1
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
    if [ -n "${OPTS[--queue]:-}" ]; then rc0=0; wait_idle "$sid" "$to" || rc0=$?
      [ "$rc0" -eq 0 ] || { echo "[team.sh] 아직 실행 중 — 메시지를 보내지 않았다. 현재 실행이 끝난 뒤 다시 호출하거나 --timeout 을 늘리세요(즉시 큐에 넣으려면 send --queue)" >&2; exit 124; }; fi
    t0=$(( $(date +%s%3N) - 500 ))
    anchor="$(api session.message.list --param "sessionID=$sid" --param "order=desc" --param "limit=1" \
      | jrun "$ANCHOR_AWK")"
    try=0; maxtry="${TEAM_FREE_RETRY:-2}"
    while :; do
    "$0" send "$sid" "${POS[1]}" $( [ -n "${OPTS[--queue]:-}" ] && echo --queue ) >/dev/null
    rc=0; wait_idle "$sid" "$to" || rc=$?
    res=0; out="$(api session.message.list --param "sessionID=$sid" --param "limit=200" | jrun "$SAY_AWK" "$anchor" "$t0")" || res=$?
    if [ $res -eq 1 ] && [[ "$out" == *"provider.free-limit"* || "$out" == *"provider.quota"* ]] && [ "$maxtry" -gt "$try" ]; then
      try=$((try+1)); echo "[team.sh] 사용 한도 — ${TEAM_FREE_WAIT:-20}s 후 재시도 $try/$maxtry" >&2; sleep "${TEAM_FREE_WAIT:-20}"; continue
    fi
    break
    done
    if [ $res -eq 0 ] && [ $rc -eq 0 ]; then printf '%s\n' "$out"
    elif [ $res -eq 3 ] && [ $rc -eq 0 ]; then err "응답 텍스트가 없습니다 (도구 호출만 하고 끝났거나 아직 실행 중). team.sh info $sid · team.sh read $sid --all"
    elif [ $res -eq 0 ] || [ $res -eq 3 ]; then :
    else err "${out:-응답을 읽지 못했습니다 — 세션 상태를 team.sh info $sid · team.sh read $sid --all 로 확인}"; fi
    [ $rc -eq 0 ] || { echo "[team.sh] 아직 실행 중입니다 (timeout ${to}s) — 질문은 세션에 접수됐고 현재 도구 호출이 끝나면 전달된다. 다시 묻지 말고 team.sh wait $sid · team.sh read $sid 로 답을 회수하세요" >&2; exit 124; }
    ;;

  wait)
    parse_flags "" "--timeout" "$@"; argc 1 1
    [ ${#POS[@]} -ge 1 ] || err "usage: wait <ses_id> [--timeout N]"
    guard_sid "${POS[0]}"
    sid="${POS[0]}"; to="${OPTS[--timeout]:-180}"
    [[ "$to" =~ ^[1-9][0-9]*$ ]] || err "--timeout 은 1 이상의 정수(초): $to"
    sig0="$(api session.get --param "sessionID=$sid" | jrun "$SIG_AWK")"
    rc=0; wait_idle "$sid" "$to" || rc=$?
    j="$(api session.get --param "sessionID=$sid")"
    printf '%s\n' "$j" | jrun "$WAIT_AWK"
    if [ $rc -ne 0 ]; then
      if [ "$sig0" = "$(printf '%s\n' "$j" | jrun "$SIG_AWK")" ]; then
        echo "[team.sh] timeout after ${to}s — ${to}s 동안 토큰 변화 없음(정지로 추정) → team.sh stop $sid 후 같은 세션에 재지시. 긴 도구 실행(빌드·테스트)을 시킨 중이면 계속 대기" >&2
      else
        echo "[team.sh] timeout after ${to}s — 진행 중(토큰 변화 있음), 다시 team.sh wait $sid" >&2
      fi
      exit 124
    fi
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
    inbox_has() { api session.inbox.list --param "sessionID=$1" | jrun "$INBOX_AWK" | cut -d' ' -f1 | grep -qxF -- "$2"; }
    inbox_has "${POS[0]}" "${POS[1]}" || err "취소할 항목이 없습니다(이미 전달·취소됐거나 오타): ${POS[1]} — team.sh inbox ${POS[0]} 로 확인"
    api session.inbox.cancel --param "sessionID=${POS[0]}" --param "inboxID=${POS[1]}" >/dev/null
    inbox_has "${POS[0]}" "${POS[1]}" && err "취소했는데도 inbox 에 남아 있습니다: ${POS[1]}"
    echo "cancelled ${POS[1]}"
    ;;

  ls)
    parse_flags "--roots" "--parent --search --limit" "$@"; argc 0 0
    if [ -n "${OPTS[--parent]:-}" ]; then parent="${OPTS[--parent]}"
    elif [ -n "${OPTS[--roots]:-}" ] || [ -z "${OPENCODE_SESSION_ID:-}" ]; then parent="null"
    else parent="$OPENCODE_SESSION_ID"; fi
    args=(--param "limit=${OPTS[--limit]:-50}" --param "parentID=$parent")
    [ -z "${OPTS[--search]:-}" ] || args+=(--param "search=${OPTS[--search]}")
    listed="$(api session.list "${args[@]}" | jrun "$SESSIONS_AWK" "")"
    [ -z "$listed" ] || printf '%s\n' "$listed"
    if [ "$(printf '%s\n' "$listed" | grep -c .)" -ge "${OPTS[--limit]:-50}" ]; then
      echo "[team.sh] 목록이 --limit ${OPTS[--limit]:-50} 에서 잘렸다(더 있을 수 있다) — 더 보려면 --limit 을 늘리세요" >&2
    fi
    if [ -z "$listed" ] && [ -n "${OPTS[--parent]:-}" ] && ! api_try session.get --param "sessionID=$parent" >/dev/null 2>&1; then
      err "부모 세션 없음: $parent — 삭제됐거나 오타다(살아 있는 부모의 자식 0개와 구분)"
    fi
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
    api session.get --param "sessionID=$sid" | jrun "$INFO_AWK" "$(date +%s%3N)"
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
    ic="$(api session.interrupt --param "sessionID=${POS[0]}" -d '{}' 2>/dev/null)" || ic=''
    if [ -z "$ic" ]; then
      api_try session.get --param "sessionID=${POS[0]}" >/dev/null 2>&1 || err "세션 없음: ${POS[0]} — 삭제됐거나 오타다(team.sh kill 과 같은 실패)"
      err "session.interrupt 가 실패했다 — team.sh info ${POS[0]} 로 상태를 확인하세요"
    fi
    if [ "$(printf '%s' "$ic" | jrun "$STOP_IC_AWK" 2>/dev/null)" != false ]; then echo "interrupted"; rcs=0
    elif api session.get --param "sessionID=${POS[0]}" | jrun "$STOP_BUSY_AWK" 2>/dev/null; then
      echo "[team.sh] 로딩 중이라 중단할 수 없습니다(interrupt 대상 없음) — team.sh kill ${POS[0]} 로 세션을 지우거나 서버를 재시작하세요" >&2; rcs=1
    else
      echo "[team.sh] 중단할 모델 턴이 없습니다(세션 idle)" >&2; rcs=1
    fi
    jb="$("$0" jobs "${POS[0]}" 2>/dev/null || true)"
    [ -z "$jb" ] || { echo "[team.sh] 띄워진 잡은 interrupt 로 안 끊긴다(team.sh kill ${POS[0]} 으로 세션째 지우거나 기다림):" >&2; printf '%s\n' "$jb" >&2; }
    exit $rcs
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
