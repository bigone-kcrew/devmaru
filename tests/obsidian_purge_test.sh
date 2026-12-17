#!/usr/bin/env bash
# tst-vault-admin purge 시험 — 가짜 CouchDB(python http.server, 요청 기록)·가짜 docker, 실제 CouchDB·도커 불필요. bash tests/test-vault-purge.sh
set -uo pipefail
source "$(dirname "$0")/obsidian_layout.sh"; KIT=$(mktemp -d)/k; obsidian_layout "$KIT" || exit 1
W=$(mktemp -d); trap 'kill $SRV 2>/dev/null; rm -rf "$W"' EXIT
FAIL=0; ok() { echo "PASS  $*"; }; bad() { echo "FAIL  $*"; FAIL=$((FAIL+1)); }
chk() { local m=$1; shift; if "$@"; then ok "$m"; else bad "$m"; fi; }
eq() { [ "$1" = "$2" ]; }
A=$KIT/bin/tst-vault-admin
export VAULT_TEST_MODE=1 VAULT_ROOT=$W/vaults VAULT_CONFIG_DIR=$W/cfg VAULT_LOG=$W/vault.log VAULT_ADMIN_ENV=$W/vault.env
export VAULT_MAINT_LIB=$KIT/tests/fixtures/tst-maint-lib.sh TST_MAINT_LOCK=$W/maint.lock
REG=$VAULT_CONFIG_DIR/vaults.json
printf 'COUCHDB_USER=admin\nCOUCHDB_PASSWORD=ADMINPW-zzz\n' > "$VAULT_ADMIN_ENV"
# 가짜 CouchDB: 요청을 $W/req.log 에 «METHOD PATH» 로 기록. 상태는 $W/couch/{db,user}-<이름> 파일 유무. DB_FAIL 파일이 있으면 DELETE /db 는 500
cat > "$W/srv.py" <<'PY'
import http.server, os, sys, json
W = sys.argv[1]
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def reply(self, c, b=b"{}"):
        self.send_response(c); self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
    def handle_any(self):
        open(W + "/req.log", "a").write("%s %s\n" % (self.command, self.path))
        p = self.path.split("?")[0]
        if p == "/_up": return self.reply(200)
        if p.startswith("/_users/org.couchdb.user:"):
            f = W + "/couch/user-" + p.rsplit(":", 1)[1]
            if not os.path.exists(f): return self.reply(404)
            return self.reply(200, b'{"_rev":"1-abc"}') if self.command == "GET" else (os.remove(f), self.reply(200))
        f = W + "/couch/db-" + p[1:]
        if not os.path.exists(f): return self.reply(404)
        if self.command == "GET": return self.reply(200, b'{"doc_count":42}')
        if os.path.exists(W + "/DB_FAIL"): return self.reply(500)
        os.remove(f); self.reply(200)
    do_GET = do_DELETE = do_PUT = handle_any
s = http.server.HTTPServer(("127.0.0.1", 0), H)
open(W + "/port", "w").write(str(s.server_address[1])); s.serve_forever()
PY
mkdir -p "$W/couch" "$W/bin"; python3 -I "$W/srv.py" "$W" & SRV=$!
for i in $(seq 50); do [ -s "$W/port" ] && break; sleep 0.1; done
export VAULT_COUCH_URL=http://127.0.0.1:$(cat "$W/port")
# 가짜 docker: ps 는 $W/running 의 이름들
cat > "$W/bin/docker" <<'SH'
#!/bin/sh
[ "$1" = ps ] && { cat "$VT_RUNNING" 2>/dev/null; exit 0; }
exit 0
SH
chmod 755 "$W/bin/docker"; export PATH=$W/bin:$PATH VT_RUNNING=$W/running

SECRET=PW-couch-1234567890
mkvault() {   # mkvault id retired(0|1) : DB·사용자·폴더·비밀·레지스트리
  local i=$1 r=$2 s=$VAULT_CONFIG_DIR/vaults/$1
  mkdir -p "$s/run/db" "$s/run/sec" "$VAULT_ROOT/$i/sub"; echo "$SECRET" > "$s/couch-password"; echo x > "$s/uri-pass.keep"; echo n > "$VAULT_ROOT/$i/sub/note.md"; echo d > "$s/run/db/data"
  touch "$W/couch/db-vault-$i" "$W/couch/user-v_$i"
  python3 -I - "$REG" "$i" "$r" "$VAULT_ROOT/$i" <<'PY'
import sys, json, os
p, i, r, path = sys.argv[1:5]
d = json.load(open(p)) if os.path.exists(p) else []
e = {"id": i, "path": path, "enabled": False, "db": "vault-" + i}
if r == "1": e["retired"] = True
d = [x for x in d if x["id"] != i] + [e]; json.dump(d, open(p, "w"))
PY
}
mkdir -p "$VAULT_CONFIG_DIR"; echo '[]' > "$REG"; : > "$REG.lock"   # 레지스트리 락 파일(첫 reg 호출이 만드는 것)
rc() { "$A" purge "$@" >"$W/out" 2>"$W/err"; RC=$?; }
regids() { python3 -I -c 'import sys,json;print(" ".join(sorted(x["id"] for x in json.load(open(sys.argv[1])))))' "$REG"; }
snap() { find "$VAULT_ROOT" "$VAULT_CONFIG_DIR" -printf '%p %s %m\n' | LC_ALL=C sort | sha256sum; ls "$W/couch" | sha256sum; }
reqs() { cat "$W/req.log" 2>/dev/null; }
mkvault zed 1; mkvault keep 1; mkvault act 0

# ---- 사용법 ----
rc zed; chk "--yes·--plan 없으면 rc 2" eq $RC 2
rc; chk "id 없음 rc 2" eq $RC 2
for bad_id in '../x' 'a/b' '' '.' 'A' 'x'; do rc "$bad_id" --yes; chk "잘못된 id '$bad_id' rc 2" eq $RC 2; done
rc zed --bogus; chk "알 수 없는 옵션 rc 2" eq $RC 2
chk "여기까지 아무것도 안 바뀜" eq "$(regids)" "act keep zed"

# ---- plan ----
S0=$(snap); : > "$W/req.log"
rc zed --plan; chk "plan rc 0" eq $RC 0
chk "plan 출력에 DB·폴더·비밀·문서 수" bash -c 'grep -q vault-zed "$0" && grep -q "$1/zed" "$0" && grep -q "$2/vaults/zed" "$0" && grep -q "문서 수: 42" "$0"' "$W/out" "$VAULT_ROOT" "$VAULT_CONFIG_DIR"
chk "plan 이 아무것도 안 바꿈(파일·DB)" eq "$(snap)" "$S0"
chk "plan 은 CouchDB 에 GET 만" bash -c '! grep -qE "^(DELETE|PUT) " "$0"' "$W/req.log"
rc zed --plan --yes; chk "plan+yes 도 plan 만(rc 0·삭제 없음)" bash -c '[ $1 = 0 ] && [ -d "$0/zed" ]' "$VAULT_ROOT" $RC

# ---- 거부 ----
rc act --yes; chk "활성(비 retired) 거부 rc 1 + «보관 상태가 아닙니다»" bash -c '[ $1 = 1 ] && grep -q "보관 상태가 아닙니다" "$0" && [ "$(wc -l < "$0")" = 1 ]' "$W/err" $RC
python3 -I -c 'import sys,json;p=sys.argv[1];d=json.load(open(p));[x.update(enabled=False) for x in d];json.dump(d,open(p,"w"))' "$REG"
rc nobodyhere --yes; chk "레지스트리에 없음 rc 1" eq $RC 1
mkvault nobody 1; rc nobody --yes
chk "시스템 계정 존재 거부 «회원 계정이 아직 있습니다»" bash -c '[ $1 = 1 ] && grep -q "회원 계정이 아직 있습니다" "$0"' "$W/err" $RC
chk "  → DB·폴더 그대로" bash -c '[ -d "$0/nobody" ] && [ -e "$1/db-vault-nobody" ]' "$VAULT_ROOT" "$W/couch"
echo tst-vault-zed > "$W/running"; rc zed --yes
chk "데몬 실행 중 거부 «데몬이 실행 중»" bash -c '[ $1 = 1 ] && grep -q "데몬이 실행 중" "$0"' "$W/err" $RC
chk "  → 아무것도 안 지움" bash -c '[ -d "$0/zed" ] && [ -e "$1/db-vault-zed" ]' "$VAULT_ROOT" "$W/couch"
echo tst-vault-other > "$W/running"; : > "$W/req.log"
# 폴더 symlink
mkvault lnk 1; mv "$VAULT_ROOT/lnk" "$W/real-lnk"; ln -s "$W/real-lnk" "$VAULT_ROOT/lnk"; : > "$W/running"
rc lnk --yes; chk "폴더가 심볼릭 링크면 거부·대상 보존" bash -c '[ $1 = 1 ] && [ "$(wc -l < "$0")" = 1 ] && [ -e "$2/sub/note.md" ]' "$W/err" $RC "$W/real-lnk"
chk "  → CouchDB 변경 요청 없음" bash -c '! grep -qE "^(DELETE|PUT) " "$0"' "$W/req.log"
# 레지스트리 path 가 다른 곳
mkvault odd 1; python3 -I -c 'import sys,json;p=sys.argv[1];d=json.load(open(p));[x.update(path="/etc") for x in d if x["id"]=="odd"];json.dump(d,open(p,"w"))' "$REG"
rc odd --yes; chk "레지스트리 path 가 root/<id> 아니면 거부" eq $RC 1
chk "  → /etc 무사·odd 폴더 보존" bash -c '[ -d /etc ] && [ -d "$0/odd" ]' "$VAULT_ROOT"
# 비밀 디렉터리가 symlink
mkvault sl2 1; mv "$VAULT_CONFIG_DIR/vaults/sl2" "$W/real-sec"; ln -s "$W/real-sec" "$VAULT_CONFIG_DIR/vaults/sl2"
rc sl2 --yes; chk "비밀 디렉터리가 심볼릭 링크면 거부" bash -c '[ $1 = 1 ] && [ -e "$2/couch-password" ]' x $RC "$W/real-sec"
rm -f "$VAULT_CONFIG_DIR/vaults/sl2"

# ---- 정비 락 rc 75 ----
S0=$(snap); ( flock -x "$W/maint.lock" sleep 6 ) & LK=$!; sleep 1
rc zed --yes; R75=$RC; wait $LK
chk "정비 락 사용 중이면 rc 75" eq $R75 75
chk "  → 아무것도 안 바뀜" eq "$(snap)" "$S0"

# ---- 순서: 폴더 삭제 단계 실패 시 레지스트리 보존(재실행 가능) ----
: > "$W/req.log"; touch "$W/DB_FAIL"; rc zed --yes
chk "DB 삭제 실패 rc 1(500)" eq $RC 1
chk "  → 폴더·비밀·레지스트리 그대로(레지스트리는 맨 마지막)" bash -c '[ -d "$0/zed" ] && [ -d "$1/vaults/zed" ] && grep -q "\"zed\"" "$2"' "$VAULT_ROOT" "$VAULT_CONFIG_DIR" "$REG"
rm -f "$W/DB_FAIL"
# 부분 진행 상태: DB·사용자는 이미 없음, 폴더는 있음
rm -f "$W/couch/db-vault-zed" "$W/couch/user-v_zed"; : > "$W/req.log"
true
rc zed --yes
chk "부분 진행(DB 없음·폴더 있음) 재실행 rc 0" eq $RC 0
chk "  → 진행 줄 [1/5]..[5/5] 와 OK purge zed" bash -c 'for n in 1 2 3 4 5; do grep -q "^\[$n/5\]" "$0" || exit 1; done; tail -n1 "$0" | grep -qx "OK purge zed"' "$W/out"
chk "  → 폴더·비밀 디렉터리·레지스트리 항목 삭제" bash -c '[ ! -e "$0/zed" ] && [ ! -e "$1/vaults/zed" ]' "$VAULT_ROOT" "$VAULT_CONFIG_DIR"
chk "  → 레지스트리에서 zed 만 빠짐" eq "$(regids)" "act keep lnk nobody odd sl2"
chk "  → 다른 vault(keep) 폴더·비밀·DB 무사" bash -c '[ -e "$0/keep/sub/note.md" ] && [ -e "$1/vaults/keep/couch-password" ] && [ -e "$2/db-vault-keep" ] && [ -e "$2/user-v_keep" ]' "$VAULT_ROOT" "$VAULT_CONFIG_DIR" "$W/couch"
# 같은 명령 다시: 레지스트리에 없음 → rc 1(할 일 없음)
rc zed --yes; chk "이미 purge 된 id 재실행 rc 1(레지스트리에 없음)" eq $RC 1

# ---- 성공 경로(DB·사용자 호출 기록) ----
: > "$W/req.log"; rc keep --yes
chk "성공 rc 0" eq $RC 0
chk "가짜 CouchDB 에 DELETE /vault-keep 와 사용자 문서 DELETE" bash -c 'grep -qx "DELETE /vault-keep" "$0" && grep -q "^DELETE /_users/org.couchdb.user:v_keep?rev=1-abc" "$0"' "$W/req.log"
chk "DB·사용자 사라짐" bash -c '[ ! -e "$0/db-vault-keep" ] && [ ! -e "$0/user-v_keep" ]' "$W/couch"
chk "폴더·비밀 디렉터리(run/db·uri-pass.keep 포함) 삭제" bash -c '[ ! -e "$0/keep" ] && [ ! -e "$1/vaults/keep" ]' "$VAULT_ROOT" "$VAULT_CONFIG_DIR"
chk "삭제 뒤 ID 재발급 가능(레지스트리에 없음)" bash -c '! grep -q "\"keep\"" "$0"' "$REG"
chk "act(활성) 무사" bash -c '[ -e "$0/act/sub/note.md" ] && [ -e "$1/vaults/act/couch-password" ] && [ -e "$2/db-vault-act" ]' "$VAULT_ROOT" "$VAULT_CONFIG_DIR" "$W/couch"
chk "로그에 purge keep ok·값 없음" bash -c 'grep -q "purge keep ok" "$0" && ! grep -qF -- "$1" "$0" "$2" "$3" && ! grep -q ADMINPW "$0" "$2" "$3"' "$VAULT_LOG" "$SECRET" "$W/out" "$W/err"
chk "출력 줄 형식 [n/5]" bash -c 'grep -qE "^\[[1-5]/5\] " "$0"' "$W/out"
chmod -R u+w "$W" 2>/dev/null
chk "--help 에 purge" bash -c '"$0" --help 2>&1 | grep -q "purge <id>"' "$A"
echo "---- FAIL=$FAIL"; [ $FAIL = 0 ]
