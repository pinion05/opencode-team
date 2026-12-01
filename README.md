# opencode-team

OpenCode 멀티세션·서브에이전트 팀 운용 스킬 — **다른 세션에 메시지 보내기, 세션 생성,
서브에이전트가 다른 서브에이전트에게 보내기**, 그리고 **저가 모델 병렬 스웜** 까지.
직접 실험해서 확인한 동작만 담았다. OpenCode v2.4.3 / 2026-12-01 실측.
(`cheap-agent-swarm` 스킬을 2026-12-01 에 흡수 — 두 스킬의 서술 괴리를 측정해 맞춘 기록은
`references/experiments.md` E12.)

## 핵심 (30초)

```bash
T=~/.agents/skills/opencode-team/scripts/team.sh
W=$($T new "워커" --model provider/model)      # 세션 생성
$T send $W "할 일"                             # 전송 (즉시 반환, 기본 steer)
$T say   $W "질문"                             # 전송 + 완료 대기 + 응답 (동기)
$T new "자식" --parent $OPENCODE_SESSION_ID    # 자식 = 끝날 때마다 내게 자동 보고
# 서브에이전트가 다른 서브에이전트에게:
$T whoami && $T siblings && $T send ses_형제 "[from 나] 메시지"
# 저가 모델 병렬 스웜 (chunks.txt 한 줄 = "제목 :: 담당"):
$(dirname $T)/swarm.sh spawn chunks.txt --background "한 줄"   # N개 발사, 끝나면 자동 보고
$(dirname $T)/swarm.sh status <tag>                            # 워커별 running/idle/failed
```

| 통로 | 언제 |
|---|---|
| `subagent` 도구 | 부모→자식 스폰·팔로업. 결과는 `<background-result>` 로 자동 |
| `opencode api` (shell) | 전부다: 생성·전송·대기·읽기·중단·형제 통신·모델 지정 |
| `opencode run` CLI | 동기 1회성 |
| `automation.create` | 예약·주기·이벤트에 맞춰 다른 세션에 프롬프트 |

## 실측에서 얻은 것 (자주 틀리는 포인트)

- **전송은 비동기**다. `session.prompt` 는 inbox 에 큐잉하고 바로 반환 → 기다리는 건 `wait` 또는 background-result.
- **steer**(기본)은 상대의 **현재 도구 호출이 끝난 직후** 주입돼 같은 실행에서 처리, **queue**는 실행이 끝난 뒤 별도 실행.
- 자식은 **끝날 때마다** 마지막 응답을 **부모**에게 보낸다. 형제에게 보내면 **응답은 그 형제의 부모**에게 간다.
- 수신자에게는 그냥 **user 메시지**로 보인다 → 본문에 `[from …]` 표기.
- 자식의 `subagent` 도구는 `depth limit (1)` 에 막힘. API 의 `parentID` 경로는 무관 → 손자 띄우기 가능.
- 자식은 루트 목록에 숨는다 → `team.sh ls`.

## 설치

```bash
git clone https://github.com/pinion05/opencode-team ~/.agents/skills/opencode-team
```

`SKILL.md` 의 `description` 이 로드 트리거다. 각 하네스의 스킬 설정에서 활성화하면
"다른 세션에 메시지 보내줘", "워커 띄워서 위임" 같은 요청에 발동한다.

OpenCode 에서 clone 후에도 스킬이 안 보이면 스킬 노출 정책(`skill.use` allow 목록) 문제다 —
`local-skill-search` 스킬의 "OpenCode 노출" 절차(`skill-search.sh oc-add opencode-team`)대로 한다.

서브에이전트에게는 `SKILL.md` 의 §6 ("서브에이전트가 읽는 경우") 만 읽게 해도 충분하다.

## 구성

```
SKILL.md                    개념·통로·방법·레시피(스웜 포함)·함정 (본문)
scripts/team.sh             헬퍼 CLI (new/send/say/notify/wait/read/inbox/ls/siblings/…)
scripts/swarm.sh            저가 모델 병렬 발사 — models / spawn / status
scripts/selftest.sh         회귀 테스트 — 95개 검사(유닛 7 + 통합 88), 2~3분, 저가 모델 호출 ~20회 (기본 vibe-proxy)
scripts/selftest_unit.py     say/read 메시지 추출 본문의 유닛 테스트 (모델 호출 없음, 즉시)
references/api.md           opencode api 치트시트 (검증된 요청/응답 형태)
references/experiments.md   실험 기록 (무엇을 했고 무엇을 봤나)
references/swarm-notes.md   스웜 실측 기록·비용 레버 (스웜 돌릴 때마다 여기에 누적)
CHANGELOG.md                버전별 변경
```

## 업데이트

로컬 설치 폴더가 곧 git clone 이다.

```bash
git -C ~/.agents/skills/opencode-team pull
```

OpenCode 를 올렸는데 동작이 이상하면 `opencode api GET /openapi.json` 으로 `session.*` 작업이
바뀌었는지 확인하고 `references/experiments.md` 의 실험을 다시 돌린 뒤 PR 을 올려준다.

## 라이선스

MIT
