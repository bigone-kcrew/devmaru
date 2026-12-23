#!/usr/bin/env bash
# T5 시험 — admin 모듈 설치 단계(54)·Caddy 연결(50)·admin-setup·doctor. 가짜 root·가짜 systemctl/useradd/id/passwd/ss 만 쓰고 운영 경로·서비스를 건드리지 않는다.
# 실행: bash kit/tests/admin_install_test.sh
set -uo pipefail
source "$(dirname "$0")/admin_fake_lib.sh"
build_render "$T/r"; R="$T/r"; FR="$T/fr"; rm -rf "$FR"
mkdir -p "$FR"/{bin,etc/tst/secrets,etc/caddy,etc/systemd/system,etc/pam.d,run,var/log/caddy,var/log,opt/tst/caddy,usr/local/sbin,usr/local/libexec,svc,users}
export FR FR_LOG="$FR/calls.log"; : > "$FR_LOG"
stub(){ printf '#!/bin/bash\n%s\n' "$2" > "$FR/bin/$1"; chmod +x "$FR/bin/$1"; }

echo "== 렌더 결과"
for f in host/sbin/tst-admin-setup host/sbin/tst-doctor caddy/modules/admin.caddy; do
  chk "$f 가 있고 @@ 토큰이 남지 않음" bash -c "[ -s '$R/$f' ] && ! grep -q '@@' '$R/$f'"
done
chk "admin.caddy 에 admin.example.org(HOST_LABELS ADMIN) 이 들어감" grep -q '^admin.example.org {' "$R/caddy/modules/admin.caddy"
chk "admin-setup 문법(python compile)" python3 -c "import ast,sys;ast.parse(open('$R/host/sbin/tst-admin-setup').read())"
chk "doctor 문법" bash -n "$R/host/sbin/tst-doctor"
chk "member-list 가 렌더되고(@@ 없음·실행 가능) 문법이 맞음" bash -c "[ -x '$R/host/sbin/tst-member-list' ] && ! grep -q '@@' '$R/host/sbin/tst-member-list' && python3 -c \"import ast;ast.parse(open('$R/host/sbin/tst-member-list').read())\""
chk "도우미 도구 기본 경로가 심볼릭 링크가 아닌 실제 파일 위치(/opt 스크립트·/usr/local/sbin)" bash -c "grep -q 'default=\"/opt/tst/scripts/tst-member-add\"' '$R/host/sbin/tst-admin-helper' && grep -q 'default=\"/opt/tst/scripts/tst-onboarding-seal\"' '$R/host/sbin/tst-admin-helper' && grep -q 'default=\"/opt/tst/scripts/tst-paseo-pair-create\"' '$R/host/sbin/tst-admin-helper' && grep -q 'default=\"/usr/local/sbin/tst-member-link\"' '$R/host/sbin/tst-admin-helper' && [ -x '$R/host/scripts/tst-paseo-pair-create' ] && [ -x '$R/host/scripts/tst-onboarding-seal' ]"
chk "reserved-ids 에 admin 이 있다" grep -qx admin "$R/host/scripts/tst-reserved-ids"

# ── 가짜 명령 ──
stub chown ':'
stub sleep ':'
stub systemd-tmpfiles 'echo "tmpfiles $*" >> "$FR_LOG"'
stub ldconfig 'echo "	libpam.so.0 (libc6,x86-64) => /lib/x86_64-linux-gnu/libpam.so.0"'
stub passwd 'echo "${PASSWD_STATE:-doe P 2026-01-01 0 99999 7 -1}" | sed "s/^[^ ]*/$2/"'
stub useradd 'echo "useradd $*" >> "$FR_LOG"; for a; do n=$a; done; touch "$FR/users/$n"'
stub id 'if [ "$1" = -u ]; then echo 4242; elif [ "$1" = -nG ]; then echo "$2 ${FAKE_EXTRA_GROUP:-}"; else [ -e "$FR/users/$1" ]; fi'
stub systemctl 'echo "systemctl $*" >> "$FR_LOG"
case "$1" in
  is-active) [ -e "$FR/svc/${@: -1}" ];;
  restart|start) touch "$FR/svc/${@: -1}";;
  disable) rm -f "$FR/svc/${@: -1}";;
esac; exit 0'
stub ss '[ -e "$FR/svc/tst-admin-web.service" ] && echo "LISTEN 0 128 127.0.0.1:${FAKE_PORT:-8433} 0.0.0.0:*"; exit 0'
stub caddy 'echo "caddy $*" >> "$FR_LOG"; exit 0'
# install: 소유자·그룹 옵션을 빼고 진짜 install 로
stub install 'a=(); while [ $# -gt 0 ]; do case $1 in -o|-g) shift;; *) a+=("$1");; esac; shift; done; exec /usr/bin/install "${a[@]}"'
export PATH="$FR/bin:$PATH"

# 운영 경로 → 가짜 root 로 바꾼 사본(단계 스크립트)
rewrite(){ sed -E "s#(^|[^A-Za-z0-9_])/(etc|run|var|opt|usr/local)/#\1$FR/\2/#g" "$1" > "$2"; }
rewrite "$H/kit/stages/54-admin.sh" "$T/54.sh"; rewrite "$H/kit/stages/50-caddy.sh" "$T/50.sh"
cp "$R/host/sbin/tst-admin-helper" "$R/host/sbin/tst-admin-web" "$R/host/sbin/tst-member-list" "$R/host/sbin/tst-member-suspend" "$R/host/sbin/tst-member-archive" "$R/host/sbin/tst-member-lifecycle" "$R/host/sbin/tst-member-limits" "$R/host/sbin/tst-ssh-port" "$R/host/sbin/tst-status-collect" "$R/host/sbin/tst-member-db-info" "$FR/usr/local/sbin/"; cp -r "$R/host/libexec/tst-admin" "$FR/usr/local/libexec/"
cp -r "$R/caddy" "$FR/opt/tst/caddy.d"; rm -rf "$FR/opt/tst/caddy"; mv "$FR/opt/tst/caddy.d" "$FR/opt/tst/caddy"
printf 'secret-placeholder' > /dev/null
run54(){ env PFX=tst BRAND=Tst DOMAIN=example.org ADMIN_USER=doe ADMIN_HOST=admin.example.org ADMIN_EMAIL=a@example.org DEVMARU_MODULES="${MODS:-caddy admin}" "$@" bash "$T/54.sh" 2>&1; }
run50(){ env PFX=tst DOMAIN=example.org ADMIN_USER=doe ADMIN_EMAIL=a@example.org ADMIN_CIDRS="127.0.0.1/32 10.0.0.0/8" DEVMARU_MODULES="${MODS:-caddy admin}" "$@" bash "$T/50.sh" 2>&1; }
snap(){ (cd "$FR" && find etc run var/log -type f -o -type s 2>/dev/null | sort | xargs md5sum 2>/dev/null; ls svc users | sort); }
U="$FR/etc/systemd/system"

echo "== 54 단계: 켬(사설 IP 없음)"
out=$(run54); rc=$?; echo "$out" | sed 's/^/    /'
chk "통과(rc 0)·결과 통과" bash -c "[ $rc = 0 ] && echo '$out' | grep -q '^결과: 통과'"
chk "웹 계정을 nologin·시스템 계정으로 만듦" grep -q 'useradd --system --user-group --no-create-home --home-dir /nonexistent --shell /usr/sbin/nologin tst-admin-web' "$FR_LOG"
chk "도우미·웹 유닛 파일 생성" bash -c "[ -s '$U/tst-admin-helper.service' ] && [ -s '$U/tst-admin-web.service' ]"
chk "두 서비스가 enable·restart 됨" bash -c "grep -q 'systemctl enable tst-admin-helper.service' '$FR_LOG' && grep -q 'systemctl restart tst-admin-web.service' '$FR_LOG'"
chk "소켓 폴더 750·tmpfiles 항목" bash -c "[ \"\$(stat -c %a '$FR/run/tst-admin')\" = 750 ] && grep -q '^d .*/run/tst-admin 0750 root tst-admin-web' '$FR/etc/tmpfiles.d/tst-admin.conf'"
chk "감사 로그 0640" bash -c "[ \"\$(stat -c %a '$FR/var/log/tst/admin-audit.log')\" = 640 ]"
LRF="$FR/etc/logrotate.d/tst-admin-audit"
chk "logrotate 조각: 주간·8주·create 0640 root adm(copytruncate 아님)" bash -c "grep -q 'admin-audit.log {' '$LRF' && grep -q '^ *weekly' '$LRF' && grep -q '^ *rotate 8' '$LRF' && grep -q '^ *create 0640 root adm' '$LRF' && ! grep -q copytruncate '$LRF'"
chk "TOTP 미등록 안내가 나옴" bash -c "echo '$out' | grep -q 'admin-setup totp-enroll'"
chk "사설 IP 안내는 없음" bash -c "! echo '$out' | grep -q '사설 IP 접속'"
P="$FR/etc/pam.d/tst-admin"
chk "PAM 파일: 줄 2개, 모두 pam_unix.so, 0644" bash -c "[ \"\$(wc -l < '$P')\" = 2 ] && [ \"\$(grep -c 'pam_unix.so\$' '$P')\" = 2 ] && [ \"\$(stat -c %a '$P')\" = 644 ]"
chk "PAM 파일에 include·faillock·주석 없음" bash -c "! grep -qiE '@include|faillock|^#|common-' '$P'"
chk "PAM 파일 줄이 auth/account 뿐" bash -c "[ \"\$(awk '{print \$1}' '$P' | sort | tr '\n' ' ')\" = 'account auth ' ]"
echo "== 유닛 핵심 옵션"
H_="$U/tst-admin-helper.service"; W_="$U/tst-admin-web.service"
for o in NoNewPrivileges=yes PrivateTmp=yes ProtectKernelModules=yes LockPersonality=yes MemoryMax=512M; do
  chk "도우미: $o" grep -qxF "$o" "$H_"; done
chk "도우미: User= 를 적지 않음(User=root+NNP+Protect* 는 CAP_SETUID 를 잃어 app-sync setpriv 가 EPERM)" bash -c "! grep -q '^User=' '$H_'"
chk "도우미: --allow-uid 4242 --admin-user doe --socket-group tst-admin-web" grep -q -- '--allow-uid 4242 --admin-user doe --socket-group tst-admin-web --audit-group adm' "$H_"
chk "도우미: 예약 ID 목록 인자(--reserved-ids …/opt/tst/scripts/tst-reserved-ids)" grep -q -- "--audit-group adm --reserved-ids .*/opt/tst/scripts/tst-reserved-ids\$" "$H_"
chk "도우미: 시험 전용 인자(--allow-test-hooks·--pam-module)가 없음" bash -c "! grep -qE -- '--allow-test-hooks|--pam-module' '$H_'"
chk "도우미: python -I" grep -q 'ExecStart=/usr/bin/python3 -I ' "$H_"
for o in User=tst-admin-web Group=tst-admin-web NoNewPrivileges=yes ProtectSystem=strict ProtectHome=yes MemoryDenyWriteExecute=yes CapabilityBoundingSet= IPAddressDeny=any IPAddressAllow=localhost 'RestrictAddressFamilies=AF_INET AF_INET6 AF_UNIX' 'SystemCallFilter=@system-service'; do
  chk "웹: $o" grep -qxF "$o" "$W_"; done
chk "웹: 유닉스 소켓(--unix …/run/tst-admin-web/web.sock)·TCP --port 없음(M4) --allow-host admin.example.org --allow-host localhost:8444" bash -c "grep -q -- '--unix [^ ]*/run/tst-admin-web/web.sock --allow-host admin.example.org --allow-host localhost:8444\$' '$W_' && ! grep -q -- '--port' '$W_'"
chk "웹: ReadWritePaths=소켓 폴더(ProtectSystem=strict 아래에서 소켓을 만들 수 있게)" grep -qE '^ReadWritePaths=[^ ]*/run/tst-admin-web$' "$W_"
chk "웹 소켓 폴더 2750·tmpfiles 항목(그룹 caddy, 없으면 웹 계정)" bash -c "[ \"\$(stat -c %a '$FR/run/tst-admin-web')\" = 2750 ] && grep -qE '^d .*/run/tst-admin-web 2750 tst-admin-web (caddy|tst-admin-web) -$' '$FR/etc/tmpfiles.d/tst-admin.conf'"
chk "웹: 도우미보다 뒤에 시작(After=)" grep -q '^After=network.target tst-admin-helper.service' "$W_"
chk "웹 유닛은 root 아님·docker/sudo/adm 그룹 지정 없음" bash -c "! grep -qE 'User=root|SupplementaryGroups|Group=(docker|sudo|adm)' '$W_'"
chk "유닛에 @@·__·미치환 \$ 없음" bash -c "! grep -qE '@@|__|\\\$' '$H_' '$W_'"
echo "== 회원 삭제 수명주기 유닛(T10a)"
LS_="$U/tst-member-lifecycle.service"; LT_="$U/tst-member-lifecycle.timer"
chk "서비스: oneshot·ExecStart=python3 -I …/tst-member-lifecycle tick" bash -c "grep -qx 'Type=oneshot' '$LS_' && grep -qE '^ExecStart=/usr/bin/python3 -I [^ ]*/usr/local/sbin/tst-member-lifecycle tick$' '$LS_'"
chk "서비스: User= 를 적지 않음(User=root+NNP+Protect* 는 CAP_SETUID 를 잃는다 — 도우미 유닛과 같은 이유, 기본 root)" bash -c "! grep -q '^User=' '$LS_'"
chk "타이머: 매일 1회·Persistent=true·RandomizedDelaySec·timers.target" bash -c "grep -q '^OnCalendar=\*-\*-\* ' '$LT_' && grep -qx 'Persistent=true' '$LT_' && grep -q '^RandomizedDelaySec=' '$LT_' && grep -qx 'WantedBy=timers.target' '$LT_'"
chk "타이머가 enable 되고 시작됨" bash -c "grep -q 'systemctl enable tst-member-lifecycle.timer' '$FR_LOG' && [ -e '$FR/svc/tst-member-lifecycle.timer' ]"
chk "수명주기 유닛에 @@·__·미치환 \$ 없음(자동 삭제 설정은 유닛이 아니라 site.env 에서 읽음)" bash -c "! grep -qE '@@|__|\\\$|AUTO_DELETE' '$LS_' '$LT_'"
chk "ExecStart 도구가 설치 위치(/usr/local/sbin)에 실제로 있음" test -x "$FR/usr/local/sbin/tst-member-lifecycle"

echo "== 멱등: 다시 실행"
s1=$(snap); : > "$FR_LOG"
out=$(run54); s2=$(snap)
chk "파일 상태가 같다" [ "$s1" = "$s2" ]
chk "유닛이 안 바뀌고 동작 중이면 재시작하지 않는다(세션 유지)" bash -c "! grep -q 'systemctl restart' '$FR_LOG'"
chk "웹 계정을 다시 만들지 않는다" bash -c "! grep -q useradd '$FR_LOG'"
chk "수명주기 타이머도 안 바뀌면 재시작하지 않는다" bash -c "! grep -q 'systemctl restart tst-member-lifecycle' '$FR_LOG'"

echo "== 프로그램 파일이 바뀌면(유닛은 그대로) 재시작한다 — 업데이트 뒤에도 옛 코드로 돌지 않게"
: > "$FR_LOG"; out=$(run54)
chk "같은 코드로 다시 실행하면 재시작하지 않는다" bash -c "! grep -q 'systemctl restart' '$FR_LOG'"
printf '\n# 새 버전\n' >> "$FR/usr/local/sbin/tst-admin-web"; : > "$FR_LOG"; out=$(run54)
chk "웹 프로그램 파일이 바뀌면 웹·도우미를 재시작한다" bash -c "grep -q 'systemctl restart tst-admin-web.service' '$FR_LOG' && grep -q 'systemctl restart tst-admin-helper.service' '$FR_LOG'"
: > "$FR_LOG"; out=$(run54)
chk "그 뒤 다시 실행하면 재시작하지 않는다(세션 유지)" bash -c "! grep -q 'systemctl restart' '$FR_LOG'"
printf '\n# libexec\n' >> "$FR/usr/local/libexec/tst-admin/admin_common.py"; : > "$FR_LOG"; out=$(run54)
chk "공용 모듈(libexec)이 바뀌어도 재시작한다" bash -c "grep -q 'systemctl restart tst-admin-web.service' '$FR_LOG'"

echo "== 사설 IP 켬·포트 변경"
rm -f "$FR"/svc/*; : > "$FR_LOG"
out=$(run54 ADMIN_LAN_ADDR=192.168.0.10:8443 ADMIN_WEB_PORT=9100 ADMIN_LOCAL_PORT=9101 FAKE_PORT=9100)
chk "웹 유닛에 사설 IP·바뀐 로컬 포트 반영(웹은 소켓 그대로)" grep -q -- '--unix [^ ]*/web.sock --allow-host admin.example.org --allow-host localhost:9101 --allow-host 192.168.0.10:8443$' "$W_"
chk "사설 IP 안내가 나온다" bash -c "echo '$out' | grep -q '사설 IP 접속'"
chk "유닛이 바뀌어 재시작됨" grep -q 'systemctl restart tst-admin-web.service' "$FR_LOG"
run54 >/dev/null; chk "설정을 되돌리면 유닛도 되돌아간다(사설 IP 제거)" bash -c "! grep -q 192.168 '$W_'"
o=$(run54 ADMIN_WEB_PORT=80); chk "잘못된 포트는 경고만 하고 유닛을 안 건드림" bash -c "echo '$o' | grep -q '경고' && grep -q -- '--unix ' '$W_'"

echo "== 오류 경로"
o=$(run54 FAKE_EXTRA_GROUP=docker); chk "웹 계정이 docker 그룹이면 실패" bash -c "echo '$o' | grep -q '^실패: .*docker'"
o=$(run54 PASSWD_STATE='doe L 2026-01-01'); chk "관리자 비밀번호 상태가 P 가 아니면 경고" bash -c "echo '$o' | grep -q '^경고: 관리자 계정'"
mv "$FR/usr/local/sbin/tst-member-lifecycle" "$T/lc.bak"; o=$(run54); chk "수명주기 도구가 없으면 경고 후 통과" bash -c "echo '$o' | grep -q '^경고: .*member-lifecycle .*20 단계' && echo '$o' | grep -q '^결과: 통과'"; mv "$T/lc.bak" "$FR/usr/local/sbin/tst-member-lifecycle"
mv "$FR/usr/local/sbin/tst-admin-web" "$T/web.bak"; o=$(run54); chk "도구 파일이 없으면 경고 후 통과(20 단계 먼저)" bash -c "echo '$o' | grep -q '^경고: .*20 단계' && echo '$o' | grep -q '^결과: 통과'"; mv "$T/web.bak" "$FR/usr/local/sbin/tst-admin-web"

echo "== 50 단계: Caddy 연결"
rm -f "$FR/etc/caddy"/Caddyfile*; MODS="caddy admin" run50 >/dev/null 2>&1; CF="$FR/etc/caddy/Caddyfile"
chk "admin 블록과 localhost 블록이 들어감(127.0.0.1 bind·tls internal)" bash -c "grep -q '^# >>> admin-web' '$CF' && grep -q '^https://localhost:8444 {' '$CF' && grep -A2 '^https://localhost:8444' '$CF' | grep -q 'bind 127.0.0.1'"
chk "reverse_proxy unix//run/tst-admin-web/web.sock(M4 — TCP 127.0.0.1:8433 아님)·허용 대역은 ADMIN_CIDRS 기본" bash -c "grep -q 'reverse_proxy unix//run/tst-admin-web/web.sock {' '$CF' && ! grep -q 'reverse_proxy 127.0.0.1:8433' '$CF' && grep -q 'not remote_ip 127.0.0.1/32 10.0.0.0/8' '$CF'"
chk "ADMIN_LAN_ADDR 없으면 사설 블록 없음" bash -c "! grep -q 'admin-lan\|tls internal.*lan\|import admin_proxy lan' '$CF'"
chk "미치환 __ADMIN 값·평문 http:// 사이트 없음" bash -c "! grep -q '__ADMIN' '$CF' && ! grep -qE '^http://' '$CF'"
MODS="caddy admin" run50 ADMIN_LAN_ADDR=192.168.0.10:8443 ADMIN_WEB_CIDRS=192.168.0.0/24 >/dev/null 2>&1
chk "사설 IP 블록(https://IP:포트·tls internal)과 ADMIN_WEB_CIDRS 반영" bash -c "grep -q '^https://192.168.0.10:8443 {' '$CF' && grep -q 'not remote_ip 192.168.0.0/24' '$CF' && ! grep -q '__ADMIN' '$CF'"
if command -v caddy >/dev/null 2>&1 && [ "$(command -v caddy)" != "$FR/bin/caddy" ]; then :; fi
MODS="caddy" run50 >/dev/null 2>&1; chk "모듈 꺼짐이면 Caddyfile 에 admin 없음" bash -c "! grep -q 'admin_proxy' '$CF'"

echo "== 모듈 끔: 유닛·PAM·Caddy 블록 제거, TOTP 보존"
MODS="caddy admin" run50 >/dev/null 2>&1; run54 >/dev/null
printf '{"v":1}' > "$FR/etc/tst/secrets/admin-totp"; chmod 600 "$FR/etc/tst/secrets/admin-totp"
out=$(MODS=caddy run54); echo "$out" | sed 's/^/    /'
chk "유닛 파일·PAM·tmpfiles 제거" bash -c "[ ! -e '$U/tst-admin-helper.service' ] && [ ! -e '$U/tst-admin-web.service' ] && [ ! -e '$P' ] && [ ! -e '$FR/etc/tmpfiles.d/tst-admin.conf' ]"
chk "수명주기 서비스·타이머 제거·중지(상태 파일은 보존 대상)" bash -c "[ ! -e '$U/tst-member-lifecycle.service' ] && [ ! -e '$U/tst-member-lifecycle.timer' ] && grep -q 'systemctl disable --now tst-member-lifecycle.timer' '$FR_LOG' && [ ! -e '$FR/svc/tst-member-lifecycle.timer' ]"
chk "서비스가 중지·해제됨" bash -c "grep -q 'systemctl disable --now tst-admin-web.service' '$FR_LOG' && [ ! -e '$FR/svc/tst-admin-web.service' ]"
chk "Caddyfile 에서 admin 블록 제거" bash -c "! grep -qE 'admin_proxy|admin-web|admin-lan|localhost:8444' '$CF'"
chk "logrotate 조각 제거" bash -c "[ ! -e '$LRF' ]"
chk "TOTP 파일·감사 로그는 보존" bash -c "[ -s '$FR/etc/tst/secrets/admin-totp' ] && [ -e '$FR/var/log/tst/admin-audit.log' ]"
s1=$(snap); : > "$FR_LOG"; out=$(MODS=caddy run54); s2=$(snap)
chk "꺼진 상태로 다시 실행해도 같고 아무것도 하지 않음" bash -c "[ '$s1' = '$s2' ] && ! grep -qE 'systemctl (disable|restart)' '$FR_LOG'"
rm -f "$FR/etc/tst/secrets/admin-totp"

echo "== caddy adapt --validate(실제 caddy 가 있을 때만)"
REALCADDY=$(PATH="${PATH#$FR/bin:}" command -v caddy || true)
if [ -n "$REALCADDY" ]; then
  MODS="caddy admin" run50 ADMIN_LAN_ADDR=192.168.0.10:8443 >/dev/null 2>&1
  sed -E "s#$FR/var/log#/tmp/devmaru-t5-log#g; s#$FR/(etc|srv)#/nonexistent-\1#g" "$CF" > "$T/cf.test"
  chk "caddy adapt --validate" "$REALCADDY" adapt --config "$T/cf.test" --validate
else echo "  확인 못 함: 이 환경에 caddy 가 없어 adapt --validate 를 건너뜀"; fi

echo "== admin-setup (가짜 root·가상 터미널)"
sed -E -e "s#\"/usr/local/libexec/#\"$R/host/libexec/#" -e "s#\"/etc/#\"$FR/etc/#g" -e 's/os\.geteuid\(\) != 0/False/' -e 's/uid=0/uid=os.geteuid()/g' "$R/host/sbin/tst-admin-setup" > "$T/setup.py"
printf 'ADMIN_USER=doe\nBRAND=Tst\n' > "$FR/etc/tst/site.env"
python3 -I - "$T/setup.py" "$FR" <<'PY'
import json, os, pty, re, subprocess, sys
setup, fr = sys.argv[1:3]
TOTP = fr + "/etc/tst/secrets/admin-totp"
ok = bad = 0
def chk(d, c):
    global ok, bad
    if c: ok += 1; print("  성공:", d)
    else: bad += 1; print("  실패:", d)
env = dict(os.environ, PYTHONDONTWRITEBYTECODE="1")
def run(args, tty, stdin=""):
    if tty:
        m, s = pty.openpty()
        p = subprocess.Popen([sys.executable, "-I", setup] + args, stdin=subprocess.PIPE, stdout=s, stderr=subprocess.PIPE, env=env, text=True)
        os.close(s); p.stdin.write(stdin); p.stdin.close(); err = p.stderr.read(); p.wait(); out = b""
        try:
            while True:
                b = os.read(m, 4096)
                if not b: break
                out += b
        except OSError: pass
        return p.returncode, out.decode(), err
    r = subprocess.run([sys.executable, "-I", setup] + args, input=stdin, capture_output=True, text=True, env=env)
    return r.returncode, r.stdout, r.stderr
rc, o, e = run(["totp-enroll"], False)
chk("터미널이 아니면 거부하고 파일을 만들지 않음", rc != 0 and not os.path.exists(TOTP) and "터미널" in e)
rc, o, e = run(["totp-enroll"], True)
d = json.load(open(TOTP)); secret = d["secret"]
chk("등록 성공·파일 0600·v1 단일 JSON·복구 해시 10개", rc == 0 and oct(os.stat(TOTP).st_mode & 0o777) == "0o600" and d["v"] == 1 and len(d["recovery"]) == 10 and d["last_step"] == 0)
chk("otpauth 주소에 비밀이 한 번 표시됨", o.count("otpauth://totp/") == 1 and secret in o)
codes = re.findall(r"\b[a-z0-9]{4}-[a-z0-9]{4}-[a-z0-9]{4}\b", o)
chk("복구 코드 10개 표시·파일에는 평문 없음", len(set(codes)) == 10 and not any(c in open(TOTP).read() for c in codes))
rc, o2, e2 = run(["totp-enroll"], True); d2 = json.load(open(TOTP))
chk("이미 등록되어 있으면 거부(rc 2)·비밀 불변·재표시 없음", rc == 2 and d2["secret"] == secret and secret not in o2 + e2)
rc, o3, e3 = run(["totp-reset"], True, "wrong\n")
chk("totp-reset 은 문구가 틀리면 취소·비밀 불변", rc == 2 and json.load(open(TOTP))["secret"] == secret)
rc, o4, e4 = run(["totp-reset"], True, "RESET tst TOTP\n")
d4 = json.load(open(TOTP))
chk("올바른 문구면 재등록(비밀 교체·새 코드 표시)", rc == 0 and d4["secret"] != secret and d4["secret"] in o4)
# 가짜 qrencode: 인자와 표준입력을 기록한다
qb = fr + "/qbin"; os.makedirs(qb, exist_ok=True)
open(qb + "/qrencode", "w").write('#!/bin/bash\necho "ARGS:$*" > "$FR/qr.args"; cat > "$FR/qr.stdin"; echo "[QR-ART]"\n'); os.chmod(qb + "/qrencode", 0o755)
env_save = env; env = dict(env, PATH=qb + ":" + os.environ["PATH"], FR=fr)
rc, oq, eq = run(["totp-reset"], True, "RESET tst TOTP\n")
dq = json.load(open(TOTP))
args = open(fr + "/qr.args").read(); stdin = open(fr + "/qr.stdin").read()
chk("qrencode 가 있으면 QR 도 표시", rc == 0 and "[QR-ART]" in oq)
chk("qrencode 인자에 비밀 0건·ANSIUTF8", dq["secret"] not in args and "ANSIUTF8" in args and "otpauth" not in args)
chk("주소는 표준입력으로만 전달", stdin.startswith("otpauth://totp/") and dq["secret"] in stdin)
env = dict(env_save, PATH="/usr/bin:/bin")   # qrencode 없음(가짜 PATH 에서 제외)
rc, on, en = run(["totp-reset"], True, "RESET tst TOTP\n")
dn = json.load(open(TOTP))
chk("qrencode 가 없으면 글자 주소만(성공)", rc == 0 and "QR-ART" not in on and dn["secret"] in on)
env = env_save
rc, o5, e5 = run(["status"], False)
chk("status 는 비밀을 출력하지 않고 복구 코드 수만", rc == 0 and d4["secret"] not in o5 and "복구 코드 10개" in o5)
rc, o6, e6 = run(["unlock"], False)
chk("unlock 은 재시작 명령만 안내(직접 실행 안 함)", rc == 0 and "systemctl restart tst-admin-helper" in o6 and "systemctl restart" not in open(fr + "/calls.log").read())
leak = [os.path.join(r, f) for r, _, fs in os.walk(fr) for f in fs if os.path.join(r, f) != TOTP and (d4["secret"] in open(os.path.join(r, f), errors="ignore").read() or secret in open(os.path.join(r, f), errors="ignore").read())]
chk("가짜 root 안의 다른 파일(호출 기록 포함)에 비밀이 남지 않음", not leak)
print("통과 %d · 실패 %d" % (ok, bad)); sys.exit(1 if bad else 0)
PY
rc=$?; [ $rc = 0 ] && ok "admin-setup 시험 묶음" || ng "admin-setup 시험 묶음"

echo "== devmaru-install 설정 검증(check_admin)"
python3 -I - "$H/kit/bin/devmaru-install" <<'PY'
import importlib.machinery, importlib.util, sys
l = importlib.machinery.SourceFileLoader("di", sys.argv[1]); sp = importlib.util.spec_from_loader("di", l); m = importlib.util.module_from_spec(sp); l.exec_module(m)
ok = bad = 0
for d, v, want in [("기본값 통과", {}, None), ("사설 주소 형식", {"ADMIN_LAN_ADDR": "192.168.0.10:8443"}, None), ("주소에 포트 없으면 거부", {"ADMIN_LAN_ADDR": "192.168.0.10"}, "ADMIN_LAN_ADDR"),
                   ("포트 범위", {"ADMIN_WEB_PORT": "80"}, "ADMIN_WEB_PORT"), ("두 포트 같으면 거부", {"ADMIN_WEB_PORT": "9000", "ADMIN_LOCAL_PORT": "9000"}, "달라야"),
                   ("보관 일수", {"ADMIN_RETENTION_DAYS": "x"}, "ADMIN_RETENTION_DAYS"), ("보관 일수 상한 365", {"ADMIN_RETENTION_DAYS": "366"}, "ADMIN_RETENTION_DAYS"), ("보관 일수 365 허용", {"ADMIN_RETENTION_DAYS": "365"}, None), ("아카이브 보관 일수 0 거부", {"ADMIN_ARCHIVE_KEEP_DAYS": "0"}, "ADMIN_ARCHIVE_KEEP_DAYS"),
                   ("자동 삭제 값 2 거부", {"ADMIN_AUTO_DELETE": "2"}, "ADMIN_AUTO_DELETE"), ("자동 삭제 1 허용", {"ADMIN_AUTO_DELETE": "1"}, None), ("자동 삭제 on 거부", {"ADMIN_AUTO_DELETE": "on"}, "ADMIN_AUTO_DELETE"), ("대역에 셸 문자 거부", {"ADMIN_WEB_CIDRS": "1.2.3.0/24; rm"}, "ADMIN_WEB_CIDRS")]:
    r = m.check_admin(v); good = (r is None) if want is None else (r is not None and want in r)
    ok += good; bad += not good; print("  %s: %s" % ("성공" if good else "실패", d))
print("  %s: admin 이 OPTIONAL·STAGE_TITLES·ADMIN_KEYS 에 있다" % ("성공" if "admin" in m.OPTIONAL and "54" in m.STAGE_TITLES and "ADMIN_RETENTION_DAYS" in m.ADMIN_KEYS and "ADMIN_AUTO_DELETE" in m.ADMIN_KEYS and m.OPTIONAL_VARS.get("ADMIN_AUTO_DELETE") == "0" and m.OPTIONAL_VARS.get("ADMIN_RETENTION_DAYS") == "7" else "실패"))
sys.exit(1 if bad else 0)
PY
[ $? = 0 ] && ok "check_admin 시험 묶음" || ng "check_admin 시험 묶음"

echo "== 설치 체크리스트·사전 점검 DNS"
python3 -I - "$H/kit/bin/devmaru-install" <<'PY'
import importlib.machinery, importlib.util, sys
l = importlib.machinery.SourceFileLoader("di", sys.argv[1]); sp = importlib.util.spec_from_loader("di", l); m = importlib.util.module_from_spec(sp); l.exec_module(m)
base = {"PFX": "tst", "BRAND": "Tst", "DOMAIN": "example.org", "ADMIN_USER": "doe", "ADMIN_LOCAL_PORT": "8444"}
on = dict(base, MODULES="caddy admin"); off = dict(base, MODULES="caddy")
a = [t for k, t in m.checklist(on) if k == "웹 관리 화면"]; b = [t for k, t in m.checklist(off) if k == "웹 관리 화면"]
good = [bool(a) and "tst-admin-setup totp-enroll" in a[0] and "admin.example.org" in a[0] and "localhost:8444" in a[0] and "doe" in a[0], not b]
for d, g in zip(["admin 켜면 웹 관리 화면 항목(등록·접속·로그인)", "admin 끄면 항목 없음"], good): print("  %s: %s" % ("성공" if g else "실패", d))
sys.exit(0 if all(good) else 1)
PY
[ $? = 0 ] && ok "checklist 시험 묶음" || ng "checklist 시험 묶음"
mkdir -p "$FR/pf"; printf '#!/bin/bash\necho "$2" >> "$FR/pf/getent.log"; echo "203.0.113.5 STREAM $2"\n' > "$FR/bin/getent"; chmod +x "$FR/bin/getent"
printf '#!/bin/bash\necho 203.0.113.5\n' > "$FR/bin/curl"; chmod +x "$FR/bin/curl"
sed -n '/^if \[ "\${SKIP_DNS/,/^fi$/p' "$H/kit/stages/00-preflight.sh" > "$T/dns.sh"
dns(){ : > "$FR/pf/getent.log"; env SKIP_DNS=0 DOMAIN=example.org PORTAL_HOST=portal.example.org DEVMARU_MODULES="$1" bash -c 'pass(){ :; }; warn(){ :; }; . "$0"' "$T/dns.sh" >/dev/null 2>&1; tr '\n' ' ' < "$FR/pf/getent.log"; }
chk "DNS 점검: admin 켜면 admin 호스트도 본다" bash -c "[[ \"$(dns 'caddy admin')\" == *admin.example.org* ]]"
chk "DNS 점검: admin 끄면 보지 않는다" bash -c "[[ \"$(dns caddy)\" != *admin.example.org* ]]"

echo "== doctor 의 admin 점검(문법·항목)"
for k in 127.0.0.1 'TOTP 등록 필요' 'docker|sudo|adm' 'admin-helper' 'helper.sock' 'web.sock' 'X-Admin-\* 헤더를 위조' 'member-lifecycle.timer' 'member-suspend member-archive member-lifecycle' '삭제 가능 \$\{dn\}명'; do chk "doctor 에 '$k' 점검" grep -qE "$k" "$R/host/sbin/tst-doctor"; done
chk "doctor 의 admin 점검은 has admin 일 때만" grep -q '^if has admin; then' "$R/host/sbin/tst-doctor"
echo "== SSH 포트 질문·검증·sshd 점검"
python3 -I - "$H/kit/bin/devmaru-install" <<'PY'
import importlib.machinery, importlib.util, sys, os
l = importlib.machinery.SourceFileLoader("di", sys.argv[1]); sp = importlib.util.spec_from_loader("di", l); m = importlib.util.module_from_spec(sp); l.exec_module(m)
ok = bad = 0
def chk(d, c):
    global ok, bad
    ok += bool(c); bad += not c; print("  %s: %s" % ("성공" if c else "실패", d))
keys = [q[0] for q in m.QUESTIONS]
chk("SSH_PORT 가 설치 질문 목록에 있다(터미널·웹 설치 화면 공통)", "SSH_PORT" in keys)
chk("질문 설명에 «킷은 sshd 포트를 바꾸지 않는다» 가 있다", any("sshd 포트를 바꾸지 않" in q[1] for q in m.QUESTIONS if q[0] == "SSH_PORT"))
chk("기본값은 문자열 포트 숫자(sshd -T 를 알 수 없으면 22)", m.default_ssh_port().isdigit() and 1 <= int(m.default_ssh_port()) <= 65535)
base = {"PFX": "tst", "DOMAIN": "example.org", "ADMIN_USER": "root", "BRAND": "Tst"}
for d, v, want in [("22 통과", "22", None), ("2222 통과", "2222", None), ("0 거부", "0", "SSH_PORT"), ("65536 거부", "65536", "SSH_PORT"), ("문자 거부", "ssh", "SSH_PORT"), ("빈 값 거부", "", "SSH_PORT")]:
    r = m.validate(dict(base, SSH_PORT=v))
    chk("검증: " + d, (r is None) if want is None else (r is not None and want in r))
src = open(sys.argv[1], encoding="utf-8").read()
w = [l for l in src.splitlines() if "def write_site" in l or ('"SSH_PORT"' in l and "GOLDEN_OFFICE" in l)]
chk("site.env 에 SSH_PORT 가 한 번만 기록된다(질문 목록 + 추가 목록 중복 없음)", not any('"GOLDEN_OFFICE", "SSH_PORT"' in l for l in w))
sys.exit(1 if bad else 0)
PY
[ $? = 0 ] && ok "SSH 포트 시험 묶음" || ng "SSH 포트 시험 묶음"
chk "20 단계가 ssh 서비스를 명시적으로 켠다(enable --now ssh)" grep -q 'systemctl enable --now ssh' "$H/kit/stages/20-deploy.sh"
chk "doctor 가 sshd 동작과 SSH_PORT 일치를 점검한다" bash -c "grep -q 'SSH_PORT=' '$R/host/sbin/tst-doctor' && grep -q 'ssh 서비스가 중지됨' '$R/host/sbin/tst-doctor'"
finish
