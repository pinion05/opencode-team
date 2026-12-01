# Changelog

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
