#!/usr/bin/env bash
# URI 암호문 임시 보관(uri-pass.keep) 시험 — 가짜 생성기·가짜 curl, 도커·CouchDB 불필요. bash tests/test-vault-passkeep.sh
# 보관 지점은 deliver 성공 뒤·회원 발급(member-setup)뿐이다. rotate(regen_uri)는 전달하지 않으므로 보관하지 않는다(여기서 확인). rotate-credentials 전체는 test-vault-rotate.sh(서버 전용).
set -uo pipefail
source "$(dirname "$0")/obsidian_layout.sh"; KIT=$(mktemp -d)/k; obsidian_layout "$KIT" || exit 1
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
FAIL=0; ok() { echo "PASS  $*"; }; bad() { echo "FAIL  $*"; FAIL=$((FAIL+1)); }
chk() { local m=$1; shift; if "$@"; then ok "$m"; else bad "$m"; fi; }
export VAULT_TEST_MODE=1 VAULT_ROOT=$W/vaults VAULT_CONFIG_DIR=$W/cfg VAULT_LOG=$W/vault.log VAULT_PUBLIC_URL=https://vault.test.invalid VAULT_ADMIN_ENV=$W/vault.env
REG=$VAULT_CONFIG_DIR/vaults.json; ID=alice; SDIR=$VAULT_CONFIG_DIR/vaults/$ID; K=$SDIR/uri-pass.keep
mkdir -p "$SDIR/run/sec" "$VAULT_ROOT/$ID" "$W/bin"; chmod 700 "$SDIR"
echo '[{"id":"alice","path":"'$VAULT_ROOT/$ID'","enabled":true}]' > "$REG"
echo PW-couch-1234567890 > "$SDIR/couch-password"; echo E2EE-pass-abc > "$SDIR/e2ee-passphrase"; echo sls-id-v1:aaaa > "$SDIR/recovery"
printf 'COUCHDB_USER=admin\nCOUCHDB_PASSWORD=ADMINPW-zzz\n' > "$VAULT_ADMIN_ENV"
# 가짜 생성기: 호출마다 다른 암호문. uri-until = VT_UNTIL(ms; 기본 지금+6일)·none·빈 값(누락)
cat > "$W/fake-uri" <<'SH'
#!/bin/sh
out=$3; n=$(cat "$VT_STATE" 2>/dev/null || echo 0); n=$((n+1)); echo $n > "$VT_STATE"
echo "obsidian://setuplivesync?settings=URIBODY$n" > "$out/uri"; echo "URIPASS-word-$n" > "$out/uri-pass"; echo "$id_recovery_code" > "$out/recovery"
if [ "${VT_UNTIL-x}" = x ]; then echo $(( $(date +%s%3N) + 518400000 )) > "$out/uri-until"; elif [ -n "$VT_UNTIL" ]; then echo "$VT_UNTIL" > "$out/uri-until"; fi
SH
# 가짜 curl: /_up → 200, 그 밖(DB·사용자)은 404 (retire 가 «없음 확인» 경로로 끝나게)
cat > "$W/bin/curl" <<'SH'
#!/bin/sh
cat >/dev/null
case "$*" in *"/_up"*) printf '\n200';; *) printf '\n404';; esac
SH
cat > "$W/fake-curl" <<'SH'
#!/bin/sh
cat >/dev/null; printf '200'
SH
chmod 755 "$W/fake-uri" "$W/bin/curl" "$W/fake-curl"; export VT_STATE=$W/state VAULT_SETUP_URI_BIN=$W/fake-uri VAULT_DELIVER_CURL=$W/fake-curl
A=$KIT/bin/tst-vault-admin; D=$KIT/bin/tst-vault-deliver; C=$KIT/bin/tst-vault-compact
now() { date +%s; }
SECRETS='PW-couch|E2EE-pass|sls-id-v1|ADMINPW'
val() { sed -n 2p "$K"; }
show() { "$A" pass-show $ID --passphrase-fd 7 7>"$W/fd.out" >"$W/so" 2>"$W/se"; RC=$?; }
mode() { stat -c '%a %U' "$1"; }

# ===== rotate 는 전달하지 않으므로 보관하지 않는다 =====
"$A" rotate $ID >/dev/null 2>&1; chk "rotate(미전달 쌍)는 보관 파일을 만들지 않음" test ! -e "$K"
{ echo $(( $(now) + 500 )); echo URIPASS-keepme; } > "$K"; "$A" rotate $ID >/dev/null 2>&1
chk "rotate 는 기존 보관분을 바꾸지 않음(전달된 쌍 유지)" bash -c '[ "$(sed -n 2p "$0")" = URIPASS-keepme ]' "$K"; rm -f "$K"
# ===== 저장: deliver 성공 뒤 =====
for t in "$A" "$D" "$C" "$KIT/bin/tst-member-vault-setup" "$KIT/lib/vault-common.sh"; do chk "bash -n $(basename "$t")" bash -n "$t"; done
export PATH="$W/bin:$PATH"
U1=$(( $(date +%s%3N) + 3*86400000 )); VT_UNTIL=$U1 "$D" $ID >"$W/o.txt" 2>&1
chk "deliver → 보관 파일 생성·0600·소유자" bash -c '[ "$(stat -c "%a %U" "$0")" = "600 $(id -un)" ]' "$K"
chk "만료 = 생성기 usableUntil(초)" bash -c '[ "$(head -n1 "$0")" = "$1" ]' "$K" $((U1/1000))
chk "값 = 방금 생성된 uri-pass" bash -c '[ "$(sed -n 2p "$0")" = "$(sed -n "/URIPASS/p" "$1" | tr -d "\r\n")" ] || grep -qx "$(sed -n 2p "$0")" "$1"' "$K" "$W/o.txt"
chk "deliver 로그에 값 없음(출력엔 표시됨)" bash -c '! grep -qE "$1" "$0"' "$VAULT_LOG" "$SECRETS"
chk "로그에 saved 줄(값 없음)" grep -q 'pass-keep saved alice until=' "$VAULT_LOG"
P1=$(val)
# ===== 대체 =====
VT_UNTIL=$(( U1 + 86400000 )) "$D" $ID >/dev/null 2>&1
chk "새 쌍이 옛 것을 대체(값·만료 변경)" bash -c '[ "$(sed -n 2p "$0")" != "$1" ] && [ "$(head -n1 "$0")" = "$2" ]' "$K" "$P1" $(( (U1 + 86400000) / 1000 ))
# ===== 폴백 =====
for v in none ""; do VT_UNTIL=$v "$D" $ID >/dev/null 2>&1; e=$(head -n1 "$K"); chk "uri-until [${v:-누락}] → 지금+7일 폴백" bash -c '[ "$0" -gt $(( $(date +%s) + 604700 )) ] && [ "$0" -le $(( $(date +%s) + 604800 )) ]' "$e"; done
# ===== pass-show =====
"$D" $ID >/dev/null 2>&1; show
chk "pass-show rc 0·fd 에 값(개행 없음)" bash -c '[ "$0" = 0 ] && [ "$(cat "$1")" = "$(sed -n 2p "$2")" ] && [ "$(wc -l < "$1")" = 0 ]' $RC "$W/fd.out" "$K"
chk "pass-show stdout·stderr 비어 있음" bash -c '[ ! -s "$0" ] && [ ! -s "$1" ]' "$W/so" "$W/se"
chk "pass-show 가 로그에 값을 남기지 않음" bash -c '! grep -q URIPASS "$0" && grep -q "pass-show alice" "$0"' "$VAULT_LOG"
"$A" pass-show $ID >/dev/null 2>&1; chk "fd 옵션 없으면 rc 2" test $? = 2
"$A" pass-show $ID --passphrase-fd 2>/dev/null; chk "fd 값 없음 rc 2" test $? = 2
"$A" pass-show $ID --passphrase-fd 9 2>/dev/null 9>&-; chk "닫힌 fd rc 2" test $? = 2
"$A" pass-show $ID --passphrase-fd 1 >"$W/so1" 2>/dev/null; chk "fd 1(stdout) 거부 rc 2·출력 없음" bash -c '[ "$0" = 2 ] && [ ! -s "$1" ]' $? "$W/so1"
"$A" pass-show 'BAD id' --passphrase-fd 7 7>"$W/x" 2>/dev/null; chk "잘못된 id rc 2" test $? = 2
"$A" pass-show nobody1 --passphrase-fd 7 7>"$W/x" 2>/dev/null; chk "레지스트리에 없는 id rc 2" test $? = 2
"$A" pass-show ../etc --passphrase-fd 7 7>"$W/x" 2>/dev/null; chk "경로 문자 id rc 2" test $? = 2
# ===== status =====
"$A" status $ID >"$W/st.txt" 2>&1
chk "status: pass_saved_until=<epoch> 만(값 없음)" bash -c 'grep -qE "^  pass_saved_until=[0-9]+$" "$0" && ! grep -qE "URIPASS|$1" "$0"' "$W/st.txt" "$SECRETS"
# ===== 지연 삭제(만료) =====
echo $(( $(now) - 5 )) > "$W/exp"; { cat "$W/exp"; echo URIPASS-expired; } > "$K"
"$A" status $ID >"$W/st.txt" 2>&1
chk "만료분: 아무 명령(status)에서 삭제·pass_saved_until 없음" bash -c '[ ! -e "$0" ] && ! grep -q pass_saved_until "$1"' "$K" "$W/st.txt"
{ echo $(( $(now) + 100 )); echo URIPASS-live; } > "$K"; "$A" status >/dev/null 2>&1; chk "유효분은 유지" test -s "$K"
{ cat "$W/exp"; echo URIPASS-expired; } > "$K"; show
chk "만료분 pass-show rc 1·fd 비어 있음·파일 삭제" bash -c '[ "$0" = 1 ] && [ ! -s "$1" ] && [ ! -e "$2" ]' $RC "$W/fd.out" "$K"
{ echo notanumber; echo URIPASS-x; } > "$K"; show; chk "손상 파일 rc 1·삭제" bash -c '[ "$0" = 1 ] && [ ! -e "$1" ]' $RC "$K"
{ cat "$W/exp"; echo URIPASS-expired; } > "$K"; PATH=$PATH "$C" >/dev/null 2>&1; chk "compact 가 만료분 삭제(시간대·락 없어도 purge 먼저)" bash -c '[ ! -e "$0" ]' "$K"
# ===== pass-clear =====
"$D" $ID >/dev/null 2>&1; "$A" pass-clear $ID >/dev/null 2>&1; r1=$?; "$A" pass-clear $ID >/dev/null 2>&1; r2=$?
chk "pass-clear 삭제·멱등 rc 0" bash -c '[ "$0$1" = 00 ] && [ ! -e "$2" ]' $r1 $r2 "$K"
show; chk "clear 뒤 pass-show rc 1" test $RC = 1
"$A" pass-clear 'BAD id' >/dev/null 2>&1; chk "pass-clear 잘못된 id rc 2" test $? = 2
"$A" pass-clear >/dev/null 2>&1; chk "pass-clear 인자 없음 rc 2" test $? = 2
# ===== disable 유지 / retire 삭제 =====
"$D" $ID >/dev/null 2>&1; "$A" disable $ID >/dev/null 2>&1
chk "disable 은 유지(만료까지)" test -s "$K"
"$A" retire $ID >"$W/ret.txt" 2>&1; rc=$?
chk "retire rc 0" test $rc = 0; chk "retire 는 보관 파일 삭제" test ! -e "$K"
# ===== deliver(암호문 전달 성공 뒤 보관) =====
python3 - <<PY
import json; json.dump([{"id":"alice","path":"$VAULT_ROOT/alice","enabled":True}], open("$REG","w"))
PY
rm -f "$K"; U2=$(( $(date +%s%3N) + 2*86400000 ))
VT_UNTIL=$U2 "$D" $ID >"$W/dv.txt" 2>&1; rc=$?
chk "deliver(stdout) 뒤 보관: 만료=uri-until·값=화면에 보인 암호문" bash -c '[ "$0" = 0 ] && [ "$(head -n1 "$1")" = "$2" ] && grep -qx "$(sed -n 2p "$1")" "$3"' $rc "$K" $((U2/1000)) "$W/dv.txt"
chk "deliver 가 uri·uri-pass 는 지우되 보관분은 유지" bash -c '[ ! -e "$0/uri-pass" ] && [ -s "$1" ]' "$SDIR" "$K"
chk "deliver 로그에 값 없음" bash -c '! grep -qE "URIPASS|$1" "$0"' "$VAULT_LOG" "$SECRETS"
P2=$(val); "$D" $ID >/dev/null 2>&1; chk "재 deliver 로 새 쌍이 대체" bash -c '[ "$(sed -n 2p "$0")" != "$1" ]' "$K" "$P2"
# 실패한 deliver 는 보관분을 바꾸지 않는다
P3=$(val); VT_UNTIL=123 "$D" $ID >/dev/null 2>&1; chk "deliver 실패(uri-until 오류)는 보관분 불변" bash -c '[ "$(sed -n 2p "$0")" = "$1" ]' "$K" "$P3"
# ===== 프로세스 환경·argv =====
chk "보관·표시 코드가 암호문을 변수로 export 하거나 argv 로 넘기지 않음" bash -c '! grep -nE "export .*(PASS|KEEP)|pass_keep_save .*\\\$\(" "$0/lib/vault-common.sh" "$0/bin/tst-vault-admin"' "$KIT"
# ===== 백업 제외(킷의 DR) =====
DR="$(dirname "$0")/../tree/host/sbin/@@PFX@@-dr-backup-create"
chk "DR 백업: config-extra 복사(vaults 포함)가 uri-pass.keep 을 제외" bash -c 'sed -n "/^for d in .*vaults; do/,/^done/p" "$0" | grep -q -- "--exclude=.uri-pass.keep."' "$DR"
chk "DR 백업: 제외 규칙 실제 동작(rsync 같은 옵션으로 복사해도 보관 파일이 없음)" bash -c 'command -v rsync >/dev/null || exit 0; T=$(mktemp -d); mkdir -p "$T/s/alice" "$T/d"; echo x > "$T/s/alice/uri-pass.keep"; echo y > "$T/s/alice/couch-password"; rsync -a --exclude="*.bak*" --exclude="*.pre-*" --exclude="uri-pass.keep" "$T/s/" "$T/d/"; r=0; [ ! -e "$T/d/alice/uri-pass.keep" ] && [ -e "$T/d/alice/couch-password" ] || r=1; rm -rf "$T"; exit $r'

# ===== 도움말 =====
"$A" --help >"$W/help.txt" 2>&1; chk "--help 에 pass-show·pass-clear" bash -c 'grep -q "pass-show <id> --passphrase-fd" "$0" && grep -q pass-clear "$0"' "$W/help.txt"
chk "스크립트 머리말에 pass-show 설명(보관 위치·status 만)" bash -c 'grep -q "uri-pass.keep" "$0" && grep -q "pass_saved_until" "$0"' "$A"
echo "== 결과: FAIL=$FAIL =="; [ "$FAIL" = 0 ]
