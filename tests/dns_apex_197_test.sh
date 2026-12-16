#!/usr/bin/env bash
# 1.9.7 시험 — 도메인 자체(@) DNS 점검: doctor(link 채널일 때만)·사전 점검 문구. 가짜 getent·curl 로 돈다. 운영 경로 없음.
# 실행: bash kit/tests/dns_apex_197_test.sh
set -uo pipefail
source "$(dirname "$0")/admin_fake_lib.sh"
build_render "$T/r"; DOC="$T/r/host/sbin/tst-doctor"; PRE="$H/kit/stages/00-preflight.sh"
chk "doctor 문법" bash -n "$DOC"
sed -n '/^    # >>> dns-apex-check/,/^    # <<< dns-apex-check/p' "$DOC" > "$T/blk.sh"
chk "dns-apex-check 블록 추출" [ -s "$T/blk.sh" ]
chk "블록은 읽기 전용(쓰기·rm·systemctl 없음)" bash -c "! grep -E '^[^#]*(rm -|systemctl|docker|> /)' '$T/blk.sh' | grep -q ."
mkdir -p "$T/bin"
printf '#!/bin/bash\n[ -n "$FAKE_DNS" ] && echo "$FAKE_DNS STREAM example.org"\nexit 0\n' > "$T/bin/getent"
printf '#!/bin/bash\n[ -n "$FAKE_MY" ] && echo "$FAKE_MY"\nexit 0\n' > "$T/bin/curl"; chmod +x "$T/bin/"*
run(){ ( PATH="$T/bin:$PATH"; DOMAIN=example.org; pass(){ echo "성공: $*"; }; wrn(){ echo "경고: $*"; }; . "$T/blk.sh" ) 2>&1; }
O=$(FAKE_DNS="" FAKE_MY=1.2.3.4 run);        chk "@ 레코드 없음 → 경고(링크 안 열림 안내)" bash -c '[[ "$1" == 경고*"@ A 레코드"* && "$1" == *"/start/"* ]]' _ "$O"
O=$(FAKE_DNS=9.9.9.9 FAKE_MY=1.2.3.4 run);   chk "다른 IP → 경고" bash -c '[[ "$1" == 경고*"9.9.9.9"*"1.2.3.4"* ]]' _ "$O"
O=$(FAKE_DNS=1.2.3.4 FAKE_MY=1.2.3.4 run);   chk "같은 IP → 성공" bash -c '[[ "$1" == 성공*"1.2.3.4"* ]]' _ "$O"
O=$(FAKE_DNS=1.2.3.4 FAKE_MY="" run);        chk "공인 IP 를 모르면(오프라인) 풀리기만 해도 성공" bash -c '[[ "$1" == 성공* ]]' _ "$O"
O=$(TLS_MODE=internal FAKE_DNS="" run);      chk "TLS_MODE=internal 이면 점검 안 함" test -z "$O"
chk "doctor 는 link 채널 case 안에 블록을 둔다(link 아닐 때 안 돈다)" bash -c "awk '/\\*\" link \"\\*\\)/{a=NR} />>> dns-apex-check/{b=NR} /^  esac/{e=NR} END{exit !(a&&b>a&&e>b)}' '$DOC'"
chk "사전 점검: link 채널일 때 도메인 자체 A 레코드 문구" grep -q '@ A 레코드가 꼭 필요' "$PRE"
chk "사전 점검: --skip-dns 에서는 점검 건너뜀(기존 규약 유지)" grep -q 'SKIP_DNS:-0}" = 1 \]; then warn "DNS 점검 건너뜀' "$PRE"
# 사전 점검 문구를 가짜 환경으로 실행(블록만)
sed -n '/^  for h in \$hosts; do/,/^  done/p' "$PRE" > "$T/pre.sh"
prun(){ ( PATH="$T/bin:$PATH"; DOMAIN=example.org PORTAL_HOST=portal.example.org my=1.2.3.4; warn(){ echo "경고: $*"; }; pass(){ echo "성공: $*"; }; hosts="$DOMAIN"; . "$T/pre.sh" ) 2>&1; }
O=$(ONBOARD_CHANNELS="link print" FAKE_DNS="" prun); chk "link 채널 + @ 없음 → 경고에 @ 안내" bash -c '[[ "$1" == *"@ A 레코드가 꼭 필요"* ]]' _ "$O"
O=$(ONBOARD_CHANNELS="print" FAKE_DNS="" prun);      chk "link 채널 아니면 기존 경고 그대로(@ 안내 없음)" bash -c '[[ "$1" == 경고*"아직 풀리지 않습니다"* && "$1" != *"@ A 레코드가 꼭"* ]]' _ "$O"
finish
