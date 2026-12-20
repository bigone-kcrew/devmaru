#!/usr/bin/env python3
"""서버 전체(B, SSH 포함) 접속 지역 웹 지원 시험(design/geo-access.md §5·§6). 실행: python3 -I kit/tests/admin_geo_server_web_test.py  (표준 라이브러리만, /tmp 아래만 쓴다)
가짜 <pfx>-geo CLI(설정·확정 대기 상태를 파일에 두고 status·plan server·set server·confirm server·rollback server 를 흉내)를 실제 도우미가 실행하고, 실제 웹 프로세스에 HTTP 를 보낸다.
가짜 CLI 의 출력 형식은 실제 CLI 코드(@@PFX@@-geo 의 srv_status·srv_plan·srv_set·srv_confirm·srv_rollback)에서 읽은 키를 따랐다 — 실제 서버 출력과의 일치는 VM 에서 확인해야 한다.
실제 nft·systemd·네트워크는 쓰지 않는다. PAM 은 가짜 모듈."""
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

TMP = tempfile.mkdtemp(prefix="tst-geosrv-"); os.chmod(TMP, 0o755)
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
RUNLOG, READLOG = flag("run.log"), flag("read.log")      # 변경 명령 / 읽기(status·plan) 명령 — «명령 | SSH_CONNECTION»
STATE, PEND = flag("state.json"), flag("srv-pending.json")      # PEND: 실제 CLI 의 geo-server/pending.json 흉내({"mode","extra","deadline"}) — 도우미가 deadline 을 읽는다
def put_state(**k):
    d = {"smode": "world", "sextra": [], "allow": [], "data": True, "stale": False, "admin": True, "sbusy": False, "amode": "world"}; d.update(k); open(STATE, "w").write(json.dumps(d))
def get_state(): return json.load(open(STATE))
def drop_pend():
    if os.path.exists(PEND): os.remove(PEND)
put_state()

GEO = os.path.join(TMP, "tst-geo")
open(GEO, "w").write('''#!@PY@
import json, os, sys, time
CD, STATE, PEND = @CD@, @STATE@, @PEND@
args = sys.argv[1:]; js = "--json" in args; args = [a for a in args if a != "--json"]
st = json.load(open(STATE)); cmd = args[0] if args else ""
ISO = {"KR", "JP", "US", "CN", "DE"}; PFX = {"KR": "211.", "JP": "202.", "US": "8.8."}
def log(f, extra=""): open(os.path.join(CD, f), "a").write(" ".join(args) + " | " + extra + "\\n")
def out(d, rc=0): print(json.dumps(d, ensure_ascii=False)); sys.exit(rc)
def sets(mode, extra): return set() if mode == "world" else set(extra) | {"KR"}
def allowed(ip, mode, extra):
    if mode == "world" or ip.startswith(("10.", "127.", "192.168.")) or ip in st["allow"]: return True
    return any(ip.startswith(PFX[c]) for c in sets(mode, extra) if c in PFX)
def save(): json.dump(st, open(STATE, "w"))
pend = json.load(open(PEND)) if os.path.exists(PEND) else None
timer = pend is not None and not os.path.exists(os.path.join(CD, "notimer"))
if cmd == "status":
    log("read.log", os.environ.get("SSH_CONNECTION", "")); n = {"KR": [3, 1], "JP": [2, 1], "US": [5, 2]}
    sm = st["smode"]; cs = sorted(sets(sm, st["sextra"]))
    srv = {"mode": sm, "countries": cs, "table_exists": sm != "world" or pend is not None, "nft_file_exists": sm != "world", "pending_file_exists": pend is not None, "unit_enabled": sm != "world",
           "pending": pend is not None, "timer_pending": timer, "ssh_port_conflict": st["sbusy"], "protected_ports": None, "elements": None, "in_sync": None, "server_allow_pending": None}
    if sm != "world" or pend:
        srv.update(protected_ports={"input": [22], "forward": [80, 443], "docker_read": True}, elements=len(cs) * 7 + 3)
        if sm != "world" and not pend: srv.update(in_sync=True, server_allow_pending=bool(os.path.exists(os.path.join(CD, "allowpend"))))
    probs = ["서버 전체 적용이 확정 대기 중입니다 — 새 접속을 확인한 뒤 sudo tst-geo confirm server"] if pend and timer else []
    out({"server": srv, "mode": st["amode"], "countries": [], "allow_cidrs": st["allow"], "exempt_sites": [],
         "data": {"present": st["data"], "updated": "2026-11-29T00:00:00+0900" if st["data"] else None, "age_days": 40 if st["stale"] else 1, "stale": st["stale"], "total": 123 if st["data"] else 0,
                  "countries": {}}, "snippet": {"exists": True, "in_sync": True}, "sites_without_import": [], "proxy_warning": False, "problems": probs + ["대역 목록이 오래되었습니다"] * st["stale"], "ok": not probs})
def parse_mode(a):
    if len(a) < 2 or a[0] != "server" or a[1] not in ("world", "kr", "kr+"): out({"ok": False, "error": "모드는 world · kr · kr+ 중 하나입니다"}, 2)
    mode, rest, extra = a[1], a[2:], []
    if rest:
        if len(rest) != 2 or rest[0] != "--countries" or mode != "kr+": out({"ok": False, "error": "알 수 없는 인자입니다"}, 2)
        cs = rest[1].split(",")
        for c in cs:
            if c not in ISO: out({"ok": False, "error": "알 수 없는 국가코드: " + c}, 2)
        extra = [c for c in cs if c != "KR"]
    if mode == "kr+" and not extra: out({"ok": False, "error": "kr+ 는 한국 외 국가를 하나 이상 지정해야 합니다"}, 2)
    return mode, extra
def opts():
    a = [x for x in args]; tmo, co = 120, False
    if "--console-ok" in a: co = True; a.remove("--console-ok")
    if "--timeout" in a: i = a.index("--timeout"); tmo = int(a[i + 1]); del a[i:i + 2]
    return a, tmo, co
def srv_eval(mode, extra, co):
    errs, ip = [], (os.environ.get("SSH_CONNECTION", "").split() or [None])[0]; ok = None
    if pend is not None: errs.append("확정 대기 중인 적용이 있습니다 — confirm server 또는 rollback server 를 먼저 실행하세요")
    if mode == "world": return errs, ip, None
    if st["sbusy"]: errs.append("ssh-port 변경이 진행 중입니다(진행 중인 변경이 있음) — 끝난 뒤 다시 실행하세요")
    if not st["admin"] and not co: errs.append("ADMIN_CIDRS 가 비어 있습니다(루프백·사설망뿐) — site.env 에 외부 관리자 대역을 넣거나, 콘솔 접근을 확보했다면 --console-ok 로 명시하세요")
    if not ip: errs.append("현재 접속 IP 를 알 수 없어(SSH_CONNECTION·who 모두 없음) 안전 여부를 판정 불가 — 거부합니다")
    if not st["data"]: errs.append("국가 대역 목록이 없습니다(sudo tst-geo refresh)"); return errs, ip, None
    if ip:
        ok = allowed(ip, mode, extra)
        if not ok: errs.append("현재 접속 IP %s 가 새 허용 집합에 없어 거부합니다 — 적용하면 이 접속이 끊깁니다" % ip)
    return errs, ip, ok
def widening(mode, extra): return st["smode"] != "world" and mode != "world" and sets(st["smode"], st["sextra"]) <= sets(mode, extra)
if cmd in ("plan", "set") and len(args) > 1 and args[1] == "server":
    a, tmo, co = opts(); mode, extra = parse_mode(a[1:]); errs, ip, ok = srv_eval(mode, extra, co)
    narrowing = mode != "world" and not widening(mode, extra)
    if cmd == "plan":
        log("read.log", os.environ.get("SSH_CONNECTION", ""))
        out({"ok": not errs, "plan": True, "from": st["smode"], "to": mode, "countries": sorted(sets(mode, extra)), "narrowing": narrowing, "timeout": tmo, "client_ip": ip, "client_allowed": ok,
             "list_missing": mode != "world" and not st["data"], "errors": errs, "blocked_ports": {"input": [22], "forward": [80, 443]} if mode != "world" else {"input": [], "forward": []},
             "docker_read": True, "elements": 20 if mode != "world" else None}, 0 if not errs else 2)
    log("run.log", os.environ.get("SSH_CONNECTION", ""))
    if os.path.exists(os.path.join(CD, "fail")): out({"ok": False, "error": "nft 적재 실패 — 이전 상태로 되돌렸습니다"}, 1)
    if errs: out({"ok": False, "error": "; ".join(errs)}, 2)
    if mode == "world": st["smode"], st["sextra"] = "world", []; save(); out({"ok": True, "message": "서버 전체 접속 지역 제한을 해제했습니다"})
    if not narrowing: st["smode"], st["sextra"] = mode, extra; save(); out({"ok": True, "message": "서버 전체 접속 지역을 %s 로 반영했습니다(즉시 반영, 확정 불필요)" % mode})
    json.dump({"mode": mode, "extra": extra, "deadline": time.time() + tmo}, open(PEND, "w"))
    msg = "적용했습니다(서버 전체 %s). 이 접속과 별개로 새 SSH 접속이 되는지 확인한 뒤 %d초 안에: sudo tst-geo confirm server" % (mode, tmo)
    out({"ok": True, "pending": True, "timeout": tmo, "message": msg})
if cmd in ("confirm", "rollback") and args[1:2] == ["server"]:
    log("run.log", os.environ.get("SSH_CONNECTION", ""))
    if os.path.exists(os.path.join(CD, "fail")): out({"ok": False, "error": "실패(시험용)"}, 1)
    if cmd == "confirm":
        if pend is None: out({"ok": False, "error": "확정할 적용이 없습니다(시간이 지나 자동으로 되돌렸을 수 있습니다 — status 확인)"}, 1)
        if not timer: out({"ok": False, "error": "롤백 타이머가 없습니다 — rollback server 로 정리한 뒤 다시 적용하세요"}, 1)
        st["smode"], st["sextra"] = pend["mode"], pend["extra"]; save(); os.remove(PEND); out({"ok": True, "message": "확정했습니다"})
    if pend is not None: os.remove(PEND); out({"ok": True, "message": "직전 확정 상태로 되돌렸습니다"})
    st["smode"], st["sextra"] = "world", []; save(); out({"ok": True, "message": "서버 전체 제한을 해제했습니다(표 삭제·부팅 유닛 비활성)"})
sys.exit(2)
'''.replace("@PY@", sys.executable).replace("@CD@", repr(CD)).replace("@STATE@", repr(STATE)).replace("@PEND@", repr(PEND))); os.chmod(GEO, 0o755)

def start_helper(sock, extra=()):
    a = ["--socket", sock, "--allow-uid", str(UID), "--admin-user", "admin1", "--audit-log", AUDIT, "--totp-file", TOTP_FILE, "--libexec", LIB, "--geo", GEO, "--geo-server-state", PEND,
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
def lines(path):
    try: return open(path, encoding="utf-8").read().splitlines()
    except OSError: return []
def clear_logs():
    for f in (RUNLOG, READLOG):
        if os.path.exists(f): os.remove(f)
def runs(): return [l.split(" | ")[0] for l in lines(RUNLOG)]
def audit_lines(): return [json.loads(l) for l in open(AUDIT).read().splitlines()]
KR_IP, US_IP, JP_IP = "211.1.1.1", "8.8.8.8", "202.1.1.1"
def reset(**k): drop_pend(); put_state(**k); clear_logs()

MUT = {"geo.server.set": {"mode": "kr", "ssh_ip": KR_IP, "confirm": "서버 전체 제한"}, "geo.server.confirm": {"ssh_ok": "1"}, "geo.server.rollback": {}}
READS = {"geo.server.status": {}, "geo.server.plan": {"mode": "kr", "same_ip": "1"}}
ALL = {**MUT, **READS, "geo.server.cancel": {}}
# ① 세션 없이
chk("① 세션 없이 모든 geo.server.* op → no_session", all(err(req(o, None, a)) == "no_session" and err(req(o, "A" * 43, a)) == "no_session" for o, a in ALL.items()))
chk("① 도구는 하나도 실행되지 않음", not lines(RUNLOG) and not lines(READLOG))
sid = login()
M = importlib.machinery.SourceFileLoader("helper_mod", HELPER).load_module()
# ② 표
chk("② step-up: status·plan·cancel 아니오 / set·confirm·rollback 예 + 사전 검사", not any(M.OPS[o].stepup for o in list(READS) + ["geo.server.cancel"]) and all(M.OPS[o].stepup and M.OPS[o].check for o in MUT) and M.OPS["geo.server.cancel"].check)
chk("② geo.server.set 만 접속 IP 가 필요한 검사(ctx_check)", M.OPS["geo.server.set"].ctx_check and not any(M.OPS[o].ctx_check for o in ALL if o != "geo.server.set"))
chk("② op 이름에 하이픈 없음(OP_RE)", all(M.OP_RE.fullmatch(o) for o in ALL))
chk("② 허용 인자 스키마에 console 류 키가 없음(--console-ok 는 웹 불가)", all("console" not in k for o in ALL for k in M.OPS[o].args) and set(M.OPS["geo.server.set"].args) == {"mode", "countries", "timeout", "ssh_ip", "same_ip", "confirm"})
# ③ 인자 검증·주입
reset(); su(sid)
bad = [{"mode": m} for m in ["", "KR", "kr ", "kr;id", "world\n", "--console-ok", "kr$(id)"]] + [{"mode": "kr+", "countries": c} for c in ["jp", "JP,", "JP;id", "JP,--console-ok", "-JP", ",".join(["JP"] * 41)]]
bad += [{"mode": "kr", "timeout": t} for t in ["29", "901", "abc", "1e2", "-30", "30 ", "030x", "0300", ""]]
bad += [{"mode": "kr", "ssh_ip": v} for v in ["", "a", "999.1.1.1", "1.2.3.4 --console-ok", "--console-ok", "1.2.3.4;id", "1.2.3.4/24", "::g", "1.2.3.4\n", "$(id)", "1" * 60, "fe80::1%eth0"]]
bad += [{"mode": "kr", "same_ip": v} for v in ["0", "yes", "", "1 "]] + [{"mode": "kr", "ssh_ip": "1.2.3.4", "same_ip": "1"}, {"mode": "kr+"}, {"mode": "kr", "countries": "JP"}, {"mode": "kr", "console_ok": "1"},
        {"mode": "kr", "extra": "--console-ok"}, {"mode": "kr", "args": ["--console-ok"]}, {"mode": 1}, {}]
rr = [req(o, sid, a) for a in bad for o in ("geo.server.plan", "geo.server.set")]
chk("③ 형식 밖 모드·국가·timeout·SSH IP·플래그 주입 전부 bad_request(plan·set)", all(err(r) == "bad_request" for r in rr))
chk("③ confirm op: ssh_ok 누락·다른 값·추가 키 → bad_request", all(err(req("geo.server.confirm", sid, a)) == "bad_request" for a in ({}, {"ssh_ok": "0"}, {"ssh_ok": "true"}, {"ssh_ok": "1", "x": "1"}, {"ssh_ok": "1", "console_ok": "1"})))
chk("③ 인자 없는 op(status·cancel·rollback)에 인자 → bad_request", all(err(req(o, sid, {"x": "1"})) == "bad_request" for o in ("geo.server.status", "geo.server.cancel", "geo.server.rollback")))
chk("③ 거부된 요청으로 도구 실행 0·코드 미소비", not lines(RUNLOG) and not lines(READLOG) and left(sid) > 0)
# ④ 상태
reset(smode="kr+", sextra=["JP"]); r = req("geo.server.status", sid); d = r.get("result") or {}
chk("④ status: 모드·국가·nft 표·보호 포트·원소 수·확정 대기 없음·ssh_port_conflict·server_allow_pending", r["ok"] and d["mode"] == "kr+" and d["countries"] == ["JP", "KR"] and d["table_exists"] is True and d["pending"] is False
    and d["protected_ports"] == {"input": [22], "forward": [80, 443], "docker_read": True} and d["elements"] == 17 and d["ssh_port_conflict"] is False and d["server_allow_pending"] is False and d["in_sync"] is True and d["deadline"] is None and d["remaining"] is None)
open(flag("allowpend"), "w").close(); d = req("geo.server.status", sid)["result"]; os.remove(flag("allowpend")); chk("④ server_allow_pending 전달", d["server_allow_pending"] is True)
reset(sbusy=True); d = req("geo.server.status", sid)["result"]; chk("④ ssh_port_conflict 전달", d["ssh_port_conflict"] is True)
reset(); d = req("geo.server.status", sid)["result"]; chk("④ world: 표 없음·보호 포트 없음", d["mode"] == "world" and d["table_exists"] is False and d["protected_ports"] is None and d["pending"] is False)
# ⑤ plan: 두 IP
def PL(bip, **a): return req("geo.server.plan", sid, a, bip)["result"]
reset(); d = PL(KR_IP, mode="kr", ssh_ip=KR_IP)
chk("⑤ 둘 다 한국: 허용·좁힘·차단 없음·막히는 포트·확정 제한 기본 300", d["blocked"] is None and d["narrowing"] is True and d["timeout"] == 300 and [i["allowed"] for i in d["ips"]] == [True, True] and [i["role"] for i in d["ips"]] == ["browser", "ssh"]
    and d["blocked_ports"] == {"input": [22], "forward": [80, 443]} and d["from"] == "world" and d["to"] == "kr" and d["countries"] == ["KR"])
chk("⑤ 각 IP 가 CLI 에 SSH_CONNECTION 으로 따로 전달됨(브라우저 IP·SSH IP)", [l.split(" | ")[1].split()[0] for l in lines(READLOG) if l.startswith("plan server kr")][-1:] == [KR_IP] and
    any(l.startswith("plan server kr") for l in lines(READLOG)))
clear_logs(); d = PL(KR_IP, mode="kr", ssh_ip=US_IP)
chk("⑤ 브라우저 허용·SSH IP 불허 → geo_self_blocked·IP 별 판정", d["blocked"] == "geo_self_blocked" and [i["allowed"] for i in d["ips"]] == [True, False] and d["ips"][1]["ip"] == US_IP)
chk("⑤ 두 IP 를 각각 평가(plan 2회: 브라우저 IP 와 SSH IP)", [l.split(" | ")[1].split()[0] for l in lines(READLOG) if l.startswith("plan server")] == [KR_IP, US_IP])
d = PL(US_IP, mode="kr", ssh_ip=KR_IP); chk("⑤ 브라우저 불허·SSH IP 허용(반대) → geo_self_blocked", d["blocked"] == "geo_self_blocked" and [i["allowed"] for i in d["ips"]] == [False, True])
d = PL(KR_IP, mode="kr", same_ip="1"); chk("⑤ SSH IP 비움 + «같다고 확인함» → SSH IP = 브라우저 IP·통과", d["blocked"] is None and d["ips"][1] == {"role": "ssh", "ip": KR_IP, "allowed": True})
d = PL(US_IP, mode="kr", same_ip="1"); chk("⑤ same_ip 인데 브라우저 IP 불허 → 둘 다 불허·geo_self_blocked", d["blocked"] == "geo_self_blocked" and [i["allowed"] for i in d["ips"]] == [False, False])
d = PL(KR_IP, mode="kr"); chk("⑤ SSH IP 미입력 + 확인 체크 없음 → geo_self_blocked(ssh_ip_missing)", d["blocked"] == "geo_self_blocked" and d["ssh_ip_missing"] is True)
d = PL("10.9.9.9", mode="kr", ssh_ip="192.168.1.5"); chk("⑤ 사설망 IP 둘 다 → 허용", d["blocked"] is None)
d = PL(KR_IP, mode="kr", ssh_ip="2001:db8::1"); chk("⑤ SSH IP 가 IPv6(허용 집합 밖) → 불허 판정", d["blocked"] == "geo_self_blocked" and d["ips"][1]["ip"] == "2001:db8::1" and d["ips"][1]["allowed"] is False)
d = PL(KR_IP, mode="kr+", countries="US", ssh_ip=US_IP); chk("⑤ kr+US: 한국 IP·미국 SSH IP 모두 허용", d["blocked"] is None and d["countries"] == ["KR", "US"])
d = PL(US_IP, mode="world"); chk("⑤ world 로: IP 검사 없음·좁힘 아님·차단 없음", d["blocked"] is None and d["narrowing"] is False and [i["role"] for i in d["ips"]] == ["browser"])
r = req("geo.server.plan", sid, {"mode": "kr+", "countries": "ZZ", "same_ip": "1"}, KR_IP); chk("⑤ 모르는 국가코드 → rejected(CLI 검증)·사유", err(r) == "rejected" and "ZZ" in r["detail"])
d = PL(KR_IP, timeout="600", mode="kr", same_ip="1"); chk("⑤ timeout 전달(600)", d["timeout"] == 600)
reset(admin=False); d = PL(KR_IP, mode="kr", same_ip="1"); chk("⑤ ADMIN_CIDRS 비어 있음 → geo_cli_only(웹에서 서버 전체 제한 불가)", d["blocked"] == "geo_cli_only" and any("ADMIN_CIDRS" in e for e in d["errors"]))
chk("⑤ ADMIN_CIDRS 가 비어 있어도 world(해제)는 막지 않음", PL(KR_IP, mode="world")["blocked"] is None)
reset(data=False); d = PL(KR_IP, mode="kr", same_ip="1"); chk("⑤ 대역 목록 없음 → geo_no_data·CLI plan 미호출", d["blocked"] == "geo_no_data" and not [l for l in lines(READLOG) if l.startswith("plan")])
reset(stale=True); chk("⑤ 대역 목록 낡음 → geo_stale", PL(KR_IP, mode="kr", same_ip="1")["blocked"] == "geo_stale")
reset(sbusy=True); chk("⑤ ssh-port 진행 중 → busy_ssh(plan 화면용)", PL(KR_IP, mode="kr", same_ip="1")["blocked"] == "busy_ssh")
reset(); chk("⑤ 미리보기는 아무것도 바꾸지 않음(변경 도구 0·상태·대기 파일 불변)", not lines(RUNLOG) and get_state()["smode"] == "world" and not os.path.exists(PEND))
# ⑥ set 게이트: 거부 → 코드 미소비·set 미실행
def S(bip, **a): return req("geo.server.set", sid, a, bip)
OKA = {"mode": "kr", "ssh_ip": KR_IP, "confirm": "서버 전체 제한"}
def gated(name, r, code, **cond):
    chk("⑥ " + name + " → %s·코드 미소비·set 미실행" % code, err(r) == code and left(sid) > 0 and not runs() and all(r.get(k) == v for k, v in cond.items()))
reset(); su(sid)
gated("브라우저 허용·SSH IP 불허", S(KR_IP, **dict(OKA, ssh_ip=US_IP)), "geo_self_blocked", ssh_ip_missing=False)
r = S(KR_IP, **dict(OKA, ssh_ip=US_IP)); chk("⑥ 거부 응답에 IP 별 판정 포함", [i["allowed"] for i in r["ips"]] == [True, False] and r["client_ip"] == KR_IP)
gated("브라우저 불허·SSH IP 허용", S(US_IP, **OKA), "geo_self_blocked")
gated("SSH IP 미입력·체크 없음", S(KR_IP, mode="kr", confirm="서버 전체 제한"), "geo_self_blocked", ssh_ip_missing=True)
gated("확인 문구 없음", S(KR_IP, mode="kr", ssh_ip=KR_IP), "geo_confirm")
gated("확인 문구 틀림", S(KR_IP, **dict(OKA, confirm="서버 전체")), "geo_confirm")
reset(data=False); su(sid); gated("대역 목록 없음", S(KR_IP, **OKA), "geo_no_data")
reset(stale=True); su(sid); gated("대역 목록 낡음", S(KR_IP, **OKA), "geo_stale")
reset(admin=False); su(sid); gated("ADMIN_CIDRS 비어 있음(CLI 전용)", S(KR_IP, **OKA), "geo_cli_only")
reset(sbusy=True); su(sid); r = S(KR_IP, **OKA); gated("ssh-port 진행 중", r, "busy", why="ssh")
reset(); su(sid); r = S(KR_IP, mode="kr+", countries="ZZ", ssh_ip=KR_IP); gated("모르는 국가코드", r, "rejected")
open(PEND, "w").write(json.dumps({"mode": "kr", "extra": [], "deadline": time.time() + 200})); su(sid); gated("확정 대기 중복", S(KR_IP, **OKA), "geo_pending")
gated("확정 대기 중에는 world 도 거부", S(KR_IP, mode="world"), "geo_pending")
gated("확정 대기 중 plan 은 blocked 표시(예외 아님)", {"error": PL(KR_IP, mode="kr", same_ip="1")["blocked"]}, "geo_pending")
reset(); su(sid)
hold_j = req("geo.refresh", sid)   # 진행 중 geo 작업(대역 목록 갱신) — 가짜 CLI 는 refresh 를 모르므로 바로 실패하지만 job 시작은 한다
if hold_j.get("ok"): time.sleep(0.5)
# ⑦ set 성공: 좁히는 방향 → 확정 대기
reset(); su(sid); r = S(KR_IP, **OKA); d = r.get("result") or {}
chk("⑦ 좁힘 set → 고정 argv(--timeout 300 포함)·pending·제한 시간·deadline·남은 시간", r["ok"] and runs() == ["set server kr --timeout 300"] and d["pending"] is True and d["timeout"] == 300 and d["remaining"] is not None and 280 <= d["remaining"] <= 300
    and d["deadline"] > time.time() and "새 SSH 접속" in d["message"])
chk("⑦ 적용 뒤 step-up 은 소비됨", left(sid) == 0 and get_state()["smode"] == "world" and os.path.exists(PEND))
chk("⑦ CLI 에 전달된 접속 IP = 브라우저 IP", lines(RUNLOG)[0].split(" | ")[1].split()[0] == KR_IP and "--console-ok" not in " ".join(lines(RUNLOG)))
st_ = req("geo.server.status", sid)["result"]; chk("⑦ status: 확정 대기·타이머·deadline·남은 시간", st_["pending"] is True and st_["timer_pending"] is True and 280 <= st_["remaining"] <= 300 and st_["deadline"] == int(json.load(open(PEND))["deadline"]) and any("확정 대기" in p for p in st_["problems"]))
json.dump({"mode": "kr", "extra": [], "deadline": time.time() - 5}, open(PEND, "w")); chk("⑦ 기한이 지나면 남은 시간 0", req("geo.server.status", sid)["result"]["remaining"] == 0)
json.dump({"mode": "kr", "extra": [], "deadline": time.time() + 250}, open(PEND, "w"))
su(sid); n_ = len(runs()); gated_n = [S(KR_IP, **OKA), S(KR_IP, mode="kr+", countries="JP", ssh_ip=KR_IP, confirm="서버 전체 제한"), S(KR_IP, mode="world")]
chk("⑦ 확정 대기 중 다른 set(좁힘·넓힘·world) → geo_pending·코드 미소비·도구 추가 실행 0", all(err(x) == "geo_pending" for x in gated_n) and left(sid) > 0 and len(runs()) == n_)
chk("⑦ 확정 대기 중 sshport 와 겹치는 plan 도 blocked=geo_pending", PL(KR_IP, mode="kr", same_ip="1")["blocked"] == "geo_pending")
# ⑧ confirm
sid = login(); n_ = len(runs()); r = req("geo.server.confirm", sid, {"ssh_ok": "1"}); chk("⑧ step-up 없이 confirm → stepup_required·도구 0", err(r) == "stepup_required" and len(runs()) == n_)
r = req("geo.server.confirm", sid, {}); chk("⑧ 체크(ssh_ok) 없이 confirm → bad_request", err(r) == "bad_request" and len(runs()) == n_)
su(sid); r = req("geo.server.confirm", sid, {"ssh_ok": "1"}); chk("⑧ step-up + 체크 → 확정(argv confirm server)·모드 반영·대기 파일 없음", r["ok"] and runs()[-1] == "confirm server" and get_state()["smode"] == "kr" and not os.path.exists(PEND))
chk("⑧ 확정 뒤 step-up 소비", left(sid) == 0)
su(sid); r = req("geo.server.confirm", sid, {"ssh_ok": "1"}); chk("⑧ 대기가 없을 때 confirm → wrong_state·코드 미소비", err(r) == "wrong_state" and left(sid) > 0)
reset(smode="kr"); json.dump({"mode": "world", "extra": [], "deadline": time.time() + 99}, open(PEND, "w")); open(flag("notimer"), "w").close(); su(sid)
r = req("geo.server.confirm", sid, {"ssh_ok": "1"}); chk("⑧ 롤백 타이머가 없으면 confirm 불가 → wrong_state·코드 미소비", err(r) == "wrong_state" and left(sid) > 0 and not runs())
os.remove(flag("notimer"))
# ⑨ cancel(대기 중 되돌리기: step-up 없음) · rollback(확정된 제한 풀기: step-up)
reset(smode="kr+", sextra=["JP"]); reset_step(); req("login", None, {"user": "admin1", "password": PW, "code": "000000"})  # 잘못된 로그인은 영향 없음(실패 카운트)
sid2 = login(); r = req("geo.server.set", sid2, {"mode": "kr", "ssh_ip": KR_IP, "confirm": "서버 전체 제한"}, KR_IP)
chk("⑨ 준비: kr+JP → kr 좁힘은 step-up 없이는 안 됨", err(r) == "stepup_required" and not os.path.exists(PEND))
su(sid2); r = req("geo.server.set", sid2, {"mode": "kr", "ssh_ip": KR_IP, "confirm": "서버 전체 제한", "timeout": "120"}, KR_IP)
chk("⑨ 준비: 좁힘 → 확정 대기·timeout 120 전달", r["ok"] and r["result"]["pending"] is True and r["result"]["timeout"] == 120 and runs() == ["set server kr --timeout 120"] and os.path.exists(PEND))
reset_step(); chk("⑨ 대기 중 step-up 없는 상태", left(sid2) == 0)
r = req("geo.server.cancel", sid2); chk("⑨ 대기 중 cancel 은 step-up 없이 됨(로그인만)·직전 상태로·argv rollback server", r["ok"] and runs()[-1] == "rollback server" and not os.path.exists(PEND) and get_state()["smode"] == "kr+" and "되돌렸습니다" in r["result"]["message"])
r = req("geo.server.cancel", sid2); chk("⑨ 대기가 없을 때 cancel → wrong_state·도구 추가 실행 0", err(r) == "wrong_state" and runs()[-1] == "rollback server" and len(runs()) == 2)
chk("⑨ cancel 은 세션이 없으면 거부", err(req("geo.server.cancel", None)) == "no_session")
reset(smode="kr"); su(sid2); json.dump({"mode": "kr", "extra": [], "deadline": time.time() + 99}, open(PEND, "w"))
r = req("geo.server.rollback", sid2); chk("⑨ 대기 중에 확정된 제한 풀기(rollback) 호출 → wrong_state(대기 중에는 cancel)·코드 미소비", err(r) == "wrong_state" and left(sid2) > 0 and not runs())
drop_pend(); sid2 = login(); r = req("geo.server.rollback", sid2); chk("⑨ 확정된 제한 풀기는 step-up 필요(stepup_required)·도구 0", err(r) == "stepup_required" and not runs())
su(sid2); r = req("geo.server.rollback", sid2); chk("⑨ step-up 뒤 rollback → 제한 해제(world)·argv rollback server", r["ok"] and runs() == ["rollback server"] and get_state()["smode"] == "world" and "해제" in r["result"]["message"])
su(sid2); r = req("geo.server.rollback", sid2); chk("⑨ 풀 제한이 없으면 rollback → wrong_state·코드 미소비", err(r) == "wrong_state" and left(sid2) > 0)
# ⑩ 넓히는 방향·world: 즉시 반영·확정 불필요
reset(smode="kr"); su(sid2); r = req("geo.server.set", sid2, {"mode": "kr+", "countries": "JP"}, KR_IP)
chk("⑩ kr → kr+JP(넓힘): step-up 필요·IP 입력·확인 문구 없이도 통과·즉시 반영(pending 아님)", r["ok"] and r["result"]["pending"] is False and r["result"]["timeout"] is None and get_state()["smode"] == "kr+" and not os.path.exists(PEND) and "확정 불필요" in r["result"]["message"])
su(sid2); r = req("geo.server.set", sid2, {"mode": "world"}, US_IP); chk("⑩ world 로 넓히기: step-up 필요·즉시 반영·pending 아님", r["ok"] and r["result"]["pending"] is False and get_state()["smode"] == "world" and runs()[-1] == "set server world --timeout 300")
reset_step(); chk("⑩ world 로 넓히기도 step-up 없으면 거부", err(req("geo.server.set", sid2, {"mode": "world"}, KR_IP)) == "stepup_required")
reset(); su(sid2); open(flag("fail"), "w").close(); r = req("geo.server.set", sid2, dict(OKA), KR_IP); os.remove(flag("fail"))
chk("⑩ CLI 종료 코드 1 → tool_failed·사유(detail)·대기 파일 없음", err(r) == "tool_failed" and "되돌렸습니다" in r["detail"] and not os.path.exists(PEND))
reset(); su(sid2); n_ = len(runs()); r = req("geo.server.set", sid2, {"mode": "kr", "ssh_ip": KR_IP, "confirm": "서버 전체 제한", "timeout": "30"}, KR_IP)
chk("⑩ timeout 30(하한)도 전달", r["ok"] and runs()[-1] == "set server kr --timeout 30")
drop_pend()
# ⑪ 감사
time.sleep(0.2); au = audit_lines()
chk("⑪ 감사: geo.server.set 성공 기록(args 에 모드·SSH IP·timeout·확인 문구)·IP 는 기록", any(l["event"] == "op" and l["op"] == "geo.server.set" and l["result"] == "ok" and l["args"].get("mode") == "kr" and l["args"].get("ssh_ip") == KR_IP and l["args"].get("timeout") == "120" for l in au))
chk("⑪ 감사: 거부 사유(self_blocked·pending·no_data·stale·cli_only·busy·confirm·rejected)", all(any(l["event"] == "op" and l["op"] == "geo.server.set" and l.get("reason") == c for l in au) for c in ("geo_self_blocked", "geo_pending", "geo_no_data", "geo_stale", "geo_cli_only", "busy", "geo_confirm", "rejected")))
chk("⑪ 감사: confirm·cancel·rollback 기록·거부(wrong_state)", any(l["op"] == "geo.server.confirm" and l["result"] == "ok" for l in au if l["event"] == "op") and any(l["op"] == "geo.server.cancel" and l["result"] == "ok" for l in au if l["event"] == "op")
    and any(l["op"] == "geo.server.rollback" and l["result"] == "ok" for l in au if l["event"] == "op") and any(l["op"] == "geo.server.cancel" and l.get("reason") == "wrong_state" for l in au if l["event"] == "op"))
chk("⑪ 감사: 읽기(status)는 view·키는 허용 목록만", any(l["event"] == "view" and l["op"] == "geo.server.status" for l in au) and all(set(l) <= set(C.AUDIT_KEYS) for l in au))
chk("⑪ 감사·로그에 SSH_CONNECTION·비밀 없음", b"SSH_CONNECTION" not in open(AUDIT, "rb").read() and PW.encode() not in open(AUDIT, "rb").read() and SECRET.encode() not in open(AUDIT, "rb").read())
chk("⑪ 어떤 호출에서도 CLI 에 --console-ok 가 전달되지 않음", "console" not in " ".join(lines(RUNLOG) + lines(READLOG)) and all("console" not in (l.get("reason") or "") for l in au))

# ⑫ 웹
reset(); clear_logs()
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
    s = socket.socket(); s.settimeout(60); s.connect(("127.0.0.1", PORT)); s.sendall((f"{method} {path} HTTP/1.1\r\n" + "".join(f"{k}: {v}\r\n" for k, v in h) + "\r\n").encode() + body)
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
    if ipw: h["X-Admin-Client-IP"] = ipw
    return http("POST", path, h, urlencode(kw).encode())
def csrf_of(r): m = re.search(r'name="csrf" value="([^"]+)"', r["body"]); return m.group(1) if m else ""
def ckval(r, name):
    for c in r["cookies"]:
        if c.startswith(name + "="): return c.split(";")[0].split("=", 1)[1]
def code_now(): reset_step(); return C.totp_code(SECRET, time.time())
def sforms(body): return set(re.findall(r'action="/geo/(server-[a-z]+)"', body))
su_n = lambda: sum(1 for l in audit_lines() if l["event"] == "stepup_ok")
r = http("GET", "/login"); pre = ckval(r, "__Host-tstlc")
r = post("/login", f"__Host-tstlc={pre}", user="admin1", password=PW, code=code_now(), csrf=csrf_of(r))
CK = f"__Host-tstadm={ckval(r, '__Host-tstadm')}"; chk("⑫ 웹 로그인", r["status"] == 303)
g = http("GET", "/geo", {"Cookie": CK}); T = csrf_of(g); b = g["body"]
chk("⑫ 영역 제목 «서버 전체(SSH 포함)»·빨간 경고(접속 불가·콘솔 필요, 정적 경고라 role=alert 없음)", g["status"] == 200 and "서버 전체(SSH 포함)" in b and "SSH 로 접속할 수 없게 되고" in b and "콘솔" in b and 'class="msg err"><b>잘못하면' in b)
chk("⑫ 한계 문구 고정(RIR·VPN·UDP·포트 범위·docker 가 아닌 서비스)", all(t in b for t in ("RIR 할당 기준", "VPN·프록시로 우회", "UDP 포트", "포트 범위 게시", "docker 를 거치지 않는 서비스")))
chk("⑫ 현황: 서버 전체 모드·nft 표·보호 포트·원소 수·확정 대기 없음·ssh-port·예외 목록 반영", all(t in b for t in ("서버 전체 모드", "nft 표", "보호 포트", "허용 집합 원소 수", "확정 대기", "ssh-port 작업", "예외 목록 변경 반영")))
chk("⑫ B 폼: 별도 경로(/geo/server-plan)·SSH IP 입력·같다고 확인 체크·timeout 기본 300·모드 select", sforms(b) == {"server-plan"} and 'name="ssh_ip"' in b and 'name="same_ip"' in b and 'name="timeout" value="300"' in b and '<select id="gs-mode" name="mode">' in b)
chk("⑫ B 폼 2열(wide2): 왼쪽 모드·국가, 오른쪽 SSH IP·확인 체크·제한 시간, 안내·버튼은 아래", re.search(r'action="/geo/server-plan"[^>]*class="wide2">.*?<div class="cols"><div><label for="gs-mode">.*?id="gs-cc"[^>]*></div><div><label for="gs-ssh">.*?name="same_ip".*?id="gs-tmo"[^>]*></div></div><p class="hint">.*?<button type="submit" class="secondary">미리보기</button></form>', b, re.S) is not None)
chk("⑫ --console-ok 입력은 웹에 없음(폼에 console 이름 없음)", 'name="console' not in b and "console_ok" not in b)
chk("⑫ A(웹) 폼은 그대로(plan·list·refresh)·인라인 스크립트·핸들러·style 없음", {"plan", "list", "refresh"} <= set(re.findall(r'action="/geo/([a-z]+)"', b)) and not re.search(r"<script(?![^>]*\bsrc=)", b) and not re.search(r"\son[a-z]+=", b) and " style=" not in b)
chk("⑫ GET 으로 변경 불가(405)", all(http("GET", p_, {"Cookie": CK})["status"] == 405 for p_ in ("/geo/server-plan", "/geo/server-set", "/geo/server-confirm", "/geo/server-cancel", "/geo/server-rollback")))
n_ = len(runs()); chk("⑫ CSRF 없음/Origin 없음/쿠키 없음 → 거부·도구 0", post("/geo/server-set", CK, csrf="", mode="kr", code=code_now())["status"] == 403 and post("/geo/server-cancel", CK, csrf="x" * 40)["status"] == 403
    and post("/geo/server-set", CK, origin=False, csrf=T, mode="kr", code="123456")["status"] == 403 and post("/geo/server-cancel", "", csrf=T)["h"].get("location") == "/login" and post("/geo/server-confirm", CK, csrf="", ssh_ok="1", code="123456")["status"] == 403 and len(runs()) == n_)
s0 = su_n()
chk("⑫ 입력 오류(모드·국가·timeout·SSH IP) → 400·step-up 호출 없음·도구 0", all(post(p_, CK, csrf=T, code=code_now(), **kw)["status"] == 400 for p_, kw in (
    ("/geo/server-plan", {"mode": "x"}), ("/geo/server-plan", {"mode": "kr+", "countries": "J1"}), ("/geo/server-plan", {"mode": "kr", "timeout": "29"}), ("/geo/server-plan", {"mode": "kr", "timeout": "abc"}),
    ("/geo/server-plan", {"mode": "kr", "ssh_ip": "999.1.1.1"}), ("/geo/server-plan", {"mode": "kr", "ssh_ip": "1.2.3.4 --console-ok"}), ("/geo/server-set", {"mode": "kr", "timeout": "901"}),
    ("/geo/server-set", {"mode": "kr", "ssh_ip": "a;id"}), ("/geo/server-set", {"mode": "kr", "countries": "JP"}))) and su_n() == s0 and len(runs()) == n_)
# 미리보기
r = post("/geo/server-plan", CK, ipw=KR_IP, csrf=T, mode="kr", ssh_ip=US_IP); b = r["body"]
chk("⑫ 미리보기(브라우저 한국·SSH IP 미국): 두 IP 판정 표·불허·적용 폼 없음·거부 안내", r["status"] == 200 and KR_IP in b and US_IP in b and "불허" in b and "허용" in b and "server-set" not in sforms(b) and "둘 다 새 허용 집합에 있어야" in b)
r = post("/geo/server-plan", CK, ipw=KR_IP, csrf=T, mode="kr"); b = r["body"]
chk("⑫ 미리보기(SSH IP 없음·체크 없음): 안내·적용 폼 없음", "server-set" not in sforms(b) and "SSH 로 접속할 내 IP 를 적거나" in b)
r = post("/geo/server-plan", CK, ipw=KR_IP, csrf=T, mode="kr", same_ip="1"); b = r["body"]; T2 = csrf_of(r)
chk("⑫ 미리보기(같다고 확인): 두 행 허용·적용 폼(확인 문구 칸·인증 코드 칸)·막히는 포트·좁힘 안내(300초)", "server-set" in sforms(b) and 'name="confirm"' in b and 'name="code"' in b and "서버 전체 제한" in b and "300초" in b and b.count(KR_IP) >= 2 and "tcp 22" in b and "허용 집합 원소 20개" in b)
r = post("/geo/server-plan", CK, ipw=KR_IP, csrf=T, mode="kr+", countries="us, jp", ssh_ip=KR_IP, timeout="600"); b = r["body"]
chk("⑫ 미리보기: 국가 정규화(JP,KR,US)·timeout 600·hidden 로 SSH IP 전달", "JP,KR,US" in b and 'name="timeout" value="600"' in b and f'name="ssh_ip" value="{KR_IP}"' in b)
rz = post("/geo/server-plan", CK, ipw=KR_IP, csrf=T, mode="kr+", countries="ZZ", same_ip="1"); chk("⑫ 모르는 국가코드 → 400·사유", rz["status"] == 400 and "ZZ" in rz["body"])
reset(admin=False); r = post("/geo/server-plan", CK, ipw=KR_IP, csrf=T, mode="kr", same_ip="1")
chk("⑫ ADMIN_CIDRS 비어 있음: «서버에서 CLI 로 하세요» 안내·적용 폼 없음", "서버에서 CLI 로 하세요" in r["body"] and "server-set" not in sforms(r["body"]))
reset(); T2 = csrf_of(post("/geo/server-plan", CK, ipw=KR_IP, csrf=T, mode="kr", same_ip="1"))
# 적용: 거부 경로(코드 미소비는 helper 레벨에서 확인, 여기서는 도구 미실행·상태 코드)
rr = post("/geo/server-set", CK, ipw=KR_IP, csrf=T2, mode="kr", ssh_ip=US_IP, confirm="서버 전체 제한", code=code_now())
chk("⑫ 적용 직전 재확인: SSH IP 불허 → 409·set 미실행·IP 별 판정 표시", rr["status"] == 409 and not runs() and US_IP in rr["body"] and "불허" in rr["body"])
rr = post("/geo/server-set", CK, ipw=KR_IP, csrf=T2, mode="kr", timeout="300", code=code_now()); chk("⑫ SSH IP 도 확인 체크도 없이 적용 → 409(geo_self_blocked)·set 미실행", rr["status"] == 409 and not runs() and "SSH 로 접속할 내 IP 가 없습니다" in rr["body"])
rr = post("/geo/server-set", CK, ipw=KR_IP, csrf=T2, mode="kr", ssh_ip=KR_IP, code=code_now()); chk("⑫ 확인 입력 없이 적용 → 400·set 미실행", rr["status"] == 400 and not runs() and "확인 입력이 맞지 않습니다" in rr["body"])
rr = post("/geo/server-set", CK, ipw=KR_IP, csrf=T2, mode="kr", ssh_ip=KR_IP, confirm="서버", code=code_now()); chk("⑫ 확인 입력 틀림 → 400·set 미실행", rr["status"] == 400 and not runs())
rr = post("/geo/server-set", CK, ipw=KR_IP, csrf=T2, mode="kr", ssh_ip=KR_IP, confirm="서버 전체 제한", code="12345"); chk("⑫ 코드 형식 오류 → 400·set 미실행", rr["status"] == 400 and not runs())
rr = post("/geo/server-set", CK, ipw=KR_IP, csrf=T2, mode="kr", ssh_ip=KR_IP, confirm="서버 전체 제한", code="%06d" % ((int(C.totp_code(SECRET, time.time())) + 1) % 10**6)); chk("⑫ 코드가 틀리면 401·set 미실행", rr["status"] == 401 and not runs())
reset(sbusy=True); rr = post("/geo/server-set", CK, ipw=KR_IP, csrf=T2, mode="kr", ssh_ip=KR_IP, confirm="서버 전체 제한", code=code_now()); chk("⑫ ssh-port 진행 중 → 409·ssh-port 안내·set 미실행", rr["status"] == 409 and "SSH 포트 변경이 진행 중" in rr["body"] and not runs())
reset(admin=False); rr = post("/geo/server-set", CK, ipw=KR_IP, csrf=T2, mode="kr", ssh_ip=KR_IP, confirm="서버 전체 제한", code=code_now()); chk("⑫ ADMIN_CIDRS 비어 있으면 웹 적용 거부(400)·set 미실행", rr["status"] == 400 and "CLI" in rr["body"] and not runs())
reset(); s1 = su_n()
rr = post("/geo/server-set", CK, ipw=KR_IP, csrf=T2, mode="kr", ssh_ip=KR_IP, confirm="서버 전체 제한", code=code_now()); b = rr["body"]
chk("⑫ 적용 성공 → 200·고정 argv(--timeout 300)·확정 대기 배너", rr["status"] == 200 and runs() == ["set server kr --timeout 300"] and "서버 전체 제한이 확정 대기 중입니다" in b and "서버 전체 접속 지역을 바꿨습니다" in b)
m = re.search(r'data-countdown="(\d+)" data-next="/geo">(\d+)초', b)
chk("⑫ 카운트다운 표시: 남은 시간(deadline 기반) 280~300초·초기 텍스트·JS 가 쓰는 속성", bool(m) and 280 <= int(m.group(1)) <= 300 and m.group(1) == m.group(2))
chk("⑫ 큰 경고: 새 SSH 접속을 별도 터미널에서 확인하세요", "별도 터미널(새 창)에서 SSH 로 새로 접속이 되는지 확인하세요" in b and 'class="msg err" role="alert"><b>지금 별도 터미널' in b)
chk("⑫ 배너가 화면 상단(h1 바로 뒤·한계 문구보다 앞)", b.index("확정 대기 중입니다") < b.index("한계·범위") and b.index("<h1>접속 지역</h1>") < b.index("확정 대기 중입니다"))
chk("⑫ 확정 폼(체크박스 «새 SSH 접속이 되는 것을 확인했습니다»·코드 칸)·되돌리기 폼(코드 칸 없음)", sforms(b) == {"server-confirm", "server-cancel"} and 'name="ssh_ok" value="1" required' in b and "새 SSH 접속이 되는 것을 확인했습니다" in b
    and re.search(r'action="/geo/server-cancel"[^>]*>(?:(?!</form>).)*</form>', b, re.S) is not None and 'name="code"' not in re.search(r'action="/geo/server-cancel"[^>]*>(?:(?!</form>).)*</form>', b, re.S).group(0))
chk("⑫ 되돌리기 폼 한 줄(form.row · 안내와 버튼이 .line 안)", re.search(r'action="/geo/server-cancel"[^>]*class="row mt"><input type="hidden" name="csrf"[^>]*><div class="line"><p class="hint">[^<]*</p><button type="submit" class="destructive">', b) is not None)
chk("⑫ 확정 대기 중에는 다른 geo server 변경 폼(plan·set·rollback) 숨김", "server-plan" not in sforms(b) and "server-set" not in sforms(b) and "server-rollback" not in sforms(b) and "확정 대기 중에는 서버 전체 변경 폼을 숨깁니다" in b)
g = http("GET", "/geo", {"Cookie": CK}); T3 = csrf_of(g); chk("⑫ 새로 열어도 배너·카운트다운 유지", "서버 전체 제한이 확정 대기 중입니다" in g["body"] and "data-countdown=" in g["body"])
n_ = len(runs()); rr = post("/geo/server-set", CK, ipw=KR_IP, csrf=T3, mode="kr", ssh_ip=KR_IP, confirm="서버 전체 제한", code=code_now())
chk("⑫ 확정 대기 중 억지 적용 → 409·도구 추가 실행 0", rr["status"] == 409 and "확정 대기 중" in rr["body"] and len(runs()) == n_)
rr = post("/geo/server-plan", CK, ipw=KR_IP, csrf=T3, mode="kr", same_ip="1"); chk("⑫ 확정 대기 중 미리보기 요청 → 적용 폼 없음(차단 표시)", "server-set" not in sforms(rr["body"]))
rr = post("/geo/server-rollback", CK, csrf=T3, code=code_now()); chk("⑫ 대기 중 «풀기(rollback)» 억지 요청 → 409(wrong_state)·도구 추가 실행 0", rr["status"] == 409 and len(runs()) == n_)
# confirm
s0 = su_n(); rr = post("/geo/server-confirm", CK, csrf=T3, code=code_now()); chk("⑫ 체크박스 없이 확정 → 400·step-up 호출 없음·도구 추가 실행 0", rr["status"] == 400 and "체크해야 확정" in rr["body"] and su_n() == s0 and len(runs()) == n_)
rr = post("/geo/server-confirm", CK, csrf=T3, ssh_ok="1", code="12345"); chk("⑫ 확정: 코드 형식 오류 → 400", rr["status"] == 400 and len(runs()) == n_)
rr = post("/geo/server-confirm", CK, csrf=T3, ssh_ok="1", code="%06d" % ((int(C.totp_code(SECRET, time.time())) + 1) % 10**6)); chk("⑫ 확정: 코드 틀림 → 401·확정 안 됨", rr["status"] == 401 and len(runs()) == n_ and os.path.exists(PEND))
s0 = su_n(); rr = post("/geo/server-confirm", CK, csrf=T3, ssh_ok="1", code=code_now()); b = rr["body"]
chk("⑫ 확정(체크박스 + 코드) → 200·«확정했습니다»·argv confirm server·모드 kr·배너 사라짐·카운트다운 없음", rr["status"] == 200 and "서버 전체 제한을 확정했습니다" in b and runs()[-1] == "confirm server" and get_state()["smode"] == "kr"
    and "data-countdown" not in b and "확정 대기 중입니다" not in b.replace("확정 대기 중에는", "") and su_n() == s0 + 1)
chk("⑫ 확정 뒤 현황: 서버 전체 한국만·nft 표 있음·«풀기» 폼 노출", "한국만" in b and "server-rollback" in sforms(b) and "server-plan" in sforms(b))
# cancel: 코드 없이
reset(smode="kr+", sextra=["JP"]); g = http("GET", "/geo", {"Cookie": CK}); T4 = csrf_of(g)
rr = post("/geo/server-set", CK, ipw=KR_IP, csrf=T4, mode="kr", ssh_ip=KR_IP, confirm="서버 전체 제한", timeout="120", code=code_now()); chk("⑫ 준비: kr+JP → kr 좁힘 적용(120초)", rr["status"] == 200 and "data-countdown" in rr["body"] and runs() == ["set server kr --timeout 120"])
m = re.search(r'data-countdown="(\d+)"', rr["body"]); chk("⑫ 카운트다운이 설정한 timeout 에 맞음(100~120)", bool(m) and 100 <= int(m.group(1)) <= 120)
T5 = csrf_of(rr); s0 = su_n(); rr = post("/geo/server-cancel", CK, csrf=T5)
chk("⑫ 대기 중 되돌리기: 인증 코드 없이 200·step-up 호출 0·직전 상태(kr+JP)·배너 사라짐·argv rollback server", rr["status"] == 200 and su_n() == s0 and get_state()["smode"] == "kr+" and runs()[-1] == "rollback server" and "서버 전체 변경을 되돌렸습니다" in rr["body"] and "data-countdown" not in rr["body"])
n_ = len(runs()); rr = post("/geo/server-cancel", CK, csrf=T5); chk("⑫ 대기가 없을 때 되돌리기 → 409(wrong_state)·도구 추가 실행 0", rr["status"] == 409 and len(runs()) == n_)
# 확정된 제한 풀기: step-up 필요
reset(smode="kr"); T6 = csrf_of(http("GET", "/geo", {"Cookie": CK}))
s0 = su_n(); rr = post("/geo/server-rollback", CK, csrf=T6); chk("⑫ 확정된 제한 풀기: 코드 없이 → 400·도구 0", rr["status"] == 400 and not runs() and su_n() == s0)
rr = post("/geo/server-rollback", CK, csrf=T6, code=code_now()); chk("⑫ 확정된 제한 풀기: 코드 → 200·제한 해제·world", rr["status"] == 200 and "서버 전체 제한을 풀었습니다" in rr["body"] and get_state()["smode"] == "world" and runs() == ["rollback server"])
# 넓히기: world 로 / 넓힘 — 확정 필요 없음
reset(smode="kr"); T7 = csrf_of(http("GET", "/geo", {"Cookie": CK}))
r = post("/geo/server-plan", CK, ipw=KR_IP, csrf=T7, mode="kr+", countries="JP"); b = r["body"]
chk("⑫ 넓히는 미리보기: IP 입력 없이 통과·«즉시 반영·확정이 필요 없음»·확인 문구 칸 없음", "server-set" in sforms(b) and "확정이 필요 없습니다" in b and 'name="confirm"' not in b)
rr = post("/geo/server-set", CK, ipw=KR_IP, csrf=csrf_of(r), mode="kr+", countries="JP", timeout="300", code=code_now()); chk("⑫ 넓힘 적용 → 즉시 반영(배너 없음)·kr+", rr["status"] == 200 and get_state()["smode"] == "kr+" and "data-countdown" not in rr["body"] and not os.path.exists(PEND))
# 상태 읽기 실패
os.rename(GEO, GEO + ".x"); gm = http("GET", "/geo", {"Cookie": CK}); os.rename(GEO + ".x", GEO)
chk("⑫ 도구가 없으면: 서버 전체 읽지 못함 안내·B 폼 숨김·경고·한계 문구 유지", "서버 전체 제한 상태를 읽지 못했습니다" in gm["body"] and sforms(gm["body"]) == set() and "서버 전체(SSH 포함)" in gm["body"] and "UDP 포트" in gm["body"])
# 대역 목록 갱신 중(락): B 폼 숨김
reset()
# JS 문법
if shutil.which("node"):
    js = http("GET", "/static/admin.js")["body"]; pth = os.path.join(TMP, "admin.js"); open(pth, "w", encoding="utf-8").write(js)
    chk("⑫ admin.js 문법(node --check)·카운트다운 다음 화면 속성(data-next)", subprocess.run(["node", "--check", pth], capture_output=True).returncode == 0 and "e.dataset.next||'/system'" in js)
else: print("건너뜀: node 없음 → JS 문법 시험")

time.sleep(0.3)
for p in (wp, hp):
    p.terminate()
    try: p.wait(5)
    except subprocess.TimeoutExpired: p.kill()
blob = b"".join(open(f, "rb").read() for f in (SOCK + ".out", SOCK + ".err", wout.name, werr.name, AUDIT))
chk("⑬ 도우미·웹 로그·감사에 비밀번호·TOTP 비밀·세션 ID 0건", PW.encode() not in blob and SECRET.encode() not in blob and sid.encode() not in blob and CK.split("=", 1)[1].encode() not in blob)
chk("⑬ 감사에 접속 IP 외 환경값(SSH_CONNECTION) 0건·--console-ok 0건", b"SSH_CONNECTION" not in blob and b"--console-ok" not in blob)
au = audit_lines()
chk("⑬ 웹 경유 감사: geo.server.set 의 args 에 SSH IP 기록·src_ip(브라우저 IP) 기록", any(l["event"] == "op" and l["op"] == "geo.server.set" and l["result"] == "ok" and l["args"].get("ssh_ip") == KR_IP and l.get("src_ip") for l in au))
shutil.rmtree(TMP, ignore_errors=True)
print("통과 %d · 실패 %d" % (P, F)); sys.exit(1 if F else 0)
