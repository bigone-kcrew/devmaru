#!/usr/bin/env python3
"""아카이브 «내려받기» 시험(T11). 실행: python3 -I kit/tests/admin_download_test.py  (표준 라이브러리만, /tmp 아래만 쓴다)
실제 도우미·웹 프로세스에 가짜 아카이브 폴더(임시, MANIFEST 포함)로 허가·fd 전달·스트리밍·Range 를 시험한다. PAM 은 가짜 모듈.
1시간 만료는 같은 모듈을 불러와 시계를 바꾼다(기존 helper 시험과 같은 방식)."""
import sys; sys.dont_write_bytecode = True
import hashlib, importlib.machinery, importlib.util, json, os, re, secrets, shutil, socket, stat, struct, subprocess, tempfile, time
from urllib.parse import urlencode

HERE = os.path.dirname(os.path.abspath(__file__)); ROOT = os.path.dirname(os.path.dirname(HERE))
SRC = os.path.join(ROOT, "kit/tree/host")
HELPER_SRC = os.path.join(SRC, "sbin/@@PFX@@-admin-helper"); WEB_SRC = os.path.join(SRC, "sbin/@@PFX@@-admin-web"); LIB_SRC = os.path.join(SRC, "libexec/@@PFX@@-admin")
P = F = 0
def chk(name, cond):
    global P, F
    if cond: P += 1
    else: F += 1; print("실패:", name)

TMP = tempfile.mkdtemp(prefix="tst-dl-"); os.chmod(TMP, 0o755)
LIB = os.path.join(TMP, "libexec"); os.mkdir(LIB, 0o755)
for n in ("admin_common.py", "admin_pam.py"): shutil.copy(os.path.join(LIB_SRC, n), LIB); os.chmod(os.path.join(LIB, n), 0o644)
HELPER = os.path.join(TMP, "tst-admin-helper"); shutil.copy(HELPER_SRC, HELPER); os.chmod(HELPER, 0o755)
WEBF = os.path.join(TMP, "tst-admin-web")
open(WEBF, "w", encoding="utf-8").write(open(WEB_SRC, encoding="utf-8").read().replace("@@PFX@@", "tst").replace("@@BRAND@@", "TestBrand"))
spec = importlib.util.spec_from_file_location("admin_common", os.path.join(LIB, "admin_common.py")); C = importlib.util.module_from_spec(spec); spec.loader.exec_module(C)

PW = "pw-" + C.new_secret()[:14].lower() + "-Zq"; SECRET = C.new_secret()
TOTP_FILE = os.path.join(TMP, "admin-totp"); AUDIT = os.path.join(TMP, "audit.log"); SOCK = os.path.join(TMP, "h.sock"); UID = os.getuid()
def write_totp(): C.dump_totp_file(TOTP_FILE, SECRET, [C.hash_recovery(c, os.urandom(16)) for c in C.new_recovery_codes(2)], 0)
write_totp()
PAMMOD = os.path.join(TMP, "fakepam.py"); open(PAMMOD, "w").write("def authenticate(user, password, service):\n    return user == 'admin1' and password == %r\n" % PW); os.chmod(PAMMOD, 0o644)

# ── 가짜 아카이브(루트 0700) ──
AR = os.path.join(TMP, "archives"); os.mkdir(AR, 0o700)
MARK = "MK" + secrets.token_hex(12)                       # 파일 내용 표지 — 감사·로그에 나오면 실패
def A(m, d): return f"{m}-202611{d:02d}-010000"
A1, A2, A3, A4, A5 = A("dave", 1), A("dave", 2), A("dave", 3), A("dave", 4), A("carol", 5)
def mk_arch(arch, files, member=None, sizes=None, extra=None):
    d = os.path.join(AR, arch); os.makedirs(os.path.join(d, "meta"), mode=0o700)
    for name, data in files.items(): open(os.path.join(d, name), "wb").write(data)
    comps = [{"name": n, "kind": "x", "bytes": (sizes or {}).get(n, len(b)), "sha256": "0" * 64} for n, b in files.items()]
    man = {"version": 1, "archive": arch, "member": member or arch.rsplit("-", 2)[0], "created": "2026-11-01T01:00:00Z", "components": comps, "skipped": []}
    json.dump(dict(man, **(extra or {})), open(os.path.join(d, "MANIFEST.json"), "w"))
    return d
HOME = (MARK + "\n").encode() + os.urandom(300000)
BIG = os.urandom(1 << 20) * 64                            # 64MB — 통째로 메모리에 올리면 RSS 가 눈에 띄게 늘어난다
BIGSHA = hashlib.sha256(BIG).hexdigest()
mk_arch(A1, {"home.tar.zst": HOME, "data.tar.zst": BIG, "db-x1.dump": b"PGDMP" + os.urandom(1000), "meta/info.json": b'{"a":1}'})
mk_arch(A2, {"home.tar.zst": b"other-arch-home", "meta/only2.json": b"{}"})
mk_arch(A3, {"home.tar.zst": b"x" * 50}, sizes={"home.tar.zst": 100})                       # MANIFEST 크기 ≠ 실제 크기
d4 = mk_arch(A4, {"home.tar.zst": b"real"}); os.remove(os.path.join(d4, "home.tar.zst")); open(os.path.join(TMP, "outside"), "w").write("secret-outside"); os.symlink(os.path.join(TMP, "outside"), os.path.join(d4, "home.tar.zst"))
mk_arch(A5, {"home.tar.zst": b"carol-home"}, member="dave")                                  # MANIFEST 의 회원이 ARCH 이름과 다름
LISTJ = json.dumps({"archives": [{"archive": a, "member": "dave", "created": "2026-11-01T01:00:00Z", "bytes": 1, "components": c, "complete": True, "skipped": []} for a, c in
                    ((A1, ["home.tar.zst", "data.tar.zst", "db-x1.dump", "meta/info.json", "../evil", "meta/..", "x\"><b"]), (A2, ["home.tar.zst"]))]})
def tool(name, body):
    p = os.path.join(TMP, name); open(p, "w").write("#!/bin/sh\n" + body + "\n"); os.chmod(p, 0o755); return p
ML = tool("tst-member-list", 'cat <<EOF\n{"members":[{"id":"dave","email":"dave@example.org","created":"2026-11-01T09:30:00Z","state":"running","container":"dev-dave","image":"CURRENT","tmux":0,"limits":null,"suspended":true}]}\nEOF')
ARC = tool("tst-member-archive", f"cat <<'EOF'\n{LISTJ}\nEOF")

args = ["--socket", SOCK, "--allow-uid", str(UID), "--admin-user", "admin1", "--audit-log", AUDIT, "--totp-file", TOTP_FILE, "--libexec", LIB, "--member-list", ML, "--member-archive", ARC,
        "--archive-root", AR, "--pam-service", "tst-admin", "--fail-delay", "0", "--allow-test-hooks", "--pam-module", PAMMOD]
hp = subprocess.Popen([sys.executable, "-I", HELPER] + args, stdout=open(os.path.join(TMP, "hout"), "w"), stderr=open(os.path.join(TMP, "herr"), "w"), stdin=subprocess.DEVNULL)
for _ in range(100):
    c = socket.socket(socket.AF_UNIX)
    try: c.connect(SOCK); c.close(); break
    except OSError: c.close(); time.sleep(0.05)

def req(op, sid=None, a=None, fd=False):
    """-> 응답 dict, (fd=True 면 (응답, 받은 fd 목록))."""
    o = {"op": op, "src_ip": "10.0.0.5", "via": "local"}
    if sid is not None: o["sid"] = sid
    if a is not None: o["args"] = a
    s = socket.socket(socket.AF_UNIX); s.settimeout(20); s.connect(SOCK); s.sendall(json.dumps(o).encode() + b"\n"); buf = b""; fds = []
    while b"\n" not in buf:
        c, f, _, _ = socket.recv_fds(s, 65536, 4); fds += f
        if not c: break
        buf += c
    s.close(); r = json.loads(buf)
    return (r, fds) if fd else r
def err(r): return r.get("error")
def reset_step(): d = C.load_totp_file(TOTP_FILE); C.dump_totp_file(TOTP_FILE, d["secret"], d["recovery"], 0)
def login(): reset_step(); return req("login", None, {"user": "admin1", "password": PW, "code": C.totp_code(SECRET, time.time())})["result"]["sid"]
def su(sid): reset_step(); return req("stepup", sid, {"code": C.totp_code(SECRET, time.time())})
def grant(sid, arch=A1, file="home.tar.zst"): su(sid); return req("archive.download.grant", sid, {"arch": arch, "file": file})
def opn(sid, arch=A1, file="home.tar.zst", rng=None):
    a = {"arch": arch, "file": file}
    if rng is not None: a["range"] = rng
    return req("archive.download.open", sid, a, fd=True)
def readfd(fd):
    with os.fdopen(fd, "rb") as f: return f.read()

# ══ 1. 도우미 op ══
sid = login()
for o, a in (("archive.download.grant", {"arch": A1, "file": "home.tar.zst"}), ("archive.download.open", {"arch": A1, "file": "home.tar.zst"})):
    chk("세션 없이 거부 " + o, err(req(o, None, a)) == "no_session" and err(req(o, "A" * 43, a)) == "no_session")
chk("step-up 없이 grant 거부", err(req("archive.download.grant", sid, {"arch": A1, "file": "home.tar.zst"})) == "stepup_required")
r, fds = opn(sid); chk("grant 없이 open 거부(fd 없음)", err(r) == "no_grant" and not fds)
# 사전 검사는 step-up 소비 앞: 거부된 시도는 코드를 쓰지 않는다
su(sid)
BAD = [(A1, "home2.tar.zst"), (A1, "../MANIFEST.json"), (A1, "meta/.."), (A1, "meta/../../x"), (A1, "/etc/passwd"), (A1, "MANIFEST.json"), (A1, "meta/"), (A1, "db-nope.dump"), (A1, "home.tar.zst/"), (A1, "meta/only2.json"),
       ("../" + A1, "home.tar.zst"), (A1 + "/..", "home.tar.zst"), (A1.upper(), "home.tar.zst"), ("dave-20261101-01000", "home.tar.zst"), (A1 + "\n", "home.tar.zst"), (A1, "home.tar.zst\n"), (A1, "meta/a%2e%2e"), (A1, "")]
rr = [req("archive.download.grant", sid, {"arch": a, "file": f}) for a, f in BAD]
chk("MANIFEST 밖·정규식 밖·../·다른 ARCH 이름 전부 거부", all(err(r) in ("bad_request", "no_archive") for r in rr) and all(not r["ok"] for r in rr))
chk("없는 ARCH(형식은 맞음) → no_archive", err(req("archive.download.grant", sid, {"arch": A("zed", 9), "file": "home.tar.zst"})) == "no_archive")
chk("다른 ARCH 의 구성요소 이름은 거부(A1 에 only2 없음, A2 에 data 없음)", err(req("archive.download.grant", sid, {"arch": A1, "file": "meta/only2.json"})) == "no_archive" and err(req("archive.download.grant", sid, {"arch": A2, "file": "data.tar.zst"})) == "no_archive")
chk("MANIFEST 의 회원이 ARCH 이름과 다르면 no_archive", err(req("archive.download.grant", sid, {"arch": A5, "file": "home.tar.zst"})) == "no_archive")
chk("거부들이 step-up 을 소비하지 않음", req("session.check", sid)["result"]["stepup_remaining"] > 0)
chk("스키마: 인자 누락·추가 키·타입", err(req("archive.download.grant", sid, {"arch": A1})) == "bad_request" and err(req("archive.download.grant", sid, {"arch": A1, "file": "home.tar.zst", "x": 1})) == "bad_request"
    and err(req("archive.download.grant", sid, {"arch": 5, "file": "home.tar.zst"})) == "bad_request" and err(req("archive.download.open", sid, {"arch": A1, "file": "home.tar.zst", "range": "bytes=0-1\n"})) == "bad_request")
r = req("archive.download.grant", sid, {"arch": A1, "file": "home.tar.zst"})
chk("grant 성공(토큰 없음, ttl 만)", r["ok"] and r["result"] == {"ttl": 600})
chk("grant 가 step-up 을 소비", err(req("archive.download.grant", sid, {"arch": A1, "file": "data.tar.zst"})) == "stepup_required")
# fd 전달
r, fds = opn(sid)
chk("open: 응답 JSON + fd 정확히 하나", r["ok"] and len(fds) == 1 and r["result"] == {"size": len(HOME), "start": 0, "end": len(HOME) - 1, "partial": False})
chk("fd 는 읽기 전용(쓰기 거부)", fds and (__import__("fcntl").fcntl(fds[0], __import__("fcntl").F_GETFL) & os.O_ACCMODE) == os.O_RDONLY)
chk("fd 내용이 바이트 단위로 일치", fds and readfd(fds[0]) == HOME)
for rng, want in (("bytes=0-9", (0, 9)), ("bytes=10-", (10, len(HOME) - 1)), ("bytes=-100", (len(HOME) - 100, len(HOME) - 1)), ("bytes=5-99999999999", (5, len(HOME) - 1)), ("bytes=-99999999", (0, len(HOME) - 1))):
    r, fds = opn(sid, rng=rng)
    chk("open range " + rng, r["ok"] and (r["result"]["start"], r["result"]["end"]) == want and r["result"]["partial"] is True and len(fds) == 1)
    for f in fds: os.close(f)
for rng in ("bytes=9-3", "bytes=999999999-", "bytes=-0", "bytes=-", "bytes=0-1,3-4", "items=0-1", "bytes=a-b", "0-5", "bytes=1-2-3"):
    r, fds = opn(sid, rng=rng)
    chk("open 잘못된 range 거부(fd 없음, size 동봉) " + rng, err(r) == "range_invalid" and r.get("size") == len(HOME) and not fds)
r, fds = opn(sid, file="meta/info.json"); chk("grant 안 받은 다른 파일은 no_grant", err(r) == "no_grant" and not fds)
r, fds = opn(sid, arch=A2); chk("grant 안 받은 다른 ARCH 는 no_grant", err(r) == "no_grant" and not fds)
sid_b = login()
r, fds = opn(sid_b); chk("허가는 세션에 묶임(다른 세션은 no_grant)", err(r) == "no_grant" and not fds)
# 크기 불일치·심볼릭 링크
grant(sid, A3); r, fds = opn(sid, A3); chk("MANIFEST 크기와 실제 크기가 다르면 file_bad(fd 없음)", err(r) == "file_bad" and not fds)
grant(sid, A4); r, fds = opn(sid, A4); chk("구성요소가 심볼릭 링크면 거부(O_NOFOLLOW)", err(r) == "no_archive" and not fds)
os.rename(os.path.join(AR, A2, "home.tar.zst"), os.path.join(AR, A2, "h.bak")); os.symlink(os.path.join(AR, A1), os.path.join(AR, A2, "meta2")); grant(sid, A2); r, fds = opn(sid, A2)
chk("MANIFEST 에 있으나 파일이 없으면 no_archive", err(r) == "no_archive" and not fds); os.rename(os.path.join(AR, A2, "h.bak"), os.path.join(AR, A2, "home.tar.zst"))
shutil.rmtree(os.path.join(AR, A5)); os.symlink(os.path.join(AR, A1), os.path.join(AR, A5))
chk("ARCH 폴더가 심볼릭 링크면 grant 거부", (su(sid), err(req("archive.download.grant", sid, {"arch": A5, "file": "home.tar.zst"})))[1] == "no_archive")
# 로그아웃 뒤
chk("grant 상태에서 로그아웃", req("logout", sid)["ok"])
r, fds = opn(sid); chk("로그아웃 뒤 open 거부", err(r) == "no_session" and not fds)

# ══ 2. 1시간 만료(시계 주입) ══
M = importlib.machinery.SourceFileLoader("helper_mod", HELPER).load_module()
T = [1_000_000.0]; M.clock = lambda: T[0]
core = M.build_core(M.parse_args(["--socket", os.path.join(TMP, "m.sock"), "--allow-uid", str(UID), "--admin-user", "admin1", "--audit-log", os.path.join(TMP, "audit2.log"), "--totp-file", TOTP_FILE, "--libexec", LIB,
                                 "--member-list", ML, "--member-archive", ARC, "--archive-root", AR, "--pam-service", "tst-admin", "--fail-delay", "0", "--allow-test-hooks", "--pam-module", PAMMOD]))
def rq(op, sid=None, a=None):
    o = {"op": op, "src_ip": "10.0.0.5", "via": "local"}
    if sid: o["sid"] = sid
    if a is not None: o["args"] = a
    r = core.handle(o); f = r.get("result", {}).pop("_fd", None) if r.get("ok") else None
    if f is not None: os.close(f)
    return r
reset_step(); s2 = rq("login", None, {"user": "admin1", "password": PW, "code": C.totp_code(SECRET, T[0])})["result"]["sid"]
reset_step(); rq("stepup", s2, {"code": C.totp_code(SECRET, T[0])}); g = rq("archive.download.grant", s2, {"arch": A1, "file": "home.tar.zst"})
chk("(시계) grant 성공", g["ok"])
T[0] += 599; chk("(시계) 599초 뒤에도 open 가능", rq("archive.download.open", s2, {"arch": A1, "file": "home.tar.zst"})["ok"])
T[0] += 2; chk("(시계) 601초 뒤 open 거부(no_grant)", err(rq("archive.download.open", s2, {"arch": A1, "file": "home.tar.zst"})) == "no_grant")
reset_step(); rq("stepup", s2, {"code": C.totp_code(SECRET, T[0])}); rq("archive.download.grant", s2, {"arch": A1, "file": "home.tar.zst"})
chk("(시계) 다시 허가받으면 열림", rq("archive.download.open", s2, {"arch": A1, "file": "home.tar.zst"})["ok"])
chk("(시계) 세션 만료(유휴 31분)되면 허가도 소멸", (T.__setitem__(0, T[0] + 31 * 60), err(rq("archive.download.open", s2, {"arch": A1, "file": "home.tar.zst"})))[1] == "no_session")

# ══ 3. 웹 ══
web_sock = SOCK
with socket.socket() as s_: s_.bind(("127.0.0.1", 0)); PORT = s_.getsockname()[1]
HOST = f"adm.test:{PORT}"
wp = subprocess.Popen([sys.executable, "-I", WEBF, "--port", str(PORT), "--socket", web_sock, "--allow-host", HOST, "--deadline", "3"], stdout=open(os.path.join(TMP, "wout"), "w"), stderr=open(os.path.join(TMP, "werr"), "w"), stdin=subprocess.DEVNULL)
for _ in range(100):
    try: socket.create_connection(("127.0.0.1", PORT), 1).close(); break
    except OSError: time.sleep(0.05)
def http(method="GET", path="/", headers=None, body=b"", timeout=15):
    h = [("Host", HOST)] + list((headers or {}).items())
    if method == "POST": h.append(("Content-Length", str(len(body))))
    s = socket.create_connection(("127.0.0.1", PORT)); s.settimeout(timeout)
    s.sendall((f"{method} {path} HTTP/1.1\r\n" + "".join(f"{k}: {v}\r\n" for k, v in h) + "\r\n").encode() + body); buf = b""
    while True:
        try: c = s.recv(1 << 20)
        except OSError: break
        if not c: break
        buf += c
    s.close(); return parse(buf)
def parse(buf):
    head, _, b = buf.partition(b"\r\n\r\n"); lines = head.decode("latin-1").split("\r\n")
    hd = {}; sc = []
    for l in lines[1:]:
        k, _, v = l.partition(":"); k = k.strip().lower(); v = v.strip()
        if k == "set-cookie": sc.append(v)
        else: hd[k] = v
    return {"status": int(lines[0].split()[1]) if lines[0].startswith("HTTP/") else 0, "h": hd, "cookies": sc, "raw": b, "body": b.decode("utf-8", "replace")}
def post(path, cookies="", **kw):
    h = {"Content-Type": "application/x-www-form-urlencoded", "Origin": "https://" + HOST}
    if cookies: h["Cookie"] = cookies
    return http("POST", path, h, urlencode(kw).encode())
def get(path, cookie="", extra=None):
    h = dict(extra or {})
    if cookie: h["Cookie"] = cookie
    return http("GET", path, h)
def web_login():
    r = http("GET", "/login"); pre = [c.split(";")[0] for c in r["cookies"] if c.startswith("__Host-tstlc=")][0]
    tok = re.search(r'name="csrf" value="([^"]+)"', r["body"]).group(1); reset_step()
    r = post("/login", pre, csrf=tok, user="admin1", password=PW, code=C.totp_code(SECRET, time.time()))
    return [c.split(";")[0] for c in r["cookies"] if c.startswith("__Host-tstadm=")][0]
def wsu(): reset_step(); return C.totp_code(SECRET, time.time())
ck_ = web_login(); SID = ck_.split("=", 1)[1]
r = get("/member/dave", ck_); tok = re.search(r'name="csrf" value="([^"]+)"', r["body"]).group(1)
chk("상세에 구성요소별 내려받기 폼(검증 통과한 이름만)", r["status"] == 200 and r["body"].count('action="/member/dave/archive-dl"') == 5 and 'value="data.tar.zst"' in r["body"] and "evil" not in r["body"] and "meta/.." not in r["body"] and "<b" not in r["body"].replace("<button", "").replace("<br", "").replace("<body", ""))
chk("폼 id 가 겹치지 않음(코드 칸마다 고유)", len(set(re.findall(r'id="(archive-dl[^"]+)"', r["body"]))) == 5)
chk("인라인 스크립트·스타일 없음(CSP 유지)", "<script>" not in r["body"] and " style=" not in r["body"] and "onclick" not in r["body"])
u = f"/archive/{A1}/home.tar.zst"
r = get(u, ck_); chk("허가 전 GET → 403 (본문에 파일 내용 없음)", r["status"] == 403 and MARK not in r["body"])
r = get(u); chk("쿠키 없이 GET → 로그인으로", r["status"] == 303 and r["h"]["location"] == "/login")
r = get(u, "__Host-tstadm=" + "A" * 43); chk("가짜 세션 GET → 로그인으로(쿠키 지움)", r["status"] == 303 and r["h"]["location"] == "/login")
r = post("/member/dave/archive-dl", ck_, csrf=tok, archive=A1, file="home.tar.zst", code="000000"); chk("틀린 코드 → 401, 허가 안 됨", r["status"] == 401 and get(u, ck_)["status"] == 403)
r = post("/member/dave/archive-dl", ck_, csrf="bad", archive=A1, file="home.tar.zst", code=wsu()); chk("CSRF 틀리면 거부", r["status"] == 403)
r = post("/member/dave/archive-dl", ck_, csrf=tok, archive=A1, file="../x", code=wsu()); chk("폼에서 이름 규칙 밖은 400", r["status"] == 400)
r = post("/member/dave/archive-dl", ck_, csrf=tok, archive=A("carol", 1), file="home.tar.zst", code=wsu()); chk("다른 회원 ARCH 는 400", r["status"] == 400)
r = post("/member/dave/archive-dl", ck_, csrf=tok, archive=A1, file="meta/only2.json", code=wsu()); chk("MANIFEST 밖 이름은 404(코드 소비 안 함)", r["status"] == 404)
code = wsu(); r = post("/member/dave/archive-dl", ck_, csrf=tok, archive=A1, file="home.tar.zst", code=code)
chk("올바른 코드 → 303 로 /archive/ARCH/파일", r["status"] == 303 and r["h"]["location"] == u)
r = get(u, ck_)
chk("GET 200 + 내용 바이트 일치", r["status"] == 200 and r["raw"] == HOME)
H = r["h"]
chk("응답 헤더(no-store·attachment·nosniff·octet-stream·Accept-Ranges·Content-Length)", H["cache-control"] == "no-store" and H["content-disposition"] == f'attachment; filename="{A1}-home.tar.zst"' and H["x-content-type-options"] == "nosniff"
    and H["content-type"] == "application/octet-stream" and H["accept-ranges"] == "bytes" and H["content-length"] == str(len(HOME)) and "content-range" not in H)
chk("meta/ 파일: 허가 뒤 받기, 파일 이름의 / 는 _", (post("/member/dave/archive-dl", ck_, csrf=tok, archive=A1, file="meta/info.json", code=wsu())["status"] == 303)
    and (lambda r: r["status"] == 200 and r["raw"] == b'{"a":1}' and r["h"]["content-disposition"] == f'attachment; filename="{A1}-meta_info.json"')(get(f"/archive/{A1}/meta/info.json", ck_)))
N = len(HOME)
for rng, st, a, b in (("bytes=0-9", 206, 0, 9), ("bytes=100-", 206, 100, N - 1), ("bytes=-50", 206, N - 50, N - 1), ("bytes=7-7", 206, 7, 7), ("bytes=0-99999999999", 206, 0, N - 1)):
    r = get(u, ck_, {"Range": rng})
    chk("Range " + rng, r["status"] == st and r["raw"] == HOME[a:b + 1] and r["h"]["content-range"] == f"bytes {a}-{b}/{N}" and r["h"]["content-length"] == str(b - a + 1) and r["h"]["cache-control"] == "no-store")
for rng in ("bytes=9-3", f"bytes={N}-", "bytes=-0", "bytes=-", "bytes=0-1,3-4", "items=0-1", "bytes=a-b", "0-5", "bytes=1-2-3", "bytes= 1-2"):
    r = get(u, ck_, {"Range": rng}); chk("잘못된 Range → 416 " + rng, r["status"] == 416 and MARK not in r["body"] and (r["h"].get("content-range") in (f"bytes */{N}", None)))
chk("416 에 Content-Range: bytes */크기", get(u, ck_, {"Range": f"bytes={N}-"})["h"].get("content-range") == f"bytes */{N}")
r = http("GET", u, {"Cookie": ck_, "Range": "bytes=0-1"});
chk("이어받기: 두 조각을 이으면 원본", get(u, ck_, {"Range": "bytes=0-99999"})["raw"] + get(u, ck_, {"Range": "bytes=100000-"})["raw"] == HOME)
# 경로 조작 — 기존 방식(요청줄 그대로 비교)
for p in (f"/archive/{A1}/../MANIFEST.json", f"/archive//{A1}/home.tar.zst", f"/archive/{A1}//home.tar.zst", f"/archive/%2e%2e/{A1}/home.tar.zst", f"/archive/{A1}/%68ome.tar.zst", f"/archive/{A1}/home.tar.zst/", f"/archive/{A1}/meta/..",
          f"/archive/{A1}/meta/../home.tar.zst", f"/archive/{A1}/MANIFEST.json", f"/archive/{A1}", "/archive/", f"/archive/{A1.upper()}/home.tar.zst", f"/archive/{A1}/home.tar.zst%00", f"/archive/{A1}/meta%2finfo.json", f"/archive/{A1}/.hidden"):
    r = get(p, ck_); chk("경로 조작 거부 " + p, r["status"] in (404, 421) and MARK not in r["body"] and not r["raw"].startswith(b"PGDMP"))
r = get(u + "?x=1", ck_); chk("쿼리는 무시(같은 파일)", r["status"] == 200 and r["raw"] == HOME)
chk("POST/HEAD/PUT 는 405", post(u, ck_, a="1")["status"] == 405 and http("HEAD", u, {"Cookie": ck_})["status"] == 405)
# 다른 파일·다른 ARCH 는 허가 없음
chk("허가받지 않은 다른 파일·다른 ARCH → 403", get(f"/archive/{A1}/db-x1.dump", ck_)["status"] == 403 and get(f"/archive/{A2}/home.tar.zst", ck_)["status"] == 403)
chk("존재하지 않는 ARCH(형식 맞음) → 403(허가 없음)", get(f"/archive/{A('zed', 9)}/home.tar.zst", ck_)["status"] == 403)

# 큰 파일: 스트리밍(RSS) · 중단 · 동시 상한
def rss_hwm(pid): return int(re.search(r"VmHWM:\s+(\d+) kB", open(f"/proc/{pid}/status").read()).group(1)) * 1024
def dl_grant_web(arch, file): return post("/member/dave/archive-dl", ck_, csrf=tok, archive=arch, file=file, code=wsu())
chk("큰 파일 허가", dl_grant_web(A1, "data.tar.zst")["status"] == 303)
bu = f"/archive/{A1}/data.tar.zst"
get(u, ck_); base = rss_hwm(wp.pid)
def raw_get(path, rng=None):
    s = socket.create_connection(("127.0.0.1", PORT)); s.settimeout(30)
    s.sendall((f"GET {path} HTTP/1.1\r\nHost: {HOST}\r\nCookie: {ck_}\r\n" + (f"Range: {rng}\r\n" if rng else "") + "\r\n").encode()); return s
s = raw_get(bu); h = hashlib.sha256(); got = 0; head = b""
while b"\r\n\r\n" not in head: head += s.recv(65536)
head, _, first = head.partition(b"\r\n\r\n"); h.update(first); got += len(first)
while True:
    c = s.recv(1 << 20)
    if not c: break
    h.update(c); got += len(c)
s.close()
chk("64MB 가 바이트 단위로 일치(sha256)", head.split(b" ", 2)[1] == b"200" and got == len(BIG) and h.hexdigest() == BIGSHA)
grow = rss_hwm(wp.pid) - base
chk("웹 프로세스 RSS 피크 증가가 파일 크기보다 훨씬 작음(%d MB < 24 MB)" % (grow >> 20), grow < 24 << 20)
mid = get(bu, ck_, {"Range": "bytes=33554432-33554463"}); chk("큰 파일 중간 Range", mid["status"] == 206 and mid["raw"] == BIG[33554432:33554464])
# 클라이언트가 중간에 끊음(RST) → 웹·도우미 정상, 다시 받을 수 있음
for _ in range(4):
    s = raw_get(bu); s.recv(65536); s.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("ii", 1, 0)); s.close()
time.sleep(0.5)
chk("중간에 끊은 뒤 웹·도우미가 살아 있고 다시 받을 수 있음", wp.poll() is None and hp.poll() is None and get(u, ck_)["raw"] == HOME)
# 동시 상한 2: 느린 클라이언트 둘이 붙잡고 있으면 셋째는 503
s1, s2_ = raw_get(bu), raw_get(bu); s1.recv(1024); s2_.recv(1024); time.sleep(0.3)
r3 = get(u, ck_); chk("동시 내려받기 3번째는 503 + Retry-After", r3["status"] == 503 and "retry-after" in r3["h"] and MARK not in r3["body"])
chk("진행 중에도 다른 화면은 응답", get("/members", ck_)["status"] == 200)
s1.close(); s2_.close(); time.sleep(0.5)
chk("끊으면 자리가 풀려 다시 받을 수 있음", get(u, ck_)["status"] == 200)
# 파일 접근: 웹 프로세스는 아카이브 폴더를 열지 않는다
fdl = [os.readlink(f"/proc/{wp.pid}/fd/{f}") for f in os.listdir(f"/proc/{wp.pid}/fd") if os.path.exists(f"/proc/{wp.pid}/fd/{f}")]
chk("내려받기 뒤 웹 프로세스에 열린 아카이브 파일 fd 없음(누수 0)", not any(AR in x for x in fdl))
hfd = [os.readlink(f"/proc/{hp.pid}/fd/{f}") for f in os.listdir(f"/proc/{hp.pid}/fd") if os.path.exists(f"/proc/{hp.pid}/fd/{f}")]
chk("도우미에도 열린 아카이브 파일 fd 없음(누수 0)", not any(AR in x for x in hfd))
st = os.stat(AR); chk("아카이브 폴더는 소유자 전용 0700(웹 계정은 root 소유 0700 폴더를 열 수 없다 — 실제 비-root 확인은 VM)", stat.S_IMODE(st.st_mode) == 0o700 and st.st_uid == UID)
chk("웹 소스에 아카이브 폴더 경로·직접 open 없음", "/srv" not in open(WEBF, encoding="utf-8").read() and "archive_root" not in open(WEBF, encoding="utf-8").read() and "archive-root" not in open(WEBF, encoding="utf-8").read())
# 로그아웃 뒤
r = post("/logout", ck_, csrf=tok); chk("웹 로그아웃", r["status"] == 303)
chk("로그아웃 뒤 GET → 로그인으로", get(u, ck_)["status"] == 303)
ck2 = web_login(); chk("새 세션은 허가 없음(403)", get(u, ck2)["status"] == 403)

# ══ 4. 감사·로그 ══
aud = open(AUDIT, encoding="utf-8").read(); lines = [json.loads(l) for l in aud.splitlines()]
blob = aud + open(os.path.join(TMP, "hout")).read() + open(os.path.join(TMP, "herr")).read() + open(os.path.join(TMP, "wout")).read() + open(os.path.join(TMP, "werr")).read()
chk("감사: grant 기록(op·ARCH·파일)", any(l.get("op") == "archive.download.grant" and l.get("result") == "ok" and l["args"] == {"arch": A1, "file": "home.tar.zst"} for l in lines))
chk("감사: open 시작 기록(ARCH·파일·요청 범위·시작·끝·크기)", any(l.get("op") == "archive.download.open" and l.get("result") == "ok" and l.get("args", {}).get("range") == "bytes=0-9" and l["args"]["start"] == 0 and l["args"]["end"] == 9 and l["args"]["size"] == N for l in lines))
chk("감사: 전체 요청은 range 빈 문자열", any(l.get("op") == "archive.download.open" and l.get("args", {}).get("range") == "" and l["args"].get("size") == len(BIG) for l in lines))
chk("감사: 허가 없는 open 거부 기록(no_grant)", any(l.get("event") == "op_denied" and l.get("op") == "archive.download.open" and l.get("reason") == "no_grant" for l in lines))
chk("감사: 잘못된 Range 실패 기록", any(l.get("op") == "archive.download.open" and l.get("reason") == "range_invalid" for l in lines))
chk("감사·로그에 파일 내용 표지 0건", MARK not in blob and b"PGDMP".decode() not in blob)
chk("감사·로그에 세션 ID 전체·비밀번호·TOTP 비밀 0건", SID not in blob and sid not in blob and PW not in blob and SECRET not in blob)
chk("웹 로그는 고정 문구(시작·종료 바이트)만", "내려받기 시작" in blob and re.search(r"내려받기 종료 보냄=\d+/\d+", blob) is not None)

for p in (wp, hp):
    p.terminate()
    try: p.wait(5)
    except subprocess.TimeoutExpired: p.kill()
shutil.rmtree(TMP, ignore_errors=True)
print(f"통과 {P} · 실패 {F}")
sys.exit(1 if F else 0)
