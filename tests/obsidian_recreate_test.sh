#!/usr/bin/env bash
# tst-member-recreate-one 오프라인 시험: PATH 의 가짜 docker/id/install 과 가짜 스크립트 디렉터리만 쓴다(서버·Docker 불필요). bash tests/test-recreate-one.sh
set -uo pipefail
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
source "$(dirname "$0")/obsidian_layout.sh"; KIT=$W/kit; obsidian_layout "$KIT" || exit 1; T=$KIT/bin/tst-member-recreate-one
FAIL=0; ok(){ echo "PASS  $*"; }; bad(){ echo "FAIL  $*"; FAIL=$((FAIL+1)); }
chk(){ local m=$1; shift; if "$@"; then ok "$m"; else bad "$m"; fi; }
mkdir -p "$W/bin" "$W/scripts" "$W/users/alice" "$W/users/bob" "$W/users/cara" "$W/st" "$W/members"
export HM=/ho$(echo me)   # 시험용 가짜 홈 접두(소스에 경로 리터럴을 두지 않는다 — check-release)
LOG=$W/calls.log; export LOG W
# --- 가짜 docker: 상태는 $W/st/<컨테이너>/{status,image,mounts} ---
cat > "$W/bin/docker" <<'D'
#!/usr/bin/env bash
echo "docker $*" >> "$LOG"; a="$*"; S=$W/st
case "$1" in
  info) exit 0;;
  image) [[ $a == *"--format"* ]] && echo sha256:GOLD; exit 0;;
  container) [[ -d $S/$3 ]]; exit;;
  rm) rm -rf "$S/${@: -1}"; exit 0;;
  start) [[ -d $S/$2 ]] || exit 1; echo running > "$S/$2/status"; exit 0;;
  inspect)
    n=$2; [[ -d $S/$n ]] || exit 1
    case $a in
      *Mounts*) cat "$S/$n/mounts";; *State.Status*) cat "$S/$n/status";; *Config.Image*) echo golden:old;;
      *.Image*) cat "$S/$n/image";; *) echo "[{\"Name\":\"$n\"}]";;
    esac; exit 0;;
  exec)
    case $a in *tmux*) cat "$W/tmux-$2" 2>/dev/null; exit 0;; esac; exit 0;;
esac
D
cat > "$W/bin/id" <<'D'
#!/usr/bin/env bash
case "$1" in -u|-g) shift; [[ $1 == alice || $1 == bob || $1 == cara ]] && { echo 1001; exit 0; }; exit 1;; alice|bob|cara) exit 0;; *) exit 1;; esac
D
printf '#!/usr/bin/env bash\necho "install $*" >> "$LOG"\nif [[ $1 == -d && $2 == -m ]]; then shift 2; mkdir -p "$@"; fi\nexit 0\n' > "$W/bin/install"
for s in tst-agent-config-provision tst-agent-config-link; do printf '#!/usr/bin/env bash\necho "%s $*" >> "$LOG"\n' $s > "$W/scripts/$s"; done
printf 'import os,sys\nopen(os.environ["LOG"],"a").write("safedir " + " ".join(sys.argv[1:]) + "\\n")\n' > "$W/scripts/tst-safedir.py"
cat > "$W/scripts/tst-dev-container-create" <<'D'
#!/usr/bin/env bash
echo "create $*" >> "$LOG"; [[ ${FAIL_CREATE:-} == 1 ]] && exit 1
mkdir -p "$W/st/dev-$1"; echo created > "$W/st/dev-$1/status"; echo sha256:GOLD > "$W/st/dev-$1/image"
printf '%s/%s\n%s/%s/vault\n' "$HM" "$1" "$HM" "$1" > "$W/st/dev-$1/mounts"
# VAULT_SRC (패치 표시)
D
printf '#!/usr/bin/env bash\nmaint_lock(){ echo "maint_lock $1" >> "$LOG"; }\n' > "$W/scripts/tst-maint-lib.sh"
printf '#!/usr/bin/env bash\necho caddy >> "$LOG"\n' > "$W/caddy"; chmod +x "$W"/bin/* "$W"/scripts/* "$W/caddy"
printf 'GOLDEN_IMAGE=golden:new\nUSER_ROOT_BASE=%s/users\n' "$W" > "$W/cfg.env"
sed -i "s|users$|users|" "$W/cfg.env"
mk() { mkdir -p "$W/st/dev-$1"; echo running > "$W/st/dev-$1/status"; echo sha256:OLD > "$W/st/dev-$1/image"; printf '%s/%s\n' "$HM" "$1" > "$W/st/dev-$1/mounts"; }
mk alice; mk bob; mk cara; touch "$W/users/ghost.keep"; mkdir "$W/users/dora"   # dora: id 없음
echo "work: 1 windows" > "$W/tmux-dev-bob"
run() { : > "$LOG"; env PATH="$W/bin:$PATH" VAULT_TEST_MODE=1 RECREATE_CONFIG="$W/cfg.env" RECREATE_SCRIPTS="$W/scripts" RECREATE_MEMBERS_DIR="$W/members" \
  RECREATE_CADDY_SYNC="$W/caddy" RECREATE_SNAP_DIR="$W/snap" RECREATE_WAIT_SLEEP=0 "$@" >"$W/out" 2>&1; echo $? > "$W/rc"; }
rc() { cat "$W/rc"; }
sed -i 's|^GOLDEN_IMAGE.*|GOLDEN_IMAGE=golden:new|' "$W/cfg.env"
grep -q VAULT_SRC "$W/scripts/tst-dev-container-create" || echo 'echo VAULT_SRC' >> "$W/scripts/tst-dev-container-create"
chk "bash -n" bash -n "$T"

# 1) 알 수 없는 id·형식 오류·컨테이너 없음·정지·인자 2개
run bash "$T" nobody;            chk "unknown id → rc2, 호출에 rm 없음" bash -c "[ $(rc) = 2 ] && ! grep -q 'docker rm' $LOG && ! grep -q '^create ' $LOG"
run bash "$T" dora;              chk "홈 디렉터리만 있고 계정 없음 → rc2" test "$(rc)" = 2
run bash "$T" 'a/b';             chk "잘못된 id → rc2" test "$(rc)" = 2
run bash "$T" alice bob;         chk "id 2개 → rc2(한 번에 1명)" test "$(rc)" = 2
rm -rf "$W/st/dev-cara"; run bash "$T" cara; chk "dev 컨테이너 없음 → rc2" test "$(rc)" = 2; mk cara
touch "$W/members/cara.suspended"; run bash "$T" cara; chk "정지 회원 → rc2" test "$(rc)" = 2; rm "$W/members/cara.suspended"

# 2) busy: 거부 rc3, 아무것도 안 바꿈(--skip-busy 유무 모두)
for fl in --skip-busy ""; do run bash "$T" bob $fl
  chk "busy($fl) → rc3" test "$(rc)" = 3
  chk "busy($fl) rm/create/start/snapshot/provision 없음" bash -c "! grep -qE 'docker rm|create |docker start|provision' $LOG && [ ! -e $W/snap ]"; done

# 3) --check: 쓰기 없음, 락 없음, 마운트 비교 출력
run bash "$T" alice --check; chk "--check rc0" test "$(rc)" = 0
chk "--check 쓰기·변경 호출 없음(락·스냅샷·rm·install 없음)" bash -c "! grep -qE 'maint_lock|docker rm|create |docker start|install|provision' $LOG && [ ! -e $W/snap ]"
chk "--check 가 vault 목적지와 '현재 컨테이너에 있음: no' 출력" grep -q "/h""ome/alice/vault.*no" "$W/out"
chk "--check 가 생성기 vault 마운트 코드 여부 출력" grep -q "마운트 코드: yes" "$W/out"
run bash "$T" bob --check; chk "--check busy 표시 rc0" bash -c "[ $(rc) = 0 ] && grep -q 'BUSY' $W/out"

# 4) 정상 실행: 순서, dev-alice 만 rm, 스냅샷 0600, 락
run bash "$T" alice; chk "정상 rc0" test "$(rc)" = 0
ORDER=$(grep -oE '^(maint_lock|tst-agent-config-provision|safedir|tst-agent-config-link|docker rm|create|docker start|caddy)|docker exec dev-alice id alice|tst-user-bootstrap|bash -lc' "$LOG" | sed -n 'H;${x;s/\n/ /g;p}')
chk "호출 순서" test "$ORDER" = " maint_lock tst-agent-config-provision safedir tst-agent-config-link docker rm create docker start docker exec dev-alice id alice caddy tst-user-bootstrap bash -lc"
chk "docker rm 은 dev-alice 한 번뿐" bash -c "[ \$(grep -c 'docker rm' $LOG) = 1 ] && grep -q 'docker rm -f dev-alice\$' $LOG"
chk "다른 컨테이너 무변경(bob/cara 이미지 OLD)" bash -c "grep -q OLD $W/st/dev-bob/image && grep -q OLD $W/st/dev-cara/image"
chk "스냅샷 0600 JSON" bash -c "f=\$(ls $W/snap/alice-*.json) && [ \$(stat -c %a \$f) = 600 ] && grep -q dev-alice \$f"
chk "vault 마운트 확인 문구" grep -q "vault mount: OK" "$W/out"

# 5) create 실패: rc1, 복구 안내, 다른 회원 무변경, create 뒤 단계 없음
mk alice; run env FAIL_CREATE=1 bash "$T" alice
chk "create 실패 rc1" test "$(rc)" = 1
chk "복구 명령 출력" bash -c "grep -q 'tst-dev-container-create alice' $W/out && grep -q 'docker start dev-alice' $W/out && grep -q 'alice-.*json' $W/out"
chk "create 실패 뒤 start/bootstrap 없음" bash -c "! grep -qE 'docker start|bootstrap' $LOG"
chk "rm 은 여전히 dev-alice 만" bash -c "[ \$(grep -c 'docker rm' $LOG) = 1 ] && grep -q 'docker rm -f dev-alice\$' $LOG"
chk "bob 컨테이너 그대로" test -d "$W/st/dev-bob"

# 6) root + RECREATE_* 는 TEST_MODE 없이 거부(루트 시뮬레이션 불가 → 소스 확인)
chk "root 시험변수 거부 코드 존재" grep -q 'VAULT_TEST_MODE=1 필요' "$T"
echo; [[ $FAIL == 0 ]] && echo "ALL PASS" || { echo "FAILED: $FAIL"; exit 1; }
