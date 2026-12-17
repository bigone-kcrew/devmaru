#!/usr/bin/env bash
# obsidian 모듈(1.14.0) 훅 시험 — member-add(자동 발급 스위치 site.env VAULT_AUTO_PROVISION)·member-remove(레지스트리에 있을 때만 retire)·member-suspend(cap_vault)·
# dev-container-create(회원 vault 폴더가 있을 때만 ~/vault 마운트, 없으면 docker create 인자 변화 0·심볼릭 링크 거부). 가짜 root·가짜 docker. 실제 마운트·uid 는 VM 에서 확인.
# 실행: bash kit/tests/obsidian_hooks_test.sh
set -uo pipefail
source "$(dirname "$0")/admin_fake_lib.sh"
build_render "$T/r"; R="$T/r"

echo "== member-add 훅"
setup_add(){ new_root "$R" "$T/fa"; S="$FR/opt/tst/scripts"
  fakeify host/scripts/tst-member-add "$S/tst-member-add"; cp "$R/host/scripts/tst-reserved-ids" "$S/"; : > "$FR/etc/tst/site.env"
  for n in user-add agent-config-link member-storage-provision paseo-pair-create paseo-pair-qr-create onboarding-create; do printf '#!/bin/bash\necho "%s $*" >> "$FR_LOG"\nexit 0\n' "$n" > "$S/tst-$n"; done
  printf '#!/bin/bash\nexit 0\n' > "$FR/usr/local/sbin/tst-onboard-deliver"
  printf '#!/bin/bash\necho "member-vault-setup $*" >> "$FR_LOG"\n[ -e "$FR/vs-fail" ] && exit 1; exit 0\n' > "$FR/usr/local/sbin/tst-member-vault-setup"; chmod +x "$S"/tst-* "$FR/usr/local/sbin/"tst-*; }
add(){ rm -f "$FR_LOG"; bash "$S/tst-member-add" "$1" --email "$1@example.org" >"$T/out" 2>&1 3>/dev/null; }
setup_add
mkdir -p "$FR/srv/tst/vaults"
add alice; chk "스위치 없음(기본): 회원 추가 성공·vault 발급 호출 없음" bash -c "[ -e '$FR/opt/tst/config/members/alice.json' ] && ! grep -q member-vault-setup '$FR_LOG'"
echo 'VAULT_AUTO_PROVISION=0' > "$FR/etc/tst/site.env"; add bob; chk "VAULT_AUTO_PROVISION=0: 호출 없음" bash -c "! grep -q member-vault-setup '$FR_LOG'"
echo "VAULT_AUTO_PROVISION='1'" > "$FR/etc/tst/site.env"; add carol; chk "VAULT_AUTO_PROVISION=1: member-vault-setup carol 호출" grep -q '^member-vault-setup carol$' "$FR_LOG"
rmdir "$FR/srv/tst/vaults"; add dave; chk "스위치 1 이라도 모듈을 켜지 않은 서버(vaults 폴더 없음)에서는 호출 없음" bash -c "[ -e '$FR/opt/tst/config/members/dave.json' ] && ! grep -q member-vault-setup '$FR_LOG'"
mkdir -p "$FR/srv/tst/vaults"; touch "$FR/vs-fail"; add erin; rc=$?
chk "발급이 실패해도 회원 추가는 계속(rc 0·경고·메타 생성)" bash -c "[ $rc = 0 ] && [ -e '$FR/opt/tst/config/members/erin.json' ] && grep -q 'WARNING: member vault not issued' '$T/out'"
for id in vault obsidian md; do add $id; rc=$?; chk "예약 ID '$id' 거부" bash -c "[ $rc != 0 ] && grep -q '예약된 ID' '$T/out'"; done

echo "== member-remove 훅(블록만 잘라 실행)"
B="$T/rm.sh"; awk '/^# Obsidian vault 보관/{p=1} p{print} p&&/^fi$/{exit}' "$R/host/scripts/tst-member-remove" > "$B"
chk "훅 블록이 있다" [ -s "$B" ]
new_root "$R" "$T/fm"; sed -i -e "s#/opt/tst#$FR/opt/tst#g" -e "s#/usr/local/sbin#$FR/usr/local/sbin#g" "$B"
printf '#!/bin/bash\necho "vault-admin $*" >> "$FR_LOG"\n' > "$FR/usr/local/sbin/tst-vault-admin"; chmod +x "$FR/usr/local/sbin/tst-vault-admin"
runrm(){ rm -f "$FR_LOG"; ( USERNAME=$1; . "$B" ) >/dev/null 2>&1; }
runrm alice; chk "레지스트리 파일이 없으면 retire 호출 없음" bash -c "[ ! -e '$FR_LOG' ]"
echo '[{"id":"alice","enabled":true}]' > "$FR/opt/tst/config/vaults.json"
runrm bob; chk "레지스트리에 없는 회원은 호출 없음" bash -c "[ ! -e '$FR_LOG' ]"
runrm alice; chk "레지스트리에 있는 회원만 vault-admin retire alice" grep -qx 'vault-admin retire alice' "$FR_LOG"

echo "== member-suspend: cap_vault"
python3 -I - "$R/host/sbin/tst-member-suspend" <<'PY' > "$T/susp.out" 2>&1
import ast, json, os, sys, tempfile
src = open(sys.argv[1], encoding="utf-8").read(); tree = ast.parse(src)
fn = next(n for n in tree.body if isinstance(n, ast.FunctionDef) and n.name == "cap_vault")
d = tempfile.mkdtemp(); reg = os.path.join(d, "vaults.json"); adm = os.path.join(d, "admin")
class Fail(Exception): pass
ns = {"os": os, "json": json, "Fail": Fail, "tool": lambda p: os.path.exists(p), "VAULT_ADMIN": adm, "VAULT_REGISTRY": reg}
exec(compile(ast.Module(body=[fn], type_ignores=[]), "x", "exec"), ns)
f = ns["cap_vault"]
assert f("a") is None                        # 도구·레지스트리 없음(모듈 꺼진 서버)
open(adm, "w").write("x"); assert f("a") is None   # 레지스트리 없음
json.dump([{"id": "a", "enabled": True}, {"id": "b", "enabled": False}, {"id": "c", "enabled": True, "retired": True}], open(reg, "w"))
assert f("a") == {"enabled": True} and f("b") == {"enabled": False} and f("c") is None and f("z") is None
open(reg, "w").write("{bad")
try: f("a"); raise SystemExit("깨진 레지스트리를 못 잡음")
except Fail: pass
for k in ('("vault", s_vault)', '("vault", r_vault)', '"vault": cap_vault'): assert k in src, k
print("ok")
PY
chk "cap_vault: 꺼진 서버 None·켜짐/꺼짐/보관 구분·깨진 레지스트리 오류 + SUSPEND·RESUME·CAPS 등록" grep -qx ok "$T/susp.out"
chk "member-suspend 문법" python3 -m py_compile "$R/host/sbin/tst-member-suspend"

echo "== dev-container-create 마운트"
new_root "$R" "$T/fc"; S="$FR/opt/tst/scripts"; DC="$S/tst-dev-container-create"
fakeify host/scripts/tst-dev-container-create "$DC"; fakeify host/scripts/tst-access-lib.sh "$S/tst-access-lib.sh"
mkdir -p "$FR/opt/tst/api-catalog/data" "$FR/opt/tst/api-catalog/bin" "$FR/opt/tst/member-tools/bin" "$FR/srv/tst/shared" "$FR/srv/tst/users/alice/workspace" "$FR/srv/tst/users/alice/agent-config" "$FR/home/alice/.tst/agent-config"
echo '{}' > "$FR/opt/tst/api-catalog/data/catalog.json"; printf '#!/bin/sh\n' > "$FR/opt/tst/api-catalog/bin/api-catalog-search"
for t in github-connect github-status github-disconnect; do printf '#!/bin/sh\n' > "$FR/opt/tst/member-tools/bin/tst-$t"; done
chmod +x "$FR/opt/tst/api-catalog/bin/api-catalog-search" "$FR"/opt/tst/member-tools/bin/*; : > "$FR/catalog.env"
cat > "$FR/opt/tst/config/dev-container.env" <<EOS
GOLDEN_IMAGE=fake:golden
DEV_NETWORK=net
AI_GROUP=tst
USER_ROOT_BASE=$FR/srv/tst/users
SHARED_PATH=$FR/srv/tst/shared
TERM_DEFAULT=xterm
SECCOMP_PROFILE=/x/seccomp
APPARMOR_PROFILE=tst
CATALOG_ENV_FILE=$FR/catalog.env
DEV_MEMORY_LIMIT=4g
DEV_MEMORY_SWAP=4g
DEV_CPU_LIMIT=2
EOS
mk(){ rm -f "$FR/docker.log"; rm -rf "$FR/srv/tst/users/alice/tmp"; bash "$DC" alice >"$T/out" 2>"$T/err"; RC=$?; CREATE="$(grep '^docker create' "$FR/docker.log" 2>/dev/null)"; }
mk; BASE="$CREATE"
chk "기준(모듈 꺼짐: vaults 폴더 없음): 생성 성공·vault 마운트 없음·~/vault 안 만듦" bash -c "[ $RC = 0 ] && ! grep -q 'vault' <<<'$CREATE' && [ ! -e '$FR/home/alice/vault' ] && ! grep -q 'vault:' '$T/out'"
mkdir -p "$FR/srv/tst/vaults"; mk
chk "모듈은 켰지만 이 회원 폴더가 없으면 인자 변화 0(1.13.0 과 같은 docker create)" bash -c "[ $RC = 0 ] && [ '$CREATE' = '$BASE' ] && [ ! -e '$FR/home/alice/vault' ]"
mkdir -m 0700 "$FR/srv/tst/vaults/alice"; mk
chk "회원 폴더가 있으면 그 폴더 하나만 -v <폴더>:<홈>/vault 로 마운트" bash -c "[ $RC = 0 ] && grep -qF -- '-v $FR/srv/tst/vaults/alice:$FR/home/alice/vault' <<<'$CREATE' && [ \$(grep -o -- '/srv/tst/vaults' <<<'$CREATE' | wc -l) = 1 ]"
chk "마운트 지점 ~/vault 가 없으면 0700 으로 만든다" bash -c "[ \"\$(stat -c %a '$FR/home/alice/vault')\" = 700 ]"
chk "마운트 한 줄 외 나머지 인자는 기준과 같다" bash -c "[ \"\$(sed 's# -v [^ ]*/vaults/alice:[^ ]*/vault##' <<<'$CREATE')\" = '$BASE' ]"
rm -rf "$FR/srv/tst/vaults/alice" "$FR/home/alice/vault"; mkdir -p "$T/evil"; ln -s "$T/evil" "$FR/srv/tst/vaults/alice"; mk
chk "회원 폴더가 심볼릭 링크면 거부(rc 1·생성 없음)" bash -c "[ $RC != 0 ] && grep -q '심볼릭 링크' '$T/out' && [ -z '$CREATE' ]"
rm -f "$FR/srv/tst/vaults/alice"; mkdir -m 0700 "$FR/srv/tst/vaults/alice"; rm -rf "$FR/home/alice/vault"; ln -s "$T/evil" "$FR/home/alice/vault"; mk
chk "마운트 지점 ~/vault 가 심볼릭 링크면 거부" bash -c "[ $RC != 0 ] && grep -q '심볼릭 링크' '$T/out' && [ -z '$CREATE' ]"
echo "== member-vault-setup: 미리 만든 폴더 판정(folder_ok) — 700·setgid 부모가 물려준 2700 만 허용"
grep '^folder_ok()' "$R/host/sbin/tst-member-vault-setup" > "$T/fo.sh"; MU=$(/usr/bin/id -u)
fo(){ ( FOLDER=$1 MUID=$MU; . "$T/fo.sh"; folder_ok ); }
mkdir -p "$T/fo"; cd "$T/fo"
for m in 700 2700; do mkdir d$m; chmod $m d$m; chk "모드 $m 빈 회원 소유 폴더 허용" fo "$T/fo/d$m"; done
for m in 2755 770 755 1700 3700; do mkdir d$m; chmod $m d$m; chk "모드 $m 거부" bash -c ". '$T/fo.sh'; FOLDER='$T/fo/d$m' MUID=$MU; ! folder_ok" ; done
mkdir ne; chmod 700 ne; : > ne/x; chk "비어 있지 않으면 거부" bash -c ". '$T/fo.sh'; FOLDER='$T/fo/ne' MUID=$MU; ! folder_ok"
ln -s d700 lnk; chk "심볼릭 링크 거부" bash -c ". '$T/fo.sh'; FOLDER='$T/fo/lnk' MUID=$MU; ! folder_ok"
chk "다른 소유자(uid) 거부" bash -c ". '$T/fo.sh'; FOLDER='$T/fo/d700' MUID=$((MU+1)); ! folder_ok"
cd "$H"
finish
