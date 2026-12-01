# Changelog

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

- 스킬 노출 조건(`skill.use` allow 목록) 절차를 `local-skill-search` 로 이동. 이 스킬은 포인터 한 줄만 유지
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
