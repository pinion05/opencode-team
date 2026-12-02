#!/usr/bin/env bash
# graph.sh — 팬아웃/팬인을 자유롭게 조합하는 실행기. 스펙 한 줄 = 노드 하나. 메인은 이 스크립트를 한 번 돌리고 최종 출력만 받는다.
#   워커는 부모 없는 루트 세션 → 누구도 깨우지 않는다. 대기·수집·다음 단계 전달은 이 스크립트가 한다(모델이 오케스트레이션하지 않는다).
# usage:
#   graph.sh run <spec.txt> [옵션]    실행. 끝나면 최종 노드(어느 노드의 입력도 아닌 것)의 출력을 찍는다. 실패가 있으면 exit 1
#   graph.sh plan <spec.txt>          계획만: 노드별 항목 수·워커 수·최종 노드 표시(세션 안 생김)
#     --cap N(기본 15)  --models a,b  --agent general|explore  --max-parallel K(기본 25)  --timeout S(기본 300)
#     --keep(워커 세션을 안 지움)  --quiet(최종 출력 대신 파일 경로만)  --work <dir>  --run-id NAME(기본: 시각_pid)
# spec: 한 줄에 <id> = <op> <입력…> "<지시>" [옵션]. 위에서부터 실행되므로 입력 노드가 먼저 와야 한다(전방 참조·순환 거절).
#   split <파일> <N>        파일을 N 등분(빈 줄 경계) → 항목 N개      lines <파일>   비어 있지 않은 줄 = 항목(# 시작 줄 제외)
#   file  <파일>            파일 전체 = 항목 1개
#   map   <노드> "<지시>"    항목마다 워커 1개(팬아웃). 항목은 본문에 인라인. {{n}} {{N}} 치환. --repeat K: 항목 1개를 K 번(역할 분할)
#   reduce <노드…> "<지시>"  입력 노드의 모든 항목을 워커 1개에게(팬인) → 항목 1개. --group K: K개씩 묶어 부분 팬인 → ceil(M/K)개(계층 집계)
#   노드 옵션: --cap N  --models a,b  --agent A  --group K  --repeat K  (+ reduce 전용 --allow-partial).  입력을 여럿 받는 reduce 로 분기→합류(다이아몬드).
#   지시 안의 큰따옴표는 \\" 로 이스케이프. 지시는 프로세스별로 그대로 전달된다(옵션으로 새지 않는다).
# 실패 정책: 입력이 하나라도 없으면 map·reduce 모두 워커를 띄우지 않는다(빈 입력을 주면 모델이 지어낸다). reduce 만 --allow-partial 로
#   남은 입력으로 진행 가능(빠진 건 프롬프트에 센티널 없이 "M개 중 K개 누락" 한 줄로만 알린다). 실패가 있으면 최종 출력 맨 위와
#   최종 파일 끝에 ⍰ 실패 목록을 남기고 exit 1 (--quiet 도 같다).
# 메인에서는 셸 도구의 background 로 돌린다 → 메인은 명령 한 번, 결과 한 번. 중간 워커의 보고는 메인에 오지 않는다.
set -euo pipefail
set -f   # 스펙의 경로·지시가 셸 글롭으로 확장되지 않게(이슈 #32). 이 스크립트는 글롭이 필요 없다.
T="$(cd "$(dirname "$0")" && pwd)/team.sh"   # team.sh 가 OC_BIN(opencode 절대경로)을 해소한다
SW="$(cd "$(dirname "$0")" && pwd)/swarm.sh"
OC_BIN="${OC_BIN:-$(command -v opencode || true)}"
[ -n "$OC_BIN" ] || for c in "$HOME/.opencode/bin/opencode" "$HOME/.local/bin/opencode" /usr/local/bin/opencode; do
  [ -x "$c" ] && OC_BIN="$c" && break
done
export OC_BIN
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/json.sh"   # 공용 JSON 라이브러리(awk) — team.sh 의 info 출력(tokens 줄)을 읽는다
usage() { sed -n '3,19p' "$0" | sed 's/^# \{0,1\}//'; exit 1; }
err() { echo "[graph.sh] $*" >&2; exit 1; }
need() { [ -n "${1:-}" ] || err "$2 에 값이 필요합니다"; }   # ${2:-} 로 받아 unbound 로 죽지 않게(이슈 #24)
[ $# -ge 1 ] || usage
CMD="$1"; shift
[ "$CMD" = run ] || [ "$CMD" = plan ] || usage
CAP=15; MODELS=""; AGENT=general; MAXP=25; TIMEOUT=300; KEEP=0; QUIET=0; WORK=""; SPEC=""; RID=""
pre=(); for a in "$@"; do case "$a" in --*=*) pre+=("${a%%=*}" "${a#*=}");; *) pre+=("$a");; esac; done; set -- "${pre[@]}"   # --k=v → --k v
while [ $# -gt 0 ]; do
  case "$1" in
    --cap) need "${2:-}" "$1"; CAP="$2"; shift 2;; --models) need "${2:-}" "$1"; MODELS="$2"; shift 2;; --agent) need "${2:-}" "$1"; AGENT="$2"; shift 2;;
    --max-parallel) need "${2:-}" "$1"; MAXP="$2"; shift 2;; --timeout) need "${2:-}" "$1"; TIMEOUT="$2"; shift 2;;
    --keep) KEEP=1; shift;; --quiet) QUIET=1; shift;; --work) need "${2:-}" "$1"; WORK="$2"; shift 2;;
    --run-id) need "${2:-}" "$1"; RID="$2"; shift 2;; --) shift; break;;
    -*) err "unknown flag $1";; *) SPEC="$1"; shift;;
  esac
done
[ $# -eq 0 ] || err "위치 인자는 spec 파일 하나만: $*"
[ -n "$SPEC" ] && [ -f "$SPEC" ] || err "usage: graph.sh $CMD <spec.txt>"
for v in "$CAP" "$MAXP" "$TIMEOUT"; do [[ "$v" =~ ^[1-9][0-9]*$ ]] || err "--cap/--max-parallel/--timeout 은 1 이상의 정수: $v"; done
blank() { [[ "$1" =~ ^[[:space:]]*$ ]]; }
fail() { FAILED+=("$1"); echo "[graph.sh] 실패: $1" >&2; }

# ── 스펙 파싱(awk): BOM 제거, 끝 개행 없는 마지막 줄, \\" 이스케이프, 입력은 공백 분리(글롭 없음) ───────────
# 한 줄 = 노드 하나 → 필드를 U+001F(공백 아님 — TAB 은 bash IFS 공백이라 빈 필드가 붕괴된다)로 나눈 한 줄. 지시는 그대로 실린다(줄바꿈 불가).
# 에러면 데이터 줄 없이 "ERROR<TAB>행<TAB>사유" 한 줄만 내고 exit 1(호출부가 첫 줄로 사유를 읽는다). %r 은 python repr 모양.
declare -a N_ID=() N_OP=() N_IN=() N_PROMPT=() N_OPT=() N_LINE=()
declare -A N_IDX=()
SPEC_AWK=$(cat <<'AWK'
function isws(c) { return c == " " || c == "\t" || c == "\r" || c == "\n" || c == "\f" || c == "\v" }
function isid1(c) { return (c >= "A" && c <= "Z") || (c >= "a" && c <= "z") || c == "_" }
function isidc(c) { return isid1(c) || (c >= "0" && c <= "9") }
function isid(s,   i) { if (s == "" || !isid1(substr(s, 1, 1))) return 0; for (i = 2; i <= length(s); i++) if (!isidc(substr(s, i, 1))) return 0; return 1 }
function cut8(s, n,   i, c, k) { for (i = 1; i <= length(s); i++) { c = substr(s, i, 1); if (c < "\200" || c > "\277") if (++k > n) return substr(s, 1, i - 1) } return s }   # s[:n] 문자 수
function pyrepr(s,   q, r, i, c) {   # python repr 모양: 작은따옴표(' 가 있고 " 는 없으면 큰따옴표), 제어문자는 \t \n \r \xHH
    q = (index(s, "'") && !index(s, "\"")) ? "\"" : "'"
    r = ""
    for (i = 1; i <= length(s); i++) {
        c = substr(s, i, 1)
        if (c == "\\" || c == q) r = r "\\" c
        else if (c == "\t") r = r "\\t"
        else if (c == "\n") r = r "\\n"
        else if (c == "\r") r = r "\\r"
        else if (c < " " || c == DEL) r = r sprintf("\\x%02x", (c == DEL) ? 127 : index(CTRLS, c))
        else r = r c
    }
    return q r q
}
function trim(s) { sub("^" WSCLASS "+", "", s); sub(WSCLASS "+$", "", s); return s }
function joinws(s,   T, k, i, r) { k = split(s, T, " "); r = ""; for (i = 1; i <= k; i++) r = r (i > 1 ? " " : "") T[i]; return r }   # " ".join(s.split())
function die(msg) { ERRLINE = "ERROR\t" NR "\t" msg; exit 1 }   # 에러면 데이터 줄을 출력하지 않는다(END 에서 ERROR 줄만 낸다)
BEGIN { US = sprintf("%c", 31); BOM = sprintf("%c%c%c", 239, 187, 191); DEL = sprintf("%c", 127); for (i = 1; i <= 31; i++) CTRLS = CTRLS sprintf("%c", i); WSCLASS = "[" sprintf("%c%c%c%c%c%c", 32, 9, 13, 10, 12, 11) "]"; RX_SKIP = "^" WSCLASS "*$"; RX_COMMENT = "^" WSCLASS "*#" }   # 공백류는 리터럴 이스케이프 대신 바이트로(괄호 식 안 이스케이프는 구현마다 다르다)
{
    line = $0; sub(/\r+$/, "", line)
    if (NR == 1) while (substr(line, 1, 3) == BOM) line = substr(line, 4)   # UTF-8 BOM
    if (line ~ RX_SKIP || line ~ RX_COMMENT) next   # 빈 줄·주석
    n = length(line); i = 1
    while (i <= n && isws(substr(line, i, 1))) i++
    ok = 0
    if (i <= n && isid1(substr(line, i, 1))) {   # ^\s*([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(\S+)\s*(.*)$
        j = i; i++
        while (i <= n && isidc(substr(line, i, 1))) i++
        nid = substr(line, j, i - j)
        while (i <= n && isws(substr(line, i, 1))) i++
        if (substr(line, i, 1) == "=") {
            i++
            while (i <= n && isws(substr(line, i, 1))) i++
            k = i
            while (i <= n && !isws(substr(line, i, 1))) i++
            if (i > k) { op = substr(line, k, i - k); while (i <= n && isws(substr(line, i, 1))) i++; rest = substr(line, i); ok = 1 }
        }
    }
    if (!ok) {
        idpart = line; k = index(idpart, "="); if (k) idpart = substr(idpart, 1, k - 1); idpart = trim(idpart)
        if (!isid(idpart)) die("id 는 영문·숫자·_ 만 쓴다('<id> = <op> …'): " pyrepr(cut8(idpart, 20)))
        die("'<id> = <op> …' 형식이어야 한다: " pyrepr(cut8(line, 40)))
    }
    if (nid in idx) die("노드 id 중복: " nid)
    idx[nid] = 1
    if (index(rest, "\"")) {
        n = length(rest); i = 1
        while (i <= n && !(substr(rest, i, 1) == "\"" && (i == 1 || substr(rest, i - 1, 1) != "\\"))) i++   # 백슬래시 앞이 아닌 첫 큰따옴표
        pre = substr(rest, 1, i - 1); j = i + 1; buf = ""; closed = 0
        while (j <= n) {
            c = substr(rest, j, 1)
            if (c == "\\" && j < n && (substr(rest, j + 1, 1) == "\"" || substr(rest, j + 1, 1) == "\\")) { buf = buf substr(rest, j + 1, 1); j += 2; continue }   # \" → " · \\ → \
            if (c == "\"") { closed = 1; break }
            buf = buf c; j++
        }
        if (!closed) die(nid ": 지시의 큰따옴표가 닫히지 않았다(안의 따옴표는 \\\" 로 이스케이프)")
        prompt = buf; post = substr(rest, j + 1)
    } else { pre = rest; prompt = ""; post = "" }
    ROW[++nrows] = nid US op US joinws(pre) US prompt US joinws(post) US NR
}
END { if (ERRLINE != "") print ERRLINE; else for (r = 1; r <= nrows; r++) print ROW[r] }
AWK
)
parse_spec() {
  local parsed id op ins prompt opts ln
  if ! parsed="$(LC_ALL=C awk -f <(printf '%s\n' "$SPEC_AWK") "$SPEC")"; then
    local l m; l="$(printf '%s\n' "$parsed" | head -1)"; m="${l#ERROR	}"; err "spec ${m%%	*}행: ${m#*	}"   # 파서의 ERROR 줄은 TAB 구분
  fi
  while IFS=$'\x1f' read -r id op ins prompt opts ln; do
    [ -n "$id" ] || continue
    N_IDX[$id]=${#N_ID[@]}
    N_ID+=("$id"); N_OP+=("$op"); N_IN+=("$ins"); N_PROMPT+=("$prompt"); N_OPT+=("$opts"); N_LINE+=("$ln")
  done <<<"$parsed"
  [ ${#N_ID[@]} -ge 1 ] || err "spec 에 노드가 없습니다: $SPEC"
}
node_opt() {  # node_opt "<옵션 문자열>" <키> <기본값> → 마지막에 지정된 값
  local post="$1" key="$2" found="$3" k; local -a ws
  read -r -a ws <<<"$post"
  for k in "${!ws[@]}"; do
    if [ "${ws[$k]}" = "$key" ] && [ "$k" -lt $(( ${#ws[@]} - 1 )) ]; then found="${ws[$((k + 1))]}"; fi
  done
  printf '%s' "$found"
}
has_opt() { case " $1 " in *" $2 "*) return 0;; *) return 1;; esac; }
validate_spec() {
  local i id op w ln; local -a ins
  for i in "${!N_ID[@]}"; do
    id="${N_ID[$i]}"; op="${N_OP[$i]}"; ln="${N_LINE[$i]}"; read -r -a ins <<<"${N_IN[$i]}"
    # 노드 옵션 검증(이슈 #12, #24): 알려진 옵션만, 값 필수, 숫자 옵션은 1 이상의 정수
    local -a ws; read -r -a ws <<<"${N_OPT[$i]}"
    local k=0 key val
    while [ "$k" -lt ${#ws[@]} ]; do
      key="${ws[$k]}"
      case "$key" in --cap|--models|--agent|--group|--repeat) ;;
        --allow-partial) [ "$op" = reduce ] || err "spec $ln행 $id: --allow-partial 은 reduce 전용"; k=$((k + 1)); continue;;
        *) err "spec $ln행 $id: 알 수 없는 노드 옵션 $key (가능: --cap --models --agent --group --repeat${op:+ })";; esac
      [ $((k + 1)) -lt ${#ws[@]} ] || err "spec $ln행 $id: $key 에 값이 필요합니다"
      val="${ws[$((k + 1))]}"
      case "$key" in --cap|--group|--repeat) [[ "$val" =~ ^[1-9][0-9]*$ ]] || err "spec $ln행 $id: $key 는 1 이상의 정수: $val";; esac
      k=$((k + 2))
    done
    case "$op" in
      split) [ ${#ins[@]} -eq 2 ] && [[ "${ins[1]:-}" =~ ^[1-9][0-9]*$ ]] || err "spec $ln행 $id: split <파일> <N>";;
      lines|file) [ ${#ins[@]} -eq 1 ] && [ -z "${N_PROMPT[$i]}" ] || err "spec $ln행 $id: $op <파일> (지시 없음)";;
      map) [ ${#ins[@]} -eq 1 ] && [ -n "${N_PROMPT[$i]}" ] || err "spec $ln행 $id: map <노드> \"지시\"";;
      reduce) [ ${#ins[@]} -ge 1 ] && [ -n "${N_PROMPT[$i]}" ] || err "spec $ln행 $id: reduce <노드…> \"지시\"";;
      *) err "spec $ln행 $id: 알 수 없는 op $op (split/lines/file/map/reduce)";;
    esac
    for w in "${ins[@]}"; do
      case "$op" in map|reduce)
        if [ -z "${N_IDX[$w]:-}" ]; then err "spec $ln행 $id: 입력 노드 '$w' 가 정의되지 않았다"
        elif [ "${N_IDX[$w]}" -ge "$i" ]; then err "spec $ln행 $id: 입력 노드 '$w' 는 뒤에서 정의된다 — 전방 참조·순환은 안 된다(위에 먼저)"; fi;; esac
    done
  done
}
sinks() {  # 어느 노드의 입력도 아닌 노드 id 목록
  local i w out=""; local -a ins used=()
  for i in "${!N_ID[@]}"; do
    case "${N_OP[$i]}" in map|reduce) read -r -a ins <<<"${N_IN[$i]}"; for w in "${ins[@]}"; do used+=("$w"); done;; esac
  done
  for i in "${!N_ID[@]}"; do
    w="${N_ID[$i]}"
    if ! printf '%s\n' "${used[@]:-}" | grep -qxF -- "$w"; then out+="$w "; fi
  done
  printf '%s' "$out"
}

# ── 워커 실행(루트 세션 · 생성→투입→idle 대기→결과 확인→읽기→삭제) ─────────────────
idles() {  # 세션의 idle 이벤트 수
  local n; n="$(timeout "${TEAM_TIMEOUT:-30}" "$OC_BIN" api session.message.list --param "sessionID=$1" --param "type=idle" --param "limit=50" 2>/dev/null | grep -o '"type": *"idle"' | wc -l)"
  printf '%s' "${n:-0}"
}
model_pick() {  # model_pick "<노드 models csv>" <k>
  local -a ms; if [ -n "$1" ]; then read -r -a ms <<<"${1//,/ }"; else read -r -a ms <<<"$MODELS"; fi
  [ ${#ms[@]} -gt 0 ] || err "쓸 모델이 없다 — model.config 의 SWARM_MODELS 또는 --models"
  printf '%s' "${ms[$(( ($2 - 1) % ${#ms[@]} ))]}"
}
launch() {  # launch <노드> <k> <프롬프트> <모델> <agent>  → 상태를 $WORK/w/<노드>.<k>.{sid,n0} 에
  local id="$1" k="$2" P="$3" m="$4" agent="$5" e
  local sid="ses_g${RUN}_${id}_${k}"
  if ! e="$("$T" new "[g:$RUN] $id #$k" --model "$m" --agent "$agent" --id "$sid" 2>&1 >/dev/null)"; then fail "$id #$k 생성: $(head -n1 <<<"$e" | cut -c1-120)"; return 1; fi
  MADE+=("$sid")
  local n0; n0="$(idles "$sid")"
  if ! e="$("$T" send "$sid" "$P" --id "msg_g${RUN}_${id}_${k}" 2>&1 >/dev/null)"; then fail "$id #$k 투입: $(head -n1 <<<"$e" | cut -c1-120)"; return 1; fi
  printf '%s' "$sid" > "$WORK/w/$id.$k.sid"; printf '%s' "$n0" > "$WORK/w/$id.$k.n0"
}
collect() {  # collect <노드> <k> → 마지막 응답을 $WORK/out/<노드>/<k>.txt 에. 실행 실패(outcome failed)는 응답으로 쓰지 않는다
  local id="$1" k="$2" sid n0 rc tries=0 out last tok
  sid="$(cat "$WORK/w/$id.$k.sid")"; n0="$(cat "$WORK/w/$id.$k.n0")"
  while :; do   # wait 는 '아직 시작 전'에도 바로 반환한다 → 새 idle 이벤트가 생겼는지로 완료를 본다
    rc=0; "$T" wait "$sid" --timeout "$TIMEOUT" >/dev/null 2>&1 || rc=$?
    if [ "$(idles "$sid")" -gt "$n0" ]; then break; fi
    if [ "$rc" -ne 0 ]; then fail "$id #$k: ${TIMEOUT}s 안에 끝나지 않음"; return 1; fi
    tries=$((tries + 1)); if [ "$tries" -ge 40 ]; then fail "$id #$k: 20s 가 지나도 실행이 시작되지 않음"; return 1; fi
    sleep 0.5
  done
  last="$("$T" info "$sid" 2>/dev/null | sed -n 's/^last run: //p')"
  case "$last" in failed*|interrupted*) fail "$id #$k: 워커 실행 실패 — ${last:0:120}"; return 1;; esac   # 오류 문구를 결과로 저장하지 않는다(이슈 #34)
  out="$("$T" read "$sid" 2>/dev/null || true)"; out="${out#"--- assistant"$'\n'}"
  if [ -z "$out" ]; then fail "$id #$k: 응답 텍스트 없음"; return 1; fi
  printf '%s\n' "$out" > "$WORK/out/$id/$k.txt"
  CALLS=$((CALLS + 1))
  tok="$("$T" info "$sid" 2>/dev/null | sed -n 's/^tokens : //p')"
  # tokens 객체의 숫자 값 전부의 합(최상위 + cache.*) — python: sum(int 값들) + sum(cache.values()). null·없음·파싱 실패는 0
  [ -n "$tok" ] && TOKENS=$((TOKENS + "$(printf '%s' "$tok" | jtable 2>/dev/null | awk -F'\t' '$2 == "number" { s += $3 } END { printf "%d", s + 0 }' || echo 0)"))
  if [ "$KEEP" = 0 ]; then "$T" kill "$sid" >/dev/null 2>&1 || true; fi
}
run_batch() {  # run_batch <노드> <cap> <models> <agent> — 파라미터 BK[] BP[] 를 MAXP 개씩 웨이브로 실행하고 out/<노드>/<k>.txt 에 모은다
  local id="$1" cap="$2" models="$3" agent="$4" i j
  mkdir -p "$WORK/out/$id" "$WORK/w"
  for ((i = 0; i < ${#BK[@]}; i += MAXP)); do
    for ((j = i; j < ${#BK[@]} && j < i + MAXP; j++)); do
      launch "$id" "${BK[$j]}" "${BP[$j]}" "$(model_pick "$models" "${BK[$j]}")" "$agent" || true
    done
    for ((j = i; j < ${#BK[@]} && j < i + MAXP; j++)); do
      [ -f "$WORK/w/$id.${BK[$j]}.sid" ] || continue
      collect "$id" "${BK[$j]}" || true
    done
  done
}
map_prompt() {  # <지시> <n> <N> <항목> <cap>
  local p="$1"; p="${p//\{\{n\}\}/$2}"; p="${p//\{\{N\}\}/$3}"
  printf '%s\n' "병렬 파이프라인의 한 단계를 맡은 워커입니다. 당신의 결과는 전체의 일부다." "과업: $p" "--- 항목 ---" "$4" "--- 끝 ---" \
    "출력은 ${5}줄 이내로. 이 항목만 근거로 삼을 것(도구 호출이 필요 없다). 시크릿은 마스킹."
}
reduce_prompt() {  # <지시> <cap> [원래 입력 수] — 파라미터 RL[](라벨) RV[](값). 빠진 입력은 센티널 없이 한 줄로만 알린다
  local i; printf '%s\n' "여러 워커의 결과를 통합하는 집계자입니다. 과업: $1"
  for ((i = 0; i < ${#RV[@]}; i++)); do printf '%s\n%s\n' "--- 결과 $((i + 1))/${#RV[@]} (${RL[$i]}) ---" "${RV[$i]}"; done
  printf '%s\n' "--- 끝 ---" "출력은 ${2}줄 이내로. 아래 결과만 근거로 삼을 것(도구 호출이 필요 없다). 출처가 중요하면 (결과 번호)를 붙일 것."
  if [ -n "${3:-}" ] && [ "$3" -gt ${#RV[@]} ]; then printf '%s\n' "원래 입력 ${3}개 중 $(( ${3} - ${#RV[@]} ))개는 워커 실패로 빠져 있다 — 그 부분은 다루지 말고 내용을 지어내지 마라."; fi
}

# ── 실행 ──────────────────────────────────────────────────────────────────
RUN="${RID:-g$(date +%m%d_%H%M%S)_$$}"
[[ "$RUN" =~ ^[A-Za-z0-9_]+$ ]] || err "--run-id 는 영문·숫자·_ 만: $RID"
WORK="${WORK:-${TMPDIR:-/tmp}/opencode-graph/$RUN}"
mkdir -p "$WORK/out" "$WORK/w" "$WORK/final" || err "작업 디렉터리를 만들 수 없음: $WORK"
[ -x "$SW" ] || err "swarm.sh 가 없다: $SW"
resolve_path() {  # 상대경로는 현재 디렉터리, 없으면 스펙 파일 옆
  if [ -f "$1" ]; then printf '%s' "$1"; elif [ -f "$(dirname "$SPEC")/$1" ]; then printf '%s' "$(dirname "$SPEC")/$1"; else err "파일 없음: $1"; fi
}
parse_spec; validate_spec
declare -A COUNT=()
MADE=(); FAILED=(); CALLS=0; TOKENS=0
cleanup() { if [ "$KEEP" = 0 ] && [ ${#MADE[@]} -gt 0 ]; then local s; for s in "${MADE[@]}"; do "$T" kill "$s" >/dev/null 2>&1 || true; done; fi; }
trap cleanup EXIT
if [ "$CMD" = run ]; then
  [ -n "$MODELS" ] || MODELS="$("$T" model swarm 2>/dev/null || true)"
  MODELS="${MODELS//$'\n'/ }"
  [ -n "$MODELS" ] || err "model.config 의 SWARM_MODELS 이 비어 있다 — team.sh model all 로 확인 또는 --models a,b"
fi
item_has() { [ -f "$WORK/out/$1/$2.txt" ] || [ -f "$WORK/items/$1/$2" ]; }   # map/reduce 출력은 out/, 소스(split/lines/file)는 items/
item_get() { if [ -f "$WORK/out/$1/$2.txt" ]; then cat "$WORK/out/$1/$2.txt"; else cat "$WORK/items/$1/$2"; fi; }

for i in "${!N_ID[@]}"; do
  id="${N_ID[$i]}"; op="${N_OP[$i]}"; prompt="${N_PROMPT[$i]}"; opts="${N_OPT[$i]}"
  read -r -a ins <<<"${N_IN[$i]}"
  cap="$(node_opt "$opts" --cap "$CAP")"; nm="$(node_opt "$opts" --models "$MODELS")"; agent="$(node_opt "$opts" --agent "$AGENT")"
  mkdir -p "$WORK/items/$id"
  case "$op" in
    split)
      "$SW" split "$(resolve_path "${ins[0]}")" "${ins[1]}" "$WORK/src/$id" >/dev/null
      n=0; while IFS= read -r f; do n=$((n + 1)); cp "$f" "$WORK/items/$id/$n"; done < <(find "$WORK/src/$id" -name 'chunk_*.txt' | sort -V)
      COUNT[$id]=$n ;;
    lines)
      n=0; while IFS= read -r l || [ -n "$l" ]; do if ! blank "$l" && [[ "$l" != \#* ]]; then n=$((n + 1)); printf '%s\n' "$l" > "$WORK/items/$id/$n"; fi; done < "$(resolve_path "${ins[0]}")"
      COUNT[$id]=$n ;;
    file)
      cp "$(resolve_path "${ins[0]}")" "$WORK/items/$id/1"; COUNT[$id]=1 ;;
    map)
      src="${ins[0]}"; rep="$(node_opt "$opts" --repeat 0)"
      if [ "$rep" -gt 0 ]; then [ "${COUNT[$src]}" -eq 1 ] || err "$id: --repeat 는 항목 1개인 입력에만 쓸 수 있다(입력 $src: ${COUNT[$src]}개)"; total="$rep"
      else total="${COUNT[$src]}"; fi
      COUNT[$id]=$total
      if [ "$CMD" = run ]; then
        BK=(); BP=()
        for ((k = 1; k <= total; k++)); do
          ik="$( [ "$rep" -gt 0 ] && echo 1 || echo "$k" )"
          if ! item_has "$src" "$ik"; then fail "$id #$k: 입력 $src #$ik 없음(상위 워커 실패) — 건너뜀"; continue; fi   # 빈 항목을 주면 지어낸다
          item="$(item_get "$src" "$ik")"
          if [ "$(printf '%s' "$item" | wc -c)" -gt 60000 ]; then err "$id #$k: 항목이 너무 큼(>60KB) — split 을 더 잘게"; fi
          BK+=("$k"); BP+=("$(map_prompt "$prompt" "$k" "$total" "$item" "$cap")")
        done
        run_batch "$id" "$cap" "$nm" "$agent"
      fi ;;
    reduce)
      group="$(node_opt "$opts" --group 0)"; M=0
      for s in "${ins[@]}"; do M=$((M + ${COUNT[$s]})); done
      [ "$M" -ge 1 ] || err "$id: 집계할 항목이 없다"
      [ "$group" -gt 0 ] || group="$M"
      total=$(( (M + group - 1) / group )); COUNT[$id]=$total
      if [ "$CMD" = run ]; then
        # plan 모드는 입력 수만으로 계산. run 모드는 실제 있는 입력으로 그룹 수를 다시 잡는다(부분 허용 시)
        AL=(); AV=(); missing=0
        for s in "${ins[@]}"; do for ((k = 1; k <= ${COUNT[$s]}; k++)); do
          if item_has "$s" "$k"; then AL+=("$s #$k"); AV+=("$(item_get "$s" "$k")"); else missing=$((missing + 1)); fi
        done; done
        # 실패 정책(이슈 #14): map 과 같게 — 입력이 하나라도 없으면 띄우지 않는다. 부분 진행은 --allow-partial 만.
        if [ "$missing" -gt 0 ] && ! has_opt "$opts" --allow-partial; then
          fail "$id: 입력 ${missing}/${M}개 없음(상위 워커 실패) — reduce 워커 $total개를 띄우지 않음(부분 진행은 --allow-partial)"; COUNT[$id]=0; continue
        fi
        if [ "$missing" -gt 0 ]; then total=$(( (${#AL[@]} + group - 1) / group )); COUNT[$id]=$total; fi
        BK=(); BP=()
        nal=${#AL[@]}   # 그룹 루프 상한은 살아남은 항목 수 — 원래 M 으로 돌면 누락 후 마지막 그룹이 AL 범위를 넘는다(#52)
        for ((g = 1; g <= total; g++)); do
          RL=(); RV=(); for ((k = (g - 1) * group + 1; k <= g * group && k <= nal; k++)); do RL+=("${AL[$((k - 1))]}"); RV+=("${AV[$((k - 1))]}"); done
          if [ "$(printf '%s\n' "${RV[@]}" | wc -c)" -gt 60000 ]; then err "$id #$g: 집계 입력이 너무 큼(>60KB) — --group 으로 나누거나 앞 단계 --cap 을 줄여라"; fi
          BK+=("$g"); BP+=("$(reduce_prompt "$prompt" "$cap" "$( [ "$missing" -gt 0 ] && echo "$M" || echo "" )")")
        done
        run_batch "$id" "$cap" "$nm" "$agent"
      fi ;;
  esac
done

if [ "$CMD" = plan ]; then
  printf '%-10s %-7s %-22s %5s %7s  %s\n' "노드" "op" "입력" "항목" "워커" "비고"
  sk="$(sinks)"
  for i in "${!N_ID[@]}"; do
    id="${N_ID[$i]}"; ins="${N_IN[$i]}"
    case "${N_OP[$i]}" in split|lines|file) ins="-";; esac
    note=""; case " $sk " in *" $id "*) note="← 최종(메인에 출력)";; esac
    if [ -n "${N_OPT[$i]}" ]; then case "${N_OP[$i]}" in map|reduce) note="$note 옵션: ${N_OPT[$i]}";; esac; fi
    w=0; case "${N_OP[$i]}" in map|reduce) w="${COUNT[$id]}";; esac
    printf '%-10s %-7s %-22s %5s %7s  %s\n' "$id" "${N_OP[$i]}" "$(printf '%s' "$ins" | cut -c1-22)" "${COUNT[$id]}" "$w" "$note"
  done
  echo "plan: 노드 ${#N_ID[@]}개 · 워커 호출 합계 $(for i in "${!N_ID[@]}"; do case "${N_OP[$i]}" in map|reduce) echo "${COUNT[${N_ID[$i]}]}";; esac; done | awk '{s+=$1} END{print s+0}')회 · 스펙 $SPEC"
  exit 0
fi

# 최종 출력: 어느 노드의 입력도 아닌 노드. 실패가 있으면 맨 위(--) 와 각 최종 파일 끝에 흔적을 남긴다(--quiet 도 같다, 이슈 #15)
sk="$(sinks)"
[ -n "$sk" ] || err "최종 노드가 없다(모든 노드가 다른 노드의 입력)"
banner=""
if [ ${#FAILED[@]} -gt 0 ]; then
  banner="⚠ 실패 ${#FAILED[@]}개로 불완전하다 — 아래 출력의 '누락'·'빠져 있다'는 실제 결과가 아니며, 빠진 입력은 목록 끝에 있다."
  { echo "$banner"; echo "## 실패 목록"; printf '  %s\n' "${FAILED[@]}"; } > "$WORK/failures.txt"
fi
if [ "$QUIET" = 0 ]; then echo "== 그래프 $RUN 최종 출력 =="; [ -z "$banner" ] || echo "$banner"; fi
for id in $sk; do
  { for ((k = 1; k <= ${COUNT[$id]}; k++)); do
      if [ "${COUNT[$id]}" -gt 1 ]; then printf '### %s #%d\n' "$id" "$k"; fi
      cat "$WORK/out/$id/$k.txt" 2>/dev/null || echo "(없음: 워커 실패)"
    done; } > "$WORK/final/$id.txt"
  [ -z "$banner" ] || { printf '\n'; cat "$WORK/failures.txt"; } >> "$WORK/final/$id.txt"
  if [ "$QUIET" = 0 ]; then printf '## %s (%s개)\n' "$id" "${COUNT[$id]}"; cat "$WORK/final/$id.txt"; fi
done
[ "$QUIET" = 1 ] && echo "최종 출력: $(for id in $sk; do printf '%s ' "$WORK/final/$id.txt"; done)$([ -z "$banner" ] || printf '(%s — %s)' "⚠ 실패 ${#FAILED[@]}개" "$WORK/failures.txt")"
[ ${#FAILED[@]} -eq 0 ] || { printf '  %s\n' "${FAILED[@]}" >&2; }
echo "---- 그래프 $RUN: 노드 ${#N_ID[@]}개 · 워커 ${CALLS}회 호출 · 토큰 ≈${TOKENS} · 실패 ${#FAILED[@]} · ${SECONDS}s · 작업 디렉터리 $WORK"
[ ${#FAILED[@]} -eq 0 ]
