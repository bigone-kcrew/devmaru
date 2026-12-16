#!/usr/bin/env bash
# T8 회원 정지·재개 CLI(@@PFX@@-member-suspend) 시험 — 가짜 root·가짜 명령(호출 기록)만 쓴다. 운영 경로·실제 docker/usermod 등은 건드리지 않는다.
# 실행: bash kit/tests/admin_member_suspend_test.sh
set -uo pipefail
source "$(dirname "$0")/admin_fake_lib.sh"
build_render "$T/r"; new_root "$T/r" "$T/fr"
TOOL="$FR/usr/local/sbin/tst-member-suspend"; CL="$FR/calls.log"; FK="$FR/fake"; ST="$FR/var/lib/tst/admin/members"
mkdir -p "$FK" "$FR/etc/caddy/members.d" "$FR/etc/caddy/sites.d" "$FR/etc/tst/secrets" "$FR/srv/tst/samba" "$FR/var/lib/systemd/linger"
# 렌더된 도구의 환경 의존 경로(시스템 명령 절대 경로·/var/lib·/etc/caddy·root 확인)를 가짜 root 로 바꿔 복사
sed -E -e "s#/(opt|srv|run|etc)/tst#$FR/\1/tst#g" -e "s#/usr/local/sbin/tst#$FR/usr/local/sbin/tst#g" -e "s#\"/var/lib/(tst|systemd)#\"$FR/var/lib/\1#g" \
  -e "s#\"/etc/caddy\"#\"$FR/etc/caddy\"#" -e "s#\"/usr/s?bin/([a-z]+)\"#\"$FR/bin/\1\"#g" -e 's/if os\.geteuid\(\) != 0:/if False:/' "$R/host/sbin/tst-member-suspend" > "$TOOL"
chmod +x "$TOOL"
mk(){ sed "s#@FR@#$FR#g" > "$1"; chmod +x "$1"; }      # 가짜 명령 만들기(표준입력 = 본문, @FR@ 를 가짜 root 경로로)
LOGL='printf "%s\n" "$(basename "$0") ${*//$'"'"'\n'"'"'/ }" >> @FR@/calls.log'
for n in usermod pkill smbpasswd; do mk "$FR/bin/$n" <<EOF
#!/bin/bash
$LOGL
[ -e @FR@/fake/fail_$n ] && exit 1
[ $n = pkill ] && exit 1
exit 0
EOF
done
mk "$FR/bin/loginctl" <<EOF
#!/bin/bash
$LOGL
[ "\$1" = terminate-user ] && exit 1
exit 0
EOF
mk "$FR/bin/getent" <<EOF
#!/bin/bash
$LOGL
f=@FR@/fake/shadow_\$2; if [ -f \$f ]; then cat \$f; else echo "\$2:x:19000:0:99999:7:::"; fi
EOF
mk "$FR/bin/id" <<EOF
#!/bin/bash
$LOGL
[ -e @FR@/fake/noid_\$2 ] && exit 1
echo 1001
EOF
mk "$FR/bin/flock" <<EOF
#!/bin/bash
$LOGL
shift 3; exec "\$@"
EOF
mk "$FR/bin/systemctl" <<EOF
#!/bin/bash
$LOGL
case "\$*" in *is-active*) [ -e @FR@/fake/rl_active ] ;; *) exit 0;; esac
EOF
mk "$FR/bin/pdbedit" <<EOF
#!/bin/bash
$LOGL
u="\${@: -1}"; [ -e @FR@/fake/smb_\$u ] || exit 1
if [ -e @FR@/fake/smbdis_\$u ]; then echo "Account Flags:     [DU         ]"; else echo "Account Flags:     [U          ]"; fi
EOF
mk "$FR/bin/docker" <<EOF
#!/bin/bash
$LOGL
case "\$*" in
  "version "*) exit 0;;
  "container inspect -f {{.State.Running}} postgres") [ -e @FR@/fake/pg ] && echo true || exit 1;;
  "container inspect -f {{.State.Running}} dev-"*) n="\${@: -1}"; f=@FR@/fake/running_\${n#dev-}; [ -f \$f ] && cat \$f || exit 1;;
  stop*) [ -e @FR@/fake/fail_stop ] && exit 1; exit 0;;
  start*) [ -e @FR@/fake/fail_start ] && exit 1; exit 0;;
  *rolcanlogin*) u=\$(grep -oE "rolname='[a-z0-9_]+'" <<<"\${@: -1}" | cut -d"'" -f2); cat @FR@/fake/dbrow_\$u;;
  *shobj_description*) u=\$(grep -oE "rolname='[a-z0-9_]+'" <<<"\${@: -1}" | cut -d"'" -f2); cat @FR@/fake/comment_\$u 2>/dev/null;;
  *pg_terminate_backend*) echo 0;;
esac
exit 0
EOF
mk "$FR/bin/curl" <<EOF
#!/bin/bash
$LOGL
cat >> @FR@/fake/curl_stdin; env >> @FR@/fake/curl_env
m=GET; while [ \$# -gt 0 ]; do [ "\$1" = -X ] && m=\$2; u=\$1; shift; done
case "\$m \$u" in
  *"GET "*"/users/bob") printf '\n404';;
  *"GET "*"/users/"*) printf '{"username":"alice","status":1,"home_dir":"/x"}\n200';;
  *"PUT "*) [ -e @FR@/fake/fail_put ] && printf '\n500' || printf '{}\n200';;
  *"GET "*"/connections") printf '[{"connection_id":"c1","username":"alice"},{"connection_id":"c2","username":"bob"}]\n200';;
  *"DELETE "*) printf '\n200';;
esac
EOF
for n in paseo-caddy site-caddy app-sync member-link member-password; do mk "$FR/usr/local/sbin/tst-$n" <<EOF
#!/bin/bash
$LOGL
if [ "\$1" = --list ]; then cat @FR@/fake/apps; fi
exit 0
EOF
done
KEY="fake""sftpgo""key-0001"; printf '%s\n' "$KEY" > "$FR/etc/tst/secrets/sftpgo-provisioner-api-key"
printf 'USER_ROOT_BASE=%s/srv/tst/users\n' "$FR" > "$FR/opt/tst/config/dev-container.env"
mkdir -p "$FR/srv/tst/users/alice" "$FR/srv/tst/users/bob"

# 시나리오 A(alice): 모든 선택 기능이 켜져 있고 컨테이너 실행 중 · 시나리오 B(bob): 원래 꺼져 있던 것이 많다
setup(){
  rm -rf "$FK" "$ST" "$CL" "$FR/opt/tst/config/members"/*; mkdir -p "$FK"; rm -f "$FR/etc/caddy"/*/*.caddy "$FR/var/lib/systemd/linger"/*
  echo true > "$FK/running_alice"; touch "$FK/smb_alice" "$FK/pg" "$FK/rl_active" "$FR/var/lib/systemd/linger/alice" "$FR/etc/caddy/members.d/alice.caddy" "$FR/etc/caddy/sites.d/alice.caddy" "$FR/srv/tst/samba/smb.conf"
  echo 'true|false|' > "$FK/dbrow_alice"
  printf 'myapp alice active port 8100\nthere carol active port 8110\nold alice killed port 8120\n' > "$FK/apps"
  echo false > "$FK/running_bob"; echo 'false|false|orig' > "$FK/dbrow_bob"; echo 'bob:!x:19000:0:99999:7::20000:' > "$FK/shadow_bob"
}
export out out2
mut(){ grep -E '^(usermod|pkill|smbpasswd) |^loginctl (terminate|disable|enable)|^docker (stop|start)|^curl .*-X (PUT|DELETE)|COMMENT ON|ALTER ROLE|^systemctl .* (stop|start) |^flock |^tst-(paseo|site)-caddy (add|remove)|^tst-app-sync --(kill|unkill)|^tst-member-link' "$CL" 2>/dev/null; }
export CL; export -f mut
in_order(){ local f="$1" n=0 re l; shift; for re in "$@"; do l=$(awk -v n=$n -v re="$re" 'NR>n && $0 ~ re {print NR; exit}' "$f"); [ -n "$l" ] || { echo "   순서 어긋남: $re (앞 단계 줄 $n)"; return 1; }; n=$l; done; }
js(){ python3 -I -c "import json,sys;d=json.load(open('$ST/$1.json'));print(eval(sys.argv[1]))" "$2"; }

echo "== (1) 정지: 순서·인자 (alice)"
setup; printf '점검 중\n' > "$T/reason.txt"
out="$("$TOOL" suspend alice --reason-file "$T/reason.txt" 2>&1)"; rc=$?
chk "rc 0·정지 완료" bash -c "[ $rc = 0 ] && grep -q '정지 완료' <<<"\$out""
chk "표시 파일 생성(갱신 도구가 건너뛰는 파일)" [ -e "$FR/opt/tst/config/members/alice.suspended" ]
mut > "$T/mut1"
chk "정지 순서(계정→세션→컨테이너→SFTPGo→Samba→DB→rootless→Paseo→사이트→앱→링크)" in_order "$T/mut1" \
  '^usermod -L alice$' '^usermod -e 1 alice$' '^loginctl terminate-user alice$' '^pkill -KILL -u alice$' '^docker stop dev-alice$' \
  '^curl .* -X PUT .*/users/alice' '^curl .* -X DELETE .*/connections/c1' '^smbpasswd -d -c .*smb.conf alice$' 'ALTER ROLE "alice" NOLOGIN' "COMMENT ON ROLE \"alice\" IS 'suspended:[0-9]+-[0-9]+-[0-9]+'" \
  '^systemctl --user -M alice@ stop docker.service$' '^loginctl disable-linger alice$' '^flock -w 120 .*paseo-caddy.lock .*tst-paseo-caddy remove alice$' '^tst-site-caddy remove alice$' '^tst-app-sync --kill myapp$' '^tst-member-link revoke alice --quiet$'
chk "다른 회원의 SFTPGo 연결(c2)·앱(there)·old 는 건드리지 않음" bash -c "! grep -qE 'connections/c2|--kill there|--kill old' '$T/mut1'"
chk "상태: suspended·사유 저장·prev 가 정지 전 값" bash -c "[ \"\$(python3 -I -c \"
import json;d=json.load(open('$ST/alice.json'));p=d['prev']
print(d['state'],d['reason'],p['account'],p['container'],p['sftpgo'],p['samba'],p['db'],p['rootless'],p['paseo'],p['site'],p['apps'],set(d['steps'].values())<={'ok','skip'})\")\" = \"suspended 점검 중 {'locked': False, 'expire': ''} True {'status': 1} {'enabled': True} {'login': True, 'comment': ''} {'active': True} True True ['myapp'] True\" ]"
chk "status --json" bash -c "'$TOOL' status alice --json | python3 -I -c 'import json,sys;d=json.load(sys.stdin);assert d[\"state\"]==\"suspended\" and d[\"marker\"] is True and d[\"steps\"][\"container\"]==\"ok\"'"
: > "$CL"; sum1="$(md5sum < "$ST/alice.json")"; "$TOOL" status alice >/dev/null; "$TOOL" status alice --json >/dev/null
chk "status 는 읽기 전용(상태 파일 불변·변경 호출 0건)" bash -c "[ \"$sum1\" = \"\$(md5sum < '$ST/alice.json')\" ] && [ -z \"\$(grep -E '^(usermod|docker|pkill|curl|smbpasswd|tst-)' '$CL')\" ]"

echo "== (2) 두 번 실행: 멱등·prev 보존"
echo false > "$FK/running_alice"; echo 'alice:!x:19000:0:99999:7::1:' > "$FK/shadow_alice"      # 정지가 실제로 적용된 뒤의 모습
: > "$CL"; "$TOOL" suspend alice >/dev/null 2>&1; rc=$?
chk "rc 0·변경 호출 0건(이미 된 단계는 건너뜀)" bash -c "[ $rc = 0 ] && [ -z \"\$(grep -E '^(usermod|pkill|smbpasswd)|loginctl|docker (stop|start)|ALTER|COMMENT|curl|flock|tst-' '$CL' | grep -v 'tst-app-sync --list')\" ]"
chk "prev 는 최초 값 유지(잠김 아님·만료 없음·컨테이너 실행 중이었음)" bash -c "[ \"\$(python3 -I -c \"
import json;p=json.load(open('$ST/alice.json'))['prev'];print(p['account']['locked'],repr(p['account']['expire']),p['container'])\")\" = \"False '' True\" ]"

echo "== (3) 재개: prev 에 있던 것만 (alice)"
echo 'suspended:2026-01-01' > "$FK/comment_alice"; printf 'myapp alice killed port 8100\nthere carol active port 8110\nold alice killed port 8120\n' > "$FK/apps"
: > "$CL"; out="$("$TOOL" resume alice 2>&1)"; rc=$?; mut > "$T/mut3"
chk "rc 0·재개 완료" bash -c "[ $rc = 0 ] && grep -q '재개 완료' <<<"\$out""
chk "재개 순서(컨테이너→서비스→공개→계정)" in_order "$T/mut3" '^docker start dev-alice$' '^curl .* -X PUT .*/users/alice' '^smbpasswd -e -c .*smb.conf alice$' 'ALTER ROLE "alice" LOGIN' 'COMMENT ON ROLE "alice" IS NULL' \
  '^loginctl enable-linger alice$' '^systemctl --user -M alice@ start docker.service$' '^flock .*tst-paseo-caddy add alice$' '^tst-site-caddy add alice$' '^tst-app-sync --unkill myapp$' '^usermod -e  alice$' '^usermod -U alice$'
chk "원래 killed 였던 앱(old)·다른 회원 앱은 건드리지 않음·링크는 되돌리지 않음" bash -c "! grep -qE 'unkill (old|there)|member-link' '$T/mut3'"
chk "재개 직후 초기 비밀번호 만료 재점검(member-password expire alice — 표시 파일이 지워진 뒤 한 번)" bash -c "[ \"\$(grep -c '^tst-member-password expire alice\$' '$CL')\" = 1 ]"
chk "표시 파일 삭제·상태 active(prev 비움)" bash -c "[ ! -e '$FR/opt/tst/config/members/alice.suspended' ] && [ \"\$(python3 -I -c \"
import json;d=json.load(open('$ST/alice.json'));print(d['state'],d['prev'],d['steps'])\")\" = \"active {} {}\" ]"
: > "$CL"; "$TOOL" resume alice >/dev/null 2>&1; chk "이미 활성인 회원 재개: rc 0·호출 0건" bash -c "[ \$? = 0 ] && [ -z \"\$(mut)\" ]"
echo "   원래 꺼져 있던 것(bob): 컨테이너 중지·SFTPGo/Samba/rootless/Paseo/사이트/앱 없음·계정 이미 잠김·만료 20000일·DB 로그인 불가(주석 orig)"
: > "$CL"; "$TOOL" suspend bob >/dev/null 2>&1; rc=$?; mut > "$T/mut_bs"
chk "bob 정지: rc 0·docker stop 없음·SFTPGo/Samba/ALTER/linger 호출 없음·usermod -L 없음" bash -c "[ $rc = 0 ] && ! grep -qE 'docker stop|PUT|smbpasswd|ALTER|linger|usermod -L|flock|site-caddy|app-sync' '$T/mut_bs' && grep -q 'usermod -e 1 bob' '$T/mut_bs'"
echo 'suspended:2026-01-01' > "$FK/comment_bob"; : > "$CL"; "$TOOL" resume bob >/dev/null 2>&1; rc=$?; mut > "$T/mut_br"; d20000="$(date -u -d @$((20000*86400)) +%F)"
chk "bob 재개: 컨테이너 시작·잠금 해제·로그인 허용 호출 없음, 만료일 복원($d20000), 주석 orig 복원" bash -c "[ $rc = 0 ] && ! grep -qE 'docker start|usermod -U|LOGIN|smbpasswd|PUT|flock' '$T/mut_br' && grep -q 'usermod -e $d20000 bob' '$T/mut_br' && grep -q \"IS 'orig'\" '$T/mut_br'"

echo "== (4) 중간 단계 실패: 계속 진행·partial·비0·재시도"
setup; touch "$FK/fail_stop"; : > "$CL"
out="$("$TOOL" suspend alice 2>&1)"; rc=$?; mut > "$T/mut4"
chk "rc 1·메시지에 실패 단계(container)·계속 진행(뒤 단계 호출 있음)" bash -c "[ $rc = 1 ] && grep -q '부분 정지: 실패 단계 container' <<<"\$out" && grep -q 'tst-member-link revoke' '$T/mut4' && grep -q 'tst-site-caddy remove' '$T/mut4'"
chk "상태 partial·steps.container=fail" bash -c "[ \"\$(python3 -I -c \"
import json;d=json.load(open('$ST/alice.json'));print(d['state'],d['steps']['container'],d['steps']['links'])\")\" = 'partial fail ok' ]"
rm "$FK/fail_stop"; : > "$CL"; out="$("$TOOL" suspend alice 2>&1)"; rc=$?; mut > "$T/mut4b"
chk "재실행: 실패했던 container 만 재시도(docker stop 1회·다른 변경 호출 0건)·rc 0·suspended" bash -c "[ $rc = 0 ] && [ \"\$(cat '$T/mut4b')\" = 'docker stop dev-alice' ] && [ \"\$(python3 -I -c \"
import json;print(json.load(open('$ST/alice.json'))['state'])\")\" = suspended ]"
echo "   재개 중 실패: 표시 파일을 남기고 부분 재개 → 고친 뒤 재실행으로 완료"
touch "$FK/fail_start"; echo false > "$FK/running_alice"; echo 'suspended:x' > "$FK/comment_alice"; printf 'myapp alice killed port 8100\n' > "$FK/apps"
: > "$CL"; out="$("$TOOL" resume alice 2>&1)"; rc=$?
chk "rc 1·부분 재개(container)·표시 파일 유지·account 는 계속 진행" bash -c "[ $rc = 1 ] && grep -q '부분 재개: 실패 단계 container' <<<"\$out" && [ -e '$FR/opt/tst/config/members/alice.suspended' ] && grep -q 'usermod -U alice' '$CL'"
rm "$FK/fail_start"; : > "$CL"; "$TOOL" resume alice >/dev/null 2>&1; rc=$?
chk "재실행: docker start 만 다시·표시 파일 삭제·active" bash -c "[ $rc = 0 ] && [ \"\$(mut)\" = 'docker start dev-alice' ] && [ ! -e '$FR/opt/tst/config/members/alice.suspended' ] && [ \"\$(python3 -I -c \"
import json;print(json.load(open('$ST/alice.json'))['state'])\")\" = active ]"
echo "   SFTPGo PUT 실패도 같은 규칙"
setup; touch "$FK/fail_put"; out="$("$TOOL" suspend alice 2>&1)"; rc=$?
chk "rc 1·실패 단계 sftpgo·Samba 등 뒤 단계는 수행" bash -c "[ $rc = 1 ] && grep -q '실패 단계 sftpgo' <<<"\$out" && grep -q 'smbpasswd -d' '$CL'"

echo "== (5) 잘못된 ID·없는 회원·주입 문자열: 호출 0건"
setup; : > "$CL"; bad=0
for id in '../etc' 'Alice' 'a' 'alice;touch x' 'alice$(id)' '' ' alice' 'alice bob' '-x' 'alice`id`' "$(printf 'a%.0s' $(seq 40))"; do
  for c in suspend resume status; do "$TOOL" $c "$id" >/dev/null 2>&1; r=$?; [ $r = 2 ] || { bad=1; echo "   rc=$r: $c '$id'"; }; done
done
chk "형식이 틀린 ID 는 전부 rc 2" [ $bad = 0 ]
chk "호출 기록 0건·상태 폴더 비어 있음·표시 파일 없음" bash -c "[ ! -s '$CL' ] && [ -z \"\$(ls '$ST' 2>/dev/null)\" ] && [ -z \"\$(ls '$FR/opt/tst/config/members'/*.suspended 2>/dev/null)\" ]"
"$TOOL" suspend zed >/dev/null 2>&1; r1=$?; "$TOOL" resume zed >/dev/null 2>&1; r2=$?
chk "존재하지 않는 회원(홈 폴더 없음): rc 2·호출 0건" bash -c "[ $r1 = 2 ] && [ $r2 = 2 ] && [ ! -s '$CL' ]"
mkdir -p "$FR/srv/tst/users/ghost"; touch "$FK/noid_ghost"; : > "$CL"; "$TOOL" suspend ghost >/dev/null 2>&1; r=$?
chk "홈 폴더만 있고 id 가 실패하는 이름: rc 2·변경 호출 0건" bash -c "[ $r = 2 ] && [ -z \"\$(mut)\" ] && [ -z \"\$(ls '$ST' 2>/dev/null)\" ]"
: > "$CL"; for a in "suspend alice --reason hello" "suspend alice extra" "resume alice --json" "status alice --reason-file x" "frobnicate alice" "suspend" "suspend alice --reason-file"; do "$TOOL" $a >/dev/null 2>&1; [ $? = 2 ] || echo "   rc!=2: $a"; done
chk "알 수 없는 옵션·명령줄 사유·인자 오류는 rc 2·호출 0건" bash -c "[ ! -s '$CL' ]"
bash -c "grep -q 'if os.geteuid() != 0:' '$R/host/sbin/tst-member-suspend'" && ok "root 가 아니면 거부하는 검사 존재(시험용으로만 끔)" || ng "root 검사 없음"

echo "== (6) 사유 파일 형식"
setup; : > "$CL"; r6=0
printf '%0201d' 0 > "$T/r_long"; printf 'a\007b' > "$T/r_ctl"; printf 'line1\nline2\n' > "$T/r_nl"; printf 'x\377y' > "$T/r_bin"; head -c 5000 /dev/zero | tr '\0' a > "$T/r_big"; mkdir "$T/r_dir"; ln -s "$T/reason.txt" "$T/r_link"
for f in r_long r_ctl r_nl r_bin r_big r_dir r_link r_missing; do "$TOOL" suspend alice --reason-file "$T/$f" >/dev/null 2>&1; [ $? = 2 ] || { r6=1; echo "   거부 안 됨: $f"; }; done
chk "201자·제어문자·여러 줄·비 UTF-8·4KB 초과·디렉터리·심볼릭 링크·없는 파일 모두 rc 2" [ $r6 = 0 ]
chk "거부된 사유 파일: 호출 0건·상태 없음" bash -c "[ ! -s '$CL' ] && [ -z \"\$(ls '$ST' 2>/dev/null)\" ]"
printf '%0200d' 0 > "$T/r_200"; "$TOOL" suspend alice --reason-file "$T/r_200" >/dev/null 2>&1
chk "정확히 200자는 허용" bash -c "[ \"\$(python3 -I -c \"import json;print(len(json.load(open('$ST/alice.json'))['reason']))\")\" = 200 ]"
"$TOOL" status alice | grep -q '사유: 000' && ok "status 에 사유 표시" || ng "status 에 사유 없음"
: > "$T/r_empty"; setup; "$TOOL" suspend alice --reason-file "$T/r_empty" >/dev/null 2>&1; chk "빈 사유 파일은 허용(사유 빈 문자열)" bash -c "[ \"\$(python3 -I -c \"import json;print(repr(json.load(open('$ST/alice.json'))['reason']))\")\" = \"''\" ]"

echo "== (7) 상태 파일 권한·원자성"
setup; "$TOOL" suspend alice >/dev/null 2>&1
chk "상태 파일 0600·상태 폴더 0700" bash -c "[ \"\$(stat -c %a '$ST/alice.json')\" = 600 ] && [ \"\$(stat -c %a '$ST')\" = 700 ]"
chk "임시 파일 잔재 없음" bash -c "[ -z \"\$(ls '$ST' | grep -E '\.tmp$')\" ]"
chk "원자 교체(O_EXCL 임시 파일 → fsync → rename)" bash -c "grep -q 'O_EXCL, 0o600' '$R/host/sbin/tst-member-suspend' && grep -q 'os.fsync' '$R/host/sbin/tst-member-suspend' && grep -q 'os.rename(tmp, p)' '$R/host/sbin/tst-member-suspend'"
cp "$FR/bin/docker" "$T/docker.good"
mk "$FR/bin/docker" <<EOF
#!/bin/bash
sleep 0.2; exit 1
EOF
setup; ( for i in $(seq 1 40); do python3 -I -c "import json,os;p='$ST/alice.json';os.path.exists(p) and json.load(open(p))" 2>>"$T/poll.err" || echo BAD >> "$T/poll.err"; sleep 0.05; done ) & poller=$!
"$TOOL" suspend alice >/dev/null 2>&1; wait $poller; cp "$T/docker.good" "$FR/bin/docker"
chk "실행 중 상태 파일을 계속 읽어도 항상 유효한 JSON(부분 쓰기 없음)" bash -c "! grep -q BAD '$T/poll.err' 2>/dev/null"
echo '{손상' > "$ST/alice.json"; cp "$ST/alice.json" "$T/corrupt"; : > "$CL"; "$TOOL" suspend alice >/dev/null 2>&1; rc=$?
chk "손상된 상태 파일: 덮어쓰지 않고 rc 1·변경 호출 0건" bash -c "[ $rc = 1 ] && cmp -s '$ST/alice.json' '$T/corrupt' && [ -z \"\$(mut)\" ]"

echo "== (3b) 재잠금 호출이 실패해도 재개 결과는 그대로·도구가 없으면 호출 없음"
setup; "$TOOL" suspend alice >/dev/null 2>&1; printf '#!/bin/bash\nexit 1\n' > "$FR/usr/local/sbin/tst-member-password"; : > "$CL"; out="$("$TOOL" resume alice 2>&1)"; rc=$?
chk "member-password 실패: rc 0·경고·재개 완료" bash -c "[ $rc = 0 ] && grep -q '재개 완료' <<<"\$out" && grep -q '경고.*초기 비밀번호' <<<"\$out""
setup; "$TOOL" suspend alice >/dev/null 2>&1; rm -f "$FR/usr/local/sbin/tst-member-password"; : > "$CL"; "$TOOL" resume alice >/dev/null 2>&1
chk "member-password 도구가 없는 설치: 호출 없음·rc 0" bash -c "[ $? = 0 ] && ! grep -q member-password '$CL'"

echo "== (8) SFTPGo 키는 argv·환경·출력·상태에 없다"
setup; : > "$FK/curl_stdin"; out="$("$TOOL" suspend alice 2>&1)"; out2="$("$TOOL" status alice --json 2>&1)"
chk "호출 기록(argv)·도구 출력에 키 0건" bash -c "! grep -qF '$KEY' '$CL' && ! grep -qF '$KEY' <<<"\$out\$out2""
chk "자식 프로세스 환경변수에 키 0건" bash -c "! grep -qF '$KEY' '$FK/curl_env'"
chk "상태 파일에 키 0건" bash -c "! grep -rqF '$KEY' '$ST'"
chk "키는 curl -K - 로 표준입력에만 전달" bash -c "grep -qF 'X-SFTPGO-API-KEY: $KEY' '$FK/curl_stdin' && grep -q 'curl .* -K - ' '$CL'"
chk "도구 소스에 키 값·--header 인자 방식 없음" bash -c "! grep -qE '\"-H\"|--header' '$R/host/sbin/tst-member-suspend'"

echo "== (9) 선택 기능이 없는 설치(SFTPGo 키·Samba·Paseo·rootless·DB 없음)"
setup; rm -f "$FR/etc/tst/secrets/sftpgo-provisioner-api-key" "$FR/srv/tst/samba/smb.conf" "$FK/pg" "$FR/var/lib/systemd/linger/alice" "$FR/etc/caddy/members.d/alice.caddy"; : > "$CL"
out="$("$TOOL" suspend alice 2>&1)"; rc=$?
chk "rc 0·해당 단계는 skip(없음)·curl/smbpasswd/DB/linger/paseo 호출 없음" bash -c "[ $rc = 0 ] && grep -q 'skip. sftpgo — SFTPGo 없음' <<<"\$out" && ! grep -qE '^curl|smbpasswd|ALTER|linger|paseo-caddy' '$CL'"

echo "== 소스 검사"
chk "시스템 명령은 모두 상단 경로 변수(shell=False·절대 경로)" bash -c "! grep -nE 'shell=True|os\.system' '$R/host/sbin/tst-member-suspend' && grep -c 'run(\[' '$R/host/sbin/tst-member-suspend' >/dev/null"
chk "운영 코드에 시험 훅 환경변수 없음(os.environ·getenv 미사용)" bash -c "! grep -qE 'os\.environ|getenv' '$R/host/sbin/tst-member-suspend'"
finish
