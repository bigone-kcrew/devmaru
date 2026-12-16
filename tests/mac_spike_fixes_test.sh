#!/usr/bin/env bash
# 1.9.3 시험 — 맥 스파이크(Lima arm64)에서 드러난 새 설치 결함 3건. VM 없이 돈다.
#  (a) 20-deploy: uid 1000 이 없는 환경에서 getent 가 2 를 돌려줘도 pipefail 로 단계가 중단되지 않는다.
#  (b) db-policy 유닛: backups 폴더가 없어도 시작되게 ReadWritePaths 에 - 가 붙는다(렌더 결과로 확인).
#  (c) 설정 파일: 값에 공백이 있는데 따옴표가 없으면 조용히 자르지 않고 멈춘다.
set -uo pipefail
H=$(cd "$(dirname "$0")/.." && pwd); P=0; F=0
chk(){ local n=$1; shift; if "$@" >/dev/null 2>&1; then echo "  성공: $n"; P=$((P+1)); else echo "  실패: $n"; F=$((F+1)); fi; }

echo "== (a) 20-deploy: uid 1000 이 없을 때"
LINE=$(grep -m1 '^U1000=' "$H/stages/20-deploy.sh")
chk "U1000 줄이 있다" test -n "$LINE"
chk "|| true 가 붙어 있다" bash -c '[[ "$1" == *"|| true"* ]]' _ "$LINE"
# getent 가 항목이 없을 때처럼 2 를 돌려주는 가짜로 같은 줄을 set -euo pipefail 아래에서 실행한다
chk "uid 1000 이 없어도(getent=2) 줄 뒤로 실행이 이어진다" bash -c 'set -euo pipefail; getent(){ return 2; }; '"$LINE"'; [ -z "$U1000" ]; echo reached'
chk "uid 1000 이 있으면 이름을 읽는다" bash -c 'set -euo pipefail; getent(){ echo "ubuntu:x:1000:1000::/home/ubuntu:/bin/bash"; }; '"$LINE"'; [ "$U1000" = ubuntu ]'
# 수정 전 줄이면 같은 조건에서 실패해야 한다(시험이 실제로 결함을 잡는지)
OLD='U1000=$(getent passwd 1000 | cut -d: -f1)'
chk "수정 전 줄은 같은 조건에서 중단된다(시험 유효성)" bash -c '! (set -euo pipefail; getent(){ return 2; }; '"$OLD"'; echo reached)'

echo "== (c) 설정 파일: 따옴표 없는 공백 값"
FN=$(python3 -I - "$H/bin/devmaru-install" <<'PY'
import re, sys
src = open(sys.argv[1], encoding="utf-8").read()
m = re.search(r"def load_env\(path[^)]*\):.*?return out\n", src, re.S)
print(m.group(0) if m else "")
PY
)
chk "load_env 를 찾았다" test -n "$FN"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
SR=$(grep -m1 '^SITE_SECRET_RE' "$H/bin/devmaru-install" | sed 's/   #.*//')
chk "SITE_SECRET_RE 를 찾았다" test -n "$SR"
printf 'import re, shlex, sys\n%s\n%s\nv = load_env(sys.argv[1], strict=("--lenient" not in sys.argv))\nprint(v.get("MODULES", "") + "|" + v.get("ADMIN_CIDRS", "") + "|" + v.get("TZ", "") + "|[" + v.get("EMPTY", "x") + "]")\n' "$SR" "$FN" > "$T/le.py"
printf 'PFX=devmaru\nMODULES=postgres caddy golden\nADMIN_CIDRS="127.0.0.1/32 10.0.0.0/8"\n' > "$T/bad.env"
printf 'PFX=devmaru\nMODULES="postgres caddy golden"\nADMIN_CIDRS="127.0.0.1/32 10.0.0.0/8"\nTZ=Asia/Seoul # 주석\nEMPTY=\n' > "$T/good.env"
printf 'PFX=devmaru\nBRAND="열린 따옴표\n' > "$T/open.env"
chk "따옴표 없는 공백 값은 멈춘다(종료 코드 ≠ 0)" bash -c '! python3 -I "$1" "$2"' _ "$T/le.py" "$T/bad.env"
OUT=$(python3 -I "$T/le.py" "$T/bad.env" 2>&1 || true)
chk "오류 메시지에 줄 번호·키·따옴표 안내가 있다" bash -c '[[ "$1" == *"2번째 줄 MODULES"* && "$1" == *"따옴표"* ]]' _ "$OUT"
GOOD=$(python3 -I "$T/le.py" "$T/good.env" 2>&1 || true)
chk "따옴표로 감싼 값은 통째로 읽힌다(주석·빈 값 포함)" test "$GOOD" = "postgres caddy golden|127.0.0.1/32 10.0.0.0/8|Asia/Seoul|[]"
LEN=$(python3 -I "$T/le.py" "$T/bad.env" --lenient 2>&1 || true)
chk "설치된 site.env 처럼 관대하게 읽으면 멈추지 않고 첫 단어만 읽는다(update 회귀 방지)" test "${LEN%%|*}" = "postgres"
OUT2=$(python3 -I "$T/le.py" "$T/open.env" 2>&1 || true)
chk "따옴표가 닫히지 않으면 줄 번호와 함께 멈춘다" bash -c '[[ "$1" == *"2번째 줄 BRAND"* ]]' _ "$OUT2"

echo "== (c2) 설정 파일: 따옴표 없는 # 값(1.9.4)"
printf 'PFX=devmaru\nTZ=Asia/Seoul # 주석\nEMPTY= # 빈 값+주석\nURL="https://h/p#frag"\nPW='"'"'a#b c'"'"'\n' > "$T/hash-ok.env"
printf 'PFX=devmaru\nURL=https://h/p#frag\n' > "$T/hash-bad1.env"
printf 'PFX=devmaru\nPW=a#b\n' > "$T/hash-bad2.env"
printf 'PFX=devmaru\nPW=#start\n' > "$T/hash-bad3.env"
chk "주석(공백 뒤 #)·따옴표로 감싼 # 는 정상으로 읽힌다" python3 -I "$T/le.py" "$T/hash-ok.env"
for f in bad1 bad2 bad3; do chk "따옴표 없는 # 값은 멈춘다($f)" bash -c '! python3 -I "$1" "$2"' _ "$T/le.py" "$T/hash-$f.env"; done
OUTH=$(python3 -I "$T/le.py" "$T/hash-bad2.env" 2>&1 || true)
chk "오류 메시지에 줄 번호·키·따옴표 안내가 있다" bash -c '[[ "$1" == *"2번째 줄 PW"* && "$1" == *"따옴표"* ]]' _ "$OUTH"
chk "설치된 site.env 처럼 관대하게 읽으면 멈추지 않는다(update 회귀 방지)" python3 -I "$T/le.py" "$T/hash-bad2.env" --lenient

echo "== (b) db-policy 유닛(렌더 결과)"
chk "tree 의 db-policy 유닛에 ReadWritePaths(backups 앞 -)가 있다" grep -q '^ReadWritePaths=/var/lib/@@PFX@@ /run -/srv/@@PFX@@/backups' "$H/tree/host/systemd/@@PFX@@-db-policy.service"
R=$(mktemp -d); if [ ! -f "$H/make-repo.sh" ]; then echo "  건너뜀: make-repo.sh 없음(공개 저장소에는 조립 도구가 없다)"
elif bash "$H/make-repo.sh" "$R/repo" >/dev/null 2>&1; then
  U=$(find "$R/repo" -name '*db-policy.service' | head -1)
  chk "렌더된 유닛 파일이 있다" test -n "$U"
  chk "렌더된 유닛의 backups 경로에 - 가 붙었다" grep -q '^ReadWritePaths=.* -/srv/@@PFX@@/backups' "$U"
else echo "  실패: make-repo.sh 렌더링"; F=$((F+1)); fi
rm -rf "$R"

echo "== (d) 1.9.3 검토 반영: 비밀 값 비출력 · backups 폴더 · files 관리자 토큰 · 이미지 pull 금지"
printf 'PFX=devmaru\nMAIL_SMTP_PASSWORD=hunter two\n' > "$T/secret.env"
OUT3=$(python3 -I "$T/le.py" "$T/secret.env" 2>&1 || true)
chk "비밀 키는 오류 메시지에 값을 찍지 않는다" bash -c '[[ "$1" == *"2번째 줄 MAIL_SMTP_PASSWORD"* && "$1" != *hunter* ]]' _ "$OUT3"
chk "20-deploy 가 backup 모듈과 무관하게 /srv/\$PFX/backups 를 만든다" grep -q 'install -d .*"/srv/\$PFX/backups"' "$H/stages/20-deploy.sh"
chk "files.caddy 가 /api/v2/token 을 관리자 대역으로 제한한다" grep -q 'path /web/admin\* /api/v2/token' "$H/tree/caddy/modules/files.caddy"
chk "회원용 /api/v2/user/* 는 설정 줄에서 제한하지 않는다(정확한 경로만)" bash -c '! grep -v "^[[:space:]]*#" "$1" | grep -q "api/v2/user"' _ "$H/tree/caddy/modules/files.caddy"
chk "domain_check 가 이미지를 pull 하지 않는다" grep -q 'docker run --rm --pull never --network none' "$H/stages/60-golden.sh"

echo "== (e) 백업 타이머 경고: 켜져 있으면 «꺼져 있습니다» 라고 하지 않는다(1.9.4)"
SNIP=$(sed -n '/^if systemctl is-enabled --quiet/,/; fi$/p' "$H/stages/80-backup.sh")
chk "80-backup 에 타이머 확인 조각이 있다" test -n "$SNIP"
mkdir -p "$T/fakebin"
printf '#!/bin/sh\nexit 0\n' > "$T/fakebin/systemctl"; chmod +x "$T/fakebin/systemctl"
ON=$(PATH="$T/fakebin:$PATH" PFX=devmaru bash -c "$SNIP; echo done" 2>&1)
chk "켜져 있으면 안내만, 경고 없음" bash -c '[[ "$1" == *"안내: 정기 백업 타이머"*"켜져 있습니다"* && "$1" != *"꺼져 있습니다(기본)"* ]]' _ "$ON"
printf '#!/bin/sh\nexit 1\n' > "$T/fakebin/systemctl"
OFF=$(PATH="$T/fakebin:$PATH" PFX=devmaru bash -c "$SNIP; echo done" 2>&1)
chk "꺼져 있으면 기존 경고(켜는 명령 포함)" bash -c '[[ "$1" == *"경고: 정기 백업 타이머"*"꺼져 있습니다(기본)"*"systemctl enable --now devmaru-backup-weekly.timer"* ]]' _ "$OFF"

echo "== (f) 설치 화면 단계 이름: 모든 단계 파일에 한글 이름이 있다(1.9.4 — 57 단계가 파일 이름 그대로 나오던 것)"
MISSING=""
for f in "$H"/stages/[0-9][0-9]-*.sh; do n=$(basename "$f"); n=${n%%-*}; grep -qE "\"$n\": \"[^\"]+\"" "$H/bin/devmaru-install" || MISSING="$MISSING $n"; done
chk "모든 단계 번호에 이름이 있다(빠진 번호:${MISSING:- 없음})" test -z "$MISSING"

echo "== (g) 링크 서비스 점검 요청은 실패로 세지 않는 /probe 경로를 쓴다(1.9.4 — 점검이 서버 자신의 IP 를 차단하던 것)"
for f in "@@PFX@@-onboard-deliver" "@@PFX@@-member-link" "@@PFX@@-doctor"; do
  chk "$f 의 점검 요청이 /probe 경로를 쓴다" grep -q '/probe' "$H/tree/host/sbin/$f"
done

echo "== 결과: 통과 $P · 실패 $F"; [ "$F" = 0 ]
