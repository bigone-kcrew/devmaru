#!/usr/bin/env bash
# 1.9.3 시험 — 도메인을 바꿔 설치기를 다시 돌릴 때 회원 블록·n8n 주소·Golden 이 옛 도메인으로 남는 문제. VM 없이 가짜 도구로 돈다.
#   STAGES=<다른 stages 폴더> 로 수정 전 사본을 주면 실패해야 한다(음성 대조).
set -uo pipefail
H=$(cd "$(dirname "$0")/.." && pwd); ST=${STAGES:-$H/stages}; P=0; F=0
chk(){ local n=$1; shift; if "$@" >/dev/null 2>&1; then echo "  성공: $n"; P=$((P+1)); else echo "  실패: $n"; F=$((F+1)); fi; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
blk(){ sed -n "/^# >>> $2\( \|$\)/,/^# <<< $2\$/p" "$1"; }

# 가짜 도구: 호출을 기록하고, 성공하면 블록을 새 도메인으로 다시 쓴다. FAIL_<도구>=<회원> 이면 그 회원에서 실패
mkdir -p "$T/bin"
cat > "$T/bin/devmaru-site-caddy" <<'X'
#!/usr/bin/env bash
echo "site $1 $2" >> "$CALLS"; [ "${FAIL_SITE:-}" = "$2" ] && { echo "실패 — 원복함" >&2; exit 1; }
printf '# devmaru-site-caddy: %s (자동 생성 — 직접 수정하지 말 것)\n%s.%s {\n}\n' "$2" "$2" "${STALE_DOM:-$DOMAIN}" > "$C/sites.d/$2.caddy"
X
cat > "$T/bin/devmaru-paseo-caddy" <<'X'
#!/usr/bin/env bash
echo "paseo $1 $2 locked=${LOCKED:-0}" >> "$CALLS"; [ "${FAIL_PASEO:-}" = "$2" ] && { echo "dev-$2 의 IP 를 못 찾음" >&2; exit 1; }
printf '# devmaru-paseo-caddy: %s (자동 생성 — 직접 수정하지 말 것)\n%s.paseo.%s {\n}\n' "$2" "$2" "${STALE_DOM:-$DOMAIN}" > "$C/members.d/$2.caddy"
X
printf '#!/usr/bin/env bash\necho app-sync >> "$CALLS"\n' > "$T/bin/devmaru-app-sync"
printf '#!/usr/bin/env bash\nshift; LOCKED=1 exec "$@"\n' > "$T/bin/flock"
chmod +x "$T"/bin/*

run50(){ # 50-caddy 의 domain-resync 부분을 set -euo pipefail 로 실행
  ( set -euo pipefail; export C=$T/caddy SB=$T/bin PFX=devmaru DOMAIN=new.example.org CALLS=$T/calls PATH="$T/bin:$PATH"; eval "$(blk "$ST/50-caddy.sh" domain-resync)"; echo "끝까지 실행" ) > "$T/out" 2>&1; }
mk(){ # <폴더> <도구> <이름> <주소 접미사>
  printf '# devmaru-%s: %s (자동 생성 — 직접 수정하지 말 것)\n%s.%s {\n}\n' "$2" "$3" "$3" "$4" > "$T/caddy/$1/$3.caddy"; }
fresh(){ rm -rf "$T/caddy" "$T/calls"; mkdir -p "$T/caddy"/{sites.d,members.d,apps.d}; : > "$T/calls"; }

echo "== 50-caddy: 도메인이 바뀐 경우"
fresh
mk sites.d site-caddy alice old.example.org; mk sites.d site-caddy bob new.example.org
printf '# 관리자가 직접 쓴 블록\ncarol.old.example.org {\n}\n' > "$T/caddy/sites.d/carol.caddy"
mk members.d paseo-caddy alice paseo.old.example.org; mk members.d paseo-caddy bob paseo.new.example.org
printf '# devmaru-app-sync: blog (멤버 alice) — 자동 생성, 직접 수정하지 말 것\nblog.old.example.org {\n}\n' > "$T/caddy/apps.d/blog.caddy"
printf '# devmaru-app-sync: wiki (멤버 bob) — 자동 생성, 직접 수정하지 말 것\nwiki.old.example.org {\n}\n' > "$T/caddy/apps.d/wiki.caddy"
run50; RC=$?
chk "단계가 끝까지 실행된다" test "$RC" = 0
chk "옛 도메인 회원 웹 블록 → site-caddy add alice" grep -qx "site add alice" "$T/calls"
chk "이미 새 도메인인 bob 은 호출 없음" bash -c '! grep -q "bob" "$1"' _ "$T/calls"
chk "도구가 만들지 않은 블록(carol)은 건드리지 않음" bash -c '! grep -q "carol" "$1"' _ "$T/calls"
chk "Paseo 블록 → 락 아래 paseo-caddy add alice" grep -qx "paseo add alice locked=1" "$T/calls"
chk "app-sync 는 한 번만" test "$(grep -c '^app-sync$' "$T/calls")" = 1
chk "site-caddy 는 Paseo 락으로 감싸지 않는다" bash -c '! grep -q "^site.*locked" "$1"' _ "$T/calls"
chk "alice 블록이 새 도메인이 됨" grep -qx "alice.new.example.org {" "$T/caddy/sites.d/alice.caddy"

echo "== 50-caddy: 같은 도메인으로 다시 실행(업데이트)"
: > "$T/calls"; rm "$T/caddy/apps.d/"*; run50; RC=$?
chk "단계가 끝까지 실행된다" test "$RC" = 0
chk "도구 호출 없음" test ! -s "$T/calls"

echo "== 50-caddy: 첫 설치(블록 없음)"
fresh; run50; RC=$?
chk "단계가 끝까지 실행된다" test "$RC" = 0
chk "도구 호출 없음" test ! -s "$T/calls"

echo "== 50-caddy: 도구 실패는 경고만"
fresh; mk sites.d site-caddy alice old.example.org; mk sites.d site-caddy dave old.example.org; mk members.d paseo-caddy alice paseo.old.example.org
FAIL_SITE=alice FAIL_PASEO=alice run50; RC=$?
chk "실패해도 단계가 끝까지 실행된다" bash -c '[ "$1" = 0 ] && grep -q "끝까지 실행" "$2"' _ "$RC" "$T/out"
chk "경고와 수동 명령을 출력한다" bash -c 'grep -q "^경고: 회원 웹 블록이 옛 도메인으로 남음 — sudo devmaru-site-caddy add alice" "$1" && grep -q "^경고: Paseo 직접 연결 블록" "$1"' _ "$T/out"
chk "다음 회원(dave)은 계속 처리된다" grep -qx "site add dave" "$T/calls"
chk "도구 출력은 들여써서 «실패» 로 시작하지 않는다" bash -c '! grep -q "^실패" "$1"' _ "$T/out"
# 도구에 옛 도메인이 박혀 있는 경우(--only 로 20 단계를 건너뜀) — 블록이 안 바뀌었는데 «성공» 이라고 하면 안 된다
fresh; mk sites.d site-caddy alice old.example.org; mk members.d paseo-caddy alice paseo.old.example.org
printf '# devmaru-app-sync: blog (멤버 alice) — 자동 생성, 직접 수정하지 말 것\nblog.old.example.org {\n}\n' > "$T/caddy/apps.d/blog.caddy"
mk sites.d site-caddy dave old.example.org; mk sites.d site-caddy zed old.example.org   # 회원 3명: 첫 회원에서 grep 이 먼저 끝나도 오판하지 않아야 한다(pipefail+SIGPIPE)
STALE_DOM=old.example.org run50; RC=$?
chk "회원이 여럿이어도 모두 경고(SIGPIPE 오판 없음)" bash -c 'for m in alice dave zed; do grep -q "^경고: 회원 웹 블록이 옛 도메인으로 남음 — $m:" "$1" || exit 1; done; ! grep -q "^성공: 회원 웹 블록" "$1"' _ "$T/out"
chk "도구가 옛 도메인으로 쓰면 회원 웹·Paseo 는 «성공» 이 아니라 경고 + 20 단계 안내" bash -c '[ "$1" = 0 ] && ! grep -q "^성공: 회원 웹 블록" "$2" && ! grep -q "^성공: Paseo" "$2" && grep -q "^경고: 회원 웹 블록이 옛 도메인으로 남음 — alice: .*20 단계부터 전체를 다시 적용" "$2" && grep -q "^경고: Paseo 직접 연결 블록이 옛 도메인으로 남음 — alice" "$2"' _ "$RC" "$T/out"
rm -f "$T/bin/devmaru-site-caddy"; fresh; mk sites.d site-caddy alice old.example.org; run50; RC=$?
chk "도구가 없어도 경고만 하고 계속" bash -c '[ "$1" = 0 ] && grep -q "^경고: 회원 웹 블록" "$2"' _ "$RC" "$T/out"

echo "== 30-config: n8n.env 주소 세 키"
E=$T/env; mkdir -p "$E"
cat > "$E/n8n.env" <<'X'
DB_POSTGRESDB_PASSWORD=secretpw1
N8N_HOST=n8n.old.example.org
N8N_EDITOR_BASE_URL=https://n8n.old.example.org/
N8N_ENCRYPTION_KEY=secretkey2
N8N_WEBHOOK_URL=https://n8n.old.example.org/
N8N_RESTRICT_FILE_ACCESS_TO=/srv/devmaru/onboarding
X
cp "$E/n8n.env" "$T/n8n.orig"
run30(){ ( set -euo pipefail; export E N8N_HOST=$1; eval "$(blk "$ST/30-config.sh" n8n-host)"; echo "끝까지 실행" ) > "$T/out" 2>&1; }
run30 n8n.new.example.org; RC=$?
chk "단계가 끝까지 실행된다" test "$RC" = 0
chk "세 키가 새 주소" bash -c 'grep -qx "N8N_HOST=n8n.new.example.org" "$1" && grep -qx "N8N_EDITOR_BASE_URL=https://n8n.new.example.org/" "$1" && grep -qx "N8N_WEBHOOK_URL=https://n8n.new.example.org/" "$1"' _ "$E/n8n.env"
chk "다른 줄(비밀 포함)은 그대로 — 세 줄만 다름" test "$(diff "$T/n8n.orig" "$E/n8n.env" | grep -c '^>')" = 3
chk "비밀 값 보존" bash -c 'grep -qx "DB_POSTGRESDB_PASSWORD=secretpw1" "$1" && grep -qx "N8N_ENCRYPTION_KEY=secretkey2" "$1"' _ "$E/n8n.env"
chk "백업 사본을 남긴다" bash -c 'ls "$1"/n8n.env.bak.* | grep -q .' _ "$E"
cp "$E/n8n.env" "$T/n8n.after"; rm -f "$E"/n8n.env.bak.*; run30 n8n.new.example.org
chk "같은 주소면 바꾸지 않는다(백업도 없음)" bash -c 'cmp -s "$1" "$2" && ! ls "$3"/n8n.env.bak.* 2>/dev/null | grep -q .' _ "$T/n8n.after" "$E/n8n.env" "$E"
sed -i 's|^N8N_WEBHOOK_URL=.*|N8N_WEBHOOK_URL=https://hooks.custom.example.net/|' "$E/n8n.env"; run30 n8n.third.example.org
chk "직접 바꾼 WEBHOOK_URL 은 두고 기본값만 바꾼다" bash -c 'grep -qx "N8N_WEBHOOK_URL=https://hooks.custom.example.net/" "$1" && grep -qx "N8N_EDITOR_BASE_URL=https://n8n.third.example.org/" "$1"' _ "$E/n8n.env"

echo "== 60-golden: 이미지에 옛 도메인"
DC=$(sed -n '/^domain_check(){/,/fi; }$/p' "$ST/60-golden.sh")
chk "domain_check 함수가 있다" test -n "$DC"
mkdir -p "$T/opt/config"; printf 'GOLDEN_IMAGE=devmaru-dev:1.3.4\n' > "$T/opt/config/dev-container.env"
printf '#!/usr/bin/env bash\n[ -n "${DOCKER_OUT:-}" ] && echo "$DOCKER_OUT"; exit ${DOCKER_RC:-0}\n' > "$T/bin/docker"; chmod +x "$T/bin/docker"
run60(){ ( set -uo pipefail; export PATH="$T/bin:$PATH"; O=$T/opt PFX=devmaru DOMAIN=new.example.org KIT=/opt/devmaru-kit IMG=$1; eval "$DC"; domain_check; echo "끝까지 실행" ) > "$T/out" 2>&1; }
DOCKER_OUT=old.example.org run60 devmaru-dev:1.3.4
chk "옛 도메인이면 경고와 재빌드 명령" bash -c 'grep -q "^경고: 회원 개발환경 이미지(devmaru-dev:1.3.4)에 옛 도메인(old.example.org)" "$1" && grep -q "GOLDEN_REBUILD=1 python3 /opt/devmaru-kit/bin/devmaru-install --config /etc/devmaru/site.env --yes --only 60" "$1" && grep -q "devmaru-member-update-all" "$1"' _ "$T/out"
DOCKER_OUT=old.example.org run60 devmaru-dev:1.3.3
chk "승격 이미지면 golden rc·promote 안내" grep -q "devmaru-golden rc" "$T/out"
DOCKER_OUT=new.example.org run60 devmaru-dev:1.3.4
chk "같은 도메인이면 경고 없음" bash -c '! grep -q "^경고" "$1" && grep -q "끝까지 실행" "$1"' _ "$T/out"
DOCKER_RC=1 run60 devmaru-dev:1.3.4
chk "이미지를 못 읽으면 경고 없이 계속" bash -c '! grep -q "^경고" "$1" && grep -q "끝까지 실행" "$1"' _ "$T/out"
chk "60-golden 의 두 통과 경로가 domain_check 를 부른다" test "$(grep -c 'move_pointer; domain_check' "$ST/60-golden.sh")" = 2

echo "== 결과: 통과 $P · 실패 $F"; [ "$F" = 0 ]
