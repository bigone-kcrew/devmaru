#!/usr/bin/env bash
# 1.8.3 X1 시험 — <접두어>-update 가 설치기를 --config site.env 로 다시 돌려 write_site 가 site.env 를 새로 쓴다.
# 설치 뒤 관리 도구가 쓴 키(GEO_*·BACKUP_RETENTION_DAYS·NETISO·INITIAL_PASSWORD_DAYS 등)가 남고, 목록 안 키는 새 값이며, 비밀로 보이는 키는 보존하지 않는지.
# 음성 대조: 보존 호출을 뺀 사본(= 수정 전 동작)은 GEO_*·BACKUP_RETENTION_DAYS 를 잃는다. 실행: bash kit/tests/site_env_roundtrip_test.sh
set -uo pipefail
source "$(dirname "$0")/admin_fake_lib.sh"
INST="$H/kit/bin/devmaru-install"
mkdir -p "$T/oldkit/bin"; cp -r "$H/kit/lib" "$T/oldkit/lib"; cp -r "$H/kit/stages" "$T/oldkit/stages"; sed 's/^    extra = site_extra_lines(.*$/    extra = []/' "$INST" > "$T/oldkit/bin/devmaru-install"; OLD="$T/oldkit/bin/devmaru-install"
chk "(대조 준비) 사본이 원본과 다르다" bash -c "! cmp -s '$INST' '$OLD'"
cat > "$T/rt.py" <<'PY'
import importlib.machinery, importlib.util, sys
l = importlib.machinery.SourceFileLoader("di", sys.argv[1]); sp = importlib.util.spec_from_loader("di", l); m = importlib.util.module_from_spec(sp); l.exec_module(m)
site = sys.argv[2]
import os
v = m.load_env(site) if os.path.exists(site) else {}   # <접두어>-update 와 같이 기존 site.env 를 읽어 다시 쓴다
v.update({"BRAND": "T", "PFX": "tst", "SSH_PORT": "2222", "WORKSPACE_OTHERS": "read", "INITIAL_PASSWORD_DAYS": "30"})
m.write_site(v, site)
PY
mkorig(){ cat > "$1" <<'EOS'
# 옛 머리말
PFX=tst
SSH_PORT=22
WORKSPACE_OTHERS=none
INITIAL_PASSWORD_DAYS=14
NETISO=off
GEO_WEB_MODE=kr
GEO_WEB_COUNTRIES=JP,US
GEO_WEB_WORLD_SITES=a b
GEO_SERVER_MODE=kr+
GEO_SERVER_COUNTRIES=JP
GEO_ALLOW_CIDRS='10.0.0.0/8 192.168.1.0/24'
BACKUP_RETENTION_DAYS=365
ADMIN_USERS=alice,bob
MEMBER_SECRET_KEEP=0
UPDATE_CHANNEL=latest
CHANNEL_URL=https://chan.example/latest.json
CHANNEL_PUBKEYS=/etc/tst/channel-signers
GEO_WEB_MODE=kr
MAIL_SMTP_PASSWORD=hunter2
ONBOARD_WEBHOOK_URL=https://hooks.example/x
ONBOARD_WEBHOOK_TELEGRAM_BOT_TOKEN=abc
SOME_API_KEY=zzz
lowercase=ignored
EOS
}
echo "== 왕복: 수정 후 코드"
S="$T/site.env"; mkorig "$S"; python3 -I "$T/rt.py" "$INST" "$S"
has(){ grep -qxF "$1" "$S"; }
for kv in "GEO_WEB_MODE=kr" "GEO_WEB_COUNTRIES=JP,US" "GEO_WEB_WORLD_SITES=a b" "GEO_SERVER_MODE=kr+" "GEO_SERVER_COUNTRIES=JP" "GEO_ALLOW_CIDRS='10.0.0.0/8 192.168.1.0/24'" "BACKUP_RETENTION_DAYS=365"; do
  chk "보존: $kv" has "$kv"
done
chk "목록 안 키(NETISO)는 그대로 유지" has "NETISO=off"
chk "1.11.0 키 유지: ADMIN_USERS·MEMBER_SECRET_KEEP(이름에 SECRET 이 있어 «비밀 키» 규칙에 걸리므로 목록에 있어야 보존된다)" bash -c "grep -qx 'ADMIN_USERS=alice,bob' '$S' && grep -qx 'MEMBER_SECRET_KEEP=0' '$S'"
chk "1.12.0 키 유지: UPDATE_CHANNEL·CHANNEL_URL·CHANNEL_PUBKEYS(이름의 _URL·KEY 가 «비밀 키» 규칙에 걸리므로 목록에 있어야 보존된다)" bash -c "grep -qx 'UPDATE_CHANNEL=latest' '$S' && grep -qx 'CHANNEL_URL=https://chan.example/latest.json' '$S' && grep -qx 'CHANNEL_PUBKEYS=/etc/tst/channel-signers' '$S'"
chk "목록 안 키는 새 값(SSH_PORT 2222·WORKSPACE_OTHERS read·INITIAL_PASSWORD_DAYS 30)" bash -c "grep -qx 'SSH_PORT=2222' '$S' && grep -qx 'WORKSPACE_OTHERS=read' '$S' && grep -qx 'INITIAL_PASSWORD_DAYS=30' '$S' && ! grep -qx 'SSH_PORT=22' '$S' && ! grep -qx 'WORKSPACE_OTHERS=none' '$S' && ! grep -qx 'INITIAL_PASSWORD_DAYS=14' '$S'"
chk "같은 키가 두 번 나오지 않는다(GEO_WEB_MODE)" bash -c "[ \$(grep -c '^GEO_WEB_MODE=' '$S') = 1 ]"
chk "비밀로 보이는 키는 보존하지 않는다(PASSWORD·_URL·TOKEN·KEY)" bash -c "! grep -qE 'hunter2|hooks.example|abc|zzz|SMTP_PASSWORD|WEBHOOK_URL|BOT_TOKEN|API_KEY' '$S'"
chk "대문자 키 형식이 아닌 줄은 버린다" bash -c "! grep -q lowercase '$S'"
chk "다시 한 번 돌려도 같다(멱등)" bash -c "cp '$S' '$T/s1'; python3 -I '$T/rt.py' '$INST' '$S' && diff -q '$T/s1' '$S' >/dev/null"
chk "읽을 수 있는 설정 파일(load_env 가 되읽는다)" python3 -I - "$INST" "$S" <<'PY'
import importlib.machinery, importlib.util, sys
l = importlib.machinery.SourceFileLoader("di", sys.argv[1]); sp = importlib.util.spec_from_loader("di", l); m = importlib.util.module_from_spec(sp); l.exec_module(m)
v = m.load_env(sys.argv[2]); sys.exit(0 if v.get("GEO_ALLOW_CIDRS") == "10.0.0.0/8 192.168.1.0/24" and v.get("BACKUP_RETENTION_DAYS") == "365" else 1)
PY
echo "== 처음 설치(site.env 없음)"
rm -f "$T/new.env"; python3 -I "$T/rt.py" "$INST" "$T/new.env"
chk "파일이 없어도 쓴다·보존 구역 머리말 없음" bash -c "grep -qx 'SSH_PORT=2222' '$T/new.env' && ! grep -q '관리 도구' '$T/new.env'"
echo "== 음성 대조: 보존을 뺀 사본(수정 전 동작)"
S2="$T/site2.env"; mkorig "$S2"; python3 -I "$T/rt.py" "$OLD" "$S2"
chk "(음성 대조) 수정 전 동작은 GEO_WEB_MODE 를 잃는다" bash -c "! grep -q '^GEO_WEB_MODE=' '$S2'"
mkdir -p "$T/nokeys/bin"; cp -r "$H/kit/lib" "$T/nokeys/lib"; cp -r "$H/kit/stages" "$T/nokeys/stages"; sed 's/ + CHANNEL_KEYS$//' "$INST" > "$T/nokeys/bin/devmaru-install"
S3="$T/site3.env"; mkorig "$S3"; python3 -I "$T/rt.py" "$T/nokeys/bin/devmaru-install" "$S3"
chk "(음성 대조) CHANNEL_KEYS 를 목록에서 빼면 CHANNEL_URL·CHANNEL_PUBKEYS 를 잃는다(«비밀 키» 규칙)" bash -c "! grep -q '^CHANNEL_URL=' '$S3' && ! grep -q '^CHANNEL_PUBKEYS=' '$S3' && grep -q '^UPDATE_CHANNEL=' '$S3'"
chk "(음성 대조) 수정 전 동작은 BACKUP_RETENTION_DAYS 를 잃는다" bash -c "! grep -q '^BACKUP_RETENTION_DAYS=' '$S2'"
finish
