#!/usr/bin/env bash
# 방화벽 도구(@@PFX@@-firewall) 가짜 실행 시험 — 실제 스크립트를 가짜 PATH(ufw·iptables·systemctl·systemd-run·docker·sshd·ss·id·logger)와 가짜 root 에서 돌린다.
# 운영 경로·실제 ufw/iptables 는 건드리지 않는다. 가짜 ufw 는 «켜면 after.rules 에 우리 블록이 있을 때 DOCKER-USER 점프·체인이 생기고, reset 은 after.rules 를 기본으로 되돌린다» 를 흉내 낸다(실제 동작은 VM 실측 몫).
# 실행: bash kit/tests/firewall_off_test.sh
set -uo pipefail
source "$(dirname "$0")/admin_fake_lib.sh"
FR="$T/fr"; FK="$FR/fake"; CL="$FR/calls.log"; BIN="$FR/bin"; TOOL="$FR/tst-firewall"; AR="$FR/etc/ufw/after.rules"; ST="$FR/var/lib/tst/firewall"
mkdir -p "$BIN" "$FK" "$FR/etc/ufw" "$FR/etc/default" "$FR/etc/tst"
sed -E -e "s#/etc/#$FR/etc/#g" -e "s#/var/lib/#$FR/var/lib/#g" -e "s#^PFX=@@PFX@@; #PFX=tst; #" -e "s#SELF=/usr/local/sbin/\\\$PFX-firewall#SELF=$TOOL#" -e "s#tar -C / #tar -C $FR #g" -e 's/@@PFX@@/tst/g' \
  "$H/kit/tree/host/sbin/@@PFX@@-firewall" > "$TOOL"; chmod +x "$TOOL"
mk(){ { echo '#!/bin/bash'; echo "FK=$FK; CL=$CL"; echo 'echo "$(basename "$0") $*" >> $CL'; cat; } > "$BIN/$1"; chmod +x "$BIN/$1"; }
mk id <<'EOF2'
[ "$1" = -u ] && echo 0; exit 0
EOF2
for x in logger sshd ss docker; do mk $x <<'EOF2'
exit 0
EOF2
done
mk systemd-run <<'EOF2'
touch $FK/timer
EOF2
mk systemctl <<'EOF2'
case "$*" in
  "is-active --quiet tst-firewall-rollback.timer") [ -e $FK/timer ];;
  stop*) rm -f $FK/timer;;
esac
EOF2
mk ufw <<'EOF2'
AR=$AR_PATH
case "$*" in
  "status"*) [ -e $FK/active ] && echo "Status: active" || echo "Status: inactive";;
  "--force disable") rm -f $FK/active $FK/jump $FK/chain;;
  "--force enable") touch $FK/active; if grep -q '^# BEGIN tst-firewall docker' $AR; then echo 1 > $FK/jump; touch $FK/chain; fi;;
  "--force reset") printf '# 기본 after.rules\n*filter\nCOMMIT\n' > $AR;;
esac; exit 0
EOF2
sed -i "s#^AR=\$AR_PATH#AR=$AR#" "$BIN/ufw"
mk iptables <<'EOF2'
case "$*" in
  "-D DOCKER-USER -j ufw-tst-docker") n=$(cat $FK/jump 2>/dev/null || echo 0); [ "$n" -gt 0 ] || exit 1; echo $((n-1)) > $FK/jump;;
  "-F ufw-tst-docker"|"-X ufw-tst-docker") [ -e $FK/chain ] || exit 1; [ "$1" = -X ] && rm -f $FK/chain;;
  "-S DOCKER-USER") echo "-N DOCKER-USER"; [ "$(cat $FK/jump 2>/dev/null || echo 0)" -gt 0 ] && echo "-A DOCKER-USER -j ufw-tst-docker"; echo "-A DOCKER-USER -j RETURN";;
  "-S ufw-tst-docker") [ -e $FK/chain ];;
esac
EOF2
printf 'DOMAIN=example.org\nSSH_PORT=22\nMODULES=\nADMIN_CIDRS=127.0.0.1/32\n' > "$FR/etc/tst/site.env"
export PATH="$BIN:$PATH"
reset(){ rm -rf "$FK"/* "$FR/var" "$FR/etc/ufw"/*; mkdir -p "$FR/etc/ufw"; : > "$CL"
  printf '# 원래 after.rules\n*filter\nCOMMIT\n' > "$AR"; echo "사용자 규칙" > "$FR/etc/ufw/user.rules"; echo 'IPV6=yes' > "$FR/etc/default/ufw"; }
tool(){ "$TOOL" "$@" > "$FR/out" 2>&1; RC=$?; }
active(){ [ -e "$FK/active" ]; }
blk(){ grep -q '^# BEGIN tst-firewall docker' "$AR"; }
kernel(){ [ -e "$FK/chain" ] || [ "$(cat "$FK/jump" 2>/dev/null || echo 0)" -gt 0 ]; }
called(){ grep -q "$1" "$CL"; }
applied(){ reset; tool apply; tool confirm; : > "$CL"; }

echo "== 기준: apply·confirm 뒤 상태(시험 틀 점검)"
applied; chk "ufw 켜짐·after.rules 블록·커널 점프/체인 있음" bash -c "$(declare -f active blk kernel); FK=$FK AR=$AR; active && blk && kernel"
chk "confirm 이 백업을 지움(rollback 불가 상태)" test ! -e "$ST/backup.tar"
tool rollback; chk "확정 뒤 rollback: «되돌릴 백업이 없습니다» · 아무것도 안 함" bash -c "[ $RC = 0 ] && grep -q '되돌릴 백업이 없습니다' '$FR/out' && ! grep -q 'ufw --force disable' '$CL'"

echo "== off: 확정한 방화벽 끄기"
applied; tool off
chk "rc 0" test "$RC" = 0
chk "ufw --force disable 호출" called 'ufw --force disable'
chk "ufw 꺼짐" bash -c "[ ! -e '$FK/active' ]"
chk "after.rules 의 우리 블록 제거(BEGIN/END 둘 다)" bash -c "! grep -q 'tst-firewall docker' '$AR'"
chk "after.rules 의 다른 내용 보존" grep -q '^\*filter' "$AR"
chk "커널의 DOCKER-USER 점프·ufw-tst-docker 체인 정리" bash -c "$(declare -f kernel); FK=$FK; ! kernel"
chk "점프 제거·체인 비우기·체인 삭제 명령 호출" bash -c "grep -q 'iptables -D DOCKER-USER -j ufw-tst-docker' '$CL' && grep -q 'iptables -F ufw-tst-docker' '$CL' && grep -q 'iptables -X ufw-tst-docker' '$CL'"
chk "DOCKER-USER 체인 자체는 지우거나 비우지 않음" bash -c "! grep -E 'iptables -[FXN] DOCKER-USER' '$CL'"
chk "ufw 규칙 파일(user.rules)은 지우지 않음" grep -q '사용자 규칙' "$FR/etc/ufw/user.rules"
chk "상태 기록(last)에 off" grep -q 'off' "$ST/last"
chk "ufw reset 은 호출하지 않음(규칙 보존)" bash -c "! grep -q 'ufw --force reset' '$CL'"
tool off; chk "두 번째 off: 이미 꺼져 있음 · rc 0 · ufw disable 재호출 없음" bash -c "[ $RC = 0 ] && grep -q '이미 꺼져 있음' '$FR/out' && [ \$(grep -c 'ufw --force disable' '$CL') = 1 ]"
tool apply; chk "off 뒤 apply 로 다시 켜짐(블록 1개·커널 규칙)" bash -c "$(declare -f active blk kernel); FK=$FK AR=$AR; active && blk && kernel && [ \$(grep -c '^# BEGIN tst-firewall docker' '$AR') = 1 ]"

echo "== off: 확정 대기 중이면 거부"
reset; tool apply; : > "$CL"; tool off
chk "rc≠0 · rollback 먼저 안내" bash -c "[ $RC != 0 ] && grep -q '대기 중' '$FR/out' && grep -q 'rollback' '$FR/out'"
chk "아무것도 바꾸지 않음(ufw 켜짐·블록·커널 규칙 유지, disable 호출 없음)" bash -c "$(declare -f active blk kernel); FK=$FK AR=$AR; active && blk && kernel && ! grep -q 'ufw --force disable' '$CL'"
tool rollback; chk "대기 중 rollback 은 그대로 동작(이전 상태 복원: ufw 꺼짐·블록 없음·after.rules 기본)" bash -c "$(declare -f active blk kernel); FK=$FK AR=$AR; ! active && ! blk && ! kernel && grep -q '^\*filter' '$AR' && grep -q 'rollback' '$ST/last' && ! grep -q 'off' '$ST/last'"

echo "== off: 관리자가 ufw disable 로 직접 껐지만 키트 규칙이 남은 경우"
applied; ufw --force disable; touch "$FK/chain"; echo 1 > "$FK/jump"; : > "$CL"
tool off; chk "남은 블록·커널 규칙을 치움 · rc 0" bash -c "$(declare -f blk kernel); FK=$FK AR=$AR; [ $RC = 0 ] && ! blk && ! kernel"
tool status; chk "status: 꺼져 있음(키트 도커 규칙 없음)" grep -q '꺼져 있음(키트 도커 규칙 없음)' "$FR/out"
applied; ufw --force disable; touch "$FK/chain"; echo 1 > "$FK/jump"; tool status
chk "status: ufw 꺼짐인데 키트 규칙 남음 → off 안내" grep -q "tst-firewall off" "$FR/out"

echo "== 사용법·소스"
tool bogus; chk "사용법 문구에 off" grep -q 'rollback|off|status' "$FR/out"
chk "도움말 주석에 off" grep -q '^#   @@PFX@@-firewall off' "$H/kit/tree/host/sbin/@@PFX@@-firewall"
chk "help 스크립트 문구에 off" grep -q 'firewall plan|apply|status|confirm|rollback|off' "$H/kit/tree/host/scripts/@@PFX@@-help"
finish
