# 운영 가이드

> 설치가 끝난 뒤 **관리자가 매일·가끔 하는 일**을 모았습니다.
>
> 회원 추가·삭제, DB, 웹 공개, 업데이트, 점검, 백업까지 명령 중심으로 설명합니다.
>
> 아래 `<접두어>` 는 설치 때 정한 접두어입니다(기본 `devmaru`). 명령은 모두 서버에서 `sudo` 로 실행합니다.

| 하는 일 | 대표 명령 |
|---|---|
| [회원 추가 · 삭제 · 상태](#1-회원-관리) | `<접두어>-member-add` · `member-remove` · `member-status` |
| [회원 안내 전달 채널](ONBOARDING.md) | `<접두어>-onboard-deliver --check` · `<접두어>-member-link` |
| [회원 DB](#2-회원-db) | `<접두어>-member-db-setup` |
| [웹 공개 관리](#3-웹-공개-관리) | `<접두어>-site-caddy` |
| [업데이트](#4-업데이트) | `<접두어>-update` · `member-update-all` · `service-update` |
| [접속 지역 제한](#접속-지역-제한) | `<접두어>-geo` (웹 80/443 + 서버 전체 SSH 포함, 웹 관리 화면 «접속 지역») |
| [설치 후 첫 설정 점검](#4-1-설치-후-첫-설정-점검-접두어-setup-check) | `<접두어>-setup-check` |
| [점검 · 로그](#5-점검과-로그) | `<접두어>-doctor` |
| [백업·복구·이관](#6-백업) | `<접두어>-backup-run` · `restore` · `migrate` (→ [RECOVERY](RECOVERY.md)) |
| 방화벽 | `<접두어>-firewall` (→ [FIREWALL](FIREWALL.md)) |
| AI 에이전트 계정(선택) | `<접두어>-agent-key` · `agent-setup` · `agent-audit` (→ [AGENT](AGENT.md)) |
| [외부 MCP 서비스](#7-외부-mcp-서비스) | `<접두어>-mcp-remote` |

---

## 1. 회원 관리

### 회원 추가

```bash
sudo <접두어>-member-add alice --email alice@example.org
```

한 번에 다음이 만들어집니다.

- 리눅스 계정 · 회원 전용 폴더(`/srv/<접두어>/users/alice`) · 개발 컨테이너(`dev-alice`)
- 초기 비밀번호(12자, 헷갈리는 문자 제외) — 첫 로그인에서 바꾸도록 설정됩니다. 첫 로그인 전까지는 SSH 비밀번호 인증이 열려 있어 짧은 비밀번호는 추측 위험이 있으므로 12자로 했습니다(복사·붙여넣기로 전달하는 것이 기본)
- Paseo 페어링 QR · 링크, 온보딩 안내 파일
- 회원 전용 PostgreSQL DB와 접속 정보(`~/.pgpass`)
- `alice.<도메인>` 웹 공개 블록(Caddy)
- 파일 서비스(SFTPGo) 계정

**회원 ID 규칙:** 소문자로 시작, 소문자·숫자·`_`·`-`, 2~32자.

> **초기 비밀번호는 어떻게 전달되나요?**
>
> 메일 자동 발송을 설정했다면 회원에게 메일로 갑니다.
>
> 설정하지 않았다면 새 설치(1.9.4~)는 등록이 끝날 때 **1회 열람 링크**가 화면에 표시되고(초기 비밀번호는 링크 안), `ONBOARD_CHANNELS=screen` 이거나 1.9.3 이하에서 설치한 서버는 초기 비밀번호가 **화면에 한 번 표시**됩니다. 회원에게 안전한 방법(메신저 금지)으로 전달하세요.
>
> **전달 채널**(`ONBOARD_CHANNELS`)로 메일 · **1회 열람 링크** · webhook 알림 · 출력용 안내문도 고를 수 있습니다. 링크 재발급은 `sudo <접두어>-member-link issue <ID>`(봉인했거나 비밀번호가 이미 바뀐 회원은 거부). 자세한 내용은 [회원 안내 전달 가이드](ONBOARDING.md).
>
> 전달이 끝나면 임시 파일을 정리합니다.

```bash
sudo <접두어>-onboarding-seal alice        # 온보딩 폴더의 페어링·초기 안내 임시 파일 삭제
```

### Paseo 페어링 다시 만들기

```bash
sudo <접두어>-paseo-pair-create alice       # 링크 + 안내 파일
```

> 페어링 링크는 **재발급해도 같은 값인 영구 자격증명**처럼 다뤄야 합니다. 회원에게만 전달하세요.

### 회원 상태 보기

```bash
sudo <접두어>-member-status alice                          # 계정 · DB 상태
sudo docker ps -a --format 'table {{.Names}}\t{{.Image}}\t{{.Status}}' | grep dev-    # 회원 컨테이너
sudo <접두어>-member-tmux-status                           # 모든 회원의 tmux 세션
```

### 초기 비밀번호 만료·재발급

초기 비밀번호를 **기한(기본 7일) 안에 바꾸지 않으면 그 회원의 «비밀번호 로그인만» 잠급니다**(`passwd -l`). 계정 잠금(`usermod -L`)·계정 만료(`chage -E`)는 쓰지 않으므로 **컨테이너(Paseo·`docker exec`)·Paseo 앱은 영향이 없고, 비밀번호를 한 번이라도 바꾼 회원은 SSH 키·sftp 도 그대로**입니다(비밀번호 로그인만 거부). 단 **한 번도 안 바꾼 회원(만료로 잠기는 대상 전부)은 잠금 전에도 호스트 SSH 가 «비밀번호 변경 요구» 단계에서 막혀 있고**(비-TTY 는 `Password change required but no TTY available`, TTY 는 현재 비밀번호로 바꿔야 함), 잠금 뒤에는 변경 자체가 안 되어(`Authentication token manipulation error`) **재발급 전까지 호스트 SSH 접속이 안 됩니다.** 잠기면 호스트 SSH 는 재발급 후 새 임시 비밀번호로 첫 로그인해 변경해야 다시 쓸 수 있고, Paseo 만 쓰면 영향 없습니다.

```bash
sudo <접두어>-member-password status [<ID>] [--json]   # 회원별 «사용 전 N일 남음 / 만료됨(잠금) / 변경됨 / 제외(정지·삭제 중)» + 만료 임박(2일 이내) 목록(읽기 전용)
sudo <접두어>-member-password reset <ID>               # 비밀번호 재발급(아래)
sudo <접두어>-member-password expire                   # 만료 점검(일일 타이머가 부름 — 수동 실행도 같은 결과·멱등)
```

- **설정:** `/etc/<접두어>/site.env` 의 `INITIAL_PASSWORD_DAYS`(기본 7, **0 = 끔**, 허용 0·1~90 — 잘못된 값은 경고하고 기본값을 씁니다). 고친 뒤 다음 점검부터 적용됩니다. **값은 site.env 에 두고 `<접두어>-update` 로 갱신하세요**(설치기를 `--config site.env` 로 돌려도 이 키들은 유지됩니다 — 1.8.2 까지는 `INITIAL_PASSWORD_DAYS` 만 유지되고 `BACKUP_RETENTION_DAYS` 는 지워졌습니다). **처음 설치 때 쓴 별도 설정 파일(cfg)로 설치기를 다시 돌리면 cfg 의 값이 우선해 site.env 에 직접 넣은 값이 사라집니다** — 그렇게 할 땐 cfg 에도 같은 값을 쓰세요. 이 주의는 설치기가 아는 키(`INITIAL_PASSWORD_DAYS` 등)에 해당합니다. `GEO_*`·`BACKUP_RETENTION_DAYS` 처럼 설치기가 모르는 키는 cfg 로 돌려도 기존 site.env 의 줄이 남습니다.
- **재발급 임시 비밀번호의 기한(시간):** `/etc/<접두어>/site.env` 의 `RESET_PASSWORD_HOURS`(기본 **6**, 허용 1~168, **0 = 끔** — 끄면 재발급도 위 `INITIAL_PASSWORD_DAYS` 일 단위로 처리, 잘못된 값은 경고하고 기본값). `reset` 은 적용한 시간을 상태 파일에 기록하고, 기한 직후(+60초)에 그 회원만 잠그는 일회성 타이머(`<접두어>-pwexpire-<ID>-<시각>`, `systemctl list-timers '<접두어>-pwexpire*'`)를 예약해 시간 단위가 실제로 지켜집니다(예약이 실패하면 경고만 하고 일일 타이머가 최대 24시간 늦게 대신 잠급니다). 같은 회원을 다시 재발급하거나 회원을 삭제하면 옛 예약은 정리됩니다. `INITIAL_PASSWORD_DAYS=0`(기한 끔)이면 재발급 기한도 없습니다. **신규 회원의 초기 비밀번호는 안내를 받고 접속하기까지 시간이 걸리므로 계속 일 단위입니다.** `status` 는 재발급 회원을 «사용 전 N시간 남음»(남은 시간을 시간 단위로 올림)으로 보이고, `--json` 에는 기존 `days_left`(올림한 일수)를 그대로 두고 `hours_left` 를 더합니다. 이미 설정한 «고친 뒤 다음 점검부터» 와 달리 **이미 발급된 임시 비밀번호의 기한은 발급 당시 값으로 유지**됩니다.
- **관리자 제외·링크·보관 설정(1.11.0, 모두 선택·기본은 지금까지의 동작):** `ADMIN_USERS`(쉼표 목록) 는 `ADMIN_USER` 와 합쳐 회원 목록에서 뺄 관리자 계정입니다(회원 홈 폴더 아래에 관리자 홈이 함께 있는 서버용). `ONBOARD_CHANNELS` 를 **지정했고** `link` 가 없으면 `reset` 은 링크 도구(`<접두어>-member-link`)를 부르지 않습니다(키가 없으면 지금처럼 항상 부름). `MEMBER_SECRET_KEEP=0` 이면 평문 임시 비밀번호 파일(`/run/<접두어>/member-secrets/<ID>.password`)을 만들지 않고(옛 파일은 지움) 봉인 예약도 걸지 않으며 링크도 만들지 않습니다 — 새 비밀번호는 표준 출력·`--secret-fd` 로만 한 번 나오고 안내 문구도 «서버에는 보관하지 않으니 직접 전달» 로 바뀝니다. 값은 `site.env` 에 두며 `<접두어>-update`·설치기 재실행에서도 유지됩니다.
- **첫 로그인 안내(PAM):** `<접두어>-first-login-notice` 스크립트에 기한 문구를 넣었지만 **이 스크립트는 현재 sshd·profile 에 연결돼 있지 않아 로그인 화면에 나오지 않습니다**(ROADMAP 후속). 기한은 **1회 열람 링크 화면**·웹 관리 화면의 등록 완료/비밀번호 표시 화면·[회원 시작 안내](MEMBER-GUIDE.md)로 알립니다.
- **점검:** `<접두어>-member-password-expire.timer` 가 매일 새벽(약 03:40) 실행됩니다(설치 85 단계가 켭니다 — `systemctl list-timers '<접두어>-member-password-expire*'`). 기한은 «회원 생성 시각 또는 마지막 재발급 시각» 으로부터 계산하며, 기한이 되는 정각에 만료입니다. **관리자 계정·에이전트 계정·정지/삭제 중 회원·이미 비밀번호를 바꾼 회원은 제외**하고, 잠금 사유·시각은 `/var/lib/<접두어>/member-password.json` 에 기록됩니다.
- **이 기능을 켜기 전에 만든 회원:** 기준 시각을 알 수 없으므로 **처음 점검한 시각(기능 시작)부터 N일**로 시작합니다. 한꺼번에 잠기지 않으며, 옛 회원이 아직 초기 비밀번호를 쓰고 있어도 기능을 켠 뒤 N일의 여유가 있습니다.
- **재발급 `reset <ID>`:** 새 무작위 임시 비밀번호(회원 등록과 같은 12자)를 `chpasswd` 로 설정하고 `chage -d 0`(첫 로그인에서 변경 강제)·`passwd -u`(잠금 해제)를 하며 기한을 새로 시작합니다. 새 **1회 열람 링크**를 만들고(`<접두어>-member-link`, 이전 링크는 폐기) 링크용 초기 비밀번호 파일은 링크 유효 시간 뒤 봉인이 지웁니다. **새 비밀번호·링크는 터미널에 한 번만 표시**되며 로그·감사·상태 파일에 남지 않습니다. 이미 비밀번호를 바꾼 회원에게 실행하면 현재 비밀번호가 무효가 됩니다(잊은 비밀번호 재설정에도 씁니다). 정지·삭제 중 회원과 관리자·에이전트 계정은 거부합니다(종료 코드 2).
- **웹 관리 화면:** 회원 목록에 «초기 비밀번호» 열, 회원 상세에 «초기 비밀번호 기한» 과 **«비밀번호 재발급»** 버튼이 있습니다(인증 코드 + 회원 ID 입력 확인, 감사 기록). 새 비밀번호는 완료 화면에서 **한 번만** 보이고, 새 링크는 «안내 링크 발급» 으로 만듭니다.
- **점검:** `doctor` 와 `setup-check` 가 «만료돼 잠긴 회원 수 · 만료 임박 수» 를 집계로만 보여 줍니다(회원 이름 없음).

### 회원 삭제

```bash
sudo <접두어>-member-remove alice            # 확인 질문이 나옵니다
sudo <접두어>-member-remove alice --force    # 질문 없이
```

삭제할 때 일어나는 일:

1. 개발 컨테이너 삭제
2. 회원 PostgreSQL 역할을 잠그고 **잠금 표시**(90일 뒤 덤프하고 정리)
3. 파일 서비스·Samba 계정 삭제
4. 리눅스 계정과 홈 삭제, `alice.<도메인>` 웹 블록 삭제

> **데이터가 삭제될 수 있습니다.** 삭제 전에 필요하면 회원 폴더(`/srv/<접두어>/users/<ID>`)를 백업하세요.

---

## 2. 회원 DB

회원을 추가하면 DB가 자동으로 만들어집니다. 다시 하거나 암호를 바꿔야 할 때만 아래를 씁니다.

```bash
sudo <접두어>-member-db-setup alice                 # 새로 만들기(이미 있으면 거부 — 기존 앱이 끊기지 않게)
sudo <접두어>-member-db-setup alice --rotate        # 암호를 새로 정하고 ~/.pgpass 갱신
sudo <접두어>-member-db-setup alice --dry-run       # 무엇을 할지만 표시
```

- DB 이름은 기본 `<ID>_db` 입니다(`--db` 로 지정 가능).
- 회원 역할은 DB 생성이 가능하고 연결은 20개로 제한되며, **다른 회원의 DB는 접속할 수 없습니다.**
- ID에 하이픈(`-`)이 있으면 DB 이름 규칙(영문·숫자·밑줄) 때문에 자동 생성이 건너뛰어집니다.

---

## 3. 웹 공개 관리

회원이 만든 사이트는 `<ID>.<도메인>` 으로 공개됩니다. Caddy 블록은 등록할 때 자동으로 만들어지지만, 수동으로 다룰 수도 있습니다.

```bash
sudo <접두어>-site-caddy status           # 회원별 블록·포트 일치 여부, 공용 on/off (읽기 전용)
sudo <접두어>-site-caddy add alice        # 블록 만들기
sudo <접두어>-site-caddy remove alice     # 블록 삭제
sudo <접두어>-site-caddy shared on|off    # 공용 정적 공개(portal 주소 아래 <프로젝트>/) 켜기·끄기
```

접속 지역(국가)을 제한하려면 `<접두어>-geo` 를 쓰세요 → [접속 지역 제한](#접속-지역-제한). 설치 때 만들어지는 수동 스니펫 `/etc/caddy/geo-allow.caddy`(기본은 모두 허용)도 계속 import 되지만, 이 파일을 직접 고치는 방식은 `<접두어>-geo` 의 안전 장치(검증·원복·내 접속 확인)를 거치지 않습니다.

---

## 4. 업데이트

### 새 릴리스 적용

```bash
sudo <접두어>-update [릴리스 주소]       # 주소를 생략하면 설치할 때 쓴 주소
sudo <접두어>-member-update-all --check   # 회원 컨테이너 갱신 사전 점검
sudo <접두어>-member-update-all           # 전체 회원을 새 Golden 이미지로 갱신
sudo <접두어>-member-update-all --force-user <ID>   # 그 회원 1명만 «작업 중» 판정을 무시하고 갱신(그 회원의 열린 세션이 끊김 — 1.19.0)
```

- `update` 는 모든 설치 단계를 **다시 실행**합니다(비밀·설정은 유지, Golden 은 버전이 바뀔 때만 다시 빌드).
- **`site.env` 는 `update` 때 이렇게 다뤄집니다(1.8.3 부터).** 설치기가 파일을 다시 쓰되, 설치 뒤 관리 도구(`<접두어>-geo`·`-backup-retention`·`-netiso`·`-access` 등)나 손으로 적은 **목록 밖 키(`GEO_*`·`BACKUP_RETENTION_DAYS` 등)는 줄 그대로 남깁니다.** 설치기가 아는 키(포트·모듈·`NETISO` 등)는 새 값이 우선합니다. 이름에 `PASSWORD`·`SECRET`·`TOKEN`·`KEY`·`CREDENTIAL` 이 들어가거나 `_URL` 로 끝나는 키는 비밀일 수 있어 **보존하지 않습니다**(`site.env` 에 비밀을 두지 않는 원칙 — 비밀은 `secrets/`). 주석·빈 줄은 보존하지 않습니다.
- **1.8.0~1.8.2 에서 `update` 한 서버(복구).** 이 버전들은 `update` 때 `GEO_WEB_*`·`GEO_SERVER_*`·`GEO_ALLOW_CIDRS`·`BACKUP_RETENTION_DAYS` 를 `site.env` 에서 **지웠습니다**(접속 지역 제한이 다음 `geo` 조작 때 world 로 풀리고, 백업 보관일이 30일로 돌아갑니다). 확인·복구:
  1. `sudo grep -E '^(GEO_|BACKUP_RETENTION_DAYS)' /etc/<접두어>/site.env` 로 남아 있는지 봅니다. `sudo <접두어>-geo status`·`sudo <접두어>-backup-retention status` 도 같은 값을 보여 줍니다.
  2. 사라졌다면 **복원 전에 아무 `geo` 조작도 하지 마세요**(Caddy 스니펫·nft 확정본은 남아 있어 제한은 당장 유지됩니다). 가장 최근 `/etc/<접두어>/site.env.bak.geo-<시각>`(geo 가 바꾸기 전 사본, 최근 5개)과 `site.env.bak.<날짜>`(backup-retention 이 바꾸기 전 사본)를 열어 `GEO_*`·`BACKUP_RETENTION_DAYS` 줄을 찾습니다. 단, 사본은 «그 조작 직전» 값이라 `update` 뒤의 변경은 담기지 않습니다.
  3. 값을 `sudo <접두어>-geo ...`(예: `geo allow`·`geo status` 로 현재 상태 확인)과 `sudo <접두어>-backup-retention set <일수>` 로 **도구를 써서** 다시 설정하면 가장 안전합니다. 사본이 없으면 `geo status` 의 현재 상태(Caddy 스니펫·nft)를 보고 같은 값으로 다시 지정하세요.
  4. 보관일은 지워진 채로 백업이 한 번 더 돌면 30일 넘은 스냅샷이 정리될 수 있으니(최소 3개는 남음), 복구 전까지는 `<접두어>-backup-retention set <일수>` 를 먼저 하세요.
- **실행 중인 회원 컨테이너는 `update` 만으로는 바뀌지 않습니다.** 새 Golden 을 쓰려면 `member-update-all` 이 필요합니다.

> **`member-update-all` 의 원칙**
>
> - 전체 회원을 한꺼번에 갱신합니다(일부만 갱신하지 않습니다).
> - 리눅스 계정 · `/home` · workspace 는 유지하고, `dev-*` 컨테이너만 다시 만듭니다.
> - **실행 중인 tmux 세션이 하나라도 있으면 전체를 중단합니다.** `--check` 로 READY/BUSY 를 먼저 확인하세요.
> - 관리자 계정은 갱신 대상에서 제외됩니다.

```bash
sudo <접두어>-member-tmux-status            # 누가 작업 중인지 확인
sudo <접두어>-member-tmux-kill-all --yes    # 강제 종료(작업 중인 Claude/Codex 도 종료되므로 주의)
sudo <접두어>-member-runtime-recreate-all --check    # 컨테이너 설정만 다시 적용할 때(이미지 변경 없이)
```

### Golden 이미지(개발환경) 업데이트

Golden 은 회원 컨테이너가 쓰는 개발환경 이미지입니다. **새 릴리스에 들어 있는 버전으로** 빌드됩니다.

1. `sudo <접두어>-update` — 새 릴리스를 받고, Golden 버전이 바뀌었으면 설치 서버에서 **새로 빌드**합니다(수 분~수십 분).
2. `sudo <접두어>-member-update-all --check` — 회원 컨테이너 갱신 사전 점검(READY/BUSY).
3. `sudo <접두어>-member-update-all` — 전체 회원을 새 이미지로 갱신합니다.

| 하고 싶은 일 | 방법 |
|---|---|
| 현재 Golden 이미지 확인 | `grep '^GOLDEN_IMAGE=' /opt/<접두어>/config/dev-container.env` |
| 같은 버전을 처음부터 다시 빌드 (고급) | `sudo env GOLDEN_REBUILD=1 <접두어>-update --force` — 환경변수로 전달합니다 |
| 에이전트 CLI(Claude Code · Codex …) 최신화 | 회원이 컨테이너 안에서 CLI 자체 업데이트를 할 수 있습니다. 이미지에 고정된 버전을 바꾸려면 새 릴리스를 받습니다 |

> **현재 한계**
>
> - 회원 컨테이너 갱신은 전체를 한 번에 합니다. 새 이미지를 **먼저 격리 컨테이너로 검증하는(RC·canary)** 운영자 흐름은 [Golden 운영](GOLDEN.md) 을 보세요.
> - 그래서 갱신 전에 `--check` 로 작업 중인 회원이 없는지 확인하고, 이전 이미지를 지우지 않은 상태에서 진행하세요.
> - Golden 안의 도구 버전을 직접 고르는 기능은 없습니다(릴리스가 정한 버전).

**회원 컨테이너 관련 설정·동작(1.9.0~)**

- **회원의 `sftp`·`scp` 는 개발환경(컨테이너) 안에서 실행됩니다**(`member-shell --sftp` → 컨테이너의 `sftp-server`). 보이는 경로는 `/workspace`·`/home/<ID>` 이고 컨테이너가 꺼져 있으면 안 됩니다. `sftp-server` 가 없는 옛 Golden 컨테이너면 «개발환경 갱신이 필요합니다» 로 실패하는데, sshd 가 subsystem 의 stderr 를 버리므로 회원 화면에는 **«Connection closed» 로만** 보입니다 → `member-update-all` 로 재생성하세요.
- `DEV_CAP_DROP_NET_RAW`(`/opt/<접두어>/config/dev-container.env`): 1 이면 회원 컨테이너·canary 를 `--cap-drop NET_RAW` 로 만듭니다(재생성 때 적용) — 컨테이너 root 를 얻어도 AF_PACKET 으로 ARP 를 속이지 못하게 하는 한 겹입니다. **1.9.1 부터 신규 설치는 1(제거)**, 키가 없는 기존 서버는 0(제거 안 함)으로 보고, `update` 는 이 파일을 다시 쓰지 않으므로 기존 서버의 동작은 바뀌지 않습니다(1.9.0 신규 설치는 `0` 이 적혀 있음).
  - 기존 서버에서 켜려면: 먼저 `update` 와 `member-update-all` 로 회원 컨테이너를 **Golden 1.3.1 이상**으로 만든 뒤 `DEV_CAP_DROP_NET_RAW=1` 을 적고 `member-update-all` 로 다시 만듭니다. Golden 1.3.0 이하는 `/usr/bin/ping` 에 파일 capability(`cap_net_raw=ep`)가 있어 NET_RAW 를 빼면 회원 ping 이 실행되지 않습니다(1.3.1 은 이를 빼고 비특권 ICMP 소켓 — 컨테이너 `net.ipv4.ping_group_range`, Docker 기본 `0 2147483647` — 으로 ping 합니다). `golden canary` 는 NET_RAW 설정과 같은 조건으로 돌고, ping 이 안 되면 FAIL 입니다.
  - 되돌리기: 값을 0 으로 바꾸거나 줄을 지우고 `member-update-all`.
- `DEV_PIDS_LIMIT`(같은 파일, 1.17.0): 회원 컨테이너의 프로세스·스레드 수 한도(`--pids-limit`). **키가 없으면 4096**(기존 서버도 다음 재생성부터 적용), `0` 이면 한도 없음(1.16.0 동작). 큰 병렬 빌드가 `fork: Resource temporarily unavailable` 로 실패하면 값을 올리고 `member-update-all`. `SECCOMP_PROFILE=default` 로 도커 기본 seccomp 를 쓸 수 있지만, 비특권 user namespace(bwrap·Codex·Claude 샌드박스)를 막을 수 있어 기본은 `unconfined` 그대로입니다.
- **회원 SSH 관문**(`/etc/<접두어>/site.env` 의 `MEMBER_SSH_GATE=1`, 1.17.0. **1.17.1부터 새 설치는 기본 켬**, 키가 없는 기존 서버는 꺼진 채 유지하고 `update` 끝에 «보안 권장» 안내·doctor·setup-check 경고를 냅니다. `0` 을 적으면 끈 것으로 존중하고 `update` 안내는 더 나오지 않습니다): 켜고 `update`(또는 `sudo python3 /opt/devmaru-kit/bin/devmaru-install --config /etc/<접두어>/site.env --yes --only 20`) 하면 (1) sshd 회원 블록에 `AllowAgentForwarding no`·`AllowStreamLocalForwarding no`·`PermitUserRC no` 가 들어가고 (2) 로그인 셸이 `/bin/bash` 인 회원(관리자 제외)과 이후 새 회원의 로그인 셸이 `<접두어>-ssh-entry` 로 바뀝니다 — 원격 명령 때 호스트 `~/.bashrc` 가 실행되는 길과 에이전트 전달을 닫습니다(아래 실측 참고). 꺼 두면(키 없음·0) sshd 설정·회원 셸은 1.16.0 과 같습니다.
  - 켜면 달라지는 것: `ssh -A`(에이전트 전달)·유닉스 소켓 전달(`-L/-R <소켓 경로>`)·`~/.ssh/rc`·호스트 쪽 `~/.bashrc`·`~/.profile` 이 더는 동작하지 않습니다. TCP 포트 전달(`-L/-R <포트>`, 원격 편집기 터널)은 관문과 상관없이 원래 막혀 있습니다(`AllowTcpForwarding no`). `scp`(sftp 방식·`-O` 옛 방식)·`sftp`·`ssh 회원@서버 '명령'`·대화형 로그인은 켜도 그대로 개발환경 안에서 실행됩니다(1.17.0 VM 실측, OpenSSH 10.2 — 파일은 개발환경의 `/workspace` 에 놓임). 관리자의 `su - <회원>` 은 bash 로 넘어갑니다.
  - 실측 참고(OpenSSH 10.2): `ForceCommand` 가 있으면 sshd 는 원래 `~/.ssh/rc` 를 실행하지 않고, 유닉스 소켓 전달도 `AllowTcpForwarding no` 때문에 관문을 꺼도 이미 거부됩니다. 관문을 꺼 둔 상태에서 실제로 열려 있는 것은 **호스트 `~/.bashrc` 실행**(파일 맨 앞에 넣은 명령이 원격 명령 때 호스트에서 회원 권한으로 실행됨)과 **에이전트 전달**(호스트 `~/.ssh/agent/` 에 소켓 생성)입니다 — 관문을 켜면 둘 다 닫힙니다.
  - 되돌리기: `MEMBER_SSH_GATE=0` 으로 바꾸고 `update`(sshd 는 원래대로). 바뀐 회원 셸은 그대로 두며(관문 없이도 같은 경로로 동작), 원래대로 하려면 회원마다 `sudo usermod -s /bin/bash <회원>`.

### 루트 서비스(PostgreSQL · n8n · SFTPGo · Kordoc …) 업데이트

각 서비스의 이미지 버전은 **릴리스에 고정**되어 있습니다. 서비스를 올리는 정식 방법은 새 릴리스 적용입니다.

```bash
sudo <접두어>-update --check     # 새 릴리스와 변경 내역(서비스 버전 변경 포함) 확인
sudo <접두어>-update             # 확인 뒤 적용: compose 재적용 → 필요한 이미지 pull/빌드 → 서비스 재시작
sudo <접두어>-doctor             # 적용 뒤 점검
```

적용 전에 **백업을 먼저** 하세요(`sudo <접두어>-backup-run`). 특히 PostgreSQL · n8n · SFTPGo 는 데이터가 있습니다.

> **알아 둘 한계**
>
> - 서비스 하나만 올릴 때는 `sudo <접두어>-service-update <서비스> --plan` → `--apply` (백업·헬스 확인·실패 시 되돌리기, [SERVICE-UPDATE](SERVICE-UPDATE.md)). compose 의 이미지 태그를 직접 고치면 **다음 `update` 가 릴리스 값으로 되돌립니다.**
> - **n8n 메이저 변경은 기본 보류(1.12.2).** 새 릴리스의 n8n 핀이 지금 실행 중인 n8n 과 메이저가 다르면(예: 2.47.5 → 3.5.6) `update` 는 n8n 만 **지금 이미지로 둡니다**(`--yes` 여도 같음, `--check` 에 «n8n 메이저 변경 보류» 한 줄). 이행하려면 `sudo <접두어>-update --force --n8n-major-ok`(1.12.1 이하에서 올릴 때는 그 도구에 옵션이 없으므로 `sudo DEVMARU_N8N_MAJOR_OK=1 <접두어>-update`). 그러면 n8n 을 멈추고 `pg_dump -Fc`(n8n DB)·데이터 폴더 tar 를 `/var/backups/<접두어>/n8n-pre-<새 버전>-<시각>/`(0700)에 만들어 `pg_restore -l` 로 검사한 뒤에만 새 이미지로 올리며, 실패하면 이미지를 바꾸지 않고 중단합니다. 되돌리는 방법은 그 폴더의 `README.txt` 에 있습니다. 새 설치·같은 메이저 안의 변경은 예전과 같습니다. 자세한 것은 [n8n 가이드](N8N.md#메이저-버전-변경-보호-1122).
> - **PostgreSQL 주 버전(현재 18) 올리기는 지원하지 않습니다.** 데이터 디렉터리가 호환되지 않아 덤프·복원 같은 별도 절차가 필요합니다.
> - 업데이트 중에는 해당 서비스가 잠시 재시작됩니다. 회원이 많은 시간대는 피하세요.
> - 전체 `update` 를 되돌릴 때는 백업과 이전 릴리스(`update <이전 릴리스 주소>`)를 씁니다(서비스 하나를 되돌리는 일은 `service-update` 가 합니다).
> - **웹 관리 화면 «서비스» 탭.** 서비스 표(실행 중인 이미지·상태·compose 와의 차이)에서 «계획 보기» → «업데이트» 로 서비스를 **하나씩** 올립니다(`service-update` 와 같은 동작). 업데이트는 인증 코드(TOTP)와 서비스 이름 재입력이 필요하고, 정비 작업이 없고·진행 중인 서비스 업데이트가 없고·30분 안에 성공한 계획이 있고·최근 10일 안의 성공한 백업 기록이 있고·디스크 여유가 있을 때만 시작합니다. 백그라운드로 돌아 **브라우저를 닫아도 계속**되며, 실패하면 CLI 가 자동으로 이전 이미지·설정으로 되돌리고 결과(되돌렸는지·DB 덤프 복원 명령·`compose.yml.failed-*` 위치)를 화면에 보여 줍니다. DB 데이터는 자동으로 되돌리지 않습니다. `--all` 적용·OS(apt) 업데이트는 웹에 없습니다.
> - 같은 탭의 **«킷 업데이트 확인»** 은 `sudo <접두어>-update --check` 와 같은 읽기 전용 확인(현재·최신 버전과 변경 내역)입니다. 네트워크가 안 되면 «확인하지 못했습니다» 로만 표시됩니다. **킷 적용은 웹에서 하지 않습니다** — 서버에서 `sudo <접두어>-update` 로 하세요.

> Golden canary 는 다음 버전에서 검토합니다.

---

## 접속 지역 제한

회원 사이트·포털(80/443)을 «전 세계 / 한국만 / 한국+선택 국가» 로 제한합니다. **설치 때는 아무것도 막지 않으며(world)**, 설치 뒤 직접 고릅니다. 이 절의 앞부분(A)은 웹(80/443)만 다루고, SSH 를 포함한 서버 전체 제한(B)은 아래 «서버 전체(B)» 절을 보세요(접속 불가 위험이 커서 별도 절차).

```bash
sudo <접두어>-geo status [--json]                     # 모드·대역 목록 시각·스니펫 일치·경고(읽기 전용)
sudo <접두어>-geo plan web kr                         # 바뀔 내용·«지금 접속 IP 가 허용되는가»(변경 없음)
sudo <접두어>-geo set web kr                          # 처음 제한을 고르면 RIR 5곳에서 대역 목록을 내려받음
sudo <접두어>-geo set web kr+ --countries JP,US       # 한국 + 선택 국가
sudo <접두어>-geo set web world                       # 제한 해제
sudo <접두어>-geo allow 203.0.113.7 | unallow …       # 항상 허용할 예외 IP·대역
sudo <접두어>-geo exempt <회원ID> | unexempt …        # 그 회원 사이트만 제한하지 않음
sudo <접두어>-geo refresh [--from-dir <폴더>] [--plan]   # 목록 갱신(주 1회 타이머가 제한 중일 때만 자동 실행)
```

- 항상 허용: 루프백·사설망·`ADMIN_CIDRS`·예외 CIDR. 목록이 없거나 비어 있으면 변경을 거부하고 이전 설정을 유지합니다(«모두 차단» 이 되지 않음).
- 스니펫 `/etc/caddy/<접두어>-geo.caddy` 는 `caddy validate` 통과 때만 반영하고 실패하면 되돌립니다. 새 목록의 대역 수가 직전보다 30% 넘게 줄면 갱신을 거부합니다. `doctor` 가 목록 30일 초과·스니펫 불일치를 경고합니다.
- **오프라인 서버**: 다른 곳에서 `delegated-{apnic,arin,ripencc,lacnic,afrinic}-extended-latest` 5개 파일을 받아 폴더에 두고 `refresh --from-dir` 로 불러옵니다.
- 이 기능을 넣기 전에 만든 회원 사이트 블록에는 import 가 없어 제한이 적용되지 않습니다(`status` 가 경고) — `<접두어>-site-caddy remove <ID>` 후 `add <ID>`.
- **앱·Paseo 직접 연결 주소에도 같은 웹 제한이 걸립니다**(1.9.0, 기본). 앱·Paseo 만 풀려면 `site.env` 에 `GEO_APPS=0`(사이트·포털 제한은 그대로). 앱 블록은 `<접두어>-app-sync`(1분 타이머)가 다시 쓰고, Paseo 블록은 `update`·설치의 마지막 점검 단계(1.9.1~), `member-update-all` 때, 또는 `sudo <접두어>-paseo-caddy-sync` 를 실행할 때 다시 써집니다(킷은 `paseo-caddy-sync` 타이머를 켜지 않습니다).
- 한계: RIR 할당 기준이라 «실제 위치» 가 아닙니다. VPN·프록시·로밍·CDN 은 우회·오차가 있으니 접근 통제의 유일한 수단으로 쓰지 마세요. 앞단 프록시(`trusted_proxies`)가 있으면 판정이 어긋날 수 있습니다. 실제 국가별 접속 시험은 하지 못했습니다.

### 서버 전체(B) — SSH·SFTP 등 (접속 불가 위험: 콘솔 접근을 먼저 확보하세요)

nftables 별도 표 `inet <접두어>_geo` 로 SSH(`sshd -T` 포트 ∪ `SSH_PORT`)와 docker 가 외부에 게시한 tcp 포트(`docker ps` 의 0.0.0.0·[::] 게시, files 모듈이면 SFTP 2022)를 «허용 대역 밖에서 오는 연결 차단» 합니다. 80/443 은 웹(A)이 맡습니다. 설정 키: `GEO_SERVER_MODE`·`GEO_SERVER_COUNTRIES`(+ 공용 `GEO_ALLOW_CIDRS`·`ADMIN_CIDRS`).

```bash
sudo <접두어>-geo refresh                              # 먼저 대역 목록을 받아 둔다(서버 전체는 자동으로 받지 않음)
sudo <접두어>-geo plan server kr                       # 막히는 포트·«내 접속 허용 여부»·거부 사유(변경 없음)
sudo <접두어>-geo set server kr [--countries JP,US] [--timeout 120]   # 좁히는 방향: 적용 → 제한 시간 안에 확정
sudo <접두어>-geo confirm server                       # 새 SSH 접속이 되는 것을 확인한 뒤 확정(부팅 유닛 <접두어>-geo-server.service 켬)
sudo <접두어>-geo rollback server                      # 표 삭제·부팅 유닛 끔·모드 world (확정 대기 중이면 직전 상태로)
sudo <접두어>-geo apply server                         # 규칙 재생성(ssh-port confirm 이 포트를 바꾸면 자동 호출)
```

- **잠금 방지**: 자동 되돌리기 타이머를 «먼저» 걸고 적재합니다(확정이 없으면 자동으로 되돌림). 확정 대기 중의 새 규칙은 `/etc/<접두어>/geo-server.pending.nft` 에만 있고, 부팅 유닛이 읽는 확정본 `geo-server.nft` 는 `confirm server` 때에만 원자 교체되므로 확정 전에 재부팅하면 확정 전 규칙이 올라오지 않습니다(대기 상태 파일이 남으면 `status`·`doctor` 가 «rollback server» 를 안내). 허용 집합에는 루프백·사설망·`ADMIN_CIDRS`·예외 CIDR 이 항상 들어갑니다. `ADMIN_CIDRS` 가 비어 있거나 사설망·루프백뿐이면 거부하며, **`--console-ok` 는 «SSH 셸에서 실행하되 콘솔을 확보했다(막혀도 콘솔로 되돌릴 수 있다)» 는 선언**입니다. 내 접속 IP 는 `SSH_CONNECTION` 과 `who` 두 값을 모두 보고, 다르면 거부하고 둘 다 없으면 판정 불가로 거부합니다(우회 옵션 없음) — `sudo` 는 환경변수를 지우므로 `sudo --preserve-env=SSH_CONNECTION <접두어>-geo set server …` 로 실행하세요(`tmux`·`su` 로 옛 값이 남은 셸이면 새로 접속하세요). `ssh-port` 변경이 진행 중이거나 반대로 geo 가 확정 대기 중이면 서로 거부하고, 대역 목록이 없거나 비면 거부합니다. 넓히는 방향(새 허용 집합이 현재 집합을 완전히 포함하고 보호 포트가 늘지 않을 때, `world` 포함)만 즉시 반영하고, 그 밖에는(국가가 같아도 허용 집합이 줄거나 게시 포트가 늘면) 확정 흐름을 탑니다.
- **허용 집합 변경 반영**: `allow`/`unallow`·`ADMIN_CIDRS` 수정·`refresh` 는 서버 전체 규칙에 자동 반영하지 않습니다(확인 없이 좁아질 수 있음). `status` 의 `server_allow_pending` 이 «다르다» 를 표시하고, 다음 `set server`(확정 흐름) 때 반영됩니다. `unallow --plan` 은 B 에서 내 접속이 빠지는지 경고합니다. `ssh-port confirm` 뒤에는 `apply server` 가 자동으로 불려 **보호 포트(SSH)만** 새 포트로 바꾸고 허용 집합은 확정본 그대로 둡니다.
- **알아 둘 것**: 방화벽을 `ufw disable` 로 직접 끄면 키트의 `DOCKER-USER → ufw-devmaru-docker` 규칙이 남아 도커 게시 포트가 계속 막힙니다 — 확정 뒤에는 `<접두어>-firewall off`(확정 전이면 `rollback`)로 끄세요. UDP 포트(SMB QUIC 등)와 포트 범위 게시는 이 규칙이 다루지 않습니다. `doctor` 가 «모드≠world 인데 표가 없음»·«확정 대기 중»·«목록 30일 초과»를 경고합니다.

### 웹 관리 화면의 «접속 지역» 탭

관리 화면(상단 «접속 지역»)에서 같은 기능을 쓸 수 있습니다. 위쪽 영역은 **웹(80/443)만** 제한합니다. SSH 포함 서버 전체는 같은 탭 아래쪽 «서버 전체(SSH 포함)» 영역이 따로 다룹니다(다음 절). 화면 맨 위에 한계 문구(RIR 할당 기준·VPN/프록시 우회·유일한 수단으로 쓰지 말 것)가 항상 표시됩니다.

- **현황**: 모드, 대역 목록 갱신 시각·합계, 선택 국가별 대역 수, 스니펫 일치, 예외 IP·대역, 제한 제외 사이트(사이트 이름만 표시), 경고.
- **모드 변경**: 모드(전 세계 / 한국만 / 한국 + 선택 국가)와 국가코드(ISO 3166 대문자 2자, 쉼표 구분)를 고르고 «미리보기» 를 누르면, **지금 보고 있는 내 접속 IP 가 새 설정에서 허용되는지**를 먼저 보여 줍니다(판정은 `<접두어>-geo plan` 이 하며, 웹이 아는 클라이언트 IP 를 넘깁니다). 인증 코드(TOTP)를 넣으면 적용됩니다.
- **거부되는 경우**(인증 코드는 소비되지 않음): 허용 범위를 **좁히는** 변경인데 내 접속이 허용되지 않거나 판정할 수 없을 때 · 한국 계열을 고르는데 대역 목록이 없거나 30일 넘게 낡았을 때(먼저 «대역 목록 갱신») · 대역 목록 갱신이 진행 중일 때 · 정비 작업 중일 때.
- **대역 목록 갱신**: 네트워크를 쓰는 백그라운드 작업입니다(브라우저를 닫아도 계속, 진행 화면에서 로그 확인). 끝나기 전에는 설정을 바꿀 수 없습니다.
- 예외 IP 를 제거하는 변경은 «내 접속» 검사를 하지 않습니다 — 내 주소를 예외로 두었다면 제거 전에 모드·국가에서 허용되는지 확인하세요.
- 모든 변경은 감사 로그(`admin-audit.log`)에 모드·국가·IP/대역·사이트 이름과 결과가 남습니다(인증 코드·세션 값은 남지 않음).

#### 웹의 «서버 전체(SSH 포함)» 영역(위험)

`<접두어>-geo` 의 server 명령(위 B 절)을 웹에서 쓰는 영역입니다. **잘못하면 서버에 SSH 로 접속할 수 없게 되고 콘솔이 있어야 복구합니다.** 화면에 빨간 경고와 한계(RIR 기준·VPN 우회·UDP·포트 범위·docker 를 거치지 않는 서비스 미포함)가 고정 표시됩니다.

- **현황**: 서버 전체 모드·nft 표 유무·보호 포트·허용 집합 원소 수·확정 대기 여부·ssh-port 진행 중 여부·«예외 목록 변경이 아직 반영 안 됨»(반영하려면 같은 모드로 다시 적용).
- **두 IP 검사**: 브라우저 접속 IP 와 SSH 로 접속하는 IP 는 다를 수 있으므로 폼에 «SSH 로 접속할 내 IP» 를 적습니다(비우면 «브라우저 IP 와 같다고 확인함» 체크 필요). 좁히는 변경은 **두 IP 가 모두 새 허용 집합에 있을 때만** 적용됩니다(`<접두어>-geo plan server` 를 두 IP 로 각각 평가, 불허·판정 불가면 `geo_self_blocked`).
- **확정 대기**: 좁히는 변경은 적용 즉시 «확정 대기» 가 시작됩니다(웹 기본 300초, 30~900초 변경 가능). 화면 상단에 남은 시간 카운트다운과 «**별도 터미널에서 새 SSH 접속이 되는지 확인**» 경고가 뜨고, 확인한 뒤 «확정»(TOTP + 체크박스 «새 SSH 접속이 되는 것을 확인했습니다») 을 누릅니다. 확정하지 않으면 자동으로 되돌아갑니다. 대기 중에는 다른 서버 전체 변경 폼이 숨겨지고 요청은 거부(409)됩니다. **대기 중 «되돌리기» 는 인증 코드 없이** 바로 되며, 확정된 제한을 «풀기»·`world` 로 넓히기는 TOTP 가 필요합니다. 넓히거나 같은 변경은 CLI 판단대로 즉시 반영됩니다.
- **웹에서 할 수 없는 것**: `--console-ok`(CLI 전용). `ADMIN_CIDRS` 가 비어 있는 서버는 웹에서 서버 전체 제한을 켤 수 없고 «서버에서 CLI 로 하세요» 안내만 나옵니다. 좁힐 때는 확인 문구 «서버 전체 제한» 입력이 필요합니다.
- **거부되는 경우**(인증 코드 소비 전): 확정 대기 중복 · ssh-port 진행 중 · 대역 목록 없음/낡음 · 대역 목록 갱신 중 · 두 IP 검사 실패 · ADMIN_CIDRS 비어 있음 · 확인 문구 불일치.
- 확정 대기 배너·남은 시간은 «접속 지역» 탭에서만 보입니다(다른 탭에는 없음). 남은 시간은 geo 도구의 대기 상태 파일(`/var/lib/<접두어>/geo-server/pending.json`)의 deadline 을 도우미가 읽어 표시합니다.

## SSH 포트 바꾸기

회원이 접속하는 SSH 포트를 `<접두어>-ssh-port` 로 «접속이 끊기지 않게» 바꿉니다. `site.env` 의 `SSH_PORT` 만 고치면 안내 문구만 바뀌고 실제 포트는 그대로입니다.

```bash
sudo <접두어>-ssh-port status                 # 듣는 포트·소켓 활성화·SSH_PORT·방화벽·진행 중인 변경
sudo <접두어>-ssh-port plan 2222              # 거부 사유와 할 일만 보여 줌(변경 없음)
sudo <접두어>-ssh-port apply 2222 [--timeout 120]   # 옛·새 포트를 둘 다 듣게 하고 자동 되돌리기 타이머 시작
ssh -p 2222 <계정>@<서버>                     # 다른 터미널에서 새 포트로 접속해 확인(지금 접속은 닫지 않음)
sudo <접두어>-ssh-port confirm                # 확정: 옛 포트 닫기 + SSH_PORT 갱신 + 방화벽 정리
sudo <접두어>-ssh-port rollback               # 즉시 원래대로(멱등)
```

- 허용 값: 22 또는 1024~65535. 킷이 쓰는 포트·다른 프로그램이 듣는 포트·임시 포트 대역(32768~60999)은 거부합니다.
- Ubuntu 26.04 는 `ssh.socket` 소켓 활성화가 기본이라 `sshd_config` 의 `Port` 만으로는 적용되지 않습니다. 이 도구는 `/etc/systemd/system/ssh.socket.d/<접두어>-port.conf`(ListenStream)를 바꾸고, 방화벽 도구가 `sshd -T` 로 포트를 읽으므로 `/etc/ssh/sshd_config.d/20-<접두어>-port.conf`(Port)도 같이 씁니다.
- 방화벽(ufw)이 적용된 상태면 `<접두어>-firewall` 로 새 포트를 열고(규칙 전체가 킷 규칙으로 교체됨), confirm 때 옛 포트를 닫습니다. 직접 ufw 를 만지지 않습니다.
- `confirm` 이 제한 시간 안에 없으면 자동으로 되돌립니다. 이 타이머는 임시라 그 사이 서버가 재부팅되면 두 포트가 열린 채 남을 수 있습니다(`rollback` 으로 정리).
- **콘솔 접근을 먼저 확보하세요**(VM 콘솔·`lxc exec` 등). 접속이 끊겼을 때: 제한 시간이 지나길 기다리거나 콘솔에서 `<접두어>-ssh-port rollback`. 클라우드·공유기의 상위 방화벽에서 새 포트도 열어야 합니다(이 도구가 다루지 않음).
- `confirm` 은 새 포트 접속에서 실행하세요(옛 포트 접속에서 실행하면 방화벽 정리 단계가 경고로 끝날 수 있음).
- 확인되지 않은 것(VM 확인 필요): ssh.socket 재시작 때 기존 연결 유지, `ListenStream=` 초기화 동작, 소켓 활성화 중 `Port` 지시어 무시.

## 도메인 바꾸기

`site.env` 의 `DOMAIN` 을 새 값으로 바꾸고 설치기를 다시 적용합니다(1.9.3~).

1. **DNS 먼저**: 새 도메인의 와일드카드(`*.<새 도메인>`)와 공통 호스트가 이 서버를 가리키게 하고, 공유기·방화벽의 80·443 포워딩을 확인합니다. DNS 가 준비되지 않은 채 적용하면 인증서 발급이 실패를 반복합니다.
2. `sudo <접두어>-member-update-all --check` 로 작업 중인 회원이 없는지 봅니다(4·5단계에서 회원 컨테이너를 재생성).
3. 다시 적용: `sudo python3 /opt/devmaru-kit/bin/devmaru-install --config /etc/<접두어>/site.env --yes` (먼저 `--plan`). 중간에 멈추면 `--resume` 으로 이어도 아래 자동 갱신이 그대로 동작합니다. **`--only` 로 일부 단계만 돌리지 마세요** — 서버 도구에는 렌더할 때 도메인이 박혀 있어 20 단계를 건너뛰면 블록이 옛 도메인으로 다시 쓰입니다(50 단계가 «경고: …옛 도메인으로 남음» 으로 알려 줍니다).
4. 출력에 «경고: 회원 개발환경 이미지(…)에 옛 도메인» 이 있으면 그 줄이 안내하는 명령으로 Golden 을 다시 빌드합니다(수십 분). 킷 버전 이미지면 `sudo env GOLDEN_REBUILD=1 python3 /opt/devmaru-kit/bin/devmaru-install --config /etc/<접두어>/site.env --yes --only 60`, 승격(promote)한 이미지면 `<접두어>-golden rc` → `promote`([Golden 운영](GOLDEN.md)).
5. `sudo <접두어>-member-update-all` — 회원 컨테이너를 새 이미지로 재생성합니다.
6. 아래 «직접 할 일» 을 처리하고 `sudo <접두어>-doctor` 로 확인합니다.

| 항목 | 다시 적용할 때 |
|---|---|
| Caddyfile 본문(포털·files·admin 등 공통 호스트) · 포털 페이지 · cockpit · admin 허용 호스트 · 서버의 `<접두어>-*` 도구 | 자동(설치기가 다시 만듦) |
| 회원 웹 블록 `/etc/caddy/sites.d/<ID>.caddy` | 자동(1.9.3~ 50 단계) — 도구가 만든 블록의 주소가 새 도메인이 아니면 `<접두어>-site-caddy add <ID>` 로 다시 씀. 1.9.2 까지는 옛 이름으로 남아 옛 이름 인증서 요청이 쌓였음 |
| Paseo 직접 연결 블록 `/etc/caddy/members.d/<ID>.caddy`(켠 회원만) | 자동(1.9.3~ 50 단계) — `<접두어>-paseo-caddy add <ID>`. 그 회원 개발환경이 꺼져 있으면 실패하고 경고만 남음 → 켠 뒤 경고의 명령을 실행 |
| 회원 앱 블록 `/etc/caddy/apps.d/` | 자동 — 50 단계가 `<접두어>-app-sync` 를 한 번 부르고, 1분 타이머도 맞춤. 앱 안의 `APP_HOST` 같은 앱 자체 설정은 회원이 고쳐야 할 수 있음(확인 못 함) |
| n8n 주소 `N8N_HOST` · `N8N_EDITOR_BASE_URL` · `N8N_WEBHOOK_URL`(`config/env/n8n.env`) | 자동(1.9.3~ 30 단계) — 이 세 키만 바꾸고(두 URL 은 옛 기본값일 때만) 이전 파일은 `n8n.env.bak.*` 로 남김. 비밀·다른 키는 그대로. 재기동은 40 단계 `docker compose up` 이 맡음 |
| Golden 이미지(회원 도구의 공개 주소, 스킬 허브 `portal.<도메인>` 등) | **자동 아님** — 같은 버전이면 다시 빌드하지 않음. 60 단계가 경고만 냄 → 위 4·5단계 |
| `site.env` 의 `ADMIN_EMAIL` · `MAIL_FROM` | **자동 아님** — 기존 값 유지. 옛 도메인 주소면 직접 바꿈 |
| 이미 발급한 1회 열람 링크 · 이미 보낸 안내 메일 | **자동 아님** — 옛 주소를 담고 있음. 링크는 `sudo <접두어>-member-link issue <ID>` 로 재발급(봉인했거나 비밀번호를 바꾼 회원은 거부) |
| Paseo 페어링 링크 | 확인 못 함 |

**직접 할 일**: 위 표의 «자동 아님» 항목, 회원에게 새 주소 안내, 옛 도메인 DNS 정리, 공유기·인증서 확인(`journalctl -u caddy` 에 새 이름 발급 성공이 보이는지, 옛 이름으로 요청이 계속되지 않는지).

> **인증서 발급 한도 주의(`TLS_MODE=acme`)**: Let's Encrypt 는 등록 도메인당 주 50개 인증서 한도가 있습니다(호스트마다 따로 발급되므로 회원·앱이 많으면 금방 찹니다). DNS 가 준비되기 전에 적용하거나 도메인을 자주 바꾸면 실패·재시도가 쌓여 한도에 걸릴 수 있습니다. 1.9.2 까지는 회원 블록이 옛 이름으로 남아 옛 이름 요청이 계속 쌓였고, 1.9.3 은 다시 적용할 때 이를 새 이름으로 바꿔 멈춥니다(남은 블록이 있으면 50 단계 경고에 회원 ID 와 명령이 나옵니다).

## 4-1. 설치 후 첫 설정 점검 `<접두어>-setup-check`

설치 직후 «끝낸 것 / 할 일 / 문제 / 수동 확인» 을 서버가 직접 확인해 보여 줍니다. **읽기 전용**이며 아무것도 바꾸지 않습니다. 선택한 모듈에 해당하는 항목만 나옵니다.

```bash
sudo <접두어>-setup-check              # 사람이 읽는 형식(✅ 완료 · ⬜ 할 일 · ⚠ 문제 · ❔ 수동 확인)
sudo <접두어>-setup-check --json       # JSON(version·summary·items[])
sudo <접두어>-setup-check --no-doctor  # doctor(느림)를 돌리지 않고 «수동» 으로 표시
```

- 종료 코드: 0 할 일·문제 없음(수동 확인 항목은 남아도 됨) · 1 오류(root 아님·설치되지 않음) · 2 사용법 · 3 할 일 또는 문제가 있음(정보용).
- 설치가 끝나는 화면(터미널·웹)에도 이 결과가 표시되고, 웹 관리 화면 «상태» 의 «첫 설정» 카드(미완료 먼저, 완료는 접힘)에서도 볼 수 있습니다.
- 비밀은 출력하지 않습니다: 비밀 파일은 «있다/없다» 만, 회원은 «명수» 만, 점검 도구 출력은 개수로만 씁니다.
- `doctor` 는 «서비스가 정상인가», 이 도구는 «첫 설정을 마쳤나» 입니다. 자동으로 확인할 근거가 없는 것(n8n 소유자 계정 생성·Uptime Kuma 초기 설정·시험 메일 발송 여부·백업 암호의 서버 밖 보관)은 ❔(수동)로 둡니다.

## 5. 점검과 로그

```bash
sudo <접두어>-doctor          # 컨테이너 · DB 확장 · Caddy · 포털 · Golden 이미지 · 디스크 · 재부팅 대비(R1~R8, 전부 경고)를 한 번에 점검
sudo <접두어>-help            # 관리 명령 요약
```

| 보고 싶은 것 | 위치 |
|---|---|
| 설치 로그 | `/var/log/<접두어>-install.log` |
| Golden 빌드 로그 | `/var/log/<접두어>-golden-build.log` |
| 회원 등록 로그 | `/srv/<접두어>/logs/member-add/` |
| 웹 접근 로그 | `/var/log/caddy/access.log` |
| 서비스 로그 | `docker logs <컨테이너>` (예: `postgres`, `n8n`, `kordoc`) |

| 설정·데이터 | 위치 |
|---|---|
| 설치 설정 (비밀 없음) | `/etc/<접두어>/site.env` |
| 비밀 | `/opt/<접두어>/config/env/*.env` · `/etc/<접두어>/secrets/` (root 만 읽음) |
| Golden 이미지 설정 | `/opt/<접두어>/config/dev-container.env` |
| 회원 데이터 | `/srv/<접두어>/users/<ID>` |
| 온보딩 | `/srv/<접두어>/onboarding/<ID>` |
| 관리 스크립트 | `/opt/<접두어>/scripts/` |

### 선택 모듈: 크롤링·스캔 방어 `crawlguard`
스캐너·과도한 크롤링을 막는 선택 모듈(기본 꺼짐). 켜면 **monitor(기록만)** 로 시작하고 72시간 뒤 사람이 `sudo <접두어>-crawlguard mode enforce` 로 올립니다. 켜기·끄기·한도·면제·주의점: [CRAWLGUARD.md](CRAWLGUARD.md).

### 선택 모듈: Obsidian 노트 동기화 `obsidian`
회원 폰·PC 의 Obsidian 과 `~/vault` 를 동기화하는 선택 모듈(기본 꺼짐, 회원별 옵트인). 명령: `<접두어>-member-vault-setup <ID>` → `<접두어>-member-recreate-one <ID>` → `<접두어>-vault-admin enable <ID>` → `<접두어>-vault-deliver <ID>`, 운영 `vault-admin status|disable|conflicts|rotate|rotate-credentials|retire|purge|pass-show|pass-clear`, 정리 `<접두어>-vault-compact`(타이머는 수동으로 켬). 끄기는 **정지만**(데이터 보존). 켜기·끄기·전달·**복원 런북(resync 포함)**·안내 페이지 `/open`·URI 암호문 임시 보관·E2EE 암호문이 DR 에 같이 들어가는 점은 [OBSIDIAN](OBSIDIAN.md).

### 호스트 uid 1000 이 회원일 때 `<접두어>-uid-move`
파일 서비스(SFTPGo)는 uid 1000 으로 돌기 때문에 호스트 uid 1000 이 회원이면 그 회원이 전원 데이터에 접근합니다(`doctor` 가 경고).
1. `sudo <접두어>-uid-move plan [<회원ID>]` — 대상·새 uid 후보·트리별 바꿀 파일 수·프로세스(컨테이너 밖 포함)·컨테이너 상태·최근 백업(읽기 전용).
2. `sudo <접두어>-backup-run` (최근 24시간 백업이 없으면 apply 가 경고합니다).
3. `sudo <접두어>-uid-move apply <회원ID> [--uid N]` — 계획을 다시 보여 주고 **회원 ID 를 다시 입력해야** 실행합니다(`--yes` 없음). 거부(rc 2): 컨테이너 밖에 그 uid 프로세스(SSH 세션·rootless docker — `loginctl terminate-user <ID>` 로 끝냄), 개발환경 tmux 작업 중, 새 uid 없음·사용 중.
   - 순서: 이 회원 개발환경 정지(`running`·`restarting` 모두) → 바꿀 파일 목록 기록(`/home/<ID>`·`users/<ID>`·`nvme/members/<ID>`·crontab·메일, uid·gid 1000 인 항목) → `usermod`·`groupmod` → 목록 파일 소유 변경(링크를 따라가지 않음) → uid 1000 을 `<접두어>-files` 로 선점 → `access apply --all` → 개발환경 재생성·시작.
   - 정지 뒤에는 **컨테이너 밖**(호스트 pid 공간, cgroup 이 docker 가 아닌) 프로세스만 다시 셉니다 — `usermod` 를 막는 것은 호스트 프로세스뿐이고(shadow 4.17 실측) 다른 컨테이너 안 프로세스는 막지 않습니다. 그래서 같은 uid 1000 으로 도는 sftpgo 등 **다른 컨테이너는 멈추지 않습니다**. 정지 사이에 SSH 로그인 등으로 컨테이너 밖 프로세스가 생기면 바꾸지 않고 멈춥니다(개발환경은 다시 시작).
   - Samba 모듈이 있으면 `usermod` 직후(apply·rollback 모두) Samba idmap 캐시를 자동으로 비웁니다(`net -s /srv/<접두어>/samba/smb.conf cache flush`) — 캐시에 옛 uid 가 남으면 회원 Samba 로그인이 `NT_STATUS_LOGON_FAILURE` 가 됩니다. 실패해도 멈추지 않고 경고만 내니, 그때는 같은 명령을 직접 실행하세요.
   - **이 회원만** 개발환경이 재생성되는 동안 멈춥니다. `shared` 의 uid 1000 파일은 바꾸지 않습니다(SFTPGo 업로드와 구분 불가 — 개수만 출력). 그래서 이 회원은 공용 sticky 폴더의 옛 파일을 지우지 못하게 됩니다.
   - 기록: `/var/lib/<접두어>/uid-move/<시각>/`(`meta.json`·`files.jsonl`, 0700). 중간에 실패하면 그 자리에서 멈추고 되돌리기 명령을 출력합니다.
4. 되돌리기(apply **직후에만** 권장): `sudo <접두어>-uid-move rollback /var/lib/<접두어>/uid-move/<시각>` — 회원 ID 재입력. `<접두어>-files` 를 지우고 uid·gid 를 1000 으로, 기록된 파일 소유를 원래대로 되돌린 뒤 개발환경을 재생성합니다. apply 뒤 새로 생긴 파일은 새 uid 로 남습니다(개수를 알려 줍니다).
   - **한계: rollback 뒤 개발환경은 뜨지 않을 수 있습니다.** Golden 이미지 안에 이미 uid 1000 사용자가 있어, 호스트 uid 가 1000 인 회원의 개발환경은 `useradd: UID 1000 is not unique` 로 초기화에 실패하고 Restarting 을 반복합니다(VM 실측 — 그래서 uid 1000 회원은 처음부터 개발환경이 정상이 아닙니다). rollback 은 시작할 때 이를 경고하고(회원 ID 재입력으로 계속), 재생성이 실패하거나 컨테이너가 `running` 이 아니면 실패(rc 1)로 알리되 **호스트 uid·파일 소유 복원은 유지**합니다(`meta.json` 의 `rollback_owner_restored`·`rollback_container`). 개발환경을 다시 쓰려면 새 uid 로 `apply` 를 다시 해야 합니다.
5. Samba 모듈: 회원 네트워크 드라이브 접속을 시험하세요(tdbsam 이 uid 를 어떻게 다루는지 실서버에서 확인하지 못했습니다).

### 회원 폴더 최상위 root 소유(5B) `<접두어>-users-lock`
1.9.1 부터 **새로 설치한 서버**는 `/srv/<접두어>/users/<ID>` 최상위가 `root:<접두어> 2750` 이고(회원·SFTPGo 는 읽기·통과만), 회원은 `workspace`·`agent-config`·`tmp`·`home-cache` **안쪽**에만 씁니다. 회원이 SFTPGo·Samba·rootless docker 로 `workspace` 를 이름 바꾸거나 링크로 바꿔치는 경로를 막습니다. 파일 서비스(웹·SFTP)와 Samba 드라이브의 첫 화면은 `workspace` 입니다. `site.env` 의 `USERS_TOP_ROOT=1` 이 표시입니다.

**기존 서버는 업데이트가 바꾸지 않습니다.** 적용하려면:
1. `sudo <접두어>-users-lock plan` — 바꿀 회원 수, 최상위에 남은 회원 파일 수, SFTPGo·Samba 변경(읽기 전용).
2. 회원에게 안내: 웹 파일·SFTP·네트워크 드라이브의 첫 화면이 `workspace` 로 바뀌고, 최상위에 있던 파일은 그대로 남지만 이름 바꾸기·삭제가 안 됩니다(옮기는 법: [ACCESS.md](ACCESS.md#최상위에-남은-파일)).
3. `sudo <접두어>-users-lock apply` — 계획을 다시 보여 주고 확인 문구 **`users-lock`** 을 입력해야 실행합니다(`--yes` 없음). SFTPGo 가 켜져 있어야 합니다(꺼져 있으면 바꾸지 않고 멈춤).
   - 순서: 기록(바꾸기 전 소유·모드·`getfacl`, `site.env`·`smb.conf` 사본) → `USERS_TOP_ROOT=1` → Samba `[homes]` 경로 → 회원마다 «SFTPGo 홈 → 최상위 잠금» (진행 `[i/n]`). 한 회원에서 실패하면 그 자리에서 멈추고 되돌리기 명령을 출력합니다.
   - 실행 중인 개발환경·tmux 는 멈추지 않습니다(컨테이너에는 최상위가 마운트되지 않음). 이미 연결된 Samba 드라이브는 다시 연결해야 새 경로가 보일 수 있습니다.
4. 되돌리기: `sudo <접두어>-users-lock rollback /var/lib/<접두어>/users-lock/<시각>` — 최상위 소유·ACL·모드, SFTPGo 홈, Samba 경로, `USERS_TOP_ROOT` 를 기록대로 되돌립니다.

`sudo <접두어>-users-lock enforce` 는 `USERS_TOP_ROOT=1` 인 서버에서 어긋난 것만(이관·복원이 되살린 회원 소유 최상위, SFTPGo 홈) 확인 없이 다시 맞춥니다. 업데이트(20 단계)가 매번 부르며, `USERS_TOP_ROOT=1` 이 아니면 아무것도 하지 않습니다. `doctor` 는 회원 소유 최상위 개수와 최상위에 남은 회원 파일 개수를 경고합니다.

---

## 6. 백업

`backup` 모듈을 선택했다면 restic 저장소가 준비되어 있습니다.

```bash
sudo <접두어>-backup-run                  # DR 스냅샷(DB 덤프 · 설정 · 회원 메타 · n8n · SFTPGo)
sudo <접두어>-backup-run --images         # 위 + 로컬 빌드 이미지 보관본(용량 큼)
sudo systemctl enable --now <접두어>-backup-weekly.timer    # 매주 일요일 새벽 자동 실행(기본은 꺼짐)
```

- 백업 결과는 `/var/lib/<접두어>/backup-last.status` 에 남습니다.
- 저장소는 `/srv/<접두어>/backups/restic`, 암호는 `/etc/<접두어>/secrets/restic-repository-password` 입니다.

**보관 정책(오래된 백업 정리).** 성공한 `backup-run` 직후에 오래된 DR 스냅샷을 자동으로 정리합니다(`restic forget --keep-within <일수>d --keep-last 3 --prune`, 태그 `<접두어>-dr` 에만 — 이미지 보관 등 다른 태그는 그대로).

```bash
sudo <접두어>-backup-retention status          # 보관 일수(설정/기본값)·스냅샷 수·마지막 정리 결과
sudo <접두어>-backup-retention plan 14         # 14일로 하면 «지워질 수·남을 수» 를 미리 보기(아무것도 지우지 않음)
sudo <접두어>-backup-retention set 38 --plan   # 설정을 바꾸지 않고 미리보기만
sudo <접두어>-backup-retention set 38          # 보관 일수 변경(site.env 백업 .bak.<날짜> 뒤 갱신, plan 결과를 먼저 출력)
sudo <접두어>-backup-retention run             # 지금 정리(다음 백업을 기다리지 않을 때)
```

- 보관 일수는 site.env 의 `BACKUP_RETENTION_DAYS`(**7~3650, 미설정이면 기본 30**)입니다. 기준은 «가장 최근 스냅샷» 이라 백업이 멈춰도 전부 지워지지 않으며, **`--keep-last 3` 으로 최소 3개는 항상 남습니다.**
- ⚠️ **일수를 줄이면 오래된 백업이 지워지고 되돌릴 수 없습니다.** `set` 은 설정만 바꾸고, 실제 삭제는 다음 성공한 백업 직후 또는 `run` 때 일어납니다. 반드시 `plan <일수>`(또는 `set <일수> --plan`)로 «지워질 스냅샷 수» 를 먼저 확인하세요. 용량은 restic 이 미리 알려 주지 않아 «추정 불가» 로 표시됩니다.
- 보관 정리가 실패해도 백업 결과(`backup-last.status` 의 PASS)는 그대로이며, 정리 결과는 `/var/lib/<접두어>/backup-retention.status` 에 남습니다. `doctor`·`setup-check` 가 실패를 경고합니다. 정비 작업과 겹치면 종료 코드 75 로 거부됩니다.
- 복구(`restore`)는 DR 스냅샷 중 가장 최근 것을 기본으로 고르므로 보관 정리가 영향을 주지 않지만, **오래된 시점으로 되돌릴 계획이 있다면 보관 일수를 그만큼 늘려 두세요.**

> **저장소 암호 파일을 서버 밖에도 보관하세요.** 잃으면 백업을 복원할 수 없습니다.
>
> 같은 서버의 디스크에만 있는 백업은 디스크 고장에 대비가 되지 않습니다. 저장소를 다른 곳으로 복사하는 것도 권합니다.

**복구**는 `sudo <접두어>-restore`, 서버 이관은 `sudo <접두어>-migrate` 로 합니다 → [복구·이관 안내](RECOVERY.md). 아래는 도구 없이 직접 꺼내 보는 방법입니다.

```bash
export RESTIC_REPOSITORY=/srv/<접두어>/backups/restic
export RESTIC_PASSWORD_FILE=/etc/<접두어>/secrets/restic-repository-password
sudo -E restic snapshots                                   # 스냅샷 목록
sudo -E restic restore latest --target /tmp/restore        # 최신 스냅샷을 임시 폴더로 꺼내기
```

꺼낸 파일에서 필요한 것(DB 덤프, 설정 등)을 직접 골라 복원합니다. 복구 절차를 연습해 두는 것을 권합니다.

### 디스크 정리 `<접두어>-disk-clean` (1.9.9)

옛 Golden 이미지·남은 canary·빌드 캐시·오래된 백업 스냅샷·이미지 아카이브와 이관 묶음을 **정해진 보호 규칙 안에서만** 지웁니다. 웹 관리 화면 «디스크 정리» 탭도 같은 도구를 부릅니다.

```bash
sudo <접두어>-disk-clean status [--json]          # 항목별 용량·정리 가능량·보호 항목과 이유(읽기 전용)
sudo <접두어>-disk-clean plan images              # 지울 목록·확보 용량·계획 지문(읽기 전용). backups 는 --days N, archives 는 --keep N 으로 미리보기
sudo <접두어>-disk-clean run images --expect <지문>   # 정비 락을 잡고 계획과 같은 항목만 지움([y/N] 확인, --yes 면 묻지 않음)
sudo <접두어>-disk-clean set archives-keep 3 --plan   # 아카이브 보관 개수(site.env DISK_ARCHIVES_KEEP, 1~100, 기본 2) 미리보기 · --plan 을 빼면 저장
sudo <접두어>-disk-clean set backup-days 45       # 백업 보관 일수 — <접두어>-backup-retention set 과 같음
```

| 항목 | 지우는 것 | 절대 지우지 않는 것 |
|---|---|---|
| `images` | `<접두어>-dev` 의 옛 버전 태그(현재·직전 말고 최근 2개 초과분)·승격된 버전 이하의 옛 RC 태그·dangling 이미지 — 태그·ID 를 지정한 `docker image rm` 만(일괄 prune 없음) | 현재 stable(포인터) · 직전 stable(`last-promote.json` 의 이전 포인터와 바로 아래 버전) · 컨테이너(멈춘 것 포함)가 쓰는 이미지 · 승격 전 RC · 이들과 같은 이미지의 다른 태그 · 형식 밖 태그 |
| `canary` | 승격된 버전 이하의 `canary-<버전>-a/b` 컨테이너 · 최근 2개 버전 밖의 canary 데이터 | 승격 전 RC 의 canary(진행 중·승격 대기) · 원클릭 업데이트가 이어서 쓸 버전 |
| `buildcache` | `docker builder prune -f --reserved-space 10GB`(10 GB 넘는 오래된 캐시. 옛 docker 는 `--keep-storage`, 둘 다 없으면 거부) | RC 빌드 중(정비 락) · «RC 검증은 끝났고 승격 전» · 승격 전 RC 가 있으면 **거부**. 디스크 여유가 60 GiB(Golden RC 기준) 이상이면 «필요 없음» |
| `backups` | 보관 일수(`BACKUP_RETENTION_DAYS`)를 넘긴 DR 스냅샷(`<접두어>-dr` 태그만, ID 를 지정한 `restic forget … --prune`) | 가장 최근 백업과 최신 3개 · 다른 태그 · 외부(Drive 등) 복사본 |
| `archives` | 종류별(이미지 아카이브 `<접두어 대문자>-GOLDEN-IMAGES-*.tar.zst` + `.sha256`·`.images.txt` / 이관 묶음 `migrate-<접두어>-*.mig`) 최신 N개 밖 | 최신 N개(기본 2) · 심볼릭 링크. 이관 묶음은 이름·크기만 보고 **열지 않습니다** |

- `run` 은 계획을 다시 계산해 `--expect`(또는 확인 직전에 보여 준 계획)와 **지문이 다르면 아무것도 지우지 않고** 종료 코드 3 으로 거부합니다. 하나라도 실패하면 그 자리에서 멈춥니다(종료 코드 1). 정비 작업 중이면 75.
- 화면 출력에는 집계만 나오고, 지운 이름·결과는 `/var/lib/<접두어>/disk-clean/run-*.log`(root 0600)에 남습니다.
- 웹: 이미지·canary·빌드 캐시는 항목별 버튼 1개 + 인증 코드, 백업·아카이브는 «백업 N개 삭제» 같은 확인 입력 + 인증 코드. 보관 설정을 줄일 때는 확인 입력 «보관 줄이기» 도 함께 넣습니다.

---

### 업데이트 채널 `<접두어>-versions` (1.12.0 — 준비 단계, 기본 동작 변화 없음)
- `site.env` 의 `UPDATE_CHANNEL`(기본 `stable`)·`CHANNEL_URL`(검증된 latest 매니페스트 주소, https)·`CHANNEL_PUBKEYS`(선택: 서명자 파일). 업데이트 때 지워지지 않는 키입니다. **지금은 latest 매니페스트가 게시되지 않았고 서비스·Golden 업데이트 도구는 채널을 읽지 않으므로 stable 과 동작이 같습니다.**
- `sudo <접두어>-versions status` 설정·적용 채널과 낡음 판정(네트워크 없음) · `lock show` 서버 lock(마지막으로 적용한 이미지) · `validate <파일>` 매니페스트 스키마 검사 · `fetch` 매니페스트 받아 캐시(실패하면 조용히 캐시 유지).
- `service-update --apply`·`golden update-all` 이 성공하면 `/var/lib/<접두어>/versions/lock.json` 에 적용 값을 기록합니다(실패해도 업데이트는 막지 않음). `--plan`·`--check` 에는 기록이 있을 때 «lock 기록» 한 줄이 더해집니다.
- 낡음: 매니페스트 `generated_at` 이 soft(기본 45일)를 넘으면 경고, hard(기본 120일)를 넘으면 latest 설정이어도 stable 로 간주합니다. 서명은 선택 기능이라 키가 없으면 sha256 만 확인하고, 키를 설정했는데 서명이 틀리면 매니페스트를 무시합니다(오류 아님).

## 7. 외부 MCP 서비스

외부 공개 MCP 서비스를 «후보»로 등록해 켤 수 있습니다. 킷의 후보 목록 `/opt/<접두어>/managed-mcp/remote-services.candidates.json` 은 비어 있습니다 — 파일 안 `_example` 과 같은 형식(name·title·url·token_help)으로 `candidates` 에 더합니다(킷 업데이트가 이 파일을 덮어쓰므로 더한 항목은 따로 보관).

```bash
sudo <접두어>-mcp-remote list               # 후보와 켜짐 여부
sudo <접두어>-mcp-remote enable example     # 켜기(후보 이름)
sudo <접두어>-mcp-remote disable example    # 끄기
```

켜도 **회원이 서비스 쪽에서 토큰을 신청**해 `~/.<접두어>/<이름>-token`(권한 600)에 저장해야 연결됩니다. 허브는 다음 요청부터 바로 반영합니다.

---

## 운영 원칙 요약

- **Golden 갱신은 전체 회원 대상으로만** 합니다. 계정 · 홈 · workspace 는 유지하고 컨테이너만 다시 만듭니다.
- **작업 중인 회원(tmux)이 있으면 갱신을 멈춥니다.** 먼저 `member-tmux-status` 로 확인하세요.
- **비밀은 설정 파일이 아니라 `secrets/` 와 `*.env`(root 600)에 있습니다.** `site.env` 는 비밀이 없습니다.
- **페어링 링크 · 초기 비밀번호는 회원에게만 전달**하고, 전달 뒤 `onboarding-seal` 로 정리합니다.
- 모든 명령은 **여러 번 실행해도 안전**하도록 만들었지만, 삭제(`member-remove`)는 되돌릴 수 없습니다.

---

## 문제 해결

| 증상 | 확인 |
|---|---|
| 회원이 로그인은 되는데 에이전트가 안 뜸 | `sudo docker ps -a \| grep dev-<ID>` 로 컨테이너 확인 → 없으면 `member-runtime-recreate-all` |
| `member-update-all` 이 «BUSY» 로 중단 | `member-tmux-status` 로 작업 중인 회원 확인 후 조율 |
| 회원 DB 접속 실패 | `member-status <ID>` 로 역할·DB 확인, 필요하면 `member-db-setup <ID> --rotate` |
| `<ID>.<도메인>` 이 안 열림 | `site-caddy status`, `journalctl -u caddy -n 50`, DNS(와일드카드 A 레코드) |
| MCP 연결 실패 | 회원 컨테이너에서 `claude mcp list` — 허브(`127.0.0.1:18940/healthz`) 응답 확인 |
| 디스크 부족 | `doctor` 의 `/srv` 여유 확인, 오래된 Docker 이미지·캐시 정리(`docker system df`) |

> 설치와 처음 설정은 [설치 가이드](INSTALL.md), 구조는 [구조 문서](ARCHITECTURE.md)를 보세요.
