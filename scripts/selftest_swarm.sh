#!/usr/bin/env bash
set -uo pipefail
skill="$(cd "$1" && pwd)"
T="$skill/scripts/team.sh"; SW="$skill/scripts/swarm.sh"; G="$skill/scripts/graph.sh"; fake="$skill/scripts/selftest_fake_opencode.sh"
work="$(mktemp -d "${TMPDIR:-/tmp}/opencode-selftest-swarm.XXXXXX")"; state="$work/state"
. "$skill/scripts/json.sh"
PASS=0; FAIL=0
check() {
  if [ "$2" = "$3" ]; then PASS=$((PASS + 1)); echo "PASS  $1"; else FAIL=$((FAIL + 1)); echo "FAIL  $1 — want=[$3] got=[$2]"; fi
}
has() {
  if [[ "$3" == *"$2"* ]]; then PASS=$((PASS + 1)); echo "PASS  $1"; else FAIL=$((FAIL + 1)); echo "FAIL  $1 — [$2] not in [$(printf '%s' "$3" | head -c 300)]"; fi
}
run() {
  RC=0; OUT="$(timeout 120 env OC_BIN="$fake" FAKE_STATE="$state" "$@" 2>"$work/.err")" || RC=$?; ERR="$(cat "$work/.err")"
}
tf() { [ "$1" -gt 0 ] 2>/dev/null && echo True || echo False; }
sess_count() { ls "$state/sessions" | wc -l | tr -d ' '; }
sess_has() { [ -d "$state/sessions/$1" ]; }
sess_prefix_n() { ls "$state/sessions" | grep -c "^$1"; }
calls_n() { grep -c "^$1" "$state/calls"; }
prompt_files() {
  local f; for f in "$state"/prompts/[0-9]*; do [ -f "$f" ] && [ "$(head -n 1 "$f")" = "$1" ] && echo "$f"; done; return 0
}
prompt_n() { prompt_files "$1" | wc -l | tr -d ' '; }
prompt_first() { local f; f="$(prompt_files "$1" | head -n 1)"; [ -n "$f" ] && tail -n +2 "$f"; return 0; }
prompt_last() { local f; f="$(prompt_files "$1" | tail -n 1)"; [ -n "$f" ] && tail -n +2 "$f"; return 0; }
prompts_prefix_n() { local f n=0; for f in "$state"/prompts/[0-9]*; do [ -f "$f" ] && [[ "$(head -n 1 "$f")" == "$1"* ]] && n=$((n + 1)); done; echo "$n"; }
prompts_prefix_sids() { local f; for f in "$state"/prompts/[0-9]*; do [ -f "$f" ] && [[ "$(head -n 1 "$f")" == "$1"* ]] && head -n 1 "$f"; done; return 0; }
creates() {
  local c; while IFS= read -r c; do [[ "$c" == *"\"id\": \"ses_g$1_"* ]] && printf '%s\n' "${c#* -d }"; done < <(grep '^api session.create -d ' "$state/calls")
  return 0
}
creates_n() { creates "$1" | wc -l | tr -d ' '; }
cfield() { local v; v="$(jget "$2" 2>/dev/null <<<"$1")" || { echo None; return; }; echo "$v"; }
creates_n_all() { grep '^api session.create -d ' "$state/calls" | tail -n 1 | sed 's/^api session.create -d //'; }
cfield_all() { local b; while IFS= read -r b; do cfield "$b" "$1"; done < <(creates "$2") | LC_ALL=C sort; }
spf() { printf '%s' "$2" >"$work/$1"; echo "$work/$1"; }

chunks="$work/chunks.txt"; printf '# 주석\nA :: do alpha\n\nB :: do beta\nC :: do gamma\n' >"$chunks"
run "$T" new root --model p/m1 --id ses_root
base=("$SW" spawn "$chunks" --models p/m1,p/m2 --parent ses_root --no-dash)

run "${base[@]}" --tag t1 --background "배경 한 줄" --cap 5
check "spawn: exit 0" "$RC" 0
has "spawn: 행 출력에 결정적 id" "ses_swarm_t1_1" "$OUT"; has "spawn: #3 도 출력" "ses_swarm_t1_3" "$OUT"
check "spawn: 지정한 부모로 3개 생성" "$(for p in "$state"/sessions/*; do [ "$(basename "$p")" = ses_root ] && continue; echo "$(cat "$p/parentID")"; done | LC_ALL=C sort | paste -sd' ')" '"ses_root" "ses_root" "ses_root"'
check "spawn: 모델 라운드로빈" "$(for i in 1 2 3; do jget .id <"$state/sessions/ses_swarm_t1_$i/model"; done | paste -sd' ')" "m1 m2 m1"
check "spawn: 투입 3건(빈 줄·주석 제외)" "$(prompts_prefix_n ses_swarm_t1_)" 3
p1="$(prompt_first ses_swarm_t1_1)"
has "spawn: 프롬프트 = 담당" "담당: A — do alpha" "$p1"; has "spawn: 프롬프트 = 배경" "배경: 배경 한 줄" "$p1"; has "spawn: 프롬프트 = 출력 캡" "5줄 이내" "$p1"
has "spawn: 요약 줄" "발사 3/3" "$ERR"
check "spawn: msg id 결정적" "$(tf "$(grep '^api session.prompt --param sessionID=ses_swarm_t1_2 ' "$state/calls" | grep -c msg_swarm_t1_2)")" True

run FAKE_FAIL_SEND=ses_swarm_t2_2 "${base[@]}" --tag t2
check "격리: 실패가 있으면 exit 1" "$RC" 1
has "격리: #1 발사" "ses_swarm_t2_1" "$OUT"; has "격리: #3 도 발사" "ses_swarm_t2_3" "$OUT"
check "격리: #2 는 발사 행 없음" "$(tf "$(printf '%s' "$OUT" | grep -c ses_swarm_t2_2)")" False
has "격리: 요약 발사 2/3" "발사 2/3" "$ERR"; has "격리: 실패 목록에 #2 사유" "#2 투입:" "$ERR"
check "격리: 세션은 3개 다 생성(재실행 때 바로 투입)" "$(sess_prefix_n ses_swarm_t2_)" 3
check "격리: 투입은 #1·#3" "$(prompts_prefix_sids ses_swarm_t2_ | LC_ALL=C sort | paste -sd' ')" "ses_swarm_t2_1 ses_swarm_t2_3"

run "${base[@]}" --tag t2
check "재실행: exit 0" "$RC" 0
has "재실행: 이미 투입 표시" "이미 투입" "$OUT"
check "재실행: #1·#3 재투입 없음(각 1회씩만)" "$(( $(prompt_n ses_swarm_t2_1) + $(prompt_n ses_swarm_t2_3) ))" 2
check "재실행: #2 채워짐" "$(prompt_n ses_swarm_t2_2)" 1
has "재실행: 요약에 생략 수" "생략 2" "$ERR"
check "재실행: 세션 수 불변(6)" "$(($(sess_count) - 1))" 6
check "재실행: 다른 tag(t1) 는 그대로" "$(prompts_prefix_n ses_swarm_t1_)" 3

run FAKE_FAIL_CREATE=ses_swarm_t3_2 "${base[@]}" --tag t3
check "생성 실패: exit 1" "$RC" 1; has "생성 실패: 사유에 #2 생성" "#2 생성:" "$ERR"
check "생성 실패: #2 세션 없음" "$(tf "$(sess_has ses_swarm_t3_2 && echo 1)")" False
check "생성 실패: #1·#3 은 발사" "$(prompts_prefix_sids ses_swarm_t3_ | LC_ALL=C sort | paste -sd' ')" "ses_swarm_t3_1 ses_swarm_t3_3"

run FAKE_FAIL_SEND=ses_swarm_t4_2 "${base[@]}" --tag t4
run "$SW" status t4 --parent ses_root
check "status: exit 0" "$RC" 0
check "status: #2 줄에 미투입" "$(tf "$(printf '%s\n' "$OUT" | grep '^ses_swarm_t4_2 ' | grep -c 미투입)")" True
check "status: #1 줄엔 미투입 없음" "$(tf "$(printf '%s\n' "$OUT" | grep '^ses_swarm_t4_1 ' | grep -c 미투입)")" False
has "status: 요약 줄에 미투입 1" "미투입 1" "$OUT"
check "status: 번호순 정렬" "$(printf '%s\n' "$OUT" | awk '/^ses_/{print $1}' | paste -sd' ')" "ses_swarm_t4_1 ses_swarm_t4_2 ses_swarm_t4_3"
run "$SW" status t3 --parent ses_root
has "status: 없음(생성 실패) 감지" "없음(생성 실패) #2" "$OUT"
run "$SW" status bhtst --parent ses_root
check "status: 워커 0개 tag → exit 1(#54)" "$RC" 1; has "status: 0개 안내" "에 해당하는 워커가 없습니다" "$ERR"
check "status: 워커 0개 요약에 0개" True "$(tf "$(printf '%s' "$OUT" | grep -c '워커 0개')")"
run "$SW" status bhtst --parent ses_root --allow-empty
check "status: --allow-empty 면 0(#54)" "$RC" 0
run "$SW" status t4 --parent ses_root
has "status: 정상 tag 총계 표시" "워커 3개" "$OUT"
run FAKE_STUCK=ses_swarm_stall_1 "$T" new "[stall] #1 stuck" --model p/m1 --id ses_swarm_stall_1 --parent ses_root
run "$SW" status stall --parent ses_root
check "status: 첫 토큰 60s 넘게 멈춘 워커는 정지 의심(#87)" "$RC $(tf "$(printf '%s' "$OUT" | grep -c 'ses_swarm_stall_1 .*running.*정지 의심(첫 토큰')") $(tf "$(printf '%s' "$OUT" | grep -c '정지 의심 1$')")" "0 True True"
has "status: 정지 의심 안내에 info 재확인+stop+send(#87/#100)" "team.sh info 를 잠시 뒤 한 번 더 확인, 토큰이 그대로면 stop 후 같은 세션에 send 로 재지시" "$OUT"
run FAKE_STUCK=ses_swarm_slow_1 "$T" new "[stall] #2 slow" --model p/m1 --id ses_swarm_slow_1 --parent ses_root
printf '%s' "$(( $(date +%s%3N) - 100000 ))" > "$state/sessions/ses_swarm_slow_1/t_busy"
run "$SW" status stall --parent ses_root
check "status: 첫 토큰 100s 대기는 대량 스웜의 느린 시작 — 정지 의심 아님(#100)" "$(tf "$(printf '%s' "$OUT" | grep -c 'ses_swarm_slow_1 .*미투입')") $(tf "$(printf '%s' "$OUT" | grep -c 'ses_swarm_slow_1 .*정지 의심')") $(tf "$(printf '%s' "$OUT" | grep -c '정지 의심 1$')")" "True False True"
run "$SW" status t4 --parent ses_root
check "status: 멈춘 워커 없으면 정지 의심 0(#87)" "$(tf "$(printf '%s' "$OUT" | grep -c '정지 의심 0$')")" "True"
run "$SW" wait t4 --parent ses_root
check "wait: 미투입만 남은 tag 는 바로 exit 0" "$RC" 0; has "wait: 마지막 status 표를 출력" "미투입 1" "$OUT"
run "$SW" wait nosuch --parent ses_root
check "wait: 워커 0개 tag → exit 1" "$RC" 1
wmsg() { grep -v '"type": "assistant"\|"type": "idle"' "$state/sessions/$1/msgs.jsonl" >"$state/sessions/$1/m" || true; mv "$state/sessions/$1/m" "$state/sessions/$1/msgs.jsonl"; }
wdone() {
  local d="$state/sessions/$1" k a b; k=$(( $(wc -l <"$d/msgs.jsonl") + 1 )); a="$(jobj "type=text" "text=ACK")"; b="$(jobj "created=$JMARK$k")"
  printf '%s\n' "$(jobj "id=w$k" "type=assistant" "content=$JMARK[$a]" "time=$JMARK$b")" >>"$d/msgs.jsonl"
  printf '%s\n' "$(jobj "id=i$k" "type=idle" "outcome=succeeded" "time=$JMARK$(jobj "created=$JMARK$((k + 1))")")" >>"$d/msgs.jsonl"
  printf '%s' "$(( $(cat "$d/t_busy" 2>/dev/null || echo 0) + 1 ))" >"$d/t_idle"
}
run "${base[@]}" --tag t5
wmsg ses_swarm_t5_2; printf '%s' "$(date +%s%3N)" >"$state/sessions/ses_swarm_t5_2/t_busy"
wmsg ses_swarm_t5_3; printf '7' >"$state/sessions/ses_swarm_t5_3/t_idle"
( OC_BIN="$fake" FAKE_STATE="$state" "$SW" wait t5 --parent ses_root --timeout 60 >"$work/w.out" 2>"$work/w.err"; echo $? >"$work/w.rc" ) &
sleep 3
check "wait: 실행 중·시작 대기가 있으면 블록(#121)" "$([ -f "$work/w.rc" ] && echo 1 || echo 0)" 0
wdone ses_swarm_t5_2; wdone ses_swarm_t5_3; wait $!
check "wait: 전원 종료까지 블록 후 exit 0(#121)" "$(cat "$work/w.rc")" 0; has "wait: 종료 뒤 성공 3" "성공 3" "$(cat "$work/w.out")"
wmsg ses_swarm_t5_2; printf '%s' "$(date +%s%3N)" >"$state/sessions/ses_swarm_t5_2/t_busy"; rm -f "$state/sessions/ses_swarm_t5_2/t_idle"
run "$SW" wait t5 --parent ses_root --timeout 1
check "wait: 남은 워커가 있으면 exit 124" "$RC" 124; has "wait: 타임아웃 사유에 실행 중 수" "timeout after 1s — 실행 중 1개" "$ERR"; has "wait: 타임아웃에도 status 표" "워커 3개" "$OUT"
wdone ses_swarm_t5_2
run "$SW" wait t5 --timeout 0 --parent ses_root
has "wait: --timeout 은 1 이상의 정수" "1 이상의 정수" "$ERR"
for i in $(seq 1 101); do printf 'T%d :: do thing %d\n' $i $i; done >"$work/big.txt"
run "$SW" spawn "$work/big.txt" --tag big --models p/m1 --parent ses_root --no-dash
has "status: 101 워커 발사(#72)" "발사 101/101" "$ERR"
run "$SW" status big --parent ses_root
check "status: 100개 넘는 tag 도 전부 센다(#72)" "$(tf "$(printf '%s' "$OUT" | grep -c '^워커 101개')") $(tf "$(printf '%s' "$OUT" | grep -c '없음(생성 실패) 없음')")" "True True"
check "status: 창이 가득 차지 않으면 경고 없음(#72)" "$(tf "$(printf '%s' "$ERR" | grep -c '목록 창')")" "False"
check "status: 병렬 info 로도 101개 전원 집계(#81)" "$(printf '%s\n' "$OUT" | grep -c '| succeeded')" 101

d="$work/chunks"; mkdir -p "$d"
printf '첫째 내용\n둘째 줄\n' >"$d/chunk_01.txt"; printf '둘째 내용\n' >"$d/chunk_02.txt"; : >"$d/chunk_03.txt"; printf '숨김\n' >"$d/.hidden"
run "$SW" spawn --chunk-dir "$d" --task "3줄 요약" --models p/m1 --parent ses_root --tag c1 --no-dash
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
printf '%s\n' 'A :: alpha job' 'B:: beta job' 'C ::' 'D :: ' 'std::vector 정리' >"$work/near118.txt"
n0="$(sess_count)"; run "$SW" spawn "$work/near118.txt" --tag near118 --models p/m1 --parent ses_root --dry-run
check "spawn: 근접 구분자(B:: x·C ::)·빈 담당 → 경고 3건, 공백 없는 :: 는 제목이라 조용히(#118)" "$(printf '%s\n' "$ERR" | grep -c '⚠')" 3
has "spawn: 근접 구분자 경고 문구(#118)" "구분자는 앞뒤 공백을 둔 ' :: ' 만 본다 — 이 줄은 제목만으로 발사한다(담당을 붙이려면 \"제목 :: 담당\"): B:: beta job" "$ERR"
has "spawn: 빈 담당 경고 문구(#118)" "담당이 비어 있다 — 제목만 발사한다: D :: " "$ERR"
check "spawn: 경고만 하고 발사는 그대로(dry-run rc 0·세션 0·5개)(#118)" "$RC $(( $(sess_count) - n0 )) $(printf '%s\n' "$OUT" | grep -c '^--- #')" "0 0 5"
has "spawn: 근접 구분자 줄은 종전대로 제목만 프롬프트(#118)" "담당: C :: — C ::" "$OUT"
sk2="$work/skill2"; mkdir -p "$sk2/scripts" "$work/p123"; cp "$skill"/scripts/*.sh "$skill"/scripts/*.awk "$skill"/scripts/*.html "$sk2/scripts/" 2>/dev/null
printf 'SWARM_MODELS="p/m1#low p/m2 p/nope#high"\n' >"$sk2/model.config"; printf 'a :: 일 A\nb :: 일 B\n' >"$work/p123/chunks.txt"
run bash "$sk2/scripts/swarm.sh" models
check "프리셋: #variant 값은 기본 id 로 존재를 확인하고 변형을 붙인 채로 둔다(#123)" "$(printf '%s\n' "$OUT" | sed -n '/^프리셋/,/^무료/p' | grep '^  ' | sed 's/^  //' | paste -sd' ')" "p/m1#low p/m2"
run bash "$sk2/scripts/swarm.sh" spawn "$work/p123/chunks.txt" --tag p123 --parent ses_root --dry-run
check "프리셋: --models 없는 spawn 은 살아남은 프리셋으로 발사한다(dry-run rc 0·2명)(#123)" "$RC $(printf '%s\n' "$OUT" | grep -c '^--- #')" "0 2"
has "프리셋: 워커 1 의 모델 = p/m1#low(#123)" "[p/m1#low]" "$OUT"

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
src111="$work/doc111.txt"; awk 'BEGIN { for (i = 0; i < 300; i++) { print "line " i; if (i % 7 == 0) print "" } }' >"$src111"
run "$SW" split "$src111" 120 "$work/out111"
check "split: 빈 줄 주기(7줄)가 조각 간격보다 길어도 내용이 충분하면 N 개 생성(#111)" "$(ls "$work/out111" | wc -l | tr -d ' ')" 120
check "split: #111 rc 0" "$RC" 0
check "split: #111 입력도 내용 보존·순서 유지(100개 넘을 때 sort -V)" "$(find "$work/out111" -name 'chunk_*.txt' | sort -V | xargs cat | grep . | md5sum)" "$(grep . "$src111" | md5sum)"
check "split: N 개를 다 만들면 경고 없음(#111)" "$(tf "$(printf '%s' "$ERR" | grep -c '요청')")" False
printf 'a\nb\n\n\nc\n' >"$work/short111.txt"; run "$SW" split "$work/short111.txt" 5 "$work/o111b"
check "split: 비어 있지 않은 줄(3)이 N(5) 보다 적으면 그 수만 생성(#111)" "$(ls "$work/o111b" | wc -l | tr -d ' ')" 3
has "split: 내용 줄이 N 보다 적으면 '요청 5개 중 3개만 생성' 경고(#111)" "요청 5개 중 3개만 생성 — 비어 있지 않은 줄이 3줄뿐" "$ERR"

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

run FAKE_SAY_TO=ses_sayto "$T" new sayto --model p/m1 --id ses_sayto
run FAKE_SAY_TO=ses_sayto "$T" send ses_sayto seed
run FAKE_SAY_TO=ses_sayto "$T" say ses_sayto "Q" --timeout 2
check "say: 타임아웃이면 stdout 비우고 exit 124 — 실행 중 텍스트를 답으로 인쇄하지 않는다(#63)" "$RC $OUT" "124 "
run FAKE_SAY_TO=ses_sayto "$T" say ses_sayto "Q2" --timeout 2
check "say: 타임아웃 반복도 동일(#63)" "$RC $OUT" "124 "

run FAKE_SAY_TO=ses_waitto FAKE_STUCK=ses_waitto "$T" new waitto --model p/m1 --id ses_waitto
run FAKE_SAY_TO=ses_waitto "$T" wait ses_waitto --timeout 2
check "wait: 타임아웃 stdout·rc 는 그대로(#61)" "$RC $OUT" "124 running"
has "wait: 변화 없음 → 정지 추정·stop 안내(#61)" "토큰 변화 없음(정지로 추정) → team.sh stop ses_waitto" "$ERR"
run FAKE_SAY_TO=ses_waitto FAKE_WAIT_PROGRESS=ses_waitto "$T" wait ses_waitto --timeout 2
has "wait: 변화 있으면 진행 중(#61)" "진행 중(토큰 변화 있음)" "$ERR"
run "$T" wait ses_waitto --timeout 2
check "wait: 타임아웃이 아니면 안내 없음(#61)" "$RC $ERR" "0 "

run "$SW" spawn "$chunks" "$chunks" --dry-run --tag t9 --models p/m1 --parent ses_root
check "spawn: 위치 인자 2개 → 거절(앞 파일이 조용히 버려지지 않음, #67)" "$RC" 1; has "spawn: 파일 하나만 안내(#67)" "하나만" "$ERR"
run "$SW" status t4 extra --parent ses_root
check "status: 위치 인자 2개 → 거절(#67)" "$RC" 1
run FAKE_JOB=ses_jobidle "$T" new jobidle --model p/m1 --id ses_jobidle
run "$T" wait ses_jobidle
run "$T" stop ses_jobidle
check "stop: 모델 턴 없음 + 잡 실행 중 → rc 1(#68)" "$RC" 1
has "stop: 남은 잡 안내(#68)" "띄워진 잡은 interrupt 로 안 끊긴다" "$ERR"; has "stop: 남은 잡 나열(#68)" "sleep 60; echo DONE" "$ERR"
run FAKE_JOB=ses_jobrun FAKE_STUCK=ses_jobrun "$T" new jobrun --model p/m1 --id ses_jobrun
run "$T" stop ses_jobrun
check "stop: 로딩 중 + 잡 → rc 1(#68)" "$RC" 1; has "stop: 로딩 중에도 잡 나열(#68)" "sh_ses_jobrun" "$ERR"
run FAKE_JOB=ses_jobact "$T" new jobact --model p/m1 --id ses_jobact
run "$T" stop ses_jobact
check "stop: interrupted 뒤에도 남은 잡 나열(#69)" "$RC $(tf "$(printf '%s' "$ERR" | grep -c 'sh_ses_jobact')") $(tf "$(printf '%s' "$OUT" | grep -c '^interrupted')")" "0 True True"
run "$T" stop ses_fresh
check "stop: 잡 없으면 잡 안내 없음(#68)" "$(tf "$(printf '%s' "$ERR" | grep -c '안 끊긴다')")" "False"

run "$T" ls --parent ses_noparent83
check "ls --parent <없는 부모>: rc 1(#83)" "$RC" 1; has "ls --parent <없는 부모>: 부모 없음 안내(#83)" "부모 세션 없음: ses_noparent83" "$ERR"
run "$T" new childless --model p/m1 --id ses_childless83
run "$T" ls --parent ses_childless83
check "ls --parent <살아 있는 부모, 자식 0>: 빈 출력 rc 0(#83)" "$RC $OUT" "0 "
run "$T" ls --parent ses_root
check "ls --parent <자식 있는 부모>: 그대로(#83)" "$(tf "$(printf '%s' "$OUT" | grep -c '^ses_')") $(tf "$(printf '%s' "$ERR" | grep -c '부모 세션 없음')")" "True False"

run FAKE_QUEUE_INBOX=ses_inbox86 "$T" new inbox86 --model p/m1 --id ses_inbox86
run FAKE_QUEUE_INBOX=ses_inbox86 "$T" send ses_inbox86 "Q-c" --queue --id msg_86c
run "$T" cancel ses_inbox86 msg_86nope
check "cancel: 없는 msg_id → rc 1(#86)" "$RC" 1; has "cancel: 없는 msg_id 안내(#86)" "취소할 항목이 없습니다" "$ERR"
run "$T" cancel ses_inbox86 msg_86c
check "cancel: 있는 항목 → cancelled rc 0(#86)" "$RC $OUT" "0 cancelled msg_86c"
run "$T" cancel ses_inbox86 msg_86c
check "cancel: 재취소 → rc 1(#86)" "$RC" 1

run "$T" ls --parent ses_root --limit 2
check "ls: --limit 에서 잘리면 stderr 경고(#90)" "$RC $(tf "$(printf '%s' "$ERR" | grep -c '목록이 --limit 2 에서 잘렸다')")" "0 True"
run "$T" ls --parent ses_root --limit 1000
check "ls: 안 잘리면 경고 없음(#90)" "$(tf "$(printf '%s' "$ERR" | grep -c '잘렸다')")" "False"
run "$T" new relapse --model p/m1 --id ses_relapse91 --parent ses_root
run "$T" send ses_relapse91 "first" >/dev/null
printf '5' > "$state/sessions/ses_relapse91/t_busy"; printf '{"input": 10}' > "$state/sessions/ses_relapse91/tokens"
printf '"[rl] #1 relapse"' > "$state/sessions/ses_relapse91/title"
run "$SW" status rl --parent ses_root
check "status: 재실행 중(직전 succeeded)은 성공에 안 셈(#91)" "$(tf "$(printf '%s' "$OUT" | grep -c '직전 실행: succeeded')") $(tf "$(printf '%s' "$OUT" | grep -c '실행 중 1 · 성공 0 · 실패 0')")" "True True"

run "$T" stop ses_nope97
check "stop: 없는 세션 → rc 1(#97)" "$RC" 1; has "stop: 없는 세션 안내(#97)" "세션 없음: ses_nope97" "$ERR"
n0="$(calls_n "api session.prompt --param sessionID=ses_sayto ")"
run FAKE_SAY_TO=ses_sayto "$T" say ses_sayto "Q-queue" --queue --timeout 2
check "say --queue: 선행 wait 타임아웃 → 124·보내지 않음(#96)" "$RC $(( $(calls_n "api session.prompt --param sessionID=ses_sayto ") - n0 ))" "124 0"
has "say --queue: '보내지 않았다' 문구(#96)" "메시지를 보내지 않았다" "$ERR"
TB="$work/tbin"; mkdir -p "$TB"; printf '#!/bin/sh\nfor a in "$@"; do shift; [ -n "${FIRST:-}" ] || { FIRST=1; [ "$a" -gt 1 ] 2>/dev/null && a=1; }; set -- "$@" "$a"; done\nexec /usr/bin/timeout "$@"\n' > "$TB/timeout"; chmod +x "$TB/timeout"
"$TB/timeout" 5 sleep 0.2 && e0=$(date +%s) && run env PATH="$TB:$PATH" FAKE_SAY_TO=ses_sayto "$T" wait ses_sayto --timeout 3; e1=$(date +%s)
check "wait: 서버 한계보다 짧은 조각으로 나눠 --timeout 까지 대기(#94)" "$RC $((e1 - e0 >= 2)) $(tf "$(printf '%s' "$ERR" | grep -c '실패')")" "124 1 False"

head -c 70000 /dev/zero | tr '\0' x >"$work/long104.txt"; run "$SW" split "$work/long104.txt" 3 "$work/o104a"
has "split: 60KB 넘는 줄이 원인이면 '줄 단위로 못 나눈다' 경고(#104)" "60KB 넘는 줄이 있어 줄 단위 분할로는 더 나눌 수 없다" "$ERR"
seq 1 9000 | sed 's/^/line /; s/$/ some text here/' >"$work/short104.txt"
run "$SW" split "$work/short104.txt" 2 "$work/o104b"
has "split: 짧은 줄인데 조각이 60KB 넘으면 'N 을 늘리라' 경고(#104)" "N 을 늘려 다시 나누세요(지금 N=2)" "$ERR"
run "$SW" split "$work/short104.txt" 20 "$work/o104c"
check "split: 조각이 다 60KB 이하면 경고 없음(#104)" "$(tf "$(printf '%s' "$ERR" | grep -c '60KB')")" "False"
run env OC_BIN=/bin/false "$T" ls --roots
check "ls: session.list 실패를 삼키지 않음(#105)" "$RC" 1
run env OC_BIN=/bin/false "$SW" status nope --parent ses_x --allow-empty
check "status: 워커 목록 조회 실패 시 rc≠0(#105)" "$RC $(( RC == 0 ? 1 : 0 ))" "1 0"; has "status: 조회 실패 안내(#105)" "워커 목록 조회 실패" "$ERR"

run FAKE_SAY_TO=ses_sayto "$T" say ses_sayto "Q-late" --timeout 2
has "say: 타임아웃 문구가 '질문은 접수됨·중복 질의 금지·read 로 회수' 를 안내(#109)" "다시 묻지 말고 team.sh wait ses_sayto · team.sh read ses_sayto 로 답을 회수" "$ERR"

run "$T" new rootcwd --model p/m1 --id ses_rootcwd110
check "new: 루트(--parent·--cwd 없음)는 호출자 cwd 에 생성(#110)" $(cfield "$(creates_n_all | head -n 1)" .location.directory) "$PWD"
run "$T" new childcwd --model p/m1 --id ses_childcwd110 --parent ses_root
check "new: --parent 만 주면 위치는 요청에 안 넣음(부모 상속, #110)" $(cfield "$(creates_n_all | head -n 1)" .location.directory) "None"

X=ses_doesnotexist0000000000
run "$T" notify "$X" hi --label --no-resume
check "parse: --label --no-resume → 값 누락 에러(#49)" "$RC" 1; has "parse: --label 뒤 플래그 안내" "--label 에 값이 필요" "$ERR"
run "$T" read "$X" --last --all
check "parse: --last --all → 값 누락 에러(#49)" "$RC" 1; has "parse: --last 뒤 플래그 안내" "--last 에 값이 필요" "$ERR"
run "$T" send "$X" hi --id --queue
check "parse: --id --queue → 값 누락 에러(#49)" "$RC" 1; has "parse: --id 뒤 플래그 안내" "--id 에 값이 필요" "$ERR"
run "$T" notify "$X" hi --label=-x
has "parse: 공백 형태와 같은 결과 — '-' 값은 --k=-x 로" "session.synthetic 실패" "$ERR"
wdir="$work/cwdagent"; mkdir -p "$wdir"
run "$T" new cwd --cwd "$wdir" --model p/m1 --agent explore --id ses_cwd_a
check "new --cwd: 없는 agent 는 거절(#50)" "$RC" 1; has "new --cwd: --cwd 목록 안내" "의 에이전트 목록에 없습니다" "$ERR"
n0="$(wc -l <"$state/calls" | tr -d ' ')"
run "$T" new cwd --cwd "$wdir" --model p/m1 --id ses_cwd_b
check "new --cwd: 있는 agent 는 생성" "$RC $OUT" "0 ses_cwd_b"
has "new --cwd: agent.list 에 로케이션 파라미터" "agent.list --param location[directory]=$wdir" "$(tail -n +"$((n0 + 1))" "$state/calls" | paste -sd'\n')"
run TEAM_API_FLAGS=--standalone "$T" new std --model p/m1 --id ses_std
check "TEAM_API_FLAGS: api 호출에 플래그 전달(#50)" "$RC $OUT" "0 ses_std"
has "TEAM_API_FLAGS: 요청에 --standalone" "api --standalone session.create" "$(paste -sd'\n' <"$state/calls")"
run FAKE_MODEL_LIST_EMPTY=1 "$T" new empty --model p/m1 --id ses_el_a
check "new --model: model.list 비면 CLI 목록으로 검증(#50)" "$RC $OUT" "0 ses_el_a"
run FAKE_MODEL_LIST_EMPTY=1 "$T" new empty --model p/nope --id ses_el_b
check "new --model: 없으면 여전히 거절(#50)" "$RC" 1; has "new --model: CLI 기준 목록 안내" "이 provider 의 모델: m1, m2" "$ERR"
run FAKE_MODEL_LIST_EMPTY=1 "$T" new empty --model q/m1 --id ses_el_c
check "new --model: CLI 에 없는 provider 거절(#50)" "$RC" 1; has "new --model: provider 없음 안내" "provider 없음: q" "$ERR"

run FAKE_AGENT_EMPTY=1 "$T" new emptyagent --model p/m1 --id ses_ae
check "new: agent.list 0개 → 경고 후 생성(#55)" "$RC $OUT" "0 ses_ae"; has "new: 0개 안내에 policies 오진 없음" "agent.list 가 비어 있습니다" "$ERR"
check "new: 0개 안내에 policies 없음" "$(tf "$(printf '%s' "$ERR" | grep -c policies)")" False
run FAKE_MODEL_LIST_EMPTY=1 "$T" new cold --model p/m1 --id ses_cold1
check "new --model: 첫 model.list 가 비어도 재조회 후 생성(#59)" "$RC $OUT" "0 ses_cold1"
run FAKE_MODEL_LIST_EMPTY=1 FAKE_AGENT_EMPTY_FIRST=1 "$T" new cold2 --model p/m1 --id ses_cold2
check "new: agent.list 첫 조회만 비어도 재조회 후 생성(#59)" "$RC $OUT" "0 ses_cold2"
check "new: 재조회로 성공하면 빈 목록 경고 없음(#59)" "$ERR" ""
run FAKE_STUCK=ses_stuck "$T" new stuck --model p/m1 --id ses_stuck
run "$T" stop ses_stuck
check "stop: 로딩 교착이면 exit 1(#51)" "$RC" 1; has "stop: 아직 busy 안내" "로딩 중이라 중단할 수 없습니다" "$ERR"
run "$T" stop ses_stuck --force
check "stop --force: 로딩 교착이어도 세션을 지우지 않는다(삭제는 kill 의 역할)" "$RC $(sess_has ses_stuck && echo True || echo False)" "1 True"
has "stop --force: kill 안내 유지" "team.sh kill ses_stuck" "$ERR"
run FAKE_STUCK=ses_stuck2 "$T" new s2 --model p/m1 --id ses_stuck2
run "$T" new stuck4 --model p/m1 --id ses_fresh
run "$T" stop ses_fresh
check "stop: 평면 {interrupted:true} 도 성공(#51)" "$RC $OUT" "0 interrupted"
run "$T" info ses_stuck2
has "info: 첫 토큰 대기는 중립 표기(#80)" "state  : starting(" "$OUT"

printf '첫째 할 일\n# 주석\n둘째 할 일\n셋째 할 일\n' >"$work/todo.txt"; printf '리뷰할 메모 본문\n' >"$work/note.txt"
head -c 70000 /dev/zero | tr '\0' x >"$work/big.txt"
spec="$work/spec.txt"
printf 'items = lines todo.txt\ns1 = map items "요약 {{n}}/{{N}}" --cap 2\nmid = reduce s1 "묶기" --group 2\none = file note.txt\nrev = map one "리뷰어 {{n}}/{{N}}" --repeat 2\nfinal = reduce mid rev "최종 보고"\n' >"$spec"
SPEC0="$(cat "$spec")"
gw="$work/g"; n0="$(sess_count)"
run "$G" plan "$spec" --work "$gw" --models p/m1,p/m2
check "graph plan: exit 0" "$RC" 0
check "graph plan: 노드별 항목 수(항목, 워커)" "$(printf '%s\n' "$OUT" | awk 'match($0, /[ ]+[0-9]+[ ]+[0-9]+ /) { split(substr($0, RSTART, RLENGTH), f, " "); print f[1], f[2] }' | paste -sd' ')" "3 0 3 3 2 2 1 0 2 2 1 1"
has "graph plan: 최종 노드 표시" "← 최종(메인에 출력)" "$OUT"; has "graph plan: 호출 합계" "워커 호출 합계 8회" "$OUT"
check "graph plan: 세션 안 생김" "$(sess_count)" "$n0"
run "$G" run "$spec" --work "$gw" --models p/m1,p/m2 --run-id t1 --no-dash
check "graph run: exit 0" "$RC" 0
has "graph run: 최종 출력 헤더" "## final (1개)" "$OUT"; has "graph run: 최종 출력 본문(입력 4개를 받은 리듀서)" "ACK results=4" "$OUT"
has "graph run: 요약 줄" "워커 8회 호출" "$OUT"; has "graph run: 실패 0" "실패 0" "$OUT"
check "graph run: --keep 없으면 세션 id 나열 없음(#66)" "$(tf "$(printf '%s' "$OUT" | grep -c '유지된 세션')")" "False"
check "graph run: 워커 8개 생성 후 전부 삭제" "$(creates_n t1) $(( $(sess_count) - n0 ))" "8 0"
check "graph run: 워커는 전부 루트(부모 없음 → 누구도 깨우지 않음)" "$(cfield_all .parentID t1 | paste -sd' ')" "None None None None None None None None"
check "graph run: 모델 라운드로빈(p/m2 는 각 노드의 짝수번)" "$(while IFS= read -r b; do [ "$(jget .id <<<"$(jjson .model <<<"$b")")" = m2 ] && jget .id <<<"$b"; done < <(creates t1) | LC_ALL=C sort | paste -sd' ')" "ses_gt1_mid_2 ses_gt1_rev_2 ses_gt1_s1_2"
check "graph run: 워커 제목" "$(cfield_all .title t1 | head -n 1)" "[g:t1] final #1"
check "graph run: 워커 cwd 는 호출자 cwd(#77)" "$(cfield_all .location.directory t1 | LC_ALL=C sort -u | paste -sd' ')" "$PWD"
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
run "$G" run "$spec" --work "${gw}k" --models p/m1 --keep --quiet --run-id t2 --no-dash
check "graph --keep --quiet: exit 0" "$RC" 0
check "graph --keep: 워커 8개 남고 전부 루트" "$(creates_n t2) $(cfield_all .parentID t2 | paste -sd' ')" "8 None None None None None None None None"
has "graph --keep: 요약 뒤에 유지된 세션 id 나열(#66)" "유지된 세션 8: " "$OUT"; has "graph --keep: 세션 id 는 노드#항목 이름 그대로(#66)" "ses_gt2_final_1" "$OUT"
has "graph --quiet: 경로만" "최종 출력: ${gw}k/final/final.txt" "$OUT"
run FAKE_FAIL_SEND=ses_gt3_s1_2 "$G" run "$spec" --work "${gw}p" --models p/m1 --run-id t3 --no-dash
check "graph 부분 실패(기본): exit 1" "$RC" 1
check "graph 부분 실패(기본): 입력이 하나라도 없으면 reduce 도 띄우지 않음(이슈 #14, map 과 같은 정책)" "$(prompts_prefix_n ses_gt3_mid_)" 0
has "graph 부분 실패(기본): 실패 2개(워커 1 + 건너뛴 reduce 1)" "⚠ 실패 2개로 불완전" "$OUT"
has "graph 부분 실패(기본): 영향 없는 분기(rev)는 끝까지 진행" "ACK results=2" "$OUT"
if [[ "$OUT" == *"(없음 —"* ]]; then has "graph 부분 실패(기본): 센티널 없음" "(없음 —" "$OUT"; else has "graph 부분 실패(기전): 센티널 없음" "⚠" "$OUT"; fi
printf '%s' "${SPEC0/--group 2/--group 2 --allow-partial}" >"$spec"
run FAKE_FAIL_SEND=ses_gt5_s1_2 "$G" run "$spec" --work "${gw}a" --models p/m1 --run-id t5 --no-dash
check "graph --allow-partial: exit 1(실패는 여전히 보고)" "$RC" 1; has "graph --allow-partial: 실패 1개" "⚠ 실패 1개로 불완전" "$OUT"
m1="$(prompt_first ses_gt5_mid_1)"
has "graph --allow-partial: 리듀서 출력이 최종까지 전달(final 은 mid 1 + rev 2 = 3개)" "ACK results=3" "$OUT"
check "graph --allow-partial: 빠진 입력은 프롬프트에 없음(센티널 없음)" "$(tf "$(printf '%s' "$m1" | grep -c '(없음')") $(tf "$(printf '%s' "$m1" | grep -c 'ACK item: 첫째')") $(tf "$(printf '%s' "$m1" | grep -c 'ACK item: 셋째')")" "False True True"
has "graph --allow-partial: 누락은 한 줄로만 알림" "원래 입력 3개 중 1개는 워커 실패로 빠져 있다" "$m1"
printf '%s' "${SPEC0/--group 2/--group 3 --allow-partial}" >"$spec"
run FAKE_FAIL_SEND=ses_gt7_s1_2 "$G" run "$spec" --work "${gw}g3" --models p/m1 --run-id t7 --no-dash
check "graph #52: group 3 + 1개 누락 → unbound variable 없이 종료" "$(tf "$(printf '%s' "$ERR" | grep -c 'unbound variable')")" False
check "graph #52: exit 1(실패 보고)" "$RC" 1
check "graph #52: 살아남은 2개는 그룹 1개로" "$(tf "$(prompt_n ses_gt7_mid_1)")" True
m3="$(prompt_first ses_gt7_mid_1)"
if [ -n "$m3" ]; then check "graph #52: 리듀서가 살아남은 2개(첫째·셋째)만 받음" "$(tf "$(printf '%s' "$m3" | grep -c 'ACK item: 첫째')") $(tf "$(printf '%s' "$m3" | grep -c 'ACK item: 셋째')")" "True True"; fi
printf 'L = lines todo.txt\nM = map L "q"\nX = map L "q" --models p/no-such\nG = reduce M X "q" --group 2 --allow-partial\n' >"$spec"
run "$G" run "$spec" --work "${gw}m" --models p/m1 --run-id t9 --keep --no-dash
g1="$(prompt_last ses_gt9_G_1)"; g2="$(prompt_last ses_gt9_G_2)"
has "graph #84: 누락 수는 실제 누락(3)이다 — 다른 그룹에 간 항목을 누락으로 세지 않는다" "원래 입력 6개 중 3개는 워커 실패로" "$g1"
has "graph #84: 그룹 쪼개기 안내(살아남은 3 중 이 집계 2)" "살아남은 3개는 여러 집계로 나뉘었고 이 집계는 그중 2개다" "$g1"
has "graph #84: 두 번째 그룹도 같은 누락 수(3)" "원래 입력 6개 중 3개는 워커 실패로" "$g2"
printf 'L = lines todo.txt\nM = map L "q" --models p/no-such\nG = reduce M "q" --group 3 --allow-partial\nF = reduce G "q"\n' >"$spec"
run "$G" run "$spec" --work "${gw}z0" --models p/m1 --run-id t10 --no-dash
check "graph #93: --allow-partial 인데 살아남은 0개 → exit 1" "$RC" 1
has "graph #93: G 가 실패 목록에 남음(조용히 사라지지 않음)" "G: 집계할 항목이 없다(살아남은 입력 0" "$OUT"
check "graph #93: skip 표식" "$(tf "$( [ -f "${gw}z0/w/G.skip" ] && echo 1)")" "True"
check "graph #84: 종전의 왜곡 문구(6개 중 4개) 없음" "$(tf "$(printf '%s' "$g1$g2" | grep -c '6개 중 [45]개')")" "False"

printf '%s' "$SPEC0" >"$spec"
run FAKE_FAIL_RUN=ses_gt6_s1_2 "$G" run "$spec" --work "${gw}r" --models p/m1 --run-id t6 --no-dash
check "graph 실행 실패 감지: exit 1" "$RC" 1; has "graph 실행 실패 감지: 사유에 '워커 실행 실패'" "워커 실행 실패" "$OUT"
check "graph 실행 실패 감지: 오류 문구가 결과로 저장되지 않음" "$([ -e "${gw}r/out/s1/2.txt" ] && echo True || echo False)" False
has "graph 실행 실패 감지: 실패 2개(워커 1 + 그 입력을 기다리던 reduce 1)" "실패 2개" "$OUT"; has "graph 실행 실패 감지: 실패한 워커는 호출 수에서 빠짐(2+0+2+1=5회)" "워커 5회 호출" "$OUT"
run FAKE_FAIL_RUN=ses_gt7_s1_2 "$G" run "$spec" --work "${gw}q" --models p/m1 --run-id t7 --quiet --no-dash
has "graph --quiet 실패: stdout 에도 흔적(이슈 #15)" "⚠ 실패 2개" "$OUT"
has "graph --quiet 실패: 최종 파일 끝에 실패 목록" "## 실패 목록" "$(cat "${gw}q/final/final.txt")"
f="$(spf bom.spec $'\xef\xbb\xbfa = file note.txt\nb = map a "q"\n')"; run "$G" plan "$f" --models p/m1; check "graph 파서: UTF-8 BOM 제거(#31)" "$RC" 0
f="$(spf nonl.spec 'a = file note.txt
b = map a "q"')"; run "$G" plan "$f" --models p/m1; has "graph 파서: 끝 개행 없는 마지막 노드(#16)" "b          map     a" "$OUT"
f="$(spf esc.spec 'a = file note.txt
b = map a "compare `x` with \"y\" --cap 2" --cap 3')"; run "$G" plan "$f" --models p/m1
check "graph 파서: 지시 안의 이스케이프된 큰따옴표(#17)" "$RC" 0
run "$G" run "$f" --work "${gw}e" --models p/m1 --run-id t8 --no-dash; p8="$(prompt_first ses_gt8_b_1)"
check "graph 파서: 이스케이프 지시 그대로 전달(--cap 2 는 지시의 일부, 실제 cap 은 3)" "$(tf "$(printf '%s' "$p8" | grep -cF 'compare `x` with "y" --cap 2')") $(tf "$(printf '%s' "$p8" | grep -c '출력은 3줄')")" "True True"
f="$(spf glob.spec 'a = file *.txt')"; run "$G" plan "$f" --models p/m1; check "graph 파서: 경로가 글롭으로 확장되지 않음(#32)" "$RC $(tf "$(printf '%s' "$ERR" | grep -cF '파일 없음: *.txt')")" "1 True"
f="$(spf unclosed.spec 'a = file note.txt
b = map a "q')"; run "$G" plan "$f" --models p/m1; has "graph 파서: 닫히지 않은 지시" "닫히지 않았다" "$ERR"
vcheck() {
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
vcheck twowords 'map rg = map qg "q"' "'=' 앞에는 id 하나만"
vcheck fwd 'a = reduce b "q"
b = file note.txt' "전방 참조·순환은 안 된다"
vcheck cycle 'a = reduce a "q"' "전방 참조·순환은 안 된다"
run "$G" plan "$spec" --cap; has "graph 검증: 최상위 옵션 값 없음(#24)" "--cap 에 값이 필요합니다" "$ERR"
run "$G" plan "$spec" --cap=abc; has "graph 검증: --cap=abc" "1 이상의 정수" "$ERR"
run "$G" plan "$spec" --cap=2 --models p/m1; check "graph 검증: --k=v 형식" "$RC" 0
run "$G" plan "$spec" --bogus --models p/m1; has "graph 검증: 모르는 최상위 플래그" "unknown flag --bogus" "$ERR"
run "$G" plan -- "$spec" --models p/m1; has "graph 검증: '--' 뒤는 전부 위치 인자(2개라서 거절)" "위치 인자는 spec 파일 하나만" "$ERR"
run FAKE_FAIL_SEND='*' "$G" run "$spec" --work "${gw}f" --models p/m1 --run-id t4 --no-dash
check "graph 전부 실패: exit 1" "$RC" 1; has "graph 전부 실패: 7개 보고(3+2 워커 + 건너뛴 노드 2)" "실패 7개" "$OUT"
check "graph 전부 실패: 입력이 전부 없는 reduce 는 워커를 안 띄움(지어낸 결과 없음, 이슈 #11)" "$(( $(prompts_prefix_n ses_gt4_mid_) + $(prompts_prefix_n ses_gt4_final_) ))" 0
has "graph 전부 실패: 불완전 경고 배너" "⚠ 실패 7개로 불완전" "$OUT"
has "graph 전부 실패: 건너뜀 사유" "입력 3/3개 없음(상위 워커 실패) — reduce 워커 2개를 띄우지 않음" "$ERR"
check "graph 전부 실패: 세션 정리됨" "$(sess_prefix_n ses_gt4_)" 0
printf 'big = file big.txt\nm = map big "q"\n' >"$work/big.spec"
run "$G" run "$work/big.spec" --work "${gw}b" --models p/m1 --no-dash
check "graph: 60KB 초과 항목은 거절(exit 1)" "$RC" 1; has "graph: 거절 사유" "항목이 너무 큼" "$ERR"
printf 'x = map nope "q"\n' >"$work/bad.spec"
run "$G" run "$work/bad.spec" --models p/m1 --no-dash
check "graph: 정의 안 된 입력 노드 → exit 1" "$RC" 1; has "graph: 사유" "정의되지 않았다" "$ERR"
printf 'a = reduce b "q"\nb = file note.txt\n' >"$work/cycle.spec"
run "$G" plan "$work/cycle.spec" --models p/m1
check "graph: 입력이 뒤에 정의된 순서(전방 참조) 거절" "$RC" 1
printf 'zsrc = lines todo.txt\nzm = map zsrc "요약 {{n}}/{{N}}" --models p/no-such\nzg = reduce zm "묶기" --group 2\nzf = reduce zg "최종"\n' >"$work/zero.spec"
run "$G" run "$work/zero.spec" --work "${gw}z" --models p/m1 --run-id t6 --no-dash
check "graph #64: 입력 0개 reduce 도 exit 1" "$RC" 1
check "graph #64: 보고 블록이 stdout 에(usage 약속 — 헤더·배너·실패 목록·요약)" "$(tf "$(printf '%s' "$OUT" | grep -c '최종 출력')")$(tf "$(printf '%s' "$OUT" | grep -c '⚠ 실패 5개')")$(tf "$(printf '%s' "$OUT" | grep -c '집계할 항목이 없다')")" "TrueTrueTrue"
has "graph #64: 요약 줄" "실패 5 ·" "$OUT"
check "graph #74: stderr 에 각 실패는 한 번만(끝의 중복 목록 없음)" "$(printf '%s\n' "$ERR" | grep -c 'm #1 생성')" "1"
printf 'L = lines todo.txt\nM1 = map L "q"\nM2 = map L "q" --models p/no-such\nM3 = map L "q"\nG1 = reduce M1 M2 "q" --group 2\nG2 = reduce G1 M3 "q" --allow-partial\n' >"$spec"
run "$G" run "$spec" --work "${gw}sk" --models p/m1 --run-id t11 --keep --no-dash
g2p="$(prompt_last ses_gt11_G2_1)"
has "graph #108: --allow-partial 하류 프롬프트에 스킵된 상류 갈래가 적힘" "입력 노드 G1 은 상위 실패로 통째로 스킵됐다" "$g2p"
has "graph #108: 살아남은 갈래만 결과로 주어짐(3/3)" "--- 결과 3/3 (M3 #3) ---" "$g2p"
printf 'L = lines todo.txt\nM1 = map L "q"\nM2 = map L "q" --models p/no-such\nM3 = map L "q"\nG1 = reduce M1 M2 "q" --group 2\nG2 = reduce G1 M3 "q"\n' >"$spec"
run "$G" run "$spec" --work "${gw}sn" --models p/m1 --run-id t12 --keep --no-dash
check "graph #108: --allow-partial 없어도 영향 없는 분기는 끝까지(기존 다이아몬드 정책 유지)" "$RC $(tf "$(printf '%s' "$OUT" | grep -c 'ACK results=3')")" "1 True"
has "graph #108: 그 경우에도 하류 프롬프트엔 스킵된 갈래가 적힘(조용한 불완전 아님)" "입력 노드 G1 은 상위 실패로 통째로 스킵됐다" "$(prompt_last ses_gt12_G2_1)"
P="$work/nobin"; mkdir -p "$P"; cp -as /usr/bin/. "$P/" 2>/dev/null; cp -as /bin/. "$P/" 2>/dev/null; rm -f "$P"/nc "$P"/ncat "$P"/netcat "$P"/busybox "$P"/socat
if [ -x "$P/awk" ] && [ -x "$P/setsid" ] && ! PATH="$P" command -v nc >/dev/null 2>&1; then
  printf '%s\n' "$SPEC0" >"$spec"
  run env PATH="$P" "$G" run "$spec" --work "${gw}d" --models p/m1 --run-id t8
  check "graph 기본: --dash 없이도 대시보드를 시도(nc 없어도 런은 끝까지, #82)" "$RC $(tf "$(printf '%s' "$OUT" | grep -c '^## final')")" "0 True"
  has "graph 기본: nc 없음 안내 + 스냅샷 경로(#82)" "nc 가 없어 라이브 대시보드를 띄우지 못했다 — 종료 후 스냅샷: " "$OUT"
  check "graph 기본: 스냅샷 파일 생성(#82)" "$( [ -f "${gw}d/dashboard.html" ] && echo 1 || echo 0 )" "1"
  run env PATH="$P" "$G" run "$spec" --work "${gw}n" --models p/m1 --run-id t8 --no-dash
  check "graph --no-dash: exit 0" "$RC" 0
  check "graph --no-dash: 대시보드 안내·스냅샷 없음" "$(tf "$(printf '%s' "$OUT" | grep -c '대시보드')") $( [ -f "${gw}n/dashboard.html" ] && echo 1 || echo 0 )" "False 0"
else echo "SKIP  graph 기본 대시보드: nc 없음 경로(#82) — nc 없는 PATH 를 만들 수 없음"; fi

echo "---- swarm unit: pass=$PASS fail=$FAIL"
[ "${KEEP:-0}" = 1 ] || rm -rf "$work"
[ "$FAIL" -eq 0 ]
