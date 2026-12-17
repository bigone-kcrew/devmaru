#!/usr/bin/env bash
# Task 5 시험: 일회용 환경만(vtask7-*, ~/vtask7). VM·docker 전용(run-all 대상 아님): bash kit/tests/docker/test-vault-sync.sh
# CouchDB(kit/couchdb/compose.yml + tst-vault-couchdb-init) + 시험 회원(tst-member-vault-setup) + tst-vault-admin enable/disable/status/conflicts/rotate.
# "두 번째 클라이언트" B = 우리 래퍼 없이 같은 Setup URI 로 만든 평범한 livesync-cli 데몬 컨테이너(test-setup-uri.sh 와 같은 방식).
# 비밀은 값으로 grep 하되 출력에는 찍지 않는다.
set -uo pipefail
source "$(dirname "$0")/../obsidian_layout.sh"; KIT=$(mktemp -d)/k; obsidian_layout "$KIT" || exit 1
W=${W:-$HOME/vtask7}; P=vtask7; export VAULT_NET=$P-net VAULT_CONTAINER=$P-couch VAULT_MEM=512m
IMG=couchdb:3.5.4@sha256:7a230ebf27b5889f263108ea3d3bb37ae3337302c4a40520ded6571690425214
CLI=ghcr.io/vrtmrz/livesync-cli:1.0.56-cli@sha256:74abb9af68e373c7b4683399220a215265f440220437151eb31ca468be22247c
FAIL=0; ID=vt5; U=$(id -u)
ok()  { echo "PASS  $*"; }
bad() { echo "FAIL  $*"; FAIL=$((FAIL+1)); }
inf() { echo "INFO  $*"; }
chk() { local m=$1; shift; if "$@"; then ok "$m"; else bad "$m"; fi; }
eq()  { [ "$1" = "$2" ]; }
mask() { sed -E 's/("?[A-Za-z_]*(assword|assphrase|Key|PASS)"?[:=] *"?)[^" ,}]+/\1***/g'; }
cleanup() {
  [ -n "${KEEP:-}" ] && { echo "KEEP set: $W 보존"; return; }
  docker compose -p $P-d-$ID -f "$KIT/compose/vault.compose.tmpl" down -v >/dev/null 2>&1
  docker rm -fv $(docker ps -aq --filter "name=^$P-") >/dev/null 2>&1
  docker compose -p $P -f "$KIT/couchdb/compose.yml" down -v >/dev/null 2>&1
  [ -d "$W" ] && docker run --rm --user 0 --entrypoint rm -v "$W:/w" "$IMG" -rf /w/data /w/vaults >/dev/null 2>&1
  docker network rm $VAULT_NET >/dev/null 2>&1; rm -rf "$W"
}
trap cleanup EXIT
rnd() { head -c18 /dev/urandom | base64 | tr '+/' '-_' | tr -d =; }
# waitf 초 명령... : 명령이 성공할 때까지 0.5초 간격. 걸린 초는 전역 TT
waitf() { local lim=$1 t0; shift; t0=$(date +%s.%N); while :; do "$@" >/dev/null 2>&1 && { TT=$(printf '%.1f' "$(echo "$(date +%s.%N) - $t0" | bc)"); return 0; }; [ "$(echo "$(date +%s.%N) - $t0 > $lim" | bc)" = 1 ] && return 1; sleep 0.5; done; }

mkdir -p "$W/lib"; chmod 700 "$W"
export VAULT_DATA=$W/data VAULT_ENV=$W/vault.env
export VAULT_PORT=$(python3 -c 'import socket;s=socket.socket();s.bind(("127.0.0.1",0));print(s.getsockname()[1])')
APW=$(rnd); ( umask 077; printf 'COUCHDB_USER=admin\nCOUCHDB_PASSWORD=%s\nCOUCHDB_ERLANG_COOKIE=%s\nVAULT_PORT=%s\n' "$APW" "$APW" "$VAULT_PORT" > "$VAULT_ENV" )
CU=http://127.0.0.1:$VAULT_PORT
acurl() { printf 'user = "admin:%s"\n' "$APW" | curl -sS -K - --max-time 10 "$@"; }

docker network create $VAULT_NET >/dev/null || { echo "ABORT network"; exit 99; }
mkdir -p "$VAULT_DATA"
docker run --rm --user 0 --entrypoint chown -v "$W:/w" "$IMG" -R 5984:5984 /w/data || { echo "ABORT chown"; exit 99; }
docker compose -p $P -f "$KIT/couchdb/compose.yml" up -d >/dev/null 2>&1 || { echo "ABORT compose up"; exit 99; }
RETRY_DELAY=2 "$KIT/bin/tst-vault-couchdb-init" "$VAULT_ENV" >/dev/null 2>&1 || { echo "ABORT couchdb-init"; exit 99; }

# --- 샌드박스 환경: 회원 uid = 시험 사용자 uid(폴더를 직접 읽고 쓰기 위해), chown 은 no-op ---
export VAULT_ROOT=$W/vaults VAULT_CONFIG_DIR=$W/cfg VAULT_ADMIN_ENV=$VAULT_ENV VAULT_COUCH_URL=$CU VAULT_LOG=$W/vault.log
export LIB_DIR=$W/lib VAULT_CHOWN=true VAULT_UID=$U
# 공개 주소(URI 에 들어감)는 일부러 «도달 불가» 주소, 데몬이 쓰는 내부 주소는 실제 CouchDB → enable 의 주소 치환을 시험한다
export VAULT_PUBLIC_URL=http://vault.test.invalid:5984 VAULT_INTERNAL_URL=http://$P-couch:5984
export VAULT_CPREFIX=$P-d- VAULT_STATUS_INTERVAL=5 VAULT_URI_NET=$VAULT_NET
ADMIN=$KIT/bin/tst-vault-admin; SETUP=$KIT/bin/tst-member-vault-setup
VAULT_REGISTRY=$VAULT_CONFIG_DIR/vaults.json; SDIR=$VAULT_CONFIG_DIR/vaults/$ID; F=$VAULT_ROOT/$ID; RUN=$SDIR/run; C=$P-d-$ID; SJ=$F/.ai-vault/status.json
sec() { cat "$SDIR/$1"; }

chk "bash -n (admin·common·entry·status·test)" bash -c 'for f in "$@"; do bash -n "$f" || exit 1; done' _ "$ADMIN" "$KIT/lib/vault-common.sh" "$KIT/sidecar/vault-entry.sh" "$KIT/sidecar/vault-status.sh" "$0"
chk "템플릿 기본 점검 주기 60초" grep -q 'VAULT_STATUS_INTERVAL:-60' "$KIT/compose/vault.compose.tmpl"
chk "시험 회원 생성" bash -c '"$0" "$1" --label t5 >"$2" 2>&1' "$SETUP" $ID "$W/setup.out"
[ $FAIL -gt 0 ] && { tail -5 "$W/setup.out" | mask; exit 1; }

# ---- 1. 첫 enable 은 비어 있지 않은 폴더를 거부 ----
echo x > "$F/junk.md"
"$ADMIN" enable $ID >"$W/en0.out" 2>&1; rc=$?
chk "비어 있지 않은 폴더 → enable 거부(rc≠0)" test $rc -ne 0
chk "거부 메시지에 '비어 있어야'" grep -q '비어 있어야' "$W/en0.out"
chk "거부 때 컨테이너 없음" bash -c '! docker inspect "$0" >/dev/null 2>&1' $C
rm -f "$F/junk.md"

# ---- 2. enable ----
"$ADMIN" enable $ID >"$W/en1.out" 2>&1; rc=$?
chk "빈 폴더 enable rc=0" test $rc -eq 0
chk "C10: ai-vault 가 .ai-vault/ 에 설치(실행 가능·회원 소유)" bash -c '[ -x "$0/.ai-vault/ai-vault" ] && [ "$(stat -c %u "$0/.ai-vault/ai-vault")" = "$1" ]' "$F" "$(stat -c %u "$F")"
[ $rc -ne 0 ] && { tail -12 "$W/en1.out" | mask; echo "FAILS=$FAIL"; exit 1; }
chk "컨테이너 실행 중" eq "$(docker inspect -f '{{.State.Running}}' $C)" true
chk "메모리 제한 256m(268435456)" eq "$(docker inspect -f '{{.HostConfig.Memory}}' $C)" 268435456
chk "CPU 0.5(NanoCpus 500000000)" eq "$(docker inspect -f '{{.HostConfig.NanoCpus}}' $C)" 500000000
chk "실행 uid:gid = 폴더 소유자(L4: gid=uid 가정 안 함)" eq "$(docker inspect -f '{{.Config.User}}' $C)" "$(stat -c %u:%g "$F")"
chk "재시작 정책 unless-stopped" eq "$(docker inspect -f '{{.HostConfig.RestartPolicy.Name}}' $C)" unless-stopped
chk "stop_grace_period 30초" eq "$(docker inspect -f '{{.Config.StopTimeout}}' $C)" 30
chk "이미지 = 핀(태그+digest)" eq "$(docker inspect -f '{{.Config.Image}}' $C)" "$CLI"
chk "네트워크 연결 $VAULT_NET" bash -c 'docker inspect -f "{{json .NetworkSettings.Networks}}" "$0" | grep -q "$1"' $C $VAULT_NET
chk "DB(/data)·vault(/vault) 별도 마운트" bash -c 'm=$(docker inspect -f "{{range .Mounts}}{{.Destination}}={{.Source}} {{end}}" "$0"); a=$(grep -o "/data=[^ ]*" <<<"$m"); b=$(grep -o "/vault=[^ ]*" <<<"$m"); [ -n "$a" ] && [ -n "$b" ] && [ "${a#*=}" != "${b#*=}" ]' $C
chk "레지스트리 enabled=true" eq "$(python3 -I -c 'import json,sys;print([e for e in json.load(open(sys.argv[1])) if e["id"]==sys.argv[2]][0]["enabled"])' "$VAULT_REGISTRY" $ID)" True
chk "설정 패치됨(liveSync·무시 파일)" bash -c 'grep -q "\"liveSync\": true" "$0" && grep -q "\"useIgnoreFiles\": true" "$0" && grep -q "ignoreFiles\": \".livesync/ignore" "$0"' "$RUN/cfg/s.json"
chk "데몬 연결 주소가 내부 주소로 바뀜(공개 주소 아님)" bash -c 'docker logs "$0" 2>&1 | grep "Database:" | tail -1 | grep -q "Database: http://$1/"' $C "$P-couch:5984"
chk ".livesync/ignore 에 .ai-vault/ 와 *.tmp" bash -c 'grep -qx ".ai-vault/" "$0" && grep -qx "\*.tmp" "$0"' "$F/.livesync/ignore"

# ---- 3. docker inspect·logs 에 비밀 없음 ----
docker inspect $C > "$W/inspect.json"; docker logs $C > "$W/logs.txt" 2>&1
for s in couch-password e2ee-passphrase uri uri-pass recovery; do
  chk "docker inspect 에 $s 값 없음" bash -c '! grep -qF -- "$(cat "$0")" "$1"' "$SDIR/$s" "$W/inspect.json"
  chk "docker logs 에 $s 값 없음" bash -c '! grep -qF -- "$(cat "$0")" "$1"' "$SDIR/$s" "$W/logs.txt"
done
chk "docker inspect 에 관리자 비밀번호 없음" bash -c '! grep -qF -- "$0" "$1"' "$APW" "$W/inspect.json"
chk "Env 에 PASSWORD/PASSPHRASE 이름 없음" bash -c '! grep -Ei "\"[A-Z_]*(PASSWORD|PASSPHRASE|SECRET)[A-Z_]*=" "$0"' "$W/inspect.json"
chk "비밀 복사본은 0400·회원 uid" bash -c '[ "$(stat -c %a:%u "$0/couch-password")" = "400:$1" ]' "$RUN/sec" $U
chk "run 상위 디렉터리 0700" eq "$(stat -c %a "$SDIR")" 700

# ---- 4. 상태 파일 ----
waitf 40 test -s "$SJ"; chk "status.json 생성(${TT:-?}s)" test -s "$SJ"
pj() { python3 -I -c 'import sys,json;v=json.load(open(sys.argv[1])).get(sys.argv[2]);print(json.dumps(v) if isinstance(v,(list,dict)) else v)' "$SJ" "$1"; }
ep() { date -u -d "$1" +%s 2>/dev/null; }
chk "status.json 모드 600·소유 회원 uid" eq "$(stat -c %a:%u "$SJ")" "600:$U"
chk "status.json 필드 7개" bash -c 'python3 -I -c "import json,sys;d=json.load(open(sys.argv[1]));sys.exit(0 if {\"last_check\",\"last_sync_ok\",\"couch_ok\",\"conflicts_count\",\"conflict_ids\",\"db_docs\",\"daemon_pid_alive\"}<=set(d) else 1)" "$0"' "$SJ"
chk "daemon_pid_alive=True" eq "$(pj daemon_pid_alive)" True
chk "conflicts_count=0" eq "$(pj conflicts_count)" 0
chk "last_sync_ok 신선(<=20s)" bash -c '[ $(( $(date +%s) - $1 )) -le 20 ]' _ "$(ep "$(pj last_sync_ok)")"
chk "status.json 에 비밀 없음" bash -c '! grep -qF -- "$(cat "$0")" "$2" && ! grep -qF -- "$(cat "$1")" "$2"' "$SDIR/couch-password" "$SDIR/e2ee-passphrase" "$SJ"
dsk() { [ -n "$(pj disk_bytes)" ] && [ "$(pj disk_bytes)" != None ]; }
waitf 20 dsk; chk "L7 status.json 에 disk_bytes(숫자)" bash -c '[[ "$(python3 -I -c "import sys,json;print(json.load(open(sys.argv[1]))[\"disk_bytes\"])" "$0")" =~ ^[0-9]+$ ]]' "$SJ"
DA=$(pj disk_at); sleep 12
chk "L7 disk_bytes 는 10분 주기(12초 뒤 disk_at 불변, last_check 는 갱신)" bash -c '[ "$(python3 -I -c "import sys,json;print(json.load(open(sys.argv[1]))[\"disk_at\"])" "$0")" = "$1" ]' "$SJ" "$DA"
chk "L7 admin status 에 disk_bytes·quota_warn=false" bash -c '"$0" status "$1" | grep -q "disk_bytes=[0-9]* quota_warn=false"' "$ADMIN" $ID
python3 -I - "$VAULT_REGISTRY" 0.00000001 <<'PY'
import sys, json
d = json.load(open(sys.argv[1])); d[0]["quota_warn_gb"] = float(sys.argv[2]); json.dump(d, open(sys.argv[1], "w"))
PY
chk "L7 한도 초과 시 quota_warn=true(경고만)" bash -c '"$0" status "$1" | grep -q "quota_warn=true"' "$ADMIN" $ID
python3 -I - "$VAULT_REGISTRY" <<'PY'
import sys, json
d = json.load(open(sys.argv[1])); d[0]["quota_warn_gb"] = 5; json.dump(d, open(sys.argv[1], "w"))
PY
chk "status.tmp 잔재 없음" bash -c '[ ! -e "$0.tmp" ]' "$SJ"

# ---- 5. 두 번째 클라이언트 B(평범한 데몬) ----
B=$W/B; mkdir -p $B/{cfg,db,v}
bcli() { docker run --rm -i --user $U --memory 512m --network $VAULT_NET -v $B/cfg:/cfg -v $B/db:/data -v $B/v:/vault $CLI "$@"; }
bcli init-settings /cfg/s.json >/dev/null 2>&1 || { echo "ABORT B init"; exit 99; }
sec uri-pass | bcli --settings /cfg/s.json --vault /vault setup "$(sec uri)" >/dev/null 2>"$W/errB" || { head -c300 "$W/errB" | mask; echo "ABORT B setup"; exit 99; }
sed -i -e 's/"liveSync": false/"liveSync": true/' $B/cfg/s.json
RID=$(bcli --settings /cfg/s.json --vault /vault remote-ls 2>/dev/null | grep -m1 '[[:space:]]active[[:space:]]' | cut -f1)
CS=$(bcli --settings /cfg/s.json --vault /vault remote-export "$RID" 2>/dev/null | grep -m1 '^sls+' | sed "s#@vault.test.invalid:5984/#@$P-couch:5984/#")
bcli --settings /cfg/s.json --vault /vault remote-set "$RID" "$CS" >/dev/null 2>&1; unset CS
bcli --settings /cfg/s.json --vault /vault sync >/dev/null 2>&1 || { echo "ABORT B sync"; exit 99; }
bcli --settings /cfg/s.json --vault /vault mirror >/dev/null 2>&1
docker run -d --name $P-clientB --user $U --memory 512m --network $VAULT_NET --stop-timeout 30 -v $B/cfg:/cfg -v $B/db:/data -v $B/v:/vault $CLI --settings /cfg/s.json --vault /vault daemon >/dev/null || { echo "ABORT B daemon"; exit 99; }
sleep 5
nfc() { python3 -I -c 'import os,sys,unicodedata as u
d=sys.argv[1]; want=u.normalize("NFC",sys.argv[2])
sys.exit(0 if any(u.normalize("NFC",f)==want for f in os.listdir(d)) else 1)' "$@"; }

mkdir -p "$F/AI"; printf '# a2b\nhello\n' > "$F/AI/a2b.md"
waitf 5 test -f "$B/v/AI/a2b.md"; chk "A(회원 폴더)→B 도착 ≤5s(${TT:-timeout}s)" test -f "$B/v/AI/a2b.md"
chk "B 의 내용 일치" cmp -s "$F/AI/a2b.md" "$B/v/AI/a2b.md"
mkdir -p "$B/v/AI"; printf 'from B\n' > "$B/v/AI/b2a.md"
waitf 5 test -f "$F/AI/b2a.md"; chk "B→A(회원 폴더) 도착 ≤5s(${TT:-timeout}s)" test -f "$F/AI/b2a.md"
rm -f "$F/AI/a2b.md"
waitf 5 test ! -e "$B/v/AI/a2b.md"; chk "A 삭제 → B 삭제 전파 ≤5s(${TT:-timeout}s)" test ! -e "$B/v/AI/a2b.md"
python3 -I -c 'import sys,unicodedata as u;open("%s/%s.md"%(sys.argv[1],u.normalize("NFD","한글 노트")),"w").write("nfd\n")' "$F/AI"
waitf 5 nfc "$B/v/AI" "한글 노트.md"; chk "NFD 한글 이름 A→B ≤5s(${TT:-timeout}s)" nfc "$B/v/AI" "한글 노트.md"
python3 -I -c 'import sys,unicodedata as u;open("%s/%s.md"%(sys.argv[1],u.normalize("NFD","역방향 노트")),"w").write("nfd2\n")' "$B/v/AI"
waitf 5 nfc "$F/AI" "역방향 노트.md"; chk "NFD 한글 이름 B→A ≤5s(${TT:-timeout}s)" nfc "$F/AI" "역방향 노트.md"
chk "한글 이름 중복 파일 없음(각 폴더에 NFC 기준 노트 2개)" python3 -I -c 'import os,sys,unicodedata as u
for d in sys.argv[1:]:
    n=[u.normalize("NFC",f) for f in os.listdir(d) if "노트" in u.normalize("NFC",f)]
    if len(n)!=2 or len(set(n))!=2: sys.exit(1)' "$F/AI" "$B/v/AI"
# 제외 규칙: 숨김 폴더·.tmp 는 전파되지 않는다(대조군 ctl.md 가 도착한 뒤 확인)
mkdir -p "$F/.ai-vault"; echo secret-ish > "$F/.ai-vault/x.md"; echo partial > "$F/AI/half.tmp"; echo ctl > "$F/AI/ctl.md"
waitf 8 test -f "$B/v/AI/ctl.md"; chk "대조군 ctl.md 도착(${TT:-timeout}s)" test -f "$B/v/AI/ctl.md"
sleep 6
chk ".ai-vault/ 는 B 로 전파 안 됨" test ! -e "$B/v/.ai-vault"
chk "*.tmp 는 B 로 전파 안 됨" test ! -e "$B/v/AI/half.tmp"
Q=$W/Q; mkdir -p $Q/{cfg,db,v}; cp $B/cfg/s.json $Q/cfg/s.json
qcli() { docker run --rm --user $U --memory 512m --network $VAULT_NET -v $Q/cfg:/cfg -v $Q/db:/data -v $Q/v:/vault $CLI --settings /cfg/s.json --vault /vault "$@"; }
qcli sync >/dev/null 2>&1; qcli ls > "$W/qls.out" 2>/dev/null
chk "DB 에 대조군 ctl.md 는 있고 half.tmp·.ai-vault 는 없음" bash -c 'grep -q "ctl.md" "$0" && ! grep -qE "half.tmp|ai-vault" "$0"' "$W/qls.out"

# ---- 6. CouchDB 40초 정지 ----
chk "정지 전 last_sync_ok 신선" bash -c '[ $(( $(date +%s) - $1 )) -le 20 ]' _ "$(ep "$(pj last_sync_ok)")"
docker stop $P-couch >/dev/null; T0=$(date +%s); inf "CouchDB 정지 T0=$T0"
sleep 40
LSO=$(ep "$(pj last_sync_ok)"); LCK=$(ep "$(pj last_check)")
chk "정지 중 last_sync_ok 가 정지 시작 이전(지연 표시): ok=$((LSO-T0))s" test "$LSO" -le "$T0"
chk "정지 중에도 last_check 는 갱신(점검 계속)" test "$LCK" -gt "$T0"
chk "정지 중 couch_ok=False" eq "$(pj couch_ok)" False
chk "정지 중 컨테이너는 계속 실행(데몬 안 죽음)" eq "$(docker inspect -f '{{.State.Running}}' $C)" true
docker start $P-couch >/dev/null; T1=$(date +%s)
for i in $(seq 40); do [ "$(acurl -o /dev/null 2>/dev/null -w '%{http_code}' $CU/_up)" = 200 ] && break; sleep 1; done
echo recov > "$F/AI/after-outage.md"
waitf 90 test -f "$B/v/AI/after-outage.md"; chk "복구 후 A→B 전파(${TT:-timeout}s, 복구 로그 없음)" test -f "$B/v/AI/after-outage.md"
chk "복구 후 컨테이너 재시작 없음(RestartCount 0)" eq "$(docker inspect -f '{{.RestartCount}}' $C)" 0
fresh() { [ $(( $(date +%s) - $(ep "$(pj last_sync_ok)") )) -le 12 ]; }
waitf 30 fresh; chk "복구 후 last_sync_ok 다시 신선(${TT:-timeout}s)" fresh
chk "복구 후 couch_ok=True" eq "$(pj couch_ok)" True

# ---- 7. 실제 충돌 → status.json·conflicts ----
echo base > "$F/AI/c.md"; waitf 8 test -f "$B/v/AI/c.md"; chk "충돌 시험 기준 파일 양쪽 도착" test -f "$B/v/AI/c.md"
docker stop -t 30 $P-clientB >/dev/null; sleep 2
printf 'edit-A\n' > "$F/AI/c.md"; sleep 8; printf 'edit-B\n' > "$B/v/AI/c.md"
docker start $P-clientB >/dev/null
confl() { [ "$(pj conflicts_count)" -ge 1 ]; }
waitf 60 confl; chk "status.json conflicts_count>=1(${TT:-timeout}s)" confl
chk "conflict_ids 비어 있지 않음·12자 hex" bash -c 'python3 -I -c "import json,sys,re;d=json.load(open(sys.argv[1]))[\"conflict_ids\"];sys.exit(0 if d and all(re.fullmatch(r\"[0-9a-f]{12}\",x) for x in d) else 1)" "$0"' "$SJ"
chk "status.json 에 파일명·경로 없음" bash -c '! grep -qE "c\.md|AI/|노트" "$0"' "$SJ"
"$ADMIN" conflicts $ID >"$W/conf.out" 2>&1; rc=$?
chk "admin conflicts rc=0" test $rc -eq 0
chk "admin conflicts 가 AI/c.md 를 나열" grep -q 'CONFLICT  AI/c.md' "$W/conf.out"
sed -n '1,12p' "$W/conf.out" | mask | cut -c1-200 | sed 's/^/      /'
chk "conflicts 임시 폴더 정리됨" bash -c '! ls -d "$0"/conflicts.* >/dev/null 2>&1' "$SDIR"
chk "admin status: 컨테이너·충돌 개수 표시, 비밀 없음" bash -c 'o=$("$0" status "$1"); grep -q "container=running" <<<"$o" && grep -q "conflicts=" <<<"$o" && ! grep -qF -- "$(cat "$2")" <<<"$o"' "$ADMIN" $ID "$SDIR/couch-password"

# ---- 8. resolve 한 번 시험(별도 DB 폴더, 기록용) ----
R=$W/R; mkdir -p $R/{cfg,db,v}; cp "$RUN/cfg/s.json" $R/cfg/s.json
rcli() { docker run --rm --user $U --memory 512m --network $VAULT_NET -v $R/cfg:/cfg -v $R/db:/data -v $R/v:/vault $CLI --settings /cfg/s.json --vault /vault "$@"; }
rcli sync >/dev/null 2>&1; rcli info AI/c.md > "$W/info.out" 2>&1
echo "      info(마스킹):"; mask < "$W/info.out" | cut -c1-160 | head -20 | sed 's/^/        /'
REVS=$(grep -oE '[0-9]+-[0-9a-f]{32}' "$W/info.out" | sort -u)
AC=$(head -c6 "$F/AI/c.md"); inf "resolve 전 폴더 내용: A=$AC B=$(head -c6 "$B/v/AI/c.md")"
WIN=""; for r in $REVS; do c=$(rcli cat-rev AI/c.md "$r" 2>/dev/null); inf "rev ${r%%-*}-… 내용 앞부분: $(echo "$c" | head -c 6)"; [ "$(echo "$c" | head -c 6)" != "$AC" ] && WANT=$(echo "$c" | head -c 6) && WIN=$r; done
if [ -n "$WIN" ]; then
  rcli resolve AI/c.md "$WIN" >"$W/resolve.out" 2>&1; inf "resolve rc=$? $(head -c 150 "$W/resolve.out" | tr '\n' ' ')"
  rcli sync >/dev/null 2>&1
  same() { [ "$(head -c6 "$F/AI/c.md")" = "$WANT" ] && [ "$(head -c6 "$B/v/AI/c.md")" = "$WANT" ]; }
  waitf 40 same && inf "resolve 결과가 데몬 A·B 폴더에 전파됨(${TT}s)" || inf "resolve 결과가 40초 안에 데몬 폴더에 반영되지 않음: A=$(head -c6 "$F/AI/c.md") B=$(head -c6 "$B/v/AI/c.md")"
  nc() { [ "$(pj conflicts_count)" = 0 ]; }
  waitf 30 nc && inf "status.json conflicts_count 0 으로 복귀(${TT}s)" || inf "status.json conflicts_count=$(pj conflicts_count) (30초 후)"
else inf "A 폴더와 다른 내용의 리비전을 찾지 못해 resolve 시험 생략"; fi

# ---- 9. disable / 재 enable / rotate ----
"$ADMIN" disable $ID >"$W/dis.out" 2>&1; chk "disable rc=0" test $? -eq 0
chk "disable 후 컨테이너 정지" eq "$(docker inspect -f '{{.State.Running}}' $C)" false
chk "disable 후 폴더 파일 유지" test -f "$F/AI/b2a.md"
chk "disable 후 로컬 DB·설정 유지" bash -c '[ -s "$0/cfg/s.json" ] && [ -n "$(ls -A "$0/db")" ]' "$RUN"
chk "disable 후 레지스트리 enabled=false" eq "$(python3 -I -c 'import json,sys;print([e for e in json.load(open(sys.argv[1])) if e["id"]==sys.argv[2]][0]["enabled"])' "$VAULT_REGISTRY" $ID)" False
chk "disable 후 status 가 container=exited" bash -c '"$0" status "$1" | grep -q "container=exited"' "$ADMIN" $ID
"$ADMIN" enable $ID >"$W/en2.out" 2>&1; chk "재 enable(폴더 비어 있지 않아도) rc=0" test $? -eq 0
chk "재 enable 후 실행 중" eq "$(docker inspect -f '{{.State.Running}}' $C)" true
chk "재 enable 로 Setup URI 복사본 제거" bash -c '[ ! -e "$0/uri" ]' "$RUN/sec"
H0=$(sha256sum "$SDIR/uri" | cut -d' ' -f1); R0=$(sha256sum "$SDIR/recovery" | cut -d' ' -f1)
"$ADMIN" rotate $ID >"$W/rot.out" 2>&1; chk "rotate rc=0" test $? -eq 0
chk "rotate: 새 uri 파일(내용 변경)" bash -c '[ "$(sha256sum "$0/uri" | cut -d" " -f1)" != "$1" ]' "$SDIR" "$H0"
chk "rotate: 복구 코드 동일" eq "$(sha256sum "$SDIR/recovery" | cut -d' ' -f1)" "$R0"
chk "rotate: uri 모드 600" eq "$(stat -c %a "$SDIR/uri")" 600
chk "rotate 출력에 URI·uri-pass 값 없음" bash -c '! grep -qF -- "$(cat "$0/uri")" "$1" && ! grep -qF -- "$(cat "$0/uri-pass")" "$1"' "$SDIR" "$W/rot.out"
chk "rotate 출력에 저장 위치 표시" grep -q "$SDIR/uri" "$W/rot.out"
chk "rotate 임시 디렉터리 정리" bash -c '! ls -d "$0"/gen.* >/dev/null 2>&1' "$SDIR"
chk "재 enable 뒤에도 데몬 동작(B→A)" bash -c 'echo again > "$1/AI/again.md"; for i in $(seq 20); do [ -f "$0/AI/again.md" ] && exit 0; sleep 1; done; exit 1' "$F" "$B/v"
chk "admin 로그에 비밀 없음" bash -c '! grep -qF -- "$(cat "$0")" "$1"' "$SDIR/couch-password" "$VAULT_LOG"
# ---- 10. retire: 데몬 정지 + Setup URI 삭제(L1·M5) ----
"$ADMIN" retire $ID >"$W/ret.out" 2>&1; chk "retire rc=0" test $? -eq 0
chk "retire 가 데몬 컨테이너 정지" eq "$(docker inspect -f '{{.State.Running}}' $C)" false
chk "retire 뒤 uri·uri-pass 삭제" bash -c '[ ! -e "$0/uri" ] && [ ! -e "$0/uri-pass" ] && [ -s "$0/couch-password" ] && [ -s "$0/recovery" ]' "$SDIR"
chk "retire 뒤 레지스트리 retired·enabled=false" python3 -I -c 'import sys,json;e=json.load(open(sys.argv[1]))[0];sys.exit(0 if e["retired"] is True and e["enabled"] is False else 1)' "$VAULT_REGISTRY"
chk "retire 뒤 폴더 보존" test -f "$F/AI/b2a.md"
echo "== 결과: FAIL=$FAIL =="; exit $FAIL
