#!/usr/bin/env bash
# SSH 포트 변경 CLI(@@PFX@@-ssh-port) 시험 — 가짜 root·가짜 systemctl/sshd/ss/systemd-run/firewall(호출 기록)만 쓴다. 운영 경로·실제 sshd·ufw 는 건드리지 않는다.
# 입력은 kit/tests/fixtures/fx/ssh-units.txt·sshd-T.txt(실제 VM 출력 사본)를 고정 입력으로 쓴다.
# 실행: bash kit/tests/admin_ssh_port_test.sh
set -uo pipefail
source "$(dirname "$0")/admin_fake_lib.sh"
build_render "$T/r"; new_root "$T/r" "$T/fr"
TOOL="$FR/usr/local/sbin/tst-ssh-port"; CL="$FR/calls.log"; FK="$FR/fake"; FX="$H/kit/tests/fixtures/fx"
SITE="$FR/etc/tst/site.env"; SD="$FR/etc/ssh/sshd_config.d"; SOCKD="$FR/etc/systemd/system/ssh.socket.d/tst-port.conf"; SSHDI="$SD/20-tst-port.conf"; STATE="$FR/var/lib/tst/ssh-port/state.json"
mkdir -p "$FK" "$SD" "$FR/etc/systemd/system" "$FR/var/lib/tst"
sed -E -e "s#/(opt|srv|run|etc)/tst#$FR/\1/tst#g" -e "s#/usr/local/sbin/tst#$FR/usr/local/sbin/tst#g" -e "s#\"/var/lib/tst#\"$FR/var/lib/tst#g" \
  -e "s#\"/etc/(ssh|systemd)#\"$FR/etc/\1#g" -e "s#\"/usr/s?bin/([a-z-]+)\"#\"$FR/bin/\1\"#g" -e 's/if os\.geteuid\(\) != 0:/if False:/' \
  -e 's/WAIT_TRIES, WAIT_DELAY = 10, 0\.5/WAIT_TRIES, WAIT_DELAY = 2, 0/' "$R/host/sbin/tst-ssh-port" > "$TOOL"
chmod +x "$TOOL"
mk(){ sed -e "s#@FR@#$FR#g" -e 's#^LOGL_PLACEHOLDER#printf "%s\\n" "$(basename "$0") $*" >> '"$FR"'/calls.log#' > "$1"; chmod +x "$1"; }
sed -n '/^# \/usr\/lib/,$p' "$FX/ssh-units.txt" > "$FK/socket-unit.txt"; cp "$FX/sshd-T.txt" "$FK/sshd-T.txt"
# 가짜 sshd: -t 는 플래그로 실패시킴, -T 는 fx 사본(설정에 Port 가 없을 때) 또는 설정 파일의 Port 줄을 돌려준다
mk "$FR/bin/sshd" <<'EOF'
#!/bin/bash
LOGL_PLACEHOLDER
case "$1" in
  -t) [ -e @FR@/fake/sshd_t_fail ] && { echo "bad config" >&2; exit 255; }; exit 0;;
  -T) p=$(grep -rhiE '^[[:space:]]*Port[[:space:]]+[0-9]+' @FR@/etc/ssh/sshd_config.d | awk '{print $2}' | sort -un)
      if [ -z "$p" ]; then cat @FR@/fake/sshd-T.txt; else for x in $p; do echo "port $x"; done; fi;;
esac
exit 0
EOF
# 가짜 systemctl: 소켓 활성화 여부·타이머·드롭인을 반영한 cat·재시작 뒤 듣는 포트 갱신
mk "$FR/bin/systemctl" <<'EOF'
#!/bin/bash
LOGL_PLACEHOLDER
FK=@FR@/fake; DI=@FR@/etc/systemd/system/ssh.socket.d/tst-port.conf
cat_unit(){ cat $FK/socket-unit.txt; [ -f $DI ] && { echo "# $DI"; cat $DI; }; }
case "$*" in
  "is-active ssh.socket") [ -e $FK/nosocket ] && { echo inactive; exit 3; }; echo active;;
  "is-active --quiet tst-ssh-port-rollback.timer") [ -e $FK/timer ];;
  "stop tst-ssh-port-rollback.timer") rm -f $FK/timer;;
  "cat ssh.socket") cat_unit;;
  "restart ssh.socket"|"reload ssh")
    [ "$*" = "reload ssh" ] && [ -e $FK/fail_reload ] && exit 1
    [ -e $FK/noreload ] && exit 0
    if [ -e $FK/nosocket ]; then @FR@/bin/sshd -T | awk '$1=="port"{print $2}' > $FK/listen
    else cat_unit | awk '/^ListenStream=/{v=substr($0,14); if(v=="")n=0; else {a[++n]=v}} END{for(i=1;i<=n;i++){x=a[i]; sub(/.*:/,"",x); print x}}' | sort -un > $FK/listen; fi;;
esac
exit 0
EOF
mk "$FR/bin/ss" <<'EOF'
#!/bin/bash
LOGL_PLACEHOLDER
[ "$1" = -ltnH ] || exit 1
{ cat @FR@/fake/listen @FR@/fake/other 2>/dev/null; } | while read -r p; do [ -n "$p" ] && echo "LISTEN 0 4096 0.0.0.0:$p 0.0.0.0:*"; done
exit 0
EOF
mk "$FR/bin/systemd-run" <<'EOF'
#!/bin/bash
LOGL_PLACEHOLDER
[ -e @FR@/fake/fail_run ] && exit 1
touch @FR@/fake/timer; exit 0
EOF
mk "$FR/usr/local/sbin/tst-firewall" <<'EOF'
#!/bin/bash
LOGL_PLACEHOLDER
FK=@FR@/fake
case "$1" in
  status) if [ -e $FK/fw_active ]; then echo "Status: active"; [ -e $FK/fw_pending ] && echo "롤백 대기 중: x" || echo "롤백 타이머 없음"; else echo "Status: inactive"; echo "롤백 타이머 없음"; fi;;
  apply) [ -e $FK/fw_fail ] && exit 1; touch $FK/fw_pending; echo "ports=$(@FR@/bin/sshd -T | awk '$1=="port"{printf "%s ",$2}')" >> @FR@/calls.log;;
  confirm|rollback) rm -f $FK/fw_pending;;
esac
exit 0
EOF

reset(){ # 모든 상태를 처음(기본 우분투: 소켓 활성화·포트 22·방화벽 꺼짐)으로
  rm -rf "${FK:?}"/timer "${FK:?}"/nosocket "${FK:?}"/noreload "${FK:?}"/fail_reload "${FK:?}"/fail_run "${FK:?}"/sshd_t_fail "${FK:?}"/fw_active "${FK:?}"/fw_pending "${FK:?}"/fw_fail "${FK:?}"/other \
    "${FR:?}/etc/systemd/system/ssh.socket.d" "${FR:?}/var/lib/tst/ssh-port" "${SD:?}"/*
  : > "$CL"; echo 22 > "$FK/listen"; : > "$SD/10-tst.conf"; echo "# 시험용 드롭인" > "$SD/60-cloudimg-settings.conf"
  printf 'DOMAIN=example.org\nSSH_PORT=22\nADMIN_WEB_PORT=8433\nADMIN_LOCAL_PORT=8444\nADMIN_LAN_ADDR=192.168.0.10:8443\nSMB_TRANSPORTS=quic:1443\nSECRET_X=abc def\n' > "$SITE"; chmod 644 "$SITE"
}
snap(){ (cd "$FR/etc" && find . | sort && find . -type f -exec md5sum {} + | sort) | md5sum | cut -d' ' -f1; }   # etc 트리 지문(디렉터리·파일 내용)
tool(){ "$TOOL" "$@" > "$FR/out" 2>&1; RC=$?; }
nochange(){ [ "$(grep -cE 'restart|reload|daemon-reload|systemd-run|firewall (apply|confirm|rollback)' "$CL")" = 0 ] && [ ! -e "$STATE" ] && [ "$(snap)" = "$BASE" ]; }
dual_sock=$'# tst-ssh-port 가 만든 파일 — 직접 고치지 마세요(ssh-port rollback 이 지웁니다)\n[Socket]\nListenStream=\nListenStream=0.0.0.0:22\nListenStream=0.0.0.0:2222\nListenStream=[::]:22\nListenStream=[::]:2222'
reset; BASE=$(snap)

echo "== plan: 거부 표(변경 0건)"
for c in "22|현재 SSH 포트와 같" "80|킷의 서비스" "443|킷의 서비스" "1443|킷의 서비스" "2022|킷의 서비스" "8433|킷의 서비스" "8444|킷의 서비스" "8443|흔히 쓰는" "5432|흔히 쓰는" "1000|1024" "70000|1024" "40000|임시 포트" "0|숫자" "abc|숫자" '$(id)|숫자' '2222;touch x|숫자' "-1|숫자" "02222|숫자"; do
  a=${c%%|*}; m=${c#*|}; reset; BASE=$(snap)
  tool plan "$a"
  chk "plan '$a' 거부(rc 2, '$m')·변경 0건" bash -c "[ $RC = 2 ] && grep -q -- '$m' '$FR/out'"; chk "  └ 아무것도 바뀌지 않음" nochange
done
reset; BASE=$(snap); tool plan; chk "PORT 없는 plan 은 사용법(rc 2)" bash -c "[ $RC = 2 ]"
reset; BASE=$(snap); echo 2201 > "$FK/other"; tool plan 2201; chk "다른 리스너(ss) 가 쓰는 포트 거부" bash -c "[ $RC = 2 ] && grep -q '다른 프로그램' '$FR/out'"; chk "  └ 변경 0건" nochange
reset; echo "Port 2200" > "$SD/30-x.conf"; BASE=$(snap); tool plan 2222; chk "다른 파일의 Port 지시어(설정≠소켓) 거부" bash -c "[ $RC = 2 ] && grep -q '일치하지 않' '$FR/out'"; chk "  └ 변경 0건" nochange
reset; BASE=$(snap); touch "$FK/fw_active" "$FK/fw_pending"; tool plan 2222; chk "방화벽 확정 대기 중이면 거부" bash -c "[ $RC = 2 ] && grep -q '확정 대기' '$FR/out'"
reset; BASE=$(snap); mv "$FR/usr/local/sbin/tst-firewall" "$FR/usr/local/sbin/tst-firewall.bak"; tool plan 2222; chk "방화벽 도구가 없으면 거부" bash -c "[ $RC = 2 ] && grep -q '방화벽 도구' '$FR/out'"; mv "$FR/usr/local/sbin/tst-firewall.bak" "$FR/usr/local/sbin/tst-firewall"
reset; BASE=$(snap); tool plan 2222; chk "plan 2222 통과(rc 0)" bash -c "[ $RC = 0 ] && grep -q 'ListenStream' '$FR/out'"; chk "  └ 변경 0건" nochange
tool plan 2222 --json; chk "plan --json 은 JSON(ok=true)" python3 -c "import json,sys; d=json.load(open('$FR/out')); sys.exit(0 if d['ok'] and d['port']==2222 and d['socket_activation'] else 1)"
tool apply 2222 --timeout 10; chk "--timeout 범위 밖(30 미만) 거부(rc 2)" bash -c "[ $RC = 2 ]"
tool apply 2222 --timeout 901; chk "--timeout 범위 밖(900 초과) 거부(rc 2)" bash -c "[ $RC = 2 ]"
tool apply 2222 --bogus; chk "알 수 없는 인자 거부(rc 2)" bash -c "[ $RC = 2 ]"; chk "  └ 변경 0건" nochange

echo "== status"
reset; tool status --json; chk "status --json: 22·소켓 활성화·방화벽 inactive·일치" python3 -c "
import json,sys; d=json.load(open('$FR/out'))
sys.exit(0 if d['listening_ports']==[22] and d['sshd_ports']==[22] and d['socket_activation'] and d['site_env_ssh_port']==22 and d['firewall']=='inactive' and d['pending'] is None and d['consistent'] else 1)"
tool status; chk "status 텍스트에 ListenStream 표시" grep -q '0.0.0.0:22' "$FR/out"

echo "== apply(소켓 활성화·방화벽 꺼짐)"
reset; BASE=$(snap); tool apply 2222
chk "apply rc 0" bash -c "[ $RC = 0 ]"
chk "소켓 드롭인 = 초기화 + 옛·새 포트(IPv4·IPv6)" bash -c "[ \"\$(cat '$SOCKD')\" = \"\$(cat <<'EOF'
$dual_sock
EOF
)\" ]"
chk "sshd 드롭인 = Port 22 · Port 2222" bash -c "[ \"\$(grep -E '^Port' '$SSHDI' | tr '\n' ' ')\" = 'Port 22 Port 2222 ' ]"
chk "sshd -t 로 검증" grep -q '^sshd -t' "$CL"
chk "타이머: --on-active=120s·--unit·rollback --auto" bash -c "grep -E '^systemd-run' '$CL' | grep -q -- '--on-active=120s' && grep -E '^systemd-run' '$CL' | grep -q -- '--unit=tst-ssh-port-rollback' && grep -E '^systemd-run' '$CL' | grep -q 'tst-ssh-port rollback --auto'"
chk "daemon-reload·restart ssh.socket·reload ssh" bash -c "grep -q '^systemctl daemon-reload' '$CL' && grep -q '^systemctl restart ssh.socket' '$CL' && grep -q '^systemctl reload ssh' '$CL'"
chk "방화벽 미적용 상태 — firewall apply 호출 없음" bash -c "[ \"\$(grep -c '^tst-firewall apply' '$CL')\" = 0 ]"
chk "옛·새 둘 다 듣는다(가짜 ss)" bash -c "[ \"\$(tr '\n' ' ' < '$FK/listen')\" = '22 2222 ' ]"
chk "confirm 전에는 SSH_PORT 불변(22)" bash -c "[ \"\$(sed -n 's/^SSH_PORT=//p' '$SITE')\" = 22 ]"
chk "상태 파일 root 0600·phase=applied" bash -c "[ \"\$(stat -c %a '$STATE')\" = 600 ] && grep -q '\"phase\": \"applied\"' '$STATE'"
chk "안내에 confirm 명령" grep -q 'tst-ssh-port confirm' "$FR/out"
tool status --json; chk "status: 진행 중(applied)·남은 시간·불일치" python3 -c "
import json,sys; d=json.load(open('$FR/out')); p=d['pending']
sys.exit(0 if p and p['phase']=='applied' and p['new_port']==2222 and 0<p['remaining_seconds']<=120 and not d['consistent'] and d['listening_ports']==[22,2222] else 1)"
SNAP_MID=$(snap); : > "$CL"; tool apply 3333; chk "진행 중 apply 중복 거부(rc 2)·변경 없음" bash -c "[ $RC = 2 ] && grep -q '이미 진행' '$FR/out' && [ \"\$(grep -c 'systemd-run' '$CL')\" = 0 ] && [ '$(snap)' = '$SNAP_MID' ]"
# 락: 다른 프로세스가 락을 쥐고 있으면 거부
python3 -c "
import fcntl,os,time
fd=os.open('$FR/run/tst-ssh-port.lock',os.O_RDWR|os.O_CREAT); fcntl.flock(fd,fcntl.LOCK_EX); open('$FK/lockheld','w').close(); time.sleep(4)" & LP=$!
for i in 1 2 3 4 5 6 7 8 9 10; do [ -e "$FK/lockheld" ] && break; sleep 0.3; done
tool confirm; chk "락을 쥔 다른 작업이 있으면 거부(rc 2)" bash -c "[ $RC = 2 ] && grep -q '진행 중입니다' '$FR/out'"; wait $LP; rm -f "$FK/lockheld"

echo "== confirm"
tool confirm
chk "confirm rc 0" bash -c "[ $RC = 0 ]"
chk "소켓 드롭인 = 새 포트만" bash -c "grep -q 'ListenStream=0.0.0.0:2222' '$SOCKD' && grep -q 'ListenStream=\[::\]:2222' '$SOCKD' && ! grep -qE 'ListenStream=.*:22\$' '$SOCKD'"
chk "sshd 드롭인 = Port 2222 만" bash -c "[ \"\$(grep -E '^Port' '$SSHDI' | tr '\n' ' ')\" = 'Port 2222 ' ]"
chk "듣는 포트 = 2222 만(옛 포트 닫힘)" bash -c "[ \"\$(tr '\n' ' ' < '$FK/listen')\" = '2222 ' ]"
chk "site.env SSH_PORT=2222·다른 줄 보존·0644" bash -c "[ \"\$(sed -n 's/^SSH_PORT=//p' '$SITE')\" = 2222 ] && grep -q '^SECRET_X=abc def' '$SITE' && grep -q '^DOMAIN=example.org' '$SITE' && [ \"\$(stat -c %a '$SITE')\" = 644 ] && [ \"\$(grep -c '^SSH_PORT=' '$SITE')\" = 1 ]"
chk "타이머 취소·상태 파일 정리" bash -c "[ ! -e '$FK/timer' ] && [ ! -e '$STATE' ] && grep -q 'stop tst-ssh-port-rollback.timer' '$CL'"
tool status --json; chk "확정 뒤 status: 2222·일치·진행 없음" python3 -c "
import json,sys; d=json.load(open('$FR/out')); sys.exit(0 if d['listening_ports']==[2222] and d['site_env_ssh_port']==2222 and d['pending'] is None and d['consistent'] else 1)"
tool confirm; chk "확정할 변경이 없으면 confirm rc 1" bash -c "[ $RC = 1 ]"
tool rollback; chk "확정 뒤 rollback 은 할 일 없음(rc 0)" bash -c "[ $RC = 0 ] && grep -q '할 일 없음' '$FR/out'"
tool plan 22; chk "2222 → 22 로 되돌리는 plan 통과(드롭인이 있어도)" bash -c "[ $RC = 0 ]"

echo "== rollback"
reset; BASE=$(snap); tool apply 2222; : > "$CL"; tool rollback
chk "rollback rc 0·etc 트리 원상(diff 0)" bash -c "[ $RC = 0 ] && [ '$(snap)' = '$BASE' ]"
chk "듣는 포트 22 로 복귀·타이머 취소·상태 정리" bash -c "[ \"\$(tr '\n' ' ' < '$FK/listen')\" = '22 ' ] && [ ! -e '$FK/timer' ] && [ ! -e '$STATE' ]"
chk "복원 뒤 재시작(daemon-reload·restart ssh.socket·reload ssh)" bash -c "grep -q '^systemctl daemon-reload' '$CL' && grep -q '^systemctl restart ssh.socket' '$CL' && grep -q '^systemctl reload ssh' '$CL'"
tool rollback; chk "rollback 멱등(진행 없음 → 할 일 없음 rc 0)" bash -c "[ $RC = 0 ] && grep -q '할 일 없음' '$FR/out'"
reset; echo "# 옛 내용" > "$SSHDI"; BASE=$(snap); tool apply 2222; tool rollback; chk "기존에 있던 sshd 드롭인도 원래 내용으로 복원" bash -c "[ '$(snap)' = '$BASE' ] && grep -q '옛 내용' '$SSHDI'"

echo "== 자동 롤백 경로"
reset; BASE=$(snap); tool apply 2222; tool rollback --auto
chk "rollback --auto: 원상·'자동 되돌리기'" bash -c "[ $RC = 0 ] && [ '$(snap)' = '$BASE' ] && grep -q '자동 되돌리기' '$FR/out'"
tool confirm; chk "자동 롤백 뒤 confirm 은 rc 1(확정할 변경 없음)·SSH_PORT 불변" bash -c "[ $RC = 1 ] && [ \"\$(sed -n 's/^SSH_PORT=//p' '$SITE')\" = 22 ] && [ '$(snap)' = '$BASE' ]"

echo "== 소켓 활성화가 아닌 경우"
reset; touch "$FK/nosocket"; BASE=$(snap); tool plan 2222; chk "plan(비소켓): sshd 드롭인만" bash -c "[ $RC = 0 ] && ! grep -q 'ssh.socket.d' '$FR/out' && grep -q 'Port 22, Port 2222' '$FR/out'"
tool apply 2222; chk "apply rc 0·소켓 드롭인 없음·sshd 드롭인 Port 둘" bash -c "[ $RC = 0 ] && [ ! -e '$SOCKD' ] && [ \"\$(grep -E '^Port' '$SSHDI' | tr '\n' ' ')\" = 'Port 22 Port 2222 ' ]"
chk "ssh.socket 은 재시작하지 않고 reload ssh 만" bash -c "[ \"\$(grep -c '^systemctl restart ssh.socket' '$CL')\" = 0 ] && grep -q '^systemctl reload ssh' '$CL' && [ \"\$(tr '\n' ' ' < '$FK/listen')\" = '22 2222 ' ]"
tool confirm; chk "confirm: Port 2222 만·SSH_PORT=2222" bash -c "[ $RC = 0 ] && [ \"\$(grep -E '^Port' '$SSHDI' | tr '\n' ' ')\" = 'Port 2222 ' ] && [ \"\$(sed -n 's/^SSH_PORT=//p' '$SITE')\" = 2222 ] && [ \"\$(tr '\n' ' ' < '$FK/listen')\" = '2222 ' ]"
reset; touch "$FK/nosocket"; BASE=$(snap); tool apply 2222; tool rollback; chk "비소켓 rollback 원상(diff 0)" bash -c "[ '$(snap)' = '$BASE' ]"

echo "== 실패 → 완전 원복"
reset; BASE=$(snap); touch "$FK/sshd_t_fail"; tool apply 2222
chk "sshd -t 실패: rc 1·etc 원상·타이머·상태 정리" bash -c "[ $RC = 1 ] && [ '$(snap)' = '$BASE' ] && [ ! -e '$FK/timer' ] && [ ! -e '$STATE' ] && grep -q 'bad config\|sshd -t' '$FR/out'"
chk "  └ 방화벽 호출 없음" bash -c "[ \"\$(grep -c 'firewall apply' '$CL')\" = 0 ]"
reset; BASE=$(snap); touch "$FK/sshd_t_fail" "$FK/nosocket"; tool apply 2222; chk "sshd -t 실패(비소켓)도 원상" bash -c "[ $RC = 1 ] && [ '$(snap)' = '$BASE' ]"
reset; BASE=$(snap); touch "$FK/noreload"; tool apply 2222
chk "새 포트가 안 들리면(가짜 ss) rc 1·원복" bash -c "[ $RC = 1 ] && [ '$(snap)' = '$BASE' ] && [ ! -e '$STATE' ] && [ ! -e '$FK/timer' ] && grep -q '듣고 있지 않' '$FR/out'"
reset; BASE=$(snap); touch "$FK/fail_reload"; tool apply 2222; chk "reload 실패 시 rc 1·원복" bash -c "[ $RC = 1 ] && [ '$(snap)' = '$BASE' ]"
reset; BASE=$(snap); touch "$FK/fail_run"; tool apply 2222; chk "타이머 예약 실패 시 rc 1·아무것도 바뀌지 않음(재시작 전 중단)" bash -c "[ $RC = 1 ] && [ '$(snap)' = '$BASE' ] && [ ! -e '$STATE' ]"
chk "  └ 타이머 실패 때 설정 변경 전이라 restart 는 원복 때 1회뿐" bash -c "[ \"\$(grep -c '^systemctl restart ssh.socket' '$CL')\" -le 1 ]"
reset; tool apply 2222; echo 22 > "$FK/other"; : > "$FK/listen"; tool confirm
chk "confirm 때 새 포트가 안 들리면 rc 1·옛 포트를 닫지 않음·SSH_PORT 불변" bash -c "[ $RC = 1 ] && [ \"\$(sed -n 's/^SSH_PORT=//p' '$SITE')\" = 22 ] && grep -q 'Port 22' '$SSHDI' && grep -q 'ListenStream=0.0.0.0:22\$' '$SOCKD' && [ -e '$STATE' ]"
chk "  └ 타이머는 그대로(곧 자동 롤백)" bash -c "[ -e '$FK/timer' ]"

echo "== 방화벽 분기"
reset; BASE=$(snap); touch "$FK/fw_active"; tool apply 2222
chk "방화벽 적용 상태: firewall apply --timeout 180(=120+60)·새 포트가 sshd -T 에 보임" bash -c "[ $RC = 0 ] && grep -q '^tst-firewall apply --timeout 180' '$CL' && grep -q '^ports=22 2222' '$CL'"
chk "  └ 직접 ufw·iptables 호출 없음" bash -c "! grep -qE '^(ufw|iptables)' '$CL'"
: > "$CL"; tool confirm
chk "confirm: firewall confirm → apply --timeout 60 → confirm(옛 포트 닫힘: ports=2222)" bash -c "[ $RC = 0 ] && [ \"\$(grep -E '^tst-firewall (confirm|apply)' '$CL' | tr '\n' '|')\" = 'tst-firewall confirm|tst-firewall apply --timeout 60|tst-firewall confirm|' ] && grep -q '^ports=2222 \$' '$CL'"
reset; BASE=$(snap); touch "$FK/fw_active"; tool apply 2222; : > "$CL"; tool rollback
chk "방화벽 적용 상태 rollback: firewall rollback 호출·원상" bash -c "[ $RC = 0 ] && grep -q '^tst-firewall rollback' '$CL' && [ '$(snap)' = '$BASE' ]"
reset; BASE=$(snap); touch "$FK/fw_active" "$FK/fw_fail"; tool apply 2222
chk "firewall apply 실패: rc 1·firewall rollback·원상" bash -c "[ $RC = 1 ] && grep -q '^tst-firewall rollback' '$CL' && [ '$(snap)' = '$BASE' ] && [ ! -e '$STATE' ]"
reset; touch "$FK/fw_active"; tool apply 2222; touch "$FK/fw_fail"; tool confirm
chk "confirm 때 방화벽 재적용 실패는 경고만(SSH 변경은 확정·rc 0)" bash -c "[ $RC = 0 ] && grep -q '경고' '$FR/out' && [ \"\$(sed -n 's/^SSH_PORT=//p' '$SITE')\" = 2222 ] && [ ! -e '$STATE' ]"

echo "== 서버 전체 접속 지역(geo) 연동: 확정 뒤 규칙 재생성 호출"
mk "$FR/usr/local/sbin/tst-geo" <<'EOF'
#!/bin/bash
LOGL_PLACEHOLDER
[ -e @FR@/fake/geo_fail ] && exit 1
exit 0
EOF
reset; echo 'GEO_SERVER_MODE=kr' >> "$SITE"; tool apply 2222; : > "$CL"; tool confirm
chk "geo 서버 모드 켜짐: confirm 성공 뒤 tst-geo apply server 호출(확정 이후)" bash -c "[ $RC = 0 ] && grep -qx 'tst-geo apply server' '$CL' && [ ! -e '$STATE' ] && [ \"\$(sed -n 's/^SSH_PORT=//p' '$SITE')\" = 2222 ]"
reset; tool apply 2222; : > "$CL"; tool confirm; chk "geo 서버 모드 world(기본): geo 를 부르지 않음" bash -c "[ $RC = 0 ] && ! grep -q '^tst-geo' '$CL'"
reset; echo 'GEO_SERVER_MODE=kr' >> "$SITE"; touch "$FK/geo_fail"; tool apply 2222; tool confirm
chk "geo 재생성 실패는 경고만: ssh-port confirm rc 0·SSH_PORT 확정" bash -c "[ $RC = 0 ] && grep -q 'geo apply server' '$FR/out' && [ \"\$(sed -n 's/^SSH_PORT=//p' '$SITE')\" = 2222 ]"
reset; echo 'GEO_SERVER_MODE=kr' >> "$SITE"; tool apply 2222; : > "$CL"; tool rollback; chk "rollback 은 geo 를 부르지 않음(포트가 바뀌지 않았다)" bash -c "! grep -q '^tst-geo' '$CL'"

echo "== geo 서버 확정 대기와의 대칭 거부(M6)·reset-failed(M4)"
reset; mkdir -p "$FR/var/lib/tst/geo-server"; echo '{"mode": "kr"}' > "$FR/var/lib/tst/geo-server/pending.json"; BASE=$(snap)
tool apply 2222; chk "geo server 확정 대기 중이면 ssh-port apply 거부(rc 2)" bash -c "[ $RC = 2 ] && grep -q 'geo' '$FR/out' && [ '$(snap)' = '$BASE' ]"
tool plan 2222; chk "  └ plan 도 같은 거부" bash -c "[ $RC = 2 ] && grep -q 'geo' '$FR/out'"
rm -rf "$FR/var/lib/tst/geo-server"
reset; : > "$CL"; tool apply 2222; chk "apply: systemctl reset-failed(.service·.timer)가 systemd-run 보다 먼저" python3 - "$CL" <<'PY'
import sys
L = open(sys.argv[1]).read().splitlines()
i = next(n for n, l in enumerate(L) if l.startswith("systemctl reset-failed") and "tst-ssh-port-rollback.service" in l and "tst-ssh-port-rollback.timer" in l)
assert i < next(n for n, l in enumerate(L) if l.startswith("systemd-run")), L
PY
reset; tool apply 2222; mkdir -p "$FR/var/lib/tst/geo-server"; echo '{}' > "$FR/var/lib/tst/geo-server/pending.json"; tool confirm; chk "geo server 확정 대기 중이면 ssh-port confirm 도 거부(rc 2·상태 유지)" bash -c "[ $RC = 2 ] && [ -e '$STATE' ]"; rm -rf "$FR/var/lib/tst/geo-server"
reset; : > "$CL"; tool apply 2222; chk "ssh-port: systemd-run 에 --timer-property=AccuracySec=1s" bash -c "grep '^systemd-run' '$CL' | grep -q -- '--timer-property=AccuracySec=1s'"
chk "firewall 도구: systemd-run 에 --timer-property=AccuracySec=1s(소스 확인 — 가짜 실행 시험 없음)" grep -q 'timer-property=AccuracySec=1s' "$H/kit/tree/host/sbin/@@PFX@@-firewall"
chk "firewall 도구도 타이머 전에 reset-failed" grep -q 'reset-failed' "$H/kit/tree/host/sbin/@@PFX@@-firewall"

echo "== 비밀·기타"
reset; tool apply 2222; chk "상태 파일에 site.env 비밀(SECRET_X)을 담지 않음" bash -c "! grep -q 'abc def' '$STATE'"
chk "도구 소스에 시험 훅 환경변수 없음(조직 이름 검사는 check-release 가 한다)" bash -c "! grep -q 'os.environ' '$H/kit/tree/host/sbin/@@PFX@@-ssh-port'"
finish
