# 개발 가이드 (처음 맡는 개발자·AI 용)

> 이 문서만 읽고 구조 이해 → 시험 → 핀·모듈·서비스 추가/갱신 → 릴리스까지 갈 수 있게 쓴 안내입니다.
> 관련: [ARCHITECTURE](ARCHITECTURE.md) · [CONTRIBUTING](CONTRIBUTING.md) · [RELEASING](RELEASING.md) · [PINS](PINS.md) · [시험 안내](../tests/README.md) · [UPDATING](UPDATING.md)
>
> 경로는 소스 저장소 기준(`kit/…`)입니다. 설치된 서버의 tarball 에서는 `kit/` 가 최상위입니다.

## 1. 소스 구조

| 경로 | 역할 |
|---|---|
| `kit/tree/` | **동결된 정본** — 설치될 파일 전부(`@@PFX@@` 같은 토큰 포함). 직접 고치는 곳입니다 |
| `kit/stages/NN-*.sh` | 설치 단계(번호순, 재실행 안전). 표는 [ARCHITECTURE](ARCHITECTURE.md) |
| `kit/bin/devmaru-install` | 설치기(Python 표준 라이브러리만): 질문·`site.env` 기록·단계 실행 |
| `kit/lib/` | 렌더러 `devmaru_render.py`, 웹 설치 화면, `n8n-major-guard.sh` |
| `kit/config/` | `modules.list`(모듈·기동 순서·헬스 대기)·`networks.list` |
| `kit/tests/` | 시험([README](../tests/README.md)) · `kit/tests/render.py`(tree → 렌더 결과, 시험용) |
| `kit/docs/` · `kit/tools/` · `kit/windows/` | 문서 · 관리자 PC 도구(`devmaru-fleet`, `devmaru-migrate-live`) · Windows 보조 |
| `kit/FILES.list` | **tarball·공개 저장소에 담는 최상위 항목**(한 곳). 바꾸면 설치된 서버의 `update` 가 기대하는 레이아웃(`VERSION`·`install.sh`·`CHANGELOG.md`·`tree/…`)이 유지되는지 확인 |
| `kit/make-kit.sh` · `make-repo.sh` · `make-repo-from-tarball.sh` · `repo-release.sh` | tarball 만들기(**소유자 작업 폴더·공개 저장소 둘 다 `bash kit/make-kit.sh [출력 폴더]`**, 기본 출력은 소유자 폴더 `<루트>/out`·공개 저장소 `./out`) · 공개 저장소 트리 만들기(`make-repo.sh`, **소유자 작업 폴더에만 있음**) · 만들어 둔 tarball 에서 저장소 트리 만들기(소유자 폴더) · 저장소 루트 `release.sh` 의 원본(공개 저장소의 `./release.sh` — `make-kit.sh` 와 같은 내용의 tarball 을 만드는 단순 판) |
| `kit/check-release.sh` | 릴리스 전 점검(비밀 패턴·내부 이름 잔여·렌더·문법). 실패하면 비-0 |

**`kit/tree` 가 정본입니다.** 예전에는 운영 서버 파일을 치환해 tree 를 생성하는 파이프라인이 있었지만 은퇴했고, 지금은 tree 를 직접 수정합니다.

## 2. 운영 서버에서 고친 것을 킷에 반영하는 절차

운영 서버에서 먼저 고쳐 검증한 변경은 킷에 수동으로 옮깁니다(자동 반영 없음).

1. 서버 파일과 `kit/tree` 의 대응 파일을 비교합니다. 서버 파일의 실제 접두어·브랜드·도메인은 토큰(`@@PFX@@`·`@@BRAND@@`·`@@DOMAIN@@` …)으로 바꾼 뒤 `diff -u` 합니다(토큰 목록은 ARCHITECTURE «이름 체계»). 소유자 쪽에 읽기 전용 비교 도구가 있을 수 있으나 **공개 저장소에는 없습니다**.
2. 차이 중 **가져올 것만** 골라 `kit/tree` 를 수정합니다. 운영 전용 줄(특정 조직 이름·주소·GPU 블록 등)은 가져오지 않습니다.
3. 시험: `kit/check-release.sh` 와 관련 시험(아래 3절).
4. `kit/CHANGELOG.md` 의 `## 미공개 (X.Y.Z 예정)` 절에 기록합니다(형식은 [RELEASING](RELEASING.md)).

## 2a. 정적 점검·훅·CI (`dev/ci-lint.sh` · `dev/hooks/pre-commit` · `.github/`)

- `bash dev/ci-lint.sh bash-n|pyast|shellcheck` — 모든 셸 스크립트의 문법(`bash -n`)·파이썬 문법(`ast.parse`)·shellcheck(경고는 비차단, 요약만). 저장소 루트에서 실행하며 CI 가 같은 명령을 씁니다.
- `dev/hooks/pre-commit` — 스테이징한 «추가된 줄» 에서 비밀 패턴과 로컬 `.devmaru-denylist` 단어(예시: `dev/denylist.example`)를 찾아 커밋을 막습니다. 설치(저장소 루트, 한 번): `ln -sf ../../dev/hooks/pre-commit .git/hooks/pre-commit`.
- `.github/` — 이슈·PR 템플릿과 `workflows/ci.yml`(`check-release.sh` · `run-all.sh --fast` · `ci-lint.sh` · `devmaru-dev pins`)입니다. 공개 저장소에서 PR 마다 돕니다.

## 3. 시험 실행

| 목적 | 명령 |
|---|---|
| 릴리스 점검 | `bash kit/check-release.sh` |
| 전체 시험 | `bash kit/tests/run-all.sh [--fast] [패턴]` (도구 제공 — 아래 «구현 상태 확인») |
| 한 점검+시험 묶음 | `dev/devmaru-dev check` · `dev/devmaru-dev test <이름>` |
| 개별 셸 시험 | `bash kit/tests/<이름>_test.sh` |
| 개별 파이썬 시험 | `python3 -I kit/tests/<이름>_test.py` |

- 시험은 **장비가 필요 없습니다.** 운영 경로(`/opt`·`/srv`·`/etc`)를 임시 «가짜 root» 로 바꾸고 docker·nft 등은 호출만 기록하는 가짜 명령을 씁니다(`kit/tests/admin_fake_lib.sh`).
- 가짜 도구가 가리는 것(실제 docker 기동·Caddy 동작·nft·실제 설치)은 **VM 에서만** 확인됩니다. VM 시험은 릴리스마다가 아니라 **설치·업데이트 경로(`stages/`·`bin/`·`install.sh`·Golden Dockerfile·systemd 유닛)를 바꿨을 때만** 하고, 일회용 VM(예: LXD·Lima)에서 새 설치와 이전 버전 → 새 버전 `update` 를 한 번씩 돌린 뒤 VM 을 지웁니다. compose 이미지 태그만 바꾼 변경은 정적 시험으로 충분합니다(`build_inputs_test.sh`).
- 시험에는 **고정 사본**을 입력으로 쓰세요(`kit/tests/fixtures/`). 운영 파일을 원본으로 쓰면 그 파일이 갱신될 때 시험이 깨집니다.

## 4. 추가·갱신 체크리스트

**모듈 추가** (최근 `crawlguard`·`mail` 이 건드린 파일을 근거로 정리):

| 대상 | 파일 |
|---|---|
| 모듈 등록 | `kit/config/modules.list` — `이름\|종류\|compose 디렉터리\|기다릴 컨테이너\|대기 초\|필수\|의존\|설명` (대기 초 = 헬스 대기, `service-update`·점검이 읽음) |
| 설치기 | `kit/bin/devmaru-install` 의 `OPTIONAL` 목록·모듈 설명(질문 화면)·설치 끝 안내 · 새 설정 키는 `write_site` 의 키 목록(`site.env` 보존 규칙은 5절) |
| 단계 | `kit/stages/NN-<이름>.sh`(번호 위치 중요: 의존 단계 뒤) · env 생성은 `30-config.sh` |
| 웹 노출 | `kit/tree/caddy/modules/<이름>.caddy` + `kit/stages/50-caddy.sh` 조합 줄(`crawlguard` 는 `Caddyfile.tmpl` 도) |
| 서비스(compose) | `kit/tree/compose/<이름>/compose.yml`(외부 네트워크 `@@PFX@@-service-net`) · 필요하면 `networks.list` |
| 호스트 도구·유닛 | `kit/tree/host/sbin/@@PFX@@-<도구>` · `host/scripts/` · `host/systemd/*.service\|timer` · `host/etc/…` 기본 설정(`--ignore-existing` 으로 배포돼 운영자 수정이 보존됨) · 필요하면 `kit/tree/links.list` |
| 점검 | `kit/tree/host/sbin/@@PFX@@-doctor`(`has <모듈> && ctr <컨테이너>`) · `@@PFX@@-setup-check` 의 `LABELS`·항목 |
| 백업 | 서비스 데이터는 `/srv/<접두어>/services/<이름>/data` 규약이면 서비스 갱신 백업이 포함 · 복구 대상은 `@@PFX@@-dr-backup-create`·`@@PFX@@-restore` 확인 |
| 서비스 갱신 | compose 모듈은 `modules.list` 만 맞으면 `service-update` 대상(별도 코드 없음) |
| 포털·도구 | 도구 카드는 `@@PFX@@-portal-sync`(켜진 kordoc·markitdown·crawl4ai 만 자동) · 안내 페이지 `kit/tree/portal/*.html`·`kit/tree/ops/index.html` |
| 문서 | `kit/docs/<이름>.md` + `README.md` 표 + `INSTALL.md`·`OPERATIONS.md` 해당 절 |
| 시험·기록 | `kit/tests/<이름>_test.sh`(또는 `.py`) · `kit/CHANGELOG.md` |

`dev/devmaru-dev scaffold module|service <이름>` 이 뼈대를 만들어 줍니다(도구 제공). 마지막에 `kit/check-release.sh` 로 토큰·내부 이름 잔여·렌더링을 확인합니다.

**핀(고정 버전) 갱신**: 위치·판단 기준·절차는 [PINS](PINS.md). **서비스 이미지 추가**는 모듈 추가에 더해 핀 표에 줄을 추가합니다.

## 5. 서버 쪽 규약 (킷이 설치한 도구를 고칠 때)

- **수렴형**: 단계·도구는 여러 번 실행해도 같은 결과여야 합니다(`update` 는 모든 단계를 다시 실행).
- **`--plan` 기본**: 상태를 바꾸는 도구는 기본이 «계획만 보여 주기»이고 `--apply`/확인을 요구합니다(`service-update`·`firewall`·`devmaru-install --plan`).
- **백업 먼저**: 데이터를 건드리는 도구는 백업 → 적용 → 헬스 → 실패 시 되돌림(`service-update`, n8n 메이저 보호).
- **해시로 상태 판정**: 파일을 덮어쓸지는 내용 해시·기록 파일로 판단하고, 관리자가 고쳤을 수 있는 파일(`host/etc`, `/ops` 안내 페이지)은 `--ignore-existing`·«있으면 그대로 둠».
- **`site.env`**: 설치기가 다시 쓰되 알려진 키 + 목록 밖 키(관리 도구가 적은 값)는 보존합니다. 단 이름에 `PASSWORD·SECRET·TOKEN·KEY·CREDENTIAL` 이 있거나 `_URL` 로 끝나는 키는 **보존되지 않으므로**, 그런 이름의 새 키는 `write_site` 의 키 목록에 넣어야 합니다(`bin/devmaru-install` 의 `SITE_SECRET_RE`).
- 웹 관리 도우미는 root 로 돌지만 uid 를 바꾸는 명령(`setpriv --reuid`·`runuser`·`su`·`sudo -u`)을 쓰면 안 됩니다([ARCHITECTURE](ARCHITECTURE.md) 해당 절, `safedir_test.sh` 가 막음).

## 6. 자주 하는 실수

| 실수 | 대처 |
|---|---|
| 셸 `echo "a -> b"` 를 **따옴표 없이** 쓰면 `>` 가 리다이렉트가 되어 파일이 생김 | 문구는 항상 큰따옴표 안에, 화살표·`>` 는 피함. 원격·컨테이너로 보내는 명령은 `-w /tmp` 같은 안전한 작업 폴더 |
| `echo` 안의 **따옴표 없는 괄호** `(…)` 는 문법 오류로 뒤 명령이 안 돎 | 큰따옴표로 감싸고 `bash -n <파일>` 로 먼저 검사(check-release 가 stages·install*.sh 에 `bash -n` 수행) |
| 운영 파일을 시험 입력 원본으로 사용 | `kit/tests/fixtures/` 고정 사본 사용 |
| 치환·패치를 «일치 횟수 확인 없이» 적용 | 한 번 바꿀 곳이면 **정확히 1회** 일치할 때만 적용하고 0회·2회 이상이면 실패시킵니다(0회 = 기준 문자열이 이미 바뀜, 2회+ = 엉뚱한 곳까지). 옛 패치 체계의 `R(old, new, n=1)` 이 이 규칙을 강제했고(보관본, 공개 저장소에는 없음), 새 일괄 치환 스크립트도 같은 규칙을 지키세요 |
| 접두어·조직 이름을 코드에 직접 씀 | `@@PFX@@` 등 토큰. `check-release.sh` 가 잔여를 잡음 |
| 설치된 파일 모드가 git 에 없음 | git 은 실행 비트 외 권한을 보존하지 않으므로 비표준 모드는 `kit/PERMS.list` 로 관리(도구 제공) |

---
구현 상태 확인: `ls kit/tests/run-all.sh dev/devmaru-dev dev/release.sh kit/PERMS.list kit/PINS.list` — 없는 파일의 기능은 아직 구현 전이니 이 문서의 수동 절차(개별 시험 명령·`kit/check-release.sh`)를 쓰세요.
