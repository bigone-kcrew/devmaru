#!/usr/bin/env bash
# 1.9.x W4 시험 — NET_RAW 제거 설정(키 없음=끔·신규 설치=켬, 회원 컨테이너·canary · Golden ping 파일 capability 제거) · 호스트 sftp → 컨테이너 안(member-shell --sftp) · 앱·Paseo 웹 지역 제한(GEO_APPS) · 운영 계정 이름 누출 수정.
# 렌더 결과의 문자열·문법과, 가짜 docker·caddy 로 돌린 동작만 본다(실제 컨테이너·sshd·Caddy 없음). ping·파일 capability 는 VM 에서 canary 가 확인한다.
# 실행: bash kit/tests/w4_netraw_sftp_geo_test.sh
set -uo pipefail
OPS=doo; OPS=${OPS}b   # 운영 계정 이름(리터럴을 소스에 두지 않는다 — check-release 가 kit 소스에서 찾는다)
source "$(dirname "$0")/admin_fake_lib.sh"
build_render "$T/r"; R="$T/r"; S="$R/host/scripts"; B="$R/host/sbin"
echo "== 문법"
for f in "$S/tst-dev-container-create" "$S/tst-golden-canary" "$S/tst-member-shell" "$S/tst-ssh-entry" "$B/tst-paseo-caddy" "$B/tst-paseo-caddy-sync" "$R/golden/tst-workspace-create" "$S/tst-workspace-create" "$B/tst-dr-backup-create"; do
  chk "bash -n $(basename "$f")" bash -n "$f"; done
chk "python 문법: app-sync" python3 -c "import ast,sys;ast.parse(open(sys.argv[1]).read())" "$B/tst-app-sync"

echo "== 1. NET_RAW 제거(DEV_CAP_DROP_NET_RAW, 키 없음 0 · 신규 설치 1)"
CAPBLK="$T/cap.sh"; sed -n '/^CAP_ARGS=()/,/^$/p' "$S/tst-dev-container-create" > "$CAPBLK"
capargs(){ env -i bash -c "$1; source $CAPBLK; echo \"\${CAP_ARGS[*]}\""; }
chk "키 없음(옛 설정) → 제거 안 함(기본 0)" bash -c "[ -z \"\$(env -i bash -c 'source $CAPBLK; echo \${CAP_ARGS[*]}')\" ]"
chk "DEV_CAP_DROP_NET_RAW=1 → 제거" bash -c "[ \"$(capargs 'DEV_CAP_DROP_NET_RAW=1')\" = '--cap-drop NET_RAW' ]"
chk "DEV_CAP_DROP_NET_RAW=0 → 제거 안 함" bash -c "[ -z \"$(capargs 'DEV_CAP_DROP_NET_RAW=0')\" ]"
chk "DEV_PING_GROUP_RANGE 지정 → --sysctl 추가" bash -c "[ \"$(capargs 'DEV_CAP_DROP_NET_RAW=1; DEV_PING_GROUP_RANGE="0 2147483647"')\" = '--cap-drop NET_RAW --sysctl net.ipv4.ping_group_range=0 2147483647' ]"
chk "docker create 인자에 \"\${CAP_ARGS[@]}\" 가 있다(seccomp 줄 근처)" bash -c "sed -n '/^docker create/,/GOLDEN_IMAGE\"/p' '$S/tst-dev-container-create' | grep -q 'CAP_ARGS\[@\]'"
chk "회원 컨테이너 docker create 는 한 곳뿐(수정 누락 방지)" bash -c "[ \$(grep -c '^docker create' '$S/tst-dev-container-create') = 1 ]"
chk "canary docker run 에 CAP_ARGS" grep -q 'apparmor=unconfined "${CAP_ARGS\[@\]}"' "$S/tst-golden-canary"
chk "canary 가 ping·getcap·sftp-server 를 본다" bash -c "grep -q 'getcap' '$S/tst-golden-canary' && grep -q 'ping (회원 권한)' '$S/tst-golden-canary' && grep -q 'sftp-server (member-shell' '$S/tst-golden-canary'"
chk "신규 설치 dev-container.env 에 DEV_CAP_DROP_NET_RAW=1" grep -q '^DEV_CAP_DROP_NET_RAW=1$' "$H/kit/stages/30-config.sh"
chk "30-config 는 기존 dev-container.env 를 다시 쓰지 않는다(mk — 업데이트로 기본값이 바뀌지 않음)" grep -q '^mk "\$O/config/dev-container.env"' "$H/kit/stages/30-config.sh"
chk "Golden: ping 파일 capability 제거가 OS 업데이트 레이어 뒤·ENTRYPOINT 앞" bash -c "awk '/os-update.txt/{a=NR} /setcap -r \/usr\/bin\/ping/{b=NR} /^ENTRYPOINT/{c=NR} END{exit !(a && b>a && c>b)}' '$R/golden/Dockerfile'"
GV=$(cat "$R/golden/GOLDEN_VERSION")
chk "현재 Golden($GV) checks(1.3.1 부터) 가 ping 파일 capability·NET_RAW 없는 ping 을 본다" bash -c "grep -q 'getcap /usr/bin/ping' '$R/golden/releases/$GV.checks' && grep -q -- '--cap-drop NET_RAW --user ubuntu' '$R/golden/releases/$GV.checks'"
chk "canary: 키 없음이면 제거 안 함(=1 일 때만 제거)" grep -q '\[ "\$NR_DROP" != 1 \] || CAP_ARGS+=(--cap-drop NET_RAW)' "$S/tst-golden-canary"
chk "canary: ping 실패는 NET_RAW 설정과 무관하게 FAIL(1.9.1 — Golden 1.3.1 은 NET_RAW 없이 ping)" bash -c "! grep -q 'INFO  ping (회원 권한) 안 됨' '$S/tst-golden-canary' && grep -q 'elif \\[ \"\\\$NR_DROP\" = 1 \\]; then no \"ping (회원 권한)\"' '$S/tst-golden-canary' && grep -q 'else no \"ping (회원 권한)\"' '$S/tst-golden-canary'"
# canary 의 키 읽기(_k)가 실제로 값을 뽑는지
mkdir -p "$T/cfg"; printf 'DEV_CAP_DROP_NET_RAW=0\nDEV_PING_GROUP_RANGE="0 2147483647"\n' > "$T/cfg/dev-container.env"
sed -n '/^_k(){/p' "$S/tst-golden-canary" > "$T/k.sh"
chk "canary _k 가 값을 읽는다(따옴표 제거)" bash -c "_cf='$T/cfg/dev-container.env'; source '$T/k.sh'; [ \"\$(_k DEV_CAP_DROP_NET_RAW)\" = 0 ] && [ \"\$(_k DEV_PING_GROUP_RANGE)\" = '0 2147483647' ]"

echo "== 2. sftp → 컨테이너 안"
chk "ssh-entry: 호스트 sftp-server 를 직접 exec 하지 않는다" bash -c "! grep -q 'exec /usr/lib/openssh/sftp-server' '$S/tst-ssh-entry'"
chk "ssh-entry: sftp 는 member-shell --sftp" grep -q 'sftp-server|internal-sftp) exec sudo -n "$M" --sftp' "$S/tst-ssh-entry"
chk "sudoers 에 --sftp 한 항목" grep -q 'tst-member-shell --sftp$' "$R/host/sudoers/tst-member-container"
command -v visudo >/dev/null && chk "visudo -c (렌더된 sudoers)" visudo -cf "$R/host/sudoers/tst-member-container" >/dev/null || echo "  (visudo 없음 — 건너뜀)"
chk "member-shell --sftp: sftp-server 를 CMD 로, bash -l 을 거치지 않는다" bash -c "grep -q 'SFTP=1; CMD=(/usr/lib/openssh/sftp-server)' '$S/tst-member-shell' && grep -q 'SFTP == 0 && -t 0' '$S/tst-member-shell'"
chk "member-shell: 옛 Golden 이면 갱신 안내(호스트 sftp 로 되돌아가지 않는다)" grep -q '개발환경 갱신이 필요합니다' "$S/tst-member-shell"
chk "Golden Dockerfile 에 openssh-sftp-server" grep -q '^    openssh-sftp-server \\$' "$H/kit/tree/golden/Dockerfile"
# 동작: member-shell 을 가짜 root 에서 실행(--sftp·-c·무인자)
new_root "$R" "$T/fr"; M="$FR/member-shell"
sed -e "s#/srv/tst/users#$FR/srv/tst/users#g" "$S/tst-member-shell" > "$M"; chmod +x "$M"; mkdir -p "$FR/srv/tst/users/alice"
cat > "$FR/bin/docker" <<EOF2
#!/bin/bash
echo "docker \$*" >> "$FR/dk.log"
case "\$1" in inspect) echo true;; exec) [ -e "$FR/old" ] && [[ "\$*" == *"test -x"* ]] && exit 1;; esac
exit 0
EOF2
chmod +x "$FR/bin/docker"
cat > "$FR/bin/id" <<'EOF2'
#!/bin/bash
case "${1:-}" in -nG) echo "alice tst";; *) exit 0;; esac
EOF2
chmod +x "$FR/bin/id"
runm(){ : > "$FR/dk.log"; sed 's/^\[\[ "\${EUID}" -eq 0 \]\].*$//' "$M" > "$FR/m2"; PATH="$FR/bin:$PATH" SUDO_USER=alice bash "$FR/m2" "$@" </dev/null; echo "rc=$?" >> "$FR/dk.log"; }
runm --sftp
chk "--sftp: docker exec … -i(tty 없음) … sftp-server, bash 없음" bash -c "grep -q 'exec -i --user alice' '$FR/dk.log' && grep -q 'sftp-server\$' '$FR/dk.log' && ! grep -q 'bash' '$FR/dk.log'"
chk "--sftp: -w /workspace · HOME=/home/alice" bash -c "grep -q -- '-w /workspace' '$FR/dk.log' && grep -q 'HOME=/home/alice' '$FR/dk.log'"
touch "$FR/old"; runm --sftp 2>"$FR/err"
chk "옛 Golden: rc=1 + 갱신 안내, sftp-server 실행 안 함" bash -c "grep -q 'rc=1' '$FR/dk.log' && grep -q '갱신이 필요' '$FR/err' && ! grep -q 'exec -i' '$FR/dk.log'"
rm -f "$FR/old"; runm -c 'echo hi'
chk "-c 는 그대로 bash -lc" grep -q "bash -lc echo hi" "$FR/dk.log"

echo "== 3. 앱·Paseo 웹 지역 제한(GEO_APPS)"
cat > "$T/app.py" <<'PY'
import importlib.machinery, importlib.util, sys, types, os
sys.modules['bcrypt'] = types.ModuleType('bcrypt')
l = importlib.machinery.SourceFileLoader("a", sys.argv[1]); sp = importlib.util.spec_from_loader("a", l); m = importlib.util.module_from_spec(sp); l.exec_module(m)
print('geo' if 'import tst_geo' in m.block_text('myapp', 'alice', '10.0.0.5', 8100, 'public', '') else 'nogeo')
t = m.block_text('myapp', 'alice', '10.0.0.5', 8100, 'public', '')
print('order_ok' if t.index('import geo_allow') < t.index('import tst_geo') < t.index('handle @allowed') else 'order_bad') if 'tst_geo' in t else None
PY
appgeo(){ AI_APP_SITE_ENV="$1" python3 -I "$T/app.py" "$B/tst-app-sync" 2>&1 | tr '\n' ' '; }
: > "$T/s0.env"; printf 'GEO_APPS=0\n' > "$T/s1.env"; printf 'GEO_APPS=1\n' > "$T/s2.env"
chk "app-sync: site.env 에 키 없음 → import(기본 적용)·geo_allow 다음·handle 앞" bash -c "[ \"$(appgeo "$T/s0.env")\" = 'geo order_ok ' ]"
chk "app-sync: site.env 자체가 없어도 import" bash -c "[ \"$(appgeo "$T/none.env")\" = 'geo order_ok ' ]"
chk "app-sync: GEO_APPS=1 → import" bash -c "[ \"$(appgeo "$T/s2.env")\" = 'geo order_ok ' ]"
chk "app-sync: GEO_APPS=0 → import 없음" bash -c "[ \"$(appgeo "$T/s1.env")\" = 'nogeo ' ]"
# paseo-caddy(DRY) · paseo-caddy-sync(--check)
PC="$T/pc"; mkdir -p "$PC/bin" "$PC/caddy"
printf '#!/bin/bash\n[ "$1" = inspect ] && echo 10.1.2.3\nexit 0\n' > "$PC/bin/docker"; printf '#!/bin/bash\nexit 0\n' > "$PC/bin/caddy"; printf '#!/bin/bash\nexit 0\n' > "$PC/bin/systemctl"; chmod +x "$PC/bin/"*
echo '# test' > "$PC/caddy/Caddyfile"; echo '(geo_allow) {}' > "$PC/caddy/geo-allow.caddy"
pcadd(){ PATH="$PC/bin:$PATH" CADDY_DIR="$PC/caddy" DRY=1 SITE_ENV="$1" bash "$B/tst-paseo-caddy" add alice >/dev/null 2>&1; }
pcreal(){ PATH="$PC/bin:$PATH" CADDY_DIR="$PC/caddy" SITE_ENV="$1" bash "$B/tst-paseo-caddy" add alice >/dev/null 2>&1; }
pcreal "$T/s0.env"; MF="$PC/caddy/members.d/alice.caddy"
chk "paseo-caddy: 기본 → 블록에 import tst_geo, geo_allow 다음·handle 앞" bash -c "grep -q 'import tst_geo' '$MF' && [ \$(grep -n 'import geo_allow' '$MF' | cut -d: -f1) -lt \$(grep -n 'import tst_geo' '$MF' | cut -d: -f1) ] && [ \$(grep -n 'import tst_geo' '$MF' | cut -d: -f1) -lt \$(grep -n 'handle @allowed' '$MF' | cut -d: -f1) ] && grep -q '^	import tst_geo' '$MF'"
sy(){ PATH="$PC/bin:$PATH" CADDY_DIR="$PC/caddy" SITE_ENV="$1" bash "$B/tst-paseo-caddy-sync" --check 2>&1; }
chk "paseo-caddy-sync: 기본(GEO_APPS 없음)과 일치 → 고칠 것 없음" bash -c "[[ \"$(sy "$T/s0.env")\" == *'어긋난 블록 없음'* ]]"
chk "paseo-caddy-sync: GEO_APPS=0 으로 바뀌면 어긋남 감지" bash -c "[[ \"$(sy "$T/s1.env")\" == *'alice:'* ]]"
pcreal "$T/s1.env"
chk "paseo-caddy: GEO_APPS=0 → import 없음" bash -c "! grep -q 'tst_geo' '$MF' && grep -q 'reverse_proxy 10.1.2.3:6767' '$MF'"
chk "paseo-caddy-sync: GEO_APPS=0 블록은 일치" bash -c "[[ \"$(sy "$T/s1.env")\" == *'어긋난 블록 없음'* ]]"
chk "paseo-caddy-sync: 옛 블록(import 없음)은 기본 설정에서 어긋남(update 뒤 자동 복구 대상)" bash -c "[[ \"$(sy "$T/s0.env")\" == *'alice:'* ]]"

chk "90-verify: update·설치 끝에 paseo-caddy-sync 를 한 번(실패해도 경고만)" grep -q 'paseo-caddy-sync" >/dev/null 2>&1 || echo "경고: Paseo' "$H/kit/stages/90-verify.sh"
chk "90-verify 문법" bash -n "$H/kit/stages/90-verify.sh"
echo "== 4. 운영 계정 이름 누출"
chk "렌더 결과(트리)에 운영 계정 이름 없음" bash -c "! grep -rIP '(?<![A-Za-z0-9])${OPS}(?![A-Za-z0-9])' '$R'"
chk "export 트리(토큰 상태)에도 없음" bash -c "! grep -rIP '(?<![A-Za-z0-9])${OPS}(?![A-Za-z0-9])' '$T/tree'"
python3 -I "$H/kit/tests/render.py" "$T/tree" "$T/r2" --pfx myorg --domain my.example.net --admin-user alice >/dev/null
chk "다른 관리자 계정(alice)으로 렌더하면 alice" bash -c "grep -q 'AI_WS_ADMIN_USERS:-alice}' '$T/r2/golden/myorg-workspace-create' && grep -q 'AI_WS_ADMIN_USERS:-alice}' '$T/r2/host/scripts/myorg-workspace-create'"
finish
