#!/usr/bin/env bash
# Task 3 시험: vault.caddy 경로 허용 목록·국외 차단·장시간 _changes·접근 로그. 일회용 컨테이너만(vtask3-*).
# VM·docker 전용(run-all 대상 아님): bash kit/tests/docker/obsidian-security.sh   (docker 그룹, sudo 불필요)
# Caddy 는 CouchDB 컨테이너의 네트워크 이름공간을 같이 써서 조각의 127.0.0.1:{$VAULT_PORT} 를 그대로 시험한다.
# 보안 검토 반영: 관리자 이름은 무작위(vadm-…), Caddy 에는 tst-vault-couchdb-init --caddy-env 접두어를 환경으로 준다.
#   프록시 우회 «통제군»(경로 차단이 Caddy 때문임을 보장)은 별도 서버 관리자 «ctl»(차단 접두어와 무관) 자격으로 한다.
# tst_geo 는 시험용 대역(헤더 X-Test-Foreign: 1 → 403, 운영 스니펫과 같은 handle 모양), access_log 는 운영 필터 사본.
set -uo pipefail
source "$(dirname "$0")/../obsidian_layout.sh"; KIT=$(mktemp -d)/k; obsidian_layout "$KIT" || exit 1; FRAG=$KIT/caddy/vault.caddy
W=${W:-$HOME/vtask3/run}; P=vtask3; FAIL=0
CADDY=caddy:2.11.9-alpine@sha256:0bbb055bda6793c999bde78b1b5ce3e89f829fb031af2cf50056ea1246559fee
COUCH=couchdb:3@sha256:7a230ebf27b5889f263108ea3d3bb37ae3337302c4a40520ded6571690425214
H=vault.example.org; CODEF='%{http_code}'
cleanup() { docker rm -fv $P-caddy $P-couch >/dev/null 2>&1; rm -rf "$W"; }
trap cleanup EXIT
ok()  { echo "PASS  $*"; }
bad() { echo "FAIL  $*"; FAIL=$((FAIL+1)); }
die() { echo "ABORT $*"; exit 99; }
rnd() { head -c18 /dev/urandom | base64 | tr '+/' '-_' | tr -d =; }
cdb() { docker exec -i $P-couch sh -c 'curl -sS -u "$COUCHDB_USER:$COUCHDB_PASSWORD" -H "Content-Type: application/json" "$@"' _ "$@"; }

[ -f "$FRAG" ] || die "조각 없음: $FRAG"
mkdir -p "$W/caddy/sites.d" "$W/caddy/vault-lib"; chmod 700 "$W"; sed "s#/usr/local/libexec/tst-vault#/etc/caddy/vault-lib#" "$FRAG" > "$W/caddy/sites.d/vault.caddy"; cp "$KIT/caddy/open.html" "$W/caddy/vault-lib/open.html"; chmod 755 "$W/caddy" "$W/caddy/vault-lib"; chmod 644 "$W/caddy/vault-lib/open.html"   # /open 은 libexec 의 고정 파일(시험에서는 /etc/caddy/vault-lib)

# --- 시험용 Caddyfile: 운영 access_log 필터 사본 + tst_geo 대역 + 실제 조각 ---
cat > "$W/caddy/stub.caddy" <<'EOF'
(access_log) {
	log {
		output file /tmp/access.log {
			mode 644
			roll_size 50MiB
			roll_keep 10
			roll_keep_for 720h
		}
		format filter {
			wrap json
			fields {
				request>headers delete
				request>uri regexp \?.* ""
				resp_headers>Set-Cookie delete
				resp_headers>Location delete
			}
		}
	}
}
EOF
cat > "$W/caddy/Caddyfile" <<'EOF'
{
	admin off
	local_certs
	skip_install_trust
}
import /etc/caddy/stub.caddy
(tst_geo) {
	@kr_foreign header X-Test-Foreign 1
	handle @kr_foreign {
		respond "Forbidden" 403
	}
}
import /etc/caddy/sites.d/*.caddy
EOF

# --- caddy validate: 실제 운영 kr-guard.caddy(공개 IP 목록, 읽기만)와 조각 ---
if [ -r /etc/caddy/kr-guard.caddy ]; then
  cp /etc/caddy/kr-guard.caddy "$W/caddy/kr-guard.caddy"
  printf '{\n\tadmin off\n}\nimport /etc/caddy/stub.caddy\nimport /etc/caddy/kr-guard.caddy\nimport /etc/caddy/sites.d/*.caddy\n' > "$W/caddy/Caddyfile.real"
  if docker run --rm --name $P-validate -v "$W/caddy:/etc/caddy:ro" $CADDY caddy validate --adapter caddyfile --config /etc/caddy/Caddyfile.real >"$W/validate.log" 2>&1
  then ok "caddy validate (운영 kr-guard.caddy + 조각)"; else bad "caddy validate"; tail -5 "$W/validate.log"; fi
else echo "SKIP  /etc/caddy/kr-guard.caddy 없음(서버 밖) — 운영 스니펫 validate 생략"; fi

# --- 일회용 CouchDB(require_valid_user, 회원 2명) + Caddy ---
export COUCHDB_USER=vadm-$(head -c5 /dev/urandom | od -An -tx1 | tr -d ' \n') COUCHDB_PASSWORD=$(rnd); PX=$(rnd); PY=$(rnd); PZ=$(rnd); PC=$(rnd)
ADM=$COUCHDB_USER
docker run -d --name $P-couch --memory 256m -e COUCHDB_USER -e COUCHDB_PASSWORD -p 127.0.0.1::443 $COUCH >/dev/null || die couch
for i in $(seq 30); do [ "$(cdb -o /dev/null -w '%{http_code}' http://localhost:5984/_up 2>/dev/null)" = 200 ] && break; sleep 2; done
cdb -X POST http://localhost:5984/_cluster_setup -d '{"action":"enable_single_node","bind_address":"0.0.0.0","username":"'$ADM'","password":"'$COUCHDB_PASSWORD'","singlenode":true}' >/dev/null
cdb -X PUT http://localhost:5984/_node/_local/_config/chttpd/require_valid_user -d '"true"' >/dev/null
cdb -X PUT http://localhost:5984/_node/_local/_config/chttpd_auth/require_valid_user -d '"true"' >/dev/null
# CouchDB 는 longpoll timeout 을 changes_timeout(기본 60000)으로 자른다 — 프록시 절단 시험을 위해 일회용에서만 올림
cdb -X PUT http://localhost:5984/_node/_local/_config/httpd/changes_timeout -d '"120000"' >/dev/null
cdb -X PUT http://localhost:5984/_node/_local/_config/chttpd/changes_timeout -d '"120000"' >/dev/null
cdb -X PUT http://localhost:5984/_node/_local/_config/chttpd/enable_cors -d '"true"' >/dev/null
cdb -X PUT http://localhost:5984/_node/_local/_config/cors/origins -d '"app://obsidian.md,capacitor://localhost,http://localhost"' >/dev/null
cdb -X PUT http://localhost:5984/_node/_local/_config/cors/credentials -d '"true"' >/dev/null
cdb -X PUT http://localhost:5984/_node/_local/_config/cors/methods -d '"GET, PUT, POST, HEAD, DELETE"' >/dev/null
cdb -X PUT http://localhost:5984/_node/_local/_config/cors/headers -d '"accept, authorization, content-type, origin, referer"' >/dev/null
cdb -X PUT http://localhost:5984/_node/_local/_config/admins/ctl -d '"'$PC'"' >/dev/null
cdb -X PUT http://localhost:5984/_users/org.couchdb.user:v_z -d '{"name":"v_z","password":"'$PZ'","roles":[],"type":"user"}' >/dev/null
for u in x y; do
  pw=$PX; [ $u = y ] && pw=$PY
  cdb -X PUT http://localhost:5984/_users/org.couchdb.user:v_$u -d '{"name":"v_'$u'","password":"'$pw'","roles":[],"type":"user"}' >/dev/null
  cdb -X PUT http://localhost:5984/vault-$u >/dev/null
  cdb -X PUT http://localhost:5984/vault-$u/_security -d '{"admins":{"names":[],"roles":[]},"members":{"names":["v_'$u'"],"roles":[]}}' >/dev/null
done
ENVF_T=$W/vault.env; ( umask 077; printf 'COUCHDB_USER=%s\nCOUCHDB_PASSWORD=x\n' "$ADM" > "$ENVF_T" )
eval "export $("$KIT/bin/tst-vault-couchdb-init" --caddy-env "$ENVF_T" | tr '\n' ' ')"
docker run -d --name $P-caddy --memory 256m --network container:$P-couch -e VAULT_PORT=5984 -e VAULT_ADMIN_AUTH_PFX -e VAULT_ADMIN_COOKIE_PFX \
  -v "$W/caddy:/etc/caddy:ro" $CADDY caddy run --adapter caddyfile --config /etc/caddy/Caddyfile >/dev/null || die caddy
PORT=$(docker port $P-couch 443/tcp | head -1 | sed 's/.*://')
# 인증 헤더는 0600 파일로만(argv·출력에 비밀 없음)
umask 077
printf 'Authorization: Basic %s\n' "$(printf '%s:%s' "$ADM" "$COUCHDB_PASSWORD" | base64 -w0)" > "$W/h-admin"
printf 'Authorization: Basic %s\n' "$(printf 'ctl:%s' "$PC" | base64 -w0)" > "$W/h-ctl"
printf 'Authorization: Basic %s\n' "$(printf 'v_x:%s' "$PX" | base64 -w0)" > "$W/h-x"
printf 'Authorization: Basic %s\n' "$(printf 'v_y:%s' "$PY" | base64 -w0)" > "$W/h-y"
printf '{"name":"v_x","password":"%s"}' "$PX" > "$W/login.json"
umask 022
# c <인증파일|-> <원문 경로> [curl 인자...] → 상태코드 (본문은 $W/body)
c() { local a=$1 p=$2; shift 2; local ah=(); [ "$a" != - ] && ah=(-H "@$W/h-$a")
  curl -sk --path-as-is --resolve $H:$PORT:127.0.0.1 "${ah[@]}" -o "${OUT:-$W/body}" -w "${WF:-$CODEF}" "$@" "https://$H:$PORT$p"; }
for i in $(seq 30); do [ "$(c - /_session)" != 000 ] && break; sleep 1; done
[ "$(c - /_session)" = 000 ] && { docker logs $P-caddy 2>&1 | tail -5; die "caddy 응답 없음"; }

# --- 장시간 _changes(longpoll 75초)를 먼저 띄워 두고 나머지 시험과 병행(쓰기가 없는 vault-y 에서) ---
( OUT=$W/longpoll.body WF='%{http_code} %{time_total}' c y '/vault-y/_changes?feed=longpoll&timeout=75000&since=now' > "$W/longpoll.out" ) &
LP=$!

echo "== 안내 페이지 /open: GET 200 + 정확한 헤더, HEAD 200, 다른 메서드·변형 경로 404, 다른 경로는 그대로 =="
H1=$W/open.hdr; r=$(WF=$CODEF OUT=$W/open.body c - /open -D "$H1")
[ "$r" = 200 ] && ok "GET /open → 200" || bad "GET /open → $r"
[ "$(WF=$CODEF OUT=$W/open2.body c - /open/)" = 200 ] && ok "GET /open/ → 200" || bad "GET /open/ 가 200 이 아님"
cmp -s "$W/open.body" "$KIT/caddy/open.html" && ok "/open 본문 = open.html 그대로" || bad "/open 본문이 open.html 과 다름"
for h in 'cache-control: no-store' 'referrer-policy: no-referrer' 'x-robots-tag: noindex, nofollow' 'x-content-type-options: nosniff' 'x-frame-options: DENY' "content-security-policy: default-src 'none'; script-src 'sha256-" "style-src 'sha256-" "frame-ancestors 'none'"; do
  grep -qiF -- "$h" "$H1" && ok "헤더 $h" || bad "헤더 없음: $h"; done
r=$(WF=$CODEF OUT=/dev/null c - /open -I); [ "$r" = 200 ] && ok "HEAD /open → 200" || bad "HEAD /open → $r"
for m in POST PUT DELETE; do r=$(c - /open -X $m); [ "$r" = 404 ] && ok "$m /open → 404" || bad "$m /open → $r (기대 404)"; done
for p in /open.html /openx /open/x; do r=$(c - $p); [ "$r" = 404 ] && ok "GET $p → 404" || bad "GET $p → $r (기대 404)"; done
r=$(c - /OPEN); [ "$r" = 200 ] && ok "/OPEN → 200(Caddy path 매처는 대소문자 무시 — 같은 정적 페이지, 무해)" || bad "/OPEN → $r (기대 200)"
r=$(c - /_utils); [ "$r" = 404 ] && ok "/open 추가 뒤에도 /_utils → 404" || bad "/_utils → $r"
r=$(c - /vault-x); [ "$r" = 401 ] && ok "/open 추가 뒤에도 /vault-x 무인증 → 401" || bad "/vault-x → $r"
r=$(c admin /vault-x); [ "$r" = 403 ] && ok "/open 추가 뒤에도 관리자 자격 → 403(H3)" || bad "관리자 자격 /vault-x → $r"
echo "== 통제군: 서버 관리자 ctl 자격(이름이 차단 접두어와 다름)은 프록시를 통과함(아래 404 가 Caddy 차단임을 보장) =="
r=$(c ctl /vault-x); [ "$r" = 200 ] && ok "ctl /vault-x → 200" || bad "ctl /vault-x → $r (기대 200)"
r=$(c ctl /_session); [ "$r" = 200 ] && ok "ctl /_session → 200" || bad "ctl /_session → $r"

echo "== 관리 경로·우회 시도: 서버 관리자(ctl) 자격을 실어도 Caddy 에서 차단(400/404) =="
BLOCK=(
  /_utils /_utils/ /_utils/index.html /_node/_local/_config /_node/nonode@nohost/_config /_node/_local/_stats /_config
  /_users /_users/_all_docs /_replicator /_all_dbs /_cluster_setup /_membership /_up /_uuids /_active_tasks
  /_db_updates /_dbs_info /_scheduler/jobs /_stats /_reshard /_global_changes /_session/ /_sessionX /vault- /vault-/_all_docs
  //_users ///_all_dbs /%5Fusers /%5fall_dbs /%2F_users /%2f_all_dbs /./_users /_users/. /_all_dbs/
  /vault-x/../_users /vault-x/%2e%2e/_users /vault-x/%2E%2E/_all_dbs /vault-x/..%2f_users /vault-x%2f..%2f_users
  /vault-x/./../_all_dbs /vault-x/.%2e/_users /vault-x/%2e./_users '/vault-x\..\_users' /vault-x%5c..%5c_users
  /_users/../vault-x /_node/_local/_config/../../../vault-x /_utils/../vault-x /_utils/%2e%2e/vault-x /_all_dbs/%2e%2e/vault-x
  '/_users;/../vault-x' '/vault-x;/../_users' /_users%3b/../vault-x /%2Fvault-x //vault-x /vault-%78 /%76ault-x
  /VAULT-x /Vault-x/_all_docs /vault-X /vault-x%00/../_users /vault-x%2F_security
  /vault-x/_security /vault-x/_security/ /vault-x/%5Fsecurity /vault-x/_securit%79 /vault-x//_security /vault-x/x/../_security
  /vault-x/_security/.. /vault-x/_security/%2e%2e /vault-x/_compact /vault-x/_compact/x /vault-x/_purge /vault-x/_revs_limit
  /vault-x/_view_cleanup /vault-x/_security?x=1 /vault-y/../_users
)
for p in "${BLOCK[@]}"; do
  r=$(c ctl "$p"); case $r in 400|404) ok "$r $p";; *) bad "$r $p (기대 400/404)"; head -c 150 "$W/body"; echo;; esac
done
# 절대형 요청 대상·OPTIONS *
r=$(c ctl / --http1.1 --request-target "http://$H/_all_dbs"); case $r in 400|404) ok "$r 절대형 http://$H/_all_dbs";; *) bad "$r 절대형 _all_dbs";; esac
r=$(c ctl / --http1.1 --request-target "https://$H:$PORT/_users"); case $r in 400|404) ok "$r 절대형 https://…/_users";; *) bad "$r 절대형 _users";; esac
# OPTIONS * 는 Go http 서버가 직접 빈 200 으로 답한다(Caddy 처리기·CouchDB 까지 가지 않음) → CouchDB 흔적이 없어야 함
r=$(c ctl / --http1.1 -X OPTIONS --request-target '*' -D "$W/hdr")
if [ ! -s "$W/body" ] && ! grep -qi couchdb "$W/hdr"; then ok "$r OPTIONS * (빈 응답, CouchDB 미도달)"; else bad "$r OPTIONS * CouchDB 도달"; fi
echo "== 회원 경로: LiveSync 가 쓰는 끝점은 통과(CouchDB 가 판정) =="
J=(-H 'Content-Type: application/json')
exp() { local want=$1 a=$2 p=$3; shift 3; local r; r=$(c $a "$p" "$@"); [ "$r" = "$want" ] && ok "$r $a ${p%%\?*}" || { bad "$r $a $p (기대 $want)"; head -c 150 "$W/body"; echo; }; }
exp 401 -  /
exp 401 -  /vault-x
exp 401 -  '/vault-x/_changes?feed=longpoll&timeout=1000'
exp 200 x  /
exp 200 x  /_session
exp 200 x  /vault-x
exp 403 x  /vault-y
exp 403 y  /vault-x/_all_docs
exp 200 x  /vault-x/_all_docs
exp 201 x  /vault-x/_local/livesync-test -X PUT "${J[@]}" -d '{"v":1}'
exp 200 x  /vault-x/_local/livesync-test
exp 201 x  /vault-x/_bulk_docs -X POST "${J[@]}" -d '{"docs":[{"_id":"h:abc","data":"x"}]}'
exp 200 x  /vault-x/_bulk_get -X POST "${J[@]}" -d '{"docs":[{"id":"h:abc"}]}'
exp 200 x  /vault-x/_revs_diff -X POST "${J[@]}" -d '{"h:abc":["1-x"]}'
exp 200 x  '/vault-x/_all_docs?keys=%5B%22h%3Aabc%22%5D'
exp 200 x  '/vault-x/_changes?style=all_docs&limit=5'
exp 201 x  /vault-x/_ensure_full_commit -X POST "${J[@]}"
exp 200 x  /vault-x/_find -X POST "${J[@]}" -d '{"selector":{"_id":{"$gt":null}},"limit":1}'
exp 200 x  /vault-x/h%3Aabc
exp 201 x  /vault-x/%ED%95%9C%EA%B8%80%2Fnote.md -X PUT "${J[@]}" -d '{"v":1}'
exp 200 x  /_session -X POST "${J[@]}" --data-binary "@$W/login.json"
exp 204 -  /vault-x/_changes -X OPTIONS -H "Origin: app://obsidian.md" -H 'Access-Control-Request-Method: GET'

# 메서드 바꿔도 차단(PUT/POST) — 뚫리면 설정이 바뀌므로 회원 시험 뒤에 둔다
r=$(c ctl /_node/_local/_config/chttpd/require_valid_user -X PUT -d '"false"'); [ "$r" = 404 ] && ok "404 PUT _config" || bad "$r PUT _config"
r=$(c ctl /vault-x/_security -X PUT -H 'Content-Type: application/json' -d '{}'); [ "$r" = 404 ] && ok "404 PUT /vault-x/_security" || bad "$r PUT _security"
r=$(c ctl /_users -X POST -H 'Content-Type: application/json' -d '{}'); [ "$r" = 404 ] && ok "404 POST /_users" || bad "$r POST /_users"


echo "== H3: 관리자 자격은 프록시에서 403 (이름은 무작위 $ADM, 접두어는 --caddy-env) =="
exp 403 admin /
exp 403 admin /vault-x
exp 403 admin /_session
exp 403 admin /vault-x/_all_docs
exp 403 admin /vault-x -X DELETE
exp 403 admin /vault-new -X PUT
exp 403 - /_session -H "Authorization: Basic $(printf '%s:wrong' "$ADM" | base64 -w0)"   # 틀린 비밀번호도 CouchDB 에 닿기 전에 403(잠금 대상 아님)
( umask 077; printf 'authorization:   bAsIc %s\n' "$(printf '%s:%s' "$ADM" "$COUCHDB_PASSWORD" | base64 -w0)" > "$W/h-admin-lc" )
exp 403 admin-lc /vault-x
# 관리자 AuthSession 쿠키(서버 안에서 로그인해 얻음)도 프록시에서 403
AC=$(docker exec $P-couch sh -c 'curl -s -D - -o /dev/null -X POST -H "Content-Type: application/json" -d "{\"name\":\"$COUCHDB_USER\",\"password\":\"$COUCHDB_PASSWORD\"}" http://127.0.0.1:5984/_session' | tr -d '\r' | sed -n 's/^[Ss]et-[Cc]ookie: \(AuthSession=[^;]*\).*/\1/p')
( umask 077; printf 'Cookie: x=1; %s\n' "$AC" > "$W/h-cookie" )
[ -n "$AC" ] && ok "관리자 AuthSession 쿠키 확보(값 비표시, 직접 접속 시 유효성은 아래)" || bad "관리자 쿠키 확보 실패"
r=$(docker exec -i $P-couch sh -c 'curl -s -o /dev/null -w %{http_code} -H "@/dev/stdin" http://127.0.0.1:5984/vault-x' < "$W/h-cookie"); [ "$r" = 200 ] && ok "(통제군) 같은 쿠키는 CouchDB 직접 접속에서 유효 200" || bad "통제군 쿠키 직접 $r"
exp 403 - /vault-x -H "@$W/h-cookie"
exp 403 - /_session -H "@$W/h-cookie"
echo "-- 회원 경로는 영향 없음"
exp 200 x /vault-x
exp 200 x /_session
exp 201 x /vault-x/_bulk_docs -X POST "${J[@]}" -d '{"docs":[{"_id":"h:h3","data":"x"}]}'
echo "-- DB 생성·삭제·_design 쓰기 차단(회원·ctl 모두 Caddy 에서 403), 실제로 지워지지 않음"
exp 403 x /vault-x -X DELETE
exp 403 x /vault-x/ -X DELETE
exp 403 x /vault-new2 -X PUT
exp 403 ctl /vault-x -X DELETE
exp 403 ctl /vault-x/ -X DELETE
exp 403 ctl /vault-new3 -X PUT
exp 403 ctl /vault-x/_design/t -X PUT "${J[@]}" -d '{"views":{}}'
exp 403 ctl /vault-x/%5Fdesign/t -X PUT "${J[@]}" -d '{"views":{}}'
exp 403 ctl /vault-x/_design%2Ft -X PUT "${J[@]}" -d '{"views":{}}'
exp 403 ctl /vault-x/_design/t -X DELETE
exp 403 ctl /vault-x/_design/t -X COPY -H 'Destination: _design/u'
exp 404 x /vault-x/_design/t   # 읽기는 막지 않음(없으면 CouchDB 404)
exp 200 ctl /vault-x
exp 200 x /vault-x/_all_docs
echo "== H1: 로그인 잠금(enforce)은 접속 IP 별 — 프록시 경유로도 한 사용자가 남을 잠그지 못함 =="
for i in 1 2 3 4 5 6; do c - /_session -H "Authorization: Basic $(printf 'v_z:bad%s' $i | base64 -w0)" >/dev/null; done
printf 'Authorization: Basic %s\n' "$(printf 'v_z:%s' "$PZ" | base64 -w0)" > "$W/h-z"
exp 403 z /_session   # 같은 접속 IP 는 잠김(무차별 대입 방어 유지)
exp 403 z /_session -H 'X-Forwarded-For: 9.9.9.9'   # XFF 위조로 못 피함(Caddy 가 덮어씀)
exp 200 x /_session   # 다른 사용자는 영향 없음
for i in 1 2 3 4 5 6; do c - /_session -H "Authorization: Basic $(printf '%s:bad%s' "$ADM" $i | base64 -w0)" >/dev/null; done
r=$(docker exec $P-couch sh -c 'curl -s -o /dev/null -w %{http_code} -u "$COUCHDB_USER:$COUCHDB_PASSWORD" http://127.0.0.1:5984/_session'); [ "$r" = 200 ] && ok "프록시로 관리자 비밀번호 6회 틀려도 관리자 잠기지 않음(직접 200)" || bad "관리자 잠김? $r"


echo "== 국외(tst_geo 대역) → 403, 관리 경로도 403(경로 존재 노출 없음) =="
exp 403 x /vault-x -H 'X-Test-Foreign: 1'
exp 403 ctl /_users -H 'X-Test-Foreign: 1'
exp 403 - /_session -H 'X-Test-Foreign: 1'

echo "== 접근 로그: 쿼리·인증·쿠키 없음 =="
c x '/vault-x/_all_docs?vtq=QSECRETQ123' -H 'Cookie: AuthSession=COOKIESECRET123' >/dev/null
sleep 1
docker exec $P-caddy cat /tmp/access.log > "$W/access.log" 2>/dev/null
B64X=$(sed 's/^Authorization: Basic //' "$W/h-x"); B64A=$(sed 's/^Authorization: Basic //' "$W/h-admin")
[ -s "$W/access.log" ] && grep -q '"uri":"/vault-x/_all_docs"' "$W/access.log" && ok "로그 기록됨(경로만)" || bad "접근 로그 없음/경로 없음"
leak=0; n=0
for s in QSECRETQ123 vtq= COOKIESECRET123 AuthSession Authorization '"Cookie"' "$B64X" "$B64A" "$PX" "$COUCHDB_PASSWORD" 'feed=longpoll' '"headers"'; do
  grep -qF -- "$s" "$W/access.log" && { leak=1; bad "로그에 금지 문자열 발견(값 비표시, 항목 #$(( ++n )))"; }
done
[ $leak = 0 ] && ok "로그에 쿼리·Authorization·Cookie·Set-Cookie·비밀 없음"

echo "== 장시간 _changes(longpoll 75초) 프록시 절단 없음 =="
wait $LP
read -r code t < "$W/longpoll.out"
awk -v t="$t" 'BEGIN{exit !(t>=70)}' && [ "$code" = 200 ] && grep -q last_seq "$W/longpoll.body" && ok "longpoll $code, ${t}s 유지" || bad "longpoll code=$code t=${t}s (기대 200, ≥70s)"

echo "== 결과: 실패 $FAIL =="
[ $FAIL = 0 ]
