#!/usr/bin/env bash
# T0.3 정지 회원 건너뛰기 시험 — member-update-all·member-runtime-recreate-all 이 <ID>.suspended 표시 파일이 있는 회원의 컨테이너를 건드리지 않고(rm·create·start·run 0건),
# --check 표에 SUSPENDED 행을 내며 BLOCKED 로 치지 않고, --json 형식을 깨지 않는다. 정지가 아닌 회원은 기존대로.
# 실행: bash kit/tests/admin_suspended_skip_test.sh   (가짜 root·가짜 docker)
set -uo pipefail
source "$(dirname "$0")/admin_fake_lib.sh"
build_render "$T/r"; new_root "$T/r" "$T/fr"
S="$FR/opt/tst/scripts"; M="$FR/opt/tst/config/members"
for t in member-update-all member-runtime-recreate-all; do fakeify host/scripts/tst-$t "$S/tst-$t"; done
for t in access-lib.sh maint-lib.sh; do fakeify host/scripts/tst-$t "$S/tst-$t"; done
# 가짜 컨테이너 생성기(실제 dev-container-create 대신): docker create 를 한 번 부른다
printf '#!/bin/bash\ndocker create --name "dev-$1" fake\n' > "$S/tst-dev-container-create"
for t in agent-config-provision agent-config-link; do printf '#!/bin/bash\nexit 0\n' > "$S/tst-$t"; done
# A7: 실패 재현 대역 — 렌더가 부르는 /usr/bin/python3 -I <safedir.py> mkdirs <홈> … 자리의 스크립트를 FAILU 회원이면 거부(rc 3)하는 가짜로 바꾼다(진짜 도우미는 member_home_symlink_test 에서 시험)
printf 'import os, sys\na = sys.argv[1:]\nif a[0] == "mkdirs":\n    if a[1].rstrip("/").endswith("/" + os.environ.get("FAILU", "@@none")): sys.exit(3)\n' > "$S/tst-safedir.py"
printf '#!/bin/bash\nexit 0\n' > "$FR/usr/local/sbin/tst-paseo-caddy-sync"
chmod +x "$S"/* "$FR"/usr/local/sbin/*
printf 'GOLDEN_IMAGE=fake:new\nUSER_ROOT_BASE=%s/srv/tst/users\n' "$FR" > "$FR/opt/tst/config/dev-container.env"
sed -i "s#USER_ROOT_BASE=.*#USER_ROOT_BASE=$FR/srv/tst/users#" "$FR/opt/tst/config/dev-container.env"
for u in alice bob carol; do mkdir -p "$FR/srv/tst/users/$u"; done
export FAKE_CONTAINERS="alice bob carol" TST_MAINT_LOCK="$FR/maint.lock" TST_MAINT_HELD=
UA="$S/tst-member-update-all"; RR="$S/tst-member-runtime-recreate-all"
mut(){ grep -E '^docker (rm|run|start|create|stop|kill|restart)' "$FR/docker.log" 2>/dev/null; }   # 컨테이너를 바꾸는 호출
bobcalls(){ grep -c 'dev-bob' "$FR/docker.log" 2>/dev/null; }

echo "== 렌더 결과"
chk "update-all 에 정지 표시 검사" grep -q 'config/members/${USERNAME}.suspended' "$R/host/scripts/tst-member-update-all"
chk "runtime-recreate-all 에 정지 표시 검사" grep -q 'config/members/${USERNAME}.suspended' "$R/host/scripts/tst-member-runtime-recreate-all"

touch "$M/bob.suspended"
echo "== update-all --check (bob 정지, 컨테이너는 exited)"
: > "$FR/docker.log"; out="$(bash "$UA" --check 2>&1)"; rc=$?
chk "rc 0·RESULT: READY" bash -c "[ $rc = 0 ] && grep -q 'RESULT: READY' <<<'$out'"
chk "표에 bob SUSPENDED 행" grep -qE '^bob +dev-bob +- +SUSPENDED +- +SKIP' <<<"$out"
chk "요약: members 2(정지는 제외)·suspended 1" bash -c "grep -qE '^  members: +2' <<<'$out' && grep -qE '^  suspended: 1' <<<'$out'"
chk "정지 회원 컨테이너에 docker 호출 자체가 0건" [ "$(bobcalls)" = 0 ]
chk "컨테이너를 바꾸는 호출 0건" [ -z "$(mut)" ]

echo "== update-all --check: 정지 회원이 running 이고 tmux 세션이 있어도 BLOCKED 가 아니다"
FAKE_BOB_RUNNING=1 FAKE_BOB_TMUX=1 bash "$UA" --check >"$T/o2" 2>&1; rc=$?
chk "rc 0·BLOCKED 없음·READY" bash -c "[ $rc = 0 ] && ! grep -q BLOCKED '$T/o2' && grep -q 'RESULT: READY' '$T/o2'"
echo "   (대조) 정지 표시가 없으면 같은 상황은 BLOCKED"
rm "$M/bob.suspended"; FAKE_BOB_RUNNING=1 FAKE_BOB_TMUX=1 bash "$UA" --check >"$T/o3" 2>&1
chk "정지 아닌 회원은 기존대로 BLOCKED" grep -q 'RESULT: BLOCKED' "$T/o3"
touch "$M/bob.suspended"

echo "== update-all --json --members"
js="$(bash "$UA" --json --members 2>&1)"; rc=$?
python3 -I - "$rc" "$js" <<'PY' && ok "JSON 형식 유지(기존 키) + 필드 추가(summary.suspended·members 의 bob 행)" || ng "JSON 검사 실패"
import json, sys
rc, d = int(sys.argv[1]), json.loads(sys.argv[2])
assert rc == 0 and d["result"] == "READY" and d["version"] == 1, d
assert {"version", "at", "result", "image", "image_id", "summary", "members"} <= set(d), d
assert {"members", "ready", "busy", "missing", "current", "outdated"} <= set(d["summary"]) and d["summary"]["suspended"] == 1 and d["summary"]["members"] == 2, d["summary"]
b = [m for m in d["members"] if m["user"] == "bob"]
assert len(b) == 1 and b[0]["state"] == "SUSPENDED" and b[0]["result"] == "SKIP" and b[0]["tmux"] is None, d["members"]
a = [m for m in d["members"] if m["user"] == "alice"][0]
assert set(a) == {"user", "container", "tmux", "state", "image", "result"} and a["result"] == "READY", a
PY
js="$(bash "$UA" --json 2>&1)"; chk "--json(회원 ID 없는 집계)에 회원 ID 0건" bash -c "! grep -qE 'alice|bob|carol' <<<'$js'"

echo "== update-all 적용(bob 정지)"
: > "$FR/docker.log"; rm -rf "$FR/recreated"; out="$(bash "$UA" 2>&1)"; rc=$?
chk "rc 0·alice·carol 갱신(PASS)" bash -c "[ $rc = 0 ] && grep -q 'alice: PASS' <<<'$out' && grep -q 'carol: PASS' <<<'$out'"
chk "alice·carol 은 rm -f → create → start 가 기존대로" bash -c "for u in alice carol; do grep -q \"^docker rm -f dev-\$u\" '$FR/docker.log' && grep -q \"^docker create --name dev-\$u\" '$FR/docker.log' && grep -q \"^docker start dev-\$u\" '$FR/docker.log' || exit 1; done"
chk "정지 회원 bob: docker 호출 0건(rm/run/start/create 포함)" [ "$(bobcalls)" = 0 ]
echo "== 표시 파일을 지우면 bob 도 갱신(재개 뒤 정상)"
rm "$M/bob.suspended"; : > "$FR/docker.log"; rm -rf "$FR/recreated"; out="$(bash "$UA" 2>&1)"
chk "bob: rm -f → create → start" bash -c "grep -q '^docker rm -f dev-bob' '$FR/docker.log' && grep -q '^docker create --name dev-bob' '$FR/docker.log' && grep -q '^docker start dev-bob' '$FR/docker.log'"
touch "$M/bob.suspended"

echo "== runtime-recreate-all"
: > "$FR/docker.log"; out="$(bash "$RR" --check 2>&1)"; rc=$?
chk "--check: rc 0·READY·bob SUSPENDED 행·suspended 1" bash -c "[ $rc = 0 ] && grep -q 'RESULT: READY' <<<'$out' && grep -qE '^bob +dev-bob +- +SUSPENDED +SKIP' <<<'$out' && grep -qE '^  suspended: 1' <<<'$out'"
chk "--check: bob 에 docker 호출 0건" [ "$(bobcalls)" = 0 ]
FAKE_BOB_RUNNING=1 FAKE_BOB_TMUX=1 bash "$RR" --check >"$T/o4" 2>&1; rc=$?
chk "정지 회원의 tmux 는 BLOCKED 로 치지 않음" bash -c "[ $rc = 0 ] && ! grep -q BLOCKED '$T/o4'"
: > "$FR/docker.log"; rm -rf "$FR/recreated"; out="$(bash "$RR" 2>&1)"; rc=$?
chk "적용: rc 0·alice·carol 재생성" bash -c "[ $rc = 0 ] && for u in alice carol; do grep -q \"^docker rm -f dev-\$u\" '$FR/docker.log' && grep -q \"^docker create --name dev-\$u\" '$FR/docker.log' && grep -q \"^docker start dev-\$u\" '$FR/docker.log' || exit 1; done"
chk "적용: bob 에 docker 호출 0건" [ "$(bobcalls)" = 0 ]

echo "== I2: 회원 한 명의 준비 단계 실패(safedir mkdirs 거부: 링크·root 소유)가 루프 전체를 멈추지 않는다"
for pair in "update-all:$UA" "runtime-recreate-all:$RR"; do
  n=${pair%%:*}; sc=${pair#*:}
  : > "$FR/docker.log"; rm -rf "$FR/recreated"; out="$(FAILU=alice bash "$sc" 2>&1)"; rc=$?
  chk "I2($n) alice 실패에도 carol 은 갱신된다(루프 계속)" grep -q 'carol: PASS' <<<"$out"
  chk "I2($n) 실패한 alice 는 건너뜀·기존 컨테이너 손대지 않음(rm·create·start·run 0건)" bash -c "grep -q 'WARNING: alice skipped' <<<'$out' && ! grep -qE '^docker (rm|run|start|create).* dev-alice|^docker create --name dev-alice' '$FR/docker.log'"
  chk "I2($n) 끝에 실패 목록을 출력하고 종료 코드는 비-0" bash -c "[ $rc != 0 ] && grep -q 'FAILED members.*alice' <<<'$out'"
  : > "$FR/docker.log"; rm -rf "$FR/recreated"; out="$(bash "$sc" 2>&1)"; rc=$?
  chk "I2($n) 실패가 없으면 종료 코드 0·실패 목록 없음(기존대로)" bash -c "[ $rc = 0 ] && ! grep -q 'FAILED members' <<<'$out'"
done
finish
