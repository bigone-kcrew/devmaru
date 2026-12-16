#!/usr/bin/env bash
# 5B(1.9.1) 시험 — 회원 폴더 최상위 root 소유화: <접두어>-users-lock plan·apply·enforce·rollback, access-lib acc_member_top, user-add·storage-provision 패치,
# 20 단계(신규 설치 표시·교정 호출)·56 단계(Samba 경로)·doctor 검사. VM 없이: root 가 없으므로 소유자(uid·gid)와 ACL 은 가짜 stat·chown·getfacl·setfacl 이
# 임시 파일(own.db·acl/)에 기록하고, 모드는 실제 chmod 를 쓴다. SFTPGo 는 가짜 curl(회원별 JSON 파일). 운영 경로 없음.
# 실행: bash kit/tests/users_lock_test.sh
set -uo pipefail
source "$(dirname "$0")/admin_fake_lib.sh"
build_render "$T/r"; TOOL="$T/r/host/sbin/tst-users-lock"; SCR="$T/r/host/scripts"
chk "도구 문법(bash -n)" bash -n "$TOOL"
export X="$T/x"; B="$T/bin"; mkdir -p "$B"
stub(){ printf '#!/bin/bash\n%s\n' "$2" > "$B/$1"; chmod +x "$B/$1"; }
# 이름 → 번호(가짜 passwd·group)
stub id 'pw="$X/passwd"; case "${1:-}" in -u) [ -z "${2:-}" ] && { /usr/bin/id -u; exit; }; awk -F: -v n="$2" "\$1==n{print \$3; f=1} END{exit !f}" "$pw";; -g) awk -F: -v n="$2" "\$1==n{print \$4; f=1} END{exit !f}" "$pw";; *) grep -q "^$1:" "$pw";; esac'
stub getent 'awk -F: -v n="$2" "\$1==n{print; f=1} END{exit !f}" "$X/$1"'
# 소유자 기록: own.db «경로<TAB>uid gid» (마지막 줄이 현재 값). 없으면 실제 값
cat > "$B/chown" <<'EOS'
#!/bin/bash
args=(); for a in "$@"; do case $a in -h|-R|--) ;; *) args+=("$a");; esac; done
spec=${args[0]}; u=${spec%%:*}; g=${spec#*:}
num(){ case $1 in ''|*[!0-9]*) awk -F: -v n="$1" '$1==n{print $3}' "$X/$2";; *) echo "$1";; esac; }
nu=$(num "$u" passwd); [ "$u" = root ] && nu=0; ng=$(num "$g" group)
for p in "${args[@]:1}"; do printf '%s\t%s %s\n' "$(realpath -s "$p")" "$nu" "$ng" >> "$X/own.db"; done
EOS
cat > "$B/stat" <<'EOS'
#!/bin/bash
[ "$1" = -c ] || exec /usr/bin/stat "$@"
fmt=$2; p=$(realpath -s "$3"); cur=$(awk -F'\t' -v p="$p" '$1==p{v=$2} END{print v}' "$X/own.db" 2>/dev/null)
[ -n "$cur" ] || cur=$(/usr/bin/stat -c '%u %g' "$3") || exit 1
read -r u g <<<"$cur"; m=$(/usr/bin/stat -c %a "$3")
fmt=${fmt//%u/$u}; fmt=${fmt//%g/$g}; echo "${fmt//%a/$m}"
EOS
# ACL 기록: acl/<경로 md5> 에 «키 값» 줄(u:alice r-x 등). -m 은 같은 키를 바꾼다. fd 경로(/proc/self/fd/N)는 실제 경로로 푼다
cat > "$B/setfacl" <<'EOS'
#!/bin/bash
mkdir -p "$X/acl"; echo "setfacl $*" >> "$X/facl.log"
af(){ echo "$X/acl/$(printf '%s' "$1" | md5sum | cut -c1-32)"; }
setent(){ local f; f=$(af "$1"); touch "$f"; grep -v "^$2 " "$f" > "$f.n"; echo "$2 $3" >> "$f.n"; sort "$f.n" > "$f"; rm -f "$f.n"; }
if [[ $1 == --restore=* ]]; then
  f=${1#--restore=}; p=""
  while IFS= read -r l; do
    case $l in "# file: "*) p=${l#\# file: }; : > "$(af "$p")";; "# owner: "*) o=${l#\# owner: };; "# group: "*) printf '%s\t%s %s\n' "$p" "$o" "${l#\# group: }" >> "$X/own.db";;
      \#*|"") ;; *) setent "$p" "${l%:*}" "${l##*:}";; esac
  done < "$f"; exit 0
fi
specs=(); paths=()
while [ $# -gt 0 ]; do case $1 in -m) specs+=("$2"); shift;; *) paths+=("$1");; esac; shift; done
for p in "${paths[@]}"; do rp=$(readlink -f "$p")
  for s in "${specs[@]}"; do IFS=, read -ra es <<<"$s"; for e in "${es[@]}"; do setent "$rp" "${e%:*}" "${e##*:}"; done; done; done
EOS
cat > "$B/getfacl" <<'EOS'
#!/bin/bash
for p in "$@"; do [ "$p" = -p ] && continue
  ab=$(realpath -s "$p"); read -r u g < <(stat -c '%u %g' "$p"); echo "# file: $ab"; echo "# owner: $u"; echo "# group: $g"
  f="$X/acl/$(printf '%s' "$ab" | md5sum | cut -c1-32)"; [ -f "$f" ] && sed 's/ \([^ ]*\)$/:\1/' "$f"; echo
done
EOS
# 가짜 SFTPGo API: sftpgo/<회원>.json. FAIL_<회원> 이 있으면 PUT 500, DOWN 이 있으면 연결 실패(000)
cat > "$B/curl" <<'EOS'
#!/bin/bash
m=GET o=/dev/null body="" url=""
while [ $# -gt 0 ]; do case $1 in -X) m=$2; shift;; -o) o=$2; shift;; -d) body=$2; shift;; -H|-w|-m) shift;; -s|-sS) ;; *) url=$1;; esac; shift; done
[ -e "$X/sftpgo/DOWN" ] && { printf 000; exit 7; }
u=${url##*/users/}; f="$X/sftpgo/$u.json"
case $m in
  GET) [ -f "$f" ] && { cat "$f" > "$o"; printf 200; } || printf 404;;
  PUT) [ -e "$X/sftpgo/FAIL_$u" ] && { printf 500; exit 0; }; [ -f "$f" ] && { printf '%s' "$body" > "$f"; printf 200; } || printf 404;;
esac
EOS
stub docker 'echo "docker $*" >> "$X/calls"'
stub smbcontrol 'echo "smbcontrol $*" >> "$X/calls"'
chmod +x "$B"/*
export PATH="$B:$PATH" ULOCK_ROOT="$X" ULOCK_LIB="$SCR" ULOCK_API=http://sftpgo.test/api/v2 ULOCK_NOROOT=1 TST_MAINT_LOCK="$T/maint.lock"
U="$X/srv/tst/users"

setup(){
  rm -rf "$X"; mkdir -p "$X/etc/tst/secrets" "$X/srv/tst/samba" "$X/sftpgo" "$X/var/lib/tst"
  for m in alice bob; do mkdir -p "$U/$m/workspace/proj" "$U/$m/agent-config" "$U/$m/tmp"; chmod 2750 "$U/$m"; done
  mkdir -p "$U/carol/workspace"; echo memo > "$U/alice/notes.txt"   # carol: 계정 없는 폴더 · alice: 최상위에 회원 파일
  printf 'root:x:0:0::/root:/bin/sh\nalice:x:2001:2001::/home/alice:/bin/sh\nbob:x:2002:2002::/home/bob:/bin/sh\n' > "$X/passwd"
  printf 'root:x:0:\ntst:x:3000:alice,bob\nalice:x:2001:\nbob:x:2002:\n' > "$X/group"
  printf "ADMIN_USER=root\nMODULES='files smb'\nWORKSPACE_OTHERS=none\n" > "$X/etc/tst/site.env"
  printf '[global]\n    workgroup = X\n\n[homes]\n    path = /srv/tst/users/%%S\n    read only = no\n\n[shared]\n    path = /srv/tst/shared\n' > "$X/srv/tst/samba/smb.conf"
  echo k > "$X/etc/tst/secrets/sftpgo-provisioner-api-key"
  for m in alice bob; do printf '{"username":"%s","home_dir":"/srv/users/%s","status":1}' $m $m > "$X/sftpgo/$m.json"
    printf '%s\t%s\n' "$U/$m" "$(awk -F: -v n=$m '$1==n{print $3}' "$X/passwd") 3000" >> "$X/own.db"; done
  : > "$X/calls"
  # 옛 ACL(1.9.0 의 acc_member 결과와 같은 내용) — 되돌리기 비교용
  ( source "$SCR/tst-access-lib.sh"; ACC_USERS=$U; ACC_SHARED=$X/shared; WORKSPACE_OTHERS=none; acc_member_top alice; acc_member_top bob ) 2>/dev/null
}
state(){ ( cd "$X" && { cat etc/tst/site.env srv/tst/samba/smb.conf sftpgo/*.json; for m in alice bob; do stat -c '%u %g %a' "$U/$m"; getfacl -p "$U/$m"; done; } | md5sum ); }
tool(){ local inp=$1; shift; printf '%s' "$inp" | bash "$TOOL" "$@" > "$X/out" 2>&1; RC=$?; }
acl_has(){ grep -qx "$2" "$X/acl/$(printf '%s' "$1" | md5sum | cut -c1-32)"; }
RECS(){ ls -d "$X"/var/lib/tst/users-lock/*/ 2>/dev/null; }

echo "== plan (읽기 전용)"
setup; S0=$(state)
tool '' plan
chk "rc 0 · 바꿀 것 2 · 계정 없는 폴더 1" bash -c "[ $RC = 0 ] && grep -q '회원 2명: 이미 root 소유 0 · 바꿀 것 2 (계정 없는 폴더 1개는 건너뜀)' '$X/out'"
chk "최상위의 회원 파일 1개(1명) — 옮기지 않음" grep -q '회원 파일·폴더: 1개(1명) — 옮기지 않습니다' "$X/out"
chk "SFTPGo 2명 · Samba 경로 변경 · 개발환경 멈추지 않음" bash -c "grep -q 'SFTPGo 홈 → workspace: 2명' '$X/out' && grep -q 'Samba \[homes\] 경로' '$X/out' && grep -q '멈추지 않습니다' '$X/out'"
chk "plan 은 아무것도 바꾸지 않는다(상태 해시·기록 없음)" bash -c "[ \"\$(cd '$X' && { cat etc/tst/site.env srv/tst/samba/smb.conf sftpgo/*.json; for m in alice bob; do stat -c '%u %g %a' '$U'/\$m; getfacl -p '$U'/\$m; done; } | md5sum)\" = '$S0' ] && [ -z \"\$(ls '$X/var/lib/tst/users-lock' 2>/dev/null)\" ]"

echo "== apply 거부"
tool $'alice\n' apply; chk "확인 문구 불일치 → rc 2 · 무변화" bash -c "[ $RC = 2 ] && grep -q '확인 문구가 달라' '$X/out' && [ \"\$(cd '$X' && { cat etc/tst/site.env srv/tst/samba/smb.conf sftpgo/*.json; for m in alice bob; do stat -c '%u %g %a' '$U'/\$m; getfacl -p '$U'/\$m; done; } | md5sum)\" = '$S0' ]"
tool '' apply; chk "입력 없음 → rc 2" [ "$RC" = 2 ]
chk "거부 때 기록 폴더도 만들지 않는다" bash -c "[ -z \"\$(ls '$X/var/lib/tst/users-lock' 2>/dev/null)\" ]"
touch "$X/sftpgo/DOWN"; tool $'users-lock\n' apply
chk "SFTPGo API 에 닿지 않으면 확인 전에 중단(rc 1·무변화)" bash -c "[ $RC = 1 ] && grep -q 'API 에 닿지 않습니다' '$X/out' && ! grep -q '확인 문구 users-lock 을' '$X/out' && ! grep -q USERS_TOP_ROOT '$X/etc/tst/site.env'"
rm -f "$X/sftpgo/DOWN"
env -u ULOCK_NOROOT bash "$TOOL" plan >/dev/null 2>&1; R=$?; [ "$(id -u)" = 0 ] || chk "root 아니면 rc 2" [ "$R" = 2 ]
bash "$TOOL" apply --yes >/dev/null 2>&1; chk "--yes 는 없다(사용법 rc 2)" [ $? = 2 ]

echo "== apply"
tool $'users-lock\n' apply
chk "rc 0 · 완료 · 진행 [i/n]" bash -c "[ $RC = 0 ] && grep -q '\[2/2\]' '$X/out' && grep -q '완료: 회원 2명' '$X/out'"
chk "최상위 root:tst(0 3000) · 2750" bash -c "[ \"\$(stat -c '%u %g %a' '$U/alice')\" = '0 3000 2750' ] && [ \"\$(stat -c '%u %g %a' '$U/bob')\" = '0 3000 2750' ]"
chk "ACL: 회원·SFTPGo r-x · 마스크 r-x · 기본 ACL 은 rwx 유지" bash -c "$(declare -f acl_has); acl_has '$U/alice' 'u:alice r-x' && acl_has '$U/alice' 'u:1000 r-x' && acl_has '$U/alice' 'm: r-x' && acl_has '$U/alice' 'd:u:alice rwx'"
chk "하위 폴더·최상위 회원 파일은 건드리지 않음(소유 기록 없음·파일 그대로)" bash -c "! grep -qE '^$U/[a-z]+/' '$X/own.db' && [ \"\$(cat '$U/alice/notes.txt')\" = memo ]"
chk "계정 없는 폴더(carol)는 그대로" bash -c "! grep -q carol '$X/own.db'"
chk "site.env USERS_TOP_ROOT=1 · Samba path workspace · reload" bash -c "grep -qx USERS_TOP_ROOT=1 '$X/etc/tst/site.env' && grep -qx '    path = /srv/tst/users/%S/workspace' '$X/srv/tst/samba/smb.conf' && grep -q 'smbcontrol all reload-config' '$X/calls'"
chk "SFTPGo 홈 → /srv/users/<ID>/workspace(다른 필드 유지)" bash -c "[ \"\$(jq -r '.home_dir+\" \"+.username' '$X/sftpgo/alice.json')\" = '/srv/users/alice/workspace alice' ] && [ \"\$(jq -r .home_dir '$X/sftpgo/bob.json')\" = /srv/users/bob/workspace ]"
REC=$(RECS); chk "기록 폴더(0700): meta·tops.tsv·tops.acl·site.env.bak·smb.conf.bak·sftpgo.tsv·log" bash -c "[ \$(echo '$REC' | wc -w) = 1 ] && [ \$(stat -c %a '$REC') = 700 ] && for f in meta tops.tsv tops.acl site.env.bak smb.conf.bak sftpgo.tsv log; do [ -f '$REC'\$f ] || exit 1; done && grep -qx 'flag_before=0' '${REC}meta' && grep -qx 'done=1' '${REC}meta'"
chk "기록: 바꾸기 전 소유·모드(2001 3000 2750)" grep -qP '^alice\t2001 3000 2750$' "${REC}tops.tsv"
S1=$(state)
tool '' apply; chk "재실행: 할 일 없음(rc 0·새 기록 없음·확인 안 물음)" bash -c "[ $RC = 0 ] && grep -q '할 일 없음' '$X/out' && [ \$(ls -d '$X'/var/lib/tst/users-lock/*/ | wc -l) = 1 ]"
tool '' enforce; chk "enforce: 고칠 것 없음" bash -c "[ $RC = 0 ] && grep -q '고칠 것 없음' '$X/out' && [ \"\$(cd '$X' && { cat etc/tst/site.env srv/tst/samba/smb.conf sftpgo/*.json; for m in alice bob; do stat -c '%u %g %a' '$U'/\$m; getfacl -p '$U'/\$m; done; } | md5sum)\" = '$S1' ]"

echo "== access-lib: 소유자에 따라 최상위 권한"
( source "$SCR/tst-access-lib.sh"; ACC_USERS=$U; ACC_SHARED=$X/shared; WORKSPACE_OTHERS=none; acc_member_top alice ) 2>/dev/null
chk "root 소유 최상위 → 다시 적용해도 r-x 유지(access apply 가 풀지 않음)" bash -c "$(declare -f acl_has); acl_has '$U/alice' 'u:alice r-x' && acl_has '$U/alice' 'm: r-x'"

echo "== rollback"
tool '' rollback "$T"; chk "기록 폴더 밖 → rc 2" [ "$RC" = 2 ]
tool '' rollback "$REC"
chk "rollback rc 0" bash -c "[ $RC = 0 ] && grep -q '완료: 되돌렸습니다' '$X/out'"
chk "소유·모드·ACL·site.env·smb.conf·SFTPGo 가 apply 전과 같다(해시)" bash -c "[ \"\$(cd '$X' && { cat etc/tst/site.env srv/tst/samba/smb.conf sftpgo/*.json; for m in alice bob; do stat -c '%u %g %a' '$U'/\$m; getfacl -p '$U'/\$m; done; } | md5sum)\" = '$S0' ]"
tool '' rollback "$REC"; chk "rollback 재실행도 같은 상태(rc 0)" bash -c "[ $RC = 0 ] && [ \"\$(cd '$X' && { cat etc/tst/site.env srv/tst/samba/smb.conf sftpgo/*.json; for m in alice bob; do stat -c '%u %g %a' '$U'/\$m; getfacl -p '$U'/\$m; done; } | md5sum)\" = '$S0' ]"

echo "== 중간 실패(SFTPGo PUT 거부) → 멈춤 → rollback"
setup; S0=$(state); touch "$X/sftpgo/FAIL_bob"
tool $'users-lock\n' apply
chk "rc 1 · 되돌리기 명령 출력" bash -c "[ $RC = 1 ] && grep -q 'users-lock rollback' '$X/out'"
chk "bob 은 최상위도 바꾸지 않았다(SFTPGo 먼저 → 실패하면 그 회원 전에서 멈춤)" bash -c "[ \"\$(stat -c %u '$U/bob')\" = 2002 ]"
rm -f "$X/sftpgo/FAIL_bob"; tool '' rollback "$(RECS)"
chk "실패 뒤 rollback → 처음과 같다" bash -c "[ $RC = 0 ] && [ \"\$(cd '$X' && { cat etc/tst/site.env srv/tst/samba/smb.conf sftpgo/*.json; for m in alice bob; do stat -c '%u %g %a' '$U'/\$m; getfacl -p '$U'/\$m; done; } | md5sum)\" = '$S0' ]"

echo "== enforce"
setup; S0=$(state); tool '' enforce
chk "USERS_TOP_ROOT 없는 서버 → 건너뜀·무변화" bash -c "[ $RC = 0 ] && grep -q '건너뜀' '$X/out' && [ \"\$(cd '$X' && { cat etc/tst/site.env srv/tst/samba/smb.conf sftpgo/*.json; for m in alice bob; do stat -c '%u %g %a' '$U'/\$m; getfacl -p '$U'/\$m; done; } | md5sum)\" = '$S0' ]"
tool $'users-lock\n' apply >/dev/null; printf '%s\t2001 2001\n' "$U/alice" >> "$X/own.db"   # 이관 rsync 가 alice 최상위를 회원 소유로 되살린 상황
tool '' enforce
chk "USERS_TOP_ROOT=1 → 어긋난 alice 만 확인 없이 다시 잠금(기록 남김)" bash -c "[ $RC = 0 ] && [ \"\$(stat -c '%u %g' '$U/alice')\" = '0 3000' ] && grep -q '\[1/1\] alice' '$X/out' && [ \$(ls -d '$X'/var/lib/tst/users-lock/*/ | wc -l) = 2 ]"
touch "$X/sftpgo/DOWN"; printf '%s\t2001 2001\n' "$U/bob" >> "$X/own.db"; tool '' enforce
chk "enforce: SFTPGo 가 꺼져 있어도 최상위는 잠그고 경고" bash -c "[ $RC = 0 ] && grep -q 'SFTPGo API 에 닿지 않아' '$X/out' && [ \"\$(stat -c %u '$U/bob')\" = 0 ]"

echo "== user-add · storage-provision 패치"
export UA="$SCR/tst-user-add" SP="$SCR/tst-member-storage-provision" T
sed -n "/^if grep -qx 'USERS_TOP_ROOT=1'/,/^fi\$/p" "$UA" | sed "s#/etc/tst/site.env#$X/site.ua#" > "$T/ua.sh"
chk "user-add 블록 추출(최상위 root · 하위만 회원)" bash -c "grep -q 'chown -h \"root:\$AI_GROUP\" \"\$USER_ROOT\"' '$T/ua.sh' && grep -q 'mindepth 1' '$T/ua.sh'"
uadd(){ : > "$X/own.db"; rm -rf "$T/ur"; mkdir -p "$T/ur/workspace"; ( USERNAME=alice AI_GROUP=tst USER_ROOT="$T/ur"; source "$T/ua.sh" ); }
echo USERS_TOP_ROOT=1 > "$X/site.ua"; uadd
chk "USERS_TOP_ROOT=1: 최상위 root:tst · workspace alice" bash -c "grep -qP '^$T/ur\t0 3000$' '$X/own.db' && grep -qP '^$T/ur/workspace\t2001 3000$' '$X/own.db'"
: > "$X/site.ua"; uadd
chk "키 없음(기존 서버): 예전대로 최상위도 회원" grep -qP "^$T/ur\t2001 3000$" "$X/own.db"
hs(){ ( eval "$(grep -E '^HOME_SUB=' "$SP" | sed "s#/etc/tst/site.env#$1#")"; echo "/srv/users/alice$HOME_SUB" ); }
echo USERS_TOP_ROOT=1 > "$X/site.sp"; : > "$X/site.sp0"
chk "storage-provision: 키 1 → SFTPGo 홈 workspace · 없음 → 예전" bash -c "[ \"\$($(declare -f hs); hs '$X/site.sp')\" = /srv/users/alice/workspace ] && [ \"\$($(declare -f hs); hs '$X/site.sp0')\" = /srv/users/alice ] && grep -q 'home \"/srv/users/\$USERNAME\$HOME_SUB\"' '$SP'"

echo "== 20 단계(신규 설치 표시·교정 호출) · 56 단계(Samba)"
STG="$H/kit/stages/20-deploy.sh"; L=$(grep -n 'USERS_TOP_ROOT=1.*>> "\$SITE_ENV"' "$STG" | cut -d: -f1)
chk "20: 표시 줄이 폴더 생성(install -d … users) 앞에 있다" bash -c "[ -n '$L' ] && [ '$L' -lt \$(grep -n '^install -d -o root -g \"\$PFX\" -m 2755 \"\$S\" \"\$S/users\"' '$STG' | cut -d: -f1) ]"
run20(){ ( S=$1 SITE_ENV=$2; eval "$(sed -n "${L}p" "$STG")" ) >/dev/null; }
: > "$T/s1.env"; run20 "$T/nosuch" "$T/s1.env"; run20 "$T/nosuch" "$T/s1.env"
chk "20: 신규 설치(users 없음) → USERS_TOP_ROOT=1 한 번만" bash -c "[ \$(grep -c '^USERS_TOP_ROOT=1$' '$T/s1.env') = 1 ]"
mkdir -p "$T/old/users"; : > "$T/s2.env"; run20 "$T/old" "$T/s2.env"
chk "20: 기존 서버(users 있음) → 표시하지 않음" bash -c "[ ! -s '$T/s2.env' ]"
chk "20: users-lock enforce 를 접근 정책 적용 앞에서 부른다" bash -c "[ \$(grep -n 'users-lock\" enforce' '$STG' | cut -d: -f1) -lt \$(grep -n 'access\" apply --all' '$STG' | cut -d: -f1) ]"
SL=$(grep -n "USERS_TOP_ROOT=1.*smb.conf" "$H/kit/stages/56-smb.sh" | cut -d: -f1)
smb56(){ cp "$X/srv/tst/samba/smb.conf" "$T/smb.t"; ( PFX=tst SB=$T; eval "$(sed -n "${SL}p" "$H/kit/stages/56-smb.sh" | sed "s#/etc/\$PFX/site.env#$1#; s#\$SB/smb.conf#$T/smb.t#")" ); }
setup; echo USERS_TOP_ROOT=1 > "$T/f1"; : > "$T/f0"
smb56 "$T/f1"; chk "56: 키 1 → [homes] path workspace" grep -qx '    path = /srv/tst/users/%S/workspace' "$T/smb.t"
smb56 "$T/f0"; chk "56: 키 없음 → 그대로" grep -qx '    path = /srv/tst/users/%S' "$T/smb.t"

echo "== doctor 검사"
DOC="$T/r/host/sbin/tst-doctor"
sed -n '/^# >>> users-top/,/^# <<< users-top/p' "$DOC" > "$T/doc.sh"
chk "doctor 에 블록이 있다" grep -q 'users-lock' "$T/doc.sh"
dr(){ ( pass(){ echo "PASS $*"; }; wrn(){ echo "WARN $*"; }; PFX=tst; USERS_TOP_ROOT=$1; DOCTOR_USERS=$T/du; DOCTOR_ROOT_UID=$2; source "$T/doc.sh" ); }
rm -rf "$T/du"; mkdir -p "$T/du/a/workspace" "$T/du/b/workspace"; touch "$T/du/a/stray"
chk "키 1·전부 root 소유(시험에선 내 uid) → 통과 + 최상위 파일 1개 경고" bash -c "out=\$($(declare -f dr); dr 1 $(id -u)); grep -q 'PASS 회원 폴더 최상위 root 소유(2개)' <<<\"\$out\" && grep -q 'WARN 회원 폴더 최상위에 회원 파일·폴더 1개' <<<\"\$out\""
chk "키 1·root 소유 아님 → enforce 안내 경고" bash -c "$(declare -f dr); dr 1 0 | grep -q 'WARN 회원 폴더 최상위 2개가 root 소유가 아닙니다.*users-lock enforce'"
chk "키 없음·회원 소유 → plan 안내 경고(최상위 파일 경고는 없음)" bash -c "out=\$($(declare -f dr); dr '' 0); grep -q 'WARN 회원 폴더 최상위 2/2개가 회원 소유.*users-lock plan' <<<\"\$out\" && ! grep -q '회원 파일·폴더' <<<\"\$out\""
finish
