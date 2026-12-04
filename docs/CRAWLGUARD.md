# 크롤링·스캔 방어 (선택 모듈 `crawlguard`)

스캐너(`.env`·`wp-login.php` 같은 경로를 훑는 봇)와 과도한 크롤링을 **서버 앞단(nftables)에서 IP 별 한도로** 막고, 모든 웹 호스트의 `robots.txt` 로 AI 학습 크롤러를 거절하는 선택 모듈입니다. **기본은 꺼짐**이고, 켜도 **monitor(기록만 — 아무것도 막지 않음)** 로 시작합니다.

## 켜기·끄기

설치 설정 파일(`/etc/<접두어>/site.env` 의 `MODULES`)에 `crawlguard` 를 넣거나 설치 화면에서 고른 뒤 설치기를 다시 실행합니다(`sudo <접두어>-update` 도 같음).

```bash
sudo python3 /opt/devmaru-kit/bin/devmaru-install --config /etc/<접두어>/site.env --yes --only 50,57
```

모듈을 빼고 다시 실행하면 **끄기**: 타이머·부팅 유닛을 끄고, nft 표를 지우고, Caddy 조각을 «아무것도 안 하는 기본 형태» 로 되돌립니다(설정·상태·허용 목록은 `/etc/<접두어>/crawlguard/`·`/var/lib/<접두어>/crawlguard/` 에 남아 다시 켜면 이어서 씁니다). 직접 끄려면 `sudo <접두어>-crawlguard off`(설치기를 다시 돌리면 모듈 설정대로 다시 맞춰집니다).

## 무엇을 하나

| 구성 | 내용 |
|---|---|
| nft 표 `inet <접두어>_crawlguard` | 80·443 에 IP 별 동시 연결·신규 연결률 한도, 차단 집합(10분→1시간→6시간→24시간). priority -5 — ufw·docker 보다 먼저, 다른 nft 표(geo·netiso)와 독립 |
| 접근 로그 판정(`judge`, 1분마다) | 분당 300·시간당 6,000 요청, 시간당 1GiB, 60초 안에 403/404 고유 경로 30개(열거), 스캐너 경로 5종 이상(고유)을 IP 별로 판정 |
| Caddy 조각 `/etc/caddy/<접두어>-crawlguard.caddy` | 접근 로그에 UA(`ua`)·스캐너 표시(`cg`) 추가, enforce 에서 스캐너 경로·악성 UA 에 403, 모든 호스트의 `/robots.txt` 응답 |
| 자동 면제(`learn-ips`, 5분마다) | **관리자 계정(`ADMIN_USER`)** 의 성공한 SSH 로그인 IP 를 24시간 허용. 회원은 외부인일 수 있어 면제하지 않습니다 |
| 고정 허용 목록 `allow.txt` | 루프백·사설망 + `ADMIN_CIDRS` + `GEO_ALLOW_CIDRS`(설치 때 만들고, 이후 `allow add|del`) |

판정은 **443 접근 로그**만 봅니다(80 은 로그 없음). HTTP/3(UDP 443)은 차단 집합만 적용됩니다.

## monitor → enforce

1. 켜면 monitor. 걸렸을 «뻔한» IP 는 `/var/lib/<접두어>/crawlguard/judge.jsonl`(`action: would`)에 기록될 뿐 아무것도 막지 않습니다. 현황: `sudo <접두어>-crawlguard status`.
2. **72시간 이상** 지켜보며 정상 사용자(회사·통신사 공용 NAT 뒤 회원 등)가 걸리지 않는지 봅니다. 걸리면 `sudo <접두어>-crawlguard allow add <CIDR> <메모>`.
3. `sudo <접두어>-crawlguard mode enforce` — 72시간이 안 지나면 거부됩니다(시험용 `--force`). 되돌리기: `mode monitor`.
4. 차단 해제: `sudo <접두어>-crawlguard unban <IP>` · 수동 차단: `ban add <IP> [--for 6h]`.

update(설치기 재실행)는 **이미 있는 설정·모드·허용 목록·상태를 보존**합니다(enforce 가 monitor 로 돌아가지 않습니다).

## robots.txt 와 색인

- 모듈을 켜면 **모든 호스트**의 `/robots.txt` 가 모듈의 파일로 응답됩니다: AI 학습 크롤러(GPTBot·ClaudeBot·CCBot 등)는 전체 Disallow, 그 외는 허용(`/ops/`·`/start/`·`/webhook/`·`/oauth/` 제외). **회원 사이트·앱이 직접 둔 `robots.txt` 보다 우선합니다.** 원치 않으면 `crawlguard.conf` 에서 `CG_ROBOTS=0` 후 `apply`.
- 회원 앱 주소는 기본으로 검색 색인을 막습니다(`X-Robots-Tag: noindex`). 색인을 허용할 앱은 `/etc/<접두어>/apps/index-allow.list` 에 한 줄에 하나씩 적으면 1분 안에(app-sync) 그 앱만 noindex 헤더가 빠집니다. 단 API·웹훅 경로(`CG_NOINDEX_PATHS`, 기본 `/api /api/* /webhook/*`)는 계속 noindex 입니다. 목록 파일이 없으면 동작은 이전과 같습니다.

## 설정

`/etc/<접두어>/crawlguard/crawlguard.conf` (키=값). 바꾼 뒤 `sudo <접두어>-crawlguard apply`. 한도·허용 계정은 judge 가 매번 다시 읽습니다. 모든 키와 기본값은 설치된 `crawlguard.conf.default` 의 주석을 보세요.

## 주의

- **공용 NAT**: 한 IP 뒤에 사람이 많으면(회사·통신사 CGNAT) 합산돼 한도에 걸릴 수 있습니다 — monitor 기간에 확인하고 `allow add`.
- **`nftables.service` 가 켜져 있으면** 부팅 때 규칙 전체를 지워 이 표가 사라질 수 있습니다(`doctor` 가 경고). 부팅 복원 유닛 `<접두어>-crawlguard-nft.service` 는 상태 파일에서 표를 다시 만듭니다.
- Caddy 를 reload 하면 웹소켓(Paseo 앱·n8n·cockpit)이 몇 초 안에 끊깁니다 — 켤 때·끌 때·모드를 바꿀 때 1회. 자동 차단은 nft 만 쓰므로 reload 가 없습니다.
- `doctor` 는 모듈이 켜져 있을 때만 모드·표·타이머·조각 일치를 점검하고, 전부 «경고» 입니다.
- 검색엔진 공식 IP 예외·지역 제한(geo)과의 결합은 이 버전에 없습니다(앱·Paseo 주소에 `<접두어>-geo` 웹 제한이 적용되지 않는 점은 별도 확인 항목).
