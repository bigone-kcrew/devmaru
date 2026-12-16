#!/usr/bin/env bash
# 1.8.3 B1 시험 — 회원이 workspace(또는 회원 루트·프로젝트·workspace 밖 항목)를 심볼릭 링크로 바꿔 두어도, root 가 도는 접근 정책 도구(access-lib.sh)가
# 링크 대상에 setfacl 을 걸지 않는다. VM 없이: PATH 앞에 가짜 setfacl(호출 인자 기록)을 둔다. 음성 대조: 링크 검사를 뺀 사본은 대상에 setfacl 을 건다.
# 실행: bash kit/tests/access_symlink_test.sh
set -uo pipefail
source "$(dirname "$0")/admin_fake_lib.sh"
build_render "$T/r"; LIB="$T/r/host/scripts/tst-access-lib.sh"
mkdir -p "$T/bin"; REC="$T/setfacl.rec"
# 가짜 setfacl: ① SWAPF 에 경로가 적혀 있고 이 호출이 바로 그 경로를 대상으로 하면 «검사 뒤·setfacl 시점» 에 그 경로를 링크(→TG)로 바꿔치고(경합 재현, 원래 폴더는 .old 로)
# ② 절대 경로 인자를 기록한다 — /proc/self/fd/N 이면 그 fd 가 «지금 가리키는 실제 경로»(readlink -f), 아니면 받은 문자열과 그 실제 경로(링크를 따라간 곳) 둘 다. 원본 호출 줄은 REC.raw.
cat > "$T/bin/setfacl" <<EOS
#!/bin/bash
if [ -s "$T/swapf" ]; then p=\$(cat "$T/swapf"); for a in "\$@"; do [ "\$(readlink -f "\$a")" = "\$p" ] && { : > "$T/swapf"; mv "\$p" "\$p.old"; ln -s "$T/target" "\$p"; break; }; done; fi
echo "\$*" >> "$REC.raw"
for a in "\$@"; do case \$a in /proc/self/fd/*) readlink -f "\$a" >> "$REC";; /*) echo "\$a" >> "$REC"; readlink -f "\$a" >> "$REC";; esac; done
EOS
chmod +x "$T/bin/setfacl"; : > "$T/swapf"
export PATH="$T/bin:$PATH"
U="$T/users"; TG="$T/target"; SH="$T/shared"
setup(){ rm -rf "$U" "$TG" "$SH"; mkdir -p "$U/alice/workspace/proj" "$U/alice/agent-config" "$TG" "$SH"; : > "$REC"; }
# run <lib 경로> <WORKSPACE_OTHERS> <함수…> — 라이브러리를 읽고 정책 변수를 직접 지정해 함수를 부른다(site.env 불필요)
run(){ local lib=$1 wo=$2; shift 2; ( source "$lib"; WORKSPACE_OTHERS=$wo; SHARED_DEFAULT=rw; ACC_USERS=$U; ACC_SHARED=$SH; ACC_GROUP=tst; ACC_ADMIN_UID=; ACC_PLAN=0; "$@" ) 2>"$T/err"; }
called(){ grep -qxF "$1" "$REC"; }

echo "== 정상 구성: 회원 루트·workspace·프로젝트에 setfacl 이 호출된다"
setup; run "$LIB" none acc_member alice
chk "회원 루트에 호출" called "$U/alice"
chk "workspace 에 호출" called "$U/alice/workspace"
chk "프로젝트 폴더에 호출" called "$U/alice/workspace/proj"

echo "== workspace 가 링크 → 대상에 호출되지 않는다"
setup; rm -rf "$U/alice/workspace"; ln -s "$TG" "$U/alice/workspace"; run "$LIB" none acc_member alice
chk "링크(workspace)에 호출 없음" bash -c "! grep -qxF '$U/alice/workspace' '$REC'"
chk "링크 대상에 호출 없음" bash -c "! grep -q '^$TG' '$REC'"
chk "회원 루트에도 호출 없음(한 회원은 통째로 건너뜀)" bash -c "! grep -qxF '$U/alice' '$REC'"
chk "경고를 남긴다" grep -q '심볼릭 링크라 건너뜀' "$T/err"

echo "== 회원 루트(users/<ID>) 가 링크"
setup; rm -rf "$U/alice"; mkdir -p "$TG/workspace"; ln -s "$TG" "$U/alice"; run "$LIB" none acc_member alice
chk "대상에 호출 없음" bash -c "! grep -q '$TG' '$REC'"

echo "== WORKSPACE_OTHERS=read: workspace 밖 링크 항목(find -exec)과 프로젝트 링크"
setup; ln -s "$TG" "$U/alice/trap"; ln -s "$TG" "$U/alice/workspace/projlink"; run "$LIB" read acc_member alice
chk "정상 항목(agent-config)은 호출된다" called "$U/alice/agent-config"
chk "workspace 밖 링크(trap)에 호출 없음" bash -c "! grep -qxF '$U/alice/trap' '$REC'"
chk "프로젝트 자리의 링크에 호출 없음" bash -c "! grep -qxF '$U/alice/workspace/projlink' '$REC' && ! grep -q '$TG' '$REC'"
chk "acc_projects 가 링크를 직접 받아도(경합 대비) 건너뛴다" bash -c "source '$LIB'; ACC_PLAN=0; ACC_ADMIN_UID=; acc_nolink '$U/alice/trap' 2>/dev/null; [ \$? = 1 ]"

echo "== 공유 폴더의 .access 가 링크면 members.map 을 쓰지 않는다"
setup; ln -s "$TG" "$SH/.access"; run "$LIB" none acc_members_map
chk "대상에 members.map 이 만들어지지 않았다" bash -c "[ -z \"\$(ls -A '$TG')\" ]"

echo "== 음성 대조: 링크 검사를 뺀 사본은 링크 대상에 setfacl 을 건다(= 이 시험이 그 검사를 진짜로 검증한다)"
# 링크 검사(acc_nolink)와 fd 고정(acc_facl) 둘 다 뺀 사본 = 수정 전(B1 이전) 동작: 경로 문자열로 직접 setfacl
{ sed 's|^acc_nolink() {.*$|acc_nolink() { return 0; }|' "$LIB"; echo 'acc_facl() { local p=$2; shift 3; setfacl "$@" "$p"; }'; } > "$T/lib-noguard.sh"
chk "(대조 준비) 사본이 원본과 다르다" bash -c "! cmp -s '$LIB' '$T/lib-noguard.sh'"
setup; rm -rf "$U/alice/workspace"; ln -s "$TG" "$U/alice/workspace"; run "$T/lib-noguard.sh" none acc_member alice
chk "(음성 대조) 검사 없는 사본은 링크(=대상)에 setfacl 을 건다" called "$U/alice/workspace"
echo "== X3 경합(검사 뒤 폴더→링크 교체): fd 로 고정돼 링크 대상에는 setfacl 이 가지 않는다"
chk "정상 호출은 /proc/self/fd 경로로 setfacl 을 부른다" bash -c "setup() { :; }; grep -q '/proc/self/fd/' '$REC.raw'"
race(){ # $1 lib $2 정책 $3 교체할 경로 $4.. 함수
  local lib=$1 wo=$2 sw=$3; shift 3; echo "$sw" > "$T/swapf"; run "$lib" "$wo" "$@"; }
hit(){ grep -q "^$TG" "$REC"; }   # 링크 대상에 호출이 갔나
setup; race "$LIB" none "$U/alice/workspace/proj" acc_member alice
chk "(경합·개인 프로젝트) 교체가 실제로 일어났다" test -L "$U/alice/workspace/proj"
chk "(경합·개인 프로젝트) 링크 대상 호출 없음 — 열어 둔 원래 폴더(.old)에 걸린다" bash -c "! grep -q '^$TG' '$REC' && grep -q 'proj.old' '$REC'"
setup; race "$T/lib-noguard.sh" none "$U/alice/workspace/proj" acc_member alice
chk "(음성 대조·경합) 수정 전 방식은 교체된 링크의 대상(TG)에 호출이 간다" hit
setup; race "$LIB" none "$U/alice/workspace" acc_member alice
chk "(경합·workspace) 링크 대상 호출 없음" bash -c "! grep -q '^$TG' '$REC'"
setup; race "$T/lib-noguard.sh" none "$U/alice/workspace" acc_member alice
chk "(음성 대조·경합·workspace) 수정 전 방식은 TG 에 호출" hit
setup; mkdir -p "$SH/workspaces/sp"; race "$LIB" none "$SH/workspaces/sp" acc_shared
chk "(경합·공유 프로젝트) 링크 대상 호출 없음 — 열어 둔 원래 폴더(.old)에 걸린다" bash -c "! grep -q '^$TG' '$REC' && grep -q 'sp.old' '$REC'"
setup; mkdir -p "$SH/workspaces/sp"; race "$T/lib-noguard.sh" none "$SH/workspaces/sp" acc_shared
chk "(음성 대조·경합·공유 프로젝트) 수정 전 방식은 TG 에 호출" hit
setup; mkdir -p "$SH/workspaces/sp"; ln -s "$TG" "$SH/workspaces/linkp"; run "$LIB" none acc_shared
chk "(공유 프로젝트) 정상 폴더는 호출·링크 프로젝트는 호출 없음" bash -c "grep -qxF '$SH/workspaces/sp' '$REC' && ! grep -q '^$TG' '$REC'"
echo "== 도우미 직접: 한 단계라도 링크면 거부(anchor 아래 중간 링크 포함)"
FD="$T/r/host/scripts/tst-fdacl.py"
setup; mkdir -p "$TG/proj"; rm -rf "$U/alice/workspace"; ln -s "$TG" "$U/alice/workspace"
python3 -I "$FD" "$U" alice/workspace/proj one -m g::r-x 2>"$T/err"; rc=$?
chk "중간 구성요소(workspace)가 링크 → 건너뜀(rc 3)·호출 없음" bash -c "[ $rc = 3 ] && [ ! -s '$REC' ] && grep -q '건너뜀' '$T/err'"
python3 -I "$FD" "$U" alice/../../etc one -m g::r-x 2>/dev/null; chk ".. 가 든 경로는 거부" bash -c "[ $? = 3 ]"
echo "== --full 재귀(tree): 링크·특수 파일·.private 는 건드리지 않고 폴더·일반 파일은 호출된다"
setup; W="$U/alice/workspace"; mkdir -p "$W/proj/sub" "$W/proj/.private"; : > "$W/proj/a.txt"; : > "$W/proj/sub/b.txt"; : > "$W/proj/.private/secret"
ln -s "$TG" "$W/proj/lnk"; ln -s "$T/target/x" "$W/proj/flnk"; mkfifo "$W/proj/fifo"
: > "$T/swapf"; run "$LIB" none acc_member alice 1
for f in "$W/proj/sub" "$W/proj/a.txt" "$W/proj/sub/b.txt"; do chk "tree 호출: ${f#$W/}" called "$f"; done
chk "tree: .private·링크·FIFO 는 호출 없음, 링크 대상도 없음" bash -c "! grep -qE '\\.private|/lnk|/flnk|/fifo|^$TG' '$REC'"
echo "== read 정책: workspace 밖 항목은 children 모드(링크 제외)"
setup; ln -s "$TG" "$U/alice/trap"; run "$LIB" read acc_member alice
chk "children: agent-config 호출·trap(링크)·workspace 자신은 children 대상 아님" bash -c "grep -qxF '$U/alice/agent-config' '$REC' && ! grep -q '^$TG' '$REC'"
finish
