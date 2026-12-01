# OpenCode HTTP API 치트시트 (세션/에이전트 팀 운용)

실측: OpenCode v2.4.3, 2026-12-01. 모든 호출은 `opencode api <operationId> [--param k=v] [-d '<json>']`.
응답은 대부분 `{"data": …}` 로 감싸져 있다. 스펙 전체: `opencode api GET /openapi.json`.

## 세션 수명주기

| operationId | 요점 |
|---|---|
| `session.create` | `POST /api/session`. 본문: `id?`(멱등), `parentID?`, `title?`, `agent?`, `model?:{providerID,id}`, `location?:{directory}`, `metadata?`, `permissions?`. `parentID` 주면 부모 위치 상속 + 끝날 때마다 부모에게 `<background-result>` 전송. |
| `session.list` | 쿼리: `parentID`(=null 이면 루트만), `search`(제목), `directory`, `limit`, `order`, `archived`, `cursor`. |
| `session.get` | `--param sessionID`. `time.busy`/`time.idle`, `tokens`, `cost`, `model`, `agent`, `location`. |
| `session.update` | `PATCH`. `{"title":"…"}` |
| `session.remove` | `DELETE`. 자식까지 삭제. |
| `session.fork` | `{"before"?: msg_id}`. 본문 `{}` 필수. → **parentID 없는 독립 루트**, `fork:{sessionID,boundary}`. |
| `session.move` | `{"directory":"/abs"}` |
| `session.switchModel` / `switchAgent` | 다음 모델 호출부터 적용. `{"model":{…}}` / `{"agent":"explore"}` |
| `session.compact` | `{"id??"}` |
| `session.revert.stage/clear/commit` | 스테이지된 되돌림(부모가 staged revert 중이면 자식 보고가 막힘). |

## 메시징

### `session.prompt` — `POST /api/session/{id}/prompt`

```json
{
  "id": "msg_선택(재전송 시 원본 반환, 다른 세션에서 재사용하면 409)",
  "text": "필수",
  "files": [{"uri": "…"}],
  "agents": [{"name": "explore"}],
  "skills": [{"id": "…"}],
  "delivery": "steer | queue",
  "resume": false,
  "metadata": {}
}
```

- 반환: `{"data":{"id":"msg_…","sessionID":"ses_…","type":"user","payload":{"text":"…"},"delivery":"steer"}}` — **큐잉 즉시**.
- `steer`(기본): 다음 모델 호출 전 주입(도구 호출이 끝난 뒤). `queue`: 현재 실행 종료 후 1건씩.
- `resume:false`: inbox 에만. `agents`: "@explore" 멘션을 모델에게 제안(세션 agent 는 안 바뀜).
- 아카이브된 세션은 자동으로 아카이브 해제.

### `session.synthetic` — `POST /api/session/{id}/synthetic`

본문: `text`(필수), `description?`(짧은 라벨), `delivery?`, `resume?`, `id?`, `metadata?`.
"user 가 안 친 user-role 메시지" (알림·통지). 모델 입장에서 시스템/하네스 통지로 인식됨(실측).

### inbox

| operationId | 설명 |
|---|---|
| `session.inbox.list` | 아직 전달 안 된 user/synthetic/compaction/move 항목, 오래된 순. 전달된 user·synthetic 은 `session.message.list` 로 이동. |
| `session.inbox.update` | `PATCH …/inbox/{inboxID}` `{"delivery":"queue"\|"steer"}`. steer 로 바꾸면 실행을 깨움. |
| `session.inbox.cancel` | `DELETE …/inbox/{inboxID}`. 미전달 항목 취소. |

### 대기 · 읽기

| operationId | 설명 |
|---|---|
| `experimental.session.wait` | `POST /api/experimental/session/{id}/wait` (본문 없음). 이 서버 프로세스에서 에이전트가 멈을 때까지 블록. idle 이면 즉시 반환. |
| `session.message.list` | 쿼리 `limit`, `order`, `cursor`, `type`(user/assistant/synthetic/shell/skill/compaction/idle/…). |
| `session.message.get` | `--param sessionID --param messageID` |
| `session.context` / `session.diff` | 세션 컨텍스트·변경 diff |
| `experimental.session.log` | 세션 로그(`after`, `follow`) |
| `experimental.job.list` | 쿼리 `sessionID`, `descendants=true`(자식 포함), `kind`(shell/subagent/image/video/codemode), `status`. |
| `experimental.job.cancel` | `POST /api/experimental/job/{id}/cancel` |

`session.message.list` 항목 형태 (실측):

```json
{"id":"msg_…","time":{"created":1796…,"completed":…},"type":"user","text":"…"}
{"id":"msg_…","time":{…},"type":"assistant","agent":"general",
 "model":{"id":"glm-5.4","providerID":"zai-coding-plan","variant":"max"},
 "content":[{"type":"reasoning","text":"…"},{"type":"text","text":"…"},
            {"type":"tool","tool":"shell","state":{"status":"completed","input":{"command":"…"},"output":"…"}}]}
{"id":"msg_…","time":{"created":…},"type":"synthetic","text":"…","description":"라벨"}
```

→ assistant 응답은 `content[]` 의 `type=="text"` 조각, 사용자 메시지는 최상위 `text`.

### 실행 제어

| operationId | 설명 |
|---|---|
| `session.interrupt` | `POST …/interrupt` `-d '{}'` → `{"interrupted":bool}`. `?resume=true` 면 steer 대기 항목 이어서 실행. 자식이 중단되면 부모에 `state="cancelled"` 통보. |
| `session.background` | 포그라운드 도구를 백그라운드 관찰로 전환 |
| `session.shell` | `{"command":"…"}` 세션 작업 디렉터리에서 1회 실행(shell.started/ended 이벤트) |
| `session.command` | `{"name":"init\|review\|goal\|automation","text":"인자", …}` |
| `experimental.session.skill` | `{"id":"스킬명"}` 세션에 스킬 활성화 + 재개 |
| `session.permission.list/reply` | 권한 요청 조회·응답(`{"decision":…}`) |
| `session.form.list/create/reply` | 질문 폼 |
| `session.environment` | `{"variables":{…}}` |

## 에이전트 · 모델 · 자동화

| operationId | 설명 |
|---|---|
| `agent.list` / `agent.get` | `--param agentID=general`. `mode`(primary/subagent), `permissions[]`, `system`(explore 등). |
| `model.list` | 쿼리 `types` |
| `automation.create` | `POST /api/experimental/automation`. Code Mode `automation.create` 와 동일: `{name, trigger:{type:at\|every\|cron\|event,…}, action:{type:"prompt",prompt,to?:{session}\|{subagent}}\|{type:"code",code}\|{type:"shell",command}}` |
| `automation.list/get/delete/pause/resume` | `list` 는 `--param sessionID` 또는 `directory`. `lastOutput: "Prompted ses_…"`. |

이 환경의 `general` / `explore` 서브에이전트 권한(실측, `agent.get`): `question` deny, `browser` deny,
honcho 전부 deny, `shell`/`read`/`edit`/`webfetch` allow. 자식의 `subagent` 도구 호출은
`Subagent depth limit reached (1)` 로 차단(설정 키 `experimental.subagent_depth`).

## CLI (`opencode …`)

| 명령 | 메모 |
|---|---|
| `opencode run "msg"` | 동기 1회성. `-s <id>`(없으면 생성), `-c`(마지막 세션), `--fork`, `--worktree[=name]`, `-m provider/model#variant`, `--agent`, `--title`, `--format json`(JSONL 이벤트: step_start/text/step_finish), `--archived`, `--auto` |
| `opencode session list` | **루트 세션만** 최신순 (자식 숨김) |
| `opencode session delete <id>` / `export` / `import` | |
| `opencode service status` | 백그라운드 서버 URL. `opencode api` 는 이 서비스를 쓴다. |
| `opencode api GET /openapi.json` | 전체 스펙(159 paths). 인증은 CLI 가 처리. |

## 더 알아본 것 (참고)

- 이벤트 스트림 `GET /api/event?types=…` 는 `opencode api` 경유로는 응답이 버퍼링돼 스트리밍이 안 됨(6초 대기 무출력). → `wait` 사용.
- `experimental.session.wait` 는 연속 실행(steer 실행 → queue 실행)을 **하나로** 묶어 끝까지 블록한다.
- `automation` 일회성 `at` 트리거는 발사 후 `status: done`.
