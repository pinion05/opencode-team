<p align="center">
  <img src="assets/banner.jpg" alt="opencode-team" width="100%">
</p>

<h1 align="center">opencode-team</h1>

<p align="center">
  OpenCode 에이전트들을 <b>팀</b>으로 만드는 스킬.<br/>
  설치되는 프로그램 0 · 백그라운드 데몬 0 · hook 0 · 컨텍스트 오염 0.
</p>

<p align="center">
  <a href="https://github.com/pinion05/opencode-team/releases"><img src="https://img.shields.io/github/v/tag/pinion05/opencode-team?style=flat-square" alt="version"></a>
  <img src="https://img.shields.io/badge/OpenCode-v2.4.3%20verified-181717?style=flat-square" alt="OpenCode v2.4.3 verified">
  <img src="https://img.shields.io/badge/license-MIT-181717?style=flat-square" alt="MIT">
  <br/>
</p>

<p align="center">
  <a href="#01--왜-불편한가">01 왜 불편한가</a> ·
  <a href="#02--무엇이-달라지는가">02 무엇이 달라지는가</a> ·
  <a href="#03--왜-믿을-수-있는가">03 왜 믿을 수 있는가</a> ·
  <a href="#04--all-in-skill">04 All in skill</a> ·
  <a href="#05--시작하기">05 시작하기</a> ·
  <a href="#06--운영">06 운영</a>
</p>

---

## 01 · 왜 불편한가

<img src="assets/ch01.jpg" alt="세션들은 존재하는데 서로 말을 걸 수 없다" width="100%">

에이전트를 몇 개 띄워본 사람이라면 한 번은 겪는 장면들이다.

- 워커 10개를 띄웠다. 하나가 엉뚱한 방향으로 가고 있는데 **말을 걸 방법이 없다.** 끝날 때까지 기다렸다가 버리고 다시 띄운다.
- A의 결과를 B에게 넘기려면 **사람이 복사-붙여넣기**를 한다. 에이전트 수만큼 반복.
- 서브에이전트끼리 서로 통신하게 만들고 싶다. **불가능** - 부모→자식 한 방향뿐이다.
- "스웜으로 뿌려서 조사해줘"는 그때그때 결과가 다르다. 이름에 `flash`가 들어간 모델을 골랐다가 **유료 provider**를 치고 요금 폭탄.
- 스웜 한 번에 토큰이 왜 이렇게 나오지? - 워커의 모델 호출 한 번마다 **고정 컨텍스트 ≈10K**가 들어간다는 걸 아무도 알려주지 않았다.

이유는 하나다. **OpenCode 에는 세션 메시징 도구가 없다.** 할 수 있는 API는 다 있는데, 아무도 정리해두지 않았을 뿐.

| 상황 | 오늘 | opencode-team |
|---|---|---|
| 실행 중인 워커에 방향 수정 | 기다리거나 재실행 | `send` 한 줄 - 현재 도구 호출 끝난 직후 반영 |
| A 결과 → B 로 전달 | 사람이 복사-붙여넣기 | `send` - B 는 맥락 유지한 채 이어감 |
| 서브에이전트 → 형제 | 불가능 | `whoami → siblings → send` |
| 저가 모델 병렬 스웜 | 매번 다른 프롬프트, 유료 혼입, 하나 느려도 전체 중단 | `swarm.sh spawn` - 프리셋 2종 혼합, 결정적 id, 실패 격리 |
| 비용·동작 근거 | 감 | 실험 번호가 달린 측정값 |

## 02 · 무엇이 달라지는가

<img src="assets/ch02.jpg" alt="블록들이 모여 하나의 틀을 이룬다" width="100%">

**사람이 하던 중계를 스크립트가 한다.** 설치는 `git clone` 한 줄, 나머지는 세 줄이다.

```bash
T=~/.agents/skills/opencode-team/scripts/team.sh

W=$($T new "코드 리뷰 워커" --model "$($T model swarm 1)")   # 세션 생성 → ses_… (모델은 model.config)
$T send "$W" "할 일"                                 # 전송 (즉시 반환)
$T say   "$W" "지금 진행률?"                          # 전송 + 완료 대기 + 응답 (동기)
```

**서브에이전트끼리는** - 스킬의 §6 만 읽은 서브에이전트가 스스로:

```bash
$T whoami && $T siblings && $T send ses_형제 "[from 나] 3번 파일 문제 있음"
```

**저가 모델 병렬 스웜은** 네 줄 - `chunks.txt` 한 줄이 워커 하나, 긴 문서는 파일 하나가 워커 하나:

```bash
S=~/.agents/skills/opencode-team/scripts/swarm.sh
$S spawn chunks.txt --background "한 줄"   # N개 발사(하나 실패해도 나머지는 감), 끝나면 각자 내게 자동 보고
$S status <tag>                            # 워커별 상태 · 미투입/없음 집계
$S split 문서.md 10 chunks/                # 긴 문서 N 등분(빈 줄 경계)
$S spawn --chunk-dir chunks --task "5줄 요약"   # 파일 1개 = 워커 1개, 바로 투입 → 메인으로 팬인

# 팬아웃/팬인을 자유롭게 조합: 스펙 한 줄 = 노드. 워커는 루트라 중간 보고가 메인에 안 오고, 메인은 최종 출력 1번만 본다
G=~/.agents/skills/opencode-team/scripts/graph.sh
printf 'c = split README.md 10
s = map c "3줄로 요약" --cap 3
m = reduce s "5개씩 묶기" --group 5
f = reduce m "최종 10줄"
' > g.spec
$G plan g.spec && $G run g.spec --dash   # run 은 셸 도구의 background 로. 첫 줄의 대시보드 주소를 사용자에게 전달
```

**대시보드** - `run` 에 `--dash` 를 붙이면 진행을 옵시디언 그래프 뷰처럼 중력으로 화면 중앙에 모이는 원형 노드 클러스터(입력 노드 = 안쪽 큰 원, 워커 1개 = 모체 둘레의 작은 위성)로 그리는 로컬 웹 페이지가 열린다 — 브라우저는 에이전트가 열지 않고,

<img src="assets/dash-graph.png" alt="그래프 대시보드: 입력 노드(큰 원) 둘레에 워커 위성, 분기→합류 노드가 중력으로 모임. 실행·완료·실패·대기는 모양으로 구분" width="100%">
stdout 첫 줄의 주소를 사용자에게 전달하면 된다. 상태는 색이 아니라 모양으로 구분하고(대기 점선 링/실행 펄스/완료 채움+✓/실패 ✕+굵은 링/건너뜀 흐림), 노드·라벨은 겹치지 않게 배치되며 노드는 드래그할 수 있다. 서버는 런 종료 후 잠시(기본 600초) 뒤 스스로 종료하는 일시 프로세스다. nc 가 없으면 대신 종료 후 스냅샷 파일을 남긴다.

**스웜 대시보드** - `swarm.sh spawn … --dash` 를 붙이면 스웜 전용 화면(`swarm-dash.html`)이 열린다. 왼쪽 메인 에이전트(핵)에서 워커마다 가로 막대가 세로로 촤라락 뻗어 나가고,

<img src="assets/dash-swarm.png" alt="스웜 대시보드: 왼쪽 메인에서 워커마다 가로 막대가 뻗고, 끝난 워커는 메인으로 도착(6/12). 실행 중 막대는 길어지고 실패는 ✕" width="100%">
막대는 **워커 실행 시간에 비례해 길어진다**(모든 막대가 같은 눈금 — 위쪽 0·15s·30s·1m·2m·5m·10m). 워커가 끝나면 막대가 번쩍이며 한 점으로 뭉쳐 스포크를 따라 메인으로 날아 들어가고,
도착할 때마다 메인이 링 펄스와 함께 조금씩 커진다(안쪽 `도착/N`, 스포크 뿌리의 접점이 점등). 실패는 ✕ 표시로 제자리에 남는다. 브라우저는 열지 않는다 — stdout 첫 줄의 주소를 전달.
서버는 모든 워커가 끝난 뒤 `--dash-linger`(기본 600초) 뒤 스스로 종료하고, 끝나기 전에 정적 스냅샷 `${TMPDIR:-/tmp}/opencode-swarm/<tag>/dashboard.html` 을 남긴다(nc 가 없으면 서버 대신 이 스냅샷만).

그리고 이게 끝나면: `swarm.sh` 워커는 **끝날 때마다 부모(나)에게 자동 보고**한다. 폴링은 없다. `graph.sh` 워커는 부모 없는 루트라 아무도 깨우지 않고, 최종 출력만 한 번에 돌아온다. A 결과를 B에게 넘기는 것도 `send` 한 줄이고, 형제에게 보내면 응답은 그 형제의 부모로 돌아온다. 누가 답을 받는지는 설계 단계에서 정하면 된다.

## 03 · 왜 믿을 수 있는가

<img src="assets/ch03.jpg" alt="검증 통과" width="100%">

이 스킬의 문장은 **전부 측정에서 나왔다.** 믿을 만한 이유를 숨기지 않고 보여준다.

**추측이 아니라 측정.** 모든 주장에 실험 번호(E1~E14)가 붙는다. `references/experiments.md` 에 뭘 했고 뭘 봤는지 그대로 있다.

**우리도 틀렸고, 고쳤다.** 처음엔 "`subagent` 도구는 모델을 부모에서 상속한다"고 썼다. 측정하니 반대였다 - `model` 지정이 그대로 반영된다. 본문을 고쳤다. `cheap-agent-swarm`을 흡수할 때도 두 스킬이 같은 행동을 다르게 서술한 8개 항목을 **실행해 정리**했다. 양쪽 다 하나씩 틀리고 있었다.

**블라인드 테스트.** 스킬 §6만 읽은 서브에이전트가, 지시 없이, 형제를 찾아 메시지를 보냈고 수신자의 보고가 부모에게 돌아왔다. 왕복이 성립한다.

**560개 회귀 검사.** python·jq 없이, 모델 호출 없이 약 2분에 560개가 돈다(세션 없는 CI·도커에서도 돈다 — 세션 의존 검사는 SKIP), `--full` 이 나머지를 3분 안에 돈다. OpenCode 를 올린 뒤에도 한 번이면 깨진 게 있는지 안다. 모델 순응에 의존하는 검사는 재시도로 안정화했고, 실패하면 exit 1, 모델 한도 소진은 exit 2 로 구분한다.

**지속 원시 사용(오트 테스팅) — 하루 17회차, 스킬 자체를 실사용으로 검증.** 이 저장소와 무관한 외부 오픈소스 이슈(총 15개 - shellcheck·hyperfine·delta·actionlint·just·uv·yq·bats·difftastic·bat 등)를 실제로 재현하는 작업을 스킬로만 수행하게 하는 자동화가 30분 간격으로 돈다. 각 회차는 완전히 격리된 도커 컨테이너에서 최신 `main` 을 clone 해 워커 3명 이상을 띄우고, 8개 점검 포인트(①`say --queue`·inbox/jobs/notify ②stop/cancel ③워커 실패 감지 ④120청크 swarm ⑤부모 kill→고아 ⑥graph `--group`/`--allow-partial` ⑦`--agent` 혼용 ⑧2-hop 인수인계)를 로테이션으로 하나씩 실사용 안에서 통과시킨다. **판정은 세션 DB 를 직접 읽어 한다** - 화면 캡처가 아니라 `idle` 이벤트의 `outcome` 으로 완료를 확인하고, 트랜스크립트에서 그 회차의 점검 명령이 실제로 호출됐는지 검색해 회수 보고한다. 17회차 중 성공 13(나머지는 실행 중 겹침 스킵) · 성공 회차 평균 962초 · 이 흐름이 스킬 버그 **10건을 잡아냈고(#58~#64, #67, #70, #71 - 이 중 6건은 당일 수정·폐쇄)**, 수정 커밋이 올라오면 다음 로테이션이 그대로 회귀 재검이 된다(예: #59 '첫 `new` 거짓 거부'는 수정 후 5회 연속 무재현으로 정착 확인). 이 회차들이 남긴 워커 토크 집계(8~1,271개 세션/회차)와 관찰 로그는 스킬이 주장하는 비용 구조가 실사용에서도 성립한다는 증거다. 현재 열린 이슈(#70 `jobs` 나열 누락, #71 `lines` 주석 투입)도 이 오트 테스팅이 찾은 것이다 - 안정적이라는 말은 "버그가 없다"가 아니라 **"버그가 계속 발견되고, 같은 흐름으로 계속 검증된다"는 뜻으로 쓴다.**

**자주 틀리는 것들 - 미리 알려준다:**

| 틀리기 쉬운 것 | 실측 |
|---|---|
| 같은 세션에 `say`/steer 동시 발사 | 한 실행에 합쳐져 모델이 일부 요청을 누락 (3개 병렬 4회 중 1회) |
| 프롬프트를 줄여 비용 절감 | 모델 호출 1회에 고정 입력 ≈ 10K(도구 호출 4회면 ≈38K). 레버는 **워커 수 × 호출 횟수** |
| `opencode models \| grep flash` | 유료 provider 14개 혼입 |
| 전송 후 바로 읽기 | 전송은 즉시 반환. 기다리는 건 `wait` 또는 background-result |
| API 로 만든 자식 | 부모의 모델·권한을 **상속하지 않는다** - 지정 필수 |
| 무료 라우터 | `provider.free-limit` - 새 세션의 캐시 안 된 호출이 쌓이면 소진. `say` 는 재시도, selftest 는 exit 2 로 구분 |

## 04 · All in skill

<img src="assets/ch04.jpg" alt="모든 것이 한 블록 안에" width="100%">

스킬은 가벼워야 한다. 이건 **폴더 하나가 전부**다. 이 스킬이 제일 자랑할 것은 **없는 것** 네 가지다.

| | |
|---|---|
| **설치되는 프로그램 0** | `git clone` 이 전부. npm·pip·jq·curl 없음 - 쓰는 건 `opencode` CLI, coreutils, awk 뿐. python·jq·node 도, 플러그인·MCP 서버도 없다. 대시보드의 `nc` 는 선택 - 없으면 라이브 대시보드 대신 종료 후 정적 스냅샷으로 대체한다. |
| **백그라운드 데몬 0** | 상시 떠 있는 프로세스가 없다. 명령은 불렸을 때만 돌고 끝난다. 워커는 OpenCode 세션이지 이 스킬의 데몬이 아니다. `--dash` 서버도 런 종료 뒤 잠시(linger) 지나면 스스로 종료되는 일시 프로세스다. |
| **hook 0** | OpenCode 플러그인 hook(event)을 하나도 등록하지 않는다. 프롬프트·도구 호출·세션 이벤트마다 끼어드는 코드가 없다. |
| **매턴 시스템 프롬프트 오염 0** | 도구 카탈로그에 도구를 하나도 추가하지 않는다 - MCP 서버는 도구 스키마 전체가 매 턴 주입되지만, 이 스킬은 본문이 **호출될 때만** 로드된다. 평소 상시 비용은 스킬 목록의 설명 560 자. |
| **폴더 하나 제거 = 완벽 제거** | 스킬 파일 전부가 `~/.agents/skills/opencode-team` 안. 설정·캐시·상태 파일을 바깥에 쓰지 않는다. `rm -rf` 하면 끝. |

스킬 하나 = 저장소 하나. 로컬 폴더가 곧 git clone 이라 업데이트는 `git pull` 한 줄.

## 05 · 시작하기

<img src="assets/ch05.jpg" alt="하나에서 여러 갈래로" width="100%">

```bash
git clone https://github.com/pinion05/opencode-team ~/.agents/skills/opencode-team
```

**모델 설정은 `model.config` 하나** - `cp model.config.example model.config` 후 편집. `SWARM_MODELS`(스웜 프리셋, 라운드로빈) · `SELFTEST_MODEL` · `VARIANT_MODEL` · `FREE_MODELS` · `WORKER_MODEL`(`new` 의 기본값). `team.sh model all` 로 확인. 스크립트와 문서 어디에도 모델 id 가 박혀 있지 않다.

`SKILL.md` 의 `description` 이 로드 트리거다. "다른 세션에 메시지 보내줘", "워커 띄워서 위임", "스웜으로 뿌려서 조사해줘"에 발동한다. 서브에이전트에게는 `SKILL.md` §6 만 읽게 해도 충분하다.

**레시피** (`SKILL.md` §8)

| | 언제 | 핵심 |
|---|---|---|
| **A. 병렬 스웜** | 독립 청크 5~20개 | 저가 모델 2종 혼합, `swarm.sh spawn`(실패 격리·재실행은 빠진 것만) 또는 `split` + `--chunk-dir`, `status` 의 `failed` 는 재스폰. `--dash` 로 스웜 대시보드(첫 줄의 주소를 전달) |
| **H. 팬인/팬아웃 그래프** | 계층 집계·항목별 다단계 파이프라인·분기→합류 | `graph.sh`: `split/lines/file` → `map`(항목마다 워커) → `reduce`(`--group` 부분 팬인). 워커는 루트 → 메인은 최종 출력만. `--dash` 로 진행 대시보드(첫 줄의 주소를 사용자에게 전달) |
| **B. 질의응답** | 실행 중인 워커에게 바로 | `say` - 현재 도구 호출 끝난 직후 답하고 원래 작업 계속 |
| **C. 핸드오프** | A 끝 → B 로 | A 결과를 요약해 `send` |
| **D. 브로드캐스트** | 전원 공지 | `notify` - 깨어난 수만큼 토큰 든다 |
| **E. 감독 루프** | 품질 검증 필요 | 자식 `--parent` → 자동 보고 → `read` 검증 → 팔로업 |
| **F. 장기 워커 수정** | 진행 중 방향 전환 | steer / 팔로업. 즉시 멈춤은 `stop` |
| **G. 순차 파이프라인** | 단계 간 의존 | 각 단계를 자식으로, 이전 결과를 `send` |

**구성**

| 파일 | 역할 |
|---|---|
| [`SKILL.md`](SKILL.md) | 모델이 읽는 본문 - 개념 → 통로 → 방법 → 레시피 → 함정 |
| [`scripts/team.sh`](scripts/team.sh) | `new / send / say / notify / wait / read / inbox / cancel / ls / whoami / siblings / info / jobs / stop / kill / model` |
| [`scripts/swarm.sh`](scripts/swarm.sh) | `models / split / spawn / status` - 발사 격리, `--chunk-dir` 인라인 청크, `spawn --dash` 스웜 대시보드 |
| [`scripts/graph.sh`](scripts/graph.sh) | `plan / run` - 팬아웃/팬인 스펙 실행기. 워커는 루트 세션 → 메인에 중간 보고 없음 |
| [`scripts/dash.sh`](scripts/dash.sh) | `serve / snapshot / stop` - `run --dash`·`spawn --dash` 가 띄우는 일시 로컬 대시보드 서버(bash + nc, 연결 1:1) |
| [`scripts/dash-state.sh`](scripts/dash-state.sh) | `state` - 작업 디렉터리의 산편을 state.json 한 줄로 조립(요청마다 다시 읽는다). 그래프와 스웜(`mode=swarm`) 공용 |
| [`scripts/dash.html`](scripts/dash.html) | 그래프 대시보드 UI - 자기완결 단일 HTML(외부 자산 없음), 중력으로 모이는 원형 노드 클러스터(워커 = 전자), `/state.json` 을 1초마다 폴링 |
| [`scripts/swarm-dash.sh`](scripts/swarm-dash.sh) · [`swarm-dash.html`](scripts/swarm-dash.html) | 스웜 대시보드 - `plan`(계획 조각) / `refresh`(1.5초마다 `team.sh ls` → 워커 상태를 조각으로, 끝나면 `done` + 스냅샷) / 스웜 전용 UI(메인에서 뻗는 가로 막대 = 실행 시간, 끝나면 메인으로 합쳐짐) |
| [`scripts/json.sh`](scripts/json.sh) + [`json.awk`](scripts/json.awk) | 공용 JSON 라이브러리(POSIX awk, python·jq 불필요). 계약은 아래 |
| [`scripts/selftest.sh`](scripts/selftest.sh) · [`selftest_unit.sh`](scripts/selftest_unit.sh) · [`selftest_swarm.sh`](scripts/selftest_swarm.sh) · [`selftest_fake_opencode.sh`](scripts/selftest_fake_opencode.sh) · [`selftest_dash.sh`](scripts/selftest_dash.sh) · [`selftest_swarm_dash.sh`](scripts/selftest_swarm_dash.sh) | 회귀 - 기본 560검사(모델 호출 0, 약 2분, python·curl 없이, 세션 밖에서도: 세션 의존 검사는 SKIP)
| [`references/`](references/) | `api.md` 치트시트 · `experiments.md` E1~E14 · `swarm-notes.md` 실측·비용 |
| [`model.config.example`](model.config.example) | 모델 설정 템플릿 - 복사해 `model.config` 로 쓴다 (유일한 모델 지정 지점). 키 설명은 아래 |

**`json.sh` 계약** — 모든 함수는 stdin 에 JSON 문서 하나를 받는다. 빈 입력·공백만이면 조용히 exit 1(파이프 리더 계약 — 업스트림 에러는 이미 stderr 에 나왔다), 잘못된 JSON 이면 stderr 한 줄 + exit 2, 경로가 없으면 stderr 한 줄 + exit 1. `jget '경로'…`[-s 구분자] 스칼라 값을 원문 그대로(문자열은 디코딩, 숫자는 리터럴 — 큰 정수도 손실 없음) · `jlist` 매치마다 한 줄(`[]` = 그 아래 전부) · `jcount` 원소/키 수 · `jhas` 존재(exit 0/1) · `jtype` object|array|string|number|boolean|null · `jtable [경로]` 모든 스칼라를 경로`<TAB>`타입`<TAB>`값 으로 · `jrows '배열경로' 부분경로…` 원소마다 한 줄(TAB 구분, awk/sort 후처리용) · `jjson` 하위 트리의 json.dumps 모양 직렬화 · `jobj "k=v"…` 객체 조립(`$JMARK` 로 시작하는 값은 원본 JSON 을 검증만 하고 그대로) · `jrun '<awk 프로그램>' [인자…]` stdin 을 파싱한 뒤 프로그램 BEGIN 이 트리(`NT/NV/NN/NK/NC/ROOT/A[1..NARGS]`, 도우미 `jp/jc1/pyget/truthy/jstate/jser/cut8/fmt/stripws/vis/sval/num`) 와 인자를 읽는다 — 로직이 많은 명령(say/read/info/…)이 쓴다. 중복 키는 마지막 값(python 과 같다), `\uXXXX` 는 서러게이트 쌍 포함 UTF-8 로 디코딩. 바이트급 정규식은 리터럴로 쓰지 않는다(busybox awk 호환 — `sprintf("%c")` 로 만든다). 실행은 항상 `LC_ALL=C`.

**`model.config` 키** — `SWARM_MODELS`(스웜 프리셋, 공백 구분, `spawn` 이 라운드로빈. 2종 이상 권장 — 행동 성격이 달라 상호 보완) · `SELFTEST_MODEL`(`selftest --full` 기본 모델. 무료 라우터는 예산이 작아 exit 2 로 구분) · `VARIANT_MODEL`(`#low` 등 variant 검사용. 비워 두면 그 검사 건너뜀) · `FREE_MODELS`(`swarm.sh models` 에 '무료' 로 표시할 목록) · `WORKER_MODEL`(`new --model` 생략 시 기본. **비워 두면 빈 모델로 만들어진다 — API 자식은 부모 모델을 상속하지 않는다**, 실측). 모델 id 는 `opencode models` 로 확인.

**환경 변수** — `OC_BIN`(opencode 절대경로. PATH 가 깨져도 `team.sh` 가 스스로 해소하지만 직접 지정할 수 있다) · `TEAM_API_FLAGS`(`opencode api` 뒤에 붙일 플래그. 부모가 `--standalone`/stdio 로 돌면 사설 서비스 포트 충돌로 실패하니 `TEAM_API_FLAGS=--standalone`) · `TEAM_FETCH_TRIES`(`model.list`/`agent.list` 가 비면 1초 간격으로 재조회하는 횟수, 기본 3 — 기동 직후 잠깐 비는 구간을 '없음'으로 단정하지 않는다) · `TEAM_TIMEOUT`(API 호출 제한).

## 06 · 운영

<img src="assets/ch06.jpg" alt="설치·갱신·제거의 순환" width="100%">

**검증** - OpenCode 를 올린 뒤 동작이 이상하면:

```bash
bash ~/.agents/skills/opencode-team/scripts/selftest.sh          # 기본: 모델 호출 0 검사 560개, 약 2분 (세션 없는 환경에서도: 세션 의존 검사는 SKIP)
bash ~/.agents/skills/opencode-team/scripts/selftest.sh --full    # 모델 호출 검사 포함, 기본 모델은 model.config 의 SELFTEST_MODEL
SELFTEST_MODEL=provider/model bash scripts/selftest.sh --full    # 모델 지정. exit 2 = 모델 사용 한도 소진(회귀 실패가 아님)
bash scripts/selftest.sh --keep                                  # 검사용 세션·임시 파일을 지우지 않고 남긴다
```

`session.*` API 가 바뀌었는지는 `opencode api GET /openapi.json` 으로 본다.

**버전 규칙** - 버그 수정 = 패치, 워크플로 추가 = 마이너, 구조 변경 = 메이저. `CHANGELOG.md` 와 git 태그가 `SKILL.md` 의 `version` 과 일치한다.

**스스로 성장하는 스킬** - 사용 중 불편·잘못된 정보·최적화 포인트가 보이면 **그 자리에서 이슈로 올린다** (`gh issue create -R pinion05/opencode-team --title "[스킬] …" --body "상황/기대/실측/제안"`). 직접 수정·푸시는 하지 않는다 - 관리자가 이슈를 받아 고친다. 고칠 땐 `SKILL.md` 텍스트를 늘리지 않고(모순 수정 또는 전용 스크립트) `selftest.sh` 로 회귀 확인. 검증 기준은 OpenCode v2.4.3 (2026-12-01).

**기여** - 측정을 함께 쌓는다. 새 실측은 `references/experiments.md` 에 번호로, 스웜 기록은 `references/swarm-notes.md` 에 누적한다.

## 라이선스

[MIT](LICENSE)
