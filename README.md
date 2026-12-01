<p align="center">
  <img src="assets/banner.jpg" alt="opencode-team — session messaging · subagents · swarms" width="100%">
</p>

<h1 align="center">opencode-team</h1>

<p align="center">
  OpenCode 멀티세션·서브에이전트 팀 운용 스킬.<br/>
  다른 세션에 메시지 보내기 · 세션 생성 · 서브에이전트끼리 통신 · 저가 모델 병렬 스웜 — <b>직접 실험해 확인한 동작만</b>.
</p>

<p align="center">
  <a href="https://github.com/pinion05/opencode-team/releases"><img src="https://img.shields.io/github/v/tag/pinion05/opencode-team?style=flat-square" alt="version"></a>
  <img src="https://img.shields.io/badge/OpenCode-v2.4.3%20verified-181717?style=flat-square" alt="OpenCode v2.4.3 verified">
  <img src="https://img.shields.io/badge/selftest-95%20checks-2ea44f?style=flat-square" alt="selftest">
  <img src="https://img.shields.io/badge/license-MIT-181717?style=flat-square" alt="MIT">
  <br/>
  <img src="https://img.shields.io/badge/deps-0-2ea44f?style=flat-square" alt="deps 0">
  <img src="https://img.shields.io/badge/always--on%20context-0-2ea44f?style=flat-square" alt="always-on context 0">
  <img src="https://img.shields.io/badge/uninstall-rm%20-rf%20one%20folder-2ea44f?style=flat-square" alt="uninstall: rm -rf one folder">
</p>

---

## 왜 필요한가

OpenCode에는 **세션끼리 메시지를 주고받는 도구가 없다.** Code Mode에는 `session.rename/move`뿐이고, 하위 서브에이전트는 형제에게 말을 걸 수 없고, "스웜으로 뿌려 조사해줘"는 매번 암묵지에 의존한다. 이 스킬은 그 통로를 **HTTP API(`opencode api`)와 `subagent` 도구 위에** 정리하고, 흔히 틀리는 지점을 실측으로 못 박는다.

- **모델이 읽는 본문** `SKILL.md` 하나 + 실행 가능한 스크립트 — 이론이 아니라 재사용 가능한 도구
- 모든 주장에 측정 번호(`references/experiments.md` E1~E14)가 붙는다
- 95개 회귀 검사로 OpenCode 업그레이드 후에도 3분 안에 검증

## All in skill

| | |
|---|---|
| **추가 설치 0** | `git clone` 이 전부. npm·pip·jq·curl 없음 — 쓰는 건 `opencode` CLI, `python3`, coreutils 뿐. 플러그인·MCP 서버·데몬·API 키도 없다(로컬 OpenCode 서버를 `opencode api` 로 그대로 쓴다). |
| **상시 주입 0** | 도구 카탈로그에 도구를 하나도 추가하지 않는다 — MCP 서버는 도구 스키마 전체가 매 턴 주입되지만, 이 스킬은 본문 12.9K 자가 **호출될 때만** 로드된다. 평소 상시 비용은 스킬 목록의 설명 560 자. |
| **폴더 하나 제거 = 완벽 제거** | 14개 파일 전부가 `~/.agents/skills/opencode-team` 안에 있다. 설정·캐시·상태 파일을 바깥에 쓰지 않는다. `rm -rf` 하면 끝 — 예외는 allow 목록 방식 설정에 직접 등록했을 때 `opencode.json` 의 `skill.use` 한 줄(무해, 지워도 됨). |

스킬 하나 = 저장소 하나. 로컬 폴더가 곧 git clone 이라 업데이트는 `git pull` 한 줄.

## 퀵 스타트

```bash
git clone https://github.com/pinion05/opencode-team ~/.agents/skills/opencode-team
```

```bash
T=~/.agents/skills/opencode-team/scripts/team.sh

W=$($T new "코드 리뷰 워커" --model provider/model)     # 세션 생성 → ses_…
$T send "$W" "할 일"                                  # 전송 (즉시 반환, 기본 steer)
$T say   "$W" "질문"                                  # 전송 + 완료 대기 + 응답 (동기)
$T new "자식" --parent $OPENCODE_SESSION_ID           # 자식 = 끝날 때마다 내게 자동 보고

# 서브에이전트가 다른 서브에이전트에게 (스킬 §6 만 읽으면 됨)
$T whoami && $T siblings && $T send ses_형제 "[from 나] 메시지"

# 저가 모델 병렬 스웜 — chunks.txt 한 줄 = "제목 :: 담당"
S=~/.agents/skills/opencode-team/scripts/swarm.sh
$S spawn chunks.txt --background "한 줄"                # N개 발사, 끝나면 자동 보고
$S status <tag>                                       # 워커별 running / idle / failed
```

OpenCode에서 스킬이 **보이지 않으면** 로드 정책 문제다 — `local-skill-search`의 "OpenCode 노출" 절차(`skill-search.sh oc-add opencode-team`)로 `skill.use` allow 목록에 등록한다.

## 핵심 모델 — 이 6줄이 전부다

| 개념 | 실측 동작 |
|---|---|
| **자식 = `parentID` 가진 세션** | `subagent` 도구도 내부적으로는 이걸 만든다. 끝날 때마다 부모에게 `<background-result>` |
| **전송은 비동기** | `session.prompt` 는 inbox 에 큐잉 후 즉시 반환(0.4초). 기다리는 건 `wait` 또는 background-result |
| **steer vs queue** | steer(기본) = 현재 도구 호출이 끝난 직후 같은 실행에 주입. queue = 실행이 끝난 뒤 별도 실행 |
| **응답 라우팅** | 자식 → 부모. 형제 → 그 형제의 부모. 루트 → 아무도 안 받음(`wait`+`read`) |
| **수신자 입장** | 다른 에이전트가 보낸 메시지도 "사용자가 친 user 메시지" → 본문에 `[from …]` 필수 |
| **API 자식 ≠ 도구 자식** | API 자식은 부모의 모델·권한을 **상속하지 않는다**(모델 지정 필수, 권한은 `permissions`로). 잡 추적은 도구 호출에만 |

## 구성

| 파일 | 역할 |
|---|---|
| [`SKILL.md`](SKILL.md) | 모델이 읽는 본문: 개념 → 통로 → 방법 → 레시피 → 함정 (텍스트 다이어트 원칙) |
| [`scripts/team.sh`](scripts/team.sh) | 헬퍼 CLI — `new / send / say / notify / wait / read / inbox / cancel / ls / whoami / siblings / info / jobs / stop / kill` |
| [`scripts/swarm.sh`](scripts/swarm.sh) | 저가 모델 병렬 발사 — `models / spawn / status` (모델 라운드로빈, 결정적 id, `--dry-run`) |
| [`scripts/selftest.sh`](scripts/selftest.sh) | 회귀 테스트 95검사, 2~3분, 저가 모델 ~20회 호출 (기본 `vibe-proxy`) |
| [`scripts/selftest_unit.py`](scripts/selftest_unit.py) | `say/read` 메시지 추출 본문의 유닛 테스트 (모델 호출 없음) |
| [`references/api.md`](references/api.md) | `opencode api` 치트시트 — 검증된 요청/응답 형태 |
| [`references/experiments.md`](references/experiments.md) | 실험 기록 E1~E14 — 무엇을 했고 무엇을 봤나 |
| [`references/swarm-notes.md`](references/swarm-notes.md) | 스웜 실측·비용 레버 (돌릴 때마다 누적) |
| [`assets/`](assets/) | README 배너와 워드마크 소스 |

## 레시피 (SKILL.md §8)

| | 언제 | 핵심 |
|---|---|---|
| **A. 병렬 스웜** | 독립 청크 5~20개 | 저가 모델 2종 혼합, `subagent` 한 블록 또는 `swarm.sh spawn`, `status`로 `failed` 재스폰 |
| **B. 질의응답** | 실행 중인 워커에게 바로 | `say` — 현재 도구 호출 끝난 직후 답하고 원래 작업 계속 |
| **C. 핸드오프** | A 끝 → B 로 | A 결과를 요약해 `send` — B 는 맥락 유지한 채 이어감 |
| **D. 브로드캐스트** | 전원 공지 | `notify` — 깨어난 수만큼 토큰 든다 |
| **E. 감독 루프** | 품질 검증 필요 | 자식 `--parent` → background-result → `read` 검증 → 팔로업 |
| **F. 장기 워커 수정** | 진행 중 방향 전환 | steer / 팔로업 (도구 호출은 중단 못 함, 즉시 멈춤은 `stop`) |
| **G. 순차 파이프라인** | 단계 간 의존 | 각 단계를 자식으로, 이전 결과를 `send` |

## 실측에서 나온 것 (자주 틀리는 포인트)

- **한 세션에 `say`/steer 를 동시에 쏘지 마라** — 한 실행에 합쳐져 모델이 일부 요청을 누락한다(3개 병렬 4회 중 1회).
- **워커 1회 실행의 고정 입력 ≈ 38K tokens**(32K 캐시된 고정 컨텍스트). 프롬프트 길이는 비용 레버가 아니다 — 레버는 워커 수 × 호출 횟수.
- **`opencode models | grep flash` 는 유료 provider 를 섞는다**(14개). 기본값은 프리셋 2개로 제한.
- 자식의 `subagent` 도구는 `depth limit (1)` 에 막힘. API 의 `parentID` 경로는 무관 → 손자 띄우기 가능.
- 자식은 루트 목록에 숨는다 → `team.sh ls`. 실험 세션은 `kill` 로 정리.
- `f() { … "문자열" }` 한 줄 함수는 bash 파서가 깨진다 — 스크립트 기여자를 위한 메모 (`experiments.md` 버그 목록).

## 검증

```bash
bash ~/.agents/skills/opencode-team/scripts/selftest.sh          # 기본 vibe-proxy 저가 모델
SELFTEST_MODEL=provider/model bash scripts/selftest.sh            # 모델 지정
```

유닛 7 + 통합 88 = **95검사**, 실패 시 exit 1. OpenCode 를 올린 뒤 동작이 이상하면 `opencode api GET /openapi.json` 으로 `session.*` 작업이 바뀌었는지 보고 이 테스트를 돌린다.

## 버전·운영

- 로컬 설치 폴더가 곧 git clone: `git -C ~/.agents/skills/opencode-team pull`
- 버전 규칙: 버그 수정 = 패치, 워크플로 추가 = 마이너, 구조 변경 = 메이저. `CHANGELOG.md` 와 git 태그가 `SKILL.md` 의 `version` 과 일치한다.
- **스스로 성장하는 스킬**: 사용 중 불편·잘못된 정보·최적화 포인트가 보이면 그 자리에서 수정하고 푸시한다. 단 `SKILL.md` 텍스트는 늘리지 않는다 — 모순을 고치거나 전용 스크립트를 만든다. 수정했으면 `selftest.sh` 로 회귀 확인.
- 검증 기준: OpenCode v2.4.3 (2026-12-01)

## 라이선스

[MIT](LICENSE)
