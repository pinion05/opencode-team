#!/usr/bin/env bash
# swarm.sh — 저비용 병렬 워커(스웜) 발사 헬퍼. 청크 파일 한 줄 = 워커 1개. 워커는 내 자식 → 끝나면 내게 자동 보고.
# usage:
#   swarm.sh models                                      프리셋 + 이름에 deepseek|flash 가 든 후보 목록
#   swarm.sh spawn <chunks.txt> [옵션]                   발사. 워커마다 model 라운드로빈, id 결정적(같은 tag 재실행 = 멱등)
#       --models a,b        (기본: vibe-proxy 프리셋 2개 중 존재하는 것)  --agent general|explore  --background "한 줄"
#       --method "경로·명령"  --cap 15  (출력 줄 캡)   --verdict (정상/이상 판정 요구)  --tag NAME
#       --parent ses_…       (기본: 내 세션)          --dry-run (프롬프트만 출력)
#   swarm.sh status <tag> [--parent ses_…]              워커별 상태 + 마지막 실행 결과 (failed = 재스폰 대상)
# chunks.txt: 한 줄에 "제목 :: 담당 내용". '# 으로 시작하는 줄은 무시.
# 워커 프롬프트 템플릿은 아래 PROMPT. 배경은 한 줄로 — 워커는 새 컨텍스트라 이 줄이 전부다.
set -euo pipefail
T="$(cd "$(dirname "$0")" && pwd)/team.sh"   # team.sh 가 OC_BIN(opencode 절대경로)을 해소한다
OC_BIN="${OC_BIN:-$(command -v opencode || true)}"
[ -n "$OC_BIN" ] || for c in "$HOME/.opencode/bin/opencode" "$HOME/.local/bin/opencode" /usr/local/bin/opencode; do
  [ -x "$c" ] && OC_BIN="$c" && break
done
export OC_BIN
usage() { sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 1; }
err() { echo "[swarm.sh] $*" >&2; exit 1; }
[ $# -ge 1 ] || usage
CMD="$1"; shift

MODELS=(); AGENT=general; BG=""; METHOD=""; CAP=15; VERDICT=0; TAG=""; PARENT="${OPENCODE_SESSION_ID:-}"; DRY=0; FILE=""
parse() {  # parse <파일필수여부> "$@"
  while [ $# -gt 0 ]; do
    case "$1" in
      --models) IFS=, read -r -a MODELS <<<"$2"; shift 2;;
      --agent) AGENT="$2"; shift 2;;
      --background) BG="$2"; shift 2;;
      --method) METHOD="$2"; shift 2;;
      --cap) CAP="$2"; shift 2;;
      --verdict) VERDICT=1; shift;;
      --tag) TAG="$2"; shift 2;;
      --parent) PARENT="$2"; shift 2;;
      --dry-run) DRY=1; shift;;
      -*) err "unknown flag $1";;
      *) FILE="$1"; shift;;
    esac
  done
}
# 기본 프리셋(스킬 지정). 이름에 flash 가 들었다고 자동 고르지 않는다 — 유료 provider 가 섞인다(실측 14개).
PRESETS="vibe-proxy/deepseek-v4-1-flash-1017,vibe-proxy/zai-glm-5-3-flash"
all_models() { "${OC_BIN:-opencode}" models 2>/dev/null | grep -v '^$' || true; }
preset_models() {  # 프리셋 중 실제 존재하는 것만
  local all; all="$(all_models)"; local out=()
  for m in ${PRESETS//,/ }; do grep -qxF -- "$m" <<<"$all" && out+=("$m"); done
  printf '%s\n' "${out[@]:-}"
}

case "$CMD" in
  models)
    all="$(all_models)"; [ -n "$all" ] || err "opencode models 실패"
    echo "프리셋(기본):"; preset_models | sed 's/^/  /'
    echo "무료 라우터(cost 0):"
    grep -xF -- "opencode/big-pickle" <<<"$all" | sed 's/^/  /' || true
    echo "이름에 deepseek|flash 가 든 후보(유료 provider 포함 — --models 로 확인 후 지정):"
    grep -E -i 'deepseek|flash' <<<"$all" | sed 's/^/  /' ;;
  spawn)
    parse "$@"
    [ -n "$FILE" ] && [ -f "$FILE" ] || err "usage: swarm.sh spawn <chunks.txt> [...]"
    [ -n "$PARENT" ] || err "세션 안에서 실행하세요(OPENCODE_SESSION_ID) 또는 --parent 지정"
    [ -n "$TAG" ] || TAG="s$(date +%m%d_%H%M%S)"
    [[ "$TAG" =~ ^[A-Za-z0-9_]+$ ]] || err "--tag 는 영문·숫자·_ 만: $TAG"
    [ ${#MODELS[@]} -gt 0 ] || while IFS= read -r m; do [ -n "$m" ] && MODELS+=("$m"); done <<<"$(preset_models)"
    [ ${#MODELS[@]} -gt 0 ] || err "프리셋 모델(${PRESETS}) 이 없다 — swarm.sh models 로 확인 후 --models 지정"
    # 청크: 비어 있지 않고 # 으로 시작하지 않는 줄
    CHUNKS=(); while IFS= read -r line; do
      [[ "$line" =~ ^[[:space:]]*$ ]] || [[ "$line" =~ ^[[:space:]]*# ]] && continue
      CHUNKS+=("$line")
    done < <(tr -d '\r' <"$FILE")
    [ ${#CHUNKS[@]} -ge 1 ] || err "chunks 파일에 청크가 없습니다: $FILE"
    PROMPT_HEAD='병렬 스웜의 팀원 중 한 명입니다. 당신의 결과는 전체의 일부다.'
    for k in "${!CHUNKS[@]}"; do
      n=$((k+1)); line="${CHUNKS[$k]}"
      if [[ "$line" == *" :: "* ]]; then title="${line%% :: *}"; body="${line#* :: }"; else title="${line:0:30}"; body="$line"; fi
      m="${MODELS[$((k % ${#MODELS[@]}))]}"; id="ses_swarm_${TAG}_${n}"
      P="$PROMPT_HEAD
담당: $title — $body"
      [ -z "$BG" ] || P="$P
배경: $BG"
      [ -z "$METHOD" ] || P="$P
방법: $METHOD"
      P="$P
출력은 ${CAP}줄 이내 불릿 요약만. 증거 1개 이상 덧붙일 것(웹조사=출처 URL, 로컬=명령 출력 스니펫). 시크릿은 마스킹."
      [ $VERDICT = 0 ] || P="$P 정상/이상 판정을 명시할 것."
      if [ $DRY = 1 ]; then printf -- '--- #%d %s [%s]\n%s\n\n' "$n" "$title" "$m" "$P"; continue; fi
      "$T" new "[$TAG] #$n $title" --parent "$PARENT" --model "$m" --agent "$AGENT" --id "$id" >/dev/null
      "$T" send "$id" "$P" --id "msg_swarm_${TAG}_${n}" >/dev/null
      printf '%-3s %-32s %-34s %s\n' "#$n" "$id" "$m" "$title"
    done
    [ $DRY = 1 ] || echo "spawned ${#CHUNKS[@]} workers (tag=$TAG). 결과는 각 워커가 끝날 때마다 자동 도착. 상태: swarm.sh status $TAG" >&2
    ;;
  status)
    parse "$@"
    TAG="${TAG:-$FILE}"; [ -n "$TAG" ] || err "usage: swarm.sh status <tag> [--parent ses_…]"
    [ -n "$PARENT" ] || err "세션 안에서 실행하세요 또는 --parent 지정"
    "$T" ls --parent "$PARENT" --search "[$TAG] #" --limit 100 | sort | while read -r id st rest; do
      [ -n "$id" ] || continue
      last="$("$T" info "$id" 2>/dev/null | awk -F': ' '/^last run/{sub(/ +$/,"",$2); print $2}')"
      printf '%-32s %-8s %s\n' "$id" "$st" "${last:-(아직 실행 결과 없음)}"
    done
    ;;
  *) usage;;
esac
