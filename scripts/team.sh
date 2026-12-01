#!/usr/bin/env bash
# team.sh — OpenCode 멀티세션/서브에이전트 헬퍼 (`opencode api` 래퍼)
# 검증 환경: OpenCode v2.4.3 (2026-12). 서버 HTTP API 가 바뀌면 깨질 수 있다.
# https://github.com/pinion05/opencode-team
set -euo pipefail

usage() {
  cat <<'EOF'
usage: team.sh <command> [args]
  new      <title> [--agent general|explore|build|plan] [--model provider/model]
                      [--parent ses_...] [--id ses_...] [--cwd dir]   세션 생성 → id 출력
  send     <ses_id> "<text>" [--queue] [--no-resume] [--id msg_...]     메시지 전송 (기본 steer, 즉시 반환)
  notify   <ses_id> "<text>" [--label "짧은라벨"] [--no-resume]           synthetic 통지 (사용자가 안 친 user-role 메시지)
  say      <ses_id> "<text>" [--timeout 180] [--queue]                   send + wait + 응답 출력 (동기 질의)
  wait     <ses_id> [--timeout 180]                                       idle 될 때까지 블록 → running/idle
  read     <ses_id> [--last N] [--all] [--tools]                          응답 읽기 (기본: 마지막 assistant 텍스트)
  inbox    <ses_id>                                                       아직 전달 안 된 항목
  cancel   <ses_id> <msg_id>                                              inbox 항목 취소
  ls       [--parent ses_...] [--roots] [--search text] [--limit N]      자식(기본: 내 자식)/루트 세션 목록
  whoami                                                              내 세션 id + 부모 id
  siblings                                                            같은 부모를 둔 다른 세션 (서브에이전트용)
  info     [ses_id]                                                  id·parent·제목·모델·실행상태 (기본: 내 세션)
  jobs     [ses_id]                                                  백그라운드 잡 (ses_id 주면 자식까지)
  stop     <ses_id>                                                  실행 중인 세션 중단 (interrupt)
  kill     <ses_id>                                                  세션 삭제 (자식까지)
EOF
  exit 1
}

api() { opencode api "$@"; }

# 객체 조립: "key=value" 인자들을 JSON 객체로 (값이 @json: 로 시작하면 원본 JSON)
jobj() {
  python3 - "$@" <<'PY'
import json, sys
out = {}
for a in sys.argv[1:]:
    if not a:
        continue
    k, _, v = a.partition("=")
    out[k] = json.loads(v[6:]) if v.startswith("@json:") else v
print(json.dumps(out, ensure_ascii=False))
PY
}

id_of() { python3 -c 'import json,sys; print(json.load(sys.stdin)["data"]["id"])'; }

state_of() {  # "json.dumps(time)" → running/idle
  python3 -c '
import json, sys
t = json.loads(sys.argv[1]) if sys.argv[1] and sys.argv[1] != "{}" else {}
b, i = t.get("busy"), t.get("idle")
print("running" if (b and (not i or b > i)) else "idle")
' "$1"
}

# wait_idle <sid> <timeout>  → 0: idle 도달, 124: 타임아웃(아직 실행 중)
wait_idle() {
  local sid="$1" to="$2" rc=0
  timeout "$to" opencode api experimental.session.wait --param "sessionID=$sid" >/dev/null 2>&1 || rc=$?
  return $rc
}

list_sessions() {  # stdin: session.list JSON [, 제외할 id]
  python3 -c '
import json, sys
skip = sys.argv[1] if len(sys.argv) > 1 else ""
d = json.load(sys.stdin)
for s in d.get("data", []):
    if s.get("id") == skip:
        continue
    t = s.get("time", {})
    b, i = t.get("busy"), t.get("idle")
    st = "running" if (b and (not i or b > i)) else "idle"
    m = s.get("model") or {}
    mid = (m.get("providerID") or "") + "/" + (m.get("id") or "")
    print("%-36s %-8s %-28s %s" % (s.get("id"), st, mid, (s.get("title") or "")[:60]))
' "${1:-}"
}

cmd="${1:-}"; [ -n "$cmd" ] || usage; shift

case "$cmd" in
  new)
    title="${1:?}"; shift
    agent="general"; model=""; parent=""; id=""; cwd=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --agent) agent="$2"; shift 2;;
        --model) model="$2"; shift 2;;
        --parent) parent="$2"; shift 2;;
        --id) id="$2"; shift 2;;
        --cwd) cwd="$2"; shift 2;;
        *) echo "unknown flag $1" >&2; exit 1;;
      esac
    done
    b=("title=$title" "agent=$agent")
    [ -n "$model" ] && b+=("model=@json:{\"providerID\":\"${model%%/*}\",\"id\":\"${model#*/}\"}")
    [ -n "$parent" ] && b+=("parentID=$parent")
    [ -n "$id" ] && b+=("id=$id")
    [ -n "$cwd" ] && b+=("location=@json:{\"directory\":\"$cwd\"}")
    api session.create -d "$(jobj "${b[@]}")" | id_of
    ;;

  send)
    sid="${1:?}"; text="${2:?}"; shift 2
    queue=0; noresume=0; mid=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --queue) queue=1; shift;;
        --no-resume) noresume=1; shift;;
        --id) mid="$2"; shift 2;;
        *) echo "unknown flag $1" >&2; exit 1;;
      esac
    done
    b=("text=$text")
    [ $queue = 1 ] && b+=("delivery=queue")
    [ $noresume = 1 ] && b+=("resume=@json:false")
    [ -n "$mid" ] && b+=("id=$mid")
    api session.prompt --param "sessionID=$sid" -d "$(jobj "${b[@]}")" \
      | python3 -c 'import json,sys; d=json.load(sys.stdin)["data"]; print(d["id"], d["delivery"])'
    ;;

  notify)
    sid="${1:?}"; text="${2:?}"; shift 2
    label=""; noresume=0
    while [ $# -gt 0 ]; do
      case "$1" in
        --label) label="$2"; shift 2;;
        --no-resume) noresume=1; shift;;
        *) echo "unknown flag $1" >&2; exit 1;;
      esac
    done
    b=("text=$text")
    [ -n "$label" ] && b+=("description=$label")
    [ $noresume = 1 ] && b+=("resume=@json:false")
    api session.synthetic --param "sessionID=$sid" -d "$(jobj "${b[@]}")" | id_of
    ;;

  say)
    sid="${1:?}"; text="${2:?}"; shift 2
    to=180; queue=0
    while [ $# -gt 0 ]; do
      case "$1" in
        --timeout) to="$2"; shift 2;;
        --queue) queue=1; shift;;
        *) echo "unknown flag $1" >&2; exit 1;;
      esac
    done
    t0=$(( $(date +%s%3N) - 1500 ))
    qs=(); [ $queue = 1 ] && qs+=(--queue)
    "$0" send "$sid" "$text" "${qs[@]}" >/dev/null
    rc=0; wait_idle "$sid" "$to" || rc=$?
    api session.message.list --param "sessionID=$sid" --param "limit=200" | python3 -c '
import json, sys
t0 = int(sys.argv[1])
d = json.load(sys.stdin)
ms = sorted(d.get("data", []), key=lambda m: m.get("time", {}).get("created", 0))
for m in ms:
    if m.get("type") != "assistant" or m.get("time", {}).get("created", 0) < t0:
        continue
    for p in m.get("content", []):
        if p.get("type") == "text" and p.get("text", "").strip():
            print(p["text"])
' "$t0"
    [ $rc = 0 ] || { echo "[team.sh] timeout after ${to}s — session still running; retry: team.sh read $sid" >&2; exit 124; }
    ;;

  wait)
    sid="${1:?}"; shift
    to=180
    while [ $# -gt 0 ]; do case "$1" in --timeout) to="$2"; shift 2;; *) echo "unknown flag $1" >&2; exit 1;; esac; done
    rc=0; wait_idle "$sid" "$to" || rc=$?
    st=$(state_of "$(api session.get --param "sessionID=$sid" | python3 -c 'import json,sys; print(json.dumps(json.load(sys.stdin)["data"].get("time", {})))')")
    echo "$st"
    [ $rc = 0 ] || { echo "[team.sh] timeout after ${to}s" >&2; exit 124; }
    ;;

  read)
    sid="${1:?}"; shift
    last=1; mode="last"; tools=0
    while [ $# -gt 0 ]; do
      case "$1" in
        --last) last="$2"; mode="last"; shift 2;;
        --all) mode="all"; shift;;
        --tools) tools=1; shift;;
        *) echo "unknown flag $1" >&2; exit 1;;
      esac
    done
    api session.message.list --param "sessionID=$sid" --param "limit=200" | python3 -c '
import json, sys
mode, last, tools = sys.argv[1], int(sys.argv[2]), sys.argv[3] == "1"
d = json.load(sys.stdin)
ms = sorted(d.get("data", []), key=lambda m: m.get("time", {}).get("created", 0))
out = []
for m in ms:
    t = m.get("type")
    if t == "user":
        out.append(("user", m.get("text", "")))
    elif t == "assistant":
        parts = []
        for p in m.get("content", []):
            if p.get("type") == "text" and p.get("text", "").strip():
                parts.append(p["text"])
            elif tools and p.get("type") == "tool":
                st = p.get("state", {})
                parts.append("  [tool %s] %s" % (p.get("tool"), json.dumps(st.get("input"), ensure_ascii=False)[:160]))
        if parts:
            out.append(("assistant", "\n".join(parts)))
if mode == "all":
    for role, text in out:
        print("--- %s\n%s" % (role, text))
else:
    for role, text in [o for o in out if o[0] == "assistant"][-last:]:
        print("--- %s\n%s" % (role, text))
' "$mode" "$last" "$tools"
    ;;

  inbox)
    sid="${1:?}"
    api session.inbox.list --param "sessionID=$sid" | python3 -c '
import json, sys
for x in json.load(sys.stdin).get("data", []):
    p = x.get("payload") or {}
    txt = (p.get("text") or x.get("text") or "")[:80].replace("\n", " ")
    print(x["id"], x["type"], x.get("delivery"), "|", txt)
'
    ;;

  cancel)
    sid="${1:?}"; mid="${2:?}"
    api session.inbox.cancel --param "sessionID=$sid" --param "inboxID=$mid" >/dev/null && echo "cancelled $mid"
    ;;

  ls)
    parent="${OPENCODE_SESSION_ID:-}"; roots=0; search=""; limit=50
    while [ $# -gt 0 ]; do
      case "$1" in
        --parent) parent="$2"; shift 2;;
        --roots) roots=1; shift;;
        --search) search="$2"; shift 2;;
        --limit) limit="$2"; shift 2;;
        *) echo "unknown flag $1" >&2; exit 1;;
      esac
    done
    args=(--param "limit=$limit")
    if [ $roots = 1 ]; then args+=(--param "parentID=null"); elif [ -n "$parent" ]; then args+=(--param "parentID=$parent"); fi
    [ -n "$search" ] && args+=(--param "search=$search")
    api session.list "${args[@]}" | list_sessions
    ;;

  whoami)
    sid="${OPENCODE_SESSION_ID:-}"
    [ -n "$sid" ] || { echo "OPENCODE_SESSION_ID not set — run inside an OpenCode session" >&2; exit 1; }
    api session.get --param "sessionID=$sid" | python3 -c '
import json, sys
d = json.load(sys.stdin)["data"]
print("me    :", d.get("id"))
print("parent:", d.get("parentID") or "(root session)")
print("title :", d.get("title"))
'
    ;;

  siblings)
    me="${OPENCODE_SESSION_ID:-}"
    [ -n "$me" ] || { echo "OPENCODE_SESSION_ID not set — run inside an OpenCode session" >&2; exit 1; }
    parent=$(api session.get --param "sessionID=$me" | python3 -c 'import json,sys; print(json.load(sys.stdin)["data"].get("parentID") or "")')
    [ -n "$parent" ] || { echo "(root session — no siblings)"; exit 0; }
    api session.list --param "parentID=$parent" | list_sessions "$me"
    ;;

  info)
    sid="${1:-${OPENCODE_SESSION_ID:-}}"
    [ -n "$sid" ] || { echo "usage: team.sh info <ses_id>" >&2; exit 1; }
    api session.get --param "sessionID=$sid" | python3 -c '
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
print("state  :", st)
print("tokens :", json.dumps(d.get("tokens")))
'
    ;;

  jobs)
    sid="${1:-}"; args=()
    [ -n "$sid" ] && args+=(--param "sessionID=$sid" --param "descendants=true")
    api experimental.job.list "${args[@]}" | python3 -c '
import json, sys
for j in json.load(sys.stdin).get("data", []):
    print("%-34s %-9s %-10s %-36s %s" % (str(j.get("id")), str(j.get("kind")), str(j.get("status")), str(j.get("sessionID")), str(j.get("title") or j.get("command") or "")[:70]))
'
    ;;

  stop)
    sid="${1:?}"
    api session.interrupt --param "sessionID=$sid" -d '{}'
    echo
    ;;

  kill)
    sid="${1:?}"
    api session.remove --param "sessionID=$sid" >/dev/null && echo "deleted $sid"
    ;;

  *) usage;;
esac
