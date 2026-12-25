#!/usr/bin/env bash
# 1.19.0 member-update-all --force-user <ID> 시험 — 지정한 회원 1명만 «작업 중»(tmux 세션·golden-auto 켬이면 busy 판정) 을 무시한다.
# 옵션이 없으면 기존 동작 그대로, 다른 회원이 작업 중이면 여전히 BLOCKED, 없는 ID·정지·잘못된 ID·두 번 지정은 거부.
# 실행: bash kit/tests/member_force_1190_test.sh   (가짜 root·가짜 docker — admin_fake_lib.sh)
set -uo pipefail
source "$(dirname "$0")/admin_fake_lib.sh"
build_render "$T/r"; new_root "$T/r" "$T/fr"
S="$FR/opt/tst/scripts"; M="$FR/opt/tst/config/members"
fakeify host/scripts/tst-member-update-all "$S/tst-member-update-all"
for t in access-lib.sh maint-lib.sh; do fakeify host/scripts/tst-$t "$S/tst-$t"; done
printf '#!/bin/bash\ndocker create --name "dev-$1" fake\n' > "$S/tst-dev-container-create"
for t in agent-config-provision agent-config-link; do printf '#!/bin/bash\nexit 0\n' > "$S/tst-$t"; done
printf 'import sys\n' > "$S/tst-safedir.py"
printf '#!/bin/bash\nexit 0\n' > "$FR/usr/local/sbin/tst-paseo-caddy-sync"
chmod +x "$S"/* "$FR"/usr/local/sbin/*
printf 'GOLDEN_IMAGE=fake:new\nUSER_ROOT_BASE=%s/srv/tst/users\nUPDATE_EXCLUDE_USERS="dave"\n' "$FR" > "$FR/opt/tst/config/dev-container.env"
for u in alice bob carol dave; do mkdir -p "$FR/srv/tst/users/$u"; done
export FAKE_CONTAINERS="alice bob carol dave" TST_MAINT_LOCK="$FR/maint.lock" TST_MAINT_HELD=
UA="$S/tst-member-update-all"
USAGE="Usage: tst-member-update-all [--check | --skip-busy [--deadline EPOCH]] [--force-user ID]"
reset(){ : > "$FR/docker.log"; rm -rf "$FR/recreated"; }
rms(){ grep -c '^docker rm -f dev-' "$FR/docker.log"; }
BUSY="env FAKE_BOB_RUNNING=1 FAKE_BOB_TMUX=1"

echo "== 렌더 결과"
chk "옵션·사용법 문구가 렌더에 있음" bash -c "grep -q -- '--force-user' '$R/host/scripts/tst-member-update-all' && grep -qF '$USAGE' '$R/host/scripts/tst-member-update-all'"
chk "bash -n" bash -n "$UA"

echo "== --check"
reset; out="$($BUSY bash "$UA" --check 2>&1)"; rc=$?
chk "옵션 없음: bob 작업 중 → BLOCKED(기존 동작)" bash -c "grep -q 'RESULT: BLOCKED' <<<'$out'"
reset; out="$($BUSY bash "$UA" --check --force-user bob 2>&1)"; rc=$?
chk "--force-user bob → rc 0·READY·BLOCKED 없음·경고 줄(열린 세션)" bash -c "[ $rc = 0 ] && grep -q 'RESULT: READY' <<<'$out' && ! grep -q BLOCKED <<<'$out' && grep -q 'WARNING: --force-user bob' <<<'$out' && grep -q '열린 세션' <<<'$out'"
reset; out="$($BUSY bash "$UA" --force-user bob --check 2>&1)"; chk "옵션 순서를 바꿔도 같음" bash -c "grep -q 'RESULT: READY' <<<'$out'"
chk "--check 는 컨테이너를 바꾸지 않음" [ "$(rms)" = 0 ]
reset; out="$($BUSY bash "$UA" --check --force-user alice 2>&1)"; chk "작업 중이 아닌 회원(alice)을 지정해도 bob 은 여전히 BLOCKED(강제는 지정한 1명뿐)" bash -c "grep -q 'RESULT: BLOCKED' <<<'$out'"

echo "== 거부"
for a in "--force-user zz" "--force-user dave"; do reset; out="$(bash "$UA" --check $a 2>&1)"; rc=$?
  chk "[$a] 없는 ID·갱신 제외 회원 → rc 1·거부 문구·docker 변경 0" bash -c "[ $rc = 1 ] && grep -q '대상 회원이 아님' <<<'$out' && [ $(rms) = 0 ]"; done
touch "$M/bob.suspended"; out="$($BUSY bash "$UA" --check --force-user bob 2>&1)"; rc=$?
chk "정지 회원(bob.suspended) → 거부" bash -c "[ $rc = 1 ] && grep -q '대상 회원이 아님' <<<'$out'"; rm -f "$M/bob.suspended"
for bad in "Bad!" "" "../x" "a b"; do out="$(bash "$UA" --check --force-user "$bad" 2>&1)"; rc=$?
  chk "잘못된 ID «$bad» → Usage rc 1" bash -c "[ $rc = 1 ] && [ \"\$(printf %s '$out')\" = '$USAGE' ]"; done
out="$(bash "$UA" --force-user 2>&1)"; rc=$?; chk "ID 없이 --force-user → Usage rc 1" bash -c "[ $rc = 1 ] && grep -qF '$USAGE' <<<'$out'"
out="$(bash "$UA" --check --force-user alice --force-user bob 2>&1)"; rc=$?; chk "두 번 지정 → Usage rc 1(한 번에 한 명)" bash -c "[ $rc = 1 ] && grep -qF '$USAGE' <<<'$out'"
out="$(bash "$UA" --bogus 2>&1)"; rc=$?; chk "기존 usage 오류: rc 1·문구에 [--force-user ID] 추가" bash -c "[ $rc = 1 ] && grep -qF '$USAGE' <<<'$out'"
out="$(bash "$UA" --json 2>&1)"; rc=$?; chk "--json 은 그대로(옵션 없이 동작)" bash -c "[ $rc = 0 ] && grep -q '\"result\"' <<<'$out'"

echo "== 적용"
reset; out="$($BUSY bash "$UA" 2>&1)"; rc=$?
chk "옵션 없이 bob 작업 중 → BLOCKED·rc 1·rm 0(기존 동작)" bash -c "[ $rc = 1 ] && grep -q BLOCKED <<<'$out' && [ $(rms) = 0 ]"
reset; out="$($BUSY bash "$UA" --force-user bob 2>&1)"; rc=$?
chk "--force-user bob: rc 0·alice·bob·carol 갱신(dave 는 제외)" bash -c "[ $rc = 0 ] && for u in alice bob carol; do grep -q \"\$u: PASS\" <<<'$out' || exit 1; done && [ $(rms) = 3 ] && ! grep -q 'dev-dave' '$FR/docker.log'"
chk "  bob: rm -f → create → start" bash -c "grep -q '^docker rm -f dev-bob' '$FR/docker.log' && grep -q '^docker create --name dev-bob' '$FR/docker.log' && grep -q '^docker start dev-bob' '$FR/docker.log'"
reset; out="$($BUSY bash "$UA" --skip-busy --force-user bob 2>&1)"; rc=$?
chk "--skip-busy --force-user bob: bob 도 갱신(대기 0)" bash -c "[ $rc = 0 ] && grep -q 'bob: PASS' <<<'$out' && ! grep -q 'Waiting (busy' <<<'$out'"
reset; out="$($BUSY bash "$UA" --skip-busy 2>&1)"; rc=$?
chk "--skip-busy 만: bob 은 대기(건드리지 않음)·alice·carol 만 갱신(기존 동작)" bash -c "[ $rc = 0 ] && grep -q 'Waiting (busy, not touched): bob' <<<'$out' && [ $(rms) = 2 ] && ! grep -q '^docker rm -f dev-bob' '$FR/docker.log'"
finish
