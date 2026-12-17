#!/usr/bin/env bash
# 안내 페이지(/open) 시험(도커 불필요): open.html 스크립트·CSP 해시(node) + vault.caddy 구조·헤더·허용 목록 정적 검사. 이식: vault 키트 test-open-page.sh. 실행: bash kit/tests/obsidian_open_test.sh
set -uo pipefail
W=$(mktemp -d); trap "rm -rf \"\$W\"" EXIT
source "$(dirname "$0")/obsidian_layout.sh"; KIT=$W/k; obsidian_layout "$KIT" || exit 1; F=$KIT/caddy/vault.caddy; FAIL=0
ok() { echo "PASS  $*"; }; bad() { echo "FAIL  $*"; FAIL=$((FAIL+1)); }
chk() { local m=$1; shift; if "$@"; then ok "$m"; else bad "$m"; fi; }
if command -v node >/dev/null; then node "$(dirname "$0")/obsidian_open_page.js" "$KIT"; rc=$?; [ $rc = 0 ] || FAIL=$((FAIL+1)); else echo "SKIP  node 없음 — 스크립트 시험 생략"; fi
chk "vault.caddy: /open 처리(handle)가 404 허용 목록 respond 보다 앞" bash -c 'a=$(grep -nP "^\thandle @vault_open" "$0" | cut -d: -f1); b=$(grep -nP "^\trespond @vault_denied 404" "$0" | cut -d: -f1); c=$(grep -nP "^\treverse_proxy" "$0" | head -1 | cut -d: -f1); [ -n "$a" ] && [ "$a" -lt "$b" ] && [ "$b" -lt "$c" ]' "$F"
chk "매처: GET HEAD 만 · path /open /open/ 만" bash -c 'sed -n "/^\t@vault_open {/,/^\t}/p" "$0" | tr -d "\t" | tr "\n" " " | grep -qx "@vault_open { method GET HEAD path /open /open/ } "' "$F"
for h in 'Cache-Control "no-store"' 'Referrer-Policy "no-referrer"' 'X-Robots-Tag "noindex, nofollow"' 'X-Content-Type-Options "nosniff"' 'X-Frame-Options "DENY"'; do
  chk "헤더: $h" bash -c 'sed -n "/handle @vault_open {/,/^\t}/p" "$0" | grep -qF -- "$1"' "$F" "$h"; done
for d in "default-src 'none'" "base-uri 'none'" "form-action 'none'" "frame-ancestors 'none'"; do
  chk "CSP: $d" bash -c 'sed -n "/handle @vault_open {/,/^\t}/p" "$0" | grep -P "^\t\t\tContent-Security-Policy" | grep -qF -- "$1"' "$F" "$d"; done
chk "고정 파일만: root=/usr/local/libexec/tst-vault · rewrite * /open.html · file_server 1개(browse 없음) · 다른 곳에 file_server 없음" bash -c 'b=$(sed -n "/handle @vault_open {/,/^\t}/p" "$0"); grep -qP "^\t\troot \* /usr/local/libexec/tst-vault$" <<<"$b" && grep -qP "^\t\trewrite \* /open.html$" <<<"$b" && [ "$(grep -c file_server <<<"$b")" = 1 ] && ! grep -q browse "$0" && [ "$(grep -c "^[^#]*file_server" "$0")" = 1 ]' "$F"
chk "중괄호 균형" bash -c '[ "$(grep -o "{" "$0" | wc -l)" = "$(grep -o "}" "$0" | wc -l)" ]' "$F"
# 허용 목록(404 판정)은 그대로이고 /open 은 거기에 들어가지 않는다 → GET/HEAD 외 메서드·다른 경로는 404, CouchDB 로 가지 않음
chk "허용 목록 정규식은 /open·/open/·/open.html·/openx 를 허용하지 않음(비 GET 은 404, 프록시 불가)" python3 -I - "$F" <<'PY'
import re, sys
t = open(sys.argv[1]).read()
rx = re.search(r'^\t\tpath_regexp (\^/\(_session\)\?\$\|\^/vault-\[a-z0-9_-\]\+\(/\.\*\)\?\$)$', t, re.M); assert rx, "허용 목록 정규식이 바뀜"
r = re.compile(rx.group(1))
for p in ('/open', '/open/', '/open.html', '/openx', '/open/x'): assert not r.search(p), p
for p in ('/', '/_session', '/vault-x', '/vault-x/_all_docs'): assert r.search(p), p
for d in ('/_utils', '/_node', '/_config', '/_users', '/_all_dbs'): assert not r.search(d), d
PY
chk "기존 차단 블록 그대로: H3 관리자 자격·쿠키·DB 쓰기·_design 쓰기·tst_geo·access_log·프록시 헤더 제거" bash -c 'for s in "import access_log" "import tst_geo" "@vault_admin_cred" "@vault_admin_cookie" "respond @vault_dbwrite 403" "respond @vault_designwrite 403" "header_up -X-Auth-CouchDB-UserName" "header_up -X-Auth-CouchDB-Token"; do grep -qF -- "$s" "$0" || { echo "없음: $s"; exit 1; }; done' "$F"
chk "access_log·tst_geo 가 handle 보다 먼저(국외 차단이 /open 에도 적용)" bash -c 'a=$(grep -n "import tst_geo" "$0" | cut -d: -f1); b=$(grep -n "handle @vault_open" "$0" | cut -d: -f1); [ "$a" -lt "$b" ]' "$F"
chk "쿼리 문자열 사용 없음: open.html 은 location.search·URLSearchParams 를 쓰지 않음" bash -c '! grep -qE "location\.search|URLSearchParams|document\.referrer" "$0/caddy/open.html"' "$KIT"
if command -v caddy >/dev/null; then T=$(mktemp -d); { echo '(access_log) {'; echo '}'; echo '(tst_geo) {'; echo '}'; sed "s#/usr/local/libexec/tst-vault#$T#" "$F"; } > "$T/Caddyfile"; chk "caddy validate" caddy validate --adapter caddyfile --config "$T/Caddyfile"; rm -rf "$T"
else echo "SKIP  caddy 명령 없음 — caddy validate 생략(설치기가 apply 때, tests/docker/obsidian-security.sh 가 도커에서 검증)"; fi
echo "== 결과(obsidian_open_test.sh): 실패 $FAIL =="; [ $FAIL = 0 ]
