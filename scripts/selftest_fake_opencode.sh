#!/usr/bin/env bash
set -uo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/json.sh"
S="${FAKE_STATE:?FAKE_STATE 가 필요하다}"
mkdir -p "$S/sessions" "$S/prompts"
printf '%s\n' "$*" >> "$S/calls"
hit() { case ",${!1:-}," in *',*,'*|*,"$2",*) return 0 ;; esac; return 1; }
a=("$@"); args=()
for x in "${a[@]}"; do [ "$x" != --standalone ] && args+=("$x"); done
[ "${args[0]:-}" = models ] && { printf 'p/m1\np/m2\n'; exit 0; }
[ "${args[0]:-}" = api ] || { echo "HTTP 400 unknown command"; exit 1; }
op="${args[1]:-}"; declare -A P=(); body=""; i=2
while [ "$i" -lt ${#args[@]} ]; do
  case "${args[$i]}" in
    --param) k="${args[$((i + 1))]%%=*}"; P[$k]="${args[$((i + 1))]#*=}"; i=$((i + 2)) ;;
    -d) body="${args[$((i + 1))]}"; i=$((i + 2)) ;;
    *) i=$((i + 1)) ;;
  esac
done
sdir() { printf '%s/sessions/%s' "$S" "$1"; }
bval() { local v; v="$(jget "$1" 2>/dev/null <<<"$body")" || { printf 'null'; return; }; printf '%s' "$v"; }
nmsg() { [ -f "$1/msgs.jsonl" ] && wc -l <"$1/msgs.jsonl" | tr -d ' ' || echo 0; }
jsonarr() { [ -s "$1" ] || { printf '[]'; return; }; LC_ALL=C awk 'BEGIN { printf "[" } NR > 1 { printf ", " } { printf "%s", $0 } END { print "]" }' "$1"; }
session_json() {
  local d="$1" tm tk="{}"
  [ -f "$d/tokens" ] && tk="$(cat "$d/tokens")"
  tm=("created=$JMARK$(cat "$d/t_created")" "updated=$JMARK$(cat "$d/t_updated")")
  [ -f "$d/t_busy" ] && tm+=("busy=$JMARK$(cat "$d/t_busy")")
  [ -f "$d/t_idle" ] && tm+=("idle=$JMARK$(cat "$d/t_idle")")
  jobj "id=$(cat "$d/id")" "title=$JMARK$(cat "$d/title")" "parentID=$JMARK$(cat "$d/parentID")" "agent=$JMARK$(cat "$d/agent")" "model=$JMARK$(cat "$d/model")" \
       "time=$JMARK$(jobj "${tm[@]}")" "tokens=$JMARK$tk" "msgs=$JMARK$(jsonarr "$d/msgs.jsonl")" "active=$JMARK$([ "$(cat "$d/active")" = 1 ] && echo true || echo false)"
}
need_sess() { [ -d "$(sdir "${P[sessionID]:-}")" ] || { echo "HTTP 404 unknown session ${P[sessionID]:-}"; exit 1; }; }
case "$op" in
  model.list)
    c="$(grep -c '^api model.list' "$S/calls" 2>/dev/null)"; c=${c:-0}
    if [ -n "${FAKE_MODEL_LIST_EMPTY:-}" ] && { [ "$FAKE_MODEL_LIST_EMPTY" != 0 ] && [ "$c" -le "$FAKE_MODEL_LIST_EMPTY" ] || [ "$FAKE_MODEL_LIST_EMPTY" = 0 ]; }; then printf '{"data": []}\n'
    else printf '{"data": [{"providerID": "p", "id": "m1"}, {"providerID": "p", "id": "m2"}]}\n'; fi ;;
  agent.list)
    out='[{"id": "general"}, {"id": "explore"}]'; [ -z "${P[location[directory]]:-}" ] || out='[{"id": "general"}]'
    [ -z "${FAKE_AGENT_EMPTY:-}" ] || out='[]'
    if [ -n "${FAKE_AGENT_EMPTY_FIRST:-}" ]; then
      c="$(grep -c '^api agent.list' "$S/calls" 2>/dev/null)"; c=${c:-0}; [ "$c" -gt "$FAKE_AGENT_EMPTY_FIRST" ] && out='[{"id": "general"}, {"id": "explore"}]'
    fi
    printf '{"data": %s}\n' "$out" ;;
  session.create)
    id="$(bval .id)"; [ "$id" != null ] || id="ses_$(( $(ls "$S/sessions" | wc -l) + 1 ))"
    d="$(sdir "$id")"
    if [ -d "$d" ]; then printf '{"data": {"id": "%s"}}\n' "$id"; exit 0; fi
    if hit FAKE_FAIL_CREATE "$id"; then echo "HTTP 500 create boom"; exit 1; fi
    mkdir -p "$d"
    title="$(jjson .title 2>/dev/null <<<"$body")" || title=null; printf '%s' "$title" >"$d/title"
    parent="$(jjson .parentID 2>/dev/null <<<"$body")" || parent=null; printf '%s' "$parent" >"$d/parentID"
    agent="$(jjson .agent 2>/dev/null <<<"$body")" || agent=null; printf '%s' "$agent" >"$d/agent"
    model="$(jjson .model 2>/dev/null <<<"$body")" || model=null; printf '%s' "$model" >"$d/model"
    printf '%s' "$id" >"$d/id"; printf '1' >"$d/t_created"; printf '1' >"$d/t_updated"; printf '1' >"$d/active"; : >"$d/msgs.jsonl"
    if hit FAKE_STUCK "$id"; then printf '2' >"$d/t_busy"; printf '0' >"$d/active"; fi
    if hit FAKE_JOB "$id"; then printf '%s' "$(jobj "kind=shell" "id=sh_$id" "sessionID=$id" "status=running" "command=sleep 60; echo DONE")" >"$d/jobs"; fi
    printf '{"data": {"id": "%s"}}\n' "$id" ;;
  session.prompt)
    need_sess; sid="${P[sessionID]}"; d="$(sdir "$sid")"
    if hit FAKE_FAIL_SEND "$sid"; then echo "HTTP 400 prompt boom"; exit 1; fi
    if hit FAKE_HANG_SEND "$sid"; then sleep 30; fi
    if hit FAKE_QUEUE_INBOX "$sid" && [ "$(bval .delivery)" = queue ]; then
      mid="$(bval .id)"; [ "$mid" != null ] || mid="msg_q$(( $(cat "$d/inbox" 2>/dev/null | wc -l) + 1 ))"
      printf '%s\n' "$(jobj "id=$mid" "type=user" "delivery=queue" "text=$(bval .text)")" >>"$d/inbox"
      printf '{"data": {"id": "%s", "delivery": "queue"}}\n' "$mid"; exit 0
    fi
    k=$(( $(nmsg "$d") + 1 ))
    mid="$(bval .id)"; [ "$mid" != null ] || mid="msg_$((k - 1))"
    txt="$(bval .text)"; [ "$txt" != null ] || txt=""
    delivery=steer; [ "$(bval .delivery)" != queue ] || delivery=queue
    printf '%s\n' "$(jobj "id=$mid" "type=user" "text=$txt" "time=$JMARK$(jobj "created=$JMARK$k")")" >>"$d/msgs.jsonl"
    printf '%s\n%s' "$sid" "$txt" >"$S/prompts/$(printf '%06d' $(( $(ls "$S/prompts" | wc -l) + 1 )))"
    if [[ "$txt" == *"--- 항목 ---"* ]]; then
      first="$(printf '%s\n' "${txt#*--- 항목 ---}" | sed -n '/[^[:space:]]/{s/^[[:space:]]*//;p;q;}')"
      reply="ACK item: $(jobj "t=$first" | jrun 'BEGIN { print cut8(NV[jc1(ROOT, "t")], 40); exit 0 }')"
      [ -n "$first" ] || reply="ACK item: (빈 항목)"
    else
      n=0; rest="$txt"; while [[ "$rest" == *"--- 결과 "* ]]; do rest="${rest#*--- 결과 }"; n=$((n + 1)); done
      reply="ACK results=$n"
    fi
    failrun=0; hit FAKE_FAIL_RUN "$sid" && failrun=1
    [ "$failrun" = 0 ] || reply="Error: provider boom (model unavailable)"
    printf '%s\n' "$(jobj "id=a$k" "type=assistant" "content=$JMARK[$(jobj "type=text" "text=$reply")]" "time=$JMARK$(jobj "created=$JMARK$((k + 1))")")" >>"$d/msgs.jsonl"
    if hit FAKE_SAY_TO "$sid"; then printf '{"data": {"id": "%s", "delivery": "%s"}}\n' "$mid" "$delivery"; exit 0; fi
    if [ "$failrun" = 1 ]; then
      printf '%s\n' "$(jobj "id=i$k" "type=idle" "outcome=failed" "error=$JMARK$(jobj "type=ProviderError" "name=ProviderError" "data=$JMARK$(jobj "message=provider boom")")" "time=$JMARK$(jobj "created=$JMARK$((k + 3))")")" >>"$d/msgs.jsonl"
    else
      printf '%s\n' "$(jobj "id=i$k" "type=idle" "outcome=succeeded" "time=$JMARK$(jobj "created=$JMARK$((k + 2))")")" >>"$d/msgs.jsonl"
    fi
    printf '%s\n' "$(jobj "data=$JMARK$(jobj "id=$mid" "delivery=$delivery")")" ;;
  session.message.list)
    need_sess; d="$(sdir "${P[sessionID]}")"; sel=()
    if [ -n "${P[type]:-}" ]; then
      while IFS= read -r m; do [ "$(jget .type 2>/dev/null <<<"$m")" = "${P[type]}" ] && sel+=("$m"); done <"$d/msgs.jsonl"
    else mapfile -t sel <"$d/msgs.jsonl"
    fi
    lim="${P[limit]:-50}"; [ "$lim" -lt ${#sel[@]} ] && sel=("${sel[@]: -$lim}")
    out="["; for ((i = ${#sel[@]} - 1; i >= 0; i--)); do [ "$out" = "[" ] || out+=", "; out+="${sel[$i]}"; done
    printf '{"data": %s]}\n' "$out" ;;
  session.list)
    pid="${P[parentID]:-}"; [ -n "$pid" ] && [ "$pid" != null ] || pid=""
    rows=(); for p in "$S"/sessions/*; do
      [ -d "$p" ] || continue
      par="$(cat "$p/parentID")"
      if [ -z "$pid" ]; then [ "$par" = null ] || continue; else [ "$par" = "\"$pid\"" ] || continue; fi
      if [ -n "${P[search]:-}" ]; then t="$(jget . 2>/dev/null <"$p/title")"; [[ "$t" == *"${P[search]}"* ]] || continue; fi
      rows+=("$(session_json "$p")")
    done
    lim="${P[limit]:-50}"; [ "$lim" -lt ${#rows[@]} ] && rows=("${rows[@]: -$lim}")
    out="["; for r in ${rows[@]+"${rows[@]}"}; do [ "$out" = "[" ] || out+=", "; out+="$r"; done
    printf '{"data": %s]}\n' "$out" ;;
  session.get) need_sess; printf '%s\n' "$(jobj "data=$JMARK$(session_json "$(sdir "${P[sessionID]}")")")" ;;
  session.interrupt)
    need_sess; d="$(sdir "${P[sessionID]}")"; act=false; [ "$(cat "$d/active")" = 1 ] && act=true
    if [ -n "${P[wrap]:-}" ]; then printf '{"data": {"interrupted": %s}}\n' "$act"; else printf '{"interrupted": %s}\n' "$act"; fi ;;
  experimental.job.list)
    need_sess; d="$(sdir "${P[sessionID]}")"
    if [ -f "$d/jobs" ]; then printf '{"data": [%s]}\n' "$(cat "$d/jobs")"; else printf '{"data": []}\n'; fi ;;
  experimental.session.wait)
    need_sess; d="$(sdir "${P[sessionID]}")"
    if hit FAKE_WAIT_PROGRESS "${P[sessionID]}"; then printf '%s' "$(( $(cat "$d/t_updated") + 5 ))" >"$d/t_updated"; fi
    if hit FAKE_SAY_TO "${P[sessionID]}"; then sleep 30; fi
    if [ "$(cat "$d/active")" = 1 ]; then printf '0' >"$d/active"; printf '3' >"$d/t_idle"; printf '0' >"$d/t_busy"; fi
    printf '{"data": {"ok": true}}\n' ;;
  session.inbox.list)
    need_sess; d="$(sdir "${P[sessionID]}")"
    if [ -s "$d/inbox" ]; then out=""; while IFS= read -r m; do [ -n "$out" ] && out+=", "; out+="$m"; done <"$d/inbox"; printf '{"data": [%s]}\n' "$out"; else printf '{"data": []}\n'; fi ;;
  session.inbox.cancel)
    need_sess; d="$(sdir "${P[sessionID]}")"
    if [ -f "$d/inbox" ]; then grep -v "\"id\": \"${P[inboxID]}\"" "$d/inbox" >"$d/inbox.n" || true; mv "$d/inbox.n" "$d/inbox"; fi
    exit 0 ;;
  session.remove)
    sid="${P[sessionID]:-}"; rm -rf "$(sdir "$sid")"; printf '{"data": {"id": "%s"}}\n' "$sid" ;;
  *) echo "HTTP 400 unknown op $op"; exit 1 ;;
esac
