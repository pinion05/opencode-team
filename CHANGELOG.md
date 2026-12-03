# Changelog

## 2.1.10 — 2026-12-03

- **#88** graph.sh usage 의 "⍰ 실패 목록" — 실제 출력은 `## 실패 목록`(⍰ 는 source 에 usage 한 곳만). usage 를 실제 출력명(`'## 실패 목록'`)으로 맞춤.
- **#89** SKILL.md §8H "부분 실패는 `(입력 없음)`으로 이어가고 끝에 실패 목록(exit 1)" — 존재하지 않는 표기이고, 실제로는 `--allow-partial` 없이
  상위 일부가 실패하면 reduce 를 띄우지 않음(graph.sh usage 대로). 문장을 실제 동작으로: "상위 일부가 실패하면 reduce 는 띄우지 않고 끝에
  실패 목록(exit 1), `--allow-partial` 은 남은 입력으로 이어간다". 문서 2줄, 코드 변경 없음.

## 2.1.9 — 2026-12-03

- **#87** 첫 토큰 전에 멈춘 워커(#51 류: busy·tokens 0·assistant 0)를 `swarm.sh status` 가 `running · (아직 실행 결과 없음)` 로만 보여 자동화가
  "곧 끝남"으로 기다리만 하던 것. `info` 의 `starting(<경과 초>s)` 를 읽어 **60초 넘게** 첫 토큰 대기인 워커는
  `정지 의심(첫 토큰 Ns 대기 — team.sh stop <id> 후 같은 세션에 재지시)` 로 표시하고 요약 줄 끝에 `· 정지 의심 N` 을 추가(exit 코드는 그대로).
  `send` 의 "즉시 반환"(§5)·`jobs` 빈 출력(#70)은 문서대로라 변경 없음. 유닛 3개(수정 전 전부 FAIL). 기본 494 · `--full` 557.

## 2.1.8 — 2026-12-03

- **#86** `cancel` 이 이미 전달·취소됐거나 존재하지 않는 msg_id 에도 `cancelled` rc=0 을 내던 것(서버의 `session.inbox.cancel` 이 조용히 rc=0) —
  취소 전 \`inbox\` 에 항목이 있는지, 취소 후에도 남아 있지 않은지 확인해 없으면 \`취소할 항목이 없습니다(이미 전달·취소됐거나 오타): <id>\` rc 1.
  **계약 변경**: v1.0.4 selftest 에만 있던 "이미 전달된 항목 cancel = no-op rc 0" 전제를 버림(문서 어디에도 없었음) — 없는 항목은 rc 1.
  가짜 서버 `session.inbox.list/cancel`·`FAKE_QUEUE_INBOX` + 유닛 4개, 실서버 유닛 1개 갱신. 기본 491 · `--full` 555.

## 2.1.7 — 2026-12-03

- **#84** `reduce --group K --allow-partial` 의 프롬프트 누락 문구가 `M − (이 그룹의 입력 수)` 로 계산돼, 다른 그룹에 간 살아남은 항목까지
  "워커 실패로 빠진 것"으로 집계되던 것(8개 중 6개 누락 — 실제 누락 4). 워커가 그 숫자를 최종 답에 그대로 옮겨 적었다.
  누락 수는 실제 `missing`, 그리고 살아남한 항목이 여러 집계로 나뉘었으면 `살아남은 N개는 여러 집계로 나뉘었고 이 집계는 그중 K개다 — …
  누락으로 언급하지 마라` 한 줄을 추가. 그룹별 귀속 표시는 설계 요청이라 안 넣음. 유닛 4개(수정 전 전부 FAIL). 기본 487 · `--full` 551.

## 2.1.6 — 2026-12-03

- **#83** `ls --parent <없는 부모>` 가 빈 출력·rc=0 으로 "살아 있는 부모의 자식 0개"와 구분이 안 되던 것(`info` 는 같은 id 에 404 rc=1). 명시적 `--parent` 인데
  결과가 비었을 때만 부모를 `session.get` 으로 확인해 없으면 `부모 세션 없음: <id> — 삭제됐거나 오타` + rc 1. 살아 있는 부모(자식 0)·기본 `ls`·`--roots` 는 그대로.
  `swarm.sh status` 도 존재하지 않는 `--parent` 면 이 안내가 함께 나온다. 유닛 4개(수정 전 2개 FAIL). 기본 483 · `--full` 547.

## 2.1.5 — 2026-12-03

- **#82** `graph.sh run --dash` 가 `nc` 없는 환경에서 exit 3·출력 0바이트로 0초에 죽던 것 — `set -e` 아래 `wait "$DASH_SRV"` 가 dash.sh 의 exit 3 으로
  실패하면 스크립트가 그대로 종료돼 스냅샷 대체 안내·런 자체가 사라졌다. `wait … || DASH_RC=$?` 로 받아 문서대로
  "nc 가 없어 라이브 대시보드를 띄우지 못했다 — 종료 후 스냅샷: …/dashboard.html" 안내 + 런 끝까지 + 스냅샷 생성. 유닛 3개(nc 없는 PATH 로 재현, 수정 전 FAIL).
- **#81** `swarm.sh status` 가 워커마다 `info` 를 직렬 호출해 120워커에서 141초(도구 타임아웃 120s 에 rc=124 로 잘림) 걸리던 것 — `xargs -P 8` 로 병렬 조회.
  가짜 서버 101워커 13.1s→8.1s(호스트는 CPU 병목), 실서버는 지연 병목이라 더 크게 줄어든다(3워커 537ms). 출력 형식·요약은 그대로. 유닛 1개(101개 전원 집계).
  호출 수는 그대로(워커당 2회) — 배치 조회·세션 1회 조회로 줄이는 건 범위 밖. 기본 479(모델 경로 무관).

## 2.1.4 — 2026-12-03

- **#80** `info` 가 새 세션 첫 실행의 정상 부팅 구간(busy · `tokens.input==0`)에 `loading(… 교착 가능, #51)` 을 붙여 멀쩡한 워커를 교착으로
  오인하게 하던 것(#51 수정의 잔여). 라벨을 중립적으로: `starting(<경과 초>s · 첫 토큰 대기 — 수십 초 넘으면 #51 교착 의심)` — 경과 초는 `now − time.busy`.
  교착 단정 없이 경과 시간만 보여 준다(임계값 정책 없음). §9.10 의 `stop` 설명도 "`starting` 이 몇 분 지속되는 교착" 으로 맞춤.
  유닛 갱신 3개. 기본 475(모델 경로 무관).

## 2.1.3 — 2026-12-03

- **#77** `graph.sh` 워커가 `--cwd` 없이 루트로 만들어져 **서버 기본 로케이션**(호스트 `/home/pinion`, 보고 환경 `/root`)에서 돌던 것 — 호출자 cwd 기준
  상대경로 작업이 `NO_FILE` 인데도 `실패 0`·rc=0. `launch()` 가 `--cwd "$PWD"` 를 넘겨 swarm.sh(`--parent` 로 위치 상속)와 같게 호출자 cwd 에서 시작한다.
  usage 의 루트 세션 줄에 "(위치는 호출자 cwd)". 유닛 1개(수정 전 FAIL). 기본 475 · `--full` 539.

## 2.1.2 — 2026-12-03

- **#76** `jobj` 에 값 **중간**에 다른 `$JMARK` 를 품은 값을 넘기면: 따옴표 안이면 rc=0 인 채 쓰레기 문자열이 남고(조용한 오결과), 따옴표 밖이면
  `예상 밖의 입력 '@'` 이라 애매한 에러였다. 이제 둘 다 `json: 값 중간에 JMARK 가 있다 — 중첩 마커는 지원하지 않는다(안쪽부터 jobj 로 조립해 통째로 넘길 것)` 으로
  exit 2. README 계약대로 "`$JMARK` 로 **시작하는** 값만 원본 JSON" — 재귀 치환은 넣지 않음(안쪽부터 조립해 통째로 넘기는 방식이 지원 경로).
  유닛 3개(수정 전 2개 FAIL). 기본 474 · `--full` 538.

## 2.1.1 — 2026-12-03

- **#74** `graph.sh run` 이 실패 목록을 stderr 에 두 번(실행 중 `fail()` 로그 + 끝의 들여쓴 재출력) 찍던 것 — 5건 실패에 stderr 10줄, "실패 N" 으로
  세는 자동화가 2배가 됐다. 끝의 stderr 재출력을 뺀다: 실행 중 `[graph.sh] 실패: …` 로그(접두어로 구분)·stdout 의 `## 실패 목록`·`failures.txt` 는 그대로.
  유닛 1개(수정 전 2 → 후 1). 기본 471(모델 경로 무관).
- **거절 #75** 자식에게 `say` 하면 같은 답이 동기 출력 + `background-result` 로 두 번 오는 것은 문서대로 — SKILL.md §2 "자식은 실행이 끝날 때마다
  마지막 응답을 부모에게 보내고 부모를 깨운다. 여러 라운드면 여러 번 온다"(47행). `say` 도 한 번의 실행. 억제 옵션은 서버 동작이라 받지 않음.

## 2.1.0 — 2026-12-03

- **그래프 대시보드** (`graph.sh run <spec> --dash[=PORT]` / `--dash-linger S`): 팬아웃/팬인 그래프의 진행을 옵시디언 그래프 뷰처럼 중력으로 화면 중앙에 모이는
  원형 노드 클러스터(입력 노드 = 안쪽 큰 원, 워커 = 모체 둘레의 작은 위성, 상태는 색이 아니라 모양으로 구분)로 그리는 로컬 웹 페이지를 띄운다. 브라우저는 열지 않는다 — **run 의 stdout 첫 줄**에 주소와 "이 주소를 사용자에게 그대로 전달" 지시가 나오니
  그 줄을 전달하면 된다. 셸 도구의 background 로 돌릴 때는 출력 파일의 첫 줄을 읽어 전달. 서버는 **run 종료 뒤 `--dash-linger`(기본 600)초** 동안만
  더 있다 스스로 종료하는 일시 프로세스다(데몬 아님, 최대 수명 12h). `graph.sh` 가 `dash.sh serve` 를 띄운다.
- 새 스크립트 3개 + UI 1개: `dash.sh`(`serve <work_dir> --port N --linger S` / `snapshot <work_dir>` / `stop <work_dir>` — bash+nc 만,
  포트 점유 시 자동 +1 최대 20개, `dash.url`·`dash.pid` 기록) · `dash-state.sh`(`state <work_dir>` — 산편 조각을 state.json 한 줄로 조립, 요청마다 새로 읽는다) ·
  `dash.html`(외부 자산 없는 자기완결 단일 HTML — 옵시디언 그래프 뷰처럼 중력으로 모이는 원형 노드 클러스터(입력 = 안쪽 큰 원, 워커 = 모체 둘레의 위성, 상태는 모양으로만 구분),
  `/state.json` 을 1초마다 폴링, 정적 스냅샷 모드는 `__STATE__` 자리표시자).
  `graph.sh` 는 산편 조각(`plan.json`, `w/*`, `done`)을 남긴다.
- **제약**: `nc` 는 선택 — 없으면 라이브 대시보드 대신 run 종료 후 정적 스냅샷 `$WORK/dashboard.html` 경로가 첫 줄에 나온다.
  포트는 기본 4787, 점유됐으면 자동으로 +1(최대 20개 — 주소는 첫 줄의 실제 값). 서버는 로컬(127.0.0.1) 전용이고 런 종료 뒤 linger 초 뒤 스스로 죽는다.
- selftest: `selftest_dash.sh`(상태 조립·serve/snapshot/stop·`plan` 출력 무변화) 추가, `selftest.sh` 에서 호출 — 기본 검사 386 → 470(세션 안 실측, 세션 밖엔 세션 의존 검사가 SKIP; nc 없으면 serve 구간은 SKIP).
- 서버 실측(리드): OpenBSD nc 는 `-k`(busybox `-ll`)로 **하나의 리스너가 연결을 이어 받는다** — 요청마다 nc 를 다시 띄우면 재기동 공백에 연결이
  거부돼 폴링에 끊김 배너가 잠깐 떴다(40연발 0실패, 약 2.0s). `stop` 은 서버를 자체 프로세스 그룹으로 띄워 그룹째 종료한다(`set -m` + `kill -- -PGID`)
  — 전엔 `nc -k` 가 stdin EOF 뒤에도 살아 고아가 됐다. 클라이언트는 표준대로 `Connection: close`+`Content-Length` 를 지켜 본문을 읽고 스스로 닫는다
  (브라우저·curl). 전통 nc(-k 없음)만 예전 요청마다 재기동 루프로 돈다.
- 이 기능 자체를 opencode-team 으로 만들었다: 리드 1 + 워커 6(상태·서버·UI·graph·테스트·문서, 저가 모델 2종 교차)이 `decisions.md`(append 로그)·
  형제 메시지·리드 중계로 계약을 맞췄다. 리드가 잡은 통합 버그: 라이브 `GET /` 의 `__STATE__` 치환이 UI 폴링을 끄던 것, 시작 전 reduce 의 items 폴백,
  라벨 가로 오프셋 미반영. 워커 1명이 스크린샷 20장 읽기 한도로 세션이 죽어 새 id로 재스폰. UI 담당의 보고대로 이미지는 ≤3회.
- `jobj` 의 중첩 한계(상태 워커 실측): 문자열 중간에 다른 `$JMARK` 를 품은 배열을 raw JSON 으로 넘기면 파서가 깨진다 — 배열은 통째로 마커로 넘기고
  `jget`/`jcount` 로 재검증할 것(#이슈로 분리 예정).

## 2.0.9 — 2026-12-03

- **#73** SKILL.md §8B "워커는 … 답하고 원래 작업을 계속한다" 는 보장이 아닌데 보장처럼 적혀 있었다. 호스트에서 같은 모델·같은 지시로 5/5 계속 수행해
  "답만 하고 중단"은 재현되지 않았지만(보고 환경에선 3/3 중단), 모델·타이밍 의존인 만큼 문장을 사실대로: "계속하는지는 보장 없음 — 답 뒤 `wait`+`read`
  으로 산출물 확인, 남은 일은 다시 `send`". 코드 변경 없음(줄 수 동일).

## 2.0.8 — 2026-12-02

- **#72** `swarm.sh status` 가 목록 창을 `--limit 100` 으로 고정해 100개 넘는 tag 의 오래된 워커를 창 밖으로 밀고 `없음(생성 실패)` 로 오분류하던 것
  ("발사 101/101" → "워커 100개 — 없음 #1", rc=0; 가짜 서버로 결정적 재현). 창을 1000 으로 올리고(서버는 5000 까지 확인), 창이 가득 차면
  `목록 창(1000)이 가득 찼다 — '없음' 은 창 밖으로 잘린 것일 수 있다` 를 stderr 로 알린다. 워커당 순차 `info` 비용은 종전(범위 밖).
  가짜 서버 `session.list` 가 `limit` 를 실서버처럼 적용. 유닛 3개(수정 전 FAIL 확인). 기본 386(모델 경로 무관).

## 2.0.7 — 2026-12-02

- **#66** (b) 채택(관리자 결정): `graph.sh run --keep` 에서 요약 줄 뒤에 `유지된 세션 N: <sid> …` 한 줄로 남은 세션 id 를 나열.
  id 는 `ses_g<run>_<노드>_<항목>` 이라 그대로 노드·항목을 읽을 수 있어 `w/*.sid` 배치를 알 필요가 없다. `--keep` 없으면 출력 없음(종전).
  (a) 는 2.0.5 에서 적용. (c) `--keep-failed`(실패 워커 세션만 보존)는 관리자 결정으로 기각 — 실패 산출물은 `out/`·`failures.txt`·stderr 에 이미 남고 새 플래그 유지 부담이 더 큼. 유닛 3개. 기본 383(모델 경로 무관).

## 2.0.6 — 2026-12-02

- **#68** 워커가 띄운 백그라운드 잡이 실행 중인데 모델 턴이 없으면 `stop` 이 "중단할 실행이 없습니다(세션 idle)" 만 내고 끝나던 것 — 호스트 재현
  (`jobs` 에 `shell running`, `info` 는 idle, `stop` exit 1, 잡은 생존). 이제 `stop` 은 세 분기(interrupted·로딩·idle) 공통으로 그 세션의 잡을 나열해
  `띄워진 잡은 interrupt 로 안 끊긴다(team.sh kill … 으로 세션째 지우거나 기다림)` 을 stderr 에 함께 낸다(잡이 없을 때는 종전 출력).
  exit 코드不变. `interrupted` 뒤에도 남은 잡이 있으면 같 안내(#69 의 전경 명령 지적). 가짜 서버 `experimental.job.list`·`FAKE_JOB` + 유닛 7개.
  `info`/`ls` 의 state 정의(busy>idle)는 §7 문서대로라 변경 없음.
- **#69** (같은 수정으로 안내는 사실대로) 취소한 `--queue` 메시지가 interrupt 뒤 inbox 에 부활한다는 주장은 **호스트에서 재현 안 됨**
  (2개 큐잉→1개 cancel→stop→3s·8s 뒤 inbox 모두 남은 1개만). 서버 쪽 일시 동작으로 보임. 부모 통보 state 차이(completed/cancelled)도 서버 쪽.
- **거절 #70** `jobs` 가 "오류를 삼킴"은 거짓 — `job.list` HTTP 500 에 rc=1+사유(가짜 서버로 확인). interrupt 직후 빈 목록은 그 순간 서버가 빈 목록을
  돌려준 것(호스트에서 배경 잡은 정상 나열). 나열 지연 단서 문서 추가는 SKILL.md 증가라 안 함.
- **거절 #71** `lines` 의 `#` 주석 제외는 동작함 — 보고 파일은 비어 있지 않은 줄 16개 중 `#` 시작 3개를 빼 13개(보고자의 헤아림 오류).
  들여쓴 `  # c` 는 usage 의 "# 시작 줄 제외" 문서대로 항목. "실패 0 ≠ 품질 성공" 경고 추가는 설계 요청(실패=워커 실행 실패는 usage 에 이미 정의).
  기본 380 · `--full` 444.

## 2.0.5 — 2026-12-02

- **#67** `swarm.sh spawn f1 f2` 가 앞 파일을 조용히 버리고 마지막 파일만 발사하던 것(exit 0) — SKILL.md §9-10 "초과 위치 인자는 에러" 계약 위반.
  `parse()` 의 위치 인자가 2개 이상이면 즉시 err. `status <tag> extra` 도 같은 경로로 거절. 유닛 3개(수정 전 FAIL 확인).
- **#65** `graph.sh` spec 오류 진단·usage 모호함 (1번~3번 채택, 4번은 문서대로): `map rg = …` 처럼 `=` 앞에 낱말이 여러 개면
  "'=' 앞에는 id 하나만" 으로 정확히 안내(한글 id·`=` 없는 줄은 종전 문구). usage 의 `--cap` 에 "워커 출력 줄 수 상한", `--timeout` 에
  "워커 1개를 기다리는 한도 — 전체는 노드·웨이브 수만큼 곱해진다" 를 명시. 노드 옵션 위치는 usage 의 `"<지시>" [옵션]` 대로라 변경 없음.
- **#66** (a)만: usage 의 `--keep` 에 "기본은 완료 즉시 삭제 — 끝낸 워커에 사후 info/read/say 하려면 필요" 명시.
  (b) `--keep` 때 세션 id 목록 파일·(c) `--keep-failed` 옵션은 새 출력·새 옵션이라 needs-decision 으로 유보.
  기본 373 (모델 경로 무관 — `--full` 생략).

## 2.0.4 — 2026-12-02

- **#61** `wait` 타임아웃에 정지 판정 안내(stderr 한 줄) — 관리자 결정 B2 채택("책임은 코드가, 에이전트는 부담 없이").
  대기 전후 `session.get` 의 `time.updated`+`tokens` 를 비교해 변화가 없으면 `토큰 변화 없음(정지로 추정) → team.sh stop <sid> 후 같은 세션에 재지시`,
  있으면 `진행 중(토큰 변화 있음), 다시 team.sh wait` 를 stderr 에 출력. stdout(`running`/`idle`)·exit 124 는 그대로.
  기각한 대안: SKILL.md §7 한 줄 레시피(판단을 에이전트에 떠넘김) · `info` 에 갱신 N초 전 표기(판정 없음) · `--stall N` 새 플래그(계약 확장).
  긴 도구 실행(빌드·테스트)과 정지는 바깥에서 구별되지 않으므로 자동 종료는 하지 않고 안내만 한다. 가짜 서버 `FAKE_WAIT_PROGRESS` + 유닛 4개.
  기본 369 · `--full` 433.

## 2.0.3 — 2026-12-02

- **#63** `say` 가 타임아웃(exit 124)인데도 stdout 에 실행 중 뽑아낸 텍스트를 '답'으로 인쇄하던 것 — 앵커 캡처 직후 워커 텍스트가
  착지하는 레이스에서 직전 문장이 답처럼 보였다. 인쇄를 `rc=0` 조건으로 묶어 타임아웃이면 stdout 을 비운다(stderr 안내·exit 124 는 그대로.
  run failed/interrupted 의 `err` 경로는 보존). 가짜 서버 `FAKE_SAY_TO` 모드로 결정적 유닛 2개(수정 전 FAIL 확인).
- **#64** 그래프 전원 실패로 최종 `reduce` 의 입력이 0개일 때 `err` 로 죽어 stdout 이 0바이트 — usage 의 "최종 출력·⚠ 실패 목록·요약" 약속 위반.
  `run` 모드는 `fail` 로 실패 목록에 넣고 보고 블록까지 흐린다(헤더·배너·`## final (0개)`·실패 목록·요약·exit 1). `plan` 은 종전대로 err.
  유닛 3개(수정 전 FAIL 확인). 기본 365 · `--full` 428.

## 2.0.2 — 2026-12-02

- **#60** `inbox` 가 본문을 80자에서 말줄임 없이 잘라 `cancel` 대상의 지시 끝(`sleep 90` → `sleep 9`)을 잃던 것 — 호스트(장기 서버)에서 재현·수정.
  원인: `cut8(text, 80)` 은 문자 수로 자를 뿐 잘림 표시가 없다. fix: 80자 넘는 본문만 79자 + `…` 로 (줄바꿈 공백 치환도 자르기 전에).
  검증: 같은 본문으로 수정 전 `…: sleep 9` / 수정 후 `…: sleep …`, 유닛 2개(ASCII·한글). 기본 360 · `--full` 423.

## 2.0.1 — 2026-12-02

- **주석 전면 제거**(관리자 결정 — 주석은 코드가 바뀐 뒤에도 남아 거짓에 확신을 준다). `scripts/*.sh`·`json.awk`·`model.config.example`·`.gitignore`
  의 주석(줄 끝 주석·awk 블록 안 주석 포함)을 전부 지웠다. 이유·근거·실측은 커밋 메시지·CHANGELOG·이슈 코멘트에, 사용법은 `usage()` 에, 라이브러리 계약(`json.sh`·
  `json.awk`)과 `model.config` 키·환경 변수(`OC_BIN`·`TEAM_API_FLAGS`·`TEAM_FETCH_TRIES`·`TEAM_TIMEOUT`)·selftest 플래그(`--keep`)는 README 로 옮겼다.
  `swarm.sh`·`graph.sh` 의 usage 는 머리 주석 블록을 `sed` 로 출력하던 방식에서 `team.sh` 과 같은 heredoc 로 바꿨다(출력은 바이트 단위로 동일).
  동작은 무변화를 원칙으로 검증: 유닛 89/89 원본과 동일, usage md5 동일, `bash -n` 전 통과.
- **`read --tools` 가 도구 상태·exit·출력 첫 텍스트를 보여준다** (#58, 봇 처리): 원인은 json.awk `KI[]` 키 캐시가 같은 모양 `state` 객체가 반복되면
  어긋나 `jc1(st,"metadata")` = -1 이 되고 `sval()` 은 문자열 key 에 빈 값을 주는 것 — 그 도우미 대신 `NK/NC` 로 metadata 를 찾는다.
  실패한 도구도 `[tool shell] {…} → completed exit 2: ls: cannot access …` 로 보인다. 보고 중 "두 번째 도구부터 사라진다"는 부분은
  HEAD 재현 결과 과장이었다(같은 모양 도구 2개에서도 정상 동작 — 유닛으로 고정).
- **기동 직후 `model.list`/`agent.list` 가 잠깐 비는 구간을 재조회로 판정** (#59, 봇 처리): 비면 1초 간격으로 `TEAM_FETCH_TRIES`(기본 3)회 재조회한 뒤에만
  'provider 없음'/'agent.list 비어 있음' 을 낸다. 가짜 서버에 `FAKE_MODEL_LIST_EMPTY=N`/`FAKE_AGENT_EMPTY_FIRST=N`.
- **버전 정규화**: 자동 픽스 봇이 2.0.0 위에 1.6.5·1.6.6 을 올려 태그가 역행했다 — 두 태그를 지우고 이 변경(#58·#59 포함)을 2.0.1 하나로 묶는다.
  `SKILL.md` version ↔ git 태그 ↔ CHANGELOG 를 다시 일치시켰다.
- docs: SKILL.md §3 을 17줄에서 9줄로(호출법은 시스템 프롬프트에 있는 `subagent` 도구 설명과 같다 — 상속 차이·재지시·depth limit 예외만 남기고 번호는 유지),
  §1 표에 `state` 값, §10 에 '스크립트에는 주석이 없다' 원칙.


## 2.0.0 — 2026-12-02

- **python3 의존성 제거**(구조 변경이라 major). `team.sh`·`graph.sh` 의 모든 JSON 파싱, `graph.sh` 의 스펙 파서, selftest 하네스
  (`selftest_unit.py`·`selftest_swarm.py`)가 전부 bash + POSIX awk 로 바뀌었다. 공용 라이브러리는 `scripts/json.awk`(파서·직렬화기) 하나,
  `scripts/json.sh` 가 `jget`·`jlist`·`jcount`·`jhas`·`jtype`·`jtable`·`jrows`·`jjson`·`jobj`·`jrun` 으로 감싼다(항상 `LC_ALL=C awk`).
  쓰는 건 `opencode` CLI, coreutils, awk 뿐. `TEAM_PYTHON` 은 사라졌다(python 이 없어도 그대로 돈다).
- 동작은 그대로: 명령의 출력·종료 코드·에러 문구, selftest 의 PASS 이름 모두 유지. 스펙 파서는 옛 python 파서와 4,500건 무작위 대조 0 차이.
  504KB 응답 파싱 ≈35ms(mawk 1.3.4).
- selftest: 기본 **354 통과**(모델 호출 0, 약 50초, 4회 연속 확인). "python 없는 PATH" 검사 7개 추가 — 허용 도구 심링크만 있는 PATH 에서
  `model`·`info`·`ls`·`new`·`read` 가 돈다. 루트가 100개를 넘는 공용 서버에서 `ls --roots` 검사는 SKIP. `--full` 은 모델 호출 검사 포함
  (무료 한도 소진 시 exit 2 — 이번 릴리스에서는 한도 소진으로 끝까지 돌리지 못했다, 모델 호출 경로는 실서버 스웜·그래프 24/24 통과).
- docs: SKILL.md 타임라인 예제를 `jrows` 로, `TEAM_PYTHON` 문구 제거, experiments.md 기록.

## 1.6.4 — 2026-12-02

- **`stop --force` 의 의미를 되돌림**(관리자 결정). 1.6.2 에서 로딩 교착 세션을 `--force` 로 삭제하도록 확장했던 것을 제거 — `--force` 는
  '자기 자신도 중단 허용'의 뜻 그대로이고, 중단이 안 됐을 때는 exit 1 + `kill` 안내까지만. 세션 삭제는 `kill` 의 역할이다.
  (1.6.2 의 나머지 — `model.list` 폴백·`TEAM_API_FLAGS`·`info` 의 loading 표기 — 는 유지.)
- 1.6.3 은 자동 픽스 봇의 두 번째 실행(#52·#54·#55): 그룹 루프 상한, `swarm.sh status` 워커 0개 exit 1(`--allow-empty`), 빈 `agent.list` 는 경고로.


## 1.6.3 — 2026-12-02

- **이슈 정리 4차** (#52·#54·#55).
  - `graph.sh`: `reduce --group K --allow-partial` 에서 살아남은 항목 수가 K 의 배수가 아니면 마지막 그룹이 `AL[]` 범위를 넘어
    `unbound variable` 로 그래프 전체가 죽던 것(#52) — 그룹 상한을 원래 개수 `M` 대신 실제 남은 개수로.
  - `swarm.sh status`: 워커 0개 tag(오타·spawn 실패)가 성공 0·실패 0 + exit 0 으로 나와 자동화가 완료로 오인하던 것(#54) —
    안내 후 exit 1(`--allow-empty` 로만 0), 요약 앞에 `워커 N개` 총계.
  - `team.sh new`: `agent.list` 가 비는 서버 모드(`--standalone`/stdio)에서 `--agent` 검증이 policies 오진으로 항상 실패하던 것(#55) —
    빈 목록이면 경고만 하고 생성. `stop` 은 interrupt 호출 실패를 stderr 덤프 대신 상태 판단으로.
  - selftest: `--group 3` + 1개 누락(#52), 워커 0개 status/--allow-empty(#54), 빈 agent.list(#55) 유닛. 기본 355 · `--full` 419.

## 1.6.2 — 2026-12-02

- **이슈 정리 3차** (#49·#50·#51, 다른 세션 보고).
  - 파서: 값 플래그 **공백 형태**도 다음 `--x` 토큰을 값으로 삼키지 않는다(#49). `notify … --label --no-resume` 이 `--no-resume` 를
    라벨로 먹어 세션을 깨우던 사고, `--id --queue`, `--last --all`(뒤늦은 원인 오진) 모두 그 자리에서 "값이 필요합니다" 로 실패.
    `-` 로 시작하는 값은 `--k=-x` 형태만 허용(표준 getopt).
  - `new`. `--model` 검증은 `model.list` 가 비면(`--standalone`/stdio 서버) `opencode models` 로 대신하고, 그마저 없으면 원인을 정확히 표기(#50).
    `--cwd` 를 주면 `agent.list` 에 `location[directory]` 를 실어 그 디렉터리 기준으로 검증(빈 응답이면 원래 검증을 믿음). `TEAM_API_FLAGS` 로
    `opencode api` 뒤에 `--standalone` 등을 붙일 수 있다.
  - `stop`: `interrupt` 응답의 `interrupted:false`(평면·`data` 래핑 둘 다)면 exit 1, 세션이 busy 면 "로딩 중이라 중단 불가 — kill" 안내,
    `--force` 는 세션 삭제로 중단. `info` 는 busy·tokens 0 이면 `loading(교착 가능)` 으로 표기(#51).
  - selftest: 파서 A/C/D(#49), `TEAM_API_FLAGS`·model.list 빈 폴백·`--cwd` 에이전트 스코프·stop 로딩 교착/평면 응답(#50·#51) 유닛 추가.
    기본 256 · `--full` 319. 응답 형태 변화에 취약하던 stop 기대값을 중단 자체 확인으로 완화.

## 1.6.1 — 2026-12-02

- **플래그 파서 두 허점(1.6.0 에서 들어온 것)**: 값 없는 플래그에 `--queue=0` 처럼 값을 붙이면 값을 버리고 "켜짐"으로 반전하던 것(#47) →
  값 없는 플래그에 `=값` 은 에러. `--id=` 처럼 빈 값을 주면 다음 토큰(`--queue`)을 값으로 삼켜 `--id=--queue` 로 전송하던 것(#48) →
  `--k=v` 의 값은 `=` 뒤만 보고 비어 있으면 에러. selftest 기대(`--queue=1` 은 실패)와 코드가 일치.


## 1.6.0 — 2026-12-02

- **이슈 정리 2차** — 다른 세션들이 v1.5.x 에서 보고한 29건(메모: #12~#46)을 확인·수정. 스펙 파서가 바뀌어 마이너.
  - `graph.sh` 스펙 파서를 python 으로 옮김: UTF-8 BOM 제거(#31), 끝에 개행 없는 마지막 줄(#16), 지시 안의 `\"` 이스케이프(#17), 경로가 셸 글롭으로
    확장되지 않음(`set -f`, #32), 전방 참조·순환·한글 id 사유를 정확히(#18). 노드 옵션·최상위 옵션 검증: 알려진 옵션만, 값 필수,
    `--cap/--group/--repeat/--max-parallel/--timeout` 은 1 이상의 정수(#12, #24). 최상위 `--k=v` 지원.
  - `graph.sh` 실패 정책: 워커 실행 실패(outcome=failed)를 성공으로 세지 않고 오류 문구를 결과로 저장하지 않음(#34). 입력이 하나라도 없으면
    `reduce` 도 띄우지 않음(map 과 같은 정책, #14) — 부분 진행은 `--allow-partial` 만, 그때도 센티널 없이 "M개 중 K개 누락" 한 줄로만 알림.
    `--quiet` 도 stdout 과 최종 파일 끝에 실패 흔적(#15).
  - `team.sh`: `read --tools` 가 도구 이름을 `name` 필드에서 읽음(#13). `--cwd '~'` 확장(#20). 플래그 파서 공통: `--k=v`, `--` 종결자(#28),
    모르는 플래그·초과 위치 인자·값 없는 옵션은 에러(#27). `@json:` 마커를 프로세스별 무작위 토큰으로 바꿔 `@json:` 으로 시작하는 텍스트가
    변조되지 않고, `--cwd` 경로로 JSON 을 주입할 수 없음(#30). `say --queue` 는 현재 실행이 끝난 뒤 앵커를 잡아 직전 응답과 섞이지 않음(#33).
  - `swarm.sh`: `models` 는 프리셋이 하나도 없어도 목록을 계속 출력(#23). `split` 은 옛 `chunk_*.txt` 를 지우고 시작(#25).
    `--chunk-dir` 목록을 `sort -V`(#26, 100조각 이상). 청크 파일의 끝 개행 없는 마지막 줄도 읽음.
  - selftest: `OC_BIN` 해소 precedence 버그(`A || B && C`)로 PATH 값을 덮어쓰던 것 수정(#22). 기본 계층에 파서·인코딩·split/models 검사 추가,
    `--full` 에 `read --tools`(#13)·`say --queue`(#33) 실서버 검사. 유닛 140 · 기본 229(세션 밖 228 + skip 1) · `--full` 292.
  - 문서: §0 퀵스타트 모델(#40), §6.5 손자 예시(#36), §7 타임라인 하드코딩·정렬(#35, #39), §9.1 "바로 read"(#41), §9.9 `session list` 의 cwd 스코프(#42),
    README 명령 목록(#45)·그래프 보고 문구(#46), swarm-notes 에 MCP 도구 스키마 비용 노트(#21).


## 1.5.1 — 2026-12-02

- **이슈 정리** — 다른 세션들이 개발 중간 상태(작업 트리)에서 보고한 8건을 확인·수정:
  - #4 `send --id` → `TEAM_SEND_RETRY: unbound variable` / #5 `has_user_msg: command not found`: 둘 다 1.4.0 에서 이미 수정(유닛 테스트가 잡음, 두 버전이 섞인 파일 정리). HEAD 에서 확인 후 종료.
  - #6 `say`·`wait` 의 `--timeout` 값을 검증(1 이상 정수). 전엔 `timeout abc` 의 실패가 "세션 id 확인" 이라는 틀린 안내로 포장됐다.
  - #7 `python3` 이 없으면 `team.sh` 가 시작에서 명확히 끊는다(`TEAM_PYTHON` 으로 경로 지정). 전엔 파싱이 조용히 빈 값이 되어 `say` 가
    빈 오류로 종료했고, 에이전트가 그걸 보고 재시도해 같은 프롬프트가 중복 투입됐다. `say` 는 빈 오류로 끝나지 않는다.
    (`say` 의 재전송 루프는 free-limit 문자가 있을 때만 돌므로 중복의 직접 원인이 아니다. `--id` 자동 생성은 의도적 재전송과 구분이 안 돼 넣지 않음.)
  - #8/#10 selftest 가 세션 밖(CI·도커)에서 `OPENCODE_SESSION_ID` unbound 로 중단되고 거짓 실패를 내던 것 수정: 세션·설정
    (`WORKER_MODEL`·`SWARM_MODELS`·provider 없음) 의존 검사는 `SKIP` 으로 세고 요약 줄에 `skip=N`. `PATH 유실` 검사는 `whoami` 대신 `info` 로.
  - #9 `swarm.sh spawn --dry-run` 은 부모를 요구하지 않는다(세션 밖에서 프롬프트 미리보기 가능). tag 형식 검증을 환경 검증보다 먼저.
  - #11 `graph.sh`: 입력이 **전부** 실패한 `reduce` 는 워커를 띄우지 않는다(지어낸 결과 방지), 일부 실패면 리듀서에게
    '(없음 — 워커 실패)' 는 누락으로만 적으라고 지시. 실패가 있으면 최종 출력 맨 위에 경고 배너. `team.sh new` 는 `agent.list` 가
    0개일 때 원인(`policies` 의 `skill.use allow`)을 안내한다 — 서버 동작 자체는 OpenCode 쪽이라 여기선 완화만.
- selftest: 유닛 109 · 기본 183(세션 밖 182 + skip 1) · `--full` 242.


## 1.5.0 — 2026-12-02

- **`scripts/graph.sh` — 팬아웃/팬인을 자유롭게 조합하는 실행기** (이슈 #1). 스펙 한 줄 = 노드 하나(`<id> = <op> …`):
  `split <파일> N` / `lines <파일>` / `file <파일>`(항목 생성) → `map <노드> "지시"`(항목마다 워커 1개, `{{n}}/{{N}}`, `--repeat K` 역할 분할)
  → `reduce <노드…> "지시"`(한 워커에 통합, `--group K` 부분 팬인 = 계층 집계). 입력을 여럿 받는 `reduce` 로 분기→합류(다이아몬드).
  `plan` 은 노드별 항목 수·워커 수·최종 노드를 먼저 보여준다(세션 안 생김).
- **메인은 최종 출력만 본다.** 워커는 부모 없는 루트 세션이라 누구도 깨우지 않고, 대기(`wait`)·수집(`read`)·다음 단계 전달은 스크립트가
  한다. 셸 도구의 background 로 돌리면 메인에는 명령 1번 + 결과 1번. 워커가 자식을 직접 띄우는 방식(§6.5)은 워커당 호출 4~6배·중간 요약이
  전부 메인에 오는 것과 대비된다. 워커는 호출 1회(≈10K).
- 부분 실패는 `(입력 없음)`으로 이어가고 끝에 실패 목록(exit 1). 60KB 초과 항목·집계 입력은 거절(더 잘게 나누라고 안내).
  `--run-id`(결정적 id), `--keep`, `--quiet`, `--max-parallel`(기본 25, 웨이브), `--work`, 노드별 `--cap/--models/--agent`.
- selftest: 가짜 서버가 동기 실행까지 흉내(prompt → assistant 응답 + idle 이벤트, `session.remove`, `experimental.session.wait`)내도록 확장,
  그래프 38검사 합계 **104** (유닛). 기본 계층에 `graph.sh plan` 검사, `--full` 에 실서버 `run` 검사(워커가 루트인지 포함).
- 잡은 것(유닛 테스트가): `local a=$1 b=…${a}…` 의 확장 순서 버그, map/reduce 출력 경로(`out/`)를 `item_get` 이 못 읽던 버그.


## 1.4.0 — 2026-12-02

- **`swarm.sh spawn` 실패 격리 (이슈 #3).** 워커 하나의 생성·투입이 실패해도(30s 무응답 포함) 나머지는 발사되고
  끝에 `발사 N/M` 과 실패 목록을 찍는다(실패 시 exit 1). 전엔 `set -e` 순차 루프라 첫 `session.prompt` 무응답에
  발사가 조용히 죽어 "10개 생성 · 0개 투입" 상태가 됐다(실측).
- **같은 tag 재실행 = 빠진 워커만 채움.** 이미 user 메시지가 있는 워커는 다시 깨우지 않는다(전엔 재전송으로 전원을
  한 번 더 돌려 중복 보고·토큰 낭비). `status` 는 `미투입`(생성만 됨)과 `없음`(생성 실패로 번호가 빠진 것)을 집계한다.
- **`team.sh send` — 30s 무응답 시 1회 재시도.** `--id`(멱등 키)가 있을 때만(중복 위험 없음). `TEAM_SEND_RETRY`(기본 1, 0=끔).
  즉시 에러(HTTP 4xx/5xx)는 재시도하지 않는다.
- **`swarm.sh split <파일> N <outdir>`** — 빈 줄 경계를 우선해 N 등분(문단·표가 덜 잘림), 비어 있지 않은 줄은 하나도 안 잃는다.
- **`swarm.sh spawn --chunk-dir <dir> --task "할 일"`** — 파일 1개 = 워커 1개, 내용을 프롬프트에 넣어 바로 투입.
  "메인이 N개 생성 → 청크 투입 → 워커가 요약 → 메인으로 팬인"이 두 줄이 된다(빈 파일·숨김 파일 제외, 60KB 상한).
- **비용 수치 정정.** 모델 호출당 고정 컨텍스트는 ≈10K(대부분 캐시). "워커 1회 ≈38K/32K"는 4회 호출의 합이었다.
- selftest: `selftest_swarm.py` 추가(가짜 opencode 바이너리로 발사·격리·재실행·status·split·재시도를 서버 없이 검증),
  모델 호출 없는 스웜 검사를 기본 계층으로 이동 → 기본 131검사. 잡은 것: `set -u` 에서 `TEAM_SEND_RETRY` 미설정 시
  `send --id` 가 깨지던 버그, split 경계 오프바이원.

## 1.3.1 — 2026-12-02

- **§6.5 손자 띄우기 실측 승격.** depth-2 실측: 워커가 손자 생성(`parent=워커`)→전송→수신→요약→부모 보고 전 과정 성공.
  손자 `background-result` 는 부모(워커)에게 도착하고, 부모 `kill` 시 손자도 함께 삭제됨(재삭제 404). 2-hop 이상도 이 경로로 가능하지만
  `swarm.sh` 는 여전히 depth-1 전용 → 계층 그래프는 이슈 #1.
- **§9.10 강화 — `opencode` PATH 함정.** zsh 비로그인 셸에서 `opencode` 는 `command not found` (실측 2026-12-02).
  `team.sh` 는 `OC_BIN` 을 스스로 해소하므로 직접 호출 대신 그것을 쓰고, 불가피하면 `"$HOME/.local/bin/opencode"` 절대경로.
  오퍼레이션명은 `session.message.list` 이며 `message.list` 는 없다(JSON 아니면 오타).
- **§7 타임라인 레시피 추가.** `session.get` 의 `time` 은 비어 있어 완료 시각 검증에 못 쓴다.
  `session.message.list` 의 `user.created` → 마지막 `idle.created` 로 시작·종료·outcome 을 읽는 스니펫 문서화.

## 1.3.0 — 2026-12-01

- **`model.config` - 유일한 모델 지정 지점.** 스킬 폴더 안에 두는 bash 형식 설정: `SWARM_MODELS`(스웜 프리셋, 라운드로빈) ·
  `SELFTEST_MODEL` · `VARIANT_MODEL` · `FREE_MODELS` · `WORKER_MODEL`(`new` 이 `--model` 을 생략했을 때 쓸 기본 모델).
  `model.config.example` 를 복사해 쓰고, `model.config` 는 `.gitignore`. 스크립트와 SKILL.md·README 어디에도 provider/model id 가 남지 않는다.
- `team.sh model [swarm|test|variant|free|worker|all] [N]`: 설정 조회. `swarm.sh`/`selftest.sh` 는 이걸 통해서만 모델을 안다.
  `model.config` 가 없으면 `model` 명령에서만 example 값을 쓰며 한 번 안내한다.
- selftest: 스웜 워커 보고 검사가 템플릿(불릿 요약)과 충돌해 흔들리던 것 수정("요약 마지막 줄에 토큰"), `model.config` 검사 8개 추가.

## 1.2.1 — 2026-12-01

- **자기 개선 원칙 변경**: "그 자리에서 수정하고 푸시" → **"그 자리에서 gh 이슈"** (`gh issue create -R pinion05/opencode-team --title "[스킬] …"`,
  본문 상황/기대/실측/제안).
- **특정 환경에만 해당하는 내용 제거**: 외부 스킬 참조와 OpenCode 노출 절차(`skill.use` allow 목록)를 SKILL.md·README 에서 걷어냄.
- **selftest 기본 모델 → `opencode/big-pickle`** (OpenCode Zen 무료 라우터, cost 0, 도구 호출 확인). vibe-proxy 의존 제거.
  실측: 무료 한도(`provider.free-limit`)는 슬라이딩 토큰 예산 — 캐시된 가벼운 호출 14연속은 통과하지만 새 세션의
  캐시 안 된 호출(≈38K)이 쌓이면 소진. 그래서 ① 시작 전 프리플라이트 호출로 한도 소진을 exit 2 로 구분(회귀 실패=1),
  ② `team.sh say` 는 `provider.free-limit`/`provider.quota` 실패 시 대기 후 재전송(`TEAM_FREE_RETRY`=2, `TEAM_FREE_WAIT`=20s),
  ③ variant 검사는 variant 있는 무료 모델(`opencode/deepseek-v4.1-flash-free`)로 조건부 — big-pickle 은 variant 없음.
- `swarm.sh models` 가 무료 라우터를 따로 표시.
- **selftest 2계층**: 기본 = 모델 호출 0 검사 41개(수 초) · `--full` = 모델 호출 검사 포함 95개. 무료 라우터는 예산이 작아
  전체 실행이 중간에 소진될 수 있어, 한도 연속 2회면 exit 2 로 중단한다.
- selftest 기본 모델에서 vibe-proxy 의존 제거.

## 1.2.0 — 2026-12-01

- README 를 6챕터 설득 구조로 재편: 01 왜 불편한가 → 02 무엇이 달라지는가 → 03 왜 믿을 수 있는가 → 04 All in skill →
  05 시작하기 → 06 운영. 기술 명세보다 필요성·타당성(공감 장면, before/after, 자기 교정 기록)을 앞세웠다.
- 챕터별 배너 스트립 `assets/ch01~06.jpg` (1344×333, 4:1): Higgsfield `nano_banana_2_1`, 히어로와 같은 무채색 픽셀·하프톤 언어.
  모티프 — 허브·큐 라인 / 조립 / 체크 그리드 / 모놀리스 / 분기 경로 / 순환 루프.

## 1.1.5 — 2026-12-01

- README 에 "All in skill" 설계 원칙 추가(검증): 추가 설치 0(npm·pip·jq·curl 없음), 상시 주입 0(도구 카탈로그 0개 추가,
  본문은 호출 때만), 폴더 하나 제거 = 완벽 제거(외부 상태 파일 없음). 배지 3개 추가.

## 1.1.4 — 2026-12-01

- README 를 프로덕션 스타일로 재작성: 배너, 배지, "왜 필요한가", 퀵 스타트, 핵심 모델 6줄, 구성·레시피·실측 표, 검증·운영.
- `assets/banner.jpg`: OpenCode 시그니처 워드마크(`assets/logo.png`)를 Higgsfield `gpt_image_2_6` 으로 생성한
  무채색 픽셀·하프톤 배경(21:9)에 Screen 합성. 글자는 모델이 쓰지 않고 실제 로고를 올려 왜곡을 피했다.

## 1.1.3 — 2026-12-01

- **subagent 도구 자식 vs API 자식 동일성 측정**(E13): 보고 체인·팔로업 상호 운용은 동일하나
  ① API 자식은 모델 미지정 시 빈 값(실행 때 config 기본 모델, 부모 모델 아님) ② 부여 권한 미상속
  (`permissions` 명시로 해결) ③ `kind=subagent` 잡은 도구 호출에만 등록. §3 교정(1.1.0 의 "부모 상속" 서술은 도구 쪽에만 해당).
- **PATH 유실 보강**(E14): 백그라운드 서비스 재시작 후 이 세션 PATH 에서 `~/.opencode/bin` 이 사라져
  bare `opencode` 가 전부 실패한 사고. `team.sh`/`swarm.sh` 가 `OC_BIN` 절대경로를 해소. 재현 검사 회귀 추가.
- **세션 id 가드**: `send/read/say/…` 의 위치 인자가 빈 값이거나 `ses_` 가 아니면 API 호출 전에 차단 — 빈 sid 로
  호출하면 CLI 도움말이 그대로 새어 나오던 것 수정.
- selftest 정비: 기본 모델을 `vibe-proxy/zai-glm-5-3-flash` 로(zai-coding-plan 5시간 quota 소진으로 17검사가 동시 실패 —
  실측). 유닛 검사를 `scripts/selftest_unit.py` 로 분리(heredoc 속 파이썬 인용이 bash 구문을 깨뜨리는 사고 2회).
  `KEEP` 미초기화로 cleanup 이 죽어 세션이 남던 것 수정. 총 95검사(유닛 7 + 통합 88).
- 교훈(E14): `f() { … "문자열" }` 처럼 **한 줄 함수를 따옴표로 닫으면 bash 가 `}` 를 인식 못 한다** → 함수는 여러 줄로.

## 1.1.2 — 2026-12-01

- 흡수 누락 보완: `explore` 에이전트의 thoroughness(quick/medium/very thorough) 지시 방식을 레시피 A 에 복원.

## 1.1.1 — 2026-12-01

- `say`/`read`: **폭 없는 공백(U+200B 등)·BOM 만으로 된 답을 "텍스트 없음"으로 처리** — "아무 말도 하지 마"에 모델이
  보이지 않는 문자 하나를 답하는 경우(공급자가 빈 content 를 허용하지 않아서로 추정) `say` 가 빈 응답을 정상 출력하던 것 수정.
- selftest **종료 코드 수정**: EXIT 트랩 의 반환값이 종료 코드가 안 돼 실패해도 exit 0 이던 것 → 실패 시 exit 1.
  (1.1.0 태그는 이 구멍 때문에 실패 1건짜리 검사를 통과한 것으로 오판해 발사됨. 스크립트 본체는 정상.)
- selftest: `say`/`read` 메시지 추출 본문의 유닛 검사 7건 추가(모델 호출 없음) — 본문 수정 시 회귀를 즉시 잡는다.
  "텍스트 없는 응답" 통합 검사는 모델 순응 의존이라 3회 재시도 + SOFT 처리. 총 89건.

## 1.1.0 — 2026-12-01

`cheap-agent-swarm` 을 흡수 (워크플로 추가 = 마이너). 두 스킬이 같은 행동을 다르게 서술한 8개 항목을
실행해 정리하고(`references/experiments.md` E12) 그 결과로 본문을 맞췄다.

- 레시피 A 를 "병렬 스웜(저가 모델 fan-out)" 압축 레시피로: 모델 프리셋·2종 혼합·분할·발사·템플릿·수집.
- `scripts/swarm.sh` 추가: `models` / `spawn <chunks.txt>`(한 줄=`제목 :: 담당`, 모델 라운드로빈, 결정적 id,
  `--dry-run`) / `status <tag>`(워커별 상태 + 마지막 실행 결과).
- `references/swarm-notes.md` ← 스웜 운영 노트 이전 + 괴리 측정 기록.
- **교정**: `subagent` 도구에 `model` 지정이 반영된다(기존 "부모 상속" 설명은 틀림). 블록을 나눠도 워커 실행은
  병렬(밀리는 건 시작). 워커 1회 입력 ≈38K(32K 고정) — 프롬프트 길이는 비용 레버가 아님.
- 추가: 실패한 자식은 `state="error"` 로 통보. 중간 보고 후 끝난 워커의 재지시 절차. 재스폰(새 id) vs 재전송(같은 id).
- `team.sh`: 모든 API 호출에 30초 타임아웃(`TEAM_TIMEOUT`) — 고장 모델 자식에 prompt 가 180초+ 정체한 사례.
- §10 에 버전 규칙(원격 비교, 패치/마이너/메이저, 배포 절차) 흡수.
- 다이어트: §4 원시 호출 예시·§9 중복 2항목 제거. 본문 11,317→12,681 자 (두 스킬 합 14,370 → 1회 로드).
- selftest 82개 검사(스웜·고장 자식 포함).

## 1.0.4 — 2026-12-01

엣지케이스 배터리(`scripts/selftest.sh`, 65개 검사)를 4회 연속 돌려 잡은 것들.

- `team.sh` 전면 정비: 공통 플래그 파서, HTTP/CLI 에러를 한 줄 메시지로(기존엔 Python traceback).
- **침묵 사고 방지**: `--model`(provider/model[#variant])·`--agent`·`--cwd`·`--id` 를 생성 전에 검증.
 이전엔 `--model nogoodformat` 이 `nogoodformat/nogoodformat` 세션을, `--agent nosuchagent` 가 모델 없는
  세션을 조용히 만들었고, 상대 `--cwd` 는 서버 500 을 냈다(이제 절대경로로 해소).
- `say`: 실행 실패(`idle.outcome=failed`)·중단·텍스트 없음을 구분해 보고(기존엔 조용히 exit 0).
  직전 응답이 1.5초 안에 끝났을 때 재출력되던 버그 수정(마지막 메시지 id 앵커 방식).
- `kill`/`stop` 자기 자신 guard(`--force` 필요), `ls` 는 세션 밖이면 루트 기본, `read --last 0/abc` 거부,
  빈 제목·빈 텍스트 거부, `info` 에 마지막 실행 결과 표시.
- SKILL.md: 실측 팁 1건 추가(같은 세션에 `say`/steer 동시 발사 금지 — 모델이 일부 요청을 누락, 4회 중 1회),
  원시 API 항목 2개를 1개로 병합(텍스트 다이어트), 멱등 msg id 는 "세션이 1회 깨어남" 명시.
- `scripts/selftest.sh` 추가: 검증·생성·응답·전달·병렬·타임아웃·중단·목록·아카이브. 저가 모델 ~13회 호출.

## 1.0.3 — 2026-12-01

- §10 을 "스스로 성장하는 스킬" 선언으로 교체: 사용 중 불편·잘못된 정보·최적화 포인트가 보이면 수정하고 푸시.
  SKILL.md 텍스트 다이어트 원칙.

## 1.0.2 — 2026-12-01

- 스킬 노출 조건(`skill.use` allow 목록) 절차를 외부로 이동 (→ 1.2.1 에서 제거, 특정 환경 전용 설정)
  (스킬 설치·노출은 opencode-team 고유 주제가 아님).

## 1.0.1 — 2026-12-01

- OpenCode 노출 조건 문서화: `opencode.json` `policies` 의 `skill.use` allow 목록에 스킬을 추가해야
  로드된다(리로드만으론 안 됨). SKILL.md §10, README 설치 절차에 추가.

## 1.0.0 — 2026-12-01

- 최초 릴리스. OpenCode v2.4.3 실측.
- `SKILL.md`: 세션 모델(루트/자식/inbox/steer·queue/background-result), 통로 4가지,
  세션 생성·메시징·서브에이전트 간 통신·읽기·레시피·함정.
- `scripts/team.sh`: `new / send / notify / say / wait / read / inbox / cancel / ls / whoami /
  siblings / info / jobs / stop / kill`.
- `references/api.md`: `opencode api` 세션 관련 작업 치트시트.
- `references/experiments.md`: E1–E8 실험 기록 + 스크립트 제작 중 잡은 버그.
