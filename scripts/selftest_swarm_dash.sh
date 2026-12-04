#!/usr/bin/env bash
set -uo pipefail
S="$(cd "$(dirname "$0")" && pwd)"
PASS=0; FAIL=0; SKIP=0
ok()    { PASS=$((PASS + 1)); echo "PASS  $1"; }
bad()   { FAIL=$((FAIL + 1)); echo "FAIL  $1 — $2"; }
skip()  { SKIP=$((SKIP + 1)); echo "SKIP  $1 — $2"; }
check() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want=[$3] got=[$2]"; fi; }
has()   { local name="$1" got="$2" needle="$3"; if grep -qF -- "$needle" <<<"$got"; then ok "$name"; else bad "$name" "expected to contain [$needle] got=[$(printf '%s' "$got" | head -c 200)]"; fi; }
NCM=""
command -v nc >/dev/null 2>&1 && NCM=1

W="$(mktemp -d "${TMPDIR:-/tmp}/opencode-selftest-swdash.XXXXXX")"; T="$W/http"; mkdir -p "$T"
TG="sd$$"; TA="${TG}a"; TB="${TG}b"; TC="${TG}c"; TD="${TG}d"; TE="${TG}e"; TF="${TG}f"; WKROOT="${TMPDIR:-/tmp}/opencode-swarm"
http() {
  local port="$1" path="$2" line len=0 tries=0 status=""
  until { exec 9<>"/dev/tcp/127.0.0.1/$port"; } 2>/dev/null; do
    tries=$((tries + 1)); [ $tries -lt 8 ] || return 1
    sleep 0.1
  done
  printf 'GET %s HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n' "$path" >&9
  : > "$T/hdr"
  while IFS= read -r -t 5 line <&9; do
    line="${line%$'\r'}"
    printf '%s\n' "$line" >> "$T/hdr"
    case "$line" in HTTP/*) status="${line#* }"; status="${status%% *}";; [Cc]ontent-[Ll]ength:*) len="${line#*:}"; len="${len//[!0-9]/}";; esac
    [ -z "$line" ] && break
  done
  : > "$T/body"
  if [ "${len:-0}" -gt 0 ]; then head -c "$len" <&9 > "$T/body" 2>/dev/null; fi
  exec 9<&- 2>/dev/null
  [ "$status" = 200 ] && [ -n "$len" ] && [ "$(wc -c < "$T/body" | tr -d ' ')" = "$len" ]
}
get() {
  local port="$1" path="$2" i
  for i in 1 2 3 4 5 6; do
    if http "$port" "$path"; then cat "$T/body"; return 0; fi
    sleep 0.15
  done
  return 1
}
url_of() { local u="$1"; u="${u#*대시보드 }"; u="${u%% —*}"; printf '%s' "${u%/}"; }
port_of() { local u="${1#*localhost:}"; printf '%s' "${u%%/*}"; }
newstate() { ST="$(mktemp -d "${TMPDIR:-/tmp}/opencode-swdash-st.XXXXXX")"; mkdir -p "$ST/sessions" "$ST/prompts"; }
cleanup() { for d in "$WKROOT/$TA" "$WKROOT/$TB" "$WKROOT/$TC" "$WKROOT/$TF"; do [ -f "$d/dash.pid" ] && bash "$S/dash.sh" stop "$d" >/dev/null 2>&1; rm -rf "$d"; done; rm -rf "$W"; echo "---- pass=$PASS fail=$FAIL skip=$SKIP"; exit $(( FAIL > 0 ? 1 : 0 )); }
trap cleanup EXIT
printf 'a :: 조사 A\nb :: 조사 B\nc :: 조사 C\n' > "$W/chunks.txt"
SPAWN() { ( cd "$W" && FAKE_STATE="$ST" OC_BIN="$S/selftest_fake_opencode.sh" bash "$S/swarm.sh" spawn chunks.txt --parent ses_me --models p/m1,p/m2 "$@" ); }
wait_done() { local i; for i in $(seq 1 80); do [ -f "$1/done" ] && return 0; sleep 0.25; done; return 1; }

echo "== 스웜 대시보드: 상태 조립 (빈 inputs 칸이 뒤 칸을 밀지 않는다) =="
D="$W/us"; mkdir -p "$D/w"
printf '{"run":"u","spec":"swarm","started":1,"mode":"swarm","parent":"p","nodes":[{"id":"u","op":"swarm","label":"L","inputs":[],"items":8}]}' > "$D/plan.json"
s="$(bash "$S/dash-state.sh" state "$D")"
has "swarm state: mode" "$s" '"mode": "swarm"'
has "swarm state: inputs [] 그대로" "$s" '"inputs": []'
has "swarm state: items 는 계획값(8)" "$s" '"items": 8'
check "swarm state: 미투입 8 = pending" "$(printf '%s' "$s" | sed -n 's/.*\("totals": {[^}]*}}\).*/\1/p')" '"totals": {"calls": 0, "tokens": 0, "failed": 0, "done": 0, "running": 0, "pending": 8}}'
printf 'pending' > "$D/w/u.3.st"; printf 'ses_x' > "$D/w/u.3.sid"; printf 'done' > "$D/w/u.5.st"; printf 'failed' > "$D/w/u.6.st"
s="$(bash "$S/dash-state.sh" state "$D")"
has "swarm state: pending 워커는 running 으로 안 묶임" "$s" '"k": 3, "session": "ses_x", "status": "pending"'
check "swarm state: totals(done 1·failed 1·running 0·pending 6)" "$(printf '%s' "$s" | sed -n 's/.*\("totals": {[^}]*}}\).*/\1/p')" '"totals": {"calls": 1, "tokens": 0, "failed": 1, "done": 1, "running": 0, "pending": 6}}'
g="$W/g"; mkdir -p "$g/w" "$g/items/s"
printf '{"run":"g","spec":"g.spec","started":1,"nodes":[{"id":"s","op":"split","label":"README.md 12","inputs":["README.md","12"]},{"id":"m","op":"map","label":"q","inputs":["s"]}]}' > "$g/plan.json"
touch "$g/items/s/01" "$g/items/s/02"
s="$(bash "$S/dash-state.sh" state "$g")"
has "graph state 회귀: split inputs 2개" "$s" '"inputs": ["README.md","12"]'
has "graph state 회귀: split items 2" "$s" '"items": 2'
[ -s "$S/swarm-dash.sh" ] && [ -s "$S/swarm-dash.html" ] || { bad "스웜 대시보드 파일" "swarm-dash.sh / swarm-dash.html 없음"; exit 1; }

echo "== 스웜 대시보드: --dash 플래그 (dry-run) =="
( cd "$W" && bash "$S/swarm.sh" spawn chunks.txt --tag "$TD" --parent ses_me --models p/m1 --dry-run --dash=4799 > "$W/d.out" 2> "$W/d.err" ); rc=$?
check "dry-run + --dash=4799 는 exit 0" "$rc" "0"
check "dry-run 은 프롬프트 3개" "$(grep -c "담당:" "$W/d.out")" "3"
grep -q "대시보드" "$W/d.out" && bad "dry-run 은 대시보드를 띄우지 않음" "stdout 에 주소" || ok "dry-run 은 대시보드를 띄우지 않음"
( cd "$W" && bash "$S/swarm.sh" spawn chunks.txt --tag "$TE" --parent ses_me --models p/m1 --dry-run --dash --dash-linger abc >/dev/null 2> "$W/l.err" ); grep -q "정수 초" "$W/l.err" && ok "--dash-linger 는 정수 초만" || bad "--dash-linger 는 정수 초만" "$(head -c 120 "$W/l.err")"
( cd "$W" && bash "$S/swarm.sh" spawn chunks.txt --tag "$TE" --parent ses_me --models p/m1 --dry-run --no-dash > "$W/nd.out" 2>&1 ); rc=$?
check "--no-dash + --dry-run 은 exit 0" "$rc" "0"
grep -q "대시보드" "$W/nd.out" && bad "--no-dash 는 대시보드를 안 띄운다" "stdout 에 주소" || ok "--no-dash 는 대시보드를 안 띄운다"

if [ -z "$NCM" ]; then
  skip "spawn --dash 서버 검사(1~3)" "nc 없음 → 스웜은 스냅샷 경로"
else
echo "== 1. spawn --dash(공백 형 포트 0 = 자동) 첫 줄 주소 · 수명 주기 =="
newstate; A="$WKROOT/$TA"; rm -rf "$A"
SPAWN --tag "$TA" --dash 0 --dash-linger 4 > "$W/s1.out" 2> "$W/s1.err"; rc=$?
check "spawn rc" "$rc" "0"
first="$(head -n 1 "$W/s1.out")"; U1="$(url_of "$first")"; P1="$(port_of "$U1")"
case "$first" in "[swarm.sh] 대시보드 http://localhost:"*"/ — 이 주소를 사용자에게 그대로 전달하세요(브라우저는 열지 않습니다)"*) ok "첫 줄 = 대시보드 주소 + 전달 지시";; *) bad "첫 줄 = 대시보드 주소 + 전달 지시" "[$first]";; esac
[ -f "$A/dash.url" ] && [ -f "$A/dash.pid" ] && [ -f "$A/spawn.pid" ] && [ -f "$A/spawn.done" ] && ok "dash.url·dash.pid·spawn.pid·spawn.done 기록" || bad "dash.url·dash.pid·spawn.pid·spawn.done 기록" "누락"
check "spawn.done = 발사/생략/실패" "$(cat "$A/spawn.done" 2>/dev/null)" "3 0 0"
has "plan.json mode=swarm·parent·items(숫자)" "$(cat "$A/plan.json" 2>/dev/null)" '"mode": "swarm", "parent": "ses_me"'
gp="$(cat "$A/graph.pid" 2>/dev/null)"
if [ -n "$gp" ] && grep -qa "swarm-dash.sh" "/proc/$gp/cmdline" 2>/dev/null; then ok "graph.pid = 갱신기 pid(spawn 이 아니라)"; else bad "graph.pid = 갱신기 pid(spawn 이 아니라)" "[$gp]"; fi
wait_done "$A" && ok "전 워커 끝나면 done 기록" || bad "전 워커 끝나면 done 기록" "timeout"
check "done 파일(앞 4필드; 5번째는 경과 초)" "$(cut -f1-4 "$A/done" 2>/dev/null)" "$(printf 'done\t3\t0\t0')"
st="$(get "$P1" /state.json)"
has "state: mode swarm" "$st" '"mode": "swarm"'
has "state: run" "$st" "\"run\": \"${TA}\""
has "state: 노드 op swarm·inputs []·items 3" "$st" '"op": "swarm", "label": "스웜 3명", "inputs": [], "items": 3'
has "state: 워커 sid/status/ms" "$st" "\"session\": \"ses_swarm_${TA}_1\", \"status\": \"done\", \"ms\":"
dn="$(grep -oF '"status": "done"' <<<"$st" | wc -l | tr -d ' ')"
check "state: done 개수(run+node+3)" "$dn" "5"
page="$(get "$P1" /)"
has "GET / = swarm-dash.html" "$page" "<title>swarm 대시보드</title>"
has "GET / 은 /state.json 폴링" "$page" "/state.json"
for i in $(seq 1 6); do has "GET / 본문 완전($i)" "$(get "$P1" /)" "requestAnimationFrame(loop)"; has "GET state.json 본문 완전($i)" "$(get "$P1" /state.json)" '"totals"'; sleep 0.15; done
if http "$P1" / && grep -qi "cache-control: no-store" "$T/hdr"; then ok "GET / Cache-Control: no-store"; else bad "GET / Cache-Control: no-store" "[$(head -c 120 "$T/hdr" | tr '\n' '|')]"; fi
[ -s "$A/dashboard.html" ] && ok "종료 시 dashboard.html 스냅샷" || bad "종료 시 dashboard.html 스냅샷" "없음"
has "스냅샷 안에 상태 JSON" "$(cat "$A/dashboard.html" 2>/dev/null)" "\"run\": \"${TA}\""
for i in $(seq 1 30); do kill -0 "$gp" 2>/dev/null || break; sleep 0.2; done
kill -0 "$gp" 2>/dev/null && bad "갱신기는 done 뒤 종료" "살아 있음" || ok "갱신기는 done 뒤 종료"
sleep 5
if ( exec 3<>"/dev/tcp/127.0.0.1/$P1" ) 2>/dev/null; then exec 3<&- 3>&- 2>/dev/null; bad "linger(4초) 뒤 서버 자동 종료" "포트 still 열림"; bash "$S/dash.sh" stop "$A" >/dev/null 2>&1; else ok "linger(4초) 뒤 서버 자동 종료"; fi
[ ! -f "$A/dash.pid" ] && [ ! -f "$A/dash.url" ] && ok "자동 종료 후 dash.pid·dash.url 삭제" || bad "자동 종료 후 dash.pid·dash.url 삭제" "남음"

echo "== 1b. --dash 없이도 기본으로 대시보드 · --no-dash 는 안 띄움 =="
newstate; NB="$WKROOT/${TG}n"; rm -rf "$NB"
SPAWN --tag "${TG}n" --dash-linger 4 > "$W/n1.out" 2> "$W/n1.err"; rc=$?
check "flags 없이 spawn rc" "$rc" "0"
case "$(head -n 1 "$W/n1.out")" in "[swarm.sh] 대시보드 http://localhost:"*"/ — 이 주소를 사용자에게 그대로 전달하세요(브라우저는 열지 않습니다)"*) ok "기본값: 첫 줄 = 대시보드 주소 + 전달 지시";; *) bad "기본값: 첫 줄 = 대시보드 주소 + 전달 지시" "[$(head -n 1 "$W/n1.out")] $(head -c 200 "$W/n1.err")";; esac
wait_done "$NB" && ok "기본값: done 까지 진행" || bad "기본값: done 까지 진행" "timeout"
bash "$S/dash.sh" stop "$NB" >/dev/null 2>&1; rm -rf "$NB"
newstate; NC2="$WKROOT/${TG}x"; rm -rf "$NC2"
SPAWN --tag "${TG}x" --no-dash --dash-linger 4 > "$W/n2.out" 2> "$W/n2.err"; rc=$?
check "--no-dash spawn rc" "$rc" "0"
grep -q '대시보드' "$W/n2.out" && bad "--no-dash: stdout 에 대시보드 없음" "[$(head -n 1 "$W/n2.out")]" || ok "--no-dash: stdout 에 대시보드 없음"
[ -d "$NC2" ] && bad "--no-dash: 작업 디렉터리 안 만듦" "$NC2" || ok "--no-dash: 작업 디렉터리 안 만듦"
[ -f "$NC2/dashboard.html" ] && bad "--no-dash: 스냅샷도 안 남김" "$NC2/dashboard.html" || ok "--no-dash: 스냅샷도 안 남김"
rm -rf "$NC2"

echo "== 2. --dash=PORT 형 · 같은 tag 재실행은 옛 조각을 지우고 서버를 재사용 · stop 은 갱신기도 끈다 =="
newstate; B="$WKROOT/$TB"; rm -rf "$B"; P2=$(( (RANDOM % 1500) + 4200 ))
SPAWN --tag "$TB" "--dash=$P2" --dash-linger 120 > "$W/s2.out" 2> "$W/s2.err"; rc=$?
check "spawn(--dash=PORT) rc" "$rc" "0"
U2="$(url_of "$(head -n 1 "$W/s2.out")")"; PT="$(port_of "$U2")"; P3="$PT"
case "$U2" in http://localhost:[0-9]*) ok "--dash=PORT 형이 주소를 찍음";; *) bad "--dash=PORT 형이 주소를 찍음" "[$U2]";; esac
[ "$PT" -ge "$P2" ] && [ "$PT" -le "$((P2 + 19))" ] && ok "지정 포트(점유 시 +1): $PT" || bad "지정 포트(점유 시 +1)" "want $P2..$((P2+19)) got $PT"
wait_done "$B" && ok "2번째 스웜 done" || bad "2번째 스웜 done" "timeout"
pid2="$(cat "$B/dash.pid")"
printf 'zzz' > "$B/w/$TB.1.st"
SPAWN --tag "$TB" "--dash=$P2" --dash-linger 120 > "$W/s3.out" 2> "$W/s3.err"; rc=$?
check "같은 tag 재실행 rc" "$rc" "0"
U3="$(url_of "$(head -n 1 "$W/s3.out")")"
check "재실행: 옛 서버를 끄고 같은 포트 재사용" "$U3" "$U2"
kill -0 "$pid2" 2>/dev/null && bad "재실행: 옛 서버 종료" "살아 있음" || ok "재실행: 옛 서버 종료"
wait_done "$B" && ok "재실행 done" || bad "재실행 done" "timeout"
st3="$(get "$P3" /state.json)"
grep -q zzz <<<"$st3" && bad "재실행: 꽂아둔 stale 조각이 사라짐" "zzz 남음" || ok "재실행: 꽂아둔 stale 조각이 사라짐"
has "재실행 상태는 처음부터 다시 조립" "$st3" '"totals": {"calls": 3, "tokens": 0, "failed": 0, "done": 3, "running": 0, "pending": 0}'
gp2="$(cat "$B/graph.pid")"
bash "$S/dash.sh" stop "$B" >/dev/null 2>&1; sleep 0.5
kill -0 "$gp2" 2>/dev/null && bad "dash.sh stop 은 스웜 갱신기도 끝낸다" "갱신기 살아 있음" || ok "dash.sh stop 은 스웜 갱신기도 끝낸다"

echo "== 2b. --no-dash 로 띄운 스웜에 같은 tag 로 재실행 = 대시보드 attach(#112) =="
newstate; F="$WKROOT/$TF"; rm -rf "$F"; P5=$(( (RANDOM % 1500) + 4200 )); TC0=$(( ($(date +%s) - 60) * 1000 ))
SPAWN --tag "$TF" --no-dash > "$W/s6.out" 2> "$W/s6.err"; rc=$?
check "attach: 1차(--no-dash) rc" "$rc" "0"
grep -q "대시보드" "$W/s6.out" && bad "attach: 1차(--no-dash)에는 주소가 없다" "주소 찍힘" || ok "attach: 1차(--no-dash)에는 주소가 없다"
for k in 1 2 3; do printf '%s' "$TC0" > "$ST/sessions/ses_swarm_${TF}_$k/t_created"; printf '%s' "$((TC0 + 5000))" > "$ST/sessions/ses_swarm_${TF}_$k/t_updated"; done
SPAWN --tag "$TF" "--dash=$P5" --dash-linger 120 > "$W/s7.out" 2> "$W/s7.err"; rc=$?
check "attach: 재실행(--dash) rc" "$rc" "0"
has "attach: 발사는 건너뛴다(0/3·생략 3)" "$(cat "$W/s7.err")" "발사 0/3 (생략 3"
case "$(head -n 1 "$W/s7.out")" in "[swarm.sh] 대시보드 http://localhost:"*) ok "attach: stdout 첫 줄은 대시보드 주소";; *) bad "attach: stdout 첫 줄은 대시보드 주소" "[$(head -n 1 "$W/s7.out")]";; esac
check "attach: spawn.done = 0 3 0" "$(cat "$F/spawn.done" 2>/dev/null)" "0 3 0"
wait_done "$F" && ok "attach: done" || bad "attach: done" "timeout"
check "attach: done = done·3개·실패 0" "$(cut -f1-2,4 "$F/done" 2>/dev/null)" "$(printf 'done\t3\t0')"
check "attach: t0 = 세션 생성 시각(attach 시각이 아니다)" "$(cat "$F/w/$TF.1.t0" 2>/dev/null) $(cat "$F/w/$TF.3.t0" 2>/dev/null)" "$((TC0 / 1000)) $((TC0 / 1000))"
check "attach: ms = 세션 생성~종료(5000ms)" "$(cat "$F/w/$TF.1.ms" 2>/dev/null) $(cat "$F/w/$TF.2.ms" 2>/dev/null) $(cat "$F/w/$TF.3.ms" 2>/dev/null)" "5000 5000 5000"
has "attach: state 워커 3개 done" "$(get "$P5" /state.json)" '"totals": {"calls": 3, "tokens": 0, "failed": 0, "done": 3, "running": 0, "pending": 0}'
bash "$S/dash.sh" stop "$F" >/dev/null 2>&1

echo "== 3. 생성 실패 워커 → spawn 이 끝난 뒤 실행 중이 없으면 failed 로 확정 =="
newstate; C="$WKROOT/$TC"; rm -rf "$C"
( cd "$W" && FAKE_STATE="$ST" FAKE_FAIL_CREATE="ses_swarm_${TC}_2" OC_BIN="$S/selftest_fake_opencode.sh" bash "$S/swarm.sh" spawn chunks.txt --tag "$TC" --parent ses_me --models p/m1,p/m2 --dash 0 --dash-linger 4 > "$W/s4.out" 2> "$W/s4.err" ); rc=$?
check "생성 실패 1개면 spawn rc 1" "$rc" "1"
U4="$(url_of "$(head -n 1 "$W/s4.out")")"; P4="$(port_of "$U4")"
wait_done "$C" && ok "미생성 워커가 있어도 done 까지 진행" || bad "미생성 워커가 있어도 done 까지 진행" "timeout(정리 규칙 미발동)"
check "done = failed·2·0·1" "$(cut -f1-4 "$C/done" 2>/dev/null)" "$(printf 'failed\t2\t0\t1')"
st4="$(get "$P4" /state.json)"
has "미생성 워커 #2 = failed(세션 없음)" "$st4" '"k": 2, "session": "", "status": "failed"'
has "런 상태 failed" "$st4" '"status": "failed", "started"'
bash "$S/dash.sh" stop "$C" >/dev/null 2>&1
fi

echo "== 4. nc 없음: 서버 생략, 끝나면 스냅샷, 첫 줄에 경로 =="
if ! command -v strace >/dev/null 2>&1 || [ ! -d /proc/self ]; then skip "nc 없음 경로" "strace 또는 /proc 없음 — 제한 PATH 목록을 만들 수 없음"
else
  newstate; NB="$WKROOT/$TB"; rm -rf "$NB"
  SPAWN --tag "$TB" --dash 0 --dash-linger 4 >/dev/null 2>&1
  [ -f "$NB/dash.pid" ] && bash "$S/dash.sh" stop "$NB" >/dev/null 2>&1
  rm -f "$W/exec.log"
  ( cd "$W" && FAKE_STATE="$ST" OC_BIN="$S/selftest_fake_opencode.sh" timeout 60 strace -f -e trace=execve -qq -s 300 -o "$W/exec.log" bash "$S/swarm.sh" spawn chunks.txt --tag "$TB" --parent ses_me --models p/m1,p/m2 --dash 0 --dash-linger 4 >/dev/null 2>&1 )
  [ -f "$NB/dash.pid" ] && bash "$S/dash.sh" stop "$NB" >/dev/null 2>&1
  NBIN="$W/nonc"; rm -rf "$NBIN"; mkdir -p "$NBIN"
  for c in $(grep -o 'execve("[^"]*"' "$W/exec.log" | sed 's/execve("//; s/"$//' | awk -F/ '{print $NF}' | sort -u); do
    [ "$c" = nc ] && continue; p="$(command -v "$c" 2>/dev/null)" && [ -x "$p" ] && ln -sf "$p" "$NBIN/$c"
  done
  newstate; rm -rf "$NB"
  ( cd "$W" && FAKE_STATE="$ST" OC_BIN="$S/selftest_fake_opencode.sh" PATH="$NBIN" bash "$S/swarm.sh" spawn chunks.txt --tag "$TB" --parent ses_me --models p/m1,p/m2 --dash 0 --dash-linger 4 > "$W/s5.out" 2> "$W/s5.err" ); rc=$?
  check "nc 없음 spawn rc" "$rc" "0"
  case "$(head -n 1 "$W/s5.out")" in "[swarm.sh] nc 가 없어 라이브 대시보드는 생략"*"/opencode-swarm/$TB/dashboard.html") ok "첫 줄 = nc 없음 안내 + 스냅샷 경로";; *) bad "첫 줄 = nc 없음 안내 + 스냅샷 경로" "[$(head -n 1 "$W/s5.out")] $(head -c 200 "$W/s5.err")";; esac
  [ -f "$NB/dash.url" ] && bad "nc 없음: dash.url 없음" "생성됨" || ok "nc 없음: dash.url 없음"
  wait_done "$NB" && ok "nc 없음: 갱신기는 done 까지 돈다" || bad "nc 없음: 갱신기는 done 까지 돈다" "timeout"
  [ -s "$NB/dashboard.html" ] && ok "nc 없음: dashboard.html 스냅샷" || bad "nc 없음: dashboard.html 스냅샷" "없음"
  rm -rf "$NB"
fi
