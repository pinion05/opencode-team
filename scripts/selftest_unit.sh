#!/usr/bin/env bash
set -uo pipefail
T="$(cd "$(dirname "$1")" && pwd)/team.sh"
. "$(dirname "$T")/json.sh"
W="$(mktemp -d "${TMPDIR:-/tmp}/opencode-selftest-unit.XXXXXX")"
PASS=0; FAIL=0
ok()   { PASS=$((PASS + 1)); echo "PASS  $1"; }
bad()  { FAIL=$((FAIL + 1)); echo "FAIL  $1 — $2"; }
check(){ if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want=[$3] got=[$2]"; fi; }
rcout() {
  local r; r="$( { "$@"; printf 'x%d' "$?"; } 2>"$W/.err")"; RC="${r##*x}"; OUT="${r%x*}"; OUT="${OUT%$'\n'}"; ERR="$(cat "$W/.err")"; printf '%s|%s' "$RC" "$OUT"
}
ms() { local s; s=$(date +%s%N); "$@" >/dev/null; echo $(( ($(date +%s%N) - s) / 1000000 )); }
awk_var() {
  LC_ALL=C awk -v v="$1" -v q="'" '$0 == v "=" q { on = 1; next } on && $0 == q { exit } on' "$2"
}
runout() {
  local v="$1" data="$2"; shift 2
  printf '%s' "{\"data\":$data}" | rcout jrun "$(awk_var "$v" "$T")" "$@"
}
rawout() {
  local v="$1" data="$2"; shift 2
  printf '%s' "$data" | rcout jrun "$(awk_var "$v" "$T")" "$@"
}
base() { printf '[{"time": {"created": 5}, "type": "assistant", "content": [{"type": "text", "text": %s}]},{"time": {"created": 6}, "type": "idle", "outcome": "succeeded"}]' "$1"; }

echo "== 유닛: JSON 파서(json.awk) =="
check "parser: 다중줄 텍스트 그대로" "$(jobj 't=첫줄
둘째 줄 "q" \ 탭	끝' | jget .t)" '첫줄
둘째 줄 "q" \ 탭	끝'
check "parser: 이모지 서러게이트 쌍(🚀 = \ud83d\ude80) → UTF-8 바이트" "$(printf '%s' '{"t":"a\ud83d\ude80b\ud83d\ude00"}' | jget .t | od -An -tx1 | tr -d ' \n')" '61f09f9a8062f09f98800a'
check "parser: 2·3바이트 \u 이스케이프(한글·€)" "$(printf '%s' '{"t":"\uac00\ub098\t\u20ac"}' | jget .t | od -An -tx1 | tr -d ' \n')" 'eab080eb829809e282ac0a'
check "parser: \" \\ \/ \b \f \n \r \t 이스케이프" "$(printf '%s' '{"t":"q\"w\\\\e\/\b\f\n\r\tx"}' | jget .t | od -An -tx1 | tr -d ' \n')" '7122775c5c652f080c0a0d09780a'
check "parser: \u00XX 제어문자(대소문자 16진수)" "$(printf '%s' '{"t":"a\u0001b\u001Fc\u007f"}' | jget .t | od -An -tx1 | tr -d ' \n')" '6101621f637f0a'
check "parser: 홀로 온 서러게이트는 U+FFFD(죽지 않는다)" "$(printf '%s' '{"t":"\ud800"}' | jget .t | od -An -tx1 | tr -d ' \n')" 'efbfbd0a'
check "parser: 중첩 12단계" "$(printf '%s' '{"a":{"a":{"a":{"a":{"a":{"a":{"a":{"a":{"a":{"a":{"a":{"a":"x"}}}}}}}}}}}}' | jget .a.a.a.a.a.a.a.a.a.a.a.a)" x
check "parser: 한글 키" "$(printf '%s' '{"한글":"키","데이터":{"목록":[1,2]}}' | jget -s ' ' .한글 '.데이터.목록[0]' '.데이터.목록.1')" '키 1 2'
check "parser: 한글 키 + [] 목록" "$(printf '%s' '{"데이터":{"목록":[{"이름":"a"},{"이름":"b"}]}}' | jlist '.데이터.목록[].이름' | paste -sd' ')" 'a b'
check "parser: 중복 키는 마지막 값(python 과 같다)" "$(printf '%s' '{"a":1,"b":2,"a":3}' | jget -s ' ' .a .b)" '3 2'
check "parser: 중복 키(객체) — 마지막 값이 첫 자리를 덮는다, 사라진 하위 키는 없다" "$(printf '%s' '{"a":{"x":1,"y":2},"b":0,"a":{"x":3}}' | jjson .) $(printf '%s' '{"a":{"x":1,"y":2},"b":0,"a":{"x":3}}' | jget .a.x) $(printf '%s' '{"a":{"x":1,"y":2},"b":0,"a":{"x":3}}' | jhas .a.y; echo $?)" '{"a": {"x": 3}, "b": 0} 3 1'
check "parser: 숫자는 리터럴 그대로(int·float·지수·큰 정수·-0)" "$(printf '%s' '{"i":-42,"f":3.14159,"e":1.5e10,"E":-2E-3,"big":123456789012345678901234567890,"z":0,"nz":-0}' | jget -s '|' .i .f .e .E .big .z .nz)" '-42|3.14159|1.5e10|-2E-3|123456789012345678901234567890|0|-0'
check "parser: null vs 없음(jhas)" "$(printf '%s' '{"a":null}' | jhas .a; echo -n "$? "; printf '%s' '{"a":null}' | jhas .b; echo $?)" '0 1'
check "parser: null 의 타입·값" "$(printf '%s' '{"a":null}' | jtype .a) $(printf '%s' '{"a":null}' | jget .a)" 'null null'
check "parser: 불리언 타입·값" "$(printf '%s' '{"t":true,"f":false}' | jtype .t) $(printf '%s' '{"t":true,"f":false}' | jget -s ' ' .t .f)" 'boolean true false'
check "parser: 타입(object/array/string/number)" "$(for p in .o .a .s .n; do printf '%s' '{"o":{"x":1},"a":[1],"s":"s","n":1}' | jtype $p; done | paste -sd' ')" 'object array string number'
check "parser: count(배열 원소·객체 키)" "$(printf '%s' '{"a":[1,2,3],"o":{"x":1,"y":2}}' | jcount .a) $(printf '%s' '{"a":[1,2,3],"o":{"x":1,"y":2}}' | jcount .o)" '3 2'
check "parser: 빈 입력 → 조용히 exit 1" "$(rcout jget .a </dev/null)" '1|'
check "parser: 공백만 → 조용히 exit 1" "$(printf ' \n\t\n\r\n' | rcout jget .a)" '1|'
check "parser: 잘못된 JSON → stderr 한 줄 + exit 2" "$(printf '%s' '{"a":' | jget .a 2>&1 >/dev/null | wc -l | tr -d ' ')줄 $(printf '%s' '{"a":' | jget .a >/dev/null 2>&1; echo $?) $(printf '%s' '{"a":' | jget .a 2>&1 >/dev/null | cut -c1-5)" '1줄 2 json:'
check "parser: 값 뒤 쓰레기 → 에러" "$(printf '%s' '{"a":1} x' | jget .a >/dev/null 2>&1; echo $?)" 2
check "parser: 여러 문서(JSON lines)는 한 번에 못 읽는다 → 에러" "$(printf '%s\n%s\n' '{"a":1}' '{"a":2}' | jget .a >/dev/null 2>&1; echo $?)" 2
check "parser: 문자열 안의 원본 줄바꿈(규격 위반) → 에러" "$(printf '%s' '{"t":"a
b"}' | jget .t >/dev/null 2>&1; echo $?)" 2
check "parser: 따옴표 안 닫힘 → 에러" "$(printf '%s' '{"t":"abc' | jget .t >/dev/null 2>&1; echo $?)" 2
check "parser: 경로 없음 → exit 1" "$(printf '%s' '{"a":1}' | jget .b >/dev/null 2>&1; echo $?)" 1
check "parser: 배열 첨자·[] 혼합 경로" "$(printf '%s' '{"data":[{"content":[{"type":"text","text":"x"},{"type":"text","text":"y"}]},{"content":[{"type":"text","text":"z"}]}]}' | jlist '.data[].content[].text' | paste -sd' ')" 'x y z'
check "parser: table 모드(경로<TAB>타입<TAB>값, 제어문자 이스케이프)" "$(printf '%s' '{"a":[1,"x\ny",null,true]}' | jtable | tr '\t' '|' | paste -sd'|')" '.a.0|number|1|.a.1|string|x\ny|.a.2|null|null|.a.3|boolean|true'
check "parser: rows 모드(원소마다 고른 필드를 TAB 으로, 없는 값은 빈 칸·null 은 null)" "$(printf '%s' '{"data":[{"time":{"created":5},"type":"user","text":"a\nb"},{"time":{"created":6},"type":"idle","outcome":null},{"type":3}]}' | jrows .data time.created type outcome text | tr '\t' '|')" '5|user||a\nb
6|idle|null|
|3||'
check "parser: json 모드 직렬화 = json.dumps 모양" "$(printf '%s' '{"a":"x\ny","b":[1,{"c":false}],"d":null,"e":"가🚀"}' | jjson .)" '{"a": "x\ny", "b": [1, {"c": false}], "d": null, "e": "가🚀"}'
check "parser: 직렬화의 제어문자는 \u00XX 소문자" "$(printf '%s' '{"t":"a\u0001b\u001fc\u001f"}' | jjson .t)" '"a\u0001b\u001fc\u001f"'
check "parser: 여러 줄로 펼쳐진(pretty) 입력·CRLF" "$(printf '{\n  "data": [\n    {"id": "a",\n     "n": 1.5e3},\r\n    {"id": "b"}\n  ]\n}\n' | jlist '.data[].id' | paste -sd' ')" 'a b'

echo "== 유닛: 쓰기(jobj) → 읽기 왕복 =="
check "writer: key=value → 객체, JMARK 원본 JSON 스플라이스, 그 외는 문자열" "$(jobj "a=${JMARK}{\"x\": 1}" "b=${JMARK}[1, 2]" "c=false" "d=" "e=1" | jjson .)" '{"a": {"x": 1}, "b": [1, 2], "c": "false", "d": "", "e": "1"}'
check "writer: 원본 JSON 은 검증 뒤 그대로 이어 붙인다" "$(jobj "a=${JMARK}{\"providerID\": \"p\", \"id\": \"m\"}" "resume=${JMARK}false")" '{"a": {"providerID": "p", "id": "m"}, "resume": false}'
check "writer: JMARK 가 아닌 '@json:' 접두는 문자열(이슈 #30)" "$(jobj "t=@json:{\"a\":1}" "f=@json:false")" '{"t": "@json:{\"a\":1}", "f": "@json:false"}'
check "writer: 빈 인자는 건너뛴다" "$(jobj "" "a=1" "")" '{"a": "1"}'
check "writer: 키는 첫 = 까지, = 없는 인자는 빈 키·빈 값" "$(jobj "k=a=b" "nokey" "=v")" '{"k": "a=b", "nokey": "", "": "v"}'
check "writer: 인자 없음 → {}" "$(jobj)" '{}'
check "writer: 잘못된 원본 조각 → exit 2(요청 본문 조립 실패로 이어진다)" "$(jobj "a=${JMARK}oops" >/dev/null 2>&1; echo $?)" 2
check "writer: 원본 조각 뒤 쓰레기 → exit 2" "$(jobj "a=${JMARK}1 2" >/dev/null 2>&1; echo $?)" 2
TXT='가나다 "q" \ $HOME `x` — 한글 🚀
둘째 줄	탭 \n 리터럴 \\ 끝'
check "writer→reader: 다중줄·따옴표·백슬래시·탭·이모지 왕복" "$(jobj "text=$TXT" | jget .text)" "$TXT"
check "writer: 이스케이프 형태(json.dumps 와 같다)" "$(jobj "text=$TXT")" '{"text": "가나다 \"q\" \\ $HOME `x` — 한글 🚀\n둘째 줄\t탭 \\n 리터럴 \\\\ 끝"}'
check "writer: 제어문자는 \u00XX 소문자" "$(jobj "t=$(printf 'a\001b\037c')" | jjson .t)" '"a\u0001b\u001fc"'
BIG="$(head -c 200 /dev/zero | tr '\0' 'x'; for i in $(seq 4200); do printf '가나다 🚀 "q" \\ $x\n'; done)"
check "writer→reader: 100KB+ 이모지 문자열 왕복($(printf '%s' "$BIG" | wc -c | tr -d ' ')바이트)" "$(jobj "text=$BIG" | jget .text)" "$BIG"
jobj "text=$BIG" >"$W/bigobj.json"
echo "NOTE  writer→reader 100KB+ 왕복: jobj $(ms jobj "text=$BIG")ms · jget $(ms jget .text <"$W/bigobj.json")ms"

echo "== 유닛: 500KB 입력 =="
LC_ALL=C awk 'BEGIN {
  printf "{\"data\":["
  for (i = 1; i <= 1050; i++) {
    if (i > 1) printf ","
    printf "{\"id\":\"m%d\",\"type\":\"assistant\",\"time\":{\"created\":%d},\"model\":{\"providerID\":\"p\",\"id\":\"m1\"},\"content\":[{\"type\":\"text\",\"text\":\"줄 %d \\\"q\\\" \\\\ 🚀 가나다라마바사 %s\"},{\"type\":\"tool\",\"name\":\"shell\",\"state\":{\"input\":{\"command\":\"sleep %d; echo x\",\"timeout\":60000},\"status\":\"completed\"}}]}", i, i, i, "한글 텍스트 ", i
    printf ",{\"id\":\"u%d\",\"type\":\"user\",\"time\":{\"created\":%d},\"text\":\"질문 %d \\\"q\\\" \\\\ x\\n둘째줄 😀\"}", i, i, i
    printf ",{\"id\":\"i%d\",\"type\":\"idle\",\"outcome\":\"succeeded\",\"time\":{\"created\":%d}}", i, i
  }
  print "]}" }' >"$W/big.json" 2>"$W/.gen"
[ -s "$W/.gen" ] && echo "NOTE  500KB 생성기 stderr: $(cat "$W/.gen")"
SZ=$(wc -c <"$W/big.json" | tr -d ' ')
tc=$(ms jcount .data <"$W/big.json"); tl=$(ms jlist '.data[].content[].text' <"$W/big.json")
[ "$tc" -lt 500 ] && [ "$tl" -lt 500 ] && ok "parser: 500KB(${SZ}B) 입력 파싱이 0.5s 안(jcount ${tc}ms · jlist ${tl}ms)" || bad "parser: 500KB 입력 파싱이 0.5s 안" "jcount=${tc}ms jlist=${tl}ms"
check "parser: 500KB 내용 일치(assistant 텍스트 1050개)" "$(jlist '.data[].content[].text' <"$W/big.json" | wc -l | tr -d ' ') $(jlist '.data[].content[].text' <"$W/big.json" | sed -n '1050p')" "1050 줄 1050 \"q\" \\ 🚀 가나다라마바사 한글 텍스트 "
check "parser: 500KB 값 하나(jget)" "$(jget .data.996.id <"$W/big.json") $(jget -s ' ' .data.996.content.1.state.input.timeout .data.996.content.1.state.input.command <"$W/big.json")" "m333 60000 sleep 333; echo x"
tr_=$(ms jrun "$(awk_var READ_AWK "$T")" all 1 1 <"$W/big.json"); ts_=$(ms jrun "$(awk_var SAY_AWK "$T")" "" 0 <"$W/big.json")
[ "$tr_" -lt 1000 ] && [ "$ts_" -lt 1000 ] && ok "로직 본문: 500KB read(read --all --tools ${tr_}ms)·say(${ts_}ms) 1s 안(실사용은 limit=200 → 수백 KB 까지)" || bad "로직 본문: 500KB read·say 1s 안" "read=${tr_}ms say=${ts_}ms"

echo "== 유닛 (say/read/info 메시지 추출, 모델 호출 없음) =="
check "say 본문: 텍스트" "$(runout SAY_AWK "$(base '"hello"')" "" 0)" $'0|hello'
check "say 본문: 폭 없는 공백만 → 텍스트 없음 3" "$(runout SAY_AWK "$(base '"\u200b"')" "" 0)" $'3|'
check "say 본문: 공백만 → 텍스트 없음 3" "$(runout SAY_AWK "$(base '" \n\t"')" "" 0)" $'3|'
check "say 본문: 실패 → 1" "$(runout SAY_AWK '[{"time": {"created": 6}, "type": "idle", "outcome": "failed", "error": {"type": "x", "message": "m"}}]' "" 0)" $'1|run failed: x: m'
check "say 본문: 중단 → 2" "$(runout SAY_AWK '[{"time": {"created": 6}, "type": "idle", "outcome": "interrupted"}]' "" 0)" $'2|run interrupted'
OLD='{"id": "old", "time": {"created": 1}, "type": "assistant", "content": [{"type": "text", "text": "OLD"}]}'
NEW="$(base '"NEW"' | sed 's/^\[//; s/\]$//')"
check "say 본문: 앵커 이전 메시지 제외" "$(runout SAY_AWK "[$OLD,$NEW]" old 0)" $'0|NEW'
check "say 본문: 앵커 다음부터(뒤에 아무것도 없음 → 3)" "$(runout SAY_AWK "[$OLD]" old 0)" $'3|'
check "say 본문: 앵커가 목록에 없으면 보낸 시각 이후만(t0)" "$(runout SAY_AWK "[$OLD,$NEW]" nosuch 5)" $'0|NEW'
check "say 본문: 텍스트 조각들은 줄바꿈으로 잇고 strip" "$(runout SAY_AWK '[{"time": {"created": 1}, "type": "assistant", "content": [{"type": "text", "text": "  a\n1  "}, {"type": "tool", "name": "x"}, {"type": "text", "text": "b🚀"}]}]' "" 0)" $'0|a\n1\nb🚀'
check "say 본문: 응답 순서를 만들지 않는다(created 정렬)" "$(runout SAY_AWK '[{"time": {"created": 9}, "type": "assistant", "content": [{"type": "text", "text": "B"}]}, {"time": {"created": 2}, "type": "assistant", "content": [{"type": "text", "text": "A"}]}]' "" 0)" $'0|A\nB'
check "say 본문: 실행 중(idle 없음)·텍스트 없음 → 3" "$(runout SAY_AWK '[]' "" 0)" $'3|'
check "say 본문: 보이지 않는 문자(U+200B~D·FEFF·U+2060)만 → 텍스트 없음" "$(runout SAY_AWK "$(base '"\u200b\u200c\u200d\ufeff\u2060"')" "" 0)" $'3|'
check "read 본문: 폭 없는 공백만 → 출력 없음" "$(runout READ_AWK "$(base '"\u200b"')" last 1 0)" $'0|'
check "read 본문: user 원문 + assistant, --- role 헤더" "$(runout READ_AWK '[{"time": {"created": 1}, "type": "user", "text": "질문 \"q\"\n둘째줄"}, {"time": {"created": 2}, "type": "assistant", "content": [{"type": "text", "text": "답"}]}, {"time": {"created": 3}, "type": "idle", "outcome": "succeeded"}]' all 1 0)" $'0|--- user\n질문 "q"\n둘째줄\n--- assistant\n답'
check "read 본문: --last 2 는 assistant 만 뒤에서 2개" "$(runout READ_AWK '[{"time": {"created": 1}, "type": "user", "text": "q"}, {"time": {"created": 2}, "type": "assistant", "content": [{"type": "text", "text": "A1"}]}, {"time": {"created": 3}, "type": "user", "text": "r"}, {"time": {"created": 4}, "type": "assistant", "content": [{"type": "text", "text": "A2"}]}, {"time": {"created": 5}, "type": "assistant", "content": [{"type": "text", "text": "A3"}]}, {"time": {"created": 6}, "type": "idle", "outcome": "succeeded"}]' last 2 0)" $'0|--- assistant\nA2\n--- assistant\nA3'
check "read 본문: --tools 는 [tool 이름] json.dumps(input)[:160]" "$(runout READ_AWK '[{"time": {"created": 1}, "type": "assistant", "content": [{"type": "text", "text": "x"}, {"type": "tool", "name": "shell", "state": {"input": {"command": "sleep 8; echo BASE", "timeout": 60000}}}, {"type": "tool", "tool": "oldtool", "state": {}}]}]' last 1 1)" $'0|--- assistant\nx\n  [tool shell] {"command": "sleep 8; echo BASE", "timeout": 60000}\n  [tool oldtool] null'
pre='  [tool t] '; jpre='{"k": "'; y="$(head -c 300 /dev/zero | tr '\0' y)"
check "read 본문: --tools 긴 input 은 160자에서 자름" "$(runout READ_AWK "[{\"time\": {\"created\": 1}, \"type\": \"assistant\", \"content\": [{\"type\": \"tool\", \"name\": \"t\", \"state\": {\"input\": {\"k\": \"$y\"}}}]}]" last 1 1)" "0|--- assistant
${pre}${jpre}$(printf '%s' "$y" | cut -c1-$((160 - ${#jpre})))"
check "read 본문: 마지막 실행 중단 표시" "$(runout READ_AWK '[{"time": {"created": 1}, "type": "assistant", "content": [{"type": "text", "text": "x"}]}, {"time": {"created": 2}, "type": "idle", "outcome": "interrupted"}]' last 1 0)" $'0|--- assistant\nx\n[last run: interrupted]'
check "read 본문: 마지막 실행 실패 사유" "$(runout READ_AWK '[{"time": {"created": 2}, "type": "idle", "outcome": "failed", "error": {"type": "ProviderError", "message": "boom"}}]' all 1 0)" $'0|[last run: failed — ProviderError: boom]'
syn='[{"time": {"created": 1}, "type": "user", "text": "q"}, {"time": {"created": 2}, "type": "synthetic", "description": "참고-분석", "text": "통지 N1"}, {"time": {"created": 3}, "type": "assistant", "content": [{"type": "text", "text": "대기"}]}, {"time": {"created": 4}, "type": "synthetic", "text": "통지 N2"}, {"time": {"created": 5}, "type": "assistant", "content": [{"type": "text", "text": "계속"}]}]'
check "read 본문: --all 은 synthetic 통지를 [라벨] 원문 으로 순서대로 찍음(#119)" "$(runout READ_AWK "$syn" all 1 0)" $'0|--- user\nq\n--- synthetic\n[참고-분석] 통지 N1\n--- assistant\n대기\n--- synthetic\n통지 N2\n--- assistant\n계속'
check "read 본문: --last N 은 assistant 만 고른다 — synthetic 은 안 끼고 개수도 안 센다(#119)" "$(runout READ_AWK "$syn" last 2 0)" $'0|--- assistant\n대기\n--- assistant\n계속'
check "info 본문: busy + tokens 0 → starting(경과 초, 교착 단정 없음 #80)" "$(runout INFO_AWK '{"id": "ses_i", "time": {"busy": 10000}, "tokens": {}}' 13000 | sed -n 's/^state  : //p')" 'starting(3s · 첫 토큰 대기 — 수십 초 넘으면 #51 교착 의심)'
check "info 본문: tokens 있으면 running" "$(runout INFO_AWK '{"id": "ses_i", "time": {"busy": 10}, "tokens": {"input": 5}}' 20000 | sed -n 's/^state  : //p')" 'running'
check "info 본문: idle" "$(runout INFO_AWK '{"id": "ses_i", "time": {"busy": 10, "idle": 11}, "tokens": {}}' 20000 | sed -n 's/^state  : //p')" 'idle'
check "info 본문: 표시 형식(없는 필드는 None, tokens 는 json.dumps 모양)" "$(runout INFO_AWK '{"id": "ses_a", "title": "t \"q\"", "agent": "general", "model": {"providerID": "p", "id": "m", "variant": "low"}, "tokens": {"input": 5, "cache": {"read": 1}}}' | tr '\n' '|')" '0|id     : ses_a|parent : None|title  : t "q"|agent  : general | model: p/m | variant: low|cwd    : None|state  : idle|tokens : {"input": 5, "cache": {"read": 1}}'
check "info 본문: tokens 없음 → null" "$(runout INFO_AWK '{"id": "ses_a"}' | sed -n 's/^tokens : //p')" 'null'
check "info 둘째: last run succeeded 는 뒤에 빈칸(python print 모양)" "$(runout INFO_LAST_AWK '[{"outcome": "succeeded"}]')" $'0|last run: succeeded '
check "info 둘째: 실패 사유" "$(runout INFO_LAST_AWK '[{"outcome": "failed", "error": {"type": "ProviderError", "message": "boom"}}]')" $'0|last run: failed — ProviderError: boom'
check "info 둘째: idle 없음 → 출력 없음" "$(runout INFO_LAST_AWK '[]')" $'0|'
check "ls 본문: %-36s %-8s %-28s 제목(60자), 자기(me) 제외·한글은 문자 폭" "$(runout SESSIONS_AWK '[{"id": "ses_a", "time": {"busy": 10, "idle": 3}, "model": {"providerID": "p", "id": "m1"}, "title": "가나다"}, {"id": "ses_b", "time": {"busy": 2, "idle": 9}}, {"id": "me", "title": "skip"}]' me)" "0|$(printf '%-36s %-8s %-28s %s' ses_a running p/m1 가나다)
$(printf '%-36s %-8s %-28s %s' ses_b idle / )"
check "jobs 본문: 형식, 없는 값은 None, title 없으면 command" "$(rawout JOBS_AWK '{"data": [{"id": "j1", "kind": "subagent", "status": "running", "sessionID": "s", "title": "t"}, {"command": "ls -l"}]}')" "0|$(printf '%-34s %-9s %-10s %-36s %s' j1 subagent running s t)
$(printf '%-34s %-9s %-10s %-36s %s' None None None None 'ls -l')"
check "inbox 본문: id type delivery | 텍스트(80자, 줄바꿈 → 공백), payload.text 우선" "$(rawout INBOX_AWK '{"data": [{"id": "m1", "type": "user", "delivery": "steer", "text": "a\nb"}, {"id": "m2", "type": "synthetic", "payload": {"text": "p"}}]}')" $'0|m1 user steer | a b\nm2 synthetic None | p'
check "whoami 본문: 루트면 (root session)" "$(rawout WHOAMI_AWK '{"data": {"id": "me", "title": "t"}}')" $'0|me    : me\nparent: (root session)\ntitle : t'
check "wait 본문: running/idle, data 없음은 exit 1" "$(rawout WAIT_AWK '{"data": {"time": {"busy": 10}}}') $(rawout WAIT_AWK '{}')" $'0|running 1|'
check "parent 본문: 부모 없음 → 빈 값" "$(rawout PARENT_AWK '{"data": {"id": "me"}}')" $'0|'
check "anchor 본문: 마지막 메시지 id, 없으면 빈 값" "$(rawout ANCHOR_AWK '{"data": [{"id": "last"}]}') $(rawout ANCHOR_AWK '{"data": []}')" $'0|last 0|'
check "stop 본문: interrupted false 만 실패(평면·래핑·비JSON 모두)" "$(rawout STOP_IC_AWK '{"interrupted": false}') $(rawout STOP_IC_AWK '{"interrupted": true}') $(rawout STOP_IC_AWK '{"data": {"interrupted": false}}') $(rawout STOP_IC_AWK 'not json' | cut -d'|' -f1)" $'0|false 0|ok 0|false 2'
check "stop 본문: busy 인데 idle 없음(로딩 교착) → exit 0" "$(rawout STOP_BUSY_AWK '{"data": {"time": {"busy": 10}}}' | cut -d'|' -f1) $(rawout STOP_BUSY_AWK '{"data": {"time": {"busy": 10, "idle": 3}}}' | cut -d'|' -f1)" $'0 1'
MODEL_AWK="$(awk_var MODEL_AWK "$T")"
check "model 본문: 있으면 Model.Ref JSON" "$(printf '%s' '{"data": [{"providerID": "p", "id": "m1"}, {"providerID": "p", "id": "m2", "modelID": "m2x", "variants": [{"id": "low"}, {"id": "high"}]}]}' | jrun "$MODEL_AWK" p m2x low 2>&1; echo "rc=$?")" '{"providerID": "p", "id": "m2x", "variant": "low"}
rc=0'
check "model 본문: 없는 모델 → 정렬된 목록" "$(printf '%s' '{"data": [{"providerID": "p", "id": "b"}, {"providerID": "p", "id": "a", "modelID": "a"}, {"providerID": "p", "id": "a"}]}' | jrun "$MODEL_AWK" p zz "" 2>&1; echo "rc=$?")" '--model: p/zz 없음 — 이 provider 의 모델: a, b
rc=1'
check "model 본문: provider 없음·variant 없음(python repr 모양)" "$(printf '%s' '{"data": [{"providerID": "p", "id": "m1", "variants": [{"id": "low"}, {"id": null}]}]}' | jrun "$MODEL_AWK" q m1 "" 2>&1; echo "rc=$?"; printf '%s' '{"data": [{"providerID": "p", "id": "m1", "variants": [{"id": "low"}, {"id": null}]}]}' | jrun "$MODEL_AWK" p m1 ultra 2>&1; echo "rc=$?")" "--model: provider 없음: q
rc=1
--model: variant #ultra 없음 (가능: ['low', None])
rc=1"
AGENT_AWK="$(awk_var AGENT_AWK "$T")"; AGENT_CWD_AWK="$(awk_var AGENT_CWD_AWK "$T")"
check "agent 본문: 있음 0 · 없음 1+사유 · 빈 목록·data 없음 4" "$(printf '%s' '{"data": [{"id": "general"}, {"id": "explore"}]}' | jrun "$AGENT_AWK" explore 2>&1; echo "rc=$?"; printf '%s' '{"data": [{"id": "general"}, {"id": "explore"}]}' | jrun "$AGENT_AWK" nosuch 2>&1; echo "rc=$?"; printf '%s' '{"data": []}' | jrun "$AGENT_AWK" x 2>&1; echo "rc=$?"; printf '%s' '{}' | jrun "$AGENT_AWK" x 2>&1; echo "rc=$?")" 'rc=0
agent 없음: nosuch (가능: general, explore)
rc=1
rc=4
rc=4'
check "agent --cwd 본문: 없는 agent 사유·빈 목록 4" "$(printf '%s' '{"data": [{"id": "general"}]}' | jrun "$AGENT_CWD_AWK" explore /d 2>&1; echo "rc=$?"; printf '%s' '{"data": []}' | jrun "$AGENT_CWD_AWK" explore /d 2>&1; echo "rc=$?")" '--agent: explore 가 --cwd(/d) 의 에이전트 목록에 없습니다 (가능: general)
rc=1
rc=4'
two='[{"time": {"created": 1}, "type": "assistant", "content": [{"type": "tool", "name": "a", "state": {"status": "completed", "input": {"command": "x"}, "content": [{"type": "text", "text": "OK1"}], "metadata": {"status": "completed", "exit": 0}}}, {"type": "tool", "name": "b", "state": {"status": "completed", "input": {"command": "y"}, "content": [{"type": "text", "text": "no dir"}, {"type": "text", "text": "Exit code: 2"}], "metadata": {"status": "completed", "exit": 2}}}]}]'
want_two=$'0|--- assistant\n  [tool a] {"command": "x"} → completed exit 0: OK1\n  [tool b] {"command": "y"} → completed exit 2: no dir'
check "read 본문: --tools 같은 모양 도구 2개 모두 상태·출력 표시(#58)" "$(runout READ_AWK "$two" last 1 1)" "$want_two"

in90="$(printf 'a%.0s' {1..90})"; in81="$(printf '가%.0s' {1..81})"; in80="$(printf 'b%.0s' {1..80})"
check "inbox 본문: 80자 넘으면 79자+… 로 잘림 표시(#60)" "$(rawout INBOX_AWK "{\"data\": [{\"id\": \"m1\", \"type\": \"user\", \"payload\": {\"text\": \"sleep 90 ${in90}-END\"}}]}")" "0|m1 user None | sleep 90 $(printf 'a%.0s' {1..70})…"
check "inbox 본문: 한글은 문자 수로 79자+…, 80자 이하는 그대로(#60)" "$(rawout INBOX_AWK "{\"data\": [{\"id\": \"m2\", \"type\": \"user\", \"payload\": {\"text\": \"${in81}-END\"}}, {\"id\": \"m3\", \"type\": \"user\", \"payload\": {\"text\": \"$in80\"}}]}")" "0|m2 user None | $(printf '가%.0s' {1..79})…"$'\n'"m3 user None | $in80"

check "jobj: 값 중간의 JMARK(중첩 마커)는 명확히 거절(#76)" "$(jobj "nodes=${JMARK}[{\"w\":\"${JMARK}[1,2]\"}]" 2>&1; echo "rc=$?")" "json: 값 중간에 JMARK 가 있다 — 중첩 마커는 지원하지 않는다(안쪽부터 jobj 로 조립해 통째로 넘길 것)
rc=2"
check "jobj: 안쪽부터 조립해 통째로 넘기면 중첩이 된다(#76)" "$(inner="$(jobj "w=${JMARK}[1,2]")"; jobj "nodes=${JMARK}[$inner]" | jget '.nodes[0].w[1]')" 2
check "jobj: 따옴표 밖 중첩도 같은 안내(#76)" "$(jobj "n=${JMARK}[${JMARK}1]" 2>&1 | grep -c '중첩 마커는 지원하지 않는다')" 1

echo "---- unit: pass=$PASS fail=$FAIL"
[ "${KEEP:-0}" = 1 ] || rm -rf "$W"
[ "$FAIL" -eq 0 ]
