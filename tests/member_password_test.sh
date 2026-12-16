#!/usr/bin/env bash
# 초기 비밀번호 만료·재발급(@@PFX@@-member-password) 시험 — 가짜 root·가짜 명령(호출 기록)으로 «실제 스크립트» 를 실행한다. 운영 경로·실제 chage/passwd 는 건드리지 않는다.
# 실행: bash kit/tests/member_password_test.sh
set -uo pipefail
source "$(dirname "$0")/admin_fake_lib.sh"
build_render "$T/r"; new_root "$T/r" "$T/fr"
TOOL="$FR/usr/local/sbin/tst-member-password"; CL="$FR/calls.log"; FK="$FR/fake"; ST="$FR/var/lib/tst/member-password.json"
SD="$FR/run/tst/member-secrets"; MD="$FR/opt/tst/config/members"; UR="$FR/srv/tst/users"
mkdir -p "$FK" "$FR/var/lib/tst/admin/members"
# 렌더된 도구의 환경 의존 경로(시스템 명령·/var/lib·/run·/etc·/opt)를 가짜 root 로 바꿔 복사 — 도구 코드는 그대로 실행된다
if [ -f "$R/host/sbin/tst-member-password" ]; then
  sed -E -e "s#/(opt|srv|run|etc)/tst#$FR/\1/tst#g" -e "s#/usr/local/sbin/tst#$FR/usr/local/sbin/tst#g" -e "s#\"/var/lib/tst#\"$FR/var/lib/tst#g" \
    -e "s#\"/usr/s?bin/([a-z-]+)\"#\"$FR/bin/\1\"#g" -e 's/if os\.geteuid\(\) != 0:/if False:/' "$R/host/sbin/tst-member-password" > "$TOOL"; chmod +x "$TOOL"
else : > "$TOOL"; fi
mk(){ sed "s#@FR@#$FR#g" > "$1"; chmod +x "$1"; }
LOGL='printf "%s\n" "$(basename "$0")${*:+ $*}" >> @FR@/calls.log'
mk "$FR/bin/getent" <<EOF
#!/bin/bash
$LOGL
case "\$1" in
  passwd) [ -e @FR@/fake/nouser_\$2 ] && exit 2; echo "\$2:x:1001:1001::/home/\$2:/bin/bash";;
  shadow) f=@FR@/fake/shadow_\$2; if [ -f \$f ]; then cat \$f; else echo "\$2:\\\$6\\\$salt\\\$hash:0:0:99999:7:::"; fi;;
  *) exit 2;;
esac
EOF
mk "$FR/bin/passwd" <<EOF
#!/bin/bash
$LOGL
[ -e @FR@/fake/fail_passwd ] && exit 1
f=@FR@/fake/shadow_\$2; [ -f \$f ] || echo "\$2:\\\$6\\\$salt\\\$hash:0:0:99999:7:::" > \$f
case "\$1" in -l) sed -i -E 's/^([^:]+):([^!])/\1:!\2/' \$f;; -u) sed -i -E 's/^([^:]+):!/\1:/' \$f;; esac
exit 0
EOF
mk "$FR/bin/chpasswd" <<EOF
#!/bin/bash
$LOGL
cat > @FR@/fake/chpasswd_in
[ -e @FR@/fake/fail_chpasswd ] && exit 1
exit 0
EOF
for n in chage usermod systemctl systemd-run; do mk "$FR/bin/$n" <<EOF
#!/bin/bash
$LOGL
[ -e @FR@/fake/fail_$n ] && exit 1
exit 0
EOF
done
mk "$FR/bin/date" <<EOF
#!/bin/bash
$LOGL
cat @FR@/fake/now
EOF
mk "$FR/usr/local/sbin/tst-member-link" <<EOF
#!/bin/bash
$LOGL
[ -e @FR@/fake/fail_link ] && { echo "실패: 링크 서비스 계정이 없습니다" >&2; exit 1; }
[ "\$1" = issue ] && echo "https://example.org/start/FAKELINKTOKEN0001"
exit 0
EOF
T0=1796000000; DAY=86400
setnow(){ echo "$1" > "$FK/now"; }
iso(){ /usr/bin/date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ; }
# 시나리오: alice(방금 만든 회원)·dave(기능 이전에 만든 옛 회원)·bob(이미 비밀번호 바꿈)·carol(정지)·erin(삭제 예정)·adm(관리자)·tst-agent(에이전트)
setup(){
  rm -rf "$FK" "$ST" "$CL" "$SD" "$MD" "$UR" "$FR/var/lib/tst/admin/members"/*; mkdir -p "$FK" "$SD" "$MD" "$UR" "$FR/var/lib/tst/admin/members" "$(dirname "$ST")"
  printf 'USER_ROOT_BASE=%s\n' "$UR" > "$FR/opt/tst/config/dev-container.env"
  printf "ADMIN_USER=adm\nINITIAL_PASSWORD_DAYS=${1-7}\nONBOARD_LINK_TTL_HOURS=24\n${2+RESET_PASSWORD_HOURS=$2\n}" > "$FR/etc/tst/site.env"
  for u in alice dave bob carol erin adm tst-agent; do mkdir -p "$UR/$u"; done
  echo 'bob:$6$salt$hash:19000:0:99999:7:::' > "$FK/shadow_bob"
  printf '{"username":"alice","email":"a@example.org","created_at":"%s"}\n' "$(iso $T0)" > "$MD/alice.json"
  printf '{"username":"dave","email":"d@example.org","created_at":"2026-01-01T00:00:00Z"}\n' > "$MD/dave.json"
  : > "$MD/carol.suspended"; echo '{"state":"pending_delete"}' > "$FR/var/lib/tst/admin/members/erin.lifecycle.json"
  setnow $T0
}
st(){ python3 -I -c "import json,sys;d=json.load(open('$ST'));v=eval(sys.argv[1]);print(*v) if isinstance(v,tuple) else print(v)" "$1"; }
jst(){ "$TOOL" status --json 2>/dev/null | python3 -I -c "import json,sys;d=json.load(sys.stdin);v=eval(sys.argv[1]);print(*v) if isinstance(v,tuple) else print(v)" "$1"; }
locks(){ grep -E '^passwd -l ' "$CL" 2>/dev/null | sort | tr '\n' ' '; }
in_order(){ local f="$1" n=0 re l; shift; for re in "$@"; do l=$(awk -v n=$n -v re="$re" 'NR>n && $0 ~ re {print NR; exit}' "$f"); [ -n "$l" ] || { echo "   순서 어긋남: $re (앞 단계 줄 $n)"; return 1; }; n=$l; done; }
export -f in_order
out=""; PW=""; export out PW TOOL ST CL FK FR T0 DAY
export -f st jst locks

echo "== (1) 기준 시각이 없을 때 status — 모두 «지금부터 7일» (읽기 전용)"
setup; out="$("$TOOL" status 2>&1)"; rc=$?
chk "rc 0" test "$rc" = 0
chk "alice·dave 사용 전 7일 남음" bash -c "grep -E '^alice .*사용 전 7일 남음' <<<\"\$out\" && grep -E '^dave .*사용 전 7일 남음' <<<\"\$out\""
chk "bob 변경됨" bash -c "grep -E '^bob .*변경됨' <<<\"\$out\""
chk "carol(정지)·erin(삭제 예정) 제외" bash -c "grep -E '^carol .*제외' <<<\"\$out\" && grep -E '^erin .*제외' <<<\"\$out\""
chk "관리자·에이전트 계정은 나열하지 않음" bash -c "! grep -E '^(adm|tst-agent) ' <<<\"\$out\""
chk "status 는 상태 파일을 만들지 않고 변경 명령도 부르지 않는다" bash -c "[ ! -e '$ST' ] && ! grep -qE '^(passwd|chage|chpasswd|usermod|systemd-run) ' '$CL'"
chk "status --json: days=7·alice pending 7·bob changed" bash -c "[ \"\$(jst \"d['days'],d['members']['alice']['state'],d['members']['alice']['days_left'],d['members']['bob']['state'],d['members']['carol']['state']\")\" = \"7 pending 7 changed excluded\" ]"
chk "status alice (한 명)" bash -c "'$TOOL' status alice | grep -q '사용 전 7일 남음' && ! '$TOOL' status alice | grep -q bob"
"$TOOL" status zed >/dev/null 2>&1; chk "없는 회원 status → rc 2" test "$?" = 2

echo "== (2) 첫 expire: 기준 시각(since)만 기록하고 아무도 잠그지 않는다(옛 회원 일괄 잠금 방지)"
setup; setnow $((T0 + 400*DAY)); out="$("$TOOL" expire 2>&1)"; rc=$?
chk "rc 0·잠금 0건(1년 넘은 옛 회원 dave 도 안 잠김)" bash -c "[ $rc = 0 ] && [ -z \"\$(locks)\" ]"
chk "since 기록" bash -c "[ \"\$(st \"d['since']\")\" = $((T0 + 400*DAY)) ]"

echo "== (3) 만료 경계: N일 직전은 그대로, N일째에 잠금"
setup; "$TOOL" expire >/dev/null 2>&1; : > "$CL"
setnow $((T0 + 7*DAY - 1)); "$TOOL" expire >/dev/null 2>&1
chk "7일에서 1초 전: 잠금 0건" bash -c "[ -z \"\$(locks)\" ]"
chk "그 시점 status: alice 사용 전 1일 남음" bash -c "'$TOOL' status alice | grep -q '사용 전 1일 남음'"
setnow $((T0 + 7*DAY)); out="$("$TOOL" expire 2>&1)"; rc=$?
chk "7일 정각: alice·dave 만 passwd -l" bash -c "[ $rc = 0 ] && [ \"\$(locks)\" = 'passwd -l alice passwd -l dave ' ]"
chk "bob(변경됨)·carol(정지)·erin(삭제 예정)·adm·tst-agent 는 건드리지 않음" bash -c "! grep -E '^passwd .* (bob|carol|erin|adm|tst-agent)\$' '$CL'"
chk "passwd -l 만 쓰고 usermod·chage(-E 포함)는 한 번도 부르지 않음" bash -c "! grep -qE '^(usermod|chage) ' '$CL'"
chk "잠금 사유·시각 기록(alice)" bash -c "[ \"\$(st \"d['members']['alice']['locked_at'],d['members']['alice']['lock_reason']\")\" = \"$((T0 + 7*DAY)) expired\" ]"
chk "status: alice 만료됨(잠금)" bash -c "'$TOOL' status alice | grep -q '만료됨(잠금)'"
chk "계정 만료일(shadow 8번째 필드)·계정 잠금(usermod)은 안 바뀜" bash -c "[ -z \"\$(awk -F: '{print \$8}' '$FK/shadow_alice')\" ]"
sum1="$(md5sum < "$ST")"; : > "$CL"; setnow $((T0 + 9*DAY)); "$TOOL" expire >/dev/null 2>&1
chk "두 번째 실행(멱등): 추가 passwd 호출 0건·상태 파일 불변" bash -c "[ -z \"\$(locks)\" ] && [ \"$sum1\" = \"\$(md5sum < '$ST')\" ]"

echo "== (4) 만료 임박(2일 이내)"
setup; "$TOOL" expire >/dev/null 2>&1; setnow $((T0 + 4*DAY)); chk "4일째: 임박 아님" bash -c "[ \"\$(jst \"d['counts']['imminent']\")\" = 0 ]"
setnow $((T0 + 5*DAY)); out="$("$TOOL" status 2>&1)"
chk "5일째: 임박 2명(alice·dave)·목록에 표시" bash -c "[ \"\$(jst \"d['counts']['imminent']\")\" = 2 ] && grep -E '만료 임박.*alice' <<<\"\$out\""

echo "== (5) 실패하면 계속하고 rc 1·성공한 것만 기록"
setup; "$TOOL" expire >/dev/null 2>&1; setnow $((T0 + 8*DAY)); touch "$FK/fail_passwd"; "$TOOL" expire >/dev/null 2>&1; rc=$?
chk "passwd 실패 → rc 1·locked_at 기록 없음" bash -c "[ $rc = 1 ] && [ \"\$(st \"'alice' in d['members'] and d['members']['alice'].get('locked_at')\")\" != $((T0+8*DAY)) ]"

echo "== (6) INITIAL_PASSWORD_DAYS: 0=끔·잘못된 값=기본 7+경고·경계 1/90"
setup 0; "$TOOL" expire >/dev/null 2>&1; setnow $((T0 + 100*DAY)); out="$("$TOOL" expire 2>&1)"; rc=$?
chk "0: 끔 — rc 0·잠금 0건·«끔» 안내" bash -c "[ $rc = 0 ] && [ -z \"\$(locks)\" ] && grep -q '끔' <<<\"\$out\""
chk "0: status 에 끔 표시" bash -c "'$TOOL' status alice | grep -q '끔'"
for bad in abc 91 -1 1.5 '' 007x; do
  setup "$bad"; "$TOOL" expire >/dev/null 2>&1; : > "$CL"; setnow $((T0 + 7*DAY)); out="$("$TOOL" expire 2>&1)"
  if [ -z "$bad" ]; then chk "빈 값: 기본 7일(경고 없음)" bash -c "[ \"\$(locks)\" = 'passwd -l alice passwd -l dave ' ] && ! grep -q '경고' <<<\"\$out\""
  else chk "잘못된 값 '$bad': 기본 7일 적용 + 경고" bash -c "[ \"\$(locks)\" = 'passwd -l alice passwd -l dave ' ] && grep -q '경고.*INITIAL_PASSWORD_DAYS' <<<\"\$out\""; fi
done
setup 1; "$TOOL" expire >/dev/null 2>&1; : > "$CL"; setnow $((T0 + DAY - 1)); "$TOOL" expire >/dev/null 2>&1; chk "1일: 하루 직전 잠금 0건" bash -c "[ -z \"\$(locks)\" ]"
setnow $((T0 + DAY)); "$TOOL" expire >/dev/null 2>&1; chk "1일: 하루째 잠금" bash -c "[ \"\$(locks)\" = 'passwd -l alice passwd -l dave ' ]"
setup 90; "$TOOL" expire >/dev/null 2>&1; : > "$CL"; setnow $((T0 + 89*DAY)); "$TOOL" expire >/dev/null 2>&1; chk "90: 89일째 잠금 0건" bash -c "[ -z \"\$(locks)\" ]"
setnow $((T0 + 90*DAY)); "$TOOL" expire >/dev/null 2>&1; chk "90: 90일째 잠금" bash -c "[ \"\$(locks)\" = 'passwd -l alice passwd -l dave ' ]"

echo "== (7) reset: 새 비밀번호·잠금 해제·기준 시각·링크 갱신·비밀 비출력 (비밀은 --secret-fd 로만)"
setup; "$TOOL" expire >/dev/null 2>&1; setnow $((T0 + 7*DAY)); "$TOOL" expire >/dev/null 2>&1; : > "$CL"; setnow $((T0 + 8*DAY))
echo 'alice:!$6$salt$hash:0:0:99999:7:::' > "$FK/shadow_alice"      # 잠금 상태
out="$("$TOOL" reset alice --secret-fd 3 3>"$T/secret.out" 2>&1)"; rc=$?
PW="$(sed -n 's/^alice://p' "$FK/chpasswd_in" 2>/dev/null | head -1)"
chk "rc 0" test "$rc" = 0
chk "새 비밀번호: 12자·헷갈리는 문자 없는 알파벳(기존 member-add 와 같은 방식)" bash -c "[[ '$PW' =~ ^[ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789]{12}\$ ]]"
chk "호출 순서(chpasswd → chage -d 0 → passwd -u → 링크 발급 → 봉인 예약)" in_order "$CL" '^chpasswd$' '^chage -d 0 alice$' '^passwd -u alice$' '^tst-member-link issue alice --machine$' '^systemd-run .*tst-onboarding-seal-alice'
chk "passwd -l·usermod·chage -E 호출 없음" bash -c "! grep -qE '^(usermod|chage -E|passwd -l)' '$CL' && ! grep -E '^chage ' '$CL' | grep -vq -- '-d 0 alice'"
chk "잠금 해제됨(shadow 에 ! 없음)" bash -c "! grep -q ':!' '$FK/shadow_alice'"
chk "상태: 기준 시각 갱신·잠금 기록 제거" bash -c "[ \"\$(st \"d['members']['alice']['issued'],d['members']['alice'].get('locked_at')\")\" = \"$((T0 + 8*DAY)) None\" ]"
chk "status: 다시 사용 전 6시간 남음(재발급 기본 6시간)" bash -c "'$TOOL' status alice | grep -q '사용 전 6시간 남음'"
chk "비밀 채널(fd 3): 1행=비밀번호·2행에 새 링크" bash -c "[ \"\$(sed -n 1p '$T/secret.out')\" = '$PW' ] && sed -n 2p '$T/secret.out' | grep -q 'https://example.org/start/FAKELINKTOKEN0001'"
chk "표준 출력·오류에 비밀번호·링크 토큰 없음" bash -c "! grep -qF '$PW' <<<\"\$out\" && ! grep -q FAKELINKTOKEN <<<\"\$out\""
chk "호출 기록(argv)에 비밀번호 없음" bash -c "! grep -qF '$PW' '$CL'"
leak="$(grep -rlF "$PW" "$FR" "$T" 2>/dev/null | grep -vE "/fake/chpasswd_in\$|/secret\.out\$|/member-secrets/alice\.password\$" || true)"
chk "가짜 root·임시 폴더 어느 파일에도 비밀번호 없음(허용: 링크용 /run 비밀 파일·fd 3 캡처·가짜 chpasswd 입력)" test -z "$leak"
chk "링크용 비밀 파일은 root 600 이고 내용이 새 비밀번호(봉인 때 지워짐)" bash -c "[ \"\$(stat -c %a '$SD/alice.password')\" = 600 ] && [ \"\$(cat '$SD/alice.password')\" = '$PW' ]"
chk "안내: 첫 로그인 변경·N시간 기한 문구" bash -c "grep -q '6시간 안에' <<<\"\$out\""
# 터미널 표시(--secret-fd 없음): 비밀은 표준 출력에 «한 번만»
setup; "$TOOL" expire >/dev/null 2>&1; out="$("$TOOL" reset alice 2>/dev/null)"; PW="$(sed -n 's/^alice://p' "$FK/chpasswd_in" | head -1)"
chk "터미널 모드: 비밀번호가 표준 출력에 정확히 1번" bash -c "[ \"\$(grep -oF '$PW' <<<\"\$out\" | wc -l)\" = 1 ]"
chk "터미널 모드에서도 호출 기록·상태 파일에는 없음" bash -c "! grep -qF '$PW' '$CL' '$ST'"
# --no-link: 링크를 만들지 않고 옛 링크는 폐기
setup; "$TOOL" expire >/dev/null 2>&1; : > "$CL"; "$TOOL" reset alice --secret-fd 3 --no-link 3>"$T/secret2.out" >/dev/null 2>&1
chk "--no-link: 옛 링크 폐기(revoke)·발급(issue) 안 함·비밀 채널은 비밀번호 1행뿐" bash -c "grep -q '^tst-member-link revoke alice' '$CL' && ! grep -q '^tst-member-link issue' '$CL' && [ \"\$(wc -l < '$T/secret2.out')\" = 1 ]"
# 링크 실패: 경고하고 재발급 자체는 성공
setup; "$TOOL" expire >/dev/null 2>&1; touch "$FK/fail_link"; out="$("$TOOL" reset alice --secret-fd 3 3>"$T/secret3.out" 2>&1)"; rc=$?
chk "링크 서비스 실패: rc 0·경고·비밀번호는 비밀 채널로 나옴" bash -c "[ $rc = 0 ] && grep -q '경고.*링크' <<<\"\$out\" && [ -s '$T/secret3.out' ]"

echo "== (8) reset 거부(rc 2, 아무것도 바꾸지 않음)"
setup; : > "$CL"
for who in carol erin adm tst-agent zed 'A!' ''; do
  out="$("$TOOL" reset $who 2>&1)"; rc=$?
  chk "reset '$who' → rc 2" test "$rc" = 2
done
chk "거부한 동안 변경 명령 0건" bash -c "! grep -qE '^(passwd|chage|chpasswd|usermod|systemd-run|tst-member-link) ' '$CL'"
"$TOOL" reset 2>/dev/null; chk "인자 없음 → rc 2" test "$?" = 2
"$TOOL" bogus 2>/dev/null; chk "알 수 없는 명령 → rc 2" test "$?" = 2
setup; touch "$FK/fail_chpasswd"; : > "$CL"; out="$("$TOOL" reset alice --secret-fd 3 3>"$T/s4.out" 2>&1)"; rc=$?
chk "chpasswd 실패: rc 1·chage·링크 호출 없음·비밀 파일 남지 않음" bash -c "[ $rc = 1 ] && ! grep -qE '^(chage|tst-member-link)' '$CL' && [ ! -e '$SD/alice.password' ]"

echo "== (9) 만료 대상에서 제외되는 회원은 expire 가 건드리지 않음 — 정지·삭제 상태 파일 변형"
setup; "$TOOL" expire >/dev/null 2>&1; echo '{손상' > "$FR/var/lib/tst/admin/members/alice.lifecycle.json"; : > "$CL"; setnow $((T0 + 8*DAY)); "$TOOL" expire >/dev/null 2>&1
chk "수명주기 파일이 깨진 회원은 «알 수 없음» 으로 보고 잠그지 않는다(보수적)" bash -c "! grep -qE '^passwd -l alice' '$CL' && grep -qE '^passwd -l dave' '$CL'"
setup; "$TOOL" expire >/dev/null 2>&1; : > "$CL"; setnow $((T0 + 8*DAY)); : > "$MD/dave.suspended"; "$TOOL" expire >/dev/null 2>&1
chk "정지 표시 파일(.suspended)이 있는 회원은 잠그지 않음" bash -c "! grep -qE '^passwd -l dave' '$CL' && grep -qE '^passwd -l alice' '$CL'"
setup; "$TOOL" expire >/dev/null 2>&1; python3 -I -c "
import json;d=json.load(open('$ST'));d['members']['zed']={'issued':1};json.dump(d,open('$ST','w'))"; "$TOOL" expire >/dev/null 2>&1
chk "더 이상 회원이 아닌 ID 의 상태는 정리됨(재생성 회원이 옛 기준을 물려받지 않게)" bash -c "[ \"\$(st \"'zed' in d['members']\")\" = False ]"
setup; "$TOOL" expire >/dev/null 2>&1; python3 -I -c "
import json;d=json.load(open('$ST'));d['members']['alice']={'issued':$((T0 - 300*DAY)),'locked_at':$((T0 - 290*DAY)),'lock_reason':'expired'};json.dump(d,open('$ST','w'))"
chk "회원 생성 시각이 상태의 옛 기준보다 늦으면(같은 ID 재생성) 생성 시각이 기준" bash -c "'$TOOL' status alice | grep -q '사용 전 7일 남음'"

echo "== (11) doctor 집계(회원 이름 없음)·첫 로그인 안내 문구(N일·0=끔·잘못된 값)"
awk '/^if \[ -x "\/usr\/local\/sbin\/\$PFX-member-password" \]/,/^fi$/' "$R/host/sbin/tst-doctor" | sed "s#/usr/local/sbin/\$PFX-member-password#$T/fakempw#g" > "$T/doc.sh"
chk "doctor 블록 추출·문법" bash -c "[ -s '$T/doc.sh' ] && bash -n '$T/doc.sh'"
dr(){ printf '#!/bin/sh\n%s\n' "$1" > "$T/fakempw"; chmod +x "$T/fakempw"; PFX=tst bash -c 'pass(){ echo "PASS $*"; }; wrn(){ echo "WARN $*"; }; source "$1"' _ "$T/doc.sh"; }
o="$(dr "echo '{\"days\":7,\"counts\":{\"expired\":2,\"due\":1,\"imminent\":4},\"members\":{\"alice\":{\"state\":\"expired\"}}}'")"
chk "doctor: 만료·만료 대상 3명·임박 4명·기한 7일을 집계로 표시(PASS=정보)·회원 이름 없음" bash -c "grep -q '^PASS .*7일.*3명.*4명' <<<\"\$1\" && ! grep -q alice <<<\"\$1\"" _ "$o"
o="$(dr "echo '{\"days\":0,\"counts\":{\"expired\":0,\"due\":0,\"imminent\":0},\"members\":{}}'")"; chk "doctor: 0 이면 «꺼짐»" bash -c "grep -q '^PASS .*꺼짐' <<<\"\$1\"" _ "$o"
o="$(dr "exit 1")"; chk "doctor: 도구 실패면 경고(추측하지 않음)" bash -c "grep -q '^WARN .*읽지 못' <<<\"\$1\"" _ "$o"
nt(){ printf 'INITIAL_PASSWORD_DAYS=%s\n' "$1" > "$T/site.env"; sed -e "s#/etc/tst/site.env#$T/site.env#" -e 's#^\[ -d "/srv/tst/users/\$USER_NAME" \] || exit 0#:#' -e 's#^\[ "\$LAST_CHANGE" = "0" \] || exit 0#:#' "$R/host/sbin/tst-first-login-notice" > "$T/notice.sh"; PAM_USER=zz sh "$T/notice.sh"; }
for v in "" 14 abc 99; do exp=7; [ "$v" = 14 ] && exp=14; chk "첫 로그인 안내('$v') → ${exp}일 + 잠금·재발급 문구" bash -c "grep -q '발급 후 ${exp}일 안에 변경' <<<\"\$1\" && grep -q '비밀번호 로그인이 잠깁니다' <<<\"\$1\" && grep -q '재발급' <<<\"\$1\"" _ "$(nt "$v")"; done
chk "첫 로그인 안내(0=끔): 기한 문구 없음·기존 안내는 그대로" bash -c "! grep -q '발급 후' <<<\"\$1\" && grep -q '처음 로그인하셨습니다' <<<\"\$1\"" _ "$(nt 0)"

echo "== (12) expire <ID>(한 회원만)·forget <ID>(기록만 지움)"
setup; "$TOOL" expire >/dev/null 2>&1; setnow $((T0 + 8*DAY)); : > "$CL"; "$TOOL" expire alice >/dev/null 2>&1; rc=$?
chk "expire alice: alice 만 passwd -l(dave 는 대상이어도 건드리지 않음)" bash -c "[ $rc = 0 ] && [ \"\$(locks)\" = 'passwd -l alice ' ]"
"$TOOL" expire 'A!' >/dev/null 2>&1; chk "expire 형식 밖 ID → rc 2" test "$?" = 2
setup; "$TOOL" expire >/dev/null 2>&1; python3 -I -c "
import json;d=json.load(open('$ST'));d['members']['zed']={'issued':1};json.dump(d,open('$ST','w'))"; "$TOOL" expire alice >/dev/null 2>&1
chk "expire <ID> 는 다른 ID 기록을 정리하지 않는다(전체 점검만 정리)" bash -c "[ \"\$(st \"'zed' in d['members']\")\" = True ]"
"$TOOL" forget zed >/dev/null 2>&1; rc=$?
chk "forget zed: rc 0·그 기록만 삭제" bash -c "[ $rc = 0 ] && [ \"\$(st \"'zed' in d['members']\")\" = False ]"
sum1="$(md5sum < "$ST")"; "$TOOL" forget zed >/dev/null 2>&1; chk "forget 멱등(없는 ID 도 rc 0·파일 불변)" bash -c "[ $? = 0 ] && [ '$sum1' = \"\$(md5sum < '$ST')\" ]"
"$TOOL" forget 'A!' >/dev/null 2>&1; chk "forget 형식 밖 ID → rc 2" test "$?" = 2
"$TOOL" forget >/dev/null 2>&1; chk "forget 인자 없음 → rc 2" test "$?" = 2

echo "== (13) 회원 삭제(member-remove) 뒤 잔여물 정리 — 두 경로(직접·lifecycle final-delete)가 같은 스크립트를 부른다"
RM="$R/host/scripts/tst-member-remove"
awk '/^# 잔여물 정리/{f=1} f{print} /member-password.*forget/{if(f) exit}' "$RM" | sed -e "s#/var/lib/tst#$FR/var/lib/tst#g" -e "s#/opt/tst#$FR/opt/tst#g" -e "s#/usr/local/sbin/tst-member-password#$T/fake_mp#g" > "$T/residue.sh"
chk "잔여물 정리 블록이 렌더된 member-remove 에 있다" bash -c "[ -s '$T/residue.sh' ] && bash -n '$T/residue.sh' && grep -q 'rm -f \"[^\"]*admin/members/\\\${USERNAME}.json\"' '$RM'"
chk "member-remove 가 lifecycle final-delete 의 REMOVE 대상이다(두 경로 동일)" bash -c "grep -q 'REMOVE, MAINTENANCE = \"/usr/local/sbin\|REMOVE, MAINTENANCE = \"/opt/tst/scripts/tst-member-remove\"' '$R/host/sbin/tst-member-lifecycle'"
setup; AM="$FR/var/lib/tst/admin/members"; : > "$AM/alice.json"; : > "$AM/alice.lock"; : > "$AM/bob.json"; : > "$AM/bob.lock"; : > "$AM/alice.lifecycle.json"; : > "$AM/bob.lifecycle.json"; : > "$MD/alice.suspended"; : > "$MD/bob.suspended"
printf '#!/bin/bash\n%s\n' "$LOGL" | sed "s#@FR@#$FR#g" > "$T/fake_mp"; chmod +x "$T/fake_mp"; : > "$CL"
USERNAME=alice bash -c 'source "$1"' _ "$T/residue.sh"; rc=$?
chk "삭제한 회원(alice)의 정지 상태 파일·잠금 파일 제거·다른 회원(bob)은 그대로" bash -c "[ $rc = 0 ] && [ ! -e '$AM/alice.json' ] && [ ! -e '$AM/alice.lock' ] && [ -e '$AM/bob.json' ] && [ -e '$AM/bob.lock' ]"
chk "정지 표시(.suspended)·수명주기 기록(lifecycle.json)도 제거·다른 회원(bob) 것은 그대로" bash -c "[ ! -e '$AM/alice.lifecycle.json' ] && [ ! -e '$MD/alice.suspended' ] && [ -e '$AM/bob.lifecycle.json' ] && [ -e '$MD/bob.suspended' ]"
chk "봉인 예약 타이머 중지(<pfx>-onboarding-seal-alice.timer 와 -alice-*.timer 만)" bash -c "grep -q '^systemctl stop tst-onboarding-seal-alice.timer tst-onboarding-seal-alice-\*.timer\$' '$CL' && ! grep -q 'seal-bob' '$CL'"
chk "초기 비밀번호 기한 기록 정리 호출(member-password forget alice)" grep -q '^fake_mp forget alice$' "$CL"
rm -f "$T/fake_mp"; USERNAME=alice bash -c 'source "$1"' _ "$T/residue.sh"; chk "member-password 도구가 없어도 삭제는 계속(rc 0)" test "$?" = 0

echo "== (14) 안내 화면의 기한 문구(링크 화면·관리자 전달 화면)"
LSV="$R/host/sbin/tst-link-server"
lsr(){ printf 'INITIAL_PASSWORD_DAYS=%s\n' "$1" > "$T/ls.env"; python3 -I - "$LSV" "$T/ls.env" <<'PY'
import importlib.machinery, importlib.util, sys
l = importlib.machinery.SourceFileLoader("ls", sys.argv[1]); sp = importlib.util.spec_from_loader("ls", l); m = importlib.util.module_from_spec(sp); l.exec_module(m)
m.SITE = sys.argv[2]
print(m.reveal_body({"user": "alice", "password": "Pw12345678ab", "ssh": "ssh alice@h", "portal": "", "pairing_url": "", "qr_png_b64": ""}))
PY
}
for v in "" 14 abc 99; do exp=7; [ "$v" = 14 ] && exp=14; chk "링크 화면('$v'): 발급 후 ${exp}일 + 잠금·재발급 요청 문구" bash -c "grep -q '발급 후 ${exp}일 안에' <<<\"\$1\" && grep -q '비밀번호 로그인이 잠깁니다' <<<\"\$1\" && grep -q '재발급' <<<\"\$1\"" _ "$(lsr "$v")"; done
chk "링크 화면(0=끔): 기한 문구 없음·기존 안내는 그대로" bash -c "! grep -q '발급 후' <<<\"\$1\" && grep -q 'Paseo 만 쓰신다면' <<<\"\$1\"" _ "$(lsr 0)"
rm -f "$T/ls.env"; chk "site.env 가 없으면 기본 7일" bash -c "python3 -I - '$LSV' '$T/none.env' <<'PY' | grep -q '발급 후 7일 안에'
import importlib.machinery, importlib.util, sys
l = importlib.machinery.SourceFileLoader('ls', sys.argv[1]); sp = importlib.util.spec_from_loader('ls', l); m = importlib.util.module_from_spec(sp); l.exec_module(m)
m.SITE = sys.argv[2]
print(m.reveal_body({'user': 'alice', 'password': 'x', 'ssh': '', 'portal': '', 'pairing_url': '', 'qr_png_b64': ''}))
PY"

echo "== (15) 같은 ID 로 다시 만들 때 옛 잔여물(.suspended·lifecycle 기록)이 정지·삭제로 오인되지 않게"
setup; : > "$FR/var/lib/tst/admin/members/dave.lifecycle.json"
lcw(){ printf '{"state":"deleted","deleted_ts":%s}\n' "$2" > "$FR/var/lib/tst/admin/members/$1.lifecycle.json"; }
lcw alice $((T0 - DAY)); o="$("$TOOL" status alice)"; grep -q '사용 전 7일 남음' <<<"$o"; chk "excluded: 삭제 기록(deleted_ts)보다 나중에 만든 같은 ID 는 제외하지 않음(생성 T0 > 삭제 T0-1일)" test "$?" = 0
lcw alice $((T0 + DAY)); o="$("$TOOL" status alice)"; grep -q "제외" <<<"$o"; chk "excluded: 삭제 시각이 생성 시각보다 나중이면(방금 삭제 중) 계속 제외" test "$?" = 0
printf '{"state":"deleted"}\n' > "$FR/var/lib/tst/admin/members/alice.lifecycle.json"; o="$("$TOOL" status alice)"; grep -q '제외' <<<"$o"; chk "excluded: deleted 인데 삭제 시각 필드가 없으면 보수적으로 제외" test "$?" = 0
printf '{"state":"pending_delete","deleted_ts":1}\n' > "$FR/var/lib/tst/admin/members/alice.lifecycle.json"; o="$("$TOOL" status alice)"; grep -q '제외' <<<"$o"; chk "excluded: pending_delete 는 deleted_ts 가 있어도 제외(deleted 만 예외)" test "$?" = 0
MA="$R/host/scripts/tst-member-add"
awk '/^# 같은 ID 의 옛 잔여물/{f=1} f{print} f&&/^fi$/{exit}' "$MA" | sed -e "s#/var/lib/tst#$FR/var/lib/tst#g" -e "s#/opt/tst#$FR/opt/tst#g" -e "s#/usr/local/sbin/tst-member-password#$T/fake_mp#g" > "$T/addres.sh"
chk "member-add 잔여물 정리 블록이 있다(문법 통과)" bash -c "[ -s '$T/addres.sh' ] && bash -n '$T/addres.sh'"
ln_res=$(grep -n '^# 같은 ID 의 옛 잔여물' "$MA" | head -1 | cut -d: -f1); ln_meta=$(grep -n 'member metadata already exists' "$MA" | head -1 | cut -d: -f1)
ln_rsv=$(grep -n '예약된 ID' "$MA" | head -1 | cut -d: -f1); ln_dup=$(grep -n '이미 등록된 이메일' "$MA" | head -1 | cut -d: -f1); ln_add=$(grep -n 'ai-user-add\|tst-user-add' "$MA" | head -1 | cut -d: -f1)
chk "순서: 예약어·이메일 중복·회원 메타 존재 검사를 모두 통과한 뒤, 계정 생성 전에 정리" bash -c "[ -n '$ln_res' ] && [ '$ln_res' -gt '$ln_meta' ] && [ '$ln_res' -gt '$ln_rsv' ] && [ '$ln_res' -gt '$ln_dup' ] && [ '$ln_res' -lt '$ln_add' ]"
mkdir -p "$T/bin_absent" "$T/bin_present"; printf '#!/bin/sh\nexit 1\n' > "$T/bin_absent/id"; printf '#!/bin/sh\nexit 0\n' > "$T/bin_present/id"; chmod +x "$T/bin_absent/id" "$T/bin_present/id"
AM="$FR/var/lib/tst/admin/members"
stale(){ for u in alice bob; do : > "$MD/$u.suspended"; : > "$AM/$u.json"; : > "$AM/$u.lock"; printf '{"state":"deleted","deleted_ts":%s}\n' $((T0 + DAY)) > "$AM/$u.lifecycle.json"; done; "$TOOL" expire >/dev/null 2>&1; python3 -I -c "
import json;d=json.load(open('$ST'));d['members']['alice']={'issued':1};d['members']['bob']={'issued':1};json.dump(d,open('$ST','w'))"; }
setup; stale; : > "$CL"; printf '#!/bin/bash\n%s\n' "$LOGL" | sed "s#@FR@#$FR#g" > "$T/fake_mp"; chmod +x "$T/fake_mp"
USERNAME=alice MEMBER_META_BASE="$MD" PATH="$T/bin_absent:$PATH" bash "$T/addres.sh"; rc=$?
chk "계정이 없는 ID(삭제 뒤 재생성): alice 의 .suspended·정지 상태 json·lock·lifecycle 기록 제거" bash -c "[ $rc = 0 ] && [ ! -e '$MD/alice.suspended' ] && [ ! -e '$AM/alice.json' ] && [ ! -e '$AM/alice.lock' ] && [ ! -e '$AM/alice.lifecycle.json' ]"
chk "다른 회원(bob)의 파일·기록은 그대로" bash -c "[ -e '$MD/bob.suspended' ] && [ -e '$AM/bob.json' ] && [ -e '$AM/bob.lock' ] && [ -e '$AM/bob.lifecycle.json' ]"
chk "초기 비밀번호 기한 기록 정리 호출(member-password forget alice)" grep -q '^fake_mp forget alice$' "$CL"
setup; stale; : > "$CL"
USERNAME=alice MEMBER_META_BASE="$MD" PATH="$T/bin_present:$PATH" bash "$T/addres.sh"
chk "이미 계정이 있는 ID(활성 회원 등): 아무것도 지우지 않고 forget 도 부르지 않음" bash -c "[ -e '$MD/alice.suspended' ] && [ -e '$AM/alice.json' ] && [ -e '$AM/alice.lifecycle.json' ] && ! grep -q forget '$CL'"
setup; stale; USERNAME=alice MEMBER_META_BASE="$MD" PATH="$T/bin_absent:$PATH" bash "$T/addres.sh"
chk "재생성 시나리오 종단: 정리 뒤 member-password status 가 «사용 전 7일»(제외 아님)" bash -c "'$TOOL' status alice | grep -q '사용 전 7일 남음'"
chk "정리 뒤 같은 ID 의 정지 표시 파일 없음 → 정지 상태 도구와 모순 없음(.suspended 없음)" test ! -e "$MD/alice.suspended"

echo "== (16) 재발급 기한(시간): RESET_PASSWORD_HOURS·ttl_hours·pwexpire 예약·시간 단위 만료·신규 회원은 일 단위"
pwx(){ grep -c '^systemd-run .*--unit=tst-pwexpire-' "$CL" 2>/dev/null; }; export -f pwx
# 기본(6시간)
setup; "$TOOL" expire >/dev/null 2>&1; T1=$((T0 + DAY)); setnow $T1; : > "$CL"
out="$("$TOOL" reset alice --secret-fd 3 3>"$T/s16.out" 2>&1)"; rc=$?; PW="$(sed -n 's/^alice://p' "$FK/chpasswd_in" | head -1)"
chk "기본: rc 0·상태에 issued·ttl_hours=6" bash -c "[ $rc = 0 ] && [ \"\$(st \"d['members']['alice']['issued'],d['members']['alice']['ttl_hours']\")\" = \"$T1 6\" ]"
chk "기본: pwexpire 예약 정확히 1회 — --on-active=21660s(6*3600+60)·--unit=tst-pwexpire-alice-<시각>·/usr/bin/python3 -I <도구> expire alice" bash -c "[ \"\$(pwx)\" = 1 ] && grep -qxF 'systemd-run --quiet --on-active=21660s --unit=tst-pwexpire-alice-$T1 /usr/bin/python3 -I $TOOL expire alice' '$CL'"
chk "기본: 옛 pwexpire 정리(systemctl stop tst-pwexpire-alice-*.timer)가 새 예약보다 먼저" in_order "$CL" '^systemctl stop tst-pwexpire-alice-\*\.timer$' '^systemd-run .*--unit=tst-pwexpire-alice-'
chk "기본: 봉인 예약(seal)도 그대로 1회" bash -c "[ \"\$(grep -c '^systemd-run .*tst-onboarding-seal-alice' '$CL')\" = 1 ]"
chk "기본: 안내 문구 6시간·비밀번호는 호출 기록·상태 파일·출력에 없음" bash -c "grep -q '6시간 안에' <<<\"\$out\" && ! grep -qF '$PW' '$CL' '$ST' && ! grep -qF '$PW' <<<\"\$out\""
chk "예약 실패(systemd-run 오류)는 경고만·재발급은 성공" bash -c "touch '$FK/fail_systemd-run'; o=\$('$TOOL' reset alice --secret-fd 3 3>/dev/null 2>&1); rc=\$?; rm -f '$FK/fail_systemd-run'; [ \$rc = 0 ] && grep -q '경고.*6시간 기한 잠금 예약' <<<\"\$o\""
setup; "$TOOL" expire >/dev/null 2>&1; setnow $T1; "$TOOL" reset alice --secret-fd 3 3>/dev/null >/dev/null 2>&1
# 시간 단위 만료(가짜 시계): 재발급 회원(alice)은 6시간, 그 밖의 회원(dave: 신규·옛 회원 경로)은 일 단위 그대로
: > "$CL"; setnow $((T1 + 6*3600 - 1)); "$TOOL" expire >/dev/null 2>&1
chk "6시간 1초 전: 잠금 0건" bash -c "[ -z \"\$(locks)\" ]"
chk "그 시점 status: 사용 전 1시간 남음·--json days_left 1(올림·하위 호환)·hours_left 1" bash -c "'$TOOL' status alice | grep -q '사용 전 1시간 남음' && [ \"\$(jst \"d['members']['alice']['days_left'],d['members']['alice']['hours_left']\")\" = '1 1' ]"
chk "status --json: 재발급 기록이 없는 회원(dave)은 hours_left null·days_left 일 단위" bash -c "[ \"\$(jst \"d['members']['dave']['days_left'],d['members']['dave']['hours_left']\")\" = '6 None' ]"
setnow $((T1 + 3*3600)); chk "3시간 뒤: 사용 전 3시간 남음(분 단위는 올림)" bash -c "'$TOOL' status alice | grep -q '사용 전 3시간 남음'"
setnow $((T1 + 5*3600 + 30*60)); chk "5시간 30분 뒤: 사용 전 1시간 남음(올림)" bash -c "'$TOOL' status alice | grep -q '사용 전 1시간 남음'"
setnow $((T1 + 6*3600)); out="$("$TOOL" status alice)"; chk "정확히 6시간: 만료됨(다음 점검 때 잠김)·hours_left 0" bash -c "grep -q '만료됨' <<<\"\$1\" && [ \"\$(jst \"d['members']['alice']['state'],d['members']['alice']['hours_left']\")\" = 'due 0' ]" _ "$out"
"$TOOL" expire >/dev/null 2>&1
chk "정확히 6시간: alice 만 passwd -l(dave·신규 경로는 아직 아님)" bash -c "[ \"\$(locks)\" = 'passwd -l alice ' ]"
: > "$CL"; setnow $((T0 + 7*DAY - 1)); "$TOOL" expire >/dev/null 2>&1; chk "신규 회원 경로: 7일 1초 전 dave 잠금 0건(일 단위 그대로)" bash -c "[ -z \"\$(locks)\" ]"
setnow $((T0 + 7*DAY)); "$TOOL" expire >/dev/null 2>&1; chk "신규 회원 경로: 7일째 dave 잠금" bash -c "[ \"\$(locks)\" = 'passwd -l dave ' ]"
# 예약이 부르는 expire <ID>: 일일 타이머 없이도 그 회원만 잠근다
setup; "$TOOL" expire >/dev/null 2>&1; setnow $T1; "$TOOL" reset alice --secret-fd 3 3>/dev/null >/dev/null 2>&1; : > "$CL"; setnow $((T1 + 6*3600 + 60)); "$TOOL" expire alice >/dev/null 2>&1
chk "예약 시각(+60초) expire alice → alice 만 잠금·상태에 locked_at" bash -c "[ \"\$(locks)\" = 'passwd -l alice ' ] && [ \"\$(st \"d['members']['alice']['locked_at'],d['members']['alice']['ttl_hours']\")\" = \"$((T1 + 6*3600 + 60)) 6\" ]"
# 이미 바꾼 회원·정지 회원은 ttl 이 지나도 그대로
setup; "$TOOL" expire >/dev/null 2>&1; setnow $T1; "$TOOL" reset alice --secret-fd 3 3>/dev/null >/dev/null 2>&1; : > "$CL"; setnow $((T1 + 7*3600))
echo 'alice:$6$salt$newhash:19500:0:99999:7:::' > "$FK/shadow_alice"; "$TOOL" expire >/dev/null 2>&1
chk "ttl 이 지나도 비밀번호를 이미 바꾼 회원(변경됨)은 잠그지 않음" bash -c "! grep -qE '^passwd -l alice' '$CL'"
echo 'alice:$6$salt$hash:0:0:99999:7:::' > "$FK/shadow_alice"; : > "$MD/alice.suspended"; : > "$CL"; "$TOOL" expire >/dev/null 2>&1
chk "ttl 이 지나도 정지 중 회원은 잠그지 않음" bash -c "! grep -qE '^passwd -l alice' '$CL'"
# 잘못된 ttl 기록은 무시하고 일 단위
setup; "$TOOL" expire >/dev/null 2>&1; python3 -I -c "
import json;d=json.load(open('$ST'));d['members']['alice']={'issued':$T0,'ttl_hours':0};d['members']['dave']={'issued':$T0,'ttl_hours':'x'};json.dump(d,open('$ST','w'))"
setnow $((T0 + 10*3600)); chk "손상된 ttl_hours(0·문자열)는 무시 → 일 단위(10시간 뒤 사용 전 7일 이하·잠금 없음)" bash -c "[ -z \"\$(locks)\" ] && ! '$TOOL' status alice | grep -q '시간 남음' && '$TOOL' status alice | grep -q '일 남음'"
# 사용자 지정·0(끔)·잘못된 값·INITIAL_PASSWORD_DAYS=0
setup 7 3; "$TOOL" expire >/dev/null 2>&1; setnow $T1; : > "$CL"; "$TOOL" reset alice --secret-fd 3 3>/dev/null >/dev/null 2>&1
chk "RESET_PASSWORD_HOURS=3: ttl_hours=3·--on-active=10860s" bash -c "[ \"\$(st \"d['members']['alice']['ttl_hours']\")\" = 3 ] && grep -q '^systemd-run --quiet --on-active=10860s --unit=tst-pwexpire-alice-' '$CL'"
setup 7 168; "$TOOL" expire >/dev/null 2>&1; setnow $T1; : > "$CL"; "$TOOL" reset alice --secret-fd 3 3>/dev/null >/dev/null 2>&1
chk "RESET_PASSWORD_HOURS=168(상한): ttl_hours=168·--on-active=604860s" bash -c "[ \"\$(st \"d['members']['alice']['ttl_hours']\")\" = 168 ] && grep -q -- '--on-active=604860s' '$CL'"
setup 7 1; "$TOOL" expire >/dev/null 2>&1; setnow $T1; : > "$CL"; "$TOOL" reset alice --secret-fd 3 3>/dev/null >/dev/null 2>&1
chk "RESET_PASSWORD_HOURS=1(하한): ttl_hours=1·--on-active=3660s" bash -c "[ \"\$(st \"d['members']['alice']['ttl_hours']\")\" = 1 ] && grep -q -- '--on-active=3660s' '$CL'"
setup 7 0; "$TOOL" expire >/dev/null 2>&1; setnow $T1; : > "$CL"; out="$("$TOOL" reset alice --secret-fd 3 3>/dev/null 2>&1)"
chk "RESET_PASSWORD_HOURS=0(끔): ttl_hours 없음·pwexpire 예약 0회·일 단위(사용 전 7일 남음·7일 안에)" bash -c "[ \"\$(st \"'ttl_hours' in d['members']['alice']\")\" = False ] && [ \"\$(pwx)\" = 0 ] && '$TOOL' status alice | grep -q '사용 전 7일 남음' && grep -q '7일 안에' <<<\"\$1\"" _ "$out"
chk "RESET_PASSWORD_HOURS=0: 옛 pwexpire 정리는 여전히 호출(옛 예약이 남지 않게)" grep -q '^systemctl stop tst-pwexpire-alice-\*\.timer$' "$CL"
for bad in abc 169 -1 1.5 007x 1000; do
  setup 7 "$bad"; "$TOOL" expire >/dev/null 2>&1; setnow $T1; : > "$CL"; out="$("$TOOL" reset alice --secret-fd 3 3>/dev/null 2>&1)"
  chk "잘못된 값 '$bad': 경고 + 기본 6시간(ttl_hours=6·--on-active=21660s)" bash -c "grep -q '경고.*RESET_PASSWORD_HOURS' <<<\"\$1\" && [ \"\$(st \"d['members']['alice']['ttl_hours']\")\" = 6 ] && grep -q -- '--on-active=21660s' '$CL'" _ "$out"
done
setup 7 ''; "$TOOL" expire >/dev/null 2>&1; setnow $T1; out="$("$TOOL" reset alice --secret-fd 3 3>/dev/null 2>&1)"; chk "빈 값: 기본 6시간(경고 없음)" bash -c "[ \"\$(st \"d['members']['alice']['ttl_hours']\")\" = 6 ] && ! grep -q '경고' <<<\"\$1\"" _ "$out"
setup 0 3; "$TOOL" expire >/dev/null 2>&1; setnow $T1; : > "$CL"; "$TOOL" reset alice --secret-fd 3 3>/dev/null >/dev/null 2>&1
chk "INITIAL_PASSWORD_DAYS=0(전체 끔): ttl_hours 없음·pwexpire 예약 없음" bash -c "[ \"\$(st \"'ttl_hours' in d['members']['alice']\")\" = False ] && [ \"\$(pwx)\" = 0 ]"
# 재발급 두 번·forget: 옛 예약 정리
setup; "$TOOL" expire >/dev/null 2>&1; setnow $T1; "$TOOL" reset alice --secret-fd 3 3>/dev/null >/dev/null 2>&1; : > "$CL"; setnow $((T1 + 3600))
"$TOOL" reset alice --secret-fd 3 3>/dev/null >/dev/null 2>&1
chk "재발급 두 번째: 옛 예약 정리 1회 → 새 예약 1회·기준 시각(issued)·기한 새로 시작" bash -c "in_order '$CL' '^systemctl stop tst-pwexpire-alice-\*\.timer\$' '^systemd-run .*--unit=tst-pwexpire-alice-$((T1 + 3600))' && [ \"\$(pwx)\" = 1 ] && [ \"\$(st \"d['members']['alice']['issued']\")\" = $((T1 + 3600)) ]"
: > "$CL"; "$TOOL" forget alice >/dev/null 2>&1; rc=$?
chk "forget alice: 기록 삭제 + pwexpire 예약 정리 호출(예약 추가는 없음)·다른 회원 것은 건드리지 않음" bash -c "[ $rc = 0 ] && [ \"\$(st \"'alice' in d['members']\")\" = False ] && grep -qx 'systemctl stop tst-pwexpire-alice-\*.timer' '$CL' && [ \"\$(pwx)\" = 0 ] && ! grep -q 'pwexpire-dave' '$CL'"
"$TOOL" forget zed >/dev/null 2>&1; chk "forget(기록 없는 ID)도 rc 0" test "$?" = 0
chk "소스: 예약은 /usr/bin/python3 -I·셸 없음(shell=False)·비밀번호 변수는 예약 인자에 없음" bash -c "grep -q 'SELF, PYTHON = .*\"/usr/bin/python3\"' '$R/host/sbin/tst-member-password' && grep -q '\"-I\", SELF, \"expire\"' '$R/host/sbin/tst-member-password'"

echo "== (10) 소스·유닛·단계 검사"
S="$R/host/sbin/tst-member-password"
chk "도구가 있고 파이썬 문법 통과" bash -c "[ -s '$S' ] && python3 -I -c \"import ast;ast.parse(open('$S').read())\""
chk "usermod·계정 만료(-E)·shell=True·os.system·환경변수 훅 없음" bash -c "[ -s '$S' ] && ! grep -nE 'usermod|\"-E\"|chage.*-E|shell=True|os\.system|os\.environ|getenv' '$S' | grep -vE '^[0-9]+:#'"
chk "잠금은 passwd -l 만" bash -c "grep -qE 'PASSWD, *\"-l\"|\[PASSWD, \"-l\"' '$S'"
U="$R/host/systemd"
chk "타이머·서비스 유닛(매일·expire)" bash -c "grep -q 'OnCalendar=daily\|OnCalendar=.*\*-\*-\*' '$U/tst-member-password-expire.timer' && grep -q 'member-password expire' '$U/tst-member-password-expire.service' && grep -q 'Type=oneshot' '$U/tst-member-password-expire.service'"
chk "설치기가 site.env 를 다시 쓸 때 INITIAL_PASSWORD_DAYS·RESET_PASSWORD_HOURS 를 지우지 않는다(write_site)" python3 -I - "$H/kit/bin/devmaru-install" "$T/site.out" <<'PY'
import importlib.machinery, importlib.util, sys
l = importlib.machinery.SourceFileLoader("di", sys.argv[1]); sp = importlib.util.spec_from_loader("di", l); m = importlib.util.module_from_spec(sp); l.exec_module(m)
m.write_site({"BRAND": "T", "INITIAL_PASSWORD_DAYS": "14", "RESET_PASSWORD_HOURS": "3"}, sys.argv[2])
s = open(sys.argv[2]).read()
sys.exit(0 if "INITIAL_PASSWORD_DAYS=14\n" in s and "RESET_PASSWORD_HOURS=3\n" in s else 1)
PY
chk "85-units.sh 가 타이머를 켠다" grep -q 'member-password-expire' "$H/kit/stages/85-units.sh"
chk "85-units.sh 문법" bash -n "$H/kit/stages/85-units.sh"
chk "첫 로그인 안내에 N일 기한·잠금 문구" bash -c "grep -q 'INITIAL_PASSWORD_DAYS' '$R/host/sbin/tst-first-login-notice' && grep -q '잠' '$R/host/sbin/tst-first-login-notice' && sh -n '$R/host/sbin/tst-first-login-notice'"
chk "doctor·setup-check 에 집계 항목(회원 이름 없음)" bash -c "grep -q 'member-password' '$R/host/sbin/tst-doctor' && grep -q 'member-password' '$R/host/sbin/tst-setup-check'"
echo "== (13) 안내 시간 표기(1.10.2): 재발급분은 «N시간», 신규는 «N일»"
nt2(){ printf 'INITIAL_PASSWORD_DAYS=%s\n%s' "$1" "${2:+RESET_PASSWORD_HOURS=$2
}" > "$T/site.env"; sed -e "s#/etc/tst/site.env#$T/site.env#" -e 's#^\[ -d "/srv/tst/users/\$USER_NAME" \] || exit 0#:#' -e 's#^\[ "\$LAST_CHANGE" = "0" \] || exit 0#:#' "$R/host/sbin/tst-first-login-notice" > "$T/notice.sh"; PAM_USER=zz sh "$T/notice.sh"; }
chk "첫 로그인 안내: 신규는 7일·재발급 기본 6시간을 함께 안내" bash -c "grep -q '발급 후 7일 안에 변경' <<<\"\$1\" && grep -q '재발급.*6시간 안에 변경' <<<\"\$1\"" _ "$(nt2 7)"
chk "첫 로그인 안내: RESET_PASSWORD_HOURS=3 → 3시간" bash -c "grep -q '3시간 안에 변경' <<<\"\$1\"" _ "$(nt2 7 3)"
chk "첫 로그인 안내: RESET_PASSWORD_HOURS=0(끔)·잘못된 값(999→6) 처리" bash -c "! grep -q '시간 안에' <<<\"\$1\" && grep -q '6시간 안에' <<<\"\$2\"" _ "$(nt2 7 0)" "$(nt2 7 999)"
chk "첫 로그인 안내: INITIAL_PASSWORD_DAYS=0 이면 기한 문구 전체 없음" bash -c "! grep -q '시간 안에\|일 안에' <<<\"\$1\"" _ "$(nt2 0 6)"
chk "링크 화면(link-server)·member-link 문법·reset_hours/pw_limit 단위 시험" python3 -I - "$R/host/sbin/tst-link-server" "$R/host/sbin/tst-member-link" "$T" <<'PY'
import importlib.machinery, importlib.util, json, os, sys
def load(n, path):
    ld = importlib.machinery.SourceFileLoader(n, path); sp = importlib.util.spec_from_loader(n, ld); m = importlib.util.module_from_spec(sp); ld.exec_module(m); return m
T = sys.argv[3]; site = os.path.join(T, "ls-site.env"); open(site, "w").write("INITIAL_PASSWORD_DAYS=7\n")
ls = load("ls", sys.argv[1]); ls.SITE = site
base = {"user": "alice", "password": "Zx9" + "pw", "ssh": "ssh alice@h", "portal": ""}
b_new = ls.reveal_body(base); b_rst = ls.reveal_body(dict(base, pw_hours=6)); b_bad = ls.reveal_body(dict(base, pw_hours=999)); b_str = ls.reveal_body(dict(base, pw_hours="6"))
assert "발급 후 7일 안에" in b_new and "시간 안에" not in b_new, "신규는 일 단위"
assert "발급 후 6시간 안에" in b_rst and "7일" not in b_rst, "재발급은 시간 단위"
assert "7일 안에" in b_bad and "7일 안에" in b_str, "범위 밖·문자열은 일 단위로 되돌림"
open(site, "w").write("INITIAL_PASSWORD_DAYS=0\n"); assert "발급 후" not in ls.reveal_body(dict(base, pw_hours=6)), "INITIAL_PASSWORD_DAYS=0 이면 기한 문구 없음"
ml_src = open(sys.argv[2], encoding="utf-8").read().replace("/var/lib/tst/member-password.json", os.path.join(T, "mp.json"))
open(os.path.join(T, "ml_t.py"), "w").write(ml_src); ml = load("ml", os.path.join(T, "ml_t.py"))
def st(d): json.dump({"since": 1, "members": d}, open(os.path.join(T, "mp.json"), "w"))
st({"alice": {"issued": 1, "ttl_hours": 6}, "bob": {"issued": 1}, "cy": {"issued": 1, "ttl_hours": 999}, "dee": {"issued": 1, "ttl_hours": "6"}})
assert ml.reset_hours("alice") == 6 and ml.reset_hours("bob") is None and ml.reset_hours("cy") is None and ml.reset_hours("dee") is None and ml.reset_hours("nobody") is None
os.remove(os.path.join(T, "mp.json")); assert ml.reset_hours("alice") is None
open(os.path.join(T, "mp.json"), "w").write("not json"); assert ml.reset_hours("alice") is None
PY
chk "member-link: 재발급 시에만 payload 에 pw_hours 를 넣는다(소스)" bash -c "grep -c 'pw_hours' '$R/host/sbin/tst-member-link' | grep -q '^1$'"

echo "== (17) 1.11.0 site.env 키: ADMIN_USERS · ONBOARD_CHANNELS(link 없음) · MEMBER_SECRET_KEEP — 키가 없으면 기존 동작 그대로"
sk(){ printf '%s\n' "$@" >> "$FR/etc/tst/site.env"; }      # setup 뒤에 키를 덧붙인다
rs(){ : > "$CL"; "$TOOL" reset "${1:-alice}" --secret-fd 3 3>"$T/s17.out" >"$T/o17.out" 2>&1; echo $?; }      # 재발급 → rc
# 기본 불변: 키 없음 ≡ 기본값을 «명시» 한 것(호출 기록 전체가 같다)
setup; "$TOOL" expire >/dev/null 2>&1; rc=$(rs); cp "$CL" "$T/base.calls"; cp "$T/o17.out" "$T/base.out"; bsec=$(ls "$SD")
setup; "$TOOL" expire >/dev/null 2>&1; sk 'ADMIN_USERS=' 'MEMBER_SECRET_KEEP=1' 'ONBOARD_CHANNELS="screen link"'; rc2=$(rs)
chk "기본 불변: 기본값을 명시해도 호출 기록·출력이 키 없음과 같다" bash -c "[ $rc = 0 ] && [ $rc2 = 0 ] && cmp -s '$T/base.calls' '$CL' && cmp -s '$T/base.out' '$T/o17.out' && [ \"$bsec\" = \"\$(ls '$SD')\" ]"
chk "기본 불변: 링크 발급·봉인 예약·비밀 파일 보관 그대로" bash -c "grep -q '^tst-member-link issue alice --machine' '$T/base.calls' && grep -q '^systemd-run .*tst-onboarding-seal-alice' '$T/base.calls' && [ -f '$SD/alice.password' ] && grep -q '자동 정리됩니다' '$T/base.out'"
# ADMIN_USERS
setup; sk 'ADMIN_USERS="dave, bob"'; out="$("$TOOL" status --json 2>/dev/null)"
chk "ADMIN_USERS=dave, bob: status 목록에서 dave·bob 제외·alice 는 남음(ADMIN_USER=adm 제외도 유지)" bash -c "python3 -I -c \"import json,sys;m=json.loads(sys.argv[1])['members'];sys.exit(0 if 'alice' in m and 'dave' not in m and 'bob' not in m and 'adm' not in m else 1)\" '$out'"
"$TOOL" reset dave >/dev/null 2>&1; chk "ADMIN_USERS 계정 reset → rc 2" test "$?" = 2
setup; sk 'ADMIN_USERS=dave'; "$TOOL" expire >/dev/null 2>&1; : > "$CL"; setnow $((T0 + 8*DAY)); "$TOOL" expire >/dev/null 2>&1
chk "ADMIN_USERS: expire 이 dave 를 잠그지 않고 alice 는 잠근다" bash -c "[ \"\$(locks)\" = 'passwd -l alice ' ]"
setup; sk 'ADMIN_USERS=dave,alice'; "$TOOL" expire >/dev/null 2>&1; : > "$CL"; setnow $((T0 + 8*DAY)); "$TOOL" expire >/dev/null 2>&1
chk "ADMIN_USERS 쉼표 두 계정: 둘 다 제외(남은 대상 없음)" bash -c "[ -z \"\$(locks)\" ]"
# 링크 채널
setup; "$TOOL" expire >/dev/null 2>&1; sk 'ONBOARD_CHANNELS="screen smtp"'; rc=$(rs)
chk "ONBOARD_CHANNELS 에 link 없음: 링크 도구 호출 0(issue·revoke 모두)·재발급 성공·비밀 채널 1행" bash -c "[ $rc = 0 ] && ! grep -q '^tst-member-link' '$CL' && [ \"\$(wc -l < '$T/s17.out')\" = 1 ] && grep -q '^systemd-run .*tst-onboarding-seal-alice' '$CL' && [ -f '$SD/alice.password' ]"
setup; "$TOOL" expire >/dev/null 2>&1; sk 'ONBOARD_CHANNELS="screen"'; : > "$CL"; "$TOOL" reset alice --secret-fd 3 --no-link 3>"$T/s17.out" >/dev/null 2>&1
chk "link 없음 + --no-link: revoke 도 부르지 않는다" bash -c "! grep -q '^tst-member-link' '$CL'"
setup; "$TOOL" expire >/dev/null 2>&1; sk 'ONBOARD_CHANNELS="webhook link"'; rc=$(rs)
chk "ONBOARD_CHANNELS 에 link 있음: 링크 발급" bash -c "grep -q '^tst-member-link issue alice --machine' '$CL' && sed -n 2p '$T/s17.out' | grep -q FAKELINKTOKEN"
# MEMBER_SECRET_KEEP=0
setup; "$TOOL" expire >/dev/null 2>&1; echo "OLDPASSWORD" > "$SD/alice.password"; chmod 600 "$SD/alice.password"; sk 'MEMBER_SECRET_KEEP=0'; rc=$(rs); PW="$(sed -n 's/^alice://p' "$FK/chpasswd_in" | head -1)"
chk "KEEP=0: rc 0·평문 비밀 파일 없음(옛 파일도 삭제)·임시 파일 잔여 없음" bash -c "[ $rc = 0 ] && [ -z \"\$(ls -A '$SD')\" ]"
chk "KEEP=0: 봉인 예약(onboarding-seal) 없음·링크 도구 호출 없음" bash -c "! grep -q '^systemd-run .*onboarding-seal' '$CL' && ! grep -q '^tst-member-link' '$CL'"
chk "KEEP=0: 만료 예약(pwexpire)은 정확히 1건" bash -c "[ \"\$(grep -c '^systemd-run .*tst-pwexpire-alice-' '$CL')\" = 1 ]"
chk "KEEP=0: 비밀번호는 fd 3 으로만(1행)·표준 출력·호출 기록·상태 파일·어느 파일에도 없음" bash -c "[ \"\$(cat '$T/s17.out')\" = '$PW' ] && ! grep -qF '$PW' '$T/o17.out' '$CL' '$ST' && [ -z \"\$(grep -rlF '$PW' '$FR' '$T' 2>/dev/null | grep -vE '/fake/chpasswd_in\$|/s17\.out\$')\" ]"
chk "KEEP=0: 안내 문구에 봉인·자동 정리 언급 없음·직접 전달 안내" bash -c "! grep -q '봉인\|자동 정리\|onboarding-seal' '$T/o17.out' && grep -q '보관하지 않으니' '$T/o17.out'"
chk "KEEP=0: 상태·잠금 해제 등 나머지는 그대로(chage -d 0·passwd -u·기준 시각 갱신)" bash -c "grep -q '^chage -d 0 alice' '$CL' && grep -q '^passwd -u alice' '$CL' && [ \"\$(st \"d['members']['alice']['issued']\")\" = $T0 ]"
setup; "$TOOL" expire >/dev/null 2>&1; sk 'MEMBER_SECRET_KEEP=0'; touch "$FK/fail_chpasswd"; rc=$(rs)
chk "KEEP=0: chpasswd 실패 → rc 1·비밀 파일 없음" bash -c "[ $rc = 1 ] && [ -z \"\$(ls -A '$SD')\" ]"
setup; "$TOOL" expire >/dev/null 2>&1; sk 'MEMBER_SECRET_KEEP=1'; rc=$(rs)
chk "KEEP=1 명시: 보관·봉인 예약(기본과 같음)" bash -c "[ -f '$SD/alice.password' ] && grep -q '^systemd-run .*onboarding-seal-alice-' '$CL'"
setup; "$TOOL" expire >/dev/null 2>&1; sk 'MEMBER_SECRET_KEEP=0'; "$TOOL" status >/dev/null 2>&1; chk "KEEP=0 의 status 는 읽기 전용(비밀 폴더 만들지 않음)" bash -c "[ -z \"\$(ls -A '$SD')\" ]"

finish
