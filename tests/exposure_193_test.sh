#!/usr/bin/env bash
# 1.9.3 시험 — 공개 인터넷 노출 면. VM·caddy 없이 돈다(caddy 가 있으면 조립한 Caddyfile 을 caddy adapt 로도 본다).
# n8n 은 관리자 대역만(웹훅 /webhook/* 만 예외, 온보딩·알림 웹훅 404 가 먼저) · Files 의 /web/admin* 은 관리자 대역만 · SFTPGo defender ·
# 백업 경고(80 단계·setup-check·설치 끝 체크리스트) · 포털 Guide 의 Kordoc 외부 주소 안내 제거.
set -uo pipefail
H=$(cd "$(dirname "$0")/.." && pwd); X="$H/tests"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
cp -a "$H/tree" "$T/tree" || { echo "실패: kit/tree 복사"; exit 1; }
python3 -I "$X/render.py" "$T/tree" "$T/r" --pfx tst --domain example.org --admin-cidrs "127.0.0.1/32 203.0.113.0/24" >/dev/null || { echo "실패: render.py"; exit 1; }
python3 -I - "$T/r" "$H" "$T" <<'PY'
import importlib.machinery, importlib.util, json, os, re, shutil, subprocess, sys
r, H, T = sys.argv[1:]
P = F = 0
def chk(name, ok):
    global P, F
    print(("  성공: " if ok else "  실패: ") + name); P += bool(ok); F += not ok
rd = lambda p: open(os.path.join(r, p), encoding="utf-8").read()
CID = "127.0.0.1/32 203.0.113.0/24"

print("== n8n.caddy")
n = rd("caddy/modules/n8n.caddy")
i404, i403 = n.find("respond @onboarding_hook 404"), n.find('respond @denied "Forbidden" 403')
chk("온보딩·알림 웹훅 404 규칙 유지", "@onboarding_hook path /webhook/tst-member-onboarding* /webhook-test/tst-member-onboarding* /webhook/tst-ops-notify* /webhook-test/tst-ops-notify*" in n and i404 >= 0)
den = re.search(r"@denied \{\n(.*?)\n\t\}", n, re.S)
chk("관리자 대역 밖 403(@denied: not remote_ip <ADMIN_CIDRS>)", den is not None and f"not remote_ip {CID}" in den.group(1) and i403 >= 0)
chk("대역 밖 예외는 /webhook/* 하나뿐", den is not None and re.findall(r"not path (.*)", den.group(1)) == ["/webhook/*"])
chk("404 규칙이 403 규칙보다 먼저(같은 respond 는 적힌 순서), 403 이 reverse_proxy 보다 먼저", 0 <= i404 < i403 < n.find("reverse_proxy 127.0.0.1:5678"))

print("== files.caddy")
f = rd("caddy/modules/files.caddy")
fa = re.search(r"@admin_ui \{\n(.*?)\n\t\}", f, re.S)
chk("/web/admin* 만 관리자 대역 밖 403", fa is not None and "path /web/admin*" in fa.group(1) and f"not remote_ip {CID}" in fa.group(1) and 'respond @admin_ui "Forbidden" 403' in f)
fc = "\n".join(x for x in f.splitlines() if not x.lstrip().startswith("#"))
# 1.9.3 검토 반영: 관리자 토큰 발급(/api/v2/token)만 /web/admin* 과 같이 제한 — 회원용 API(/api/v2/user/*)·공유 링크 등 다른 /api 는 막지 않는다
chk("회원 화면(/web/client)·회원 API 는 막지 않음(설정 줄 기준)", "/web/client" not in fc and fc.replace("/api/v2/token", "").count("/api") == 0 and fc.count("respond ") == 1)
chk("/web/admin* 와 함께 /api/v2/token 도 대역 밖 403", fa is not None and "path /web/admin* /api/v2/token" in fa.group(1))
chk("reverse_proxy 127.0.0.1:8080 유지", f.find('respond @admin_ui') < f.find("reverse_proxy 127.0.0.1:8080"))

cad = shutil.which("caddy")
if cad:
    cf = os.path.join(T, "Caddyfile")
    open(cf, "w").write("(access_log) {\n}\n" + n + f)
    rc = subprocess.run([cad, "adapt", "--config", cf, "--adapter", "caddyfile"], capture_output=True, text=True)
    chk("caddy adapt 통과(n8n·files 블록)", rc.returncode == 0)
else: print("  안내: caddy 없음 — caddy adapt 건너뜀(텍스트 단언만)")

print("== SFTPGo compose")
c = rd("compose/sftpgo/compose.yml")
chk("defender 켬(SFTPGO_COMMON__DEFENDER__ENABLED)", 'SFTPGO_COMMON__DEFENDER__ENABLED: "true"' in c)
chk("웹 로그인 실패를 실제 접속 IP 로 셈(Caddy 의 X-Forwarded-For, 도커 내부망만 신뢰)",
    'SFTPGO_HTTPD__BINDINGS__0__CLIENT_IP_PROXY_HEADER: "X-Forwarded-For"' in c and re.search(r'SFTPGO_HTTPD__BINDINGS__0__PROXY_ALLOWED: "[0-9./,]+"', c) is not None)
chk("임계값은 기본값(THRESHOLD 등 미지정)", "DEFENDER__THRESHOLD" not in c and "DEFENDER__BAN_TIME" not in c)
chk("기존 기본 관리자 설정 유지", 'SFTPGO_DATA_PROVIDER__CREATE_DEFAULT_ADMIN: "true"' in c)

print("== 설치 끝 체크리스트")
l = importlib.machinery.SourceFileLoader("di", os.path.join(H, "bin/devmaru-install")); sp = importlib.util.spec_from_loader("di", l); m = importlib.util.module_from_spec(sp); l.exec_module(m)
base = {"PFX": "tst", "BRAND": "Tst", "DOMAIN": "example.org", "ADMIN_USER": "doe"}
cl = dict(m.checklist(dict(base, MODULES="caddy n8n files backup")))
chk("n8n 항목: 관리자 대역만 열림·넓히는 법(ADMIN_CIDRS)", "관리자 대역" in cl.get("n8n", "") and "ADMIN_CIDRS" in cl.get("n8n", ""))
chk("Files 항목: /web/admin 은 관리자 대역만", "관리자 대역" in cl.get("Files(SFTPGo)", ""))
b = cl.get("백업", "")
chk("백업 항목에 경고: 타이머 꺼짐·workspace 제외·같은 디스크", "경고" in b and "tst-backup-weekly.timer" in b and "workspace" in b and "같은 서버 디스크" in b)
chk("backup 모듈이 없으면 백업 항목 없음", "백업" not in dict(m.checklist(dict(base, MODULES="caddy"))))

print("== 80-backup.sh")
s80 = open(os.path.join(H, "stages/80-backup.sh"), encoding="utf-8").read()
w = [x for x in s80.splitlines() if x.lstrip().removeprefix("else ").startswith('echo "경고:')]   # 1.9.4: 타이머를 켠 서버는 경고 대신 안내 — 꺼짐 경고는 else 가지
chk("80 단계 경고: 정기 타이머 꺼짐", any("backup-weekly.timer" in x for x in w))
chk("80 단계 경고: 회원 workspace 제외·같은 서버 디스크", any("workspace" in x and "같은 서버 디스크" in x for x in w))
chk("80 단계는 타이머를 켜지 않음(기본 동작 유지)", "systemctl enable" not in s80.replace("systemctl enable --now $PFX-backup-weekly.timer", ""))

print("== setup-check(가짜 root)")
src = open(os.path.join(r, "host/sbin/tst-setup-check"), encoding="utf-8").read()
FR = os.path.join(T, "fr"); tool = os.path.join(T, "sc.py")
open(tool, "w").write(src.replace('FS = ""', f'FS = "{FR}"').replace("if os.geteuid() != 0:", "if False:"))
def wr(rel, txt, mode=0o644):
    p = os.path.join(FR, rel); os.makedirs(os.path.dirname(p), exist_ok=True); open(p, "w").write(txt); os.chmod(p, mode)
wr("etc/tst/site.env", "DOMAIN=example.org\nMODULES=caddy backup\n")
def sc(active):
    wr("usr/bin/systemctl", "#!/bin/sh\n[ \"$1\" = is-active ] || { echo FORBIDDEN >&2; exit 9; }\nexit %d\n" % (0 if active else 3), 0o755)
    p = subprocess.run([sys.executable, "-I", tool, "--json", "--no-doctor"], capture_output=True, text=True, timeout=60)
    return {i["id"]: i for i in json.loads(p.stdout)["items"]}
off, on = sc(False), sc(True)
chk("타이머 꺼짐 → backup_timer ⚠(warn)·켜는 명령 안내", off.get("backup_timer", {}).get("status") == "warn" and "enable --now tst-backup-weekly.timer" in off["backup_timer"]["action"])
chk("타이머 켜짐 → backup_timer ✅", on.get("backup_timer", {}).get("status") == "ok")
chk("백업 범위 항목: workspace 제외·같은 서버 디스크", "workspace" in json.dumps(off.get("backup_scope", {}), ensure_ascii=False) and "같은 서버 디스크" in json.dumps(off.get("backup_scope", {}), ensure_ascii=False))

print("== 포털 Guide")
g = rd("portal/guide.html")
chk("Kordoc 외부 주소(https://api.<도메인>/kordoc) 안내 0건", "api.example.org/kordoc" not in g)
chk("킷에는 Kordoc 외부 공개 주소가 없다는 안내", "외부 공개 주소가 없습니다" in g)
chk("#kordoc-external 앵커는 남음(링크 안 깨짐)", 'id="kordoc-external"' in g)

print("== 문서")
d = open(os.path.join(H, "docs/N8N.md"), encoding="utf-8").read()
chk("N8N.md: 관리자 대역만 열림·ADMIN_CIDRS 로 넓힘", "관리자 대역" in d and "ADMIN_CIDRS" in d)
print(f"== 결과: 통과 {P} · 실패 {F}"); sys.exit(1 if F else 0)
PY
