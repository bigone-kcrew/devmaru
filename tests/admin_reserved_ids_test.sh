#!/usr/bin/env bash
# T0.2 예약 회원 ID 시험 — member-add 가 서비스 호스트 이름·예약어를 거부하고 일반 ID 는 통과시킨다. 목록 파일이 원천(HOST_LABELS·app-sync FIXED_RESERVED)을 빠짐없이 담는지도 본다.
# 실행: bash kit/tests/admin_reserved_ids_test.sh
set -uo pipefail
source "$(dirname "$0")/admin_fake_lib.sh"
build_render "$T/r"; build_render "$T/r2" --portal-label hubx

setup(){  # setup <렌더 폴더> <가짜 root>
  new_root "$1" "$2"; S="$FR/opt/tst/scripts"
  fakeify host/scripts/tst-member-add "$S/tst-member-add"; cp "$R/host/scripts/tst-reserved-ids" "$S/"; : > "$FR/etc/tst/site.env"
  for n in user-add agent-config-link member-storage-provision paseo-pair-create paseo-pair-qr-create onboarding-create; do printf '#!/bin/bash\necho "%s $*" >> "$FR_LOG"\nexit 0\n' "$n" > "$S/tst-$n"; chmod +x "$S/tst-$n"; done
  printf '#!/bin/bash\nexit 0\n' > "$FR/usr/local/sbin/tst-onboard-deliver"; chmod +x "$FR/usr/local/sbin/tst-onboard-deliver"
}
add(){ bash "$S/tst-member-add" "$1" --email "$1@example.org" >"$T/out" 2>&1 3>/dev/null; }

echo "== 목록 파일 내용(원천과 대조)"
IDS="$T/r/host/scripts/tst-reserved-ids"
chk "렌더 결과에 목록 파일이 있다" [ -s "$IDS" ]
chk "한 줄에 하나·소문자 ID 형식·중복 없음" bash -c "! grep -qvE '^[a-z][a-z0-9_-]*$' '$IDS' && [ \"\$(sort '$IDS' | uniq -d | wc -l)\" = 0 ]"
miss=$(python3 -I - "$H" "$IDS" <<'PY'
import re, sys
h, ids = sys.argv[1], set(open(sys.argv[2]).read().split())
src = open(h + "/kit/lib/devmaru_render.py", encoding="utf-8").read()
labels = re.search(r'^HOST_LABELS = "([^"]+)"', src, re.M).group(1).lower().split()
app = open(h + "/kit/tree/host/sbin/@@PFX@@-app-sync", encoding="utf-8").read()
fixed = re.search(r"^FIXED_RESERVED = '([^']+)'", app, re.M).group(1).split()
need = set(labels) | set(fixed) | {"portal", "admin"}
print(" ".join(sorted(need - ids)), len(need))
PY
)
chk "HOST_LABELS·FIXED_RESERVED·portal·admin 이 모두 목록에 있다(빠진 것: ${miss%% *}) 대상 ${miss##* }개" [ -z "${miss% *}" ]

echo "== 기본 렌더(포털 라벨 portal)"
setup "$T/r" "$T/fr"
for id in admin files n8n api mcp skills status uptime cockpit ssh smb portal www root paseo ops; do
  rm -f "$FR/calls.log"; add "$id"; rc=$?
  chk "예약 ID '$id' 거부(비0·메시지·하위 도구 호출 0건·메타 파일 없음)" bash -c "[ $rc != 0 ] && grep -q '예약된 ID' '$T/out' && [ ! -e '$FR/calls.log' ] && [ ! -e '$FR/opt/tst/config/members/$id.json' ] && [ ! -e '$FR/run/tst/member-secrets/$id.password' ]"
done
for id in alice bob-2 administrator adminx my_files; do
  add "$id"; rc=$?
  chk "일반 ID '$id' 통과(rc 0·메타 생성)" bash -c "[ $rc = 0 ] && [ -e '$FR/opt/tst/config/members/$id.json' ]"
done
echo "== 형식 검사는 그대로(예약 검사보다 먼저)"
add "Admin"; rc=$?; chk "대문자 ID 는 기존 형식 오류" bash -c "[ $rc != 0 ] && grep -q 'invalid username' '$T/out'"
echo "== 포털 라벨을 바꾼 설치(hubx)"
setup "$T/r2" "$T/fr2"
add hubx; rc=$?; chk "바꾼 포털 라벨 'hubx' 거부" bash -c "[ $rc != 0 ] && grep -q '예약된 ID' '$T/out'"
add portal; rc=$?; chk "기본 라벨 portal 도 목록에 있어 거부" bash -c "[ $rc != 0 ] && grep -q '예약된 ID' '$T/out'"
echo "== 목록 파일이 없으면 실패 쪽으로(닫힌 채로)"
rm "$S/tst-reserved-ids"; add alice2; rc=$?
chk "목록 없음 → 거부" bash -c "[ $rc != 0 ] && grep -q '예약 ID 목록을 읽을 수 없습니다' '$T/out' && [ ! -e '$FR/opt/tst/config/members/alice2.json' ]"
finish
