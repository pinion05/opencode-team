#!/usr/bin/env bash
# selftest_fake_opencode.sh — selftest_swarm.sh 가 OC_BIN 으로 쓰는 가짜 opencode(서버·모델 호출 없음). 상태는 FAKE_STATE 디렉터리에 파일로 둔다.
# 요청(-d 본문)은 진짜 공용 라이브러리(scripts/json.sh)로 파싱하고, 응답은 진짜 서버와 같은 모양의 JSON 이라 team.sh/swarm.sh/graph.sh 의
# 파서 경로가 그대로 돈다. 가짜라도 요청 본문을 문자열로 자르지 않는다.
# 스위치(콤마 목록, * = 전부): FAKE_FAIL_SEND(session.prompt 에러) · FAKE_FAIL_CREATE(session.create 에러) · FAKE_HANG_SEND(30s 무응답)
#   · FAKE_STUCK(로딩 교착: busy 인데 실행 에이전트 없음, #51) · FAKE_FAIL_RUN(outcome=failed) · FAKE_MODEL_LIST_EMPTY(#50) · FAKE_AGENT_EMPTY(#55) · FAKE_MODEL_LIST_EMPTY=N/FAKE_AGENT_EMPTY_FIRST=N(처음 N회만 빈 목록, #59)
# 상태: FAKE_STATE/calls(인자를 공백으로 이은 호출 로그, 플래그 제거 전 원문) · prompts/NNNNNN(1줄 = 세션 id, 2줄부터 = 본문 그대로)
#       · sessions/<sid>/{id,title,parentID,agent,model,t_created,t_updated,[t_busy],[t_idle],active,msgs.jsonl(한 줄 = 메시지 JSON)}
# 워커는 받은 내용을 곧바로 요약해 답하고 끝난다(동기 실행 흉내): "--- 항목 ---" → "ACK item: <첫 줄>", 아니면 "ACK results=<'--- 결과 ' 개수>".
set -uo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/json.sh"
S="${FAKE_STATE:?FAKE_STATE 가 필요하다}"
mkdir -p "$S/sessions" "$S/prompts"
printf '%s\n' "$*" >> "$S/calls"
hit() { case ",${!1:-}," in *',*,'*|*,"$2",*) return 0 ;; esac; return 1; }   # hit <환경변수명> <sid>: '*' 또는 sid 가 목록에 있나
a=("$@"); args=()
for x in "${a[@]}"; do [ "$x" != --standalone ] && args+=("$x"); done   # TEAM_API_FLAGS 로 앞에 붙은 플래그(가짜는 무시)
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
bval() { local v; v="$(jget "$1" 2>/dev/null <<<"$body")" || { printf 'null'; return; }; printf '%s' "$v"; }   # 본문의 문자열 값(없으면 null)
nmsg() { [ -f "$1/msgs.jsonl" ] && wc -l <"$1/msgs.jsonl" | tr -d ' ' || echo 0; }
jsonarr() { [ -s "$1" ] || { printf '[]'; return; }; LC_ALL=C awk 'BEGIN { printf "[" } NR > 1 { printf ", " } { printf "%s", $0 } END { print "]" }' "$1"; }
# 세션 객체(진짜 session.get/list 의 data 원소 모양)
session_json() {
  local d="$1" tm   # local 한 문장에서는 뒤 인자가 앞 인자의 값을 못 본다 — 나눠서 대입한다
  tm=("created=$JMARK$(cat "$d/t_created")" "updated=$JMARK$(cat "$d/t_updated")")
  [ -f "$d/t_busy" ] && tm+=("busy=$JMARK$(cat "$d/t_busy")")
  [ -f "$d/t_idle" ] && tm+=("idle=$JMARK$(cat "$d/t_idle")")
  jobj "id=$(cat "$d/id")" "title=$JMARK$(cat "$d/title")" "parentID=$JMARK$(cat "$d/parentID")" "agent=$JMARK$(cat "$d/agent")" "model=$JMARK$(cat "$d/model")" \
       "time=$JMARK$(jobj "${tm[@]}")" "tokens=$JMARK{}" "msgs=$JMARK$(jsonarr "$d/msgs.jsonl")" "active=$JMARK$([ "$(cat "$d/active")" = 1 ] && echo true || echo false)"
}
need_sess() { [ -d "$(sdir "${P[sessionID]:-}")" ] || { echo "HTTP 404 unknown session ${P[sessionID]:-}"; exit 1; }; }
case "$op" in
  model.list)
    # FAKE_MODEL_LIST_EMPTY=N: 처음 N회만 빈 목록(기동 직후 잠깐 비는 구간, #59). 호출 횟수는 calls 로 센다.
    c="$(grep -c '^api model.list' "$S/calls" 2>/dev/null)"; c=${c:-0}
    if [ -n "${FAKE_MODEL_LIST_EMPTY:-}" ] && { [ "$FAKE_MODEL_LIST_EMPTY" != 0 ] && [ "$c" -le "$FAKE_MODEL_LIST_EMPTY" ] || [ "$FAKE_MODEL_LIST_EMPTY" = 0 ]; }; then printf '{"data": []}\n'
    else printf '{"data": [{"providerID": "p", "id": "m1"}, {"providerID": "p", "id": "m2"}]}\n'; fi ;;
  agent.list)
    # 서버 로케이션처럼: 파라미터가 있으면 그 디렉터리에만 에이전트가 있다(없으면 빈 목록 — cwd 스코프, 이슈 #50)
    out='[{"id": "general"}, {"id": "explore"}]'; [ -z "${P[location[directory]]:-}" ] || out='[{"id": "general"}]'
    [ -z "${FAKE_AGENT_EMPTY:-}" ] || out='[]'   # --standalone 서버처럼 항상 0개(#55)
    if [ -n "${FAKE_AGENT_EMPTY_FIRST:-}" ]; then   # 처음 N회만 빈 목록(기동 직후, #59)
      c="$(grep -c '^api agent.list' "$S/calls" 2>/dev/null)"; c=${c:-0}; [ "$c" -gt "$FAKE_AGENT_EMPTY_FIRST" ] && out='[{"id": "general"}, {"id": "explore"}]'
    fi
    printf '{"data": %s}\n' "$out" ;;
  session.create)
    id="$(bval .id)"; [ "$id" != null ] || id="ses_$(( $(ls "$S/sessions" | wc -l) + 1 ))"
    d="$(sdir "$id")"
    if [ -d "$d" ]; then printf '{"data": {"id": "%s"}}\n' "$id"; exit 0; fi   # 진짜 서버처럼 멱등 — 이미 있으면 그대로 반환
    if hit FAKE_FAIL_CREATE "$id"; then echo "HTTP 500 create boom"; exit 1; fi
    mkdir -p "$d"
    title="$(jjson .title 2>/dev/null <<<"$body")" || title=null; printf '%s' "$title" >"$d/title"
    parent="$(jjson .parentID 2>/dev/null <<<"$body")" || parent=null; printf '%s' "$parent" >"$d/parentID"
    agent="$(jjson .agent 2>/dev/null <<<"$body")" || agent=null; printf '%s' "$agent" >"$d/agent"
    model="$(jjson .model 2>/dev/null <<<"$body")" || model=null; printf '%s' "$model" >"$d/model"
    printf '%s' "$id" >"$d/id"; printf '1' >"$d/t_created"; printf '1' >"$d/t_updated"; printf '1' >"$d/active"; : >"$d/msgs.jsonl"
    if hit FAKE_STUCK "$id"; then printf '2' >"$d/t_busy"; printf '0' >"$d/active"; fi   # 로딩 교착: busy 만 있고 실행 에이전트 없음(interrupt 대상 없음, #51)
    printf '{"data": {"id": "%s"}}\n' "$id" ;;
  session.prompt)
    need_sess; sid="${P[sessionID]}"; d="$(sdir "$sid")"
    if hit FAKE_FAIL_SEND "$sid"; then echo "HTTP 400 prompt boom"; exit 1; fi
    if hit FAKE_HANG_SEND "$sid"; then sleep 30; fi
    k=$(( $(nmsg "$d") + 1 ))
    mid="$(bval .id)"; [ "$mid" != null ] || mid="msg_$((k - 1))"   # 자동 id 는 추가 전 메시지 수(python 가짜와 같다)
    txt="$(bval .text)"; [ "$txt" != null ] || txt=""
    delivery=steer; [ "$(bval .delivery)" != queue ] || delivery=queue
    printf '%s\n' "$(jobj "id=$mid" "type=user" "text=$txt" "time=$JMARK$(jobj "created=$JMARK$k")")" >>"$d/msgs.jsonl"
    printf '%s\n%s' "$sid" "$txt" >"$S/prompts/$(printf '%06d' $(( $(ls "$S/prompts" | wc -l) + 1 )))"
    if [[ "$txt" == *"--- 항목 ---"* ]]; then   # 첫 줄(공백 제거) 40자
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
    lim="${P[limit]:-50}"; [ "$lim" -lt ${#sel[@]} ] && sel=("${sel[@]: -$lim}")   # ms[-limit:]
    out="["; for ((i = ${#sel[@]} - 1; i >= 0; i--)); do [ "$out" = "[" ] || out+=", "; out+="${sel[$i]}"; done   # 최신순(서버와 같이 뒤집힘)
    printf '{"data": %s]}\n' "$out" ;;
  session.list)
    pid="${P[parentID]:-}"; [ -n "$pid" ] && [ "$pid" != null ] || pid=""
    out="["; for p in "$S"/sessions/*; do
      [ -d "$p" ] || continue
      par="$(cat "$p/parentID")"
      if [ -z "$pid" ]; then [ "$par" = null ] || continue; else [ "$par" = "\"$pid\"" ] || continue; fi   # parentID 없음 = 루트
      if [ -n "${P[search]:-}" ]; then t="$(jget . 2>/dev/null <"$p/title")"; [[ "$t" == *"${P[search]}"* ]] || continue; fi   # title 파일은 JSON 문자열 리터럴 — 루트 값을 디코딩해 비교
      [ "$out" = "[" ] || out+=", "; out+="$(session_json "$p")"
    done
    printf '{"data": %s]}\n' "$out" ;;
  session.get) need_sess; printf '%s\n' "$(jobj "data=$JMARK$(session_json "$(sdir "${P[sessionID]}")")")" ;;
  session.interrupt)
    need_sess; d="$(sdir "${P[sessionID]}")"; act=false; [ "$(cat "$d/active")" = 1 ] && act=true
    if [ -n "${P[wrap]:-}" ]; then printf '{"data": {"interrupted": %s}}\n' "$act"; else printf '{"interrupted": %s}\n' "$act"; fi ;;   # 평면 응답(실서버 2.4.3)
  experimental.session.wait)
    need_sess; d="$(sdir "${P[sessionID]}")"
    if [ "$(cat "$d/active")" = 1 ]; then printf '0' >"$d/active"; printf '3' >"$d/t_idle"; printf '0' >"$d/t_busy"; fi
    printf '{"data": {"ok": true}}\n' ;;
  session.remove)
    sid="${P[sessionID]:-}"; rm -rf "$(sdir "$sid")"; printf '{"data": {"id": "%s"}}\n' "$sid" ;;
  *) echo "HTTP 400 unknown op $op"; exit 1 ;;
esac
