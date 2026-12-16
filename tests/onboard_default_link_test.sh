#!/usr/bin/env bash
# 1.9.4 시험 — 회원 안내 전달 기본 채널이 link. 설치기 finalize() 를 직접 불러 확인한다(서버·VM 없음).
#  (a) 설정 없음→link  (b) MAIL_MODE=smtp→smtp screen  (c) 직접 지정 screen→screen
#  (d) 이미 저장된 site.env(ONBOARD_CHANNELS=screen · 옛 서버처럼 MAIL_MODE=none 만 있는 것)를 update 처럼 읽어 다시 돌려도 screen 유지
# 실행: bash kit/tests/onboard_default_link_test.sh
set -uo pipefail
H=$(cd "$(dirname "$0")/.." && pwd); P=0; F=0; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
chk(){ local n=$1; shift; if "$@" >/dev/null 2>&1; then echo "  성공: $n"; P=$((P+1)); else echo "  실패: $n"; F=$((F+1)); fi; }
cat > "$T/fin.py" <<'PY'
import importlib.machinery, importlib.util, sys, tempfile, os
l = importlib.machinery.SourceFileLoader("di", sys.argv[1]); sp = importlib.util.spec_from_loader("di", l); m = importlib.util.module_from_spec(sp); l.exec_module(m)
m.ETC = tempfile.mkdtemp()
me = os.popen("id -un").read().strip()
base = {"PFX": "tst", "BRAND": "T", "DOMAIN": "example.org", "ADMIN_USER": me, "MODULES": "postgres caddy golden portal"}
v = dict(base)
if len(sys.argv) > 3 and sys.argv[3] == "file": v.update(m.load_env(sys.argv[2]))   # update 처럼 /etc/<접두어>/site.env 를 읽는다
else:
    for kv in sys.argv[2:]:
        if "=" in kv: k, x = kv.split("=", 1); v[k] = x
v = m.finalize(v)
print(v["ONBOARD_CHANNELS"])
PY
fin(){ python3 -W ignore -I "$T/fin.py" "$H/bin/devmaru-install" "$@" 2>&1 | tail -1; }
echo "== (a) 아무것도 정하지 않음"
chk "ONBOARD_CHANNELS·MAIL_MODE 없음 → link" test "$(fin)" = "link"
chk "필요한 것이 기본 경로에 있다: caddy 필수 모듈·53 단계 존재·53 단계에 모듈 조건 없음" bash -c 'grep -q "^caddy|.*|1|" "$1/config/modules.list" && test -f "$1/stages/53-onboard.sh" && ! grep -q "MODULES" "$1/stages/53-onboard.sh"' _ "$H"
echo "== (b) MAIL_MODE 로 정함"
chk "MAIL_MODE=smtp → smtp screen" test "$(fin MAIL_MODE=smtp MAIL_SMTP_HOST=smtp.example.org MAIL_FROM=a@example.org)" = "smtp screen"
chk "MAIL_MODE=n8n → n8n screen" test "$(fin MAIL_MODE=n8n)" = "n8n screen"
chk "MAIL_MODE=none 을 직접 적으면 → screen(옛 동작)" test "$(fin MAIL_MODE=none)" = "screen"
echo "== (c) 직접 지정"
chk "ONBOARD_CHANNELS=screen → screen" test "$(fin ONBOARD_CHANNELS=screen)" = "screen"
chk "ONBOARD_CHANNELS=print → print(link 를 덧붙이지 않음)" test "$(fin ONBOARD_CHANNELS=print)" = "print"
chk "ONBOARD_CHANNELS=link → link" test "$(fin ONBOARD_CHANNELS=link)" = "link"
echo "== (d) 이미 설치된 site.env 로 update(재실행)"
printf 'PFX=tst\nBRAND=T\nDOMAIN=example.org\nMAIL_MODE=none\nONBOARD_CHANNELS=screen\n' > "$T/s1.env"
chk "ONBOARD_CHANNELS=screen 이 저장된 site.env → screen 유지" test "$(fin "$T/s1.env" file)" = "screen"
printf 'PFX=tst\nBRAND=T\nDOMAIN=example.org\nMAIL_MODE=none\n' > "$T/s2.env"
chk "(1.4 이전 서버) MAIL_MODE=none 만 있는 site.env → screen 유지" test "$(fin "$T/s2.env" file)" = "screen"
printf 'PFX=tst\nBRAND=T\nDOMAIN=example.org\nMAIL_MODE=none\nONBOARD_CHANNELS="print link"\n' > "$T/s3.env"
chk "저장된 목록(print link)은 그대로" test "$(fin "$T/s3.env" file)" = "print link"
echo "== (e) link 가 못 떠도 등록은 screen 보루로(onboard-deliver 코드 확인)"
D="$H/tree/host/sbin/@@PFX@@-onboard-deliver"
chk "비밀 전달 채널이 성공하지 못하면 screen 실행" grep -q 'if not any(c.ok.get(x) for x in SECRET_CHANNELS if x != "screen")' "$D"
chk "링크 발급 실패는 예외 없이 link_err 로만 기록" grep -q 'c.link_err = "링크 발급 실패' "$D"
echo "== 결과: 통과 $P · 실패 $F"; [ "$F" = 0 ]
