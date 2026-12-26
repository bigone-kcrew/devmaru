# 핀(고정 버전) 안내

> 킷은 이미지·패키지 버전을 **고정(핀)** 해 같은 설치가 같은 결과를 내게 합니다. 이 문서는 핀이 어디에 있고, 언제·어떻게 바꾸는지 적습니다.
> 관련: [DEVELOPING](DEVELOPING.md) · [RELEASING](RELEASING.md) · [GOLDEN](GOLDEN.md) · [THIRD_PARTY](../THIRD_PARTY.md)
> 아래 줄 번호는 이 문서를 쓴 시점(킷 1.12.2) 기준이니 `grep` 으로 다시 찾으세요. 값은 일부러 적지 않았습니다 — 값은 파일이 정본입니다.

## 1. 위치 표 (`kit/tree/…`)

| 구성요소 | 파일 · 찾는 방법 |
|---|---|
| n8n | `compose/n8n/compose.yml` 의 `image:` (`n8nio/n8n:<버전>`). 메이저 변경은 보호 로직이 있음(5절) |
| SFTPGo | `compose/sftpgo/compose.yml` `image:` |
| Ollama | `compose/ollama/compose.yml` `image:` |
| Uptime Kuma | `compose/uptime-kuma/compose.yml` `image:` — **선택 모듈, 운영에서 검증된 값이 아님**(6절) |
| Crawl4AI 엔진 | `compose/crawl4ai/compose.yml` 첫머리 `x-crawl4ai-image` 앵커. 게이트웨이 `@@PFX@@-crawl4ai-api:<태그>`(같은 파일) |
| Kordoc | **여러 곳이 한 버전으로 맞아야 함**: `compose/kordoc/package.json`·`package-lock.json`(의존성), `compose/kordoc/compose.yml` 이미지 태그, `compose/kordoc/Dockerfile` 의 `FROM node:<버전>`. `build_inputs_test.sh` 가 일치를 검사 |
| MarkItDown | `compose/markitdown/Dockerfile` 의 `pip install 'markitdown[…]==<버전>'`, 태그는 `compose/markitdown/compose.yml`(라벨과 실제 버전이 달라도 동작에는 영향 없음) |
| 파이썬 베이스 | `compose/markitdown/Dockerfile`·`compose/crawl4ai/api/Dockerfile` 의 `FROM python:3.12-slim`(digest 없음 — 시험의 허용 목록에 사유가 있음) |
| PostgreSQL·pgvector·pg_bigm (19.0 · 1.21.0 부터. 메이저 변경 보호는 `lib/pg-major-guard.sh`, 이행 안내 [POSTGRES](POSTGRES.md)) | `images/postgres/Dockerfile` 의 `ARG PG_BASE`(태그+digest)·`PGVECTOR_REF/SHA`·`PG_BIGM_REF/SHA`. 이미지 태그는 `compose/postgres/compose.yml`. `stages/30-config.sh` 의 `PGVECTOR_VERSION=` 은 표시용인데 이미지와 값이 다름(알려진 불일치, 읽는 곳 없음) |
| Golden(개발환경) 도구 | `golden/Dockerfile` 의 `ARG …_VERSION=`(uv·Node deb·pnpm·bun·glab·gh·Playwright·Claude Code·Codex·Paseo·Antigravity·ponytail·archify·agent-browser·superpowers 등)과 `ARG …_COMMIT=`·`…_SHA256=` |
| Golden 서드파티 재료 | `golden/fetch-upstream.sh` — 스킬·플러그인의 **커밋·sha256 이 여기에도** 적힘 |
| Golden 이미지 버전 | `golden/GOLDEN_VERSION`(킷 버전과 별개), 회차 검증 `golden/releases/<버전>.checks`(기대값은 Dockerfile ARG 에서 읽음) · 평가한 최소 버전·Paseo `golden/releases/mins.conf.seed`(설치 때 `mins.conf` 로, 이후 운영자가 관리) |
| SMB QUIC 커널 모듈 | `stages/56-smb.sh` 의 `QUIC_COMMIT`·`QUIC_VER` + `tree/samba/quic-dkms/dkms.conf` 의 `PACKAGE_VERSION` |
| 시험 기대값 | `tests/fixtures/versions.good.json` 등 일부 시험이 버전 문자열을 포함(핀을 바꾸면 시험 갱신) |

한 번에 핀 위치를 보려면 `dev/devmaru-dev pins`(도구 제공, 위치 목록은 `kit/PINS.list`).

| obsidian 모듈 `vault/*` | CouchDB·livesync-cli·Deno 이미지(태그+digest)와 생성기 커밋 — 올리는 순서는 [OBSIDIAN](OBSIDIAN.md) §9 |

## 2. 중복된 핀과 주의 (Golden 서드파티)

같은 값이 여러 파일에 있어 **한 곳만 바꾸면 빌드가 깨지거나 검증에서 떨어집니다.**

| 값 | 중복 위치 |
|---|---|
| ponytail 커밋 | `golden/Dockerfile`(`PONYTAIL_COMMIT`·`PONYTAIL_VERSION`) + `golden/fetch-upstream.sh` |
| superpowers·effective-html·ui-ux-pro-max 커밋 | `golden/Dockerfile` + `golden/fetch-upstream.sh` |
| archify·agent-browser 버전 | `golden/Dockerfile` + `golden/fetch-upstream.sh`(+ sha256) + `THIRD_PARTY.md` 표 |
| 도구 버전(Claude Code 등) | `golden/Dockerfile` + `tests/fixtures/versions.good.json`(일부) |
| Core 스킬 개수 | `golden/Dockerfile` 의 총량 검사(`ls …/skills | wc -l` = 숫자) — 스킬을 늘리거나 줄이면 이 숫자와 README·포털 문구도 |

## 3. 갱신 판단 기준

1. **운영 검증값 우선.** 운영 서버에서 이미 일정 기간 안정적으로 쓴 값을 킷에 옮깁니다. 운영에서 검증된 적 없는 «최신» 은 올리지 않습니다(예: 운영이 폐기한 서비스의 핀).
2. 보안 권고가 있으면 우선순위를 올리되 **메이저 변경은 별도 릴리스**와 백업·되돌리기 절차가 있을 때만.
3. 릴리스 조회(GitHub API 등)로 최신을 확인하되, 못 찾은 항목은 «확인 못 함» 으로 둡니다.
4. 이미지 태그만 바뀌는 변경은 정적 시험으로 충분하나, **`stages/`·Golden Dockerfile·유닛을 건드리면 VM 시험**([DEVELOPING](DEVELOPING.md) 3절).
5. Kordoc 처럼 새 설치 때 이미지를 **빌드**하는 서비스는 공개 전 `docker build` 한 번을 권장합니다(실제 빌드는 정적 시험이 못 봅니다).

## 4. 갱신 절차

1. 비교표 작성: 킷 값 · 운영 값 · 최신 · 보안 권고 · 반영 여부 · 근거.
2. 반영할 값만 `kit/tree` 에서 수정(위 1·2절의 모든 위치). `grep -rn "<이전 값>" kit` 로 잔여 확인.
3. `bash kit/tests/build_inputs_test.sh`(빌드 입력 정적 규칙) → `bash kit/check-release.sh` → 전체 시험.
4. Golden 핀이면 `golden/GOLDEN_VERSION` 과 회차 검증 파일, [GOLDEN](GOLDEN.md) 흐름(RC → selftest → canary) 을 따릅니다.
5. `kit/CHANGELOG.md` 에 «이미 설치된 서버에 미치는 영향» 과 «알려진 한계» 를 씁니다.

### Paseo 핀을 올릴 때

`golden/Dockerfile` 의 `PASEO_VERSION` 만 바꾸면 안 됩니다. Paseo 는 **평가한 값**(`golden/releases/mins.conf.seed` 의 `PASEO_EVALUATED`, 설치 뒤에는 서버의 `releases/mins.conf`)과 같아야 회차 검사(`<버전>.checks`)가 통과하고, 업스트림 새 버전이 평가값과 다르면 `golden update-all` 이 ① 에서 멈춥니다. 절차: ① 새 버전으로 `rc` 를 만들어 selftest·canary·회원 흐름을 확인(평가) ② 통과하면 Dockerfile 핀과 `mins.conf.seed` 의 `PASEO_EVALUATED` 를 같은 값으로(운영 서버는 `releases/mins.conf` 도)(설치된 서버의 `mins.conf` 는 값이 seed 보다 낮을 때 업데이트 단계 60 이 올립니다, 1.16.0) ③ 최소 버전 `MIN_*` 도 필요하면 올림 ④ [GOLDEN](GOLDEN.md) 흐름. 자동 평가 도구는 아직 없습니다.

## 5. n8n 메이저 변경 보호

n8n 은 2.x → 3.x 에서 암호화 키 재암호화·저장 폴더 이름 변경이 일어나 **되돌릴 수 없습니다.** 킷의 업데이트는 compose 를 덮어쓰고 서비스를 다시 올리므로, 핀을 올리면 기존 설치 전부가 영향을 받습니다. 그래서 `lib/n8n-major-guard.sh` 가 20 단계에서 compose 를 덮어쓴 직후 메이저를 비교해, 다르면 이미지 줄을 지금 값으로 되돌리고(`--n8n-major-ok` 일 때만 백업·검사 후 진행) 보류합니다. n8n 핀을 바꾸는 릴리스는 이 보호와 [N8N](N8N.md) 의 되돌리기 절차를 함께 점검하고, 설치 경로 변경이므로 VM 시험 대상입니다.

## 6. 알려진 불일치(기록)

- Uptime Kuma: 운영에서 쓰지 않아 검증된 값이 없음 — 킷에는 선택 모듈로 남아 있음.
- `tests/fixtures/versions.good.json` 의 n8n 항목 `constraints.major: "2"`·`resolved.version: 2.47.9` 는 **«고정 시험 입력» 의 예시 값**입니다. 실제 킷의 n8n 핀(3.x)과 다른 낡은 값이지만 `<접두어>-versions validate` 는 `constraints` 의 의미를 해석하지 않고 형식만 검사하므로(코드에 해당 처리 없음) 시험에는 영향이 없습니다. 이 픽스처의 값을 «실제 현재 핀» 으로 오해하지 말고, 매니페스트 스키마를 바꾸거나 n8n 메이저 핀을 올릴 때 이 항목을 함께 확인하세요.
- `PGVECTOR_VERSION`(표시용)이 이미지의 pgvector 버전과 다름.
- `tree/managed-mcp/bin/@@PFX@@-mcp-sync-*` 가 킷에 없는 `korean-law` 서비스를 참조함(동작 영향은 확인 못 함).

---
구현 상태 확인: `ls dev/devmaru-dev kit/PINS.list` — 없으면 위 1절의 파일에서 `grep -nE "image:|^ARG .*(VERSION|COMMIT|SHA)|^FROM |==" ` 로 직접 찾으세요.
