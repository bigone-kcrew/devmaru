<p align="center"><img src="docs/assets/devmaru-512.png" width="160" alt="데브마루 아이콘 — 마루판처럼 쌓인 서버 위에 터미널 프롬프트가 켜진 모양"></p>

# 데브마루 — 소규모 조직의 셀프호스팅 개발 기반 인프라

> 남는 PC를 서버로 활용해 **우리 팀의 개발 마루**로 만듭니다. 서비스 이름 · 도메인 · 명령 접두어는 설치할 때 직접 정합니다.
>
> 셀프호스팅 · 서비스별 선택 설치 · MIT 라이선스 · 1.17.1 베타

- **회원별 개발환경** — Claude Code · Codex · 스킬 26종이 갖춰진 격리 컨테이너. SSH 나 Paseo 앱으로 바로 들어갑니다.
- **바로 공개 · 내 DB** — 정적 사이트와 서버 앱을 `<ID>.도메인` 으로 공개하고, 회원마다 PostgreSQL DB 를 받습니다.
- **문서 · 자동화 · 파일** — Kordoc(HWP) · MarkItDown · Crawl4AI 를 MCP 로, 그리고 n8n · SFTPGo 를 함께 설치합니다.
- **웹으로 설치 · 관리** — 웹 설치 화면과, 선택 모듈 `admin` 의 웹 관리 화면(회원 · Golden · 서비스 · 접속 지역).

```bash
curl -fsSL https://raw.githubusercontent.com/bigone-kcrew/devmaru/main/install.sh | sudo bash
```

준비물 · 웹 화면 설치 · Windows PC 는 아래 [설치](#설치)를 보세요.

| 구분 | 내용 |
|---|---|
| **릴리스** | [v1.17.1](https://github.com/bigone-kcrew/devmaru/releases/tag/v1.17.1) |
| **필요 환경** | Ubuntu 26.04 (x86_64 · arm64 — 맥 미니의 Lima VM 에서 시험, [MAC.md](docs/MAC.md)) · 메모리 8GB+ (16GB 권장) · 디스크 80GB 이상 권장(60GB 는 설치는 되지만 update 여유 부족) |
| **설치 시간** | 약 18분 (Golden 빌드 포함, 네트워크에 따라 다름) |
| **이런 곳에** | 공공 실험실 · 연구 모임 · 동호회 · 소규모 개발팀 |
| **라이선스** | MIT ([`LICENSE`](LICENSE)) |

[![웹 설치 화면 — 질문 입력, 계획 확인, 진행, 완료](docs/assets/screens/install-web-sheet.png)](docs/assets/screens/install-web-sheet.png)

위 화면은 `sudo python3 /opt/devmaru-kit/bin/devmaru-install --web` 으로 여는 웹 설치 화면입니다(예시 값 사용). 실패했을 때와 휴대폰 화면은 [두 번째 모음](docs/assets/screens/install-web-sheet2.png)에, 각 화면의 원본 크기 이미지는 [`docs/assets/screens/`](docs/assets/screens/)에, 터미널로 설치할 때의 화면은 [설치 화면 모음](docs/INSTALL-SCREENS.md)에 있습니다.

---

## 어떤 서비스인가요

개발환경을 사람마다 따로 꾸리면 시간이 많이 들고, 서버·인증서·데이터베이스를 직접 챙기기도 부담입니다.
데브마루는 서버 한 대에 **회원별 개발환경과 그 뒤를 받치는 서비스**를 한 번에 올려 줍니다.

- 회원은 자기 컨테이너에서 Claude Code · Codex 같은 에이전트와 함께 작업합니다.
- 휴대폰이나 PC의 Paseo 앱으로 터미널 없이 에이전트를 지켜보고 지시합니다.
- 만든 사이트·앱은 `<ID>.도메인` 으로 바로 공개하고, 필요하면 회원별 DB를 받습니다.

관리자는 설치 때 질문 몇 개에 답하면 됩니다.

> **이름 뜻** — 데브(dev, 개발) + 마루(한옥에서 식구들이 모이는 널찍한 마루, 그리고 «기반·꼭대기»를 뜻하는 우리말). 개발자들이 모여 일하는 기반 자리입니다.

---

## 무엇을 주나요

| 구성 | 쓰임 |
|---|---|
| **회원별 개발환경** | 격리된 컨테이너 · Claude Code · Codex · gh/glab · 스킬 26종(Golden 이미지 빌드가 개수를 검사) |
| **Paseo 원격 접속** | 등록하면 만들어지는 QR·링크로 Paseo 앱에서 바로 연결 |
| **웹 공개** | 정적 사이트·앱을 `<ID>.도메인` 으로 공개 (자동 인증서) |
| **PostgreSQL 18** | pgvector · pg_bigm 포함, 회원별 DB 발급 |
| **문서·수집** | Kordoc(HWP) · MarkItDown · Crawl4AI 를 MCP 로 바로 사용 |
| **자동화·파일** | n8n · SFTPGo(웹/SFTP 파일 서비스) |
| **포털** | 회원용 안내(Guide) · Skills · Tools 페이지 — Core 스킬과 켜 둔 도구 목록은 설치가 채웁니다(`<접두어>-portal-sync`). 선택 설치용 Catalog 스킬은 포함하지 않아 비어 있습니다 |
| **크롤링·스캔 방어** | 선택 모듈 `crawlguard`(기본 꺼짐) — IP 별 연결 한도·자동 차단·AI 학습 크롤러 거절, 켜면 monitor(기록만)로 시작 ([설명](docs/CRAWLGUARD.md)) |
| **Obsidian 노트 동기화** | 선택 모듈 `obsidian`(기본 꺼짐, 회원별 옵트인) — 폰·PC 의 Obsidian 과 `~/vault` 실시간 동기화(CouchDB + Self-hosted LiveSync, E2EE) ([설명](docs/OBSIDIAN.md)) |
| **Golden 자동 업데이트** | 선택 모듈 `golden-auto`(기본 꺼짐) — 매주 일요일 새벽 무인으로 숙성 72시간 지난 패치·마이너만 RC·승격하고 작업 중이 아닌 회원만 갱신, 알림은 웹훅·메일 한 방향 ([설명](docs/GOLDEN-AUTO.md)) |
| **운영 도구** | `doctor` · `update` · restic 백업(선택, 정기 타이머는 기본 꺼짐) · Cockpit · 웹 설치 화면 · **웹 관리 화면**(선택) |

모든 서비스는 **선택**할 수 있습니다. (필수: PostgreSQL · Caddy · Golden · 포털)

---

## 회원은 무엇을 할 수 있나요

> 회원은 **개발환경을 꾸밀 필요가 없습니다.**
>
> 계정을 받아 SSH 로 접속하는 순간, 에이전트·스킬·MCP 가 갖춰진 자기 개발환경 안입니다.
>
> 에이전트와 함께 만들고, DB 를 쓰고, 정적 페이지든 서버 앱이든 바로 공개합니다.

| 하고 싶은 일 | 이렇게 됩니다 | 설정 |
|---|---|---|
| **접속** | `ssh <ID>@서버` 로 로그인하면 내 개발환경으로 자동 입장 | 자동 |
| **원격** | 등록하면 Paseo 앱용 QR·링크가 만들어짐 | 자동 |
| **에이전트** | Claude Code · Codex · 스킬 26종이 이미 설치됨 | 자동 |
| **정적 공개** | `publish/` 폴더에 파일을 두면 `<ID>.도메인/<프로젝트>/` (1분 이내) | 자동 |
| **서버 앱 공개** | `<접두어>-app publish <이름> <포트>` → `<이름>.도메인` | 자동 |
| **내 DB** | 회원 전용 PostgreSQL DB 자동 준비, 다른 회원 DB 는 막힘 | 자동 |
| **문서·수집 MCP** | Kordoc · MarkItDown · Crawl4AI 도구를 에이전트가 바로 호출 | 자동 |
| **파일** | SFTP·웹 파일 계정 자동 생성, SSH 비밀번호와 동기화 | 자동 |
| **n8n 자동화** | 서비스는 설치됨 — 관리자가 소유자 계정을 만든 뒤 회원 초대 | 수동 |

**이렇게 흘러갑니다**

1. 관리자가 회원을 등록하고 «1회 열람 링크»(새 설치의 기본 전달 방식)를 전해 받습니다. 링크를 열어 초기 비밀번호를 확인하고, 첫 로그인에서 비밀번호를 바꿉니다.
2. SSH 로 접속하면 자동으로 내 개발환경(`dev-<ID>`)에 들어갑니다. 또는 Paseo 앱으로 연결합니다.
3. 에이전트에게 «이런 사이트를 만들어 줘»라고 말합니다. 스킬과 MCP 는 이미 준비돼 있습니다.
4. 만든 결과를 정적 페이지로, 또는 서버 앱으로 공개합니다. 내 DB 가 필요하면 바로 연결합니다.

> 표의 «설정» 이 «자동» 인 항목은 빈 서버에 설치한 뒤 **회원 계정으로 실제로 확인**했습니다. (내부 인증서 모드, 서버 한 대)
>
> 서버 앱은 회원당 5개 · 기본 30일 만료 같은 규칙이 자동 적용됩니다. 규칙은 `<접두어>-app ports` 로 확인합니다.
>
> Paseo 앱에서의 실제 연결과 n8n 회원 초대는 앱·메일 설정이 필요해 이 시험에 포함하지 않았습니다.

---

## 관리자는 무엇을 할 수 있나요 (웹 관리 화면)

> 선택 모듈 `admin` 을 켜면 `admin.<도메인>` 에서 **관리자 한 명**이 회원과 서버를 웹으로 관리합니다. 터미널 명령을 몰라도 회원 등록부터 정지·삭제·한도·공개·DB 까지 할 수 있습니다.
>
> 로그인은 **관리자 리눅스 계정 비밀번호 + 인증 앱(TOTP) 코드**입니다. 별도 계정을 만들지 않습니다.

![웹 관리 화면 — 회원 목록(위 줄 그룹 메뉴·아래 줄 탭, 오른쪽 위 재확인·로그아웃·테마)](docs/assets/screens/admin-overview.png)

| 할 수 있는 일 | 어떻게 됩니다 |
|---|---|
| **회원 등록·목록** | ID·이메일만 넣으면 계정·컨테이너·DB·파일 계정이 만들어집니다. 진행 로그를 터미널 모양으로 보여 주고, 초기 비밀번호는 **한 번만** 표시합니다. 같은 이메일로는 등록할 수 없습니다 |
| **안내 전달** | 1회 열람 링크 발급·폐기, 봉인, Paseo 페어링 갱신. 온보딩 파일이 남았는지 한눈에 보입니다 |
| **정지·재개** | SSH(비밀번호·키)·열린 세션·컨테이너·파일·Samba·DB·웹 공개를 한꺼번에 막고, 재개하면 **정지 전 상태 그대로만** 되돌립니다 |
| **삭제** | 정지 → 아카이브 → 7일 유예 기간 → 관리자가 인증 코드와 ID 를 직접 입력해 최종 삭제. 그 전에는 언제든 취소할 수 있습니다. 회원에게 Obsidian vault 가 있으면 «vault 도 함께 영구 삭제» 체크(기본 체크, 해제하면 보관으로 남음)가 보입니다 |
| **아카이브** | 회원 데이터·홈·DB 를 검증된 압축 파일로 보관하고, 웹에서 내려받습니다(이어받기 지원) |
| **자원 한도** | 메모리·CPU·swap 을 회원별로 조절합니다. 실행 중인 tmux 작업은 끊기지 않습니다 |
| **웹 공개·DB** | 회원 사이트·앱 공개를 켜고 끄고, 회원 DB 의 크기·연결 수를 보고 암호를 교체합니다 |
| **개요(상태)** | 로그인하면 먼저 열립니다. 서비스 컨테이너·점검 결과·백업·갱신 준비·최근 관리자 활동을 봅니다 |
| **SSH 포트 변경** | 옛 포트와 새 포트를 동시에 열어 두고 새 포트로 접속해 확인한 뒤 확정합니다. 확정하지 않으면 자동으로 되돌아옵니다 |
| **첫 설정** | 설치 뒤 «첫 설정» 카드가 ✅ 완료 · ⬜ 할 일 · ⚠ 문제 · ❔ 수동 확인 으로 알려 줍니다(읽기 전용) |
| **Golden** | 개발환경 이미지의 현황·업스트림 대조, RC 빌드, 승격, 회원 컨테이너 갱신(작업 중인 tmux 가 없을 때만) |
| **서비스 업데이트** | compose 서비스를 점검·계획한 뒤 **하나씩** 적용합니다. 백업·헬스 확인을 거치고 실패하면 자동으로 되돌립니다 |
| **접속 지역** | 웹(80/443)과, 따로 «서버 전체(SSH 포함)» 를 «전 세계 / 한국만 / 한국 + 선택 국가» 로 제한합니다. 변경 전에 **내 접속이 허용되는지** 보여 주고, 서버 전체 제한은 확정하지 않으면 자동으로 되돌립니다 |

**메뉴(1.15.0)** — 위 줄에 다섯 그룹, 그 아래 줄에 그룹 안의 탭이 보입니다. 오른쪽 위에는 «재확인»(작은 링크)·로그아웃·라이트/다크가 항상 보입니다(휴대폰에서도).

| 그룹 | 탭 | 예전 메뉴에서 |
|---|---|---|
| **개요** | 상태 | «상태» |
| **회원** | 목록 · 등록 | «회원» · «회원 등록» |
| **공개** | 웹 공개 | «웹 공개» |
| **서버** | Golden · 서비스 · 디스크 정리 · 시스템 설정 | 같은 이름 |
| **접근·기록** | 접속 지역 · 관리 기록 | «접속 지역» · 상태 화면 맨 아래 «최근 관리자 활동» |

주소(URL)는 하나도 바뀌지 않았습니다(북마크 그대로). 위험한 단추는 등급에 맞게 빨갛게 보입니다 — **Golden 원클릭 업데이트**는 빨간 단추와 경고 상자가 붙고, 디스크 정리는 이미지·canary·빌드 캐시(되돌릴 수 있는 쪽)는 보조 단추, 백업·아카이브 삭제만 빨간 단추입니다.

![웹 관리 화면 — 회원 최종 삭제(vault 도 함께 영구 삭제 체크)](docs/assets/screens/admin-delete-vault.png)

![웹 관리 화면 — 휴대폰 크기(그룹 메뉴 5개와 로그아웃·테마가 한 화면에)](docs/assets/screens/admin-mobile-menu.png)

**화면 모음** — [회원 등록 진행 로그(라이트·다크)](docs/assets/screens/admin-progress-dark.png) · [Golden 탭](docs/assets/screens/golden.png) · [서비스 탭](docs/assets/screens/service.png) · [접속 지역 탭(웹)](docs/assets/screens/geo.png) · [첫 설정 카드](docs/assets/screens/setup-check.png) · [전체 폴더](docs/assets/screens/)

**접속 지역 제한은 두 가지입니다.**

![웹 관리 화면 — 접속 지역 탭의 «서버 전체(SSH 포함)» 영역(확정 대기·두 IP 검사)](docs/assets/screens/geo-server.png)

- **웹(80/443)** 만 제한하는 것과, 따로 **SSH 를 포함한 서버 전체**(nftables, docker 가 게시한 tcp 포트 포함)를 제한하는 것이 있습니다.
- 서버 전체 제한은 접속 불능 위험이 있어 확정 대기 · 자동 되돌리기 · «내 접속 IP» 검사를 거칩니다. 콘솔 접근을 먼저 확보하세요. UDP · 포트 범위 게시 · docker 를 거치지 않는 호스트 서비스는 다루지 않습니다.
- 설치 때는 아무것도 막지 않습니다(기본 «전 세계»). 설치 뒤 직접 고릅니다.
- 국가 대역은 RIR 공개 할당 기준이라 «실제 위치» 와 다를 수 있고 VPN · 프록시로 우회됩니다. 접근 통제의 유일한 수단으로 쓰지 마세요. → [운영 가이드](docs/OPERATIONS.md#접속-지역-제한)

**그 밖에**

- **OS(apt) 업데이트와 킷 업데이트 적용은 웹에 없습니다.** «서비스» 탭의 «킷 업데이트 확인» 은 읽기 전용이며, 킷 적용은 서버에서 `sudo <접두어>-update` 로 합니다.
- 터미널에서는 `sudo <접두어>-setup-check` 로 같은 첫 설정 점검을 합니다. n8n 소유자 계정 생성·Uptime Kuma 초기 설정은 자동 확인 방법이 없어 ❔ 로 남습니다.

**안전하게 만들었습니다**

- 화면(웹)은 표시와 중계만 하고, 인증·세션·작업 실행은 별도의 root 도우미가 판단합니다. 도우미는 **허용된 작업 목록**만 실행합니다.
- 정지 해제·삭제·암호 교체·내려받기처럼 위험한 작업은 **그때마다 새 인증 코드**를 요구합니다.
- 초기 비밀번호·링크 같은 비밀은 별도 통로로만 받아 메모리에 두고 한 번만 보여 줍니다. 로그·감사 기록에는 남기지 않습니다.
- 평문 HTTP 는 없습니다. 접속 경로는 공개 도메인, 사설 IP(내부 인증서), SSH 터널(`https://localhost:8444`) 세 가지입니다.
- 회원의 대화·세션 제목·파일 이름은 수집하지 않습니다.

**켜는 법** — 설치 때 `admin` 모듈을 고르거나, 설정의 `MODULES` 에 `admin` 을 넣고 설치 단계를 다시 실행한 뒤 서버에서 `sudo <접두어>-admin-setup totp-enroll` 로 인증 앱을 등록합니다. 자세한 순서는 [설치 가이드](docs/INSTALL.md#웹-관리-화면-선택-모듈-admin) 를 보세요.

---

## 설치

### 1. 준비

- **서버** — Ubuntu 26.04 LTS (x86_64. arm64 는 Apple Silicon 맥 미니의 Lima VM 에서만 시험했습니다 — [MAC.md](docs/MAC.md)), 인터넷 연결
- **도메인** — A 레코드: `도메인`, `portal.도메인` 필수 (`*.도메인` 와일드카드 권장)
- **포트** — 80 · 443 개방 (인증서 자동 발급)
- **관리자 계정** — `sudo` 가능한 리눅스 계정

### 2. 설치 명령

```bash
curl -fsSL https://raw.githubusercontent.com/bigone-kcrew/devmaru/main/install.sh | sudo bash
```

> 기본은 **GitHub 릴리스**에서 받습니다. 대체 출처(GitLab)에서 받으려면 `DEVMARU_SOURCE=gitlab` 을 앞에 붙입니다(`curl … | sudo DEVMARU_SOURCE=gitlab bash`). `sudo <접두어>-update` 도 같은 규칙입니다.

질문에 답하면 됩니다. Enter 만 누르면 [기본값]을 씁니다.

#### 맥 미니(Apple Silicon)에 설치하려면

맥 터미널에서 한 줄입니다(`sudo` 없이). Lima VM 을 만들고 그 안에 위 설치를 자동으로 진행합니다. 명령줄 도구와 Homebrew 는 직접 설치해 두어야 합니다. 이 스크립트로 실제 맥 미니(Apple Silicon)에 설치를 마쳤고(2026-12-08, 공개 도메인·인증서·메일·웹 관리 화면까지 구성), 실패하면 [MAC.md](docs/MAC.md) 의 «직접 하기» 순서로 이어갈 수 있습니다.

```bash
curl -fsSL https://raw.githubusercontent.com/bigone-kcrew/devmaru/main/install-mac.sh | bash
```

#### 웹 화면으로 설치하려면

GitHub 계정은 필요 없습니다. 처음 설치라면 내려받기부터 웹 화면 열기까지 한 줄입니다.

```bash
curl -fsSL https://raw.githubusercontent.com/bigone-kcrew/devmaru/main/install.sh | sudo bash -s -- --web
```

이미 `/opt/devmaru-kit` 이 있으면 `sudo python3 /opt/devmaru-kit/bin/devmaru-install --web` 으로 설치기만 엽니다.

어디에서 열리는지는 서버 환경에 따라 다릅니다.

- **같은 내부망의 기기(QR)** — 터미널이 있고 서버에 사설 IP 가 있으면 기본 선택으로 제안됩니다(HTTP · 토큰만 보호, 같은 서브넷만 접속). 질문 없이 정하려면 `--web --lan`.
- **서버 안(127.0.0.1)만** — `--tunnel`, 사설 IP 가 없는 서버, 또는 질문할 터미널이 없는 경우입니다. 내 PC에서 `ssh -L 8765:127.0.0.1:8765 <사용자>@<서버>`(서버에 SSH 로 로그인하는 계정 · 서버의 IP/도메인) 터널을 연 뒤 터미널에 표시된 주소를 여세요.

자세한 내용은 [설치 가이드](docs/INSTALL.md)에 있습니다.

#### Windows PC 에서 설치하려면

데브마루는 **Ubuntu Server 26.04** 용입니다. Windows 11 PC 를 서버로 쓴다면:

- **권장 — VM**: Hyper-V 또는 VirtualBox 에 **Ubuntu Server 26.04 LTS VM** 을 만들고, VM 안에서 위 «설치 명령» 을 그대로 실행합니다. Windows 위에서 직접 시험하지는 않았습니다(Ubuntu 26.04 VM 에서는 시험했습니다).
- **실험적 — WSL2**: 준비 스크립트 [`windows/install-windows.ps1`](windows/install-windows.ps1) 로 distro 를 만든 뒤 distro 안에서 설치합니다. Windows 11 PC 한 대에서 시험했습니다.

VM 만드는 순서와 WSL2 준비·되돌리기는 [설치 가이드의 Windows 절](docs/INSTALL.md#windows-pc-에-설치하려면)에 있습니다.

### 3. 설치가 끝나면

```bash
sudo <접두어>-doctor                                         # 상태 점검
sudo <접두어>-member-add alice --email alice@example.org     # 첫 회원 등록
```

---

## 자주 쓰는 옵션

| 옵션 | 뜻 |
|---|---|
| `--plan` | 아무것도 바꾸지 않고 할 일만 표시 |
| `--resume` | 실패한 단계부터 이어서 |
| `--config site.env --yes` | 질문 없이 자동 설치 (원격·자동화) |
| `--skip-golden` | Golden 이미지 빌드를 나중으로 미룸 |
| `TLS_MODE=internal` (설정 파일) | 공인 도메인 없는 내부망 설치 (내부 인증서) |
| `MEMBER_SSH_GATE=0` · `1` (설정 파일, 1.17.0) | 회원 SSH 관문(1.17.1부터 **새 설치 기본 켬**, 키가 없는 기존 서버는 꺼진 채 유지 — `update` 끝 안내·doctor 경고, `0` 을 적으면 끔): 회원 로그인 셸을 SSH 진입점으로, 에이전트·유닉스 소켓 전달·`~/.ssh/rc` 금지. 켜면 `ssh -A`·소켓 전달·호스트 `~/.bashrc` 가 안 되고, scp·sftp·원격 명령은 그대로 개발환경 안에서 동작(VM 실측) → [운영](docs/OPERATIONS.md) |
| `DEPS_MIN_AGE_HOURS=0` (설정 파일 · 환경 변수) | Golden 빌드의 «게시 72시간 지난 판만» 규칙(기본 켬)을 끔 — 방금 나온 판으로 직접 빌드할 때. RC 는 `sudo DEPS_MIN_AGE_HOURS=0 <접두어>-golden rc` |

---

## 어떻게 만들었나요

| 단계 | 하는 일 |
|---|---|
| **설치기** | Python 표준 라이브러리만 쓰는 `devmaru-install`<br>터미널 질문 · `--config` · 웹 화면, 실패하면 그 단계부터 재개 |
| **템플릿** | 이름·도메인·접두어가 들어갈 자리를 `@@토큰@@` 으로 두고, 설치할 때 사용자가 정한 값으로 렌더링 |
| **서비스** | Docker Compose — 선택한 서비스만 올리고 PostgreSQL 은 설치 서버에서 빌드 |
| **웹 서버** | Caddy — 호스트마다 인증서를 자동 발급하고 회원 사이트 블록을 생성 |
| **개발환경** | Golden 이미지를 업스트림에서 **버전·해시를 고정해 내려받아** 설치 서버에서 직접 빌드 |
| **저장소 구성** | 릴리스 tarball 의 내용(`install.sh`·`bin`·`stages`·`tree`·`docs`…)에 더해 개발용 `dev/` 도구, 시험(`kit/tests`), CI(`.github/`)로 구성할 예정입니다. 저장소만 받아 점검·시험·릴리스 후보 생성까지 할 수 있게 하는 것이 목표입니다([개발 가이드](docs/DEVELOPING.md) — 도구 구현 상태는 그 문서 끝에서 확인) |

```mermaid
flowchart TB
  subgraph R1[" "]
    direction LR
    A["① 준비<br/>사전 점검<br/>패키지"] --> B["② 배포<br/>파일 · 네트워크<br/>설정 · 비밀"] --> C["③ 서비스<br/>PostgreSQL · n8n<br/>SFTPGo · Kordoc"]
  end
  subgraph R2[" "]
    direction LR
    D["④ 웹<br/>Caddy 인증서<br/>포털"] --> E["⑤ 개발환경<br/>Golden 빌드<br/>MCP 허브"] --> F["⑥ 점검<br/>doctor<br/>회원 등록"]
  end
  R1 --> R2
```

---

## 함께 쓰는 오픈소스

데브마루는 아래 프로젝트들을 **설치할 때 내려받아 묶어 주는** 도구입니다.
각 프로젝트의 주인과 라이선스는 해당 저장소를 따르며, 이 저장소에는 포함되어 있지 않습니다. ([`THIRD_PARTY.md`](THIRD_PARTY.md))

| 분류 | 프로젝트 |
|---|---|
| **에이전트** | [Claude Code](https://github.com/anthropics/claude-code) · [Codex](https://github.com/openai/codex) · [Antigravity CLI](https://github.com/google-antigravity/antigravity-cli) · [Paseo](https://paseo.sh) ([GitHub](https://github.com/getpaseo/paseo)) |
| **개발 도구** | [gh](https://cli.github.com) · [glab](https://gitlab.com/gitlab-org/cli) · [Playwright](https://playwright.dev) |
| **스킬 · 플러그인** | [Superpowers](https://github.com/obra/superpowers) · [ponytail](https://github.com/DietrichGebert/ponytail) · [archify](https://github.com/tt-a1i/archify) |
| 〃 | [effective-html](https://github.com/plannotator/effective-html) · [UI/UX Pro Max](https://github.com/nextlevelbuilder/ui-ux-pro-max-skill) · [agent-browser](https://github.com/vercel-labs/agent-browser) |
| **문서 변환 · 수집** | [Kordoc](https://github.com/chrisryugj/kordoc) (HWP·HWPX) · [MarkItDown](https://github.com/microsoft/markitdown) · [Crawl4AI](https://github.com/unclecode/crawl4ai) |
| **공개 API 목록** | [public-apis-4Kr](https://github.com/yybmion/public-apis-4Kr) |
| **데이터베이스** | [PostgreSQL](https://www.postgresql.org) · [pgvector](https://github.com/pgvector/pgvector) · [pg_bigm](https://github.com/pgbigm/pg_bigm) |
| **서비스** | [n8n](https://n8n.io) ([GitHub](https://github.com/n8n-io/n8n)) · [SFTPGo](https://sftpgo.com) ([GitHub](https://github.com/drakkan/sftpgo)) |
| 〃 | [Ollama](https://ollama.com) · [Uptime Kuma](https://github.com/louislam/uptime-kuma)(선택 모듈 · 운영 환경에서 검증되지 않은 상태) |
| **인프라** | [Docker](https://www.docker.com) · [Caddy](https://caddyserver.com) · [Cockpit](https://cockpit-project.org) · [restic](https://restic.net) |

외부 공개 MCP 서비스는 기본에서 빼 두었습니다. 관리자가 후보 목록(`/opt/<접두어>/managed-mcp/remote-services.candidates.json`, 킷 기본은 빈 목록)에 더한 뒤 `<접두어>-mcp-remote enable <이름>` 으로 켭니다.
(회원은 서비스 쪽에서 토큰을 받아 두어야 합니다.)

---

## 알아 두세요

- Ubuntu 26.04.1 x86_64 서버와, Apple Silicon 맥 미니(M4 Pro)의 Lima VM(Ubuntu 26.04 arm64)에서 시험했습니다. 일반 arm64 서버(클라우드 등)와 다른 배포판은 시험하지 않았습니다. 맥(Lima)에서는 Lima 포트 전달기 때문에 접속자 IP 가 모두 `::1` 로 보여 `ADMIN_CIDRS`·접속 지역 제한이 실제 IP 를 보지 못하므로 **n8n·admin 모듈을 빼고 설치**해야 하고, arm64 에서는 설치 스크립트에 `DEVMARU_FORCE=1` 이 필요하며 사전 점검이 arm64 경고를 냅니다. 회원 4명 동시 부하는 맥에서 확인했지만 회원 10명 규모는 실측이 없습니다. → [맥 미니에 세우기](docs/MAC.md)
- 메일 자동 발송과 SMB over QUIC 는 선택 모듈(`mail` · `smb`)이며 설치기가 구성합니다. 메일을 n8n 워크플로로 보내는 방식(`MAIL_MODE=n8n`)은 설치 뒤 n8n 화면에서 SMTP 자격증명을 골라 활성화해야 합니다. → [메일](docs/MAIL.md) · [SMB](docs/SMB.md)
- SSH 접속 포트는 설치 때 묻습니다(기본 22). 설치 뒤에는 `sudo <접두어>-ssh-port` 로 접속이 끊기지 않게 바꿀 수 있습니다(콘솔 접근을 권장합니다).
- 웹 관리 화면(선택 모듈 `admin`)은 한 명의 관리자용입니다. 접근 정책·서비스 키(kordoc·Crawl4AI) 화면은 아직 없습니다(OS·킷 업데이트 적용이 웹에 없는 것은 위 «운영자» 절 참고). 접속 지역 제한은 실제 해외 IP 에서의 접속을 시험하지 못했습니다. 화면은 개발 도구의 Chromium 으로 확인했고, 실제 브라우저별 모습·스크린리더는 확인하지 못했습니다.
- 1회 열람 링크(`https://도메인/start/…`)는 포털이 아닌 **도메인 자체 주소**를 쓰므로 DNS 에 `도메인`(@) A 레코드가 꼭 있어야 합니다(`*` 만 있으면 링크가 열리지 않습니다). 메일을 쓰면 `MAIL_PASEO=1` 로 «Paseo 연결 중심» 메일(연결 버튼·페어링 주소)을 보낼 수 있습니다 → [메일](docs/MAIL.md).
- 공개 도메인의 인증서(Let's Encrypt) 발급은 맥 미니(Lima VM, arm64)에서 실제로 시험했습니다(LTE 접속 확인). 일반 x86 서버에서의 발급은 시험하지 않았고, 그쪽은 내부 인증서 모드로만 시험했습니다.
- 1.17.0 보안 기본값: 회원 컨테이너는 프로세스·스레드 4096개 한도(`DEV_PIDS_LIMIT`, 0 이면 끔), Golden 빌드는 게시 72시간이 지난 의존성만 받습니다(`DEPS_MIN_AGE_HOURS`, 0 이면 끔 — 72시간 안에 나온 판으로 올리면 빌드가 실패할 수 있습니다). Caddy 관리 API·웹 관리 화면은 유닉스 소켓으로 옮겨 1.17.0 으로 올릴 때 caddy 가 **한 번 재시작**(1~3초 끊김)합니다.
- Paseo 페어링 링크는 재발급해도 같은 값인 **영구 자격증명**처럼 다뤄야 합니다. 회원에게만 전달하세요.
- 릴리스는 `check-release.sh`(비밀 패턴 · 조직 이름 잔여 · 버전 표기 · 두 접두어 렌더링 · 문법 점검)를 통과한 것만 올립니다. Gitleaks · Semgrep · OSV-Scanner · Trivy · Syft 스캔은 GitLab 에 올리던 1.2.1 까지만 거쳤고, GitHub 로 옮긴 뒤에는 돌리지 않았습니다(그때 억제한 규칙 1건의 근거: [구조 문서](docs/ARCHITECTURE.md#보안-스캔과-예외-투명성)).

---

## 문서

| 문서 | 내용 |
|---|---|
| [소규모 회사 시작 안내서](docs/SMALL-COMPANY.md) | 직원 10명 안팎·공개 도메인 — DNS · 포트 · 공개 면 점검 · 인증서 실패 · 회원 안내 · 백업 |
| [설치 가이드](docs/INSTALL.md) | 처음 설치하는 분용 — 준비물 · 질문 · 진행 · 문제 해결 |
| [구조](docs/ARCHITECTURE.md) | 유지보수자용 — 이름 체계 · 단계 · 모듈 추가 · 보안 스캔 예외 |
| [개발 가이드](docs/DEVELOPING.md) · [기여](docs/CONTRIBUTING.md) · [릴리스](docs/RELEASING.md) · [핀](docs/PINS.md) · [시험](tests/README.md) | 새 개발자·AI 용 — 소스 구조 · 시험 · 추가·갱신 체크리스트 · 기여 규칙 · 릴리스 · 고정 버전 위치 |
| [업데이트 가이드](docs/UPDATING.md) | 관리자용 — 확인·적용·되돌리기 · 로컬 수정이 덮이는 곳 |
| [맥 미니(Apple Silicon)에 세우기](docs/MAC.md) | 한 줄 설치(`install-mac.sh`) · Lima VM 로 직접 세우는 순서 · 한계(접속자 IP) · VM 사양 바꾸기 |
| [Windows 에서 설치](docs/INSTALL.md#windows-pc-에-설치하려면) | VM(Hyper-V · VirtualBox) 만드는 순서 · WSL2(실험적) 준비 스크립트 |
| [설치 화면](docs/INSTALL-SCREENS.md) | 터미널·웹 설치 화면 미리보기 |
| [운영 가이드](docs/OPERATIONS.md) | 회원 추가·삭제 · DB · 웹 공개 · 업데이트 · 접속 지역 제한 · 첫 설정 점검 · 백업 · SSH 포트 바꾸기 |
| [Golden](docs/GOLDEN.md) · [서비스 업데이트](docs/SERVICE-UPDATE.md) | 개발환경 이미지 갱신 절차(웹 «Golden» 탭 포함) · 서비스 하나씩 갱신 |
| [회원 시작 안내](docs/MEMBER-GUIDE.md) | 회원에게 전달하는 한 장 — 접속·Claude·Codex 구독 로그인 |
| [웹 관리 화면](docs/INSTALL.md#웹-관리-화면-선택-모듈-admin) | 켜는 법 · 접속 경로 · 인증 앱 등록 · 삭제 수명주기 설정 |
| [접근 정책](docs/ACCESS.md) | workspace·공유 공간 읽기/쓰기 권한 |
| [라이브 서버 이관](docs/MIGRATE-LIVE.md) | 큰 데이터를 두 서버가 켜진 채 rsync 로 옮기고 짧게 전환(IP 교체·함정 목록) |
| [회원 안내 전달](docs/ONBOARDING.md) | 초기 비밀번호·Paseo QR 전달 채널 — 1회 열람 링크(새 설치 기본)·화면·메일·webhook·출력용 |
| [메일](docs/MAIL.md) · [SMB](docs/SMB.md) · [n8n](docs/N8N.md) · [Obsidian](docs/OBSIDIAN.md) | 선택 모듈 안내 |
| [AI 관리자](docs/ADMIN-AGENT.md) · [`AGENTS.md`](AGENTS.md) | Claude Code·Codex 로 설치·운영 |
| [로드맵](docs/ROADMAP.md) · [변경 내역](CHANGELOG.md) | 앞으로의 계획 · 버전별 변경 |
| [서드파티 목록](THIRD_PARTY.md) | 내려받아 쓰는 구성요소와 라이선스 |

---

## 라이선스

이 저장소의 코드는 **MIT** 입니다. ([`LICENSE`](LICENSE))
서드파티 구성요소는 각자의 라이선스를 따릅니다.
