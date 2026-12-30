# 🤖 AGENTS.md — devmaru 서버를 관리하는 AI 에이전트를 위한 안내

> 이 문서는 **Claude Code · Codex 같은 AI 에이전트**가 이 서버의 설치·점검·운영을 도울 때 먼저 읽는 안내서입니다.
>
> 관리자(사람)가 서버에 SSH 접속 권한을 주었다는 전제입니다. 사람이 읽어도 됩니다.
>
> `<접두어>` 는 설치 때 정한 접두어입니다(기본 `devmaru`). 설치된 서버의 `/opt/<접두어>/AGENTS.md` 에는 실제 접두어로 치환된 사본이 있습니다.

---

## 🧭 먼저 알아 둘 것

- 이 서버는 **데브마루**: 회원별 개발환경(컨테이너)과 PostgreSQL · Caddy · (선택) n8n · SFTPGo · Kordoc 등을 한 대에 올린 환경입니다.
- 설정은 `/etc/<접두어>/site.env`(비밀 없음), 비밀은 `/opt/<접두어>/config/env/*.env` 와 `/etc/<접두어>/secrets/`(root 전용)에 있습니다.
- 명령은 모두 `<접두어>-*` 형식이고 `/usr/local/sbin` · `/usr/local/bin` 에 있습니다. 요약은 `sudo <접두어>-help`.
- 상세 문서: `/opt/devmaru-kit/docs/` — `INSTALL.md`(설치) · `OPERATIONS.md`(운영) · `ARCHITECTURE.md`(구조).

---

## 🚦 행동 규칙 (반드시 지키세요)

1. **읽기 전용부터.** 상태를 먼저 확인하고(`doctor --json`, `--plan`, `--check`), 그 결과를 근거로 판단합니다.
2. **오류가 나면 멈추세요.** 추측으로 고치지 말고, 원인과 제안하는 수정 내용을 관리자에게 설명한 뒤 승인을 받습니다.
3. **파괴적인 작업은 반드시 사람이 승인합니다.** 아래 «승인이 필요한 명령»은 실행하지 말고 **명령을 준비해서 관리자에게 보여 주세요.**
4. **비밀을 출력하지 마세요.** `*.env` · `secrets/` · 토큰 · 비밀번호 · 페어링 링크는 열어 보거나 대화·로그에 옮기지 않습니다. 필요하면 «어디에 있는지»만 안내합니다.
5. **회원의 대화·작업물을 열람하지 마세요.** `/srv/<접두어>/users/<ID>` 와 회원 컨테이너의 세션 제목·대화·파일 내용은 관리 작업에 필요하지 않습니다. 개수·상태 같은 **집계**만 봅니다.
6. **sudo 비밀번호를 대신 입력하거나 우회하지 마세요.** root 권한이 필요하면 «`! sudo <명령>` 을 실행해 주세요»처럼 관리자에게 맡깁니다.
7. **변경 전 백업·계획.** 설정 파일을 고치기 전에 `.bak.<날짜>` 사본을 만들고, 가능한 명령은 `--plan` 으로 먼저 확인합니다.
8. **한 번에 하나씩.** 여러 서비스를 동시에 건드리지 말고, 변경 뒤 `doctor` 로 확인합니다.

---

## 🔎 안전하게 쓸 수 있는 명령 (읽기 전용)

| 명령 | 용도 |
|---|---|
| `sudo <접두어>-doctor --json` | 전체 상태 점검 결과를 JSON 으로 (`status`, `warnings`, `checks[]`) |
| `sudo <접두어>-doctor` | 같은 점검을 사람이 읽기 쉬운 형식으로 |
| `sudo <접두어>-setup-check [--json]` | 설치 후 첫 설정(회원·TOTP·메일·백업 등)을 끝냈는지 확인(✅·⬜·⚠·❔). 읽기 전용, 비밀 비출력. 종료 코드 0 · 3(할 일·문제 있음) |
| `sudo <접두어>-member-status <ID>` | 회원 계정 · DB 상태 |
| `sudo <접두어>-member-tmux-status` | 회원 tmux 세션 유무(집계) |
| `sudo <접두어>-member-update-all --check` | 회원 Golden 갱신 사전 점검 |
| `sudo <접두어>-member-update-all --json` | 같은 점검을 **JSON**(회원 ID 없는 집계)으로. 종료 코드 0 READY · 2 BLOCKED(작업 중인 회원) · 3 REVIEW · 1 오류 |
| `sudo <접두어>-maintenance status [--json]` | 정비 작업(update·service-update·restore·golden rc·회원 갱신·백업)이 실행 중인지(`idle`/`busy`) |
| `<접두어>-mask` | 표준 입력의 비밀(토큰·비밀번호·키·링크·이메일)을 지워 출력하는 필터(`어떤 명령 \| <접두어>-mask`) |
| `sudo <접두어>-site-caddy status` | 회원 웹 블록 일치 여부 |
| `sudo <접두어>-mcp-remote list` | 외부 MCP 후보와 켜짐 여부 |
| `sudo <접두어>-service-update <서비스>\|--all --plan\|--check` | 서비스별 업데이트 계획·점검(읽기 전용). `--apply` 는 승인 필요 |
| `sudo <접두어>-versions status\|lock show\|validate <파일>` | 업데이트 채널 판정·서버 lock·매니페스트 검사(읽기 전용, 네트워크 없음). `fetch` 는 매니페스트를 받아 캐시만 한다 |
| `sudo <접두어>-restore list\|plan` | 백업 복원 계획(읽기 전용) |
| `sudo <접두어>-firewall plan\|status` | 방화벽 계획·상태(읽기 전용) |
| `sudo <접두어>-agent-key status` · `<접두어>-agent-setup status` · `<접두어>-agent-audit` | agent 모듈 키·계정 상태, 감사 로그(읽기 전용) |
| `sudo <접두어>-uid-move plan [<회원ID>] [--json]` | 호스트 uid 1000 이 회원일 때 옮길 대상·새 uid 후보·바꿀 파일 수(읽기 전용). `apply`·`rollback` 은 승인 필요 |
| `sudo <접두어>-users-lock plan` | 회원 폴더 최상위 root 소유화(5B) 계획 — 바꿀 회원 수·최상위에 남은 회원 파일 수·SFTPGo·Samba 변경(읽기 전용). `apply`·`enforce`·`rollback` 은 승인 필요 |
| `sudo <접두어>-disk-clean status [--json]` · `plan <항목> [--json]` | 디스크 정리 항목별 용량·정리 가능량·보호 항목(읽기 전용). `run`·`set` 은 승인 필요 |
| `sudo <접두어>-crawlguard status [--json]` | 크롤링 방어(선택 모듈 `crawlguard`) 모드·허용·차단·표 상태(모듈이 꺼져 있으면 «꺼짐») |
| `sudo <접두어>-kordoc-pool-setup status` · `sudo <접두어>-kordoc-pool status` | Kordoc 풀(선택 모듈 `kordoc-pool`) 컨테이너·판 일치·컨트롤러·LB 상태(읽기 전용). `…-setup apply\|upgrade\|off` 는 승인 필요(풀 컨테이너 재생성) |
| `sudo <접두어>-golden-auto status` · `run --plan` · `members --plan` | Golden 자동 업데이트(선택 모듈 `golden-auto`) 상태·계획(읽기 전용 — 회원 이름 없음, `--plan` 은 알림·상태·Dockerfile 을 바꾸지 않음) |
| `sudo <접두어>-member-busy check dev-<ID>` | 그 회원이 «작업 중» 인지(종료 10 = 작업 중 아님). 표본 파일만 갱신 |
| `sudo <접두어>-vault-admin status [<ID>]` | Obsidian 동기화(선택 모듈 `obsidian`) 회원별 상태(충돌 수·용량·마지막 동기화 — 노트 내용·비밀은 나오지 않음) |
| `sudo python3 /opt/devmaru-kit/bin/devmaru-install --plan --config /etc/<접두어>/site.env` | 설치 계획만 표시(변경 없음) |
| `docker ps -a` · `docker logs <컨테이너> --tail 50` | 컨테이너 상태 · 최근 로그 |

`doctor --json` 의 `status` 가 `pass` 이고 `checks` 에 `fail` 이 없으면 정상입니다. `warn` 은 원인을 확인해 관리자에게 알립니다.

---

## ✋ 승인이 필요한 명령 (실행 전에 관리자에게 보여 주세요)

| 명령 | 위험 |
|---|---|
| `<접두어>-member-remove` | 계정·컨테이너 삭제, DB 는 잠금 — **되돌릴 수 없음** |
| `<접두어>-update` · `<접두어>-member-update-all` | 서비스 재적용 · 회원 컨테이너 재생성(작업 중 세션 영향) |
| `<접두어>-golden rc\|promote\|update-all\|rollback` (웹 «Golden» 탭의 RC 시작·승격·회원 컨테이너 갱신·원클릭 업데이트·되돌리기 포함) | RC 는 수십 분·디스크 다량 사용, 승격은 stable 포인터 이동, 회원 갱신은 컨테이너 재생성. 웹에서는 TOTP step-up + 정비 락 idle·진행 중 Golden 작업 없음·(승격) 직전 `--plan` 성공·(갱신) `member-update-all --json` READY 일 때만, 강제 옵션 없음. `update-all` 은 RC→승격→회원 갱신(작업 중 회원은 대기)을 한 번에 하며 조건이 어긋나면 멈춤, `rollback` 은 포인터를 되돌리고 회원 컨테이너를 다시 만듦 |
| `<접두어>-golden-auto run` · `members` · `systemctl enable <접두어>-golden-auto*.timer` · `/etc/<접두어>/golden-auto/HOLD` 삭제 | 사람 승인 없이 RC → 승격 → 작업 중이 아닌 회원 컨테이너 재생성 · 7일 지난 옛 Golden 이미지 삭제까지 자동으로 함(docs/GOLDEN-AUTO.md) |
| `<접두어>-member-tmux-kill-all` | 회원의 실행 중 작업 강제 종료 |
| `<접두어>-member-suspend suspend\|resume` | 회원의 SSH·컨테이너·파일·DB·공개를 막거나 되살림(열린 세션 종료) |
| `<접두어>-vault-admin rotate-credentials\|retire\|disable\|purge <ID>` · `<접두어>-vault-deliver <ID>` | Obsidian 연결 자격 회전·보관·데몬 정지·보관본 영구 삭제(purge — 되돌릴 수 없음)·연결 정보 전달(출력에 Setup URI·암호문이 나옴 — 관리자 터미널에서만) |
| `<접두어>-member-lifecycle request-delete\|final-delete` | 삭제 요청(정지 + 아카이브) · **최종 삭제는 되돌릴 수 없음** |
| `<접두어>-member-password reset <ID>` (웹 회원 상세의 «비밀번호 재발급» 포함) | 회원의 비밀번호를 새 임시 비밀번호로 바꿈 — 현재 비밀번호가 즉시 무효가 되고 새 비밀번호·1회 열람 링크가 한 번만 표시됨(웹은 TOTP step-up + 회원 ID 재입력). `status` 는 읽기 전용, `expire`(일일 타이머)는 기한이 지난 회원의 «비밀번호 로그인만» 잠금(`passwd -l` — 컨테이너·Paseo 는 영향 없음, 비밀번호를 바꾼 적 없는 회원은 재발급 전까지 호스트 SSH 불가) |
| `<접두어>-member-archive create\|delete` | 회원 데이터 아카이브 생성(큰 디스크·시간 사용) · 아카이브 삭제 |
| `<접두어>-member-limits set\|reset` | 회원 컨테이너 메모리·CPU 한도 변경(사용량 아래로 줄이면 작업이 죽을 수 있음) |
| `<접두어>-ssh-port apply\|confirm\|rollback` | **SSH 접속 포트 변경 — 잘못하면 서버에 접속할 수 없게 됨**(콘솔 접근 필요) |
| `<접두어>-geo set web\|allow\|unallow\|exempt\|refresh\|apply` | 웹 접속 지역 제한 변경 — 허용 대역이 틀리면 정상 사용자(관리자 포함)가 웹에 접속하지 못함(`ADMIN_CIDRS`·사설망은 항상 허용). `status`·`plan`·`refresh --plan` 은 읽기 전용. 웹 «접속 지역» 탭 위쪽 영역(웹/Caddy 만)의 모드 변경·예외 IP·사이트 예외·대역 목록 갱신도 같음 — 웹에서는 TOTP step-up + 사전 검사(진행 중인 geo 작업 없음, kr 계열은 대역 목록이 있고 30일 안, **허용 범위를 좁히는 변경은 `plan` 이 «지금 접속 허용» 일 때만**)를 통과해야 하고 목록 갱신은 백그라운드 job |
| `<접두어>-geo set server\|rollback server\|confirm server\|apply server` | **서버 전체(SSH 포함) 접속 지역 제한 — 접속 불가 위험, 콘솔 접근 필요.** 좁히는 변경은 제한 시간(기본 120초) 안에 새 접속을 확인하고 `confirm server`, 없으면 자동으로 되돌립니다. 허용 대역에 내 접속 IP·`ADMIN_CIDRS` 가 있어야 하고(우회 옵션 없음) `ssh-port` 진행 중에는 거부. `status`·`plan server` 는 읽기 전용. 웹 «접속 지역» 탭의 «서버 전체(SSH 포함)» 영역도 같음 — TOTP step-up + 사전 검사(확정 대기·ssh-port·geo 작업 중복 없음, 대역 목록, **브라우저 IP 와 «SSH 로 접속할 내 IP» 둘 다 새 허용 집합에 있을 때만**, 확인 입력 «서버 전체 제한»), 좁히면 «확정 대기»(웹 기본 300초) 후 새 SSH 접속 확인 체크 + step-up 으로 확정, 대기 중 되돌리기는 step-up 없음, `--console-ok` 는 웹에 없음(`ADMIN_CIDRS` 비면 CLI 로) |
| `<접두어>-backup-retention set\|run` | **오래된 백업 스냅샷을 영구 삭제**(해당 태그 `<접두어>-dr` 만, 최소 3개는 보존). `set` 은 보관 일수(site.env)를 바꾸며 일수를 줄이면 다음 정리 때 더 많이 지워짐 — 먼저 `plan <일수>`·`set <일수> --plan` 으로 «지워질 수» 를 보고 사람 승인 후. `status`·`plan` 은 읽기 전용. 성공한 `backup-run` 뒤에는 자동 실행됨 |
| `<접두어>-disk-clean run <항목>` · `set backup-days\|archives-keep` (웹 «디스크 정리» 탭 포함) | **옛 Golden 이미지·canary·빌드 캐시·오래된 백업 스냅샷·아카이브를 영구 삭제**(보호 규칙 고정·우회 옵션 없음). 먼저 `plan <항목>` 으로 목록을 보여 주고 `run <항목> --expect <지문>` 으로 실행. 보관 값을 줄이면 다음 정리 때 더 많이 지워짐 |
| `<접두어>-uid-move apply <회원ID>` · `rollback <기록>` | **회원 계정의 uid·gid 와 그 회원 파일 소유를 바꿈** — 그 회원 개발환경 정지·재생성. 관리자가 회원 ID 를 다시 입력해야 실행(`--yes` 없음). 기록 `/var/lib/<접두어>/uid-move/<시각>/`, rollback 은 apply 직후에만 권장 |
| `<접두어>-users-lock apply` · `enforce` · `rollback <기록>` | **회원 폴더 최상위 소유·ACL, SFTPGo 홈, Samba 경로, `site.env` 를 바꿈**(회원의 웹 파일·드라이브 첫 화면이 workspace 로). `apply` 는 확인 문구 `users-lock` 재입력(`--yes` 없음). `enforce` 는 `USERS_TOP_ROOT=1` 서버에서만 동작(업데이트가 자동 실행). 기록 `/var/lib/<접두어>/users-lock/<시각>/` |
| `<접두어>-member-db-setup --rotate` | DB 암호 교체(기존 앱이 끊길 수 있음) |
| `<접두어>-mcp-remote enable/disable` | 회원에게 보이는 서비스 변경 |
| `<접두어>-service-update … --apply` (웹 «서비스» 탭의 «업데이트» 포함) | 서비스 재시작(실패하면 자동으로 되돌림, DB 데이터는 자동 복원 안 됨). 웹에서는 TOTP step-up + 서비스 이름 재입력 + 정비 락 idle·진행 중 서비스 업데이트 없음·직전 `--plan` 성공(30분·1회)·최근 백업 기록·디스크 여유일 때만, 서비스는 한 번에 하나(`--all` 적용 없음). 웹 «킷 업데이트 확인» 은 `update --check` 만(읽기 전용, 킷 적용은 웹에서 하지 않음) |
| `<접두어>-restore apply …` · `<접두어>-migrate import --apply` | 현재 데이터를 덮어씀 — **에이전트 sudo 허용 목록에 없음** |
| `<접두어>-firewall apply` · `rollback` · `off` | 접속 차단 위험(`confirm` 필요) · `off` 는 방화벽을 꺼 접속·도커 게시 포트 노출이 바뀜 |
| `<접두어>-agent-key add/remove/expire` · `<접두어>-agent-setup remove` | 에이전트 접근 권한 변경 |
| `<접두어>-migrate export` | 비밀이 든 암호 묶음 생성 |
| `devmaru-install` (`--plan` 제외) · 설정 파일 수정 | 서버 전체 변경 |
| `docker rm/prune` · `rm -rf` · Caddy·방화벽·SSH 설정 변경 | 서비스 중단 가능 |

---

## 🧰 자주 하는 일 — 절차

### 🚀 설치 (관리자가 설정 값을 알려 준 경우)

1. `/etc/<접두어>/site.env` 또는 설정 파일의 값(접두어 · 도메인 · 관리자 계정 · 모듈)을 관리자와 확인합니다.
2. `--plan` 으로 계획을 보여 주고 승인을 받습니다.
3. `sudo python3 /opt/devmaru-kit/bin/devmaru-install --config <파일> --yes` 로 설치합니다(관리자가 실행하도록 안내해도 됩니다).
4. 실패하면 **마지막 출력과 로그**(`/var/log/<접두어>-install.log`)를 보고 원인을 설명한 뒤, 승인을 받고 `--resume` 합니다.
5. 끝나면 `doctor --json` 으로 확인하고, 설치 화면의 «첫 설정 체크리스트»를 관리자에게 전달합니다.

### 🩺 점검 (정기)

`doctor --json` → `fail` 이 있으면 해당 컨테이너 로그를 확인하고 원인을 요약해 보고합니다. 디스크(`/srv` 여유)와 백업 상태(`/var/lib/<접두어>/backup-last.status`)도 봅니다.

### 👤 회원 추가

`sudo <접두어>-member-add <ID> --email <주소>` — 초기 비밀번호가 화면에 표시될 수 있으니 **출력 내용을 대화에 옮기지 말고** 관리자가 직접 전달하게 안내합니다.

### 🔁 업데이트

`<접두어>-update` 전에 `member-update-all --check`(READY/BUSY)와 `member-tmux-status` 로 작업 중인 회원을 확인하고, 관리자 승인 뒤 실행합니다.

### 💾 백업

`sudo <접두어>-backup-run` 은 읽기 전용에 가깝지만 부하가 있으니 시간대를 확인합니다. 복구는 `<접두어>-restore plan` 으로 계획을 보여 준 뒤 관리자의 승인 아래 `apply` 합니다.

---

## 🧩 알아 두면 좋은 것

- 컨테이너: `postgres`, `n8n`, `sftpgo`, `kordoc`, `markitdown`, `crawl4ai`(+`crawl4ai-api`), 회원 `dev-<ID>`. 선택한 모듈만 있습니다(`MODULES` in `site.env`).
- Golden 이미지 태그는 `/opt/<접두어>/config/dev-container.env` 의 `GOLDEN_IMAGE` 입니다.
- 설치기는 **여러 번 실행해도 안전**하게 만들었고, 비밀과 env 는 이미 있으면 유지합니다.
- 회원 접속은 Paseo 앱(페어링 링크) · SSH 입니다. 페어링 링크는 **영구 자격증명처럼** 다루며 열어 보지 않습니다.

---

## 🗺 앞으로

전용 에이전트 계정 · 제한된 sudo · 감사 로그는 **선택 모듈 `agent`**(기본 꺼짐)로 제공됩니다. 켜져 있으면 `<접두어>-agent` 계정이 허용 목록(`doctor`·`doctor --json`·`update --check`·`access status|verify|apply --all --plan`·`backup-run`, 읽기 전용 점검 `golden check`·`member-update-all --check|--json`·`service-update --all --plan|--check`·`maintenance status [--json]`)만 비밀번호 없이 실행할 수 있고, 그 밖의 명령은 사람 승인이 필요합니다. 기록은 `sudo <접두어>-agent-audit`. 자세한 내용은 [docs/AGENT.md](docs/AGENT.md). 모듈을 켜지 않았다면 **관리자가 sudo 를 직접 실행**하는 방식(`! sudo …`)을 권장합니다.
