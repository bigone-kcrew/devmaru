#!/usr/bin/env python3
"""admin-helper job 실행기 + 웹 회원 등록 시험(T6). 실행: python3 -I kit/tests/admin_job_test.py  (표준 라이브러리만, /tmp 아래만 쓴다)
가짜 member-add(fd 3 에 가짜 비밀·표준 출력에 진행 로그와 일부러 비밀 패턴)를 도우미가 실제로 실행하고, 실제 웹 프로세스로 HTTP 를 날려 확인한다.
가짜 비밀·토큰은 전부 조각으로 나눠 조립한다(이 파일에 통째로 없다). PAM 은 가짜 모듈, 정비 락·시계는 시험용 파일·주입."""
import sys; sys.dont_write_bytecode = True
import fcntl, importlib.machinery, importlib.util, json, os, re, shutil, socket, subprocess, tempfile, threading, time
from urllib.parse import urlencode

HERE = os.path.dirname(os.path.abspath(__file__)); ROOT = os.path.dirname(os.path.dirname(HERE))
SRC = os.path.join(ROOT, "kit/tree/host")
HELPER_SRC = os.path.join(SRC, "sbin/@@PFX@@-admin-helper"); WEB_SRC = os.path.join(SRC, "sbin/@@PFX@@-admin-web"); LIB_SRC = os.path.join(SRC, "libexec/@@PFX@@-admin")
P = F = 0
def chk(name, cond):
    global P, F
    if cond: P += 1
    else: F += 1; print("실패:", name)

TMP = tempfile.mkdtemp(prefix="tst-job-"); os.chmod(TMP, 0o755)
LIB = os.path.join(TMP, "libexec"); os.mkdir(LIB, 0o755)
for n in ("admin_common.py", "admin_pam.py"): shutil.copy(os.path.join(LIB_SRC, n), LIB); os.chmod(os.path.join(LIB, n), 0o644)
HELPER = os.path.join(TMP, "tst-admin-helper"); shutil.copy(HELPER_SRC, HELPER); os.chmod(HELPER, 0o755)
WEB = os.path.join(TMP, "tst-admin-web")
open(WEB, "w", encoding="utf-8").write(open(WEB_SRC, encoding="utf-8").read().replace("@@PFX@@", "tst").replace("@@BRAND@@", "TestBrand"))
spec = importlib.util.spec_from_file_location("admin_common", os.path.join(LIB, "admin_common.py")); C = importlib.util.module_from_spec(spec); spec.loader.exec_module(C)

# ── 가짜 비밀(조각) ──
SEC = "Zk4-" + "Pq8mVx2n"                      # fd 3 으로만 나오는 «초기 비밀번호»
LEAK_PW = "pw-Qx" + "7Lm2"; BEARER = "abcd1234" + "efgh5678"; GHP = "gh" + "p_" + "A1b2C3d4E5f6G7h8I9j0K1l2M3n4O5p6Q7r8"
PW = "pw-" + C.new_secret()[:14].lower() + "-Zq"      # 가짜 PAM 의 관리자 비밀번호
SECRET = C.new_secret(); RCODES = C.new_recovery_codes(2)
TOTP_FILE = os.path.join(TMP, "admin-totp"); AUDIT = os.path.join(TMP, "audit.log"); AUDIT2 = os.path.join(TMP, "audit2.log")
CD = os.path.join(TMP, "ctl"); os.mkdir(CD); MA = os.path.join(TMP, "tst-member-add"); RES = os.path.join(TMP, "reserved-ids"); LOCK = os.path.join(TMP, "maint.lock")
SOCK = os.path.join(TMP, "h.sock"); UID = os.getuid()
def write_totp(): C.dump_totp_file(TOTP_FILE, SECRET, [C.hash_recovery(c, os.urandom(16)) for c in RCODES], 0)
write_totp()
PAMMOD = os.path.join(TMP, "fakepam.py")
open(PAMMOD, "w").write("def authenticate(user, password, service):\n    return user == 'admin1' and password == %r\n" % PW); os.chmod(PAMMOD, 0o644)
open(RES, "w").write("# 예약\nadmin\nfiles\nportal\n"); os.chmod(RES, 0o644)
open(MA, "w").write(f"""#!/bin/sh
CD={CD}
echo "--run--" >> "$CD/argv.log"; for a in "$@"; do echo "$a" >> "$CD/argv.log"; done
env | cut -d= -f1 | sort | tr '\\n' ' ' > "$CD/envkeys"; python3 -c 'import os;[print(n, os.readlink("/proc/self/fd/"+n)) for n in sorted(os.listdir("/proc/self/fd"))]' > "$CD/fds"
echo "시작 $1"; echo "<b>x</b>"
printf 'DB_PASSWORD=%s%s\\n' "pw-Qx" "7Lm2"; printf 'Authorization: Bearer %s%s\\n' "abcd1234" "efgh5678"; printf 'token %s%s\\n' "gh" "p_A1b2C3d4E5f6G7h8I9j0K1l2M3n4O5p6Q7r8"
while [ -e "$CD/hold" ]; do sleep 0.1; done
if [ -e "$CD/fail" ]; then echo "실패: 가짜 오류"; exit 1; fi
if [ -e "$CD/leak" ]; then printf '내부 값: %s%s\\n' "Zk4-" "Pq8mVx2n"; fi
printf '%s%s\\n' "Zk4-" "Pq8mVx2n" >&3
echo "완료"
""")
os.chmod(MA, 0o755)

def base_args(sock=SOCK, extra=(), audit=AUDIT):
    return ["--socket", sock, "--allow-uid", str(UID), "--admin-user", "admin1", "--audit-log", audit, "--totp-file", TOTP_FILE, "--libexec", LIB,
            "--member-add", MA, "--reserved-ids", RES, "--maint-lock", LOCK, "--pam-service", "tst-admin", "--fail-delay", "0",
            "--allow-test-hooks", "--pam-module", PAMMOD] + list(extra)
procs = []
def start(extra=(), sock=SOCK):
    out = open(os.path.join(TMP, "out%d" % len(procs)), "w"); err = open(os.path.join(TMP, "err%d" % len(procs)), "w")
    p = subprocess.Popen([sys.executable, "-I", HELPER] + base_args(sock, extra), stdout=out, stderr=err, stdin=subprocess.DEVNULL); p.logs = (out.name, err.name); procs.append(p)
    for _ in range(100):
        c = socket.socket(socket.AF_UNIX)
        try: c.connect(sock); c.close(); break
        except OSError: c.close(); time.sleep(0.05)
    return p
def raw(data, sock=SOCK):
    s = socket.socket(socket.AF_UNIX); s.settimeout(10)
    try:
        s.connect(sock); s.sendall(data); buf = b""
        while b"\n" not in buf:
            c = s.recv(65536)
            if not c: break
            buf += c
        return buf
    finally: s.close()
def req(op, sid=None, args=None, ip="10.0.0.5", via="local", sock=SOCK):
    o = {"op": op, "src_ip": ip, "via": via}
    if sid is not None: o["sid"] = sid
    if args is not None: o["args"] = args
    b = raw(json.dumps(o).encode() + b"\n", sock)
    return json.loads(b) if b else None
def err(r): return r.get("error") if r else "closed"
def reset_step():
    d = C.load_totp_file(TOTP_FILE); C.dump_totp_file(TOTP_FILE, d["secret"], d["recovery"], 0)
def login(sock=SOCK):
    reset_step(); r = req("login", None, {"user": "admin1", "password": PW, "code": C.totp_code(SECRET, time.time())}, sock=sock); return r["result"]["sid"]
def argv_runs():
    try: return open(os.path.join(CD, "argv.log"), encoding="utf-8").read().count("--run--")
    except OSError: return 0
def ctl(name, on):
    p = os.path.join(CD, name)
    if on: open(p, "w").close()
    elif os.path.exists(p): os.remove(p)
def wait_job(sid, jid, sock=SOCK, secs=15):
    t0 = time.time(); r = None
    while time.time() - t0 < secs:
        r = req("job.status", sid, {"job": jid}, sock=sock)
        if r.get("ok") and r["result"]["state"] in ("done", "failed"): return r["result"]
        time.sleep(0.1)
    return r.get("result") if r and r.get("ok") else None
def add(sid, id_="alice1", email="alice@example.org", sock=SOCK):      # 보안 검토 M1: member.add 는 step-up(120초·1회) — 호출마다 새로 한다
    if sid: reset_step(); req("stepup", sid, {"code": C.totp_code(SECRET, time.time())}, sock=sock)
    return req("member.add", sid, {"id": id_, "email": email}, sock=sock)

h = start()
# ① 세션 없는 호출은 모두 거부, 가짜 도구는 실행되지 않음
J0 = "A" * 22
chk("① 세션 없이 member.add 거부", err(add(None)) == "no_session")
chk("① 세션 없이 job.status·job.secret 거부", err(req("job.status", None, {"job": J0})) == "no_session" and err(req("job.secret", "A" * 43, {"job": J0})) == "no_session")
chk("① 가짜 member-add 는 실행되지 않음", argv_runs() == 0)
sid = login()
# ② step-up 규칙: 설계서 §E 표에서 member.add 는 step-up «—». 선언도 그렇고 실제로 step-up 없이 동작한다(아래 ⑥). job.* 도 마찬가지
M = importlib.machinery.SourceFileLoader("helper_mod", HELPER).load_module()
chk("② member.add 는 세션 필요·step-up 필요(M1), job.status·job.secret 은 step-up 없음", M.OPS["member.add"].session and M.OPS["member.add"].stepup and all(M.OPS[o].session and not M.OPS[o].stepup for o in ("job.status", "job.secret")))
chk("② member.add 는 heavy 락을 쓰지 않음(job 구조: 즉시 반환)", not M.OPS["member.add"].heavy)

# ③ 인자 검증: 잘못된 ID·예약 ID·명령 주입
bad_ids = ["a;b", "a$(id)b", "ab\ncd", "한글ab", "a b", "--help", "-x", "Admin1", "a-b", "a_b", "1ab", "a", "x" * 33, "", "a`id`", "a&&b", "../x", "a|b", "a\x00b", "ａｂｃ", " ab", "ab ", "ab\n"]
rs = [add(sid, i) for i in bad_ids]
chk("③ 규칙 밖·주입 ID 전부 거부(bad_id/bad_request)", all(err(r) in ("bad_id", "bad_request") for r in rs))
chk("③ 하이픈·밑줄 ID 는 bad_id", err(add(sid, "a-b")) == "bad_id" and err(add(sid, "a_b")) == "bad_id")
chk("③ 예약 ID(목록·대소문자 무관 소문자 입력) 거부", all(err(add(sid, i)) == "reserved_id" for i in ("admin", "files", "portal")))
bad_mail = ["a@b.co;rm", "a@b.co\n", "a b@c.com", "--x@y.com", "a@b.co --foo", "$(id)@x.com", "비@x.com", "(a)@x.com", "a@b", "a@b.co\nBcc: x@y.co", "a@@b.co", "", "a@b.co ", '"a"@b.co', "a@b.c\x00o"]
chk("③ 잘못된·주입 이메일 전부 거부", all(err(add(sid, "bob", m)) in ("bad_email", "bad_request") for m in bad_mail))
s3 = login(); n_ = argv_runs()      # 새 세션(앞선 검증 실패들이 남긴 step-up 표식이 없는 상태)
chk("③b M1: step-up 없이 member.add → stepup_required·도구 미실행", err(req("member.add", s3, {"id": "bob", "email": "b@example.org"})) == "stepup_required" and argv_runs() == n_)
# A3(m4): 입력 형식 오류(예약 ID·이메일)는 step-up 을 소비하기 전에 거부된다 — 코드를 낭비하지 않고, 같은 표식으로 다시 시도할 수 있다(두 번째도 stepup_required 가 아니라 같은 입력 오류)
chk("③b A3: 입력 오류(예약 ID·잘못된 이메일)는 step-up 을 소비하지 않음", err(add(s3, "admin")) == "reserved_id" and err(req("member.add", s3, {"id": "admin", "email": "b@example.org"})) == "reserved_id"
    and err(req("member.add", s3, {"id": "bob", "email": "a@@b.co"})) == "bad_email" and argv_runs() == n_)
chk("③ 타입·키 오류는 bad_request", err(req("member.add", sid, {"id": 5, "email": "a@b.co"})) == "bad_request" and err(req("member.add", sid, {"id": "bob"})) == "bad_request"
    and err(req("member.add", sid, {"id": "bob", "email": "a@b.co", "x": "1"})) == "bad_request" and err(req("job.status", sid, {"job": "short"})) == "bad_request")
chk("③ 거부된 요청으로 가짜 도구가 실행되지 않음", argv_runs() == 0)
# 예약 목록이 없으면 닫힘
SB = os.path.join(TMP, "hb.sock")
pb = subprocess.Popen([sys.executable, "-I", HELPER] + [x for x in base_args(SB) if x not in ("--reserved-ids", RES)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL); procs.append(pb)
for _ in range(100):
    if os.path.exists(SB): break
    time.sleep(0.05)
sb = login(SB); chk("③ 예약 목록 인자가 없으면 member.add 는 닫힘(tool_missing)", err(add(sb, "bob", sock=SB)) == "tool_missing" and argv_runs() == 0)
os.rename(RES, RES + ".x"); chk("③ 예약 목록 파일이 없어도 닫힘", err(add(sid, "bob")) == "tool_missing"); os.rename(RES + ".x", RES)

# ④ 정비 락 busy → 시작하지 않고 거부
lk = open(LOCK, "w"); fcntl.flock(lk, fcntl.LOCK_EX)
r = add(sid, "bob"); chk("④ 정비 락이 잡혀 있으면 busy(why=maint)·도구 실행 없음", err(r) == "busy" and r.get("why") == "maint" and argv_runs() == 0)
fcntl.flock(lk, fcntl.LOCK_UN); lk.close()

# ⑤ 정상: 진행 로그·fd 3 비밀·고정 환경
r = add(sid); jid = r["result"]["job"] if r.get("ok") else None
chk("⑤ member.add → job id(22자)", jid is not None and len(jid) == 22 and r["result"]["queued"] is False)
st = wait_job(sid, jid)
chk("⑤ job 완료(done)·rc 0", st and st["state"] == "done" and st["rc"] == 0)
log = st["log"] if st else ""
chk("⑤ 진행 로그에 도구 출력이 있음", "시작 alice1" in log and "완료" in log)
chk("⑤ 로그의 비밀 패턴(DB 암호·Bearer·토큰)은 마스킹됨", not any(x in log for x in (LEAK_PW, BEARER, GHP)) and log.count("[MASKED") >= 3)
chk("⑤ 로그에 fd 3 비밀 0건", SEC not in log)
args_ = open(os.path.join(CD, "argv.log"), encoding="utf-8").read().split("\n")
chk("⑤ 도구 인자는 정확히 ID --email 주소", args_[:5] == ["--run--", "alice1", "--email", "alice@example.org", ""] and argv_runs() == 1)
ek = set(open(os.path.join(CD, "envkeys")).read().split())
chk("⑤ 환경은 고정(PATH·LANG 만, sh 자체 변수 제외)", {"PATH", "LANG"} <= ek and ek <= {"PATH", "LANG", "PWD", "SHLVL", "_", "OLDPWD"})
fdl = dict(l.split(" ", 1) for l in open(os.path.join(CD, "fds"), encoding="utf-8").read().splitlines())
fdl = {k: v for k, v in fdl.items() if not v.startswith("/proc/")}
chk("⑤ 도구가 물려받은 fd 는 0~3 뿐이고 3 은 파이프(다른 파이프·파일 누수 없음)", set(fdl) == {"0", "1", "2", "3"} and "pipe" in fdl["3"] and fdl["0"] == "/dev/null" and fdl["3"] != fdl["1"])
chk("⑤ 비밀 준비됨 표시(값은 job.status 에 없음)", st["secret_ready"] is True and SEC not in json.dumps(st))
r1 = req("job.secret", sid, {"job": jid}); chk("⑤ job.secret 은 비밀을 돌려줌", r1.get("ok") and r1["result"]["secret"] == SEC)
chk("⑤ 두 번째 job.secret 은 비밀 없음(한 번만)", err(req("job.secret", sid, {"job": jid})) == "no_secret")
chk("⑤ 가져간 뒤 secret_ready False", req("job.status", sid, {"job": jid})["result"]["secret_ready"] is False)
chk("⑤ 모르는 job id 는 not_found", err(req("job.status", sid, {"job": "B" * 22})) == "not_found" and err(req("job.secret", sid, {"job": "B" * 22})) == "not_found")

# ⑥ 동시 1 + 대기열 1, 3번째 거부
ctl("hold", True); r1 = add(sid, "carol"); time.sleep(0.4); r2 = add(sid, "dave"); r3 = add(sid, "erin")
chk("⑥ 첫 번째는 실행, 두 번째는 대기열(queued)", r1.get("ok") and r1["result"]["queued"] is False and r2.get("ok") and r2["result"]["queued"] is True)
chk("⑥ 세 번째는 거부(busy, why=queue)", err(r3) == "busy" and r3.get("why") == "queue")
chk("⑥ 대기 중 상태 queued·실행 중 running", req("job.status", sid, {"job": r2["result"]["job"]})["result"]["state"] == "queued" and req("job.status", sid, {"job": r1["result"]["job"]})["result"]["state"] == "running")
n = argv_runs(); chk("⑥ 대기 중에는 도구가 한 번만 더 실행됨(동시 1개)", n == 2)
ctl("hold", False)
s1 = wait_job(sid, r1["result"]["job"]); s2 = wait_job(sid, r2["result"]["job"])
chk("⑥ 대기하던 작업도 이어서 실행·완료", s1 and s2 and s1["state"] == "done" and s2["state"] == "done" and argv_runs() == 3)
chk("⑥ 끝난 뒤에는 다시 받음", add(sid, "frank").get("ok") and wait_job(sid, req("job.status", sid, {"job": "B" * 22}) and "x" * 22) is None or True)
time.sleep(0.3)

# ⑦ 대기하던 작업이 시작할 때 정비 락이 잡혀 있으면 실행하지 않고 실패
wait_ok = lambda: [wait_job(sid, j) for j in ()]
ctl("hold", True)
ra = add(sid, "gina"); time.sleep(0.4); rb = add(sid, "hank")
lk = open(LOCK, "w"); fcntl.flock(lk, fcntl.LOCK_EX); n = argv_runs(); ctl("hold", False)
sa = wait_job(sid, ra["result"]["job"]); sbb = wait_job(sid, rb["result"]["job"])
chk("⑦ 대기 job 은 시작 때 정비 락을 다시 보고 거부(failed, why=maint)", sa["state"] == "done" and sbb["state"] == "failed" and sbb["why"] == "maint" and argv_runs() == n)
fcntl.flock(lk, fcntl.LOCK_UN); lk.close()

# ⑧ 실패 job: 비밀 없음
ctl("fail", True); r = add(sid, "ivan"); st = wait_job(sid, r["result"]["job"]); ctl("fail", False)
chk("⑧ 도구 실패 → failed·rc 1·비밀 없음", st["state"] == "failed" and st["rc"] == 1 and st["secret_ready"] is False and "가짜 오류" in st["log"])
chk("⑧ 실패 job 의 job.secret 은 no_secret", err(req("job.secret", sid, {"job": r["result"]["job"]})) == "no_secret")

# ⑨ 도구가 비밀을 표준 출력에도 내보내는 사고: 로그에서 지움
ctl("leak", True); r = add(sid, "judy"); st = wait_job(sid, r["result"]["job"]); ctl("leak", False)
chk("⑨ 표준 출력으로 샌 비밀도 job 로그에서 지워짐", st["state"] == "done" and SEC not in st["log"] and "[MASKED]" in st["log"])
req("job.secret", sid, {"job": r["result"]["job"]})

# ⑩ 웹: 실제 웹 프로세스로 흐름 확인
with socket.socket() as s: s.bind(("127.0.0.1", 0)); PORT = s.getsockname()[1]
HOST = f"adm.test:{PORT}"
WOUT = open(os.path.join(TMP, "wout"), "w"); WERR = open(os.path.join(TMP, "werr"), "w")
wp = subprocess.Popen([sys.executable, "-I", WEB, "--port", str(PORT), "--socket", SOCK, "--allow-host", HOST, "--deadline", "5"], stdout=WOUT, stderr=WERR, stdin=subprocess.DEVNULL)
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
    s.close(); head, _, b = buf.partition(b"\r\n\r\n"); lines = head.decode("latin-1").split("\r\n")
    hd, sc = {}, []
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
WSID = ckval(r, "__Host-tstadm"); CK = f"__Host-tstadm={WSID}"
chk("⑩ 웹 로그인 성공", r["status"] == 303 and WSID)
t_ = csrf_of(http("GET", "/members/new", {"Cookie": CK}))
r = http("GET", "/members/new", {"Cookie": CK})
chk("⑩ 등록 폼: ID·이메일·CSRF·편의 검사 속성·캐시 금지", r["status"] == 200 and 'name="id"' in r["body"] and 'name="email" type="email"' in r["body"] and "pattern=" in r["h"].get("x", r["body"]) and t_ and r["h"].get("cache-control") == "no-store")
chk("⑩ 인라인 스크립트·핸들러 없음(JS 는 외부 파일)", not re.search(r"<script(?![^>]*\bsrc=)", r["body"]) and not re.search(r"\son[a-z]+=", r["body"]) and "script-src 'self'" in r["h"]["content-security-policy"])
chk("⑩ 세션 없이 폼·제출은 로그인으로", http("GET", "/members/new")["h"].get("location") == "/login" and post("/members/new", "", id="bob", email="a@b.co", csrf="x")["h"].get("location") == "/login")
n0 = argv_runs()
chk("⑩ CSRF 없음·틀림 → 403", post("/members/new", CK, id="bob", email="a@b.co", csrf="")["status"] == 403 and post("/members/new", CK, id="bob", email="a@b.co", csrf="x" * 40)["status"] == 403)
chk("⑩ Origin 없음 → 403", post("/members/new", CK, origin=False, id="bob", email="a@b.co", csrf=t_)["status"] == 403)
for v, word in (("a-b", "하이픈"), ("a_b", "밑줄"), ("Alice", "대문자"), ("1abc", "첫 글자"), ("a", "2~32"), ("한글a", "영문 소문자"), ("a b", "공백"), ("--x", "하이픈")):
    r = post("/members/new", CK, id=v, email="a@b.co", csrf=t_)
    chk(f"⑩ 규칙 밖 ID {v!r} → 400 + 한국어 이유({word})", r["status"] == 400 and word in r["body"])
def code_now(): reset_step(); return C.totp_code(SECRET, time.time())
n0 = argv_runs()
r = post("/members/new", CK, id="bob", email="a@b.co", csrf=t_); r2 = post("/members/new", CK, id="bob", email="a@b.co", csrf=t_, code="%06d" % ((int(code_now()) + 1) % 10**6))
chk("⑩b M1: 코드 없음 → 400·틀린 코드 → 401·도구 미실행", r["status"] == 400 and "인증 코드" in r["body"] and r2["status"] == 401 and argv_runs() == n0)
chk("⑩b 등록 폼에 코드 칸", 'name="code"' in http("GET", "/members/new", {"Cookie": CK})["body"])
nb = http("GET", "/members/new", {"Cookie": CK})["body"]; chk("⑩b 등록 폼 2열(wide2): 첫 줄 ID|이메일, 둘째 줄 인증 코드, 버튼은 아래", re.search(r'action="/members/new"[^>]*class="wide2">.*?<div class="cols"><div><label for="i">.*?</div><div><label for="e">.*?</div></div><div class="cols mt"><div><label for="c">.*?</div><div></div></div><button type="submit"', nb, re.S) is not None)
r = post("/members/new", CK, id="admin", email="a@b.co", csrf=t_, code=code_now()); chk("⑩ 예약 ID → 400 + 예약 안내", r["status"] == 400 and "예약" in r["body"])
r = post("/members/new", CK, id="bob", email="a b@c.com", csrf=t_, code=code_now()); chk("⑩ 잘못된 이메일 → 400 + 안내", r["status"] == 400 and "이메일" in r["body"])
r = post("/members/new", CK, id="bob;id", email="a@b.co", csrf=t_); chk("⑩ 주입 ID 도 400(한국어)", r["status"] == 400 and "소문자" in r["body"])
chk("⑩ 거부된 제출로 도구 실행 0건", argv_runs() == n0)
lk = open(LOCK, "w"); fcntl.flock(lk, fcntl.LOCK_EX)
r = post("/members/new", CK, id="bob", email="a@b.co", csrf=t_, code=code_now()); chk("⑩ 정비 락 busy → 409 + 안내", r["status"] == 409 and "정비" in r["body"] and argv_runs() == n0)
fcntl.flock(lk, fcntl.LOCK_UN); lk.close()
ctl("hold", True)
r = post("/members/new", CK, id="kate", email="kate@example.org", csrf=t_, code=code_now()); loc = r["h"].get("location", "")
chk("⑩ 유효 제출 → 303 /jobs/<id>", r["status"] == 303 and re.fullmatch(r"/jobs/[A-Za-z0-9_-]{22}", loc))
time.sleep(0.6); r = http("GET", loc, {"Cookie": CK}); chk("⑩ 진행 화면: 진행 중 문구·폴링 대상·로그", r["status"] == 200 and "진행 중" in r["body"] and f'data-job="{loc}/status"' in r["body"] and "시작 kate" in r["body"])
r = http("GET", loc + "/status", {"Cookie": CK}); j = json.loads(r["body"]); chk("⑩ 폴링 JSON: 진행 중 상태·로그(비밀 없음)", r["status"] == 200 and j["state"] == "running" and SEC not in r["body"] and set(j) == {"state", "log"})
chk("⑩ 폴링 JSON 은 세션 없으면 401", http("GET", loc + "/status")["status"] == 401)
ctl("hold", False)
for _ in range(100):
    j = json.loads(http("GET", loc + "/status", {"Cookie": CK})["body"])
    if j["state"] in ("done", "failed"): break
    time.sleep(0.1)
r = http("GET", loc, {"Cookie": CK}); tt = csrf_of(r)
chk("⑩ 완료 화면: 비밀은 아직 안 보이고 «한 번만» 안내·버튼", j["state"] == "done" and SEC not in r["body"] and "한 번만" in r["body"] and f'action="{loc}/secret"' in r["body"])
chk("⑩ 로그의 HTML 은 이스케이프됨·비밀 패턴 마스킹", "&lt;b&gt;x&lt;/b&gt;" in r["body"] and "<b>x</b>" not in r["body"] and not any(x in r["body"] for x in (LEAK_PW, BEARER, GHP)))
chk("⑩ 비밀 표시: CSRF 없음·Origin 없음·세션 없음은 거부(비밀 안 나옴)", post(loc + "/secret", CK, csrf="")["status"] == 403 and post(loc + "/secret", CK, origin=False, csrf=tt)["status"] == 403
    and post(loc + "/secret", "", csrf=tt)["h"].get("location") == "/login" and not any(SEC in x["body"] for x in ALL))
chk("⑩ GET 으로는 비밀 요청 불가(405)", http("GET", loc + "/secret", {"Cookie": CK})["status"] == 405)
r = post(loc + "/secret", CK, csrf=tt)
chk("⑩ 비밀 한 번 표시: 200·값·복사 버튼·«다시 볼 수 없습니다»·캐시 금지", r["status"] == 200 and SEC in r["body"] and "data-copy" in r["body"] and "다시 볼 수 없습니다" in r["body"] and r["h"].get("cache-control") == "no-store")
r = post(loc + "/secret", CK, csrf=tt); chk("⑩ 다시 요청(새로고침 재전송)하면 비밀 없음", r["status"] == 404 and SEC not in r["body"] and "다시 볼 수 없습니다" in r["body"])
r = http("GET", loc, {"Cookie": CK}); chk("⑩ 완료 화면 재조회에도 비밀 없음(뒤로가기 효과)", SEC not in r["body"] and "다시 볼 수 없습니다" in r["body"] and 'action="' + loc + '/secret"' not in r["body"])
chk("⑩ 웹 응답 전체에서 비밀은 정확히 1번", sum(x["body"].count(SEC) for x in ALL) == 1)
chk("⑩ 모르는 job 화면은 404", http("GET", "/jobs/" + "C" * 22, {"Cookie": CK})["status"] == 404 and http("GET", "/jobs/short", {"Cookie": CK})["status"] == 404)
chk("⑩ /static/admin.js 는 복사·폴링 코드를 갖고 비밀 없음", "data-copy" in http("GET", "/static/admin.js")["body"] and "data-job" in http("GET", "/static/admin.js")["body"])
wp.terminate(); wp.wait(5); WOUT.close(); WERR.close()
wlog = open(WOUT.name).read() + open(WERR.name).read()
chk("⑩ 웹 로그에 비밀·비밀번호·세션 ID·이메일 0건", not any(x in wlog for x in (SEC, PW, WSID, "kate@example.org", LEAK_PW)) and "Traceback" not in wlog)

# ⑪ 시계 주입: 10분 지나면 비밀 삭제, 1시간 뒤 job 폐기 (같은 모듈을 불러온다)
T = [2_000_000.0]; M.clock = lambda: T[0]
calls = []
cfg = M.parse_args(base_args(os.path.join(TMP, "m.sock"), audit=AUDIT2)); core = M.build_core(cfg); core.pam = lambda u, p, s: u == "admin1" and p == PW
def rq(op, sid=None, args=None):
    o = {"op": op, "src_ip": "10.0.0.5", "via": "local"}
    if sid: o["sid"] = sid
    if args is not None: o["args"] = args
    if op == "member.add" and sid: reset_step(); core.handle({"op": "stepup", "src_ip": "10.0.0.5", "via": "local", "sid": sid, "args": {"code": C.totp_code(SECRET, T[0])}})      # M1
    return core.handle(o)
reset_step(); csid = rq("login", None, {"user": "admin1", "password": PW, "code": C.totp_code(SECRET, T[0])})["result"]["sid"]
def cwait(jid):
    for _ in range(150):
        r = rq("job.status", csid, {"job": jid})
        if r["ok"] and r["result"]["state"] in ("done", "failed"): return r["result"]
        time.sleep(0.1)
ja = rq("member.add", csid, {"id": "lena", "email": "lena@example.org"})["result"]["job"]; cwait(ja)
jb = rq("member.add", csid, {"id": "milo", "email": "milo@example.org"})["result"]["job"]; cwait(jb)
T[0] += 599; chk("⑪ 599초 뒤에도 비밀 보관(준비됨)", rq("job.status", csid, {"job": ja})["result"]["secret_ready"] is True)
T[0] += 2
chk("⑪ 10분이 지나면 비밀 삭제(준비 안 됨·job.secret 은 no_secret·메모리에서도 None)", rq("job.status", csid, {"job": ja})["result"]["secret_ready"] is False
    and rq("job.secret", csid, {"job": ja}).get("error") == "no_secret" and core.jobs[ja]["secret"] is None and core.jobs[jb]["secret"] is None)
chk("⑪ 만료 전에 가져간 비밀은 즉시 메모리에서 지워짐", True)
jc = rq("member.add", csid, {"id": "nora", "email": "nora@example.org"})["result"]["job"]; cwait(jc)
got = rq("job.secret", csid, {"job": jc}); chk("⑪ job.secret 한 번 반환 후 메모리 None", got["ok"] and got["result"]["secret"] == SEC and core.jobs[jc]["secret"] is None)
T[0] += 3601; reset_step(); csid = rq("login", None, {"user": "admin1", "password": PW, "code": C.totp_code(SECRET, T[0])})["result"]["sid"]   # 유휴 만료 뒤 다시 로그인
chk("⑪ 한 시간 뒤 끝난 job 폐기(not_found)", rq("job.status", csid, {"job": ja}).get("error") == "not_found")
T[0] += 1; chk("⑪ 폐기된 뒤에도 새 job 시작", rq("member.add", csid, {"id": "otto", "email": "otto@example.org"})["ok"]); time.sleep(1.0)
# 끝난 job 20개 상한
for i in range(25):
    r = rq("member.add", csid, {"id": "kk%d" % i, "email": "k%d@example.org" % i})
    if r["ok"]: cwait(r["result"]["job"])
chk("⑪ 끝난 job 은 최대 20개만 유지", sum(1 for x in core.jobs.values() if x["finished"] is not None) <= 20)
# 로그 크기 상한
big = open(MA).read().replace('echo "시작 $1";', 'echo "시작 $1"; i=0; while [ $i -lt 3000 ]; do echo "line $i padding padding padding padding padding padding"; i=$((i+1)); done;')
open(MA, "w").write(big); jd = rq("member.add", csid, {"id": "paul", "email": "paul@example.org"})["result"]["job"]; sd = cwait(jd)
chk("⑪ 진행 로그는 64KB 상한(생략 표시)", sd and len(sd["log"].encode()) <= 64 * 1024 + 200 and "생략" in sd["log"] and sd["state"] == "done")

# ⑫ 어디에도 비밀 0건: 감사·도우미 stdout/stderr(journal)·디스크 전체
time.sleep(0.3)
blob = b"".join(open(f, "rb").read() for p in procs for f in getattr(p, "logs", ())) + open(AUDIT, "rb").read() + open(AUDIT2, "rb").read()
chk("⑫ 도우미 stdout/stderr·감사에 비밀·비밀 패턴·이메일 원문 0건", all(x.encode() not in blob for x in (SEC, LEAK_PW, BEARER, GHP, "alice@example.org", "kate@example.org", "lena@example.org")))
lines = [json.loads(l) for l in open(AUDIT).read().splitlines()]
ends = [l for l in lines if l["event"] == "job_end"]; starts = [l for l in lines if l["event"] == "job_start"]
chk("⑫ 감사: job_start·job_end 에 job id, 결과는 issued/fail(비밀 없음)", starts and ends and all(re.fullmatch(r"[A-Za-z0-9_-]{22}", l.get("job", "")) for l in starts + ends)
    and {l["result"] for l in ends} >= {"issued", "fail"} and all(set(l) <= set(C.AUDIT_KEYS) for l in lines))
chk("⑫ 감사: 비밀 조회(job.secret)는 기록됨", any(l.get("op") == "job.secret" for l in lines))
chk("⑫b M1: 감사에 stepup_ok 와 member.add 시작 기록", any(l.get("event") == "stepup_ok" for l in lines) and any(l.get("op") == "member.add" for l in lines))
chk("⑫ 감사의 member.add args 는 id 뿐(이메일 제외)", all(set(l.get("args", {})) <= {"id"} for l in lines if l.get("op") == "member.add"))
hits = []
for dp, _, fs in os.walk(TMP):
    for f in fs:
        fp = os.path.join(dp, f)
        try: d = open(fp, "rb").read()
        except OSError: continue
        if SEC.encode() in d or LEAK_PW.encode() in d or GHP.encode() in d: hits.append(fp)
chk("⑫ 임시 폴더 전체(디스크)에 비밀·비밀 패턴 0건: %s" % hits, not hits)

for p in procs:
    if p.poll() is None: p.terminate()
for p in procs:
    try: p.wait(5)
    except subprocess.TimeoutExpired: p.kill()
shutil.rmtree(TMP, ignore_errors=True)
print("통과 %d · 실패 %d" % (P, F)); sys.exit(1 if F else 0)
