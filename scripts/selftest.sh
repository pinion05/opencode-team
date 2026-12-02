#!/usr/bin/env bash
# selftest.sh — team.sh 회귀 테스트(엣지케이스 배터리). 토큰이 드는 검사는 저가 모델 1개 세션만 쓴다. python·jq 없이 돈다(파싱은 공용 JSON 라이브러리).
# usage: bash scripts/selftest.sh [--full] [--model provider/model] [--keep]
#   기본: 모델 호출 0 검사(즉시, 무료).  --full: 모델 호출 검사 포함(무료 라우터는 예산 소진 시 exit 2).
set -uo pipefail
T="$(cd "$(dirname "$0")" && pwd)/team.sh"; SW="$(dirname "$T")/swarm.sh"; G="$(dirname "$T")/graph.sh"
. "$(dirname "$T")/json.sh"   # 공용 JSON 라이브러리(jget/jlist/jcount) — 회귀 테스트도 python 없이 응답을 읽는다
cd "$(dirname "$0")/.." || exit 1          # 상대경로 검사 기준
W=${TMPDIR:-/tmp}/opencode-selftest; mkdir -p "$W"
MODEL="${SELFTEST_MODEL:-$(TEAM_QUIET=1 "$T" model test 2>/dev/null)}"   # model.config 의 SELFTEST_MODEL (env/--model 이 우선)
KEEP=0
FULL=0   # 1 = 모델 호출 검사까지(응답·전달·병렬·스웜·아카이브). 기본은 모델 호출 0 검사만 — 무료 라우터 예산이 작아서(실측).
while [ $# -gt 0 ]; do case "$1" in --model) MODEL="$2"; shift 2;; --full) FULL=1; shift;; --keep) KEEP=1; shift;; *) echo "unknown $1"; exit 1;; esac; done
# OC_BIN 해소: 환경값·PATH 를 존중한다. 전엔 'A || B && C' precedence 로 ~/.opencode/bin 이 있으면 무조건 덮어썼다(이슈 #22).
OC_BIN="${OC_BIN:-$(command -v opencode || true)}"
if [ -z "$OC_BIN" ]; then for c in "$HOME/.opencode/bin/opencode" "$HOME/.local/bin/opencode" /usr/local/bin/opencode; do [ -x "$c" ] && OC_BIN="$c" && break; done; fi
raw() { "$OC_BIN" api "$@" 2>/dev/null; }
# 세션 밖(CI·도커·cron)에서도 돈다: 세션/설정이 있어야만 의미 있는 검사는 SKIP 으로 세고 실패로 세지 않는다(이슈 #8, #10).
OPENCODE_SESSION_ID="${OPENCODE_SESSION_ID:-}"; SESS=1; [ -n "$OPENCODE_SESSION_ID" ] || SESS=0
TAG="selftest_$(date +%s)_$$"; MADE=(); PASS=0; FAIL=0; SKIP=0
skip() { SKIP=$((SKIP+1)); echo "SKIP  $1 — $2"; }
# 프리플라이트: 기본 모델이 살아 있나. 무료 라우터 한도 소진은 회귀 실패(exit 1)가 아니라 exit 2 로 구분한다.
[ "$FULL" = 1 ] || true
if [ "$FULL" = 1 ]; then
PF="$("$T" new "selftest preflight" --model "$MODEL" --agent general 2>&1)"; case "$PF" in ses_*) ;; *) echo "PREFLIGHT FAIL: 모델 세션 생성 불가 — $PF"; exit 2;; esac
MADE+=("$PF"); PFO="$(TEAM_FREE_RETRY=0 "$T" say "$PF" 'Reply exactly: PING' --timeout 60 2>&1)"
case "$PFO" in *PING*) echo "preflight ok: $MODEL";; *free-limit*|*quota*) echo "PREFLIGHT FAIL: 모델 사용 한도 소진 ($MODEL) — 잠시 후 재시도하거나 SELFTEST_MODEL=provider/model 로 다른 모델 지정"; exit 2;; *) echo "PREFLIGHT FAIL: $PFO"; exit 2;; esac
fi
ok()   { PASS=$((PASS+1)); echo "PASS  $1"; FREE_HITS=0; }
bad()  { FAIL=$((FAIL+1)); echo "FAIL  $1 — $2"
  case "$2" in *free-limit*|*quota*) FREE_HITS=$((FREE_HITS+1));; *) FREE_HITS=0;; esac
  if [ "${FREE_HITS:-0}" -ge 2 ]; then echo "모델 사용 한도 연속 소진($MODEL) — 중단합니다 (exit 2). 잠시 후 재시도하거나 SELFTEST_MODEL=provider/model 로 지정하세요."; exit 2; fi; }
check(){ local name="$1" want="$2" got="$3"; [ "$got" = "$want" ] && ok "$name" || bad "$name" "want=[$want] got=[$got]"; }
has()  { local name="$1" needle="$2" got="$3"; [[ "$got" == *"$needle"* ]] && ok "$name" || bad "$name" "expected to contain [$needle] got=[$(printf '%s' "$got" | head -c 200)]"; }
cleanup() {
  [ $KEEP = 1 ] || for s in "${MADE[@]:-}"; do [ -n "$s" ] && [ "$s" != "${OPENCODE_SESSION_ID:-}" ] && "$T" kill "$s" >/dev/null 2>&1; done
  [ $KEEP = 1 ] || rm -rf "${W:-/tmp/opencode-selftest}"
  echo "---- pass=$PASS fail=$FAIL skip=$SKIP$([ $SESS = 0 ] && echo ' (세션 밖: 세션 의존 검사는 건너뜀)')"; exit $(( FAIL > 0 ? 1 : 0 ))
}
trap cleanup EXIT
LAST=""; mk() { LAST="$("$T" new "$1" --id "$2" --model "$MODEL" "${@:3}" 2>&1)" && MADE+=("$LAST"); }   # 서브셸에서 부르지 말 것(MADE 가 닿지 않음)
fails() { local name="$1"; shift; if "$@" >/dev/null 2>&1; then bad "$name" "expected non-zero exit"; else ok "$name"; fi; }
idles() { local n; n="$(raw session.message.list --param "sessionID=$1" --param type=idle --param limit=50 | jcount .data 2>/dev/null)" || n=0; echo "$n"; }

echo "== 유닛 (say/read 메시지 추출, 모델 호출 없음) =="
unit_out="$(bash "$(dirname "$T")/selftest_unit.sh" "$T")"
printf '%s\n' "$unit_out"
PASS=$((PASS + $(printf '%s\n' "$unit_out" | grep -c '^PASS'))); FAIL=$((FAIL + $(printf '%s\n' "$unit_out" | grep -c '^FAIL')))

echo "== team.sh 파서·인코딩 (모델 호출 없음) =="
X0=ses_doesnotexist0000000000
has "parse: 모르는 플래그는 거절(#27)" "unknown flag --bogus" "$("$T" info "$X0" --bogus 2>&1)"
has "parse: 초과 위치 인자는 거절(#27)" "위치 인자는 0~1 개" "$("$T" info "$X0" extra 2>&1)"
has "parse: --k=v 형식(#27)" "opencode api session.message.list" "$("$T" read "$X0" --last=3 2>&1 | head -1)"
has "parse: '--' 종결자(#28)" "session.prompt 실패" "$("$T" send -- "$X0" "-x" 2>&1 | head -1)"   # -- 뒤는 전부 위치 인자라 1개만 받아 usage 에러(플래그 오류가 아님)
fails "parse: --id 값 없음" $T send "$X0" x --id
has "parse: 값 없는 플래그에 =값 은 거절(#47)" "값 없는 플래그" "$("$T" send "$X0" x --queue=0 2>&1)"
has "parse: --k= 빈 값은 다음 토큰을 삼키지 않음(#48)" "--id 에 값이 필요" "$("$T" send "$X0" x --id= --queue 2>&1)"
has "encode: '@json:' 로 시작하는 제목은 문자열 그대로(#30)" "ses_${TAG}_jj" "$("$T" new '@json:{"a":1}' --id "ses_${TAG}_jj" 2>&1)"; MADE+=("ses_${TAG}_jj")
check "encode: 제목이 변조되지 않음" '@json:{"a":1}' "$("$T" info "ses_${TAG}_jj" | sed -n 's/^title  : //p')"
"$T" send "ses_${TAG}_jj" '@json:false' --no-resume >/dev/null 2>&1 && ok "encode: '@json:false' 본문은 문자열로 전송(#30)" || bad "encode: '@json:false' 본문은 문자열로 전송(#30)" "전송 실패"
mkdir -p "$HOME/.selftest_cwd_$$"; LAST="$("$T" new "cwd~" --id "ses_${TAG}_ct" --cwd "~/.selftest_cwd_$$" 2>&1)"; [[ "$LAST" == ses_* ]] && MADE+=("$LAST")
check "new: --cwd '~' 확장(#20)" "$HOME/.selftest_cwd_$$" "$("$T" info "ses_${TAG}_ct" | sed -n 's/^cwd    : //p')"; rmdir "$HOME/.selftest_cwd_$$" 2>/dev/null || true
has "new: --cwd 안의 따옴표는 JSON 주입이 안 됨(#30)" "디렉터리 없음" "$("$T" new x --id "ses_${TAG}_inj" --cwd '/tmp/opencode/q","x":"y' 2>&1)"
check "new: 주입 시도로 세션 안 생김" "0" "$("$T" ls --roots --search "x" --limit 1 2>/dev/null | grep -c "ses_${TAG}_inj")"

echo "== swarm split/models 견고성 (모델 호출 없음) =="
W=${TMPDIR:-/tmp}/opencode-selftest; mkdir -p "$W"
rm -rf "$W/sp2"; "$SW" split README.md 3 "$W/sp2" >/dev/null; "$SW" split README.md 2 "$W/sp2" >/dev/null
check "split: 재실행하면 옛 조각을 지움(#25)" "2" "$(ls "$W/sp2" | wc -l | tr -d ' ')"
seq 1 400 | awk '{print "line " $1}' > "$W/big.txt"; "$SW" split "$W/big.txt" 120 "$W/sp3" >/dev/null
o=$("$SW" spawn --chunk-dir "$W/sp3" --task t --dry-run | grep '^--- #' | sed -n '11p;100p;101p')
check "spawn --chunk-dir: 100조각 이상 번호순(#26)" "chunk_11.txt|chunk_100.txt|chunk_101.txt" "$(echo "$o" | awk -F "[()]" '{for (i = 2; i <= NF; i += 2) if ($i ~ /^chunk_/) print $i}' | paste -sd'|')"
has "models: 프리셋 목록은 비어도 계속 출력(#23)" "이름에" "$("$SW" models 2>&1)"

echo "== 유닛: swarm 오케스트레이션 · send 재시도 (가짜 서버, 모델 호출 없음) =="
swarm_out="$(bash "$(dirname "$T")/selftest_swarm.sh" "$(cd "$(dirname "$0")/.." && pwd)")"
printf '%s\n' "$swarm_out" | grep -v '^----'
PASS=$((PASS + $(printf '%s\n' "$swarm_out" | grep -c '^PASS'))); FAIL=$((FAIL + $(printf '%s\n' "$swarm_out" | grep -c '^FAIL')))

echo "== model.config (team.sh model) =="
[ -n "$("$T" model test 2>/dev/null)" ] && ok "model: test 지정됨" || bad "model: test 지정됨" "model.config 의 SELFTEST_MODEL 이 비어 있다"
check "model: all 에 config 경로" "1" "$("$T" model all 2>/dev/null | grep -c '^config')"
if [ -n "$("$T" model swarm 2>/dev/null)" ]; then
  n=0; for m in $("$T" model swarm 2>/dev/null); do n=$((n+1)); done
  check "model: swarm 2종 이상" "2+" "$([ $n -ge 2 ] && echo "2+" || echo "$n")"
  check "model: N 번째 조회" "$("$T" model swarm 2>/dev/null | awk '{print $2}')" "$("$T" model swarm 2 2>/dev/null)"
else skip "model: swarm 2종 이상·N 번째 조회" "SWARM_MODELS 비어 있음"; fi
WM="$("$T" model worker 2>/dev/null)"
if [ -n "$WM" ]; then
  LAST="$("$T" new "worker-default" --id "ses_${TAG}_wm" 2>&1)"; [[ "$LAST" == ses_* ]] && MADE+=("$LAST")
  check "new: --model 생략 → WORKER_MODEL 반영" "$WM" "$("$T" info "$LAST" | sed -n 's/.*model: //; s/ | variant.*//p')"
else skip "new: --model 생략 → WORKER_MODEL 반영" "WORKER_MODEL 비어 있음(빈 모델로 만들어지는 것이 기본 동작)"; fi
fails "model: N 범위 초과"        $T model swarm 99
fails "model: N 정수 아님"        $T model swarm x

echo "== 검증(세션 안 생김) =="
fails "new: 잘못된 모델 형식"       $T new x --model nogoodformat
fails "new: 없는 모델"              $T new x --model "$("$T" model test 2>/dev/null | cut -d/ -f1)/nope"
fails "new: 없는 provider"          $T new x --model nope/nope
fails "new: 없는 variant"           $T new x --model "$MODEL#ultra"
fails "new: 없는 agent"             $T new x --agent nosuchagent
fails "new: 잘못된 id"              $T new x --id bad_id
fails "new: 없는 cwd"               $T new x --cwd /nonexistent/dir
fails "new: 파일을 cwd"             $T new x --cwd /etc/hostname
fails "new: 빈 제목"                $T new ""
fails "new: 없는 부모"              $T new x --parent ses_doesnotexist0000000000
fails "info: 없는 세션"             $T info ses_doesnotexist0000000000
fails "read: --last 0"              $T read ses_doesnotexist0000000000 --last 0
fails "read: --last abc"            $T read ses_doesnotexist0000000000 --last abc
fails "kill: 자기 자신"             $T kill "${OPENCODE_SESSION_ID:-ses_doesnotexist0000000000}"
X=ses_doesnotexist0000000000
has "에러가 한 줄" "opencode api session.get 실패" "$("$T" info $X 2>&1 | head -1)"

echo "== 생성 =="
TITLE='q"uo\te $HOME `x` ; rm -rf / — 한글 🚀'
mk "$TITLE" "ses_${TAG}_a" || { bad "new" "생성 실패: $LAST"; exit 1; }; A=$LAST
check "new: 지정한 id 로 생성" "ses_${TAG}_a" "$A"
check "new: 특수문자 제목 보존" "$TITLE" "$("$T" info "$A" | sed -n 's/^title  : //p')"
# variant 검사는 variant 가 있는 모델로(기본 무료 라우터 big-pickle 은 variant 없음)
VM="$("$T" model variant 2>/dev/null || true)"; [ -n "$VM" ] || VM="$MODEL"
"$OC_BIN" models 2>/dev/null | grep -qxF -- "$VM" || VM="$MODEL"
mk "variant" "ses_${TAG}_v" --model "${VM}#low"; V=$LAST
if [[ "$V" == ses_* ]]; then check "new: #low variant 반영" "low" "$("$T" info "$V" | sed -n 's/.*variant: //p')"; else echo "SOFT  new: #low variant — variant 있는 모델 없음($VM)"; fi
mk "cwd" "ses_${TAG}_b" --cwd ./scripts; B=$LAST; r=$?
if [ $r -eq 0 ]; then check "new: 상대 cwd → 절대경로" "$(cd "$(dirname "$0")/.." && pwd)/scripts" "$("$T" info "$B" | sed -n 's/^cwd    : //p')"; else bad "new: 상대 cwd → 절대경로" "$B"; fi
check "new: 같은 id 재호출 = 멱등" "$A" "$("$T" new "다른 제목" --id "ses_${TAG}_a")"
check "new: 멱등 — 제목 안 바뀜" "$TITLE" "$("$T" info "$A" | sed -n 's/^title  : //p')"

echo "== 동일성 (API vs subagent 도구, 생성만 — 모델 호출 없음) =="
jgetn() { local v; v="$(jget "$1" 2>/dev/null)" || { echo None; return; }; echo "$v"; }   # 없는 키는 None (예전 python 버전의 .get() 관례)
NP=$(raw session.create -d '{"parentID":"'"$A"'","title":"api default","agent":"general"}' | jget .data.id); [ -n "$NP" ] && MADE+=("$NP")
v=$(raw session.get --param "sessionID=$NP" | jgetn .data.model.id); check "API 자식: 모델 미지정 → 빈(실행 때 config 기본)" "None" "$v"
v=$(raw session.get --param "sessionID=$NP" | jgetn .data.permissions); check "API 자식: 권한 미상속(키 없음)" "None" "$v"
PP=$(raw session.create -d '{"parentID":"'"$A"'","title":"api perms","agent":"general","permissions":[{"action":"browser","resource":"*","effect":"allow"}]}' | jget .data.id); [ -n "$PP" ] && MADE+=("$PP")
v=$(raw session.get --param "sessionID=$PP" | jlist '.data.permissions[].effect' 2>/dev/null | paste -sd, -); check "API 자식: permissions 명시 → 반영" "allow" "$v"
has "PATH 유실에도 OC_BIN 절대경로 해소" "id     :" "$(env PATH=/usr/bin:/bin "$T" info "$A" 2>&1 | head -1)"   # whoami 대신 info — 세션 밖에서도 된다

echo "== 스웜 기본 (swarm.sh, 모델 호출 없음) =="
SW="$(dirname "$T")/swarm.sh"; ST="st${TAG}"
if [ "$("$OC_BIN" models 2>/dev/null | grep -c .)" -gt 0 ]; then
has "swarm models: 프리셋 섹션" "프리셋" "$("$SW" models)"
check "swarm models: 프리셋 = model.config" "$("$T" model swarm 2>/dev/null | tr ' ' '\n' | sort | tr '\n' ' ')" "$("$SW" models | sed -n '/^프리셋/,/^무료/p' | grep '^  ' | sed 's/^  //' | sort | tr '\n' ' ')"
"$SW" split README.md 4 "$W/sp" >/dev/null; check "swarm split: N 등분 파일 수" "4" "$(ls "$W/sp" | wc -l | tr -d ' ')"
else skip "swarm models: 프리셋" "opencode models 가 비어 있음(이 환경엔 provider 없음)"; fi
check "swarm split: 비어 있지 않은 줄 보존" "$(grep -c . README.md)" "$(cat "$W/sp"/chunk_*.txt | grep -c .)"
printf '# 주석\necho :: run: echo OK . In the LAST line of your summary write exactly: W1_OK\ndate :: run: sleep 5 ; date . In the LAST line of your summary write exactly: W2_OK\n\n' > "$W/chunks.txt"
fails "swarm spawn: 없는 chunks 파일" $SW spawn /nonexistent/chunks.txt --tag x
has "swarm spawn: 잘못된 tag 사유" "--tag 는" "$("$SW" spawn "$W/chunks.txt" --tag "bad tag!" 2>&1)"
na0=$("$T" ls --parent "$A" | wc -l); o=$("$SW" spawn "$W/chunks.txt" --models nope/nope --parent "$A" --tag "$ST" 2>&1 >/dev/null); rc=$?
[ $rc -eq 1 ] && ok "swarm spawn: 전부 실패 시 exit 1" || bad "swarm spawn: 전부 실패 시 exit 1" "rc=$rc"
has "swarm spawn: 전부 실패 시 요약 0/2" "발사 0/2" "$o"; has "swarm spawn: #2 사유까지 모움" "#2 생성:" "$o"
check "swarm spawn: 전부 실패 시 세션 안 생김" "$na0" "$("$T" ls --parent "$A" | wc -l | tr -d ' ')"
mk "swarmroot" "ses_${TAG}_root" >/dev/null; RT="$LAST"
n0=$("$T" ls --parent "$RT" | wc -l | tr -d ' ')
o=$("$SW" spawn "$W/chunks.txt" --dry-run --tag dry --parent "$RT"); check "swarm dry-run: 프롬프트 2개만 출력" "2" "$(printf '%s\n' "$o" | grep -c '^---')"
has "swarm dry-run: 세션 밖에서도 프롬프트 미리보기(이슈 #9)" "--- #1" "$(env -u OPENCODE_SESSION_ID "$SW" spawn "$W/chunks.txt" --dry-run --tag dry 2>&1)"
check "swarm dry-run: 세션 안 생김" "$n0" "$("$T" ls --parent "$RT" | wc -l | tr -d ' ')"
o=$("$SW" spawn --chunk-dir "$W/sp" --task "3줄 요약" --dry-run --tag dry --parent "$RT"); has "swarm chunk-dir dry-run: 본문 인라인" "<h1" "$o"; has "swarm chunk-dir dry-run: 담당 줄" "담당: sp 조각 2/4 — 3줄 요약" "$o"
mk "[${ST}] #1 대기" "ses_swarm_${ST}_1" --parent "$RT" >/dev/null; mk "[${ST}] #3 대기" "ses_swarm_${ST}_3" --parent "$RT" >/dev/null
o=$("$SW" status "$ST" --parent "$RT"); has "swarm status: 미투입(생성만 됨) 감지" "미투입" "$o"; has "swarm status: 집계에 미투입 2" "미투입 2" "$o"; has "swarm status: 없음(생성 실패) 감지" "없음(생성 실패) #2" "$o"

echo "== 그래프 기본 (graph.sh, 모델 호출 없음) =="
G="$(dirname "$T")/graph.sh"; printf 'c = split README.md 4\ns = map c "3줄 요약" --cap 3\nm = reduce s "3개씩 묶기" --group 3\nf = reduce m "통합"\n' > "$W/g.spec"
r0=$("$T" ls --roots --search "[g:" --limit 50 | wc -l | tr -d ' ')
o=$("$G" plan "$W/g.spec" --work "$W/gplan" 2>&1); has "graph plan: 최종 노드 표시" "← 최종(메인에 출력)" "$o"; has "graph plan: 호출 합계(4+2+1)" "워커 호출 합계 7회" "$o"
check "graph plan: 세션 안 생김" "$r0" "$("$T" ls --roots --search "[g:" --limit 50 | wc -l | tr -d ' ')"
printf 'x = map nope "q"\n' > "$W/gbad.spec"; fails "graph plan: 정의 안 된 입력 노드" $G plan "$W/gbad.spec"
fails "graph: 없는 spec" $G plan /nonexistent/spec.txt

if [ "$FULL" = 1 ]; then
echo "== 응답 =="
has "say: 정상 응답" "ALIVE_OK" "$("$T" say "$A" 'Reply with exactly: ALIVE_OK' --timeout 150)"
check "wait: idle 즉시 반환" "idle" "$("$T" wait "$A" --timeout 20)"
BIG="START-$(printf '가나다 \\"q\\" \\\\ $x 🚀%.0s' {1..1500})-END"   # ≈37KB, 따옴표·백슬래시·이모지 섞임(python 버전과 같은 문자열)
MID=$("$T" send "$A" "$BIG") && has "send: 30k 다중줄 텍스트" "steer" "$MID"
"$T" wait "$A" --timeout 60 >/dev/null; has "read --all: 큰 텍스트 보존" "-END" "$("$T" read "$A" --all | head -c 400000)"
# 모델이 "아무 말도 하지 마"를 가끔 어긴다(실측 2회 중 1회) — 순응 의존 검사는 최대 3회 재시도.
for try in 1 2 3; do
  o=$("$T" say "$A" 'Run the shell command `pwd` and then say absolutely nothing. Do not output any text.' --timeout 60 2>&1); r=$?
  [ $r -eq 1 ] && break; sleep 1
done
if [ "$r" -eq 1 ]; then
  has "say: 텍스트 없는 응답 → exit 1" "응답 텍스트가 없습니다" "$o"
else
  echo "SOFT  say: 텍스트 없는 응답 → 모델이 3회 모두 빈 답을 만들지 못함: out=[$(printf '%s' "$o" | head -c 60)]"
fi
BRK=$(raw session.create -d '{"title":"broken","agent":"general","model":{"providerID":"nope","id":"nope"}}' | jget .data.id); MADE+=("$BRK")
o=$("$T" say "$BRK" "hi" --timeout 60 2>&1); r=$?; [ $r -eq 1 ] && has "say: 고장 모델 → run failed" "run failed" "$o" || bad "say: 고장 모델 → run failed" "rc=$r out=[$o]"
has "info: last run 실패 표시" "last run: failed" "$("$T" info "$BRK")"

BC=$(raw session.create -d '{"parentID":"'"$A"'","title":"broken child","agent":"general","model":{"providerID":"nope","id":"nope"}}' | jget .data.id); [ -n "$BC" ] && MADE+=("$BC")
"$T" send "$BC" "hi" --id "msg_${TAG}_bc" >/dev/null 2>&1; sleep 2
has "고장 모델 자식: info 에 failed" "last run: failed" "$("$T" info "$BC")"

echo "== 전달 =="
n0=$(idles "$A")
for i in 1 2 3 4 5; do "$T" send "$A" "STEER_$i: remember the word S$i ." >/dev/null; done
"$T" wait "$A" --timeout 150 >/dev/null
all=$("$T" read "$A" --all); for i in 1 2 3 4 5; do has "rapid steer: S$i 전달" "S$i" "$all"; done
# 실행 수는 모델 속도에 달렸다(실측: 빠른 모델은 첫 steer 에 바로 답해 2번의 실행이 됨) — 경성 검사는 전달(위)만, 실행 수는 관측.
echo "NOTE  rapid steer: $(( $(idles "$A") - n0 ))번의 실행으로 처리 (1 이면 한 실행에 합류, 2 여도 유실은 없음)"
ot=$("$T" read "$A" --all --tools | grep -c '\[tool None\]'); [ "$ot" = 0 ] && ok "read --tools: 도구 이름이 None 이 아님(#13)" || bad "read --tools: 도구 이름이 None 이 아님(#13)" "$("$T" read "$A" --all --tools | grep '\[tool None\]' | head -1)"
has "read --tools: 도구 이름 표시(#13)" "[tool shell]" "$("$T" read "$A" --all --tools)"
"$T" send "$A" 'Run shell (timeout 60000): sleep 8; echo BASE . Then reply exactly BASEQ_OK.' >/dev/null; sleep 2
o=$("$T" say "$A" 'Reply exactly: QQ_OK' --queue --timeout 150 2>&1); has "say --queue: 새 답 출력(#33)" "QQ_OK" "$o"
[[ "$o" != *BASEQ_OK* ]] && ok "say --queue: 실행 중 세션에 보내도 직전 실행의 응답은 출력 안 함(#33)" || bad "say --queue: 실행 중 세션에 보내도 직전 실행의 응답은 출력 안 함(#33)" "$o"
"$T" send "$A" "DORMANT_A (reply DORMANT_A_SEEN)" --no-resume >/dev/null; "$T" send "$A" "DORMANT_B (reply DORMANT_B_SEEN)" --no-resume >/dev/null
check "inbox: dormant 2건 대기" "2" "$("$T" inbox "$A" | wc -l | tr -d ' ')"
"$T" send "$A" "WAKE (reply WAKE_SEEN)" >/dev/null; "$T" wait "$A" --timeout 150 >/dev/null
all=$("$T" read "$A" --all); has "dormant+wake: A" "DORMANT_A_SEEN" "$all"; has "dormant+wake: B" "DORMANT_B_SEEN" "$all"; has "dormant+wake: wake" "WAKE_SEEN" "$all"
check "inbox: 전달 후 비어 있음" "0" "$("$T" inbox "$A" | wc -l | tr -d ' ')"
IDEM="msg_${TAG}_idem"; n0=$(idles "$A"); r1=$("$T" send "$A" "IDEM first" --id "$IDEM"); "$T" wait "$A" --timeout 60 >/dev/null
r2=$("$T" send "$A" "IDEM again" --id "$IDEM"); sleep 1
has "멱등 msg id: 원본 반환(새 메시지 없음)" "$IDEM" "$r2"
check "멱등 msg id: 메시지 중복 없음" "1" "$(raw session.message.list --param "sessionID=$A" --param type=user --param limit=200 | jlist '.data[].id' 2>/dev/null | grep -cxF -- "$IDEM")"
check "멱등 msg id: 그래도 세션은 1회 깨어남" "$((n0+2))" "$(idles "$A")"
"$T" cancel "$A" "$IDEM" >/dev/null 2>&1 && ok "cancel: 이미 전달된 항목 = no-op" || bad "cancel: 이미 전달된 항목 = no-op" "에러"
has "queue: idle 세션엔 즉시 전달" "QUEUE_OK" "$("$T" say "$A" 'Reply exactly: QUEUE_OK' --queue --timeout 150)"
"$T" notify "$A" "NOTICE test" --label "n" --no-resume >/dev/null; has "notify --no-resume: inbox 에 synthetic" "synthetic" "$("$T" inbox "$A")"
NID=$("$T" inbox "$A" | awk '{print $1}'); "$T" cancel "$A" "$NID" >/dev/null; check "cancel: inbox 비움" "0" "$("$T" inbox "$A" | wc -l | tr -d ' ')"

echo "== 병렬 · 타임아웃 · 중단 =="
has "say: 직전 응답이 재출력되지 않음" "SOLO_B_OK" "$("$T" say "$A" 'Reply exactly: SOLO_B_OK' --timeout 150)"
o=$("$T" say "$A" 'Reply exactly: SOLO_B_OK' --timeout 150); [[ "$o" != *SOLO_B_OK* ]] && bad "say: 직전 응답이 재출력되지 않음" "$o" || ok "say: 직전 응답이 재출력되지 않음(2연속)"
# 병렬 say 는 보장 대상이 아님(한 실행에 합쳐져 모델이 일부 요청을 누락 — 실측). 각 호출이 에러 없이 끝나는지만 본다.
for i in 1 2 3; do ( "$T" say "$A" "Reply exactly: P${i}_OK" --timeout 150 >"$W/ot_p$i" 2>&1; echo $? >"$W/rc_p$i" ) & done; wait
for i in 1 2 3; do [ "$(cat "$W/rc_p$i")" = 0 ] && [ -s "$W/ot_p$i" ] && ok "병렬 say ×3: 호출 $i 정상 종료" || bad "병렬 say ×3: 호출 $i 정상 종료" "rc=$(cat "$W/rc_p$i") out=[$(head -c 120 "$W/ot_p$i")]"; done
n=0; for i in 1 2 3; do grep -q "P${i}_OK" "$W"/ot_p* && n=$((n+1)); done; echo "NOTE  병렬 say: 토큰 $n/3 이 응답에 보임 (3 미만이면 모델이 일부 요청을 누락한 것 — 세션당 say 는 직렬로)"
"$T" send "$A" 'Run shell (timeout 60000): sleep 40; echo DONE . Then reply FINISHED.' >/dev/null; sleep 3
o=$("$T" say "$A" 'Reply exactly: LATE' --timeout 4 2>&1); r=$?; [ $r -eq 124 ] && has "say: 실행 중 타임아웃 → exit 124" "아직 실행 중" "$o" || bad "say: 실행 중 타임아웃 → exit 124" "rc=$r out=[$o]"
o=$("$T" wait "$A" --timeout 2 2>/dev/null); r=$?; [ $r -eq 124 ] && check "wait: 타임아웃 시 running 출력" "running" "$o" || bad "wait: 타임아웃 시 running 출력" "rc=$r out=[$o]"
has "stop: 실행 중 세션 중단" "interrupted" "$("$T" stop "$A" 2>&1)"; sleep 1   # 응답 형태가 바뀌어도(불리언/객체) 중단 자체를 본다(#51)
check "interrupt 후 대기 steer 는 inbox 에 남음" "1" "$("$T" inbox "$A" | wc -l | tr -d ' ')"
for m in $("$T" inbox "$A" | awk '{print $1}'); do "$T" cancel "$A" "$m" >/dev/null; done
has "info: last run interrupted" "last run: interrupted" "$("$T" info "$A")"
has "read: 마지막 실행 상태 표시" "[last run: interrupted]" "$("$T" read "$A")"

echo "== 스웜 (swarm.sh, 실서버) =="
SR="sr${TAG}"; M1="$("$T" model swarm 1 2>/dev/null)"
fails "swarm spawn: 세션 밖 + --parent 없음" env -u OPENCODE_SESSION_ID "$SW" spawn "$W/chunks.txt" --tag "$SR"
o=$("$SW" spawn "$W/chunks.txt" --tag "$SR" --parent "$RT" --cap 3 2>/dev/null); has "swarm spawn: 결정적 id #1" "ses_swarm_${SR}_1" "$o"; has "swarm spawn: 결정적 id #2" "ses_swarm_${SR}_2" "$o"
check "swarm spawn: 모델 라운드로빈(2개 상이)" "2" "$(printf '%s\n' "$o" | awk '{print $3}' | sort -u | wc -l | tr -d ' ')"
has "swarm status: 직후엔 running" "running" "$("$SW" status "$SR" --parent "$RT")"
"$T" wait "ses_swarm_${SR}_1" --timeout 150 >/dev/null; "$T" wait "ses_swarm_${SR}_2" --timeout 150 >/dev/null
o=$("$SW" status "$SR" --parent "$RT"); has "swarm status: 완료 후 idle" "idle" "$o"; has "swarm status: 마지막 실행 succeeded" "succeeded" "$o"; has "swarm status: 집계 줄" "성공 2" "$o"
has "swarm 워커 보고: W1_OK" "W1_OK" "$("$T" read "ses_swarm_${SR}_1")"
ucount() { local n; n="$(raw session.message.list --param "sessionID=$1" --param type=user --param limit=50 | jcount .data 2>/dev/null)" || n=0; echo "$n"; }
u0="$(ucount "ses_swarm_${SR}_1")"
o=$("$SW" spawn "$W/chunks.txt" --tag "$SR" --parent "$RT" --cap 3 2>/dev/null)
check "swarm 재실행(같은 tag): 자식 수 불변" "2" "$("$T" ls --parent "$RT" --search "[$SR] #" | wc -l | tr -d ' ')"
has "swarm 재실행: 이미 투입된 워커는 건너뜀" "이미 투입" "$o"
check "swarm 재실행: 워커를 다시 깨우지 않음(user 메시지 수 불변)" "$u0" "$(ucount "ses_swarm_${SR}_1")"
o=$("$SW" spawn "$W/chunks.txt" --tag "${SR}f" --parent "$RT" --models "$M1,nope/nope" --cap 3 2>&1); rc=$?
[ $rc -eq 1 ] && ok "swarm 격리(실서버): 실패 시 exit 1" || bad "swarm 격리(실서버): 실패 시 exit 1" "rc=$rc out=[$(printf '%s' "$o" | head -c 200)]"
has "swarm 격리(실서버): 요약 1/2" "발사 1/2" "$o"; has "swarm 격리(실서버): #2 생성 실패 사유" "#2 생성:" "$o"
check "swarm 격리(실서버): #1 세션만 생성" "1" "$("$T" ls --parent "$RT" --search "[${SR}f] #" | wc -l | tr -d ' ')"
"$SW" split README.md 2 "$W/cd" >/dev/null
o=$("$SW" spawn --chunk-dir "$W/cd" --task "3줄 요약" --tag "cd${TAG}" --parent "$RT" --cap 3 2>/dev/null); has "swarm chunk-dir: #1 발사" "ses_swarm_cd${TAG}_1" "$o"
"$T" wait "ses_swarm_cd${TAG}_1" --timeout 150 >/dev/null
o="$("$T" read "ses_swarm_cd${TAG}_1")"
check "swarm chunk-dir: 워커 보고 있음" "1" "$([ -n "$o" ] && echo 1 || echo 0)"
if grep -q '"' <<<"$o"; then echo "NOTE  chunk-dir: 원문 인용 구절 포함"; else echo "NOTE  chunk-dir: 인용부호 없음(모델 순응)"; fi
printf 'c = split README.md 2\ns = map c "이 조각을 3줄로 요약" --cap 3\nr = reduce s "두 요약을 합쳐 3줄로"\n' > "$W/g.spec"
o=$("$G" run "$W/g.spec" --run-id "g${TAG}" --keep 2>&1); rc=$?
[ $rc -eq 0 ] && ok "graph run(실서버): exit 0" || bad "graph run(실서버): exit 0" "rc=$rc out=[$(printf '%s' "$o" | head -c 300)]"
has "graph run(실서버): 최종 출력 1개" "## r (1개)" "$o"; has "graph run(실서버): 토큰 집계" "토큰 ≈" "$o"
check "graph run(실서버): 워커 3개(2 map + 1 reduce) 전부 루트" "3" "$("$T" ls --roots --search "[g:g${TAG}]" --limit 50 | wc -l | tr -d ' ')"
check "graph run(실서버): 메인의 자식 아님 → 중간 보고가 메인에 안 옴" "0" "$("$T" ls --search "[g:g${TAG}]" --limit 50 | wc -l | tr -d ' ')"
for s in $($T ls --roots --search "[g:g${TAG}]" --limit 50 | awk '{print $1}'); do MADE+=("$s"); done

else
  echo "== 응답 · 전달 · 병렬 · 스웜: 모델 호출 검사는 --full 에서 실행 (건너뜀) =="
fi
echo "== 목록 · 검색 · 기타 =="
mk "$TAG searchme" "ses_${TAG}_s"; SR=$LAST
has "ls --roots --search: 제목 검색" "$SR" "$("$T" ls --roots --search "$TAG searchme" --limit 100)"
if [ $SESS = 1 ]; then
  roots="$(env -u OPENCODE_SESSION_ID "$T" ls --roots --limit 100)"
  if [[ "$roots" != *"$OPENCODE_SESSION_ID"* ]] && [ "$(printf '%s\n' "$roots" | grep -c '^ses_')" -ge 100 ]; then
    skip "ls: 루트 목록에 내 세션" "루트가 100개를 넘어 limit 안에 내 세션이 없다(공용 서버) — 더 넓은 목록은 --limit 으로"
  else has "ls: 루트 목록에 내 세션" "$OPENCODE_SESSION_ID" "$roots"; fi
  has "whoami" "me    : $OPENCODE_SESSION_ID" "$("$T" whoami)"
else
  has "세션 밖: whoami 는 명확히 거부" "OPENCODE_SESSION_ID 가 없습니다" "$("$T" whoami 2>&1)"
fi
# python·jq·node·perl 없는 PATH 로도 돈다 — 파싱은 전부 공용 awk 라이브러리라 설치 요구는 opencode CLI 하나다. 허용 도구만 심볼릭 링크로 모은 디렉터리를 PATH 로 준다.
PB="$W/bin"; rm -rf "$PB"; mkdir -p "$PB"
for c in bash env ln awk sed grep tr cut head tail sort paste wc date timeout mktemp od seq cat sleep dirname basename realpath find mkdir rm cp ls rmdir; do p="$(command -v "$c" 2>/dev/null)"; [ -n "$p" ] && ln -s "$p" "$PB/$c"; done   # ln 까지 있어야 이 목록 자체를 만들 수 있다(제한된 PATH 안에서 재실행해도 된다)
ln -s "$OC_BIN" "$PB/opencode"
check "python 없는 PATH: python3·jq·node·perl 이 실제로 안 보인다" "" "$(env PATH="$PB" bash -c 'command -v python3 jq node perl' 2>/dev/null)"
has "python 없는 PATH: model all" "swarm   :" "$(env PATH="$PB" "$T" model all 2>&1)"
has "python 없는 PATH: info" "title  : $TITLE" "$(env PATH="$PB" "$T" info "$A" 2>&1)"
has "python 없는 PATH: ls --search" "ses_${TAG}_s" "$(env PATH="$PB" "$T" ls --roots --search "$TAG searchme" --limit 100 2>&1)"
LAST="$(env PATH="$PB" "$T" new "nopython PATH 🚀 \"q\"" --id "ses_${TAG}_np" 2>&1)"; [[ "$LAST" == "ses_${TAG}_np" ]] && { MADE+=("$LAST"); ok "python 없는 PATH: new"; } || bad "python 없는 PATH: new" "$LAST"
has "python 없는 PATH: new 한글·이모지·따옴표 제목 보존" "title  : nopython PATH 🚀 \"q\"" "$(env PATH="$PB" "$T" info "ses_${TAG}_np" 2>&1)"
F="$W/fakest"; rm -rf "$F"; mkdir -p "$F"   # read·say 의 파서 경로는 가짜 서버로(모델 호출 없음)
has "python 없는 PATH: read(가짜 서버)" "ACK results=0" "$(env PATH="$PB" OC_BIN="$(dirname "$T")/selftest_fake_opencode.sh" FAKE_STATE="$F" bash -c '"$0" new t --model p/m1 --id ses_np >/dev/null && "$0" send ses_np "hi" --id m1 >/dev/null && "$0" read ses_np' "$T" 2>&1)"
has "say: --timeout 검증(이슈 #6)" "--timeout 은 1 이상의 정수" "$("$T" say "$A" x --timeout abc 2>&1)"
fails "wait: --timeout 0" $T wait "$A" --timeout 0
fails "wait: --timeout -5" $T wait "$A" --timeout -5
"$T" jobs "$A" >/dev/null 2>&1 && ok "jobs: 정상" || bad "jobs: 정상" "에러"
fails "send: 빈 sid" $T send "" "text"
fails "read: 빈 sid" $T read ""
fails "send: 빈 텍스트" $T send "$A" ""
fails "notify: 빈 텍스트" $T notify "$A" ""
fails "say: 빈 텍스트" $T say "$A" ""
if [ "$FULL" = 1 ]; then
  # opencode run 의 jsonl 스트림(한 줄 = JSON 문서)에서 첫 text 이벤트의 sessionID. JSON 이 아닌 줄은 건너뛴다.
  ARC=$(timeout 90 opencode run --archived --format json -m "$MODEL" 'Reply exactly: ARC' 2>/dev/null | while IFS= read -r l; do
    [ "$(jget .type 2>/dev/null <<<"$l")" = text ] && { jget .sessionID 2>/dev/null <<<"$l"; break; }; done); [ -n "$ARC" ] && MADE+=("$ARC")
has "archived 세션에도 say 동작" "UNARCH_OK" "$("$T" say "$ARC" 'Reply exactly: UNARCH_OK' --timeout 150)"
fi
