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

- 워커 10개 중 하나가 엉뚱한 방향으로 가는데 **말을 걸 방법이 없다.** 끝날 때까지 기다렸다가 버리고 다시 띄운다.
- A의 결과를 B에게 넘기려면 **사람이 복사-붙여넣기**한다. 서브에이전트끼리 통신은 **불가능** - 부모→자식 한 방향뿐이다.
- "스웜으로 뿌려서 조사해줘"는 매번 결과가 다르다. 이름에 `flash`가 들어간 모델을 골랐다가 **유료 provider** 요금 폭탄.
- 워커의 모델 호출 한 번마다 **고정 컨텍스트 ≈10K**가 들어간다는 걸 아무도 알려주지 않는다.

이유는 하나다. **OpenCode 에는 세션 메시징 도구가 없다.** API는 다 있는데 아무도 정리해두지 않았을 뿐.

| 상황 | 오늘 | opencode-team |
|---|---|---|
| 실행 중인 워커에 방향 수정 | 기다리거나 재실행 | `send` 한 줄 - 현재 도구 호출 직후 반영 |
| A 결과 → B 로 전달 | 사람이 복사-붙여넣기 | `send` - B 는 맥락 유지한 채 이어감 |
| 서브에이전트 → 형제 | 불가능 | `whoami → siblings → send` |
| 저가 모델 병렬 스웜 | 유료 혼입, 하나 느려도 전체 중단 | `swarm.sh spawn` - 프리셋 혼합, 실패 격리 |
| 비용·동작 근거 | 감 | 실험 번호가 붙은 측정값 |

## 02 · 무엇이 달라지는가

<img src="assets/ch02.jpg" alt="블록들이 모여 하나의 틀을 이룬다" width="100%">

**사람이 하던 중계를 스크립트가 한다.**

```bash
T=~/.agents/skills/opencode-team/scripts/team.sh

W=$($T new "코드 리뷰 워커" --model "$($T model swarm 1)")   # 세션 생성 → ses_… (모델은 model.config)
$T send "$W" "할 일"                                 # 전송 (즉시 반환)
$T say   "$W" "지금 진행률?"                          # 전송 + 완료 대기 + 응답 (동기)

# 서브에이전트끼리는 §6 만 읽은 서브에이전트가 스스로:
$T whoami && $T siblings && $T send ses_형제 "[from 나] 3번 파일 문제 있음"
```

**저가 모델 병렬 스웜은** - `chunks.txt` 한 줄이 워커 하나, 긴 문서는 파일 하나가 워커 하나:

```bash
S=~/.agents/skills/opencode-team/scripts/swarm.sh
$S spawn chunks.txt --background "한 줄"   # N개 발사(하나 실패해도 나머지는 감), 끝나면 각자 자동 보고
$S wait <tag>                             # 전원 종료까지 같은 턴에서 대기 — 부모가 턴을 끝내면 idle 역전(#121)
$S status <tag>                            # 워커별 상태 · 실패는 재스폰
$S split 문서.md 10 chunks/ && $S spawn --chunk-dir chunks --task "5줄 요약"

# 팬아웃/팬인 조합: 스펙 한 줄 = 노드. 워커는 루트라 중간 보고가 메인에 안 오고, 메인은 최종 출력 1번만 본다
G=~/.agents/skills/opencode-team/scripts/graph.sh
printf 'c = split README.md 10\ns = map c "3줄로 요약" --cap 3\nm = reduce s "5개씩 묶기" --group 5\nf = reduce m "최종 10줄"\n' > g.spec
$G plan g.spec && $G run g.spec          # run 은 셸 도구의 background 로. 첫 줄의 대시보드 주소를 사용자에게 전달
```

**대시보드** — `run`·`spawn` 은 기본으로 대시보드를 띄운다(`--no-dash` 로 끔). 브라우저를 열지 않고, stdout 첫 줄의 주소를 사용자에게 전달하면 된다. 상태는 색이 아니라 모양으로 구분하고(대기 점선/실행 펄스/완료 채움+✓/실패 ✕/건너뜀 흐림), 노드는 드래그할 수 있다. 서버는 런 종료 후 잠시(기본 600초) 뒤 스스로 종료하며, nc 가 없으면 종료 후 정적 스냅샷을 남긴다.

<img src="assets/dash-graph.png" alt="그래프 대시보드: 입력 노드(큰 원) 둘레에 워커 위성, 분기→합류 노드가 중력으로 모임. 실행·완료·실패·대기는 모양으로 구분" width="100%">

**스웜 대시보드** — `spawn` 은 스웜 전용 화면(`swarm-dash.html`)을 쓴다. 메인(핵)에서 워커마다 가로 막대가 뻗고, 막대 길이가 **워커 실행 시간에 비례**한다(공통 눈금 0·15s·30s·1m·2m·5m·10m). 끝난 워커는 메인으로 합쳐지고(`도착/N`), 실패는 ✕ 로 제자리에 남는다. 계약은 그래프와 같고 스냅샷은 `${TMPDIR:-/tmp}/opencode-swarm/<tag>/dashboard.html`.

<img src="assets/dash-swarm.png" alt="스웜 대시보드: 왼쪽 메인에서 워커마다 가로 막대가 뻗고, 끝난 워커는 메인으로 도착(6/12). 실행 중 막대는 길어지고 실패는 ✕" width="100%">

`swarm.sh` 워커는 **끝날 때마다 부모에게 자동 보고**한다(폴링 없음 — 부모는 `wait` 로 같은 턴에서 기다린다). `graph.sh` 워커는 루트라 최종 출력만 한 번 돌아온다. A 결과를 B에게 넘기는 것도 `send` 한 줄.

## 03 · 왜 믿을 수 있는가

<img src="assets/ch03.jpg" alt="검증 통과" width="100%">

- **추측이 아니라 측정** — 모든 주장에 실험 번호(E1~E14)가 붙고, 기록은 `references/experiments.md` 에 있다. "자식은 부모 모델을 상속한다"던 처음 서술은 측정 후 반대로 고쳤다.
- **블라인드 테스트** — 스킬 §6만 읽은 서브에이전트가 지시 없이 형제를 찾아 메시지를 보냈고, 보고가 부모에게 돌아왔다.
- **569개 회귀 검사** — 모델 호출 없이 약 2분(python·jq 불필요, 세션 의존 검사는 SKIP). `--full` 은 모델 호출 포함 3분. 실패 exit 1, 모델 한도 소진 exit 2.
- **오트 테스팅 — 하루 17회차 실사용 검증.** 격리 도커에서 최신 `main` 으로 워커 3명 이상을 띄우고 8개 점검 포인트를 로테이션으로 통과시킨다. 판정은 세션 DB 의 `idle` `outcome` 으로. 17회차 중 성공 13 · 평균 962초 · 이 흐름이 스킬 버그 10건(#58~#64, #67, #70, #71)을 잡았다.

**자주 틀리는 것들:**

| 틀리기 쉬운 것 | 실측 |
|---|---|
| 같은 세션에 `say`/steer 동시 발사 | 한 실행에 합쳐져 모델이 일부 요청 누락 (3개 병렬 4회 중 1회) |
| 프롬프트를 줄여 비용 절감 | 모델 호출 1회에 고정 입력 ≈10K. 레버는 **워커 수 × 호출 횟수** |
| `opencode models \| grep flash` | 유료 provider 14개 혼입 |
| 전송 후 바로 읽기 | 전송은 즉시 반환. 기다리는 건 `wait` 또는 background-result |
| API 로 만든 자식 | 부모의 모델·권한을 **상속하지 않는다** - 지정 필수 |
| 무료 라우터 | `provider.free-limit` 소진 가능. `say` 는 재시도, selftest 는 exit 2 |

## 04 · All in skill

<img src="assets/ch04.jpg" alt="모든 것이 한 블록 안에" width="100%">

**폴더 하나가 전부**다. 자랑할 것은 **없는 것** 네 가지와, 폴더 하나를 지우면 끝난다는 것.

| | |
|---|---|
| **설치되는 프로그램 0** | `git clone` 이 전부. `opencode` CLI + bash·awk·coreutils. npm·pip·python·jq·curl 없음. `nc` 는 선택(없으면 스냅샷). |
| **백그라운드 데몬 0** | 상시 프로세스 없음. 대시보드 서버도 linger 뒤 스스로 종료된다. |
| **hook 0** | OpenCode 플러그인 hook 을 하나도 등록하지 않는다. |
| **매턴 프롬프트 오염 0** | 도구를 추가하지 않는다. 본문은 호출될 때만 로드. 상시 비용은 스킬 목록 설명뿐. |
| **폴더 제거 = 완벽 제거** | 상태를 바깥에 쓰지 않는다. `rm -rf` 하면 끝. |

업데이트는 `git pull` 한 줄.

## 05 · 시작하기

<img src="assets/ch05.jpg" alt="하나에서 여러 갈래로" width="100%">

```bash
git clone https://github.com/pinion05/opencode-team ~/.agents/skills/opencode-team
```

**모델 설정은 `model.config` 하나** — `cp model.config.example model.config` 후 편집. `team.sh model all` 로 확인. 스크립트·문서 어디에도 모델 id 는 박혀 있지 않다.

| 키 | 역할 |
|---|---|
| `SWARM_MODELS` | 스웜 프리셋(공백 구분, 라운드로빈). 2종 이상 권장 |
| `WORKER_MODEL` | `new --model` 생략 시 기본. **비우면 빈 모델로 생성된다** — API 자식은 부모 모델을 상속하지 않는다 |
| `SELFTEST_MODEL` | `selftest --full` 기본 모델(무료 라우터는 exit 2) |
| `VARIANT_MODEL` | `#low` 등 variant 검사용. 비우면 그 검사 SKIP |
| `FREE_MODELS` | `swarm.sh models` 에 '무료' 로 표시할 목록 |

**환경 변수** — `OC_BIN`(opencode 절대경로) · `TEAM_API_FLAGS`(부모가 `--standalone` 이면 같이) · `TEAM_FETCH_TRIES`(빈 model/agent 목록 재조회, 기본 3) · `TEAM_TIMEOUT`.

**레시피** (`SKILL.md` §8)

| | 언제 | 핵심 |
|---|---|---|
| **A. 병렬 스웜** | 독립 청크 5~20개 | 저가 모델 2종 혼합, `spawn`(실패 격리·빠진 것만 재실행), `status` 의 `failed` 재스폰, 기본 대시보드 |
| **H. 팬인/팬아웃 그래프** | 계층 집계·분기→합류 | `split/lines/file` → `map` → `reduce --group`. 워커는 루트, 메인은 최종 출력만. 기본 대시보드 |
| **B. 질의응답** | 실행 중인 워커에게 | `say` - 도구 호출 직후 답하고 원래 작업 계속 |
| **C. 핸드오프** | A 끝 → B 로 | A 결과를 요약해 `send` |
| **D. 브로드캐스트** | 전원 공지 | `notify` - 깨어난 수만큼 토큰 든다 |
| **E. 감독 루프** | 품질 검증 | 자식 `--parent` → 자동 보고 → `read` → 팔로업 |
| **F. 장기 워커 수정** | 방향 전환 | steer / 팔로업, 즉시 멈춤은 `stop` |
| **G. 순차 파이프라인** | 단계 간 의존 | 각 단계를 자식으로, 이전 결과를 `send` |

**구성**

| 파일 | 역할 |
|---|---|
| [`SKILL.md`](SKILL.md) | 모델이 읽는 본문 - 개념 → 통로 → 방법 → 레시피 → 함정 |
| [`scripts/team.sh`](scripts/team.sh) | `new / send / say / notify / wait / read / inbox / cancel / ls / whoami / siblings / info / jobs / stop / kill / model` |
| [`scripts/swarm.sh`](scripts/swarm.sh) | `models / split / spawn / wait / status` - 발사 격리, `--chunk-dir`, `--no-dash` |
| [`scripts/graph.sh`](scripts/graph.sh) | `plan / run` - 팬아웃/팬인 스펙 실행기 |
| [`scripts/dash.sh`](scripts/dash.sh) · `dash-state.sh` | `serve / snapshot / stop`, 상태 조립(그래프·스웜 공용) |
| [`scripts/dash.html`](scripts/dash.html) · [`swarm-dash.html`](scripts/swarm-dash.html) | 자기완결 단일 HTML UI(외부 자산 없음) |
| [`scripts/json.sh`](scripts/json.sh) · [`json.awk`](scripts/json.awk) | POSIX awk JSON 라이브러리(python·jq 불필요) |
| [`scripts/selftest*.sh`](scripts/selftest.sh) | 회귀 - 기본 569검사(모델 호출 0, 약 2분) |
| [`references/`](references/) | `api.md` 치트시트 · `experiments.md` E1~E14 · `swarm-notes.md` 비용 실측 |

**`json.sh` 계약** — stdin 으로 JSON 하나를 받는다. 빈 입력이면 조용히 exit 1, 잘못된 JSON 은 stderr 한 줄 + exit 2. `jget`(경로·`-s` 구분자) · `jlist` · `jcount` · `jhas` · `jtype` · `jtable` · `jrows` · `jjson` · `jobj` · `jrun`(awk 프로그램에 파싱된 트리를 넘긴다). 중복 키는 마지막 값, `\uXXXX` 는 서러게이트 쌍 포함 UTF-8 디코딩, 실행은 항상 `LC_ALL=C`.

## 06 · 운영

<img src="assets/ch06.jpg" alt="설치·갱신·제거의 순환" width="100%">

```bash
bash ~/.agents/skills/opencode-team/scripts/selftest.sh          # 기본 569검사, 약 2분
bash ~/.agents/skills/opencode-team/scripts/selftest.sh --full    # 모델 호출 포함 (SELFTEST_MODEL)
bash scripts/selftest.sh --keep                                   # 검사용 세션·임시 파일 보존
```

`session.*` API 변경 여부는 `opencode api GET /openapi.json` 으로 본다.

**버전 규칙** — 버그 수정 = 패치, 워크플로 추가 = 마이너, 구조 변경 = 메이저. `CHANGELOG.md`·git 태그·`SKILL.md` 의 `version` 이 일치한다.

**스스로 성장하는 스킬** — 사용 중 불편·오류를 찾으면 그 자리에서 이슈로 올린다: `gh issue create -R pinion05/opencode-team --title "[스킬] …" --body "상황/기대/실측/제안"`. 직접 수정·푸시는 하지 않는다. 고칠 땐 `SKILL.md` 를 늘리지 않고(모순 수정 또는 전용 스크립트) `selftest.sh` 로 회귀 확인. 검증 기준 OpenCode v2.4.3 (2026-12-01).

**기여** — 새 실측은 `references/experiments.md` 에 번호로, 스웜 기록은 `references/swarm-notes.md` 에 누적한다.

## 라이선스

[MIT](LICENSE)
