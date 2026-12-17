#!/usr/bin/env bash
# Task 2 시험: 일회용 CouchDB(vtask2-*)만. VM·docker 전용(run-all 대상 아님): bash kit/tests/docker/test-couchdb.sh
# 키트의 couchdb/compose.yml + bin/tst-vault-couchdb-init 을 그대로 쓴다(변수로 컨테이너·네트워크·포트·메모리만 치환).
set -uo pipefail
source "$(dirname "$0")/../obsidian_layout.sh"; KIT=$(mktemp -d)/k; obsidian_layout "$KIT" || exit 1
W=${W:-$HOME/vtask6/couch}; P=vtask6c; export VAULT_NET=$P-net VAULT_CONTAINER=$P-couch VAULT_MEM=512m
IMG=couchdb:3.5.4@sha256:7a230ebf27b5889f263108ea3d3bb37ae3337302c4a40520ded6571690425214
FAIL=0
ok()  { echo "PASS  $*"; }
bad() { echo "FAIL  $*"; FAIL=$((FAIL+1)); }
chk() { local m=$1; shift; if "$@"; then ok "$m"; else bad "$m"; fi; }
eq()  { [ "$1" = "$2" ]; }
# 데이터 디렉터리는 uid 5984 소유라 정리도 컨테이너로(sudo 없음)
cleanup() {
  docker compose -p $P -f "$KIT/couchdb/compose.yml" down -v >/dev/null 2>&1
  docker rm -fv $P-couch $P-probe >/dev/null 2>&1
  [ -d "$W/data" ] && docker run --rm --user 0 --entrypoint rm -v "$W:/w" "$IMG" -rf /w/data >/dev/null 2>&1
  docker network rm $VAULT_NET >/dev/null 2>&1; rm -rf "$W"
}
trap cleanup EXIT

mkdir -p "$W"; chmod 700 "$W"
export VAULT_DATA=$W/data VAULT_ENV=$W/vault.env
export VAULT_PORT=$(python3 -c 'import socket;s=socket.socket();s.bind(("127.0.0.1",0));print(s.getsockname()[1])')
"$KIT/bin/tst-vault-couchdb-init" --gen-env "$VAULT_ENV" >/dev/null || { echo "ABORT gen-env"; exit 99; }
sed -i "s/^VAULT_PORT=.*/VAULT_PORT=$VAULT_PORT/" "$VAULT_ENV"
envv() { grep -m1 "^$1=" "$VAULT_ENV" | cut -d= -f2-; }
ADM=$(envv COUCHDB_USER); PW=$(envv COUCHDB_PASSWORD); CK=$(envv COUCHDB_ERLANG_COOKIE)
U=http://127.0.0.1:$VAULT_PORT
code() { curl -s -o /dev/null -w '%{http_code}' --max-time 10 "$@"; }
# 인증 호출: 자격은 stdin 설정으로만(argv 노출 방지)
acurl() { printf 'user = "%s:%s"\n' "$ADM" "$PW" | curl -sS -K - --max-time 10 "$@"; }
cfg() { acurl "$U/_node/_local/_config/$1" | tr -d '"\n'; }

docker network create $VAULT_NET >/dev/null || { echo "ABORT network"; exit 99; }
mkdir -p "$VAULT_DATA"
docker run --rm --user 0 --entrypoint chown -v "$W:/w" "$IMG" -R 5984:5984 /w/data || { echo "ABORT chown"; exit 99; }

compose() { docker compose -p $P -f "$KIT/couchdb/compose.yml" "$@"; }
chk "compose.yml 존재" test -f "$KIT/couchdb/compose.yml"
chk "init 스크립트 존재" test -x "$KIT/bin/tst-vault-couchdb-init"
compose up -d >/dev/null 2>&1 || { bad "compose up"; echo "FAILS=$FAIL"; exit 1; }
RETRY_DELAY=2 "$KIT/bin/tst-vault-couchdb-init" "$VAULT_ENV" >/dev/null 2>"$W/init.err" || { bad "init 실행"; head -5 "$W/init.err"; }

asserts() {
  local t=$1
  chk "$t 무인증 GET / 401"          eq "$(code $U/)" 401
  chk "$t 무인증 /_all_dbs 401"      eq "$(code $U/_all_dbs)" 401
  chk "$t chttpd/require_valid_user"       eq "$(cfg chttpd/require_valid_user)" true
  chk "$t chttpd_auth/require_valid_user"  eq "$(cfg chttpd_auth/require_valid_user)" true
  chk "$t httpd/WWW-Authenticate"    eq "$(acurl $U/_node/_local/_config/httpd/WWW-Authenticate)" '"Basic realm=\"couchdb\""'
  chk "$t httpd/enable_cors"         eq "$(cfg httpd/enable_cors)" true
  chk "$t chttpd/enable_cors"        eq "$(cfg chttpd/enable_cors)" true
  chk "$t chttpd_auth_lockout/mode"  eq "$(cfg chttpd_auth_lockout/mode)" enforce
  chk "$t cors/credentials"          eq "$(cfg cors/credentials)" true
  chk "$t cors/origins"              eq "$(cfg cors/origins)" "app://obsidian.md,capacitor://localhost,http://localhost"
  chk "$t max_http_request_size"     eq "$(cfg chttpd/max_http_request_size)" 4294967296
  chk "$t max_document_size"         eq "$(cfg couchdb/max_document_size)" 50000000
  chk "$t single-node"               eq "$(acurl $U/_cluster_setup | python3 -c 'import sys,json;print(json.load(sys.stdin)["state"])')" single_node_enabled
}
wait_healthy() { for i in $(seq 30); do [ "$(docker inspect -f '{{.State.Health.Status}}' $P-couch 2>/dev/null)" = healthy ] && return 0; sleep 2; done; return 1; }

chk "env: 무작위 관리자 이름(vadm-…)·비밀번호·쿠키, 0600" bash -c '[[ $1 == vadm-???????????? || $1 == vadm-?????????? ]] && [ -n "$2" ] && [ -n "$3" ] && [ "$(stat -c %a "$4")" = 600 ]' _ "$ADM" "$PW" "$CK" "$VAULT_ENV"
chk "gen-env 는 기존 파일을 덮어쓰지 않음" bash -c '! "$0/bin/tst-vault-couchdb-init" --gen-env "$1" >/dev/null 2>&1' "$KIT" "$VAULT_ENV"
asserts "초기"
chk "healthcheck healthy" wait_healthy
chk "데이터 디렉터리 uid 5984" eq "$(stat -c %u "$VAULT_DATA")" 5984
chk "포트가 127.0.0.1 에만 게시" eq "$(docker port $P-couch 5984/tcp | tr '\n' ' ')" "127.0.0.1:$VAULT_PORT "
OUT=$(RETRY_DELAY=2 "$KIT/bin/tst-vault-couchdb-init" "$VAULT_ENV" 2>&1); RC=$?
chk "init 재실행(멱등) rc=0" eq "$RC" 0
chk "init 출력에 비밀번호 없음" bash -c '! printf %s "$1" | grep -qF -- "$2"' _ "$OUT" "$PW"
chk "전용 네트워크($VAULT_NET)에만 연결" eq "$(docker inspect -f '{{range $k,$v := .NetworkSettings.Networks}}{{$k}} {{end}}' $P-couch)" "$VAULT_NET "
chk "Erlang 쿠키가 env 의 COUCHDB_ERLANG_COOKIE 로 적용" docker exec $P-couch sh -c '[ "$(cat /opt/couchdb/.erlang.cookie)" = "$COUCHDB_ERLANG_COOKIE" ]'
# 같은 네트워크의 다른 컨테이너에서 Erlang 포트(epmd 4369, dist 9100)가 닿는지 — 닿지 않아야 한다(CouchDB 노드가 127.0.0.1 에만 바인딩)
docker run -d --name $P-probe --network $VAULT_NET --memory 64m --entrypoint sleep "$IMG" 300 >/dev/null
for port in 4369 9100; do chk "다른 컨테이너에서 Erlang 포트 $port 닿지 않음" bash -c '! docker exec $0 bash -c "timeout 3 bash -c \"</dev/tcp/$1/$2\"" 2>/dev/null' $P-probe $P-couch $port; done
chk "(통제군) 같은 컨테이너에서 5984 는 닿음" docker exec $P-probe bash -c "timeout 3 bash -c '</dev/tcp/$P-couch/5984'"
# M1: 헬스체크 argv 에 비밀번호 없음. 실제 헬스체크 명령을 막다른 주소로 돌려 argv 가 보이는 시간을 늘리고 /proc cmdline 을 훑는다. 대조군은 curl -u.
HC=$(docker inspect -f '{{index .Config.Healthcheck.Test 1}}' $P-couch)
chk "헬스체크 설정 문자열에 비밀번호 없음" bash -c '! grep -qF -- "$1" <<<"$0"' "$HC" "$PW"
scan() { docker exec $P-couch sh -c "printf %s \"\$COUCHDB_PASSWORD\" >/tmp/pwf; ( $1 ) >/dev/null 2>&1 & for i in \$(seq 30); do cat /proc/[0-9]*/cmdline 2>/dev/null | tr '\\0' ' ' | grep -qFf /tmp/pwf && { echo LEAK; break; }; sleep 0.1; done; wait; rm -f /tmp/pwf"; }
HCS=${HC//http:\/\/127.0.0.1:5984\/_up/--max-time 3 http:\/\/10.255.255.1:81\/}
chk "(대조군) curl -u 방식은 스캐너에 잡힘" eq "$(scan 'curl -s -u "$COUCHDB_USER:$COUCHDB_PASSWORD" --max-time 3 http://10.255.255.1:81/')" LEAK
chk "헬스체크 실행 중 argv 에 비밀번호 없음" eq "$(scan "$HCS")" ""
# H1 근거: CouchDB 잠금 키 = (사용자, X-Forwarded-For 마지막 항목 또는 소켓 주소). 같은 XFF 는 잠기고 다른 XFF 는 열려 있다.
acurl -X PUT "$U/_users/org.couchdb.user:v_l" -H 'Content-Type: application/json' -d '{"name":"v_l","password":"lockpw-123456","roles":[],"type":"user"}' >/dev/null
lg() { printf 'user = "v_l:%s"\n' "$1" | curl -s -K - -o /dev/null -w '%{http_code}' -H "X-Forwarded-For: $2" "$U/_session"; }
for i in 1 2 3 4 5 6; do lg bad$i 1.1.1.1 >/dev/null; done
chk "잠금: 같은 IP(XFF 1.1.1.1)는 올바른 비밀번호도 403" eq "$(lg lockpw-123456 1.1.1.1)" 403
chk "잠금: 다른 IP(XFF 2.2.2.2)는 영향 없음 200" eq "$(lg lockpw-123456 2.2.2.2)" 200
# H3: Caddy 접두어 — 이름 길이 1~14 마다 base64(이름:임의비밀번호) 가 접두어에 맞고, 다른 이름·같은 앞부분 다른 이름은 안 맞아야 한다
chk "caddy-env 접두어가 이름 길이별로 정확(Authorization·쿠키 둘 다)" python3 - "$KIT/bin/tst-vault-couchdb-init" "$W" <<'PY'
import sys,re,base64,subprocess,os,string
init,w=sys.argv[1:3]; ok=True
for n in range(1,15):
    name=("vadm-"+"x7+/Qz9"*3)[:n].replace("+","p").replace("/","s") if n>1 else "a"
    for pw in ("p","pw/+ö","x"*30):
        f=os.path.join(w,"e.env"); open(f,"w").write("COUCHDB_USER=%s\nCOUCHDB_PASSWORD=z\n"%name)
        out=dict(l.split("=",1) for l in subprocess.check_output([init,"--caddy-env",f],text=True).split())
        a=re.compile(r"^\s*Basic\s+"+out["VAULT_ADMIN_AUTH_PFX"])
        tok=base64.b64encode((name+":"+pw).encode()).decode()
        other=base64.b64encode(("Q"+name[1:]+":"+pw).encode()).decode()
        ck=re.compile(r"AuthSession="+out["VAULT_ADMIN_COOKIE_PFX"]); ct=base64.urlsafe_b64encode((name+":6580FC8E:"+pw).encode()).decode().rstrip("=")
        if not (a.match("Basic "+tok) and ck.search("AuthSession="+ct)): ok=False; print("miss",n)
        if a.match("Basic "+other) or a.match("Basic "+base64.b64encode(("zz"+name+":"+pw).encode()).decode()): ok=False; print("overmatch",n)
sys.exit(0 if ok else 1)
PY
docker restart $P-couch >/dev/null; wait_healthy
asserts "재시작 후"
echo "FAILS=$FAIL"; [ $FAIL = 0 ]
