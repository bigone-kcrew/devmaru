#!/usr/bin/env bash
# 1.17.1 시험 — 회원 SSH 관문 기본값(새 설치 켬·update 키 없음은 꺼진 채+안내·명시 0 존중)과 사전 점검 /srv 30GB 의 update 분기. 서버·VM 없음.
# 실행: bash kit/tests/ssh_gate_default_1171_test.sh
set -uo pipefail
H=$(cd "$(dirname "$0")/.." && pwd); P=0; F=0; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
chk(){ local n=$1; shift; if "$@" >/dev/null 2>&1; then echo "  성공: $n"; P=$((P+1)); else echo "  실패: $n"; F=$((F+1)); fi; }
# 설치기 finalize()+write_site() 를 직접 부른다. 인자: <installed 0|1> [KEY=값 ...] → 출력: MEMBER_SSH_GATE 값(없으면 «없음») 과 site.env 의 해당 줄
cat > "$T/fin.py" <<'PY'
import importlib.machinery, importlib.util, sys, tempfile, os
l = importlib.machinery.SourceFileLoader("di", sys.argv[1]); sp = importlib.util.spec_from_loader("di", l); m = importlib.util.module_from_spec(sp); l.exec_module(m)
m.ETC = tempfile.mkdtemp(); site = f"{m.ETC}/tst/site.env"
if sys.argv[2] == "1": os.makedirs(os.path.dirname(site)); open(site, "w").write("PFX=tst\n")   # 이미 설치된 서버(update)
v = {"PFX": "tst", "BRAND": "T", "DOMAIN": "example.org", "ADMIN_USER": os.popen("id -un").read().strip(), "MODULES": "postgres caddy golden portal", "ONBOARD_CHANNELS": "screen"}
for kv in sys.argv[3:]: k, x = kv.split("=", 1); v[k] = x
v = m.finalize(v); m.write_site(v, site)
print(v.get("MEMBER_SSH_GATE", "없음"), [l.strip() for l in open(site) if l.startswith("MEMBER_SSH_GATE")])
PY
fin(){ python3 -W ignore -I "$T/fin.py" "$H/bin/devmaru-install" "$@" 2>&1 | tail -1; }
echo "== 설치기 기본값"
chk "새 설치·키 없음 → 1(site.env 에 기록)" test "$(fin 0)" = "1 ['MEMBER_SSH_GATE=1']"
chk "새 설치·명시 0 → 0" test "$(fin 0 MEMBER_SSH_GATE=0)" = "0 ['MEMBER_SSH_GATE=0']"
chk "update(설치된 site.env)·키 없음 → 꺼진 채(키를 쓰지 않음)" test "$(fin 1)" = "없음 []"
chk "update·명시 0 → 0 유지" test "$(fin 1 MEMBER_SSH_GATE=0)" = "0 ['MEMBER_SSH_GATE=0']"
chk "update·명시 1 → 1 유지" test "$(fin 1 MEMBER_SSH_GATE=1)" = "1 ['MEMBER_SSH_GATE=1']"
echo "== update 끝 안내(키 없을 때만)"
U="$H/tree/host/sbin/@@PFX@@-update"; L=$(grep -m1 "^grep -q '^MEMBER_SSH_GATE=' \"\$SITE\"" "$U")
note(){ printf '%b' "$1" > "$T/s.env"; ( SITE=$T/s.env; eval "$L" ); }
chk "안내 줄이 완료 줄 바로 뒤(마지막 줄)" bash -c '[ -n "$1" ] && [ "$(tail -1 "$2")" = "$1" ]' _ "$L" "$U"
chk "키 없음 → «보안 권장: MEMBER_SSH_GATE=1» 안내" bash -c "$(declare -f note); L=\$1 T=\$2; note 'PFX=tst\n' | grep -q '^안내: 보안 권장: MEMBER_SSH_GATE=1'" _ "$L" "$T"
chk "명시 0 → 안내 없음" test -z "$(note 'MEMBER_SSH_GATE=0\n')"
chk "1 → 안내 없음" test -z "$(note 'MEMBER_SSH_GATE=1\n')"
echo "== doctor 경고 1줄(0·없음)"
D="$H/tree/host/sbin/@@PFX@@-doctor"; DL=$(grep -m1 '^\[ "${MEMBER_SSH_GATE:-0}" = 1 \]' "$D")
doc(){ ( pass(){ echo "성공: $*"; }; wrn(){ echo "경고: $*"; }; SITE=/etc/tst/site.env; PFX=tst; unset MEMBER_SSH_GATE; [ -n "$1" ] && MEMBER_SSH_GATE=$1; eval "$DL" ); }
chk "doctor: 키 없음 → 경고(없음)" bash -c "$(declare -f doc); DL=\$1; doc '' | grep -q '^경고: 회원 SSH 관문이 꺼져 있습니다(MEMBER_SSH_GATE=없음)'" _ "$DL"
chk "doctor: 0 → 경고" bash -c "$(declare -f doc); DL=\$1; [ \$(doc 0 | grep -c '^경고:') = 1 ]" _ "$DL"
chk "doctor: 1 → 성공" bash -c "$(declare -f doc); DL=\$1; doc 1 | grep -q '^성공: 회원 SSH 관문 켜짐'" _ "$DL"
echo "== 사전 점검 /srv 30GB 미만 분기"
PF="$H/stages/00-preflight.sh"; sed -n '/^# 30GB 미만/,/^else fail .*fi$/p' "$PF" | sed "s#/opt/\$PFX#$T/opt#" > "$T/disk.sh"
mkdir -p "$T/kit/tree/golden"; echo 1.4.2 > "$T/kit/tree/golden/GOLDEN_VERSION"
pf(){ rm -rf "$T/opt"; [ -n "$2" ] && { mkdir -p "$T/opt/images/dev"; echo "$2" > "$T/opt/images/dev/GOLDEN_VERSION"; }
  ( fail(){ echo "실패: $*"; }; pass(){ echo "성공: $*"; }; warn(){ echo "경고: $*"; }; PFX=tst; KIT=$T/kit; free=$1; . "$T/disk.sh" ); }
chk "조각을 잘라 옴(5줄)" test "$(wc -l < "$T/disk.sh")" = 5
chk "새 설치·20GB → 실패" bash -c "$(declare -f pf); T=\$1; pf 20 '' | grep -q '^실패: /srv 여유 20GB — 최소 30GB 필요$'" _ "$T"
chk "update·Golden 그대로·20GB → 경고(계속)" bash -c "$(declare -f pf); T=\$1; o=\$(pf 20 1.4.2); echo \"\$o\" | grep -q '^경고: /srv 여유 20GB — 30GB 미만(Golden 1.4.2 그대로' && ! echo \"\$o\" | grep -q '^실패'" _ "$T"
chk "update·Golden 변경·20GB → 실패(재빌드 표시)" bash -c "$(declare -f pf); T=\$1; pf 20 1.4.1 | grep -q '^실패: /srv 여유 20GB — 최소 30GB 필요(Golden 1.4.1 → 1.4.2 재빌드)'" _ "$T"
chk "update·45GB → 경고(60GB 권장, 지금과 같음)" bash -c "$(declare -f pf); T=\$1; pf 45 1.4.1 | grep -q '^경고: /srv 여유 45GB — Golden 이미지 빌드에 60GB 이상 권장'" _ "$T"
chk "70GB → 성공" bash -c "$(declare -f pf); T=\$1; pf 70 '' | grep -q '^성공: /srv 여유 70GB'" _ "$T"
chk "00-preflight 문법" bash -n "$PF"
echo "== 결과: 통과 $P · 실패 $F"; [ "$F" = 0 ]
