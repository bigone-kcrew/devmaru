#!/usr/bin/env bash
# 보안 점검 2026-12-23(B-SECURITY) 회귀 시험 — 회원 SSH 경계(H1)·Caddy 관리 API 소켓(H1)·회원 컨테이너 pids·seccomp(H2).
#   ssh-entry 는 로그인 셸 겸용(SSH 밖이면 bash, SSH 안이면 인자 무시하고 SSH_ORIGINAL_COMMAND 로) — 가짜 sudo 로 실제 실행.
#   sshd 조각·user-add·20 단계·50 단계·dev-container-create 는 렌더 결과 문자열과 잘라낸 조각 실행으로 본다.
# VM 에서만 확인되는 것: 실제 sshd 가 Match 를 받아들이는지(sshd -t), bash 의 ~/.bashrc 우회가 닫히는지, Caddy 가 소켓으로 듣고 reload 가 되는지, seccomp=default 에서 bwrap.
set -uo pipefail
source "$(dirname "$0")/admin_fake_lib.sh"
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
build_render "$W/r" >/dev/null || { echo "렌더 실패"; exit 1; }
R=$W/r; S=$R/host/scripts; K="$(cd "$(dirname "$0")/.." && pwd)"
E=$S/tst-ssh-entry; mkdir -p "$W/bin"; printf '#!/bin/sh\necho "SUDO $*"\n' > "$W/bin/sudo"; chmod +x "$W/bin/sudo"
ent(){ env -i PATH="$W/bin:/usr/bin:/bin" "$@" bash "$E" -c /opt/tst/scripts/tst-ssh-entry 2>&1; }
chk "ssh-entry: 문법" bash -n "$E"
chk "ssh-entry: SSH 밖이면 bash 로(관리자 su)" test "$(env -i PATH=/usr/bin:/bin bash "$E" -c 'echo plain')" = plain
chk "ssh-entry: SSH 안·명령 없음 → member-shell(인자 -c <ForceCommand> 는 무시)" test "$(ent SSH_CONNECTION='1 2 3 4')" = "SUDO -n /opt/tst/scripts/tst-member-shell"
chk "ssh-entry: SSH 명령 → 개발환경 안에서" test "$(ent SSH_CONNECTION='1 2 3 4' SSH_ORIGINAL_COMMAND='id')" = "SUDO -n /opt/tst/scripts/tst-member-shell -c id"
chk "ssh-entry: sftp → member-shell --sftp" test "$(ent SSH_CONNECTION='1 2 3 4' SSH_ORIGINAL_COMMAND=/usr/lib/openssh/sftp-server)" = "SUDO -n /opt/tst/scripts/tst-member-shell --sftp"
D=$R/host/sshd/10-tst.conf
chk "sshd: 회원 Match 에 에이전트·소켓 전달·~/.ssh/rc 금지(관문 구간 안)" bash -c "awk '/^Match Group tst User/,0' '$D' | sed -n '/# >>> MEMBER_SSH_GATE/,/# <<< MEMBER_SSH_GATE/p' > '$W/g.txt' && grep -q 'AllowAgentForwarding no' '$W/g.txt' && grep -q 'AllowStreamLocalForwarding no' '$W/g.txt' && grep -q 'PermitUserRC no' '$W/g.txt'"
# 20 단계가 sshd 조각에 쓰는 sed 를 그대로 잘라 쓴다 — 관문 꺼짐(기본)이면 구간이 통째로 빠져 1.16.0 과 같은 파일
eval "$(grep -m1 '^SSHG=' "$K/stages/20-deploy.sh" | sed 's/; \[ .*//')"
sed "$SSHG" "$D" > "$W/off.conf"
chk "sshd: 관문 꺼짐 → 관문 줄·표시 없음, 마지막 줄 PermitTunnel no(1.16.0 과 같은 꼴)" bash -c "! grep -qE 'MEMBER_SSH_GATE|AllowAgentForwarding|AllowStreamLocalForwarding|PermitUserRC' '$W/off.conf' && [ \"\$(tail -1 '$W/off.conf')\" = '    PermitTunnel no' ] && [ \$(wc -l < '$W/off.conf') = \$((\$(wc -l < '$D') - 6)) ]"
chk "sshd: ForceCommand·TCP 전달 금지 유지" bash -c "grep -q 'ForceCommand /opt/tst/scripts/tst-ssh-entry' '$D' && grep -q 'AllowTcpForwarding no' '$D'"
U=$S/tst-user-add
chk "user-add: 문법 · 새 회원 셸 = ssh-entry 는 site.env MEMBER_SSH_GATE=1 일 때만" bash -c "bash -n '$U' && grep -q \"grep -qx 'MEMBER_SSH_GATE=1' /etc/tst/site.env 2>/dev/null && \[\[ -x /opt/tst/scripts/tst-ssh-entry \]\] && _shell=(--shell /opt/tst/scripts/tst-ssh-entry)\" '$U'"
# 20 단계: 회원 셸 바꾸는 조각을 잘라 가짜 getent·usermod 로
sed -n '/^ENTRY="\$O\/scripts\/\$PFX-ssh-entry"$/,/^done; fi$/p' "$K/stages/20-deploy.sh" > "$W/shell.sh"
cat > "$W/bin/getent" <<'SH'
#!/bin/sh
case "$1 $2" in "group tst") echo "tst:x:1001:adm1,alice,bob,carol,root";; "passwd alice") echo "alice:x:1:1::/h:/bin/bash";; "passwd bob") echo "bob:x:2:2::/h:/usr/sbin/nologin";; "passwd carol") echo "carol:x:3:3::/h:/opt/tst/scripts/tst-ssh-entry";; "passwd adm1") echo "adm1:x:4:4::/h:/bin/bash";; esac
SH
printf '#!/bin/sh\necho "usermod $*" >> "%s/um.log"\n' "$W" > "$W/bin/usermod"; chmod +x "$W/bin/getent" "$W/bin/usermod"
mkdir -p "$W/o/scripts"; touch "$W/o/scripts/tst-ssh-entry"; chmod +x "$W/o/scripts/tst-ssh-entry"
( set -euo pipefail; PATH=$W/bin:$PATH; O=$W/o; PFX=tst; ADMIN_USER=adm1; . "$W/shell.sh" ) >/dev/null 2>&1; RC0=$?
chk "20 단계: 관문 꺼짐(기본) → 회원 셸을 바꾸지 않음(rc 0)" bash -c "[ -s '$W/shell.sh' ] && [ $RC0 = 0 ] && [ ! -e '$W/um.log' ]"
( set -euo pipefail; PATH=$W/bin:$PATH; O=$W/o; PFX=tst; ADMIN_USER=adm1; MEMBER_SSH_GATE=1; . "$W/shell.sh" ) >/dev/null 2>&1; RC=$?
chk "20 단계: 관문 켬 → 조각이 set -e 로 끝까지(rc 0)" test "$RC" = 0
chk "20 단계: /bin/bash 회원만 바꿈(관리자·nologin·이미 바뀐 회원·root 제외)" test "$(cat "$W/um.log" 2>/dev/null)" = "usermod -s $W/o/scripts/tst-ssh-entry alice"
chk "50 단계: Caddy 전역 grace_period 3s(TimeoutStopSec 5s 안에 종료) · 드롭인 바꾸기 전 reload" bash -c "grep -qF \"LC+=\$'\\\\tgrace_period 3s\\\\n'\" '$K/stages/50-caddy.sh' && grep -q 'systemctl is-active --quiet caddy && systemctl reload caddy' '$K/stages/50-caddy.sh'"
# 50 단계: 소켓 드롭인 + 처음·바뀔 때만 restart
C50=$K/stages/50-caddy.sh
chk "50 단계: CADDY_ADMIN=unix 소켓 · RuntimeDirectory" bash -c "grep -q 'Environment=CADDY_ADMIN=unix//run/caddy/admin.sock' '$C50' && grep -q 'RuntimeDirectory=caddy' '$C50'"
sed -n '/^ADROP=/,/^systemctl enable caddy/p' "$C50" > "$W/c50.sh"
printf '#!/bin/sh\necho "systemctl $*" >> "%s/sc.log"\n' "$W" > "$W/bin/systemctl"; chmod +x "$W/bin/systemctl"
c50(){ ( PATH=$W/bin:$PATH; PFX=tst; C=/etc/caddy; sed "s#/etc/systemd/system/caddy.service.d#$W/dropin#g" "$W/c50.sh" > "$W/c50r.sh"; . "$W/c50r.sh" ) >/dev/null 2>&1; }
: > "$W/sc.log"; c50; chk "50 단계: 처음엔 드롭인 생성·daemon-reload·restart" bash -c "[ -s '$W/dropin/tst-admin-socket.conf' ] && grep -q 'daemon-reload' '$W/sc.log' && grep -q 'restart caddy' '$W/sc.log'"
: > "$W/sc.log"; c50; chk "50 단계: 그대로면 reload-or-restart(재시작 없음)" bash -c "grep -q 'reload-or-restart caddy' '$W/sc.log' && ! grep -q 'systemctl restart caddy' '$W/sc.log'"
# dev-container-create: pids·seccomp
DC=$S/tst-dev-container-create
sed -n '/^CAP_ARGS=()$/,/^\[\[ "\$SECCOMP_PROFILE" == default \]\]/p' "$DC" > "$W/cap.sh"; echo 'CAP_ARGS+=("${SEC_ARGS[@]}")' >> "$W/cap.sh"
cap(){ ( set -u; . "$W/cap.sh"; echo "${CAP_ARGS[*]}" ); }
chk "container: 기본 = pids 4096 + seccomp=unconfined(옛 동작)" test "$(SECCOMP_PROFILE=unconfined cap)" = "--pids-limit 4096 --security-opt seccomp=unconfined"
chk "container: SECCOMP_PROFILE=default 면 seccomp 옵션 없음(도커 기본)·pids 값 조정" test "$(SECCOMP_PROFILE=default DEV_PIDS_LIMIT=8192 DEV_CAP_DROP_NET_RAW=1 cap)" = "--cap-drop NET_RAW --pids-limit 8192"
chk "container: DEV_PIDS_LIMIT=0 → pids 한도 없음(1.16.0 동작)" test "$(SECCOMP_PROFILE=unconfined DEV_PIDS_LIMIT=0 cap)" = "--security-opt seccomp=unconfined"
chk "container: docker create 에 seccomp 직접 지정 줄 없음" bash -c "! grep -q -- '--security-opt \"seccomp=\${SECCOMP_PROFILE}\" \\\\' '$DC' && bash -n '$DC'"
finish
