#!/usr/bin/env bash
# obsidian: tst-vault-deliver 를 가짜 setup-uri·가짜 curl 로 돌린다(오프라인 — vault 키트 test-vault-deliver.sh 이식, n8n·텔레그램 구간 제외). 실행: bash kit/tests/obsidian_deliver_test.sh
set -uo pipefail
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
source "$(dirname "$0")/obsidian_layout.sh"; KIT=$W/kit; obsidian_layout "$KIT" || exit 1
FAIL=0
ok() { echo "PASS  $*"; }; bad() { echo "FAIL  $*"; FAIL=$((FAIL+1)); }
chk() { local m=$1; shift; if "$@"; then ok "$m"; else bad "$m"; fi; }
export VAULT_TEST_MODE=1 VAULT_ROOT=$W/vaults VAULT_CONFIG_DIR=$W/cfg VAULT_LOG=$W/vault.log VAULT_PUBLIC_URL=https://vault.test.invalid
REG=$VAULT_CONFIG_DIR/vaults.json; ID=alice; SDIR=$VAULT_CONFIG_DIR/vaults/$ID; N=0
mkdir -p "$SDIR/run/sec" "$SDIR/run/cfg" "$VAULT_ROOT/$ID"
echo '[{"id":"alice","path":"'$VAULT_ROOT/$ID'"}]' > "$REG"
echo PW-couch-1234567890 > "$SDIR/couch-password"; echo E2EE-pass-abc > "$SDIR/e2ee-passphrase"; echo sls-id-v1:aaaa > "$SDIR/recovery"
# 가짜 setup-uri: 호출마다 다른 URI·암호문. 복구 코드는 환경 변수 그대로. VT_FAIL_URI=1 이면 실패.
cat > "$W/fake-uri" <<'SH'
#!/bin/sh
[ -n "$VT_FAIL_URI" ] && { echo "boom" >&2; exit 1; }
out=$3; n=$(cat "$VT_STATE" 2>/dev/null || echo 0); n=$((n+1)); echo $n > "$VT_STATE"
echo "obsidian://setuplivesync?settings=URIBODY$n" > "$out/uri"; echo "URIPASS-word-$n" > "$out/uri-pass"; echo "$id_recovery_code" > "$out/recovery"
# 실제 래퍼처럼 uri-until: VT_UNTIL(기본: 지금+6일)·none(영구)·빈 값(누락)
if [ "${VT_UNTIL-x}" = x ]; then echo $(( $(date +%s%3N) + 518400000 )) > "$out/uri-until"; elif [ -n "$VT_UNTIL" ]; then echo "$VT_UNTIL" > "$out/uri-until"; fi
SH
# 가짜 curl: 인자·stdin 설정·본문 파일 내용을 기록. VT_FAIL_CURL=1 → rc 22, VT_HTTP=500 → 응답 코드 변경.
cat > "$W/fake-curl" <<'SH'
#!/bin/sh
# 본문에 "vault-pass" 가 있으면 암호문 웹훅 호출: *-pass 로 기록, VT_FAIL_PASS=1/VT_HTTP_PASS 로 실패 제어
n=; for a in "$@"; do case $a in @*) grep -q '"kind": "vault-pass"' "${a#@}" && n=-pass;; esac; done
echo "$@" > "$VT_CAP/args$n"; cat > "$VT_CAP/stdin$n"; echo x >> "$VT_CAP/calls"; [ -n "$n" ] && echo pass >> "$VT_CAP/calls"
for a in "$@"; do case $a in @*) cp "${a#@}" "$VT_CAP/body$n";; esac; done
if [ -n "$n" ]; then [ -n "$VT_FAIL_PASS" ] && { echo "curl: down" >&2; exit 22; }; printf '%s' "${VT_HTTP_PASS:-200}"; exit 0; fi
[ -n "$VT_FAIL_CURL" ] && { echo "curl: down" >&2; exit 22; }
printf '%s' "${VT_HTTP:-200}"
SH
chmod 755 "$W/fake-uri" "$W/fake-curl"; mkdir "$W/cap"; export VT_STATE=$W/state VT_CAP=$W/cap VAULT_SETUP_URI_BIN=$W/fake-uri VAULT_DELIVER_CURL=$W/fake-curl
CONF=$W/vault-deliver.env; export VAULT_DELIVER_ENV=$CONF
mkconf() { printf 'VAULT_DELIVER_WEBHOOK_URL=%s\nVAULT_DELIVER_WEBHOOK_TOKEN=%s\n%s' "${1:-https://n8n.test.invalid/webhook/vault-setup}" "${2:-TOKEN-abcdef0123456789}" "${3:-}" > "$CONF"; chmod 600 "$CONF"; }
D=$KIT/bin/tst-vault-deliver
chk "bash -n" bash -n "$D"
seed() { echo OLD-uri > "$SDIR/uri"; echo OLD-pass > "$SDIR/uri-pass"; echo OLD > "$SDIR/run/sec/uri"; echo OLD > "$SDIR/run/sec/uri-pass"; }
bj() { python3 -I -c 'import sys,json;d=json.load(open(sys.argv[1]));print(d[sys.argv[2]])' "$W/cap/body" "$1"; }
kept() { bash -c 'for f in uri uri-pass run/sec/uri run/sec/uri-pass; do [ -s "$0/$f" ] || exit 1; done' "$SDIR"; }
SECRETS='PW-couch|E2EE-pass|sls-id-v1'

# ===== stdout 채널 =====
seed; VT_FAIL_URI=1 "$D" $ID >"$W/o-f0.txt" 2>&1; rc=$?
chk "URI 생성 실패 → rc≠0·저장 파일 유지" bash -c '[ "$0" -ne 0 ]' $rc; chk "  (유지 확인)" kept
chk "임시 디렉터리 정리" bash -c '! ls -d "$0"/deliver.* >/dev/null 2>&1' "$SDIR"
"$D" $ID >"$W/o1.txt" 2>"$W/e1.txt"; rc=$?
chk "stdout 채널 rc=0" test $rc -eq 0
chk "URI 정확히 1회 출력(새로 생성한 값)" bash -c '[ "$(grep -c "URIBODY" "$0")" = 1 ] && ! grep -q OLD-uri "$0"' "$W/o1.txt"
chk "URI 암호문 정확히 1회 출력" bash -c '[ "$(grep -c "URIPASS-word-" "$0")" = 1 ]' "$W/o1.txt"
chk "URI 와 암호문이 구분선으로 분리" bash -c 'grep -n "Setup URI (이 화면" "$0" | head -1 | cut -d: -f1 > "$0.a"; grep -n "URI 암호문(이 화면" "$0" | head -1 | cut -d: -f1 > "$0.b"; [ "$(cat "$0.a")" -lt "$(cat "$0.b")" ]' "$W/o1.txt"
chk "서버·DB 출력" bash -c 'grep -q "https://vault.test.invalid" "$0" && grep -q "vault-alice" "$0"' "$W/o1.txt"
chk "다른 경로 전달 경고" grep -q '다른 경로' "$W/o1.txt"
chk "CouchDB 비밀번호·E2EE 암호문·복구 코드 미출력" bash -c '! grep -qE "$1" "$0"' "$W/o1.txt" "$SECRETS"
chk "stdout 채널은 curl 미호출" test ! -e "$W/cap/args"
chk "로그에 비밀·URI·암호문 없음" bash -c '! grep -qE "URIBODY|URIPASS|$1" "$0" && grep -q "delivered alice channel=stdout" "$0"' "$VAULT_LOG" "$SECRETS"
chk "성공 뒤 저장된 uri·uri-pass 삭제" bash -c '[ ! -e "$0/uri" ] && [ ! -e "$0/uri-pass" ]' "$SDIR"
chk "첫 동기화 전 run/sec/uri* 는 남김(안내)" bash -c '[ -e "$0/run/sec/uri" ] && grep -q "첫 동기화 전" "$1"' "$SDIR" "$W/e1.txt"
chk "복구 코드·E2EE·비밀번호 파일 유지" bash -c 'for f in couch-password e2ee-passphrase recovery; do [ -s "$0/$f" ] || exit 1; done' "$SDIR"
touch "$SDIR/run/cfg/.synced"
"$D" $ID --channel stdout >"$W/o2.txt" 2>&1; chk "두 번째 deliver(저장 uri 없이)·동기화 뒤 run/sec 삭제" bash -c '[ "$0" -eq 0 ] && [ ! -e "$1/run/sec/uri" ] && [ ! -e "$1/run/sec/uri-pass" ]' $? "$SDIR"
chk "두 번째 암호문은 첫 번째와 다름" bash -c 'a=$(grep -o "URIPASS-word-[0-9]*" "$0"); b=$(grep -o "URIPASS-word-[0-9]*" "$1"); [ -n "$a" ] && [ -n "$b" ] && [ "$a" != "$b" ]' "$W/o1.txt" "$W/o2.txt"

# ===== webhook 채널 =====
mkconf; seed
"$D" $ID --channel webhook --to bob@example.test >"$W/o3.txt" 2>"$W/e3.txt"; rc=$?
chk "webhook rc=0" test $rc -eq 0
chk "본문 kind·id·server·db·mail_to" bash -c '[ "$(python3 -I -c "import sys,json;d=json.load(open(sys.argv[1]));print(d[\"kind\"],d[\"id\"],d[\"server\"],d[\"db\"],d[\"mail_to\"])" "$0")" = "vault-setup alice https://vault.test.invalid vault-alice bob@example.test" ]' "$W/cap/body"
chk "본문 uri = 새로 생성한 값, expires_at 형식" bash -c 'grep -q "URIBODY" "$0" && ! grep -q OLD-uri "$0" && python3 -I -c "import sys,json,re;d=json.load(open(sys.argv[1]));assert re.fullmatch(r\"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ\",d[\"expires_at\"]);assert d[\"label\"]" "$0"' "$W/cap/body"
chk "본문에 암호문·비밀번호·E2EE·복구 코드 없음" bash -c '! grep -qiE "URIPASS|OLD-pass|passphrase|password|$1" "$0"' "$W/cap/body" "$SECRETS"
chk "토큰·주소는 stdin 설정으로만(argv 에 없음)" bash -c 'grep -q "TOKEN-abcdef0123456789" "$0/stdin" && grep -q "n8n.test.invalid" "$0/stdin" && ! grep -qE "TOKEN-abc|n8n.test|URIBODY" "$0/args"' "$W/cap"
chk "curl: -K - 사용·-L 없음·타임아웃·POST" bash -c 'a=$(cat "$0/args"); [[ $a == *"-K -"* && $a != *" -L"* && $a == *"--max-time"* && $a == *"-X POST"* ]]' "$W/cap"
chk "관리자 터미널에 암호문 1회·URI 는 미출력" bash -c '[ "$(grep -c "URIPASS-word-" "$0")" = 1 ] && ! grep -q URIBODY "$0" "$1"' "$W/o3.txt" "$W/e3.txt"
chk "화면·로그에 토큰·웹훅 주소·URI·비밀 없음" bash -c 'for f in "$0" "$1" "$2"; do grep -qE "TOKEN-abc|n8n.test|URIBODY|PW-couch|E2EE-pass|sls-id-v1|URIPASS" "$f" && [ "$f" != "$0" ] && exit 1; done; ! grep -qE "TOKEN-abc|n8n.test|URIBODY" "$0"' "$W/o3.txt" "$W/e3.txt" "$VAULT_LOG"
chk "성공 뒤 저장 uri·uri-pass 삭제" bash -c '[ ! -e "$0/uri" ] && [ ! -e "$0/uri-pass" ]' "$SDIR"
# 실패: curl 오류·HTTP 500·리다이렉트(302) → 파일 유지·암호문 미출력
for mode in "VT_FAIL_CURL=1" "VT_HTTP=500" "VT_HTTP=302" "VT_HTTP=000"; do
  seed; rm -f "$W/o-f.txt"; env $mode "$D" $ID --channel webhook --to bob@example.test >"$W/o-f.txt" 2>&1; rc=$?
  chk "webhook 실패($mode) → rc≠0·저장 파일 유지·암호문/토큰 미출력" bash -c '[ "$0" -ne 0 ] && ! grep -qE "URIPASS|TOKEN-abc|n8n.test" "$1"' $rc "$W/o-f.txt"; chk "  (유지 확인)" kept
done
# 설정 검사
seed; mkconf; chmod 644 "$CONF"; "$D" $ID --channel webhook --to bob@example.test >"$W/o-c.txt" 2>&1; chk "설정 0644 거부" bash -c '[ "$0" -ne 0 ] && [ ! -e "$1/args.new" ] && ! grep -q URIPASS "$2"' $? "$W/cap" "$W/o-c.txt"
mkconf; chmod 640 "$CONF"; "$D" $ID --channel webhook --to bob@example.test >/dev/null 2>&1; chk "설정 0640 허용" test $? -eq 0
mkconf; chmod 660 "$CONF"; "$D" $ID --channel webhook --to bob@example.test >/dev/null 2>&1; chk "설정 0660 거부" test $? -ne 0
mkconf; ln -sf "$CONF" "$W/link.env"; seed; VAULT_DELIVER_ENV=$W/link.env "$D" $ID --channel webhook --to bob@example.test >/dev/null 2>&1; chk "설정이 심볼릭 링크면 거부" test $? -ne 0
rm -f "$W/missing.env"; VAULT_DELIVER_ENV=$W/missing.env "$D" $ID --channel webhook --to bob@example.test >/dev/null 2>&1; chk "설정 파일 없으면 거부" test $? -ne 0
mkconf; env -u VAULT_TEST_MODE "$D" $ID --channel webhook --to bob@example.test >/dev/null 2>&1; chk "소유자가 root 가 아니면 거부(운영 모드)" test $? -ne 0
chk "거부된 경우 URI 생성 전에 중단(저장 파일 유지)" kept
for u in http://n8n.example.com/x ftp://n8n.test.invalid/x "https://n8n.test.invalid/x?a=b" 'https://u:p@n8n.test.invalid/x' "-"; do mkconf "$u"; [ "$u" = - ] && { printf 'VAULT_DELIVER_WEBHOOK_TOKEN=TOKEN-abcdef0123456789\n' > "$CONF"; chmod 600 "$CONF"; }; "$D" $ID --channel webhook --to bob@example.test >/dev/null 2>&1; chk "웹훅 주소 거부 [$u]" test $? -ne 0; done
for u in http://localhost:5678/webhook/v http://n8n:5678/webhook/v http://127.0.0.1:5678/webhook/v; do mkconf "$u"; seed; "$D" $ID --channel webhook --to bob@example.test >/dev/null 2>&1; chk "http 내부 주소 허용 [$u]" test $? -eq 0; done
mkconf https://n8n.test.invalid/webhook/vault-setup 'short'; "$D" $ID --channel webhook --to bob@example.test >/dev/null 2>&1; chk "짧은/잘못된 토큰 거부" test $? -ne 0
mkconf https://n8n.test.invalid/webhook/vault-setup 'tok"en-0123456789abcdef'; "$D" $ID --channel webhook --to bob@example.test >/dev/null 2>&1; chk "따옴표 든 토큰 거부(설정 주입 방지)" test $? -ne 0
# 수신자
mkconf; seed
for a in "" "bob" "bob@" "@example.test" "bob@example" 'bo b@example.test' 'bob@example.test,eve@example.test' $'bob@example.test\nBcc: x@y.test' 'bob"@example.test'; do
  "$D" $ID --channel webhook --to "$a" >/dev/null 2>&1; rc=$?; chk "주소 거부 [$(echo "$a" | tr '\n' '|')]" test $rc -ne 0; done
"$D" $ID --channel webhook >/dev/null 2>&1; chk "주소 없음(설정에도 없음) → 거부(추측 안 함)" test $? -ne 0
mkconf '' '' 'VAULT_DELIVER_MAIL_TO=cfg@example.test
'; seed; "$D" $ID --channel webhook >/dev/null 2>&1; chk "설정의 MAIL_TO 사용" bash -c '[ "$0" -eq 0 ] && [ "$(python3 -I -c "import sys,json;print(json.load(open(sys.argv[1]))[\"mail_to\"])" "$1/body")" = cfg@example.test ]' $? "$W/cap"
seed; "$D" $ID --channel webhook --to over@example.test >/dev/null 2>&1; chk "--to 가 설정보다 우선" bash -c '[ "$(python3 -I -c "import sys,json;print(json.load(open(sys.argv[1]))[\"mail_to\"])" "$0/body")" = over@example.test ]' "$W/cap"
"$D" $ID --channel mail >/dev/null 2>&1; chk "알 수 없는 채널 거부" test $? -ne 0

# 만료 = 생성기의 usableUntil
EXP6=$(date -u -d "@$(( $(date +%s) + 518400 ))" +%Y-%m-%d)
chk "stdout 메시지에 실제 만료일 표시" grep -q "만료: $EXP6" "$W/o1.txt"
chk "webhook expires_at = uri-until 값(UTC ISO)" bash -c 'python3 -I -c "import sys,json;print(json.load(open(sys.argv[1]))[\"expires_at\"])" "$0/body" | grep -q "^$1T..:..:..Z$"' "$W/cap" "$EXP6"
U=$(( $(date +%s) + 86400 ))000; seed; VT_UNTIL=$U "$D" $ID --channel webhook --to bob@example.test >/dev/null 2>&1
chk "uri-until 값이 그대로 expires_at 에" bash -c '[ "$(python3 -I -c "import sys,json;print(json.load(open(sys.argv[1]))[\"expires_at\"])" "$0/body")" = "$1" ]' "$W/cap" "$(date -u -d "@${U%000}" +%Y-%m-%dT%H:%M:%SZ)"
seed; VT_UNTIL=none "$D" $ID --channel webhook --to bob@example.test >/dev/null 2>&1; chk "none(영구) → expires_at null" bash -c '[ "$(python3 -I -c "import sys,json;print(json.load(open(sys.argv[1]))[\"expires_at\"])" "$0/body")" = None ]' "$W/cap"
VT_UNTIL=none "$D" $ID >"$W/o-n.txt" 2>&1; chk "none → stdout 만료 없음" grep -q "만료: 없음" "$W/o-n.txt"
for v in "" 123 abc 1000000000000; do seed; VT_UNTIL=$v "$D" $ID >"$W/o-u.txt" 2>&1; rc=$?; chk "uri-until [$v] 누락/형식오류/과거 → 거부·저장 유지·암호문 미출력" bash -c '[ "$0" -ne 0 ] && ! grep -q URIPASS "$1"' $rc "$W/o-u.txt"; chk "  (유지 확인)" kept; done
"$D" $ID --ttl 24h >/dev/null 2>&1; chk "--ttl 옵션은 없음(거부)" test $? -ne 0
# ===== --passphrase-fd N (웹 관리 도우미용: URI 암호문은 fd 로만, stdout·stderr·로그에는 없음) =====
mkconf; seed; N0=$(cat "$VT_STATE")
"$D" $ID --channel webhook --to bob@example.test --passphrase-fd 3 3>"$W/pp1.txt" >"$W/o-p1.txt" 2>"$W/e-p1.txt"; rc=$?
chk "fd: rc=0" test $rc -eq 0
PASS1=URIPASS-word-$((N0+1))
chk "fd: 암호문이 fd 에만(정확히 값 하나·줄바꿈 없음)" bash -c '[ "$(cat "$0")" = "$1" ] && [ "$(wc -c < "$0")" = "${#1}" ]' "$W/pp1.txt" "$PASS1"
chk "fd: stdout·stderr·로그·웹훅 본문·curl 인자/stdin 에 암호문 없음" bash -c 'for f in "$@"; do ! grep -q URIPASS "$f" || exit 1; done' "$W/o-p1.txt" "$W/e-p1.txt" "$VAULT_LOG" "$W/cap/body" "$W/cap/args" "$W/cap/stdin"
chk "fd: stdout 에 URI·토큰·«암호문» 블록 없음, RESULT PASS 있음" bash -c '! grep -qE "URIBODY|TOKEN-abc|URI 암호문\(이 화면" "$0" && grep -q "RESULT PASS" "$0"' "$W/o-p1.txt"
chk "fd: 성공 뒤 저장 uri·uri-pass 삭제" bash -c '[ ! -e "$0/uri" ] && [ ! -e "$0/uri-pass" ]' "$SDIR"
chk "fd: 임시 디렉터리 정리" bash -c '! ls -d "$0"/deliver.* >/dev/null 2>&1' "$SDIR"
# 높은 번호 fd 도 허용
seed; "$D" $ID --channel webhook --to bob@example.test --passphrase-fd 11 11>"$W/pp2.txt" >/dev/null 2>&1; chk "fd: 11번도 허용·값 기록" bash -c '[ "$0" -eq 0 ] && grep -q "^URIPASS-word-" "$1"' $? "$W/pp2.txt"
# 실패: fd 에 아무것도 쓰지 않는다
for mode in "VT_FAIL_CURL=1" "VT_HTTP=500" "VT_HTTP=302" "VT_FAIL_URI=1" "VT_UNTIL=123"; do
  seed; : > "$W/pp-f.txt"; env $mode "$D" $ID --channel webhook --to bob@example.test --passphrase-fd 3 3>"$W/pp-f.txt" >"$W/o-pf.txt" 2>"$W/e-pf.txt"; rc=$?
  chk "fd 실패($mode) → rc≠0·fd 에 아무것도 없음·화면에 암호문 없음" bash -c '[ "$0" -ne 0 ] && [ ! -s "$1" ] && ! grep -q URIPASS "$2" "$3"' $rc "$W/pp-f.txt" "$W/o-pf.txt" "$W/e-pf.txt"; chk "  (유지 확인)" kept
done
# 설정·수신자 오류도 fd 비어 있음 + URI 생성 전 중단
seed; mkconf; chmod 644 "$CONF"; N1=$(cat "$VT_STATE"); "$D" $ID --channel webhook --to bob@example.test --passphrase-fd 3 3>"$W/pp-c.txt" >/dev/null 2>&1; rc=$?
chk "fd: 설정 오류 → rc≠0·fd 비어 있음·URI 생성 안 함" bash -c '[ "$0" -ne 0 ] && [ ! -s "$1" ] && [ "$(cat "$2")" = "$3" ]' $rc "$W/pp-c.txt" "$VT_STATE" "$N1"; mkconf
# 잘못된 fd: URI 생성 전에 거부(저장 파일 유지)
seed; N1=$(cat "$VT_STATE")
for f in abc "" 0 1 2 -1 3x 1000; do "$D" $ID --channel webhook --to bob@example.test --passphrase-fd "$f" 3>"$W/pp-b.txt" >/dev/null 2>&1; rc=$?
  chk "fd 값 [$f] 거부·URI 생성 안 함·fd 비어 있음" bash -c '[ "$0" -ne 0 ] && [ ! -s "$1" ] && [ "$(cat "$2")" = "$3" ]' $rc "$W/pp-b.txt" "$VT_STATE" "$N1"; done
"$D" $ID --channel webhook --to bob@example.test --passphrase-fd 9 >/dev/null 2>&1; chk "fd: 열려 있지 않은 fd(9) 거부·URI 생성 안 함" bash -c '[ "$0" -ne 0 ] && [ "$(cat "$1")" = "$2" ]' $? "$VT_STATE" "$N1"
"$D" $ID --channel stdout --passphrase-fd 3 3>"$W/pp-s.txt" >"$W/o-s.txt" 2>&1; chk "fd: stdout 채널과 같이 쓰면 거부(URI 가 터미널에 나옴)·fd 비어 있음" bash -c '[ "$0" -ne 0 ] && [ ! -s "$1" ] && ! grep -q URIBODY "$2"' $? "$W/pp-s.txt" "$W/o-s.txt"
"$D" $ID --channel webhook --to bob@example.test --passphrase-fd >/dev/null 2>&1; chk "fd: 값 없이 옵션만 → 거부" test $? -ne 0
seed; "$D" $ID --channel webhook --to bob@example.test --passphrase-fd 3 3<&- 3>&- >/dev/null 2>&1; chk "fd: 닫힌 3번 거부" test $? -ne 0
# 쓸 수 없는 fd(읽기 전용)면 실패 rc≠0 이고 저장 파일 유지
seed; : > "$W/ro.txt"; "$D" $ID --channel webhook --to bob@example.test --passphrase-fd 3 3<"$W/ro.txt" >/dev/null 2>&1; chk "fd: 읽기 전용 fd → 실패·저장 파일 유지" bash -c '[ "$0" -ne 0 ]' $?; chk "  (유지 확인)" kept
# 기존 stdout 채널 동작은 그대로(옵션 없을 때 암호문 1회 출력)
seed; "$D" $ID >"$W/o-x.txt" 2>&1; chk "옵션 없으면 기존과 같이 stdout 에 암호문 1회" bash -c '[ "$(grep -c "URIPASS-word-" "$0")" = 1 ]' "$W/o-x.txt"

# ===== VAULT_OPEN_PAGE (안내 페이지 open_url) =====
mkconf; seed; "$D" $ID --channel webhook --to bob@example.test >/dev/null 2>&1
chk "OPEN_PAGE 미설정(기본 0): 본문에 open_url 없음" bash -c '! grep -q open_url "$0/body"' "$W/cap"
mkconf "" "" $'VAULT_OPEN_PAGE=0\n'; seed; "$D" $ID --channel webhook --to bob@example.test >/dev/null 2>&1
chk "OPEN_PAGE=0: 본문에 open_url 없음" bash -c '! grep -q open_url "$0/body"' "$W/cap"
mkconf "" "" $'VAULT_OPEN_PAGE=1\n'; seed; "$D" $ID --channel webhook --to bob@example.test >"$W/o-op.txt" 2>"$W/e-op.txt"; rc=$?
chk "OPEN_PAGE=1: rc=0 · open_url = <server>/open#<본문 uri>" bash -c '[ "$1" = 0 ] && python3 -I -c "import sys,json;d=json.load(open(sys.argv[1]));assert d[\"open_url\"]==d[\"server\"]+\"/open#\"+d[\"uri\"] and d[\"server\"]==\"https://vault.test.invalid\" and d[\"uri\"].startswith(\"obsidian://setuplivesync?settings=URIBODY\")" "$0/body"' "$W/cap" $rc
chk "OPEN_PAGE=1: 암호문·비밀은 여전히 본문에 없음" bash -c '! grep -qiE "URIPASS|OLD-pass|passphrase|password|$1" "$0"' "$W/cap/body" "$SECRETS"
chk "OPEN_PAGE=1: URI 는 argv·화면·로그에 없음(본문 파일에만)" bash -c '! grep -q URIBODY "$0/args" "$1" "$2" "$3"' "$W/cap" "$W/o-op.txt" "$W/e-op.txt" "$VAULT_LOG"
for bad in 2 yes ""; do mkconf "" "" "VAULT_OPEN_PAGE=$bad"$'\n'; seed; : > "$W/cap/calls"; "$D" $ID --channel webhook --to bob@example.test >/dev/null 2>&1; rc=$?
  [ -z "$bad" ] && { chk "OPEN_PAGE= (빈 값) = 기본 0" bash -c '[ "$1" = 0 ] && ! grep -q open_url "$0/body"' "$W/cap" $rc; continue; }
  chk "OPEN_PAGE=$bad 거부·curl 미호출" bash -c '[ "$1" != 0 ] && [ ! -s "$0/calls" ]' "$W/cap" $rc; done
mkconf "" "" $'VAULT_OPEN_PAGE=1\n'; seed; : > "$W/cap/calls"; VAULT_PUBLIC_URL=http://vault.test.invalid "$D" $ID --channel webhook --to bob@example.test >/dev/null 2>&1; rc=$?
chk "OPEN_PAGE=1 + http 서버 주소: 거부·curl 미호출(https 만)" bash -c '[ "$1" != 0 ] && [ ! -s "$0/calls" ]' "$W/cap" $rc
mkconf "" "" $'VAULT_OPEN_PAGE=1\n'; seed; "$D" $ID --channel stdout >"$W/o-op2.txt" 2>&1
chk "OPEN_PAGE=1 이어도 stdout 채널은 그대로(open_url·curl 없음)" bash -c '! grep -q "open#" "$0"' "$W/o-op2.txt"

# retired 거부
python3 -I -c 'import sys,json;p=sys.argv[1];d=json.load(open(p));d[0]["retired"]=True;json.dump(d,open(p,"w"))' "$REG"
"$D" $ID >/dev/null 2>&1; chk "retired vault 거부" test $? -ne 0
# M2: root 에서 VAULT_DELIVER_CURL 시험 변수 거부
chk "M2 euid=0 + VAULT_DELIVER_CURL → 거부" bash -c 'out=$(env -u VAULT_TEST_MODE VAULT_DELIVER_CURL=x bash -c ". \"\$0\"; vault_override_check 0" "$0" 2>&1); [ $? -ne 0 ] && grep -q VAULT_DELIVER_CURL <<<"$out"' "$KIT/lib/vault-common.sh"


# ===== 텔레그램 경로는 킷에 없다(1.14.0: 터미널·웹훅만) =====
seed; "$D" $ID --channel webhook --to bob@example.test --pass-via telegram >/dev/null 2>&1; chk "--pass-via 는 더 이상 없는 옵션(거부)" test $? -ne 0
chk "도구에 telegram 문자열 없음" bash -c '! grep -qi telegram "$0"' "$D"
echo "FAILS=$FAIL"; [ $FAIL = 0 ]
