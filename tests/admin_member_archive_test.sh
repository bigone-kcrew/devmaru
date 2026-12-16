#!/usr/bin/env bash
# T9 시험 — @@PFX@@-member-archive(create·verify·list·delete). 가짜 root·가짜 zstd(gzip)·가짜 docker(psql·pg_dump·pg_restore)·가짜 curl(SFTPGo)·가짜 df.
# 렌더된 파일의 경로·명령 상수를 sed 로 바꿔 돌린다(운영 코드에 시험 훅 없음). 실제 zstd·pg_dump 는 쓰지 않는다 — VM 에서 따로 확인해야 한다.
# 실행: bash kit/tests/admin_member_archive_test.sh
set -uo pipefail
source "$(dirname "$0")/admin_fake_lib.sh"
build_render "$T/r"; R="$T/r"; FR="$T/fr"; rm -rf "$FR"
mkdir -p "$FR"/{bin,opt/tst/config/members,srv/tst/users,srv/tst/onboarding,srv/tst/nvme,etc/tst/secrets,etc/tst/apps,etc/caddy/sites.d,etc/caddy/members.d,var/lib/tst/admin/members,run/tst/member-secrets,home}
export FR
SRC="$R/host/sbin/tst-member-archive"; A="$FR/tst-member-archive"
KEY="sftp""gokey-""aaaa1111"; PW="pass""word-""secret-9"; ONB="onb""tok-""zzz777"; HASH="bcr""ypt-""hashhash"; SPW="sftp""hash-""qqq"
echo "== 렌더 결과"
chk "렌더됨(@@ 없음·실행 가능·문법)" bash -c "[ -x '$SRC' ] && ! grep -q '@@' '$SRC' && python3 -c \"import ast;ast.parse(open('$SRC').read())\""

# ── 가짜 명령 ──
cat > "$FR/bin/zstd" <<'P'
#!/usr/bin/env python3
import sys, gzip, shutil
a = sys.argv[1:]; open(sys.argv[0].rsplit("/",2)[0] + "/calls.all", "a").write("zstd\n")
if "-t" in a:
    try: gzip.open(a[-1]).read()
    except Exception: sys.exit(1)
elif "-dc" in a:
    with gzip.open(a[-1]) as f: shutil.copyfileobj(f, sys.stdout.buffer)
else:
    sys.stdout.buffer.write(gzip.compress(sys.stdin.buffer.read(), 1, mtime=0))
P
printf '#!/bin/bash\necho "id $*" >> "$FR/calls.all"; [ "${2:-}" = nobody ] && exit 1; echo 1001\n' > "$FR/bin/id"
printf '#!/bin/bash\necho "Avail"; cat "$FR/df_avail"\n' > "$FR/bin/df"
cat > "$FR/bin/docker" <<'P'
#!/bin/bash
echo "docker $*" >> "$FR/docker.log"; echo docker >> "$FR/calls.all"
case "$*" in
  *psql*) echo appdb; [ -e "$FR/nodb" ] && exit 1; [ -e "$FR/weirddb" ] && echo 'bad;name' ;;
  *pg_dump*) printf 'PGDMP-fake-dump-%s\n' "${@: -1}" ;;
  *pg_restore*) head -c 5 | grep -q PGDMP ;;
esac
exit 0
P
cat > "$FR/bin/curl" <<'P'
#!/bin/bash
echo "curl $*" >> "$FR/curl.log"; echo curl >> "$FR/calls.all"
cat > "$FR/curl.stdin"; o=""; while [ $# -gt 0 ]; do [ "$1" = -o ] && o="$2"; shift; done
printf '{"username":"alice","status":1,"password":"%s","home_dir":"/srv/users/alice"}' "$SPW" > "$o"; printf 200
P
sed -i -e "s#\$FR#$FR#g" -e "s#\$SPW#$SPW#g" "$FR"/bin/id "$FR"/bin/df "$FR"/bin/docker "$FR"/bin/curl   # run() 이 환경변수를 비우므로 경로·값을 스텁에 박아 넣는다
chmod +x "$FR"/bin/*; export PATH="$FR/bin:$PATH"; export SPW
echo $((1000**4)) > "$FR/df_avail"

sed -E -e "s#/(opt|srv|run|etc|var/lib)/tst#$FR/\1/tst#g" -e "s#\"/etc/caddy#\"$FR/etc/caddy#g" -e "s#^HOME_BASE = \"/home\"#HOME_BASE = \"$FR/home\"#" \
  -e "s#/opt/devmaru-kit/VERSION#$FR/kitver#" -e 's#^NEED_ROOT_UID = 0#NEED_ROOT_UID = os.geteuid()#' -e 's#^PRIO = .*#PRIO = []#' \
  -e "s#\"/usr/bin/(zstd|docker|curl|id|df)\"#\"$FR/bin/\1\"#g" "$SRC" > "$A"; chmod +x "$A"
echo "1.2.3" > "$FR/kitver"
printf 'USER_ROOT_BASE=%s/srv/tst/users\n' "$FR" > "$FR/opt/tst/config/dev-container.env"
printf '%s' "$KEY" > "$FR/etc/tst/secrets/sftpgo-provisioner-api-key"

# 가짜 회원 alice
U="$FR/srv/tst/users/alice"; H="$FR/home/alice"
mkdir -p "$U"/{workspace,tmp,agent-config,home-cache/paseo-models} "$H"/{.cache,node_modules,.paseo/models,docs}
echo hello > "$U/workspace/a.txt"; echo junk > "$U/tmp/junk.txt"; echo m > "$U/home-cache/paseo-models/m.bin"; echo cfg > "$U/agent-config/c.json"
python3 -c "import socket;s=socket.socket(socket.AF_UNIX);s.bind('$U/workspace/sock')"
echo cache > "$H/.cache/c.txt"; echo nm > "$H/node_modules/n.js"; echo model > "$H/.paseo/models/x.onnx"; echo doc > "$H/docs/d.txt"; echo rc > "$H/.bashrc"
echo '{"email":"a@example.org","created_at":"2026-01-01T00:00:00Z"}' > "$FR/opt/tst/config/members/alice.json"; echo 'DEV_MEMORY_LIMIT=4g' > "$FR/opt/tst/config/members/alice.limits"
echo 'site alice' > "$FR/etc/caddy/sites.d/alice.caddy"; echo 'paseo alice' > "$FR/etc/caddy/members.d/alice.caddy"
echo '{"state":"suspended"}' > "$FR/var/lib/tst/admin/members/alice.json"
printf '{"apps":{"web":{"member":"alice","pwhash":"%s","port":8100},"other":{"member":"bob","pwhash":"x"}}}' "$HASH" > "$FR/etc/tst/apps/registry.json"
mkdir -p "$FR/srv/tst/onboarding/alice"; echo "$ONB" > "$FR/srv/tst/onboarding/alice/pairing-url.txt"; echo "$PW" > "$FR/run/tst/member-secrets/alice.password"
mkdir -p "$FR/srv/tst/nvme/members/alice/docker"; head -c 5000 /dev/zero > "$FR/srv/tst/nvme/members/alice/docker/layer"
AR="$FR/srv/tst/archives/members"

echo "== create → verify"
out="$(python3 -I "$A" create alice 2>&1)"; rc=$?
chk "create 성공(rc 0)" [ $rc = 0 ]
D="$(ls -d "$AR"/alice-* 2>/dev/null | head -1)"; ARCH="$(basename "${D:-x}")"
chk "폴더 이름이 ARCH 정규식에 맞음" grep -qE '^[a-z][a-z0-9_-]{1,31}-[0-9]{8}-[0-9]{6}$' <<<"$ARCH"
chk "폴더 권한 0700" [ "$(stat -c %a "$D")" = 700 ]
for f in data.tar.zst home.tar.zst db-appdb.dump meta/member.json meta/member.limits meta/caddy-site.caddy meta/caddy-members.caddy meta/app-registry.json meta/sftpgo-user.json meta/lifecycle.json MANIFEST.json; do chk "구성요소 $f" [ -f "$D/$f" ]; done
chk "verify 통과" python3 -I "$A" verify "$ARCH"
echo "== MANIFEST"
chk "필드·sha256·크기 일치" python3 - "$D" <<'P'
import json,sys,hashlib,os
d=sys.argv[1]; m=json.load(open(d+"/MANIFEST.json"))
assert m["member"]=="alice" and m["version"]==1 and m["kit_version"]=="1.2.3" and m["uid"]==1001 and m["gid"]==1001
assert m["excluded_docker_bytes"]>=5000 and m["created"].endswith("Z") and m["archive"]==os.path.basename(d)
names={c["name"] for c in m["components"]}; assert {"data.tar.zst","home.tar.zst","db-appdb.dump","meta/sftpgo-user.json"}<=names
for c in m["components"]:
    p=d+"/"+c["name"]; assert os.path.getsize(p)==c["bytes"] and hashlib.sha256(open(p,"rb").read()).hexdigest()==c["sha256"]
P
echo "== 제외·비밀"
X="$T/x"; mkdir -p "$X"; for t in data home; do zstd -dc "$D/$t.tar.zst" | tar -x -C "$X" 2>/dev/null; done
L="$(zstd -dc "$D/data.tar.zst" | tar -t; zstd -dc "$D/home.tar.zst" | tar -t)"
chk "data: workspace 파일 있음" grep -q 'alice/workspace/a.txt' <<<"$L"
chk "data: tmp/ 제외" bash -c "! grep -q 'alice/tmp' <<<'$L'"
chk "data: 소켓 없음" bash -c "! grep -q 'workspace/sock' <<<'$L'"
chk "data: Paseo 음성 모델 제외" bash -c "! grep -q 'paseo-models' <<<'$L'"
chk "home: .bashrc·docs 있음" bash -c "grep -q 'alice/.bashrc' <<<'$L' && grep -q 'alice/docs/d.txt' <<<'$L'"
chk "home: .cache·node_modules·.paseo/models 제외" bash -c "! grep -qE '\.cache|node_modules|\.paseo/models' <<<'$L'"
chk "온보딩·member-secrets 이름이 아카이브 어디에도 없음" bash -c "! find '$D' '$X' -iname '*onboard*' -o -iname 'member-secrets' -o -iname '*.password' -o -iname 'pairing*' | grep -q ."
chk "비밀 내용이 어디에도 없음(압축 해제본 포함: 온보딩 토큰·비밀번호·SFTPGo 키·해시)" bash -c "! grep -rIlE -e '$ONB|$PW|$KEY|$HASH|$SPW' '$D' '$X' | grep -q ."
chk "SFTPGo JSON 에 password 필드 없음·나머지는 있음" python3 -c "import json;d=json.load(open('$D/meta/sftpgo-user.json'));assert 'password' not in d and d['username']=='alice'"
chk "앱 레지스트리: 이 회원 항목만·pwhash 없음" python3 -c "import json;d=json.load(open('$D/meta/app-registry.json'));assert list(d['apps'])==['web'] and 'pwhash' not in d['apps']['web'] and d['apps']['web']['port']==8100"
chk "SFTPGo 키는 curl argv 에 없고 표준 입력으로만 감" bash -c "! grep -q '$KEY' '$FR/curl.log' && grep -q '$KEY' '$FR/curl.stdin'"
chk "create 출력에 비밀 없음" bash -c "! grep -qE '$KEY|$PW|$ONB' <<<'$out'"
chk "DB 덤프 호출은 pg_dump -Fc" grep -q 'pg_dump -U postgres -Fc -d appdb' "$FR/docker.log"

echo "== list"
chk "list --json 한 줄·내용" bash -c "[ \$(python3 -I '$A' list --json | wc -l) = 1 ] && python3 -I '$A' list --json | python3 -c \"import json,sys;d=json.load(sys.stdin)['archives'];assert len(d)==1 and d[0]['archive']=='$ARCH' and d[0]['member']=='alice' and d[0]['complete'] and 'home.tar.zst' in d[0]['components'] and d[0]['bytes']>0\""
chk "list --json: 항목마다 skipped 배열(MANIFEST 값 그대로)·complete 불리언" bash -c "python3 -I '$A' list --json | python3 -c \"import json,sys;m=json.load(open('$D/MANIFEST.json'));d=json.load(sys.stdin)['archives'][0];assert isinstance(d['skipped'],list) and d['skipped']==[str(x) for x in m.get('skipped',[])] and d['complete'] is True\""
chk "list 사람용 출력에 ARCH" bash -c "python3 -I '$A' list | grep -q '$ARCH'"

echo "== 변조 → verify 실패"
cp -a "$D" "$T/orig"
python3 - "$D/data.tar.zst" <<'P'
import sys; p=sys.argv[1]; b=bytearray(open(p,"rb").read()); b[len(b)//2]^=1; open(p,"wb").write(b)
P
chk "한 바이트 변조 → verify 실패" bash -c "! python3 -I '$A' verify '$ARCH'"
rm -rf "$D"; cp -a "$T/orig" "$D"; echo x >> "$D/meta/member.json"
chk "meta 파일 변조 → verify 실패" bash -c "! python3 -I '$A' verify '$ARCH'"
rm -rf "$D"; cp -a "$T/orig" "$D"; echo x > "$D/extra.txt"
chk "MANIFEST 에 없는 파일 → verify 실패" bash -c "! python3 -I '$A' verify '$ARCH'"
rm -rf "$D"; cp -a "$T/orig" "$D"; rm "$D/MANIFEST.json"
chk "MANIFEST 없음 → verify 실패·list 는 불완전 표시(skipped 는 빈 배열)" bash -c "! python3 -I '$A' verify '$ARCH' && python3 -I '$A' list --json | grep -q '\"complete\":false' && python3 -I '$A' list --json | grep -q '\"skipped\":\[\]'"
rm -rf "$D"; cp -a "$T/orig" "$D"
chk "원상 복구하면 verify 통과" python3 -I "$A" verify "$ARCH"

echo "== 여유 부족·정비 락·DB 없음"
rm -rf "$AR"; : > "$FR/docker.log"; echo $((1024**3)) > "$FR/df_avail"
python3 -I "$A" create alice >/dev/null 2>&1; rc=$?
chk "여유 부족 → 거부(rc≠0)" [ $rc != 0 ]
chk "아무것도 만들지 않음(archives 아래 항목 0·docker 호출 0)" bash -c "[ -z \"\$(ls -A '$AR' 2>/dev/null)\" ] && [ ! -s '$FR/docker.log' ]"
echo $((1000**4)) > "$FR/df_avail"
( flock 9; sleep 6 ) 9>"$FR/run/tst-maintenance.lock" & sleep 1
err="$(python3 -I "$A" create alice 2>&1 >/dev/null)"; rc=$?
chk "정비 락 중이면 거부(rc 75)·아무것도 안 만듦" bash -c "[ $rc = 75 ] && [ -z \"\$(ls -A '$AR' 2>/dev/null)\" ]"
chk "거부 메시지에 락 안내" grep -q '정비 작업이 실행 중' <<<"$err"
wait
touch "$FR/nodb"; python3 -I "$A" create alice >/dev/null 2>&1; rc=$?; rm -f "$FR/nodb"
D2="$(ls -d "$AR"/alice-* | head -1)"
chk "psql 불가 → DB 는 skip 으로 기록하고 성공" bash -c "[ $rc = 0 ] && ! ls '$D2'/db-* 2>/dev/null | grep -q . && grep -q 'db: psql' '$D2/MANIFEST.json'"
rm -rf "$AR"; touch "$FR/weirddb"; python3 -I "$A" create alice >/dev/null 2>&1; rc=$?; rm -f "$FR/weirddb"
chk "규칙 밖 DB 이름 → 실패하고 폴더를 남기지 않음" bash -c "[ $rc != 0 ] && [ -z \"\$(ls -A '$AR')\" ]"

echo "== 생성 직후 verify 실패 → 폴더 삭제"
rm -rf "$AR"; cp "$FR/bin/docker" "$T/docker.ok"
sed -i 's#\*pg_restore\*) head -c 5 | grep -q PGDMP ;;#*pg_restore*) cat >/dev/null; exit 1 ;;#' "$FR/bin/docker"
python3 -I "$A" create alice >/dev/null 2>&1; rc=$?
chk "덤프 검증 실패 → 비0·폴더 없음" bash -c "[ $rc != 0 ] && [ -z \"\$(ls -A '$AR')\" ]"
cp "$T/docker.ok" "$FR/bin/docker"

echo "== delete 보안"
python3 -I "$A" create alice >/dev/null 2>&1; D="$(ls -d "$AR"/alice-* | head -1)"; ARCH="$(basename "$D")"
mkdir -p "$FR/outside"; echo keep > "$FR/outside/f"; ln -s "$FR/outside" "$AR/zed-20260101-000000"
for bad in "../outside" "$ARCH/.." ".." "alice" "$ARCH;ls" "$FR/outside" "ALICE-20260101-000000" "zed-20260101-000000" "nope-20260101-000000" ""; do
  python3 -I "$A" delete "$bad" >/dev/null 2>&1; rc=$?
  chk "delete '$bad' 거부" [ $rc != 0 ]
done
chk "거부된 delete 가 아무것도 지우지 않음(아카이브·바깥 폴더 유지)" bash -c "[ -d '$D' ] && [ -f '$FR/outside/f' ]"
python3 -I "$A" delete "$ARCH" >/dev/null 2>&1; rc=$?
chk "정상 delete: 그 폴더만 삭제" bash -c "[ $rc = 0 ] && [ ! -e '$D' ] && [ -L '$AR/zed-20260101-000000' ] && [ -f '$FR/outside/f' ]"
rm -f "$AR/zed-20260101-000000"
python3 -I "$A" verify "../../etc/passwd" >/dev/null 2>&1; chk "verify 경로 조작 거부" [ $? != 0 ]

echo "== 잘못된 ID·주입 → 외부 호출 0건"
rm -f "$FR/calls.all"
for bad in 'alice;touch /tmp/pwn' '$(id)' '../alice' 'Alice' 'a' '' 'al ice' "al'ice" 'alice/../bob' '-rf'; do
  python3 -I "$A" create "$bad" >/dev/null 2>&1; rc=$?
  chk "create '$bad' 거부" [ $rc != 0 ]
done
python3 -I "$A" create ghost >/dev/null 2>&1; chk "없는 회원 ghost 거부" [ $? != 0 ]
python3 -I "$A" create >/dev/null 2>&1; chk "인자 없음 거부" [ $? != 0 ]
python3 -I "$A" frobnicate >/dev/null 2>&1; chk "모르는 서브커맨드 거부" [ $? != 0 ]
chk "외부 명령 호출 0건(id·docker·curl·zstd)" [ ! -s "$FR/calls.all" ]
mkdir -p "$U/../nobody" "$FR/home/nobody"; python3 -I "$A" create nobody >/dev/null 2>&1
chk "리눅스 계정이 없는 회원 폴더 거부" bash -c "[ ! -d '$AR' ] || ! ls '$AR' | grep -q '^nobody-'"
finish
