#!/usr/bin/env python3
"""초기 비밀번호 만료·재발급 웹 지원 시험(design/pw-expiry-backup-retention-plan.md §A). 실행: python3 -I kit/tests/admin_member_password_web_test.py  (표준 라이브러리만, /tmp 아래만 쓴다)
가짜 <pfx>-member-password CLI(상태를 파일에 두고 status --json·reset 을 흉내)·가짜 member-list 를 실제 도우미가 실행하고, 실제 웹 프로세스에 HTTP 를 보낸다.
가짜 CLI 의 출력 형식은 실제 CLI 코드(@@PFX@@-member-password)에서 읽은 키를 따랐다 — 실제 chage·passwd·SSH 동작과의 일치는 VM 에서 확인해야 한다. PAM 은 가짜 모듈."""
import sys; sys.dont_write_bytecode = True
import fcntl, importlib.machinery, importlib.util, json, os, re, shutil, socket, subprocess, tempfile, time
from urllib.parse import urlencode

HERE = os.path.dirname(os.path.abspath(__file__)); ROOT = os.path.dirname(os.path.dirname(HERE))
SRC = os.path.join(ROOT, "kit/tree/host")
HELPER_SRC = os.path.join(SRC, "sbin/@@PFX@@-admin-helper"); WEB_SRC = os.path.join(SRC, "sbin/@@PFX@@-admin-web"); LIB_SRC = os.path.join(SRC, "libexec/@@PFX@@-admin")
P = F = 0
def chk(name, cond):
    global P, F
    if cond: P += 1
    else: F += 1; print("실패:", name)

TMP = tempfile.mkdtemp(prefix="tst-pw-"); os.chmod(TMP, 0o755)
LIB = os.path.join(TMP, "libexec"); os.mkdir(LIB, 0o755)
for n in ("admin_common.py", "admin_pam.py"): shutil.copy(os.path.join(LIB_SRC, n), LIB); os.chmod(os.path.join(LIB, n), 0o644)
HELPER = os.path.join(TMP, "tst-admin-helper"); shutil.copy(HELPER_SRC, HELPER); os.chmod(HELPER, 0o755)
WEB = os.path.join(TMP, "tst-admin-web")
open(WEB, "w", encoding="utf-8").write(open(WEB_SRC, encoding="utf-8").read().replace("@@PFX@@", "tst").replace("@@BRAND@@", "TestBrand"))
spec = importlib.util.spec_from_file_location("admin_common", os.path.join(LIB, "admin_common.py")); C = importlib.util.module_from_spec(spec); spec.loader.exec_module(C)

PW = "pw-" + C.new_secret()[:14].lower() + "-Zq"; SECRET = C.new_secret(); RCODES = C.new_recovery_codes(2)
NEWPW = "NewTmp" + "Pass" + "9xK2"       # 가짜 CLI 가 fd 3 으로 내보내는 «새 임시 비밀번호» — 쪼개 둔 가짜 값. 화면의 «한 번만 표시» 외에는 어디에도 나오면 안 된다
TOTP_FILE = os.path.join(TMP, "admin-totp"); AUDIT = os.path.join(TMP, "audit.log"); SOCK = os.path.join(TMP, "h.sock"); UID = os.getuid()
CD = os.path.join(TMP, "ctl"); os.mkdir(CD); LOCK = os.path.join(TMP, "maint.lock")
C.dump_totp_file(TOTP_FILE, SECRET, [C.hash_recovery(c, os.urandom(16)) for c in RCODES], 0)
PAMMOD = os.path.join(TMP, "fakepam.py"); open(PAMMOD, "w").write("def authenticate(user, password, service):\n    return user == 'admin1' and password == %r\n" % PW); os.chmod(PAMMOD, 0o644)
def flag(n): return os.path.join(CD, n)
RUNLOG = os.path.join(CD, "run.log")
STATE = flag("pw.json")
def put_state(rows=None):
    d = {"version": 1, "days": 7, "since": 1, "counts": {}, "members": rows if rows is not None else {
        "alice": {"state": "pending", "days_left": 5, "locked_at": None}, "bob": {"state": "expired", "days_left": None, "locked_at": 1796000000},
        "carol": {"state": "changed", "days_left": None, "locked_at": None}, "dave": {"state": "excluded", "days_left": None, "locked_at": None}}}
    open(STATE, "w").write(json.dumps(d))
put_state()
MEMBERS = ("alice", "bob", "carol", "dave", "erin")        # erin: 도구 상태에 없는 회원(관리자 등 — 도구가 거부)
LISTJSON = json.dumps({"members": [{"id": i, "email": i + "@example.org", "state": "running", "container": "dev-" + i, "image": "CURRENT", "tmux": 0, "created": "2026-11-01T00:00:00Z", "suspended": i == "dave"} for i in MEMBERS]})
def tool(name, body, py=False):
    p = os.path.join(TMP, name); open(p, "w").write(("#!%s\n" % sys.executable if py else "#!/bin/sh\n") + body + "\n"); os.chmod(p, 0o755); return p
ML = tool("tst-member-list", f"cat <<'EOF'\n{LISTJSON}\nEOF")
MP = tool("tst-member-password", '''import json, os, sys, time
CD, STATE = %r, %r
args = sys.argv[1:]; st = json.load(open(STATE))
if args[:2] == ["status", "--json"]:
    if os.path.exists(os.path.join(CD, "junk")): print(json.dumps({"version": 1, "days": 7, "members": {"alice": {"state": "<b>x</b>", "days_left": "many"}}})); sys.exit(0)
    print(json.dumps(st)); sys.exit(0)
if args[0] == "reset":
    open(os.path.join(CD, "run.log"), "a").write(" ".join(args) + "\\n")
    if args[1] not in st["members"] or st["members"][args[1]]["state"] == "excluded": print("거부: 대상이 아닙니다", file=sys.stderr); sys.exit(2)
    print("진행: 비밀번호를 바꾸는 중"); sys.stdout.flush()
    while os.path.exists(os.path.join(CD, "hold")): time.sleep(0.1)
    if os.path.exists(os.path.join(CD, "fail")): print("실패: 가짜 오류"); sys.exit(1)
    os.write(3, (%r + "\\n").encode()); st["members"][args[1]] = {"state": "pending", "days_left": 7, "locked_at": None}; json.dump(st, open(STATE, "w"))
    print("성공: 새 임시 비밀번호를 설정했습니다"); sys.exit(0)
sys.exit(2)
''' % (CD, STATE, NEWPW), py=True)

def start_helper(sock, extra=()):
    a = ["--socket", sock, "--allow-uid", str(UID), "--admin-user", "admin1", "--audit-log", AUDIT, "--totp-file", TOTP_FILE, "--libexec", LIB, "--member-list", ML, "--member-password", MP,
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
    if os.path.exists(RUNLOG): os.remove(RUNLOG)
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

R_ARGS = {"id": "alice", "confirm": "alice"}
# ① 세션 없이 거부·도구 0
chk("① 세션 없이 password op → no_session", all(err(req(o, s_, a)) == "no_session" for o, a in (("member.password.status", None), ("member.password.reset", R_ARGS)) for s_ in (None, "A" * 43)))
chk("① 도구 실행 0", not lines(RUNLOG))
sid = login()
M = importlib.machinery.SourceFileLoader("helper_mod", HELPER).load_module()
# ② 정의: step-up 열·op 이름
chk("② step-up: 상태 읽기 아니오 / 재발급 예 + 사전 검사", not M.OPS["member.password.status"].stepup and M.OPS["member.password.reset"].stepup and M.OPS["member.password.reset"].check is not None)
chk("② op 이름에 하이픈 없음(OP_RE)", all(M.OP_RE.fullmatch(o) and "-" not in o for o in M.OPS if o.startswith("member.password.")))
# ③ step-up 없이 거부 — 도구 0
chk("③ step-up 없이 재발급 → stepup_required·도구 0", err(req("member.password.reset", sid, R_ARGS)) == "stepup_required" and not lines(RUNLOG))
# ④ 인자·상태 검증 — 코드 미소비·도구 0
su(sid); clear_logs()
bad = [{"id": "alice"}, {"confirm": "alice"}, {"id": "alice", "confirm": "alice", "x": "1"}, {"id": 1, "confirm": "alice"}, {"id": "alice", "confirm": 1}]
chk("④ 누락·추가 키·타입 → bad_request", all(err(req("member.password.reset", sid, a)) == "bad_request" for a in bad))
chk("④ 형식 밖 ID(빈 값·대문자·옵션처럼 보이는 값·셸 문자·경로·33자·HTML) → bad_id(줄바꿈은 bad_request)", all(err(req("member.password.reset", sid, {"id": i, "confirm": i})) in ("bad_id", "bad_request") for i in ("", "A", "a", "-x", "alice;id", "alice\n", "../x", "a" * 33, "<b>")))
chk("④ 확인 입력 불일치 → confirm_mismatch", err(req("member.password.reset", sid, {"id": "alice", "confirm": "bob"})) == "confirm_mismatch")
chk("④ 없는 회원 → no_member", err(req("member.password.reset", sid, {"id": "zed", "confirm": "zed"})) == "no_member")
chk("④ 정지·삭제 중(도구 상태 excluded) → wrong_state", err(req("member.password.reset", sid, {"id": "dave", "confirm": "dave"})) == "wrong_state")
chk("④ 거부된 요청으로 도구 실행 0·step-up 코드 미소비", not lines(RUNLOG) and left(sid) > 0)
chk("④ status 는 인자를 받지 않는다", err(req("member.password.status", sid, {"x": "1"})) == "bad_request")
# ⑤ 상태 읽기
r = req("member.password.status", sid); d = r.get("result") or {}
chk("⑤ status: 일수·회원별 상태·남은 일수", r["ok"] and d["days"] == 7 and d["members"]["alice"] == {"state": "pending", "days_left": 5, "hours_left": None} and d["members"]["bob"]["state"] == "expired" and d["members"]["carol"]["state"] == "changed" and d["members"]["dave"]["state"] == "excluded")
chk("⑤ status: 잠금 시각 등 불필요한 필드는 내보내지 않는다", set(d["members"]["bob"]) == {"state", "days_left", "hours_left"})
open(flag("junk"), "w").close(); r = req("member.password.status", sid); os.remove(flag("junk"))
chk("⑤ 형식 밖 값(<b>·문자열 일수) → tool_failed(HTML 이 화면에 가지 않음)", err(r) == "tool_failed" and "<b>" not in json.dumps(r))
os.rename(MP, MP + ".x"); r = req("member.password.status", sid); os.rename(MP + ".x", MP); chk("⑤ 도구가 없으면 tool_missing", err(r) == "tool_missing")
chk("⑤ 읽기는 step-up 없이·재발급 도구 0", not lines(RUNLOG))
# ⑥ 재발급 job: 비밀은 fd 3 → 한 번만
clear_logs(); su(sid); hold(True)
r = req("member.password.reset", sid, R_ARGS); jid = (r.get("result") or {}).get("job")
chk("⑥ 재발급 → job 시작", r["ok"] and bool(jid))
chk("⑥ step-up 코드는 작업이 시작되면서 소비됨", left(sid) == 0)
time.sleep(0.4); st = req("job.status", sid, {"job": jid})["result"]
chk("⑥ 진행 중: running·비밀 아직 없음", st["state"] == "running" and not st["secret_ready"] and st["op"] == "member.password.reset" and st["kind"] == "pwreset" and st["member"] == "alice")
hold(False); st = wait_job(sid, jid)
chk("⑥ 끝남: done·secret_ready·로그에 비밀 없음(고정 argv: reset alice --secret-fd 3 --no-link)", st["state"] == "done" and st["secret_ready"] and NEWPW not in json.dumps(st) and lines(RUNLOG) == ["reset alice --secret-fd 3 --no-link"])
rs = req("job.secret", sid, {"job": jid}); chk("⑥ job.secret: 새 비밀번호를 한 번 돌려줌·kind=pwreset", rs["ok"] and rs["result"]["secret"] == NEWPW and rs["result"]["kind"] == "pwreset")
chk("⑥ 두 번째는 no_secret(한 번만)", err(req("job.secret", sid, {"job": jid})) == "no_secret")
put_state()
# 실패한 job
hold(False); open(flag("fail"), "w").close(); su(sid); jid2 = req("member.password.reset", sid, {"id": "bob", "confirm": "bob"})["result"]["job"]; st2 = wait_job(sid, jid2); os.remove(flag("fail"))
chk("⑥ 도구 실패 → failed·비밀 없음", st2["state"] == "failed" and not st2["secret_ready"])
# ⑦ 감사
time.sleep(0.2); au = audit_lines()
chk("⑦ 감사: job_start/job_end(issued)·args 는 회원 ID 만", any(l["event"] == "job_start" and l["op"] == "member.password.reset" and l["args"] == {"id": "alice"} for l in au)
    and any(l["event"] == "job_end" and l["op"] == "member.password.reset" and l["result"] == "issued" for l in au) and any(l["event"] == "job_end" and l["op"] == "member.password.reset" and l["result"] == "fail" for l in au))
chk("⑦ 감사: 거부 사유(stepup_required 는 op_denied · confirm_mismatch·wrong_state·no_member·bad_id 는 사전 검사 거부로 op)", any(l["event"] == "op_denied" and l.get("reason") == "stepup_required" for l in au)
    and all(any(l["event"] == "op" and l["op"] == "member.password.reset" and l.get("reason") == c for l in au) for c in ("confirm_mismatch", "wrong_state", "no_member", "bad_id")))
chk("⑦ 감사: 읽기 op 는 view·키는 허용 목록만", any(l["event"] == "view" and l["op"] == "member.password.status" for l in au) and all(set(l) <= set(C.AUDIT_KEYS) for l in au))
chk("⑦ 감사에 새 비밀번호 0건", NEWPW not in open(AUDIT).read())
# 정비 락
lk = os.open(LOCK, os.O_CREAT | os.O_RDWR, 0o644); fcntl.flock(lk, fcntl.LOCK_EX); su(sid); clear_logs()
r = req("member.password.reset", sid, R_ARGS); chk("⑦ 정비 락이 잡혀 있으면 busy(maint)·코드 미소비·도구 0", err(r) == "busy" and r.get("why") == "maint" and left(sid) > 0 and not lines(RUNLOG))
fcntl.flock(lk, fcntl.LOCK_UN); os.close(lk)

# ⑧ 웹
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
r = http("GET", "/login"); pre = ckval(r, "__Host-tstlc")
r = post("/login", f"__Host-tstlc={pre}", user="admin1", password=PW, code=code_now(), csrf=csrf_of(r))
CK = f"__Host-tstadm={ckval(r, '__Host-tstadm')}"; chk("⑧ 웹 로그인", r["status"] == 303)
def row(body, label): m = re.search(r"<dt>" + label + r"</dt><dd>(.*?)</dd>", body, re.S); return re.sub(r"<[^>]+>", "", m.group(1)) if m else ""
d_a = http("GET", "/member/alice", {"Cookie": CK}); T = csrf_of(d_a)
chk("⑧ 상세(alice): «초기 비밀번호 기한: 사용 전 5일 남음»", d_a["status"] == 200 and "사용 전 5일 남음" in row(d_a["body"], "초기 비밀번호 기한"))
chk("⑧ 상세(bob): 만료됨·재발급 안내", "만료됨" in row(http("GET", "/member/bob", {"Cookie": CK})["body"], "초기 비밀번호 기한") and "재발급" in row(http("GET", "/member/bob", {"Cookie": CK})["body"], "초기 비밀번호 기한"))
chk("⑧ 상세(carol): 변경됨 · (dave): 제외", "변경됨" in row(http("GET", "/member/carol", {"Cookie": CK})["body"], "초기 비밀번호 기한") and "제외" in row(http("GET", "/member/dave", {"Cookie": CK})["body"], "초기 비밀번호 기한"))
chk("⑧ 상세(erin: 도구 상태에 없음): «알 수 없음»·화면은 정상", "알 수 없음" in row(http("GET", "/member/erin", {"Cookie": CK})["body"], "초기 비밀번호 기한"))
chk("⑧ 재발급 버튼: 확인 상자(details)·회원 ID 확인 칸·인증 코드 칸·POST /member/alice/pw-reset", 'action="/member/alice/pw-reset"' in d_a["body"] and "비밀번호 재발급" in d_a["body"] and 'name="confirm"' in d_a["body"] and 'name="code"' in d_a["body"] and "<details" in d_a["body"])
lst = http("GET", "/members", {"Cookie": CK})
chk("⑧ 목록: «초기 비밀번호» 열 · alice 사용 전 5일 · bob 만료됨", "<th>초기 비밀번호</th>" in lst["body"] and "5일 남음" in lst["body"] and "만료됨" in lst["body"])
chk("⑧ 인라인 스크립트·핸들러·style 없음", not re.search(r"<script(?![^>]*\bsrc=)", d_a["body"]) and not re.search(r"\son[a-z]+=", d_a["body"]) and " style=" not in d_a["body"])
os.rename(MP, MP + ".x"); dm = http("GET", "/member/alice", {"Cookie": CK}); lm = http("GET", "/members", {"Cookie": CK}); os.rename(MP + ".x", MP)
chk("⑧ 도구가 없으면: 상세·목록은 정상·재발급 버튼 숨김·«읽지 못했습니다»", dm["status"] == 200 and lm["status"] == 200 and "pw-reset" not in dm["body"] and "읽지 못" in row(dm["body"], "초기 비밀번호 기한"))
chk("⑧ GET 으로 변경 불가(405)", http("GET", "/member/alice/pw-reset", {"Cookie": CK})["status"] == 405)
n_ = len(lines(RUNLOG))
chk("⑧ CSRF 없음/틀림/Origin 없음/쿠키 없음 → 거부·도구 0", post("/member/alice/pw-reset", CK, csrf="", confirm="alice", code=code_now())["status"] == 403 and post("/member/alice/pw-reset", CK, csrf="x" * 40, confirm="alice", code="123456")["status"] == 403
    and post("/member/alice/pw-reset", CK, origin=False, csrf=T, confirm="alice", code="123456")["status"] == 403 and post("/member/alice/pw-reset", "", csrf=T, confirm="alice", code="123456")["h"].get("location") == "/login" and len(lines(RUNLOG)) == n_)
su_n = lambda: sum(1 for l in audit_lines() if l["event"] == "stepup_ok")
s0 = su_n()
chk("⑧ 확인 ID 불일치·빈 값·코드 형식 오류 → 400·step-up 호출 없음·도구 0", post("/member/alice/pw-reset", CK, csrf=T, confirm="bob", code=code_now())["status"] == 400 and post("/member/alice/pw-reset", CK, csrf=T, confirm="", code=code_now())["status"] == 400
    and post("/member/alice/pw-reset", CK, csrf=T, confirm="alice", code="12345")["status"] == 400 and su_n() == s0 and len(lines(RUNLOG)) == n_)
rr = post("/member/alice/pw-reset", CK, csrf=T, confirm="alice", code="%06d" % ((int(C.totp_code(SECRET, time.time())) + 1) % 10**6)); chk("⑧ 코드가 틀리면 401·도구 0", rr["status"] == 401 and len(lines(RUNLOG)) == n_)
hold(True); rr = post("/member/alice/pw-reset", CK, csrf=T, confirm="alice", code=code_now()); loc = rr["h"].get("location", ""); time.sleep(0.4)
chk("⑧ 재발급 → /jobs/<id> 이동", rr["status"] == 303 and re.fullmatch(r"/jobs/[A-Za-z0-9_-]{22}", loc) is not None)
pg = http("GET", loc, {"Cookie": CK}); chk("⑧ 진행 화면: «비밀번호 재발급 진행 중»·터미널 로그·자동 갱신 표식", pg["status"] == 200 and "비밀번호 재발급 진행 중" in pg["body"] and 'data-job="/jobs/' in pg["body"] and "tst-member-password" in pg["body"])
hold(False); wait_job(sid, loc.rsplit("/", 1)[1]); pg = http("GET", loc, {"Cookie": CK}); T5 = csrf_of(pg)
chk("⑧ 완료 화면: «한 번만» 안내·표시 버튼·비밀번호는 아직 화면에 없음", "비밀번호 재발급 완료" in pg["body"] and "한 번만" in pg["body"] and f'action="{loc}/secret"' in pg["body"] and NEWPW not in pg["body"])
chk("⑧ 완료 화면에 링크 발급 안내(안내 링크 발급 버튼으로 새 링크)", "안내 링크" in pg["body"])
sec = post(loc + "/secret", CK, csrf=T5)
chk("⑧ 비밀 표시: 새 임시 비밀번호가 정확히 한 번 나온다(복사 버튼·«다시 볼 수 없습니다»)", sec["status"] == 200 and sec["body"].count(NEWPW) == 1 and "다시 볼 수 없습니다" in sec["body"] and "새 임시 비밀번호" in sec["body"])
sec2 = post(loc + "/secret", CK, csrf=T5); chk("⑧ 두 번째 표시 요청 → 404·비밀번호 없음", sec2["status"] == 404 and NEWPW not in sec2["body"])
chk("⑧ 완료 화면을 다시 열어도 비밀번호 없음", NEWPW not in http("GET", loc, {"Cookie": CK})["body"] and "표시할 초기 비밀번호가 없습니다" in http("GET", loc, {"Cookie": CK})["body"])
put_state({"dave": {"state": "excluded", "days_left": None, "locked_at": None}, "alice": {"state": "pending", "days_left": 5, "locked_at": None}}); T6 = csrf_of(http("GET", "/member/dave", {"Cookie": CK}))
rr = post("/member/dave/pw-reset", CK, csrf=T6, confirm="dave", code=code_now()); chk("⑧ 정지 중 회원 재발급 → 409(wrong_state)·도구 0", rr["status"] == 409 and len(lines(RUNLOG)) == 1)
put_state()
# ⑧b 관리자 «회원 등록 완료/비밀번호 전달» 화면의 기한 한 줄(회원에게 전할 때 알도록)
wm = importlib.machinery.SourceFileLoader("webm", WEB).load_module(); senv = os.path.join(TMP, "site.env")
def pn(v):
    if v is None: wm.SITE_ENV = os.path.join(TMP, "nosuch.env")
    else: open(senv, "w").write("INITIAL_PASSWORD_DAYS=%s\n" % v); wm.SITE_ENV = senv
    return wm.pw_notice()
chk("⑧b 기한 안내: 기본(파일 없음·빈 값·잘못된 값 abc·99)=7일", all("발급 후 7일 안에" in pn(v) for v in (None, "", "abc", "99", "-1")))
chk("⑧b 기한 안내: 14일·따옴표 값", "발급 후 14일 안에" in pn("14") and "발급 후 5일 안에" in pn("'5'") and "잠기고" in pn("14") and "재발급" in pn("14"))
chk("⑧b 기한 안내: 0=끔이면 문구 없음", pn("0") == "")
pn("14")
chk("⑧b 회원 등록 완료 화면·비밀 표시 화면에 문구", "발급 후 14일 안에" in wm.job_body("t", "J" * 22, {"op": "member.add", "state": "done", "secret_ready": True, "log": ""}) and "발급 후 14일 안에" in wm.secret_body("x", "add"))
# ⑧c 재발급 임시 비밀번호(시간 단위 기한): hours_left 형식 검증·표시(days_left 는 하위 호환으로 그대로)
put_state({"alice": {"state": "pending", "days_left": 1, "hours_left": 3, "locked_at": None}, "bob": {"state": "pending", "days_left": 1, "hours_left": 1, "locked_at": None}, "carol": {"state": "changed", "days_left": None, "hours_left": None, "locked_at": None}})
r = req("member.password.status", sid); d = r.get("result") or {}
chk("⑧c status: hours_left 통과(alice 3·carol None)·days_left 유지", r["ok"] and d["members"]["alice"] == {"state": "pending", "days_left": 1, "hours_left": 3} and d["members"]["carol"]["hours_left"] is None)
d_a = http("GET", "/member/alice", {"Cookie": CK}); lst = http("GET", "/members", {"Cookie": CK})
chk("⑧c 상세·목록: «사용 전 3시간 남음»(일 단위 문구 아님)", "사용 전 3시간 남음" in row(d_a["body"], "초기 비밀번호 기한") and "일 남음" not in row(d_a["body"], "초기 비밀번호 기한") and "사용 전 3시간 남음" in lst["body"] and "사용 전 1시간 남음" in lst["body"])
put_state({"alice": {"state": "pending", "days_left": 1, "locked_at": None}, "bob": {"state": "pending", "days_left": 5, "locked_at": None}})
chk("⑧c hours_left 없는 도구 출력(구버전)도 통과·일 단위 표시", "사용 전 5일 남음" in row(http("GET", "/member/bob", {"Cookie": CK})["body"], "초기 비밀번호 기한"))
for bad_h in ("many", -1, 169, True, 1.5, [3]):
    put_state({"alice": {"state": "pending", "days_left": 1, "hours_left": bad_h, "locked_at": None}}); rb = req("member.password.status", sid)
    chk(f"⑧c hours_left={bad_h!r} → tool_failed(형식 검증)", err(rb) == "tool_failed")
put_state()
def hn(h, d="7"):
    open(senv, "w").write("INITIAL_PASSWORD_DAYS=%s\n%s" % (d, "" if h is None else "RESET_PASSWORD_HOURS=%s\n" % h)); wm.SITE_ENV = senv
    return wm.pw_notice(True)
chk("⑧c 재발급 안내: 기본(없음·빈 값·잘못된 값 abc·169·-1)=6시간", all("재발급 후 6시간 안에" in hn(v) for v in (None, "", "abc", "169", "-1")))
chk("⑧c 재발급 안내: 3시간·따옴표 값·168", "재발급 후 3시간 안에" in hn("3") and "재발급 후 2시간 안에" in hn("'2'") and "재발급 후 168시간 안에" in hn("168") and "잠기고" in hn("3") and "재발급" in hn("3"))
chk("⑧c 재발급 안내: 0=끔이면 일 단위 문구·INITIAL_PASSWORD_DAYS=0 이면 문구 없음", "발급 후 7일 안에" in hn("0") and hn(6, "0") == "")
chk("⑧c 신규 회원 안내(pw_notice())는 시간 설정과 무관하게 일 단위", "발급 후 7일 안에" in (hn(3) and wm.pw_notice()))
hn(3)
chk("⑧c 재발급 완료 화면: «3시간 안에»·신규 회원 등록 화면은 일 단위", "재발급 후 3시간 안에" in wm.job_body("t", "J" * 22, {"op": "member.password.reset", "state": "done", "secret_ready": True, "log": ""}) and "발급 후 7일 안에" in wm.job_body("t", "J" * 22, {"op": "member.add", "state": "done", "secret_ready": True, "log": ""}))
if shutil.which("node"):
    js = http("GET", "/static/admin.js")["body"]; pth = os.path.join(TMP, "admin.js"); open(pth, "w", encoding="utf-8").write(js)
    chk("⑧ admin.js 문법(node --check)", subprocess.run(["node", "--check", pth], capture_output=True).returncode == 0)
else: print("건너뜀: node 없음 → JS 문법 시험")

time.sleep(0.3)
for p in (wp, hp):
    p.terminate()
    try: p.wait(5)
    except subprocess.TimeoutExpired: p.kill()
blob = b"".join(open(f, "rb").read() for f in (SOCK + ".out", SOCK + ".err", wout.name, werr.name, AUDIT))
chk("⑨ 도우미·웹 로그·감사에 새 비밀번호·비밀번호·TOTP 비밀·세션 ID 0건", NEWPW.encode() not in blob and PW.encode() not in blob and SECRET.encode() not in blob and sid.encode() not in blob and CK.split("=", 1)[1].encode() not in blob)
src = open(HELPER_SRC, encoding="utf-8").read(); web = open(WEB_SRC, encoding="utf-8").read()
chk("⑨ 도우미에 재발급 비밀번호를 만드는 코드 없음(도구가 만든다) — argv 에 비밀번호 인자 없음", "--secret-fd" in src and "secrets.choice" not in src)
shutil.rmtree(TMP, ignore_errors=True)
print("통과 %d · 실패 %d" % (P, F)); sys.exit(1 if F else 0)
