#!/usr/bin/env bash
# 1.11.0 시험 — ACL 접근 판정 라이브러리(<접두어>-acl-lib.sh)와, 이를 쓰는 <접두어>-access verify.
# 고정 입력만 쓴다: 가짜 getfacl(경로별 getfacl 출력 사본)·가짜 id. 실제 ACL·계정·root 불필요. «프로세스 신원 시험이 늘 실패하는 환경» 은 가짜 setpriv·runuser·su·sudo(전부 rc 1)로 재현한다.
# ※ 실제 커널의 ACL 판정과의 일치는 서버(VM)에서만 확인할 수 있다 — 이 시험은 POSIX 규칙 구현이 고정 입력에서 기대대로 나오는지만 본다.
# 실행: bash kit/tests/acl_lib_test.sh
set -uo pipefail
source "$(dirname "$0")/admin_fake_lib.sh"
build_render "$T/r"; LIB="$T/r/host/scripts/tst-acl-lib.sh"
FA="$T/facl"; mkdir -p "$FA" "$T/bin"
cat > "$T/bin/getfacl" <<EOS
#!/bin/bash
[ "\$1" = -p ] && shift
f="$FA/\$(printf %s "\$1" | tr / %)"; [ -f "\$f" ] || exit 1
cat "\$f"
EOS
cat > "$T/bin/id" <<'EOS'
#!/bin/bash
# alice 1001(tst alice) · bob 1002(tst bob) · eve 1003(tst eve ops) · dave 1004(dave) · carol 은 없음
a="${@: -1}"; case "$a" in 1001) a=alice;; 1002) a=bob;; 1003) a=eve;; 1004) a=dave;; esac
case "$a" in alice) u=1001; g="tst alice"; n="1000 1001";; bob) u=1002; g="tst bob"; n="1000 1002";; eve) u=1003; g="tst eve ops"; n="1000 1003 2000";; dave) u=1004; g=dave; n=1004;; *) exit 1;; esac
case "$1" in -u) echo $u;; -nu) echo "$a";; -nG) echo $g;; -G) echo $n;; *) echo "uid=$u($a)";; esac
EOS
chmod +x "$T/bin/getfacl" "$T/bin/id"
# 신원 시험이 늘 실패하는 환경(1.10.x 까지 verify 가 오판한 조건): 계정 신원을 바꾸는 명령은 전부 실패
mkdir -p "$T/badbin"; for c in setpriv runuser su sudo; do printf '#!/bin/bash\necho "$0 $*" >> "%s/uidswitch.log"; exit 1\n' "$T" > "$T/badbin/$c"; chmod +x "$T/badbin/$c"; done
export PATH="$T/badbin:$T/bin:$PATH"
# facl <경로> <소유자> <그룹> <항목…> — getfacl -p 출력 형식 사본(탭 + #effective)
facl(){ local p="$1" o="$2" g="$3"; shift 3; { echo "# file: ${p#/}"; echo "# owner: $o"; echo "# group: $g"; printf '%s\n' "$@"; echo; } > "$FA/$(printf %s "$p" | tr / %)"; }
src(){ ( source "$LIB"; "$@" ); }
can(){ src acl_can "$@"; }       # can <경로> <계정> <비트>
Y(){ chk "$1" can "$2" "$3" "$4"; }; N(){ chk "$1" bash -c '! (source "$0"; acl_can "$@")' "$LIB" "$2" "$3" "$4"; }

echo "== 0. 문법·정적: 라이브러리와 access 에 계정 신원 전환(setpriv·runuser·su·sudo -u) 호출이 없다"
chk "bash -n 라이브러리" bash -n "$LIB"
chk "라이브러리·access 에 신원 전환 명령이 없다(주석 제외)" bash -c "! grep -vE '^[[:space:]]*#' '$LIB' '$T/r/host/sbin/tst-access' | sed 's/[[:space:]]#.*//' | grep -E '(setpriv|runuser|\bsu\b|sudo -u)'"
ORGP="ai-$(printf club)"      # 릴리스 점검(조직 이름 잔여)이 이 파일을 오탐하지 않게 리터럴로 쓰지 않는다
chk "접두어 외 조직 경로 하드코딩 없음(조직 접두어·/srv/·/opt/)" bash -c "! grep -E \"$ORGP|/srv/|/opt/\" '$LIB'"
chk "access 가 acl-lib 를 source" grep -q 'tst-acl-lib.sh' "$T/r/host/sbin/tst-access"

echo "== 1. 소유자·그룹·other·이름 항목·마스크"
facl /t/own alice tst 'user::rwx' 'group::---' 'other::---'
Y "소유자 alice rwx" /t/own alice r; Y "소유자 쓰기" /t/own alice w; Y "소유자 통과" /t/own alice x
N "다른 회원 bob r 불가" /t/own bob r; N "bob w 불가" /t/own bob w; N "bob x 불가" /t/own bob x
facl /t/grp alice tst 'user::rwx' 'group::r-x' 'other::---'
Y "소유 그룹원 bob r" /t/grp bob r; Y "그룹원 bob x" /t/grp bob x; N "그룹원 bob w 불가" /t/grp bob w; N "그룹 밖 dave r 불가" /t/grp dave r
facl /t/oth alice tst 'user::rwx' 'group::---' 'other::r--'
Y "other r: 그룹 밖 dave r" /t/oth dave r; N "other w 불가" /t/oth dave w; N "그룹원 bob 은 그룹 항목(---)만 본다 — other 로 새지 않음" /t/oth bob r
facl /t/mask alice tst 'user::rwx' 'group::rwx	#effective:r--' 'mask::r--' 'other::---'
Y "마스크 반영: 그룹 rwx 가 r-- 로 줄어 bob r 가능" /t/mask bob r; N "마스크 반영: bob w 불가(항목은 rwx 지만 유효 r--)" /t/mask bob w
facl /t/named alice tst 'user::rwx' 'user:eve:rw-' 'group::---' 'mask::rwx' 'other::---'
Y "이름 사용자 eve r" /t/named eve r; Y "이름 사용자 eve w" /t/named eve w; N "이름 사용자 eve x 불가" /t/named eve x; N "다른 회원 bob 불가" /t/named bob r
facl /t/named0 alice tst 'user::rwx' 'user:bob:---' 'group::rwx' 'mask::rwx' 'other::rwx'
N "이름 사용자 항목(---)이 그룹·other 보다 먼저 적용: bob r 불가" /t/named0 bob r; Y "같은 폴더 그룹 밖이 아닌 eve 는 그룹 rwx" /t/named0 eve w
facl /t/ngrp alice tst 'user::rwx' 'group::---' 'group:ops:rw-' 'mask::rwx' 'other::---'
Y "이름 그룹 ops: eve(ops) r" /t/ngrp eve r; Y "이름 그룹: eve w" /t/ngrp eve w; N "이름 그룹 밖 bob r 불가" /t/ngrp bob r
facl /t/ownzero alice tst 'user::---' 'group::rwx' 'other::rwx'
N "소유자 항목이 ---: 소유자 alice 는 그룹·other 가 열려 있어도 불가(POSIX: 소유자 부류만)" /t/ownzero alice r
facl /t/num 1001 1000 'user::rwx' 'group::r--' 'other::---'
Y "헤더가 숫자 uid(이름 해석 불가)여도 소유자 판정" /t/num alice w; Y "숫자 gid 그룹원 bob r" /t/num bob r
facl /t/def alice tst 'user::rwx' 'group::---' 'other::---' 'default:user::rwx' 'default:group::rwx' 'default:other::rwx'
N "default: 항목은 접근 판정에 쓰지 않는다" /t/def bob r
N "없는 경로 → 불가(test -r 과 같음)" /t/missing alice r
N "없는 계정 carol → 불가" /t/own carol r
chk "id 가 이름을 못 푸는 계정(carol)은 rc 1" bash -c "! (source '$LIB'; acl_can /t/oth carol r)"

echo "== 2. 상위 폴더 통과(x) — test -r 이 상위 경로까지 따지던 의미 보존"
facl /t2 root tst 'user::rwx' 'group::r-x' 'other::---'
facl /t2/a root tst 'user::rwx' 'group::---' 'other::---'
facl /t2/a/ws alice tst 'user::rwx' 'group::rwx' 'other::---'
N "상위(/t2/a)에 그룹 x 없음 → 그룹 rwx 폴더라도 bob 불가" /t2/a/ws bob r
facl /t2/a root tst 'user::rwx' 'group::--x' 'other::---'
Y "상위가 --x 로 열리면 bob r 가능" /t2/a/ws bob r; N "그룹 밖 dave 는 상위(other ---)에서 막힘" /t2/a/ws dave r
facl / root root 'user::rwx' 'group::r-x' 'other::---'
N "루트(/) 에 other x 없으면 dave 불가·bob 도(그룹 tst 아님→root 그룹) 불가" /t2 bob r
facl / root root 'user::rwx' 'group::r-x' 'other::r-x'
Y "루트 복구 후 /t2 그룹 r-x: bob r" /t2 bob r
chk "ACL 정보 없는 상위(DB 에 없음)는 건너뜀 — 접근 불가로 단정하지 않음" bash -c "(source '$LIB'; acl_can /t/own/../own alice r)"

echo "== 3. 신원 시험이 늘 실패하는 환경(회귀)"
: > "$T/uidswitch.log"
Y "setpriv·runuser·su·sudo 가 전부 rc 1 이어도 접근 가능한 경로는 가능으로 판정" /t/own alice w
N "그 환경에서도 막혀야 하는 경로는 불가" /t/own bob r
chk "라이브러리는 신원 전환 명령을 한 번도 부르지 않았다" bash -c "[ ! -s '$T/uidswitch.log' ]"

echo "== 4. acl_hdr · acl_eff · reach(운영 서버의 private-close 도구와 같은 의미)"
facl /t/h alice tst 'user::rwx' 'user:adm:rwx	#effective:---' 'user:bob:rw-' 'group::r-x' 'mask::---' 'other::---'
chk "acl_hdr owner/group" bash -c "[ \"\$(source '$LIB'; acl_hdr /t/h owner)\" = alice ] && [ \"\$(source '$LIB'; acl_hdr /t/h group)\" = tst ]"
chk "acl_eff 이름 항목은 #effective 반영(adm → ---)·마스크로 줄지 않은 항목은 그대로" bash -c "[ \"\$(source '$LIB'; acl_eff /t/h adm)\" = '---' ] && [ \"\$(source '$LIB'; acl_eff /t/h alice)\" = '---' ] && [ \"\$(source '$LIB'; acl_eff /t/h owner)\" = rwx ] && [ \"\$(source '$LIB'; acl_eff /t/h other)\" = '---' ]"
facl /t/h2 alice tst 'user::rwx' 'user:adm:rwx' 'user:bob:rw-' 'group::r-x' 'mask::rwx' 'other::---'
chk "acl_eff: 마스크 rwx 면 adm rwx·owner rwx·group r-x" bash -c "[ \"\$(source '$LIB'; acl_eff /t/h2 adm)\" = rwx ] && [ \"\$(source '$LIB'; acl_eff /t/h2 group)\" = r-x ]"
chk "reach: 잠복(마스크 ---)한 adm 은 불가, 마스크 rwx 면 가능" bash -c "! (source '$LIB'; reach /t/h adm) && (source '$LIB'; reach /t/h2 adm)"
chk "reach: 소유자 alice 는 가능" bash -c "(source '$LIB'; reach /t/h2 alice)"
chk "reach: 그룹원 bob·dave: 이름 항목 bob 은 가능·그룹 밖 dave 불가" bash -c "(source '$LIB'; reach /t/h2 bob) && ! (source '$LIB'; reach /t/h2 dave)"

echo "== 5. access verify — 신원 시험 없이(가짜 신원 전환 명령이 전부 실패해도) 같은 결과"
new_root "$T/r" "$T/fr"; S="$FR/opt/tst/scripts"
# new_root 가 PATH 앞에 둔 가짜 id 는 쓰지 않는다 — 이 시험의 id·getfacl 을 앞에 둔다
export PATH="$T/badbin:$T/bin:$PATH"
for t in access-lib.sh acl-lib.sh; do fakeify host/scripts/tst-$t "$S/tst-$t"; done
sed -E -e "s#/(opt|srv|run|etc)/tst#$FR/\1/tst#g" -e 's/\[\[ \$EUID -eq 0 \]\]/true/' "$T/r/host/sbin/tst-access" > "$FR/usr/local/sbin/tst-access"; chmod +x "$FR/usr/local/sbin/tst-access"
ACC="$FR/usr/local/sbin/tst-access"; U="$FR/srv/tst/users"; SH="$FR/srv/tst/shared"
mkdir -p "$U/alice/workspace" "$U/bob/workspace" "$SH/workspaces"
vf(){  # vf <WORKSPACE_OTHERS> <SHARED_DEFAULT> <alice/bob workspace 그룹 권한> <shared 그룹 권한>
  printf 'WORKSPACE_OTHERS=%s\nSHARED_DEFAULT=%s\n' "$1" "$2" > "$FR/etc/tst/site.env"
  for u in alice bob; do
    facl "$U/$u" "$u" tst 'user::rwx' 'group::--x' 'other::---'      # 최상위는 그룹 통과(x)만 — 목록 읽기는 막힘
    facl "$U/$u/workspace" "$u" tst 'user::rwx' "group::$3" 'other::---'
  done
  facl "$SH/workspaces" root tst 'user::rwx' 'group::rwx' 'other::---'; facl "$SH" root tst 'user::rwx' "group::$4" 'other::---'      # workspaces 는 늘 쓰기 가능·루트는 SHARED_DEFAULT 에 따라
}
vf none rw --- rwx; out="$("$ACC" verify 2>&1)"; rc=$?
chk "none·rw: 정책대로면 verify 통과(rc 0)" bash -c "[ $rc = 0 ] && grep -q '결과: 통과' <<<\"\$1\"" _ "$out"
chk "그 출력에 «실패» 줄 없음·본인 쓰기·공유 만들기 성공 표시" bash -c "! grep -q '^  실패' <<<\"\$1\" && grep -q '성공  본인 쓰기' <<<\"\$1\" && grep -q '성공  alice 가 /shared/workspaces 에 프로젝트 만들기' <<<\"\$1\"" _ "$out"
vf read rw r-x rwx; out="$("$ACC" verify 2>&1)"; rc=$?
chk "read·rw: 다른 회원 읽기·들어가기 허용(y)·쓰기 차단이면 통과" bash -c "[ $rc = 0 ] && grep -q '성공  bob 가 읽기(들어가기)' <<<\"\$1\" && grep -q '성공  bob 가 쓰기' <<<\"\$1\"" _ "$out"
vf none rw rwx rwx; out="$("$ACC" verify 2>&1)"; rc=$?
chk "정책 위반(none 인데 그룹 rwx): verify 실패 rc 1·«실패  bob 가 쓰기»·읽기도 실패" bash -c "[ $rc = 1 ] && grep -q '실패  bob 가 쓰기' <<<\"\$1\" && grep -q '실패  bob 가 읽기(들어가기)' <<<\"\$1\" && grep -q '결과: 실패' <<<\"\$1\"" _ "$out"
vf none ro --- r-x; out="$("$ACC" verify alice 2>&1)"; rc=$?
chk "ro: 공유 루트 쓰기 불가를 기대(n)·통과·특정 회원만 검사" bash -c "[ $rc = 0 ] && grep -q '== alice 의 workspace' <<<\"\$1\" && ! grep -q '== bob 의 workspace' <<<\"\$1\"" _ "$out"
chk "verify 중 신원 전환 명령 호출 0" bash -c "[ ! -s '$T/uidswitch.log' ]"
vf none rw --- rwx; sed -i 's/^user::rwx$/user::---/' "$FA/$(printf %s "$U/alice/workspace" | tr / %)"; out="$("$ACC" verify alice 2>&1)"; rc=$?
chk "본인 쓰기 불가로 바뀌면 실패(rc 1·«실패  본인 쓰기»)" bash -c "[ $rc = 1 ] && grep -q '실패  본인 쓰기' <<<\"\$1\"" _ "$out"

echo "== 6. 1.11.0 회귀: mask --- 이면 ACL 항목을 건너뛰고 other (VM 커널 관찰) · 숫자 uid 인자"
# 근거: VM(Ubuntu 26.04) 390건 전수 대조(fixtures/acl-vm-all.txt = 커널 os.access 정답표, acl-vm-dumps.txt = 그때의 getfacl 덤프). 커널 소스를 직접 읽은 규칙이 아니라 관찰.
facl /t6 root tst 'user::rwx' 'group::r-x' 'other::r-x'
facl /t6/m0 dave root 'user::rw-' 'user:bob:rwx	#effective:---' 'group::---' 'mask::---' 'other::r--'
Y "mask --- + other r--: 이름 사용자 bob 도 other 로 읽기 허용(커널 c24 형)" /t6/m0 bob r; N "그 경우 쓰기는 other 에 없어 불가" /t6/m0 bob w
Y "mask --- + other r--: 이름 항목 없는 eve 도 other 로 읽기" /t6/m0 eve r
facl /t6/m0o dave root 'user::rw-' 'group::---' 'group:tst:---' 'mask::---' 'other::r--'
Y "mask --- + 이름 그룹(tst) ---: 그룹원 alice 도 other r-- 로 읽기(커널 c15 형)" /t6/m0o alice r
Y "mask --- 에서 소유자 dave 는 user:: 로 판정(영향 없음) — 쓰기" /t6/m0o dave w; N "소유자 x 는 user:: 에 없어 불가" /t6/m0o dave x
facl /t6/m0z dave root 'user::rw-' 'user:bob:rwx	#effective:---' 'group::---' 'mask::---' 'other::---'
N "mask --- + other --- : 이름 사용자 bob 불가(other 도 없음)" /t6/m0z bob r
facl /t6/m0u dave root 'user::---' 'group::rwx	#effective:---' 'mask::---' 'other::r--'
N "mask --- + 소유자 user::---: 소유자는 other r-- 로 새지 않음" /t6/m0u dave r
facl /t6/mg alice tst 'user::rw-' 'user:carol:rwx	#effective:---' 'group::---' 'mask::---' 'other::r--'
N "mask --- 이어도 소유 그룹(tst) 소속 bob 은 other 로 새지 않는다 — 그룹 비트(0)로 거부(VM c05)" /t6/mg bob r
Y "mask --- 이고 소유 그룹 밖인 dave(소유자 아님·그룹 tst 아님) 는 other r--" /t6/mg dave r
facl /t6/mr dave root 'user::rw-' 'user:bob:---' 'group::---' 'group:tst:---' 'mask::r--' 'other::r--'
N "mask r-- 이면 기존 순서: 이름 사용자 bob --- 이 other 보다 먼저(c22 형)" /t6/mr bob r
N "mask r-- 이면 기존 순서: 이름 그룹 tst --- 이 other 보다 먼저(c15b 형)" /t6/mr alice r
facl /t6/mx dave root 'user::rw-' 'user:bob:rwx' 'group::---' 'mask::rwx' 'other::---'
Y "mask rwx 이면 기존 순서: bob rwx" /t6/mx bob x
facl /t6/pm dave root 'user::rwx' 'group::r-x' 'other::r-x'
facl /t6/pm/d dave root 'user::rwx' 'user:bob:rwx	#effective:---' 'group::---' 'mask::---' 'other::r-x'
facl /t6/pm/d/f dave root 'user::rw-' 'group::---' 'other::r--'
Y "상위 폴더 x 통과에도 같은 규칙: 상위 mask --- + other r-x → bob 통과, 파일 other r-- 읽기" /t6/pm/d/f bob r
facl /t6/pm/d dave root 'user::rwx' 'user:bob:rwx	#effective:---' 'group::---' 'mask::---' 'other::r--'
N "상위 mask --- + other r-- (x 없음) → bob 통과 불가" /t6/pm/d/f bob r
facl /t6/num dave root 'user::rw-' 'user:bob:r-x' 'group::---' 'mask::r-x' 'other::---'
Y "숫자 uid 1002(bob) 가 이름 항목에 매칭 → r" /t6/num 1002 r; Y "숫자 uid 1002 x" /t6/num 1002 x; N "숫자 uid 1002 w 불가" /t6/num 1002 w
Y "숫자 uid 1004(소유자 dave) w" /t6/num 1004 w; N "숫자 uid 1001(alice, 항목 없음) r 불가" /t6/num 1001 r
chk "존재하지 않는 숫자 uid 9999 → 불가(rc 1)" bash -c "! (source '$LIB'; acl_can /t6/num 9999 r)"

echo "== 7. VM 정답표 전수 대조(fixtures/acl-vm-dumps.txt 의 ACL 덤프 × fixtures/acl-vm-all.txt 의 커널 os.access 결과)"
FX="$(dirname "$0")/fixtures"
rm -f "$FA"/*; mkdir -p "$T/bin2"
# 시험 VM 의 계정·그룹(alice g1·g2 / bob g1 / carol g2 / dave 없음 / eve g1·g2)
cat > "$T/bin2/id" <<'EOS'
#!/bin/bash
a="${@: -1}"; case "$a" in 1001) a=alice;; 1002) a=bob;; 1003) a=carol;; 1004) a=dave;; 1005) a=eve;; esac
case "$a" in alice) u=1001; g="alice g1 g2"; n="1001 2001 2002";; bob) u=1002; g="bob g1"; n="1002 2001";; carol) u=1003; g="carol g2"; n="1003 2002";; dave) u=1004; g=dave; n=1004;; eve) u=1005; g="eve g1 g2"; n="1005 2001 2002";; *) exit 1;; esac
case "$1" in -u) echo $u;; -nu) echo "$a";; -nG) echo $g;; -G) echo $n;; *) echo "uid=$u($a)";; esac
EOS
chmod +x "$T/bin2/id"; export PATH="$T/bin2:$PATH"
awk -v d="$FA" '/^### /{ if (o) close(o); n=$2; gsub("/","%",n); o=d "/%tmp%acltest%" n; next } { print > o }' "$FX/acl-vm-dumps.txt"
facl / root root 'user::rwx' 'group::r-x' 'other::r-x'; facl /tmp root root 'user::rwx' 'group::rwx' 'other::rwx'; facl /tmp/acltest root root 'user::rwx' 'group::r-x' 'other::r-x'
facl /tmp/acltest/d18/f alice g1 'user::rw-' 'group::r--' 'other::r--'; facl /tmp/acltest/d19/f root root 'user::rw-' 'group::r--' 'other::r--'   # VM 스크립트가 만든 모드 그대로(덤프에는 폴더만 있음)
tot=0; bad=0; badl=""
while read -r c u b _ _ _ py _; do
  tot=$((tot+1)); k="${py#py=}"; t="$c"; case "$c" in c20_*) t=c03_nameduser_rwx_mask_rwx;; c21_*) t=d18/f;; esac   # 심볼릭 링크는 가짜 getfacl 이 따라가지 못하므로 VM 이 가리킨 대상으로 대신 본다(acl_can 은 realpath 로 대상을 본다)
  ( source "$LIB"; acl_can "/tmp/acltest/$t" "$u" "$b" ); a=$?
  [ "$a" = "$k" ] || { bad=$((bad+1)); badl="$badl $c/$u/$b(kernel=$k,acl_can=$a)"; }
done < "$FX/acl-vm-all.txt"
chk "정답표 $tot 건 전부 커널과 일치(불일치 $bad${badl:+ :$badl})" [ "$bad" = 0 ]
chk "정답표 건수 390" [ "$tot" = 390 ]
# 숫자 uid: c03(이름 사용자 bob rwx, mask rwx)의 5계정×rwx 를 uid 로 넘겨 정답표와 대조
nb=0; for pair in alice:1001 bob:1002 carol:1003 dave:1004 eve:1005; do un="${pair%:*}"; ui="${pair#*:}"; for b in r w x; do
  k="$(grep "^c03_nameduser_rwx_mask_rwx $un $b " "$FX/acl-vm-all.txt" | sed -E 's/.* py=([01]).*/\1/')"; ( source "$LIB"; acl_can /tmp/acltest/c03_nameduser_rwx_mask_rwx "$ui" "$b" ); [ $? = "$k" ] || nb=$((nb+1)); done; done
chk "숫자 uid 인자 15건(5계정×rwx) 이름 인자와 같은 커널 결과(불일치 $nb)" [ "$nb" = 0 ]

finish
