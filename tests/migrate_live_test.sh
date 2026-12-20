#!/usr/bin/env bash
# tools/devmaru-migrate-live 시험 — 가짜 ssh·rsync·docker·zstd·hostname·getent 등(PATH 앞에 둔다)과 임시 디렉터리로
# 계획·적용·검증 분기를 확인한다. 실제 네트워크·rsync·root 는 쓰지 않는다.  사용: bash tests/migrate_live_test.sh
set -u   # pipefail 을 쓰지 않는다: `cmd | grep -q`·`head -1 | grep -q` 에서 grep 이 먼저 끝나 SIGPIPE 로 간헐 실패(부하가 높을 때)
K=$(cd "$(dirname "$0")/.." && pwd)/tools/devmaru-migrate-live; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
pass=0; fail=0; chk(){ if eval "$2"; then pass=$((pass+1)); echo "  PASS $1"; else fail=$((fail+1)); echo "  FAIL $1"; fi; }
B=$T/bin; mkdir -p "$B" "$T/root" "$T/rhome" "$T/etc-old" "$T/etc-new" "$T/log"
export PATH="$B:$PATH" MIG_TEST=1 MIG_ROOT=$T/root CALLS=$T/calls FAKE_HOSTNAME=oldserver FAKE_REMOTE_HOSTNAME=newserver \
       FAKE_RHOME=$T/rhome FAKE_ETC=$T/etc-old FAKE_RETC=$T/etc-new MIG_CONF=$T/migrate.conf MIG_GROUPS=$T/groups.conf
: > "$CALLS"

# ── 가짜 명령
cat > "$B/ssh" <<'F'
#!/bin/bash
while [ $# -gt 0 ]; do case "$1" in -p|-i|-o) shift 2;; -*) shift;; *) break;; esac; done
shift; echo "ssh $*" >> "$CALLS"
cd "$FAKE_RHOME" && FAKE_HOSTNAME=$FAKE_REMOTE_HOSTNAME FAKE_ETC=$FAKE_RETC HOME=$FAKE_RHOME bash -c "$*"
F
cat > "$B/hostname" <<'F'
#!/bin/bash
echo "$FAKE_HOSTNAME"
F
cat > "$B/rsync" <<'F'
#!/bin/bash
echo "rsync $*" >> "$CALLS"; n=0; d=0; rc=0
[ -f "${FAKE_RS_TABLE:-/nonexistent}" ] && while read -r pat a b c; do case " $* " in *"$pat"*) n=$a; d=$b; rc=$c; break;; esac; done < "$FAKE_RS_TABLE"
case " $* " in *" --dry-run "*) echo "(DRY RUN)";; esac
echo "Number of regular files transferred: $n"; echo "Number of deleted files: $d"; echo "total size is 1  speedup is 1"; exit "$rc"
F
cat > "$B/getent" <<'F'
#!/bin/bash
f=$FAKE_ETC/$1; [ -f "$f" ] || exit 2
awk -F: -v k="$2" -v db="$1" '$1==k || (db!="shadow" && $3==k){print; f=1; exit} END{exit !f}' "$f"
F
cat > "$B/id" <<'F'
#!/bin/bash
if [ "$1" = -nG ]; then g=$(awk -F: -v u="$2" '$1==u{print $4}' "$FAKE_ETC/passwd"); { awk -F: -v g="$g" '$3==g{print $1}' "$FAKE_ETC/group"; awk -F: -v u="$2" '{n=split($4,m,","); for(i=1;i<=n;i++) if(m[i]==u) print $1}' "$FAKE_ETC/group"; } | paste -sd' '; else exec /usr/bin/id "$@"; fi
F
cat > "$B/useradd" <<'F'
#!/bin/bash
echo "useradd $*" >> "$CALLS"; while [ $# -gt 1 ]; do case "$1" in -u) u=$2; shift 2;; -g) g=$2; shift 2;; -d) d=$2; shift 2;; -s) s=$2; shift 2;; *) shift;; esac; done
echo "$1:x:$u:$g::$d:$s" >> "$FAKE_ETC/passwd"; echo "$1:!:1::::::" >> "$FAKE_ETC/shadow"
F
cat > "$B/groupadd" <<'F'
#!/bin/bash
echo "groupadd $*" >> "$CALLS"; echo "$3:x:$2:" >> "$FAKE_ETC/group"
F
cat > "$B/chpasswd" <<'F'
#!/bin/bash
IFS= read -r l; u=${l%%:*}; h=${l#*:}; echo "chpasswd $u" >> "$CALLS"
awk -F: -v u="$u" -v h="$h" 'BEGIN{OFS=":"} $1==u{$2=h} {print}' "$FAKE_ETC/shadow" > "$FAKE_ETC/shadow.n" && mv "$FAKE_ETC/shadow.n" "$FAKE_ETC/shadow"
F
cat > "$B/usermod" <<'F'
#!/bin/bash
echo "usermod $*" >> "$CALLS"; r=$2; s=${r%-*}; e=${r#*-}; f=subuid; [ "$1" = --add-subgids ] && f=subgid; echo "$3:$s:$((e-s+1))" >> "$MIG_ROOT/etc/$f"
F
cat > "$B/zstd" <<'F'
#!/bin/bash
for a in "$@"; do [ -f "$a" ] && exec cat "$a"; done; exec cat
F
cat > "$B/docker" <<'F'
#!/bin/bash
echo "docker $*" >> "$CALLS"; D=$FAKE_DOCKER
case "$1 $2" in
 "ps -q") if [ -n "${DOCKER_HOST:-}" ]; then cat "$D/rootless-ps" 2>/dev/null; else cat "$D/ps" 2>/dev/null; fi;;
 "ps --format") cat "$D/ps" 2>/dev/null;;
 "ps -a") cat "$D/ps-a";;
 "images --format") cut -f1 "$D/img-${FAKE_SIDE:-old}";;
 "image inspect")
   if [ "$3" = --format ]; then l=$(awk -F'\t' -v t="$5" '$1==t' "$D/img-${FAKE_SIDE:-old}"); [ -n "$l" ] || exit 1
     case "$4" in *Id*) echo "$l" | cut -f2;; *Size*) echo "$l" | cut -f3;; esac
   else cat "$D/image.json" 2>/dev/null || exit 1; fi;;
 "save "*) cat "$D/save.tar";;
 "load"*) cat > /dev/null; cp "$D/img-loaded" "$D/img-new";;
 "inspect --format") cat "$D/ct-$4.image";;
 "inspect "*) cat "$D/ct-$2.json" 2>/dev/null || exit 1;;
 "network ls") echo bridge; echo devmaru-service-net;;
esac
F
cat > "$B/pgrep" <<'F'
#!/bin/bash
[ -n "${FAKE_PGREP:-}" ] && { echo "$FAKE_PGREP"; exit 0; }; exit 1
F
cat > "$B/systemctl" <<'F'
#!/bin/bash
echo "systemctl $*" >> "$CALLS"; [ "$1" = list-units ] && [ -n "${FAKE_TIMERS:-}" ] && echo "$FAKE_TIMERS loaded active waiting x"; exit 0
F
cat > "$B/netplan" <<'F'
#!/bin/bash
echo "netplan $*" >> "$CALLS"; [ "$1" = try ] && [ -n "${TRY_FAIL:-}" ] && exit 1; [ "$1" = generate ] && [ -n "${GEN_FAIL:-}" ] && exit 1; exit 0
F
cat > "$B/arping" <<'F'
#!/bin/bash
echo "arping $*" >> "$CALLS"; [ "$1" = -D ] && [ -n "${BUSY:-}" ] && exit 1; exit 0
F
printf '#!/bin/bash\necho "2: enp1s0    inet 192.0.2.20/24 brd 192.0.2.255 scope global enp1s0"\n' > "$B/ip"
printf '#!/bin/bash\necho "systemd-run $*" >> "$CALLS"\n' > "$B/systemd-run"
chmod +x "$B"/*; export FAKE_DOCKER=$T/docker; mkdir -p "$FAKE_DOCKER"

# ── 설정·원본
cp "$K/migrate.conf.example" "$MIG_CONF"; sed -i "s#^LOG_DIR=.*#LOG_DIR=$T/log#" "$MIG_CONF"
cp "$K/migrate-groups.conf.example" "$MIG_GROUPS"
R=$T/root; mkdir -p $R/srv/devmaru/users/alice/tmp $R/srv/devmaru/shared $R/srv/devmaru/nvme/postgres/main $R/srv/devmaru/services/n8n $R/etc/devmaru $R/etc/ssh $R/var/lib/caddy/.local/share/caddy $R/root/devmaru-migrate-accounts
echo "caddy:x:982:" > $T/etc-old/group; echo "caddy:x:995:982::/var/lib/caddy:/usr/sbin/nologin" > $T/etc-old/passwd
echo "caddy:x:981:" > $T/etc-new/group; echo "caddy:x:999:981::/var/lib/caddy:/usr/sbin/nologin" > $T/etc-new/passwd
S="bash $K/mig-rsync.sh"; last(){ grep '^rsync' "$CALLS" | tail -1; }

echo "== mig-rsync: 기본·검증"
chk "list: 접두어 치환된 경로" 'out=$($S list); echo "$out" | grep -q "^users .*/srv/devmaru/users"'
chk "알 수 없는 그룹 거부" '! $S nosuch >/dev/null 2>&1'
chk "--bwlimit 숫자 아님 거부" '! $S users --bwlimit abc >/dev/null 2>&1'
chk "--subdir ../ 거부" '! $S users --subdir ../x >/dev/null 2>&1'
chk "--final 단독 거부" '! $S users --final --apply >/dev/null 2>&1'
chk "--stopped 단독 거부" '! $S users --stopped --apply >/dev/null 2>&1'
chk "stop 그룹 플래그 없는 apply 거부" '! $S db-postgres --apply >/dev/null 2>&1'
chk "--seed 는 live 그룹에 거부" '! $S users --seed --apply >/dev/null 2>&1'
chk "대상 hostname 이 다르면 중단" '! FAKE_REMOTE_HOSTNAME=wrong $S users >/dev/null 2>&1'
chk "신 서버에서 실행하면 중단" '! FAKE_HOSTNAME=newserver $S users >/dev/null 2>&1'
echo "== mig-rsync: 옵션 조립"
: > "$CALLS"; $S users >/dev/null 2>&1
chk "기본은 dry-run·필수 옵션" 'last | grep -q -- "--dry-run" && last | grep -q -- "-aHAXx --numeric-ids --partial --mkpath"'
chk "exclude 패턴이 글로브로 펼쳐지지 않는다" 'last | grep -qF -- "--exclude=/*/tmp/*"'
chk "수신은 sudo -n rsync·같은 경로" 'last | grep -qF -- "--rsync-path=sudo -n /usr/bin/rsync" && last | grep -qF "$R/srv/devmaru/users/ migrate@192.0.2.20:/srv/devmaru/users/"'
mkdir -p $R/opt/devmaru/compose $T/gl; touch "$T/gl/exclude=a.bak1"
chk "현재 폴더에 맞는 파일이 있어도 패턴 그대로(*.bak*)" '(cd $T/gl && $S opt-compose >/dev/null 2>&1); last | grep -qF -- "--exclude=*.bak*"'
$S users --apply --bwlimit 5000 >/dev/null 2>&1
chk "apply 는 dry-run 없음·bwlimit" '! last | grep -q -- "--dry-run" && last | grep -q -- "--bwlimit=5000"'
$S users --final --stopped --apply >/dev/null 2>&1; chk "live 최종: --delete-after" 'last | grep -q -- "--delete-after"'
$S db-postgres --seed --apply >/dev/null 2>&1; chk "stop 밑그림: 삭제·체크섬 없음" '! last | grep -q -- "--delete-after\|--checksum"'
$S db-postgres --final --stopped --apply >/dev/null 2>&1; chk "stop 최종 적용: --checksum·--delete-after" 'last | grep -q -- "--checksum" && last | grep -q -- "--delete-after"'
$S etc --final --stopped --apply >/dev/null 2>&1; chk "conf 최종: 삭제 없음" '! last | grep -q -- "--delete-after"'
chk "conf 그룹 groupmap=caddy → 구 982:신 981" 'last | grep -q -- "--groupmap=982:981"'
$S caddy-data --apply >/dev/null 2>&1; chk "usermap=caddy → 995:999" 'last | grep -q -- "--usermap=995:999" && last | grep -q -- "--groupmap=982:981"'
$S ssh-hostkeys --apply >/dev/null 2>&1; chk "include 그룹은 지정 이름만(--include 뒤 --exclude=*)" 'last | grep -qF -- "--include=ssh_host_*" && last | grep -qF -- "--exclude=*"'
chk "번호가 같으면 보정하지 않는다" 'cp $T/etc-old/group $T/g.bak; echo "caddy:x:981:" > $T/etc-old/group; $S etc >/dev/null 2>&1; r=$?; cp $T/g.bak $T/etc-old/group; [ $r = 0 ] && ! last | grep -q -- "--groupmap"'
chk "신 서버에 없는 그룹이면 중단" 'echo "x:x:1:" > $T/etc-new/group; ! $S etc >/dev/null 2>&1; r=$?; echo "caddy:x:981:" > $T/etc-new/group; [ $r = 0 ]'
chk "CLI --groupmap 구:신 그대로" '$S users --groupmap 1005:1006 >/dev/null 2>&1; last | grep -q -- "--groupmap=1005:1006"'
chk "없는 원본은 건너뜀(rc 0)" 'out=$($S letsencrypt 2>&1); echo "$out" | grep -q "건너뜀"'
chk "로그 파일 생성" 'ls $T/log/users-*.log >/dev/null 2>&1'
echo "/srv/devmaru/shared 0 0 24" > $T/rstab
chk "rc 24 는 그대로 돌려준다" 'FAKE_RS_TABLE=$T/rstab $S shared --apply >/dev/null 2>&1; [ $? = 24 ]'

echo "== mig-stopcheck"
SC="bash $K/mig-stopcheck.sh"
chk "모두 멈춤 → 통과" '$SC >/dev/null 2>&1'
chk "루트 도커 컨테이너 → 실패" 'echo abc > $FAKE_DOCKER/ps; ! $SC >/dev/null 2>&1; r=$?; rm $FAKE_DOCKER/ps; [ $r = 0 ]'
mkdir -p $R/run/user/1001; touch $R/run/user/1001/docker.sock
chk "루트리스 도커 컨테이너 → 실패(uid 표시)" 'echo x > $FAKE_DOCKER/rootless-ps; out=$($SC 2>&1); r=$?; rm $FAKE_DOCKER/rootless-ps; [ $r != 0 ] && echo "$out" | grep -q "루트리스 도커(uid 1001)"'
chk "호스트 프로세스(가드 스크립트 등) → 실패" '! FAKE_PGREP=$$ $SC >/dev/null 2>&1'
chk "postmaster.pid 남음 → 실패" 'touch $R/srv/devmaru/nvme/postgres/main/postmaster.pid; out=$($SC 2>&1); r=$?; rm $R/srv/devmaru/nvme/postgres/main/postmaster.pid; [ $r != 0 ] && echo "$out" | grep -q "db-postgres: postmaster.pid"'
chk "비어 있지 않은 SQLite WAL → 경고(통과는 유지)" 'echo w > $R/srv/devmaru/services/n8n/database.sqlite-wal; out=$($SC 2>&1); r=$?; rm $R/srv/devmaru/services/n8n/database.sqlite-wal; [ $r = 0 ] && echo "$out" | grep -q "WARN services"'
chk "켜진 타이머 → 경고" 'FAKE_TIMERS=devmaru-app-sync.timer $SC 2>&1 | grep -q "WARN 켜져 있는 타이머"'

echo "== mig-final"
F="bash $K/mig-final.sh"
: > "$CALLS"; chk "확인 문구가 다르면 중단·전송 없음" '! echo nope | $F apply >/dev/null 2>&1 && ! grep -q "^rsync" "$CALLS"'
echo abc > $FAKE_DOCKER/ps; : > "$CALLS"
chk "정지 확인 실패면 시작하지 않음" '! $F apply --yes >/dev/null 2>&1 && ! grep -q "^rsync" "$CALLS"'; rm $FAKE_DOCKER/ps
printf '/srv/devmaru/services 0 0 23\n' > $T/rstab; : > "$CALLS"
out=$(echo "최종 동기화 newserver" | FAKE_RS_TABLE=$T/rstab $F apply 2>&1); rc=$?
chk "apply: 실패 그룹이 있으면 rc≠0·목록" '[ $rc != 0 ] && echo "$out" | grep -q "문제 그룹: services"'
chk "apply: 그룹 순서 = 파일 순서(users 가 먼저, accounts 가 끝)" 'grep "^rsync" "$CALLS" | head -1 | grep -q /srv/devmaru/users && grep "^rsync" "$CALLS" | tail -1 | grep -q devmaru-migrate-accounts'
chk "apply: live 는 --delete-after, conf 는 삭제 없음" 'grep "^rsync.* $R/srv/devmaru/shared/" "$CALLS" | grep -q -- "--delete-after" && ! grep "^rsync.* $R/etc/devmaru/" "$CALLS" | grep -q -- "--delete-after"'
chk "apply: stop 은 --checksum" 'grep "^rsync.*/nvme/postgres/" "$CALLS" | grep -q -- "--checksum"'
chk "apply: 실패 뒤에도 끝까지 진행" 'echo "$out" | grep -q "^ssh-hostkeys"'
printf '/srv/devmaru/shared 7 2 0\n' > $T/rstab; : > "$CALLS"
out=$(FAKE_RS_TABLE=$T/rstab $F verify 2>&1); rc=$?
chk "verify: 전송·삭제가 있으면 불일치·rc 1" '[ $rc = 1 ] && echo "$out" | grep -E "^shared " | grep -q "불일치 *7 *2"'
chk "verify: 0·0 은 일치" 'echo "$out" | grep -E "^users " | grep -q "일치 *0 *0"'
chk "verify 는 항상 dry-run" '! grep "^rsync" "$CALLS" | grep -vq -- "--dry-run"'
chk "verify: stop 은 체크섬 비교" 'grep "^rsync.*/nvme/postgres/" "$CALLS" | grep -q -- "--checksum"'
: > "$CALLS"; $F verify --fast >/dev/null 2>&1; chk "verify --fast 는 체크섬 없음" '! grep -q -- "--checksum" "$CALLS"'
chk "모두 일치면 rc 0" '$F verify >/dev/null 2>&1'

echo "== mig-accounts"
A="bash $K/mig-accounts.sh"; export MIG_ACC_DIR=$T/acc; H1='$6$saltsalt$abcdefghijklmnopqrstuvwxyz0123456789ABCDEFGH'
cat >> $T/etc-old/passwd <<E
alice:x:1002:1002::/home/alice:/bin/bash
bob:x:1003:1003::/home/bob:/bin/bash
E
printf 'alice:x:1002:\nbob:x:1003:\nusers:x:100:alice,bob\n' >> $T/etc-old/group
printf 'alice:%s:1::::::\nbob:!:1::::::\n' "$H1" > $T/etc-old/shadow
mkdir -p $R/etc; echo "alice:200000:65536" > $R/etc/subuid; echo "alice:200000:65536" > $R/etc/subgid
out=$($A export 2>&1); rc=$?
chk "export rc 0·해시 비출력·지문 표시" '[ $rc = 0 ] && ! echo "$out" | grep -qF "$H1" && echo "$out" | grep -q "지문"'
chk "export 파일 권한 700/600" '[ "$(stat -c %a $MIG_ACC_DIR)" = 700 ] && [ "$(stat -c %a $MIG_ACC_DIR/hashes.txt)" = 600 ]'
chk "manifest 에 subuid·추가그룹" 'grep -q "^alice	1002	1002	alice	users	.*200000:65536" $MIG_ACC_DIR/manifest.tsv'
chk "신 서버에서 export 거부" '! FAKE_HOSTNAME=newserver $A export >/dev/null 2>&1'
printf 'users:x:100:\n' > $T/etc-new/group; : > $T/etc-new/passwd; : > $T/etc-new/shadow; : > $R/etc/subuid; : > $R/etc/subgid
export FAKE_ETC=$T/etc-new; : > "$CALLS"
out=$($A import 2>&1); rc=$?
chk "import 계획: 바꾸지 않음" '[ $rc = 0 ] && ! grep -q "useradd\|chpasswd" "$CALLS" && echo "$out" | grep -q "계정 생성 예정"'
out=$($A import --apply 2>&1); rc=$?
chk "import 적용: 같은 uid 로 생성·해시 지문 일치" '[ $rc = 0 ] && grep -q "^alice:x:1002:1002" $T/etc-new/passwd && echo "$out" | grep -q "OK alice: 지문 일치"'
chk "잠긴 계정은 해시 설정 안 함" '! grep -q "chpasswd bob" "$CALLS"'
chk "subuid 범위 같게 설정" 'grep -q "^alice:200000:65536" $R/etc/subuid'
chk "적용 출력에도 해시 없음" '! echo "$out" | grep -qF "$H1"'
chk "UID 불일치면 손대지 않고 실패" 'sed -i "s/^alice:x:1002/alice:x:1500/" $T/etc-new/passwd; ! $A import --apply >/dev/null 2>&1; r=$?; sed -i "s/^alice:x:1500/alice:x:1002/" $T/etc-new/passwd; [ $r = 0 ]'
chk "subuid 불일치면 실패" 'echo "alice:300000:65536" > $R/etc/subuid; ! $A import >/dev/null 2>&1'
chk "cleanup 이 폴더 삭제" '$A cleanup >/dev/null 2>&1 && [ ! -e $MIG_ACC_DIR ]'
export FAKE_ETC=$T/etc-old

echo "== mig-images"
I="bash $K/mig-images.sh"; CFG=1111111111111111111111111111111111111111111111111111111111111111
printf 'app:1\nsha256:abcdefabcdef\n' > $FAKE_DOCKER/ps-a
printf 'app:1\tsha256:%s\t1000\nold:9\tsha256:%s\t5\n' $CFG 9999999999999999999999999999999999999999999999999999999999999999 > $FAKE_DOCKER/img-old
mkdir -p $T/save; printf '[{"Config":"blobs/sha256/%s","RepoTags":["app:1"],"Layers":[]}]' $CFG > $T/save/manifest.json; tar -C $T/save -cf $FAKE_DOCKER/save.tar manifest.json
out=$($I plan 2>&1); chk "plan: 선택·제외·태그 없는 이미지 안내" 'echo "$out" | grep -q "app:1" && echo "$out" | grep -A3 "제외된" | grep -q "old:9" && echo "$out" | grep -q "태그 없는"'
: > "$CALLS"; $I send >/dev/null 2>&1; chk "send(--apply 없음)은 보내지 않음" '! grep -q "docker save" "$CALLS"'
out=$($I send --apply 2>&1); rc=$?; ARC=$(ls $T/rhome/devmaru-images-stage/*.tar.zst 2>/dev/null | head -1)
chk "send --apply: 신 서버 stage 에 archive·manifest·sha256, 해시 일치" '[ $rc = 0 ] && [ -f "$ARC" ] && [ -f "${ARC%.tar.zst}.manifest.tsv" ] && echo "$out" | grep -q "해시 일치"'
export FAKE_SIDE=new; : > $FAKE_DOCKER/img-new
chk "load(확인만): 적재하지 않음" '$I load "$ARC" >/dev/null 2>&1 && ! grep -q "docker load" "$CALLS"'
printf 'app:1\tsha256:%s\t1000\n' $CFG > $FAKE_DOCKER/img-loaded
chk "load --apply: ID 같으면 일치" 'out=$($I load "$ARC" --apply 2>&1); echo "$out" | grep -q "일치       app:1"'
printf 'app:1\tsha256:%s\t1000\n' 2222222222222222222222222222222222222222222222222222222222222222 > $FAKE_DOCKER/img-loaded
chk "신 엔진이 매니페스트 해시로 보여도 config 해시로 일치" 'out=$($I load "$ARC" --apply 2>&1); [ $? = 0 ] && echo "$out" | grep -q "일치(config) app:1"'
sed -i "s/sha256:$CFG/sha256:3333333333333333333333333333333333333333333333333333333333333333/" "${ARC%.tar.zst}.manifest.tsv"
chk "셋 다 다르면 확인 필요·rc 1" 'out=$($I load "$ARC" --apply 2>&1); [ $? = 1 ] && echo "$out" | grep -q "확인 필요"'
chk "archive 손상 → 거부" 'echo x >> "$ARC"; ! $I load "$ARC" >/dev/null 2>&1'
unset FAKE_SIDE

echo "== mig-containers"
C="bash $K/mig-containers.sh"; export MIG_CONT_DIR=$T/cont
cat > $FAKE_DOCKER/ct-memdb.json <<'J'
[{"Config":{"Image":"pgvector:16","User":"70:70","Env":["PATH=/usr/bin","POSTGRES_PASSWORD=s3cr3t-value","LANG=C"],"Entrypoint":null,"Cmd":["postgres"],"Labels":{}},
  "HostConfig":{"RestartPolicy":{"Name":"unless-stopped"},"PortBindings":{"5432/tcp":[{"HostIp":"127.0.0.1","HostPort":"15432"}]}},
  "NetworkSettings":{"Networks":{"devmaru-service-net":{},"extra-net":{}}},
  "Mounts":[{"Type":"bind","Source":"/srv/devmaru/nvme/mem0/pg","Destination":"/var/lib/postgresql/data","RW":true},{"Type":"volume","Name":"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef","Destination":"/tmp/x"}]}]
J
echo pgvector:16 > $FAKE_DOCKER/ct-memdb.image; echo '[{"Config":{"Env":["LANG=C"],"Cmd":["postgres"]}}]' > $FAKE_DOCKER/image.json
sed 's/"Labels":{}/"Labels":{"com.docker.compose.project":"x"}/' $FAKE_DOCKER/ct-memdb.json > $FAKE_DOCKER/ct-comp.json; echo x:1 > $FAKE_DOCKER/ct-comp.image
out=$($C export memdb comp 2>&1); rc=$?
chk "export rc 0·비밀 비출력" '[ $rc = 0 ] && ! echo "$out" | grep -q s3cr3t'
chk "스크립트: docker run -d·user·재시작·포트·첫 네트워크·바인드·env-file" 'grep -q "^docker run -d --name memdb --restart unless-stopped --user 70:70 --network devmaru-service-net -v /srv/devmaru/nvme/mem0/pg:/var/lib/postgresql/data -p 127.0.0.1:15432:5432/tcp --env-file" $MIG_CONT_DIR/memdb.sh'
chk "스크립트에 비밀 없음·추가 네트워크 connect·익명 볼륨 제외" '! grep -q s3cr3t $MIG_CONT_DIR/memdb.sh && grep -q "network connect extra-net memdb" $MIG_CONT_DIR/memdb.sh && ! grep -q 0123456789abcdef $MIG_CONT_DIR/memdb.sh'
chk ".env 600·이미지 기본 env 제외" '[ "$(stat -c %a $MIG_CONT_DIR/memdb.env)" = 600 ] && grep -q POSTGRES_PASSWORD $MIG_CONT_DIR/memdb.env && ! grep -q LANG $MIG_CONT_DIR/memdb.env'
chk "compose 컨테이너는 건너뜀" 'echo "$out" | grep -q "comp: compose" && [ ! -e $MIG_CONT_DIR/comp.sh ]'
chk "show 는 비밀을 보이지 않음" '! $C show 2>&1 | grep -q s3cr3t'

echo "== mig-ipswap"
P="bash $K/mig-ipswap.sh"; export MIG_NETPLAN_DIR=$T/np; mkdir -p $T/np
cat > $T/np/50-cloud-init.yaml <<'Y'
network:
  ethernets:
    enp1s0:
      addresses:
      - 192.0.2.20/24
      routes:
      - to: default
        via: 192.0.2.1
  version: 2
Y
cp $T/np/50-cloud-init.yaml $T/orig.yaml; NPF=$T/np/50-cloud-init.yaml; reset_np(){ cp $T/orig.yaml $NPF; rm -f $T/np/*.bak.*; : > "$CALLS"; }
out=$($P 192.0.2.20 192.0.2.10 2>&1); chk "계획: diff 만, 파일·네트워크 그대로" '[ $? = 0 ] && echo "$out" | grep -q "192.0.2.10/24" && cmp -s $NPF $T/orig.yaml && ! grep -q "^netplan" "$CALLS"'
chk "바꿀 IP 가 응답하면 적용 거부" 'BUSY=1 $P 192.0.2.20 192.0.2.10 --apply --yes >/dev/null 2>&1; [ $? != 0 ] && cmp -s $NPF $T/orig.yaml'
chk "IP 가 든 파일이 없으면 중단" '! $P 192.0.2.99 192.0.2.10 >/dev/null 2>&1'
chk "확인 문구가 다르면 중단" '! echo 192.0.2.11 | $P 192.0.2.20 192.0.2.10 --apply >/dev/null 2>&1 && cmp -s $NPF $T/orig.yaml'
reset_np; echo 192.0.2.10 | $P 192.0.2.20 192.0.2.10 --apply >/dev/null 2>&1; rc=$?
chk "콘솔 적용: netplan try 120·백업·게이트웨이 보존" '[ $rc = 0 ] && grep -q "netplan try --timeout 120" "$CALLS" && grep -q "192.0.2.10/24" $NPF && grep -q "via: 192.0.2.1$" $NPF && ls $T/np/*.bak.pre-ipswap-* >/dev/null'
reset_np; chk "try 미확정 → 파일 원복" 'TRY_FAIL=1 $P 192.0.2.20 192.0.2.10 --apply --yes >/dev/null 2>&1; [ $? != 0 ] && cmp -s $NPF $T/orig.yaml'
reset_np; chk "문법 검사 실패 → 원복" 'GEN_FAIL=1 $P 192.0.2.20 192.0.2.10 --apply --yes >/dev/null 2>&1; [ $? != 0 ] && cmp -s $NPF $T/orig.yaml'
reset_np; $P 192.0.2.20 192.0.2.10 --apply --remote --yes >/dev/null 2>&1; rc=$?
chk "원격 적용: 300초 원복 타이머(<접두어>-ipswap-revert) 뒤 netplan apply" '[ $rc = 0 ] && grep -q "systemd-run --on-active=300s --unit=devmaru-ipswap-revert" "$CALLS" && [ "$(grep -n "systemd-run" "$CALLS" | cut -d: -f1)" -lt "$(grep -n "^netplan apply" "$CALLS" | cut -d: -f1)" ]'

echo "== mig-status"
L=$T/log; rm -f $L/*; printf 'Number of regular files transferred: 5\ntotal size is 1\n' > $L/users-20261121-221200.log
printf '(DRY RUN)\nNumber of regular files transferred: 3\ntotal size is 1\n' > $L/shared-20261121-100000.log
printf 'rsync error: some files could not be transferred (code 23)\n' > $L/services-20261121-100000.log; printf 'sending incremental file list\n' > $L/backups-20261121-100000.log
out=$(bash $K/mig-status.sh 2>&1)
chk "status: 완료·시험실행·실패·중단?·기록 없음" 'echo "$out" | grep -E "^users " | grep -q "완료.*5개" && echo "$out" | grep -E "^shared " | grep -q 시험실행 && echo "$out" | grep -E "^services " | grep -q 실패 && echo "$out" | grep -E "^backups " | grep -q "중단?" && echo "$out" | grep -E "^homes " | grep -q "기록 없음"'

echo "== mig-inventory"
V="bash $K/mig-inventory.sh"; O=$T/inv-old; N=$T/inv-new
mkdir -p $O/usr/local/bin $O/usr/local/libexec $O/etc/systemd/system/caddy.service.d $O/sys/class/net/enp5s0 $O/etc/devmaru
ln -s /opt/devmaru/scripts/tool $O/usr/local/bin/devmaru-tool; touch $O/usr/local/libexec/app-sync-member $O/etc/systemd/system/caddy.service.d/env.conf
cp -a $O $N; rm $N/usr/local/bin/devmaru-tool $N/usr/local/libexec/app-sync-member; touch $N/usr/local/bin/devmaru-tool; rm -r $N/sys/class/net/enp5s0; mkdir -p $N/sys/class/net/enp1s0
echo 'table inet f { chain input { iifname "enp5s0" tcp dport 22 accept } }' > $N/etc/devmaru/fw.nft
MIG_ROOT=$O $V snapshot > $T/o.inv 2>/dev/null; out=$(MIG_ROOT=$N $V snapshot 2>&1 > $T/n.inv)
chk "snapshot: 없는 NIC 를 쓰는 방화벽 규칙 경고" 'echo "$out" | grep -q "NIC «enp5s0»"'
d=$($V diff $T/o.inv $T/n.inv)
chk "diff: 빠진 헬퍼·링크→복사본을 보인다" 'echo "$d" | grep -q "구에만  f app-sync-member" && echo "$d" | grep -q "구에만  l devmaru-tool" && echo "$d" | grep -q "신에만  f devmaru-tool"'
chk "diff: 드롭인은 같으면 안 나온다" '! echo "$d" | grep -q env.conf'

echo "== 구조·안전"
for f in "$K"/*.sh; do
  bash -n "$f" || { fail=$((fail+1)); echo "  FAIL bash -n $f"; }
  case "$f" in */mig-common.sh) continue;; esac
  chk "$(basename "$f"): --help 는 사용법만" 'out=$(bash "$f" --help 2>&1); [ $? = 0 ] && echo "$out" | grep -q "$(basename "$f")"'
  chk "$(basename "$f"): 함수로 감싸 실행(덮어쓰기 안전)" 'tail -1 "$f" | grep -q "^run \"\$@\"; exit \$?$"'
done
chk "모르는 설정 키 거부" 'echo "EVIL=1" >> $MIG_CONF; ! $S list >/dev/null 2>&1; r=$?; sed -i "/^EVIL=/d" $MIG_CONF; [ $r = 0 ]'
echo "PASS $pass / FAIL $fail"; [ $fail = 0 ]
