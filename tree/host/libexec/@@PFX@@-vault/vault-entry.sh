#!/bin/sh
# @@PFX@@-vault-<id> 컨테이너 엔트리포인트(sh). init-settings → setup(URI 암호문은 stdin) → 설정 패치 → sync → mirror → 사이드카 → daemon.
# 첫 시작(/cfg/.synced 없음)은 vault 폴더가 비어 있어야 한다(먼저 pull). 이후 재시작은 비어 있지 않아도 된다.
set -eu
LS=livesync-cli
A="--settings /cfg/s.json --vault /vault"
fail() { echo "vault-entry: $*" >&2; exit 3; }
if [ ! -e /cfg/.synced ]; then
  [ -z "$(ls -A /vault)" ] || fail "첫 시작인데 /vault 가 비어 있지 않음. 관리자가 폴더 내용을 옮긴 뒤 다시 enable 하세요."
  [ -s /run/secrets/uri ] && [ -s /run/secrets/uri-pass ] || fail "Setup URI 파일이 없음"
  rm -f /cfg/s.json
  $LS init-settings /cfg/s.json >/dev/null
  # 암호문은 stdin 으로만(공식 setup 이 읽음). URI 는 인자지만 그 자체가 암호화돼 있고 docker inspect 에는 나타나지 않는다.
  $LS $A setup "$(cat /run/secrets/uri)" </run/secrets/uri-pass >/dev/null
  # 기기 로컬 설정 패치: 생성기 기본 liveSync=false(60초 폴링) → true, 무시 파일 사용, 접속 주소는 내부 주소로
  sed -i -e 's/"liveSync": false/"liveSync": true/' \
         -e 's/"useIgnoreFiles": false/"useIgnoreFiles": true/' \
         -e 's#"ignoreFiles": "[^"]*"#"ignoreFiles": ".livesync/ignore"#' /cfg/s.json
  if [ "$VAULT_PUBLIC_URL" != "$VAULT_COUCH_URL" ]; then
    # 접속 정보는 s.json 안에서 암호화돼 있어 sed 불가 → 공식 remote-export/remote-set 으로 연결 문자열의 «scheme://host[:port]» 만 내부 주소로 바꾼다.
    # (URI 는 공개 주소 https://@@VAULT_HOST@@ 로 만들어 다른 기기가 쓰고, 데몬은 같은 호스트의 CouchDB 에 내부망으로 직접 붙는다)
    RID=$($LS $A remote-ls | grep -m1 '[[:space:]]active[[:space:]]' | cut -f1)
    CS=$($LS $A remote-export "$RID" | grep -m1 '^sls+')
    [ -n "$RID" ] && [ -n "$CS" ] || fail "연결 문자열을 읽지 못함"
    CS=$(printf '%s' "$CS" | sed "s#^sls+${VAULT_PUBLIC_URL%%://*}://\([^@]*\)@${VAULT_PUBLIC_URL#*://}/#sls+${VAULT_COUCH_URL%%://*}://\1@${VAULT_COUCH_URL#*://}/#")
    $LS $A remote-set "$RID" "$CS" >/dev/null
    $LS $A remote-ls | grep -q "@${VAULT_COUCH_URL#*://}/" || fail "내부 주소로 바꾸지 못함"
  fi
  grep -q '"liveSync": true' /cfg/s.json && grep -q '"useIgnoreFiles": true' /cfg/s.json || fail "설정 패치 실패"
fi
mkdir -p /vault/.livesync /vault/.ai-vault
[ -e /vault/.livesync/ignore ] || printf '.ai-vault/\n*.tmp\n' > /vault/.livesync/ignore
$LS $A sync
touch /cfg/.synced
$LS $A mirror
sh /opt/ai-vault/vault-status.sh &
exec $LS $A daemon
