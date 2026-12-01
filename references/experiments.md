# 실험 기록 — opencode-team

환경: OpenCode v2.4.3 (Linux, `opencode serve --service` 백그라운드 서버), 2026-12-01.
부모 세션(오케스트레이터)에서 직접 실행. 각 항목은 "무엇을 했나 → 무엇을 봤나".

## E1. API 로 루트 세션 만들고 대화

```
opencode api session.create -d '{"title":"…","agent":"general","model":{"providerID":"zai-coding-plan","id":"glm-5.3-flash"}}'
→ {"data":{"id":"ses_…","projectID":…,"agent":"general","model":{…},"time":{"created":…},"title":"…","location":{"directory":"/home/…"}}}
opencode api session.prompt --param sessionID=ses_… -d '{"text":"Reply with exactly: PING_OK …"}'
→ 0.4초 만에 {"data":{"id":"msg_…","type":"user","payload":{"text":…},"delivery":"steer"}}
opencode api experimental.session.wait --param sessionID=ses_…     → 1.3초 블록 후 반환(빈 출력)
opencode api session.message.list --param sessionID=ses_…          → assistant "PING_OK …"
```

**배움**: 전송은 큐잉 후 즉시 반환. 기다리는 건 `wait`. 읽는 건 `message.list`(assistant 는 `content[]`).

## E1b. 멱등 id · resume:false · inbox 취소

- 같은 `id`("msg_teamtest_idem_001")로 `session.prompt` 두 번 → 둘 다 같은 msg 반환, 답변 1개(IDEM_OK).
- `"resume":false` 로 전송 → `inbox.list` 에 항목 1개, `message.list` 에 답변 없음(에이전트 안 깨어남).
- `inbox.cancel` → inbox 비움.

## E1c. synthetic · CLI · command

- `session.synthetic` → 모델 답: "This notice appeared as a synthetic/system message … SYNTH_OK".
- `opencode run --session ses_… "Reply … CLI_CONTINUE_OK"` → 4초 블록 후 `CLI_CONTINUE_OK` 출력.
- `--format json` → JSONL(`step_start`, `text`, `step_finish{tokens}`).
- `opencode run -s ses_teamtest_cli_made` → 없는 id 로 **생성**됨. `opencode run --archived` 도 동작.
- `command.list` → `init`, `review`, `goal`, `automation`.

## E2. 서브에이전트 → 서브에이전트 (핵심)

`subagent` 도구로 두 자식을 띄움(같은 부모).

- **B(수신자)**: `echo $OPENCODE_SESSION_ID` + `session.get` 로 자기 id·parentID 확인 → `sleep 45` → inbox/메시지 확인 → 보고.
- **A(발신자)**: 자기 id·parentID 확인 → `session.list --param parentID=<부모>` 로 형제 2명(자기 자신 포함) 발견 →
  `opencode api session.prompt --param sessionID=<B> -d '{"text":"HELLO_FROM_A … ACK_B=received 포함"}'`
  → 즉시 `{"data":{"id":"msg_…","delivery":"steer"}}`, 직후 B 의 `inbox.list` 에 그 항목이 대기 중.

**B 의 보고(부모에게 도착)**: `INJECTED=yes`, HELLO_FROM_A 를 그대로 인용, `ACK=ACK_B=received`,
"sLEEP 가 끝난 직후 새 user 메시지로 도착", 그 후 inbox 는 비고 `message.list(type=user)` 에 일반 user 메시지로 남음.

**배움**
1. 서브에이전트는 `$OPENCODE_SESSION_ID` 로 자기를 알고, `parentID` 조회로 형제를 찾는다.
2. 실행 중인 형제에게 보낸 steer 는 **현재 도구 호출이 끝난 직후** 주입되어 같은 실행에서 처리된다.
3. B 의 최종 보고는 **B 의 부모**(오케스트레이터)에게 `<background-result>` 로 갔다. A 에게는 아무것도 안 옴.
4. 수신자에게 메시지는 평범한 user 메시지다(보낸 사람 표시 없음).

## E3. steer vs queue (바쁜 세션)

루트 세션에 `sleep 40` 지시 → 12초 뒤(실행 중) `queue` 1건 + `steer` 1건 전송.
inbox 에는 두 항목이 `queue`, `steer` 로 표시돼 대기. 메시지 타임라인(상대 시간):

```
+ 0.0s USER  P1 (sleep 지시)      → TOOL sleep 40
+43.2s USER  STEER_MSG            → 같은 실행에서 ASSIST 즉시 응답
+46.3s USER  QUEUE_MSG            → 첫 실행 종료 후 별도 실행, ASSIST 응답
+49.6s idle
```

`wait` 는 두 실행을 이어서 묶어 +49.6s 까지 한 번에 블록했다.
`session.get.time` = `{busy: 시작시각, idle: 종료시각}` → `busy > idle` 이면 실행 중.

## E4. `subagent` 도구 팔로업 = 실행 중인 자식에 합류

자식 C 를 `sleep 35` 작업으로 띄우고 10초 뒤 `subagent(sessionID: C, prompt: "STEER_FOLLOWUP…")`.
C 의 보고: "STEER_FOLLOWUP — arrived **AFTER** sleep finished … FOLLOWUP_SEEN, REPORT_C_DONE" (한 번의 background-result).

## E5. API 로 `parentID` 자식 만들기 = `subagent` 와 동일

`session.create -d '{"parentID":"<나>","title":"…","agent":"general","model":{저가 모델}}'` → `session.prompt`
→ 부모에게 `<background-result kind="subagent" sessionID=… state="completed">CHILD=… API_CHILD_OK</…>`.
같은 자식에 다시 prompt → 두 번째 background-result(`CHILD_ROUND2_OK`). 자식은 지속되는 대화다.

## E6. 중첩(depth) — 손자 띄우기

B 에게 팔로업: "subagent 도구로 손자를 띄워라, 안 되면 API 로".

- `HAS_SUBAGENT_TOOL=yes` 이지만 호출 시:
  `Subagent depth limit reached (1). Increase "experimental.subagent_depth" to allow nested subagents.`
- API 경로(`session.create {"parentID": <B>}` → `session.prompt` → `experimental.session.wait`) 성공.
  손자 보고 `GC=… GRANDCHILD_OK` 는 B 에게 background-result 로 자동 도착.
- B 의 보고: "the subagent tool's depth limit does not apply to CLI-created children."

## E7. automation 으로 다른 세션에 예약 전달

`automation.create({trigger:{type:"at",at:"in 1 minute"}, action:{type:"prompt",prompt:"… AUTO_OK", to:{session:"<E1>"}}})`
→ 1분 뒤 `status: done, runCount: 1, lastOutcome: fired, lastOutput: "Prompted ses_…"`, E1 답변 `AUTO_OK`.

## E8. 그 외 확인

| 항목 | 결과 |
|---|---|
| 사용자 지정 세션 id `session.create {"id":"ses_teamtest_worker_alpha"}` | 생성됨. 다른 제목으로 재호출 → 기존 세션 그대로 반환. |
| 루트 목록 | `session.list --param parentID=null` 에 자식 없음. `opencode session list` 도 루트만. |
| `session.fork` | 본문 `{}` 필요(없으면 HTTP 400). → `parentID` 없는 루트, `fork:{sessionID,boundary}`, 제목 "(fork #1)". |
| `session.switchModel/switchAgent/update` | 빈 응답, 이후 `session.get` 에 반영. |
| `session.interrupt` 실행 중 자식 | `{"interrupted":true}` → 부모에 `state="cancelled"` "Subagent cancelled". idle 세션은 `false`. |
| `session.interrupt` idle 세션 | `{"interrupted":false}` |
| `GET /api/event` (opencode api 경유) | 6초 동안 출력 없음(버퍼링). |
| `general`/`explore` 권한 | `question` deny, `browser` deny, honcho deny, shell/read/edit/webfetch allow. |
| Code Mode 카탈로그 | 세션 메시징 도구 없음(`opencode.session.rename/move`, `automation.create` 의 prompt 액션만). |

## E9. 블라인드 테스트 — 스킬만 읽은 서브에이전트

검증: `SKILL.md` §6 만으로 지시 없이 형제 통신이 되는가.

- **R(수신자)**: `sleep 60` 후 받은 메시지 확인 → 보고.
- **S(발신자)**: "`SKILL.md` 를 읽고 §6 대로 제목이 `Blind R` 로 시작하는 형제에게 보내라"만 지시.

결과:
- S: `whoami` → `siblings`(형제 8명, 그 중 제목 매치 1명) → `team.sh send` → `msg_… steer`. 보고
  "§6 alone was sufficient, no guessing". 피드백: "형제 목록에 과거 테스트 자식도 전부 섞여 나와 제목이 유일한 구분자".
  → §6 에 "역할별 고정 id 로 넘겨라" 팁 추가.
- R: `RECEIVED=PINEAPPLE-42`, "arrived after my first wait ended (delivered as a user message immediately after WAIT_DONE)".
- R 의 보고는 부모(오케스트레이터)에게 background-result 로 도착. **왕복 성립.**

## E10. OpenCode 노출 — `skill.use` 정책

`~/.agents/skills/opencode-team/` 에 clone 후 `opencode api skill.list` → 3개(기존 스킬만), **`opencode reload` 후에도 3개**.
로그엔 거부 이유가 없고, frontmatter(`version`/`source`, `>-` 블록, 설명 길이 480자)도 다른 스킬과 같은 형식.
원인은 `opencode.json` `policies`: `{"action":"skill.use","resource":"*","effect":"deny"}` + 스킬별 allow 3건.
`{"action":"skill.use","resource":"opencode-team","effect":"allow"}` 추가 → `opencode reload` → `skill.list` 4개,
세션에 "New skills available: opencode-team" 알림, `skill` 도구로 로드 성공.

**배움**: 스킬이 "있는데 안 보인다"면 ① frontmatter 를 의심하기 전에 ② `skill.use` 정책부터 본다.
적용 절차는 스킬 공통 사항이라 `local-skill-search` (`skill-search.sh oc` / `oc-add`) 에 있다.
리로드는 MCP 서버를 잠깐 끊었다가 다시 붙인다(browser·higgsfield 수 초간 unavailable).

## E11. 엣지케이스 배터리 (`scripts/selftest.sh`, 4회 연속)

1회차 56/62 → 수정 후 4회 연속 65/65. 잡은 것과 알게 된 것:

| 케이스 | 결과 |
|---|---|
| `new --model nogoodformat` | **세션이 조용히 생성됨**(`nogoodformat/nogoodformat`). prompt 시 `provider.no-route` 로 실패하는데 `say` 는 아무 출력 없이 exit 0. → 생성 전 검증 + `say` 가 `idle.outcome` 으로 실패를 보고 |
| `new --agent nosuchagent` | 세션 생성됨(agent 미정, 모델 비어 있음). → agent.list 로 검증 |
| `new --cwd relative` | 서버 **HTTP 500**. → realpath 로 절대경로 해소 + 존재/디렉터리 검사 |
| `--model p/m#low` | `variant` 필드로 정상 반영(API 실측). 없는 variant 는 거부 |
| 없는 세션에 모든 명령 | `HTTP 404` + Python traceback → 한 줄 메시지 |
| `OPENCODE_SESSION_ID` 없는 `ls` | 전체 세션을 뿌렸다 → 루트 기본 |
| `read --last 0` | 전부 출력(python `[-0:]`) → 거부 |
| `new ""` / `send sid ""` | 세션/빈 메시지 생성 → 거부 |
| `kill $OPENCODE_SESSION_ID` | 자기 세션 삭제 가능 → `--force` 없이는 거부 |
| 같은 msg id 재전송(이미 전달됨) | 메시지 중복 없음. **그런데 세션이 1회 깨어난다**(`idle succeeded` 만 추가, 본문 없음) |
| idle 세션에 빠른 steer 5개 | **한 번의 실행**으로 처리, 5개 전부 반영 |
| dormant 2 + wake 1 | 한 실행에서 순서대로 전부 전달 |
| **병렬 `say` 3개**(같은 세션) | 한 실행에 합쳐짐. 4회 중 1회 모델이 요청 1개를 **누락**(P2 무시). 세 `say` 는 똑같이 합쳐진 응답을 출력 → 세션당 직렬 |
| `say` 직후 다시 `say` | 직전 응답이 1.5초 안에 끝났으면 재출력(시간 slack 버그) → 마지막 메시지 id 앵커로 수정 |
| 실행 중 세션에 `say --timeout 4` | 124 + "아직 실행 중" (수정 전엔 "텍스트 없음" exit 1 로 오보) |
| `stop` 후 | 대기 중이던 steer 는 inbox 에 **남음**(다음 실행 때 전달) — 정리하려면 `cancel` |
| 아카이브 세션(`opencode run --archived`)에 `say` | 동작(자동 아카이브 해제) |
| `say` 경쟁(전송 직후 `wait` 가 시작 전 반환?) | 15회 연속 + 배터리 4회 × ~13회 호출에서 **미관찰**. 보장은 아니라 `say` 는 "텍스트 없음"을 별도 코드로 구분 |

## E12. cheap-agent-swarm ↔ opencode-team 괴리 측정 (병합 전 검증)

두 스킬이 같은 행동을 다르게 서술한 항목을 실행해 정리했다 (수치는 `references/swarm-notes.md` 의 2026-12-01 괴리 측정).

| 항목 | 스웜 설명 | 팀 설명 | 실측 → 병합 결과 |
|---|---|---|---|
| 발사 | "여러 블록 = 직렬화, 스웜 의미 없음" | API 루프로 n개 | 시작만 0.54초/개 밀림, 실행은 병렬. "한 블록" 유지하되 이유를 "오케스트레이터 턴 낭비"로 교정 |
| 모델 지정 | `subagent` 에 `model` | "부모 상속, 저가는 API 경로" | **팀이 틀림** — `subagent` 의 `model` 이 반영됨. §3 수정 |
| 실패 워커 | "도착하지 않거나 실패한 워커는 재스폰" | `state`: completed/cancelled | `state="error"` + "Model unavailable" 통보 추가. `status` 의 `failed` 와 대응. 1회는 prompt 가 180초+ 정체 → `team.sh` API 타임아웃 |
| 재스폰 | 새 컨텍스트로 다시 | 같은 id 는 컨텍스트 유지(멱등) | 구분 명시: 일시 오류=재전송, 오염=새 id 재스폰 |
| poll 금지 | "절대 sleep/poll 금지" | `wait`/`read` 제공 | 충돌 없음 — 자식 결과는 자동 도착, `wait` 는 루트/`say` 용. `status` 로 미완료 확인 |
| 중간 보고 후 idle 워커 | sessionID 후속 콜 | 팔로업 = 새 라운드 | 같은 메커니즘. "재스폰 금지 + 추가 작업 금지 명시 + 실행 중인지 확인" 추가 |
| 비용 레버 | "프롬프트 길이가 최대 레버" | "깨울 때마다 전체 컨텍스트" | 워커 1회 ≈38K 입력(32K 고정) — **팀이 맞음**. 레버 = 워커 수 × 호출 횟수 |
| 모델 후보 | `opencode models \| grep vibe-proxy` | `--model` 검증 | `grep flash` 는 유료 provider 14개를 섞는다 → `swarm.sh` 기본값 프리셋 2개로 제한 |

## E13. `subagent` 도구 자식 vs API 자식 — 동일성 비교 (v2.4.3)

같은 프롬프트·같은 저가 모델로 양쪽을 띄워 메타데이터 diff·잡·상호 운용을 측정.

| 항목 | 측정 | 결론 |
|---|---|---|
| 부모 보고 | 양쪽 모두 종료 시 `<background-result>`, 실패 시 `state="error"`(quota: "Usage limit reached…") | **동일** |
| 팔로업 상호 운용 | `subagent` 도구로 **API 자식**에 팔로업 → `INTEROP_OK` (역방향은 E4/E5 에서 확인) | **완전 상호 운용** |
| 메타데이터 | diff = id/title/모델(지정값)/`permissions` 뿐 | 나머지 동일 |
| **모델 기본값** | `subagent` 도구: 부모 모델 상속. API: `--model` 미지정 → `session.get` 모델 **빈 값**, 실행 시점에 **config 기본 모델**(이 환경 `vibe-proxy/deepseek-v4-1-flash-1017`)로 실행 — 부모 세션의 모델이 아님 | **차이** |
| **권한 상속** | `subagent` 도구 자식: 부모의 부여 권한(`browser` allow 등) 복사. API 자식: `permissions: []` — `session.create` 에 `permissions` 를 명시하면 그대로 반영됨 | **차이** |
| **잡 추적** | `subagent` 도구 호출 → `experimental.job.list` 에 `kind=subagent` 잡 등록. API `new`+`send` → 잡 없음 | **차이** |

참고: zai-coding-plan 5시간 quota 초과 시 자식은 `state="error"` + "Usage limit reached… reset at …" 로 보고 — 모델 가용성과 무관한 하네스 문제가 아니다.

## E14. PATH 유실 사고 (2026-12-01 22:13)

백그라운드 서비스가 재시작(reason=missing, 로그에 crash 기록 없음)하면서 이 세션 shell 의 PATH 에서
`~/.opencode/bin` 이 사라짐 → bare `opencode` 호출 전부 실패. **`team.sh`/`swarm.sh` 가 `opencode` 를
절대경로(`OC_BIN`, `command -v` → `~/.opencode/bin` 등 폴백)로 해소하도록 수정.** PATH 를 깨뜨린 채
`env PATH=/usr/bin:/bin` 로 재현해 회귀에 추가.

보정: 이 사고를 고치다가 bash 구문 오류를 여러 번 냈고, 그 원인 두 가지를 격리 실험으로 확정했다.

- **`f() { … "문자열" }` 한 줄 함수는 깨진다.** 마지막 명령이 따옴표로 끝나고 바로 ` }` 가 오면 bash 가 닫는 `}` 를
  못 찾아 파일 끝까지 삼킨다(`f() { true || err "x" }` → BREAK, `err "x"; }` → OK, `err "x" }` 멀티라인 → OK).
  글자(한글·`…`·`${}`)는 무관. 한 줄 "last-command-in-quotes" 토글 실험으로 확정. **함수는 여러 줄로.**
- **selftest 안의 파이썬 heredoc 인용**: `"$( … python3 -c '…(" ".join(…))…' )"` 형태가 bash 구문을 깨뜨린다 →
  유닛 검사를 `scripts/selftest_unit.py` 로 분리. 또한 "한 줄 지우기"로 범인 줄을 찾는 기계적 방법이 유효했다.

## team.sh 를 만들면서 잡은 버그 (다시 만들 때 참고)

1. `timeout "$to" api …` → `api` 는 셸 함수라 `timeout` 이 못 찾음. `timeout "$to" opencode api …`.
2. `cmd | python3 - <<'PY'` → heredoc 가 파이프 stdin 을 덮어쓴다. `python3 -c '…'` 로.
3. bash 단어 분할 → 제목의 공백이 깨짐. 배열 `"${b[@]}"` 로.
4. `json.dumps` 를 두 번 해 본문에 따옴표가 붙음. 객체 조립은 한 번만.
5. 한 줄 함수 `f() { … "str" }` 는 `}` 인식 실패 → 여러 줄로 쓴다(위 E14 보정).
6. selftest 의 EXIT 트랩이 `KEEP` 미초기화로 죽으면 세션이 남는다 → 변수는 항상 기본값과 함께 초기화.
7. 구문 오류는 **HEAD 에서 변경을 한 단계씩 재적용하며 매번 `bash -n`** 이 가장 빠르다. 줄 삭제 스캔·잘린 prefix 스캔은
   잘린 파일이 항상 EOF 를 뱉어 헛돈다.
8. selftest 기본 모델이 zai(5시간 quota)였다가 한도에 걸려 17개 검사가 한꺼번에 실패 — 기본은 vibe-proxy,
   `--model`/`SELFTEST_MODEL` 로 교체 가능.
