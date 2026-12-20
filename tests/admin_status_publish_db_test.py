#!/usr/bin/env python3
"""상태·웹 공개·회원 DB helper op + 웹 화면 시험(번들 4). 실행: python3 -I kit/tests/admin_status_publish_db_test.py  (표준 라이브러리만, /tmp 아래만 쓴다)
가짜 도구(status-collect·maintenance·member-update-all·doctor·site-caddy·app-sync·member-db-info·member-db-setup·member-list)를 실제 도우미가 실행하고, 실제 웹 프로세스에 HTTP 를 보낸다. PAM 은 가짜 모듈.
파서 시험은 kit/tests/fixtures/fx/ 의 VM 출력 고정 사본을 «복사해서» 쓴다(운영 파일 아님). 고정 사본에 없는 것은 합성했고 아래에 표시했다:
  - app-sync --list 의 «앱이 있는 경우» 출력: 사본은 앱 없음(빈 출력)뿐이라 ai-app-sync 소스의 --list 출력 형식(f-string)대로 합성한 사본이다 → 실제 VM 출력 확인 필요.
  - status-collect·member-db-info: 새 CLI 라 VM 사본이 없다(CLI 시험이 따로 있고, 여기서는 CLI 가 내는 JSON 형식을 합성).
  - site-caddy status 의 «불일치·state 없음·알 수 없는 줄» 변형, doctor 의 SMTP 오류 줄: 코드(ai-site-caddy status)·설계에 따른 합성."""
import sys; sys.dont_write_bytecode = True
import importlib.machinery, importlib.util, json, os, re, shutil, socket, subprocess, tempfile, time, types
from urllib.parse import urlencode

HERE = os.path.dirname(os.path.abspath(__file__)); ROOT = os.path.dirname(os.path.dirname(HERE))
SRC = os.path.join(ROOT, "kit/tree/host"); FX = os.path.join(HERE, "fixtures", "fx")
HELPER_SRC = os.path.join(SRC, "sbin/@@PFX@@-admin-helper"); WEB_SRC = os.path.join(SRC, "sbin/@@PFX@@-admin-web"); LIB_SRC = os.path.join(SRC, "libexec/@@PFX@@-admin")
P = F = 0
def chk(name, cond):
    global P, F
    if cond: P += 1
    else: F += 1; print("실패:", name)

TMP = tempfile.mkdtemp(prefix="tst-spd-"); os.chmod(TMP, 0o755)
LIB = os.path.join(TMP, "libexec"); os.mkdir(LIB, 0o755)
for n in ("admin_common.py", "admin_pam.py"): shutil.copy(os.path.join(LIB_SRC, n), LIB); os.chmod(os.path.join(LIB, n), 0o644)
HELPER = os.path.join(TMP, "tst-admin-helper"); shutil.copy(HELPER_SRC, HELPER); os.chmod(HELPER, 0o755)
WEB = os.path.join(TMP, "tst-admin-web")
open(WEB, "w", encoding="utf-8").write(open(WEB_SRC, encoding="utf-8").read().replace("@@PFX@@", "tst").replace("@@BRAND@@", "TestBrand"))
spec = importlib.util.spec_from_file_location("admin_common", os.path.join(LIB, "admin_common.py")); C = importlib.util.module_from_spec(spec); spec.loader.exec_module(C)

def fixture(name):
    """고정 사본 → (본문, 종료 코드). 끝의 `rc=N` 줄은 종료 코드다. 사본은 TMP 로 «복사»해서 쓴다."""
    t = open(os.path.join(FX, name), encoding="utf-8").read(); m = re.search(r"\n?rc=([0-9]+)\n?\Z", t)
    return (t[:m.start()] + "\n" if m else t), int(m[1]) if m else 0
CD = os.path.join(TMP, "ctl"); os.mkdir(CD)
for n in os.listdir(FX): shutil.copy(os.path.join(FX, n), os.path.join(CD, "fx-" + n))
def fx_text(n): return fixture(n)[0]
ORG = re.compile("(?<![A-Za-z])(" + "|".join(a + b for a, b in (("al", "io"), ("kstar", "tup"), ("big", "one"), ("jae", "hwan"), ("qo", "op"), ("do", "ob"))) + ")|k-" + "union|ai-" + "club|AI " + "Club")      # 조직 이름 — 소스에 그대로 쓰지 않으려 조각으로 조립
chk("0. 고정 사본에 조직 이름이 없다", not any(ORG.search(open(os.path.join(FX, n), encoding="utf-8").read()) for n in os.listdir(FX)))

PW = "pw-" + C.new_secret()[:14].lower() + "-Zq"; SECRET = C.new_secret(); RCODES = C.new_recovery_codes(2)
DBPW = "Zq9" + "fakeDb" + "PwNotReal" + "Qw3rTy"           # 가짜 DB 암호(쪼갬) — 22자 영숫자
ENVSEC = "FAKEENV" + "SECRET" + "VALUE123"                  # 가짜 환경변수 값(도구에 전달되면 안 된다)
TOTP_FILE = os.path.join(TMP, "admin-totp"); AUDIT = os.path.join(TMP, "audit.log"); SOCK = os.path.join(TMP, "h.sock"); UID = os.getuid(); LOCK = os.path.join(TMP, "maint.lock")
def write_totp(): C.dump_totp_file(TOTP_FILE, SECRET, [C.hash_recovery(c, os.urandom(16)) for c in RCODES], 0)
write_totp()
PAMMOD = os.path.join(TMP, "fakepam.py"); open(PAMMOD, "w").write("def authenticate(user, password, service):\n    return user == 'admin1' and password == %r\n" % PW); os.chmod(PAMMOD, 0o644)
XSS = '<script>alert(1)</script>'
IDS = ("alice", "bob", "carol", "dash-x", "un_der")
LISTJSON = json.dumps({"members": [{"id": i, "email": i + "@example.org", "created": "2026-11-01T09:30:00Z", "state": "running", "container": "dev-" + i, "image": "CURRENT", "tmux": 0, "limits": None, "suspended": False} for i in IDS]})
def flag(n): return os.path.join(CD, n)
ARGV, ALLV = os.path.join(CD, "argv.log"), os.path.join(CD, "all.log")
def put(name, text): open(os.path.join(CD, name), "w", encoding="utf-8").write(text)
def tool(name, body, mode=0o755):
    p = os.path.join(TMP, name); open(p, "w").write("#!/bin/sh\n" + body + "\n"); os.chmod(p, mode); return p
def catfx(src, rc=0): return f"cat {CD}/{src}; exit {rc}"
ML = tool("tst-member-list", f"cat <<'EOF'\n{LISTJSON}\nEOF")
# 서비스 상태 수집(합성: 새 CLI 의 JSON 형식). 이름 XSS 행·형식 틀린 행·마스킹 대상 줄을 섞는다
COLLECT = {"version": 1, "at": "2026-11-28T06:00:00Z", "unparsed": 1, "errors": [],
           "services": [{"name": "postgres", "state": "running", "status": "Up 2 hours (healthy)", "image": "pg:16", "health": "healthy", "restarts": 0, "oom": False},
                        {"name": "kordoc", "state": "running", "status": "Up 5 minutes (unhealthy)", "image": "kordoc:4.1", "health": "unhealthy", "restarts": 7, "oom": True},
                        {"name": "sftpgo", "state": "exited", "status": "Exited (1) 3 hours ago", "image": "sftpgo:2", "health": "none", "restarts": 1, "oom": False},
                        {"name": XSS, "state": "running", "status": "Up", "image": "x:1", "health": "none", "restarts": 0, "oom": False},
                        {"name": "evil-env", "state": "running", "status": "Up password=" + DBPW, "image": "x:1", "health": "none", "restarts": 0, "oom": False, "env": ["DB_SECRET=" + ENVSEC]}],
           "members": [{"id": "alice", "state": "running", "started": "2026-11-20T03:04:05Z"}, {"id": "bob", "state": "exited", "started": None}],
           "disk": {"srv": {"path": "/srv", "free": 46 * 2**30, "total": 100 * 2**30}, "root": {"path": "/", "free": 2**30, "total": 40 * 2**30}},
           "backup": {"result": "PASS", "failed_step": "", "started": "2026-11-27T01:00:00Z", "finished": "2026-11-27T01:30:00Z", "images": "1", "drive": "0", "unparsed": 0},
           "alerts": [{"level": "warn", "code": "not_running", "subject": "sftpgo", "text": "서비스 sftpgo 가 실행 중이 아닙니다(exited)"}, {"level": "crit", "code": "oom", "subject": "kordoc", "text": "서비스 kordoc 가 메모리 부족으로 종료된 적이 있습니다"}]}
put("collect.json", json.dumps(COLLECT, ensure_ascii=False))
SC = tool("tst-status-collect", f'echo "collect $*" >> {ALLV}\n[ -e {flag("scbad")} ] && {{ echo "not json"; exit 0; }}\n[ -e {flag("scfail")} ] && exit 1\ncat {CD}/collect.json; exit 0')
MAINT = tool("tst-maintenance", f'echo "maint $*" >> {ALLV}\n' + catfx("fx-maintenance-status-json.txt", 0).replace("fx-maintenance-status-json.txt", "maint.txt")); put("maint.txt", fx_text("maintenance-status-json.txt"))
UPD = tool("tst-member-update-all", f'echo "update $*" >> {ALLV}\n' + catfx("upd.txt", 0)); put("upd.txt", fx_text("update-all-json.txt").replace("sus1", "alice").replace("vmt44936", "bob"))      # 회원 ID 만 시험 회원으로 바꾼 복사본
DOCJ = json.loads(fx_text("doctor-json.txt")); DOCJ["warnings"] = 1
DOCJ["checks"].append({"status": "warn", "message": "SMTP 연결 실패: password=" + DBPW + " " + "긴오류" * 80})
put("doctor.json", json.dumps(DOCJ, ensure_ascii=False))
DOC = tool("tst-doctor", f'echo "doctor $*" >> {ALLV}\nsleep 1\ncat {CD}/doctor.json; exit 0')
put("site-status.txt", fx_text("site-caddy-status.txt")); put("apps.txt", fx_text("app-sync-list.txt"))
put("published.json", fx_text("published.json")); put("db-policy.json", fx_text("db-policy.json"))
SITE = tool("tst-site-caddy", f'''echo "site $*" >> {ALLV}
case "$1" in
status) cat {CD}/site-status.txt; exit 0;;
add|remove|shared) echo "site $*" >> {ARGV}
  [ -e {flag("site3")} ] && {{ echo "예약된 이름이라 멤버 ID 로 공개 주소를 만들 수 없음 {XSS}" >&2; exit 3; }}
  [ -e {flag("sitefail")} ] && {{ echo "실패: 가짜" >&2; exit 1; }}
  echo "$1 완료 — 가짜"; exit 0;;
esac
exit 2''')
APPS = tool("tst-app-sync", f'''echo "app $*" >> {ALLV}
case "$1" in
--list) cat {CD}/apps.txt; exit 0;;
--kill|--unkill|--keep|--unkeep) echo "app $*" >> {ARGV}; [ -e {flag("appfail")} ] && exit 1; echo "처리: $*"; exit 0;;
esac
exit 1''')
def dbdoc(i, rows, reason=None): return json.dumps({"version": 1, "id": i, "reason": reason, "databases": rows})
put("dbi-alice.json", dbdoc("alice", [{"name": "alice_db", "bytes": 8001215, "connections": 2}])); put("dbi-bob.json", dbdoc("bob", [], "no_db"))
put("dbi-dash-x.json", dbdoc("dash-x", [], "hyphen_id")); put("dbi-un_der.json", dbdoc("un_der", [], "no_db")); put("dbi-carol.json", dbdoc("carol", [{"name": "carol_db", "bytes": 1, "connections": 0}]))
DBI = tool("tst-member-db-info", f'''echo "dbinfo $*" >> {ALLV}
[ -e {flag("dbibad")} ] && {{ echo "not json"; exit 0; }}
[ -e {CD}/dbi-$1.json ] && {{ cat {CD}/dbi-$1.json; exit 0; }}
exit 3''')
DBS = tool("tst-member-db-setup", f'''echo "dbsetup $*" >> {ALLV}; echo "dbsetup $*" >> {ARGV}
echo "===== PRECHECK ====="; echo "PASS  member=$1 role=새로 db=$1_db(새로)"
echo "디버그: 새 암호는 {DBPW} 입니다"; echo "OK   {DBPW}"; echo "env=$FAKE_ENV_SECRET"
[ -e {flag("dbsfail")} ] && {{ echo "ERROR: 가짜 실패 {XSS}" >&2; exit 1; }}
echo "===== RESULT PASS ====="; exit 0''')
SETUPJ = {"version": 1, "brand": "B", "domain": "example.org", "summary": {"ok": 1, "todo": 1, "warn": 1, "manual": 1}, "items": [
    {"id": "doctor", "group": "공통", "status": "ok", "title": "점검 통과", "detail": "", "action": ""},
    {"id": "first_member", "group": "공통", "status": "todo", "title": "첫 회원을 아직 만들지 않음", "detail": "회원 0명", "action": "sudo tst-member-add <ID> --email <메일>"},
    {"id": "mail_conf", "group": "메일", "status": "warn", "title": "SMTP 문제 password=" + DBPW, "detail": "<i>태그</i>", "action": ""},
    {"id": "n8n_owner", "group": "n8n", "status": "manual", "title": "n8n 소유자 계정", "detail": "근거 없음", "action": ""},
    {"id": "Bad Id", "group": "x", "status": "ok", "title": "형식 틀린 id 는 버림", "detail": "", "action": ""},
    {"id": "weird", "group": "x", "status": "fine", "title": "형식 틀린 상태는 버림", "detail": "", "action": ""}]}
put("setup.json", json.dumps(SETUPJ, ensure_ascii=False))
STC = tool("tst-setup-check", f'echo "setup $*" >> {ALLV}\n[ -e {flag("setupfail")} ] && exit 1\ncat {CD}/setup.json; exit 3')
def calls(): return open(ARGV, encoding="utf-8").read().splitlines() if os.path.exists(ARGV) else []
def allv(): return open(ALLV, encoding="utf-8").read().splitlines() if os.path.exists(ALLV) else []
def n_all(prefix): return sum(1 for l in allv() if l.startswith(prefix))

args = ["--socket", SOCK, "--allow-uid", str(UID), "--admin-user", "admin1", "--audit-log", AUDIT, "--totp-file", TOTP_FILE, "--libexec", LIB, "--member-list", ML,
        "--status-collect", SC, "--maintenance", MAINT, "--member-update-all", UPD, "--doctor", DOC, "--setup-check", STC, "--site-caddy", SITE, "--app-sync", APPS, "--member-db-info", DBI, "--member-db-setup", DBS,
        "--published", os.path.join(CD, "published.json"), "--db-policy", os.path.join(CD, "db-policy.json"),
        "--maint-lock", LOCK, "--pam-service", "tst-admin", "--fail-delay", "0", "--allow-test-hooks", "--pam-module", PAMMOD]
ENV = dict(os.environ, FAKE_ENV_SECRET=ENVSEC)
hout, herr = open(os.path.join(TMP, "hout"), "w"), open(os.path.join(TMP, "herr"), "w")
hp = subprocess.Popen([sys.executable, "-I", HELPER] + args, stdout=hout, stderr=herr, stdin=subprocess.DEVNULL, env=ENV)
for _ in range(100):
    c = socket.socket(socket.AF_UNIX)
    try: c.connect(SOCK); c.close(); break
    except OSError: c.close(); time.sleep(0.05)
def req(op, sid=None, a=None, via="local"):
    o = {"op": op, "src_ip": "10.0.0.5", "via": via}
    if sid is not None: o["sid"] = sid
    if a is not None: o["args"] = a
    s = socket.socket(socket.AF_UNIX); s.settimeout(60); s.connect(SOCK); s.sendall(json.dumps(o).encode() + b"\n"); buf = b""
    while b"\n" not in buf:
        c = s.recv(65536)
        if not c: break
        buf += c
    s.close(); return json.loads(buf)
def err(r): return r.get("error")
def reset_step(): d = C.load_totp_file(TOTP_FILE); C.dump_totp_file(TOTP_FILE, d["secret"], d["recovery"], 0)
def login(): reset_step(); return req("login", None, {"user": "admin1", "password": PW, "code": C.totp_code(SECRET, time.time())})["result"]["sid"]
def su(sid): reset_step(); return req("stepup", sid, {"code": C.totp_code(SECRET, time.time())})
def left(sid): return req("session.check", sid)["result"]["stepup_remaining"]
M = importlib.machinery.SourceFileLoader("helper_mod", HELPER).load_module()
clean = lambda s, n=600: s[:n]

# ── ① 파서(순수 함수·고정 사본 복사본) ──
r = M.parse_site_status(fx_text("site-caddy-status.txt"), clean)
chk("① site-caddy status 고정 사본: 회원 2·포트·일치·공용 off·ai import 있음·unparsed 없음", r == {"members": [{"id": "sus1", "port": 18101, "state": "match", "state_port": None}, {"id": "vmt44936", "port": 18100, "state": "match", "state_port": None}],
    "shared": "off", "ai_import": True, "unparsed": []})
chk("① 사본 2(status2)도 같은 결과", M.parse_site_status(fx_text("site-caddy-status2.txt"), clean) == r)
syn = "a1  블록 포트 18110  불일치(state 포트 18111)\nb2  블록 포트 없음  state 에 포트 없음\n공용: on  (ai 블록 import: 없음)\n경고: 알 수 없는 새 줄 형식\nBad_ID  블록 포트 1  일치\n"
r = M.parse_site_status(syn, clean)
chk("① 합성: 불일치(state 포트)·state 없음·공용 on·import 없음", r["members"] == [{"id": "a1", "port": 18110, "state": "mismatch", "state_port": 18111}, {"id": "b2", "port": None, "state": "nostate", "state_port": None}]
    and r["shared"] == "on" and r["ai_import"] is False)
chk("① 알 수 없는 줄·규칙 밖 ID 는 무시하지 않고 unparsed 로", r["unparsed"] == ["경고: 알 수 없는 새 줄 형식", "Bad_ID  블록 포트 1  일치"])
r = M.parse_app_list(fx_text("app-sync-list.txt"), clean)
chk("① app-sync --list 고정 사본(앱 없음 → 빈 출력): apps [] · unparsed []", r == {"apps": [], "unparsed": []})
r = M.parse_app_list(fx_text("app-sync-list-apps.txt"), clean)   # 리허설 VM 에서 앱 2개를 실제로 만들고 상태를 바꿔(killed·운영 지정) 받은 실제 출력(2026-11-29)
chk("① app-sync --list 실제 출력(앱 2개): 파싱 2건 · unparsed 0 · 상태 killed/active · 운영(keep) 표시",
    len(r["apps"]) == 2 and r["unparsed"] == [] and [a["state"] for a in r["apps"]] == ["killed", "active"]
    and [a["port"] for a in r["apps"]] == [8150, 8151] and r["apps"][0]["expires"] == "2026-12-09" and r["apps"][1]["expires"] is None and r["apps"][1]["keep"] is True)
def applist(rows):    # 합성: ai-app-sync 의 --list f-string 과 같은 형식  f"{n:20} {member:10} {state:9} port {port} {access:6} 만료 {…}"
    return "".join(f"{n:20} {m:10} {st:9} port {pt} {ac:6} 만료 {'운영(없음)' if keep else exp}\n" for n, m, st, pt, ac, exp, keep in rows)
APPROWS = [("blog", "alice", "active", 8100, "public", "2026-12-20", False), ("shop-admin", "bob", "killed", 8110, "login", "2027-01-05", False), ("main-long-app-name-x", "carol", "down", 8120, "public", "", True)]
r = M.parse_app_list(applist(APPROWS) + "이상한 줄\n", clean)
chk("① 합성 --list: 3앱(상태·접근·만료·운영 지정)·20자 넘는 이름·알 수 없는 줄은 unparsed", [(a["name"], a["member"], a["state"], a["port"], a["access"], a["expires"], a["keep"]) for a in r["apps"]]
    == [("blog", "alice", "active", 8100, "public", "2026-12-20", False), ("shop-admin", "bob", "killed", 8110, "login", "2027-01-05", False), ("main-long-app-name-x", "carol", "down", 8120, "public", None, True)] and r["unparsed"] == ["이상한 줄"])
chk("① --list: 이름 규칙 밖(대문자·밑줄)·포트 범위 밖은 unparsed", len(M.parse_app_list(applist([("Bad_App", "alice", "active", 8100, "public", "2026-12-20", False), ("ok", "alice", "active", 99999, "public", "2026-12-20", False)]), clean)["unparsed"]) == 2)

# 단위: Core 정리 함수(도구 없이)
ns = types.SimpleNamespace(audit_log=os.path.join(TMP, "unit-audit.log"), doctor=DOC)
core = M.Core(ns, C, None)
d = core._doctor_clean(json.loads(fx_text("doctor-json.txt")))
chk("① doctor 고정 사본: pass·경고 0·점검 32개·brand/domain 은 버림", d["status"] == "pass" and d["warnings"] == 0 and len(d["checks"]) == 32 and set(d) == {"status", "warnings", "checks"})
for bad in ({"status": "x", "warnings": 0, "checks": []}, {"status": "pass", "warnings": "1", "checks": []}, {"status": "pass", "warnings": 0, "checks": "no"}, [], None):
    try: core._doctor_clean(bad); ok = False
    except ValueError: ok = True
    chk("① doctor 형식이 틀리면 거부", ok)
core.cfg.member_update_all = UPD; core._json_tool = lambda *a, **k: json.loads(fx_text("update-all-json.txt"))
r = core._update_all()
chk("① update-all 고정 사본: READY·요약(회원 2·준비 2·갱신 필요 0)·회원 행(ID·상태·이미지·결과·tmux)", r["result"] == "READY" and r["summary"]["members"] == 2 and r["summary"]["outdated"] == 0 and r["members"][0] == {"user": "sus1", "state": "running", "image": "CURRENT", "result": "READY", "tmux": 0})
core._json_tool = lambda *a, **k: {"result": "ERROR", "error": "member-update-all --check failed password=" + DBPW, "members": [{"user": "Bad ID"}]}
r = core._update_all(); chk("① update-all ERROR: 오류 문구는 마스킹·형식 틀린 회원 행은 버림", r["result"] == "ERROR" and DBPW not in str(r) and r["members"] == [])
bad = json.loads(json.dumps(COLLECT)); bad["services"].append({"name": "ok", "state": "running!"}); bad["services"].append("junk"); bad["disk"]["srv"] = {"free": "x", "total": 1}; bad["backup"]["result"] = "pass lower"
c = core._collect_clean(bad)
chk("① collect 정리: 형식 틀린 서비스 행(XSS 이름·상태·문자열 항목)은 버리고 unparsed 에 더함", [s["name"] for s in c["services"]] == ["postgres", "kordoc", "sftpgo", "evil-env"] and c["unparsed"] == 1 + 1 + 2 + 0)
chk("① collect 정리: 디스크 형식 오류는 null·백업 값 형식 오류는 None·알려진 키만", c["disk"]["srv"] is None and c["backup"]["result"] is None and set(c["services"][3]) == {"name", "state", "status", "image", "health", "restarts", "oom"} and ENVSEC not in json.dumps(c))
chk("① collect 정리: 서비스 상태 문자열의 비밀은 마스킹", DBPW not in json.dumps(c))
try: core._collect_clean({"version": 2}); ok = False
except ValueError: ok = True
chk("① collect 버전·형식이 다르면 거부", ok)
# 도구가 실패하는 단위(doctor)
core.cfg.doctor = tool("tst-doctor-bad", 'echo "not json"; exit 0'); open(ns.audit_log, "w").close(); os.chmod(ns.audit_log, 0o600)
core._run_doctor({"op": "status.doctor.refresh", "user": "admin1"})
chk("① doctor 실행이 JSON 이 아니면 state=failed(이전 결과는 보존)·감사 job_end fail", core.doctor["state"] == "failed" and any('"job_end"' in l and '"fail"' in l for l in open(ns.audit_log)))

# ── ② 세션 없이 거부·도구 호출 0 ──
NEWOPS = {"status.overview": None, "status.doctor": None, "status.doctor.refresh": None, "audit.tail": None, "site.status": None, "site.add": {"id": "alice"}, "site.remove": {"id": "alice"}, "site.shared": {"mode": "off"},
          "app.list": None, "app.kill": {"app": "blog"}, "app.unkill": {"app": "blog"}, "app.keep": {"app": "blog"}, "app.unkeep": {"app": "blog"}, "db.info": {"id": "alice"}, "db.policy": None,
          "db.create": {"id": "bob"}, "db.rotate": {"id": "alice"}}
chk("② 세션 없이 새 op 17개 모두 no_session(가짜 sid 도)", all(err(req(o, None, a)) == "no_session" and err(req(o, "A" * 43, a)) == "no_session" for o, a in NEWOPS.items()))
chk("② 도구는 하나도 실행되지 않음(읽기 포함 0건)", not allv() and not calls())
sid = login()
# ── ③ op 표 ──
chk("③ step-up 은 db.rotate 만", [o for o in NEWOPS if M.OPS[o].stepup] == ["db.rotate"])
chk("③ 쓰기 op(site.add·remove·shared·app.*·db.create·rotate)는 heavy(한 번에 하나), 읽기 op 는 아님", all(M.OPS[o].heavy for o in ("site.add", "site.remove", "site.shared", "app.kill", "app.unkill", "app.keep", "app.unkeep", "db.create", "db.rotate"))
    and not any(M.OPS[o].heavy for o in ("status.overview", "status.doctor", "status.doctor.refresh", "audit.tail", "site.status", "app.list", "db.info", "db.policy")))
chk("③ 쓰기 op 는 모두 사전 검사(check)가 있다(step-up 소비 앞)", all(M.OPS[o].check for o in ("site.add", "site.remove", "site.shared", "app.kill", "app.unkill", "app.keep", "app.unkeep", "db.create", "db.rotate")))
chk("③ 도구 경로 기본값은 /usr/local/sbin 의 실제 파일(member-update-all 만 /opt 스크립트)", all(f'default="/usr/local/sbin/@@PFX@@-{n}"' in open(HELPER_SRC, encoding="utf-8").read() for n in ("status-collect", "member-db-info", "site-caddy", "app-sync", "member-db-setup", "maintenance", "doctor"))
    and 'default="/opt/@@PFX@@/scripts/@@PFX@@-member-update-all"' in open(HELPER_SRC, encoding="utf-8").read())
chk("③ 금지 명령(docker inspect·logs·exec·member-update-all 인자 없음 등)이 helper 소스에 없다", not re.search(r"docker|member-tmux|runtime-recreate|service-update|restore|migrate", open(HELPER_SRC, encoding="utf-8").read().split("def register_builtin")[0].split("# 상태·웹 공개·DB")[1]))
# ── ④ status.overview ──
r = req("status.overview", sid); o = r["result"] if r["ok"] else {}
chk("④ overview: 서비스·정비 락·회원 갱신 준비·점검 요약 한 응답", r["ok"] and set(o) == {"collect", "maintenance", "update_all", "doctor", "errors"} and o["errors"] == [] and o["maintenance"] == {"state": "idle", "holder": ""}
    and o["update_all"]["result"] == "READY" and o["doctor"]["state"] == "none")
chk("④ overview: 서비스 4개(XSS 이름 행 버림)·unparsed 에 반영·알림·디스크·백업·회원 시작 시각", [s["name"] for s in o["collect"]["services"]] == ["postgres", "kordoc", "sftpgo", "evil-env"] and o["collect"]["unparsed"] == 2
    and len(o["collect"]["alerts"]) == 2 and o["collect"]["disk"]["srv"]["free"] == 46 * 2**30 and o["collect"]["backup"]["result"] == "PASS" and o["collect"]["members"][0]["started"] == "2026-11-20T03:04:05Z")
chk("④ overview: 가짜 비밀(DB 암호·환경변수 값)이 응답에 없음", DBPW not in json.dumps(r) and ENVSEC not in json.dumps(r))
n1 = (n_all("collect"), n_all("maint"), n_all("update")); req("status.overview", sid); req("status.overview", sid)
chk("④ 캐시: 연속 호출은 도구를 다시 부르지 않는다(서비스 45초·정비 10초·갱신 준비 10분)", (n_all("collect"), n_all("maint"), n_all("update")) == n1 == (1, 1, 1))
chk("④ 도구 인자: status-collect --json · maintenance status --json · member-update-all --json --members", "collect --json" in allv() and "maint status --json" in allv() and "update --json --members" in allv())
# 실패한 소스는 null — 도우미 캐시(45초·10초)가 남아 있어 실행 중인 도우미로는 못 보이므로 새 Core 로 단위 확인
ns3 = types.SimpleNamespace(status_collect=SC, maintenance=MAINT + ".gone", member_update_all=UPD, doctor=DOC, audit_log=ns.audit_log)
c3 = M.Core(ns3, C, None); o3 = c3.op_status_overview({}, {})
chk("④ (단위) 도구가 없는 소스는 null: maintenance 없음 → maintenance None·errors ['maintenance']", o3["maintenance"] is None and o3["errors"] == ["maintenance"] and o3["collect"] is not None and o3["update_all"] is not None)
open(flag("scbad"), "w").close(); c4 = M.Core(ns3, C, None); o4 = c4.op_status_overview({}, {}); os.remove(flag("scbad"))
chk("④ (단위) 도구 출력이 JSON 이 아니면 collect None", o4["collect"] is None and "collect" in o4["errors"])
# ── ⑤ 점검(doctor) ──
r = req("status.doctor", sid); chk("⑤ 점검 결과가 아직 없음: state none·wait 0", r["ok"] and r["result"]["state"] == "none" and r["result"]["result"] is None and r["result"]["wait"] == 0)
n_d = n_all("doctor"); r1 = req("status.doctor.refresh", sid); r2 = req("status.doctor.refresh", sid)
chk("⑤ refresh: 시작 응답 + 실행 중에 다시 부르면 busy(동시 1)", r1["ok"] and r1["result"] == {"started": True} and err(r2) == "busy")
for _ in range(100):
    d = req("status.doctor", sid)["result"]
    if d["state"] != "running": break
    time.sleep(0.2)
chk("⑤ 점검 완료: state done·시각·doctor --json 호출 1회", d["state"] == "done" and d["at"] and n_all("doctor") == n_d + 1 and allv().count("doctor --json") == 1)
res = d["result"]
chk("⑤ 결과: status pass·경고 N·점검 33개(고정 사본 32 + 합성 SMTP 줄)", res["status"] == "pass" and res["warnings"] == 1 and len(res["checks"]) == 33)
smtp = res["checks"][-1]["message"]
chk("⑤ SMTP 오류 원문: 마스킹(가짜 암호 0)·200자 이하", DBPW not in json.dumps(d) and len(smtp) <= 200 and "SMTP 연결 실패" in smtp)
r = req("status.doctor.refresh", sid); chk("⑤ 5분 안에 다시 새로고침 → too_soon(retry_after)·doctor 재실행 없음", err(r) == "too_soon" and 0 < r["retry_after"] <= 300 and allv().count("doctor --json") == 1)
chk("⑤ status.doctor: 다음 가능 시각까지 wait>0", req("status.doctor", sid)["result"]["wait"] > 0)
chk("⑤ overview 의 doctor 요약: done·pass·경고 1", req("status.overview", sid)["result"]["doctor"]["state"] == "done" and req("status.overview", sid)["result"]["doctor"]["warnings"] == 1)
ev = [json.loads(l) for l in open(AUDIT)]
chk("⑤ 감사: job_start/job_end(status.doctor.refresh)·결과", any(e["event"] == "job_start" and e.get("op") == "status.doctor.refresh" for e in ev) and any(e["event"] == "job_end" and e.get("op") == "status.doctor.refresh" and e.get("result") == "ok" for e in ev))
chk("⑤ args 를 받지 않는다: 추가 키 bad_request", err(req("status.doctor.refresh", sid, {"x": "1"})) == "bad_request" and err(req("status.overview", sid, {"x": "1"})) == "bad_request")
# ── ⑥ audit.tail ──
with open(AUDIT, "a") as f:
    f.write(json.dumps({"ts": "2026-11-28T01:02:03Z", "event": "op", "op": "x.test", "user": "admin1", "result": "ok", "via": "lan", "src_ip": "203.0.113.9", "ip": "203.0.113.9", "sid8": "abcd1234", "job": "J" * 22,
                        "args": {"id": "ARGSECRETVALUE", "email": "z" + "@example.org"}}) + "\n")
    f.write("이건 JSON 이 아닙니다 ARGSECRETVALUE\n")
    f.write(json.dumps({"ts": "bad ts <b>", "event": "view", "op": "<b>x</b>", "user": "admin1", "result": "ok", "reason": "weird value!"}) + "\n")
r = req("audit.tail", sid); evs = r["result"]["events"] if r["ok"] else []
chk("⑥ audit.tail: 새 줄이 위·허용 필드(ts·event·op·user·result·reason·via)만", r["ok"] and evs[0]["event"] == "view" and all(set(e) <= {"ts", "event", "op", "user", "result", "reason", "via"} for e in evs))
chk("⑥ args 값·src_ip·ip·sid8·job 은 응답에 없다(심은 값 0건)", all(x not in json.dumps(r) for x in ("ARGSECRETVALUE", "203.0.113.9", "abcd1234", "JJJJJJ", "example.org")))
chk("⑥ 형식이 틀린 필드 값은 빠지고(ts·op·reason), JSON 이 아닌 줄은 skipped 로 센다", evs[0] == {"event": "view", "user": "admin1", "result": "ok"} and r["result"]["skipped"] == 1)
chk("⑥ x.test 줄은 허용 필드만 남음", any(e == {"ts": "2026-11-28T01:02:03Z", "event": "op", "op": "x.test", "user": "admin1", "result": "ok", "via": "lan"} for e in evs))
with open(AUDIT, "a") as f:
    for i in range(250): f.write(json.dumps({"ts": "2026-11-28T00:00:00Z", "event": "view", "op": "n.%d" % i, "user": "admin1", "result": "ok"}) + "\n")
r = req("audit.tail", sid)["result"]; chk("⑥ 최근 200줄까지만(최신 n.249 가 맨 위)", len(r["events"]) == 200 and r["events"][0]["op"] == "n.249" and r["events"][-1]["op"] == "n.50")
# ── ⑦ site.* ──
r = req("site.status", sid); st = r["result"] if r["ok"] else {}
chk("⑦ site.status: 고정 사본 파싱 + published.json(정적·공용·정책)", r["ok"] and [m["id"] for m in st["members"]] == ["sus1", "vmt44936"] and st["shared"] == "off" and st["ai_import"] is True and st["unparsed"] == []
    and st["published"]["static"] == [] and st["published"]["shared_static"] == [] and st["published"]["policy"] == {"max_apps": 5, "default_days": 30, "max_days": 365, "warn_days": 14})
put("site-status.txt", "alice  블록 포트 18101  일치\norphan  블록 포트 18109  불일치(state 포트 18108)\n공용: on  (ai 블록 import: 있음)\n알 수 없는 줄 " + XSS + "\n")
PUBD = json.loads(fx_text("published.json")); PUBD["static"] = [{"member": "alice", "project": "portfolio", "files": 3, "bytes": 1200, "state": "ok", "url": "https://x/", "http": 200}, {"member": "alice", "project": XSS, "files": 1, "bytes": 1, "state": "ok"}]
PUBD["shared_static"] = [{"owner": "bob", "project": "wiki", "url": "https://x/wiki"}]; PUBD["apps"] = [{"name": "blog", "dir": "/workspace/alice/app/secret-folder", "member": "alice"}]
put("published.json", json.dumps(PUBD))
chk("⑦ 캐시: 20초 안에는 이전 값(도구 재호출 없음)", req("site.status", sid)["result"]["members"][0]["id"] == "sus1" and n_all("site status") == 1)
r = req("site.add", sid, {"id": "bob"}); s2 = req("site.status", sid)["result"]
chk("⑦ site.add 성공: 캐시가 지워져 새 상태가 보임·argv 는 add bob", r["ok"] and calls()[-1] == "site add bob" and [m["id"] for m in s2["members"]] == ["alice", "orphan"] and s2["shared"] == "on")
chk("⑦ 변형 출력: 불일치(state 포트)·알 수 없는 줄은 unparsed(XSS 포함 — 이스케이프는 웹 몫)", s2["members"][1] == {"id": "orphan", "port": 18109, "state": "mismatch", "state_port": 18108} and len(s2["unparsed"]) == 1)
chk("⑦ published: 프로젝트 이름 규칙 밖(XSS)은 버림·정상 프로젝트·공용 정적·dir/url/http 는 돌려주지 않음", s2["published"]["static"] == [{"member": "alice", "project": "portfolio", "files": 3, "bytes": 1200, "state": "ok"}]
    and s2["published"]["shared_static"] == [{"owner": "bob", "project": "wiki"}] and "secret-folder" not in json.dumps(s2) and "https://x" not in json.dumps(s2))
n = len(calls()); inj = ["alice;id", "alice\n", "../x", "a", "x" * 40, "", "ALICE", "al$(id)", "--help", "-alice", "alice bob", "alice\x00", "al'ice"]
chk("⑦ site.add/remove 주입 문자열·형식 오류 → 거부·도구 0", all(err(req(o, sid, {"id": i})) in ("bad_id", "bad_request") for i in inj for o in ("site.add", "site.remove")) and len(calls()) == n)
chk("⑦ site.add: 밑줄 ID → not_publishable·회원 아님 → no_member·도구 0", err(req("site.add", sid, {"id": "un_der"})) == "not_publishable" and err(req("site.add", sid, {"id": "ghost"})) == "no_member" and len(calls()) == n)
chk("⑦ site.remove: 블록이 없는 ID → no_site(회원이어도)", err(req("site.remove", sid, {"id": "carol"})) == "no_site" and len(calls()) == n)
r = req("site.remove", sid, {"id": "orphan"}); chk("⑦ site.remove: 회원이 아니어도 블록이 있으면 끌 수 있다(삭제된 회원의 남은 블록)·argv remove orphan", r["ok"] and calls()[-1] == "site remove orphan" and "완료" in r["result"]["text"])
r = req("site.remove", sid, {"id": "alice"}); chk("⑦ site.remove alice 성공", r["ok"] and calls()[-1] == "site remove alice")
n = len(calls())
chk("⑦ site.shared: on·off 만(그 밖은 bad_request·도구 0)", all(err(req("site.shared", sid, {"mode": m})) == "bad_request" for m in ("ON", "maybe", "on;id", "", "off\n", " on")) and len(calls()) == n)
r1, r2 = req("site.shared", sid, {"mode": "off"}), req("site.shared", sid, {"mode": "on"})
chk("⑦ site.shared off/on: argv", r1["ok"] and r2["ok"] and calls()[n:] == ["site shared off", "site shared on"])
open(flag("site3"), "w").close(); r = req("site.add", sid, {"id": "bob"})
chk("⑦ 도구가 거부(rc 3: 예약어 등) → rejected·detail 은 마스킹된 문구", err(r) == "rejected" and "예약된 이름" in r["detail"]); os.remove(flag("site3"))
open(flag("sitefail"), "w").close(); r = req("site.add", sid, {"id": "bob"}); chk("⑦ 도구 실패(rc 1) → tool_failed+detail", err(r) == "tool_failed" and "가짜" in r["detail"]); os.remove(flag("sitefail"))
chk("⑦ site.* 에는 step-up 이 필요 없다(코드 없이 성공했다)", left(sid) == 0)
# ── ⑧ app.* ──
put("apps.txt", applist(APPROWS)); r = req("app.list", sid)
chk("⑧ app.list: 합성 사본 3앱", r["ok"] and [a["name"] for a in r["result"]["apps"]] == ["blog", "shop-admin", "main-long-app-name-x"] and r["result"]["unparsed"] == [])
n = len(calls())
inj = ["a b", "-x", "../x", "app;id", "BLOG", "b", "x" * 40, "", "blog\n", "bl_og", "$(id)", "--kill", "blog\x00", "blog'"]
chk("⑧ app.* 주입·형식 오류 → bad_request·도구 0", all(err(req(o, sid, {"app": i})) == "bad_request" for i in inj for o in ("app.kill", "app.unkill", "app.keep", "app.unkeep")) and len(calls()) == n)
chk("⑧ 목록에 없는 앱 → no_app·변경 도구 0", all(err(req(o, sid, {"app": "ghostapp"})) == "no_app" for o in ("app.kill", "app.unkill", "app.keep", "app.unkeep")) and len(calls()) == n)
rs = [req(o, sid, {"app": a}) for o, a in (("app.kill", "blog"), ("app.unkill", "shop-admin"), ("app.keep", "blog"), ("app.unkeep", "main-long-app-name-x"))]
chk("⑧ 4개 op 성공·argv(--kill/--unkill/--keep/--unkeep <앱>)", all(x["ok"] for x in rs) and calls()[n:] == ["app --kill blog", "app --unkill shop-admin", "app --keep blog", "app --unkeep main-long-app-name-x"])
open(flag("appfail"), "w").close(); r = req("app.kill", sid, {"app": "blog"}); chk("⑧ 도구 실패 → tool_failed", err(r) == "tool_failed"); os.remove(flag("appfail"))
put("apps.txt", fx_text("app-sync-list.txt"))
core_app = req("app.list", sid); chk("⑧ 쓰기 op 뒤 캐시가 지워져 목록이 새로 읽힘(고정 사본: 앱 없음)", core_app["ok"] and core_app["result"]["apps"] == [])
chk("⑧ 앱이 하나도 없으면 kill 은 no_app", err(req("app.kill", sid, {"app": "blog"})) == "no_app")
# ── ⑨ db.* ──
r = req("db.info", sid, {"id": "alice"})
chk("⑨ db.info: DB 이름·크기·연결 수만", r["ok"] and r["result"]["info"] == {"id": "alice", "reason": None, "databases": [{"name": "alice_db", "bytes": 8001215, "connections": 2}]} and allv()[-1] == "dbinfo alice --json")
chk("⑨ db.info: DB 없음 → no_db 사유", req("db.info", sid, {"id": "bob"})["result"]["info"] == {"id": "bob", "reason": "no_db", "databases": []})
chk("⑨ db.info: 하이픈 ID → hyphen_id(DB 없음)", req("db.info", sid, {"id": "dash-x"})["result"]["info"] == {"id": "dash-x", "reason": "hyphen_id", "databases": []})
n = n_all("dbinfo")
chk("⑨ db.info: 회원 아님 no_member·형식 오류 bad_id·도구 0", err(req("db.info", sid, {"id": "ghost"})) == "no_member" and all(err(req("db.info", sid, {"id": i})) in ("bad_id", "bad_request", "no_member") for i in inj + ["alice;id", "al$(id)"]) and n_all("dbinfo") == n)
open(flag("dbibad"), "w").close(); chk("⑨ db.info: 도구 출력이 JSON 이 아니면 tool_failed", err(req("db.info", sid, {"id": "alice"})) == "tool_failed"); os.remove(flag("dbibad"))
put("dbi-alice.json", dbdoc("bob", [])); chk("⑨ db.info: 다른 ID 의 결과를 주면 tool_failed", err(req("db.info", sid, {"id": "alice"})) == "tool_failed")
put("dbi-alice.json", dbdoc("alice", [{"name": "a-b<script>", "bytes": 1, "connections": 0}])); chk("⑨ db.info: DB 이름 형식 위반 → tool_failed", err(req("db.info", sid, {"id": "alice"})) == "tool_failed")
put("dbi-alice.json", dbdoc("alice", [{"name": "alice_db", "bytes": 8001215, "connections": 2}]))
r = req("db.policy", sid); p = r["result"]["policy"] if r["ok"] else {}
chk("⑨ db.policy 고정 사본: 연결 제한 20·역할 2·DB 2·보관 90일·덤프 7일·보관 중 3·덤프 목록 0", r["ok"] and p["limit"] == 20 and [x["name"] for x in p["roles"]] == ["vmt44936", "sus1"] and p["roles"][0]["connlimit"] == 20 and len(p["databases"]) == 2
    and p["retain_days"] == 90 and p["dump_days"] == 7 and len(p["retired"]) == 3 and p["retired"][0]["since"] == "2026-11-28" and p["dumps"] == 0 and p["unparsed"] == 0)
bad = json.loads(fx_text("db-policy.json")); bad["roles"].append({"name": "bad name!", "connlimit": 1}); bad["databases"].append("junk")
put("db-policy.json", json.dumps(bad)); req("db.policy", sid)      # 캐시(30초) 때문에 단위로 확인
c5 = M.Core(types.SimpleNamespace(db_policy=os.path.join(CD, "db-policy.json")), C, None); chk("⑨ (단위) db.policy 형식 틀린 행은 버리고 unparsed 로", c5._dbpolicy()["unparsed"] == 2)
os.remove(os.path.join(CD, "db-policy.json"))
try: c5._dbpolicy(); ok = False
except M.OpError as e: ok = e.code == "tool_missing"
chk("⑨ (단위) db-policy.json 이 없으면 tool_missing", ok)
put("db-policy.json", fx_text("db-policy.json"))
# create / rotate
n = len(calls())
inj2 = ["alice;id", "al$(id)", "../x", "--rotate", "ALICE", "", "x" * 40]
chk("⑨ db.create/rotate 주입·형식 오류 → bad_id/bad_request·도구 0", all(err(req(o, sid, {"id": i})) in ("bad_id", "bad_request") for i in inj2 for o in ("db.create", "db.rotate")) and len(calls()) == n)
chk("⑨ 회원 아님 → no_member·하이픈 ID → no_db·도구 0", err(req("db.create", sid, {"id": "ghost"})) == "no_member" and err(req("db.create", sid, {"id": "dash-x"})) == "no_db" and err(req("db.rotate", sid, {"id": "dash-x"})) == "no_db" and len(calls()) == n)
chk("⑨ db.create: 이미 DB 가 있으면 wrong_state(암호를 건드리지 않음)", err(req("db.create", sid, {"id": "alice"})) == "wrong_state" and len(calls()) == n)
r = req("db.create", sid, {"id": "bob"})
chk("⑨ db.create: step-up 없이 성공·argv 는 ID 하나뿐(--rotate 없음)", r["ok"] and calls()[n:] == ["dbsetup bob"])
t = r["result"]["text"]
chk("⑨ db.create 응답: 상태 줄만(PASS·=====)·가짜 암호(디버그 줄·긴 토큰)·환경변수 값 0건", DBPW not in json.dumps(r) and ENVSEC not in json.dumps(r) and "디버그" not in t and "env=" not in t and "PASS" in t and "=====" in t and "[MASKED]" in t)
n = len(calls())
chk("⑨ db.rotate: step-up 없이 → stepup_required·변경 도구 0", err(req("db.rotate", sid, {"id": "alice"})) == "stepup_required" and len(calls()) == n)
chk("⑨ db.rotate: DB 가 없는 회원은 step-up 이 있어도 wrong_state(코드 미소비)·도구 0", su(sid)["ok"] and err(req("db.rotate", sid, {"id": "bob"})) == "wrong_state" and left(sid) > 0 and len(calls()) == n)
chk("⑨ db.rotate: 하이픈·없는 회원도 사전 검사에서 거부(코드 미소비)", err(req("db.rotate", sid, {"id": "dash-x"})) == "no_db" and err(req("db.rotate", sid, {"id": "ghost"})) == "no_member" and left(sid) > 0)
r = req("db.rotate", sid, {"id": "alice"})
chk("⑨ db.rotate: step-up 뒤 성공·argv 는 alice --rotate·코드 소비", r["ok"] and calls()[n:] == ["dbsetup alice --rotate"] and left(sid) == 0 and DBPW not in json.dumps(r) and ENVSEC not in json.dumps(r))
chk("⑨ db.rotate: 두 번째는 다시 stepup_required(한 번에 하나)", err(req("db.rotate", sid, {"id": "alice"})) == "stepup_required")
open(flag("dbsfail"), "w").close(); su(sid); r = req("db.rotate", sid, {"id": "alice"})
chk("⑨ 도구 실패 → tool_failed·detail 은 ERROR 줄만(가짜 암호 0)", err(r) == "tool_failed" and "ERROR" in r["detail"] and DBPW not in json.dumps(r)); os.remove(flag("dbsfail"))
chk("⑨ 도우미가 도구에 환경변수를 넘기지 않는다(가짜 환경변수 값이 도구 출력에 없음)", ENVSEC not in json.dumps(r))

# ── ⑩ 웹 ──
with socket.socket() as s: s.bind(("127.0.0.1", 0)); PORT = s.getsockname()[1]
HOST = f"adm.test:{PORT}"
wout, werr = open(os.path.join(TMP, "wout"), "w"), open(os.path.join(TMP, "werr"), "w")
wp = subprocess.Popen([sys.executable, "-I", WEB, "--port", str(PORT), "--socket", SOCK, "--allow-host", HOST, "--deadline", "5"], stdout=wout, stderr=werr, stdin=subprocess.DEVNULL, env=ENV)
for _ in range(100):
    try: socket.create_connection(("127.0.0.1", PORT), 1).close(); break
    except OSError: time.sleep(0.05)
ALL = []
def http(method, path, headers=None, body=b""):
    h = [("Host", HOST)] + list((headers or {}).items())
    if method == "POST": h.append(("Content-Length", str(len(body))))
    s = socket.socket(); s.settimeout(60); s.connect(("127.0.0.1", PORT)); s.sendall((f"{method} {path} HTTP/1.1\r\n" + "".join(f"{k}: {v}\r\n" for k, v in h) + "\r\n").encode() + body)
    buf = b""
    while True:
        try: c = s.recv(65536)
        except OSError: break
        if not c: break
        buf += c
    s.close(); head, _, b = buf.partition(b"\r\n\r\n"); lines = head.decode("latin-1").split("\r\n"); hd, sc = {}, []
    for l in lines[1:]:
        k, _, v = l.partition(":"); (sc.append(v.strip()) if k.lower() == "set-cookie" else hd.__setitem__(k.strip().lower(), v.strip()))
    r = {"status": int(lines[0].split()[1]), "h": hd, "cookies": sc, "body": b.decode("utf-8", "replace")}; ALL.append(r); return r
def post(path, cookie="", origin=True, **kw):
    h = {"Content-Type": "application/x-www-form-urlencoded"}
    if origin: h["Origin"] = "https://" + HOST
    if cookie: h["Cookie"] = cookie
    return http("POST", path, h, urlencode(kw).encode())
def csrf_of(r): m = re.search(r'name="csrf" value="([^"]+)"', r["body"]); return m.group(1) if m else ""
def ckval(r, name):
    for c in r["cookies"]:
        if c.startswith(name + "="): return c.split(";")[0].split("=", 1)[1]
def code_now(): reset_step(); return C.totp_code(SECRET, time.time())
def audit_lines(): return [json.loads(l) for l in open(AUDIT).read().splitlines() if l.startswith("{")]
def web_login():
    r = http("GET", "/login"); pre = ckval(r, "__Host-tstlc"); c0 = csrf_of(r)
    r = http("POST", "/login", {"Content-Type": "application/x-www-form-urlencoded", "Origin": "https://" + HOST, "Cookie": f"__Host-tstlc={pre}"}, urlencode(dict(user="admin1", password=PW, code=code_now(), csrf=c0)).encode())
    return f"__Host-tstadm={ckval(r, '__Host-tstadm')}", r
CK, r = web_login(); chk("⑩ 웹 로그인", r["status"] == 303)
# 도구 상태 복원(위 단위 시험이 바꾼 것)
put("site-status.txt", fx_text("site-caddy-status.txt")); put("published.json", json.dumps(PUBD)); put("apps.txt", applist(APPROWS)); req("site.add", sid, {"id": "bob"}); req("app.keep", sid, {"app": "blog"})      # 쓰기 op 로 캐시를 비운다
sp = http("GET", "/status", {"Cookie": CK}); b = sp["body"]
chk("⑩ /status: 서비스 표(이름·헬스 배지·재시작·메모리 부족)·알림·디스크·점검·정비 락·백업·갱신 준비·활동", sp["status"] == 200 and 'class="mono">postgres<' in b and "정상" in b and "비정상" in b and "kordoc" in b and "메모리 부족으로 종료" in b and "<h2>디스크</h2>" in b and "<h2>점검(doctor)</h2>" in b
    and "<h2>정비 락</h2>" in b and 'title="idle">없음</span>' in b and "<h2>백업</h2>" in b and "<h2>회원 갱신 준비</h2>" in b and '<h2 id="audit">최근 관리자 활동</h2>' in b and 'title="READY">준비됨</span>' in b)
chk("⑩ /status: 점검 요약(경고 1개·마지막 점검 시각)·«점검 다시 실행» 버튼(5분 안이라 비활성)", "경고 1개" in b and "마지막 점검" in b and "점검 다시 실행" in b and re.search(r'<button type="submit" class="secondary" disabled>점검 다시 실행', b) is not None and "최소 5분 간격" in b)
chk("⑩ /status: SMTP 줄(마스킹)·가짜 비밀·환경변수 값 없음", "SMTP 연결 실패" in b and DBPW not in b and ENVSEC not in b)
chk("⑩ /status: 회원 시작 시각(마지막 접속 대체 안내)·tmux 개수만·접속 IP 없음", "컨테이너 시작 시각" in b and "wtmp" in b and "2026-11-20 03:04:05" in b and "tmux 세션 수" in b and "203.0.113.9" not in b)
chk("⑩ /status: 활동 표에 args 값·src_ip 없음", "최근 50건(인자 값·접속 IP 는 보여 주지 않습니다)" in b and "ARGSECRETVALUE" not in b and "203.0.113.9" not in b and "10.0.0.5" not in b)
chk("⑩ /status: 이메일 없음·내비에 «개요»(현재)·«공개»·«서버»·«관리 기록» 앵커", "@" not in b and '<a href="/status" aria-current="page">개요</a>' in b and '<a href="/publish">공개</a>' in b and '<a href="/golden">서버</a>' in b and '<h2 id="audit">' in b)
chk("⑩ /status: XSS 이름 서비스 행은 도우미가 버렸고 화면에도 없음", XSS not in b and "&lt;script&gt;" not in b)
ts = csrf_of(sp); n_d = n_all("doctor")
chk("⑩ 점검 새로고침: CSRF 없음/틀림·Origin 없음 403·GET 405·쿠키 없으면 로그인", post("/status/doctor-refresh", CK, csrf="")["status"] == 403 and post("/status/doctor-refresh", CK, csrf="x" * 40)["status"] == 403
    and post("/status/doctor-refresh", CK, origin=False, csrf=ts)["status"] == 403 and http("GET", "/status/doctor-refresh", {"Cookie": CK})["status"] == 405 and post("/status/doctor-refresh", "", csrf=ts)["h"].get("location") == "/login" and n_all("doctor") == n_d)
r = post("/status/doctor-refresh", CK, csrf=ts); chk("⑩ 점검 새로고침(5분 이내): 409·안내(too_soon)·doctor 재실행 없음", r["status"] == 409 and "5분 간격" in r["body"] and n_all("doctor") == n_d)
chk("⑩ 쿠키 없이 /status·/publish → 로그인", http("GET", "/status")["h"].get("location") == "/login" and http("GET", "/publish")["h"].get("location") == "/login")
# ── ⑩b 첫 설정(setup.check) ──
chk("⑩b setup.check 는 세션 없이 no_session·step-up 없음·heavy 아님·감사 view", err(req("setup.check", None)) == "no_session" and err(req("setup.check", "A" * 43)) == "no_session"
    and not M.OPS["setup.check"].stepup and not M.OPS["setup.check"].heavy and M.OPS["setup.check"].event == "view")
r = req("setup.check", sid); sc = r["result"]["result"] if r["ok"] else {}
chk("⑩b 결과: 형식 틀린 id·상태 항목은 버리고 4개만·요약 재계산·도구 인자 --json --no-doctor", r["ok"] and [i["id"] for i in sc["items"]] == ["doctor", "first_member", "mail_conf", "n8n_owner"] and sc["summary"] == {"ok": 1, "todo": 1, "warn": 1, "manual": 1} and "setup --json --no-doctor" in allv())
chk("⑩b 결과: 문구 속 가짜 암호는 마스킹", DBPW not in json.dumps(r))
n_s = n_all("setup"); req("setup.check", sid); chk("⑩b 캐시: 연속 호출은 도구를 다시 부르지 않는다", n_all("setup") == n_s)
sp = http("GET", "/status", {"Cookie": CK}); b = sp["body"]
chk("⑩b /status «첫 설정» 카드: 배지 4개·미완료(문제→할 일→수동)가 앞·완료는 접힘(details)", "<h2>첫 설정</h2>" in b and "할 일 1" in b and "문제 1" in b and "수동 확인 1" in b and "완료 1" in b
    and b.index("SMTP 문제") < b.index("첫 회원을 아직") < b.index("n8n 소유자") and re.search(r"<details><summary>완료된 항목 1개</summary>.*점검 통과", b, re.S))
chk("/status 카드: 명령은 보이되 이스케이프·가짜 암호·XSS 없음", "sudo tst-member-add &lt;ID&gt;" in b and DBPW not in b and "&lt;i&gt;태그" in b and "<i>태그" not in b and "sudo tst-setup-check" in b)
open(flag("setupfail"), "w").close(); c5 = M.Core(types.SimpleNamespace(setup_check=STC, audit_log=ns.audit_log), C, None)
try: c5._setup_check(); ok = False
except M.OpError as e: ok = e.code == "tool_failed"
os.remove(flag("setupfail")); chk("⑩b (단위) 도구가 실패하면 tool_failed(캐시 안 함)", ok)
# /publish
pg = http("GET", "/publish", {"Cookie": CK}); b = pg["body"]; tp = csrf_of(pg)
chk("⑩ /publish: 공용 상태·켜기 확인 상자·회원별 표(ID·포트·상태 배지·정적 프로젝트)·앱 표", pg["status"] == 200 and "<h2>공용 정적 공개</h2>" in b and "꺼짐" in b and 'action="/publish/shared"' in b and 'name="mode" value="on"' in b and "<h2>회원별 공개 상태</h2>" in b
    and "<h2>앱</h2>" in b and "공개 중(일치)" in b and "sus1" in b)
chk("⑩ /publish: 블록 없는 회원(alice·carol 등)에 «공개 만들기»·블록 있는 곳(bob 등)에 «공개 중단» 확인 상자(details)", 'action="/member/alice/site-add"' in b and re.search(r'<details class="act danger"><summary>공개 중단</summary><form method="post" action="/member/sus1/site-remove"', b) is not None)
chk("⑩ /publish: 앱 행(상태 배지·접근·만료·운영 지정)·중단 확인 상자·중단 해제·운영 해제 버튼", "main-long-app-name-x" in b and "중단됨" in b and "운영(만료 없음)" in b and '<h3>앱 공개 중단</h3>' in b and 'vdanger' in b and 'name="act" value="unkill"' in b and 'name="act" value="unkeep"' in b)
chk("1.14 /publish: 앱은 행 목록(.vlist)·«관리» 패널(details)·위험 패널은 같은 /publish/app 폼(act=kill, 확인 입력·코드 없음 — 기존과 동일)·중단 해제는 summary 밖 폼 참조", 'class="vlist"' in b and '<span class="tg">관리</span>' in b and re.search(r'class="vf vdanger"><input type="hidden" name="csrf" value="[^"]+"><h3>앱 공개 중단</h3>.*?name="act" value="kill"', b, re.S) and 'form="vun-' in b and 'name="code"' not in re.search(r'class="vlist">.*?</div></div>\s*(?:<h2|<p class="hint")', b, re.S).group(0))
chk("⑩ /publish: 정적 프로젝트(published.json)가 해당 회원 행에 표시되고 이스케이프", "portfolio" in b and XSS not in b and "secret-folder" not in b)
n = len(calls())
chk("⑩ /publish POST: CSRF 없음·Origin 없음 403·GET 405", post("/publish/shared", CK, csrf="", mode="off")["status"] == 403 and post("/publish/app", CK, csrf="x" * 40, act="kill", app="blog")["status"] == 403
    and post("/publish/shared", CK, origin=False, csrf=tp, mode="off")["status"] == 403 and http("GET", "/publish/shared", {"Cookie": CK})["status"] == 405 and http("GET", "/publish/app", {"Cookie": CK})["status"] == 405 and len(calls()) == n)
chk("⑩ /publish/shared: mode 가 on·off 가 아니면 400·도구 0", all(post("/publish/shared", CK, csrf=tp, mode=m)["status"] == 400 for m in ("", "maybe", "ON", "on;id")) and len(calls()) == n)
r = post("/publish/shared", CK, csrf=tp, mode="on"); chk("⑩ 공용 켜기: argv·완료·터미널 블록", r["status"] == 200 and calls()[n:] == ["site shared on"] and "완료했습니다" in r["body"] and 'class="term"' in r["body"])
chk("⑩ /publish/app: 이름·작업 검사(주입 문자열 400·도구 0)", all(post("/publish/app", CK, csrf=tp, act=a, app=p)["status"] == 400 for a, p in (("kill", "a b"), ("kill", "../x"), ("kill", "BLOG"), ("nuke", "blog"), ("", "blog"), ("kill", ""))) and len(calls()) == n + 1)
r = post("/publish/app", CK, csrf=tp, act="kill", app="ghostapp"); chk("⑩ 목록에 없는 앱 → 404·안내", r["status"] == 404 and "그런 앱이 없습니다" in r["body"])
n = len(calls())
for a in ("kill", "unkill", "keep", "unkeep"):
    r = post("/publish/app", CK, csrf=tp, act=a, app="blog"); chk(f"⑩ 앱 {a}: 성공·argv", r["status"] == 200 and calls()[-1] == f"app --{a} blog" and "완료했습니다" in r["body"])
open(flag("site3"), "w").close(); r = post("/publish/shared", CK, csrf=tp, mode="off")
chk("⑩ 도구 거부 → 400·detail 이스케이프된 터미널 블록", r["status"] == 400 and "예약된 이름" in r["body"] and XSS not in r["body"] and "&lt;script&gt;" in r["body"]); os.remove(flag("site3"))
# 회원 상세
da = http("GET", "/member/alice", {"Cookie": CK}); b = da["body"]; ta = csrf_of(da)
def sec(body, h): return body.split(f"<h2>{h}</h2>", 1)[1].split("<h2>", 1)[0] if f"<h2>{h}</h2>" in body else ""
chk("⑩ 상세(alice): 웹 공개 절 — 블록 상태·«공개 만들기»(블록 없음)", da["status"] == 200 and "공개 안 됨" in sec(b, "웹 공개") and 'action="/member/alice/site-add"' in sec(b, "웹 공개") and "portfolio" in sec(b, "웹 공개") and XSS not in b)
sd = sec(b, "데이터베이스")
chk("⑩ 상세(alice): 데이터베이스 절 — DB 이름·크기·연결 수(제한은 policy 에 없어 생략)·암호 교체 확인 상자(코드 칸·앱 끊김 경고)", "alice_db" in sd and "MiB" in sd and ">2<" in sd and '<details class="act danger"' in sd and 'action="/member/alice/db-rotate"' in sd and 'name="code"' in sd and "연결이 끊깁니다" in sd and "표시되지 않습니다" in sd)
db_ = http("GET", "/member/bob", {"Cookie": CK}); sb = sec(db_["body"], "데이터베이스")
chk("⑩ 상세(bob): DB 없음 + «DB 만들기»(코드 칸 없음·암호 비표시 안내)", "DB 가 없습니다" in sb and 'action="/member/bob/db-create"' in sb and 'name="code"' not in sb and "표시되지 않습니다" in sb)
chk("⑩ 상세: 하이픈 ID → DB 없음 안내·만들기 버튼 없음 / 밑줄 ID → 웹 공개 불가 안내", "하이픈(-)이 든 ID" in sec(http("GET", "/member/dash-x", {"Cookie": CK})["body"], "데이터베이스") and "db-create" not in http("GET", "/member/dash-x", {"Cookie": CK})["body"]
    and "밑줄(_)이 든 ID" in sec(http("GET", "/member/un_der", {"Cookie": CK})["body"], "웹 공개"))
chk("⑩ 상세(carol): 블록이 없어서 공개 만들기·DB 있음", 'action="/member/carol/site-add"' in http("GET", "/member/carol", {"Cookie": CK})["body"])
# 상세의 웹 공개 «끄기»: bob 에 블록이 생긴 상태(site.add bob 으로 캐시 비움 전에 status 가 어떻든) — 상태 파일에 bob 블록을 둔다
put("site-status.txt", "bob  블록 포트 18105  일치\n공용: off  (ai 블록 import: 있음)\n"); req("site.shared", sid, {"mode": "off"})
db2 = http("GET", "/member/bob", {"Cookie": CK}); sw = sec(db2["body"], "웹 공개")
chk("⑩ 상세(bob·블록 있음): 일치 배지·포트·«공개 중단» 확인 상자(주소를 닫는다는 경고)·코드 칸 없음", "공개 중(일치)" in sw and "18105" in sw and re.search(r'<details class="act danger"><summary>공개 중단</summary>', sw) and "주소를 닫습니다" in sw and 'name="code"' not in sw)
tb = csrf_of(db2); n = len(calls())
chk("⑩ 상세 POST: CSRF 없음/틀림·Origin 없음 403·GET 405·쿠키 없으면 로그인·도구 0", all(post(f"/member/bob/{a}", CK, csrf="x" * 40)["status"] == 403 for a in ("site-add", "site-remove", "db-create", "db-rotate"))
    and post("/member/bob/db-create", CK, origin=False, csrf=tb)["status"] == 403 and http("GET", "/member/bob/db-rotate", {"Cookie": CK})["status"] == 405 and http("GET", "/member/bob/site-remove", {"Cookie": CK})["status"] == 405
    and post("/member/bob/site-add", "", csrf=tb)["h"].get("location") == "/login" and len(calls()) == n)
r = post("/member/bob/site-remove", CK, csrf=tb); chk("⑩ 공개 끄기: argv·완료·상세로 돌아옴", r["status"] == 200 and calls()[-1] == "site remove bob" and "완료했습니다" in r["body"] and "<h2>웹 공개</h2>" in r["body"])
r = post("/member/carol/site-remove", CK, csrf=tb); chk("⑩ 블록 없는 회원 끄기 → 안내(no_site)", "블록이 없는" in r["body"] and r["status"] == 404)
r = post("/member/un_der/site-add", CK, csrf=tb); chk("⑩ 밑줄 ID 공개 만들기 → 400·안내", r["status"] == 400 and "웹 공개 주소를 만들 수 없습니다" in r["body"])
r = post("/member/ghost/site-add", CK, csrf=tb); chk("⑩ 없는 회원 → 404", r["status"] == 404)
r = post("/member/bob/db-create", CK, csrf=tb)
chk("⑩ DB 만들기: argv·완료·터미널 블록·암호 0건", r["status"] == 200 and calls()[-1] == "dbsetup bob" and "완료했습니다" in r["body"] and 'class="term"' in r["body"] and DBPW not in r["body"] and ENVSEC not in r["body"])
r = post("/member/alice/db-create", CK, csrf=ta); chk("⑩ 이미 DB 가 있는데 만들기 → 409·안내", r["status"] == 409)
n = len(calls()); s0 = sum(1 for l in audit_lines() if l["event"] == "stepup_ok")
chk("⑩ 암호 교체: 코드 없음/형식 오류 → 400·step-up·도구 0", all(post("/member/alice/db-rotate", CK, csrf=ta, **kw)["status"] == 400 for kw in ({}, {"code": ""}, {"code": "123"}, {"code": "abcdef"})) and len(calls()) == n and sum(1 for l in audit_lines() if l["event"] == "stepup_ok") == s0)
r = post("/member/alice/db-rotate", CK, csrf=ta, code="%06d" % ((int(code_now()) + 1) % 10**6)); chk("⑩ 암호 교체: 코드가 틀리면 401·도구 0", r["status"] == 401 and "코드가 틀렸습니다" in r["body"] and len(calls()) == n)
r = post("/member/bob/db-rotate", CK, csrf=tb, code=code_now()); chk("⑩ 암호 교체: DB 없는 회원 → 409(wrong_state)·도구 0", r["status"] == 409 and len(calls()) == n)
r = post("/member/alice/db-rotate", CK, csrf=ta, code=code_now())
chk("⑩ 암호 교체 성공: argv alice --rotate·완료·응답에 암호·환경변수 값 없음", r["status"] == 200 and calls()[-1] == "dbsetup alice --rotate" and "완료했습니다" in r["body"] and DBPW not in r["body"] and ENVSEC not in r["body"])
open(flag("dbsfail"), "w").close(); r = post("/member/alice/db-rotate", CK, csrf=ta, code=code_now())
chk("⑩ 암호 교체 도구 실패 → 502·detail 이스케이프·암호 0", r["status"] == 502 and "ERROR" in r["body"] and XSS not in r["body"] and DBPW not in r["body"]); os.remove(flag("dbsfail"))
lst = http("GET", "/members", {"Cookie": CK})
chk("⑩ 회원 목록: 이메일 없음 유지", lst["status"] == 200 and "@" not in lst["body"] and "이메일" not in lst["body"])
# 도구가 없을 때: 쓰기 op 로 캐시를 비운 뒤 도구를 치운다(서비스 상태·정비 락은 캐시 45초·10초라 단위 시험(④)이 대신한다)
req("site.add", sid, {"id": "bob"}); req("app.keep", sid, {"app": "blog"})
os.rename(SITE, SITE + ".off"); os.rename(DBI, DBI + ".off"); os.rename(APPS, APPS + ".off")
x2, x3 = http("GET", "/publish", {"Cookie": CK}), http("GET", "/member/alice", {"Cookie": CK})
chk("⑩ 도구가 없어도 화면은 열리고(500 아님) 해당 부분만 «읽지 못함»", x2["status"] == 200 and "웹 공개 상태를 읽지 못했습니다" in x2["body"] and x3["status"] == 200 and "웹 공개 상태를 읽지 못했습니다" in x3["body"] and "DB 정보를 읽지 못했습니다" in x3["body"])
for a_ in (SITE, DBI, APPS): os.rename(a_ + ".off", a_)
# 렌더 함수 단위: 사용자가 정한 값 이스케이프(웹 모듈을 직접 불러 적대적 입력)
W = importlib.machinery.SourceFileLoader("web_mod", WEB).load_module()
H = {"name": XSS, "state": XSS, "status": XSS, "image": XSS, "health": "healthy", "restarts": 1, "oom": False}
ov = {"collect": {"services": [H], "members": [{"id": XSS, "state": "running", "started": XSS}], "disk": {"srv": {"free": 1, "total": 2}, "root": None}, "backup": {"result": XSS, "failed_step": XSS, "started": XSS, "finished": XSS, "images": "1", "drive": "0"},
                  "alerts": [{"level": "crit", "text": XSS}], "errors": [], "unparsed": 0}, "maintenance": {"state": "busy", "holder": XSS}, "update_all": {"result": XSS, "image": XSS, "at": XSS, "error": XSS, "summary": {}, "members": [{"user": XSS, "state": XSS, "image": XSS, "result": XSS, "tmux": 0}]},
      "doctor": {}}
doc = {"state": "done", "at": XSS, "wait": 0, "result": {"status": "fail", "warnings": 1, "checks": [{"status": "warn", "message": XSS}]}}
html1 = W.status_body("T", ov, doc, {"events": [{"ts": XSS, "event": XSS, "op": XSS, "user": XSS, "result": XSS, "reason": XSS, "via": XSS}]})
chk("⑩ (단위) status_body: 모든 필드의 «<script>» 가 이스케이프됨", "<script>alert" not in html1 and html1.count("&lt;script&gt;") >= 15)
site = {"members": [{"id": XSS, "port": 1, "state": "mismatch", "state_port": 2}], "shared": "on", "ai_import": False, "unparsed": [XSS], "published": {"static": [{"member": XSS, "project": XSS}], "shared_static": [{"owner": XSS, "project": XSS}], "policy": {}}}
html2 = W.publish_body("T", site, {"apps": [{"name": XSS, "member": XSS, "state": XSS, "port": 1, "access": XSS, "expires": XSS, "keep": False}], "unparsed": [XSS]}, [{"id": XSS}])
chk("⑩ (단위) publish_body: 앱·프로젝트·회원·출력 줄 이스케이프", "<script>alert" not in html2 and html2.count("&lt;script&gt;") >= 10)
html3 = W.site_section("T", XSS, site) + W.db_section("T", "alice", {"databases": [{"name": XSS, "bytes": 1, "connections": 1}], "reason": None}, {"roles": []})
chk("⑩ (단위) site_section·db_section 이스케이프", "<script>alert" not in html3 and html3.count("&lt;script&gt;") >= 2)
chk("⑩ 새 화면에 인라인 스크립트·이벤트 핸들러·style 속성 없음(CSP)", all(not re.search(r"<script(?![^>]*\bsrc=)", d) and not re.search(r"\son[a-z]+=", d) and " style=" not in d and "<style" not in d for d in (sp["body"], pg["body"], da["body"], db_["body"], html1, html2, html3)))
chk("⑩ 응답 헤더에 CSP·no-store 유지", all("default-src 'self'" in d["h"].get("content-security-policy", "") and d["h"].get("cache-control") == "no-store" for d in (sp, pg, da)))

time.sleep(0.3)
for p in (wp, hp):
    p.terminate()
    try: p.wait(5)
    except subprocess.TimeoutExpired: p.kill()
blob = b"".join(open(f, "rb").read() for f in (hout.name, herr.name, wout.name, werr.name)) + open(AUDIT, "rb").read()
chk("⑪ 도우미·웹 로그·감사에 비밀번호·복구 코드·TOTP 비밀 0건", PW.encode() not in blob and not any(c.encode() in blob for c in RCODES) and SECRET.encode() not in blob)
chk("⑪ 가짜 DB 암호·가짜 환경변수 값이 로그·감사 어디에도 0건", DBPW.encode() not in blob and ENVSEC.encode() not in blob)
lines = audit_lines()
chk("⑪ 감사: 키는 허용 목록만", all(set(l) <= set(C.AUDIT_KEYS) for l in lines))
chk("⑪ 감사: db.create/db.rotate 는 ID 만(결과 ok·fail)·site/app op 도 기록", any(l.get("op") == "db.create" and l.get("args") == {"id": "bob"} and l["result"] == "ok" for l in lines) and any(l.get("op") == "db.rotate" and l.get("args") == {"id": "alice"} and l["result"] == "ok" for l in lines)
    and any(l.get("op") == "db.rotate" and l.get("reason") == "stepup_required" for l in lines) and any(l.get("op") == "site.add" and l.get("args") == {"id": "bob"} for l in lines) and any(l.get("op") == "app.kill" and l.get("args") == {"app": "blog"} for l in lines))
chk("⑪ 감사: 읽기 op 는 view", any(l["event"] == "view" and l.get("op") == "status.overview" for l in lines) and any(l["event"] == "view" and l.get("op") == "db.info" for l in lines) and any(l["event"] == "view" and l.get("op") == "audit.tail" for l in lines))
shutil.rmtree(TMP, ignore_errors=True)
print("통과 %d · 실패 %d" % (P, F)); sys.exit(1 if F else 0)
