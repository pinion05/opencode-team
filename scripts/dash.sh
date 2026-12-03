#!/usr/bin/env bash
usage() {
  cat <<'EOF'
  graph 그래프 대시보드 로컬 HTTP 서버 (bash + nc)
usage:
  dash.sh serve <work_dir> [--port N] [--linger S]    상태 서버 띄우고 백그라운드 서빙. stdout 마지막 줄: DASH http://localhost:PORT/
  dash.sh snapshot <work_dir>                         dash.html 의 __STATE__ 자리에 현재 상태 JSON 을 넣어 <work_dir>/dashboard.html 저장
  dash.sh stop <work_dir>                             dash.pid 프로세스 종료 (dash.pid·dash.url 삭제)
serve: 요청마다 같은 디렉터리의 dash-state.sh state <work_dir> 로 JSON 조립.
  GET /           → dash.html(같은 디렉터리) 그대로 (__STATE__ 은 현재 상태 JSON 으로 치환). 없으면 503
  GET /state.json → 상태 JSON + Cache-Control: no-store
  그 외           → 404
  포트 점유 시 +1 씩 최대 20개 시도. 종료: <work_dir>/done 생긴 뒤 linger 초(기본 600),
  graph.pid 프로세스가 죽고 done 이 없으면 그때부터 linger. 최대 수명 12h.
  SIGTERM/SIGINT 시 dash.pid 삭제하고 종료. nc 없으면 exit 3.
EOF
  exit 1
}
set -u
err() { echo "[dash.sh] $*" >&2; }
usage_err() { err "$1"; usage; }
need() { [ -n "${1:-}" ] || usage_err "$2 에 값이 필요합니다"; }
is_uint() { case "${1:-}" in ''|*[!0-9]*) return 1;; *) return 0;; esac; }

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EMPTY_STATE='{"run":"","spec":"","status":"pending","started":0,"updated":0,"elapsed_s":0,"nodes":[],"totals":{"calls":0,"tokens":0,"failed":0,"done":0,"running":0,"pending":0}}'

detect_nc_kind() {
  local h
  h="$(nc -h 2>&1 || true)"
  case "$h" in
    *busybox*) NC_KIND=busybox ;;
    *OpenBSD*) NC_KIND=openbsd ;;
    *"-p source_port"*|*"[-p port]"*|*"port to listen"*) NC_KIND=traditional ;;
    *) NC_KIND="" ;;
  esac
}

port_open() {
  (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null || return 0
  exec 3>&- 3<&- 2>/dev/null
  return 1
}

port_listening() {
  local hex
  if [ -r /proc/net/tcp ]; then
    hex="$(printf '%04X' "$1")"
    awk -v p=":$hex" 'toupper($2) ~ p"$" && $4 == "0A" { f = 1 } END { exit f ? 0 : 1 }' /proc/net/tcp 2>/dev/null && return 0
    return 1
  fi
  if command -v ss >/dev/null 2>&1; then ss -ltn 2>/dev/null | grep -q ":$1 " && return 0; return 1; fi
  (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null || return 1
  exec 3>&- 2>/dev/null
  return 0
}

build_state() {
  local w="$1"
  if [ -f "$SELF_DIR/dash-state.sh" ]; then
    bash "$SELF_DIR/dash-state.sh" state "$w" 2>/dev/null
  fi
}

send_response() {
  local code="$1" text="$2" ctype="$3" extra="${4:-}" body="$5" len
  len="$(printf '%s' "$body" | wc -c | tr -d '[:space:]')"
  printf 'HTTP/1.1 %s %s\r\nContent-Type: %s\r\nContent-Length: %s\r\nConnection: close\r\n%b\r\n%s' \
    "$code" "$text" "$ctype" "$len" "$extra" "$body"
}

read_request() {
  local line="" hdr
  if IFS= read -r -t 10 line 2>/dev/null; then
    while IFS= read -r -t 2 hdr 2>/dev/null; do
      hdr="${hdr%$'\r'}"
      [ -z "$hdr" ] && break
    done
  fi
  printf '%s' "$line" | tr -d '\000\r'
}

serve_client() {
  local w="$1" line path body st
  line="$(read_request)"
  path=""
  case "$line" in
    GET\ *HTTP/1.?) path="${line#GET }"; path="${path%% HTTP*}"; path="${path%%\?*}";;
    *) send_response 400 "Bad Request" "text/plain; charset=utf-8" "" "bad request"; return;;
  esac
  case "$path" in
    /|/index.html)
      if [ -f "$SELF_DIR/dash.html" ]; then
        body="$(cat "$SELF_DIR/dash.html" 2>/dev/null; printf x)"
        body="${body%x}"
        send_response 200 "OK" "text/html; charset=utf-8" "Cache-Control: no-store\r\n" "$body"
      else
        send_response 503 "Service Unavailable" "text/plain; charset=utf-8" "" "dashboard UI not ready: dash.html missing next to dash.sh"
      fi
      return 0
      ;;
    /state.json)
      st="$(build_state "$w")"
      [ -n "$st" ] || st="$EMPTY_STATE"
      send_response 200 "OK" "application/json" "Cache-Control: no-store\r\n" "$st$LF"
      return 0
      ;;
    *)
      send_response 404 "Not Found" "text/plain; charset=utf-8" "" "not found"
      ;;
  esac
}

serve_loop() {
  local w="$1" port="$2" ncpid=0
  trap 'kill "$ncpid" 2>/dev/null; rm -rf "$FIFO_DIR"; rm -f "$w/dash.pid" "$w/dash.url"; exit 0' TERM INT
  mkfifo "$FIFO_DIR/req" "$FIFO_DIR/resp" 2>/dev/null
  while :; do
    exec 4<>"$FIFO_DIR/resp"
    case "$NC_KIND" in
      openbsd)     nc -l 127.0.0.1 "$port" -w 20 < "$FIFO_DIR/resp" > "$FIFO_DIR/req" 2>/dev/null & ;;
      traditional) nc -l -p "$port" -w 20 < "$FIFO_DIR/resp" > "$FIFO_DIR/req" 2>/dev/null & ;;
      busybox)     nc -l -p "$port" -w 20 < "$FIFO_DIR/resp" > "$FIFO_DIR/req" 2>/dev/null & ;;
    esac
    ncpid=$!
    serve_client "$w" < "$FIFO_DIR/req" >&4 2>/dev/null
    exec 4>&-
    kill "$ncpid" 2>/dev/null
    wait "$ncpid" 2>/dev/null || true
    ncpid=0
  done
  return 0
}

serve_cleanup() {
  rm -f "$W/dash.pid" "$W/dash.url"
}

on_term_parent() {
  if [ -n "${SERVE_PID:-}" ]; then kill -- "-$SERVE_PID" 2>/dev/null || kill "$SERVE_PID" 2>/dev/null; fi
  serve_cleanup
  exit 0
}

wait_finish() {
  local w="$1" linger="$2" serve_pid="$3" t0="$4" now graph_pid done_seen=0 linger_since=""
  while :; do
    now=$(date +%s)
    if [ $((now - t0)) -ge 43200 ]; then
      break
    fi
    if ! kill -0 "$serve_pid" 2>/dev/null; then
      break
    fi
    if [ "$done_seen" -eq 0 ] && [ -e "$w/done" ]; then
      done_seen=1
      linger_since="${linger_since:-$now}"
    fi
    if [ "$done_seen" -eq 0 ] && [ -z "$linger_since" ] && [ -f "$w/graph.pid" ]; then
      graph_pid="$(head -n 1 "$w/graph.pid" 2>/dev/null | tr -dc '0-9')"
      if [ -n "$graph_pid" ] && ! kill -0 "$graph_pid" 2>/dev/null; then
        linger_since=$now
      fi
    fi
    if [ -n "$linger_since" ] && [ $((now - linger_since)) -ge "$linger" ]; then
      break
    fi
    sleep 1
  done
}

CMD="${1:-}"; if [ -n "$CMD" ]; then shift; fi
case "$CMD" in
  serve|snapshot|stop) ;;
  --help|-h|help) usage ;;
  *) usage_err "알 수 없는 명령: ${CMD:-없음} (serve|snapshot|stop)" ;;
esac
[ $# -ge 1 ] || usage_err "work_dir 필요"
W="${1%/}"; shift
PORT=0; LINGER=0
[ "$CMD" = serve ] && { PORT=4787; LINGER=600; }
pre=(); for a in "$@"; do case "$a" in --*=*) pre+=("${a%%=*}" "${a#*=}");; *) pre+=("$a");; esac; done; set -- "${pre[@]}"
while [ $# -gt 0 ]; do
  case "$1" in
    --port) need "${2:-}" "--port"; is_uint "$2" || usage_err "--port 는 정수"; PORT="$2"; shift 2 ;;
    --linger) need "${2:-}" "--linger"; is_uint "$2" || usage_err "--linger 는 정수 초"; LINGER="$2"; shift 2 ;;
    --) shift; break ;;
    -*) usage_err "unknown flag $1" ;;
    *) usage_err "알 수 없는 인자: $1" ;;
  esac
done
[ -d "$W" ] || usage_err "work_dir 디렉터리가 없음: $W"

case "$CMD" in
snapshot)
  [ -f "$SELF_DIR/dash.html" ] || { err "dash.html 이 없음: $SELF_DIR/dash.html"; exit 4; }
  ST="$(build_state "$W")"
  [ -n "$ST" ] || ST="$EMPTY_STATE"
  ST_ENV=1 ENVIRON_ST="$ST" awk '{ n = split($0, P, "__STATE__"); printf "%s", P[1]; for (i = 2; i <= n; i++) printf "%s%s", st, P[i] }' st="$ST" \
    < "$SELF_DIR/dash.html" > "$W/dashboard.html"
  printf '%s\n' "$W/dashboard.html"
  ;;
stop)
  if [ ! -f "$W/dash.pid" ]; then
    err "dash.pid 없음: $W"
    exit 0
  fi
  PID="$(head -n 1 "$W/dash.pid" 2>/dev/null | tr -dc '0-9')"
  if [ -n "$PID" ] && kill -0 "$PID" 2>/dev/null; then
    kill -- "-$PID" 2>/dev/null || kill "$PID" 2>/dev/null
    i=0
    while kill -0 "$PID" 2>/dev/null && [ $i -lt 20 ]; do sleep 0.2; i=$((i+1)); done
    kill -9 "$PID" 2>/dev/null
    printf 'stopped %s\n' "$PID"
  else
    printf 'not running\n'
  fi
  rm -f "$W/dash.pid" "$W/dash.url"
  ;;
serve)
  command -v nc >/dev/null 2>&1 || { err "nc 가 없어서 서버를 띄울 수 없습니다"; exit 3; }
  NC_KIND=""
  detect_nc_kind
  [ -n "$NC_KIND" ] || { err "nc 종류(OpenBSD/traditional/busybox)를 감지하지 못했습니다"; exit 3; }
  LF=$'\n'
  is_uint "$PORT" || PORT=4787
  is_uint "$LINGER" || LINGER=600
  [ "$PORT" -ge 0 ] && [ "$PORT" -le 65535 ] || PORT=4787
  [ "$PORT" -eq 0 ] && PORT=$(( $(date +%s) % 2000 + 4000 ))
  pick_port=""
  try=$PORT
  i=0
  while [ $i -lt 20 ]; do
    if port_open "$try"; then pick_port=$try; break; fi
    try=$((try + 1)); i=$((i + 1))
  done
  [ -n "$pick_port" ] || { err "열린 포트를 찾지 못했습니다: $PORT 부터 20개 시도"; exit 1; }
  PORT="$pick_port"
  FIFO_DIR="$(mktemp -d "${TMPDIR:-/tmp}/dash-srv.XXXXXX")" || { err "임시 디렉터리 생성 실패"; exit 1; }
  trap on_term_parent TERM INT
  set -m
  serve_loop "$W" "$PORT" &
  SERVE_PID=$!
  ok=""
  i=0
  while [ $i -lt 50 ]; do
    if ! kill -0 "$SERVE_PID" 2>/dev/null; then break; fi
    if port_listening "$PORT"; then ok=1; break; fi
    sleep 0.1
    i=$((i + 1))
  done
  if [ -z "$ok" ] || ! kill -0 "$SERVE_PID" 2>/dev/null; then
    kill "$SERVE_PID" 2>/dev/null
    wait "$SERVE_PID" 2>/dev/null
    rm -rf "$FIFO_DIR"
    err "서버가 시작 즉시 종료됨 (포트 $PORT)"
    exit 1
  fi
  printf 'http://localhost:%s/\n' "$PORT" > "$W/dash.url"
  printf '%s\n' "$SERVE_PID" > "$W/dash.pid"
  printf 'DASH http://localhost:%s/\n' "$PORT"
  exec >/dev/null 2>&1
  wait_finish "$W" "$LINGER" "$SERVE_PID" "$(date +%s)"
  kill "$SERVE_PID" 2>/dev/null
  wait "$SERVE_PID" 2>/dev/null
  rm -rf "$FIFO_DIR"
  serve_cleanup
  ;;
esac
