#!/usr/bin/env bash
# <접두어>-uid-move plan(1.9.0) 시험(apply·rollback 은 uid_move_apply_test.sh) — 임시 passwd·폴더 픽스처로 읽기 전용 계획만 확인한다. uid 는 현재 사용자의 uid 를 «1000 대신» 쓴다(UIDMOVE_UID). 운영 경로·chown 없음.
# 실행: bash kit/tests/uid_move_test.sh
set -uo pipefail
source "$(dirname "$0")/admin_fake_lib.sh"
build_render "$T/r"; TOOL="$T/r/host/sbin/tst-uid-move"; MY=$(id -u); MYG=$(id -g); NEWEXP=$(( MY == 1001 ? 1003 : 1001 ))   # 새 uid 후보: 1001(현재 uid 와 1002 가 아니면 — GitHub 러너는 uid 1001)
chk "도구 문법" python3 -m py_compile "$TOOL"
X="$T/x"; mkdir -p "$X/etc/tst" "$X/srv/tst/users" "$X/srv/tst/shared" "$X/home" "$X/proc" "$X/bin"
printf 'root:x:0:0::/root:/bin/sh\nadm:x:1002:1002::/home/adm:/bin/sh\n' > "$X/passwd"; : > "$X/group"; printf 'UID_MIN 1000\nUID_MAX 60000\n' > "$X/login.defs"
echo "ADMIN_USER=adm" > "$X/etc/tst/site.env"
printf '#!/bin/bash\necho running\n' > "$X/bin/docker"; chmod +x "$X/bin/docker"
export UIDMOVE_UID="$MY" UIDMOVE_PASSWD="$X/passwd" UIDMOVE_GROUP="$X/group" UIDMOVE_LOGIN_DEFS="$X/login.defs" UIDMOVE_ROOT="$X" UIDMOVE_PROC="$X/proc" UIDMOVE_DOCKER="$X/bin/docker" UIDMOVE_NOROOT=1
tool(){ python3 "$TOOL" "$@" > "$X/out" 2>&1; RC=$?; }
js_(){ python3 -c "import json; d=json.load(open('$X/out')); print($1)"; }
setown(){ printf 'root:x:0:0::/root:/bin/sh\nadm:x:1002:1002::/home/adm:/bin/sh\n%s' "$1" > "$X/passwd"; }

echo "== 대상 판정 4경우"
tool plan --json; chk "uid 비어 있음 → none·rc 0" bash -c "[ $RC = 0 ] && [ \"\$(python3 -c \"import json;d=json.load(open('$X/out'));print(d['owner_kind'],d['action'])\")\" = 'none none' ]"
setown "adm2:x:$MY:$MY::/home/adm2:/bin/sh\n"; sed -i 's/^adm:x:1002/adm:x:1002/' "$X/passwd"; echo "ADMIN_USER=adm2" > "$X/etc/tst/site.env"; tool plan --json
chk "관리자 계정 → admin" bash -c "[ \"\$(python3 -c \"import json;print(json.load(open('$X/out'))['owner_kind'])\")\" = admin ]"
echo "ADMIN_USER=adm" > "$X/etc/tst/site.env"; setown "tst-files:x:$MY:$MY::/:/usr/sbin/nologin\n"; tool plan --json
chk "서비스 계정 tst-files → service" bash -c "[ \"\$(python3 -c \"import json;print(json.load(open('$X/out'))['owner_kind'])\")\" = service ]"
setown "stranger:x:$MY:$MY::/home/stranger:/bin/sh\n"; tool plan --json
chk "users 폴더 없는 계정 → other" bash -c "[ \"\$(python3 -c \"import json;print(json.load(open('$X/out'))['owner_kind'])\")\" = other ]"

echo "== 회원 계획(파일 수·새 uid·거부)"
setown "alice:x:$MY:$MYG::/home/alice:/bin/sh\n"; mkdir -p "$X/srv/tst/users/alice/workspace/sub" "$X/home/alice" "$X/srv/tst/shared/f"
touch "$X/srv/tst/users/alice/workspace/a" "$X/srv/tst/users/alice/workspace/sub/b" "$X/home/alice/.bashrc" "$X/srv/tst/shared/f/up"
mkdir "$X/proc/101" "$X/proc/102"; printf 'Name:\tx\nUid:\t%s\t%s\t%s\t%s\n' "$MY" "$MY" "$MY" "$MY" > "$X/proc/101/status"; printf 'Uid:\t0\t0\t0\t0\n' > "$X/proc/102/status"
SUM0=$(find "$X" -type f -printf '%p %m %u\n' | sort | md5sum)
tool plan --json
chk "대상=alice · action=plan" bash -c "[ \"\$(python3 -c \"import json;d=json.load(open('$X/out'));print(d['target'],d['action'])\")\" = 'alice plan' ]"
chk "users 트리 항목 수(users/alice·workspace·sub·a·b) = 5" bash -c "[ \"\$(python3 -c \"import json;print(json.load(open('$X/out'))['files']['users'])\")\" = 5 ]"
chk "home 트리 = 2(alice 폴더·.bashrc) · nvme 폴더 없음 = null" bash -c "[ \"\$(python3 -c \"import json;d=json.load(open('$X/out'))['files'];print(d['home'],d['nvme'])\")\" = '2 None' ]"
chk "shared 의 uid 파일은 따로 센다(바꾸지 않음) = 3(shared·f·up)" bash -c "[ \"\$(python3 -c \"import json;print(json.load(open('$X/out'))['shared_files'])\")\" = 3 ]"
chk "새 uid 후보 = $NEWEXP(1000 아님·1002 는 사용 중)" bash -c "[ \"\$(python3 -c \"import json;print(json.load(open('$X/out'))['new_uid'])\")\" = $NEWEXP ]"
chk "호스트 프로세스 1개 · 컨테이너 running" bash -c "[ \"\$(python3 -c \"import json;d=json.load(open('$X/out'));print(d['host_processes'],d['container'])\")\" = '1 running' ]"
tool plan alice; chk "사람용 출력에 대상·후보·apply 안내 문구" bash -c "grep -q '대상 회원: alice' '$X/out' && grep -q '새 uid·gid 후보: $NEWEXP' '$X/out' && grep -q 'uid-move apply alice' '$X/out'"
tool plan bob --json; chk "다른 ID → 대상 아님(rc 0·action none)" bash -c "[ $RC = 0 ] && grep -q '대상 아님' '$X/out'"
echo "== 읽기 전용 · 사용법"
chk "파일을 하나도 바꾸지 않았다(경로·모드·소유자 해시 동일)" bash -c "[ \"\$(find '$X' -type f -printf '%p %m %u\n' | sort | md5sum)\" = '$SUM0' ]"
chk "plan 은 기록 폴더를 만들지 않는다" bash -c "[ ! -e '$X/var/lib/tst/uid-move' ]"
tool apply; chk "apply 회원 ID 없음 → rc 2" bash -c "[ $RC = 2 ]"
tool; chk "인자 없음 → 사용법 rc 2" bash -c "[ $RC = 2 ]"
tool plan 'Bad;ID'; chk "이상한 ID → rc 2" bash -c "[ $RC = 2 ]"
unset UIDMOVE_NOROOT; [ "$(id -u)" = 0 ] || { tool plan; chk "root 아니면 거부 rc 2" bash -c "[ $RC = 2 ]"; }
finish
