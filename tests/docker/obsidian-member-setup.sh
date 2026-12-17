#!/usr/bin/env bash
# Task 4 시험: 일회용 CouchDB(vtask7-*)만. VM·docker 전용(run-all 대상 아님): bash kit/tests/docker/test-member-setup.sh
# tst-member-vault-setup / tst-vault-admin retire 를 샌드박스(VAULT_* 환경 변수)에서 실제로 돌린다. 비밀은 값 자체를 grep 으로 찾되 출력에는 찍지 않는다.
set -uo pipefail
source "$(dirname "$0")/../obsidian_layout.sh"; KIT=$(mktemp -d)/k; obsidian_layout "$KIT" || exit 1
W=${W:-$HOME/vtask7}; P=vtask7; export VAULT_NET=$P-net VAULT_CONTAINER=$P-couch VAULT_MEM=512m
IMG=couchdb:3.5.4@sha256:7a230ebf27b5889f263108ea3d3bb37ae3337302c4a40520ded6571690425214
DENO_IMAGE=denoland/deno:2.5.6@sha256:3ea71953ff50e3ff15c377ead1a8521f624e2f43d27713675a8bed7b33f166aa
FAIL=0
ok()  { echo "PASS  $*"; }
bad() { echo "FAIL  $*"; FAIL=$((FAIL+1)); }
chk() { local m=$1; shift; if "$@"; then ok "$m"; else bad "$m"; fi; }
eq()  { [ "$1" = "$2" ]; }
cleanup() {
  docker compose -p $P -f "$KIT/couchdb/compose.yml" down -v >/dev/null 2>&1
  docker rm -fv $P-couch >/dev/null 2>&1
  # 데이터(uid 5984)·가짜 uid 폴더는 컨테이너로 지운다(sudo 없음)
  [ -d "$W" ] && docker run --rm --user 0 --entrypoint rm -v "$W:/w" "$IMG" -rf /w/data /w/vaults >/dev/null 2>&1
  docker network rm $VAULT_NET >/dev/null 2>&1; rm -rf "$W"
}
trap cleanup EXIT

mkdir -p "$W/lib"; chmod 700 "$W"
export VAULT_DATA=$W/data VAULT_ENV=$W/vault.env
export VAULT_PORT=$(python3 -c 'import socket;s=socket.socket();s.bind(("127.0.0.1",0));print(s.getsockname()[1])')
APW=$(head -c18 /dev/urandom | base64 | tr '+/' '-_' | tr -d =)
( umask 077; printf 'COUCHDB_USER=admin\nCOUCHDB_PASSWORD=%s\nCOUCHDB_ERLANG_COOKIE=%s\nVAULT_PORT=%s\n' "$APW" "$APW" "$VAULT_PORT" > "$VAULT_ENV" )
U=http://127.0.0.1:$VAULT_PORT
code() { curl -s -o /dev/null -w '%{http_code}' --max-time 10 "$@"; }
acurl() { printf 'user = "admin:%s"\n' "$APW" | curl -sS -K - --max-time 10 "$@"; }
# 회원 자격 호출: 비밀번호는 파일에서 읽어 stdin 설정으로만
mcode() { local id=$1; shift; printf 'user = "v_%s:%s"\n' "$id" "$(cat "$VAULT_CONFIG_DIR/vaults/$id/couch-password")" | curl -s -K - -o /dev/null -w '%{http_code}' --max-time 10 "$@"; }

docker network create $VAULT_NET >/dev/null || { echo "ABORT network"; exit 99; }
mkdir -p "$VAULT_DATA"
docker run --rm --user 0 --entrypoint chown -v "$W:/w" "$IMG" -R 5984:5984 /w/data || { echo "ABORT chown"; exit 99; }
docker compose -p $P -f "$KIT/couchdb/compose.yml" up -d >/dev/null 2>&1 || { echo "ABORT compose up"; exit 99; }
RETRY_DELAY=2 "$KIT/bin/tst-vault-couchdb-init" "$VAULT_ENV" >/dev/null 2>&1 || { echo "ABORT couchdb-init"; exit 99; }

# --- 샌드박스 환경(운영 경로를 건드리지 않음) ---
export VAULT_ROOT=$W/vaults VAULT_CONFIG_DIR=$W/cfg VAULT_ADMIN_ENV=$VAULT_ENV VAULT_COUCH_URL=$U VAULT_LOG=$W/vault.log
export LIB_DIR=$W/lib VAULT_PUBLIC_URL=https://vault.test.invalid VAULT_CPREFIX=$P-d-
# 가짜 uid 로 chown: root 가 없으므로 일회용 컨테이너(--user 0)로 대신한다. 사용법: fakechown uid:gid 경로
cat > "$W/fakechown" <<'CH'
#!/bin/sh
exec docker run --rm --user 0 --entrypoint chown -v "$(dirname "$2"):/w" couchdb:3.5.4@sha256:7a230ebf27b5889f263108ea3d3bb37ae3337302c4a40520ded6571690425214 "$1" "/w/$(basename "$2")"
CH
chmod 755 "$W/fakechown"; export VAULT_CHOWN=$W/fakechown
cp "$KIT/setup-uri/dec.ts" "$LIB_DIR/dec.ts"
SETUP=$KIT/bin/tst-member-vault-setup; ADMIN=$KIT/bin/tst-vault-admin
UID_A=24001; UID_B=24002; REG=$VAULT_CONFIG_DIR/vaults.json
chk "스크립트 존재" test -x "$SETUP" -a -x "$ADMIN"
chk "bash -n" bash -c 'bash -n "$0" && bash -n "$1" && bash -n "$2"' "$SETUP" "$ADMIN" "$KIT/lib/vault-common.sh"

run_setup() { local id=$1 uid=$2; shift 2; VAULT_UID=$uid "$SETUP" "$id" "$@" >"$W/out-$id.txt" 2>&1; }
secret() { cat "$VAULT_CONFIG_DIR/vaults/$1/$2"; }

# ---- 거부 케이스(아무것도 만들지 않아야 함) ----
for bad_id in vault obsidian md Alice 1abc a 'a b' 'a/b' '../x' ''; do
  VAULT_UID=24099 "$SETUP" "$bad_id" >/dev/null 2>&1; rc=$?
  chk "잘못된/예약 ID 거부 [$bad_id]" test $rc -ne 0
done
chk "거부 뒤 DB·레지스트리 없음" bash -c '[ "$(curl -s -o /dev/null -w "%{http_code}" -u "$0" "$1/vault-vault")" = 404 ] && [ ! -e "$2" ]' "admin:$APW" "$U" "$REG"
chk "거부 뒤 VAULT_ROOT 에 폴더 없음" bash -c '[ -z "$(ls -A "$0" 2>/dev/null)" ]' "$VAULT_ROOT"

# ---- 생성 A·B ----
chk "A 생성 rc=0" run_setup alice $UID_A --label "앨리스 노트"
chk "B 생성 rc=0" run_setup bob $UID_B
[ $FAIL -gt 0 ] && { echo "--- out-alice (tail)"; tail -5 "$W/out-alice.txt"; echo "FAILS=$FAIL"; exit 1; }
chk "A DB vault-alice 존재" eq "$(acurl -o /dev/null -w '%{http_code}' $U/vault-alice)" 200
chk "B DB vault-bob 존재" eq "$(acurl -o /dev/null -w '%{http_code}' $U/vault-bob)" 200
chk "_users 에 v_alice" eq "$(acurl -o /dev/null -w '%{http_code}' $U/_users/org.couchdb.user:v_alice)" 200
sec=$(acurl $U/vault-alice/_security | python3 -c 'import sys,json;d=json.load(sys.stdin);print(d["members"]["names"],d["members"]["roles"],d["admins"]["names"],d["admins"]["roles"])')
chk "_security: members=[v_alice] roles=[] admins 비어 있음" eq "$sec" "['v_alice'] [] [] []"
chk "비밀번호 길이 >=32자(24바이트 base64)" bash -c '[ ${#1} -ge 32 ]' _ "$(secret alice couch-password)"
chk "A 와 B 비밀번호 다름" bash -c '[ "$1" != "$2" ]' _ "$(secret alice couch-password)" "$(secret bob couch-password)"

# ---- 접근 통제 ----
for pair in "alice bob" "bob alice"; do set -- $pair
  chk "$1 자격으로 vault-$1 → 200" eq "$(mcode $1 $U/vault-$1)" 200
  chk "$1 자격으로 vault-$2 → 403" eq "$(mcode $1 $U/vault-$2)" 403
  chk "$1 자격으로 vault-$2 문서 쓰기 → 403" eq "$(mcode $1 -X PUT -H 'Content-Type: application/json' -d '{}' $U/vault-$2/x)" 403
  chk "$1 자격으로 _users 읽기 거부(401/403)" bash -c '[[ "$0" =~ ^40[13]$ ]]' "$(mcode $1 $U/_users/_all_docs)"
  sc=$(mcode $1 -X PUT -H 'Content-Type: application/json' -d '{"admins":{"names":["v_'$1'"],"roles":[]},"members":{"names":["v_'$1'","v_'$2'"],"roles":[]}}' $U/vault-$1/_security); echo "      ($1 _security PUT → HTTP $sc)"
  # 실측: CouchDB 3.5.4 는 회원의 _security 변경을 403 이 아니라 500(no_majority)으로 거부한다. 2xx 가 아니고 내용이 안 바뀌면 거부로 본다.
  chk "$1 자격으로 자기 _security 변경 거부(비-2xx)" bash -c '[[ "$0" =~ ^(401|403|500)$ ]]' "$sc"
  chk "$1 _security 변경 시도 뒤 내용 그대로" eq "$(acurl $U/vault-$1/_security | python3 -c 'import sys,json;d=json.load(sys.stdin);print(d["members"]["names"],d["admins"]["names"])')" "['v_$1'] []"
  chk "$1 자격으로 타 사용자 문서 읽기 거부" bash -c '[[ "$0" =~ ^40[13]$ ]]' "$(mcode $1 $U/_users/org.couchdb.user:v_$2)"
done
chk "무인증 vault-alice → 401" eq "$(code $U/vault-alice)" 401
chk "무인증 / → 401" eq "$(code $U/)" 401

# ---- 폴더·비밀 파일·레지스트리 ----
chk "A 폴더 모드 0700" eq "$(stat -c %a "$VAULT_ROOT/alice")" 700
chk "A 폴더 소유 uid=$UID_A" eq "$(stat -c %u "$VAULT_ROOT/alice")" $UID_A
chk "B 폴더 소유 uid=$UID_B" eq "$(stat -c %u "$VAULT_ROOT/bob")" $UID_B
chk "A 비밀 디렉터리 0700" eq "$(stat -c %a "$VAULT_CONFIG_DIR/vaults/alice")" 700
for f in couch-password e2ee-passphrase recovery uri uri-pass; do
  chk "비밀 파일 $f 존재·0600·비어 있지 않음" bash -c '[ "$(stat -c %a "$0")" = 600 ] && [ -s "$0" ]' "$VAULT_CONFIG_DIR/vaults/alice/$f"
done
chk "복구 코드 형식" grep -Eq '^sls-id-v1:[0-9a-f]{64}$' "$VAULT_CONFIG_DIR/vaults/alice/recovery"
chk "URI 형식 obsidian://setuplivesync" grep -q '^obsidian://setuplivesync' "$VAULT_CONFIG_DIR/vaults/alice/uri"
chk "레지스트리 0600" eq "$(stat -c %a "$REG")" 600
chk "레지스트리 필드 완비(A)" python3 -I - "$REG" <<'PY'
import sys, json
d = json.load(open(sys.argv[1])); e = next(x for x in d if x["id"] == "alice")
want = {"id": "alice", "owner": "alice", "label": "앨리스 노트", "db": "vault-alice", "user": "v_alice", "enabled": False,
        "quota_warn_gb": 5, "index_enabled": False, "index_status": None}
ok = all(e.get(k) == v for k, v in want.items()) and e["path"].endswith("/alice") and e["created"].endswith("Z") and len(d) == 2
sys.exit(0 if ok else 1)
PY
chk "레지스트리 label 기본값=id(B)" python3 -I -c 'import sys,json;d=json.load(open(sys.argv[1]));sys.exit(0 if next(x for x in d if x["id"]=="bob")["label"]=="bob" else 1)' "$REG"
chk "레지스트리에 비밀 필드 없음" bash -c '! grep -qiE "pass|secret|uri|recovery" "$0"' "$REG"

# ---- URI 복호(비밀 제외 속성만) ----
DI=$(docker run --rm --user "$(id -u):$(id -g)" --memory 512m -e DENO_DIR=/tmp/deno -v "$LIB_DIR:/gen:ro" -v "$VAULT_CONFIG_DIR/vaults/alice:/o:ro" "$DENO_IMAGE" run --allow-read=/gen,/o,/tmp/deno --allow-write=/tmp/deno --allow-net --allow-env /gen/dec.ts /o 2>/dev/null)
echo "      (URI 복호, 비밀 제외) $DI"
chk "URI pathNormalizationVersion=1" bash -c 'grep -q " pnv=1 " <<<"$0"' "$DI"
chk "URI encrypt=true(E2EE 기본 켬)" bash -c 'grep -q " encrypt=true " <<<"$0"' "$DI"
chk "URI idDerivationKey 가 복구 코드와 일치" bash -c 'grep -q "key_len=64 key_matches_recovery=true" <<<"$0"' "$DI"

# ---- 출력·로그에 비밀 없음(실제 생성값으로 grep) ----
leak=0
for id in alice bob; do for f in couch-password e2ee-passphrase recovery uri uri-pass; do
  v=$(secret $id $f); [ -n "$v" ] || { leak=1; continue; }
  grep -qF -- "$v" "$W/out-$id.txt" "$VAULT_LOG" "$REG" 2>/dev/null && { echo "      leak: $id/$f"; leak=1; }
done; done
chk "출력·로그·레지스트리에 생성된 비밀 값 없음" eq $leak 0
chk "출력·로그에 관리자 비밀번호 없음" bash -c '! grep -qF -- "$0" "$1" "$2" "$3"' "$APW" "$W/out-alice.txt" "$W/out-bob.txt" "$VAULT_LOG"
chk "로그 파일 기록됨" test -s "$VAULT_LOG"

# ---- 중복 거부 ----
VAULT_UID=$UID_A "$SETUP" alice >"$W/out-dup.txt" 2>&1; rc=$?
chk "중복 생성 거부 rc!=0" test $rc -ne 0
chk "중복 거부가 기존 비밀번호를 바꾸지 않음" eq "$(mcode alice $U/vault-alice)" 200
chk "중복 거부 뒤 레지스트리 항목 2개 유지" bash -c '[ "$(python3 -I -c "import sys,json;print(len(json.load(open(sys.argv[1]))))" "$0")" = 2 ]' "$REG"

# ---- 실패 중간 롤백: 회원 uid 확인 실패(존재하지 않는 계정, VAULT_UID 없음) ----
env -u VAULT_UID "$SETUP" nosuchmember_zz >"$W/out-nouid.txt" 2>&1; rc=$?
chk "시스템 계정 없는 ID 거부" test $rc -ne 0
chk "거부 뒤 DB·폴더 없음" bash -c '[ "$(curl -s -o /dev/null -w "%{http_code}" -u "$0" "$1/vault-nosuchmember_zz")" = 404 ] && [ ! -e "$2/nosuchmember_zz" ]' "admin:$APW" "$U" "$VAULT_ROOT"

# ---- stub 명령 ----
for sub in resolve; do   # enable·disable·rotate·conflicts 는 Task 5 에서 구현(test-vault-sync.sh)
  "$ADMIN" $sub alice >/dev/null 2>&1; rc=$?; chk "admin $sub 는 미구현 rc=2" eq $rc 2
done
chk "admin status 가 alice 를 보여 줌·비밀 없음" bash -c '"$0" status | grep -q alice && ! "$0" status | grep -qF -- "$1"' "$ADMIN" "$(secret alice couch-password)"

# ---- retire ----
echo marker > /dev/null
chk "retire alice rc=0" bash -c '"$0" retire alice >"$1" 2>&1' "$ADMIN" "$W/out-retire1.txt"
a=$(mcode alice $U/vault-alice)
chk "retire 뒤 A 접근 차단(401/403)" bash -c '[[ "$0" =~ ^40[13]$ ]]' "$a"
chk "retire 뒤 A 의 DB 쓰기도 차단" bash -c '[[ "$0" =~ ^40[13]$ ]]' "$(mcode alice -X PUT -H 'Content-Type: application/json' -d '{}' $U/vault-alice/x)"
chk "retire 뒤 B 가 A 의 DB 못 읽음(403)" eq "$(mcode bob $U/vault-alice)" 403
chk "retire 뒤 B 접근 영향 없음" eq "$(mcode bob $U/vault-bob)" 200
chk "retire 뒤 DB 보존" eq "$(acurl -o /dev/null -w '%{http_code}' $U/vault-alice)" 200
chk "retire 뒤 사용자 문서 삭제" eq "$(acurl -o /dev/null -w '%{http_code}' $U/_users/org.couchdb.user:v_alice)" 404
chk "retire 뒤 폴더 보존(uid 유지)" eq "$(stat -c %u "$VAULT_ROOT/alice")" $UID_A
chk "retire 뒤 비밀 디렉터리 보존(couch-password·recovery·e2ee-passphrase)" bash -c 'for f in couch-password recovery e2ee-passphrase; do [ -s "$0/$f" ] || exit 1; done' "$VAULT_CONFIG_DIR/vaults/alice"
chk "M5 retire 뒤 uri·uri-pass 삭제" bash -c '[ ! -e "$0/uri" ] && [ ! -e "$0/uri-pass" ]' "$VAULT_CONFIG_DIR/vaults/alice"
chk "L4 retire 가 레지스트리에 owner_uid/gid 유지(A)" python3 -I -c 'import sys,json;e=next(x for x in json.load(open(sys.argv[1])) if x["id"]=="alice");sys.exit(0 if e["owner_uid"]==24001 and e["owner_gid"]==24001 else 1)' "$REG"
chk "레지스트리 retired:true·retired_at·enabled:false" python3 -I -c 'import sys,json;e=next(x for x in json.load(open(sys.argv[1])) if x["id"]=="alice");sys.exit(0 if e["retired"] is True and e["retired_at"].endswith("Z") and e["enabled"] is False else 1)' "$REG"
T1=$(python3 -I -c 'import sys,json;print(next(x for x in json.load(open(sys.argv[1])) if x["id"]=="alice")["retired_at"])' "$REG")
sleep 1
chk "두 번째 retire 무해(rc=0)" bash -c '"$0" retire alice >"$1" 2>&1' "$ADMIN" "$W/out-retire2.txt"
chk "두 번째 retire 가 retired_at 을 바꾸지 않음" eq "$(python3 -I -c 'import sys,json;print(next(x for x in json.load(open(sys.argv[1])) if x["id"]=="alice")["retired_at"])' "$REG")" "$T1"
chk "retire 알 수 없는 ID 거부" bash -c '! "$0" retire nobodyhere >/dev/null 2>&1' "$ADMIN"
chk "retired 인 ID 재생성 거부(레지스트리에 남음)" bash -c '! VAULT_UID=24001 "$0" alice >/dev/null 2>&1' "$SETUP"
chk "retire 출력에 비밀 없음" bash -c '! grep -qF -- "$(cat "$1")" "$2" "$3"' _ "$VAULT_CONFIG_DIR/vaults/alice/couch-password" "$W/out-retire1.txt" "$W/out-retire2.txt"
chk "retire 뒤 로그에 비밀 없음" bash -c '! grep -qF -- "$(cat "$1")" "$2"' _ "$VAULT_CONFIG_DIR/vaults/alice/couch-password" "$VAULT_LOG"


# ---- M2: root 에서 시험용 환경 변수 거부(함수에 euid 를 인자로 — root 없이 시험) ----
for v in VAULT_LIB VAULT_CHOWN VAULT_UID VAULT_SETUP_URI_BIN VAULT_COUCH_URL VAULT_ADMIN_ENV VAULT_ROOT VAULT_CONFIG_DIR VAULT_REGISTRY VAULT_LOG VAULT_PUBLIC_URL VAULT_INTERNAL_URL VAULT_TEST_FAIL; do
  chk "M2 euid=0 + $v → 거부(rc≠0, 이름만 출력)" bash -c 'out=$(env -u VAULT_TEST_MODE "$1=SECRETVALUE" bash -c ". \"\$0\"; vault_override_check 0" "$2" 2>&1); rc=$?; [ $rc -ne 0 ] && grep -q "$1" <<<"$out" && ! grep -q SECRETVALUE <<<"$out"' _ "$v" "$KIT/lib/vault-common.sh"
done
chk "M2 euid=1000 + 같은 변수 → 허용" bash -c 'VAULT_CHOWN=x VAULT_ROOT=y bash -c ". \"\$0\"; vault_override_check 1000" "$0"' "$KIT/lib/vault-common.sh"
chk "M2 euid=0 + VAULT_TEST_MODE=1 → 허용" bash -c 'VAULT_TEST_MODE=1 VAULT_CHOWN=x bash -c ". \"\$0\"; vault_override_check 0" "$0"' "$KIT/lib/vault-common.sh"
chk "M2 euid=0 + 변수 없음 → 허용" bash -c 'env -i PATH="$PATH" bash -c ". \"\$0\"; vault_override_check 0" "$0"' "$KIT/lib/vault-common.sh"
chk "M2 스크립트가 VAULT_LIB 를 더는 읽지 않음" bash -c '! grep -q "VAULT_LIB:-" "$0" "$1"' "$SETUP" "$ADMIN"
chk "M2 스크립트가 override 점검을 호출" bash -c 'grep -q "vault_override_check \"\$EUID\"" "$0" && grep -q "vault_override_check \"\$EUID\"" "$1"' "$SETUP" "$ADMIN"

# ---- L4: 계정 검증·gid ----
VAULT_UID=24099 "$SETUP" nobody >/dev/null 2>&1; chk "L4 ID nobody 거부" test $? -ne 0
for u in 999 65534 0 abc; do VAULT_UID=$u "$SETUP" gidtest >/dev/null 2>&1; chk "L4 uid=$u 거부" test $? -ne 0; done
VAULT_UID=24100 VAULT_GID=65534 "$SETUP" gidtest >/dev/null 2>&1; chk "L4 gid=65534 거부" test $? -ne 0
chk "L4 거부 뒤 gidtest 흔적 없음" bash -c '[ ! -e "$0/gidtest" ] && [ "$(curl -s -o /dev/null -w "%{http_code}" -u "$1" "$2/vault-gidtest")" = 404 ]' "$VAULT_ROOT" "admin:$APW" "$U"
VAULT_UID=24101 VAULT_GID=24555 "$SETUP" gidok >"$W/out-gidok.txt" 2>&1; chk "L4 uid≠gid 계정 생성 rc=0" test $? -eq 0
chk "L4 폴더 uid:gid = 24101:24555" eq "$(stat -c %u:%g "$VAULT_ROOT/gidok")" 24101:24555
chk "L4 레지스트리 owner_uid/gid 기록" python3 -I -c 'import sys,json;e=next(x for x in json.load(open(sys.argv[1])) if x["id"]=="gidok");sys.exit(0 if e["owner_uid"]==24101 and e["owner_gid"]==24555 else 1)' "$REG"
VAULT_UID=24777 "$SETUP" alice >"$W/out-reuse.txt" 2>&1; rc=$?
chk "L4 보관된 ID 를 다른 uid 로 재사용 → 거부(사유 표시)" bash -c '[ "$0" -ne 0 ] && grep -q "재사용 거부" "$1"' $rc "$W/out-reuse.txt"

# ---- L2: VERIFY 실패 시 레지스트리까지 롤백(시험용 실패 주입) ----
VAULT_TEST_FAIL=verify VAULT_UID=24102 "$SETUP" rbk >"$W/out-rbk.txt" 2>&1; chk "L2 VERIFY 실패 주입 → rc≠0" test $? -ne 0
chk "L2 롤백: 레지스트리에 rbk 없음" bash -c '! python3 -I -c "import sys,json;sys.exit(0 if any(x[\"id\"]==\"rbk\" for x in json.load(open(sys.argv[1]))) else 1)" "$0"' "$REG"
chk "L2 롤백: DB·사용자·폴더·비밀 디렉터리 없음" bash -c '[ "$(curl -s -o /dev/null -w "%{http_code}" -u "$0" "$1/vault-rbk")" = 404 ] && [ "$(curl -s -o /dev/null -w "%{http_code}" -u "$0" "$1/_users/org.couchdb.user:v_rbk")" = 404 ] && [ ! -e "$2/rbk" ] && [ ! -e "$3/vaults/rbk" ]' "admin:$APW" "$U" "$VAULT_ROOT" "$VAULT_CONFIG_DIR"
VAULT_UID=24102 "$SETUP" rbk >/dev/null 2>&1; chk "L2 롤백 뒤 같은 ID 재생성 가능" test $? -eq 0

# ---- M4: 암호문·복구 코드가 데이터 트리(VAULT_ROOT)에 없음 + status 안내 ----
chk "M4 데이터 트리에 E2EE 암호문·복구 코드 값 없음" bash -c '! grep -rqF -- "$(cat "$1/e2ee-passphrase")" "$0" 2>/dev/null && ! grep -rqF -- "$(cat "$1/recovery")" "$0" 2>/dev/null' "$VAULT_ROOT" "$VAULT_CONFIG_DIR/vaults/bob"
chk "M4 status 에 백업 분리 안내 한 줄" bash -c '"$0" status | grep -c "같은 백업 세트에 넣지" | grep -qx 1' "$ADMIN"

# ---- L1: retire 는 DB 상태를 확인 못 하면 실패, 확인된 404 만 통과 ----
cat > "$W/stub.py" <<'PY'
import sys, http.server
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200 if self.path.startswith("/_up") else 503); self.end_headers(); self.wfile.write(b'{"status":"ok"}')
    do_PUT = do_DELETE = do_GET
    def log_message(self, *a): pass
http.server.HTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
PY
SP=$(python3 -c 'import socket;s=socket.socket();s.bind(("127.0.0.1",0));print(s.getsockname()[1])')
python3 -I "$W/stub.py" $SP & STUB=$!
sleep 1
VAULT_COUCH_URL=http://127.0.0.1:$SP "$ADMIN" retire bob >"$W/out-rt5xx.txt" 2>&1; rc=$?
kill $STUB 2>/dev/null; wait $STUB 2>/dev/null
chk "L1 DB GET 이 5xx → retire rc≠0" test $rc -ne 0
chk "L1 실패 retire 는 PASS 를 출력하지 않음" bash -c '! grep -q "RESULT PASS" "$0"' "$W/out-rt5xx.txt"
chk "L1 실패 retire 는 레지스트리를 바꾸지 않음(bob retired 아님)" bash -c '! python3 -I -c "import sys,json;sys.exit(0 if next(x for x in json.load(open(sys.argv[1])) if x[\"id\"]==\"bob\").get(\"retired\") else 1)" "$0"' "$REG"
chk "L1 실패 retire 뒤에도 bob 접근 가능" eq "$(mcode bob $U/vault-bob)" 200
acurl -X DELETE $U/vault-gidok >/dev/null
chk "L1 DB 가 확실히 없음(404) → retire 통과" bash -c '"$0" retire gidok >"$1" 2>&1 && grep -q "HTTP 404" "$1"' "$ADMIN" "$W/out-rt404.txt"

# ---- L1: retire 가 데몬 컨테이너도 정지(가짜 docker 로 호출 확인) ----
mkdir -p "$W/fakebin"; cat > "$W/fakebin/docker" <<'SH'
#!/bin/sh
echo "$@" >> "$FAKE_DOCKER_LOG"
exit 0
SH
chmod 755 "$W/fakebin/docker"
VAULT_UID=24103 "$SETUP" stp >/dev/null 2>&1
FAKE_DOCKER_LOG=$W/docker.log PATH="$W/fakebin:$PATH" "$ADMIN" retire stp >/dev/null 2>&1
chk "L1 retire 가 docker stop <접두어>stp 호출" grep -q '^stop .*-d-stp$' "$W/docker.log"

# ---- Task 8: 컨테이너 생성 패치가 미리 만든 폴더(빈·0700·회원 소유) 허용, 그 밖은 거부 ----
# 시험은 비-root 이므로 «회원 uid» 로 시험 실행자의 uid($ME)를 쓴다(다른 uid 소유 0700 폴더는 읽을 수 없어 빈 폴더 판정을 시험할 수 없음). 소유자 불일치는 다른 VAULT_UID 로 시험.
ME=$(id -u)
mkdir -m 700 "$VAULT_ROOT/pre1"
VAULT_UID=$ME "$SETUP" pre1 >"$W/out-pre1.txt" 2>&1; chk "T8 빈·0700·회원 소유 기존 폴더 → 생성 OK" test $? -eq 0
chk "T8 기존 폴더 유지(소유 uid·0700)" eq "$(stat -c %u:%a "$VAULT_ROOT/pre1")" $ME:700
chk "T8 레지스트리에 pre1" bash -c 'python3 -I -c "import sys,json;sys.exit(0 if any(x[\"id\"]==\"pre1\" for x in json.load(open(sys.argv[1]))) else 1)" "$0"' "$REG"
mkdir -m 700 "$VAULT_ROOT/pre2"; touch "$VAULT_ROOT/pre2/note.md"
VAULT_UID=$ME "$SETUP" pre2 >"$W/out-pre2.txt" 2>&1; chk "T8 비어 있지 않은 폴더 거부" test $? -ne 0
chk "T8 거부 뒤 내용 유지·DB·비밀 디렉터리 없음" bash -c '[ -e "$0/pre2/note.md" ] && [ "$(curl -s -o /dev/null -w "%{http_code}" -u "$1" "$2/vault-pre2")" = 404 ] && [ ! -e "$3/vaults/pre2" ]' "$VAULT_ROOT" "admin:$APW" "$U" "$VAULT_CONFIG_DIR"
mkdir -m 700 "$VAULT_ROOT/pre3"
VAULT_UID=24203 "$SETUP" pre3 >"$W/out-pre3.txt" 2>&1; chk "T8 소유자가 다른 폴더 거부" test $? -ne 0
chk "T8 거부 뒤 DB 없음" eq "$(acurl -o /dev/null -w '%{http_code}' $U/vault-pre3)" 404
mkdir -m 755 "$VAULT_ROOT/pre4"
VAULT_UID=$ME "$SETUP" pre4 >"$W/out-pre4.txt" 2>&1; chk "T8 모드 0755 폴더 거부" test $? -ne 0
mkdir -m 700 "$VAULT_ROOT/pre5tgt"; ln -s "$VAULT_ROOT/pre5tgt" "$VAULT_ROOT/pre5"
VAULT_UID=$ME "$SETUP" pre5 >"$W/out-pre5.txt" 2>&1; chk "T8 심볼릭 링크 폴더 거부" test $? -ne 0
chk "T8 거부 뒤 DB 없음(심링크)" eq "$(acurl -o /dev/null -w '%{http_code}' $U/vault-pre5)" 404
mkdir -m 700 "$VAULT_ROOT/pre6"
VAULT_TEST_FAIL=verify VAULT_UID=$ME "$SETUP" pre6 >"$W/out-pre6.txt" 2>&1; chk "T8 기존 폴더 + VERIFY 실패 → rc≠0" test $? -ne 0
chk "T8 롤백이 기존 폴더를 지우지 않음" bash -c '[ -d "$0/pre6" ] && [ "$(stat -c %u:%a "$0/pre6")" = "$1:700" ]' "$VAULT_ROOT" $ME
chk "T8 롤백: DB·비밀 디렉터리·레지스트리는 정리" bash -c '[ "$(curl -s -o /dev/null -w "%{http_code}" -u "$0" "$1/vault-pre6")" = 404 ] && [ ! -e "$2/vaults/pre6" ] && ! grep -q "\"pre6\"" "$3"' "admin:$APW" "$U" "$VAULT_CONFIG_DIR" "$REG"
VAULT_UID=$ME "$SETUP" pre6 >/dev/null 2>&1; chk "T8 롤백 뒤 같은 폴더로 재생성 가능" test $? -eq 0

echo "FAILS=$FAIL"; [ $FAIL = 0 ]
