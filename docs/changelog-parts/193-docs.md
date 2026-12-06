### 문서 (1.9.3, 소규모 회사 도입)
- 새 문서 `docs/SMALL-COMPANY.md` «소규모 회사 시작 안내서» (14절): 대상·필요한 것·DNS(`@`·`*` 두 줄/호스트별 목록, `dig`)·포트(80·443·UDP 443·22·2022)·설치 직후 30분·공개 면 점검표·인증서 실패 대처·link 채널로 첫 회원 안내·회원 사용·백업·업데이트 순서·도메인 없이 쓰기·site.env 따옴표. 모두 코드(`50-caddy.sh`·`Caddyfile.tmpl`·`devmaru-install`·`00-preflight.sh`)와 기존 문서(FIREWALL·ONBOARDING·OPERATIONS)로 확인한 사실만 썼습니다.
- `docs/INSTALL.md` 정정: 포트 행·공유기 포워딩 행에 SSH 포트 추가, SFTP 2022 를 «선택·방화벽 적용 시 관리자 대역 밖 차단» 으로 FIREWALL.md 와 맞춤, DNS 최소 목록에 `ssh.` 추가(사전 점검이 보는 호스트는 도메인·포털·admin 뿐임을 명시), 킷 내려받는 곳을 GitHub 기본으로, 단계 수 12 → 22, 공인 인증서 실제 발급 확인(2026-12-07 맥 미니 Lima VM·arm64, 9개 이름 성공, LTE 접속; 접속자 IP 가 `::1` 로 보이는 한계) 반영, 사무실 안 접속(헤어핀 NAT) 안내.
- `README.md` 문서 표에 SMALL-COMPANY.md 한 줄.
- 확인 못 한 것: 회원 수별 사양, 헤어핀 NAT 동작, Let's Encrypt 현재 한도 값(일반 안내 기준 주당 50개), x86 서버에서의 acme 실제 발급.
