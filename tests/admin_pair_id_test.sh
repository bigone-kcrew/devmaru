#!/usr/bin/env bash
# T0.5 paseo-pair-create ID 검증 시험 — 형식이 맞지 않는 ID(경로 조작·개행·옵션 주입 등)는 docker·파일 접근 전에 거부, 정상 ID 는 기존대로 동작.
# 실행: bash kit/tests/admin_pair_id_test.sh   (가짜 root·가짜 docker)
set -uo pipefail
source "$(dirname "$0")/admin_fake_lib.sh"
build_render "$T/r"; new_root "$T/r" "$T/fr"
P="$FR/opt/tst/scripts/tst-paseo-pair-create"; fakeify host/scripts/tst-paseo-pair-create "$P"
run(){ rm -rf "$FR/docker.log" "$FR/srv/tst/onboarding"; bash "$P" "$@" >"$T/out" 2>&1; RC=$?; }
untouched(){ [ ! -e "$FR/docker.log" ] && [ -z "$(ls -A "$FR/srv/tst/onboarding" 2>/dev/null)" ] && [ ! -e "$FR/srv/tst/onboarding" ]; }

echo "== 렌더 결과"
chk "ID 형식 검사 줄이 있다" grep -q '\^\[a-z\]\[a-z0-9_-\]{1,31}\$' "$R/host/scripts/tst-paseo-pair-create"

echo "== 잘못된 ID 거부(비0·메시지·docker 호출 0건·onboarding 폴더 미생성)"
rej(){ run "$2"; chk "$1" bash -c "[ $RC != 0 ] && grep -q 'invalid username' '$T/out'" && chk "  └ 아무 것도 건드리지 않음" untouched; }
rej "경로 조작 ../x" "../x"
rej "경로 조작 a/../../etc" "a/../../etc"
rej "절대 경로" "/etc/passwd"
rej "개행 포함(alice 뒤 개행)" $'alice\n'
rej "개행으로 둘째 줄 주입" $'alice\nbob'
rej "옵션 주입 -rf" "-rf"
rej "옵션 주입 --help" "--help"
rej "공백 포함" "al ice"
rej "세미콜론" "alice;id"
rej "명령 치환" '$(id)'
rej "대문자" "Alice"
rej "숫자로 시작" "1alice"
rej "1자(최소 2자)" "a"
rej "33자(최대 32자)" "a$(printf 'b%.0s' $(seq 32))"
rej "빈 문자열" ""
rej "비ASCII" "앨리스"
rej "백슬래시 포함" "alice\\x00"
run alice bob; chk "인자 2개는 사용법 오류(기존 동작)" bash -c "[ $RC != 0 ] && grep -q Usage '$T/out'"
run; chk "인자 0개는 사용법 오류(기존 동작)" bash -c "[ $RC != 0 ] && grep -q Usage '$T/out'"

echo "== 정상 ID 는 기존대로"
for id in alice bob-2 a_b "ab" "a$(printf 'b%.0s' $(seq 31))"; do
  run "$id"; chk "정상 ID '${id:0:12}'(${#id}자): rc 0·페어링 파일 생성" bash -c "[ $RC = 0 ] && [ -s '$FR/srv/tst/onboarding/$id/pairing-url.txt' ] && grep -q 'docker exec dev-$id' '$FR/docker.log'"
done
echo "== A3(I2): 페어링 파일은 기본 root:root 0600 — n8n 채널일 때만 0640 root:tst"
stub chown 'echo "chown $*" >> "$FR/chown.log"'
pm(){   # <site.env 내용> → 페어링 파일 모드·그룹 소유 지정(chown 기록)을 «모드 그룹» 으로 출력
  rm -f "$FR/chown.log"; printf '%s' "$1" > "$FR/etc/tst/site.env"; run alice
  [ "$RC" = 0 ] || { echo "RC=$RC"; return; }
  echo "$(stat -c %a "$FR/srv/tst/onboarding/alice/pairing-url.txt") $(stat -c %a "$FR/srv/tst/onboarding/alice/pairing.json") $(grep 'pairing-url.txt' "$FR/chown.log" | grep -o 'root:[a-z]*' | head -1)"; }
rm -f "$FR/etc/tst/site.env"; run alice; chk "site.env 가 없어도(채널 설정 없음) 0600 root:root" bash -c "[ \$(stat -c %a '$FR/srv/tst/onboarding/alice/pairing-url.txt') = 600 ] && [ $RC = 0 ]"
chk "MAIL_MODE=smtp → 600 600 root:root" bash -c "[ \"$(pm $'MAIL_MODE=smtp\n')\" = '600 600 root:root' ]"
chk "ONBOARD_CHANNELS='screen smtp' → 600 root:root" bash -c "[ \"$(pm $'ONBOARD_CHANNELS=\'screen smtp\'\n')\" = '600 600 root:root' ]"
chk "MAIL_MODE=n8n(채널 설정 없음) → 640 root:tst" bash -c "[ \"$(pm $'MAIL_MODE=n8n\n')\" = '640 640 root:tst' ]"
chk "ONBOARD_CHANNELS=\"screen n8n\" → 640 root:tst" bash -c "[ \"$(pm $'ONBOARD_CHANNELS="screen n8n"\n')\" = '640 640 root:tst' ]"
chk "ONBOARD_CHANNELS 가 n8n 을 빼면 MAIL_MODE=n8n 이어도 600 root:root" bash -c "[ \"$(pm $'MAIL_MODE=n8n\nONBOARD_CHANNELS=\'link screen\'\n')\" = '600 600 root:root' ]"
finish
