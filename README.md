<p align="center"><img src="docs/assets/devmaru-512.png" width="160" alt="데브마루 아이콘 — 마루판처럼 쌓인 서버 위에 터미널 프롬프트가 켜진 모양"></p>

# 데브마루 — 작은 조직을 위한 개발 서버 설치 도구

> 남는 PC 한 대를 **우리 팀의 개발 서버**로 만들어 줍니다. 셀프호스팅(내 서버에 직접 설치) · MIT 라이선스 · 1.23.1 베타
>
> 최신 릴리스: [v1.23.1](https://github.com/bigone-kcrew/devmaru/releases/tag/v1.23.1)

## 이게 무엇인가요

서버 한 대에 아래를 한 번에 설치합니다. 서비스 이름 · 도메인 · 명령 이름 앞에 붙는 말(접두어, 기본 `devmaru`)은 설치할 때 직접 정합니다.

- **회원별 개발환경** — 사람마다 따로 쓰는 작업 공간입니다. 컨테이너(한 서버 안에서 서로 섞이지 않게 나눈 작은 컴퓨터)로 만들고, AI 코딩 도구 Claude Code · Codex 와 스킬 26종이 미리 들어 있습니다. SSH 나 휴대폰·PC 의 Paseo 앱으로 들어갑니다.
- **바로 공개 · 내 DB** — 만든 사이트와 앱을 `<ID>.도메인` 주소로 바로 공개하고, 회원마다 데이터베이스(PostgreSQL)를 받습니다.
- **함께 쓰는 서비스** — 한글(HWP) 문서 변환 · 웹 수집 · 자동화(n8n) · 파일 공유. 필요한 것만 골라 설치합니다.
- **웹으로 설치 · 관리** — 브라우저에서 설치할 수 있고, 회원은 웹 관리 화면(선택)에서 관리합니다.

## 누구를 위한 것인가요

- 공공 실험실 · 연구 모임 · 동호회 · 직원 10명 안팎의 작은 회사와 개발팀
- 서버를 깊이 몰라도 됩니다. 설치는 질문 몇 개에 답하면 끝납니다.

| 필요한 것 | 내용 |
|---|---|
| **서버** | Ubuntu Server 26.04 (x86_64 — arm64 는 맥 미니에서만 시험) · 메모리 8GB 이상(16GB 권장) · 디스크 80GB 이상 |
| **도메인** | `도메인` · `portal.도메인` 이 이 서버를 가리키도록(DNS A 레코드). 도메인이 없으면 내부망 모드로 설치합니다 |
| **포트** | 80 · 443 열기(인증서 자동 발급용) |
| **계정** | `sudo` 를 쓸 수 있는 리눅스 계정 |
| **시간** | 약 18분(인터넷 속도에 따라 다름) |

## 설치 — 3단계

**1. 서버 준비** — Ubuntu Server 26.04 를 설치하고 인터넷에 연결합니다. 도메인을 쓴다면 DNS 를 먼저 설정해 두세요. → [설치 가이드 0절](docs/INSTALL.md#0-설치-전에-준비할-것)

**2. 설치 명령 실행** — 서버에 접속해 아래 한 줄을 붙여 넣습니다.

```bash
curl -fsSL https://raw.githubusercontent.com/bigone-kcrew/devmaru/main/install.sh | sudo bash
```

**3. 질문에 답하기** — 접두어 · 도메인 · 설치할 서비스를 묻습니다. Enter 만 누르면 [기본값]을 씁니다. 실패하면 그 단계부터 다시 이어 할 수 있습니다(`--resume`).

> 브라우저 화면으로 설치하려면 끝에 `-s -- --web` 을 붙입니다(`… | sudo bash -s -- --web`). 맥 미니 · Windows PC 에 설치하는 방법은 [설치 가이드](docs/INSTALL.md) 와 [맥 미니에 세우기](docs/MAC.md) 에 있습니다.

[![웹 설치 화면 — 질문 입력, 계획 확인, 진행, 완료](docs/assets/screens/install-web-sheet.png)](docs/assets/screens/install-web-sheet.png)

## 설치가 끝나면 — 첫 할 일

```bash
sudo <접두어>-doctor                                         # 1. 상태 점검 — 모두 «성공» 이면 정상
sudo <접두어>-setup-check                                    # 2. 남은 첫 설정 확인(✅ 완료 · ⬜ 할 일)
sudo <접두어>-member-add alice --email alice@example.org     # 3. 첫 회원 등록
```

- 회원에게는 등록 때 만들어지는 **1회 열람 링크**를 전하고, [회원 시작 안내](docs/MEMBER-GUIDE.md) 를 함께 보내세요.
- 웹 관리 화면(모듈 `admin`)을 골랐다면 `sudo <접두어>-admin-setup totp-enroll` 로 인증 앱(TOTP — 30초마다 바뀌는 6자리 코드)을 등록합니다.
- 서버를 AI 에이전트(Claude Code · Codex)에게 맡기려면 [`AGENTS.md`](AGENTS.md) 를 먼저 읽히세요.

## 더 읽을 문서

| 처음이라면 | |
|---|---|
| [데브마루 자세히 보기](docs/OVERVIEW.md) | 들어 있는 것 · 회원과 관리자가 하는 일 · 설치 옵션 · 한계와 시험 범위 |
| [설치 가이드](docs/INSTALL.md) | 준비물 · 질문 · 웹 화면 설치 · Windows · 문제 해결 |
| [소규모 회사 시작 안내서](docs/SMALL-COMPANY.md) | 직원 10명 안팎 · 공개 도메인으로 처음 세울 때 |
| [회원 시작 안내](docs/MEMBER-GUIDE.md) | 회원에게 전달하는 한 장 — 접속 · Claude · Codex 로그인 |

| 운영하면서 | |
|---|---|
| [운영 가이드](docs/OPERATIONS.md) | 회원 추가·삭제 · DB · 웹 공개 · 백업 · 접속 지역 제한 · SSH 포트 |
| [웹 관리 화면](docs/ADMIN-WEB.md) | 화면으로 하는 회원·서버 관리 · 메뉴 · 안전 장치 |
| [업데이트 가이드](docs/UPDATING.md) · [Golden](docs/GOLDEN.md) · [서비스 업데이트](docs/SERVICE-UPDATE.md) | 킷 · 개발환경 이미지 · 서비스 갱신 |
| [맥 미니에 세우기](docs/MAC.md) · [설치 화면](docs/INSTALL-SCREENS.md) · [라이브 서버 이관](docs/MIGRATE-LIVE.md) | 맥 미니 설치 · 화면 미리보기 · 서버 옮기기 |
| [회원 안내 전달](docs/ONBOARDING.md) · [접근 정책](docs/ACCESS.md) · [메일](docs/MAIL.md) · [SMB](docs/SMB.md) · [n8n](docs/N8N.md) · [Obsidian](docs/OBSIDIAN.md) · [Kordoc 풀](docs/KORDOC-POOL.md) · [크롤링 방어](docs/CRAWLGUARD.md) · [Golden 자동 업데이트](docs/GOLDEN-AUTO.md) | 선택 기능 안내 |
| [AI 관리자](docs/ADMIN-AGENT.md) · [`AGENTS.md`](AGENTS.md) | Claude Code · Codex 로 설치 · 운영 |

| 고치거나 기여하려면 | |
|---|---|
| [구조](docs/ARCHITECTURE.md) · [개발 가이드](docs/DEVELOPING.md) · [기여](docs/CONTRIBUTING.md) · [릴리스](docs/RELEASING.md) · [핀](docs/PINS.md) · [시험](tests/README.md) | 소스 구조 · 시험 · 기여 규칙 · 고정 버전 |
| [변경 내역](CHANGELOG.md) · [로드맵](docs/ROADMAP.md) · [서드파티 목록](THIRD_PARTY.md) | 버전별 변경 · 앞으로의 계획 · 함께 쓰는 오픈소스와 라이선스 |

## 라이선스

이 저장소의 코드는 **MIT** 입니다([`LICENSE`](LICENSE)). 설치할 때 내려받는 서드파티 구성요소는 각자의 라이선스를 따릅니다([`THIRD_PARTY.md`](THIRD_PARTY.md)).
