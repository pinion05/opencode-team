#!/usr/bin/env bash

usage() {
  cat <<'EOF'
usage:
  swarm.sh models                                   프리셋(+무료) + 이름에 deepseek|flash 가 든 후보 목록
  swarm.sh split <파일> <N> <outdir>                파일을 N 등분(빈 줄 경계 우선) → outdir/chunk_01.txt … (비어 있지 않은 줄이 N 보다 적으면 그 수만 + 경고)
  swarm.sh spawn <chunks.txt> [옵션]                발사. 한 줄 = "제목 :: 담당". 모델 라운드로빈, id 결정적(같은 tag = 멱등)
  swarm.sh spawn --chunk-dir <dir> --task "할 일" [옵션]
                                                    파일 1개 = 워커 1개. 내용을 프롬프트에 넣어 바로 투입(생성→투입→팬인)
      --models a,b        (기본: model.config 의 SWARM_MODELS 중 존재하는 것)   --agent general|explore   --background "한 줄"
      --method "경로·명령"  --cap 15 (출력 줄 캡)   --verdict (정상/이상 판정 요구)   --tag NAME
      --parent ses_…       (기본: 내 세션)         --dry-run (프롬프트만 출력)
      --dash[=PORT]        대시보드(스웜 전용 화면 swarm-dash.html: 메인에서 뻗는 가로 막대 = 워커 실행 시간, 끝나면 메인으로 합쳐짐) 띄움 — 기본.
                           기본 4787(점유 시 +1), stdout 첫 줄에 주소. --dash-linger S(기본 600) = 다 끝난 뒤 서버가 더 사는 시간.
                           work_dir = ${TMPDIR:-/tmp}/opencode-swarm/<tag> (종료: dash.sh stop <work_dir>). nc 가 없으면 서버는 생략하고
                           모든 워커가 끝날 때 <work_dir>/dashboard.html 스냅샷만 남긴다
                           이미 띄운 스웜에도 붙인다(--no-dash 로 띄운 뒤 등): 같은 chunks·같은 --tag 로 재실행 — 발사는 건너뛰고(이미 투입 — 건너뜀) 대시보드만
                           뜬다(실행 중·완료 후 모두). 막대 = 세션 생성~종료 시각이라 늦어도 정확, 총 경과만 붙인 시각부터
      --no-dash            대시보드를 띄우지 않는다(서버·스냅샷·stdout 첫 줄 없음). --dry-run 은 원래 띄우지 않는다
      --title "제목" --ext txt                      (--chunk-dir 전용: 워커 제목 앞부분, 확장자 필터)
  swarm.sh status <tag> [--parent ses_…] [--allow-empty]  워커별 상태(미투입 감지) + 집계(없음·실패 포함). 워커 0개면 exit 1
  swarm.sh wait <tag> [--timeout S(기본 600)] [--parent ses_…]  전원 종료까지 블록(부모 턴 유지 — 턴을 끝내면 idle 역전) → 마지막 status 표.
                                                    실행 중·시작 대기가 남으면 exit 124. 셸 도구 타임아웃보다 --timeout 을 짧게
발사는 워커별로 격리: 하나가 실패해도 나머지는 진행하고 끝에 "발사 N/M" 과 실패 목록을 찍는다(실패 시 exit 1).
같은 tag 재실행은 이미 투입된 워커를 건너뛰고(깨우지 않음) 빠진 것만 채운다. 응답 없음(30s)은 team.sh send 가 --id 로 1회 재시도.
chunks.txt: 한 줄에 "제목 :: 담당 내용"(구분자 ' :: ' 는 앞뒤 공백 필수. ' :: ' 가 없는 줄은 제목만으로 발사). '# 으로 시작하는 줄은 무시. 워커는 새 컨텍스트라 배경은 한 줄에 다 실는다.
EOF
  exit 1
}
set -euo pipefail
T="$(cd "$(dirname "$0")" && pwd)/team.sh"
OC_BIN="${OC_BIN:-$(command -v opencode || true)}"
[ -n "$OC_BIN" ] || for c in "$HOME/.opencode/bin/opencode" "$HOME/.local/bin/opencode" /usr/local/bin/opencode; do
  [ -x "$c" ] && OC_BIN="$c" && break
done
export OC_BIN
err() { echo "[swarm.sh] $*" >&2; exit 1; }
[ $# -ge 1 ] || usage
CMD="$1"; shift

MODELS=(); AGENT=general; BG=""; METHOD=""; CAP=15; VERDICT=0; TAG=""; PARENT="${OPENCODE_SESSION_ID:-}"; DRY=0; FILE=""
CDIR=""; TASK=""; PREFIX=""; EXT=""; AE=0; WTIMEOUT=600
DASH=1; DPORT=4787; DLINGER=600
DASH_SH="$(cd "$(dirname "$0")" && pwd)/dash.sh"; SWD_SH="$(cd "$(dirname "$0")" && pwd)/swarm-dash.sh"
dash_start() {
  local i url="" label="" t=()
  SW_WORK="${TMPDIR:-/tmp}/opencode-swarm/$TAG"
  [ -f "$DASH_SH" ] && [ -f "$SWD_SH" ] || { echo "[swarm.sh] dash.sh / swarm-dash.sh 가 없다: $DASH_SH" >&2; return 1; }
  mkdir -p "$SW_WORK" || { echo "[swarm.sh] 대시보드 작업 디렉터리를 만들 수 없음: $SW_WORK" >&2; return 1; }
  bash "$DASH_SH" stop "$SW_WORK" >/dev/null 2>&1 || true
  rm -f "$SW_WORK/dash.url"
  if [ -n "$CDIR" ]; then for i in "${!ITEMS[@]}"; do t+=("$PREFIX ($(basename "${ITEMS[$i]}"))"); done; else t=(${TITLES[@]+"${TITLES[@]}"}); fi
  printf '%s\n' "${t[@]}" > "$SW_WORK/titles.txt"
  label="${BG:-}"; [ -n "$label" ] || label="${PREFIX:-}"; [ -n "$label" ] || label="스웜 ${N}명"
  printf '%s' "$$" > "$SW_WORK/spawn.pid"
  bash "$SWD_SH" plan "$SW_WORK" "$TAG" "$PARENT" "$N" "$label" "$SW_WORK/titles.txt" || return 1
  if command -v nc >/dev/null 2>&1; then
    setsid bash "$DASH_SH" serve "$SW_WORK" --port "$DPORT" --linger "$DLINGER" --ui swarm-dash.html >/dev/null 2>&1 &
    for i in $(seq 1 40); do [ -s "$SW_WORK/dash.url" ] && break; sleep 0.1; done
  fi
  setsid bash "$SWD_SH" refresh "$SW_WORK" >/dev/null 2>&1 &
  if [ -s "$SW_WORK/dash.url" ]; then
    url="$(head -n 1 "$SW_WORK/dash.url")"
    printf '[swarm.sh] 대시보드 %s — 이 주소를 사용자에게 그대로 전달하세요(브라우저는 열지 않습니다). 런 종료 후 %s초 뒤 서버는 스스로 종료됩니다.\n' "$url" "$DLINGER"
  else
    if ! command -v nc >/dev/null 2>&1; then
      printf '[swarm.sh] nc 가 없어 라이브 대시보드는 생략 — 모든 워커가 끝나면 정적 스냅샷이 저장된다: %s/dashboard.html\n' "$SW_WORK"
    else
      printf '[swarm.sh] 대시보드를 띄우지 못했다(포트 4787~4806 점유?) — 발사는 계속된다. --dash=PORT 로 지정하거나 --no-dash 로 끈다\n' >&2
    fi
  fi
  return 0
}
need() { [ -n "${1:-}" ] || err "$2 에 값이 필요합니다"; }
parse() {
  local pre=() a
  for a in "$@"; do case "$a" in --*=*) pre+=("${a%%=*}" "${a#*=}");; *) pre+=("$a");; esac; done
  set -- ${pre[@]+"${pre[@]}"}
  while [ $# -gt 0 ]; do
    case "$1" in
      --models) need "$2" "$1"; IFS=, read -r -a MODELS <<<"$2"; shift 2;;
      --agent) need "$2" "$1"; AGENT="$2"; shift 2;;
      --background) need "$2" "$1"; BG="$2"; shift 2;;
      --method) need "$2" "$1"; METHOD="$2"; shift 2;;
      --cap) need "$2" "$1"; CAP="$2"; shift 2;;
      --verdict) VERDICT=1; shift;;
      --tag) need "$2" "$1"; TAG="$2"; shift 2;;
      --parent) need "$2" "$1"; PARENT="$2"; shift 2;;
      --chunk-dir) need "$2" "$1"; CDIR="$2"; shift 2;;
      --task) need "$2" "$1"; TASK="$2"; shift 2;;
      --title) need "$2" "$1"; PREFIX="$2"; shift 2;;
      --ext) need "$2" "$1"; EXT="$2"; shift 2;;
      --dry-run) DRY=1; shift;;
      --dash) DASH=1; if [[ "${2:-}" =~ ^[0-9]+$ ]]; then DPORT="$2"; shift; fi; shift;;
      --no-dash) DASH=0; shift;;
      --dash-linger) need "$2" "$1"; [[ "$2" =~ ^[0-9]+$ ]] || err "--dash-linger 는 정수 초"; DLINGER="$2"; shift 2;;
      --timeout) need "$2" "$1"; [[ "$2" =~ ^[1-9][0-9]*$ ]] || err "--timeout 은 1 이상의 정수(초): $2"; WTIMEOUT="$2"; shift 2;;
      --allow-empty) AE=1; shift;;
      -*) err "unknown flag $1";;
      *) [ -z "$FILE" ] || err "위치 인자(chunks 파일 또는 tag)는 하나만 받는다 — 두 번째: $1"; FILE="$1"; shift;;
    esac
  done
}
all_models() { "${OC_BIN:-opencode}" models 2>/dev/null | grep -v '^$' || true; }
preset_models() {
  local all m; all="$(all_models)"
  for m in $("$T" model swarm 2>/dev/null); do grep -qxF -- "${m%%#*}" <<<"$all" && printf '%s\n' "$m"; done
  return 0
}
blank() { [[ "$1" =~ ^[[:space:]]*$ ]]; }
dispatched() {
  local n; n="$(timeout "${TEAM_TIMEOUT:-30}" "$OC_BIN" api session.message.list --param "sessionID=$1" --param "type=user" --param "limit=5" 2>/dev/null | grep -o '"type": *"user"' | wc -l)"
  [ "${n:-0}" -gt 0 ]
}
gaps() {
  [ $# -gt 0 ] || return 0
  printf '%s\n' "$@" | sort -n | awk 'NR==1{for(i=1;i<$1;i++) printf "#%d ", i} NR>1{for(i=p+1;i<$1;i++) printf "#%d ", i} {p=$1}'
}

case "$CMD" in
  models)
    all="$(all_models)"; [ -n "$all" ] || err "opencode models 실패"
    echo "프리셋(기본):"; n=0; while IFS= read -r m; do [ -n "$m" ] && { echo "  $m"; n=$((n+1)); } done < <(preset_models)
    [ "$n" -gt 0 ] || echo "  (없음 — model.config 의 SWARM_MODELS 이 비어 있거나 설치된 모델이 없다. --models 로 지정)"
    echo "무료(model.config FREE_MODELS):"
    for m in $("$T" model free 2>/dev/null); do grep -qxF -- "${m%%#*}" <<<"$all" && echo "  $m"; done
    echo "이름에 deepseek|flash 가 든 후보(유료 provider 포함 — --models 로 확인 후 지정):"
    grep -E -i 'deepseek|flash' <<<"$all" | sed 's/^/  /' ;;
  split)
    [ $# -eq 3 ] || err "usage: swarm.sh split <파일> <N> <outdir>"
    SRC="$1"; N="$2"; OUT="$3"
    [ -f "$SRC" ] || err "파일 없음: $SRC"
    [[ "$N" =~ ^[1-9][0-9]*$ ]] || err "N 은 1 이상의 정수: $N"
    mkdir -p "$OUT" || err "outdir 를 만들 수 없음: $OUT"
    rm -f "$OUT"/chunk_*.txt
    awk -v N="$N" -v OUT="$OUT" '
      { L[NR] = $0 }
      function isblank(x) { return L[x] !~ /[^ \t\r]/ }
      END {
        if (NR == 0) exit 1
        for (i = 1; i <= NR; i++) if (!isblank(i)) R[++C] = i
        req = N; if (N > C) N = C
        if (N == 0) exit 1
        target = C / N; c[1] = 0
        for (k = 2; k <= N; k++) {
          e = int((k - 1) * target + 0.5); best = 0; bd = 7; hi = C - N + k - 1
          for (i = -6; i <= 6; i++) {
            x = e + i
            if (x <= c[k - 1] || x > hi || !isblank(R[x] + 1)) continue
            d = i < 0 ? -i : i
            if (d < bd) { bd = d; best = x }
          }
          if (best) e = best
          if (e < c[k - 1] + 1) e = c[k - 1] + 1
          c[k] = e; b[k] = R[e] + 1
        }
        b[N + 1] = NR + 1; n = 0
        for (k = 1; k <= N; k++) {
          s = b[k]; t = b[k + 1] - 1
          while (s <= t && isblank(s)) s++
          while (t >= s && isblank(t)) t--
          if (s > t) continue
          f = sprintf("%s/chunk_%02d.txt", OUT, ++n)
          for (i = s; i <= t; i++) print L[i] > f
          close(f)
          printf "  %s  줄 %d-%d\n", f, s, t
        }
        if (n < req) printf "[swarm.sh] ⚠ 요청 %d개 중 %d개만 생성 — 비어 있지 않은 줄이 %d줄뿐이다. spawn 은 실제 조각 수만 투입한다\n", req, n, C > "/dev/stderr"
        printf "%d chunks → %s\n", n, OUT
        exit n == 0
      }' "$SRC" || err "나눌 내용이 없습니다: $SRC"
    big=0; for f in "$OUT"/chunk_*.txt; do [ "$(wc -c <"$f")" -gt 60000 ] && big=$((big + 1)); done
    if [ "$big" -gt 0 ]; then
      maxl="$(awk '{ if (length($0) > m) m = length($0) } END { print m + 0 }' "$SRC")"
      if [ "$maxl" -gt 60000 ]; then echo "[swarm.sh] ⚠ 조각 $big개가 60KB 를 넘어 spawn 이 거절한다 — 원본에 60KB 넘는 줄이 있어 줄 단위 분할로는 더 나눌 수 없다. 그 줄을 접거나 따로 처리하세요" >&2
      else echo "[swarm.sh] ⚠ 조각 $big개가 60KB 를 넘어 spawn 이 거절한다 — N 을 늘려 다시 나누세요(지금 N=$N)" >&2; fi
    fi
    ;;
  spawn)
    parse "$@"
    [ -n "$TAG" ] || TAG="s$(date +%m%d_%H%M%S)"
    [[ "$TAG" =~ ^[A-Za-z0-9_]+$ ]] || err "--tag 는 영문·숫자·_ 만: $TAG"
    [ -n "$PARENT" ] || [ "$DRY" = 1 ] || err "세션 안에서 실행하세요(OPENCODE_SESSION_ID) 또는 --parent 지정"
    ITEMS=(); TITLES=(); BODIES=()
    if [ -n "$CDIR" ]; then
      [ -z "$FILE" ] || err "chunks 파일과 --chunk-dir 중 하나만 쓰세요"
      [ -d "$CDIR" ] || err "--chunk-dir: 디렉터리 없음: $CDIR"
      [ -n "$TASK" ] || err "--chunk-dir 에는 --task \"할 일\" 이 필요합니다 (예: --task \"5줄 요약\")"
      [ -n "$PREFIX" ] || PREFIX="$(basename "$CDIR")"
      while IFS= read -r f; do
        if [ -s "$f" ]; then ITEMS+=("$f"); else echo "[swarm.sh] 빈 파일 건너뜀: $f" >&2; fi
      done < <(find "$CDIR" -maxdepth 1 -type f ! -name '.*' ${EXT:+-name "*.$EXT"} | sort -V)
    else
      [ -z "$TASK$PREFIX" ] || err "--task/--title 은 --chunk-dir 와 함께 씁니다"
      [ -n "$FILE" ] && [ -f "$FILE" ] || err "usage: swarm.sh spawn <chunks.txt> [...]  또는  --chunk-dir <dir> --task \"할 일\""
      while IFS= read -r line || [ -n "$line" ]; do
        blank "$line" || [[ "$line" =~ ^[[:space:]]*# ]] && continue
        if [[ "$line" == *" :: "* ]]; then ITEMS+=("$line"); TITLES+=("${line%% :: *}"); BODIES+=("${line#* :: }")
          blank "${line#* :: }" && echo "[swarm.sh] ⚠ 담당이 비어 있다 — 제목만 발사한다: $line" >&2
        else ITEMS+=("$line"); TITLES+=("${line:0:30}"); BODIES+=("$line")
          [[ "$line" != *":: "* && "$line" != *" ::"* ]] || echo "[swarm.sh] ⚠ 구분자는 앞뒤 공백을 둔 ' :: ' 만 본다 — 이 줄은 제목만으로 발사한다(담당을 붙이려면 \"제목 :: 담당\"): $line" >&2; fi
      done < <(tr -d '\r' <"$FILE")
    fi
    [ ${#ITEMS[@]} -ge 1 ] || err "청크가 없습니다: ${FILE:-$CDIR}"
    if [ ${#MODELS[@]} -eq 0 ]; then while IFS= read -r m; do if [ -n "$m" ]; then MODELS+=("$m"); fi; done <<<"$(preset_models)"; fi
    [ ${#MODELS[@]} -gt 0 ] || err "model.config 의 SWARM_MODELS 이 비어 있거나 존재하지 않는다 - team.sh model all 로 확인 후 --models 지정"
    PROMPT_HEAD='병렬 스웜의 팀원 중 한 명입니다. 당신의 결과는 전체의 일부다.'
    N=${#ITEMS[@]}; SENT=0; SKIPPED=0; FAILED=()
    if [ $DASH = 1 ] && [ $DRY != 1 ]; then dash_start || true; fi
    for k in "${!ITEMS[@]}"; do
      n=$((k+1)); m="${MODELS[$((k % ${#MODELS[@]}))]}"; id="ses_swarm_${TAG}_${n}"
      if [ -n "$CDIR" ]; then
        f="${ITEMS[$k]}"; title="$PREFIX ($(basename "$f"))"
        if [ "$(wc -c <"$f")" -gt 60000 ]; then FAILED+=("#$n 조각: $(basename "$f") 가 너무 큼(>60KB) — swarm.sh split 으로 더 나누세요(60KB 넘는 줄이 원인이면 나눠지지 않는다)"); continue; fi
        P="$PROMPT_HEAD
담당: $PREFIX 조각 ${n}/${N} — $TASK"
        [ -z "$BG" ] || P="$P
배경: $BG"
        [ -z "$METHOD" ] || P="$P
방법: $METHOD"
        P="$P
--- 조각 ($(basename "$f")) ---
$(cat "$f")
--- 끝 ---
출력은 ${CAP}줄 이내 불릿만. 근거가 되는 원문 구절 1개를 인용부호로 덧붙일 것. 이 조각만 근거로 삼을 것(도구 호출이 필요 없다). 시크릿은 마스킹."
      else
        title="${TITLES[$k]}"
        P="$PROMPT_HEAD
담당: $title — ${BODIES[$k]}"
        [ -z "$BG" ] || P="$P
배경: $BG"
        [ -z "$METHOD" ] || P="$P
방법: $METHOD"
        P="$P
출력은 ${CAP}줄 이내 불릿 요약만. 증거 1개 이상 덧붙일 것(웹조사=출처 URL, 로컬=명령 출력 스니펫). 시크릿은 마스킹."
      fi
      [ $VERDICT = 0 ] || P="$P 정상/이상 판정을 명시할 것."
      if [ $DRY = 1 ]; then printf -- '--- #%d %s [%s]\n%s\n\n' "$n" "$title" "$m" "$P"; continue; fi
      if ! e="$("$T" new "[$TAG] #$n $title" --parent "$PARENT" --model "$m" --agent "$AGENT" --id "$id" 2>&1 >/dev/null)"; then
        FAILED+=("#$n 생성: $(head -n1 <<<"$e" | cut -c1-160)"); continue
      fi
      if dispatched "$id"; then SKIPPED=$((SKIPPED+1)); printf '%-3s %-32s %-34s %s (이미 투입 — 건너뜀)\n' "#$n" "$id" "$m" "$title"; continue; fi
      if ! e="$("$T" send "$id" "$P" --id "msg_swarm_${TAG}_${n}" 2>&1 >/dev/null)"; then
        FAILED+=("#$n 투입: $(head -n1 <<<"$e" | cut -c1-160)"); continue
      fi
      SENT=$((SENT+1)); printf '%-3s %-32s %-34s %s\n' "#$n" "$id" "$m" "$title"
    done
    if [ $DASH = 1 ] && [ $DRY != 1 ]; then printf '%s %s %s\n' "$SENT" "$SKIPPED" "${#FAILED[@]}" > "$SW_WORK/spawn.done" 2>/dev/null || true; fi
    if [ $DRY = 1 ]; then
      if [ ${#FAILED[@]} -gt 0 ]; then printf '[swarm.sh] dry-run — 실패 예정 %d개:\n' "${#FAILED[@]}" >&2; printf '  %s\n' "${FAILED[@]}" >&2; exit 1; fi
      exit 0
    fi
    echo "발사 $SENT/$N (생략 $SKIPPED · tag=$TAG). 결과는 각 워커가 끝날 때마다 자동 도착. 상태: swarm.sh status $TAG" >&2
    if [ ${#FAILED[@]} -gt 0 ]; then
      printf '[swarm.sh] 실패 %d개:\n' "${#FAILED[@]}" >&2; printf '  %s\n' "${FAILED[@]}" >&2
      echo "[swarm.sh] 같은 명령을 재실행하면 빠진 워커만 채워진다(이미 투입된 워커는 깨우지 않음). 상태: swarm.sh status $TAG" >&2
      exit 1
    fi
    ;;
  status)
    parse "$@"
    TAG="${TAG:-$FILE}"; [ -n "$TAG" ] || err "usage: swarm.sh status <tag> [--parent ses_…] [--allow-empty]"
    [ -n "$PARENT" ] || err "세션 안에서 실행하세요 또는 --parent 지정"
    re='^([^[:space:]]+)[[:space:]]+(idle|running)[[:space:]]+[^[:space:]]+[[:space:]]+(.*\['"$TAG"'\] #([0-9]+).*)$'
    lim=1000; ordered=(); ids=(); ns=(); ni=0; nr=0; nf=0; no=0; nst=0
    tmp="$(mktemp -d "${TMPDIR:-/tmp}/opencode-swarm-status.XXXXXX")"; trap 'rm -rf "$tmp"' EXIT
    lsrc=0; "$T" ls --parent "$PARENT" --search "[$TAG] #" --limit "$lim" >"$tmp/ls.out" || lsrc=$?
    [ "$lsrc" -eq 0 ] || { echo "[swarm.sh] 워커 목록 조회 실패(team.sh ls rc=$lsrc) — team.sh info $PARENT 로 부모 세션을 확인하세요" >&2; exit "$lsrc"; }
    while IFS= read -r row; do
      [ -n "$row" ] || continue
      if [[ "$row" =~ $re ]]; then ordered+=("${BASH_REMATCH[4]}"$'\t'"$row"); ids+=("${BASH_REMATCH[1]}"); else printf '%s\n' "$row"; fi
    done <"$tmp/ls.out"
    [ ${#ids[@]} -eq 0 ] || printf '%s\n' "${ids[@]}" | xargs -P 8 -I SID sh -c '"$1" info "$2" >"$3/$2" 2>/dev/null || true' _ "$T" SID "$tmp"
    while IFS=$'\t' read -r n row; do
      [[ "$row" =~ $re ]] || continue
      id="${BASH_REMATCH[1]}"; st="${BASH_REMATCH[2]}"; title="${BASH_REMATCH[3]}"; ns+=("$n")
      info="$(cat "$tmp/$id" 2>/dev/null || true)"
      last="$(awk -F': ' '/^last run/{sub(/ +$/,"",$2); print $2}' <<<"$info")"
      tin="$(sed -n 's/^tokens : .*"input": \([0-9]*\).*/\1/p' <<<"$info")"
      if [ -z "$last" ] && [ "${tin:-0}" = 0 ] && ! dispatched "$id"; then last="미투입(생성만 됨) — 같은 spawn 을 재실행하면 채워진다"; ni=$((ni+1))
      elif [ -z "$last" ]; then last="(아직 실행 결과 없음)"; fi
      el="$(sed -n 's/^state  : starting(\([0-9]*\)s .*/\1/p' <<<"$info")"
      if [ "$st" = running ] && [ -n "$el" ] && [ "$el" -ge 180 ]; then last="정지 의심(첫 토큰 ${el}s 대기) — team.sh info 를 잠시 뒤 한 번 더 확인, 토큰이 그대로면 stop 후 같은 세션에 send 로 재지시"; nst=$((nst+1)); fi
      [ "$st" = running ] && nr=$((nr+1))
      if [ "$st" = idle ]; then case "$last" in failed*|interrupted*) nf=$((nf+1));; succeeded*) no=$((no+1));; esac
      elif [[ "$last" == succeeded* || "$last" == failed* || "$last" == interrupted* ]]; then last="직전 실행: $last"; fi
      printf '%-32s %-8s %s | %s\n' "$id" "$st" "$title" "$last"
    done < <(printf '%s\n' "${ordered[@]:-}" | sort -n)
    missing="$(gaps "${ns[@]:-}")"
    echo "워커 ${#ns[@]}개 — 요약: 미투입 $ni · 없음(생성 실패) ${missing:-없음} · 실행 중 $nr · 성공 $no · 실패 $nf · 정지 의심 $nst"
    if [ "${#ns[@]}" -ge "$lim" ]; then echo "[swarm.sh] 목록 창($lim)이 가득 찼다 — 이 tag 의 워커가 더 있을 수 있다. '없음' 은 창 밖으로 잘린 것일 수 있으니 team.sh ls --parent $PARENT --search '[$TAG] #' --limit N 으로 직접 확인하세요" >&2; fi
    [ ${#ns[@]} -gt 0 ] || { echo "[swarm.sh] tag '$TAG' 에 해당하는 워커가 없습니다 — spawn 을 했는지/tag 오타를 확인하세요(0 으로 보려면 --allow-empty)" >&2; [ "$AE" = 1 ] && exit 0; exit 1; } ;;
  wait)
    parse "$@"
    TAG="${TAG:-$FILE}"; [ -n "$TAG" ] || err "usage: swarm.sh wait <tag> [--timeout S] [--parent ses_…]"
    [ -n "$PARENT" ] || err "세션 안에서 실행하세요 또는 --parent 지정"
    self="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"; end=$(( $(date +%s) + WTIMEOUT )); rc=0
    while :; do
      out="$(bash "$self" status "$TAG" --parent "$PARENT" 2>&1)" || rc=$?
      [ "$rc" -eq 0 ] || { printf '%s\n' "$out"; exit "$rc"; }
      run="$(sed -n 's/^워커 [0-9]*개 — 요약:.*실행 중 \([0-9]*\) · .*/\1/p' <<<"$out")"; run="${run:-1}"
      pend="$(printf '%s\n' "$out" | grep -cE '^[^[:space:]]+[[:space:]]+idle[[:space:]]+.*\| \(아직 실행 결과 없음\)$' || true)"
      [ "$run" -eq 0 ] && [ "$pend" -eq 0 ] && break
      if [ "$(date +%s)" -ge "$end" ]; then
        rc=124; echo "[swarm.sh] timeout after ${WTIMEOUT}s — 실행 중 ${run}개 · 시작 대기 ${pend}개. 다시 swarm.sh wait $TAG --timeout S (셸 도구 타임아웃보다 짧게) 또는 swarm.sh status $TAG" >&2; break
      fi
      sleep 2
    done
    printf '%s\n' "$out"
    exit "$rc" ;;
  *) usage;;
esac
