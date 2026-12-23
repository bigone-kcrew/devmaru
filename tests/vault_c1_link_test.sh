#!/usr/bin/env bash
# vault-admin C1·M8·M9 회귀 시험(보안 점검 B-SECURITY 2026-12-23) — 가짜 docker, 실제 CouchDB·도커·root 불필요.
#   C1  enable: 회원 폴더의 .ai-vault 가 다른 디렉터리를 가리키는 링크면 설치를 건너뛰고 링크 대상을 바꾸지 않는다.
#       회원 폴더 안 쓰기는 asm(root 일 때 setpriv --reuid 회원)으로만 한다(정적 검사).
#   M8  status: status.json 이 FIFO·링크·64KB 초과·상위 링크면 멈추지 않고 «status.json 없음».
#   M9  conflicts: 일회용 CLI 컨테이너가 회원 uid·cap-drop ALL·no-new-privileges·pids-limit 로 돈다.
# VM 에서만 확인되는 것: 실제 root 로 setpriv 전환(비-root 시험에서는 asm 이 그대로 실행).
set -uo pipefail
source "$(dirname "$0")/obsidian_layout.sh"; KIT=$(mktemp -d)/k; obsidian_layout "$KIT" || exit 1
W=$(mktemp -d); trap 'rm -rf "$W" "${KIT%/k}"' EXIT
FAIL=0; ok() { echo "PASS  $*"; }; bad() { echo "FAIL  $*"; FAIL=$((FAIL+1)); }
chk() { local m=$1; shift; if "$@"; then ok "$m"; else bad "$m"; fi; }
A=$KIT/bin/tst-vault-admin
cp -a "$KIT/skill/obsidian-vault/SKILL.md" "$KIT/skill/obsidian-vault/references" "$KIT/skill/"   # 설치본 모양(libexec/<접두어>-vault/skill/SKILL.md)으로
export VAULT_TEST_MODE=1 VAULT_ROOT=$W/vaults VAULT_CONFIG_DIR=$W/cfg VAULT_LOG=$W/vault.log VAULT_ADMIN_ENV=$W/vault.env
export VAULT_MAINT_LIB=$KIT/tests/fixtures/tst-maint-lib.sh TST_MAINT_LOCK=$W/maint.lock VAULT_CHOWN=$W/bin/chown
printf 'COUCHDB_USER=admin\nCOUCHDB_PASSWORD=x\n' > "$VAULT_ADMIN_ENV"
mkdir -p "$W/bin"
# 가짜 docker: 호출 기록, inspect 는 $W/running 이 있으면 true, compose up 이면 running 을 만든다
cat > "$W/bin/docker" <<'SH'
#!/bin/sh
echo "docker $*" >> "$VT_W/docker.log"
case "$1" in
  inspect) case "$*" in *State.Running*) [ -e "$VT_W/running" ] && echo true || echo false;; *State.Status*) echo running;; esac; exit 0;;
  compose) case "$*" in *" up "*) touch "$VT_W/running";; esac; exit 0;;
  run) exit 0;;
esac
exit 0
SH
printf '#!/bin/sh\necho "chown $*" >> "$VT_W/chown.log"\n' > "$W/bin/chown"
chmod 755 "$W/bin/docker" "$W/bin/chown"; export PATH=$W/bin:$PATH VT_W=$W
I=alice; S=$VAULT_CONFIG_DIR/vaults/$I; F=$VAULT_ROOT/$I
mkdir -p "$S/run/cfg" "$S/run/db" "$S/run/sec" "$F"; echo pw > "$S/couch-password"; touch "$S/run/cfg/.synced"; echo '{}' > "$S/run/cfg/s.json"
printf '[{"id":"%s","path":"%s","enabled":false,"db":"vault-%s"}]\n' "$I" "$F" "$I" > "$VAULT_CONFIG_DIR/vaults.json"
en() { rm -f "$W/running"; "$A" enable "$I" >"$W/out" 2>&1; RC=$?; }

# 정적: 회원 폴더 안 쓰기는 asm 경유, enable 에 root chown 이 남지 않음
chk "asm 이 root 일 때 setpriv --reuid 회원 uid" grep -qF 'setpriv --reuid="$MUID" --regid="$MGID" --clear-groups --' "$A"
chk "enable: \$FOLDER 로 root chown·install 없음" bash -c "! sed -n '/^enable)/,/^disable)/p' '$A' | grep -E '(^|[^m] )install .*\\\$FOLDER|CHOWN.*\\\$FOLDER'"

# C1 악용 시나리오: .ai-vault → 다른 디렉터리(실제로는 /usr/local/sbin 같은 root 경로)
mkdir -p "$W/victim"; chmod 755 "$W/victim"; echo keep > "$W/victim/tool"; ln -s "$W/victim" "$F/.ai-vault"
en
chk "C1 링크: enable 자체는 끝남(동기화 영향 없음)" bash -c "grep -q 'RESULT PASS' '$W/out'"
chk "C1 링크: 설치 건너뜀 경고" grep -q '심볼릭 링크입니다' "$W/out"
chk "C1 링크: 대상 권한 755 그대로" test "$(stat -c %a "$W/victim")" = 755
chk "C1 링크: 대상에 ai-vault·SKILL.md 생기지 않음" bash -c "[ ! -e '$W/victim/ai-vault' ] && [ ! -e '$W/victim/SKILL.md' ] && [ \"\$(cat '$W/victim/tool')\" = keep ]"
chk "C1 링크: 링크 경로로 chown 하지 않음" bash -c "! grep -q '\.ai-vault' '$W/chown.log' 2>/dev/null"
rm "$F/.ai-vault"

# 정상: 없던 .ai-vault 를 만들고 설치
en
chk "정상: RESULT PASS" grep -q 'RESULT PASS' "$W/out"
chk "정상: .ai-vault 0700 + ai-vault 0755 + SKILL.md" bash -c "[ \"\$(stat -c %a '$F/.ai-vault')\" = 700 ] && [ \"\$(stat -c %a '$F/.ai-vault/ai-vault')\" = 755 ] && [ -s '$F/.ai-vault/SKILL.md' ] && [ -d '$F/.ai-vault/references' ]"
# 정상 재실행(이미 있음): 멱등
en; chk "재실행: OK ai-vault 설치" grep -q 'OK    ai-vault 설치' "$W/out"
# 파일 링크: ai-vault 가 다른 파일을 가리켜도 그 파일 내용은 바뀌지 않음(install 은 대상을 새로 만든다)
echo orig > "$W/victim/f"; rm -f "$F/.ai-vault/ai-vault"; ln -s "$W/victim/f" "$F/.ai-vault/ai-vault"
en; chk "파일 링크: 링크 대상 내용 그대로" test "$(cat "$W/victim/f")" = orig

# M8: status.json 이 FIFO·링크·큰 파일·상위 링크
st() { timeout 10 "$A" status "$I" >"$W/out" 2>&1; RC=$?; }
J='{"last_check":"2026-01-01T00:00:00Z","conflicts_count":0,"db_docs":3}'
printf '%s' "$J" > "$F/.ai-vault/status.json"; st
chk "M8 정상: docs=3" grep -q 'docs=3' "$W/out"
rm "$F/.ai-vault/status.json"; mkfifo "$F/.ai-vault/status.json"; st
chk "M8 FIFO: 멈추지 않음(rc≠124)" test $RC -ne 124; chk "M8 FIFO: status.json 없음" grep -q 'status.json 없음' "$W/out"
rm "$F/.ai-vault/status.json"; printf '{"db_docs":77}' > "$W/victim/secret.json"; ln -s "$W/victim/secret.json" "$F/.ai-vault/status.json"; st
chk "M8 링크: 대상 내용 읽지 않음" bash -c "! grep -q 'docs=77' '$W/out'"
rm "$F/.ai-vault/status.json"; python3 -c "import json;print(json.dumps({'db_docs':5,'pad':'x'*70000}))" > "$F/.ai-vault/status.json"; st
chk "M8 64KB 초과: 거절" bash -c "! grep -q 'docs=5' '$W/out'"
mv "$F/.ai-vault" "$W/real"; printf '%s' "$J" > "$W/real/status.json"; ln -s "$W/real" "$F/.ai-vault"; st
chk "M8 상위 링크: 거절" bash -c "! grep -q 'docs=3' '$W/out'"
rm "$F/.ai-vault"; mv "$W/real" "$F/.ai-vault"

# M9: conflicts 의 일회용 컨테이너
: > "$W/docker.log"; : > "$W/chown.log"
"$A" conflicts "$I" >"$W/out" 2>&1
U="$(stat -c %u "$F"):$(stat -c %g "$F")"
chk "M9: docker run --user 회원 uid + cap-drop ALL + nnp + pids-limit" grep -qF -- "run --rm --user $U --cap-drop ALL --security-opt no-new-privileges --pids-limit 256" "$W/docker.log"
chk "M9: 임시 cfg·db·v 를 회원 uid 로 chown" grep -qE "chown -R $U .*/cfg .*/db .*/v" "$W/chown.log"
echo "RESULT $([ $FAIL = 0 ] && echo PASS || echo FAIL) (실패 $FAIL)"; [ $FAIL = 0 ]
