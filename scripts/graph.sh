#!/usr/bin/env bash

usage() {
  cat <<'EOF'
  워커는 부모 없는 루트 세션(위치는 호출자 cwd) → 누구도 깨우지 않는다. 대기·수집·다음 단계 전달은 이 스크립트가 한다(모델이 오케스트레이션하지 않는다).
usage:
  graph.sh run <spec.txt> [옵션]    실행. 끝나면 최종 노드(어느 노드의 입력도 아닌 것)의 출력을 찍는다. 실패가 있으면 exit 1
  graph.sh plan <spec.txt>          계획만: 노드별 항목 수·워커 수·최종 노드 표시(세션 안 생김)
    --cap N(기본 15, 워커 출력 줄 수 상한)  --models a,b  --agent general|explore  --max-parallel K(기본 25)
    --timeout S(기본 300, 워커 1개를 기다리는 한도 — 전체 시간은 노드·웨이브 수만큼 곱해진다)
    --keep(워커 세션을 안 지움. 기본은 완료 즉시 삭제 — 끝낸 워커에 사후 info/read/say 하려면 필요)  --quiet(최종 출력 대신 파일 경로만)  --work <dir>  --run-id NAME(기본: 시각_pid)
    --no-dash                     대시보드를 띄우지 않는다(stdout 첫 줄 없음). 기본은 띄운다
    --dash[=PORT]                 기본값과 같다(호환용). 포트 지정: --dash=4800 (기본 4787, 점유 시 +1)
    --dash-linger S               런 종료 후 대시보드 서버가 살아 있을 초(기본 600)
spec: 한 줄에 <id> = <op> <입력…> "<지시>" [옵션]. 위에서부터 실행되므로 입력 노드가 먼저 와야 한다(전방 참조·순환 거절).
  split <파일> <N>        파일을 N 등분(빈 줄 경계) → 항목 N개      lines <파일>   비어 있지 않은 줄 = 항목(# 시작 줄 제외)
  file  <파일>            파일 전체 = 항목 1개
  map   <노드> "<지시>"    항목마다 워커 1개(팬아웃). 항목은 본문에 인라인. {{n}} {{N}} 치환. --repeat K: 항목 1개를 K 번(역할 분할)
  reduce <노드…> "<지시>"  입력 노드의 모든 항목을 워커 1개에게(팬인) → 항목 1개. --group K: K개씩 묶어 부분 팬인 → ceil(M/K)개(계층 집계)
  노드 옵션: --cap N  --models a,b  --agent A  --group K  --repeat K  (+ reduce 전용 --allow-partial).  입력을 여럿 받는 reduce 로 분기→합류(다이아몬드).
  지시 안의 큰따옴표는 \\" 로 이스케이프. 지시는 프로세스별로 그대로 전달된다(옵션으로 새지 않는다).
실패 정책: 입력이 하나라도 없으면 map·reduce 모두 워커를 띄우지 않는다(빈 입력을 주면 모델이 지어낸다). reduce 만 --allow-partial 로
  남은 입력으로 진행 가능(빠진 건 프롬프트에 센티널 없이 "M개 중 K개 누락" 한 줄로만 알린다). 실패가 있으면 최종 출력 맨 위와
  최종 파일 끝에 '## 실패 목록' 을 남기고 exit 1 (--quiet 도 같다).
메인에서는 셸 도구의 background 로 돌린다 → 메인은 명령 한 번, 결과 한 번. 중간 워커의 보고는 메인에 오지 않는다.
EOF
  exit 1
}
set -euo pipefail
set -f
T="$(cd "$(dirname "$0")" && pwd)/team.sh"
SW="$(cd "$(dirname "$0")" && pwd)/swarm.sh"
OC_BIN="${OC_BIN:-$(command -v opencode || true)}"
[ -n "$OC_BIN" ] || for c in "$HOME/.opencode/bin/opencode" "$HOME/.local/bin/opencode" /usr/local/bin/opencode; do
  [ -x "$c" ] && OC_BIN="$c" && break
done
export OC_BIN
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/json.sh"
err() { echo "[graph.sh] $*" >&2; exit 1; }
need() { [ -n "${1:-}" ] || err "$2 에 값이 필요합니다"; }
[ $# -ge 1 ] || usage
CMD="$1"; shift
[ "$CMD" = run ] || [ "$CMD" = plan ] || usage
CAP=15; MODELS=""; AGENT=general; MAXP=25; TIMEOUT=300; KEEP=0; QUIET=0; WORK=""; SPEC=""; RID=""
DASH=1; DPORT=4787; DLINGER=600
pre=(); for a in "$@"; do case "$a" in --*=*) pre+=("${a%%=*}" "${a#*=}");; *) pre+=("$a");; esac; done; set -- "${pre[@]}"
while [ $# -gt 0 ]; do
  case "$1" in
    --cap) need "${2:-}" "$1"; CAP="$2"; shift 2;; --models) need "${2:-}" "$1"; MODELS="$2"; shift 2;; --agent) need "${2:-}" "$1"; AGENT="$2"; shift 2;;
    --max-parallel) need "${2:-}" "$1"; MAXP="$2"; shift 2;; --timeout) need "${2:-}" "$1"; TIMEOUT="$2"; shift 2;;
    --keep) KEEP=1; shift;; --quiet) QUIET=1; shift;; --work) need "${2:-}" "$1"; WORK="$2"; shift 2;;
    --run-id) need "${2:-}" "$1"; RID="$2"; shift 2;; --) shift; break;;
    --dash) DASH=1; if [ -n "${2:-}" ] && [[ "$2" =~ ^[0-9]+$ ]]; then DPORT="$2"; shift; fi; shift;;
    --no-dash) DASH=0; shift;;
    --dash-linger) need "${2:-}" "$1"; DLINGER="$2"; shift 2;;
    -*) err "unknown flag $1";; *) SPEC="$1"; shift;;
  esac
done
[ $# -eq 0 ] || err "위치 인자는 spec 파일 하나만: $*"
[ -n "$SPEC" ] && [ -f "$SPEC" ] || err "usage: graph.sh $CMD <spec.txt>"
for v in "$CAP" "$MAXP" "$TIMEOUT"; do [[ "$v" =~ ^[1-9][0-9]*$ ]] || err "--cap/--max-parallel/--timeout 은 1 이상의 정수: $v"; done
[[ "$DPORT" =~ ^[0-9]+$ ]] && [ "$DPORT" -ge 1 ] && [ "$DPORT" -le 65535 ] || err "--dash 포트는 1–65535: $DPORT"
[[ "$DLINGER" =~ ^[0-9]+$ ]] || err "--dash-linger 는 정수 초: $DLINGER"
blank() { [[ "$1" =~ ^[[:space:]]*$ ]]; }
fail() { FAILED+=("$1"); echo "[graph.sh] 실패: $1" >&2; }

declare -a N_ID=() N_OP=() N_IN=() N_PROMPT=() N_OPT=() N_LINE=()
declare -A N_IDX=()
SPEC_AWK=$(cat <<'AWK'
function isws(c) { return c == " " || c == "\t" || c == "\r" || c == "\n" || c == "\f" || c == "\v" }
function isid1(c) { return (c >= "A" && c <= "Z") || (c >= "a" && c <= "z") || c == "_" }
function isidc(c) { return isid1(c) || (c >= "0" && c <= "9") }
function isid(s,   i) { if (s == "" || !isid1(substr(s, 1, 1))) return 0; for (i = 2; i <= length(s); i++) if (!isidc(substr(s, i, 1))) return 0; return 1 }
function cut8(s, n,   i, c, k) { for (i = 1; i <= length(s); i++) { c = substr(s, i, 1); if (c < "\200" || c > "\277") if (++k > n) return substr(s, 1, i - 1) } return s }
function pyrepr(s,   q, r, i, c) {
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
function joinws(s,   T, k, i, r) { k = split(s, T, " "); r = ""; for (i = 1; i <= k; i++) r = r (i > 1 ? " " : "") T[i]; return r }
function die(msg) { ERRLINE = "ERROR\t" NR "\t" msg; exit 1 }
BEGIN { US = sprintf("%c", 31); BOM = sprintf("%c%c%c", 239, 187, 191); DEL = sprintf("%c", 127); for (i = 1; i <= 31; i++) CTRLS = CTRLS sprintf("%c", i); WSCLASS = "[" sprintf("%c%c%c%c%c%c", 32, 9, 13, 10, 12, 11) "]"; RX_SKIP = "^" WSCLASS "*$"; RX_COMMENT = "^" WSCLASS "*#" }
{
    line = $0; sub(/\r+$/, "", line)
    if (NR == 1) while (substr(line, 1, 3) == BOM) line = substr(line, 4)
    if (line ~ RX_SKIP || line ~ RX_COMMENT) next
    n = length(line); i = 1
    while (i <= n && isws(substr(line, i, 1))) i++
    ok = 0
    if (i <= n && isid1(substr(line, i, 1))) {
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
        if (k && idpart ~ WSCLASS) die("'=' 앞에는 id 하나만(공백 없이) — 한 줄에 노드 하나, '<id> = <op> …': " pyrepr(cut8(idpart, 20)))
        if (!isid(idpart)) die("id 는 영문·숫자·_ 만 쓴다('<id> = <op> …'): " pyrepr(cut8(idpart, 20)))
        die("'<id> = <op> …' 형식이어야 한다: " pyrepr(cut8(line, 40)))
    }
    if (nid in idx) die("노드 id 중복: " nid)
    idx[nid] = 1
    if (index(rest, "\"")) {
        n = length(rest); i = 1
        while (i <= n && !(substr(rest, i, 1) == "\"" && (i == 1 || substr(rest, i - 1, 1) != "\\"))) i++
        pre = substr(rest, 1, i - 1); j = i + 1; buf = ""; closed = 0
        while (j <= n) {
            c = substr(rest, j, 1)
            if (c == "\\" && j < n && (substr(rest, j + 1, 1) == "\"" || substr(rest, j + 1, 1) == "\\")) { buf = buf substr(rest, j + 1, 1); j += 2; continue }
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
    local l m; l="$(printf '%s\n' "$parsed" | head -1)"; m="${l#ERROR	}"; err "spec ${m%%	*}행: ${m#*	}"
  fi
  while IFS=$'\x1f' read -r id op ins prompt opts ln; do
    [ -n "$id" ] || continue
    N_IDX[$id]=${#N_ID[@]}
    N_ID+=("$id"); N_OP+=("$op"); N_IN+=("$ins"); N_PROMPT+=("$prompt"); N_OPT+=("$opts"); N_LINE+=("$ln")
  done <<<"$parsed"
  [ ${#N_ID[@]} -ge 1 ] || err "spec 에 노드가 없습니다: $SPEC"
}
node_opt() {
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
sinks() {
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

idles() {
  local n; n="$(timeout "${TEAM_TIMEOUT:-30}" "$OC_BIN" api session.message.list --param "sessionID=$1" --param "type=idle" --param "limit=50" 2>/dev/null | grep -o '"type": *"idle"' | wc -l)"
  printf '%s' "${n:-0}"
}
model_pick() {
  local -a ms; if [ -n "$1" ]; then read -r -a ms <<<"${1//,/ }"; else read -r -a ms <<<"$MODELS"; fi
  [ ${#ms[@]} -gt 0 ] || err "쓸 모델이 없다 — model.config 의 SWARM_MODELS 또는 --models"
  printf '%s' "${ms[$(( ($2 - 1) % ${#ms[@]} ))]}"
}
launch() {
  local id="$1" k="$2" P="$3" m="$4" agent="$5" e
  local sid="ses_g${RUN}_${id}_${k}"
  if ! e="$("$T" new "[g:$RUN] $id #$k" --model "$m" --agent "$agent" --id "$sid" --cwd "$PWD" 2>&1 >/dev/null)"; then fail "$id #$k 생성: $(head -n1 <<<"$e" | cut -c1-120)"; return 1; fi
  MADE+=("$sid")
  local n0; n0="$(idles "$sid")"
  if ! e="$("$T" send "$sid" "$P" --id "msg_g${RUN}_${id}_${k}" 2>&1 >/dev/null)"; then fail "$id #$k 투입: $(head -n1 <<<"$e" | cut -c1-120)"; return 1; fi
  printf '%s' "$sid" > "$WORK/w/$id.$k.sid"; printf '%s' "$n0" > "$WORK/w/$id.$k.n0"
  printf 'running' > "$WORK/w/$id.$k.st"
  printf '%s' "$m" > "$WORK/w/$id.$k.model"
  date +%s > "$WORK/w/$id.$k.t0"
}
collect() {
  local id="$1" k="$2" sid n0 rc tries=0 out last tok t0 ms
  sid="$(cat "$WORK/w/$id.$k.sid")"; n0="$(cat "$WORK/w/$id.$k.n0")"; t0="$(cat "$WORK/w/$id.$k.t0" 2>/dev/null || echo 0)"
  while :; do
    rc=0; "$T" wait "$sid" --timeout "$TIMEOUT" >/dev/null 2>&1 || rc=$?
    if [ "$(idles "$sid")" -gt "$n0" ]; then break; fi
    if [ "$rc" -ne 0 ]; then fail "$id #$k: ${TIMEOUT}s 안에 끝나지 않음"; printf 'failed' > "$WORK/w/$id.$k.st"; ms=$(( $(date +%s) - t0 )); [ "$ms" -ge 0 ] || ms=0; printf '%s' "$((ms * 1000))" > "$WORK/w/$id.$k.ms"; return 1; fi
    tries=$((tries + 1)); if [ "$tries" -ge 40 ]; then fail "$id #$k: 20s 가 지나도 실행이 시작되지 않음"; printf 'failed' > "$WORK/w/$id.$k.st"; ms=$(( $(date +%s) - t0 )); [ "$ms" -ge 0 ] || ms=0; printf '%s' "$((ms * 1000))" > "$WORK/w/$id.$k.ms"; return 1; fi
    sleep 0.5
  done
  last="$("$T" info "$sid" 2>/dev/null | sed -n 's/^last run: //p')"
  case "$last" in failed*|interrupted*) fail "$id #$k: 워커 실행 실패 — ${last:0:120}"; printf 'failed' > "$WORK/w/$id.$k.st"; ms=$(( $(date +%s) - t0 )); [ "$ms" -ge 0 ] || ms=0; printf '%s' "$((ms * 1000))" > "$WORK/w/$id.$k.ms"; return 1;; esac
  out="$("$T" read "$sid" 2>/dev/null || true)"; out="${out#"--- assistant"$'\n'}"
  if [ -z "$out" ]; then fail "$id #$k: 응답 텍스트 없음"; printf 'failed' > "$WORK/w/$id.$k.st"; ms=$(( $(date +%s) - t0 )); [ "$ms" -ge 0 ] || ms=0; printf '%s' "$((ms * 1000))" > "$WORK/w/$id.$k.ms"; return 1; fi
  printf '%s\n' "$out" > "$WORK/out/$id/$k.txt"
  CALLS=$((CALLS + 1))
  tok="$("$T" info "$sid" 2>/dev/null | sed -n 's/^tokens : //p')"
  [ -n "$tok" ] && TOKENS=$((TOKENS + "$(printf '%s' "$tok" | jtable 2>/dev/null | awk -F'\t' '$2 == "number" { s += $3 } END { printf "%d", s + 0 }' || echo 0)"))
  ms=$(( $(date +%s) - t0 )); [ "$ms" -ge 0 ] || ms=0
  printf 'done' > "$WORK/w/$id.$k.st"; printf '%s' "$((ms * 1000))" > "$WORK/w/$id.$k.ms"
  [ -n "$tok" ] && printf '%s' "$(printf '%s' "$tok" | jtable 2>/dev/null | awk -F'\t' '$2 == "number" { s += $3 } END { printf "%d", s + 0 }' || echo 0)" > "$WORK/w/$id.$k.tok"
  if [ "$KEEP" = 0 ]; then "$T" kill "$sid" >/dev/null 2>&1 || true; fi
}
run_batch() {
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
map_prompt() {
  local p="$1"; p="${p//\{\{n\}\}/$2}"; p="${p//\{\{N\}\}/$3}"
  printf '%s\n' "병렬 파이프라인의 한 단계를 맡은 워커입니다. 당신의 결과는 전체의 일부다." "과업: $p" "--- 항목 ---" "$4" "--- 끝 ---" \
    "출력은 ${5}줄 이내로. 이 항목만 근거로 삼을 것(도구 호출이 필요 없다). 시크릿은 마스킹."
}
reduce_prompt() {
  local i; printf '%s\n' "여러 워커의 결과를 통합하는 집계자입니다. 과업: $1"
  for ((i = 0; i < ${#RV[@]}; i++)); do printf '%s\n%s\n' "--- 결과 $((i + 1))/${#RV[@]} (${RL[$i]}) ---" "${RV[$i]}"; done
  printf '%s\n' "--- 끝 ---" "출력은 ${2}줄 이내로. 아래 결과만 근거로 삼을 것(도구 호출이 필요 없다). 출처가 중요하면 (결과 번호)를 붙일 것."
  if [ -n "${5:-}" ]; then printf '%s\n' "입력 노드${5} 은 상위 실패로 통째로 스킵됐다 — 그 갈래의 정보는 결과에 없다(없는 채로 통합하고 최종 출력에 빠졌다고 적을 것)."; fi
  if [ "${4:-0}" -gt 0 ]; then
    printf '%s\n' "원래 입력 ${3}개 중 ${4}개는 워커 실패로 빠져 있다 — 그 부분은 다루지 말고 내용을 지어내지 마라."
    if [ $(( ${3} - ${4} )) -gt ${#RV[@]} ]; then printf '%s\n' "살아남은 $(( ${3} - ${4} ))개는 여러 집계로 나뉘었고 이 집계는 그중 ${#RV[@]}개다 — 나머지는 빠진 것이 아니니 누락으로 언급하지 마라."; fi
  fi
}

RUN="${RID:-g$(date +%m%d_%H%M%S)_$$}"
[[ "$RUN" =~ ^[A-Za-z0-9_]+$ ]] || err "--run-id 는 영문·숫자·_ 만: $RID"
WORK="${WORK:-${TMPDIR:-/tmp}/opencode-graph/$RUN}"
mkdir -p "$WORK/out" "$WORK/w" "$WORK/final" || err "작업 디렉터리를 만들 수 없음: $WORK"
[ -x "$SW" ] || err "swarm.sh 가 없다: $SW"
resolve_path() {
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
json_plan() {
  local i nl="" nd="" w
  for i in "${!N_ID[@]}"; do
    nl=""
    for w in ${N_IN[$i]}; do nl+=",\"$w\""; done
    nd+=",$(jobj "id=${N_ID[$i]}" "op=${N_OP[$i]}" "label=$(node_label "$i")" "inputs=$JMARK[${nl:1}]")"
  done
  jobj "run=$RUN" "spec=$SPEC" "started=$JMARK$(date +%s)" "nodes=$JMARK[${nd:1}]"
}
node_label() {
  local i="$1" op="${N_OP[$1]}"
  local -a ins
  case "$op" in
    split|lines|file) printf '%s' "${N_IN[$i]}" ;;
    map) printf '%s' "${N_PROMPT[$i]}" ;;
    reduce) read -r -a ins <<<"${N_IN[$i]}"; printf '%s' "${ins[*]} → ${N_PROMPT[$i]}" ;;
  esac
}
if [ "$CMD" = run ]; then
  printf '%s\n' "$(json_plan)" > "$WORK/plan.json"
  printf '%s\n' "$$" > "$WORK/graph.pid"
fi
if [ "$CMD" = run ] && [ "$DASH" = 1 ]; then
  setsid bash "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/dash.sh" serve "$WORK" --port "$DPORT" --linger "$DLINGER" >/dev/null 2>&1 &
  DASH_SRV=$!
  for ((i = 0; i < 30; i++)); do
    [ -f "$WORK/dash.url" ] && break
    kill -0 "$DASH_SRV" 2>/dev/null || break
    sleep 0.1
  done
  if [ -f "$WORK/dash.url" ]; then
    DASH_URL="$(cat "$WORK/dash.url")"
    printf '%s\n' "[graph.sh] 대시보드 $DASH_URL — 이 주소를 사용자에게 그대로 전달하세요(브라우저는 열지 않습니다). 런 종료 후 ${DLINGER}초 뒤 서버는 스스로 종료됩니다."
  else
    DASH_RC=0; wait "$DASH_SRV" 2>/dev/null || DASH_RC=$?
    if [ "$DASH_RC" = 3 ]; then
      DASH_NC=1
      printf '%s\n' "[graph.sh] nc 가 없어 라이브 대시보드를 띄우지 못했다 — 종료 후 스냅샷: $WORK/dashboard.html (이 경로를 사용자에게 전달하세요)"
    else
      DASH_URL=""
      printf '%s\n' "[graph.sh] 대시보드를 띄우지 못했다(포트 4787~4806 점유?) — 런은 계속된다. --dash=PORT 로 지정하거나 --no-dash 로 끈다" >&2
    fi
  fi
fi
item_has() { [ -f "$WORK/out/$1/$2.txt" ] || [ -f "$WORK/items/$1/$2" ]; }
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
          if ! item_has "$src" "$ik"; then fail "$id #$k: 입력 $src #$ik 없음(상위 워커 실패) — 건너뜀"; continue; fi
          item="$(item_get "$src" "$ik")"
          if [ "$(printf '%s' "$item" | wc -c)" -gt 60000 ]; then err "$id #$k: 항목이 너무 큼(>60KB) — split 을 더 잘게"; fi
          BK+=("$k"); BP+=("$(map_prompt "$prompt" "$k" "$total" "$item" "$cap")")
        done
        printf '%s' "$total" > "$WORK/w/$id.total"
        run_batch "$id" "$cap" "$nm" "$agent"
      fi ;;
    reduce)
      group="$(node_opt "$opts" --group 0)"; M=0; SKP=""
      for s in "${ins[@]}"; do M=$((M + ${COUNT[$s]})); [ "$CMD" = run ] && [ -f "$WORK/w/$s.skip" ] && SKP="$SKP $s"; done
      if [ "$M" -ge 1 ]; then :; elif [ "$CMD" = run ]; then fail "$id: 집계할 항목이 없다(상위 워커 전부 실패)"; printf 'skip' > "$WORK/w/$id.skip"; COUNT[$id]=0; continue; else err "$id: 집계할 항목이 없다"; fi
      [ "$group" -gt 0 ] || group="$M"
      total=$(( (M + group - 1) / group )); COUNT[$id]=$total
      if [ "$CMD" = run ]; then printf '%s' "$total" > "$WORK/w/$id.total"
        AL=(); AV=(); missing=0
        for s in "${ins[@]}"; do for ((k = 1; k <= ${COUNT[$s]}; k++)); do
          if item_has "$s" "$k"; then AL+=("$s #$k"); AV+=("$(item_get "$s" "$k")"); else missing=$((missing + 1)); fi
        done; done
        if [ "$missing" -gt 0 ] && ! has_opt "$opts" --allow-partial; then
          fail "$id: 입력 ${missing}/${M}개 없음(상위 워커 실패) — reduce 워커 $total개를 띄우지 않음(부분 진행은 --allow-partial)"; printf 'skip' > "$WORK/w/$id.skip"; COUNT[$id]=0; continue
        fi
        if [ "${#AL[@]}" -eq 0 ]; then fail "$id: 집계할 항목이 없다(살아남은 입력 0 — 상위 워커 전부 실패)"; printf 'skip' > "$WORK/w/$id.skip"; COUNT[$id]=0; continue; fi
        if [ "$missing" -gt 0 ]; then total=$(( (${#AL[@]} + group - 1) / group )); COUNT[$id]=$total; fi
        BK=(); BP=()
        nal=${#AL[@]}
        for ((g = 1; g <= total; g++)); do
          RL=(); RV=(); for ((k = (g - 1) * group + 1; k <= g * group && k <= nal; k++)); do RL+=("${AL[$((k - 1))]}"); RV+=("${AV[$((k - 1))]}"); done
          if [ "$(printf '%s\n' "${RV[@]}" | wc -c)" -gt 60000 ]; then err "$id #$g: 집계 입력이 너무 큼(>60KB) — --group 으로 나누거나 앞 단계 --cap 을 줄여라"; fi
          BK+=("$g"); BP+=("$(reduce_prompt "$prompt" "$cap" "$M" "$missing" "$SKP")")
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
if [ ${#FAILED[@]} -gt 0 ]; then DSTAT=failed; else DSTAT=done; fi
printf '%s\t%s\t%s\t%s\n' "$DSTAT" "$CALLS" "$TOKENS" "${#FAILED[@]}" > "$WORK/done"
if [ "${DASH_NC:-0}" = 1 ]; then bash "$(cd "$(dirname "$0")" && pwd)/dash.sh" snapshot "$WORK" >/dev/null 2>&1 || true; fi
echo "---- 그래프 $RUN: 노드 ${#N_ID[@]}개 · 워커 ${CALLS}회 호출 · 토큰 ≈${TOKENS} · 실패 ${#FAILED[@]} · ${SECONDS}s · 작업 디렉터리 $WORK${DASH_URL:+ · 대시보드 $DASH_URL}"
if [ "$KEEP" = 1 ] && [ ${#MADE[@]} -gt 0 ]; then echo "유지된 세션 ${#MADE[@]}: ${MADE[*]}"; fi
[ ${#FAILED[@]} -eq 0 ]
