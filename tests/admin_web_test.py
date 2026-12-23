#!/usr/bin/env python3
"""admin-web 시험(T4). 실행: python3 -I kit/tests/admin_web_test.py  (표준 라이브러리만, /tmp 아래만 쓴다)
가짜 도우미(유닛 소켓)를 띄우고 웹을 실제 프로세스로 실행해 HTTP 를 날 소켓으로 보낸다."""
import sys; sys.dont_write_bytecode = True
import json, os, re, secrets, shutil, socket, socketserver, stat, subprocess, tempfile, threading, time

HERE = os.path.dirname(os.path.abspath(__file__)); ROOT = os.path.dirname(os.path.dirname(HERE))
SRC = os.path.join(ROOT, "kit/tree/host/sbin/@@PFX@@-admin-web")
P = F = 0
def chk(name, cond):
    global P, F
    if cond: P += 1
    else: F += 1; print("실패:", name)

TMP = tempfile.mkdtemp(prefix="tst-web-"); os.chmod(TMP, 0o755)
WEB = os.path.join(TMP, "tst-admin-web")
open(WEB, "w", encoding="utf-8").write(open(SRC, encoding="utf-8").read().replace("@@PFX@@", "tst").replace("@@BRAND@@", "TestBrand"))
SOCK = os.path.join(TMP, "h.sock")
PW = "pw-" + secrets.token_hex(8); CODE = "%06d" % secrets.randbelow(10**6); SC = "%06d" % secrets.randbelow(10**6)
SID = secrets.token_urlsafe(32)[:43]; assert len(SID) == 43
XSS = '<script>alert(1)</script>"><img src=x onerror=alert(2)>'

# ── 가짜 도우미 ──
CALLS = []; MODE = {"garbage": False}; SESS = set()
class FH(socketserver.StreamRequestHandler):
    def handle(self):
        r = json.loads(self.rfile.readline()); CALLS.append(r)
        if MODE["garbage"]: self.wfile.write(b"not json\n"); return
        op, a, sid = r["op"], r.get("args") or {}, r.get("sid")
        no = {"ok": False, "error": "no_session", "msg": "x"}
        if op == "login":
            u = a.get("user")
            if u == "blockme": o = {"ok": False, "error": "blocked", "msg": "x", "retry_after": 600}
            elif u == "noenroll": o = {"ok": False, "error": "totp_not_enrolled", "msg": "x"}
            elif u == "admin1" and a.get("password") == PW and a.get("code") == CODE: SESS.add(SID); o = {"ok": True, "result": {"sid": SID, "idle_timeout": 1800, "abs_timeout": 28800}}
            else: o = {"ok": False, "error": "auth_failed", "msg": "x"}
        elif sid not in SESS: o = no
        elif op == "logout": SESS.discard(sid); o = {"ok": True, "result": {}}
        elif op == "session.check": o = {"ok": True, "result": {"user": "admin1", "via": r["via"], "idle_remaining": 1, "abs_remaining": 1, "stepup_remaining": 0}}
        elif op == "stepup": o = {"ok": True, "result": {"stepup_ttl": 120}} if a.get("code") == SC else {"ok": False, "error": "stepup_failed", "msg": "x", "session_ended": False}
        elif op == "member.list": o = {"ok": True, "result": {"data": {"members": [{"id": "alice", "email": "alice@example.com", "state": "active"}, {"id": XSS, "email": XSS, "state": None}]}}}
        else: o = {"ok": False, "error": "unknown_op", "msg": "x"}
        self.wfile.write(json.dumps(o).encode() + b"\n")
class FS(socketserver.ThreadingMixIn, socketserver.UnixStreamServer): daemon_threads = True
fake = FS(SOCK, FH); threading.Thread(target=fake.serve_forever, daemon=True).start()

with socket.socket() as s: s.bind(("127.0.0.1", 0)); PORT = s.getsockname()[1]
HOST = f"adm.test:{PORT}"
OUT = open(os.path.join(TMP, "out"), "w"); ERR = open(os.path.join(TMP, "err"), "w")
proc = subprocess.Popen([sys.executable, "-I", WEB, "--port", str(PORT), "--socket", SOCK, "--allow-host", HOST, "--allow-host", f"localhost:{PORT}", "--deadline", "2"],
                        stdout=OUT, stderr=ERR, stdin=subprocess.DEVNULL)
for _ in range(100):
    try: socket.create_connection(("127.0.0.1", PORT), 1).close(); break
    except OSError: time.sleep(0.05)

# ── 날 HTTP 클라이언트 ──
ALL = []
def http(method="GET", path="/", headers=None, body=b"", host=HOST, src=None, raw_head=None, timeout=8, record=True):
    h = [] if host is None else [("Host", host)]
    h += list((headers or {}).items())
    if body or method == "POST":
        if not any(k.lower() == "content-length" for k, _ in h): h.append(("Content-Length", str(len(body))))
    data = raw_head if raw_head is not None else (f"{method} {path} HTTP/1.1\r\n" + "".join(f"{k}: {v}\r\n" for k, v in h) + "\r\n").encode() + body
    s = socket.socket()
    if src: s.bind((src, 0))
    s.settimeout(timeout)
    try:
        s.connect(("127.0.0.1", PORT)); s.sendall(data); buf = b""
        while True:
            try: c = s.recv(65536)
            except OSError: break
            if not c: break
            buf += c
    finally: s.close()
    head, _, b = buf.partition(b"\r\n\r\n")
    lines = head.decode("latin-1").split("\r\n")
    status = int(lines[0].split()[1]) if lines and lines[0].startswith("HTTP/") else 0
    hd = {}; sc = []
    for l in lines[1:]:
        k, _, v = l.partition(":"); k = k.strip().lower(); v = v.strip()
        if k == "set-cookie": sc.append(v)
        else: hd[k] = v
    r = {"status": status, "h": hd, "cookies": sc, "body": b.decode("utf-8", "replace")}
    if record and status: ALL.append(r)
    return r
def form(**kw):
    from urllib.parse import urlencode
    return urlencode(kw).encode(), {"Content-Type": "application/x-www-form-urlencoded", "Origin": "https://" + HOST}
def post(path, cookies="", src=None, origin=True, **kw):
    b, h = form(**kw)
    if not origin: h.pop("Origin")
    if cookies: h["Cookie"] = cookies
    return http("POST", path, h, b, src=src)
def get_csrf(r): m = re.search(r'name="csrf" value="([^"]+)"', r["body"]); return m.group(1) if m else ""
def ck(r, name):
    for c in r["cookies"]:
        if c.startswith(name + "="): return c
    return None
def val(c): return c.split(";")[0].split("=", 1)[1]
def nlogin(): return sum(1 for c in CALLS if c["op"] == "login")

# ── 로그인 화면 ──
r = http("GET", "/login")
pre = ck(r, "__Host-tstlc"); csrf0 = get_csrf(r)
chk("로그인 화면 200·한국어·폼", r["status"] == 200 and 'lang="ko"' in r["body"] and 'name="password" type="password"' in r["body"] and 'name="code"' in r["body"])
chk("로그인 전 쿠키 속성", pre and all(x in pre for x in ("HttpOnly", "Secure", "SameSite=Strict", "Path=/")) and csrf0)
chk("GET / 는 /status(개요)로", http("GET", "/")["h"].get("location") == "/status")
chk("세션 없이 /members → /login(도우미 호출 없음)", http("GET", "/members")["h"].get("location") == "/login" and not any(c["op"] == "member.list" for c in CALLS))

# ── CSRF·Origin (로그인) ──
pc = f"__Host-tstlc={val(pre)}"; n0 = nlogin()
r = post("/login", pc, user="admin1", password=PW, code=CODE, csrf="")
chk("CSRF 없음 → 403·도우미 호출 없음", r["status"] == 403 and nlogin() == n0)
r = post("/login", pc, user="admin1", password=PW, code=CODE, csrf="x" * 40)
chk("CSRF 틀림 → 403", r["status"] == 403 and nlogin() == n0)
r = post("/login", "", user="admin1", password=PW, code=CODE, csrf=csrf0)
chk("로그인 전 쿠키 없이 CSRF 만 → 403", r["status"] == 403 and nlogin() == n0)
other = http("GET", "/login"); oc = f"__Host-tstlc={val(ck(other, '__Host-tstlc'))}"
chk("다른 쿠키의 CSRF 토큰 → 403", post("/login", oc, user="admin1", password=PW, code=CODE, csrf=csrf0)["status"] == 403 and nlogin() == n0)
b, h = form(user="admin1", password=PW, code=CODE, csrf=csrf0); h["Cookie"] = pc
for name, oh in (("Origin 다름", {"Origin": "https://evil.test"}), ("Origin http", {"Origin": "http://" + HOST}), ("Origin null", {"Origin": "null"}), ("Origin 에 경로 덧붙임", {"Origin": "https://" + HOST + "/x"})):
    hh = dict(h); hh.update(oh); chk(f"{name} → 403", http("POST", "/login", hh, b)["status"] == 403)
hh = dict(h); hh.pop("Origin"); chk("Origin·Referer 모두 없음 → 403", http("POST", "/login", hh, b)["status"] == 403)
hh["Referer"] = "https://evil.test/login"; chk("Referer 출처 다름 → 403", http("POST", "/login", hh, b)["status"] == 403)
chk("거부된 요청은 전부 도우미 로그인 호출 0건", nlogin() == n0)

# ── 로그인 실패 표시 ──
r = post("/login", pc, user="admin1", password="wrong", code=CODE, csrf=csrf0)
chk("로그인 실패 401·통일 문구·세션 쿠키 없음", r["status"] == 401 and "비밀번호 또는 코드가 틀렸습니다" in r["body"] and not ck(r, "__Host-tstadm"))
pc2 = f"__Host-tstlc={val(ck(r, '__Host-tstlc'))}"; csrf2 = get_csrf(r)
chk("실패 화면 폼은 새 CSRF", csrf2 and csrf2 != csrf0)
chk("blocked → 429 안내", post("/login", pc2, user="blockme", password="x", code="1", csrf=csrf2)["status"] == 429)
chk("totp_not_enrolled → 등록 필요 안내", "등록" in post("/login", pc2, user="noenroll", password="x", code="1", csrf=csrf2)["body"])

# ── 정상 흐름: 로그인→목록→step-up→로그아웃 ──
CALLS.clear()
b, h = form(user="admin1", password=PW, code=CODE, csrf=csrf0); h.update({"Cookie": pc, "X-Admin-Client-IP": "203.0.113.7", "X-Admin-Via": "lan"})
r = http("POST", "/login", b and h and h, b)
sc = ck(r, "__Host-tstadm")
chk("로그인 성공 → 303 /status(개요)", r["status"] == 303 and r["h"].get("location") == "/status" and sc)
chk("세션 쿠키 HttpOnly·Secure·SameSite=Strict", sc and all(x in sc for x in ("HttpOnly", "Secure", "SameSite=Strict", "Path=/")) and val(sc) == SID)
chk("Caddy 헤더(127.0.0.1 연결)의 IP·경로가 도우미로 전달", CALLS[0]["src_ip"] == "203.0.113.7" and CALLS[0]["via"] == "lan")
chk("로그인 전 쿠키는 지움", any(c.startswith("__Host-tstlc=;") and "Max-Age=0" in c for c in r["cookies"]))
sck = f"__Host-tstadm={SID}"
r = http("GET", "/members", {"Cookie": sck, "X-Admin-Client-IP": "203.0.113.7", "X-Admin-Via": "lan"})
chk("회원 목록 200·ID 링크·이메일은 목록에 없음(T7)", r["status"] == 200 and 'href="/member/alice"' in r["body"] and "alice@example.com" not in r["body"] and "이메일" not in r["body"] and "<th>상태</th>" in r["body"])
chk("XSS: 회원 이름의 <script> 이스케이프", "<script>alert" not in r["body"] and "&lt;script&gt;alert(1)&lt;/script&gt;" in r["body"] and "<img src=x" not in r["body"])
chk("세션 ID 가 도우미로 전달(웹이 판단하지 않음)", [c for c in CALLS if c["op"] == "member.list"][-1]["sid"] == SID and all(c["sid"] == SID for c in CALLS[-2:]))
chk("None 값은 -", '">-</td>' in r["body"] and "<td>-</td>" in re.sub(r' data-label="[^"]*"', "", r["body"]))
csrf_s = get_csrf(r)
r = http("GET", "/stepup", {"Cookie": sck}); chk("step-up 화면", r["status"] == 200 and 'name="code"' in r["body"] and "30초" in r["body"])
chk("step-up 화면은 로그인과 같은 가운데 카드(.card 안에 제목·안내·폼, 폼에 narrow 없음)", re.search(r'<div class="card"><h1>재확인</h1>(?:(?!</div>).)*<form method="post" action="/stepup" autocomplete="off">', r["body"], re.S) is not None and 'class="narrow"' not in r["body"])
r = post("/stepup", sck, csrf=csrf_s, code="000000"); chk("step-up 실패 401", r["status"] == 401 and "틀렸습니다" in r["body"])
r = post("/stepup", sck, csrf="bad", code=SC); chk("step-up CSRF 틀림 403·도우미 stepup 호출 없음", r["status"] == 403 and sum(1 for c in CALLS if c["op"] == "stepup") == 1)
r = post("/stepup", sck, csrf=csrf_s, code=SC); chk("step-up 성공", r["status"] == 200 and "재확인되었습니다" in r["body"])
r = post("/logout", sck, csrf="bad"); chk("로그아웃 CSRF 틀림 403·세션 유지", r["status"] == 403 and SID in SESS)
r = post("/logout", sck, csrf=csrf_s)
chk("로그아웃 → 303 /login·쿠키 삭제·도우미 세션 폐기", r["status"] == 303 and r["h"].get("location") == "/login" and any(c.startswith("__Host-tstadm=;") and "Max-Age=0" in c for c in r["cookies"]) and SID not in SESS)
r = http("GET", "/members", {"Cookie": sck}); chk("폐기된 세션 → 도우미 no_session → 쿠키 삭제·로그인", r["status"] == 303 and r["h"].get("location") == "/login" and any("Max-Age=0" in c for c in r["cookies"]))
chk("형식이 틀린 세션 쿠키는 도우미 호출 없이 로그인으로", (lambda n: http("GET", "/members", {"Cookie": "__Host-tstadm=short"})["status"] == 303 and len(CALLS) == n)(len(CALLS)))
SESS.add(SID); n = len(CALLS)
chk("같은 이름 쿠키 중복은 무시", http("GET", "/members", {"Cookie": f"__Host-tstadm={SID}; __Host-tstadm={SID}"})["status"] == 303 and len(CALLS) == n)

# ── Host 변조 ──
chk("Host 다름 → 421", http("GET", "/login", host="evil.test")["status"] == 421)
chk("Host 포트 다름 → 421", http("GET", "/login", host="adm.test:1")["status"] == 421)
chk("Host 없음 → 400", http("GET", "/login", host=None)["status"] == 400)
chk("Host 이중 → 400", http("GET", "/login", raw_head=f"GET /login HTTP/1.1\r\nHost: {HOST}\r\nHost: evil.test\r\n\r\n".encode())["status"] == 400)
chk("Host 대소문자 무관 통과", http("GET", "/login", host=HOST.upper())["status"] == 200)
chk("허용 목록의 localhost 통과", http("GET", "/login", host=f"localhost:{PORT}")["status"] == 200)
chk("421 이후 로그인 호출 0건(Host 변조 POST)", (lambda n: (http("POST", "/login", {"Content-Length": "0"}, host="evil.test")["status"], len(CALLS) == n)[1])(len(CALLS)))

# ── IP·경로 헤더 위조 ──
def last_who(hd, src=None):
    n = len(CALLS); http("GET", "/members", dict({"Cookie": sck}, **hd), src=src)
    return (CALLS[-1]["src_ip"], CALLS[-1]["via"]) if len(CALLS) > n else None
chk("X-Forwarded-For 는 무시", last_who({"X-Forwarded-For": "9.9.9.9"}) == ("127.0.0.1", "local"))
chk("127.0.0.1 연결의 X-Admin-Client-IP·Via 는 신뢰", last_who({"X-Admin-Client-IP": "198.51.100.4", "X-Admin-Via": "public"}) == ("198.51.100.4", "public"))
chk("형식이 틀린 IP 는 연결 상대 주소", last_who({"X-Admin-Client-IP": "not-an-ip", "X-Admin-Via": "x"}) == ("127.0.0.1", "local"))
chk("IPv6 범위 지정자(%)는 거부", last_who({"X-Admin-Client-IP": "fe80::1%eth0"}) == ("127.0.0.1", "local"))
chk("IP 목록(쉼표) 거부", last_who({"X-Admin-Client-IP": "1.1.1.1, 2.2.2.2"}) == ("127.0.0.1", "local"))
try:
    w = last_who({"X-Admin-Client-IP": "9.9.9.9", "X-Admin-Via": "public", "X-Forwarded-For": "8.8.8.8"}, src="127.0.0.2")
except OSError: w = "skip"
if w != "skip": chk("직접 연결 상대가 127.0.0.1 이 아니면 헤더 무시(덮어씀)", w == ("127.0.0.2", "local"))
else: print("건너뜀: 127.0.0.2 로 바인딩 불가")

# ── M4(1.17.0): --unix 유닉스 소켓 모드 — 소켓 연결만 X-Admin-* 를 믿고, TCP 리스너는 없다 ──
UP = os.path.join(TMP, "wsd", "web.sock"); os.makedirs(os.path.dirname(UP), mode=0o750)
def ustart():
    p = subprocess.Popen([sys.executable, "-I", WEB, "--unix", UP, "--socket", SOCK, "--allow-host", HOST, "--deadline", "2"], stdout=OUT, stderr=ERR, stdin=subprocess.DEVNULL)
    for _ in range(600):      # 최대 30초(병렬 시험 부하에서도 기동을 기다린다)
        if os.path.exists(UP) and stat.S_ISSOCK(os.lstat(UP).st_mode):
            try: (lambda c: (c.connect(UP), c.close()))(socket.socket(socket.AF_UNIX)); break
            except OSError: pass
        if p.poll() is not None: break
        time.sleep(0.05)
    return p
def uwho(hd):
    n = len(CALLS); c = socket.socket(socket.AF_UNIX); c.settimeout(8); c.connect(UP)
    c.sendall(("GET /members HTTP/1.1\r\n" + "".join(f"{k}: {v}\r\n" for k, v in dict({"Host": HOST, "Cookie": sck}, **hd).items()) + "\r\n").encode())
    while True:
        try: d = c.recv(65536)
        except OSError: break
        if not d: break
    c.close()
    return (CALLS[-1]["src_ip"], CALLS[-1]["via"]) if len(CALLS) > n else None
up = ustart()
chk("unix: 소켓 생성·권한 0660", up.poll() is None and stat.S_ISSOCK(os.lstat(UP).st_mode) and stat.S_IMODE(os.lstat(UP).st_mode) == 0o660)
chk("unix: 소켓 연결의 X-Admin-Client-IP·Via 는 신뢰(Caddy 가 덮어씀)", uwho({"X-Admin-Client-IP": "198.51.100.9", "X-Admin-Via": "public"}) == ("198.51.100.9", "public"))
chk("unix: 헤더 없으면 127.0.0.1·local(소켓 직접 = root·caddy 만)", uwho({}) == ("127.0.0.1", "local"))
up.kill(); up.wait(5)
up = ustart(); chk("unix: 지난 실행이 남긴 소켓은 지우고 다시 듣는다", up.poll() is None and uwho({"X-Admin-Via": "lan"}) == ("127.0.0.1", "lan"))
up.terminate(); up.wait(5); os.unlink(UP); open(UP, "w").write("keep")
up = ustart(); up.wait(10)
chk("unix: 그 경로가 소켓이 아닌 파일이면 지우지 않고 멈춤", up.returncode not in (0, None) and open(UP).read() == "keep")

# ── 보안 헤더 ──
need = {"cache-control": "no-store", "x-content-type-options": "nosniff", "x-frame-options": "DENY", "referrer-policy": "same-origin"}
bad = [(r["status"], k) for r in ALL for k, v in need.items() if r["h"].get(k) != v]
chk("모든 응답에 보안 헤더(%d건 검사)" % len(ALL), not bad)
csps = {r["h"].get("content-security-policy", "") for r in ALL}
chk("CSP default-src 'self'·frame-ancestors none, 모든 응답 동일", len(csps) == 1 and "default-src 'self'" in csps.copy().pop() and "frame-ancestors 'none'" in csps.copy().pop() and "unsafe-inline" not in csps.copy().pop())
pages = [r["body"] for r in ALL if r["h"].get("content-type", "").startswith("text/html") and r["body"]]
chk("인라인 스크립트·스타일·이벤트 속성 0건", pages and not any(re.search(r"<script(?![^>]*\bsrc=)|<style|<[^>]*\sstyle=|<[^>]*\son[a-z]+=", p) for p in pages))
chk("1.14 파비콘(data: SVG)·theme-color 라이트/다크 2개·제목 «화면명 · 브랜드 관리», 모든 HTML", pages and all('<link rel="icon" href="data:image/svg+xml,' in p and p.count('name="theme-color"') == 2 and re.search(r"<title>[^<]+ · [^<]+ 관리</title>", p) for p in pages))
chk("1.14 CSP 가 data: 이미지(파비콘)만 추가로 허용·script/style 은 self 뿐", "img-src 'self' data:" in csps.copy().pop() and "script-src 'self';" in csps.copy().pop() and "style-src 'self';" in csps.copy().pop())
rm = http("GET", "/members", {"Cookie": sck, "X-Admin-Client-IP": "203.0.113.7", "X-Admin-Via": "lan"})["body"]
chk("1.15 현재 메뉴(서버 렌더): 그룹 aria-current=true·탭 aria-current=page 1개·표는 data-label 카드 표시", rm.count('aria-current="page"') == 1 and '<a href="/members" aria-current="true">회원</a>' in rm and '<a href="/members" aria-current="page">목록</a>' in rm and 'class="scroll cards"' in rm and 'data-label="ID"' in rm)
chk("1.15 메뉴: 5그룹 순서·계정 영역(재확인 링크·로그아웃·테마)·건너뛰기 링크·main id·nav 이름", re.findall(r'<nav class="grp" aria-label="주 메뉴">(.*?)</nav>', rm, re.S) != [] and re.findall(r'>([^<]+)</a>', re.search(r'<nav class="grp"[^>]*>(.*?)</nav>', rm, re.S).group(1)) == ["개요", "회원", "공개", "서버", "접근·기록"]
    and '<div class="acct"><a href="/stepup">재확인</a><form class="inline" method="post" action="/logout">' in rm and 'data-theme-toggle' in rm and '<a class="skip" href="#main">' in rm and '<main id="main">' in rm and '<nav class="sub" aria-label="하위 메뉴"><a href="/members" aria-current="page">목록</a><a href="/members/new">등록</a></nav>' in rm)
chk("1.15 재확인은 메뉴 그룹에 없고 주소는 그대로(/stepup 200)", 'href="/stepup"' in rm and rm.count('href="/stepup"') == 1)
css, js = http("GET", "/static/admin.css"), http("GET", "/static/admin.js")
chk("정적 파일 내장·형식", css["status"] == 200 and css["h"]["content-type"].startswith("text/css") and js["status"] == 200 and "javascript" in js["h"]["content-type"])
cssx = css["body"].replace("url(/static/pretendard.woff2)", "")      # 같은 출처 글꼴 하나만 허용
chk("외부 CDN·폰트·이미지 참조 0건(같은 출처 글꼴만)", not re.search(r"https?://|@import|url\(", cssx + js["body"] + "".join(pages)))
th, fn = http("GET", "/static/theme.js"), http("GET", "/static/pretendard.woff2")
if shutil.which("node"):      # 정적 JS 문법 오류를 놓치지 않는다(이 환경에 node 가 없으면 건너뜀)
    for nm, body in (("admin.js", js["body"]), ("theme.js", http("GET", "/static/theme.js")["body"])):
        pth = os.path.join(TMP, nm); open(pth, "w", encoding="utf-8").write(body)
        chk(f"{nm} 문법(node --check)", subprocess.run(["node", "--check", pth], capture_output=True).returncode == 0)
chk("테마 스크립트 제공·글꼴 경로 응답(설치 전 시험 환경에서는 빈 본문 가능)", th["status"] == 200 and "javascript" in th["h"]["content-type"] and fn["status"] == 200 and fn["h"]["content-type"].startswith("font/woff2"))
chk("글꼴만 캐시 허용, 나머지는 no-store", "max-age" in fn["h"].get("cache-control", "") and css["h"].get("cache-control") == "no-store")
chk("라이트/다크 전환 버튼과 터미널식 블록 마크업", any("data-theme-toggle" in p for p in pages))
chk("라이트·다크·모바일 폭 CSS", "prefers-color-scheme:dark" in css["body"] and "max-width:34rem" in css["body"] and "--primary" in css["body"])

# ── 메서드·경로 ──
for m in ("PUT", "DELETE", "PATCH", "OPTIONS", "HEAD"):
    r = http(m, "/members", {"Cookie": sck}); chk(f"{m} → 405", r["status"] == 405 and "GET" in r["h"].get("allow", ""))
chk("POST /members → 405", post("/members", sck, csrf="x")["status"] == 405)
chk("GET /logout → 405", http("GET", "/logout")["status"] == 405)
chk("POST 정적 → 405", post("/static/admin.css", csrf="x")["status"] == 405)
chk("TRACE → 405 계열", http("TRACE", "/login")["status"] in (405, 501))
for p in ("/static/../login", "//login", "/%2e%2e/etc/passwd", "/login/", "/Login", "/static/", "/static/admin.css/", "/members%00", "/..%2f", "/" + "a" * 5000, "/\\login"):
    r = http("GET", p); chk(f"경로 변형 404: {p[:20]}", r["status"] in (404, 400, 414) and "<form" not in r["body"])
chk("쿼리 문자열은 무시", http("GET", "/login?x=" + "<script>")["status"] == 200)

# ── 본문 크기·형식·느린 요청 ──
n = len(CALLS)
chk("Content-Length 초과 → 400", post("/login", pc, csrf=csrf0, user="a" * 6000)["status"] == 400)
chk("거대 본문 실제 전송도 거부·서비스 유지", http("POST", "/login", {"Content-Type": "application/x-www-form-urlencoded", "Origin": "https://" + HOST}, b"a=" + b"b" * 2_000_000)["status"] in (400, 0) and http("GET", "/login")["status"] == 200)
chk("chunked 거부", http("POST", "/login", {"Transfer-Encoding": "chunked", "Content-Type": "application/x-www-form-urlencoded", "Origin": "https://" + HOST}, b"0\r\n\r\n")["status"] == 400)
chk("Content-Length 이중 거부", http("POST", "/login", raw_head=f"POST /login HTTP/1.1\r\nHost: {HOST}\r\nContent-Length: 1\r\nContent-Length: 1\r\nContent-Type: application/x-www-form-urlencoded\r\nOrigin: https://{HOST}\r\n\r\na".encode())["status"] == 400)
chk("Content-Type 다름 거부", http("POST", "/login", {"Content-Type": "application/json", "Origin": "https://" + HOST}, b"{}")["status"] == 400)
chk("중복 필드 거부", http("POST", "/login", {"Content-Type": "application/x-www-form-urlencoded", "Origin": "https://" + HOST, "Cookie": pc}, f"csrf={csrf0}&csrf={csrf0}".encode())["status"] == 400)
chk("깨진 UTF-8 본문 거부", http("POST", "/login", {"Content-Type": "application/x-www-form-urlencoded", "Origin": "https://" + HOST}, b"user=%ff%fe&x=\xff")["status"] == 400)
chk("위 요청들은 도우미 호출 0건", len(CALLS) == n)
def slow(parts, pause):
    s = socket.create_connection(("127.0.0.1", PORT)); s.settimeout(10); t0 = time.time()
    try:
        for p in parts:
            s.sendall(p); time.sleep(pause)
        while True:
            c = s.recv(1024)
            if not c: break
    except OSError: pass
    finally: s.close()
    return time.time() - t0
t = slow([b"GET /login HTTP/1.1\r\n"] + [b"X: 1\r\n"] * 30, 0.4)
chk("느린 헤더(slowloris)는 DEADLINE 근처에서 끊김(%.1fs)" % t, t < 6)
t = slow([f"POST /login HTTP/1.1\r\nHost: {HOST}\r\nContent-Length: 50\r\nContent-Type: application/x-www-form-urlencoded\r\nOrigin: https://{HOST}\r\n\r\n".encode()] + [b"a"] * 30, 0.4)
chk("느린 본문도 끊김(%.1fs)" % t, t < 6)
socks = []
try:
    for _ in range(40): socks.append(socket.create_connection(("127.0.0.1", PORT)))
    time.sleep(0.3); r = http("GET", "/login", timeout=4)
    chk("동시 연결 상한 초과는 503 (%s)" % r["status"], r["status"] == 503)
finally:
    for s in socks: s.close()
time.sleep(0.5); chk("연결을 닫으면 복구", http("GET", "/login")["status"] == 200)

# ── 도우미 이상 ──
MODE["garbage"] = True
r = http("GET", "/members", {"Cookie": sck}); chk("도우미가 JSON 아닌 답 → 503·내용 노출 없음", r["status"] == 503 and "not json" not in r["body"])
MODE["garbage"] = False
fake.shutdown(); fake.server_close(); os.unlink(SOCK)
r = http("GET", "/members", {"Cookie": sck}); chk("도우미 없음 → 503 안내", r["status"] == 503 and "도우미" in r["body"])
chk("도우미 없어도 로그인 화면·정적 파일은 동작", http("GET", "/login")["status"] == 200 and http("GET", "/static/admin.js")["status"] == 200)
chk("웹 프로세스 생존", proc.poll() is None)

# ── 비밀 로그 0건 ──
proc.terminate(); proc.wait(5); OUT.close(); ERR.close()
logs = open(OUT.name).read() + open(ERR.name).read()
bodies = "".join(r["body"] for r in ALL)
_cssjs = css["body"] + js["body"] + "".join(pages)
chk("1.14 화면·CSS·JS 에 특정 운영 환경 단어 0건(브랜드는 설치 값만)", not re.search("|".join(("kun" + "ion", "k-" + "union", "ai-" + "club", "AI " + "Club", "kstar" + "tup")), _cssjs, re.I))
chk("로그에 비밀번호·코드·세션 ID·CSRF 0건", not any(x in logs for x in (PW, CODE, SC, SID, csrf0, "Traceback")))
chk("화면에 비밀번호·코드·세션 ID 0건", not any(x in bodies for x in (PW, CODE, SC, SID)))
chk("로그는 고정 문구뿐(줄 수 적음)", 0 < len(logs.splitlines()) < 400)
shutil.rmtree(TMP, ignore_errors=True)
print(f"결과: 통과 {P} · 실패 {F}"); sys.exit(1 if F else 0)
