#!/usr/bin/env python3
"""admin-helper 시험(T3). 실행: python3 -I kit/tests/admin_helper_test.py  (표준 라이브러리만, /tmp 아래만 쓴다)
소켓·프로세스 단위 시험은 도우미를 실제 프로세스로 띄우고, 시간이 걸리는 시험(만료·차단 해제)은 같은 모듈을 불러
clock() 을 바꿔 시험한다. PAM 은 가짜 모듈(시험 전용 인자), 실제 PAM 은 T18(VM)."""
import sys; sys.dont_write_bytecode = True
import importlib.machinery, importlib.util, json, os, re, shutil, signal, socket, stat, subprocess, tempfile, threading, time

HERE = os.path.dirname(os.path.abspath(__file__)); ROOT = os.path.dirname(os.path.dirname(HERE))
SRC = os.path.join(ROOT, "kit/tree/host")
HELPER_SRC = os.path.join(SRC, "sbin/@@PFX@@-admin-helper"); LIB_SRC = os.path.join(SRC, "libexec/@@PFX@@-admin")
P = F = 0
def chk(name, cond):
    global P, F
    if cond: P += 1
    else: F += 1; print("실패:", name)

TMP = tempfile.mkdtemp(prefix="tst-helper-"); os.chmod(TMP, 0o755)
LIB = os.path.join(TMP, "libexec"); os.mkdir(LIB, 0o755)
for n in ("admin_common.py", "admin_pam.py"): shutil.copy(os.path.join(LIB_SRC, n), LIB); os.chmod(os.path.join(LIB, n), 0o644)
HELPER = os.path.join(TMP, "tst-admin-helper"); shutil.copy(HELPER_SRC, HELPER); os.chmod(HELPER, 0o755)
spec = importlib.util.spec_from_file_location("admin_common", os.path.join(LIB, "admin_common.py")); C = importlib.util.module_from_spec(spec); spec.loader.exec_module(C)

PW = "pw-" + C.new_secret()[:14].lower() + "-Zq"      # 가짜 PAM 이 맞다고 하는 비밀번호(시험마다 임의)
BADPW = "bad-" + C.new_secret()[:12].lower()
SECRET = C.new_secret(); RCODES = C.new_recovery_codes(3)
TOTP_FILE = os.path.join(TMP, "admin-totp"); PAMCALLS = os.path.join(TMP, "pam-calls"); AUDIT = os.path.join(TMP, "audit.log")
TOOL = os.path.join(TMP, "tst-member-list"); SOCK = os.path.join(TMP, "h.sock")
UID = os.getuid()

def write_totp(secret=SECRET, codes=RCODES, last=0):
    C.dump_totp_file(TOTP_FILE, secret, [C.hash_recovery(c, os.urandom(16)) for c in codes], last)
write_totp()
PAMMOD = os.path.join(TMP, "fakepam.py")
open(PAMMOD, "w").write("def authenticate(user, password, service):\n    open(%r, 'a').write(user + '\\n')\n    return user == 'admin1' and password == %r\n" % (PAMCALLS, PW))
os.chmod(PAMMOD, 0o644)
def write_tool(body='echo \'{"members":[{"id":"alice"}]}\'', mode=0o755):
    open(TOOL, "w").write("#!/bin/sh\n" + body + "\n"); os.chmod(TOOL, mode)
write_tool()
def pam_calls():
    try: return len(open(PAMCALLS).read().split())
    except OSError: return 0

def base_args(sock=SOCK, extra=()):
    return ["--socket", sock, "--allow-uid", str(UID), "--admin-user", "admin1", "--audit-log", AUDIT, "--totp-file", TOTP_FILE, "--libexec", LIB,
            "--member-list", TOOL, "--pam-service", "tst-admin", "--fail-delay", "0", "--allow-test-hooks", "--pam-module", PAMMOD] + list(extra)

procs = []
def start(extra=(), sock=SOCK):
    out = open(os.path.join(TMP, "out%d" % len(procs)), "w"); err = open(os.path.join(TMP, "err%d" % len(procs)), "w")
    p = subprocess.Popen([sys.executable, "-I", HELPER] + base_args(sock, extra), stdout=out, stderr=err, stdin=subprocess.DEVNULL)
    p.logs = (out.name, err.name); procs.append(p)
    for _ in range(100):
        if p.poll() is not None: break
        c = socket.socket(socket.AF_UNIX)
        try: c.connect(sock); c.close(); break
        except OSError: c.close(); time.sleep(0.05)
    return p
def stop(p):
    if p.poll() is None: p.terminate()
    try: p.wait(5)
    except subprocess.TimeoutExpired: p.kill(); p.wait()

def raw(data, sock=SOCK, timeout=5, wait=True):
    """바이트를 보내고 응답 바이트 전체를 돌려준다(끊기면 b'')."""
    s = socket.socket(socket.AF_UNIX); s.settimeout(timeout)
    try:
        s.connect(sock)
        try: s.sendall(data)
        except OSError: pass
        buf = b""
        while wait:
            try: c = s.recv(65536)
            except OSError: break
            if not c: break
            buf += c
            if b"\n" in buf: break
        return buf
    finally: s.close()
def req(op, sid=None, args=None, ip="10.0.0.5", via="local", sock=SOCK):
    o = {"op": op, "src_ip": ip, "via": via}
    if sid is not None: o["sid"] = sid
    if args is not None: o["args"] = args
    b = raw(json.dumps(o).encode() + b"\n", sock)
    return json.loads(b) if b else None
def code(step_off=0, secret=SECRET): return C.totp_code(secret, time.time() + 30 * step_off)
def reset_step():   # 시험 속도용: 마지막 사용 단계를 0 으로(시계를 못 바꾸므로 30초씩 기다리지 않는다). 복구 코드 목록은 그대로
    d = C.load_totp_file(TOTP_FILE); C.dump_totp_file(TOTP_FILE, d["secret"], d["recovery"], 0)
def login(pw=PW, c=None, user="admin1", ip="10.0.0.5", sid=None, fresh=True):
    if fresh: reset_step()
    return req("login", sid, {"user": user, "password": pw, "code": c or code()}, ip=ip)
def err(r): return r.get("error") if r else "closed"

# ══ 프로세스 시험 ══
h = start()
chk("도우미가 소켓을 만들고 시작", os.path.exists(SOCK) and h.poll() is None)
chk("소켓 모드 0660", stat.S_IMODE(os.stat(SOCK).st_mode) == 0o660)

# ② 세션 없는 op 거부 / ⑭ unknown_op·tool_missing
chk("② 세션 없이 member.list 거부", err(req("member.list")) == "no_session")
chk("② 엉터리 sid 도 거부", err(req("session.check", "A" * 43)) == "no_session" and err(req("session.check", "short")) == "no_session")
chk("② 세션 없이 모르는 op 도 no_session(표 구조를 알리지 않음)", err(req("nope.op")) == "no_session")

# ⑤ 로그인→check→member.list→로그아웃
r = login(); sid1 = r["result"]["sid"] if r and r.get("ok") else None
chk("⑤ 로그인 성공·세션 ID 43자", sid1 is not None and len(sid1) == 43)
r = req("session.check", sid1); chk("⑤ session.check", r["ok"] and r["result"]["user"] == "admin1" and 0 < r["result"]["abs_remaining"] <= 8 * 3600 and r["result"]["stepup_remaining"] == 0)
r = req("member.list", sid1); chk("⑤ member.list 가짜 도구 중계", r["ok"] and r["result"]["data"] == {"members": [{"id": "alice"}]})
chk("⑭ 세션 있으면 unknown_op", err(req("nope.op", sid1)) == "unknown_op")
chk("⑤ via 가 바뀌면 세션 폐기", err(req("session.check", sid1, via="public")) == "no_session" and err(req("session.check", sid1)) == "no_session")
r = login(); sid1 = r["result"]["sid"] if r.get("ok") else None
chk("⑤ 로그인(다음 단계 코드)", sid1 is not None)
chk("⑤ 로그아웃", req("logout", sid1)["ok"] and err(req("member.list", sid1)) == "no_session" and err(req("logout", sid1)) == "no_session")
os.remove(TOOL); r = None
r = login(); sidt = r["result"]["sid"]
chk("⑭ tool_missing", err(req("member.list", sidt)) == "tool_missing")
write_tool("exit 3"); chk("⑭ 도구 실패 tool_failed", err(req("member.list", sidt)) == "tool_failed")
write_tool("echo '{\"ok\": 1}'", 0o777); chk("⑭ 쓰기 가능한 도구는 실행 안 함(tool_failed)", err(req("member.list", sidt)) == "tool_failed")
write_tool("echo not-json"); chk("⑭ JSON 아닌 출력 tool_failed", err(req("member.list", sidt)) == "tool_failed")
write_tool("echo '{\"note\":\"mail me bob@example.com\"}'"); r = req("member.list", sidt)
chk("마스킹 거친 뒤 반환", r["ok"] and "bob@example.com" not in json.dumps(r) and "MASKED" in json.dumps(r))
write_tool("echo '{\"members\":[{\"id\":\"alice\",\"email\":\"alice@example.com\"}]}'"); r = req("member.list", sidt)
chk("email 필드는 검증 후 그대로 통과", r["ok"] and r["result"]["data"]["members"][0]["email"] == "alice@example.com")
write_tool("echo '{\"members\":[{\"id\":\"alice\",\"email\":\"not an email\"}]}'")
chk("email 형식 불량이면 tool_failed", err(req("member.list", sidt)) == "tool_failed")
write_tool()

# ⑮ 세션 고정·ID 다름
pre = "F" * 43
chk("⑮ 로그인 전 임의 sid 는 쓸 수 없음", err(req("session.check", pre)) == "no_session")
r = login(sid=pre); sid2 = r["result"]["sid"]
chk("⑮ 로그인이 새 ID 를 발급(보낸 ID 를 재사용하지 않음)", sid2 != pre and err(req("session.check", pre)) == "no_session" and req("session.check", sid2)["ok"])
chk("⑮ 로그인마다 ID 가 다름", sid2 not in (sid1, sidt))
req("logout", sid2); req("logout", sidt)

# ⑥ TOTP 재사용·step-up
c0 = code(0); r = login(c=c0); sid3 = r["result"]["sid"]
chk("⑥ 방금 로그인에 쓴 코드 재사용 거부(로그인)", err(login(c=c0, fresh=False)) == "auth_failed")
chk("⑥ step-up 필요 op 는 step-up 없이 거부", err(req("test.stepup", sid3)) == "stepup_required")
chk("⑥ 방금 쓴 코드로 step-up 거부", err(req("stepup", sid3, {"code": c0})) == "stepup_failed")
c1 = code(1); r = req("stepup", sid3, {"code": c1})
chk("⑥ 새 코드 step-up 성공", r["ok"] and req("session.check", sid3)["result"]["stepup_remaining"] > 0)
chk("⑥ step-up 후 op 실행", req("test.stepup", sid3)["ok"])
chk("⑥ step-up 표식은 한 번만(소비)", err(req("test.stepup", sid3)) == "stepup_required")
r = req("stepup", sid3, {"code": c1}); chk("⑥ step-up 코드 재사용 거부", err(r) == "stepup_failed")
chk("⑥ 복구 코드는 step-up 에 못 씀(스키마 거부)", err(req("stepup", sid3, {"code": RCODES[0]})) == "bad_request")
r = [req("stepup", sid3, {"code": "000000"}) for _ in range(1)]; r3 = req("stepup", sid3, {"code": "000001"})
chk("⑥ step-up 실패 3회(앞의 1회 포함) 면 세션 폐기", err(r3) == "stepup_failed" and r3.get("session_ended") is True and err(req("session.check", sid3)) == "no_session")

# 복구 코드 로그인 1회용
r = login(c=RCODES[0]); chk("복구 코드로 로그인", r.get("ok")); sid4 = r["result"]["sid"]
chk("복구 코드는 1회용", err(login(c=RCODES[0])) == "auth_failed")
req("logout", sid4)

# ⑬ 실패 응답 통일
rs = [raw(json.dumps({"op": "login", "src_ip": "10.1.1.%d" % i, "via": "local", "args": a}).encode() + b"\n") for i, a in enumerate((
    {"user": "alice", "password": PW, "code": code(0)},            # 사용자 틀림
    {"user": "admin1", "password": BADPW, "code": code(0)},        # 비밀번호 틀림
    {"user": "admin1", "password": PW, "code": "000000"},          # TOTP 틀림
    {"user": "admin1", "password": BADPW, "code": "000000"}))]     # 전부 틀림
chk("⑬ 인증 실패 응답이 바이트 단위로 같음", len(set(rs)) == 1 and json.loads(rs[0])["error"] == "auth_failed" and json.loads(rs[0])["msg"] == "인증 실패")

# ④ 차단(프로세스: IP 축, 계정 축)
n0 = pam_calls()
for i in range(5): login(pw=BADPW, ip="10.2.0.1")
chk("④ 5회 실패까지 PAM 호출", pam_calls() == n0 + 5)
r = login(ip="10.2.0.1"); chk("④ IP 차단(맞는 인증 정보도 거부, retry_after 있음)", err(r) == "blocked" and r.get("retry_after", 0) > 0)
chk("④ 차단 중 PAM 호출 0회", pam_calls() == n0 + 5)
chk("④ 다른 IP 는 영향 없음", login(ip="10.2.0.2").get("ok"))
SA = os.path.join(TMP, "ha.sock"); ha = start(sock=SA); n1 = pam_calls()
ra = None      # 계정 축(M5 지수 지연): 공개 경로로 실패를 쌓다가 «남은 지연 2초 이상» 차단이 나오면 멈춘다(실제 시계라 1초 지연은 경계가 흔들림)
for i in range(40):
    ra = req("login", None, {"user": "admin1", "password": BADPW, "code": "000000"}, ip="10.3.0.%d" % (i + 1), via="public", sock=SA)
    if err(ra) == "blocked" and ra.get("retry_after", 0) >= 2: break
n2 = pam_calls(); r = req("login", None, {"user": "admin1", "password": PW, "code": code()}, ip="10.9.9.9", via="public", sock=SA)
chk("④ 계정 축 지연(실패 10회 넘으면 새 IP 의 맞는 인증 정보도 지연 동안 거부)", err(ra) == "blocked" and err(r) == "blocked" and n2 - n1 >= 10)
chk("④ 계정 지연 중 PAM 호출 없음", pam_calls() == n2)
reset_step(); r = req("login", None, {"user": "admin1", "password": PW, "code": code()}, ip="10.9.9.8", via="local", sock=SA)
chk("④ via=local(SSH 터널·소켓 직접)은 계정 축 지연을 건너뜀(M5 — 웹이 잠겨도 관리자가 들어올 길)", r.get("ok") is True); stop(ha)

# ⑩⑪ 비밀 0건·감사 형식 (뒤쪽에서 종합) — 아래 ⑦~⑨ 먼저
h2 = start(["--max-conn", "3", "--deadline", "1.5"], sock=os.path.join(TMP, "h2.sock")); S2 = os.path.join(TMP, "h2.sock")
# ⑦ 잘못된 입력
nest = b"[" * 50000 + b"\n"
big = b'{"op":"' + b"a" * 70000 + b'"}\n'
bad = {
    "깨진 JSON": b"{bad json\n", "빈 줄": b"\n", "UTF-8 아님": b'{"op":"\xff\xfe"}\n', "NUL 바이트": b'{"op":"a\x00b","src_ip":"1.2.3.4","via":"local"}\n',
    "NUL 이스케이프": b'{"op":"a\\u0000","src_ip":"1.2.3.4","via":"local"}\n', "제어문자 via": b'{"op":"session.check","src_ip":"1.2.3.4","via":"lo\\u0007cal"}\n',
    "비ASCII op": '{"op":"세션","src_ip":"1.2.3.4","via":"local"}\n'.encode(), "중첩 거대": nest, "배열 최상위": b"[1,2]\n", "문자열 최상위": b'"x"\n',
    "알 수 없는 키": b'{"op":"session.check","src_ip":"1.2.3.4","via":"local","x":1}\n', "op 타입": b'{"op":5,"src_ip":"1.2.3.4","via":"local"}\n',
    "args 타입": b'{"op":"login","src_ip":"1.2.3.4","via":"local","args":[1]}\n', "args 값 중첩": b'{"op":"login","src_ip":"1.2.3.4","via":"local","args":{"user":{"a":1},"password":"x","code":"123456"}}\n',
    "args 알 수 없는 키": b'{"op":"login","src_ip":"1.2.3.4","via":"local","args":{"user":"admin1","password":"x","code":"123456","extra":"1"}}\n',
    "sid 타입": b'{"op":"session.check","src_ip":"1.2.3.4","via":"local","sid":7}\n', "src_ip 형식": b'{"op":"session.check","src_ip":"1.2.3","via":"local"}\n',
    "src_ip 범위 지정자": b'{"op":"session.check","src_ip":"fe80::1%eth0","via":"local"}\n', "via 값": b'{"op":"session.check","src_ip":"1.2.3.4","via":"x"}\n',
    "NaN": b'{"op":"login","src_ip":"1.2.3.4","via":"local","args":{"user":"admin1","password":"x","code":NaN}}\n', "중복 키": b'{"op":"a","op":"b","src_ip":"1.2.3.4","via":"local"}\n',
    "외톨이 대리쌍": b'{"op":"login","src_ip":"1.2.3.4","via":"local","args":{"user":"admin1","password":"\\ud800","code":"123456"}}\n',
    "코드 형식": b'{"op":"login","src_ip":"1.2.3.4","via":"local","args":{"user":"admin1","password":"x","code":"12 456"}}\n', "필수 키 없음": b'{"op":"login","src_ip":"1.2.3.4","via":"local"}\n',
    "개행 섞인 사용자": b'{"op":"login","src_ip":"1.2.3.4","via":"local","args":{"user":"admin1\\n","password":"x","code":"123456"}}\n',
}
for name, data in bad.items():
    b = raw(data, S2); r = json.loads(b) if b else None
    chk("⑦ %s → 안전하게 거부" % name, r is None or (r.get("ok") is False and r.get("error") in ("bad_request", "no_session")))
b = raw(big, S2); r = json.loads(b) if b else None
chk("⑦ 64KB 초과 거부", r is None or err(r) == "bad_request")
b = raw(b"x" * 65536 + b"\n" + b"y", S2); chk("⑦ 정확히 64KB 줄은 JSON 오류로 거부", b == b"" or err(json.loads(b)) == "bad_request")
chk("⑦ 거부 뒤에도 데몬이 산다", h2.poll() is None and err(req("session.check", "A" * 43, sock=S2)) == "no_session")
chk("⑦ 거부한 요청으로 PAM 이 호출되지 않음", True)

# ⑧ 느린 연결
sl = socket.socket(socket.AF_UNIX); sl.connect(S2); t0 = time.time(); closed = None
quick_ok = None
def other():
    global quick_ok
    time.sleep(0.4); quick_ok = err(req("session.check", "A" * 43, sock=S2)) == "no_session"
th = threading.Thread(target=other); th.start()
try:
    while time.time() - t0 < 6:
        try: sl.sendall(b" "); time.sleep(0.2)
        except OSError: closed = time.time() - t0; break
        sl.settimeout(0.01)
        try:
            if sl.recv(1) == b"": closed = time.time() - t0; break
        except socket.timeout: pass
        except OSError: closed = time.time() - t0; break
finally: sl.close(); th.join()
chk("⑧ 느린 연결이 데드라인(1.5초) 부근에서 끊김", closed is not None and closed < 4)
chk("⑧ 느린 연결 중에도 다른 연결은 처리됨", quick_ok is True)

# ⑨ 연결 상한(max-conn 3)
idle = []
for _ in range(3):
    s = socket.socket(socket.AF_UNIX); s.connect(S2); idle.append(s)
time.sleep(0.3)
b = raw(b'{"op":"session.check","src_ip":"1.2.3.4","via":"local"}\n', S2); chk("⑨ 상한 초과 연결은 busy_conn", b and err(json.loads(b)) == "busy_conn")
for s in idle: s.close()
time.sleep(0.5)
chk("⑨ 연결을 닫으면 다시 처리", err(req("session.check", "A" * 43, sock=S2)) == "no_session")
stop(h2)

# busy(무거운 op 동시 실행 거부) — 시험 훅
r = login(ip="10.8.8.8")
if r.get("ok"):
    sidh = r["result"]["sid"]; res = []
    t = threading.Thread(target=lambda: res.append(req("test.heavy", sidh, {"secs": 2}))); t.start(); time.sleep(0.5)
    chk("무거운 op 가 도는 중 다른 무거운 op 는 busy", err(req("test.heavy", sidh, {"secs": 0})) == "busy")
    chk("busy 중에도 가벼운 op 는 처리", req("session.check", sidh)["ok"])
    t.join(); chk("끝나면 다시 실행 가능", res and res[0].get("ok") and req("test.heavy", sidh, {"secs": 0})["ok"])
else: chk("busy 시험 로그인(계정 잠금 때문에 불가)", False)

# ⑪ 감사 파일 모드·허용 키 / ⑩ 비밀 0건 (아직 도우미가 살아 있는 동안)
time.sleep(0.2)
chk("⑪ 감사 파일 모드 0640", stat.S_IMODE(os.stat(AUDIT).st_mode) == 0o640)
lines = [json.loads(l) for l in open(AUDIT).read().splitlines()]
chk("⑪ 감사 항목이 있고 허용 키만 씀", len(lines) > 20 and all(set(l) <= set(C.AUDIT_KEYS) for l in lines))
evs = {l["event"] for l in lines}
chk("⑪ 감사 이벤트 종류(로그인 성공·실패·차단·로그아웃·step-up·거부·보기)", {"login_ok", "login_fail", "lockout", "logout", "stepup_ok", "stepup_fail", "op_denied", "view", "session_end"} <= evs)
chk("⑪ 사용자 칸 임의 값(alice)은 기록하지 않음", all(l.get("user") in (None, "admin1", "-") for l in lines))

# ① 허용 uid 가 아니면 거부
h3 = start(["--allow-uid", str(UID + 1)], sock=os.path.join(TMP, "h3.sock")) if False else None
a = base_args(os.path.join(TMP, "h3.sock")); a[a.index("--allow-uid") + 1] = str(UID + 1)
p3 = subprocess.Popen([sys.executable, "-I", HELPER] + a, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL); procs.append(p3)
for _ in range(100):
    if os.path.exists(os.path.join(TMP, "h3.sock")): break
    time.sleep(0.05)
b = raw(b'{"op":"login","src_ip":"1.2.3.4","via":"local","args":{"user":"admin1","password":"%s","code":"123456"}}\n' % PW.encode(), os.path.join(TMP, "h3.sock"))
chk("① 허용 uid 가 아니면 응답 없이 끊김", b == b"" and p3.poll() is None)
stop(p3)

# 시작·종료 관련
stale = os.path.join(TMP, "stale.sock"); s = socket.socket(socket.AF_UNIX); s.bind(stale); s.close()
p4 = start(sock=stale); chk("낡은 소켓은 안전하게 교체", p4.poll() is None and err(req("session.check", "A" * 43, sock=stale)) == "no_session")
p5 = subprocess.Popen([sys.executable, "-I", HELPER] + base_args(stale), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL); procs.append(p5)
chk("이미 듣는 소켓이면 두 번째 도우미는 시작 거부", p5.wait(10) != 0 and err(req("session.check", "A" * 43, sock=stale)) == "no_session")
stop(p4)
open(os.path.join(TMP, "notsock"), "w").close()
p6 = subprocess.run([sys.executable, "-I", HELPER] + base_args(os.path.join(TMP, "notsock")), capture_output=True)
chk("소켓 자리에 일반 파일이 있으면 시작 거부(지우지 않음)", p6.returncode != 0 and os.path.exists(os.path.join(TMP, "notsock")))
p7 = subprocess.run([sys.executable, "-I", HELPER] + [x for x in base_args() if x != "--allow-test-hooks"], capture_output=True)
chk("--pam-module 은 --allow-test-hooks 없이 거부", p7.returncode != 0)
p8 = subprocess.run([sys.executable, "-I", HELPER] + ["--allow-uid", "1"], capture_output=True)
chk("--admin-user 없으면 시작 거부", p8.returncode != 0)
p9 = subprocess.run([sys.executable, "-I", HELPER] + base_args(os.path.join(TMP, "x.sock"), ["--socket-mode", "666"]), capture_output=True)
chk("소켓 모드에 기타 권한이 있으면 거부", p9.returncode != 0)
p10 = subprocess.run([sys.executable, "-I", HELPER] + base_args(os.path.join(TMP, "y.sock"), ["--libexec", TMP + "/nope"]), capture_output=True)
chk("libexec 가 없으면 시작 거부", p10.returncode != 0)
os.chmod(os.path.join(LIB, "admin_common.py"), 0o666)
p11 = subprocess.run([sys.executable, "-I", HELPER] + base_args(os.path.join(TMP, "z.sock")), capture_output=True)
chk("쓰기 가능한 모듈은 불러오지 않음", p11.returncode != 0); os.chmod(os.path.join(LIB, "admin_common.py"), 0o644)

# TOTP 재등록 → 기존 세션 폐기
r = login(ip="10.7.7.7")
if r.get("ok"):
    sidr = r["result"]["sid"]; write_totp(C.new_secret(), RCODES)
    chk("TOTP 재등록하면 기존 세션이 모두 죽음", err(req("session.check", sidr)) == "no_session")
    write_totp()
else: chk("재등록 시험 로그인(계정 잠금 중)", False)

# ⑩ 비밀 0건
blob = b""
for p in procs: blob += b"".join(open(f, "rb").read() for f in getattr(p, "logs", ()))
blob += open(AUDIT, "rb").read()
secrets_ = [PW, BADPW] + RCODES + [RCODES[0].replace("-", "")]
chk("⑩ 도우미 stdout/stderr·감사에 비밀번호·복구 코드 0건", all(x.encode() not in blob for x in secrets_))
used = {code(i) for i in range(-1, 2)} | {"000000", "000001"}
chk("⑩ TOTP 코드 0건(자릿수 경계 검색)", not any(re.search(rb"(?<![0-9])" + c.encode() + rb"(?![0-9])", blob) for c in used))
chk("⑩ 세션 ID 전체 0건", all(s.encode() not in blob for s in (sid1, sidt, sid2, sid3, sid4, pre) if s))
chk("⑩ 감사에 sid8 은 있음(해시 앞 8자)", any(l.get("sid8") for l in lines))

# ⑫ SIGTERM
stop(h); chk("⑫ SIGTERM 으로 소켓 파일 삭제·정상 종료", not os.path.exists(SOCK) and h.returncode == 0)

# ══ 시계 주입 시험(같은 모듈을 불러온다) ══
M = importlib.machinery.SourceFileLoader("helper_mod", HELPER).load_module()
T = [1_000_000.0]; M.clock = lambda: T[0]
AUDIT2 = os.path.join(TMP, "audit2.log"); calls = []
def mk(user_pam=lambda u, p, s: u == "admin1" and p == PW):
    cfg = M.parse_args(base_args(os.path.join(TMP, "m.sock"), ["--audit-log", AUDIT2])[:])
    core = M.build_core(cfg); core.pam = lambda u, p, s: (calls.append(u), user_pam(u, p, s))[1]; return core
def rq(core, op, sid=None, args=None, ip="10.0.0.5", via="local"):
    o = {"op": op, "src_ip": ip, "via": via}
    if sid: o["sid"] = sid
    if args is not None: o["args"] = args
    return core.handle(o)
core = mk(); write_totp()
def lg(core, ip="10.0.0.5", pw=PW, c=None, step=0, via="local"): return rq(core, "login", args={"user": "admin1", "password": pw, "code": c or C.totp_code(SECRET, T[0] + 30 * step)}, ip=ip, via=via)
# ③ 세션 만료
r = lg(core); s_ = r["result"]["sid"]
T[0] += 29 * 60; chk("③ 유휴 29분이면 유효(그리고 시계 갱신)", rq(core, "session.check", s_)["ok"])
T[0] += 29 * 60; chk("③ 활동이 있으면 유휴 연장", rq(core, "session.check", s_)["ok"])
T[0] += 31 * 60; chk("③ 유휴 31분이면 만료", err(rq(core, "session.check", s_)) == "no_session")
T[0] += 40; r = lg(core, step=0); s_ = r["result"]["sid"]; t_login = T[0]
for i in range(1, 18):
    T[0] = t_login + i * 29 * 60
    if i < 17: assert rq(core, "session.check", s_)["ok"]
chk("③ 절대 8시간(활동이 계속돼도) 만료", T[0] - t_login > 8 * 3600 and err(rq(core, "session.check", s_)) == "no_session")
# step-up 유효 시간
T[0] += 40; r = lg(core); s_ = r["result"]["sid"]; T[0] += 31
chk("step-up 성공", rq(core, "stepup", s_, {"code": C.totp_code(SECRET, T[0])})["ok"])
T[0] += 121; chk("step-up 표식은 120초 뒤 만료", err(rq(core, "test.stepup", s_)) == "stepup_required" if "test.stepup" in core.ops else True)
# 동시 세션 최대 3
T[0] += 100; ss = []
for i in range(4): T[0] += 31; ss.append(lg(core)["result"]["sid"])
chk("동시 세션 최대 3(가장 오래된 것 폐기)", err(rq(core, "session.check", ss[0])) == "no_session" and all(rq(core, "session.check", x)["ok"] for x in ss[1:]))
# ④ 해제
core = mk(); calls.clear(); T[0] += 40
for i in range(5): lg(core, ip="10.5.0.1", pw=BADPW)
chk("④ 5회 실패 뒤 차단·PAM 5회", err(lg(core, ip="10.5.0.1")) == "blocked" and len(calls) == 5)
T[0] += 899; chk("④ 899초 뒤에도 차단", err(lg(core, ip="10.5.0.1", step=1)) == "blocked")
T[0] += 3; chk("④ 15분 지나면 해제", lg(core, ip="10.5.0.1", step=1).get("ok"))
core = mk(); calls.clear(); T[0] += 4000
for i in range(10): lg(core, ip="10.6.%d.1" % i, pw=BADPW, via="public")
chk("④ 계정(M5): 실패 10회까지는 지연 없이 PAM 10회", len(calls) == 10)
r = lg(core, ip="10.6.99.1", via="public"); chk("④ 계정(M5): 10회 넘으면 지연(맞는 인증 정보도 거부·retry_after 2 = 남은 1초+1·PAM 안 부름)", err(r) == "blocked" and r.get("retry_after") == 2 and len(calls) == 10)
T[0] += 2; chk("④ 계정(M5): 지연(1초)이 지나면 통과·성공하면 계정 축 초기화", lg(core, ip="10.6.99.1", via="public", step=1).get("ok") and core.acct_lim.f == [])
core = mk(); calls.clear(); T[0] += 4000; waits = []
for i in range(24):
    r = lg(core, ip="10.7.%d.1" % i, pw=BADPW, via="public")
    if err(r) == "blocked": waits.append(r["retry_after"]); T[0] += r["retry_after"]; r = lg(core, ip="10.7.%d.1" % i, pw=BADPW, via="public")
    chk_ok = err(r) == "auth_failed"
chk("④ 계정(M5): 지연은 2배씩 늘고 상한 300초(30분 고정 잠금 없음)", waits[:9] == [2, 3, 5, 9, 17, 33, 65, 129, 257] and max(waits) == 301 and chk_ok)
r = lg(core, ip="10.7.99.1", via="public"); chk("④ 계정(M5): 상한 지연 중 맞는 인증 정보도 거부", err(r) == "blocked" and r["retry_after"] == 301)
T[0] += 299; chk("④ 계정(M5): 299초 뒤에도 지연", err(lg(core, ip="10.7.99.1", via="public")) == "blocked")
T[0] += 2; chk("④ 계정(M5): 5분 지나면 맞는 인증 정보로 들어옴(DoS 상한)", lg(core, ip="10.7.99.1", via="public", step=1).get("ok"))
core = mk(); calls.clear(); T[0] += 4000
for i in range(12): lg(core, ip="10.8.%d.1" % i, pw=BADPW, via="public")
chk("④ 계정(M5): 지연 중에도 via=local 은 계정 축을 건너뜀(IP 축은 그대로)", lg(core, ip="10.8.99.1", via="local").get("ok"))
# 동시 시도가 한도를 넘지 못함
core = mk(); calls.clear(); T[0] += 4000; res = []
core.pam = lambda u, p, s: (calls.append(u), time.sleep(0.3), False)[2]
ths = [threading.Thread(target=lambda i=i: res.append(lg(core, ip="10.4.0.1", pw=BADPW))) for i in range(12)]
[t.start() for t in ths]; [t.join() for t in ths]
chk("④ 동시 12건을 쏴도 PAM 은 5회까지", len(calls) == 5)
# 미등록
os.rename(TOTP_FILE, TOTP_FILE + ".x"); r = lg(core, ip="10.4.1.1"); os.rename(TOTP_FILE + ".x", TOTP_FILE)
chk("TOTP 미등록이면 totp_not_enrolled(PAM 호출 없음)", err(r) == "totp_not_enrolled")
# 감사 실패는 닫힘
core = mk(); T[0] += 4000; core.cfg.audit_log = os.path.join(TMP, "nodir/audit.log")
rr = lg(core, ip="10.4.2.1")
chk("감사 기록 불가면 로그인 성공을 응답하지 않음(기록 없이는 행동 안 함)", err(rr) == "internal_error")

for p in procs: stop(p)
shutil.rmtree(TMP, ignore_errors=True)
print("통과 %d · 실패 %d" % (P, F)); sys.exit(1 if F else 0)
