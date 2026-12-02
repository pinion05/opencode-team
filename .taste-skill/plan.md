# opencode-team GitHub Pages — 플랜

kind: software — 개발자 도구(오픈소스 OpenCode 멀티 에이전트 팀 스킬). 페이지 언어: 한국어. 한 페이지.

## deal (plan line 2)
- hero `collage` (deal.mjs --type software --has ui): 텍스트 span-5, 제품 창(window) lit ground span-6 start-7, 결과 카드 루프.
- palette: **brand**(고객 자기 색) — bg #0a0a0a(로고 PNG 배경과 같게) · ink #f4f4f4 · accent #f4f4f4(모노톤: 액센트가 곧 흰색, 단추는 흰 바탕+검은 글자).
  1번 딜 `soot-pale-lime` 은 라임 액센트라 고객의 흑밍 픽셀 배너·로고와 충돌해 넘김.
- pairing `geist`(Geist + Geist Mono, display 500): 1번 `hanken` 은 "clinics, law, advice, agencies" 용으로, 모노스페이스 CLI 와 픽셀 워드마크인 이 고객과 맞지 않아 2번을 씀. 한글 글리프는 키트에 없어 `:root` 그대로의 폴백(system-ui)으로 렌더.
- radius `sharp`(개발 도구). nav `nav-mega` · footer `footer-columns` · close `close-type` · rhythm `space` · buttons `tonal` · mark `wordmark`(고객 로고 logo.png 로 대체).
- grounds (pick.mjs --effect grain-gradient): hero `bg-mist`, console `bg-band`, 나머지 plain.
- effect `grain-gradient`(effects.mjs pick --slots hero --quiet): 히어로 art 의 lit ground(그레이) 안, UI 뒤.
- moments: `counter-rolls`(proof), `pinned-chapters`(flow).
- card grounds: 없음 — 히어로 이펙트와 같은 id 를 카드에 쓸 수 없어(재고 재고 grain 은 focal) 설치 2x2 는 lit ground plain.

## voice card
Voice: technical-dry (copy-registers.md 2)
Pairs: 정확히, 차갑지 않게 / 확실하게, 큰소리 없이
Person: "우리"는 작업, "당신"은 받는 것; 기능 문장의 주어는 제품
Sentences: 8~16 어절, 설명이 필요한 곳만 한 문장 길게
Humour: 없음(히어로·FAQ)
House words: 세션, 워커, 팬인, 팬아웃, 투입, 보고
Never: 자기 칭찬, 이름 언어유희, 수치 나열

## fact sheet (레포에서)
- 무엇: OpenCode 세션끼리 메시지를 주고받고 싼 모델 워커를 병렬로 띄우는 스킬.
- 누구: OpenCode 로 에이전트를 여러 개 돌리는 개발자. 아닌 곳: 단일 질문·순차 작업.
- 오늘 대신: 세션 사이 복사-붙여넣기, 끝날 때까지 기다렸다 버리고 다시 띄우기.
- 차이: 전부 실측(E1~E14, v2.4.3), 회귀 검사 292개, 의존성 3개, 상시 컨텍스트 0, 제거 = 폴더 하나.
- 숫자: team.sh 명령 16개, 292(--full) / 230(기본, 모델 호출 0, 약 50초), 워커 10개 팬인 21초, 호출 1회 ≈10K 토큰, 그래프 데모 13회 호출 ≈138K·70초.
- 한계: 싼 모델 출력이 가끔 깨짐(2개 이상 일치 또는 재검증).
- 제안: MIT, git clone 한 줄. 주요 행동: "스킬 설치하기"(→ GitHub 저장소).

## screens
1. `hero` — OpenCode 에이전트 팀 스킬. 그림: 워커 세션 창(window) + 팬인 카드 루프(히어로의 하나된 루프). 1화면. entrance: 제목 줄이 먼저.
2. `#console` app-frame(bg-band) — 워커 목록과 열린 워커의 보고. 그림: window(ui) + chat(ui). 1화면(태블릿 2). loop: chat.
3. `#graph` split-text-left — 스펙으로 팬아웃·팬인. 그림: lanes 다이어그램(diagram, 펄스). 1화면.
4. `#flow` pinned-chapters(2화면) — 나누기→띄우기→합치기. 그림: 고객 챕터 일러스트 ch02·ch05·ch04(slot). moment: 단계가 하나씩 열리고 그림이 바뀐다.
5. `#proof` counter-rolls — 측정한 것만: 292·16·21. statement. moment: 숫자가 한 번 돈다. 1화면.
6. `#install` features-2x2(g2, 2화면) — 설치·의존성·로드·검증. 그림: files(실제 파일)·hub 다이어그램(opencode·python·terminal 실제 로고)·checklist·terminal-run(ui). loop: files.
7. `#faq` — 5문답. 그림 없음(허용 1회; 이웃은 install 과 close). 1화면.
8. `footer.closing` — close-type(큰 버튼) + footer-columns. 1화면.

## motion (why)
- hero entrance: 이름이 먼저, 그다음 할 일.
- collage 카드 루프: 팬인이 도착하는 모습을 보여준다.
- pinned-chapters(flow): 세 단계를 한 장소에서.
- counter-rolls(proof): 실측 수치가 한 번 돌고 멈춘다.
- hover: 모든 링크·카드·단추가 응답.

## Round log (consistency)
- R1 (1440+390): 15 FAIL. Console app collapsed: the band section is `display:grid; align-content:center` in the kit → `--g-screen`/rows override; band made full-bleed (`bg-bleed`) so the wrap sits on the page margin and the section holds one screen.
- R2: counter-roll cut-text was the font's content box (Geist 1.25em) poking into the 1em window → roll window 1.35em. Pinned-chapters: client strips are 4:1, so each visual = strip (4:1, contain) + a static terminal with the real output of the step's command; the frame's ground is the lit grey (3:1 to the dark terminal). Diagram cores take the primary button's look, hub spokes the secondary's (button-styles). `[bracketed]` text trips the kit's placeholder guard: no square brackets in visible copy (the `[tag] #n` title format is shown without brackets / replaced by `team.sh read`).
- R3: phones: every section back on the screen grid by carrying less (rows hidden under the hero cut, 3-line terminals, 56px banner, 2 footer columns, open cards on the page ground, `--hm: 2` for the flow, 320: `#proof --hm: 2`). Copy: "API key" claim removed by the maintainer; the four absences (no installed programs, no daemon, no hooks, no per-turn prompt pollution) lead the hero and the install cards.
- Pending: counts (292/230, group lines) to be re-measured once the python→sh conversion lands; README §04 dependency line (python3 → awk).
