#!/usr/bin/env python3
"""웹 쓰기 폼 중복 제출 방지·성공 배너(1.10.2) 시험. 실행: python3 -I kit/tests/admin_web_writeform_test.py  (표준 라이브러리만, /tmp 아래만 쓴다)
가짜 member-limits(느리게 만들 수 있음)·member-list 를 실제 도우미가 실행하고 실제 웹 프로세스에 HTTP 를 보낸다. 같은 입력의 동시 두 번째 요청은 409, 성공 배너는 작업명·소요 초를 보이고 비밀은 없다."""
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

TMP = tempfile.mkdtemp(prefix="tst-lim-"); os.chmod(TMP, 0o755)
LIB = os.path.join(TMP, "libexec"); os.mkdir(LIB, 0o755)
for n in ("admin_common.py", "admin_pam.py"): shutil.copy(os.path.join(LIB_SRC, n), LIB); os.chmod(os.path.join(LIB, n), 0o644)
HELPER = os.path.join(TMP, "tst-admin-helper"); shutil.copy(HELPER_SRC, HELPER); os.chmod(HELPER, 0o755)
WEB = os.path.join(TMP, "tst-admin-web")
open(WEB, "w", encoding="utf-8").write(open(WEB_SRC, encoding="utf-8").read().replace("@@PFX@@", "tst").replace("@@BRAND@@", "TestBrand"))
spec = importlib.util.spec_from_file_location("admin_common", os.path.join(LIB, "admin_common.py")); C = importlib.util.module_from_spec(spec); spec.loader.exec_module(C)

PW = "pw-" + C.new_secret()[:14].lower() + "-Zq"; SECRET = C.new_secret(); RCODES = C.new_recovery_codes(2)
TOTP_FILE = os.path.join(TMP, "admin-totp"); AUDIT = os.path.join(TMP, "audit.log"); SOCK = os.path.join(TMP, "h.sock"); UID = os.getuid()
CD = os.path.join(TMP, "ctl"); os.mkdir(CD); LOCK = os.path.join(TMP, "maint.lock")
def write_totp(): C.dump_totp_file(TOTP_FILE, SECRET, [C.hash_recovery(c, os.urandom(16)) for c in RCODES], 0)
write_totp()
PAMMOD = os.path.join(TMP, "fakepam.py"); open(PAMMOD, "w").write("def authenticate(user, password, service):\n    return user == 'admin1' and password == %r\n" % PW); os.chmod(PAMMOD, 0o644)
XSS = '<script>alert(1)</script>'
LISTJSON = json.dumps({"members": [
    {"id": i, "email": i + "@example.org", "created": "2026-11-01T09:30:00Z", "state": "running", "container": "dev-" + i, "image": "CURRENT", "tmux": 0, "limits": None, "suspended": i == "bob"}
    for i in ("alice", "bob")]})
def flag(n): return os.path.join(CD, n)
ARGV, ALLV = os.path.join(CD, "argv.log"), os.path.join(CD, "all.log")
def put(name, text): open(os.path.join(CD, name), "w", encoding="utf-8").write(text)
GB = 2**30
def limdoc(i, running=True, usage=int(1.5 * GB)):
    return json.dumps({"id": i, "file": {"memory": "8g", "swap": "8g"}, "default": {"memory": "4g", "swap": "4g", "cpus": "2"}, "effective_file_or_default": {"memory": "8g", "swap": "8g", "cpus": "2"},
                       "container": {"state": "running", "memory_bytes": 8 * GB, "swap_bytes": 8 * GB, "cpus": 2.0} if running else None,
                       "usage": {"memory_bytes": usage} if running else None, "host": {"memory_bytes": 32 * GB, "cpus": 16}})
put("lim-alice.json", limdoc("alice")); put("lim-bob.json", limdoc("bob", False))
def sshst(pending=None, notes=(), streams=("0.0.0.0:22",), fw="active"):
    return json.dumps({"listening_ports": [22], "sshd_ports": [22], "socket_activation": True, "listen_streams": list(streams), "site_env_ssh_port": 22, "firewall": fw, "pending": pending,
                       "consistent": not notes, "notes": list(notes)}, ensure_ascii=False)
put("ssh-status.json", sshst())
def tool(name, body, mode=0o755):
    p = os.path.join(TMP, name); open(p, "w").write("#!/bin/sh\n" + body + "\n"); os.chmod(p, mode); return p
ML = tool("tst-member-list", f"cat <<'EOF'\n{LISTJSON}\nEOF")
LIM = tool("tst-member-limits", f'''echo "$*" >> {ALLV}
case "$1" in
get) [ -e {flag("getbad")} ] && {{ echo 'not json'; exit 0; }}; cat {CD}/lim-$2.json; exit 0;;
set|reset) echo "lim $*" >> {ARGV}
  [ -e {flag("slow")} ] && sleep 2
  [ -e {flag("fail")} ] && {{ echo "실패: 가짜 오류"; exit 1; }}
  [ -e {flag("rej")} ] && {{ echo "실패: 가짜 거부 {XSS}" >&2; exit 2; }}
  if [ "$1" = set ] && [ -e {flag("usage")} ]; then case " $* " in *" --allow-below-usage "*) ;; *) case " $* " in *" --memory "*) echo "실패: 새 메모리 한도가 현재 사용량보다 낮습니다" >&2; exit 3;; esac;; esac; fi
  echo "완료: 가짜 $*"; exit 0;;
esac
exit 2''')
SSH = tool("tst-ssh-port", f'''echo "$*" >> {ALLV}
case "$1" in
status) [ -e {flag("sbad")} ] && {{ echo 'not json'; exit 0; }}; cat {CD}/ssh-status.json; exit 0;;
plan) FW=$(cat {CD}/fw 2>/dev/null || echo active)
  if [ -e {flag("planrej")} ]; then printf '{{"ok":false,"port":%s,"old_port":22,"socket_activation":true,"firewall":"%s","actions":[],"errors":["포트 %s 는 이미 다른 서비스가 쓰고 있습니다 {XSS}"]}}\\n' "$2" "$FW" "$2"; exit 2; fi
  printf '{{"ok":true,"port":%s,"old_port":22,"socket_activation":true,"firewall":"%s","actions":["ssh.socket 드롭인을 옛·새 포트 둘 다로","방화벽 <b>규칙</b> 교체"],"errors":[]}}\\n' "$2" "$FW"; exit 0;;
apply|confirm|rollback) echo "ssh $*" >> {ARGV}
  [ -e {flag("fail")} ] && {{ echo "실패: 가짜 적용 오류"; exit 1; }}
  [ -e {flag("rej")} ] && {{ echo "거부: 가짜" >&2; exit 2; }}
  echo "처리했습니다: $*"; exit 0;;
esac
exit 2''')
def calls():
    try: return open(ARGV, encoding="utf-8").read().splitlines()
    except OSError: return []
def allv():
    try: return open(ALLV, encoding="utf-8").read().splitlines()
    except OSError: return []

args = ["--socket", SOCK, "--allow-uid", str(UID), "--admin-user", "admin1", "--audit-log", AUDIT, "--totp-file", TOTP_FILE, "--libexec", LIB, "--member-list", ML,
        "--member-limits", LIM, "--ssh-port", SSH, "--maint-lock", LOCK, "--pam-service", "tst-admin", "--fail-delay", "0", "--allow-test-hooks", "--pam-module", PAMMOD]
hout, herr = open(os.path.join(TMP, "hout"), "w"), open(os.path.join(TMP, "herr"), "w")
hp = subprocess.Popen([sys.executable, "-I", HELPER] + args, stdout=hout, stderr=herr, stdin=subprocess.DEVNULL)
for _ in range(100):
    c = socket.socket(socket.AF_UNIX)
    try: c.connect(SOCK); c.close(); break
    except OSError: c.close(); time.sleep(0.05)
def req(op, sid=None, a=None, via="local"):
    o = {"op": op, "src_ip": "10.0.0.5", "via": via}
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
# ⑩ 웹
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
    s = socket.socket(); s.settimeout(30); s.connect(("127.0.0.1", PORT)); s.sendall((f"{method} {path} HTTP/1.1\r\n" + "".join(f"{k}: {v}\r\n" for k, v in h) + "\r\n").encode() + body)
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
def audit_lines(): return [json.loads(l) for l in open(AUDIT).read().splitlines()]
def web_login(via=None):
    r = http("GET", "/login"); pre = ckval(r, "__Host-tstlc"); c0 = csrf_of(r)
    h = {"Content-Type": "application/x-www-form-urlencoded", "Origin": "https://" + HOST, "Cookie": f"__Host-tstlc={pre}"}
    if via: h["X-Admin-Via"] = via
    r = http("POST", "/login", h, urlencode(dict(user="admin1", password=PW, code=code_now(), csrf=c0)).encode())
    return f"__Host-tstadm={ckval(r, '__Host-tstadm')}", r
CK, r = web_login(); chk("⑩ 웹 로그인", r["status"] == 303)

def detail(i, ck=None): return http("GET", "/member/" + i, {"Cookie": ck or CK})
os.remove(ARGV) if os.path.exists(ARGV) else None
# ── 1) 정적: 쓰기 폼은 전부 method="post", GET 폼 없음, 공통 스크립트가 CSP 안에서 동작
WS = open(WEB_SRC, encoding="utf-8").read()
chk("① 소스의 모든 <form 은 method=\"post\" (읽기 GET 폼 없음 — 읽기 폼은 JS 대상이 아님)", WS.count("<form") == len(re.findall(r'<form[^>]*method="post"', WS)) and WS.count("<form") > 20)
js = http("GET", "/static/admin.js", {"Cookie": CK}); lg = http("GET", "/login")
chk("① admin.js: post 폼 제출 시 «적용 중…» + disabled, 로그인·로그아웃 폼 제외, 폼 재전송 방지", js["status"] == 200 and "form[method=post]" in js["body"] and "적용 중…" in js["body"] and "b.disabled=true" in js["body"] and "/login" in js["body"] and "e.preventDefault" in js["body"])
chk("① CSP 는 script-src 'self' — 인라인 핸들러 없이 외부 /static/admin.js 만 쓴다(onsubmit= 없음)", "script-src 'self'" in lg["h"]["content-security-policy"] and 'src="/static/admin.js"' in lg["body"] and "onsubmit=" not in WS and "onclick=" not in WS)
chk("① JS 없이도 기본 동작: 폼의 submit 버튼은 그대로(스크립트는 덧붙임만)", 'type="submit"' in detail("alice")["body"])

# ── 2) 성공 배너: 작업명·결과·소요 초·비밀 없음
da = detail("alice"); t_ = csrf_of(da)
r = post("/member/alice/limits-set", CK, csrf=t_, memory="8g", swap="", cpus="4")
m = re.search(r'<p class="msg ok" role="status"><b>([^<]*)</b> 완료했습니다 · 소요 (\d+\.\d)초', r["body"])
chk("② 한도 변경 성공: 초록 배너(msg ok)에 작업명·완료·소요 초", r["status"] == 200 and m and m.group(1) == "자원 한도 변경" and r["body"].index('class="msg ok"') < r["body"].index("<h2>"))
r = post("/member/alice/limits-reset", CK, csrf=t_); chk("② 한도 초기화 성공 배너", 'class="msg ok"' in r["body"] and "자원 한도 초기화" in r["body"])
chk("② 배너에는 비밀 값이 없다(암호·토큰·code)", not re.search(r"password|암호:|token", re.search(r'<p class="msg ok".*?</p>', r["body"]).group(0), re.I))
chk("② 실패는 배너 대신 오류(msg err) — 성공 배너 없음", 'class="msg ok"' not in post("/member/alice/limits-set", CK, csrf=t_, memory="8x")["body"])
chk("② DB 암호 교체·생성 배너 소스: ~/.pgpass 안내 한 줄(화면에 표시되지 않음)", "새 암호는 회원 ~/.pgpass 에만 저장되며 화면에 표시되지 않습니다." in WS and 'SVC_NAME[act]' in WS and '"db-rotate": "DB 암호 교체"' in WS)

# ── 3) 서버: 같은 세션·주소·입력의 처리 중 재요청은 409(더블클릭), 끝난 뒤·다른 입력은 통과
import threading
open(flag("slow"), "w").close(); n = len(calls()); res = []
def go(): res.append(post("/member/alice/limits-set", CK, csrf=t_, memory="9g"))
th = threading.Thread(target=go); th.start(); time.sleep(0.5)
r2 = post("/member/alice/limits-set", CK, csrf=t_, memory="9g")
r3 = post("/member/alice/limits-set", CK, csrf=t_, memory="10g")
th.join()
chk("③ 처리 중 같은 입력의 두 번째 요청 → 409(처리 중)·도구 호출 없음", r2["status"] == 409 and "이미 처리 중" in r2["body"])
chk("③ 첫 요청은 정상 완료(200·배너)이고 한도 도구는 같은 입력으로 한 번만 불림", res[0]["status"] == 200 and 'class="msg ok"' in res[0]["body"] and calls()[n:].count("lim set alice --memory 9g") == 1)
chk("③ 다른 입력(10g)은 같이 오면 통과", r3["status"] == 200)
os.remove(flag("slow")); r4 = post("/member/alice/limits-set", CK, csrf=t_, memory="9g")
chk("③ 끝난 뒤의 같은 요청은 막지 않는다(잠금 해제됨)", r4["status"] == 200)

for p_ in (wp, hp):   # 띄운 helper·web 프로세스를 남기지 않는다(run-all 의 남은 프로세스 경고)
    p_.terminate()
    try: p_.wait(3)
    except subprocess.TimeoutExpired: p_.kill(); p_.wait()
shutil.rmtree(TMP, ignore_errors=True)
print("통과 %d · 실패 %d" % (P, F)); sys.exit(1 if F else 0)
