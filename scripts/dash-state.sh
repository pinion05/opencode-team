#!/usr/bin/env bash
usage() {
  cat <<'EOF'
  graph.sh --dash 가 작업 디렉터리에 남긴 산편 조각을 읽어 대시보드 상태(state)를 stdout 한 줄로 조립한다.
usage:
  dash-state.sh state <work_dir>    현재 상태 JSON 한 줄(읽기 전용·부작용 없음). plan.json 이 없거나 못 읽으면 status=waiting
산편 조각: plan.json(run/spec/started/nodes[{id,op,label,inputs,items}]) · items/<id>/<k> · w/<id>.<k>.<sid|st|model|ms|tok> · w/<id>.skip · w/<id>.total · done(한 줄 TSV: status\tcalls\ttokens\tfailed)
status: pending | running | done | failed | skipped. workers[].status: running | done | failed. run.status: running | done | failed | waiting
EOF
  exit 1
}
set -euo pipefail
[ $# -ge 1 ] || usage
CMD="$1"; shift
case "$CMD" in state) ;; --help|-h) usage;; *) echo "[dash-state.sh] 알 수 없는 명령: $CMD (state)" >&2; exit 1;; esac
if [ $# -ne 1 ] || [ -z "$1" ]; then usage; fi
W="${1%/}"
if [ -z "$W" ]; then W="/"; fi
SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$SELF_DIR/json.sh"
shopt -s nullglob

int0() {
  local v="${1:-}"
  v="${v#"${v%%[!0]*}"}"
  if [ -z "$v" ]; then v=0; fi
  case "$v" in *[!0-9]*) printf '0';; *) printf '%s' "$v";; esac
}
rd() {
  local v=""
  if [ -f "$1" ]; then v="$(head -c 200 "$1" 2>/dev/null | head -n 1 | tr -d '\000' | tr -d '\r' | sed 's/[[:space:]]*$//')"; fi
  printf '%s' "$v"
}
items_c() {
  local d="$W/items/$1" n=0 f
  if [ -d "$d" ]; then for f in "$d"/*; do if [ -f "$f" ]; then n=$((n + 1)); fi; done; fi
  printf '%s' "$n"
}
in_items() {
  local n=0 f
  n="$(items_c "$1")"
  if [ "$n" -eq 0 ] && [ -d "$W/out/$1" ]; then for f in "$W/out/$1"/*.txt; do if [ -f "$f" ]; then n=$((n + 1)); fi; done; fi
  printf '%s' "$n"
}
PLAN_AWK='
BEGIN {
    run = sval(jc1(ROOT, "run"), ""); spec = sval(jc1(ROOT, "spec"), ""); started = sval(jc1(ROOT, "started"), "0"); mode = sval(jc1(ROOT, "mode"), "")
    ns = jc1(ROOT, "nodes"); n = (ns >= 0 && NT[ns] == "array") ? NN[ns] : 0
    us = "\037"
    printf "%s%s%s%s%s%s%d%s%s\n", run, us, spec, us, started, us, n, us, mode
    for (i = 1; i <= n; i++) {
        nd = NC[ns, i]; ins = ""; ii = jc1(nd, "inputs")
        if (ii >= 0 && NT[ii] == "array") for (j = 1; j <= NN[ii]; j++) ins = ins (j > 1 ? "," : "") sval(NC[ii, j], "")
        printf "%s%s%s%s%s%s%s%s%d\n", sval(jc1(nd, "id"), ""), us, sval(jc1(nd, "op"), ""), us, sval(jc1(nd, "label"), ""), us, ins, us, sval(jc1(nd, "items"), "0") + 0
    }
}'

waiting() {
  printf '{"run":"","spec":"","status":"waiting","started":0,"updated":%d,"elapsed_s":0,"nodes":[],"totals":{"calls":0,"tokens":0,"failed":0,"done":0,"running":0,"pending":0}}\n' "$(date +%s)"
  exit 0
}

NOW="$(date +%s)"
if [ ! -f "$W/plan.json" ]; then waiting; fi
P="$W/plan.json"
PLAN_DUMP="$(jrun "$PLAN_AWK" < "$P" 2>/dev/null)" || waiting
[ -n "$PLAN_DUMP" ] || waiting
PLAN_HDR="${PLAN_DUMP%%$'\n'*}"
PLAN_ROWS="${PLAN_DUMP#*$'\n'}"
US=$'\x1f'
IFS="$US" read -r R_RUN R_SPEC R_START NN R_MODE <<< "$PLAN_HDR"
R_START="$(int0 "$R_START")"
NN="$(int0 "$NN")"
ELAPSED=0
if [ "$R_START" -gt 0 ] && [ "$NOW" -ge "$R_START" ]; then ELAPSED=$((NOW - R_START)); fi
if [ "$NN" -eq 0 ]; then waiting; fi

TMPF="$(mktemp "${TMPDIR:-/tmp}/dash-state.XXXXXX")" || exit 1
trap 'rm -f "$TMPF" "$TMPF.w" "$TMPF.n"' EXIT
: > "$TMPF.w"
: > "$TMPF.n"

declare -A F_ST=() F_MS=() F_TOK=() F_SID=() F_MODEL=() F_TOTAL=() F_TITLE=() F_T0=()
F_SKIP=""
if [ -d "$W/w" ]; then
  while IFS=$'\t' read -r fid fk fext fval; do
    [ -n "$fid" ] || continue
    case "$fk.$fext" in
      *.total) F_TOTAL["$fid"]="$fval" ;;
      *.skip) F_SKIP="$F_SKIP $fid" ;;
      *.st) F_ST["$fid.$fk"]="$fval" ;;
      *.ms) F_MS["$fid.$fk"]="$fval" ;;
      *.tok) F_TOK["$fid.$fk"]="$fval" ;;
      *.sid) F_SID["$fid.$fk"]="$fval" ;;
      *.model) F_MODEL["$fid.$fk"]="$fval" ;;
      *.title) F_TITLE["$fid.$fk"]="$fval" ;;
      *.t0) F_T0["$fid.$fk"]="$fval" ;;
    esac
  done < <(cd "$W/w" 2>/dev/null && ls -1 | LC_ALL=C awk '
    { n = split($0, p, "."); if (n < 2) next; id = p[1]; k = p[2]; ext = (n >= 3) ? p[3] : p[2]; line = ""
      if ((getline line < $0) > 0) close($0)
      sub(/\r$/, "", line); printf "%s\t%s\t%s\t%s\n", id, k, ext, line }')
fi
[ -n "$F_SKIP" ] || F_SKIP=" "

dir_file_count() { local d="$1" n=0; if [ -d "$d" ]; then n="$(find "$d" -maxdepth 1 -type f 2>/dev/null | wc -l | tr -d '[:space:]')"; fi; printf '%s' "${n:-0}"; }
in_items() { local n; n="$(dir_file_count "$W/items/$1")"; if [ "$n" -eq 0 ]; then n="$(dir_file_count "$W/out/$1")"; fi; printf '%s' "$n"; }

T_CALLS=0; T_TOK=0; T_FAIL=0; T_SLOT=0; T_RUN=0
f=0
while IFS="$US" read -r NID NOP NLAB NINS_RAW NIT_RAW; do
  [ -n "$NID" ] || { f=$((f + 1)); continue; }
  NINS=""
  if [ -n "$NINS_RAW" ]; then NINS="\"${NINS_RAW//,/\",\"}\""; fi
  INS="$NINS"
  NW=0; ND=0; NR=0; NX=0; NC=0; NI=0; NS=pending
  case "$NOP" in
    split|lines|file)
      NIT="$(dir_file_count "$W/items/$NID")"
      if [ "$NIT" -gt 0 ]; then NS=done; else NS=pending; fi
      printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$NID" "$NOP" "$NLAB" "$INS" "$NIT" "$NS" >> "$TMPF.n"
      f=$((f + 1)); continue ;;
    map|reduce|swarm)
      OBS=0
      g=1
      while [ -n "${F_ST[$NID.$g]:-}" ] || [ -n "${F_SID[$NID.$g]:-}" ] || [ -n "${F_MODEL[$NID.$g]:-}" ]; do OBS=$((OBS + 1)); g=$((g + 1)); done
      SLOT="$(int0 "${F_TOTAL[$NID]:-}")"
      if [ "$NOP" = swarm ]; then SLOT="$(int0 "$NIT_RAW")"
      elif [ "$SLOT" -eq 0 ]; then
        ni=0
        if [ -n "$NINS_RAW" ]; then
          IFS=, read -r -a cins <<< "$NINS_RAW"
          for c in ${cins[@]+"${cins[@]}"}; do ni=$((ni + $(in_items "$c"))); done
        fi
        if [ "$NOP" = reduce ]; then SLOT="1"; else SLOT="$ni"; fi
      fi
      NI="$SLOT"
      if [ "$OBS" -gt "$NI" ]; then NI="$OBS"; fi
      k=1
      while [ "$k" -le "$NI" ]; do
        ks="${F_ST[$NID.$k]:-}"
        if [ -z "$ks" ]; then if [ -n "${F_SID[$NID.$k]:-}" ] || [ -n "${F_MODEL[$NID.$k]:-}" ]; then ks=running; fi; fi
        if [ -n "$ks" ]; then
          NW=$((NW + 1))
          km="${F_MS[$NID.$k]:-}"; kt="${F_TOK[$NID.$k]:-}"; kid="${F_SID[$NID.$k]:-}"; kmd="${F_MODEL[$NID.$k]:-}"
          ktl="${F_TITLE[$NID.$k]:-}"; kt0="$(int0 "${F_T0[$NID.$k]:-}")"
          case "$ks" in
            done) ND=$((ND + 1)); NC=$((NC + $(int0 "$kt"))) ;;
            running) NR=$((NR + 1)) ;;
            failed) NX=$((NX + 1)) ;;
            pending) ;;
            *) ks=running; NR=$((NR + 1)) ;;
          esac
          printf '%d\t%s\t%s\t%s\t%s\t%s\t%s\n' "$k" "$kid" "$ks" "$km" "$kmd" "$ktl" "$kt0" >> "$TMPF.w"
        fi
        k=$((k + 1))
      done
      if [[ " $F_SKIP " == *" $NID "* ]]; then NS=skipped
      elif [ "$NI" -eq 0 ]; then NS=pending
      elif [ "$NX" -gt 0 ]; then NS=failed
      elif [ "$NR" -gt 0 ]; then NS=running
      elif [ "$NW" -eq 0 ]; then if [ "$OBS" -gt 0 ]; then NS=running; elif [ -n "$SLOT" ] && [ "$SLOT" -gt 0 ] && [ -f "$W/graph.pid" ]; then NS=running; else NS=pending; fi
      elif [ "$ND" -ge "$NI" ]; then NS=done
      else NS=running; fi ;;
    *) NIT=0; NS=pending ;;
  esac
  T_CALLS=$((T_CALLS + ND)); T_TOK=$((T_TOK + NC)); T_FAIL=$((T_FAIL + NX)); T_RUN=$((T_RUN + NR)); T_SLOT=$((T_SLOT + NI))
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$NID" "$NOP" "$NLAB" "$INS" "${NI:-0}" "$NS" >> "$TMPF.n"
  f=$((f + 1))
done <<< "$PLAN_ROWS"
DONE_L="$(rd "$W/done")"
DONE_ST="$(printf '%s' "$DONE_L" | cut -f1)"
case "$DONE_ST" in done|failed|running) RUNS="$DONE_ST";; *) RUNS=running;; esac
R_DUR="$(printf '%s' "$DONE_L" | cut -f5 | tr -dc '0-9')"
case "$R_DUR" in ''|*[!0-9]*) R_DUR=0;; esac
if [ "$R_DUR" -gt 0 ]; then ELAPSED="$R_DUR"; fi

STATE="$(awk -F'\t' \
  -v run="$R_RUN" -v spec="$R_SPEC" -v st="$RUNS" -v started="$R_START" -v now="$NOW" -v el="$ELAPSED" -v mode="$R_MODE" \
  -v calls="$T_CALLS" -v tokens="$T_TOK" -v failed="$T_FAIL" -v running="$T_RUN" \
  -v nodes="$TMPF.n" -v wrk="$TMPF.w" \
  -v slots="$T_SLOT" '
function jesc(s,  i, c, out) {
  out = ""
  for (i = 1; i <= length(s); i++) {
    c = substr(s, i, 1)
    if (c == "\\") out = out "\\\\"
    else if (c == "\"") out = out "\\\""
    else if (c == "\t") out = out "\\t"
    else if (c == "\r") out = out "\\r"
    else out = out c
  }
  return out
}
BEGIN {
  out = ""
  zn = 0
  while ((getline zln < nodes) > 0) { if (zln == "") continue; ZN[++zn] = zln }
  close(nodes)
  zwi = 0
  zwc = 0
  while ((getline zlw < wrk) > 0) { if (zlw == "") continue; ZW[++zwc] = zlw }
  close(wrk)
  nw = 0
  for (zi = 1; zi <= zn; zi++) {
    split(ZN[zi], zf, "\t")
    znid = zf[1]; znop = zf[2]; znlab = zf[3]; znins = zf[4]; znit = zf[5]; znst = zf[6]
    zins = "[" znins "]"
    zwstr = ""; znwk = 0; zND_W = 0; zNP_W = 0
    if (znop == "map" || znop == "reduce" || znop == "swarm") {
      zni2 = znit + 0
      while (znwk < zni2 && zwi < zwc) {
        zwi++
        split(ZW[zwi], zw, "\t")
        zkk = zw[1]; zsid = zw[2]; zwst = zw[3]; zwms = zw[4]; zwmd = zw[5]; zwtl = zw[6]; zwt0 = zw[7]
        zs = "{\"k\": " zkk ", \"session\": \"" jesc(zsid) "\", \"status\": \"" jesc(zwst) "\""
        if (zwms != "" && zwms + 0 == zwms) zs = zs ", \"ms\": " (zwms + 0)
        if (zwmd != "") zs = zs ", \"model\": \"" jesc(zwmd) "\""
        if (zwtl != "") zs = zs ", \"title\": \"" jesc(zwtl) "\""
        if (zwt0 != "" && zwt0 + 0 > 0) zs = zs ", \"t0\": " (zwt0 + 0)
        zs = zs "}"
        if (znwk == 0) zwstr = zs; else zwstr = zwstr ", " zs
        if (zwst == "done") zND_W++
        if (zwst == "running") zNP_W++
        znwk++
      }
    }
    if (zi > 1) out = out ", "
    zn_tot++
    out = out "{\"id\": \"" jesc(znid) "\", \"op\": \"" jesc(znop) "\", \"label\": \"" jesc(znlab) "\", \"inputs\": " zins ", \"items\": " (znit + 0) ", \"status\": \"" jesc(znst) "\", \"workers\": [" zwstr "]}"
  }
  printf "{\"run\": \"%s\", \"spec\": \"%s\", \"status\": \"%s\", \"started\": %d, \"updated\": %d, \"elapsed_s\": %d, ", jesc(run), jesc(spec), jesc(st), started, now, el
  if (mode != "") printf "\"mode\": \"%s\", ", jesc(mode)
  printf "\"nodes\": [%s], ", out
  zpending = slots - calls - running - failed
  if (zpending < 0) zpending = 0
  printf "\"totals\": {\"calls\": %d, \"tokens\": %d, \"failed\": %d, \"done\": %d, \"running\": %d, \"pending\": %d}}\n", calls, tokens, failed, calls, running, zpending
}')"

G_N="$(printf '%s\n' "$STATE" | jcount '.nodes' 2>/dev/null || true)"
G_C="$(printf '%s\n' "$STATE" | jget '.totals.calls' 2>/dev/null || true)"
WANT_N="$(wc -l < "$TMPF.n" | tr -d ' ')"
G_S="$(printf '%s\n' "$STATE" | jget '.totals.tokens' 2>/dev/null || true)"
G_F="$(printf '%s\n' "$STATE" | jget '.totals.failed' 2>/dev/null || true)"
if [ "$G_C" != "$T_CALLS" ] || [ "$G_N" != "$WANT_N" ] || [ "$G_S" != "$T_TOK" ] || [ "$G_F" != "$T_FAIL" ]; then
  echo "[dash-state.sh] 자기 검증 실패(calls $G_C≠$T_CALLS · nodes $G_N≠$WANT_N · tokens $G_S≠$T_TOK · failed $G_F≠$T_FAIL)" >&2; exit 1
fi
printf '%s\n' "$STATE"
