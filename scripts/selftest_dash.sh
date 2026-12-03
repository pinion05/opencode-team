#!/usr/bin/env bash
set -uo pipefail
ROOT="$(cd "${1:-$(dirname "$0")/..}" && pwd)"
DIDX="$(cd "$(dirname "$0")" && pwd)"; S="$DIDX"
. "$S/json.sh"
W="$(mktemp -d "${TMPDIR:-/tmp}/opencode-selftest-dash.XXXXXX")" || { echo "FAIL  임시 디렉터리 생성" "mktemp 실패"; echo "---- pass=0 fail=1 skip=0"; exit 1; }
SH="$W/shadow"; mkdir -p "$SH"
for f in dash.sh dash-state.sh json.sh json.awk graph.sh swarm.sh; do [ -f "$S/$f" ] && cp -f "$S/$f" "$SH/$f"; done
if [ -f "$S/dash.html" ]; then cp -f "$S/dash.html" "$SH/dash.html"; else printf '<!doctype html><html><body><script id="dash-state" type="application/json">__STATE__</script>stub-dashboard-0824</body></html>\n' > "$SH/dash.html"; fi
DS="$SH/dash-state.sh"; DASH="$SH/dash.sh"; GSH="$SH/graph.sh"
PASS=0; FAIL=0; SKIP=0
ok()    { PASS=$((PASS + 1)); echo "PASS  $1"; }
bad()   { FAIL=$((FAIL + 1)); echo "FAIL  $1 — $2"; }
skip()  { SKIP=$((SKIP + 1)); echo "SKIP  $1 — $2"; }
check() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want=[$2] got=[$3]"; fi; }
has()   { local name="$1" needle="$2" got="$3"; [[ "$got" == *"$needle"* ]] && ok "$name" || bad "$name" "expected to contain [$needle] got=[$(printf '%s' "$got" | head -c 200)]"; }
fails() { local name="$1"; shift; if "$@" >/dev/null 2>&1; then bad "$name" "expected non-zero exit"; else ok "$name"; fi; }
nc_mod() {
  command -v nc >/dev/null 2>&1 || { echo ""; return; }
  case "$(nc -h 2>&1)" in *"OpenBSD"*) echo "o";; *) echo "t";; esac
}
server_down() {
  local d pid x
  for x in "" 1 2 3; do
    d="$W/serve$x"
    [ -d "$d" ] || continue
    pid=""
    [ -s "$d/dash.pid" ] && pid="$(tr -dc '0-9' < "$d/dash.pid" 2>/dev/null)"
    [ -n "$pid" ] && kill "$pid" 2>/dev/null
    ( "$DASH" stop "$d" >/dev/null 2>&1 ) || true
  done
  [ -d "$W/snap" ] && ( "$DASH" stop "$W/snap" >/dev/null 2>&1 ) || true
}
cleanup() {
  server_down
  [ "${KEEP:-0}" = 1 ] || rm -rf "$W"
  echo "---- pass=$PASS fail=$FAIL skip=$SKIP"
  exit $(( FAIL > 0 ? 1 : 0 ))
}
trap cleanup EXIT
trap 'exit 130' INT TERM
cd "$ROOT" || { echo "FAIL  repo root 로 이동" "$ROOT"; exit 1; }
LVL=""
http() {
  local path="$1" out="$2" line len=0
  local tries=0
  until { exec 9<>"/dev/tcp/127.0.0.1/$PORT"; } 2>/dev/null; do
    tries=$((tries + 1)); [ $tries -lt 5 ] || { LVL="(연결 실패)"; : > "$out"; : > "$out.body"; return 0; }
    sleep 0.1
  done
  printf 'GET %s HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n' "$path" >&9
  : > "$out"
  while IFS= read -r -t 3 line <&9; do
    line="${line%$'\r'}"
    printf '%s\n' "$line" >> "$out"
    [ -z "$line" ] && break
    case "$line" in [Cc]ontent-[Ll]ength:*) len="${line#*:}"; len="${len//[!0-9]/}";; esac
  done
  if [ "${len:-0}" -gt 0 ]; then head -c "$len" <&9 >> "$out" 2>/dev/null; fi
  exec 9<&- 2>/dev/null || true
  LVL="$(head -n1 "$out" 2>/dev/null)"
  sed '1,/^\r\{0,1\}$/d' "$out" > "$out.body" 2>/dev/null
  sleep 0.15
  return 0
}

mk_plan() {
  local dir="$1"
  mkdir -p "$dir"
  printf '%s' '{"run":"g1202_153000_1234","spec":"/tmp/opencode-st/spec/g.spec","started":1796190000,"nodes":[{"id":"src","op":"split","label":"README.md","inputs":[]},{"id":"sum","op":"map","label":"5줄 요약","inputs":["src"]},{"id":"side","op":"map","label":"키워드 추출","inputs":["src"]},{"id":"out","op":"reduce","label":"합치기","inputs":["sum","side"]}]}' > "$dir/plan.json"
}
mk_state() {
  local d="$1" i
  mk_plan "$d"
  mkdir -p "$d/items/src" "$d/w" "$d/out/sum" "$d/out/side"
  for i in 1 2 3 4 5; do printf 'chunk %s\n' "$i" > "$d/items/src/$i"; printf 'sum %s\n' "$i" > "$d/out/sum/$i.txt"; printf 'side %s\n' "$i" > "$d/out/side/$i.txt"; done
  wset() { printf '%s\n' "$3" > "$d/w/$1.$2.$4"; }
  wset sum 1 ses_g1202_153000_1234_sum_1 sid; wset sum 1 done st; wset sum 1 1900 ms; wset sum 1 9000 tok; wset sum 1 vibe-proxy/m1 model
  wset sum 2 ses_g1202_153000_1234_sum_2 sid; wset sum 2 done st; wset sum 2 2300 ms; wset sum 2 10000 tok; wset sum 2 vibe-proxy/m2 model
  wset sum 3 ses_g1202_153000_1234_sum_3 sid; wset sum 3 failed st; wset sum 3 4100 ms; wset sum 3 vibe-proxy/m1 model
  wset sum 4 ses_g1202_153000_1234_sum_4 sid; wset sum 4 running st; wset sum 4 vibe-proxy/m2 model
  wset sum 5 ses_g1202_153000_1234_sum_5 sid; wset sum 5 running st; wset sum 5 vibe-proxy/m1 model
}

echo "== 대시보드: 상태 조립 (dash-state.sh state, 모델 호출 없음) =="
S1="$W/st1"; mk_state "$S1"
if [ ! -f "$DS" ]; then skip "dash-state: 상태 조립" "scripts/dash-state.sh 없음(소유: dash_state)"; ST1="."
else
  ST1="$(bash "$DS" state "$S1" 2>"$W/st1.err")"; rc=$?
  [ $rc -eq 0 ] && ok "dash-state: state exit 0" || bad "dash-state: state exit 0" "rc=$rc err=[$(head -c 200 "$W/st1.err")]"
  printf '%s' "$ST1" | jcount .nodes >/dev/null 2>&1 && ok "dash-state: 출력이 파싱되는 JSON" || bad "dash-state: 출력이 파싱되는 JSON" "out=[$(printf '%s' "$ST1" | head -c 200)]"
  check "dash-state: run"      "g1202_153000_1234" "$(printf '%s' "$ST1" | jget .run 2>/dev/null)"
  check "dash-state: spec"     "/tmp/opencode-st/spec/g.spec" "$(printf '%s' "$ST1" | jget .spec 2>/dev/null)"
  check "dash-state: status"   "running" "$(printf '%s' "$ST1" | jget .status 2>/dev/null)"
  check "dash-state: started"  "1796190000" "$(printf '%s' "$ST1" | jget .started 2>/dev/null)"
  check "dash-state: 노드 순서 = 스펙 순" "src,sum,side,out" "$(printf '%s' "$ST1" | jget .nodes[].id 2>/dev/null | paste -sd, -)"
  check "dash-state: 노드 수"  "4" "$(printf '%s' "$ST1" | jcount .nodes 2>/dev/null)"
  check "dash-state: src op"   "split" "$(printf '%s' "$ST1" | jget ".nodes[0].op" 2>/dev/null)"
  check "dash-state: src items" "5" "$(printf '%s' "$ST1" | jget ".nodes[0].items" 2>/dev/null)"
  check "dash-state: src status(항목>0 = done)" "done" "$(printf '%s' "$ST1" | jget ".nodes[0].status" 2>/dev/null)"
  check "dash-state: sum status(실패 1 → failed)" "failed" "$(printf '%s' "$ST1" | jget ".nodes[1].status" 2>/dev/null)"
  check "dash-state: sum inputs 간선" "src" "$(printf '%s' "$ST1" | jget ".nodes[1].inputs[0]" 2>/dev/null)"
  check "dash-state: sum 워커 수" "5" "$(printf '%s' "$ST1" | jcount ".nodes[1].workers" 2>/dev/null)"
  check "dash-state: sum 워커 순서 1..5" "1,2,3,4,5" "$(printf '%s' "$ST1" | jget ".nodes[1].workers[].k" 2>/dev/null | paste -sd, -)"
  check "dash-state: 워커 1 status" "done" "$(printf '%s' "$ST1" | jget ".nodes[1].workers[0].status" 2>/dev/null)"
  check "dash-state: 워커 1 ms"    "1900" "$(printf '%s' "$ST1" | jget ".nodes[1].workers[0].ms" 2>/dev/null)"
  check "dash-state: 워커 1 model" "vibe-proxy/m1" "$(printf '%s' "$ST1" | jget ".nodes[1].workers[0].model" 2>/dev/null)"
  check "dash-state: 워커 1 session" "ses_g1202_153000_1234_sum_1" "$(printf '%s' "$ST1" | jget ".nodes[1].workers[0].session" 2>/dev/null)"
  check "dash-state: 워커 2 status(done)" "done" "$(printf '%s' "$ST1" | jget ".nodes[1].workers[1].status" 2>/dev/null)"
  check "dash-state: 워커 3 failed" "failed" "$(printf '%s' "$ST1" | jget ".nodes[1].workers[2].status" 2>/dev/null)"
  check "dash-state: 워커 4 running(ms 없음)" "running" "$(printf '%s' "$ST1" | jget ".nodes[1].workers[3].status" 2>/dev/null)"
  check "dash-state: 워커 4 ms 없음 → 값 없음" "" "$(printf '%s' "$ST1" | jget ".nodes[1].workers[3].ms" 2>/dev/null)"
  check "dash-state: side items(입력 5 → 워커 슬롯 5)" "5" "$(printf '%s' "$ST1" | jget ".nodes[2].items" 2>/dev/null)"
  check "dash-state: side status(워커 없음 = pending)" "pending" "$(printf '%s' "$ST1" | jget ".nodes[2].status" 2>/dev/null)"
  check "dash-state: out inputs 2개" "sum,side" "$(printf '%s' "$ST1" | jget ".nodes[3].inputs[]" 2>/dev/null | paste -sd, -)"
  check "dash-state: out items(reduce 기본 슬롯 1)" "1" "$(printf '%s' "$ST1" | jget ".nodes[3].items" 2>/dev/null)"
  check "dash-state: totals.calls(=done 워커 수 2)" "2" "$(printf '%s' "$ST1" | jget .totals.calls 2>/dev/null)"
  check "dash-state: totals.tokens(.tok 합 9000+10000)" "19000" "$(printf '%s' "$ST1" | jget .totals.tokens 2>/dev/null)"
  check "dash-state: totals.failed" "1" "$(printf '%s' "$ST1" | jget .totals.failed 2>/dev/null)"
  check "dash-state: totals 전부 숫자(따옴표 없음)" "number" "$(printf '%s' "$ST1" | jtype .totals.done 2>/dev/null)"
  check "dash-state: 숫자 필드 따옴표 없음(started)" "number" "$(printf '%s' "$ST1" | jtype .started 2>/dev/null)"
  printf '%s' "$ST1" | jhas .totals.done >/dev/null 2>&1 && printf '%s' "$ST1" | jhas .totals.calls >/dev/null 2>&1 && printf '%s' "$ST1" | jhas .totals.running >/dev/null 2>&1 && printf '%s' "$ST1" | jhas .totals.pending >/dev/null 2>&1 && ok "dash-state: totals 6필드 모두 있음" || bad "dash-state: totals 6필드 모두 있음" "누락"
  WSALL="$(printf '%s' "$ST1" | jlist '.nodes[].workers[].status' 2>/dev/null || true)"
  check "dash-state: totals.calls = done 워커 수(응답 전체)" "$(printf '%s\n' "$WSALL" | grep -c '^done$')" "$(printf '%s' "$ST1" | jget .totals.calls 2>/dev/null)"
  check "dash-state: totals.failed = failed 워커 수" "$(printf '%s\n' "$WSALL" | grep -c '^failed$')" "$(printf '%s' "$ST1" | jget .totals.failed 2>/dev/null)"
  check "dash-state: totals.tokens = .tok 파일 합(9000+10000)" "19000" "$(printf '%s' "$ST1" | jget .totals.tokens 2>/dev/null)"

  S0="$W/st0"; mkdir -p "$S0"
  out0="$(bash "$DS" state "$S0" 2>/dev/null)"; rc=$?
  [ $rc -eq 0 ] && ok "dash-state: plan.json 없음 → exit 0" || bad "dash-state: plan.json 없음 → exit 0" "rc=$rc"
  check "dash-state: plan.json 없음 → status=waiting 또는 pending" "wait" "$(printf '%s' "$out0" | jget .status 2>/dev/null | cut -c1-4)"
  check "dash-state: plan.json 없음 → nodes 0" "0" "$(printf '%s' "$out0" | jcount .nodes 2>/dev/null)"

  S2="$W/st2"; mk_plan "$S2"; mkdir -p "$S2/items/src" "$S2/w"
  : > "$S2/items/src/1"; printf 'garbage\n' > "$S2/w/src.9.st"; printf 'nope\n' > "$S2/w/sum.1.ms"
  out2="$(bash "$DS" state "$S2" 2>/dev/null)"; rc=$?
  [ $rc -eq 0 ] && ok "dash-state: 잘못된 조각(숫자 아님·고아 .st)에도 exit 0" || bad "dash-state: 잘못된 조각에도 exit 0" "rc=$rc"
  check "dash-state: 고아 .st(입력 없는 노드 항목 아님)는 워커로 안 셈" "0" "$(printf '%s' "$out2" | jcount ".nodes[0].workers" 2>/dev/null)"

  SD="$W/stdone"; mk_state "$SD"; printf 'done\t3\t9000\t1\n' > "$SD/done"
  outD="$(bash "$DS" state "$SD" 2>/dev/null)"
  check "dash-state: done 파일 → run.status" "done" "$(printf '%s' "$outD" | jget .status 2>/dev/null)"
  printf 'failed\n' > "$SD/done"
  outF="$(bash "$DS" state "$SD" 2>/dev/null)"
  check "dash-state: done 실패 1개 → run.status failed" "failed" "$(printf '%s' "$outF" | jget .status 2>/dev/null)"

  printf '%s' "$ST1" | jcount .nodes >/dev/null 2>&1 && bash "$DS" state "$W/does-not-exist-$$" >/dev/null 2>&1 && ok "dash-state: 없는 work_dir 에도 죽지 않음" || bad "dash-state: 없는 work_dir 에도 죽지 않음" "rc≠0 또는 출력 깨짐"
fi
if [ -s "$W/st1.err" ]; then echo "NOTE  dash-state stderr: $(head -c 200 "$W/st1.err")"; fi

echo "== 대시보드: 서버 serve (dash.sh, nc 필요, 모델 호출 없음) =="
NCM="$(nc_mod)"
run_serve() {
  local attempt="$1" SV PORT URL i rc=0
  SV="$W/serve$attempt"; mk_state "$SV"
  PORT=0
  [ -n "$PORT" ] || { echo "no-port"; return 3; }
  ( setsid bash "$DASH" serve "$SV" --port "$PORT" --linger 30 >"$W/serve$attempt.out" 2>"$W/serve$attempt.err" & echo $! > "$W/serve$attempt.pid" ) >/dev/null 2>&1
  i=0
  while [ $i -lt 30 ]; do
    [ -s "$SV/dash.url" ] && break
    i=$((i + 1)); sleep 0.1
  done
  if [ ! -s "$SV/dash.url" ]; then
    if grep -q 'nc' "$W/serve$attempt.err" 2>/dev/null && grep -qi '없' "$W/serve$attempt.err" 2>/dev/null; then
      echo "nc-missing"; return 4
    fi
    ( "$DASH" stop "$SV" >/dev/null 2>&1 ) || true
    echo "start-timeout(url 없음)"; return 2
  fi
  URL="$(head -n1 "$SV/dash.url" 2>/dev/null | tr -d '[:space:]')"
  PORT="$(printf '%s' "$URL" | sed -n 's#.*:\([0-9]*\)/\{0,1\}$#\1#p')"
  if [ -z "$PORT" ]; then
    ( "$DASH" stop "$SV" >/dev/null 2>&1 ) || true
    echo "start-timeout(포트 파싱 실패 url=[$URL])"; return 2
  fi
  URL="$(head -n1 "$SV/dash.url" 2>/dev/null | tr -d '[:space:]')"
  has "serve: dash.url = http://localhost:PORT/" "http://localhost:" "$URL"
  check "serve: dash.pid 기록" "1" "$([ -s "$SV/dash.pid" ] && echo 1 || echo 0)"
  http "/" "$W/h0"
  has "serve: GET / 상태줄 200" "200" "$LVL"; [ "${LVL#*200}" != "$LVL" ] || rc=1
  [ -s "$W/h0.body" ] && ok "serve: GET / HTML 본문 길이>0 ($(wc -c < "$W/h0.body" | tr -d ' ') bytes)" || { bad "serve: GET / HTML 본문 길이>0" "본문 비어 있음"; rc=1; }
  if grep -q 'stub-dashboard-0824' "$SH/dash.html" 2>/dev/null; then
    has "serve: GET / dash.html 로 스텁 전송" "stub-dashboard-0824" "$(cat "$W/h0.body" 2>/dev/null)"
  else
    has "serve: GET / 첫 줄 = dash.html 첫 줄" "$(sed -n '1p' "$SH/dash.html" 2>/dev/null)" "$(sed -n '1p' "$W/h0.body" 2>/dev/null)"
    has "serve: GET / 안에 대시보드 상태 슬롯(script#dash-state)" 'id="dash-state"' "$(cat "$W/h0.body" 2>/dev/null)"
  fi
  http "/state.json" "$W/h1"
  has "serve: GET /state.json 상태줄 200" "200" "$LVL"; [ "${LVL#*200}" != "$LVL" ] || rc=1
  has "serve: /state.json Cache-Control: no-store" "no-store" "$(printf '%s\n' "$LVL"; head -n6 "$W/h1" | tr 'A-Z' 'a-z')"
  if printf '%s' "$(cat "$W/h1.body" 2>/dev/null)" | jcount .nodes >/dev/null 2>&1; then ok "serve: /state.json 본문이 파싱되는 JSON"; else bad "serve: /state.json 본문이 파싱되는 JSON" "body=[$(head -c 200 "$W/h1.body" 2>/dev/null)]"; rc=1; fi
  check "serve: /state.json run" "g1202_153000_1234" "$(jget .run < "$W/h1.body" 2>/dev/null)"
  if [ -f "$DS" ]; then
    local direct; direct="$(bash "$DS" state "$SV" 2>/dev/null)"
    for f in run status totals.calls totals.tokens totals.failed totals.done totals.running totals.pending; do
      check "serve: /state.json .$f = dash-state 값" "$(printf '%s' "$direct" | jget ".$f" 2>/dev/null)" "$(jget ".$f" < "$W/h1.body" 2>/dev/null)"
    done
    check "serve: /state.json nodes 수 = dash-state" "$(printf '%s' "$direct" | jcount .nodes 2>/dev/null)" "$(jcount .nodes < "$W/h1.body" 2>/dev/null)"
    check "serve: /state.json 노드 id 순서 = dash-state" "$(printf '%s' "$direct" | jget .nodes[].id 2>/dev/null | paste -sd, -)" "$(jget .nodes[].id < "$W/h1.body" 2>/dev/null | paste -sd, -)"
  fi
  http "/nope/doesnotexist" "$W/h2"
  has "serve: GET /없는것 → 404" "404" "$LVL"; [ "${LVL#*404}" != "$LVL" ] || rc=1
  ( "$DASH" stop "$SV" >/dev/null 2>&1 ) || true
  i=0; while [ $i -lt 30 ] && [ -s "$SV/dash.pid" ]; do i=$((i + 1)); sleep 0.1; done
  [ ! -s "$SV/dash.pid" ] && ok "serve: stop 후 dash.pid 삭제" || { bad "serve: stop 후 dash.pid 삭제" "dash.pid 남음"; rc=1; }
  i=0; while [ $i -lt 20 ]; do ( exec 3<>"/dev/tcp/127.0.0.1/$PORT" ) 2>/dev/null || break; exec 3<&- 3>&- 2>/dev/null || true; i=$((i + 1)); sleep 0.1; done
  if ( exec 3<>"/dev/tcp/127.0.0.1/$PORT" ) 2>/dev/null; then exec 3<&- 3>&- 2>/dev/null; bad "serve: stop 후 포트 닫힘" "포트 $PORT 여전히 열림"; rc=1; else ok "serve: stop 후 포트 닫힘"; fi
  return $rc
}
if [ -z "$NCM" ]; then
  skip "serve: nc 가 없어 라이브 서버 검사 전체" "nc 없음 → 그래프는 스냅샷 대체 경로"
elif [ ! -f "$DASH" ]; then
  skip "serve: 서버 검사 전체" "scripts/dash.sh 없음(소유: dash_server)"
else
  srv_rc=2; srv_try=0
  while [ $srv_try -lt 3 ]; do
    srv_try=$((srv_try + 1))
    run_serve $srv_try; srv_rc=$?
    case $srv_rc in
      0|1) break ;;
      4) break ;;
      2|3) [ $srv_try -lt 3 ] && sleep 0.3 ;;
    esac
  done
  if [ "$srv_rc" -eq 4 ]; then
    skip "serve: 라이브 서버 검사" "nc 없음(exit 3)"
  elif [ "$srv_rc" -eq 2 ] || [ "$srv_rc" -eq 3 ]; then
    bad "serve: 3회 시도 후에도 시작 실패" "rc=$srv_rc err=[$(head -c 200 "$W/serve$srv_try.err" 2>/dev/null)]"
  elif [ $srv_try -gt 1 ]; then
    echo "NOTE  serve: ${srv_try}번째 시도에서 시작 성공(포트 경합 흡수)"
  fi
fi
for ef in "$W"/serve*.err; do [ -s "$ef" ] && echo "NOTE  $(basename "$ef"): $(head -c 200 "$ef")"; done

echo "== 대시보드: snapshot (__STATE__ → 실제 JSON, 모델 호출 없음) =="
if [ ! -f "$DASH" ]; then
  skip "snapshot: 정적 스냅샷" "scripts/dash.sh 없음(소유: dash_server)"
else
  SN="$W/snap"; mk_state "$SN"
  printf '<!doctype html><html><body><script id="dash-state" type="application/json">__STATE__</script>snap-body</body></html>\n' > "$SH/dash.html"
  bash "$DASH" snapshot "$SN" >"$W/snap.out" 2>"$W/snap.err"; rc=$?
  [ $rc -eq 0 ] && ok "snapshot: exit 0" || bad "snapshot: exit 0" "rc=$rc err=[$(head -c 200 "$W/snap.err")]"
  OUTHTML="$SN/dashboard.html"
  [ -s "$OUTHTML" ] || OUTHTML="$(ls "$SN"/*.html 2>/dev/null | grep -v '/dash\.html$' | head -n1)"
  [ -s "$OUTHTML" ] && ok "snapshot: dashboard.html 생성(>0 bytes)" || bad "snapshot: dashboard.html 생성" "없음/fail: $(ls "$SN" 2>/dev/null | paste -sd, -)"
  content="$( { [ -f "$OUTHTML" ] && tr -d '\r' < "$OUTHTML"; } 2>/dev/null )"
  [[ "$content" != *"__STATE__"* ]] && ok "snapshot: __STATE__ 자리표시가 더 이상 없음" || bad "snapshot: __STATE__ 자리표시 제거" "__STATE__ 가 남음"
  embedded="$(printf '%s' "$content" | sed -n 's#.*<script id="dash-state" type="application/json">\(.*\)</script>.*#\1#p' | head -n1)"
  printf '%s' "$embedded" | jcount .nodes >/dev/null 2>&1 && ok "snapshot: 삽입된 본문이 파싱되는 JSON" || bad "snapshot: 삽입된 본문이 파싱되는 JSON" "embedded=[$(printf '%s' "$embedded" | head -c 200)]"
  if [ -f "$DS" ]; then
    direct="$(bash "$DS" state "$SN" 2>/dev/null)"
    check "snapshot: 삽입 run = dash-state" "$(printf '%s' "$direct" | jget .run 2>/dev/null)" "$(printf '%s' "$embedded" | jget .run 2>/dev/null)"
    check "snapshot: 삽입 nodes 수 = dash-state" "$(printf '%s' "$direct" | jcount .nodes 2>/dev/null)" "$(printf '%s' "$embedded" | jcount .nodes 2>/dev/null)"
    check "snapshot: 삽입 totals.calls = dash-state" "$(printf '%s' "$direct" | jget .totals.calls 2>/dev/null)" "$(printf '%s' "$embedded" | jget .totals.calls 2>/dev/null)"
  fi
  has "snapshot: HTML 나머지 보존" "snap-body" "$content"
  if [ -f "$S/swarm-dash.html" ]; then
    cp -f "$S/swarm-dash.html" "$SH/swarm-dash.html"
    bash "$DASH" snapshot "$SN" --ui swarm-dash.html >/dev/null 2>&1
    swc="$(tr -d '\r' < "$SN/dashboard.html" 2>/dev/null)"
    has "snapshot(swarm UI): JS 안의 __STATE__ sentinel 은 그대로(자리표시자 1곳만 치환)" 't === "__STATE__"' "$swc"
    check "snapshot(swarm UI): 줄 수 보존(개행 붕괴 없음)" "$(wc -l < "$S/swarm-dash.html" | tr -d ' ')" "$(printf '%s\n' "$swc" | wc -l | tr -d ' ')"
    if command -v node >/dev/null 2>&1; then
      awk '/<script>/{ f = 1; next } /<\/script>/{ f = 0 } f' "$SN/dashboard.html" > "$W/main.js"
      node --check "$W/main.js" >/dev/null 2>&1 && ok "snapshot(swarm UI): 주입 뒤 JS 가 파싱됨(node --check)" || bad "snapshot(swarm UI): 주입 뒤 JS 가 파싱됨(node --check)" "$(node --check "$W/main.js" 2>&1 | grep -v '^$' | head -c 160)"
    else skip "snapshot(swarm UI): 주입 뒤 JS 파싱" "node 없음"; fi
  fi
fi

echo "== 대시보드: graph.sh plan 은 --dash 와 무관 (모델 호출 없음) =="
printf 'c = split README.md 2\ns = map c "3줄 요약" --cap 3\nr = reduce s "두 요약을 합쳐 3줄로"\n' > "$W/d.spec"
P_WORK="$W/plan_base"; rm -rf "$P_WORK"
B1="$(bash "$GSH" plan "$W/d.spec" --work "$P_WORK" 2>&1)"; rc1=$?
[ $rc1 -eq 0 ] && ok "graph plan: exit 0" || bad "graph plan: exit 0" "rc=$rc1 out=[$(printf '%s' "$B1" | head -c 200)]"
has "graph plan: 최종 노드 표시(기존)" "← 최종(메인에 출력)" "$B1"
has "graph plan: 호출 합계(2+1)" "워커 호출 합계 3회" "$B1"
if grep -q -- '--dash' "$GSH" 2>/dev/null; then
  P_WORK2="$W/plan_dash"; rm -rf "$P_WORK2"
  B2="$(bash "$GSH" plan "$W/d.spec" --work "$P_WORK2" 2>&1)"; rc2=$?
  [ $rc2 -eq 0 ] && ok "graph plan: --dash 미지정도 exit 0" || bad "graph plan: --dash 미지정도 exit 0" "rc=$rc2"
  check "graph plan: --dash 없을 때 출력이 기존과 동일" "$B1" "$B2"
  B3="$(bash "$GSH" plan "$W/d.spec" --work "$P_WORK" 2>&1)"
  check "graph plan: 반복 실행 출력 동일(비결정 요소 없음)" "$B1" "$B3"
  [[ "$B2" != *"http://"* ]] && ok "graph plan: plan 은 대시보드 주소를 찍지 않음" || bad "graph plan: plan 은 대시보드 주소를 찍지 않음" "$(printf '%s' "$B2" | grep http:// | head -1)"
else
  skip "graph plan: --dash 유무 출력 동일" "graph.sh 에 --dash 가 아직 없음(소유: dash_graph)"
fi
fails "graph plan: 없는 spec" bash "$GSH" plan /nonexistent/spec.txt
fails "graph plan: 정의 안 된 입력 노드" bash "$GSH" plan "$W/nodesuch.spec"
