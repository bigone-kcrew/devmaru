#!/usr/bin/env python3
"""회원 목록·상세·안내 링크·봉인·페어링 시험(T7). 실행: python3 -I kit/tests/admin_member_ops_test.py  (표준 라이브러리만, /tmp 아래만 쓴다)
가짜 member-list·member-link·seal·pair 도구를 실제 도우미가 실행하고, 실제 웹 프로세스에 HTTP 를 보낸다. 가짜 비밀은 조각으로 조립한다. PAM 은 가짜 모듈."""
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

TMP = tempfile.mkdtemp(prefix="tst-mops-"); os.chmod(TMP, 0o755)
LIB = os.path.join(TMP, "libexec"); os.mkdir(LIB, 0o755)
for n in ("admin_common.py", "admin_pam.py"): shutil.copy(os.path.join(LIB_SRC, n), LIB); os.chmod(os.path.join(LIB, n), 0o644)
HELPER = os.path.join(TMP, "tst-admin-helper"); shutil.copy(HELPER_SRC, HELPER); os.chmod(HELPER, 0o755)
WEB = os.path.join(TMP, "tst-admin-web")
open(WEB, "w", encoding="utf-8").write(open(WEB_SRC, encoding="utf-8").read().replace("@@PFX@@", "tst").replace("@@BRAND@@", "TestBrand"))
spec = importlib.util.spec_from_file_location("admin_common", os.path.join(LIB, "admin_common.py")); C = importlib.util.module_from_spec(spec); spec.loader.exec_module(C)

TOK = "Tk9x" + "Lm2Qw7Zr" + "Vb4Nc8Hd1Jp5Ks3Ye6Ug0Aa-_x"      # 가짜 링크 토큰(43자 모양)
LINK = "https://adm.example.net/start/" + TOK
PAIR = "paseo://pair?" + "offer" + "=Zk9" + "QwErTy12345678AbCd"      # 가짜 페어링 URL
PW = "pw-" + C.new_secret()[:14].lower() + "-Zq"; SECRET = C.new_secret(); RCODES = C.new_recovery_codes(2)
TOTP_FILE = os.path.join(TMP, "admin-totp"); AUDIT = os.path.join(TMP, "audit.log"); SOCK = os.path.join(TMP, "h.sock"); UID = os.getuid()
CD = os.path.join(TMP, "ctl"); os.mkdir(CD)
def write_totp(): C.dump_totp_file(TOTP_FILE, SECRET, [C.hash_recovery(c, os.urandom(16)) for c in RCODES], 0)
write_totp()
PAMMOD = os.path.join(TMP, "fakepam.py"); open(PAMMOD, "w").write("def authenticate(user, password, service):\n    return user == 'admin1' and password == %r\n" % PW); os.chmod(PAMMOD, 0o644)
XSS = '<script>alert(1)</script>'
LISTJSON = json.dumps({"members": [
    {"id": "alice", "email": "alice@example.org", "created": "2026-11-01T09:30:00Z", "state": "running", "container": "dev-alice", "image": "CURRENT", "tmux": 2, "limits": {"memory": "8g"}, "suspended": False, "onboarding": {"dir": True, "files": 2, "sealed": False, "password_pending": True}},
    {"id": "bob", "email": "bob@example.org", "created": "2026-11-02T00:00:00Z", "state": "exited", "container": XSS, "image": "OLD", "tmux": None, "limits": None, "suspended": True},
    {"id": "carol", "email": None, "created": None, "state": "missing", "container": "dev-carol", "image": None, "tmux": None, "limits": None, "suspended": False}]})
def tool(name, body, mode=0o755):
    p = os.path.join(TMP, name); open(p, "w").write("#!/bin/sh\n" + body + "\n"); os.chmod(p, mode); return p
ML = tool("tst-member-list", f"echo run >> {CD}/ml.count\ncat <<'EOF'\n{LISTJSON}\nEOF")
def flag(n): return os.path.join(CD, n)
ARGV = os.path.join(CD, "argv.log")
LINKTOOL = tool("tst-member-link", f'''echo "link $*" >> {ARGV}
if [ -e {flag("refuse")} ]; then echo "실패: alice 의 초기 비밀번호 파일이 없습니다(봉인했거나)" >&2; exit 1; fi
case "$1" in
  issue) printf '%s%s\\n' "https://adm.example.net/start/" "{TOK}"; echo "link=abcd1234 user=$2" >&2;;
  status) echo "$2  link=abcd1234  남은 시간 23시간 10분";;
  revoke) echo "성공: $2 의 링크 1개를 폐기했습니다";;
esac''')
SEAL = tool("tst-onboarding-seal", f'echo "seal $*" >> {ARGV}\necho "OK    $1: removed pairing-url.txt"')
PAIRT = tool("tst-paseo-pair-create", f'echo "pair $*" >> {ARGV}\necho "[1/2] Creating pairing..."\nprintf \'%s\\n\' "{PAIR}"\nprintf \'%s\\n\' "{PAIR}" >&2')
def calls(): 
    try: return open(ARGV, encoding="utf-8").read().splitlines()
    except OSError: return []

args = ["--socket", SOCK, "--allow-uid", str(UID), "--admin-user", "admin1", "--audit-log", AUDIT, "--totp-file", TOTP_FILE, "--libexec", LIB, "--member-list", ML,
        "--member-link", LINKTOOL, "--onboarding-seal", SEAL, "--pair-create", PAIRT, "--pam-service", "tst-admin", "--fail-delay", "0", "--allow-test-hooks", "--pam-module", PAMMOD]
hout, herr = open(os.path.join(TMP, "hout"), "w"), open(os.path.join(TMP, "herr"), "w")
hp = subprocess.Popen([sys.executable, "-I", HELPER] + args, stdout=hout, stderr=herr, stdin=subprocess.DEVNULL)
for _ in range(100):
    c = socket.socket(socket.AF_UNIX)
    try: c.connect(SOCK); c.close(); break
    except OSError: c.close(); time.sleep(0.05)
def req(op, sid=None, a=None):
    o = {"op": op, "src_ip": "10.0.0.5", "via": "local"}
    if sid is not None: o["sid"] = sid
    if a is not None: o["args"] = a
    s = socket.socket(socket.AF_UNIX); s.settimeout(10); s.connect(SOCK); s.sendall(json.dumps(o).encode() + b"\n"); buf = b""
    while b"\n" not in buf:
        c = s.recv(65536)
        if not c: break
        buf += c
    s.close(); return json.loads(buf)
def err(r): return r.get("error")
def reset_step(): d = C.load_totp_file(TOTP_FILE); C.dump_totp_file(TOTP_FILE, d["secret"], d["recovery"], 0)
def login(): reset_step(); return req("login", None, {"user": "admin1", "password": PW, "code": C.totp_code(SECRET, time.time())})["result"]["sid"]

SU_OPS = ("member.link.issue", "member.pair.refresh")      # 보안 검토 M1: 비밀·페어링 파일을 다루는 op 는 step-up
def su(sid): reset_step(); return req("stepup", sid, {"code": C.totp_code(SECRET, time.time())})
def rqs(op, sid, a):
    if op in SU_OPS: su(sid)
    return req(op, sid, a)
OPS = ("member.detail", "member.link.issue", "member.link.revoke", "member.link.status", "member.seal", "member.pair.refresh")
# ① 세션 없이 모두 거부·도구 실행 0
chk("① 세션 없이 6개 op 모두 no_session", all(err(req(o, None, {"id": "alice"})) == "no_session" and err(req(o, "A" * 43, {"id": "alice"})) == "no_session" for o in OPS))
chk("① 세션 없이 member.list 도 거부·도구 미실행", err(req("member.list")) == "no_session" and not os.path.exists(CD + "/ml.count") and not calls())
sid = login()
M = importlib.machinery.SourceFileLoader("helper_mod", HELPER).load_module()
chk("② 링크 발급·페어링 갱신만 step-up(M1), 나머지는 없음·heavy 아님", all(M.OPS[o].session and M.OPS[o].stepup == (o in SU_OPS) and not M.OPS[o].heavy for o in OPS))
# ③ 상세: 이메일 포함·없는 회원·주입
d = req("member.detail", sid, {"id": "alice"})
chk("③ detail: alice 이메일 포함·필드", d["ok"] and d["result"]["member"]["email"] == "alice@example.org" and d["result"]["member"]["image"] == "CURRENT")
bad = ["ghost", "alice;id", "alice\n", "../x", "a", "x" * 40, "", "ALICE", "alice ", "al$(id)", "--help", "alice\x00"]
rs = [rqs(o, sid, {"id": i}) for o in OPS for i in bad]
chk("③ 없는 회원·주입 ID 전부 거부(no_member/bad_id/bad_request)", all(err(r) in ("no_member", "bad_id", "bad_request") for r in rs))
chk("③ 형식 맞는 없는 회원은 no_member", err(req("member.detail", sid, {"id": "ghost"})) == "no_member" and err(rqs("member.pair.refresh", sid, {"id": "ghost"})) == "no_member")
chk("③ 인자 누락·추가 키·타입 오류는 bad_request", err(req("member.seal", sid, {})) == "bad_request" and err(req("member.seal", sid, {"id": "alice", "x": "1"})) == "bad_request" and err(req("member.seal", sid, {"id": 5})) == "bad_request")
chk("③ 거부된 요청으로 도구가 실행되지 않음", not calls())
# ④ 캐시
n = lambda: len(open(CD + "/ml.count").read().split()) if os.path.exists(CD + "/ml.count") else 0
n0 = n(); req("member.list", sid); req("member.list", sid); req("member.detail", sid, {"id": "bob"})
chk("④ member.list·detail 은 60초 캐시(도구 1회)", n() == n0 or n() - n0 <= 1)
a_ = n(); req("member.list", sid); chk("④ 캐시 적중", n() == a_)
tool("tst-member-list", f"echo run >> {CD}/ml.count\necho '{{\"members\":[{{\"id\":\"alice\"}}]}}'"); time.sleep(0.01)
chk("④ 도구 파일이 바뀌면 캐시 폐기·새 결과", req("member.list", sid)["result"]["data"] == {"members": [{"id": "alice"}]} and err(req("member.detail", sid, {"id": "bob"})) == "no_member")
tool("tst-member-list", f"echo run >> {CD}/ml.count\ncat <<'EOF'\n{LISTJSON}\nEOF"); time.sleep(0.01)
# ⑤ 도구 호출 인자
r = req("member.link.status", sid, {"id": "alice"}); chk("⑤ link.status 문구", r["ok"] and "alice" in r["result"]["text"] and calls()[-1] == "link status alice")
r = req("member.link.revoke", sid, {"id": "alice"}); chk("⑤ link.revoke", r["ok"] and calls()[-1] == "link revoke alice")
r = req("member.seal", sid, {"id": "bob"}); chk("⑤ seal", r["ok"] and "removed" in r["result"]["text"] and calls()[-1] == "seal bob")
r = rqs("member.pair.refresh", sid, {"id": "alice"}); chk("⑤ pair.refresh: 결과에 URL·출력 없음", r["ok"] and r["result"] == {"done": True} and PAIR not in json.dumps(r) and calls()[-1] == "pair alice")
r = rqs("member.link.issue", sid, {"id": "alice"}); jid = r["result"]["job"]
chk("⑤ link.issue: 응답에 링크 없음·job 만·--machine", r["ok"] and set(r["result"]) == {"job"} and TOK not in json.dumps(r) and calls()[-1] == "link issue alice --machine")
st = req("job.status", sid, {"job": jid})["result"]
chk("⑤ job.status: done·kind link·secret_ready·링크 없음", st["state"] == "done" and st["kind"] == "link" and st["secret_ready"] and TOK not in json.dumps(st))
s1 = req("job.secret", sid, {"job": jid}); s2 = req("job.secret", sid, {"job": jid})
chk("⑤ job.secret 한 번만", s1["ok"] and s1["result"]["secret"] == LINK and s1["result"]["kind"] == "link" and err(s2) == "no_secret")
open(flag("refuse"), "w").close(); r = rqs("member.link.issue", sid, {"id": "alice"})
chk("⑤ 발급 거부 → link_failed + 사유(job 없음)", err(r) == "link_failed" and "봉인" in r.get("detail", "") and "result" not in r)
os.remove(flag("refuse"))

# ⑤b M1: step-up 없이 거부·1회 통과·감사
for o in SU_OPS:
    reset_step(); n_ = len(calls())
    chk(f"⑤b {o}: step-up 없이 stepup_required·도구 미실행", err(req(o, sid, {"id": "alice"})) == "stepup_required" and len(calls()) == n_)
    chk(f"⑤b {o}: step-up 한 번 뒤 1회만 통과(다음은 다시 stepup_required)", su(sid)["ok"] and req(o, sid, {"id": "alice"})["ok"] and err(req(o, sid, {"id": "alice"})) == "stepup_required")
chk("⑤b 감사: pair.refresh 는 stepup_ok 뒤 op ok 로 기록", any(l.get("event") == "stepup_ok" for l in map(json.loads, open(AUDIT).read().splitlines())) and any(l.get("op") == "member.pair.refresh" and l.get("result") == "ok" for l in map(json.loads, open(AUDIT).read().splitlines())))

# ⑥ 웹
with socket.socket() as s: s.bind(("127.0.0.1", 0)); PORT = s.getsockname()[1]
HOST = f"adm.test:{PORT}"
wout, werr = open(os.path.join(TMP, "wout"), "w"), open(os.path.join(TMP, "werr"), "w")
wp = subprocess.Popen([sys.executable, "-I", WEB, "--port", str(PORT), "--socket", SOCK, "--allow-host", HOST, "--deadline", "5"], stdout=wout, stderr=werr, stdin=subprocess.DEVNULL)
for _ in range(100):
    try: socket.create_connection(("127.0.0.1", PORT), 1).close(); break
    except OSError: time.sleep(0.05)
ALL = []
def http(method, path, headers=None, body=b""):
    h = [("Host", HOST)] + list((headers or {}).items())
    if method == "POST": h.append(("Content-Length", str(len(body))))
    s = socket.socket(); s.settimeout(10); s.connect(("127.0.0.1", PORT)); s.sendall((f"{method} {path} HTTP/1.1\r\n" + "".join(f"{k}: {v}\r\n" for k, v in h) + "\r\n").encode() + body)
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
r = http("GET", "/login"); pre = ckval(r, "__Host-tstlc"); c0 = csrf_of(r); reset_step()
r = post("/login", f"__Host-tstlc={pre}", user="admin1", password=PW, code=C.totp_code(SECRET, time.time()), csrf=c0)
CK = f"__Host-tstadm={ckval(r, '__Host-tstadm')}"; chk("⑥ 웹 로그인", r["status"] == 303)
lst = http("GET", "/members", {"Cookie": CK})
chk("⑥ 목록: ID 링크·상태 배지·OLD 경고·정지 표시, 이메일 0건", lst["status"] == 200 and 'href="/member/alice"' in lst["body"] and "badge ok" in lst["body"] and "badge warn" in lst["body"]
    and "일시정지" in lst["body"] and "@" not in lst["body"] and "이메일" not in lst["body"])
chk("⑥ 목록: 값 이스케이프(<script> 없음)", XSS not in lst["body"] and "&lt;script&gt;" in lst["body"])
dt = http("GET", "/member/alice", {"Cookie": CK}); t_ = csrf_of(dt)
chk("⑥ 상세: 이메일 표시·버튼 5개·POST 폼·CSRF", dt["status"] == 200 and "alice@example.org" in dt["body"] and dt["body"].count('method="post"') >= 5 and t_ and all(f"/member/alice/{a}" in dt["body"] for a in ("link-issue", "link-status", "link-revoke", "seal", "pair-refresh")))
chk("⑥ 상세: 온보딩 상태(파일 2개 남음·초기 비밀번호 서버 보관 중)가 보임", "페어링 파일 2개 남음" in dt["body"] and "서버에 보관 중" in dt["body"])
chk("⑥ 상세: 인라인 스크립트·핸들러 없음", not re.search(r"<script(?![^>]*\bsrc=)", dt["body"]) and not re.search(r"\son[a-z]+=", dt["body"]))
dtb = http("GET", "/member/bob", {"Cookie": CK}); chk("⑥ 상세: 값 이스케이프", XSS not in dtb["body"] and "&lt;script&gt;" in dtb["body"] and "badge warn" in dtb["body"])
chk("⑥ 없는 회원 404·잘못된 ID 404·세션 없음은 로그인으로", http("GET", "/member/ghost", {"Cookie": CK})["status"] == 404 and http("GET", "/member/Bad;x", {"Cookie": CK})["status"] == 404 and http("GET", "/member/alice")["h"].get("location") == "/login")
n_ = len(calls())
chk("⑥ GET 으로 동작 불가(405)·세션 없는 POST 는 로그인", http("GET", "/member/alice/seal", {"Cookie": CK})["status"] == 405 and post("/member/alice/seal", "", csrf=t_)["h"].get("location") == "/login" and http("POST", "/member/alice", {"Cookie": CK, "Origin": "https://" + HOST, "Content-Type": "application/x-www-form-urlencoded"}, b"")["status"] == 405)
chk("⑥ CSRF 없음·틀림·Origin 없음 → 403·도구 미실행", post("/member/alice/seal", CK, csrf="")["status"] == 403 and post("/member/alice/seal", CK, csrf="x" * 40)["status"] == 403 and post("/member/alice/seal", CK, origin=False, csrf=t_)["status"] == 403 and len(calls()) == n_)
r = post("/member/alice/link-status", CK, csrf=t_); chk("⑥ 링크 상태 화면", r["status"] == 200 and "abcd1234" in r["body"])
r = post("/member/alice/link-revoke", CK, csrf=t_); chk("⑥ 링크 폐기 화면", r["status"] == 200 and "폐기" in r["body"])
r = post("/member/bob/seal", CK, csrf=t_); chk("⑥ 봉인 화면", r["status"] == 200 and "removed" in r["body"])
def code_now(): reset_step(); return C.totp_code(SECRET, time.time())
n_ = len(calls())
r = post("/member/alice/pair-refresh", CK, csrf=t_); r2 = post("/member/alice/link-issue", CK, csrf=t_, code="12345")
chk("⑥b 코드 없음·형식 오류 → 400·도구 미실행(M1)", r["status"] == 400 and r2["status"] == 400 and "인증 코드" in r["body"] and len(calls()) == n_)
r = post("/member/alice/link-issue", CK, csrf=t_, code="%06d" % ((int(code_now()) + 1) % 10**6))
chk("⑥b 틀린 코드 → 401·도구 미실행", r["status"] == 401 and len(calls()) == n_)
chk("⑥b 상세 화면: 링크 발급·페어링 갱신에 코드 칸", dt["body"].count('name="code"') >= 2 and re.search(r'/member/alice/link-issue".*?name="code"', dt["body"], re.S))
r = post("/member/alice/pair-refresh", CK, csrf=t_, code=code_now()); chk("⑥ 페어링 갱신: 안내만·URL 없음", r["status"] == 200 and "온보딩 파일을 갱신" in r["body"] and "paseo" not in r["body"])
open(flag("refuse"), "w").close(); r = post("/member/alice/link-issue", CK, csrf=t_, code=code_now())
chk("⑥ 발급 거부 사유 표시(400)·job 없음", r["status"] == 400 and "봉인" in r["body"] and "/jobs/" not in r["h"].get("location", "")); os.remove(flag("refuse"))
r = post("/member/alice/link-issue", CK, csrf=t_, code=code_now()); loc = r["h"].get("location", "")
chk("⑥ 발급 → /jobs/<id> 로 이동·응답에 링크 없음", r["status"] == 303 and re.fullmatch(r"/jobs/[A-Za-z0-9_-]{22}", loc) and TOK not in r["body"])
pg = http("GET", loc, {"Cookie": CK}); chk("⑥ job 화면: 한 번만 안내·버튼만(링크 없음)", pg["status"] == 200 and "한 번만" in pg["body"] and TOK not in pg["body"] and "안내 링크" in pg["body"])
sc = post(loc + "/secret", CK, csrf=csrf_of(pg))
chk("⑥ 링크 한 번 표시(복사 버튼)", sc["status"] == 200 and LINK in sc["body"] and 'data-copy="sec"' in sc["body"])
sc2 = post(loc + "/secret", CK, csrf=csrf_of(pg)); chk("⑥ 두 번째는 없음", LINK not in sc2["body"] and TOK not in sc2["body"] and sc2["status"] == 404)
chk("⑥ 비밀 화면 외 모든 웹 응답에 링크·페어링 URL 0건", sum(1 for x in ALL if TOK in x["body"] or PAIR in x["body"]) == 1 and not any(PAIR in x["body"] for x in ALL))
tool("tst-member-list", "exit 3"); time.sleep(0.01); os.utime(ML, None)
r = http("GET", "/member/alice", {"Cookie": CK}); chk("⑥ 도구 실패 → 502·내용 노출 없음", r["status"] == 502)
r = http("GET", "/members", {"Cookie": CK}); chk("⑥ 목록 도구 실패 → 502", r["status"] == 502)

time.sleep(0.3)
for p in (wp, hp):
    p.terminate()
    try: p.wait(5)
    except subprocess.TimeoutExpired: p.kill()
blob = b"".join(open(f, "rb").read() for f in (hout.name, herr.name, wout.name, werr.name)) + open(AUDIT, "rb").read()
chk("⑦ 도우미·웹 로그·감사에 링크 토큰·페어링 URL 0건", TOK.encode() not in blob and PAIR.encode() not in blob and b"paseo://" not in blob)
lines = [json.loads(l) for l in open(AUDIT).read().splitlines()]
chk("⑦ 감사: link.issue 는 issued 만, 도구 op 에 args 는 id 뿐", any(l.get("result") == "issued" and l.get("op") == "member.link.issue" for l in lines)
    and all(set(l.get("args", {})) <= {"id"} for l in lines if l.get("op", "").startswith("member.")) and any(l.get("op") == "member.pair.refresh" for l in lines) and all(set(l) <= set(C.AUDIT_KEYS) for l in lines))
hits = []
for dp, _, fs in os.walk(TMP):
    for f in fs:
        fp = os.path.join(dp, f)
        if os.path.basename(fp) in ("tst-member-link", "tst-paseo-pair-create"): continue      # 가짜 도구 소스는 조각이 합쳐진 줄이 없지만 제외
        try: d = open(fp, "rb").read()
        except OSError: continue
        if TOK.encode() in d or PAIR.encode() in d: hits.append(fp)
chk("⑦ 디스크 전체에 링크 토큰·페어링 URL 0건: %s" % hits, not hits)
shutil.rmtree(TMP, ignore_errors=True)
print("통과 %d · 실패 %d" % (P, F)); sys.exit(1 if F else 0)
