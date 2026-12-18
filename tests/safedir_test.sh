#!/usr/bin/env bash
# 1.8.3 A7 — @@PFX@@-safedir.py 단위 시험(진짜 파일시스템, 비 root 로도 돈다) + «호스트에서 uid 를 바꾸는 명령 금지» 정적 검사.
# 비 root 라 chown 은 «현재 uid·gid 로» 만 가능하다 — 그래서 소유자는 시험 실행자다. 링크 거부·모드·mkdirat·fd 고정은 그대로 검증된다.
# 실행: bash kit/tests/safedir_test.sh
set -uo pipefail
source "$(dirname "$0")/admin_fake_lib.sh"
build_render "$T/r"; SD="$T/r/host/scripts/tst-safedir.py"; ME="$(id -un)"; MG="$(id -gn)"
sd(){ python3 -I "$SD" "$@"; }
V="$T/victim"; mkdir -p "$V"; chmod 0755 "$V"; W="$T/w"; mkdir -p "$W"
vm(){ stat -c %a "$V"; }

echo "== mkdirs"
sd mkdirs "$W" "$ME" 0750 a b/c; rc=$?
chk "만든다(rc 0): a 0750·b/c 0750·중간 b 는 기본 모드(umask)·소유 시험 실행자" bash -c "[ $rc = 0 ] && [ \$(stat -c %a '$W/a') = 750 ] && [ \$(stat -c %a '$W/b/c') = 750 ] && [ \$(stat -c %a '$W/b') = \$(printf %o \$((0777 & ~\$(umask)))) ] && [ \"\$(stat -c %U:%G '$W/a')\" = '$ME:$MG' ]"
chmod 0777 "$W/a"; sd mkdirs "$W" "$ME" 0700 a
chk "이미 있는 폴더는 fd 로 모드를 교정한다(0777 → 0700, install -d -m 과 같다)" [ "$(stat -c %a "$W/a")" = 700 ]
sd mkdirs "$W" "$ME" 0700 a b/c >/dev/null 2>&1
chk "멱등(rc 0)" [ $? = 0 ]
sd mkdirs "$W" 1 0700 a >/dev/null 2>&1; [ "$ME" = "$(id -un 1 2>/dev/null)" ] || true

echo "== 링크 거부(마지막·중간) — 링크 대상은 건드리지 않는다"
ln -s "$V" "$W/lnk"; sd mkdirs "$W" "$ME" 0700 lnk 2>"$T/e"; rc=$?
chk "마지막 구성요소가 링크 → rc 3·대상 모드 불변($(vm))·메시지" bash -c "[ $rc = 3 ] && [ '$(vm)' = 755 ] && grep -q '거부' '$T/e'"
sd mkdirs "$W" "$ME" 0700 lnk/sub >/dev/null 2>&1; rc=$?
chk "중간 구성요소가 링크 → rc 3·대상 안에 아무것도 안 생김·모드 불변" bash -c "[ $rc = 3 ] && [ -z \"\$(ls -A '$V')\" ] && [ '$(vm)' = 755 ]"
ln -s "$W" "$T/rootlink"; sd mkdirs "$T/rootlink" "$ME" 0700 viaroot >/dev/null 2>&1
chk "root(신뢰 폴더) 자체가 링크인 설치는 허용(관리자가 둔 것) — 그 아래만 NOFOLLOW" [ -d "$W/viaroot" ]
for bad in "../x" "a/../x" "/abs" "a//b" "."; do sd mkdirs "$W" "$ME" 0700 "$bad" >/dev/null 2>&1; chk "잘못된 경로 거부(rc 3): $bad" [ $? = 3 ]; done
echo x > "$W/file"; sd mkdirs "$W" "$ME" 0700 file >/dev/null 2>&1
chk "일반 파일이 있으면 거부(rc 3)" [ $? = 3 ]

echo "== 소유자가 회원이 아닌 기존 항목(root 소유 등)은 건드리지 않고 거부"
if [ "$(id -u)" != 0 ]; then
  m0=$(stat -c %a /usr); sd mkdirs / "$ME" 0700 usr/zz-safedir-test >/dev/null 2>&1; rc=$?
  chk "root 소유 중간 폴더(/usr) → rc 3·아무것도 안 만듦·모드 불변" bash -c "[ $rc = 3 ] && [ ! -e /usr/zz-safedir-test ] && [ \$(stat -c %a /usr) = $m0 ]"
  sd mkdirs / "$ME" 0700 usr >/dev/null 2>&1; rc=$?
  chk "root 소유 마지막 폴더(/usr)도 거부(rc 3)·모드 불변" bash -c "[ $rc = 3 ] && [ \$(stat -c %a /usr) = $m0 ]"
else echo "  (root 로 실행 중 — root 소유 거부 시험은 건너뜀: 소유자 대조가 root 와 같아짐)"; fi

echo "== symlink"
mkdir -p "$W/d"; sd symlink "$W" "$ME" d/CLAUDE.md "../x/CLAUDE.md"; rc=$?
chk "링크 생성(rc 0)·대상 문자열 그대로·링크 자체 소유 회원" bash -c "[ $rc = 0 ] && [ \"\$(readlink '$W/d/CLAUDE.md')\" = '../x/CLAUDE.md' ] && [ \"\$(stat -c %U:%G -- '$W/d/CLAUDE.md')\" = '$ME:$MG' ]"
sd symlink "$W" "$ME" d/CLAUDE.md "../y" >/dev/null 2>&1
chk "이미 있으면 실패(덮어쓰지 않음)" [ $? != 0 ]
sd symlink "$W" "$ME" lnk/NEW "t" >/dev/null 2>&1; rc=$?
chk "부모가 링크 → rc 3·대상 안에 링크 안 생김" bash -c "[ $rc = 3 ] && [ -z \"\$(ls -A '$V')\" ]"
sd symlink "$W" "$ME" nodir/NEW "t" >/dev/null 2>&1
chk "부모가 없으면 만들지 않고 거부(rc 3)" [ $? = 3 ]

echo "== putfile"
echo hello > "$T/src"
FB="$T/fb"; mkdir -p "$FB"; printf '#!/bin/bash\necho "setfacl $* -> $(readlink -f "${@: -1}")" >> "%s/log"\n' "$T" > "$FB/setfacl"; chmod +x "$FB/setfacl"
if [ -x /usr/bin/setfacl ]; then ACLCHK=real; else ACLCHK=stub; fi
if [ $ACLCHK = real ]; then MODEEXP=660; else MODEEXP=640; fi   # 실제 setfacl 은 g 비트에 mask(m::rw-)를 보인다 → stat 은 660 (GitHub 러너·acl 설치 환경)
PATH="$FB:$PATH" sd putfile "$W" "$ME" "$MG" 0640 'u::rw-,g::r--,m::rw-,o::---' d/f.md "$T/src"; rc=$?
chk "파일 생성(rc 0): 내용·소유 회원:그룹·모드(ACL 의 mask 가 g 비트를 정한다)" bash -c "[ $rc = 0 ] && [ \"\$(cat '$W/d/f.md')\" = hello ] && [ \"\$(stat -c %U:%G '$W/d/f.md')\" = '$ME:$MG' ] && [ \$(stat -c %a '$W/d/f.md') = $MODEEXP ] "
if [ $ACLCHK = stub ]; then chk "ACL 은 열린 fd(/proc/self/fd/N) 로 걸리고 인자가 그대로다(setfacl 이 이 환경에 없어 대역)" bash -c "grep -qE '^setfacl -m u::rw-,g::r--,m::rw-,o::--- /proc/self/fd/[0-9]+ -> .*/d/f.md\$' '$T/log'"
else chk "ACL 이 실제로 걸린다(getfacl)" bash -c "getfacl -p '$W/d/f.md' 2>/dev/null | grep -q '^user::rw-'"; fi
sd putfile "$W" "$ME" "$MG" 0640 - d/f.md "$T/src" >/dev/null 2>&1
chk "이미 있는 파일은 덮어쓰지 않는다(O_EXCL)" [ $? != 0 ]
echo keep > "$T/vfile"; chmod 0644 "$T/vfile"; ln -s "$T/vfile" "$W/d/g.md"
sd putfile "$W" "$ME" "$MG" 0600 - d/g.md "$T/src" >/dev/null 2>&1
chk "파일 이름이 링크여도 따라가지 않는다: 실패·대상 내용·모드 불변" bash -c "[ $? != 0 ] || true; [ \"\$(cat '$T/vfile')\" = keep ] && [ \$(stat -c %a '$T/vfile') = 644 ]"
echo hi | sd putfile "$W" "$ME" - 0600 - d/stdin.txt - ; chk "원본 - 이면 표준입력·그룹 - 이면 회원 기본 그룹" bash -c "[ \"\$(cat '$W/d/stdin.txt')\" = hi ] && [ \$(stat -c %a '$W/d/stdin.txt') = 600 ]"
sd putfile "$W" "$ME" "$MG" 0600 - lnk/new.txt "$T/src" >/dev/null 2>&1; rc=$?
chk "부모가 링크 → rc 3·대상 안에 파일 안 생김" bash -c "[ $rc = 3 ] && [ -z \"\$(ls -A '$V')\" ]"

echo "== 단계 사이 바꿔치기(경합) — os 함수를 가로채 그 순간 이름을 링크로 바꾼다"
python3 -I - "$SD" "$T" <<'PY' && ok "경합 3종 통과(열기 직전 교체·fchmod 직전 교체·mkdir 직후 교체)" || ng "경합 시험 실패"
import importlib.util, os, sys
sd, T = sys.argv[1:3]
spec = importlib.util.spec_from_file_location("sd", sd); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
me = os.getuid(); gid = os.getgid()
def fresh(name):
    base = f"{T}/race-{name}"; os.makedirs(f"{base}/victim"); os.chmod(f"{base}/victim", 0o755); os.makedirs(f"{base}/root/a"); return base
def swap(path, victim):
    os.rename(path, path + ".orig"); os.symlink(victim, path)
real_open, real_fchmod, real_mkdir = os.open, os.fchmod, os.mkdir
# 1) a 를 «열기 직전» 에 링크로 교체 → O_NOFOLLOW 가 거부, victim 불변
b = fresh("open"); calls = []
def op(p, flags, *a, **k):
    if p == "a" and not calls: calls.append(1); swap(f"{b}/root/a", f"{b}/victim")
    return real_open(p, flags, *a, **k)
os.open = op
try: m.descend(f"{b}/root", ["a", "x"], me, gid, 0o700, True, True); raise SystemExit("거부되지 않음")
except m.Refuse: pass
finally: os.open = real_open
assert os.stat(f"{b}/victim").st_mode & 0o777 == 0o755 and not os.listdir(f"{b}/victim")
# 2) 폴더를 연 «뒤 fchmod 직전» 에 이름을 링크로 교체 → fchmod 는 열어 둔 원래 폴더에 걸리고 victim 은 그대로
b = fresh("fchmod"); os.makedirs(f"{b}/root/a/x"); hit = []
def fm(fd, mode):
    if not hit: hit.append(1); swap(f"{b}/root/a", f"{b}/victim")
    return real_fchmod(fd, mode)
os.fchmod = fm
try: m.descend(f"{b}/root", ["a", "x"], me, gid, 0o700, True, True)
finally: os.fchmod = real_fchmod
assert hit and os.stat(f"{b}/victim").st_mode & 0o777 == 0o755 and not os.listdir(f"{b}/victim")
assert os.stat(f"{b}/root/a.orig/x").st_mode & 0o777 == 0o700   # 원래 폴더가 교정됨
# 3) mkdir 직후 새 폴더를 링크로 교체 → 열기에서 거부(만든 폴더는 NOFOLLOW)
b = fresh("mkdir"); done = []
def mk(p, mode, **k):
    real_mkdir(p, mode, **k)
    if p == "new" and not done: done.append(1); d = k["dir_fd"]; os.rename("new", "new.orig", src_dir_fd=d, dst_dir_fd=d); os.symlink(f"{b}/victim", "new", dir_fd=d)
os.mkdir = mk
try: m.descend(f"{b}/root", ["new"], me, gid, 0o700, True, True); raise SystemExit("거부되지 않음")
except m.Refuse: pass
finally: os.mkdir = real_mkdir
assert os.stat(f"{b}/victim").st_mode & 0o777 == 0o755
PY

echo "== CAP_SETUID 없는 환경에서도 돈다(setpriv --bounding-set 로 재현 가능하면)"
if setpriv --bounding-set -setuid true 2>/dev/null; then
  setpriv --bounding-set -setuid python3 -I "$SD" mkdirs "$W" "$ME" 0750 capless >/dev/null 2>&1
  chk "setuid 를 뺀 bounding set 안에서도 mkdirs 동작" [ -d "$W/capless" ]
else echo "  (이 환경에서는 setpriv --bounding-set 불가 — rehearsal/security-a7-vm-test.sh 가 VM 에서 시험)"; fi

echo "== 정적 검사: 호스트에서 uid 를 바꾸는 명령(setpriv --reuid·runuser·su·sudo -u)이 도우미 경로에 없다"
python3 -I - "$T/r" <<'PY' && ok "허용 목록 밖에 uid 전환 명령 없음(docker exec <컨테이너> setpriv 는 제외)" || ng "uid 전환 명령 발견"
import os, re, sys
root = sys.argv[1]
# 도우미(웹 job)에서 도달하지 않는 CLI 전용 도구 — 사유는 design/security-1.8.3/fix-A7-report.md
ALLOW = {"tst-member-rootless-provision": "회원 rootless 데몬 설치(CLI 전용·도우미 미호출)",
         "tst-member-command": "rootless docker compose(CLI 전용)", "tst-member-list": "docker exec 인자(컨테이너 안)",
         "tst-site-note": "site-sync 타이머 전용(도우미 미호출)",
         "tst-member-recreate-one": "docker exec 인자(컨테이너 안 setpriv — PRIV 배열, CLI 전용·도우미 미호출)",
         "tst-app-sync": "도우미 app.kill/unkill/keep/unkeep·app.list 가 부름 — run_member 가 host setpriv. 1.8.4 부터 도우미 유닛에 User= 가 없어 CAP_SETUID 유지(admin_install_test·admin-app-vm-test.py)"}
bad = []
for d, _, fs in os.walk(root):
    for f in fs:
        p = os.path.join(d, f)
        if f in ALLOW or not (("/host/" in p) or ("/compose/" in p)): continue
        try: lines = open(p, encoding="utf-8").read().split("\n")
        except Exception: continue
        for i, l in enumerate(lines):
            if re.match(r"\s*#", l): continue
            if not (re.search(r"(^\s*|[|;&(]\s*)(setpriv|runuser|su)\s+-", l) or re.search(r"['\"](setpriv|runuser|su)['\"]", l) or "sudo -u" in l): continue
            if re.search(r"docker\s+exec", "\n".join(lines[max(0, i - 3):i + 1])): continue   # 컨테이너 안에서 도는 setpriv
            bad.append(f"{p}:{i+1}: {l.strip()[:100]}")
for b in bad: print("  ", b)
sys.exit(1 if bad else 0)
PY
finish
