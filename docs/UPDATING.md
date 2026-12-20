# 업데이트 가이드 (관리자용)

> 자세한 서비스별 절차는 [SERVICE-UPDATE](SERVICE-UPDATE.md), 개발환경 이미지는 [GOLDEN](GOLDEN.md), 일상 운영은 [OPERATIONS](OPERATIONS.md) 4절. 핀 값 자체는 [PINS](PINS.md).

## 1. 업데이트 전 점검

- [ ] `sudo <접두어>-update --check` — 새 릴리스와 **변경 내역**(현재 버전 이후 전부)을 읽습니다. «알려진 한계»·«이미 설치된 서버» 안내를 꼭 읽으세요. 아무것도 바꾸지 않습니다.
- [ ] `sudo python3 /opt/devmaru-kit/bin/devmaru-install --plan --config /etc/<접두어>/site.env` — 단계별 할 일 계획(변경 없음). `update` 자체에는 `--plan` 옵션이 없습니다.
- [ ] `sudo <접두어>-doctor` 가 통과(또는 아는 경고만).
- [ ] `sudo <접두어>-backup-run` 으로 백업(특히 PostgreSQL·n8n·SFTPGo 데이터).
- [ ] `sudo <접두어>-member-update-all --check` — 작업 중인 회원(BUSY) 확인. 회원이 많은 시간대는 피합니다.
- [ ] `/etc/<접두어>/site.env` 와 compose 를 직접 고친 곳이 있으면 아래 3절 확인.

## 2. 명령

| 하고 싶은 일 | 명령 |
|---|---|
| 확인만 | `sudo <접두어>-update --check` |
| 적용(변경 내역 → 확인 → 적용) | `sudo <접두어>-update` (`--yes` 는 질문 생략, `--force` 는 같은 버전 재적용) |
| 지정 릴리스 | `sudo <접두어>-update <tarball 주소>` — 되돌릴 때도 같은 방법 |
| 적용 뒤 회원 컨테이너 갱신 | `sudo <접두어>-member-update-all --check` → `sudo <접두어>-member-update-all` |
| 서비스 하나만 | `sudo <접두어>-service-update <서비스> --plan` → `--apply` ([SERVICE-UPDATE](SERVICE-UPDATE.md)) |
| Golden(개발환경 이미지) | 킷 업데이트로 버전이 바뀌면 빌드, 검증 흐름은 `sudo <접두어>-golden update-all` ([GOLDEN](GOLDEN.md)) |
| 점검 | `sudo <접두어>-doctor` |

- **배포처**: 기본 GitHub 릴리스(`bigone-kcrew/devmaru`). `DEVMARU_SOURCE=gitlab`·`DEVMARU_GH_REPO` 환경변수로 바꿀 수 있습니다. tarball 은 `.sha256` 이 다르면 중단됩니다.
- **채널**: `site.env` 의 `UPDATE_CHANNEL`(기본 `stable`)·`CHANNEL_URL`·`CHANNEL_PUBKEYS`. 현재 latest 매니페스트가 게시되지 않았고 업데이트 도구가 채널을 읽지 않아 stable 과 동작이 같습니다. 상태: `sudo <접두어>-versions status` ([OPERATIONS](OPERATIONS.md) «업데이트 채널»).
- **n8n 메이저 보호**: 새 핀의 n8n 메이저가 실행 중인 것과 다르면 n8n 만 **지금 이미지로 보류**됩니다(`--yes` 여도). 올리려면 `sudo <접두어>-update --force --n8n-major-ok`(1.12.2 이상의 update) — 먼저 n8n DB·데이터를 백업·검사하고 실패하면 중단합니다. 되돌리기와 한계는 [N8N](N8N.md).
- 업데이트 중 서비스가 잠시 재시작됩니다. PostgreSQL 주 버전 변경은 지원하지 않습니다.

## 3. 로컬 수정이 덮이는 곳 / 보존되는 곳

코드(`stages/20-deploy.sh`·`30-config.sh`·`bin/devmaru-install`)에서 확인한 동작입니다.

| 대상 | update 때 |
|---|---|
| `/opt/<접두어>/scripts`·`/usr/local/sbin`·`/usr/local/bin`·`/etc/systemd/system` 의 킷 도구·유닛 | **덮어씀**(rsync). 직접 고친 도구는 사라지므로 복사본을 따로 두세요 |
| `/opt/<접두어>/compose/*`(이미지 태그 포함)·`images/`·`caddy/`·`managed-mcp/`·`member-tools/`·Golden 소스 | **덮어씀**. compose 태그를 직접 고쳐도 다음 update 가 릴리스 값으로 되돌립니다(서비스 단위로 올리려면 `service-update`) |
| `/etc/caddy/Caddyfile` | 템플릿+모듈로 **다시 생성**(이전 파일은 `Caddyfile.bak.<시각>`) |
| 비밀·env (`/opt/<접두어>/config/env/*.env`, `/etc/<접두어>/secrets/`) | **유지**(이미 있으면 안 건드림) |
| `/etc/<접두어>/site.env` | 다시 쓰되 알려진 키와 **목록 밖 키는 그대로 보존**. 단 이름에 `PASSWORD·SECRET·TOKEN·KEY·CREDENTIAL` 이 있거나 `_URL` 로 끝나는 키는 목록에 없으면 보존되지 않습니다 |
| `/etc/<접두어>/` 아래 기본 설정(공개 샌드박스 설정·앱 한도 등, 킷의 `host/etc`) | 없을 때만 생성(`--ignore-existing`) — **관리자 수정 유지** |
| 운영 안내 페이지(`/srv/<접두어>/admin-ops/site/index.html`) | 이미 있으면 **그대로**(새 판은 파일을 지우고 단계 재실행) |
| `host/sudoers`→`/etc/sudoers.d/`, `host/sshd`→`/etc/ssh/sshd_config.d/`, `host/pam`→`/usr/share/pam-configs/`, `host/profile.d`→`/etc/profile.d/`, `host/libexec`→`/usr/local/libexec` | **덮어씀**(sudoers·sshd 는 검증 실패 시 되돌림). 직접 고친 sudoers·sshd 드롭인은 같은 파일 이름이면 사라집니다 — 별도 이름의 파일로 두세요 |
| `/opt/<접두어>/bootstrap`·`samba`·`n8n-workflows`·`config/agent-defaults` | **덮어씀**(킷 것으로 동기화) |
| `/opt/<접두어>/AGENTS.md` | 킷의 AGENTS.md 로 **다시 생성** |
| `managed-mcp/remote-services.json`(켜 둔 외부 MCP 서비스 목록) | 1.13.0 부터 **유지**(이미 있으면 덮어쓰지 않음). 같은 폴더의 `remote-services.candidates.json`·도구는 킷 것으로 덮어씀 |
| 킷에서 **삭제된** 옛 파일 | **서버에 남음** — 배포 동기화(rsync)에 `--delete` 가 없습니다. 쓰지 않는 옛 도구는 손으로 지우세요 |
| Golden 이미지(단계 60) | 새 `GOLDEN_VERSION`(예: 1.4.0)의 이미지(`<접두어>-dev:<버전>`)가 없으면 **업데이트 중에 새로 빌드**합니다(수십 분·인터넷 필요, `golden` 모듈을 뺀 설치는 빌드 안 함). 포인터(`GOLDEN_IMAGE`)는 이전 킷 이미지를 가리킬 때만 새 버전으로 옮기고, 운영자가 `promote` 로 **더 높은 버전**을 올렸으면 그대로 둡니다. `releases/mins.conf` 는 없을 때만 만듭니다 |
| 1.14.0 obsidian 모듈 | `MODULES` 에 없으면 **아무것도 바뀌지 않음**(도구·훅 파일만 추가, 회원 컨테이너 재생성·Golden 재빌드 없음, 폴더·컨테이너·Caddy 조각·타이머 없음). 켜기는 업데이트와 별도 — [OBSIDIAN](OBSIDIAN.md) |
| 실행 중인 회원 컨테이너 | 바뀌지 않음 — `member-update-all`(또는 `golden update-all`) 필요 |

`<접두어>-update` 는 받은 킷을 설치 때와 같은 고정 위치 `/opt/devmaru-kit`(접두어와 무관한 이름)에 두고 읽습니다(현재 버전 = `/opt/devmaru-kit/VERSION`). 그 폴더를 지우거나 옮기면 현재 버전을 `0.0.0` 으로 읽습니다.

보존하고 싶은 수정은 가능하면 `site.env` 의 설정 키나 `host/etc` 계열 설정 파일로 하고, 도구·compose 를 고쳤다면 업데이트 뒤 다시 적용하거나 킷에 반영(DEVELOPING 2절)하세요.

## 4. 되돌리기

| 범위 | 방법 |
|---|---|
| 킷 전체 | 이전 릴리스 주소로 `sudo <접두어>-update <이전 tarball 주소>`(+ `--force`). 데이터 형식이 바뀐 변경은 되돌려지지 않으니 **백업**으로 복원(`<접두어>-restore plan`) |
| 서비스 하나 | `service-update` 가 실패하면 자동으로 되돌림. 수동: `<접두어>-rollback/<서비스>:<시각>` 이미지 태그와 `/var/backups/<접두어>/service-update/` 백업 |
| n8n 3.x → 2.x | n8n 보호가 만든 `/var/backups/<접두어>/n8n-pre-…/` 백업에서 복원([N8N](N8N.md)) |
| Golden | `sudo <접두어>-golden rollback`(마지막 승격 이전 포인터) |

> ⚠ **`obsidian` 모듈을 켠 서버를 `obsidian` 모듈이 없는 버전(예: 1.13.0)으로 되돌릴 때**는 먼저 모듈을 끄세요: `site.env` 의 `MODULES` 에서 `obsidian` 을 빼고 설치기를 다시 실행(회원 데몬과 `vault-couchdb` 가 멈추고 Caddy 조각이 깔끔히 빠집니다). 그냥 `update --force` 로 되돌리면 옛 버전은 이 모듈을 몰라 vault 컨테이너가 계속 돌고 vault 호스트의 Caddy 조각이 사라집니다(데이터는 보존). 시험 VM 에서 확인한 동작입니다.

## 5. 사후 지원이 없을 때

- 새 릴리스가 오지 않아도 서버는 계속 동작합니다. 보안 권고가 있는 서비스는 `service-update` 로 개별 갱신하되, 변경 전 [PINS](PINS.md) 의 판단 기준(운영 검증값 우선, 메이저는 별도 백업)을 따르세요.
- 이슈·진단 묶음: [SUPPORT](SUPPORT.md).

---
구현 상태 확인: `ls kit/tree/host/sbin/@@PFX@@-update kit/tree/host/sbin/@@PFX@@-service-update kit/tree/host/sbin/@@PFX@@-versions kit/tree/host/sbin/@@PFX@@-golden`. 모두 저장소에 있습니다(없다면 이 문서의 해당 행은 무효).
