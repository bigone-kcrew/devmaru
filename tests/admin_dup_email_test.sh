#!/usr/bin/env bash
# 이메일 중복 등록 차단 시험 — member-add 가 이미 등록된 이메일(대소문자 무시)을 거부하고, 다른 이메일은 통과시킨다. 거부는 아무것도 만들기 전에 일어난다.
# 실행: bash kit/tests/admin_dup_email_test.sh
set -uo pipefail
source "$(dirname "$0")/admin_fake_lib.sh"
build_render "$T/r"
new_root "$T/r" "$T/fr"; S="$FR/opt/tst/scripts"
fakeify host/scripts/tst-member-add "$S/tst-member-add"; cp "$R/host/scripts/tst-reserved-ids" "$S/"; : > "$FR/etc/tst/site.env"
for n in user-add agent-config-link member-storage-provision paseo-pair-create paseo-pair-qr-create onboarding-create; do printf '#!/bin/bash\necho "%s $*" >> "$FR_LOG"\nexit 0\n' "$n" > "$S/tst-$n"; chmod +x "$S/tst-$n"; done
printf '#!/bin/bash\nexit 0\n' > "$FR/usr/local/sbin/tst-onboard-deliver"; chmod +x "$FR/usr/local/sbin/tst-onboard-deliver"
add(){ bash "$S/tst-member-add" "$1" --email "$2" >"$T/out" 2>&1 3>/dev/null; }
M="$FR/opt/tst/config/members"
add alice Alice@Example.org; chk "첫 등록 통과(메타 생성)" [ -e "$M/alice.json" ]
add bob bob@example.org;     chk "다른 이메일은 통과" [ -e "$M/bob.json" ]
rm -f "$FR/calls.log"; add carol alice@example.org; rc=$?
chk "같은 이메일은 거부(비0·메시지에 기존 회원 ID)" bash -c "[ $rc != 0 ] && grep -q '이미 등록된 이메일' '$T/out' && grep -q 'alice' '$T/out'"
chk "거부는 아무것도 만들기 전(하위 도구 호출 0건·메타 파일 없음)" bash -c "[ ! -e '$FR/calls.log' ] && [ ! -e '$M/carol.json' ]"
add dora ALICE@example.ORG; rc=$?; chk "대소문자만 다른 이메일도 거부" bash -c "[ $rc != 0 ] && [ ! -e '$M/dora.json' ]"
add erin 'alice@example.org.evil.com'; chk "접미어만 같은 다른 주소는 통과" [ -e "$M/erin.json" ]
printf '{not json' > "$M/broken.json"; add frank frank@example.org; chk "깨진 메타 파일이 있어도 등록은 계속됨" [ -e "$M/frank.json" ]
add alice other@example.org; chk "같은 ID 의 재등록은 중복 검사에 걸리지 않음(자기 자신 제외 — 기존 동작은 그대로)" bash -c "! grep -q '이미 등록된 이메일' '$T/out'"
finish
