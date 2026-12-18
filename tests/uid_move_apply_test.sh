#!/usr/bin/env bash
# <접두어>-uid-move apply·rollback(1.9.1) 시험 — 가짜 root(임시 폴더) + 가짜 usermod·groupmod·useradd·userdel(임시 passwd·group 을 고침)·docker(상태 파일)·dev-container-create·access.
# 소유 변경은 UIDMOVE_FAKE_CHOWN 으로 «경로 uid gid» 를 기록만 한다(root 없이). 현재 사용자의 uid 를 «1000 대신» 쓴다(UIDMOVE_UID). 운영 경로·실제 chown 없음.
# 실행: bash kit/tests/uid_move_apply_test.sh
set -uo pipefail
source "$(dirname "$0")/admin_fake_lib.sh"
build_render "$T/r"; TOOL="$T/r/host/sbin/tst-uid-move"; MY=$(id -u); MYG=$(id -g)
chk "도구 문법(python3 -I 컴파일)" python3 -I -c "import sys; compile(open(sys.argv[1]).read(), sys.argv[1], 'exec')" "$TOOL"
export X="$T/x"; B="$T/bin"; mkdir -p "$B"
NEWEXP=$(( MY == 1001 ? 1003 : 1001 ))   # 새 uid 후보: 1001(현재 uid 와 1002 가 아니면)
NEWGEXP=$(( MYG == MY ? NEWEXP : MYG ))   # 도구 규칙: gid 가 옛 uid 와 같은 항목은 gid 도 새 값으로(러너처럼 uid=gid=1001 인 경우), 아니면 gid 는 그대로
echo "환경: uid=$MY gid=$MYG 새uid=$NEWEXP 새gid기대=$NEWGEXP"
stub(){ printf '#!/bin/bash\n%s\n' "$2" > "$B/$1"; chmod +x "$B/$1"; }
# 가짜 계정 도구: 임시 passwd·group 을 고친다(실패 주입: FAKE_USERMOD_FAIL)
stub usermod 'echo "usermod $*" >> "$X/calls"; [ -n "${FAKE_USERMOD_FAIL:-}" ] && { echo "usermod: user is currently used by process 1" >&2; exit 8; }
[ "$1" = -u ] || exit 2; awk -F: -v OFS=: -v n="$3" -v u="$2" "\$1==n{\$3=u}1" "$X/passwd" > "$X/p.new" && mv "$X/p.new" "$X/passwd"'
stub groupmod 'echo "groupmod $*" >> "$X/calls"; [ "$1" = -g ] || exit 2; old=$(awk -F: -v n="$3" "\$1==n{print \$3}" "$X/group")
awk -F: -v OFS=: -v n="$3" -v g="$2" "\$1==n{\$3=g}1" "$X/group" > "$X/g.new" && mv "$X/g.new" "$X/group"
awk -F: -v OFS=: -v o="$old" -v g="$2" "\$4==o{\$4=g}1" "$X/passwd" > "$X/p.new" && mv "$X/p.new" "$X/passwd"'
stub useradd 'echo "useradd $*" >> "$X/calls"; printf "%s:x:%s:65534::/:/usr/sbin/nologin\n" "${@: -1}" "$2" >> "$X/passwd"'
stub net 'echo "net $*" >> "$X/calls"; [ -z "${FAKE_NET_FAIL:-}" ]'
stub userdel 'echo "userdel $*" >> "$X/calls"; grep -v "^$1:" "$X/passwd" > "$X/p.new"; mv "$X/p.new" "$X/passwd"'
# 가짜 docker: 컨테이너 상태는 $X/ctr(running|exited|created, 없으면 «없음»). stop 은 컨테이너 안 프로세스(proc/201)를 없앤다
cat > "$B/docker" <<EOS
#!/bin/bash
echo "docker \$*" >> "$X/calls"; S="$X/ctr"
case "\$1" in
  inspect) [ -s "\$S" ] && cat "\$S" || exit 1;;
  stop) echo exited > "\$S"; rm -rf "$X/proc/201"; [ -n "\${FAKE_STOP_HOSTPROC:-}" ] && { mkdir -p "$X/proc/301"; printf "Uid:\\t%s\\t%s\\n" "$MY" "$MY" > "$X/proc/301/status"; };;
  start) [ -s "\$S" ] || exit 1; echo "\${FAKE_START_STATE:-running}" > "\$S";;
  rm) rm -f "\$S";;
  exec) [ -n "\${FAKE_TMUX:-}" ] && echo main;;
esac
exit 0
EOS
chmod +x "$B/docker"
export PATH="$B:$PATH"

setup(){
  rm -rf "$X"; mkdir -p "$X/etc/tst" "$X/srv/tst/users/alice/workspace/sub" "$X/srv/tst/shared/f" "$X/home/alice" "$X/proc/201" "$X/var/spool/cron/crontabs" "$X/opt/tst/scripts" "$X/usr/local/sbin" "$X/var/lib/tst"
  printf 'root:x:0:0::/root:/bin/sh\nadm:x:1002:1002::/home/adm:/bin/sh\nalice:x:%s:%s::/home/alice:/bin/sh\n' "$MY" "$MY" > "$X/passwd"
  printf 'root:x:0:\nadm:x:1002:\nalice:x:%s:\ntst:x:3000:alice\n' "$MY" > "$X/group"
  printf 'UID_MIN 1000\nUID_MAX 60000\n' > "$X/login.defs"; echo "ADMIN_USER=adm" > "$X/etc/tst/site.env"
  touch "$X/srv/tst/users/alice/workspace/a" "$X/srv/tst/users/alice/workspace/sub/b" "$X/home/alice/.bashrc" "$X/srv/tst/shared/f/up" "$X/var/spool/cron/crontabs/alice"
  ln -s workspace/a "$X/srv/tst/users/alice/link"   # 링크 자체도 목록에 든다(lchown)
  printf 'Uid:\t%s\t%s\t%s\t%s\n' "$MY" "$MY" "$MY" "$MY" > "$X/proc/201/status"; echo '0::/system.slice/docker-abc.scope' > "$X/proc/201/cgroup"
  mkdir -p "$X/proc/202"; printf 'Uid:\t%s\t%s\t%s\t%s\n' "$MY" "$MY" "$MY" "$MY" > "$X/proc/202/status"; echo '0::/system.slice/docker-sftpgo.scope' > "$X/proc/202/cgroup"   # sftpgo 컨테이너(이미지 uid 1000) — 멈추지 않고 남는다
  echo running > "$X/ctr"
  printf '#!/bin/bash\necho "create $*" >> "%s/calls"; [ -n "${FAKE_CREATE_FAIL:-}" ] && { echo "ERROR: creation failed" >&2; exit 1; }; echo created > "%s/ctr"\n' "$X" "$X" > "$X/opt/tst/scripts/tst-dev-container-create"
  printf '#!/bin/bash\necho "access $*" >> "%s/calls"\n' "$X" > "$X/usr/local/sbin/tst-access"
  chmod +x "$X/opt/tst/scripts/tst-dev-container-create" "$X/usr/local/sbin/tst-access"
  : > "$X/calls"; : > "$X/chown.db"
}
export UIDMOVE_UID="$MY" UIDMOVE_PASSWD="$T/x/passwd" UIDMOVE_GROUP="$T/x/group" UIDMOVE_LOGIN_DEFS="$T/x/login.defs" UIDMOVE_ROOT="$T/x" UIDMOVE_PROC="$T/x/proc" \
  UIDMOVE_DOCKER="$B/docker" UIDMOVE_NOROOT=1 UIDMOVE_START_WAIT=0 UIDMOVE_FAKE_CHOWN="$T/x/chown.db" TST_MAINT_LOCK="$T/maint.lock"
tool(){ local inp=$1; shift; printf '%s' "$inp" | python3 "$TOOL" "$@" > "$X/out" 2>&1; RC=$?; }
acct(){ md5sum < "$X/passwd"; md5sum < "$X/group"; }
# chown 기록의 «경로별 마지막 값» 이 기대값인지: last_is <uid> <gid> <경로…>
last_is(){ local u=$1 g=$2 p; shift 2; for p in "$@"; do [ "$(awk -F'\t' -v p="$p" '$1==p{v=$2" "$3} END{print v}' "$X/chown.db")" = "$u $g" ] || { echo "  (불일치: $p)"; return 1; }; done; }
RECS(){ ls -d "$X"/var/lib/tst/uid-move/*/ 2>/dev/null; }

echo "== 사전 거부·확인(아무것도 바뀌지 않아야 함)"
setup; A0=$(acct)
tool $'bob\n' apply alice
chk "회원 ID 재입력 불일치 → rc 2" [ "$RC" = 2 ]
chk "불일치: 계정·컨테이너·소유·기록 무변화" bash -c "[ \"\$(md5sum < '$X/passwd'; md5sum < '$X/group')\" = '$A0' ] && [ \"\$(cat '$X/ctr')\" = running ] && [ ! -s '$X/chown.db' ] && [ -z \"\$(ls '$X/var/lib/tst/uid-move' 2>/dev/null)\" ]"
chk "불일치: 계획을 먼저 보여 줬다(대상·후보)" bash -c "grep -q '대상 회원: alice' '$X/out' && grep -q '새 uid·gid 후보: $NEWEXP' '$X/out' && grep -q '다시 입력하세요' '$X/out'"
chk "백업 기록이 없으면 경고" grep -q '백업 기록이 없습니다' "$X/out"
tool '' apply alice; chk "입력 없음(EOF) → rc 2 · 무변화" bash -c "[ $RC = 2 ] && ! grep -q usermod '$X/calls'"
mkdir "$X/proc/301"; printf 'Uid:\t%s\t%s\t%s\t%s\n' "$MY" "$MY" "$MY" "$MY" > "$X/proc/301/status"; echo '0::/user.slice/user-1.slice' > "$X/proc/301/cgroup"
tool $'alice\n' apply alice; chk "컨테이너 밖 프로세스(SSH·rootless) → rc 2 · 확인 전에 거부" bash -c "[ $RC = 2 ] && grep -q '컨테이너 밖' '$X/out' && ! grep -q '다시 입력하세요' '$X/out' && ! grep -q 'docker stop' '$X/calls'"
rm -rf "$X/proc/301"
FAKE_TMUX=1 tool $'alice\n' apply alice; chk "tmux 작업 중 → rc 2" bash -c "[ $RC = 2 ] && grep -q 'tmux 세션' '$X/out' && ! grep -q 'docker stop' '$X/calls'"
tool $'alice\n' apply alice --uid 1002; chk "--uid 사용 중(1002) → rc 2" bash -c "[ $RC = 2 ] && grep -q '쓸 수 없습니다' '$X/out'"
tool $'alice\n' apply alice --uid 999; chk "--uid 범위 밖(999) → rc 2" [ "$RC" = 2 ]
tool $'adm\n' apply adm; chk "uid 주인이 아닌 회원 → rc 2" bash -c "[ $RC = 2 ] && grep -q '대상 아님' '$X/out'"
tool '' apply alice --json; chk "apply --json 은 사용법 오류 rc 2" [ "$RC" = 2 ]
chk "여기까지 계정 무변화" bash -c "[ \"\$(md5sum < '$X/passwd'; md5sum < '$X/group')\" = '$A0' ]"
flock "$T/maint.lock" sleep 3 & sleep 0.3
tool $'alice\n' apply alice; chk "다른 정비 작업 중 → rc 75 · 무변화" bash -c "[ $RC = 75 ] && ! grep -q 'docker stop' '$X/calls'"
wait

echo "== apply 성공"
setup; A0=$(acct)
tool $'alice\n' apply alice
chk "rc 0 · 완료 문구" bash -c "[ $RC = 0 ] && grep -q '완료: alice uid $MY → $NEWEXP' '$X/out'"
REC=$(RECS); chk "기록 폴더 1개(meta.json·files.jsonl)" bash -c "[ \$(echo '$REC' | wc -w) = 1 ] && [ -f '${REC}meta.json' ] && [ -f '${REC}files.jsonl' ]"
chk "기록 폴더는 0700" bash -c "[ \$(stat -c %a '$REC') = 700 ]"
chk "passwd: alice uid·gid → $NEWEXP · uid $MY 은 tst-files 로 선점" bash -c "grep -q '^alice:x:$NEWEXP:$NEWEXP:' '$X/passwd' && grep -q '^tst-files:x:$MY:' '$X/passwd' && grep -q '^alice:x:$NEWEXP:' '$X/group'"
U=$X/srv/tst/users/alice; H=$X/home/alice
chk "목록 = users 6(폴더·workspace·sub·a·b·link) + home 2 + crontab 1 = 9" bash -c "[ \$(wc -l < '${REC}files.jsonl') = 9 ]"
chk "목록의 모든 항목 → uid $NEWEXP(링크 자체 포함, gid 는 $NEWGEXP — 원래 $MYG, 옛 uid 와 같으면 새 값)" last_is "$NEWEXP" "$NEWGEXP" "$U" "$U/workspace" "$U/workspace/sub" "$U/workspace/a" "$U/workspace/sub/b" "$U/link" "$H" "$H/.bashrc" "$X/var/spool/cron/crontabs/alice"
chk "shared 의 uid 파일은 건드리지 않음(개수만 출력)" bash -c "! grep -q '/shared' '$X/chown.db' && grep -q '공용(shared)의 uid $MY 파일 3개는 바꾸지 않았습니다' '$X/out'"
chk "순서: docker stop → usermod → groupmod → useradd → access → rm → create → start" bash -c "grep -oE '^(docker stop|usermod|groupmod|useradd|access|docker rm|create|docker start)' '$X/calls' | tr '\n' ',' | grep -qx 'docker stop,usermod,groupmod,useradd,access,docker rm,create,docker start,'"
chk "개발환경은 다시 실행 중" bash -c "[ \"\$(cat '$X/ctr')\" = running ]"
chk "sftpgo 컨테이너 안 같은 uid 프로세스가 남아 있어도 진행 · sftpgo 는 멈추지 않음" bash -c "[ -d '$X/proc/202' ] && ! grep -q 'docker stop sftpgo' '$X/calls' && [ \$(grep -c '^docker stop' '$X/calls') = 1 ]"
chk "meta: done·단계 기록" python3 -c "import json,sys; m=json.load(open('${REC}meta.json')); sys.exit(0 if m.get('done') and m['steps']==['stopped','listed','usermod','groupmod','chown','files-account','access','container'] and m['files_account_created'] else 1)"
tool '' plan --json; chk "apply 뒤 plan: uid $MY 은 서비스 계정(할 일 없음)" bash -c "grep -q '\"owner_kind\": \"service\"' '$X/out'"

echo "== rollback"
tool $'bob\n' rollback "$REC"; chk "rollback ID 불일치 → rc 2 · 무변화" bash -c "[ $RC = 2 ] && grep -q '^alice:x:$NEWEXP:' '$X/passwd'"
tool $'alice\n' rollback "$T"; chk "기록 폴더 밖 경로 → rc 2" [ "$RC" = 2 ]
tool $'alice\n' rollback "$REC"
chk "rollback rc 0" [ "$RC" = 0 ]
chk "passwd·group 이 apply 전과 바이트 단위로 같다(tst-files 제거 포함)" bash -c "[ \"\$(md5sum < '$X/passwd'; md5sum < '$X/group')\" = '$A0' ]"
chk "목록의 모든 항목 → 원래 소유($MY:$MYG)" last_is "$MY" "$MYG" "$U" "$U/workspace" "$U/workspace/sub" "$U/workspace/a" "$U/workspace/sub/b" "$U/link" "$H" "$H/.bashrc" "$X/var/spool/cron/crontabs/alice"
chk "개발환경 재생성·실행 중" bash -c "[ \"\$(cat '$X/ctr')\" = running ] && [ \$(grep -c '^create' '$X/calls') = 2 ]"
chk "meta: rolled_back" grep -q rolled_back "${REC}meta.json"
tool $'alice\n' rollback "$REC"; chk "rollback 재실행도 안전(rc 0 · 계정 그대로)" bash -c "[ $RC = 0 ] && [ \"\$(md5sum < '$X/passwd'; md5sum < '$X/group')\" = '$A0' ]"

echo "== 중간 실패(usermod 거부) → 멈춤 → rollback"
setup; A0=$(acct)
FAKE_USERMOD_FAIL=1 tool $'alice\n' apply alice
chk "rc 1 · 되돌리기 명령 출력 · 지금까지 단계" bash -c "[ $RC = 1 ] && grep -q 'uid-move rollback' '$X/out' && grep -q 'stopped, listed' '$X/out'"
chk "계정 무변화(usermod 실패)" bash -c "[ \"\$(md5sum < '$X/passwd'; md5sum < '$X/group')\" = '$A0' ]"
REC=$(RECS); tool $'alice\n' rollback "$REC"
chk "실패 뒤 rollback rc 0 · 개발환경 다시 실행" bash -c "[ $RC = 0 ] && [ \"\$(cat '$X/ctr')\" = running ] && [ \"\$(md5sum < '$X/passwd'; md5sum < '$X/group')\" = '$A0' ]"

echo "== restarting 컨테이너도 정지 · 정지 뒤 컨테이너 밖 프로세스가 생기면 중단"
setup; echo restarting > "$X/ctr"; tool $'alice\n' apply alice
chk "restarting → docker stop 호출 · 완료 · 다시 시작" bash -c "[ $RC = 0 ] && grep -q '^docker stop dev-alice' '$X/calls' && grep -q '이전 상태 restarting' '$X/out' && grep -q '^docker start dev-alice' '$X/calls'"
setup; A0=$(acct)
# 정지 직후 컨테이너 밖 프로세스가 생기는 경우(정지 사이 SSH 로그인 등): 가짜 docker stop 이 FAKE_STOP_HOSTPROC 이면 호스트 프로세스를 하나 만든다
FAKE_STOP_HOSTPROC=1 tool $'alice\n' apply alice
chk "정지 뒤 컨테이너 밖 프로세스 → rc 1 · 계정 무변화 · 개발환경 다시 시작" bash -c "[ $RC = 1 ] && grep -q '컨테이너 밖에 uid' '$X/out' && [ \"\$(md5sum < '$X/passwd'; md5sum < '$X/group')\" = '$A0' ] && [ \"\$(cat '$X/ctr')\" = running ]"
rm -rf "$X/proc/301"

echo "== rollback: 개발환경 재생성 실패(Golden 의 uid 1000) — 경고·안내, 호스트 복원은 유지"
for mode in create restarting; do
  setup; A0=$(acct); tool $'alice\n' apply alice; REC=$(RECS)
  if [ $mode = create ]; then FAKE_CREATE_FAIL=1 tool $'alice\n' rollback "$REC"; else FAKE_START_STATE=restarting tool $'alice\n' rollback "$REC"; fi
  chk "[$mode] 시작할 때 Golden uid 경고 → rc 1 · «새 uid 로 다시 apply» 안내" bash -c "[ $RC = 1 ] && grep -q 'is not unique' '$X/out' && grep -q '개발환경 재생성 실패' '$X/out' && grep -q '새 uid 로 다시 apply' '$X/out'"
  chk "[$mode] 호스트 uid·group 복원은 유지(apply 전과 같음)" bash -c "[ \"\$(md5sum < '$X/passwd'; md5sum < '$X/group')\" = '$A0' ]"
  chk "[$mode] 파일 소유도 원래대로" last_is "$MY" "$MYG" "$X/srv/tst/users/alice" "$X/srv/tst/users/alice/workspace/a" "$X/home/alice/.bashrc"
  chk "[$mode] meta: 소유 복원 기록 · 재생성 실패 기록" python3 -c "import json,sys; m=json.load(open('${REC}meta.json')); sys.exit(0 if m.get('rolled_back') and m['rollback_owner_restored']['done']==9 and m['rollback_container'].startswith('failed') else 1)"
done

echo "== Samba idmap 캐시 비우기(usermod 직후, smb.conf 가 있을 때만)"
setup; tool $'alice\n' apply alice; REC=$(RECS); tool $'alice\n' rollback "$REC"
chk "smb.conf 없음 → apply·rollback 모두 net 호출 없음" bash -c "[ $RC = 0 ] && ! grep -q '^net ' '$X/calls' && ! grep -q samba '${REC}meta.json'"
setup; mkdir -p "$X/srv/tst/samba"; : > "$X/srv/tst/samba/smb.conf"; tool $'alice\n' apply alice; REC=$(RECS)
chk "apply: usermod 바로 뒤 net -s <smb.conf> cache flush · meta 기록" bash -c "[ $RC = 0 ] && grep -A1 '^usermod' '$X/calls' | grep -qx 'net -s $X/srv/tst/samba/smb.conf cache flush' && grep -q '\"samba_cache_flush\": \"ok\"' '${REC}meta.json' && grep -q '\"samba-cache\"' '${REC}meta.json'"
tool $'alice\n' rollback "$REC"
chk "rollback: 캐시 비움 호출(2번째) · meta 기록" bash -c "[ $RC = 0 ] && [ \$(grep -c '^net .* cache flush' '$X/calls') = 2 ] && grep -q '\"rollback_samba_cache_flush\": \"ok\"' '${REC}meta.json'"
setup; mkdir -p "$X/srv/tst/samba"; : > "$X/srv/tst/samba/smb.conf"; FAKE_NET_FAIL=1 tool $'alice\n' apply alice; REC=$(RECS)
chk "net 실패: apply 는 완료(rc 0) · 경고와 수동 명령 · meta failed" bash -c "[ $RC = 0 ] && grep -q '완료: alice' '$X/out' && grep -q 'sudo net -s .*cache flush' '$X/out' && grep -q '\"samba_cache_flush\": \"failed\"' '${REC}meta.json'"
FAKE_NET_FAIL=1 tool $'alice\n' rollback "$REC"
chk "net 실패: rollback 도 완료(rc 0) · 경고 · meta failed" bash -c "[ $RC = 0 ] && grep -q '완료: 되돌렸습니다' '$X/out' && grep -q 'Samba idmap 캐시를 비우지 못했습니다' '$X/out' && grep -q '\"rollback_samba_cache_flush\": \"failed\"' '${REC}meta.json'"

echo "== 소유 변경은 링크를 따라가지 않는다(중간 폴더 바꿔치기)"
mkdir -p "$T/fs/top/a/b" "$T/outside/b"; touch "$T/fs/top/a/b/f" "$T/outside/b/f"
chk "정상 경로는 lchown(자기 uid 로 — root 없이 가능)" python3 -I -c "
import importlib.machinery, os, sys; os.environ.pop('UIDMOVE_FAKE_CHOWN', None)
m = importlib.machinery.SourceFileLoader('um', sys.argv[1]).load_module(); sys.exit(0 if m.lchown_below(sys.argv[2], 'a/b/f', os.getuid(), os.getgid()) else 1)" "$TOOL" "$T/fs/top"
rm -rf "$T/fs/top/a"; ln -s "$T/outside" "$T/fs/top/a"
chk "중간 폴더가 링크면 OSError(바꾸지 않음) · chown_list 는 «건너뜀» 으로 센다" python3 -I -c "
import importlib.machinery, os, sys; os.environ.pop('UIDMOVE_FAKE_CHOWN', None)
m = importlib.machinery.SourceFileLoader('um', sys.argv[1]).load_module()
try: m.lchown_below(sys.argv[2], 'a/b/f', os.getuid(), os.getgid()); sys.exit(1)
except OSError: pass
sys.exit(0 if m.chown_list([{'t': sys.argv[2], 'r': 'a/b/f', 'u': 0, 'g': 0}], lambda r: (os.getuid(), os.getgid())) == (0, 0, 1) else 1)" "$TOOL" "$T/fs/top"
finish
