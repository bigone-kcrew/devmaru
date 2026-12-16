#!/usr/bin/env bash
# T0.1 member-add 비밀 fd 분리 시험 — fd 3 을 별도 파이프로 받으면 비밀이 표준 출력·로그에 0건이고 fd 3 에만 있다. fd 3 이 없으면(터미널) 기존 동작 불변.
# 실행: bash kit/tests/admin_member_add_fd_test.sh   (운영 경로를 건드리지 않는다: 임시 가짜 root·가짜 docker)
set -uo pipefail
source "$(dirname "$0")/admin_fake_lib.sh"
build_render "$T/r"; new_root "$T/r" "$T/fr"
S="$FR/opt/tst/scripts"
fakeify host/scripts/tst-member-add "$S/tst-member-add"; cp "$R/host/scripts/tst-reserved-ids" "$S/"
for n in user-add agent-config-link member-storage-provision paseo-pair-create paseo-pair-qr-create onboarding-create; do printf '#!/bin/bash\nexit 0\n' > "$S/tst-$n"; chmod +x "$S/tst-$n"; done
# 가짜 전달 도구: --password-file 의 내용을 --secret-fd 로 지정된 fd 에 쓴다(실제 전달 도구가 하는 일). 비밀이 아닌 안내만 표준 출력에 낸다.
cat > "$FR/usr/local/sbin/tst-onboard-deliver" <<'EOS'
#!/bin/bash
while [ $# -gt 0 ]; do case $1 in --password-file) pf=$2;; --secret-fd) fd=$2;; esac; shift; done
echo "전달 완료(가짜)"; cat "$pf" >&"$fd"
EOS
chmod +x "$FR/usr/local/sbin/tst-onboard-deliver"
: > "$FR/etc/tst/site.env"   # 실제 서버에는 항상 있다(없으면 기존 코드의 마지막 sed 가 pipefail 로 비0 종료)
MA="$S/tst-member-add"; PWF="$FR/run/tst/member-secrets/alice.password"

echo "== 렌더 결과"
chk "fd 3 이 열려 있으면 유지, 아니면 3>&1" grep -q '{ true >&3; } 2>/dev/null || exec 3>&1' "$R/host/scripts/tst-member-add"

echo "== A. fd 3 을 별도 파이프로 준다"
mkfifo "$T/fifo"; cat "$T/fifo" > "$T/fd3.out" & RP=$!
bash "$MA" alice --email a@example.org 3>"$T/fifo" >"$T/stdout.out" 2>"$T/stderr.out"; RC=$?
wait $RP
PW="$(cat "$PWF" 2>/dev/null)"
chk "member-add 성공(rc 0)·완료 문구" bash -c "[ $RC = 0 ] && grep -q 'Provisioning Complete' '$T/stdout.out'"
chk "시험 비밀이 12자(패치 대상 아닌 기존 동작 확인용)" [ "${#PW}" = 12 ]
chk "fd 3 에는 비밀이 있다" grep -qxF -- "$PW" "$T/fd3.out"
chk "표준 출력에 비밀 0건" bash -c "! grep -qF -- '$PW' '$T/stdout.out'"
chk "표준 오류에 비밀 0건" bash -c "! grep -qF -- '$PW' '$T/stderr.out'"
chk "로그 파일에 비밀 0건" bash -c "! grep -rqF -- '$PW' '$FR/srv/tst/logs'"
chk "로그 파일이 실제로 만들어졌다(위 검사가 빈 폴더라서 통과한 게 아님)" bash -c "ls '$FR'/srv/tst/logs/member-add/alice-*.log >/dev/null && [ -s \"\$(ls '$FR'/srv/tst/logs/member-add/alice-*.log | head -1)\" ]"
chk "fd 3 에 진행 로그·안내가 섞이지 않음(비밀 한 줄뿐)" [ "$(wc -l < "$T/fd3.out")" = 1 ]

echo "== B. fd 3 없이 터미널처럼 실행(표준 출력을 화면 대신 파일로)"
rm -rf "$FR/opt/tst/config/members/bob.json" "$FR/srv/tst/logs"
bash "$MA" bob --email b@example.org >"$T/term.out" 2>"$T/term.err"; RC=$?
PW="$(cat "$FR/run/tst/member-secrets/bob.password" 2>/dev/null)"
chk "member-add 성공(rc 0)" [ "$RC" = 0 ]
chk "비밀이 화면(원래 표준 출력)에 나온다 — 기존 동작" grep -qxF -- "$PW" "$T/term.out"
chk "로그 파일에는 여전히 비밀 0건" bash -c "! grep -rqF -- '$PW' '$FR/srv/tst/logs'"
chk "fd 3 누수 경고 없음(Bad file descriptor 가 화면·오류에 안 나옴)" bash -c "! grep -qi 'bad file descriptor' '$T/term.out' '$T/term.err'"

echo "== C. fd 3 을 닫고(3>&-) 실행해도 B 와 같다"
rm -rf "$FR/opt/tst/config/members/carol.json"
bash "$MA" carol --email c@example.org 3>&- >"$T/c.out" 2>&1; RC=$?
PW="$(cat "$FR/run/tst/member-secrets/carol.password" 2>/dev/null)"
chk "비밀이 표준 출력에 나온다" bash -c "[ $RC = 0 ] && grep -qxF -- '$PW' '$T/c.out'"
finish
