#!/usr/bin/env bash
# swarm.sh — 저비용 병렬 워커(스웜) 헬퍼. 청크 1개 = 워커 1개. 워커는 내 자식 → 끝나면 내게 자동 보고(팬인).
# usage:
#   swarm.sh models                                   프리셋(+무료) + 이름에 deepseek|flash 가 든 후보 목록
#   swarm.sh split <파일> <N> <outdir>                파일을 N 등분(빈 줄 경계 우선) → outdir/chunk_01.txt …
#   swarm.sh spawn <chunks.txt> [옵션]                발사. 한 줄 = "제목 :: 담당". 모델 라운드로빈, id 결정적(같은 tag = 멱등)
#   swarm.sh spawn --chunk-dir <dir> --task "할 일" [옵션]
#                                                     파일 1개 = 워커 1개. 내용을 프롬프트에 넣어 바로 투입(생성→투입→팬인)
#       --models a,b        (기본: model.config 의 SWARM_MODELS 중 존재하는 것)   --agent general|explore   --background "한 줄"
#       --method "경로·명령"  --cap 15 (출력 줄 캡)   --verdict (정상/이상 판정 요구)   --tag NAME
#       --parent ses_…       (기본: 내 세션)         --dry-run (프롬프트만 출력)
#       --title "제목" --ext txt                      (--chunk-dir 전용: 워커 제목 앞부분, 확장자 필터)
#   swarm.sh status <tag> [--parent ses_…] [--allow-empty]  워커별 상태(미투입 감지) + 집계(없음·실패 포함). 워커 0개면 exit 1
# 발사는 워커별로 격리: 하나가 실패해도 나머지는 진행하고 끝에 "발사 N/M" 과 실패 목록을 찍는다(실패 시 exit 1).
# 같은 tag 재실행은 이미 투입된 워커를 건너뛰고(깨우지 않음) 빠진 것만 채운다. 응답 없음(30s)은 team.sh send 가 --id 로 1회 재시도.
# chunks.txt: 한 줄에 "제목 :: 담당 내용". '# 으로 시작하는 줄은 무시. 워커는 새 컨텍스트라 배경은 한 줄에 다 실는다.
set -euo pipefail
T="$(cd "$(dirname "$0")" && pwd)/team.sh"   # team.sh 가 OC_BIN(opencode 절대경로)을 해소한다
OC_BIN="${OC_BIN:-$(command -v opencode || true)}"
[ -n "$OC_BIN" ] || for c in "$HOME/.opencode/bin/opencode" "$HOME/.local/bin/opencode" /usr/local/bin/opencode; do
  [ -x "$c" ] && OC_BIN="$c" && break
done
export OC_BIN
usage() { sed -n '3,16p' "$0" | sed 's/^# \{0,1\}//'; exit 1; }
err() { echo "[swarm.sh] $*" >&2; exit 1; }
[ $# -ge 1 ] || usage
CMD="$1"; shift

MODELS=(); AGENT=general; BG=""; METHOD=""; CAP=15; VERDICT=0; TAG=""; PARENT="${OPENCODE_SESSION_ID:-}"; DRY=0; FILE=""
CDIR=""; TASK=""; PREFIX=""; EXT=""; AE=0
need() { [ -n "${1:-}" ] || err "$2 에 값이 필요합니다"; }
parse() {  # parse "$@"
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
      --allow-empty) AE=1; shift;;
      -*) err "unknown flag $1";;
      *) FILE="$1"; shift;;
    esac
  done
}
# 모델 id 는 스킬 폴더의 model.config 하나에서 지정한다 — 이 스크립트엔 id 가 없다. 조회는 team.sh model 로.
all_models() { "${OC_BIN:-opencode}" models 2>/dev/null | grep -v '^$' || true; }
preset_models() {  # model.config 의 SWARM_MODELS 중 실제 존재하는 것만
  local all m; all="$(all_models)"
  for m in $("$T" model swarm 2>/dev/null); do grep -qxF -- "$m" <<<"$all" && printf '%s\n' "$m"; done
  return 0   # 프리셋이 하나도 없어도 실패가 아니다 — 목록은 계속 출력(이슈 #23)
}
blank() { [[ "$1" =~ ^[[:space:]]*$ ]]; }
dispatched() {  # 세션에 user 메시지가 1개라도 있으면 이미 투입된 것. 조회 실패·빈 세션은 "아직"으로 본다(보내는 쪽이 안전 — 같은 msg id 는 중복 안 됨)
  local n; n="$(timeout "${TEAM_TIMEOUT:-30}" "$OC_BIN" api session.message.list --param "sessionID=$1" --param "type=user" --param "limit=5" 2>/dev/null | grep -o '"type": *"user"' | wc -l)"
  [ "${n:-0}" -gt 0 ]
}
gaps() {  # "1 2 4" → "#3 " : 1..최댓값 사이에 빠진 번호(= 생성이 실패해 내려오지 않은 워커)
  [ $# -gt 0 ] || return 0
  printf '%s\n' "$@" | sort -n | awk 'NR==1{for(i=1;i<$1;i++) printf "#%d ", i} NR>1{for(i=p+1;i<$1;i++) printf "#%d ", i} {p=$1}'
}

case "$CMD" in
  models)
    all="$(all_models)"; [ -n "$all" ] || err "opencode models 실패"
    echo "프리셋(기본):"; n=0; while IFS= read -r m; do [ -n "$m" ] && { echo "  $m"; n=$((n+1)); } done < <(preset_models)
    [ "$n" -gt 0 ] || echo "  (없음 — model.config 의 SWARM_MODELS 이 비어 있거나 설치된 모델이 없다. --models 로 지정)"
    echo "무료(model.config FREE_MODELS):"
    for m in $("$T" model free 2>/dev/null); do grep -qxF -- "$m" <<<"$all" && echo "  $m"; done
    echo "이름에 deepseek|flash 가 든 후보(유료 provider 포함 — --models 로 확인 후 지정):"
    grep -E -i 'deepseek|flash' <<<"$all" | sed 's/^/  /' ;;
  split)
    [ $# -eq 3 ] || err "usage: swarm.sh split <파일> <N> <outdir>"
    SRC="$1"; N="$2"; OUT="$3"
    [ -f "$SRC" ] || err "파일 없음: $SRC"
    [[ "$N" =~ ^[1-9][0-9]*$ ]] || err "N 은 1 이상의 정수: $N"
    mkdir -p "$OUT" || err "outdir 를 만들 수 없음: $OUT"
    rm -f "$OUT"/chunk_*.txt   # 옛 조각이 남으면 spawn 이 섞인 내용을 투입한다(이슈 #25)
    # 목표 지점(줄 수 × k/N)에서 가장 가까운 빈 줄(±6줄)에서 자른다 — 문단·표가 덜 잘린다. 경계의 빈 줄은 버리고 빈 조각은 만들지 않는다.
    awk -v N="$N" -v OUT="$OUT" '
      { L[NR] = $0 }
      function isblank(x) { return L[x] !~ /[^ \t\r]/ }
      END {
        if (NR == 0) exit 1
        target = NR / N; b[1] = 1
        for (k = 2; k <= N; k++) {
          e = int((k - 1) * target + 0.5); best = 0; bd = 7
          for (i = -6; i <= 6; i++) {
            x = e + i
            if (x <= b[k - 1] || x > NR || !isblank(x)) continue
            d = i < 0 ? -i : i
            if (d < bd) { bd = d; best = x }
          }
          if (best) e = best
          if (e < b[k - 1] + 1) e = b[k - 1] + 1
          b[k] = e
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
        printf "%d chunks → %s\n", n, OUT
        exit n == 0
      }' "$SRC" || err "나눌 내용이 없습니다: $SRC"
    ;;
  spawn)
    parse "$@"
    [ -n "$TAG" ] || TAG="s$(date +%m%d_%H%M%S)"
    [[ "$TAG" =~ ^[A-Za-z0-9_]+$ ]] || err "--tag 는 영문·숫자·_ 만: $TAG"   # 싼 검증(형식)을 환경 검증보다 먼저 — 세션 밖에서도 올바른 사유가 나온다
    [ -n "$PARENT" ] || [ "$DRY" = 1 ] || err "세션 안에서 실행하세요(OPENCODE_SESSION_ID) 또는 --parent 지정"   # --dry-run 은 프롬프트만 보므로 부모 불필요(이슈 #9)
    # 청크: (a) chunks.txt 한 줄 = "제목 :: 담당"  (b) --chunk-dir: 파일 1개 = 워커 1개(내용을 프롬프트에 넣어 도구 없이 바로 읽게 한다)
    ITEMS=(); TITLES=(); BODIES=()
    if [ -n "$CDIR" ]; then
      [ -z "$FILE" ] || err "chunks 파일과 --chunk-dir 중 하나만 쓰세요"
      [ -d "$CDIR" ] || err "--chunk-dir: 디렉터리 없음: $CDIR"
      [ -n "$TASK" ] || err "--chunk-dir 에는 --task \"할 일\" 이 필요합니다 (예: --task \"5줄 요약\")"
      [ -n "$PREFIX" ] || PREFIX="$(basename "$CDIR")"
      while IFS= read -r f; do
        if [ -s "$f" ]; then ITEMS+=("$f"); else echo "[swarm.sh] 빈 파일 건너뜀: $f" >&2; fi
      done < <(find "$CDIR" -maxdepth 1 -type f ! -name '.*' ${EXT:+-name "*.$EXT"} | sort -V)   # -V: chunk_100 이 chunk_11 뒤에 오도록(이슈 #26)
    else
      [ -z "$TASK$PREFIX" ] || err "--task/--title 은 --chunk-dir 와 함께 씁니다"
      [ -n "$FILE" ] && [ -f "$FILE" ] || err "usage: swarm.sh spawn <chunks.txt> [...]  또는  --chunk-dir <dir> --task \"할 일\""
      while IFS= read -r line || [ -n "$line" ]; do   # 끝에 개행이 없는 마지막 줄도 읽는다
        blank "$line" || [[ "$line" =~ ^[[:space:]]*# ]] && continue
        if [[ "$line" == *" :: "* ]]; then ITEMS+=("$line"); TITLES+=("${line%% :: *}"); BODIES+=("${line#* :: }")
        else ITEMS+=("$line"); TITLES+=("${line:0:30}"); BODIES+=("$line"); fi
      done < <(tr -d '\r' <"$FILE")
    fi
    [ ${#ITEMS[@]} -ge 1 ] || err "청크가 없습니다: ${FILE:-$CDIR}"
    if [ ${#MODELS[@]} -eq 0 ]; then while IFS= read -r m; do if [ -n "$m" ]; then MODELS+=("$m"); fi; done <<<"$(preset_models)"; fi
    [ ${#MODELS[@]} -gt 0 ] || err "model.config 의 SWARM_MODELS 이 비어 있거나 존재하지 않는다 - team.sh model all 로 확인 후 --models 지정"
    PROMPT_HEAD='병렬 스웜의 팀원 중 한 명입니다. 당신의 결과는 전체의 일부다.'
    N=${#ITEMS[@]}; SENT=0; SKIPPED=0; FAILED=()
    for k in "${!ITEMS[@]}"; do
      n=$((k+1)); m="${MODELS[$((k % ${#MODELS[@]}))]}"; id="ses_swarm_${TAG}_${n}"
      if [ -n "$CDIR" ]; then
        f="${ITEMS[$k]}"; title="$PREFIX ($(basename "$f"))"
        # 프롬프트는 argv 로 넘어가 한 인자 128KB 제한이 있다 — 여유 있게 60KB 에서 막는다.
        if [ "$(wc -c <"$f")" -gt 60000 ]; then FAILED+=("#$n 조각: $(basename "$f") 가 너무 큼(>60KB) — swarm.sh split 으로 더 나누세요"); continue; fi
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
      # 1) 생성 — 결정적 id 라 재실행에 멱등. 한 워커의 실패가 나머지를 멈추지 않게 한다(끝에 요약).
      if ! e="$("$T" new "[$TAG] #$n $title" --parent "$PARENT" --model "$m" --agent "$AGENT" --id "$id" 2>&1 >/dev/null)"; then
        FAILED+=("#$n 생성: $(head -n1 <<<"$e" | cut -c1-160)"); continue
      fi
      # 2) 이미 투입된 워커(같은 tag 재실행)는 다시 깨우지 않는다 — 재전송이 필요하면 team.sh send 로.
      if dispatched "$id"; then SKIPPED=$((SKIPPED+1)); printf '%-3s %-32s %-34s %s (이미 투입 — 건너뜀)\n' "#$n" "$id" "$m" "$title"; continue; fi
      # 3) 투입 — 응답 없음은 team.sh send 가 같은 msg id 로 1회 재시도한다. 여기까지 실패하면 기록만 하고 계속.
      if ! e="$("$T" send "$id" "$P" --id "msg_swarm_${TAG}_${n}" 2>&1 >/dev/null)"; then
        FAILED+=("#$n 투입: $(head -n1 <<<"$e" | cut -c1-160)"); continue
      fi
      SENT=$((SENT+1)); printf '%-3s %-32s %-34s %s\n' "#$n" "$id" "$m" "$title"
    done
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
    re='^([^[:space:]]+)[[:space:]]+(idle|running)[[:space:]]+[^[:space:]]+[[:space:]]+(.*\['"$TAG"'\] #([0-9]+).*)$'   # 워커 번호는 제목 "[tag] #n" 에서
    ordered=(); ns=(); ni=0; nr=0; nf=0; no=0
    while IFS= read -r row; do   # 제목이 "[tag] #n" 형태가 아닌 행은 그대로 먼저 찍는다
      [ -n "$row" ] || continue
      if [[ "$row" =~ $re ]]; then ordered+=("${BASH_REMATCH[4]}"$'\t'"$row"); else printf '%s\n' "$row"; fi
    done < <("$T" ls --parent "$PARENT" --search "[$TAG] #" --limit 100)
    while IFS=$'\t' read -r n row; do
      [[ "$row" =~ $re ]] || continue
      id="${BASH_REMATCH[1]}"; st="${BASH_REMATCH[2]}"; title="${BASH_REMATCH[3]}"; ns+=("$n")
      info="$("$T" info "$id" 2>/dev/null || true)"
      last="$(awk -F': ' '/^last run/{sub(/ +$/,"",$2); print $2}' <<<"$info")"
      tin="$(sed -n 's/^tokens : .*"input": \([0-9]*\).*/\1/p' <<<"$info")"   # 입력 토큰 없음(0 또는 비어 있음) = 한 번도 안 돈 것
      if [ -z "$last" ] && [ "${tin:-0}" = 0 ] && ! dispatched "$id"; then last="미투입(생성만 됨) — 같은 spawn 을 재실행하면 채워진다"; ni=$((ni+1))
      elif [ -z "$last" ]; then last="(아직 실행 결과 없음)"; fi
      [ "$st" = running ] && nr=$((nr+1))
      case "$last" in failed*|interrupted*) nf=$((nf+1));; succeeded*) no=$((no+1));; esac
      printf '%-32s %-8s %s | %s\n' "$id" "$st" "$title" "$last"
    done < <(printf '%s\n' "${ordered[@]:-}" | sort -n)
    missing="$(gaps "${ns[@]:-}")"
    echo "워커 ${#ns[@]}개 — 요약: 미투입 $ni · 없음(생성 실패) ${missing:-없음} · 실행 중 $nr · 성공 $no · 실패 $nf"
    # 워커 0개 tag(오타·spawn 실패)는 "완료"와 구분되지 않아 자동화가 성공으로 오인했다(#54) — 실패로 알린다.
    [ ${#ns[@]} -gt 0 ] || { echo "[swarm.sh] tag '$TAG' 에 해당하는 워커가 없습니다 — spawn 을 했는지/tag 오타를 확인하세요(0 으로 보려면 --allow-empty)" >&2; [ "$AE" = 1 ] && exit 0; exit 1; } ;;
  *) usage;;
esac
