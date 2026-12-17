#!/usr/bin/env bash
# obsidian: 실제 CouchDB 로 compaction + DR 중지 복사 블록 + 복원 훈련(DB 삭제 → 정지 복사본 복원 → init 재실행 → 데몬 재연결·run/db 초기화 → 파일 일치).
# vault 키트 test-vault-backup.sh 의 B2 이식. 킷의 <접두어>-dr-backup-create 에서 obsidian 블록을 그대로 잘라 쓴다. VM·docker 전용(run-all 대상 아님; rsync 필요).
# 실행: bash kit/tests/docker/obsidian-restore.sh   — docs/OBSIDIAN.md «복원» 절의 절차(resync 포함)가 이 시험이 실제로 돈 순서다.
set -uo pipefail
source "$(dirname "$0")/../obsidian_layout.sh"; H="$(cd "$(dirname "$0")/../../.." && pwd)"; KIT=$(mktemp -d)/k; obsidian_layout "$KIT" || exit 1
T=$(mktemp -d); FAIL=0
ok()  { echo "PASS  $*"; }
bad() { echo "FAIL  $*"; FAIL=$((FAIL+1)); }
inf() { echo "INFO  $*"; }
chk() { local m=$1; shift; if "$@"; then ok "$m"; else bad "$m"; fi; }
eq()  { [ "$1" = "$2" ]; }
mask() { sed -E 's/("?[A-Za-z_]*(assword|assphrase|Key|PASS)"?[:=] *"?)[^" ,}]+/\1***/g'; }
RC_CLEAN=:
trap '[ -n "${KEEP:-}" ] && { echo "KEEP: $T $W 보존"; exit; }; eval "$RC_CLEAN"; rm -rf "$T" "${KIT%/k}"' EXIT
command -v docker >/dev/null && command -v rsync >/dev/null || { echo "docker/rsync 없음 — 건너뜀"; exit 0; }
W=${W:-$HOME/vtask10}; P=vtask10; U=$(id -u)
export VAULT_NET=$P-net VAULT_CONTAINER=$P-couch VAULT_MEM=512m
IMG=couchdb:3.5.4@sha256:7a230ebf27b5889f263108ea3d3bb37ae3337302c4a40520ded6571690425214
CLI=ghcr.io/vrtmrz/livesync-cli:1.0.56-cli@sha256:74abb9af68e373c7b4683399220a215265f440220437151eb31ca468be22247c
ID2=vt10
RC_CLEAN='docker rm -fv $(docker ps -aq --filter "name=^vtask10-") >/dev/null 2>&1; docker compose -p vtask10 -f "$KIT/couchdb/compose.yml" down -v >/dev/null 2>&1; [ -d "$W" ] && docker run --rm --user 0 --entrypoint rm -v "$W:/w" "$IMG" -rf /w/data /w/vaults /w/stage /w/stage2 /w/stage3 >/dev/null 2>&1; docker network rm vtask10-net >/dev/null 2>&1; rm -rf "$W"'
mkdir -p "$W/lib"; chmod 700 "$W"
export VAULT_DATA=$W/data VAULT_ENV=$W/vault.env
export VAULT_PORT=$(python3 -c 'import socket;s=socket.socket();s.bind(("127.0.0.1",0));print(s.getsockname()[1])')
APW=$(head -c18 /dev/urandom | base64 | tr '+/' '-_' | tr -d =)
( umask 077; printf 'COUCHDB_USER=admin\nCOUCHDB_PASSWORD=%s\nCOUCHDB_ERLANG_COOKIE=%s\nVAULT_PORT=%s\n' "$APW" "$APW" "$VAULT_PORT" > "$VAULT_ENV" )
CU=http://127.0.0.1:$VAULT_PORT
acurl() { printf 'user = "admin:%s"\n' "$APW" | curl -sS -K - --max-time 20 "$@"; }
waitf() { local lim=$1 t0; shift; t0=$(date +%s); while :; do "$@" >/dev/null 2>&1 && return 0; [ $(( $(date +%s) - t0 )) -gt "$lim" ] && return 1; sleep 0.5; done; }
docker network create $VAULT_NET >/dev/null || { echo "ABORT network"; FAIL=$((FAIL+1)); exit 1; }
mkdir -p "$VAULT_DATA"; docker run --rm --user 0 --entrypoint chown -v "$W:/w" "$IMG" -R 5984:5984 /w/data || { echo "ABORT chown"; FAIL=$((FAIL+1)); exit 1; }
docker compose -p $P -f "$KIT/couchdb/compose.yml" up -d >/dev/null 2>&1 || { echo "ABORT compose up"; FAIL=$((FAIL+1)); exit 1; }
RETRY_DELAY=2 "$KIT/bin/tst-vault-couchdb-init" "$VAULT_ENV" >/dev/null 2>&1 || { echo "ABORT couchdb-init"; FAIL=$((FAIL+1)); exit 1; }
export VAULT_ROOT=$W/vaults VAULT_CONFIG_DIR=$W/cfg VAULT_ADMIN_ENV=$VAULT_ENV VAULT_COUCH_URL=$CU VAULT_LOG=$W/vault.log
export LIB_DIR=$W/lib VAULT_CHOWN=true VAULT_UID=$U VAULT_PUBLIC_URL=http://vault.test.invalid:5984 VAULT_INTERNAL_URL=http://$P-couch:5984
export VAULT_CPREFIX=$P-d- VAULT_STATUS_INTERVAL=5 VAULT_URI_NET=$VAULT_NET
cp "$KIT/setup-uri/dec.ts" "$LIB_DIR/dec.ts" 2>/dev/null
ADMIN=$KIT/bin/tst-vault-admin SETUP=$KIT/bin/tst-member-vault-setup REG=$W/cfg/vaults.json SDIR=$W/cfg/vaults/$ID2 F=$W/vaults/$ID2 CN=$P-d-$ID2
"$SETUP" $ID2 --label t10 >"$W/setup.out" 2>&1 || { tail -5 "$W/setup.out" | mask; bad "시험 회원 생성"; exit 1; }
"$ADMIN" enable $ID2 >"$W/en.out" 2>&1 || { tail -8 "$W/en.out" | mask; bad "enable"; exit 1; }
ok "시험 회원 생성·데몬 enable"
cleanup_dbs() { :; }
# --- 문서 작성(회원 폴더 = 데몬이 DB 로 올림) ---
mkdir -p "$F/AI" "$F/archive" "$F/raw"
for i in 1 2 3 4 5; do printf 'note %s %s\n' "$i" "$(head -c 200 /dev/urandom | base64 -w0)" > "$F/AI/n$i.md"; done
echo "in archive folder" > "$F/archive/x.md"; echo "in raw folder" > "$F/raw/y.md"
python3 -I -c 'import sys,unicodedata as u;open("%s/%s.md"%(sys.argv[1],u.normalize("NFD","한글 노트")),"w").write("nfd\n")' "$F/AI"
head -c 40000 /dev/urandom > "$F/AI/blob.bin"
mcurl() { printf 'user = "v_%s:%s"\n' "$ID2" "$(cat "$SDIR/couch-password")" | curl -sS -K - --max-time 20 "$@"; }
docs() { acurl "$CU/vault-$ID2" | python3 -I -c 'import sys,json;print(json.load(sys.stdin).get("doc_count",-1))'; }
manifest() { (cd "$1" && find . -type f ! -path './.ai-vault/*' ! -path './.livesync/*' -print0 | sort -z | xargs -0 sha256sum); }
settled() { local a b; a=$(docs); sleep 4; b=$(docs); [ "$a" = "$b" ] && [ "$a" -gt 10 ]; }
waitf 60 settled; chk "문서가 DB 로 업로드됨(doc_count>10)" test "$(docs)" -gt 10
sleep 6; MANI=$(manifest "$F"); NFILES=$(wc -l <<<"$MANI"); DOCS0=$(docs)
inf "파일 $NFILES개 · DB 문서 $DOCS0 · 크기(file) $(acurl "$CU/vault-$ID2" | python3 -I -c 'import sys,json;print(json.load(sys.stdin)["sizes"]["file"])') B"
# 쓰기 몇 번 더(compaction 전 리비전 누적)
for r in 1 2 3; do for i in 1 2 3; do echo "rev$r $(date +%s%N)" >> "$F/AI/n$i.md"; done; sleep 3; done
waitf 60 settled; sleep 5; MANI=$(manifest "$F"); DOCS0=$(docs); BEFORE=$(acurl "$CU/vault-$ID2" | python3 -I -c 'import sys,json;print(json.load(sys.stdin)["sizes"]["file"])')

# --- 실제 compaction ---
mkdir -p "$W/mt"; : > "$W/mt/lock"
VAULT_MAINT_LIB="$KIT/tests/fixtures/tst-maint-lib.sh" TST_MAINT_LOCK="$W/mt/lock" VAULT_COMPACT_POLL=1 "$KIT/bin/tst-vault-compact" >"$W/compact.out" 2>&1; crc=$?
chk "실제 compaction rc 0·RESULT PASS" bash -c '[ "$0" = 0 ] && grep -q "RESULT PASS (성공 1" "$1"' $crc "$W/compact.out"
sed 's/^/        /' "$W/compact.out" | mask
chk "compaction 뒤 문서 수 불변" eq "$(docs)" "$DOCS0"
chk "compaction 로그에 DB 이름·회원 ID·비밀번호 없음" bash -c '! grep -qE "vault-$0|$0" "$1" && ! grep -qF -- "$2" "$1"' $ID2 "$W/compact.out" "$APW"
echo x > "$F/AI/after-compact.md"; MANI=$(manifest "$F")
waitf 40 bash -c "docs_n=\$(printf 'user = \"admin:%s\"\n' '$APW' | curl -sS -K - '$CU/vault-$ID2/_all_docs' | wc -c); [ \$docs_n -gt 0 ]"
sleep 8

# --- DR 블록(중지 복사) 실행: 킷의 <접두어>-dr-backup-create 에서 obsidian 블록·cleanup 을 그대로 잘라 가짜 경로로 돌린다 ---
DRP=$H/kit/tree/host/sbin/@@PFX@@-dr-backup-create
{ sed -n '/^# ---- Obsidian vault(선택 모듈 obsidian/,/^fi$/p' "$DRP"; } | sed -e "s#vault-couchdb#$P-couch#g" -e "s#/srv/@@PFX@@/services/vault/couchdb/data#$W/data#g" -e "s#/opt/@@PFX@@/config/vaults.json#$REG#g" -e 's#@@PFX@@#tst#g' > "$W/dr-block.sh"
sed -n '/^cleanup() {/,/^}/p' "$DRP" | sed -e "s#vault-couchdb#$P-couch#g" > "$W/dr-cleanup.sh"
chk "추출한 DR 블록·cleanup 이 비어 있지 않음" bash -c '[ "$(wc -l < "$0")" -gt 8 ] && [ "$(wc -l < "$1")" -ge 4 ]' "$W/dr-block.sh" "$W/dr-cleanup.sh"
dr_run() {   # STAGE [rsync 함수 정의 파일] — 실제 DR 과 같이 set -euo pipefail, fail/pass/have_container 제공
  ( set -euo pipefail; STAGE=$1; install -d "$STAGE"
    fail() { echo "FAIL: $*" >&2; exit 1; }; pass() { echo "PASS: $*"; }; have_container() { docker inspect "$1" >/dev/null 2>&1; }
    . "$W/dr-cleanup.sh"; [ -z "${KEEPSTAGE:-}" ] || cleanup() { [ "${VSTOP:-0}" != 1 ] || docker start $P-couch >/dev/null 2>&1 || true; }
    trap cleanup EXIT
    [ -z "${2:-}" ] || . "$2"
    . "$W/dr-block.sh" )
}
RSYNC_OK=$(find "$W/data" ! -readable 2>/dev/null | head -1)
[ -z "$RSYNC_OK" ] || inf "CouchDB 데이터 일부를 운영자 이 읽을 수 없음(root 로 실행하는 실제 DR 과 다름): 시험은 root 도우미 컨테이너로 복사 대체"
if [ -n "$RSYNC_OK" ]; then
  cat > "$W/rsync-root.sh" <<RS
rsync() { dst=\${@: -1}; src=\${@: -2:1}; del=""; [[ "\$*" == *--delete* ]] && del=1
  docker run --rm --user 0 --entrypoint sh -v "\${src%/}:/s:ro" -v "\${dst%/}:/d" $IMG -c "[ -z '\$del' ] || find /d -mindepth 1 -delete; cp -a /s/. /d/ && chown -R $U /d"; }
RS
fi
S1=$W/stage; KEEPSTAGE=1 dr_run "$S1" ${RSYNC_OK:+$W/rsync-root.sh} >"$W/dr1.out" 2>&1; drc=$?
chk "DR 블록 rc 0(PASS: obsidian vault CouchDB data staged)" bash -c '[ "$0" = 0 ] && grep -q "PASS: obsidian vault CouchDB data staged" "$1"' $drc "$W/dr1.out"
[ $drc -ne 0 ] && tail -8 "$W/dr1.out" | mask
waitf 90 bash -c "[ \"\$(docker inspect -f '{{.State.Health.Status}}' $P-couch)\" = healthy ]"
chk "DR 뒤 컨테이너 실행·healthy" bash -c '[ "$(docker inspect -f "{{.State.Running}} {{.State.Health.Status}}" "$0")" = "true healthy" ]' $P-couch
chk "스테이징에 데이터 디렉터리·레지스트리 있음" bash -c '[ -d "$0/vault/couchdb-data/shards" ] && [ -s "$0/vault/vaults.json" ]' "$S1"
chk "E2EE: 스테이징 데이터에 노트 평문이 없음(암호화 상태로만 저장)" bash -c '! grep -rqa "in archive folder" "$0/vault/couchdb-data"' "$S1"
chk "스테이징 복사본이 정지 시점 일관(.couch 파일 크기 합 = 원본)" bash -c 'a=$(find "$0" -type f -name "*.couch" -printf "%s\n" | paste -sd+ | bc); b=$(find "$1" -type f -name "*.couch" -printf "%s\n" | paste -sd+ | bc); [ "$a" = "$b" ]' "$S1/vault/couchdb-data" "$W/data"

# --- 실패 경로: 2차 rsync 실패 → 데이터는 fail, 컨테이너는 되살아남(cleanup) ---
cat > "$W/rsync-fail.sh" <<'RS'
N=0
rsync() { N=$((N+1)); [ "$N" -ge 2 ] && return 23; return 0; }
RS
dr_run "$W/stage2" "$W/rsync-fail.sh" >"$W/dr2.out" 2>&1; drc=$?
chk "2차 rsync 실패 → DR 블록 rc≠0·FAIL 메시지" bash -c '[ "$0" != 0 ] && grep -q "copy failed" "$1"' $drc "$W/dr2.out"
sleep 1; chk "실패 뒤에도 vault-couchdb 는 다시 실행 중" eq "$(docker inspect -f '{{.State.Running}}' $P-couch)" true
waitf 90 bash -c "[ \"\$(docker inspect -f '{{.State.Health.Status}}' $P-couch)\" = healthy ]"
rm -rf "$W/stage2" 2>/dev/null

# --- 복원 훈련: 정지 복사본 이후 변경 → DB 삭제 → 복원 → 데몬 재연결 → 파일 일치 ---
AD0=$(mcurl -o /dev/null -w '%{http_code}' "$CU/_all_dbs"); inf "장애 전 회원의 _all_dbs → HTTP $AD0"
echo "after backup" > "$F/AI/after-backup.md"; sleep 8   # 백업 이후 쓴 문서(복원 뒤 데몬이 다시 올려야 함)
acurl -o /dev/null -w '%{http_code}' -X DELETE "$CU/vault-$ID2" > "$W/del.code"
chk "DB 삭제(재앙 시뮬레이션) 204/200" bash -c 'grep -qE "^(200|202|204)$" "$0"' "$W/del.code"
chk "삭제 확인(404)" eq "$(acurl -o /dev/null -w '%{http_code}' "$CU/vault-$ID2")" 404
inf "복원: 컨테이너 정지 → 데이터 디렉터리 교체(root 도우미) → 기동 → init"
docker stop -t 30 $P-couch >/dev/null
docker run --rm --user 0 --entrypoint sh -v "$W/data:/d" -v "$S1/vault/couchdb-data:/s:ro" "$IMG" -c 'find /d -mindepth 1 -delete; cp -a /s/. /d/ && chown -R 5984:5984 /d' || bad "데이터 디렉터리 교체"
docker start $P-couch >/dev/null
waitf 120 bash -c "[ \"\$(docker inspect -f '{{.State.Health.Status}}' $P-couch)\" = healthy ]"; chk "복원 뒤 healthy" eq "$(docker inspect -f '{{.State.Health.Status}}' $P-couch)" healthy
RETRY_DELAY=2 "$KIT/bin/tst-vault-couchdb-init" "$VAULT_ENV" >/dev/null 2>&1; chk "복원 뒤 couchdb-init 재실행 rc 0" test $? -eq 0
chk "복원된 DB 존재·문서 수 ≥ 백업 시점($DOCS0)" test "$(docs)" -ge "$DOCS0"
chk "회원 자격으로 접근 가능(_security·사용자 복원)" eq "$(mcurl -o /dev/null -w '%{http_code}' "$CU/vault-$ID2")" 200
AD1=$(mcurl -o /dev/null -w '%{http_code}' "$CU/_all_dbs"); chk "회원의 _all_dbs 거부 응답이 장애 전과 같음(전 $AD0 · 후 $AD1)" eq "$AD1" "$AD0"
# 데몬 재연결: 백업 이후 쓴 after-backup.md 가 다시 DB 에 올라가야 함(데몬 재시작 없이)
Q=$W/Q; mkdir -p $Q/{cfg,db,v}; cp "$SDIR/run/cfg/s.json" $Q/cfg/s.json
qcli() { docker run --rm --user $U --memory 512m --network $VAULT_NET -v $Q/cfg:/cfg -v $Q/db:/data -v $Q/v:/vault $CLI --settings /cfg/s.json --vault /vault "$@"; }
reach() { rm -rf $Q/db/* $Q/v/*; qcli sync >/dev/null 2>&1; qcli ls 2>/dev/null | grep -q '^AI/after-backup.md'; }
if waitf 45 reach; then inf "데몬이 재시작 없이 자동 재연결 — 백업 이후 문서가 다시 올라감"; else
  inf "45초 안에 자동으로는 안 올라감 → 데몬 컨테이너 재시작(docker restart)만 해 본다"; docker restart -t 30 $CN >/dev/null
  if waitf 45 reach; then inf "재시작만으로 올라감"; else
    inf "재시작만으로는 안 올라감(데몬 로컬 DB 캐시가 «이미 올렸다» 고 기억) → 복원 절차: 데몬 정지 → run/db 이동(캐시 초기화) → 기동(sync→mirror 가 폴더의 새 파일을 올림)"
    docker stop -t 30 $CN >/dev/null; mv "$SDIR/run/db" "$SDIR/run/db.old"; mkdir "$SDIR/run/db"; docker start $CN >/dev/null
  fi
fi
waitf 120 reach; chk "데몬 재연결 뒤 백업 이후 쓴 문서가 복원된 DB 로 다시 올라감" reach
chk "데몬 컨테이너는 계속 실행(재시작 횟수 확인: $(docker inspect -f '{{.RestartCount}}' $CN))" eq "$(docker inspect -f '{{.State.Running}}' $CN)" true
# 새 클라이언트가 복원된 DB 에서 통째로 받아 원본과 대조
rm -rf $Q/db/* $Q/v/*; qcli sync >/dev/null 2>&1; qcli mirror >/dev/null 2>&1 || true
M2=$(manifest "$Q/v"); M1=$(manifest "$F")
chk "복원 DB → 새 클라이언트 pull: 파일 목록·sha256 이 원본 폴더와 일치(${NFILES}+1개)" eq "$M1" "$M2"
chk "복원 DB 에서 archive·raw 이름 폴더도 일치" bash -c 'cmp -s "$0/archive/x.md" "$1/archive/x.md" && cmp -s "$0/raw/y.md" "$1/raw/y.md" && cmp -s "$0/AI/blob.bin" "$1/AI/blob.bin"' "$F" "$Q/v"
chk "한글(NFD) 이름 노트 보존" python3 -I -c 'import os,sys,unicodedata as u
sys.exit(0 if any(u.normalize("NFC",f)=="한글 노트.md" for f in os.listdir(sys.argv[1])) else 1)' "$Q/v/AI"
chk "시험 출력에 관리자 비밀번호 없음" bash -c '! grep -qF -- "$0" "$1"' "$APW" "$W/compact.out"

echo "== 결과: FAIL=$FAIL =="; exit $FAIL
