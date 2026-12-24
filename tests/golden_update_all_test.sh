#!/usr/bin/env bash
# 1.9.8 Golden 원클릭 업데이트 시험 — 렌더된 실제 도구(golden-update-all·golden-rc·golden-promote·golden-check·member-update-all)를 가짜 root·가짜 docker 로 돌린다.
#  A. member-update-all --skip-busy: 작업 중 회원 대기(세션·컨테이너 그대로)·점검 뒤 작업을 시작한 회원도 건드리지 않음·기존 동작 불변
#  B. golden-rc: 버전 자동 부여(--next, 쓴 번호 건너뜀)·RC 번호 자동 증가(rc1→rc2, 이전 RC·원본 백업 보존)·minor/major 경고 / promote 기본 RC = 가장 큰 번호
#  C. golden update-all: 전 구간 순서·조건별 중단(①~⑤)과 포인터 불변·이어서 하기(RC 번호 증가·검증된 RC 재사용)·할 일 없음·확인 프롬프트·되돌리기·--status
#  D. golden-check 업스트림 캐시: 30분 재호출 없음·조회 한도(403) 행은 직전 성공 값+시각·--refresh 는 채우지 않음·0600·GITHUB_TOKEN 헤더
# 실제 이미지 빌드·승격·회원 컨테이너 재생성은 하지 않는다(VM·실서버에서만). 실행: bash kit/tests/golden_update_all_test.sh
set -uo pipefail
source "$(dirname "$0")/admin_fake_lib.sh"
build_render "$T/r"; new_root "$T/r" "$T/fr"

echo "== A. member-update-all --skip-busy"
S="$FR/opt/tst/scripts"
for t in member-update-all access-lib.sh maint-lib.sh; do fakeify host/scripts/tst-$t "$S/tst-$t"; done
printf '#!/bin/bash\ndocker create --name "dev-$1" fake\n' > "$S/tst-dev-container-create"
for t in agent-config-provision agent-config-link; do printf '#!/bin/bash\nexit 0\n' > "$S/tst-$t"; done
printf 'import sys\n' > "$S/tst-safedir.py"; printf '#!/bin/bash\nexit 0\n' > "$FR/usr/local/sbin/tst-paseo-caddy-sync"
chmod +x "$S"/* "$FR"/usr/local/sbin/*
printf 'GOLDEN_IMAGE=fake:new\nUSER_ROOT_BASE=%s/srv/tst/users\n' "$FR" > "$FR/opt/tst/config/dev-container.env"
for u in alice bob carol; do mkdir -p "$FR/srv/tst/users/$u"; done
export FAKE_CONTAINERS="alice bob carol" TST_MAINT_LOCK="$FR/maint.lock" TST_MAINT_HELD= FAKE_BOB_RUNNING=1 FAKE_BOB_TMUX=1
UA="$S/tst-member-update-all"
mut(){ grep -E '^docker (rm|create|start|stop|kill|restart)' "$FR/docker.log" 2>/dev/null; }
: > "$FR/docker.log"; out="$(bash "$UA" 2>&1)"; rc=$?
chk "옵션 없음(기존): bob 작업 중 → BLOCKED·rc 1·컨테이너 변경 0" bash -c "[ $rc = 1 ] && grep -q 'RESULT: BLOCKED' <<<'$out' && [ -z \"\$(grep -E '^docker (rm|create|start)' '$FR/docker.log')\" ]"
out="$(bash "$UA" --check 2>&1)"; rc=$?; chk "--check(기존): BLOCKED·rc 0" bash -c "[ $rc = 0 ] && grep -q 'RESULT: BLOCKED' <<<'$out'"
: > "$FR/docker.log"; rm -rf "$FR/recreated"; out="$(bash "$UA" --skip-busy 2>&1)"; rc=$?
chk "--skip-busy: rc 0·RESULT: PARTIAL·Updated: 2·Waiting: 1" bash -c "[ $rc = 0 ] && grep -q 'RESULT: PARTIAL' <<<'$out' && grep -q '^Updated: 2$' <<<'$out' && grep -q '^Waiting: 1 ' <<<'$out'"
chk "--skip-busy: alice·carol 은 rm → create → start" bash -c "for u in alice carol; do grep -q \"^docker rm -f dev-\$u\" '$FR/docker.log' && grep -q \"^docker start dev-\$u\" '$FR/docker.log' || exit 1; done"
chk "--skip-busy: 작업 중 bob 은 rm·create·start·kill 0건(세션 유지)" bash -c "! grep -E '^docker (rm|create|start|stop|kill|restart).*dev-bob' '$FR/docker.log' && ! grep -q 'tmux kill' '$FR/docker.log'"
echo "   점검 때는 한가했는데 지우기 직전에 작업을 시작한 회원(두 번째 tmux 조회부터 세션 있음)"
mv "$FR/bin/docker" "$FR/bin/docker.orig"
cat > "$FR/bin/docker" <<EOF
#!/bin/bash
if [ "\$1" = exec ] && [ "\$2" = dev-carol ] && [[ "\$*" == *tmux* ]]; then
  n=\$(( \$(cat "$FR/carol.n" 2>/dev/null || echo 0) + 1 )); echo \$n > "$FR/carol.n"; echo "docker \$*" >> "$FR/docker.log"
  [ \$n -ge 2 ] && { echo "0: 1 windows"; exit 0; }; exit 1
fi
exec "$FR/bin/docker.orig" "\$@"
EOF
chmod +x "$FR/bin/docker"
: > "$FR/docker.log"; rm -rf "$FR/recreated" "$FR/carol.n"; out="$(FAKE_BOB_TMUX= bash "$UA" --skip-busy 2>&1)"; rc=$?
chk "재확인: carol 은 대기(컨테이너 그대로)·alice·bob 은 갱신·Waiting: 1" bash -c "[ $rc = 0 ] && ! grep -qE '^docker (rm|create|start).*dev-carol' '$FR/docker.log' && grep -q '^docker rm -f dev-alice' '$FR/docker.log' && grep -q '^docker rm -f dev-bob' '$FR/docker.log' && grep -q '^Waiting: 1 ' <<<'$out'"
mv "$FR/bin/docker.orig" "$FR/bin/docker"
out="$(bash "$UA" --skip-busy --check 2>&1)"; rc=$?; chk "인자 두 개는 사용법 오류(rc 1)" [ "$rc" = 1 ]
unset FAKE_BOB_RUNNING FAKE_BOB_TMUX FAKE_CONTAINERS

echo "== B. golden-rc 버전·RC 번호 / promote 기본 RC"
new_root "$T/r" "$T/g"; S="$FR/opt/tst/scripts"; D="$FR/opt/tst/images/dev"; mkdir -p "$D/releases" "$FR/var/lib/tst" "$FR/img"
# 상태가 있는 가짜 docker: 이미지 = $FR/img/<저장소>@<태그> (내용은 ID)
cat > "$FR/bin/docker" <<EOF
#!/bin/bash
echo "docker \$*" >> "$FR/docker.log"; I="$FR/img"
ref(){ for a in "\$@"; do case \$a in -*|'{{'*|image|inspect) ;; *:*) echo "\$a"; return;; esac; done; }
fn(){ echo "\$I/\${1/:/@}"; }
case "\$1" in
  images) for x in "\$I"/"\$2"@*; do [ -e "\$x" ] && echo "\${x##*@}"; done; exit 0;;
  image) f=\$(fn "\$(ref "\$@")"); [ -e "\$f" ] && cat "\$f" || exit 1;;
  build) t=""; while [ \$# -gt 0 ]; do [ "\$1" = -t ] && t=\$2; shift; done
    [ -e "$FR/flag.build.fail" ] && { echo "#9 ERROR: fake build failure"; exit 1; }
    echo "sha256:\$(date +%s%N)" > "\$(fn "\$t")"; echo "#9 DONE";;
  tag) cp "\$(fn "\$2")" "\$(fn "\$3")";;
esac
exit 0
EOF
printf '#!/bin/bash\nd=0; a=(); while [ $# -gt 0 ]; do case $1 in -d) d=1;; -o|-g|-m) shift;; *) a+=("$1");; esac; shift; done\nif [ $d = 1 ]; then mkdir -p "${a[@]}"; else cp "${a[0]}" "${a[1]}"; fi\n' > "$FR/bin/install"
chmod +x "$FR/bin/docker" "$FR/bin/install"
for t in golden-rc golden-promote maint-lib.sh; do fakeify host/scripts/tst-$t "$S/tst-$t"; done
sed -i -e 's/os\.geteuid() != 0/False/' -e 's/time\.sleep(15)/time.sleep(0.1)/' "$S/tst-golden-rc"; sed -i -e 's/\[\[ \$EUID -eq 0 \]\]/true/' "$S/tst-golden-promote"
for t in selftest canary; do printf '#!/bin/bash\necho "%s $*" >> "%s/tests.log"\n[ -e "%s/flag.%s.fail" ] && { echo "FAIL %s"; exit 1; }\necho "PASS %s"\n' $t "$FR" "$FR" $t $t $t > "$S/tst-golden-$t"; done
printf '#!/bin/bash\ncat "%s/check.json"\n' "$FR" > "$S/tst-golden-check"; chmod +x "$S"/*
DF0='ARG CLAUDE_CODE_VERSION=2.1.0\nARG CODEX_VERSION=1.0.0\nARG PNPM_VERSION=9.0.0\nARG PASEO_VERSION=0.20.0\nARG LXML_VERSION=5.0.0\n'
reset_g(){ rm -rf "$FR/img"/* "$D/releases"/* "$FR/var/lib/tst/golden-update" "$FR"/flag.* "$FR/tests.log" "$FR/golden.log" "$FR/mua.log" "$D"/Dockerfile.pre-*; mkdir -p "$FR/img"
  printf "$DF0" > "$D/Dockerfile"; printf 'GOLDEN_IMAGE=tst-dev:0.9.0\nUSER_ROOT_BASE=/x\n' > "$FR/opt/tst/config/dev-container.env"; chmod 640 "$FR/opt/tst/config/dev-container.env"
  echo sha256:STABLE090 > "$FR/img/tst-dev@0.9.0"; echo "Version: 0.9.0" > "$D/releases/0.9.0.manifest"; put_check new; }
row(){ printf '{"name":"%s","state":"%s","pinned":"%s","latest":"%s"%s}' "$@"; }
put_check(){   # put_check <claude 상태> [추가 행 JSON]
  local c; case $1 in new) c=$(row "Claude Code" new 2.1.0 2.2.0 "");; same) c=$(row "Claude Code" same 2.2.0 2.2.0 "");; esac
  printf '{"current":{"pointer":"tst-dev:0.9.0","images":[],"running":{"dev-bob":"tst-dev:0.8.0"},"stale":["dev-bob"],"manifest":"x","manifest_ok":%s,"disk":"-"},"upstream":[%s,%s,%s%s]}\n' \
    "${MOK:-true}" "$c" "$(row Codex same 1.0.0 1.0.0 "")" "$(row ui-ux-pro-max moved abc def "")" "${2:+,$2}" > "$FR/check.json"; }
reset_g
RC="$S/tst-golden-rc"
chk "--next: stable 0.9.0 → 0.9.1" [ "$(python3 "$RC" --next)" = 0.9.1 ]
touch "$D/releases/0.9.1.manifest"; echo sha256:X > "$FR/img/tst-dev@0.9.2"
chk "--next: manifest·stable 태그가 있는 번호는 건너뜀 → 0.9.3" [ "$(python3 "$RC" --next)" = 0.9.3 ]
rm "$D/releases/0.9.1.manifest" "$FR/img/tst-dev@0.9.2"
out="$(python3 "$RC" --plan 2>&1)"; chk "인자 없는 --plan: 0.9.1·rc1·경고 없음" bash -c "grep -q 'Golden RC — 0.9.0 -> 0.9.1  (RC 태그 tst-dev:0.9.1-rc1)' <<<'$out' && ! grep -q 경고 <<<'$out'"
chk "직접 준 minor·major 는 경고" bash -c "python3 '$RC' 0.10.0 --plan | grep '경고: minor' >/dev/null && python3 '$RC' 1.0.0 --plan | grep '경고: major' >/dev/null"
python3 "$RC" 0.9.1 --yes > "$T/rc1.out" 2>&1; rc1=$?
chk "rc 1회차: 종료 0·rc1 태그·Dockerfile 2.2.0·원본 백업" bash -c "[ $rc1 = 0 ] && [ -e '$FR/img/tst-dev@0.9.1-rc1' ] && grep -q 'CLAUDE_CODE_VERSION=2.2.0' '$D/Dockerfile' && grep -q 'CLAUDE_CODE_VERSION=2.1.0' '$D/Dockerfile.pre-0.9.1'"
id1=$(cat "$FR/img/tst-dev@0.9.1-rc1")
python3 "$RC" 0.9.1 --yes > "$T/rc2.out" 2>&1; rc2=$?
chk "rc 2회차(같은 버전): rc2 로 올라감·rc1 이미지 그대로(덮어쓰지 않음)" bash -c "[ $rc2 = 0 ] && [ -e '$FR/img/tst-dev@0.9.1-rc2' ] && [ \"\$(cat '$FR/img/tst-dev@0.9.1-rc1')\" = '$id1' ] && grep -q 'RC 준비 완료: tst-dev:0.9.1-rc2' '$T/rc2.out'"
chk "rc 2회차: 원본 백업(2.1.0)을 덮어쓰지 않음·로그 이름 rc2" bash -c "grep -q 'CLAUDE_CODE_VERSION=2.1.0' '$D/Dockerfile.pre-0.9.1' && grep -q '/tmp/build-0.9.1-rc2.log' '$T/rc2.out'"
out="$(bash "$S/tst-golden-promote" 0.9.1 --plan 2>&1)"
chk "promote --plan 기본 RC = 가장 큰 번호(rc2)" grep -q 'Golden promotion — tst-dev:0.9.1-rc2 -> tst-dev:0.9.1' <<<"$out"
touch "$FR/flag.selftest.fail"; python3 "$RC" 0.9.1 --yes > /dev/null 2>&1; r=$?; rm "$FR/flag.selftest.fail"
touch "$FR/flag.canary.fail"; python3 "$RC" 0.9.1 --yes > /dev/null 2>&1; c=$?; rm "$FR/flag.canary.fail"
touch "$FR/flag.build.fail"; python3 "$RC" 0.9.1 --yes > /dev/null 2>&1; b=$?; rm "$FR/flag.build.fail"
chk "golden-rc 종료 코드: 빌드 2·selftest 3·canary 4(원클릭이 사유를 구분하는 근거)" [ "$b/$r/$c" = "2/3/4" ]
rm -f /tmp/build-0.9.1-rc*.log /tmp/build-0.10.0-rc*.log /tmp/build-1.0.0-rc*.log

echo "== C. golden update-all"
UAL="$FR/usr/local/sbin/tst-golden-update-all"; fakeify host/sbin/tst-golden-update-all "$UAL"
sed -i -e "s#/var/lib/tst#$FR/var/lib/tst#g" -e 's/os\.geteuid() != 0/False/' "$UAL"
cat > "$FR/usr/local/sbin/tst-golden" <<EOF
#!/bin/bash
echo "golden \$*" >> "$FR/golden.log"
case "\$1" in
  check) cat "$FR/check.json"; exit 10;;
  rc) shift; exec python3 "$S/tst-golden-rc" "\$@";;
  promote) [ "\${@: -1}" = --plan ] && [ -e "$FR/flag.plan.fail" ] && { echo "ERROR: plan fail"; exit 1; }; shift; exec bash "$S/tst-golden-promote" "\$@";;
esac
exit 2
EOF
cat > "$S/tst-member-update-all" <<EOF
#!/bin/bash
echo "mua \$* held=\$TST_MAINT_HELD" >> "$FR/mua.log"
printf 'Summary:\n  members:   3\n  ready:     2\n  busy:      1\n  missing:   0\n  current:   0\n  outdated:  3\n  suspended: 0\n\nRESULT: PARTIAL\nWaiting (busy, not touched): bob\nUpdated: 2\nWaiting: 1 (busy — not touched; run again later)\n'
[ -e "$FR/flag.mua.fail" ] && { echo "ERROR: user bootstrap failed for carol"; exit 1; }; exit 0
EOF
chmod +x "$FR"/usr/local/sbin/* "$S"/*
export TST_MAINT_LOCK="$FR/run/tst-maintenance.lock" TST_MAINT_HELD=
PTR(){ sed -n 's/^GOLDEN_IMAGE=//p' "$FR/opt/tst/config/dev-container.env"; }
run(){ python3 "$UAL" --yes --min-free-gb 0 --disk-path "$FR" "$@" > "$T/ua.out" 2>&1; echo $?; }
G(){ cat "$FR/golden.log" 2>/dev/null; }
reset_g; rc=$(run)
chk "(a) 모든 조건 충족 → 종료 0·RESULT: DONE·포인터 0.9.1" bash -c "[ $rc = 0 ] && grep -q 'RESULT: DONE' '$T/ua.out' && [ \"\$(sed -n 's/^GOLDEN_IMAGE=//p' '$FR/opt/tst/config/dev-container.env')\" = tst-dev:0.9.1 ]"
chk "(a) 순서: check --refresh → rc 0.9.1 --yes → promote --plan → promote → 회원 갱신(--skip-busy)" bash -c "[ \"\$(cat '$FR/golden.log')\" = \"\$(printf 'golden check --json --refresh\ngolden rc 0.9.1 --yes\ngolden promote 0.9.1 --from tst-dev:0.9.1-rc1 --plan\ngolden promote 0.9.1 --from tst-dev:0.9.1-rc1')\" ] && grep -q '^mua --skip-busy held=golden-update-all' '$FR/mua.log'"
chk "(a) selftest·canary 는 RC 와 승격에서 각각(2회씩) PASS" bash -c "[ \$(grep -c '^selftest tst-dev:0.9.1-rc1' '$FR/tests.log') = 2 ] && [ \$(grep -c '^canary tst-dev:0.9.1-rc1 0.9.1' '$FR/tests.log') = 2 ]"
chk "(a) 변경 내용 파일 자동 작성·manifest·stable 태그" bash -c "grep -q 'Claude Code 2.1.0 -> 2.2.0' '$D/releases/0.9.1.changes' && grep -q 'Version: 0.9.1' '$D/releases/0.9.1.manifest' && [ -e '$FR/img/tst-dev@0.9.1' ]"
chk "(a) 되돌리기 기록(이전 포인터 0.9.0)·진행 상태 파일 정리" bash -c "grep -q '\"from\": \"tst-dev:0.9.0\"' '$FR/var/lib/tst/golden-update/last-promote.json' && [ ! -e '$FR/var/lib/tst/golden-update/state.json' ]"
chk "(c) 회원 갱신은 집계만(대기 1·갱신 2)·회원 이름 0·상세 로그 0600" bash -c "grep -q '갱신 2 · 대기(작업 중) 1' '$T/ua.out' && ! grep -qE 'bob|carol|alice' '$T/ua.out' && [ \"\$(stat -c %a $FR/var/lib/tst/golden-update/members-*.log | sort -u)\" = 600 ] && grep -q '다시 실행하면' '$T/ua.out'"
chk "(a) 정비 락은 끝나면 풀림" flock -n "$TST_MAINT_LOCK" true
out="$(python3 "$UAL" --status --json)"; chk "--status: stable 0.9.1·다음 0.9.2·되돌리기 0.9.1→0.9.0" python3 -c "import json,sys; d=json.loads(sys.argv[1]); assert d['stable']=='0.9.1' and d['next']=='0.9.2' and d['rollback']['from']=='tst-dev:0.9.0' and d['rollback']['to']=='tst-dev:0.9.1' and d['pending'] is None, d" "$out"

echo "   (d) 되돌리기"
: > "$FR/mua.log"; python3 "$UAL" --rollback --yes > "$T/rb.out" 2>&1; rc=$?
chk "(d) 되돌리기: 종료 0·포인터 0.9.0·백업·회원 갱신(--skip-busy)·기록 이름 바꿈" bash -c "[ $rc = 0 ] && [ \"\$(sed -n 's/^GOLDEN_IMAGE=//p' '$FR/opt/tst/config/dev-container.env')\" = tst-dev:0.9.0 ] && ls '$FR/opt/tst/config/'dev-container.env.bak.* >/dev/null && grep -q '^mua --skip-busy' '$FR/mua.log' && ls '$FR/var/lib/tst/golden-update/'last-promote.rolled-back-*.json >/dev/null && grep -q ROLLED_BACK '$T/rb.out'"
chk "(d) 포인터 파일 권한 유지(640)·다른 줄 유지" bash -c "[ \"\$(stat -c %a '$FR/opt/tst/config/dev-container.env')\" = 640 ] && grep -q '^USER_ROOT_BASE=/x' '$FR/opt/tst/config/dev-container.env'"
python3 "$UAL" --rollback --yes > "$T/rb2.out" 2>&1; rc=$?
chk "(d) 두 번째 되돌리기는 거부(기록 없음, 종료 3)·포인터 그대로" bash -c "[ $rc = 3 ] && grep -q '기록이 없습니다' '$T/rb2.out' && [ \"\$(sed -n 's/^GOLDEN_IMAGE=//p' '$FR/opt/tst/config/dev-container.env')\" = tst-dev:0.9.0 ]"
echo '{"from": "tst-dev:0.8.0", "to": "tst-dev:0.9.5", "ver": "0.9.5", "at": "x"}' > "$FR/var/lib/tst/golden-update/last-promote.json"
python3 "$UAL" --rollback --yes > "$T/rb3.out" 2>&1; rc=$?
chk "(d) 포인터가 기록과 다르면 거부(종료 3)" bash -c "[ $rc = 3 ] && grep -q '기록된 승격 결과' '$T/rb3.out'"
echo '{"from": "tst-dev:0.8.0", "to": "tst-dev:0.9.0", "ver": "0.9.0", "at": "x"}' > "$FR/var/lib/tst/golden-update/last-promote.json"
python3 "$UAL" --rollback --yes > "$T/rb4.out" 2>&1; rc=$?
chk "(d) 이전 이미지가 없으면 거부(종료 3)·포인터 그대로" bash -c "[ $rc = 3 ] && grep -q '이전 이미지 tst-dev:0.8.0 가 없습니다' '$T/rb4.out' && [ \"\$(sed -n 's/^GOLDEN_IMAGE=//p' '$FR/opt/tst/config/dev-container.env')\" = tst-dev:0.9.0 ]"

echo "   (b) 조건별 중단 — 사유 표시·포인터 불변·승격 없음"
stopcase(){   # stopcase <이름> <기대 조건 기호> <사유 일부> [run 인자...]
  local name=$1 cond=$2 why=$3; shift 3; local rc; rc=$(run "$@")
  chk "(b) $name → 종료 3·«중단: $cond»·사유·포인터 0.9.0·승격 0" bash -c "[ $rc = 3 ] && grep -q '^중단: $cond' '$T/ua.out' && grep -q -- '$why' '$T/ua.out' && grep -q 'RESULT: STOPPED $cond' '$T/ua.out' && grep -q '포인터는 바꾸지 않았습니다' '$T/ua.out' && [ \"\$(sed -n 's/^GOLDEN_IMAGE=//p' '$FR/opt/tst/config/dev-container.env')\" = tst-dev:0.9.0 ] && ! grep -qE 'promote [0-9.]+ --from [^ ]+\$' '$FR/golden.log' 2>/dev/null && [ ! -s '$FR/mua.log' ]"
}
reset_g; put_check new "$(row gh new 2.0.0 2.1.0 "")"; stopcase "수동 vendoring 항목(gh) + --strict-manual(옛 동작)" ① "손으로 vendoring 할 항목: gh" --strict-manual
chk "(b) --strict-manual 이고 수동 항목이면 RC 도 시작하지 않음" bash -c "! grep -q 'golden rc' '$FR/golden.log'"
reset_g; put_check new "$(row Playwright major 1.0.0 2.0.0 "")"; stopcase "★major(Playwright)" ① "★major: Playwright 1.0.0 -> 2.0.0"
reset_g; put_check new "$(row Paseo new 0.20.0 0.21.0 "")"; stopcase "평가 관문(mins.conf 없음)" ① "평가 관문 — Paseo 0.20.0 -> 0.21.0"
reset_g; printf 'PASEO_EVALUATED=0.20.9\n' > "$D/releases/mins.conf"; put_check new "$(row Paseo new 0.20.0 0.21.0 "")"; stopcase "평가 관문(평가한 버전과 다름)" ① "PASEO_EVALUATED=0.20.9"
chk "(b) 평가 관문이면 RC 도 시작하지 않음·Dockerfile Paseo 그대로" bash -c "! grep -q 'golden rc' '$FR/golden.log' && grep -qx 'ARG PASEO_VERSION=0.20.0' '$D/Dockerfile'"
echo "   (f) 1.13.0 — 손 항목은 보류하고 진행(기본) · 평가한 Paseo 는 채택 · PyPI(lxml) 자동 채택"
reset_g; printf 'PASEO_EVALUATED=0.21.0\n' > "$D/releases/mins.conf"; put_check new "$(row gh new 2.0.0 2.1.0 ""),$(row Paseo new 0.20.0 0.21.0 ""),$(row lxml new 5.0.0 5.1.0 "")"; rc=$(run)
chk "(f) 종료 0·DONE·포인터 0.9.1·«보류됨: gh 2.0.0 -> 2.1.0»·핀 분류에 보류 1개" bash -c "[ $rc = 0 ] && grep -q 'RESULT: DONE' '$T/ua.out' && [ \"\$(sed -n 's/^GOLDEN_IMAGE=//p' '$FR/opt/tst/config/dev-container.env')\" = tst-dev:0.9.1 ] && grep -q '보류됨: gh 2.0.0 -> 2.1.0' '$T/ua.out' && grep -q '보류 1개' '$T/ua.out'"
chk "(f) Dockerfile: Paseo·lxml·Claude 는 올리고 gh 는 ARG 없음 그대로(손 항목은 건드리지 않음)" bash -c "grep -qx 'ARG PASEO_VERSION=0.21.0' '$D/Dockerfile' && grep -qx 'ARG LXML_VERSION=5.1.0' '$D/Dockerfile' && grep -qx 'ARG CLAUDE_CODE_VERSION=2.2.0' '$D/Dockerfile' && ! grep -q GH_VERSION '$D/Dockerfile'"
chk "(f) 변경 내용 파일: 채택 항목 + 끝에 «보류(…): gh 2.0.0 -> 2.1.0» 한 줄(«- » 항목 아님)" bash -c "grep -q '^- Paseo 0.20.0 -> 0.21.0' '$D/releases/0.9.1.changes' && grep -q '^- lxml 5.0.0 -> 5.1.0' '$D/releases/0.9.1.changes' && grep -q '^보류(.*): gh 2.0.0 -> 2.1.0\$' '$D/releases/0.9.1.changes' && ! grep -q '^- gh' '$D/releases/0.9.1.changes'"
reset_g; put_check same "$(row gh new 2.0.0 2.1.0 "")"; : > "$FR/mua.log"; rc=$(run)
chk "(f) 보류 항목만 있으면 RC·승격 건너뜀(«새 버전 없음(보류 1개)»)·회원 갱신만·종료 0" bash -c "[ $rc = 0 ] && [ \"\$(cat '$FR/golden.log')\" = 'golden check --json --refresh' ] && grep -q '새 버전 없음(보류 1개)' '$T/ua.out' && grep -q '^mua --skip-busy' '$FR/mua.log'"
chk "(f) --strict-manual 은 rollback 과 함께 쓸 수 없다(사용법, 종료 2)" bash -c "python3 '$UAL' --rollback --strict-manual >/dev/null; [ \$? = 2 ]"
reset_g; put_check new "$(row gh error 2.0.0 "" ',"note":"URLError"')"; stopcase "조회 실패" ② "업스트림 조회 실패: gh"
reset_g; put_check new "$(row Bun error 1.2.0 "" ',"rate_limited":true')"; stopcase "조회 한도 초과(403)" ② "판정 불가 — 업스트림 조회 한도 초과"
reset_g; put_check new "$(row Bun same 1.2.0 1.2.0 ',"cached_at":"2026-12-08T09:00:00+0900"')"; stopcase "캐시로 채운 행이 섞임" ② "판정 불가"
reset_g; MOK=false put_check new; stopcase "manifest 이상" ② "manifest"
reset_g; stopcase "디스크 부족" ③ "기준 100000000 GiB" --min-free-gb 100000000
reset_g; ( exec 9>>"$TST_MAINT_LOCK"; flock 9; echo "backup-run pid=1" > "$TST_MAINT_LOCK"; exec sleep 20 ) & LP=$!; sleep 0.5
stopcase "정비 락 사용 중(백업)" ④ "다른 정비 작업이 실행 중입니다"; kill $LP 2>/dev/null; wait $LP 2>/dev/null
chk "(b) 락 사용 중이면 check 도 부르지 않음" bash -c "! grep -q check '$FR/golden.log' 2>/dev/null"
reset_g; touch "$FR/flag.build.fail"; stopcase "RC 빌드 실패" ⑤ "RC 빌드 실패"
reset_g; touch "$FR/flag.selftest.fail"; stopcase "selftest 실패" ⑤ "selftest 실패"
reset_g; touch "$FR/flag.canary.fail"; stopcase "canary 실패" ⑤ "canary 실패"
chk "(b) RC 실패 뒤 last-promote 기록 없음(되돌리기 대상 아님)" [ ! -e "$FR/var/lib/tst/golden-update/last-promote.json" ]
echo "   (e) 이어서 하기 — 같은 버전 RC 번호 증가"
rm "$FR/flag.canary.fail"; rc=$(run)
chk "(e) canary 실패 뒤 다시 실행: 같은 버전 0.9.1·rc2 로 새로 만들어 승격" bash -c "[ $rc = 0 ] && grep -q 'golden rc 0.9.1 --yes' '$FR/golden.log' && grep -q 'promote 0.9.1 --from tst-dev:0.9.1-rc2\$' '$FR/golden.log' && [ \"\$(sed -n 's/^GOLDEN_IMAGE=//p' '$FR/opt/tst/config/dev-container.env')\" = tst-dev:0.9.1 ] && [ -e '$FR/img/tst-dev@0.9.1-rc1' ]"
echo "   (e) 검증된 RC 재사용 — 승격 계획에서 멈춘 뒤, Dockerfile 이 그대로면 다시 빌드하지 않음"
reset_g; touch "$FR/flag.plan.fail"; stopcase "승격 계획 실패" ⑤ "승격 계획(--plan)이 성공하지 않았습니다"
rm "$FR/flag.plan.fail"; put_check same; : > "$FR/golden.log"; rc=$(run)
chk "(e) 재실행: RC 빌드 0회·검증된 rc1 재사용·승격 PASS" bash -c "[ $rc = 0 ] && ! grep -q 'golden rc' '$FR/golden.log' && grep -q '검증된 RC tst-dev:0.9.1-rc1 를 다시 씁니다' '$T/ua.out' && grep -q 'promote 0.9.1 --from tst-dev:0.9.1-rc1\$' '$FR/golden.log' && [ \"\$(sed -n 's/^GOLDEN_IMAGE=//p' '$FR/opt/tst/config/dev-container.env')\" = tst-dev:0.9.1 ]"
reset_g; touch "$FR/flag.plan.fail"; run >/dev/null; rm "$FR/flag.plan.fail"; put_check same; echo "ARG PNPM_VERSION=9.1.0" >> "$D/Dockerfile"; : > "$FR/golden.log"; rc=$(run)
chk "(e) Dockerfile 이 바뀌었으면 재사용하지 않고 rc2 를 새로 만듦" bash -c "[ $rc = 0 ] && grep -q 'golden rc 0.9.1 --yes' '$FR/golden.log' && grep -q 'from tst-dev:0.9.1-rc2\$' '$FR/golden.log'"
echo "   할 일 없음 · 승격 뒤 회원 갱신 실패 · 확인 프롬프트"
reset_g; put_check same; : > "$FR/mua.log"; rc=$(run)
chk "업스트림 새 버전 없음: RC·승격 건너뜀·회원 갱신만(대기 회원 재시도)·종료 0" bash -c "[ $rc = 0 ] && [ \"\$(cat '$FR/golden.log')\" = 'golden check --json --refresh' ] && grep -q '^mua --skip-busy' '$FR/mua.log' && grep -q 'RC·승격 건너뜀' '$T/ua.out'"
reset_g; touch "$FR/flag.mua.fail"; rc=$(run)
chk "승격 뒤 회원 갱신 실패: 종료 4·포인터는 새 버전·이름 없이 오류 줄 수만" bash -c "[ $rc = 4 ] && grep -q MEMBERS_FAILED '$T/ua.out' && [ \"\$(sed -n 's/^GOLDEN_IMAGE=//p' '$FR/opt/tst/config/dev-container.env')\" = tst-dev:0.9.1 ] && ! grep -q carol '$T/ua.out' && grep -q '오류·경고 줄 1개' '$T/ua.out'"
reset_g; out="$(echo n | python3 "$UAL" --min-free-gb 0 --disk-path "$FR" 2>&1)"; rc=$?
chk "--yes 없음: 요약 → [y/N] 에 n → 종료 0·RC 0·포인터 그대로" bash -c "[ $rc = 0 ] && grep -q '요약' <<<'$out' && grep -q '중단했습니다' <<<'$out' && ! grep -q 'golden rc' '$FR/golden.log' && [ \"\$(sed -n 's/^GOLDEN_IMAGE=//p' '$FR/opt/tst/config/dev-container.env')\" = tst-dev:0.9.0 ]"
out="$(python3 "$UAL" --min-free-gb 0 --disk-path "$FR" < /dev/null 2>&1)"; rc=$?; chk "입력 없음(EOF) → 종료 2·--yes 안내" bash -c "[ $rc = 2 ] && grep -q -- '--yes' <<<'$out'"
chk "모르는 인자(--force 등) → 사용법(종료 2)" bash -c "python3 '$UAL' --force >/dev/null; [ \$? = 2 ]"

echo "== D. golden-check 업스트림 캐시"
GC="$S/tst-golden-check-real"; fakeify host/scripts/tst-golden-check "$GC"
sed -i -e "s#/var/lib/tst#$FR/var/lib/tst#g" -e 's/os\.geteuid() == 0/True/' "$GC"
printf 'ARG CLAUDE_CODE_VERSION=2.1.0\nARG BUN_VERSION=1.2.0\n' > "$D/Dockerfile"
python3 -I - "$GC" "$FR/var/lib/tst/golden-check-cache.json" <<'PY' && ok "캐시: 7개 항목 통과" || ng "캐시 시험 실패"
import importlib.machinery, importlib.util, json, os, stat, sys, urllib.error
path, cache = sys.argv[1], sys.argv[2]
def load(argv):
    sys.argv = [path] + argv
    ld = importlib.machinery.SourceFileLoader("gc", path); m = importlib.util.module_from_spec(importlib.util.spec_from_loader("gc", ld)); ld.exec_module(m); return m
calls, mode = [], {"bun": "ok"}
def claude(): calls.append("claude"); return "2.2.0"
def bun():
    calls.append("bun")
    if mode["bun"] == "403": raise urllib.error.HTTPError("https://api.github.com/x", 403, "rate limit exceeded", {}, None)
    return "1.3.0"
def fake(m): m.CHECKS = [("Claude Code", "CLAUDE_CODE_VERSION", claude, "ver"), ("Bun", "BUN_VERSION", bun, "ver")]; return m
m = fake(load(["--json"])); rows, meta = m.upstream()
assert meta["from_cache"] is False and [r["state"] for r in rows] == ["new", "new"] and not any("_latest" in r for r in rows), (meta, rows)
assert stat.S_IMODE(os.stat(cache).st_mode) == 0o600 and not [f for f in os.listdir(os.path.dirname(cache)) if ".tmp." in f]
print("  성공: 1) 첫 조회 → 캐시 파일 0600(원자 쓰기 — 임시 파일 남지 않음)")
calls.clear(); rows, meta = fake(load(["--json"])).upstream()
assert calls == [] and meta["from_cache"] is True and [r["state"] for r in rows] == ["new", "new"] and not any(r.get("cached_at") for r in rows), (calls, rows)
print("  성공: 2) 30분 안 재호출 0회(from_cache)")
c = json.load(open(cache)); c["at"] -= 3600; c["latest"] = {k: [v[0], v[1] - 3600] for k, v in c["latest"].items()}; json.dump(c, open(cache, "w")); mode["bun"] = "403"; calls.clear()
m = fake(load(["--json"])); rows, meta = m.upstream()
assert sorted(calls) == ["bun", "claude"] and meta["from_cache"] is False, calls
b = rows[1]; assert b["state"] == "new" and b["latest"] == "1.3.0" and b.get("cached_at") and "rate_limited" not in b, b
assert json.load(open(cache))["at"] > c["at"] + 3000
print("  성공: 3) 만료 뒤 조회 한도(403) 행은 직전 성공 값 + 마지막 성공 시각(cached_at)")
calls.clear(); rows, meta = fake(load(["--json"])).upstream(); assert calls == [] and rows[1].get("cached_at"), rows
print("  성공: 4) 채운 값으로 만든 캐시도 30분 유지하며 cached_at 표시를 남김")
calls.clear(); rows, meta = fake(load(["--json", "--refresh"])).upstream()
assert sorted(calls) == ["bun", "claude"] and rows[1]["state"] == "error" and rows[1]["rate_limited"] is True and not rows[1].get("cached_at"), rows
os.remove(cache); rows, _ = fake(load(["--json"])).upstream(); assert rows[1]["state"] == "error" and rows[1]["rate_limited"] is True
print("  성공: 5) --refresh·캐시 없음 → 한도 오류는 오류 그대로(rate_limited) — 채우지 않음")
seen = []
class O:
    def open(self, req, timeout=0): seen.append(dict(req.header_items())); raise RuntimeError("stop")
m = load(["--json"]); m._OPENER = O()
for env in ("tok-123", None):
    if env: os.environ["GITHUB_TOKEN"] = env
    else: os.environ.pop("GITHUB_TOKEN", None)
    for u in ("https://api.github.com/repos/a/b", "https://registry.npmjs.org/x/latest"):
        try: m.get(u)
        except RuntimeError: pass
auth = [h.get("Authorization") for h in seen]
assert auth == ["Bearer tok-123", None, None, None], auth
print("  성공: 6) GITHUB_TOKEN 이 있으면 api.github.com 에만 Authorization, 없으면 지금처럼")
import tempfile, types
tf = tempfile.NamedTemporaryFile("w", delete=False); tf.write("tok-file\n"); tf.close(); os.chmod(tf.name, 0o600)
m.GH_TOKEN_FILE = tf.name; os.environ.pop("GITHUB_TOKEN", None); real_os = m.os
def fos(uid, mode):
    st = lambda p: types.SimpleNamespace(st_uid=uid, st_mode=mode)
    return types.SimpleNamespace(environ=os.environ, stat=st)
m.os = fos(0, 0o100600); assert m.gh_token() == "tok-file"
m.os = fos(0, 0o100644); assert m.gh_token() == ""
m.os = fos(1000, 0o100600); assert m.gh_token() == ""
os.environ["GITHUB_TOKEN"] = "tok-env"; m.os = fos(0, 0o100600); assert m.gh_token() == "tok-env"; os.environ.pop("GITHUB_TOKEN")
m.os = real_os; m.GH_TOKEN_FILE = tf.name + ".none"; assert m.gh_token() == ""
m.os = fos(0, 0o100600); m.GH_TOKEN_FILE = tf.name; seen.clear()
for u in ("https://api.github.com/repos/a/b", "https://pypi.org/pypi/x/json"):
    try: m.get(u)
    except RuntimeError: pass
assert [h.get("Authorization") for h in seen] == ["Bearer tok-file", None], seen
m.os = real_os; os.unlink(tf.name)
print("  성공: 7) GITHUB_TOKEN 없을 때 root 소유 0600 토큰 파일만 사용(그 밖·파일 없음은 익명, 환경 변수 우선, api.github.com 에만)")
PY
chk "check 출력: JSON 에 checked_at·from_cache, 표에 조회 시각·--refresh 안내" bash -c "grep -q 'upstream=rows, \*\*meta' '$GC' && grep -q -- '--refresh' '$GC'"
echo "== E. golden-changes(1.13.0) — rc 가 남긴 Dockerfile.pre-<버전> 과의 ARG 차이로 변경 내용 자동 작성"
reset_g; GCH="$S/tst-golden-changes"; fakeify host/scripts/tst-golden-changes "$GCH"; sed -i 's/os\.geteuid() != 0/False/' "$GCH"
cp "$D/Dockerfile" "$D/Dockerfile.pre-0.9.1"; sed -i -e 's/^ARG CLAUDE_CODE_VERSION=.*/ARG CLAUDE_CODE_VERSION=2.2.0/' -e 's/^ARG LXML_VERSION=.*/ARG LXML_VERSION=5.1.0/' "$D/Dockerfile"
out="$(python3 "$GCH" 0.9.1 --plan)"; rc=$?
chk "changes --plan: 종료 0·표시 이름(golden-rc AUTO)·파일 안 만듦" bash -c "[ $rc = 0 ] && grep -q '^- Claude Code 2.1.0 -> 2.2.0' <<<'$out' && grep -q '^- lxml 5.0.0 -> 5.1.0' <<<'$out' && [ ! -e '$D/releases/0.9.1.changes' ]"
python3 "$GCH" 0.9.1 >/dev/null; rc=$?
chk "changes: 종료 0·파일 0644·첫 줄 자동 기록 요약" bash -c "[ $rc = 0 ] && [ \"\$(stat -c %a '$D/releases/0.9.1.changes')\" = 644 ] && head -1 '$D/releases/0.9.1.changes' | grep -q '자동 기록 · tst-golden-changes'"
echo "사람이 쓴 내용" > "$D/releases/0.9.1.changes"; python3 "$GCH" 0.9.1 >/dev/null; rc=$?
chk "changes: 이미 있으면 덮어쓰지 않음(종료 0)" bash -c "[ $rc = 0 ] && [ \"\$(cat '$D/releases/0.9.1.changes')\" = '사람이 쓴 내용' ]"
rm "$D/releases/0.9.1.changes"; echo "RUN true" >> "$D/Dockerfile"; out="$(python3 "$GCH" 0.9.1)"; rc=$?
chk "changes: ARG 밖 변경이 있으면 만들지 않음(종료 2)" bash -c "[ $rc = 2 ] && [ ! -e '$D/releases/0.9.1.changes' ] && grep -q 'ARG 밖의 변경' <<<'$out'"
out="$(python3 "$GCH" 0.9.2)"; rc=$?; chk "changes: 근거 파일(Dockerfile.pre-0.9.2) 없으면 종료 2" [ "$rc" = 2 ]
python3 "$GCH" x.y >/dev/null; rc=$?; chk "changes: 잘못된 버전은 사용법(종료 2)" [ "$rc" = 2 ]
chk "golden 묶음 명령이 changes 를 golden-changes 로 넘긴다" grep -q 'check|rc|selftest|canary|changes|promote|progress|update-all) shift; exec "/usr/local/sbin/tst-golden-\$sub"' "$R/host/sbin/tst-golden"
chk "sbin 링크 목록에 golden-changes" grep -qP '^host/sbin/@@PFX@@-golden-changes\t/opt/@@PFX@@/scripts/@@PFX@@-golden-changes$' "$H/kit/tree/links.list"
echo "== F. Golden 소스(1.13.0) — 현재 회차 검사 파일·mins.conf 처음 값·Vercel 제거"
GV=$(cat "$R/golden/GOLDEN_VERSION"); CK="$R/golden/releases/$GV.checks"
chk "현재 GOLDEN_VERSION($GV) 의 checks 가 있고 실행 권한·bash 문법" bash -c "[ -x '$H/kit/tree/golden/releases/$GV.checks' ] && bash -n '$CK'"
chk "checks 는 mins.conf 의 MIN_*·PASEO_EVALUATED 를 본다" bash -c "grep -q 'MINS=\\\${MINS:-' '$CK' && grep -q 'PASEO_EVALUATED' '$CK' && grep -q 'claude:MIN_CLAUDE' '$CK'"
chk "checks 는 Vercel 이 없음을 확인하고 도구 버전 목록에 Vercel 이 없다" bash -c "grep -q 'Vercel CLI 없음' '$CK' && ! grep -q 'vercel:VERCEL_VERSION' '$CK'"
chk "mins.conf.seed: 필요한 키 8개(MIN_* 7 + PASEO_EVALUATED) · PASEO_EVALUATED = Dockerfile PASEO_VERSION" bash -c "f='$R/golden/releases/mins.conf.seed'; for k in MIN_CLAUDE MIN_CODEX MIN_PNPM MIN_UV MIN_AGY MIN_PLAYWRIGHT MIN_UNDICI PASEO_EVALUATED; do grep -q \"^\$k=\" \$f || exit 1; done; [ \"\$(sed -n 's/^PASEO_EVALUATED=//p' \$f)\" = \"\$(sed -n 's/^ARG PASEO_VERSION=//p' '$R/golden/Dockerfile')\" ]"
chk "설치 단계 60 이 mins.conf 를 없을 때만 놓는다" grep -q '\[ -e "\$D/releases/mins.conf" \] ||' "$H/kit/stages/60-golden.sh"
chk "Vercel 이 Golden·Golden 도구 어디에도 없다(Dockerfile·회원 준비·check·rc·selftest·PINS.list)" bash -c "! grep -qi vercel '$R/golden/Dockerfile' '$R/golden/tst-user-bootstrap.sh' '$H/kit/PINS.list' && ! grep -qE '\"Vercel\"|VERCEL_VERSION' '$S/tst-golden-rc' '$R/host/scripts/tst-golden-check' '$R/host/scripts/tst-golden-selftest'"
chk "golden-rc AUTO 에 PyPI 4종이 있고 그 ARG 가 Dockerfile 에 있다" python3 -c "
import importlib.machinery as M, importlib.util as U, re, sys
l=M.SourceFileLoader('r', sys.argv[1]); m=U.module_from_spec(U.spec_from_loader('r', l)); l.exec_module(m)
df=open(sys.argv[2]).read()
for n in ('python-pptx','lxml','Pillow','XlsxWriter'): assert n in m.AUTO, n
for al in m.AUTO.values():
    for a in al: assert re.search(r'(?m)^ARG %s=' % a, df), a
" "$R/host/scripts/tst-golden-rc" "$R/golden/Dockerfile"
finish
