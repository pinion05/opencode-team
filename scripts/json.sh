# json.sh — team.sh/graph.sh/selftest*.sh/가짜 opencode 가 source 하는 공용 JSON 라이브러리(bash 래퍼). 구현은 json.awk 하나다(python·jq 불필요).
# 모든 함수는 stdin 에 JSON 문서 하나를 받는다. 빈 입력·공백만이면 조용히 exit 1(파이프 리더 계약 — 업스트림 에러는 이미 stderr 에 나왔다).
# 잘못된 JSON 이면 stderr 한 줄 + exit 2, 경로가 없으면 stderr 한 줄 + exit 1.
#   jget  [-s 구분자] '.data.id' …     스칼라 값을 원문 그대로(문자열은 디코딩, 숫자는 리터럴). 경로 여러 개면 기본 줄바꿈, -s 로 한 줄 결합
#   jlist '.data[].id'                 매치마다 한 줄([] = 그 아래 전부)   ·  jcount '.data'  원소/키 수  ·  jhas '.a.b'  존재(exit 0/1, 출력 없음)
#   jtype '.a.b'                       object|array|string|number|boolean|null ·  jtable [경로]  모든 스칼라를 경로<TAB>타입<TAB>값 으로
#   jrows '.data' time.created type    배열의 원소마다 한 줄, 고른 부분 경로의 값을 TAB 으로(제어문자 이스케이프) — awk/sort 후처리용 표
#   jjson '.a.b'                       그 하위 트리를 json.dumps 모양으로 직렬화
#   jobj  "k=v" "model=$JMARK{…}"      "key=value" 인자 → 객체 문자열. 값이 프로세스별 토큰 $JMARK 로 시작하면 원본 JSON(검증 후 그대로)
#   jrun  '<awk 프로그램>' [인자…]      stdin 을 파싱한 뒤 프로그램의 BEGIN 블록이 트리(NT/NV/NN/NK/NC/ROOT, 도우미는 json.awk 머리말)와
#                                      인자 A[1..NARGS] 를 읽는다. 로직이 많은 명령(say/read/info/…)이 쓴다 — 텍스트를 한 번 더 인코딩하지 않는다.
J_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
J_AWK="$J_DIR/json.awk"
# 객체 조립용 원본-JSON 표식: 프로세스별 무작위 토큰. 예전엔 고정 접두사 "@json:" 라 그걸로 시작하는 사용자 텍스트가 객체로 변조됐다(이슈 #30).
JMARK="${JMARK:-@json:$(head -c 6 /dev/urandom | od -An -tx1 | tr -d ' \n'):}"
jawk()   { LC_ALL=C awk -f "$J_AWK" "$@"; }
jget()   { local sep=$'\n'; if [ "${1:-}" = -s ]; then sep="$2"; shift 2; fi; jawk -v MODE=get -v SEP="$sep" "$@"; }
jlist()  { jawk -v MODE=list "$@"; }
jcount() { jawk -v MODE=count "$@"; }
jhas()   { jawk -v MODE=has "$@"; }
jtype()  { jawk -v MODE=type "$@"; }
jtable() { jawk -v MODE=table "$@"; }
jrows()  { jawk -v MODE=rows "$@"; }
jjson()  { jawk -v MODE=json "$@"; }
jobj()   { jawk -v MODE=obj -- "$JMARK" "$@"; }
jrun()   { local prog="$1"; shift; jawk -f <(printf '%s\n' "$prog") -v MODE=run "$@"; }
