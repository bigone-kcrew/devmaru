# 설치 가이드

> 서버 한 대에 **데브마루를 처음 설치**하는 순서를 단계별로 설명합니다.
>
> 명령은 서버에 SSH 로 접속해 `sudo` 권한으로 실행합니다.
>
> 처음부터 끝까지 약 **18분** (네트워크에 따라 다름)

| | |
|---|---|
| 0. 준비물 | 서버 · 도메인 · 포트 · 관리자 계정 |
| 1. 설치 시작 | 한 줄 명령 또는 웹 화면 |
| 2. 질문 | 접두어 · 이름 · 도메인 · 서비스 선택 |
| 3. 진행 | 22단계와 재개 방법 |
| 4. 끝난 뒤 | 점검 · 첫 회원 · Paseo |
| 소규모 회사라면 | [소규모 회사 시작 안내서](SMALL-COMPANY.md) — DNS · 포트 · 공개 면 점검 · 회원 안내 |
| 5. 운영 /  6. 문제 해결 | 자주 하는 작업과 증상별 확인 |

---

## 0. 설치 전에 준비할 것

| 준비물 | 설명 |
|---|---|
| **서버** | Ubuntu **26.04 LTS** (x86_64 · arm64 는 맥 미니 Lima VM 에서만 시험 — [MAC.md](MAC.md)) · 메모리 8GB 이상(회원이 많으면 16GB 이상) ·<br>디스크 80GB 이상 권장(60GB 는 설치는 되지만 update 여유 부족) · 인터넷 연결 |
| **도메인** | 예: `example.org`. 도메인 관리 화면에서 **A 레코드**를 만들어 서버의 공인 IP 를 가리키게 합니다 |
| **DNS 레코드** | `example.org` 와 `portal.example.org` 는 필수입니다.<br>나머지(`n8n.`, `files.` 등)와 회원 사이트(`<ID>.example.org`)는<br>**와일드카드 `*.example.org`** 한 줄로 해결하는 것을 권장합니다 |
| **포트** | 80 · 443 이 외부에서 서버로 들어올 수 있어야 합니다(인증서 자동 발급).<br>회원이 밖에서 SSH 로 접속하려면 SSH 포트(기본 22)도 필요합니다.<br>2022(SFTPGo 의 SFTP)는 선택이며 방화벽을 적용하면 관리자 대역 밖에서는 막힙니다(아래 «DNS·포트 준비») |
| **관리자 계정** | 서버에 이미 있는 리눅스 계정(보통 처음 만든 계정). `sudo` 가능해야 합니다 |

> **공인 도메인이 없는 내부망·시험 환경이라면**
>
> 설정 파일에 `TLS_MODE=internal` 을 넣고 설치하세요.
>
> 내부 인증서를 쓰므로 브라우저가 경고를 띄웁니다. 자세한 내용은 아래 «DNS·포트 준비» 를 보세요.

### 준비물·하드웨어 기준

사전 점검(`00-preflight`)이 실제로 **막는 것(실패)** 과 **알려만 주는 것(경고)** 입니다. «실측» 칸이 «없음» 인 값은 시험해 보지 못한 것이니 참고만 하세요.

| 항목 | 막는 기준(실패) | 권장(경고) | 실측 |
|---|---|---|---|
| **OS** | x86_64·arm64 가 아니면 실패(arm64 는 경고 후 `DEVMARU_FORCE=1` 필요) | Ubuntu 26.04 가 아니면 경고만 | Ubuntu 26.04.1 x86_64 서버와<br>Apple Silicon 맥 미니의 Lima VM<br>(Ubuntu 26.04 arm64, 새 설치 22단계 통과)에서 시험했습니다.<br>x86 서버가 아닌 일반 arm64 서버(클라우드 등)·다른 배포판·버전은 시험하지 않았습니다.<br>맥(Lima)에서는 접속자 IP 가 `::1` 로 보여<br>`ADMIN_CIDRS`·접속 지역 제한이 실제 IP 를 못 보므로 n8n·admin 모듈을 빼고 설치하세요([MAC.md](MAC.md)) |
| **메모리** | 7GB 미만 | 16GB 미만이면 경고(회원이 여러 명일 때) | 8GB(4코어)에서 설치가 끝까지<br>통과했습니다(리허설 VM).<br>회원 수별 한계는 **실측 없음** |
| **CPU** | (막지 않음) | 4코어 미만이면 경고 | 4코어에서 통과 |
| **디스크** `/srv` | 여유 30GB 미만<br>(update 는 Golden 버전이 바뀔 때만 — 그대로면 경고) | 60GB 미만이면 경고 | Golden 이미지는 약 8GB(사무 문서 도구 포함 시 약 +0.6GB).<br>80GB 디스크 VM 에서 통과.<br>회원 1명당 사용량·회원 수별 권장 용량은 **실측 없음** |
| **디스크** `/var/lib` (도커) | (막지 않음) | 여유 40GB 미만이면 경고 | — |
| **관리자 계정** | 지정한 리눅스 계정이 없으면 실패 | — | — |
| **실행 권한** | root(`sudo`) 가 아니면 실패 | — | — |
| **포트 80 · 443** | 이미 **다른 프로그램**(caddy 제외)이 쓰면 실패 | — | — |
| **소요 시간** | — | — | 처음부터 끝까지 약<br>15~20분(리허설 VM,<br>네트워크에 따라 다름) |

**인터넷이 필요한 곳**

- 사전 점검: `github.com` · `registry-1.docker.io` · `deb.nodesource.com` · `dl.cloudsmith.io` — **하나라도 응답이 없으면 설치가 중단**됩니다(사내 프록시·방화벽이면 먼저 열어야 합니다).
- DNS 점검: 서버의 공인 IP 를 알아내려고 `api.ipify.org` 를 부릅니다(`--skip-dns` 로 건너뛸 수 있음).
- 설치 한 줄 명령: 킷을 받는 주소(기본 GitHub `raw.githubusercontent.com`·`github.com`, `DEVMARU_SOURCE=gitlab` 이면 GitLab).
- 설치 중: 패키지(apt) 저장소, Docker 이미지, Golden 이미지 빌드에 쓰는 외부 저장소.
- 설치 뒤: Paseo 앱 연결은 릴레이를 거치므로 서버가 인터넷으로 나갈 수 있어야 합니다. 인증서 자동 발급(Let's Encrypt)도 인터넷이 필요합니다.

### DNS·포트 준비

| 항목 | 해야 할 일 |
|---|---|
| **DNS 레코드** | 도메인 관리 화면에서 **와일드카드 `*.example.org`** A 레코드 한 줄(+ `example.org` 자체)<br>또는 **호스트별 A 레코드**를 서버의 공인 IP 로 만듭니다.<br>호스트별이라면 최소 `example.org` · `portal.example.org` ·<br>`ssh.example.org`(회원 SSH 안내에 쓰는 이름 — 웹 주소가 아니라 인증서는 필요 없음)가 필요하고,<br>선택 서비스를 켜면 해당 호스트(`n8n.` `files.` `smb.` 등)도 필요합니다.<br>회원 사이트는 `<ID>.example.org` 라 회원이 늘 때마다<br>레코드를 만들지 않으려면 와일드카드가 편합니다 |
| **확인** | `dig +short portal.example.org`(그리고 `ssh.` 등)가 서버 공인 IP 와 같아야 합니다.<br>사전 점검은 `example.org` · 포털 호스트 · (admin 모듈이면) `admin.` 만<br>같은 비교를 해서 다르면 **경고**를 냅니다(막지는 않습니다).<br>`ssh.` · `n8n.` · `files.` 는 점검하지 않으니 직접 확인하세요 |
| **80 · 443** | 인터넷에서 서버로 들어올 수 있어야 합니다.<br>인증서 발급(ACME HTTP-01)은 **80 포트**로<br>확인하므로 443 만 열면 발급되지 않습니다 |
| **집·사무실 서버** | 공유기에서 80 · 443 과 SSH 포트(기본 22, 밖에서 회원 SSH 를 쓸 때)를 서버로 **포트 포워딩**하고(SFTPGo SFTP 2022 는 선택 — 전달하더라도 방화벽을 적용하면 `ADMIN_CIDRS` 밖에서는 막힙니다),<br>서버의 사설 IP 를 고정(DHCP 예약)하세요.<br>공인 IP 가 바뀌는 회선이면 DNS 도<br>따라 바뀌어야 합니다(고정 IP 권장) |
| **CGNAT 주의** | 통신사가 공인 IP 를 여러 가정에 나눠 쓰게 하면(CGNAT)<br>포트 포워딩이 되지 않습니다.<br>공유기 화면의 WAN IP 와 `curl https://api.ipify.org`<br>결과가 **다르면** 의심하세요.<br>이 경우 고정 공인 IP 를 신청하거나 클라우드 서버를 쓰세요 |
| **방화벽** | 서버 방화벽이 80 · 443 · SSH 를 막지 않는지 확인합니다.<br>킷의 `<접두어>-firewall` 은 설치기가 적용하지<br>않으며 직접 `plan` 으로 확인 후 적용합니다([FIREWALL](FIREWALL.md)).<br>적용 전에는 SFTP 2022 가 0.0.0.0 으로 게시되어 열려 있습니다 |

> **도메인 없이 시험하기**
>
> 설정 파일에 `TLS_MODE=internal` 을 넣고, 설치할 때 `--skip-dns` 를 붙입니다. Caddy 가 자체(내부) 인증서를 쓰므로 인터넷에서 80 포트로 확인받는 과정이 필요 없습니다. 이 방식으로 **리허설 VM 설치가 끝까지 통과**했습니다.
>
> **한계:** 브라우저가 «안전하지 않음» 경고를 띄웁니다. 모바일 앱·외부 도구가 인증서를 거부할 수 있고, 회원 사이트를 다른 사람에게 보여 줄 수 없습니다. 이름은 내 PC 의 `hosts` 파일에 직접 적어 줘야 풀립니다.
>
> **공인 인증서(Let's Encrypt) 발급 — 2026-12-07 확인.** 맥 미니의 Lima VM(Ubuntu 26.04 arm64)에 공유기 80/443 을 전달해 공개 도메인으로 `TLS_MODE=acme`(기본) 실제 발급을 시험했습니다. 9개 이름 모두 성공했고(발급자 YE1/YE2), 휴대폰 LTE 에서 경고 없이 접속했습니다.
>
> **한계:** x86 서버와 다른 환경입니다(arm64·Lima). 또 접속자 IP 가 Lima 의 포트 전달기 때문에 `::1` 로 보여 **접속 지역 제한·`ADMIN_CIDRS` 가 실제 IP 를 보지 못했습니다.** 일반 x86 서버에서의 발급은 이 시험에 포함되지 않았습니다.
>
> 인증서가 안 받아지면 80 포트·DNS 전파·CAA 레코드·Let's Encrypt 발급 한도를 순서대로 확인하세요([소규모 회사 안내서 7절](SMALL-COMPANY.md#7-인증서-발급-실패-대처)). `journalctl -u caddy -n 50` 도 봅니다. 막히면 [SUPPORT](SUPPORT.md) 의 진단 묶음을 첨부해 알려 주세요.

> **사무실 안에서 공개 도메인으로 접속할 때.** 같은 공유기 안의 PC 가 공개 도메인으로 접속하려면 공유기의 헤어핀 NAT(NAT 루프백) 지원이나 사무실 내부 DNS(서버 사설 IP 로 응답)가 필요할 수 있습니다. 공유기마다 달라 **이 킷으로는 시험하지 못했습니다(확인 못 함).** 사무실 안에서만 열리지 않으면 이 점을 의심하세요.

### Windows PC 에 설치하려면

데브마루는 **Ubuntu 26.04 서버**를 기준으로 만들었습니다. Windows 11 PC 를 서버로 쓴다면 방법이 둘입니다.

- **권장 — VM**: Hyper-V(Windows Pro·Enterprise) 또는 VirtualBox 의 **Ubuntu Server 26.04 LTS VM** 안에서 이 문서의 순서를 그대로 따릅니다. Windows 위에서 직접 시험하지는 않았습니다(Ubuntu 26.04 VM 에서는 시험했습니다).
- **실험적 — WSL2**(Windows 11): 준비 스크립트 `windows/install-windows.ps1` 을 씁니다. 아래 «WSL2 (실험적)» 을 참고하세요.

**VM 으로 설치할 때**: 메모리 8GB 이상(16GB 권장) · CPU 4코어 · 디스크 80GB 이상(60GB 는 설치는 되지만 update 여유 부족)을 VM 에 할당하고, 다른 PC 나 외부에서 접속하려면 NAT 가 아닌 **브리지 네트워크**(Hyper-V «외부» 스위치 · VirtualBox «어댑터에 브리지»)로 연결합니다. Windows 가 켜질 때 VM 도 자동으로 시작되게 설정하세요.

**VM 만드는 순서** (일반적인 방법입니다. 데브마루를 Windows 위의 VM 에서 직접 시험한 것은 아니므로, 화면 이름이 Windows·VirtualBox 버전에 따라 다를 수 있습니다.)

1. **Ubuntu Server 26.04 LTS ISO** 를 Ubuntu 공식 사이트에서 받습니다(데스크톱판이 아니라 *Server*).
2. VM 을 만듭니다.
   - **Hyper-V**: «2세대» · 메모리 16GB(고정 권장) · 가상 CPU 4개 · 디스크 80GB 이상 · 네트워크는 «외부» 가상 스위치. 보안 부팅 때문에 ISO 가 부팅되지 않으면 VM 설정의 보안에서 템플릿을 «Microsoft UEFI 인증 기관» 으로 바꾸거나 보안 부팅을 끕니다.
   - **VirtualBox**: 유형 Linux · Ubuntu(64-bit) · 메모리 16GB · CPU 4개 · 디스크 80GB 이상 · 네트워크 어댑터를 «어댑터에 브리지».
3. Ubuntu Server 를 설치합니다. 설치 중 **OpenSSH server** 를 선택하고, `sudo` 가 되는 관리자 계정을 만듭니다.
4. 공유기에서 VM 의 IP 를 **고정**(DHCP 예약)하고, 외부에서 쓰려면 80·443(필요하면 SSH)을 그 IP 로 포워딩합니다.
5. **VM 안에서** 이 문서의 «설치 명령»(`curl … | sudo bash`)을 그대로 실행합니다. 이후 순서는 일반 Ubuntu 서버와 같습니다.
6. 서버로 계속 쓰려면 Windows 쪽도 챙깁니다.
   - Windows 가 켜질 때 VM 자동 시작: Hyper-V 는 VM 설정의 «자동 시작 동작» 을 «항상 자동으로 시작» 으로, VirtualBox 는 작업 스케줄러에서 `VBoxManage startvm "<VM 이름>" --type headless` 를 로그온 때 실행하게 합니다.
   - 절전·최대 절전을 끄고, Windows 업데이트의 자동 재부팅 시간을 사용 시간 밖으로 잡습니다(재부팅되면 VM 도 잠시 내려갑니다).


#### WSL2 (실험적)

관리자 PowerShell 에서 `windows\install-windows.ps1` 을 실행합니다(`-Apply` 없이 실행하면 **계획만** 보여 줍니다). 이 스크립트는 Windows 쪽 준비만 합니다.

- WSL distro `Ubuntu-26.04` 설치(systemd 켜기)
- 부팅 때 distro 를 켜 두는 **작업 스케줄러 작업**(WSL 은 세션이 없으면 곧 내려가므로 필요합니다)
- LAN 접속: 기본 **mirrored 네트워킹**(`.wslconfig`, 포트 전달 불필요). `-Network portproxy` 를 주면 포트 전달 + IP 갱신 작업 방식
- **같은 LAN 에서만** 열리는 방화벽 규칙(웹 80·443, 회원 SSH `-SshPort` 기본 2222)
- 되돌리기: `.\install-windows.ps1 -Uninstall -Apply` (distro 까지 지우려면 `-RemoveDistro`)

끝나면 `wsl -d Ubuntu-26.04 -u root` 로 distro 안에 들어가 이 문서의 설치 순서를 그대로 따릅니다(설정 파일에 `SSH_PORT=2222`, 공인 도메인이 없으면 `TLS_MODE=internal`).

> **실험적 지원입니다.** 시험한 범위: Windows 11 Pro 10.0.26300 · WSL 2.7.3 **한 대**(Intel N100, 메모리 16GB, PC 는 자동 로그인 상태), Windows PowerShell 5.1 과 PowerShell 7 모두.
>
> 확인한 것 — 이 스크립트로 distro 를 만든 뒤 **처음부터 설치**(모듈 postgres·caddy·golden·portal·files·n8n)·회원 등록·회원 SSH 경계(컨테이너 안에서만 실행, 호스트 경로 숨김, 포트 전달 거부)·한글 pptx→pdf 변환, 같은 LAN 의 다른 기기에서 포털·files·n8n·SSH 접속, 불필요한 내부 포트(5432·8080·5678 등)는 LAN 에서 닫힘, **재부팅 뒤 자동 복구**(mirrored·portproxy 두 방식 모두 약 2분 안에 포털 응답 — n8n 은 그보다 1분쯤 더 걸림), 두 방식을 오가는 전환과 `-Uninstall`.
>
> 확인하지 못한 것 — 자동 로그인이 꺼진 PC, 다른 Windows 빌드, 회원이 많을 때의 부하, 방화벽·Samba·Cockpit 모듈, WSL IP 가 실제로 바뀌는 경우(갱신 작업은 일부러 IP 를 틀리게 만들어 시험했습니다). WSL2 는 **Windows 와 포트를 공유**하므로 Windows 쪽 OpenSSH 는 22번, WSL 안 회원 SSH 는 2222번으로 나눕니다.
>
> 운영 서버로는 Ubuntu 서버나 VM 을 권장합니다. WSL2 는 개인 PC 에서 시험·소규모로 쓸 때 고려하세요.

---

## 1. 설치 시작

### 1. 터미널로 설치

```bash
curl -fsSL https://raw.githubusercontent.com/bigone-kcrew/devmaru/main/install.sh | sudo bash
```

GitHub 에서 받습니다. GitLab 에서 받으려면 `sudo DEVMARU_SOURCE=gitlab bash` 로 바꿉니다.

스크립트는 다음 순서로 일합니다.

1. OS 와 CPU 를 확인합니다.
2. 릴리스 파일을 받아 **sha256 을 검증**합니다.
3. `/opt/devmaru-kit` 에 풀고 설치기(`devmaru-install`)를 실행합니다.

특정 버전을 받으려면 `DEVMARU_REF=<버전>`, 다른 주소에서 받으려면 `DEVMARU_URL=<tarball 주소>` 를 앞에 붙입니다.

### 2. 웹 화면으로 설치 (선택)

터미널 질문 대신 브라우저 화면으로 설치할 수 있습니다. **GitHub 계정이나 로그인은 필요 없습니다** — 공개 릴리스를 그냥 내려받습니다(서버가 github.com 에 나갈 수 있으면 됩니다).

처음 설치라면 **한 줄로 내려받기부터 웹 화면 열기까지** 한 번에 합니다.

```bash
curl -fsSL https://raw.githubusercontent.com/bigone-kcrew/devmaru/main/install.sh | sudo bash -s -- --web
```

(`--web` 은 내려받은 설치기에 그대로 전달됩니다. 이 한 줄에는 터미널 질문 단계가 없습니다.)

이미 `/opt/devmaru-kit` 이 있다면(앞의 터미널 설치 명령을 한 번 실행했다면) 설치기만 다시 엽니다.

```bash
sudo python3 /opt/devmaru-kit/bin/devmaru-install --web
```

#### 어디에서 열까요? — 같은 내부망(기본) 또는 SSH 터널

터미널이 있고 이 서버에 **사설 IP**(10.x · 172.16~31.x · 192.168.x)가 있으면 설치기가 먼저 묻습니다. **Enter 만 누르면 «같은 내부망의 기기(PC·모바일)»** 가 선택됩니다.

```
1) 같은 내부망의 기기(PC·모바일) — QR 코드로 접속 (기본, HTTP·토큰만 보호)
2) 이 서버 또는 SSH 터널 (loopback)
```

- 내부망을 고르면 설치기가 «열리는 주소 · 허용 대역(예: 192.168.0.0/24) · 설치가 끝나면 닫힘» 을 한 번 더 보여 주고, 접속 주소를 **QR 코드**(터미널 화면에만 표시, 파일로 저장하지 않음)와 글자로 출력합니다. 같은 공유기(같은 Wi-Fi)의 휴대폰 카메라로 QR 을 찍으면 됩니다.
- 안전 장치: 선택한 사설 IP 하나에만 열리고(`0.0.0.0` 로는 열지 않음), **같은 서브넷의 기기만** 접속할 수 있으며(그 밖은 403), 주소의 토큰이 있어야 합니다. 방화벽(ufw)이 켜져 있으면 그 서브넷→포트 TCP 허용 규칙을 **임시로** 추가하고 설치 화면을 닫을 때(Ctrl+C·종료 신호·오류 포함) 자동으로 지웁니다. ufw 가 없으면 건드리지 않습니다.
- 한계: 주소는 **HTTP** 라 암호화되지 않고 토큰만 보호합니다 — 신뢰하는 내부망에서만 쓰세요. QR 생성기 `qrencode` 가 없으면 설치할지 묻고(`n` 이면 주소 글자만 표시), 설치 화면을 강제 종료(`kill -9`)하면 ufw 임시 규칙이 남을 수 있습니다(`sudo ufw status` 로 확인).
- **사설 IP 가 없는 서버**(공인 IP 만 있음)는 내부망 방식을 제공하지 않고 SSH 터널만 씁니다.
- **터미널이 없거나**(`curl | sudo bash` 로 `/dev/tty` 도 못 쓰는 경우) 질문할 수 없으면, 묻지 않고 안전한 쪽(127.0.0.1, SSH 터널)으로 엽니다. 명시하려면: 내부망 `--web --lan`(사설 IP 가 여럿이면 `--bind <사설 IP>` 도), 터널 `--web --tunnel`(또는 `--bind 127.0.0.1`).

#### SSH 터널로 접속하기

선택 ② 또는 `--tunnel` 일 때는 서버 안(127.0.0.1)에서만 열립니다. 내 PC 에서는 SSH 터널을 먼저 엽니다.

```bash
ssh -L 8765:127.0.0.1:8765 <사용자>@<서버 주소>
```

- `<사용자>` 는 **서버에 SSH 로 로그인하는 계정**(설치 때 `sudo` 를 쓰는 그 계정, 보통 관리자 계정)이고, `<서버 주소>` 는 **서버의 IP 주소 또는 도메인**입니다(예: `admin@192.168.0.101`, `admin@server.example.org`). 서버 화면에서 `hostname -I` 로 IP 를 볼 수 있습니다.

그다음 내 PC 브라우저에서 터미널에 표시된 주소(`http://127.0.0.1:8765/?t=…`)를 엽니다.

- 질문 입력 → «설치 계획 확인» → «설치 시작» 순서입니다.
- 진행 단계와 로그가 실시간으로 표시됩니다.
- 실패하면 «이어서 다시 시도» 버튼이 나옵니다.
- 설치가 끝나면 터미널에서 `Ctrl+C` 로 닫으세요.

---

### 3. AI 에이전트에게 설치 맡기기 (선택)

Claude Code 같은 AI 에이전트가 서버 터미널에서 일할 수 있다면, 이 저장소 주소와 아래 요청문을 주고 설치를 맡길 수 있습니다. 설치기는 질문 없이 도는 방식(`--config site.env --yes`)이 있어 에이전트가 쓰기에 알맞습니다.

**사람이 먼저 정해서 알려 줘야 하는 값** (에이전트가 추측하게 두지 마세요)

- 기본 도메인(`DOMAIN`)과 DNS 설정(`도메인`, `portal.도메인` 의 A 레코드)
- 관리자 리눅스 계정(`ADMIN_USER`, 서버에 이미 있어야 함)과 이메일(`ADMIN_EMAIL`)
- 접두어(`PFX`, 한 번 정하면 바꾸지 않음), 표시 이름(`BRAND`)
- 관리 화면 접속 허용 대역(`ADMIN_CIDRS`)과 설치할 선택 서비스(`MODULES`)

**요청문 예시**

```text
https://github.com/bigone-kcrew/devmaru 의 README 와 docs/INSTALL.md 를 읽고,
이 서버(Ubuntu 26.04)에 설치해 줘.
값: DOMAIN=example.org, PFX=myorg, BRAND="My Lab", ADMIN_USER=ubuntu, ADMIN_EMAIL=admin@example.org, ADMIN_CIDRS="203.0.113.5/32"
순서: ① site.env 를 만들고 ② `--plan` 으로 할 일을 보여 준 뒤 내가 확인하면 ③ `--config site.env --yes` 로 설치 ④ 끝나면 `sudo <접두어>-doctor` 결과를 보고해 줘.
실패하면 추측으로 고치지 말고 로그와 `--resume` 로 어디서 멈췄는지 알려 줘.
```

**설정 파일(`site.env`) 작성 규칙:** `KEY=값` 한 줄에 하나씩 씁니다. **값에 공백이 있으면 반드시 따옴표로 감싸세요**(예: `MODULES="postgres caddy golden portal"`, `ADMIN_CIDRS="127.0.0.1/32 10.0.0.0/8"`). 따옴표가 없으면 1.9.3 부터는 줄 번호와 함께 설치가 멈춥니다(이전 버전은 첫 단어만 읽고 나머지를 조용히 버렸습니다).

**에이전트가 쓰는 명령**

```bash
sudo python3 /opt/devmaru-kit/bin/devmaru-install --config site.env --plan   # 바꾸는 것 없이 확인
sudo python3 /opt/devmaru-kit/bin/devmaru-install --config site.env --yes    # 질문 없이 설치
sudo python3 /opt/devmaru-kit/bin/devmaru-install --config site.env --yes --resume   # 실패한 단계부터
```

`/opt/devmaru-kit` 은 «1. 터미널로 설치» 의 `curl … | sudo bash` 가 내려받아 둡니다. 에이전트가 먼저 그 한 줄을 실행하고 질문이 나오면 중단한 뒤 위 명령으로 이어 가도 됩니다. 에이전트에게 **sudo 권한을 주는 것이므로** 신뢰할 수 있는 환경에서만 쓰고, 비밀번호·토큰은 대화에 붙여 넣지 마세요. 설치 끝에 한 번만 표시되는 TOTP QR·복구 코드는 사람이 직접 보관해야 합니다.

> 이 절의 명령 형식은 설치기 옵션(`--config`·`--yes`·`--plan`·`--resume`)을 코드에서 확인한 것입니다. AI 에이전트가 처음부터 끝까지 설치하는 과정을 실제로 돌려 본 시험은 아직 없습니다.

## 2. 질문에 답하기

Enter 만 누르면 `[대괄호]` 안의 기본값을 씁니다.

| 질문 | 뜻 | 예 |
|---|---|---|
| **접두어** | 명령·폴더·이미지 이름에 붙는 짧은 이름.<br>**처음에 한 번 정하고 바꾸지 않습니다.** 소문자로 시작,<br>소문자·숫자 2~12자 | `devmaru`(기본), `myorg` |
| **서비스 표시 이름** | 포털 등 화면에 보이는 이름(한글 가능) | `My Lab`, `우리 실험실` |
| **기본 도메인** | 위에서 준비한 도메인 | `example.org` |
| **포털 호스트 라벨** | 포털 주소의 앞부분 → `portal.example.org` | `portal` |
| **관리자 계정** | 이미 있는 리눅스 계정 | `ubuntu` |
| **관리자 이메일** | 인증서 만료 알림 등을 받을 주소 | `admin@example.org` |
| **접속 허용 대역** | 관리 화면(`/ops`,<br>Cockpit)에 들어올 수 있는 IP 대역(공백 구분).<br>지금 접속 중인 IP 가 기본으로 들어갑니다 | `127.0.0.1/32 203.0.113.5/32` |
| **시간대** | 컨테이너 시간대 | `Asia/Seoul` |
| **선택 서비스** | n8n · files(SFTPGo) · kordoc · markitdown ·<br>crawl4ai · ollama · uptime-kuma · cockpit · backup | y/n |

필수 구성요소(**postgres · caddy · golden · 포털**)는 항상 설치됩니다.

---

## 3. 설치가 진행되는 모습

| 단계 | 하는 일 | 걸리는 시간(참고) |
|:---:|---|---|
| 1 | 사전 점검 — OS · 메모리 · 디스크 · 인터넷 · 포트 · DNS | 수 초 |
| 2 | 패키지 설치 — Docker · Caddy · 기본 도구 | 1분 |
| 3 | 파일 배포 · 네트워크 | 수 초 |
| 4 | 설정 · 비밀 생성 | 수 초 |
| 5 | 서비스 기동 — PostgreSQL · n8n · SFTPGo · Kordoc … | 5~10분 |
| 6 | 파일 서비스 연동 | 수 초 |
| 7 | API 카탈로그 | 수 초 |
| 8 | 웹 서버(Caddy) 설정 | 수 초 |
| 9 | **Golden 이미지 빌드** — 회원 개발환경 | 약 7분 |
| 10 | 관리형 MCP 의존성 | 수 초 |
| 11 | 포털 배치 | 수 초 |
| 12 | 최종 점검 | 수 초 |

설치기는 `/opt/devmaru-kit/stages/` 의 단계 22개(`NN-*.sh`)를 번호순으로 실행하고 화면에는 `[1/22]` 처럼 표시됩니다. 아래 표는 이를 12묶음으로 요약한 것입니다.

실패하면 **어느 단계인지, 마지막 출력, 로그 위치**가 표시됩니다.
원인을 고친 뒤 이어서 실행합니다.

```bash
sudo python3 /opt/devmaru-kit/bin/devmaru-install --config /etc/<접두어>/site.env --yes --resume
```

---

## 4. 설치가 끝나면

```bash
sudo <접두어>-doctor                                         # 상태 점검 (전부 «성공» 이어야 합니다)
sudo <접두어>-member-add alice --email alice@example.org     # 첫 회원 등록
```

회원 등록이 끝나면 **1회 열람 링크**가 화면에 표시됩니다(1.9.4 부터 새 설치의 기본 전달 방식. 초기 비밀번호는 링크 안에 있습니다). 전달 채널을 `screen` 으로 정한 서버나 1.9.3 이하에서 설치한 서버는 **초기 비밀번호**와 온보딩 파일 위치가 화면에 표시됩니다.
회원에게 전달한 뒤 `<접두어>-onboarding-seal <ID>` 로 임시 파일을 정리하세요.

| | 주소 |
|---|---|
| **포털** | `https://portal.<도메인>/` — Guide 에 회원용 시작 안내가 있습니다 |
| **회원 사이트** | `https://<ID>.<도메인>/…` |
| **파일 서비스** | `https://files.<도메인>/` |

### 설치 후 첫 설정 체크리스트 (서비스별)

설치가 끝나면 설치기도 같은 내용을 화면에 출력합니다. 비밀 값은 출력하지 않고 **위치만** 알려 줍니다. 끝낸 것과 남은 것은 `sudo <접두어>-setup-check`(웹 관리 화면 «상태» 의 «첫 설정» 카드)가 서버에서 직접 확인해 ✅·⬜·⚠·❔ 로 알려 줍니다([운영 가이드](OPERATIONS.md#4-1-설치-후-첫-설정-점검-접두어-setup-check)). n8n 소유자 계정 생성과 Uptime Kuma 초기 설정은 자동 확인 방법이 없어 ❔ 로 남으니 아래 표대로 직접 하세요.

| 서비스 | 설치기가 해 주는 것 | 관리자가 할 것 |
|---|---|---|
| **PostgreSQL** | 컨테이너 · 확장(pgvector · pg_bigm) · 관리자 비밀번호 생성(`/opt/<접두어>/config/env/postgres.env`) · 회원 DB 자동 | 없음 (직접 접속: `sudo docker exec -it postgres psql -U postgres`) |
| **n8n** | 컨테이너 · DB 연결 · 암호화 키 생성 | **처음 여는 사람이 소유자 계정을 만듭니다** — 관리자가 먼저 열어 만드세요. 암호화 키(`config/env/n8n.env`)는 백업. 회원은 소유자가 초대 |
| **Files(SFTPGo)** | 컨테이너 · API 키 · 공용 폴더 · 회원 계정 자동 생성 · SSH 비밀번호 동기화 | 관리자 화면 `/web/admin` 이 필요하면 `admin` / 비밀번호는 `/opt/<접두어>/compose/sftpgo/.env` |
| **Kordoc · MarkItDown · Crawl4AI** | 키 생성 · 회원 컨테이너에 MCP 자동 연결 | 없음 |
| **Uptime Kuma** | 컨테이너 · 관리자 대역 전용 Caddy 주소(`uptime.<도메인>`) | 처음 열면 데이터베이스 종류(SQLite 권장)를 고르고 관리자 계정 생성 |
| **Cockpit** | 설치 · `127.0.0.1` 바인딩 · 관리자 대역 전용 Caddy 주소 | 리눅스 관리자 계정으로 로그인 |
| **Ollama** | 컨테이너(`127.0.0.1:11435`) | **모델이 비어 있습니다** — `sudo docker exec <접두어>-ollama ollama pull <모델>`. 현재 이 킷의 다른 구성요소는 Ollama 를 쓰지 않습니다 |
| **백업(restic)** | 저장소 · 암호 생성 | 암호(`/etc/<접두어>/secrets/restic-repository-password`)를 **서버 밖에도 보관**, `<접두어>-backup-run` 실행 |
| **메일/전달 방식 정하기** | 회원 등록 때 초기 비밀번호·Paseo QR 을 **어떻게 전달할지** 정합니다(`ONBOARD_CHANNELS`). 기본은 **1회 열람 링크**(1.9.4 부터 새 설치. 링크가 실패하면 화면 표시로 대신하며, 옛 방식은 `ONBOARD_CHANNELS=screen`)이고, SMTP 메일 · webhook · 출력용 안내문 · 화면 표시(`screen`)도 고를 수 있습니다. 링크는 공개 도메인 443 이 필요합니다. 설치 전·후 언제든 바꿀 수 있습니다 → [회원 안내 전달 가이드](ONBOARDING.md) · SMTP 는 [메일 가이드](MAIL.md) |
| **회원 SSH 접속** | 로그인 시 개발환경 자동 입장 · 회원 그룹만 비밀번호 로그인 · 비밀번호 변경 동기화 | 서버 sshd 포트·방화벽 확인. 포트가 22 가 아니면 설정 파일에 `SSH_PORT` 를 넣어 안내 문구를 맞춤 |

> **회원 접속 규칙**
>
> 회원은 처음 SSH 로그인에서 **비밀번호를 바꿔야** 합니다(강제).
>
> 바꾼 비밀번호는 Files(SFTPGo) 와 Samba(설치한 경우)에도 자동으로 적용됩니다.
>
> 관리자 계정은 호스트에 그대로 남고, 회원 그룹 계정만 개발환경으로 들어갑니다.
>
> `ssh 회원@서버 '명령'` 도 호스트가 아니라 개발환경 안에서 실행됩니다(sshd ForceCommand). 포트 전달(-L)은 기본으로 막혀 있습니다.

### 웹 관리 화면 (선택 모듈 `admin`)

`admin` 모듈을 켜면 브라우저에서 서버를 관리하는 화면이 생깁니다. 처음 한 번 아래 세 단계를 하세요. 비밀 값은 설치기가 출력하지 않습니다.

1. **TOTP 등록**: 서버 터미널에서 `sudo <접두어>-admin-setup totp-enroll`. 터미널에 QR(`qrencode` 가 있을 때)·otpauth 주소·복구 코드가 **한 번만** 표시되니 인증 앱에 등록하고 복구 코드는 따로 보관하세요. 출력을 파일·파이프로 보내면 거부됩니다.
2. **접속**: 아래 표의 방식 중 하나로 엽니다.
3. **로그인**: 관리자 계정(`ADMIN_USER`)의 리눅스 비밀번호 + 인증 앱의 6자리 코드.

| 접속 방식 | 주소 | 필요한 것 |
|---|---|---|
| 공개 도메인 | `https://admin.<도메인>/` | DNS A 레코드 · 접속하는 쪽 대역이 `ADMIN_WEB_CIDRS` 에 있음 |
| 사설 IP | `https://<ADMIN_LAN_ADDR>/` | 사설 대역이 `ADMIN_CIDRS`(방화벽)와 `ADMIN_WEB_CIDRS` 에 모두 있음 · 자체 인증서라 브라우저 경고가 정상이니 지문을 확인한 뒤 수락 |
| SSH 터널 | `ssh -L <ADMIN_LOCAL_PORT>:127.0.0.1:<ADMIN_LOCAL_PORT> <관리자>@<서버>` 후 `https://localhost:<ADMIN_LOCAL_PORT>/` | SSH 접속만 되면 됨 · 자체 인증서 경고 정상 |

- **`OPS_CIDRS`(선택)**: `/ops` 안내 페이지만 따로 여는 허용 대역입니다. 없으면 `ADMIN_CIDRS` 와 같아 기존 설치는 동작이 그대로입니다(Cockpit·n8n 등 다른 관리 화면은 계속 `ADMIN_CIDRS`).
- **`ADMIN_CIDRS` 와 `ADMIN_WEB_CIDRS`**: `ADMIN_CIDRS` 는 방화벽·관리 화면 전체가 쓰는 허용 대역이고, `ADMIN_WEB_CIDRS` 는 웹 관리 화면만의 허용 대역입니다(비워 두면 `ADMIN_CIDRS` 와 같음). 사설 IP 로 열려면 두 곳 모두에 사설 대역이 있어야 합니다([방화벽](FIREWALL.md)).
- **평문 HTTP 는 지원하지 않습니다.** 항상 HTTPS 입니다.
- **로그인을 여러 번 틀리면 잠깁니다**(IP·계정 기준). `sudo <접두어>-admin-setup unlock --restart` 로 풀면 열려 있던 웹 세션도 모두 끊깁니다.
- **인증 앱을 잃었다면** 복구 코드로 로그인한 뒤, 또는 서버 터미널에서 `sudo <접두어>-admin-setup totp-reset` 으로 다시 등록합니다(기존 인증 앱·복구 코드는 모두 무효가 됩니다).
- 감사 로그는 `/var/log/<접두어>/admin-audit.log`(root:adm, 0640)에 쌓이고 주 1회 회전해 8주 보관합니다.

#### 회원 삭제 (정지 → 아카이브 → 7일 유예 기간 → 최종 삭제)

회원 삭제는 한 번에 지우지 않고 되돌릴 수 있는 구간을 둡니다. 셸에서는 `sudo <접두어>-member-lifecycle`, 웹 관리 화면에서는 같은 도구를 씁니다.

1. **삭제 요청** `request-delete <ID>`: 회원을 먼저 **정지**(`<접두어>-member-suspend`)하고 **아카이브**(`<접두어>-member-archive create`)를 만듭니다. 아카이브가 실패하면 회원은 정지 상태로 남고 오류가 기록되며, 같은 명령으로 다시 시도할 수 있습니다.
2. **유예 기간**: 성공하면 «삭제 예정» 상태가 되고 `ADMIN_RETENTION_DAYS`(기본 7일) 뒤가 «삭제 가능일» 입니다. 이 기간에는 `cancel <ID>` 로 언제든 재개(되돌리기)할 수 있습니다. 취소해도 아카이브는 지워지지 않습니다.
3. **최종 삭제** `final-delete <ID> --archive <아카이브ID> --confirm <ID>`: 삭제 가능일이 지난 뒤 관리자가 직접 실행합니다. 아카이브 재검증(sha256)·정지 상태·정비 작업 없음 등을 모두 통과해야 하고, 하나라도 실패하면 아무것도 지우지 않습니다. 아카이브에 빠진 항목(`skipped`)이 있으면 경고를 보여 줍니다. 이 단계는 되돌릴 수 없습니다.
   - **vault 함께 삭제(선택 모듈 `obsidian`)**: 웹 관리 화면의 최종 삭제 폼에는 그 회원의 vault 가 레지스트리에 있을 때만 «vault 도 함께 영구 삭제» 체크가 보입니다(기본 체크). 체크하면 같은 작업 안에서 회원 삭제가 끝난 **뒤** `<접두어>-vault-admin purge <ID> --yes` 를 이어서 실행합니다(DB·폴더·비밀·레지스트리 항목 영구 삭제, 같은 ID 를 다시 쓸 수 있음). 회원 삭제가 실패하면 purge 는 시도하지 않고, purge 가 실패해도 회원 삭제는 끝난 것으로 두고 «vault 는 보관(retired) 상태로 남았습니다»·서버에서 이어갈 명령을 보여 줍니다. vault 도구를 확인할 수 없으면 코드를 쓰기 전에 거부하며(체크를 해제하면 보관으로 남기고 삭제), 감사 기록에는 `purge_vault=1|0` 이 남습니다. 자동 삭제(`ADMIN_AUTO_DELETE=1`)와 셸의 `final-delete` 는 vault 를 건드리지 않고 보관으로 둡니다.
4. **아카이브 보관**: 최종 삭제 뒤에도 아카이브는 `ADMIN_ARCHIVE_KEEP_DAYS`(기본 30일) 동안 남고, 지우기 하루 전에 알린 뒤 다음 점검 때 삭제합니다. 아카이브는 백업(restic)에 기본으로 넣지 않습니다.

`<접두어>-member-lifecycle.timer` 가 매일 한 번(새벽, 최대 30분 무작위 지연) 점검해 삭제 가능일 **1일 전**과 **도래 시** 한 번씩 알립니다. 메일(`MAIL_MODE=smtp` 일 때 `ADMIN_EMAIL`)과 webhook(`ONBOARD_CHANNELS` 에 `webhook` 이 있을 때)으로 가며, 내용은 **회원 ID 와 날짜뿐**입니다(비밀번호·링크·아카이브 경로 없음). 상태는 `sudo <접두어>-member-lifecycle status [<ID>] [--json]`, 기한이 지난 회원이 있으면 `<접두어>-doctor` 가 «삭제 가능 N명» 으로 알려 줍니다.

| 설정(`site.env`) | 기본 | 범위 | 뜻 |
|---|---|---|---|
| `ADMIN_RETENTION_DAYS` | `7` | 1~365 | 삭제 요청 뒤 최종 삭제까지의 유예 기간(일, 범위 밖이면 7) |
| `ADMIN_AUTO_DELETE` | `0` | `0` · `1` | `1` 이면 기한이 지난 회원을 점검 때 자동으로 최종 삭제(같은 검사를 통과해야 함). `0` 이면 «삭제 가능» 표시·알림만 하고 관리자가 직접 삭제 |
| `ADMIN_ARCHIVE_KEEP_DAYS` | `30` | 1~3650 | 최종 삭제 뒤 아카이브를 더 보관하는 일 수 |

설정은 `/etc/<접두어>/site.env` 에 적으면 도구가 실행할 때마다 읽어 바로 적용됩니다(설치 설정 파일에 같은 값을 두면 다음 설치 때도 유지됩니다). `ADMIN_RETENTION_DAYS` 는 삭제를 **요청하는 순간**에 읽어 날짜를 정하므로 이미 삭제 예정인 회원의 날짜는 바뀌지 않습니다.

### Paseo 로 접속하기 (터미널 없이)

회원을 등록하면 온보딩 폴더(`/srv/<접두어>/onboarding/<ID>`)에 다음 파일이 만들어집니다.

- `pairing.png` — QR
- `pairing-url.txt` — 링크

회원이 **Paseo 앱**에서 QR 을 스캔하거나 링크를 열면 자기 컨테이너의 Paseo 데몬에 연결됩니다.

> **페어링 링크는 영구 자격증명처럼 다루세요**
>
> 재발급해도 같은 값입니다.
>
> 회원에게만 전달하고, 전달이 끝나면 `<접두어>-onboarding-seal <ID>` 로 폴더의 임시 파일을 지우세요.

- 서버가 인터넷으로 나갈 수 있어야 합니다(릴레이로 연결합니다). 64MB 이하 파일 내려받기도 릴레이로 됩니다.
- 음성 입력·낭독 모델(영어 전용, 용량 큼)은 기본 제외입니다. 필요하면 설정 파일에 `GOLDEN_VOICE=1`.
- 사무 문서 도구(LibreOffice Impress·Writer·Calc, 한글 글꼴 Noto CJK·Nanum — pptx·docx·xlsx 변환과 확인)는 **기본 포함**입니다(이미지 약 +570MB, 빌드 때 Ubuntu 저장소 `archive.ubuntu.com` 에서 받습니다). 용량이 부담이거나 저장소에 접근할 수 없으면 설정 파일에 `GOLDEN_OFFICE=0` 으로 제외하세요.

---

## 5. 자주 하는 작업

| 하고 싶은 일 | 명령 |
|---|---|
| 회원 삭제 | `sudo <접두어>-member-remove <ID>` |
| 상태 점검 | `sudo <접두어>-doctor` |
| 새 릴리스로 업데이트 | `sudo <접두어>-update [릴리스 주소]` → 이어서 `sudo <접두어>-member-update-all` |
| 외부 MCP 서비스 켜기 | `sudo <접두어>-mcp-remote list` / `enable <이름>` |
| 백업 | `sudo <접두어>-backup-run` (backup 모듈을 선택한 경우) |
| 접속 허용 국가 제한(웹·서버 전체) | `sudo <접두어>-geo plan web kr` 로 미리 보고 `sudo <접두어>-geo set web kr`(또는 웹 관리 화면 «접속 지역»). SSH 포함 서버 전체는 `plan server kr` → `set server kr` → 새 SSH 접속 확인 후 `confirm server`(콘솔 접근 확보 필수). 설치 때는 제한하지 않습니다. → [운영 가이드](OPERATIONS.md#접속-지역-제한) |
| 첫 설정을 끝냈는지 확인 | `sudo <접두어>-setup-check` (✅ 완료 · ⬜ 할 일 · ⚠ 문제 · ❔ 수동 확인, 읽기 전용) |
| Obsidian 동기화(선택 모듈 `obsidian`, 기본 꺼짐, 1.14.0) | `MODULES` 에 `obsidian` 추가(DNS `vault.<도메인>` 필요) 후 설치기 재실행. 회원은 따로 연결 — `sudo <접두어>-vault-admin status` · → [Obsidian](OBSIDIAN.md) |
| Kordoc 풀(선택 모듈 `kordoc-pool`, 기본 꺼짐) | `MODULES` 에 `kordoc-pool` 추가 후 설치기 재실행(GPU 가 있으면 사용 여부를 묻습니다). 상태 `sudo <접두어>-kordoc-pool-setup status` (읽기 전용). → [docs/KORDOC-POOL.md](KORDOC-POOL.md) |
| 크롤링·스캔 방어(선택 모듈 `crawlguard`, 기본 꺼짐) 상태 | `sudo <접두어>-crawlguard status` (읽기 전용) — 켜면 monitor(기록만)로 시작. → [크롤링 방어](CRAWLGUARD.md) |
| 호스트 uid 1000 이 회원인지 확인·옮기기 | `sudo <접두어>-uid-move plan` (읽기 전용) → `apply <회원ID>`(회원 ID 재입력) · `rollback <기록>` |
| 회원 폴더 최상위 root 소유(5B, 기존 서버) | `sudo <접두어>-users-lock plan` → `apply`(확인 문구 `users-lock`) · `rollback <기록>`. 새 설치는 처음부터 적용 |

---

## 6. 문제 해결

| 증상 | 확인 |
|---|---|
| 사전 점검에서 DNS 경고 | A 레코드가 서버 공인 IP 를 가리키는지 확인합니다(`dig +short portal.<도메인>`).<br>아직 전파 전이면 몇 분 뒤 `--resume` |
| 인증서가 안 받아짐 (포털 HTTPS 응답 없음) | 80/443 포트 개방, DNS 전파, CAA 레코드, Let's Encrypt 발급 한도, `journalctl -u caddy -n 50` ([자세히](SMALL-COMPANY.md#7-인증서-발급-실패-대처)) |
| Golden 빌드 실패 | `/var/log/<접두어>-golden-build.log` 의 끝부분.<br>대개 일시적 네트워크 오류이니 `--resume` 으로 재시도합니다 |
| 서비스가 안 올라옴 | `docker ps -a`, `docker logs <컨테이너>` |
| 메모리 부족 | 선택 서비스를 줄이거나(`--skip`), 서버 메모리를 늘리세요 |

### 자주 나는 실패와 대처

리허설과 소스에서 **원인을 확인한 것만** 적었습니다. 여기에 없는 증상은 원인을 모르는 것이니 추측으로 고치지 말고 아래 «도움 요청» 을 따르세요.

| 증상 | 원인(확인된 범위) | 대처 | 근거 |
|---|---|---|---|
| 패키지 설치 단계에서 apt 가 멈추거나 «잠금» 오류 | 서버의 자동 업데이트(`apt-daily`)가 apt 잠금을 잡고 있음 | 설치기는 잠금을 최대 300초 기다립니다. 그래도 실패하면 자동 업데이트가 끝난 뒤 `--resume` | 리허설 VM 에서는 이 타이머를 꺼서 피했고, Cockpit 설치가 이 충돌로 실패하던 것을 1.1.0 에서 고쳤습니다 |
| 사전 점검 «포트 80 를 다른 프로그램이 쓰고 있습니다» (443 도 같은 문구) | 이미 웹 서버(caddy 가 아닌 것)가 포트를 점유 | 해당 프로그램을 멈추거나 포트를 비운 뒤 다시 실행(`ss -ltnp 'sport = :80'` 으로 확인). caddy 가 쓰는 경우는 재설치로 보고 통과합니다 | 사전 점검 동작. 리허설 호스트에서도 기존 Caddy 가 80/443 을 써서 별도 VM 을 썼습니다 |
| 사전 점검 «인터넷 연결 실패: …» | 해당 주소로 나가는 연결이 막힘(방화벽·프록시·DNS) | 위 «인터넷이 필요한 곳» 을 열고 다시 실행 | 사전 점검 동작 |
| 사전 점검 DNS 경고 | A 레코드가 없거나 서버 공인 IP 와 다름(전파 전일 수도 있음) | `dig +short portal.<도메인>` 확인. 설치는 막지 않지만 공인 인증서는 DNS 가 맞아야 받아집니다. 내부망 시험이면 `--skip-dns` | 사전 점검 동작 |
| 사전 점검 «여유 NGB — 최소 30GB 필요» | `/srv` 여유 부족 | 디스크를 늘리거나 `/srv` 를 큰 디스크로 옮긴 뒤 다시 실행. 설치 뒤에는 `docker system df` 로 이미지·캐시 확인 | 사전 점검 기준·운영 가이드 |
| Golden 이미지 빌드 중 실패 | 대개 일시적 네트워크 오류(문서 기준) | `/var/log/<접두어>-golden-build.log` 끝부분 확인 후 `--resume` | 로그 위치·재개 절차는 확인됨. «대개 네트워크» 는 개별 사례로 검증하지 못했습니다 |

> GID 충돌(`groupadd: GID already exists`) 은 **재현·원인 확인을 하지 못해 표에 넣지 않았습니다.** 설치기는 접두어 그룹이 있으면 그 GID 를, 없으면 비어 있는 번호(1001부터)를 고릅니다.

### 도움 요청

설치가 막히면 `sudo <접두어>-support-bundle` 로 진단 묶음을 만들어 이슈에 첨부하세요. 비밀은 마스킹되지만 **첨부 전에 직접 열어 확인**해야 합니다. 자세한 내용은 [SUPPORT](SUPPORT.md) 를 보세요. (설치가 끝나기 전에는 이 명령이 없으니 `/var/log/<접두어>-install.log` 끝부분과 `/var/lib/<접두어>/install/state.json` 을 직접 확인해 첨부하세요.)

| 파일 | 위치 |
|---|---|
| 설치 로그 | `/var/log/<접두어>-install.log` |
| 설정 (비밀 없음) | `/etc/<접두어>/site.env` |
| 비밀 (root 만 읽음) | `/opt/<접두어>/config/env/*.env` · `/etc/<접두어>/secrets/` |
