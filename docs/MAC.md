# 🍎 맥 미니(Apple Silicon)에 데브마루 서버 세우기

> Apple Silicon 맥 미니(M4 Pro · 48GB · macOS 27 · Lima 2.3.0)에서 직접 해 본 순서입니다. **시험 중(실험적) 환경**이며 한계가 있습니다(2절).
> **«확인 못 함» 이라고 쓴 것은 시험하지 못한 것**이고, 추측으로 채우지 않았습니다.
> VM 정의와 로컬 모델 서버(MLX, 선택) 설정은 이 문서 아래에 있습니다.

## 빠른 방법: install-mac.sh

맥 터미널에서 한 줄(sudo 없이):
```bash
curl -fsSL https://raw.githubusercontent.com/bigone-kcrew/devmaru/main/install-mac.sh | bash
```
- **자동으로 하는 것:** 점검(맥·Apple Silicon) → `brew install lima`(Lima 가 없을 때만) → 질문(도메인·서비스 이름·관리자 이메일·DNS 준비 여부·VM 이름·코어/메모리/디스크 — 맥 사양에서 계산한 기본값) → Lima VM 만들기·시작·`autostart enable` → VM 안에서 킷 설치(약 40분, `nohup` 이라 맥 터미널을 닫아도 계속) → `devmaru-doctor` 결과와 다음 할 일 출력.
- **사람이 해야 하는 것:** **명령줄 도구(`xcode-select --install`)와 Homebrew 설치는 직접** 합니다(승인 창·관리자 비밀번호가 필요해 자동으로 하지 않습니다 — 없으면 정확한 명령을 안내하고 멈춥니다). 공유기 80/443 포워딩·맥 IP 고정·DNS·첫 회원 등록도 사람이 합니다(끝날 때 안내).
- **중간에 멈추면 같은 명령을 다시 실행**하세요. 같은 이름 VM 이 있으면 새로 만들지 않고 이어서(설치가 덜 끝났으면 `--resume`, 이미 끝났으면 점검만, 진행 중이면 지켜보기만) 합니다. VM 을 지우는 명령은 쓰지 않습니다.
- 질문 없이 쓰려면 `DEVMARU_MAC_YES=1 DEVMARU_DOMAIN=example.org [DEVMARU_BRAND·DEVMARU_ADMIN_EMAIL·DEVMARU_TLS=acme|internal·DEVMARU_VM·DEVMARU_MODULES·DEVMARU_MAC_CPUS·_MEMORY·_DISK]` 를 앞에 붙입니다. 도메인·공유기 준비가 안 됐으면 `internal`(내부 인증서, DNS 점검 건너뜀)로 설치하고 나중에 도메인으로 전환할 수 있습니다([OPERATIONS.md](OPERATIONS.md) «도메인 바꾸기»).
- **정직한 안내:** 이 스크립트는 **실제 맥에서 아직 한 번도 돌려 보지 않은 새 기능**입니다(리눅스에서 가짜 명령으로 논리만 시험). 실패하면 화면의 로그 끝 40줄과 안내를 보고, 안 되면 아래 «직접 하기» 순서(3절)로 이어가세요(`~/.devmaru-mac/lima-<이름>.yaml` 이 5절 VM 정의와 같은 값이라 그대로 쓸 수 있습니다).
- `n8n`·`admin` 모듈은 넣지 않습니다(2절 첫 줄). Intel 맥은 시험하지 않아 `DEVMARU_MAC_FORCE=1` 이 있어야 진행합니다.

아래 1~5절은 «직접 하기» 순서입니다.

## 1. 구조

```
맥 (macOS) ── Lima VM(Ubuntu 26.04 arm64) ── 데브마루 킷(회원 컨테이너·Caddy·PostgreSQL …)
   │                └ 80/443 만 맥의 모든 주소(0.0.0.0)로 전달
   └ (선택) MLX 모델 서버 127.0.0.1:8081  ← VM 안에서는 host.lima.internal:8081
```

공유기의 80/443 을 **맥의 IP** 로 포워딩하고, 도메인(`@`·`*`)은 공인 IP 로 향하게 합니다([SMALL-COMPANY.md](SMALL-COMPANY.md) 3·4절).

## 2. 꼭 알고 시작할 한계

| 한계 | 내용 | 대응 |
|---|---|---|
| **접속자 IP 가 모두 `::1`** | Lima 의 포트 전달기를 거치면 VM 안의 Caddy 는 진짜 접속자 IP 를 못 봅니다(실측). 그래서 `ADMIN_CIDRS` 로 제한하는 화면은 **관리자도 못 열고**, 접속 지역 제한도 의미가 없습니다. `::1` 을 허용 대역에 넣으면 인터넷 전체가 열리므로 **넣지 마세요**. | `n8n`·`admin` 모듈을 빼고 설치합니다. 관리는 SSH·CLI 로. 접속자 IP 를 보존하는 구성은 후속 과제(1.10.x)이고 아직 안 했습니다. |
| **정전 뒤 자동 복구** | 맥 기본 설정(`autorestart 0`)이면 전원이 나갔다 돌아와도 켜지지 않습니다(설정값으로 확인, 실제 정전은 시험 안 함), **FileVault 가 켜져 있으면** 부팅 뒤 사람이 비밀번호를 넣기 전에는 SSH·VM·서비스가 모두 안 올라옵니다(재부팅 시험 때 실측). VM 과 MLX 는 로그인한 사용자의 LaunchAgent 라 **GUI 로그인 뒤에야** 시작합니다. | ① FileVault 끄고 자동 로그인 + `autorestart 1`, 또는 ② 입력 절차를 운영 규칙으로 두고 UPS. 어느 쪽이든 **사용자가 정하세요**(보안과 편의의 선택). |
| **IP 가 바뀜** | DHCP 라 맥 IP 가 바뀌면 공유기 포워딩이 끊깁니다(시험 중에도 실제로 겪었습니다). | 공유기에서 맥에 **IP 고정(DHCP 예약)**. |
| **arm64 는 «시험 중»** | 사전 점검이 경고를 내고, 설치기는 `DEVMARU_FORCE=1` 을 요구합니다. | 아래 3절 명령에 포함. |
| **사양** | 4코어·10GiB 로 설치만, 6코어·24GiB 로 회원 4명 동시 부하(Chromium 포함)를 통과했습니다. **10명 사양은 실측 없음.** | 처음엔 넉넉히(6코어 이상·16GiB 이상) 시작하고 지켜보세요. **참고(x86 시험 VM 관측):** 메모리 8GiB·스왑 없는 VM 에서 회원 개발환경 컨테이너가 10여 개 동시에 떠 있자 가용 메모리가 바닥나 서비스가 응답하지 않았습니다. 회원이 적어도 처음엔 넉넉히(16GiB 이상) 시작하세요. |

## 3. 순서

### A. 맥 준비
1. 시스템 설정 → 일반 → 공유 → **원격 로그인** 켜기(SSH 로 관리하려면).
2. 전원: 잠자기 방지(`sudo pmset -a sleep 0` — 시험 맥은 `sleep 0`). 정전 복구가 필요하면 `sudo pmset -a autorestart 1`(**이 값의 실제 효과는 확인 못 함**).
3. 명령줄 도구와 Homebrew 설치(처음 한 번 사람이 해야 합니다 — 시험 때 «Downloading Command Line Tools» 가 한참 걸렸습니다), 그다음:
   ```bash
   brew install lima
   ```

### B. Lima VM 만들기
```bash
limactl start --name=devmaru --tty=false lima-devmaru.yaml   # 첫 부팅은 SSH 가 열리기까지 몇 분 걸립니다
limactl autostart enable devmaru                             # 맥 로그인 때 VM 자동 시작(LaunchAgent 가 만들어짐)
limactl shell devmaru                                        # VM 안으로
```
- VM 사용자는 **맥 사용자 이름**과 같고 uid 가 호스트를 따릅니다(uid 1000 이 없음 — 1.9.3 에서 이 환경에 맞게 고쳤습니다).
- `ADMIN_USER` 는 이 사용자(VM 안 sudo 가능 계정)로 지정합니다.

### C. 킷 설치(VM 안에서)
설정 파일 `/tmp/site.env` — **공백이 있는 값은 반드시 따옴표**(없으면 설치가 멈춥니다):
```
PFX=devmaru
BRAND="우리회사"
DOMAIN=example.org
PORTAL_LABEL=portal
ADMIN_USER=<맥 사용자 이름>
ADMIN_EMAIL=admin@example.org
ADMIN_CIDRS="127.0.0.1/32 192.168.5.0/24"
SSH_PORT=22
TZ=Asia/Seoul
TLS_MODE=acme
MODULES="postgres caddy golden portal files kordoc markitdown crawl4ai backup"
ONBOARD_CHANNELS="link"
```
- `MODULES` 에 `n8n`·`admin` 을 **뺀 이유**는 2절 첫 줄입니다. `crawl4ai`(웹 수집)는 **넣었습니다**: arm64 에서 컨테이너 2개 healthy, 실제 페이지 수집(`POST 127.0.0.1:3431/crawl`, 상태 200·제목·본문 추출)까지 확인했습니다. 이미지가 약 10.8GB 라 디스크를 더 씁니다(VM 디스크 여유 계산에 넣으세요).
- DNS 가 이미 서버를 가리키고 공유기 80/443 이 맥으로 오는 상태여야 `TLS_MODE=acme` 가 인증서를 받습니다.
- **DNS 는 `@`(= `example.org` 자체)와 `*` 두 줄 모두** 필요합니다. 1회 열람 링크(`https://example.org/start/…`)가 도메인 자체 주소를 쓰므로 `@` 가 없으면 링크가 열리지 않습니다(실제 설치에서 `*` 만 있어 막힐 뻔했습니다).
- **관리 화면(admin)을 맥에서 쓰려면** 인터넷에 열지 않고 `ssh -L 8444:127.0.0.1:8444 <맥 사용자>@<맥 주소>` 로 터널을 만든 뒤 `https://localhost:8444/` 로 엽니다. 인터넷에서 직접 열려면 `ADMIN_WEB_CIDRS` 에 `::1/128`(전달기 때문에 모든 접속자가 `::1` 로 보임)을 넣어야 하는데, 그러면 **사실상 누구나 로그인 화면에 닿게 됩니다**(Linux 비밀번호+TOTP 와 잠금에만 의존) — 위험을 이해한 경우에만 하세요.
- **포털 Skills·Tools 화면**: `<접두어>-portal-sync`(1.9.6)가 Core 스킬 목록과 설치된 도구 목록을 채웁니다. 선택 설치용 Catalog 스킬은 킷에 포함하지 않으므로 비어 있습니다.

```bash
curl -fsSL https://raw.githubusercontent.com/bigone-kcrew/devmaru/main/install.sh \
  | sudo DEVMARU_FORCE=1 bash -s -- --config /tmp/site.env --yes
```
- 새 VM 에서 22단계가 **14~26분**(crawl4ai 제외) 걸렸고, crawl4ai 를 넣은 이 구성은 **약 38분(2268초)** 걸렸습니다(이미지 약 10GB 를 받고 Golden 을 빌드하는 구간이 깁니다).
- **확인함(2026-12-07):** 위 명령(GitHub 에서 받아 설치)을 새 Lima VM(4코어·8GiB, `TLS_MODE=internal`)에서 그대로 돌려 **22단계 완료·`doctor` 통과**했습니다(경고는 `systemd-networkd-wait-online` 1개). 이때 받은 킷은 v1.9.3 이었고, 링크 채널 점검 3건(서비스 계정·서비스 동작·응답·보안 헤더)과 crawl4ai 게이트웨이(200)도 정상이었습니다. **공개 인증서(`TLS_MODE=acme`)로 GitHub 에서 받아 설치하는 조합은 이번에 합쳐서 돌려 보지 않았습니다**(acme 발급은 앞서 `file://` 설치로 따로 확인). 실패하면 마지막 출력과 `/var/log/devmaru-install.log` 를 보관하세요.

설치 직후:
```bash
sudo devmaru-doctor        # «결과: 통과» 여야 합니다. 경고 3개(TOTP·비밀번호·networkd-wait-online)는 이 환경에서 예상됩니다
sudo devmaru-setup-check
```
- `systemd-networkd-wait-online` 실패는 Lima 특성으로 보이며 서비스에는 영향이 없었습니다(시험에서).

### D. 첫 회원과 안내
[SMALL-COMPANY.md](SMALL-COMPANY.md) 8~9절(link 채널, 1회 열람 링크)을 따릅니다. 휴대폰 Paseo 앱·SSH·`https://<ID>.example.org` 공개까지 이 환경에서 확인했습니다.

### E. (선택) 로컬 모델 서버 MLX
```bash
/opt/homebrew/bin/python3.12 -m venv ~/mlx && ~/mlx/bin/pip install mlx-lm      # 시험 구성: Python 3.12.16 · mlx-lm 0.32.2 · mlx 0.32.5
# 아래 «MLX LaunchAgent» 를 ~/Library/LaunchAgents/com.devmaru.mlx.plist 로 저장(안의 <사용자> 를 실제 계정으로 바꾼 뒤)
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.devmaru.mlx.plist
```
- 시험은 작은 모델(`Qwen3-1.7B-4bit`)로 응답과 재부팅 후 자동 복구만 봤습니다. **한국어 품질·큰 모델은 평가하지 못했습니다.** venv 만드는 명령은 기록이 없어 구성 결과만 확인했습니다(위 명령은 그 결과를 만드는 표준 방법).
- 회원 컨테이너에서 이 서버를 쓰게 하는 연결(DOCKER-USER 규칙 등)은 이 안내서에 넣지 않았습니다.

### F. 설치 뒤 VM 사양 바꾸기
- VM 을 멈추면 **회원 컨테이너가 모두 멈춥니다.** 회원이 없는 시간에 하고, 먼저 VM 안에서 `sudo devmaru-member-update-all --check` 로 작업 중인 회원을 확인하세요.
- 순서: `limactl stop devmaru` → `limactl edit devmaru --cpus N --memory GiB` → `limactl start devmaru` (Lima 공식 문서의 `limactl edit` 플래그 `--cpus`·`--memory`·`--disk`).
- **정지가 반드시 필요한지, 디스크를 줄일 수 있는지는 문서에 없어 확인 못 했습니다.** 디스크는 늘리기만 된다고 알려져 있으나 미확인입니다.

## 4. 확인된 것 (이 환경에서 실측)
- crawl4ai 모듈 추가(기동 healthy·실제 페이지 수집). 단 **회원 컨테이너가 쓰는 연동(MCP 등)을 통한 수집은 이 맥에서 확인하지 못했습니다.**
- 새 Lima VM 에서 22단계 통과(수정 없이), Golden 이미지 arm64 빌드, `golden selftest`·`canary` 통과.
- 공개 인증서(Let's Encrypt) 실제 발급, 휴대폰 LTE 에서 경고 없이 접속, 회원 사이트 공개, Paseo 앱 연결, 1회 열람 링크.
- 맥 재부팅 뒤 자동 복구(로그인 후 약 1분에 VM, 10초 뒤 컨테이너 전부 정상).
- 대역 밖에서 `n8n`·SFTPGo 관리자 화면 403, 업데이트 경로, 도메인 변경 시 회원 블록 갱신.

## 5. 부록: VM 정의와 MLX 설정

### VM 정의 `lima-devmaru.yaml`
```yaml
# devmaru 맥 서버용 Lima VM 정의 — Ubuntu 26.04 arm64 (Apple Virtualization)
# 2026-12-06~07 맥 미니(Apple M4 Pro·48GB·macOS 27.2.1·Lima 2.3.0)에서 시험한 값입니다. 사양(cpus·memory·disk)은 회원 수에 맞춰 바꾸세요.
#   - 실측한 것: 4코어·10GiB(설치만 통과), 6코어·24GiB(회원 4명 동시 부하 통과). 10명 사양은 실측하지 못했습니다.
vmType: vz
arch: aarch64
cpus: 6
memory: "24GiB"
disk: "200GiB"
images:
  - location: "https://cloud-images.ubuntu.com/releases/resolute/release/ubuntu-26.04-server-cloudimg-arm64.img"
    arch: "aarch64"
mounts: []
containerd:
  system: false
  user: false
rosetta:
  enabled: false

# 웹(80/443)만 LAN·인터넷에서 들어오게 0.0.0.0 으로 공개한다. 관리 화면·MLX 는 Lima 자동 전달(127.0.0.1)에 맡긴다.
# 한계: 이 전달기를 거치면 모든 접속자 IP 가 ::1 로 보인다 → ADMIN_CIDRS·접속 지역 제한이 실제 IP 를 보지 못한다(SETUP-MAC.md «한계»).
portForwards:
  - guestPort: 80
    hostIP: "0.0.0.0"
  - guestPort: 443
    hostIP: "0.0.0.0"
```

### MLX LaunchAgent `~/Library/LaunchAgents/com.devmaru.mlx.plist`
`<사용자>` 를 실제 맥 계정 이름으로 바꾸세요.
```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<!-- 맥에서 직접 돌리는 로컬 모델 서버(MLX). 2026-12-06 시험: 작은 모델로 응답·재부팅 후 자동 복구 확인. <사용자> 는 실제 맥 계정 이름으로 바꿀 것.
     한국어 품질·대형 모델은 평가하지 않았습니다. 127.0.0.1 에만 열고, VM 안에서는 host.lima.internal:8081 로 부른다. -->
<plist version="1.0"><dict>
<key>Label</key><string>com.devmaru.mlx</string>
<key>ProgramArguments</key><array>
<string>/Users/<사용자>/mlx/bin/mlx_lm.server</string><string>--model</string><string>mlx-community/Qwen3-1.7B-4bit</string>
<string>--host</string><string>127.0.0.1</string><string>--port</string><string>8081</string></array>
<key>RunAtLoad</key><true/><key>KeepAlive</key><true/>
<key>StandardOutPath</key><string>/Users/<사용자>/mlx-server.log</string><key>StandardErrorPath</key><string>/Users/<사용자>/mlx-server.log</string>
</dict></plist>
```
