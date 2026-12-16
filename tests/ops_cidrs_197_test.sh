#!/usr/bin/env bash
# 1.9.7 시험 — OPS_CIDRS(선택): /ops 만 따로 여는 허용 대역. 키가 없으면 ADMIN_CIDRS 와 같아 기존 설치는 렌더 결과가 그대로여야 한다. 운영 경로 없음.
# 실행: bash kit/tests/ops_cidrs_197_test.sh
set -uo pipefail
source "$(dirname "$0")/admin_fake_lib.sh"
[ -d "$T/tree" ] || cp -a "$H/kit/tree" "$T/tree" || { echo "실패: kit/tree 복사"; exit 1; }
python3 -I - "$H" "$T" <<'PY'
import importlib.machinery, importlib.util, os, re, sys, tempfile
H, T = sys.argv[1:]; sys.path.insert(0, H + "/kit/lib"); import devmaru_render as R
P = F = 0
def chk(name, ok):
    global P, F
    print(("  성공: " if ok else "  실패: ") + name); P += bool(ok); F += not ok
import pwd
base = dict(PFX="tst", BRAND="T", DOMAIN="example.org", ADMIN_CIDRS="127.0.0.1/32 203.0.113.0/24", ADMIN_USER=pwd.getpwuid(os.getuid()).pw_name, ADMIN_EMAIL="a@example.org", TZ="UTC")
def ops_block(extra):
    R.render_tree(T + "/tree", T + "/o", R.values({**base, **extra}))
    t = open(T + "/o/caddy/Caddyfile.tmpl").read(); return re.search(r"@ops_denied \{\n(.*?)\n\t\}", t, re.S).group(1)
print("== 렌더: /ops 블록")
chk("OPS_CIDRS 없음 → ADMIN_CIDRS 와 같다(기존 설치 불변)", "not remote_ip 127.0.0.1/32 203.0.113.0/24" in ops_block({}))
chk("빈 값도 ADMIN_CIDRS", "not remote_ip 127.0.0.1/32 203.0.113.0/24" in ops_block({"OPS_CIDRS": ""}))
b = ops_block({"OPS_CIDRS": "127.0.0.1/32 198.51.100.7/32"})
chk("OPS_CIDRS 있으면 /ops 만 그 대역", "not remote_ip 127.0.0.1/32 198.51.100.7/32" in b and "203.0.113.0/24" not in b)
chk("다른 관리 화면(n8n)은 계속 ADMIN_CIDRS", "not remote_ip 127.0.0.1/32 203.0.113.0/24" in open(T + "/o/caddy/modules/n8n.caddy").read() and "198.51.100.7" not in open(T + "/o/caddy/modules/n8n.caddy").read())
print("== 설치기")
ld = importlib.machinery.SourceFileLoader("dm", H + "/kit/bin/devmaru-install"); sp = importlib.util.spec_from_loader("dm", ld); m = importlib.util.module_from_spec(sp); ld.exec_module(m)
chk("OPS_CIDRS 형식 오류 거부", "OPS_CIDRS" in (m.validate({**base, "OPS_CIDRS": "1.2.3.4/32;rm", "MODULES": "x"}) or ""))
chk("정상 값 통과", "OPS_CIDRS" not in (m.validate({**base, "OPS_CIDRS": "10.0.0.0/8 2001:db8::/32", "MODULES": "x"}) or ""))
d = tempfile.mkdtemp(); site = d + "/site.env"
v = {**base, "OPS_CIDRS": "198.51.100.7/32"}; m.write_site(v, site); txt = open(site).read()
chk("site.env 에 OPS_CIDRS 가 기록된다", "OPS_CIDRS=198.51.100.7/32" in txt)
m.write_site({**base}, site); chk("키가 없으면 site.env 에 쓰지 않는다(ADMIN_CIDRS 를 복사해 굳히지 않음)", "OPS_CIDRS" not in open(site).read())
env, _ = m.make_env({**base, "MODULES": "postgres", "GID": "1001"}, True)
chk("단계 환경: 키가 없으면 OPS_CIDRS = ADMIN_CIDRS", env["OPS_CIDRS"] == base["ADMIN_CIDRS"])
env, _ = m.make_env({**base, "OPS_CIDRS": "198.51.100.7/32", "MODULES": "postgres", "GID": "1001"}, True)
chk("단계 환경: 키가 있으면 그 값", env["OPS_CIDRS"] == "198.51.100.7/32")
print(f"통과 {P} · 실패 {F}"); sys.exit(1 if F else 0)
PY
