#!/usr/bin/env bash

usage() {
  cat <<'EOF'
usage:
  swarm-dash.sh plan <work_dir> <tag> <parent> <N> <label> <titles.txt>   swarm.sh spawn --dash 의 대시보드 조각: plan.json(mode=swarm, 노드 1 = 태그) + w/<tag>.<n>.title.
                                                                          같은 work_dir 의 옛 조각·done·갱신기를 지우고 시작한다
  swarm-dash.sh refresh <work_dir>                                       1.5초마다 team.sh ls --parent <parent> --search "[<tag>] #" 로 워커(세션 id = ses_swarm_<tag>_<n>)를
                                                                          w/<tag>.<n>.st|sid|model|title|t0|ms|tok 에 옮긴다. t0 = 세션 생성 시각, ms = 종료-생성(ms).
                                                                          idle 이 된 세션은 team.sh info 를 한 번 불러 done/failed 로 확정. spawn 이 끝난 뒤 4회 연속 실행 중인 워커가 없으면
                                                                          남은 워커는 failed 로 확정. 다 끝나면 done 기록 + dashboard.html 스냅샷을 남기고 종료(최대 12h)
EOF
  exit 1
}
set -euo pipefail
SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
T="$SELF_DIR/team.sh"
DASH_SH="$SELF_DIR/dash.sh"
. "$SELF_DIR/json.sh"
[ $# -ge 2 ] || usage
CMD="$1"; W="${2%/}"; shift 2
case "$CMD" in plan|refresh) ;; *) usage;; esac

err() { echo "[swarm-dash.sh] $*" >&2; exit 1; }
alive() { [ -n "${1:-}" ] && kill -0 "$1" 2>/dev/null; }
uint() { case "${1:-}" in ''|*[!0-9]*) return 1;; *) return 0;; esac; }
pid_of() { head -n 1 "$1" 2>/dev/null | tr -dc '0-9' || true; }
ses_time() { timeout "${TEAM_TIMEOUT:-30}" "${OC_BIN:-opencode}" api session.get --param "sessionID=$1" 2>/dev/null | jget ".data.time.$2" 2>/dev/null | tr -dc '0-9' || true; }
last_run() { awk -F': ' '/^last run/{sub(/[ \t]+$/, "", $2); print $2}' <<<"$1"; }
tokens_of() { sed -n 's/^tokens : //p' <<<"$1" | jtable 2>/dev/null | awk -F'\t' '$2 == "number" { s += $3 } END { printf "%d", s + 0 }' || printf '0'; }

case "$CMD" in
  plan)
    [ $# -eq 5 ] || usage
    TAG="$1"; PARENT="$2"; N="$3"; LABEL="$4"; TITLES="$5"
    [[ "$TAG" =~ ^[A-Za-z0-9_]+$ ]] || err "tag 는 영문·숫자·_ 만: $TAG"
    uint "$N" && [ "$N" -ge 1 ] || err "N 이 정수가 아님: $N"
    old="$(pid_of "$W/graph.pid")"
    if alive "$old" && grep -qa "swarm-dash.sh" "/proc/$old/cmdline" 2>/dev/null; then kill "$old" 2>/dev/null || true; fi
    mkdir -p "$W/items/$TAG" || { echo "[swarm-dash.sh] 작업 디렉터리를 만들 수 없음: $W" >&2; exit 1; }
    rm -rf "$W/w"
    mkdir -p "$W/w"
    rm -f "$W/done" "$W/graph.pid" "$W/dashboard.html" "$W/spawn.done"
    nd="$(jobj "id=$TAG" "op=swarm" "label=$LABEL" "inputs=$JMARK[]" "items=$JMARK$N")"
    jobj "run=$TAG" "spec=swarm" "started=$JMARK$(date +%s)" "mode=swarm" "parent=$PARENT" "nodes=$JMARK[$nd]" > "$W/plan.json"
    n=1
    while IFS= read -r line || [ -n "$line" ]; do
      [ "$n" -le "$N" ] || break
      printf '%s\n' "$line" > "$W/w/$TAG.$n.title"
      n=$((n + 1))
    done < "$TITLES"
    ;;
  refresh)
    [ $# -eq 0 ] || usage
    [ -f "$W/plan.json" ] || err "plan.json 없음: $W"
    TAG="$(jget '.run' < "$W/plan.json")"
    PARENT="$(jget '.parent' < "$W/plan.json")"
    N="$(jget '.nodes[0].items' < "$W/plan.json" 2>/dev/null | tr -dc '0-9' || true)"
    [[ "$TAG" =~ ^[A-Za-z0-9_]+$ ]] && [ -n "$PARENT" ] && uint "$N" && [ "$N" -ge 1 ] || err "plan.json 이 swarm 모드가 아님: $W"
    printf '%s' "$$" > "$W/graph.pid"
    deadline=$(( $(date +%s) + 43200 ))
    stall=0
    while :; do
      term=0
      run=0
      now="$(date +%s)"
      while IFS=' ' read -r id st model rest; do
        [[ "$id" == "ses_swarm_${TAG}_"* ]] || continue
        n="${id##*_}"
        uint "$n" && [ "$n" -ge 1 ] && [ "$n" -le "$N" ] || continue
        base="$W/w/$TAG.$n"
        cur="$(head -n 1 "$base.st" 2>/dev/null || true)"
        case "$cur" in done|failed) term=$((term + 1)); continue;; esac
        if [ ! -f "$base.t0" ]; then
          c="$(ses_time "$id" created)"
          uint "$c" || c=$(( now * 1000 ))
          printf '%s' "$(( c / 1000 ))" > "$base.t0"
        fi
        printf '%s' "$id" > "$base.sid"
        printf '%s' "$model" > "$base.model"
        case "$rest" in *"] #$n "*) [ -s "$base.title" ] || printf '%s' "${rest#*] #$n }" > "$base.title";; esac
        if [ "$st" = running ]; then printf 'running' > "$base.st"; run=$((run + 1)); continue; fi
        if [ "$st" != idle ]; then [ -n "$cur" ] || printf 'running' > "$base.st"; continue; fi
        info="$(timeout "${TEAM_TIMEOUT:-30}" "$T" info "$id" 2>/dev/null || true)"
        last="$(last_run "$info")"
        case "$last" in
          succeeded*|failed*|interrupted*) ;;
          *) [ -n "$cur" ] || printf 'pending' > "$base.st"; continue;;
        esac
        c="$(head -n 1 "$base.t0" 2>/dev/null | tr -dc '0-9' || true)"
        u="$(ses_time "$id" updated)"
        uint "$u" || u=$(( now * 1000 ))
        ms=$(( u - ${c:-$(( now * 1000 ))} * 1000 ))
        [ "$ms" -ge 1000 ] || ms=1000
        printf '%s' "$ms" > "$base.ms"
        case "$last" in
          succeeded*)
            printf 'done' > "$base.st"
            printf '%s' "$(tokens_of "$info")" > "$base.tok"
            term=$((term + 1)) ;;
          *)
            printf 'failed' > "$base.st"
            term=$((term + 1)) ;;
        esac
      done < <(timeout 40 "$T" ls --parent "$PARENT" --search "[$TAG] #" --limit 1000 2>/dev/null || true)
      if [ "$term" -ge "$N" ]; then break; fi
      if [ "$run" -gt 0 ]; then stall=0
      elif [ -f "$W/spawn.done" ] || ! alive "$(pid_of "$W/spawn.pid")"; then stall=$((stall + 1))
      fi
      if [ "$stall" -ge 4 ] || [ "$(date +%s)" -ge "$deadline" ]; then
        for k in $(seq 1 "$N"); do
          b="$W/w/$TAG.$k"
          case "$(head -n 1 "$b.st" 2>/dev/null || true)" in done|failed) continue;; esac
          printf 'failed' > "$b.st"
          if [ -f "$b.t0" ]; then c="$(head -n 1 "$b.t0" | tr -dc '0-9')"; printf '%s' "$(( ( $(date +%s) - c ) * 1000 ))" > "$b.ms"; fi
        done
        break
      fi
      sleep 1.5
    done
    d=0
    f=0
    tk=0
    end=0
    for k in $(seq 1 "$N"); do
      b="$W/w/$TAG.$k"
      case "$(head -n 1 "$b.st" 2>/dev/null || true)" in done) d=$((d + 1));; failed) f=$((f + 1));; esac
      v="$(head -n 1 "$b.tok" 2>/dev/null | tr -dc '0-9' || true)"
      tk=$((tk + ${v:-0}))
      c="$(head -n 1 "$b.t0" 2>/dev/null | tr -dc '0-9' || true)"
      v="$(head -n 1 "$b.ms" 2>/dev/null | tr -dc '0-9' || true)"
      if uint "$c" && uint "$v"; then e=$(( c + v / 1000 )); [ "$e" -gt "$end" ] && end="$e"; fi
    done
    if [ "$f" -eq 0 ]; then s=done; else s=failed; fi
    started="$(jget '.started' < "$W/plan.json" 2>/dev/null | tr -dc '0-9' || true)"
    dur=0
    if uint "$started" && [ "$end" -gt "$started" ]; then dur=$((end - started)); fi
    printf '%s\t%s\t%s\t%s\t%s\n' "$s" "$d" "$tk" "$f" "$dur" > "$W/done"
    bash "$DASH_SH" snapshot "$W" --ui swarm-dash.html >/dev/null 2>&1 || true
    ;;
esac
