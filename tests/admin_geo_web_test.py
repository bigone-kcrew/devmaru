#!/usr/bin/env python3
"""접속 지역 웹 지원 시험(design/geo-access-plan.md 단계 2, 웹/Caddy 만). 실행: python3 -I kit/tests/admin_geo_web_test.py  (표준 라이브러리만, /tmp 아래만 쓴다)
가짜 <pfx>-geo CLI(설정 상태를 파일에 두고 status·plan·set·allow·unallow·exempt·unexempt·refresh 를 흉내)를 실제 도우미가 실행하고, 실제 웹 프로세스에 HTTP 를 보낸다.
가짜 CLI 의 출력 형식은 실제 CLI 코드(@@PFX@@-geo)에서 읽은 키를 따랐다 — 실제 서버 출력과의 일치는 VM 에서 확인해야 한다. 실제 Caddy·네트워크는 쓰지 않는다. PAM 은 가짜 모듈."""
import sys; sys.dont_write_bytecode = True
import importlib.machinery, importlib.util, json, os, re, shutil, socket, subprocess, tempfile, time
from urllib.parse import urlencode

HERE = os.path.dirname(os.path.abspath(__file__)); ROOT = os.path.dirname(os.path.dirname(HERE))
SRC = os.path.join(ROOT, "kit/tree/host")
HELPER_SRC = os.path.join(SRC, "sbin/@@PFX@@-admin-helper"); WEB_SRC = os.path.join(SRC, "sbin/@@PFX@@-admin-web"); LIB_SRC = os.path.join(SRC, "libexec/@@PFX@@-admin")
P = F = 0
def chk(name, cond):
    global P, F
    if cond: P += 1
    else: F += 1; print("실패:", name)

TMP = tempfile.mkdtemp(prefix="tst-geo-"); os.chmod(TMP, 0o755)
LIB = os.path.join(TMP, "libexec"); os.mkdir(LIB, 0o755)
for n in ("admin_common.py", "admin_pam.py"): shutil.copy(os.path.join(LIB_SRC, n), LIB); os.chmod(os.path.join(LIB, n), 0o644)
HELPER = os.path.join(TMP, "tst-admin-helper"); shutil.copy(HELPER_SRC, HELPER); os.chmod(HELPER, 0o755)
WEB = os.path.join(TMP, "tst-admin-web")
open(WEB, "w", encoding="utf-8").write(open(WEB_SRC, encoding="utf-8").read().replace("@@PFX@@", "tst").replace("@@BRAND@@", "TestBrand"))
spec = importlib.util.spec_from_file_location("admin_common", os.path.join(LIB, "admin_common.py")); C = importlib.util.module_from_spec(spec); spec.loader.exec_module(C)

PW = "pw-" + C.new_secret()[:14].lower() + "-Zq"; SECRET = C.new_secret(); RCODES = C.new_recovery_codes(2)
TOTP_FILE = os.path.join(TMP, "admin-totp"); AUDIT = os.path.join(TMP, "audit.log"); SOCK = os.path.join(TMP, "h.sock"); UID = os.getuid()
CD = os.path.join(TMP, "ctl"); os.mkdir(CD); LOCK = os.path.join(TMP, "maint.lock")
C.dump_totp_file(TOTP_FILE, SECRET, [C.hash_recovery(c, os.urandom(16)) for c in RCODES], 0)
PAMMOD = os.path.join(TMP, "fakepam.py"); open(PAMMOD, "w").write("def authenticate(user, password, service):\n    return user == 'admin1' and password == %r\n" % PW); os.chmod(PAMMOD, 0o644)
def flag(n): return os.path.join(CD, n)
RUNLOG, READLOG = os.path.join(CD, "run.log"), os.path.join(CD, "read.log")      # 변경 명령 / 읽기(status·plan) 명령 — «명령 | SSH_CONNECTION»
STATE = flag("state.json")
def put_state(**k):
    d = {"mode": "world", "extra": [], "allow": [], "sites": [], "data": True, "stale": False}; d.update(k); open(STATE, "w").write(json.dumps(d))
put_state()

GEO = os.path.join(TMP, "tst-geo")
open(GEO, "w").write('''#!%s
import json, os, re, sys, time
CD, STATE = %r, %r
args = sys.argv[1:]; js = "--json" in args; args = [a for a in args if a != "--json"]
st = json.load(open(STATE)); cmd = args[0] if args else ""
ISO = {"KR", "JP", "US", "CN", "DE"}; PFX = {"KR": "211.", "JP": "202.", "US": "8.8."}
def log(f, extra=""): open(os.path.join(CD, f), "a").write(" ".join(args) + " | " + extra + "\\n")
def out(d, rc=0): print(json.dumps(d, ensure_ascii=False)); sys.exit(rc)
def eff(mode, extra): return [] if mode == "world" else sorted(set(extra) | {"KR"})
def allowed(ip, mode, extra, allow):
    if mode == "world" or ip.startswith(("10.", "127.", "192.168.")) or ip in allow: return True
    return any(ip.startswith(PFX[c]) for c in eff(mode, extra) if c in PFX)
def save(): json.dump(st, open(STATE, "w"))
if os.path.exists(os.path.join(CD, "junk")) and cmd == "status":
    out({"mode": "kr", "countries": ["KR", "<b>x</b>", "korea"], "allow_cidrs": ["203.0.113.0/24", "<script>", "javascript:1"], "exempt_sites": ["site1", "Bad Site", "<i>"],
         "data": {"present": True, "updated": "<img src=x>", "age_days": "many", "stale": False, "total": -5, "countries": {"KR": [3, 2], "<b>": [1, 1], "JP": "x"}},
         "snippet": {"exists": True, "in_sync": True}, "sites_without_import": ["site1", "<b>"], "proxy_warning": False, "problems": ["문제 <b>1</b>"], "ok": False})
if cmd == "status":
    log("read.log", os.environ.get("SSH_CONNECTION", "")); n = {"KR": [3, 1], "JP": [2, 1], "US": [5, 2]}
    out({"mode": st["mode"], "countries": eff(st["mode"], st["extra"]), "allow_cidrs": st["allow"], "exempt_sites": st["sites"],
         "data": {"present": st["data"], "updated": "2026-11-29T00:00:00+0900" if st["data"] else None, "age_days": 40 if st["stale"] else 1, "stale": st["stale"], "total": 123 if st["data"] else 0,
                  "countries": {c: n[c] for c in eff(st["mode"], st["extra"]) if c in n} if st["data"] else {}},
         "snippet": {"exists": True, "in_sync": True}, "sites_without_import": [], "proxy_warning": False, "problems": ["대역 목록이 오래되었습니다"] if st["stale"] else [], "ok": not st["stale"]})
def parse_mode(a):
    if len(a) < 2 or a[0] != "web" or a[1] not in ("world", "kr", "kr+"): out({"ok": False, "error": "모드는 world · kr · kr+ 중 하나입니다"}, 2)
    mode, rest, extra = a[1], a[2:], []
    if rest:
        if len(rest) != 2 or rest[0] != "--countries" or mode != "kr+": out({"ok": False, "error": "알 수 없는 인자입니다"}, 2)
        cs = rest[1].split(",")
        for c in cs:
            if c not in ISO: out({"ok": False, "error": "알 수 없는 국가코드: " + c}, 2)
        extra = [c for c in cs if c != "KR"]
    if mode == "kr+" and not extra: out({"ok": False, "error": "kr+ 는 한국 외 국가를 하나 이상 지정해야 합니다"}, 2)
    return mode, extra
if cmd == "plan":
    mode, extra = parse_mode(args[1:]); ip = (os.environ.get("SSH_CONNECTION", "").split() or [None])[0]; log("read.log", os.environ.get("SSH_CONNECTION", ""))
    need = mode != "world" and not st["data"]
    out({"ok": True, "plan": True, "from": st["mode"], "to": mode, "countries": eff(mode, extra), "needs_download": need, "client_ip": ip, "client_allowed": None if need or not ip else allowed(ip, mode, extra, st["allow"])})
log("run.log", os.environ.get("SSH_CONNECTION", ""))
if os.path.exists(os.path.join(CD, "fail")): out({"ok": False, "error": "caddy validate 실패 — 이전 스니펫으로 되돌렸습니다"}, 1)
if cmd == "set":
    mode, extra = parse_mode(args[1:]); st["mode"], st["extra"] = mode, extra; save(); out({"ok": True, "message": "웹 접속 지역을 %%s 로 바꿨습니다" %% mode, "reloaded": True})
if cmd in ("allow", "unallow"):
    v = args[1]
    if cmd == "allow": st["allow"] = sorted(set(st["allow"]) | {v})
    elif v not in st["allow"]: out({"ok": False, "error": "예외 목록에 없습니다: " + v}, 2)
    else: st["allow"] = [x for x in st["allow"] if x != v]
    save(); out({"ok": True, "message": "예외 목록: " + (", ".join(st["allow"]) or "없음"), "reloaded": True})
if cmd in ("exempt", "unexempt"):
    v = args[1]
    if cmd == "exempt": st["sites"] = sorted(set(st["sites"]) | {v})
    elif v not in st["sites"]: out({"ok": False, "error": "제한 제외 목록에 없습니다: " + v}, 2)
    else: st["sites"] = [x for x in st["sites"] if x != v]
    save(); out({"ok": True, "message": "제한 제외 사이트: " + (", ".join(st["sites"]) or "없음"), "reloaded": True})
if cmd == "refresh":
    print("RIR 5곳에서 내려받는 중"); sys.stdout.flush()
    while os.path.exists(os.path.join(CD, "hold")): time.sleep(0.1)
    st["data"], st["stale"] = True, False; save(); print("갱신했습니다: 대역 123개"); sys.exit(0)
sys.exit(2)
''' % (sys.executable, CD, STATE)); os.chmod(GEO, 0o755)

def start_helper(sock, extra=()):
    a = ["--socket", sock, "--allow-uid", str(UID), "--admin-user", "admin1", "--audit-log", AUDIT, "--totp-file", TOTP_FILE, "--libexec", LIB, "--geo", GEO,
         "--maint-lock", LOCK, "--pam-service", "tst-admin", "--fail-delay", "0", "--allow-test-hooks", "--pam-module", PAMMOD] + list(extra)
    o, e = open(sock + ".out", "w"), open(sock + ".err", "w")
    p = subprocess.Popen([sys.executable, "-I", HELPER] + a, stdout=o, stderr=e, stdin=subprocess.DEVNULL)
    for _ in range(100):
        c = socket.socket(socket.AF_UNIX)
        try: c.connect(sock); c.close(); break
        except OSError: c.close(); time.sleep(0.05)
    return p
hp = start_helper(SOCK)
def req(op, sid=None, a=None, ip="10.0.0.5"):
    o = {"op": op, "src_ip": ip, "via": "local"}
    if sid is not None: o["sid"] = sid
    if a is not None: o["args"] = a
    s = socket.socket(socket.AF_UNIX); s.settimeout(30); s.connect(SOCK); s.sendall(json.dumps(o).encode() + b"\n"); buf = b""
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
def lines(path):
    try: return open(path, encoding="utf-8").read().splitlines()
    except OSError: return []
def clear_logs():
    for f in (RUNLOG, READLOG):
        if os.path.exists(f): os.remove(f)
def runs(): return [l.split(" | ")[0] for l in lines(RUNLOG)]
def wait_job(sid, jid, secs=20):
    t0 = time.time()
    while time.time() - t0 < secs:
        r = req("job.status", sid, {"job": jid})
        if r.get("ok") and r["result"]["state"] in ("done", "failed"): return r["result"]
        time.sleep(0.1)
def hold(on):
    if on: open(flag("hold"), "w").close()
    elif os.path.exists(flag("hold")): os.remove(flag("hold"))
def audit_lines(): return [json.loads(l) for l in open(AUDIT).read().splitlines()]
KR_IP, US_IP, JP_IP = "211.1.1.1", "8.8.8.8", "202.1.1.1"

MUT = {"geo.set": {"mode": "kr"}, "geo.allow": {"cidr": "203.0.113.0/24"}, "geo.unallow": {"cidr": "203.0.113.0/24"}, "geo.exempt": {"site": "site1"}, "geo.unexempt": {"site": "site1"}, "geo.refresh": {}}
READS = {"geo.status": {}, "geo.jobs": {}, "geo.plan": {"mode": "kr"}}
# ① 세션 없이 거부·도구 0
chk("① 세션 없이 모든 geo op → no_session", all(err(req(o, None, a)) == "no_session" and err(req(o, "A" * 43, a)) == "no_session" for o, a in {**MUT, **READS}.items()))
chk("① 도구는 하나도 실행되지 않음", not lines(RUNLOG) and not lines(READLOG))
sid = login()
M = importlib.machinery.SourceFileLoader("helper_mod", HELPER).load_module()
# ② step-up 열
chk("② step-up: 읽기·미리보기 아니오 / 변경 6개 예 + 사전 검사", not any(M.OPS[o].stepup for o in READS) and all(M.OPS[o].stepup and M.OPS[o].check for o in MUT))
chk("② geo.set 만 접속 IP 가 필요한 검사(ctx_check)", M.OPS["geo.set"].ctx_check and not any(M.OPS[o].ctx_check for o in MUT if o != "geo.set"))
chk("② op 이름에 하이픈 없음(OP_RE)", all(M.OP_RE.fullmatch(o) for o in M.OPS if o.startswith("geo.")) and all("-" not in o for o in M.OPS if o.startswith("geo.")))
# ③ step-up 없이 거부 — 도구 0
chk("③ step-up 없이 변경 op → stepup_required", all(err(req(o, sid, a)) == "stepup_required" for o, a in MUT.items()))
chk("③ 변경 도구 실행 0(사전 검사의 읽기 호출은 있을 수 있음)", not lines(RUNLOG))
# ④ 인자 검증·주입 — 전부 bad_request, 도구 0, 코드 미소비
clear_logs(); su(sid)
bad_mode = ["", "KR", "kr ", " kr", "kr;id", "world\n", "k", "all", "--plan", "kr+x", "kr$(id)"]
bad_cc = ["jp", "J", "JPN", "JP,", ",JP", "JP;id", "JP US", "JP,$(id)", "-JP", "JP\n", "１２", "JP,US,"] + [",".join(["JP"] * 41)]
bad_cidr = ["", "a", "1.2.3.4;id", "1.2.3.4 ", "-1.2.3.4", "1.2.3.4/", "1.2.3.4/999", "1.2.3.4/33", "999.1.1.1", "::g", "1.2.3.4\n", "$(id)", "1.2.3.4/24/8", "1" * 60]
bad_site = ["", "A", "a", "-site", "1site", "si te", "site;id", "site_1", "s" * 32, "../x", "site\n", "<b>"]
rr = [req("geo.set", sid, {"mode": m}) for m in bad_mode] + [req("geo.set", sid, {"mode": "kr+", "countries": c}) for c in bad_cc] + [req("geo.plan", sid, {"mode": m}) for m in bad_mode]
rr += [req(o, sid, {"cidr": c}) for o in ("geo.allow", "geo.unallow") for c in bad_cidr] + [req(o, sid, {"site": c}) for o in ("geo.exempt", "geo.unexempt") for c in bad_site]
chk("④ 형식 밖 모드·국가·CIDR·사이트 이름 전부 bad_request", all(err(r) == "bad_request" for r in rr))
chk("④ 조합 오류(kr+ 에 국가 없음·kr 에 국가·world 에 국가) → bad_request", err(req("geo.set", sid, {"mode": "kr+"})) == "bad_request" and err(req("geo.set", sid, {"mode": "kr", "countries": "JP"})) == "bad_request"
    and err(req("geo.set", sid, {"mode": "world", "countries": "JP"})) == "bad_request" and err(req("geo.plan", sid, {"mode": "kr", "countries": "JP"})) == "bad_request")
chk("④ 추가 키·타입·누락 → bad_request", err(req("geo.set", sid, {"mode": "kr", "extra": "1"})) == "bad_request" and err(req("geo.set", sid, {"mode": 1})) == "bad_request" and err(req("geo.set", sid, {})) == "bad_request"
    and err(req("geo.allow", sid, {"cidr": "1.2.3.4", "site": "a1"})) == "bad_request" and err(req("geo.exempt", sid, {})) == "bad_request" and err(req("geo.refresh", sid, {"from_dir": "/tmp"})) == "bad_request"
    and err(req("geo.status", sid, {"x": "1"})) == "bad_request")
chk("④ 거부된 요청으로 도구 실행 0·코드 미소비", not lines(RUNLOG) and not lines(READLOG) and left(sid) > 0)
# ⑤ 읽기 op — 현황
put_state(mode="kr+", extra=["JP"], allow=["203.0.113.0/24"], sites=["site1"])
r = req("geo.status", sid); d = r.get("result") or {}
chk("⑤ status: 모드·국가·예외·사이트·목록 시각·국가별 대역 수·스니펫 일치", r["ok"] and d["mode"] == "kr+" and d["countries"] == ["JP", "KR"] and d["allow_cidrs"] == ["203.0.113.0/24"] and d["exempt_sites"] == ["site1"]
    and d["data"]["present"] and d["data"]["updated"] == "2026-11-29T00:00:00+0900" and d["data"]["countries"] == {"JP": [2, 1], "KR": [3, 1]} and d["data"]["total"] == 123 and d["snippet"]["in_sync"] is True)
open(flag("junk"), "w").close(); r = req("geo.status", sid); d = r["result"]; os.remove(flag("junk")); blob = json.dumps(r)
chk("⑤ status: 형식 밖 값(국가코드·CIDR·사이트·시각·숫자)은 걸러낸다", d["countries"] == ["KR"] and d["allow_cidrs"] == ["203.0.113.0/24"] and d["exempt_sites"] == ["site1"] and d["data"]["updated"] is None and d["data"]["age_days"] is None
    and d["data"]["total"] == 0 and d["data"]["countries"] == {"KR": [3, 2]} and d["sites_without_import"] == ["site1"] and "<script>" not in blob and "<img" not in blob)
chk("⑤ geo.jobs: 작업 없음·정비 락 idle", req("geo.jobs", sid)["result"] == {"jobs": [], "maint_busy": False})
chk("⑤ 읽기는 step-up 없이·변경 도구 0", not lines(RUNLOG))
# ⑥ 미리보기: 내 접속 허용 판정(CLI 가 평가 — 접속 IP 는 SSH_CONNECTION 으로 전달)
put_state(); clear_logs()
r = req("geo.plan", sid, {"mode": "kr"}, KR_IP); d = r["result"]
chk("⑥ world→kr, 한국 IP: 허용·좁히는 방향·차단 없음", d["client_allowed"] is True and d["client_ip"] == KR_IP and d["narrowing"] is True and d["blocked"] is None and d["from"] == "world" and d["to"] == "kr" and d["countries"] == ["KR"])
chk("⑥ 판정 입력: CLI 가 받은 SSH_CONNECTION 의 첫 값이 요청의 접속 IP", any(l.startswith("plan web kr") and l.split(" | ")[1].split()[0] == KR_IP for l in lines(READLOG)))
d = req("geo.plan", sid, {"mode": "kr"}, US_IP)["result"]
chk("⑥ world→kr, 미국 IP: 허용 안 됨 → geo_self_blocked", d["client_allowed"] is False and d["blocked"] == "geo_self_blocked" and d["narrowing"] is True)
d = req("geo.plan", sid, {"mode": "kr+", "countries": "US"}, US_IP)["result"]; chk("⑥ world→kr+US, 미국 IP: 허용", d["client_allowed"] is True and d["blocked"] is None and d["countries"] == ["KR", "US"])
d = req("geo.plan", sid, {"mode": "kr+", "countries": "KR,US"}, US_IP)["result"]; chk("⑥ kr+ 국가에 KR 을 적어도 한국은 한 번만", d["countries"] == ["KR", "US"])
d = req("geo.plan", sid, {"mode": "world"}, US_IP)["result"]; chk("⑥ world 로: 항상 허용·차단 없음·좁히는 방향 아님", d["client_allowed"] is True and d["narrowing"] is False and d["blocked"] is None)
d = req("geo.plan", sid, {"mode": "kr"}, "10.9.9.9")["result"]; chk("⑥ 사설망 IP 는 항상 허용", d["client_allowed"] is True and d["blocked"] is None)
r = req("geo.plan", sid, {"mode": "kr+", "countries": "ZZ"}, KR_IP); chk("⑥ 모르는 국가코드 → rejected(CLI 검증)·사유 표시", err(r) == "rejected" and "ZZ" in r["detail"])
put_state(data=False); clear_logs(); d = req("geo.plan", sid, {"mode": "kr"}, KR_IP)["result"]
chk("⑥ 대역 목록 없음 → geo_no_data·판정 불가(None)·plan 도구는 부르지 않음", d["blocked"] == "geo_no_data" and d["client_allowed"] is None and not [l for l in lines(READLOG) if l.startswith("plan")])
d = req("geo.plan", sid, {"mode": "world"}, KR_IP)["result"]; chk("⑥ 목록이 없어도 world 로 가는 것은 막지 않음", d["blocked"] is None)
put_state(stale=True); d = req("geo.plan", sid, {"mode": "kr"}, KR_IP)["result"]; chk("⑥ 목록이 낡음 → geo_stale", d["blocked"] == "geo_stale")
put_state(mode="kr", stale=False)
d = req("geo.plan", sid, {"mode": "kr+", "countries": "JP"}, US_IP)["result"]
chk("⑥ kr→kr+JP(넓히는 방향): 내 접속이 허용 안 돼도 좁히는 방향이 아니므로 차단하지 않음", d["narrowing"] is False and d["client_allowed"] is False and d["blocked"] is None)
put_state(mode="kr+", extra=["JP"]); d = req("geo.plan", sid, {"mode": "kr"}, JP_IP)["result"]
chk("⑥ kr+JP→kr(좁힘), 일본 IP: 허용 안 됨 → geo_self_blocked", d["narrowing"] is True and d["client_allowed"] is False and d["blocked"] == "geo_self_blocked")
d = req("geo.plan", sid, {"mode": "kr+", "countries": "US"}, KR_IP)["result"]; chk("⑥ kr+JP→kr+US(JP 를 빼므로 좁힘) → 좁히는 방향", d["narrowing"] is True and d["blocked"] is None)
chk("⑥ 미리보기는 아무것도 바꾸지 않음(변경 도구 0)", not lines(RUNLOG) and json.load(open(STATE))["mode"] == "kr+")
# ⑦ geo.set 게이트
def S(sip, **a): return req("geo.set", sid, a, sip)
put_state(); clear_logs(); su(sid)
r = S(US_IP, mode="kr"); chk("⑦ 좁히는데 내 접속 불허 → geo_self_blocked·코드 미소비·set 미실행·접속 IP 안내", err(r) == "geo_self_blocked" and r["client_ip"] == US_IP and left(sid) > 0 and not runs() and json.load(open(STATE))["mode"] == "world")
put_state(data=False); r = S(KR_IP, mode="kr"); chk("⑦ 목록 없음 → geo_no_data·코드 미소비·set 미실행", err(r) == "geo_no_data" and left(sid) > 0 and not runs())
put_state(stale=True); r = S(KR_IP, mode="kr+", countries="JP"); chk("⑦ 목록 낡음 → geo_stale·코드 미소비", err(r) == "geo_stale" and left(sid) > 0 and not runs())
put_state(); r = S(KR_IP, mode="kr+", countries="ZZ"); chk("⑦ 모르는 국가코드 → rejected·코드 미소비·set 미실행", err(r) == "rejected" and left(sid) > 0 and not runs())
r = S(KR_IP, mode="kr"); chk("⑦ 내 접속 허용 → 적용·고정 argv(set web kr)", r["ok"] and r["result"]["reloaded"] is True and "kr" in r["result"]["message"] and runs() == ["set web kr"] and json.load(open(STATE))["mode"] == "kr")
chk("⑦ 적용 뒤 step-up 은 소비됨(한 번만)", left(sid) == 0 and err(S(KR_IP, mode="world")) == "stepup_required")
su(sid); r = S(US_IP, mode="kr+", countries="US,JP"); chk("⑦ 넓히는 방향은 내 접속 불허여도 통과 → argv 에 국가 전달", r["ok"] and runs()[-1] == "set web kr+ --countries US,JP")
su(sid); r = S(US_IP, mode="world"); chk("⑦ world 로 되돌리기 → set web world", r["ok"] and runs()[-1] == "set web world" and json.load(open(STATE))["mode"] == "world")
open(flag("fail"), "w").close(); su(sid); r = S(KR_IP, mode="kr"); os.remove(flag("fail"))
chk("⑦ CLI 가 종료 코드 1 → tool_failed·사유(detail) 포함·상태 불변", err(r) == "tool_failed" and "되돌렸습니다" in r["detail"] and json.load(open(STATE))["mode"] == "world")
# ⑧ 예외 IP·사이트 예외
clear_logs(); put_state()
su(sid); chk("⑧ 형식은 맞지만 CIDR 이 아님 → bad_request·코드 미소비", err(req("geo.allow", sid, {"cidr": "999.1.1.1"})) == "bad_request" and err(req("geo.allow", sid, {"cidr": "1.2.3.4/33"})) == "bad_request" and left(sid) > 0 and not runs())
for op, a, argv in (("geo.allow", {"cidr": "203.0.113.0/24"}, "allow 203.0.113.0/24"), ("geo.allow", {"cidr": "2001:db8::1"}, "allow 2001:db8::1"), ("geo.exempt", {"site": "site1"}, "exempt site1"),
                    ("geo.unexempt", {"site": "site1"}, "unexempt site1"), ("geo.unallow", {"cidr": "203.0.113.0/24"}, "unallow 203.0.113.0/24")):
    su(sid); r = req(op, sid, a); chk("⑧ %s → 고정 argv(%s)" % (op, argv), r["ok"] and runs()[-1] == argv)
su(sid); r = req("geo.unallow", sid, {"cidr": "198.51.100.0/24"}); chk("⑧ 없는 항목 해제 → rejected·사유·상태 불변", err(r) == "rejected" and "예외 목록에 없습니다" in r["detail"] and json.load(open(STATE))["allow"] == ["2001:db8::1"])
# ⑨ 대역 목록 갱신 job + 중복 거부
clear_logs(); put_state(data=False); hold(True); su(sid); r = req("geo.refresh", sid); jr = r["result"]["job"]; time.sleep(0.4)
chk("⑨ refresh: 백그라운드 job(바로 반환)·진행 중·고정 argv(refresh)", r["ok"] and re.fullmatch(r"[A-Za-z0-9_-]{22}", jr) and req("job.status", sid, {"job": jr})["result"]["state"] == "running" and runs() == ["refresh"])
su(sid); n_ = left(sid); x = [req("geo.refresh", sid), req("geo.set", sid, {"mode": "world"}), req("geo.allow", sid, {"cidr": "203.0.113.0/24"}), req("geo.exempt", sid, {"site": "site1"})]
chk("⑨ 진행 중 geo 작업이 있으면 refresh·set·allow·exempt 모두 busy(dup)·코드 미소비·도구 추가 실행 0", all(err(y) == "busy" and y.get("why") == "dup" for y in x) and left(sid) > 0 and runs() == ["refresh"])
jj = req("geo.jobs", sid)["result"]; chk("⑨ jobs: 진행 중 1건", len(jj["jobs"]) == 1 and jj["jobs"][0]["op"] == "geo.refresh" and jj["jobs"][0]["state"] == "running")
hold(False); res = wait_job(sid, jr)
chk("⑨ refresh 완료·로그·op 표시", res["state"] == "done" and "갱신했습니다" in res["log"] and res["op"] == "geo.refresh" and json.load(open(STATE))["data"] is True)
su(sid); r = req("geo.set", sid, {"mode": "kr"}, KR_IP); chk("⑨ 목록이 생긴 뒤에는 kr 선택 가능", r["ok"])
lk = os.open(LOCK, os.O_CREAT | os.O_RDWR, 0o644); import fcntl; fcntl.flock(lk, fcntl.LOCK_EX); su(sid); n_ = len(runs())
r = req("geo.refresh", sid); chk("⑨ 정비 락이 잡혀 있으면 refresh busy(maint)·코드 미소비·도구 0", err(r) == "busy" and r.get("why") == "maint" and left(sid) > 0 and len(runs()) == n_)
fcntl.flock(lk, fcntl.LOCK_UN); os.close(lk)
# ⑩ 감사
time.sleep(0.2); au = audit_lines()
chk("⑩ 감사: geo.set 성공(args 에 모드·국가)·거부 사유(self_blocked·no_data·stale)·bad_request 는 기록 없음", any(l["event"] == "op" and l["op"] == "geo.set" and l["result"] == "ok" and l["args"].get("mode") == "kr+" and l["args"].get("countries") == "US,JP" for l in au)
    and all(any(l["event"] == "op" and l["op"] == "geo.set" and l.get("reason") == c for l in au) for c in ("geo_self_blocked", "geo_no_data", "geo_stale", "rejected", "tool_failed")))
chk("⑩ 감사: allow·exempt 의 args·job_start/job_end(geo.refresh)·거부(stepup_required·busy)", any(l["op"] == "geo.allow" and l["args"] == {"cidr": "203.0.113.0/24"} and l["result"] == "ok" for l in au if l["event"] == "op")
    and any(l["op"] == "geo.exempt" and l["args"] == {"site": "site1"} for l in au if l["event"] == "op") and any(l["event"] == "job_start" and l["op"] == "geo.refresh" for l in au)
    and any(l["event"] == "job_end" and l["op"] == "geo.refresh" and l["result"] == "ok" for l in au) and any(l["event"] == "op_denied" and l.get("reason") == "stepup_required" for l in au)
    and any(l["event"] == "op_denied" and l.get("reason") == "busy" for l in au))
chk("⑩ 감사: 읽기 op 는 view", any(l["event"] == "view" and l["op"] == "geo.status" for l in au) and any(l["event"] == "view" and l["op"] == "geo.jobs" for l in au))
chk("⑩ 감사: 키는 허용 목록만", all(set(l) <= set(C.AUDIT_KEYS) for l in au))

# ⑪ 웹
put_state(); clear_logs()
with socket.socket() as s: s.bind(("127.0.0.1", 0)); PORT = s.getsockname()[1]
HOST = f"adm.test:{PORT}"
wout, werr = open(os.path.join(TMP, "wout"), "w"), open(os.path.join(TMP, "werr"), "w")
wp = subprocess.Popen([sys.executable, "-I", WEB, "--port", str(PORT), "--socket", SOCK, "--allow-host", HOST, "--deadline", "5"], stdout=wout, stderr=werr, stdin=subprocess.DEVNULL)
for _ in range(100):
    try: socket.create_connection(("127.0.0.1", PORT), 1).close(); break
    except OSError: time.sleep(0.05)
def http(method, path, headers=None, body=b""):
    h = [("Host", HOST)] + list((headers or {}).items())
    if method == "POST": h.append(("Content-Length", str(len(body))))
    s = socket.socket(); s.settimeout(30); s.connect(("127.0.0.1", PORT)); s.sendall((f"{method} {path} HTTP/1.1\r\n" + "".join(f"{k}: {v}\r\n" for k, v in h) + "\r\n").encode() + body)
    buf = b""
    while True:
        try: c = s.recv(65536)
        except OSError: break
        if not c: break
        buf += c
    s.close(); head, _, b = buf.partition(b"\r\n\r\n"); lns = head.decode("latin-1").split("\r\n"); hd, sc = {}, []
    for l in lns[1:]:
        k, _, v = l.partition(":"); (sc.append(v.strip()) if k.lower() == "set-cookie" else hd.__setitem__(k.strip().lower(), v.strip()))
    return {"status": int(lns[0].split()[1]), "h": hd, "cookies": sc, "body": b.decode("utf-8", "replace")}
def post(path, cookie="", origin=True, ipw=None, **kw):
    h = {"Content-Type": "application/x-www-form-urlencoded"}
    if origin: h["Origin"] = "https://" + HOST
    if cookie: h["Cookie"] = cookie
    if ipw: h["X-Admin-Client-IP"] = ipw       # 앞단 Caddy 가 넣는 클라이언트 IP — 웹이 도우미에 src_ip 로 전달한다
    return http("POST", path, h, urlencode(kw).encode())
def csrf_of(r): m = re.search(r'name="csrf" value="([^"]+)"', r["body"]); return m.group(1) if m else ""
def ckval(r, name):
    for c in r["cookies"]:
        if c.startswith(name + "="): return c.split(";")[0].split("=", 1)[1]
def code_now(): reset_step(); return C.totp_code(SECRET, time.time())
def forms(body): return set(re.findall(r'action="/geo/([a-z]+)"', body))
LIMIT_TXT = ("RIR", "실제 위치와 다를 수 있", "VPN", "접근 통제의 유일한 수단으로 쓰지 마세요")
def has_limit(body): return all(t in body for t in LIMIT_TXT)
r = http("GET", "/login"); pre = ckval(r, "__Host-tstlc")
r = post("/login", f"__Host-tstlc={pre}", user="admin1", password=PW, code=code_now(), csrf=csrf_of(r))
CK = f"__Host-tstadm={ckval(r, '__Host-tstadm')}"; chk("⑪ 웹 로그인", r["status"] == 303)
g = http("GET", "/geo", {"Cookie": CK}); T = csrf_of(g)
chk("⑪ 탭 노출: 내비게이션에 «접속 지역»·화면 200", g["status"] == 200 and 'href="/geo">접근·기록</a>' in http("GET", "/members", {"Cookie": CK})["body"] and '<a href="/geo" aria-current="page">접속 지역</a>' in g["body"] and "접속 지역" in g["body"])
chk("⑪ 한계 문구가 화면에 고정 표시(첫 화면)", has_limit(g["body"]) and "웹(80/443" in g["body"])
chk("⑪ 현황: 모드·대역 목록 시각·합계·스니펫 일치", "전 세계(제한 없음)" in g["body"] and "2026-11-29T00:00:00+0900" in g["body"] and "123" in g["body"] and "설정과 일치" in g["body"])
chk("⑪ 한가할 때 폼: 미리보기·목록·갱신 + 적용 폼은 아직 없음", {"plan", "list", "refresh"} <= forms(g["body"]) and "set" not in forms(g["body"]))
chk("⑬ 라디오: 라벨 안 input·별도 CSS 규칙·일반 input 규칙은 라디오 제외", g["body"].count('<label class="opt"><input type="radio" name="mode"') == 3 and "input[type=radio]" in http("GET", "/static/admin.css")["body"] and "input:not([type=radio])" in http("GET", "/static/admin.css")["body"])
chk("⑬ 모드 변경 폼 2열(wide2): 왼쪽 모드 라디오·오른쪽 국가, 안내·버튼은 아래, 좁은 화면 1열", re.search(r'action="/geo/plan"[^>]*class="wide2"><input type="hidden" name="csrf"[^>]*><div class="cols"><div><label class="opt"><input type="radio".*?</div><div><label for="geo-cc">.*?</div></div><p class="hint">', g["body"], re.S) is not None and "form.wide2 .cols{grid-template-columns:1fr}" in http("GET", "/static/admin.css")["body"])
chk("⑬ 한계 문구에 «한계·범위 한계» 중복 없음", "한계·범위</b> 한계" not in g["body"] and "한계·범위</b> 국가 판정" in g["body"])
chk("⑬ world: 선택된 국가 없음 · 합계 한 줄", "선택된 국가 없음" in g["body"] and "합계 123개 구간" in g["body"])
put_state(mode="kr+", extra=["JP"]); g2 = http("GET", "/geo", {"Cookie": CK}); put_state()
chk("⑬ kr+: 선택 국가(KR·JP)별 대역 수 표, 미선택(US)은 없음", all(t in re.sub(r' data-label="[^"]*"', "", g2["body"]) for t in ('<td class="mono">JP</td><td>2</td><td>1</td>', '<td class="mono">KR</td><td>3</td><td>1</td>', "합계 123개 구간")) and '>US</td>' not in g2["body"])
chk("⑪ 인라인 스크립트·핸들러·style 없음", not re.search(r"<script(?![^>]*\bsrc=)", g["body"]) and not re.search(r"\son[a-z]+=", g["body"]) and " style=" not in g["body"])
anon = http("GET", "/geo"); chk("⑪ 로그인 없이 /geo → 로그인으로", anon["status"] == 303 and anon["h"].get("location") == "/login")
chk("⑪ GET 으로 변경 불가(405)", all(http("GET", p_, {"Cookie": CK})["status"] == 405 for p_ in ("/geo/plan", "/geo/set", "/geo/list", "/geo/refresh")))
n_ = len(runs()); chk("⑪ CSRF 없음/틀림/Origin 없음/쿠키 없음 → 거부·도구 0", post("/geo/set", CK, csrf="", mode="world", code=code_now())["status"] == 403 and post("/geo/set", CK, csrf="x" * 40, mode="world", code="123456")["status"] == 403
    and post("/geo/set", CK, origin=False, csrf=T, mode="world", code="123456")["status"] == 403 and post("/geo/set", "", csrf=T, mode="world", code="123456")["h"].get("location") == "/login"
    and post("/geo/plan", CK, csrf="", mode="kr")["status"] == 403 and len(runs()) == n_)
su_n = lambda: sum(1 for l in audit_lines() if l["event"] == "stepup_ok")
s0 = su_n()
chk("⑪ 입력 오류(모드·국가·CIDR·사이트) → 400·step-up 호출 없음·한계 문구는 계속 표시",
    all(post(p_, CK, csrf=T, code=code_now(), **kw)["status"] == 400 for p_, kw in (("/geo/set", {"mode": "kr;id"}), ("/geo/set", {"mode": "kr+", "countries": "J1"}), ("/geo/set", {"mode": "kr", "countries": "JP"}), ("/geo/plan", {"mode": "x"}),
                                                                            ("/geo/list", {"act": "allow", "value": "1.2.3.4;id"}), ("/geo/list", {"act": "allow", "value": "999.1.1.1"}), ("/geo/list", {"act": "exempt", "value": "Bad Site"}), ("/geo/list", {"act": "drop", "value": "x"})))
    and su_n() == s0 and len(runs()) == n_ and has_limit(post("/geo/set", CK, csrf=T, mode="kr+", countries="J1", code="123456")["body"]))
# 미리보기: 내 접속(X-Admin-Client-IP)
r = post("/geo/plan", CK, ipw=US_IP, csrf=T, mode="kr"); T2 = csrf_of(r)
chk("⑪ 미리보기(미국 IP, 한국만): «허용되지 않습니다»·내 IP 표시·적용 폼 없음·거부 사유", r["status"] == 200 and "허용되지 않습니다" in r["body"] and US_IP in r["body"] and "적용할 수 없습니다" in r["body"] and "set" not in forms(r["body"]) and has_limit(r["body"]))
r = post("/geo/plan", CK, ipw=KR_IP, csrf=T, mode="kr"); T2 = csrf_of(r)
chk("⑪ 미리보기(한국 IP): «허용됩니다»·내 IP 표시·적용 폼(인증 코드 칸)", r["status"] == 200 and "새 설정에서 허용됩니다" in r["body"] and KR_IP in r["body"] and "set" in forms(r["body"]) and 'name="code"' in r["body"] and "한국만" in r["body"])
r2 = post("/geo/plan", CK, ipw=US_IP, csrf=T, mode="kr+", countries="us, jp"); chk("⑪ 미리보기: 국가 입력 정규화(공백·소문자)·허용 판정", "새 설정에서 허용됩니다" in r2["body"] and "JP,KR,US" in r2["body"])
rz = post("/geo/plan", CK, ipw=US_IP, csrf=T, mode="kr+", countries="ZZ"); chk("⑪ 모르는 국가코드 → 오류 표시(CLI 사유)·400", rz["status"] == 400 and "ZZ" in rz["body"])
put_state(data=False); r = post("/geo/plan", CK, ipw=KR_IP, csrf=T, mode="kr"); chk("⑪ 목록 없음: 판정 불가 안내·갱신 먼저·적용 폼 없음", "판정하지 못했습니다" in r["body"] and "갱신" in r["body"] and "set" not in forms(r["body"]))
put_state(); clear_logs()
# 적용: 한국 IP 로 kr
rr = post("/geo/set", CK, ipw=KR_IP, csrf=T2, mode="kr", code="12345"); chk("⑪ 코드 형식 오류 → 400·set 미실행", rr["status"] == 400 and not runs())
rr = post("/geo/set", CK, ipw=KR_IP, csrf=T2, mode="kr", code="%06d" % ((int(C.totp_code(SECRET, time.time())) + 1) % 10**6)); chk("⑪ 코드가 틀리면 401·set 미실행", rr["status"] == 401 and not runs())
s0 = su_n(); rr = post("/geo/set", CK, ipw=US_IP, csrf=T2, mode="kr", code=code_now())
chk("⑪ 적용 직전 재확인: 접속 IP 가 불허면 409·set 미실행·접속 IP 안내", rr["status"] == 409 and "허용되지 않아" in rr["body"] and US_IP in rr["body"] and not runs() and json.load(open(STATE))["mode"] == "world")
s1 = su_n(); rr = post("/geo/set", CK, ipw=KR_IP, csrf=T2, mode="kr", code=code_now())
chk("⑪ 적용 성공(한국 IP)·«접속 지역을 바꿨습니다»·고정 argv·모드 반영", rr["status"] == 200 and "접속 지역을 바꿨습니다" in rr["body"] and runs() == ["set web kr"] and "한국만" in rr["body"] and has_limit(rr["body"]) and json.load(open(STATE))["mode"] == "kr")
chk("⑪ 사전 검사 거부(geo_self_blocked)가 감사에 남음(코드 미소비는 ⑦ 에서 도우미 직접 호출로 확인)", any(l["event"] == "op" and l["op"] == "geo.set" and l.get("reason") == "geo_self_blocked" for l in audit_lines()))
# 예외 목록·사이트 예외
gg = http("GET", "/geo", {"Cookie": CK}); T3 = csrf_of(gg)
rr = post("/geo/list", CK, csrf=T3, act="allow", value="203.0.113.0/24", code=code_now()); chk("⑪ 예외 IP 추가 → 성공·목록에 표시", rr["status"] == 200 and "예외 목록을 바꿨습니다" in rr["body"] and "203.0.113.0/24" in rr["body"] and "allow 203.0.113.0/24" in runs())
rr = post("/geo/list", CK, csrf=T3, act="exempt", value="site1", code=code_now()); chk("⑪ 사이트 예외 추가 → 사이트 이름만 표시", rr["status"] == 200 and "site1" in rr["body"] and "exempt site1" in runs())
rr = post("/geo/list", CK, csrf=T3, act="unexempt", value="site1", code=code_now()); chk("⑪ 사이트 예외 해제", rr["status"] == 200 and "unexempt site1" in runs())
rr = post("/geo/list", CK, csrf=T3, act="unallow", value="198.51.100.0/24", code=code_now()); chk("⑪ 없는 예외 제거 → 400(rejected)·사유 표시", rr["status"] == 400 and "예외 목록에 없습니다" in rr["body"])
# 갱신 job
hold(True); rr = post("/geo/refresh", CK, csrf=T3, code=code_now()); loc = rr["h"].get("location", ""); time.sleep(0.4)
chk("⑪ 갱신 → /jobs/<id> 이동", rr["status"] == 303 and re.fullmatch(r"/jobs/[A-Za-z0-9_-]{22}", loc) is not None)
pg = http("GET", loc, {"Cookie": CK}); chk("⑪ 진행 화면: 제목·터미널 로그·자동 갱신 표식·접속 지역 화면 링크", pg["status"] == 200 and "접속 지역 대역 목록 갱신 진행 중" in pg["body"] and 'data-job="/jobs/' in pg["body"] and 'class="term"' in pg["body"] and 'href="/geo"' in pg["body"])
gg = http("GET", "/geo", {"Cookie": CK}); chk("⑪ 진행 중에는 변경 폼 모두 숨김·진행 안내·한계 문구 유지", forms(gg["body"]) == set() and "대역 목록 갱신이 진행 중" in gg["body"] and f'href="{loc}"' in gg["body"] and has_limit(gg["body"]))
rr = post("/geo/refresh", CK, csrf=T3, code=code_now()); chk("⑪ 진행 중 억지 갱신 → 409·진행 중 안내", rr["status"] == 409 and "진행 중인 접속 지역 작업" in rr["body"])
hold(False); wait_job(sid, loc.rsplit("/", 1)[1]); pg = http("GET", loc, {"Cookie": CK}); chk("⑪ 완료 화면", "접속 지역 대역 목록 갱신 완료" in pg["body"] and "갱신했습니다" in pg["body"])
put_state(mode="kr", data=True); T4 = csrf_of(http("GET", "/geo", {"Cookie": CK}))
# 도구가 없으면
os.rename(GEO, GEO + ".x"); gm = http("GET", "/geo", {"Cookie": CK}); os.rename(GEO + ".x", GEO)
chk("⑪ 도구가 없으면: 읽지 못함 안내·변경 폼 숨김·한계 문구 유지", gm["status"] == 200 and "읽지 못했습니다" in gm["body"] and forms(gm["body"]) == set() and has_limit(gm["body"]))
# JS 문법
if shutil.which("node"):
    js = http("GET", "/static/admin.js")["body"]; pth = os.path.join(TMP, "admin.js"); open(pth, "w", encoding="utf-8").write(js)
    chk("⑪ admin.js 문법(node --check)", subprocess.run(["node", "--check", pth], capture_output=True).returncode == 0)
else: print("건너뜀: node 없음 → JS 문법 시험")

time.sleep(0.3)
for p in (wp, hp):
    p.terminate()
    try: p.wait(5)
    except subprocess.TimeoutExpired: p.kill()
blob = b"".join(open(f, "rb").read() for f in (SOCK + ".out", SOCK + ".err", wout.name, werr.name, AUDIT))
chk("⑫ 도우미·웹 로그·감사에 비밀번호·TOTP 비밀·세션 ID 0건", PW.encode() not in blob and SECRET.encode() not in blob and sid.encode() not in blob and CK.split("=", 1)[1].encode() not in blob)
chk("⑫ 감사에 접속 IP 외 환경값(SSH_CONNECTION) 0건", b"SSH_CONNECTION" not in blob)
shutil.rmtree(TMP, ignore_errors=True)
print("통과 %d · 실패 %d" % (P, F)); sys.exit(1 if F else 0)
