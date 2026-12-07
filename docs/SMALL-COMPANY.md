# 소규모 회사 시작 안내서

> IT 담당자가 1명이거나 비전문가 관리자가, **공개 도메인**에 데브마루를 설치해 직원 10명 안팎에게 개발환경을 주는 경우를 위한 순서입니다.
>
> 명령 속 `<접두어>` 는 설치 때 정한 이름(기본 `devmaru`), `example.org` 는 우리 회사 도메인으로 바꿔 읽으세요.
>
> 이 문서에 «확인 못 함» 이라고 쓴 것은 시험해 보지 못한 것입니다. 추측으로 채우지 않았습니다.

## 1. 이 문서의 대상

- 서버 한 대에 설치해 직원이 SSH·Paseo 앱·웹으로 쓰게 하려는 관리자.
- 서버는 인터넷에서 보입니다. 그래서 **누가 무엇을 볼 수 있는지**(6절)와 **인증서·포트**(3·4·7절)를 먼저 챙깁니다.
- 설치 자체의 자세한 순서는 [INSTALL.md](INSTALL.md) 입니다. 여기서는 소규모 회사에 필요한 것만 뽑았습니다.

## 2. 필요한 것 한 장

| 항목 | 내용 |
|---|---|
| **서버** | Ubuntu 26.04 LTS, 메모리 8GB 이상(16GB 권장), 디스크 여유 60GB 이상(막는 기준은 30GB). 근거: 사전 점검 기준 |
| **회원 수별 사양** | 10명이면 메모리·디스크가 얼마나 필요한지는 **실측 없음**. 리허설은 8GB·4코어 VM 에서 설치만 통과 |
| **도메인** | 회사가 관리하는 도메인 하나(예: `example.org`) |
| **고정 공인 IP** | 서버(또는 공유기)가 인터넷에서 보이는 고정 IP 하나. 바뀌는 IP 면 DNS 도 따라 바꿔야 합니다 |
| **CGNAT 아님** | 공유기 화면의 WAN IP 와 서버에서 `curl https://api.ipify.org` 결과가 **다르면** CGNAT 를 의심합니다. 이 경우 포트 포워딩이 안 되니 고정 IP 를 신청하거나 클라우드 서버를 쓰세요 |
| **관리자 계정** | 서버에 이미 있는 `sudo` 가능한 리눅스 계정 |

## 3. DNS 만들기

도메인 관리 화면에서 A 레코드를 **서버의 공인 IP** 로 만듭니다.

**방법 A (권장) — 두 줄**

| 이름 | 종류 | 값 |
|---|---|---|
| `@` (= `example.org`) | A | 서버 공인 IP |
| `*` (= `*.example.org`) | A | 서버 공인 IP |

**방법 B — 호스트별.** 와일드카드를 쓸 수 없을 때만. 회원이 늘 때마다 `<ID>.example.org` 를 추가해야 합니다.

| 호스트 | 필요한 때 |
|---|---|
| `example.org`, `portal.example.org` | 항상 |
| `ssh.example.org` | 항상(회원 안내가 `ssh <ID>@ssh.example.org` 로 나옵니다. 웹 주소가 아니라 SSH 접속용 이름이라 인증서는 필요 없습니다) |
| `<ID>.example.org` | 회원마다(회원 등록 때 웹 주소가 자동 생성됨) |
| `<앱>.example.org` | 앱을 공개할 때마다 |
| `n8n.` · `files.` · `admin.` · `uptime.` · `cockpit.` · `smb.` | 해당 모듈을 켰을 때 |

확인(서버 공인 IP 와 같아야 합니다):

```bash
dig +short example.org
dig +short portal.example.org
dig +short ssh.example.org
```

사전 점검이 DNS 를 확인하는 이름은 `example.org`·`portal.`·(admin 모듈이면) `admin.` 뿐입니다. `ssh.`·`n8n.`·`files.` 는 점검하지 않으니 직접 `dig` 하세요.

## 4. 공유기·클라우드 포트

설치기는 서버 방화벽을 **건드리지 않습니다**([FIREWALL.md](FIREWALL.md)). 공유기(또는 클라우드 보안 그룹)에서 아래를 서버로 전달하세요. 집·사무실 서버는 서버 사설 IP 를 고정(DHCP 예약)해 두세요.

| 포트 | 용도 | 전달 |
|---|---|---|
| TCP 80 | 인증서 발급·갱신(HTTP-01) | 필요 |
| TCP 443 | 웹 | 필요 |
| UDP 443 | HTTP/3 | 선택 |
| TCP 22 | 회원 SSH(포트를 바꿨다면 그 포트) | 직원이 사무실 밖에서 SSH 를 쓸 때 필요 |
| TCP 2022 | SFTPGo 의 SFTP(`files` 모듈) | **전달하지 않는 것을 권장.** 서버 방화벽을 적용하면 `ADMIN_CIDRS` 밖에서는 막힙니다. 파일 주고받기는 `https://files.example.org/` 웹으로 됩니다 |

> 같은 서버에서 방화벽을 켜면(`sudo <접두어>-firewall plan` 으로 먼저 보기) 위 규칙 중 SSH·80·443·UDP 443 이 열리고 2022 는 닫힙니다. 설치만 한 서버는 방화벽이 꺼져 있어 2022 가 서버 IP 로 직접 오면 열려 있습니다(0.0.0.0 게시).

**사무실 안에서 공개 도메인으로 접속할 때(헤어핀 NAT).** 직원이 사무실 Wi-Fi 에서 `https://portal.example.org` 를 열면 공유기가 내부에서 되돌려 줘야(헤어핀 NAT) 하거나, 사무실 내부 DNS 가 서버의 사설 IP 를 알려 줘야 합니다. 공유기마다 지원 여부가 다르고 **이 킷으로 시험하지 못했습니다(확인 못 함).** 사무실 안에서만 안 열리면 이 문제를 의심하세요.

## 5. 설치 직후 30분 안에 할 일

1. 상태 점검 — 전부 «성공» 이어야 합니다.
   ```bash
   sudo <접두어>-doctor
   sudo <접두어>-setup-check
   ```
   `setup-check` 는 첫 설정 중 남은 것(⬜)·문제(⚠)·수동 확인(❔)을 알려 줍니다.
2. 방화벽 계획 보기(바꾸지 않음) — 적용은 콘솔 접근을 확보한 뒤에.
   ```bash
   sudo <접두어>-firewall plan
   ```
3. **n8n 을 켰다면** 소유자 계정을 관리자가 먼저 만드세요. 1.9.3 부터 n8n 은 `ADMIN_CIDRS`(관리자 대역) 안에서만 열립니다. 직원 PC 에서도 쓰게 하려면 그 대역을 `ADMIN_CIDRS` 에 추가하세요([N8N.md](N8N.md)).
4. **admin 모듈을 켰다면** `sudo <접두어>-admin-setup totp-enroll` 로 인증 앱을 등록하고 복구 코드를 따로 보관하세요([INSTALL.md](INSTALL.md#웹-관리-화면-선택-모듈-admin)).
5. 6절 표를 보며 밖에서(휴대폰 LTE 등) 각 주소가 무엇을 보여 주는지 눈으로 확인하세요.

## 6. 공개 면 점검표 — 인터넷에서 처음 온 사람이 보는 것

| 주소 | 처음 온 사람이 보는 것 |
|---|---|
| `example.org` | «Caddy OK» 한 줄, `/assets`, (link 채널을 켰다면) `/start/<토큰>` |
| `portal.example.org` | Guide·Skills·Tools 페이지가 **공개**입니다. SSH 호스트·포트·files 호스트 정보가 보입니다. `/ops` 는 `ADMIN_CIDRS` 밖에서 403 |
| `files.example.org` | 로그인 화면. 관리자 계정은 설치기가 무작위 비밀번호로 미리 만들어 두어 첫 방문자가 관리자를 만들 수 없습니다. 회원 로그인은 열려 있습니다 |
| `<ID>.example.org` | 회원이 공개한 정적 사이트. **인증 없음**(공개용이라 의도된 동작), 접속 지역 제한만 적용 가능 |
| `<앱>.example.org` | 기본 공개(`access=public`) |
| `n8n.example.org` | 1.9.3 부터 `ADMIN_CIDRS` 안에서만 열림 |
| `admin.` · `uptime.` · `cockpit.` | 관리자 대역 전용(admin 은 `ADMIN_WEB_CIDRS`) |
| kordoc · markitdown · crawl4ai | 인터넷 경로 없음(127.0.0.1 에만 게시) |
| SSH(`ssh.example.org`) | 회원 SSH 는 개발환경으로 들어가고 포트 전달은 막혀 있습니다 |

알아 둘 것:

- **알려진 한계:** 회원의 초기 비밀번호는 SFTPGo(files)에서 첫 로그인 뒤 바꾸지 않아도 무기한 유효합니다. 회원에게 **첫 로그인 뒤 반드시 비밀번호를 바꾸라고** 안내하세요.
- 회원 ID·앱 이름은 호스트마다 HTTP-01 인증서를 받으므로 **인증서 투명성 목록에 공개**됩니다. 비밀스러운 이름(실명·고객사 이름)을 ID 로 쓰지 마세요.
- 기본 포트 열림: TCP 22·80·443·UDP 443·TCP 2022. n8n(5678)·SFTPGo 웹(8080)·kordoc(3400)·markitdown(3410)·crawl4ai-api(3431)는 127.0.0.1 에만 게시됩니다.

## 7. 인증서 발급 실패 대처

처음 접속에서 «연결할 수 없음»·인증서 오류가 나면 순서대로 봅니다.

1. **80 포트**: 인터넷에서 서버 80 에 닿아야 합니다(443 만으로는 발급되지 않습니다).
2. **DNS 전파**: `dig +short portal.example.org` 가 서버 공인 IP 인지. 방금 만들었다면 몇 분~수 시간 기다립니다.
3. 로그: `sudo journalctl -u caddy -n 50`
4. **Let's Encrypt 한도**: 같은 도메인에 대해 주당 발급 수에 한도가 있습니다(공식 안내 기준 주당 50개 — 이 킷에서 확인 못 함, 최신 값은 Let's Encrypt 문서). 회원·앱이 많거나 재설치를 반복하면 걸릴 수 있습니다.
5. **CAA 레코드**: 도메인에 CAA 레코드가 있으면 Let's Encrypt(`letsencrypt.org`)가 허용돼 있어야 합니다. `dig CAA example.org`
6. 임시 우회: 설정 파일에 `TLS_MODE=internal` 을 넣으면 자체 인증서로 열립니다(브라우저 경고 — 12절).

그래도 안 되면 `sudo <접두어>-support-bundle` 결과를 [SUPPORT.md](SUPPORT.md) 대로 첨부해 문의하세요.

## 8. 첫 회원과 안내 전달

초기 비밀번호를 화면에서 복사해 메신저로 보내지 않도록, **1.9.4 이상의 새 설치는 기본이 1회 열람 링크(link 채널)** 입니다(안내 채널·메일 방식을 따로 정하지 않았을 때). 링크 서비스가 못 뜨면 등록은 막히지 않고 화면 표시로 대신합니다. 옛 방식(화면에 비밀번호 표시)으로 두려면 `ONBOARD_CHANNELS=screen`.

**이미 설치한 서버(1.9.3 이하)는 `update` 해도 채널이 바뀌지 않습니다.** link 로 바꾸려면 1~2 를 하세요(새 설치는 건너뛰고 3 부터).

1. 설정 파일(`/etc/<접두어>/site.env`)에 한 줄 추가(공백이 있으면 따옴표 — 14절):
   ```
   ONBOARD_CHANNELS="link"
   ```
2. 적용(관련 단계만 다시 실행):
   ```bash
   sudo python3 /opt/devmaru-kit/bin/devmaru-install --config /etc/<접두어>/site.env --yes --only 50,52,53
   ```
3. 회원 등록, 그리고 링크 서비스 점검:
   ```bash
   sudo <접두어>-member-add alice --email alice@example.org
   sudo <접두어>-onboard-deliver --check
   ```
4. 화면에 나온 `https://example.org/start/<토큰>` 을 회원에게 전달합니다.

동작([ONBOARDING.md](ONBOARDING.md)): 링크는 24시간 유효하고, 열면 한 번만 비밀번호·접속 방법·Paseo QR 이 보이며 그 뒤 폐기됩니다. 메신저 미리보기 봇이 링크를 먼저 열어도 «확인 화면» 만 나오고 소비되지 않습니다. 전달이 끝나면 `sudo <접두어>-onboarding-seal <ID>`.

> **서버를 재부팅하면** 링크와 초기 비밀번호 임시 파일(`/run` 아래, 메모리)이 사라집니다. 아직 못 전달했다면 비밀번호를 다시 발급하세요(현재 비밀번호는 즉시 무효가 됩니다).
> ```bash
> sudo <접두어>-member-password reset <ID>
> ```

## 9. 회원 사용

회원에게는 [MEMBER-GUIDE.md](MEMBER-GUIDE.md) 를 전달하세요. 요점:

1. **Paseo 앱**: 받은 QR·링크로 호스트를 추가합니다. 링크는 영구 자격증명처럼 다룹니다.
2. **SSH**: `ssh <ID>@ssh.example.org` — 개발환경 안으로 들어갑니다. 첫 로그인에서 비밀번호를 바꿉니다(강제).
3. **파일**: `https://files.example.org/`(files 모듈) 에 같은 ID·현재 비밀번호로 로그인합니다.
4. **사이트 공개**: 개발환경의 `/workspace/<프로젝트>/publish/` 폴더에 넣은 정적 파일이 `https://<ID>.example.org/<프로젝트>/` 로 공개됩니다(에이전트에게 «웹에 공개해 줘» 라고 해도 됩니다).

## 10. 백업

- `backup` 모듈을 선택해야 준비됩니다. **정기 타이머는 기본 꺼짐**입니다.
  ```bash
  sudo <접두어>-backup-run
  sudo systemctl enable --now <접두어>-backup-weekly.timer   # 매주 일요일 새벽
  ```
- 저장소 `/srv/<접두어>/backups/restic` 는 **같은 서버 디스크**입니다. 저장소 복사본과 암호 파일(`/etc/<접두어>/secrets/restic-repository-password`)을 **서버 밖**에도 보관하세요. 암호를 잃으면 복원할 수 없습니다.
- 대상은 DB 덤프·설정·회원 메타·n8n·SFTPGo 입니다. **회원 workspace(작업 파일)는 포함되지 않습니다.** 별도로 복사해 두는 방법을 정하세요.
- 복원 시험을 한 번 해 두세요: `sudo <접두어>-restore plan`(읽기 전용). 자세한 내용은 [OPERATIONS.md](OPERATIONS.md#6-백업)·[RECOVERY.md](RECOVERY.md).

## 11. 업데이트 순서

회원이 작업 중이 아닌 시간에 합니다.

```bash
sudo <접두어>-member-update-all --check    # 작업 중인 회원이 있는지(READY/BUSY)
sudo <접두어>-update                        # 서버(킷) 업데이트
sudo <접두어>-member-update-all             # 회원 개발환경을 새 이미지로 교체(컨테이너 재생성)
```

`update` 만으로는 실행 중인 회원 컨테이너가 바뀌지 않습니다([OPERATIONS.md](OPERATIONS.md#4-업데이트)).

## 12. 도메인 없이 쓰기

- 설정 파일에 `TLS_MODE=internal`, 설치 때 `--skip-dns`. Caddy 가 자체 인증서를 씁니다.
- **한계:** 브라우저가 «안전하지 않음» 을 띄우고, 이름은 각 PC 의 `hosts` 파일에 직접 적어야 풀리며, 모바일 앱·외부 도구가 인증서를 거부할 수 있고, 회원 사이트를 외부 사람에게 보여 줄 수 없습니다.
- 이 방식으로 리허설 VM 설치는 끝까지 통과했습니다. 상세: [INSTALL.md](INSTALL.md).

## 13. 도메인을 바꿀 때

[OPERATIONS.md](OPERATIONS.md) 의 «도메인 바꾸기» 절을 따르세요(이 문서에는 옮기지 않았습니다).

## 14. 설정 파일(`site.env`) 쓰는 법

공백이 있는 값은 **반드시 따옴표**로 감쌉니다.

```
ONBOARD_CHANNELS="link"
ADMIN_CIDRS="203.0.113.5/32 10.0.0.0/8"
```

`#` 가 든 값(비밀번호·주소)도 따옴표로 감쌉니다 — 따옴표 없이 쓰면 `#` 뒤가 주석으로 읽혀 잘립니다.

1.9.3 부터 `--config` 로 읽는 새 파일에 따옴표 없는 공백 값이 있으면 줄 번호와 함께 설치가 멈춥니다(이전 버전은 첫 단어만 읽고 나머지를 조용히 버렸습니다). 상세: [INSTALL.md](INSTALL.md#3-ai-에이전트에게-설치-맡기기-선택).
