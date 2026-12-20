#!/usr/bin/env bash
# golden-auto 모듈 시험(2) — 렌더된 실제 도구를 가짜 root·가짜 docker·가짜 systemctl 로 돌린다.
#  A. member-update-all: 모듈 꺼짐 = 예전(tmux) 그대로 · 켬 = <접두어>-member-busy 판정(도구 없음·오류 = 작업 중, 멈춘 컨테이너 = 작업 중 아님) · 지우기 직전 재판정
#     --skip-busy --deadline: 지난 시각·HOLD·veto.d(만료·못 읽음)·멈춘 컨테이너 = 건드리지 않음 · 사용법
#  B. golden update-all --pin-file · --no-members: 고정 목록만 채택(밖의 새 판·★major 는 빼고 rc --without) · 목록과 다르면 ① · 회원 갱신 건너뜀 · 옛 동작 불변
#  C. 설치 단계 61-golden-auto: 꺼짐·켠 적 없음 = 아무것도 안 함 · 켬 = 설정·폴더·표본 타이머만(주간 타이머는 안 켬) · 설정 보존 · 끔 = 타이머 4개 끔
#  D. systemd 유닛 형식(시각·KillMode·OnFailure) — systemd-analyze 가 있으면 verify
# 실제 이미지 빌드·회원 컨테이너 재생성·타이머 발화는 하지 않는다(VM·실서버에서만). 실행: bash kit/tests/golden_auto_kit_test.sh
set -uo pipefail
source "$(dirname "$0")/admin_fake_lib.sh"
build_render "$T/r"; new_root "$T/r" "$T/fr"

echo "== A. member-update-all(작업 중 판정·--deadline)"
S="$FR/opt/tst/scripts"
for t in member-update-all access-lib.sh maint-lib.sh; do fakeify host/scripts/tst-$t "$S/tst-$t"; done
printf '#!/bin/bash\ndocker create --name "dev-$1" fake\n' > "$S/tst-dev-container-create"
for t in agent-config-provision agent-config-link; do printf '#!/bin/bash\nexit 0\n' > "$S/tst-$t"; done
printf 'import sys\n' > "$S/tst-safedir.py"; printf '#!/bin/bash\nexit 0\n' > "$FR/usr/local/sbin/tst-paseo-caddy-sync"
# 가짜 판정 도구: $FR/busy.<컨테이너> 가 있으면 작업 중(0), 없으면 작업 중 아님(10). busy.<컨테이너>.after=N 이면 N 번째 호출부터 작업 중
cat > "$FR/usr/local/sbin/tst-member-busy" <<EOF
#!/bin/bash
echo "busy \$*" >> "$FR/busy.log"; c=\$2; n=\$(( \$(cat "$FR/busy.\$c.n" 2>/dev/null || echo 0) + 1 )); echo \$n > "$FR/busy.\$c.n"
[ -e "$FR/busy.\$c" ] && { echo "busy cpu"; exit 0; }
[ -e "$FR/busy.\$c.after" ] && [ \$n -ge \$(cat "$FR/busy.\$c.after") ] && { echo "busy new-agent"; exit 0; }
echo "idle"; exit 10
EOF
chmod +x "$S"/* "$FR"/usr/local/sbin/*
printf 'GOLDEN_IMAGE=fake:new\nUSER_ROOT_BASE=%s/srv/tst/users\n' "$FR" > "$FR/opt/tst/config/dev-container.env"
for u in alice bob carol; do mkdir -p "$FR/srv/tst/users/$u"; done
export FAKE_CONTAINERS="alice bob carol" TST_MAINT_LOCK="$FR/maint.lock" TST_MAINT_HELD= FAKE_BOB_RUNNING=1
UA="$S/tst-member-update-all"
GA="$FR/etc/tst/golden-auto"; mkdir -p "$GA/veto.d"
mods(){ printf 'PFX=tst\nMODULES="postgres caddy golden portal%s"\n' "${1:+ $1}" > "$FR/etc/tst/site.env"; }
clean(){ : > "$FR/docker.log"; : > "$FR/busy.log"; rm -rf "$FR/recreated" "$FR"/busy.*.n; }
touched(){ grep -E "^docker (rm|create|start).*dev-$1" "$FR/docker.log" >/dev/null; }
export -f touched

mods; export FAKE_BOB_TMUX=1; clean; out="$(bash "$UA" --check 2>&1)"
chk "꺼짐: 표 머리 TMUX · bob tmux 세션 → BLOCKED · 판정 도구 안 부름" bash -c "grep -q 'CONTAINER          TMUX' <<<'$out' && grep -q 'RESULT: BLOCKED' <<<'$out' && grep -q 'active tmux sessions' <<<'$out' && [ ! -s '$FR/busy.log' ]"
clean; out="$(bash "$UA" --skip-busy 2>&1)"; rc=$?
chk "꺼짐: --skip-busy 예전과 같음(bob 대기·alice·carol 갱신·Updated: 2)" bash -c "[ $rc = 0 ] && grep -q '^Updated: 2$' <<<'$out' && ! grep -qE '^docker (rm|create|start).*dev-bob' '$FR/docker.log' && [ ! -s '$FR/busy.log' ] && ! grep -q 'Skipped (not running)' <<<'$out'"
unset FAKE_BOB_TMUX

mods golden-auto; touch "$FR/busy.dev-bob"; clean; out="$(bash "$UA" --check 2>&1)"
chk "켬: 표 머리 BUSY · tmux 대신 판정 도구(check dev-<ID>) · bob 작업 중 → BLOCKED(문구 바뀜)" bash -c "grep -q 'CONTAINER          BUSY' <<<'$out' && grep -q 'RESULT: BLOCKED' <<<'$out' && grep -q 'recent CPU or new agent' <<<'$out' && grep -q '^busy check dev-bob$' '$FR/busy.log' && ! grep -q 'tmux' '$FR/docker.log'"
out="$(bash "$UA" --json --members 2>&1)"; rc=$?
chk "켬: --json 은 그대로 동작(BLOCKED=2 · tmux 칸에 0·1)" bash -c "[ $rc = 2 ] && python3 -c 'import json,sys; d=json.loads(sys.argv[1]); r={m[\"user\"]:m[\"tmux\"] for m in d[\"members\"]}; assert r==dict(alice=0,bob=1,carol=0), r' '$out'"
clean; out="$(bash "$UA" --skip-busy 2>&1)"; rc=$?
chk "켬: --skip-busy → bob 대기(건드리지 않음)·alice·carol 갱신" bash -c "[ $rc = 0 ] && grep -q '^Updated: 2$' <<<'$out' && ! touched bob && touched alice && touched carol"
rm "$FR/busy.dev-bob"; echo 3 > "$FR/busy.dev-carol.after"; clean; out="$(bash "$UA" --skip-busy 2>&1)"
chk "켬: 점검(1)·차례(2) 때는 한가했고 rm 바로 앞(3)에서 작업 중 → carol 대기 · 컨테이너 그대로" bash -c "grep -q '^Waiting (busy, not touched): carol$' <<<'$out' && ! touched carol && touched alice && [ \$(grep -c 'check dev-carol' '$FR/busy.log') = 3 ]"
rm "$FR/busy.dev-carol.after"
mv "$FR/usr/local/sbin/tst-member-busy" "$T/busy.bak"; clean; out="$(bash "$UA" --skip-busy 2>&1)"
chk "켬 + 판정 도구 없음 → 모두 작업 중(아무도 다시 만들지 않음)" bash -c "grep -q 'RESULT: PARTIAL' <<<'$out' && grep -q '^Updated: 0$' <<<'$out' && ! grep -qE '^docker (rm|create)' '$FR/docker.log'"
mv "$T/busy.bak" "$FR/usr/local/sbin/tst-member-busy"
unset FAKE_BOB_RUNNING; clean; out="$(bash "$UA" --check 2>&1)"
chk "켬: 멈춘 컨테이너(bob exited)는 작업 중 아님(READY) · 판정 도구 안 부름" bash -c "grep -E '^bob .* exited .* READY' <<<'$out' >/dev/null && ! grep -q 'dev-bob' '$FR/busy.log'"

echo "   --skip-busy --deadline(컨트롤러 전용)"
FUT=$(( $(date +%s) + 3600 )); PAST=$(( $(date +%s) - 60 ))
clean; out="$(bash "$UA" --skip-busy --deadline $FUT 2>&1)"; rc=$?
chk "--deadline: 멈춘 bob 은 «Skipped (not running, not touched)» · 다시 만들지도 켜지도 않음 · 나머지 갱신" bash -c "[ $rc = 0 ] && grep -q '^Skipped (not running, not touched): bob$' <<<'$out' && ! touched bob && touched alice && touched carol && grep -q '^Skipped (not running): 1$' <<<'$out'"
export FAKE_BOB_RUNNING=1
clean; out="$(bash "$UA" --skip-busy --deadline $PAST 2>&1)"
chk "--deadline 이 지남 → 모두 «Deferred (deadline, not touched)» · 컨테이너 변경 0" bash -c "[ \$(grep -c '^Deferred (deadline, not touched): ' <<<'$out') = 3 ] && ! grep -qE '^docker (rm|create|start)' '$FR/docker.log'"
touch "$GA/HOLD"; clean; out="$(bash "$UA" --skip-busy --deadline $FUT 2>&1)"
chk "HOLD → 모두 Deferred" bash -c "[ \$(grep -c '^Deferred' <<<'$out') = 3 ] && ! grep -qE '^docker (rm|create)' '$FR/docker.log'"
clean; out="$(bash "$UA" --skip-busy 2>&1)"
chk "--deadline 없는 수동 원클릭은 HOLD 로 멈추지 않음(예전 동작)" bash -c "grep -q '^Updated: 3$' <<<'$out'"
rm "$GA/HOLD"; printf 'reason=x\nexpires=%s\n' $PAST > "$GA/veto.d/site"; clean; out="$(bash "$UA" --skip-busy --deadline $FUT 2>&1)"
chk "veto.d 만료 → 진행" bash -c "grep -q '^Updated: 3$' <<<'$out'"
printf 'reason=x\nexpires=%s\n' $FUT > "$GA/veto.d/site"; clean; out="$(bash "$UA" --skip-busy --deadline $FUT 2>&1)"
chk "veto.d 유효(만료 전) → Deferred" bash -c "[ \$(grep -c '^Deferred' <<<'$out') = 3 ]"
printf 'reason=x\n' > "$GA/veto.d/site"; clean; out="$(bash "$UA" --skip-busy --deadline $FUT 2>&1)"
chk "veto.d expires 없음 → 있기만 해도 유효" bash -c "[ \$(grep -c '^Deferred' <<<'$out') = 3 ]"
rm "$GA/veto.d/site"; ln -s "$T/nowhere" "$GA/veto.d/linked"; clean; out="$(bash "$UA" --skip-busy --deadline $FUT 2>&1)"
chk "veto.d 깨진 링크(못 읽음) → 유효" bash -c "[ \$(grep -c '^Deferred' <<<'$out') = 3 ]"
rm "$GA/veto.d/linked"
for a in "--skip-busy --deadline abc" "--deadline $FUT" "--skip-busy --deadline" "--check --deadline $FUT"; do
  # shellcheck disable=SC2086
  out="$(bash "$UA" $a 2>&1)"; rc=$?; chk "사용법 오류: $a → rc 1" bash -c "[ $rc = 1 ] && grep -q 'Usage:.*--deadline EPOCH' <<<'$out'"
done
unset FAKE_BOB_RUNNING FAKE_CONTAINERS

echo "== B. golden update-all --pin-file · --no-members"
new_root "$T/r" "$T/g"; S="$FR/opt/tst/scripts"; D="$FR/opt/tst/images/dev"; mkdir -p "$D/releases" "$FR/var/lib/tst" "$FR/img"
cat > "$FR/bin/docker" <<EOF
#!/bin/bash
echo "docker \$*" >> "$FR/docker.log"; I="$FR/img"
ref(){ for a in "\$@"; do case \$a in -*|'{{'*|image|inspect) ;; *:*) echo "\$a"; return;; esac; done; }
fn(){ echo "\$I/\${1/:/@}"; }
case "\$1" in
  images) for x in "\$I"/"\$2"@*; do [ -e "\$x" ] && echo "\${x##*@}"; done; exit 0;;
  image) f=\$(fn "\$(ref "\$@")"); [ -e "\$f" ] && cat "\$f" || exit 1;;
  build) t=""; while [ \$# -gt 0 ]; do [ "\$1" = -t ] && t=\$2; shift; done; echo "sha256:\$(date +%s%N)" > "\$(fn "\$t")"; echo "#9 DONE";;
  tag) cp "\$(fn "\$2")" "\$(fn "\$3")";;
esac
exit 0
EOF
printf '#!/bin/bash\nd=0; a=(); while [ $# -gt 0 ]; do case $1 in -d) d=1;; -o|-g|-m) shift;; *) a+=("$1");; esac; shift; done\nif [ $d = 1 ]; then mkdir -p "${a[@]}"; else cp "${a[0]}" "${a[1]}"; fi\n' > "$FR/bin/install"
chmod +x "$FR/bin/docker" "$FR/bin/install"
for t in golden-rc golden-promote maint-lib.sh; do fakeify host/scripts/tst-$t "$S/tst-$t"; done
sed -i -e 's/os\.geteuid() != 0/False/' -e 's/time\.sleep(15)/time.sleep(0.1)/' "$S/tst-golden-rc"; sed -i -e 's/\[\[ \$EUID -eq 0 \]\]/true/' "$S/tst-golden-promote"
for t in selftest canary; do printf '#!/bin/bash\necho "PASS %s"\n' $t > "$S/tst-golden-$t"; done
printf '#!/bin/bash\ncat "%s/check.json"\n' "$FR" > "$S/tst-golden-check"
UAL="$FR/usr/local/sbin/tst-golden-update-all"; fakeify host/sbin/tst-golden-update-all "$UAL"
sed -i -e "s#/var/lib/tst#$FR/var/lib/tst#g" -e 's/os\.geteuid() != 0/False/' "$UAL"
cat > "$FR/usr/local/sbin/tst-golden" <<EOF
#!/bin/bash
echo "golden \$*" >> "$FR/golden.log"
case "\$1" in
  check) cat "$FR/check.json"; exit 10;;
  rc) shift; exec python3 "$S/tst-golden-rc" "\$@";;
  promote) shift; exec bash "$S/tst-golden-promote" "\$@";;
esac
exit 2
EOF
printf '#!/bin/bash\necho "mua $*" >> "%s/mua.log"\necho "Updated: 0"\n' "$FR" > "$S/tst-member-update-all"
chmod +x "$FR"/usr/local/sbin/* "$S"/*
export TST_MAINT_LOCK="$FR/run/tst-maintenance.lock" TST_MAINT_HELD=
row(){ printf '{"name":"%s","state":"%s","pinned":"%s","latest":"%s"}' "$@"; }
put(){ local IFS=,; printf '{"current":{"pointer":"tst-dev:0.9.0","images":[],"running":{},"stale":[],"manifest":"x","manifest_ok":true,"disk":"-"},"upstream":[%s]}\n' "$*" > "$FR/check.json"; }
reset_g(){ rm -rf "$FR/img"/* "$D/releases"/* "$FR/var/lib/tst/golden-update" "$FR/golden.log" "$FR/mua.log" "$D"/Dockerfile.pre-*; mkdir -p "$FR/img"
  printf 'ARG CLAUDE_CODE_VERSION=2.1.0\nARG CODEX_VERSION=1.0.0\nARG PNPM_VERSION=9.0.0\nARG PASEO_VERSION=0.20.0\n' > "$D/Dockerfile"
  printf 'GOLDEN_IMAGE=tst-dev:0.9.0\nUSER_ROOT_BASE=/x\n' > "$FR/opt/tst/config/dev-container.env"
  echo sha256:STABLE090 > "$FR/img/tst-dev@0.9.0"; echo "Version: 0.9.0" > "$D/releases/0.9.0.manifest"
  put "$(row 'Claude Code' new 2.1.0 2.2.0)" "$(row Codex new 1.0.0 1.0.1)" "$(row pnpm major 9.0.0 10.0.0)" "$(row Paseo new 0.20.0 0.21.0)" "$(row gh new 2.0.0 2.1.0)"; }
PTR(){ sed -n 's/^GOLDEN_IMAGE=//p' "$FR/opt/tst/config/dev-container.env"; }
run(){ python3 "$UAL" --yes --min-free-gb 0 --disk-path "$FR" "$@" > "$T/ua.out" 2>&1; echo $?; }
echo '{"Claude Code": "2.2.0"}' > "$T/pins.json"
reset_g; rc=$(run --pin-file "$T/pins.json" --no-members)
chk "고정 목록(Claude 2.2.0)만: ★major(pnpm)·평가 전 Paseo·손 항목(gh)·목록 밖 Codex 가 있어도 멈추지 않고 승격 · 종료 0" bash -c "[ $rc = 0 ] && grep -q 'RESULT: DONE' '$T/ua.out' && [ \"\$(sed -n 's/^GOLDEN_IMAGE=//p' '$FR/opt/tst/config/dev-container.env')\" = tst-dev:0.9.1 ] && grep -q '고정 목록: 채택 후보 1개 · 이번 회차에서 뺌 4개' '$T/ua.out'"
chk "rc 에 뺀 항목을 --without 으로 넘김 · Dockerfile 은 Claude 만 바뀜(Codex·pnpm·Paseo 그대로)" bash -c "grep -q '^golden rc 0.9.1 --yes --without codex --without pnpm --without paseo --without gh$' '$FR/golden.log' && grep -qx 'ARG CLAUDE_CODE_VERSION=2.2.0' '$D/Dockerfile' && grep -qx 'ARG CODEX_VERSION=1.0.0' '$D/Dockerfile' && grep -qx 'ARG PNPM_VERSION=9.0.0' '$D/Dockerfile' && grep -qx 'ARG PASEO_VERSION=0.20.0' '$D/Dockerfile'"
chk "--no-members: 회원 갱신을 부르지 않음 · «[5/5] … 건너뜀(--no-members)» · last-promote 기록" bash -c "[ ! -e '$FR/mua.log' ] && grep -q '^\[5/5\] 회원 컨테이너 갱신 건너뜀(--no-members' '$T/ua.out' && grep -q '\"to\": \"tst-dev:0.9.1\"' '$FR/var/lib/tst/golden-update/last-promote.json'"
echo '{"Claude Code": "2.3.0"}' > "$T/pins2.json"
reset_g; rc=$(run --pin-file "$T/pins2.json" --no-members)
chk "업스트림이 목록과 다름(2.3.0 vs 2.2.0) → ① 멈춤 · RC 안 함 · 포인터 그대로" bash -c "[ $rc = 3 ] && grep -q '^중단: ① .*고정 목록(--pin-file)과 지금 업스트림이 다릅니다: Claude Code 2.3.0(지금 2.2.0)' '$T/ua.out' && ! grep -q 'golden rc' '$FR/golden.log' && [ \"\$(sed -n 's/^GOLDEN_IMAGE=//p' '$FR/opt/tst/config/dev-container.env')\" = tst-dev:0.9.0 ]"
printf '{"Claude Code": "2.2.0", "x": "a b"}' > "$T/bad.json"
reset_g; rc=$(run --pin-file "$T/bad.json"); chk "잘못된 --pin-file(버전에 공백) → 종료 2" bash -c "[ $rc = 2 ] && grep -q -- '--pin-file 을 읽지 못했습니다' '$T/ua.out'"
reset_g; rc=$(run --pin-file "$T/none.json"); chk "없는 --pin-file → 종료 2" [ "$rc" = 2 ]
reset_g; rc=$(run --pin-file rel.json); chk "상대 경로 --pin-file → 사용법(종료 2)" [ "$rc" = 2 ]
chk "--pin-file·--no-members 는 rollback 과 함께 쓸 수 없다(종료 2)" bash -c "python3 '$UAL' --rollback --no-members >/dev/null; [ \$? = 2 ]"
reset_g; rc=$(run)
chk "옵션 없으면 옛 동작 그대로: ★major(pnpm) 로 ① 멈춤" bash -c "[ $rc = 3 ] && grep -q '★major: pnpm' '$T/ua.out'"
reset_g; put "$(row 'Claude Code' new 2.1.0 2.2.0)"; : > "$FR/golden.log"; rc=$(run)
chk "옵션 없으면 회원 갱신까지(--skip-busy)" bash -c "[ $rc = 0 ] && grep -q '^mua --skip-busy' '$FR/mua.log'"

echo "== C. 설치 단계 61-golden-auto"
ST="$H/kit/stages/61-golden-auto.sh"; SR="$T/sroot"; rm -rf "$SR"; mkdir -p "$SR/etc/tst" "$SR/var/lib/tst" "$SR/usr/local/sbin" "$T/sbin"
sed -e "s#/etc/\$PFX#$SR/etc/tst#g" -e "s#/var/lib/\$PFX#$SR/var/lib/tst#g" -e "s#/usr/local/sbin/\$PFX#$SR/usr/local/sbin/tst#g" "$ST" > "$T/61.sh"
printf '#!/bin/bash\necho "systemctl $*" >> "%s/systemctl.log"\ncase "$1" in is-enabled) [ -e "%s/enabled" ];; *) exit 0;; esac\n' "$T" "$T" > "$T/sbin/systemctl"
printf '#!/bin/bash\nd=0; m=; a=(); while [ $# -gt 0 ]; do case $1 in -d) d=1;; -m) m=$2; shift;; -o|-g) shift;; *) a+=("$1");; esac; shift; done\nfor p in "${a[@]}"; do mkdir -p "$p"; [ -n "$m" ] && chmod "$m" "$p"; done\n' > "$T/sbin/install"
chmod +x "$T"/sbin/*
st61(){ : > "$T/systemctl.log"; PATH="$T/sbin:$PATH" PFX=tst DEVMARU_MODULES="$1" bash "$T/61.sh" > "$T/61.out" 2>&1; echo $?; }
rc=$(st61 "postgres caddy golden portal")
chk "꺼짐·켠 적 없음 → 아무것도 안 함(systemctl 0회·폴더 없음)" bash -c "[ $rc = 0 ] && [ ! -s '$T/systemctl.log' ] && [ ! -e '$SR/etc/tst/golden-auto' ] && grep -q '선택하지 않아 건너뜀' '$T/61.out'"
rc=$(st61 "postgres caddy golden portal golden-auto")
chk "켬 + 도구 없음 → 실패(20 단계 안내)" bash -c "[ $rc = 1 ] && grep -q '도구가 없습니다' '$T/61.out'"
for t in golden-auto member-busy; do printf '#!/bin/sh\n' > "$SR/usr/local/sbin/tst-$t"; chmod +x "$SR/usr/local/sbin/tst-$t"; done
rc=$(st61 "postgres caddy portal golden-auto")
chk "golden 모듈 없이 켬 → 실패" bash -c "[ $rc = 1 ] && grep -q 'golden 모듈이 필요' '$T/61.out'"
rc=$(st61 "postgres caddy golden portal golden-auto")
chk "켬 → 설정(알림 없음·메모리 0)·guards.d·veto.d(0755)·상태(0700)·표본 타이머만 enable --now · 주간 타이머 안 켬" bash -c "[ $rc = 0 ] && grep -qx 'NOTIFY_EMAIL=' '$SR/etc/tst/golden-auto/golden-auto.conf' && grep -qx 'MEM_START_GIB=0' '$SR/etc/tst/golden-auto/golden-auto.conf' \
  && [ \"\$(stat -c %a '$SR/etc/tst/golden-auto/veto.d')\" = 755 ] && [ -d '$SR/etc/tst/golden-auto/guards.d' ] && [ \"\$(stat -c %a '$SR/var/lib/tst/golden-auto')\" = 700 ] \
  && grep -qx 'systemctl enable --now tst-member-busy-sample.timer' '$T/systemctl.log' && ! grep -E '^systemctl enable.*tst-golden-auto' '$T/systemctl.log' && grep -q 'sudo systemctl enable --now tst-golden-auto.timer' '$T/61.out'"
echo "NOTIFY_EMAIL=ops@example.org" > "$SR/etc/tst/golden-auto/golden-auto.conf"; touch "$SR/etc/tst/golden-auto/HOLD"
rc=$(st61 "postgres caddy golden portal golden-auto")
chk "다시 실행(update) → 관리자가 고친 설정·HOLD 보존" bash -c "[ $rc = 0 ] && grep -qx 'NOTIFY_EMAIL=ops@example.org' '$SR/etc/tst/golden-auto/golden-auto.conf' && [ -e '$SR/etc/tst/golden-auto/HOLD' ]"
rc=$(st61 "postgres caddy golden portal")
chk "끔(켠 적 있음) → 타이머 4개 disable --now · 설정·상태 남김" bash -c "[ $rc = 0 ] && grep -qx 'systemctl disable --now tst-golden-auto.timer tst-golden-auto-members.timer tst-golden-auto-heartbeat.timer tst-member-busy-sample.timer' '$T/systemctl.log' && [ -e '$SR/etc/tst/golden-auto/golden-auto.conf' ] && [ -d '$SR/var/lib/tst/golden-auto' ]"
chk "bash -n 61-golden-auto.sh" bash -n "$ST"

echo "== D. systemd 유닛"
U="$R/host/systemd"
chk "유닛 9개 렌더됨" [ "$(ls "$U" | grep -cE '^tst-(golden-auto|member-busy-sample)')" = 9 ]
chk "주간 매일 01:10(--scheduled)·매일 03:10·월 08:30·5분 · 주간·매일 Persistent=false" bash -c "grep -qx 'OnCalendar=\*-\*-\* 01:10:00' '$U/tst-golden-auto.timer' && grep -qx 'Persistent=false' '$U/tst-golden-auto.timer' && grep -qx 'OnCalendar=\*-\*-\* 03:10:00' '$U/tst-golden-auto-members.timer' && grep -qx 'Persistent=false' '$U/tst-golden-auto-members.timer' && grep -qx 'OnCalendar=Mon \*-\*-\* 08:30:00' '$U/tst-golden-auto-heartbeat.timer' && grep -qx 'OnCalendar=\*:0/5' '$U/tst-member-busy-sample.timer' && grep -qx 'ExecStart=/usr/local/sbin/tst-golden-auto run --scheduled' '$U/tst-golden-auto.service'"
chk "시간 제한이 하드 스톱보다 늦음(4h·2h) · KillMode=mixed · TimeoutStopSec=20min · 멈춤(3)은 성공 · OnFailure" bash -c "for u in tst-golden-auto tst-golden-auto-members; do grep -qx 'KillMode=mixed' '$U/'\$u.service && grep -qx 'TimeoutStopSec=20min' '$U/'\$u.service && grep -qx 'SuccessExitStatus=3' '$U/'\$u.service || exit 1; done
  grep -qx 'TimeoutStartSec=4h' '$U/tst-golden-auto.service' && grep -qx 'TimeoutStartSec=2h' '$U/tst-golden-auto-members.service' && for u in tst-golden-auto tst-golden-auto-members tst-golden-auto-heartbeat; do grep -qx 'OnFailure=tst-golden-auto-onfailure@%n.service' '$U/'\$u.service || exit 1; done && grep -qx 'ExecStart=/usr/local/sbin/tst-golden-auto onfailure %i' '$U/tst-golden-auto-onfailure@.service'"
if command -v systemd-analyze >/dev/null && systemd-analyze --version >/dev/null 2>&1; then chk "systemd-analyze verify(유닛 9개, 실행 파일 경로 경고 제외)" bash -c "! systemd-analyze verify '$U'/tst-golden-auto*.service '$U'/tst-golden-auto*.timer '$U'/tst-member-busy-sample.* 2>&1 | grep -v -E 'Command .* is not executable|No such file|Failed to prepare filename' | grep -q ."
else echo "  (systemd-analyze 없음 — 유닛은 형식 검사만)"; fi
finish
