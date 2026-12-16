#!/usr/bin/env python3
"""회원 안내 전달 채널 시험(운영 경로를 건드리지 않는다: 임시 «가짜 root» 폴더 · 가짜 systemctl/getent/notify-mail · 로컬 가짜 HTTP 서버).
실행: bash kit/tests/onboard_channels_test.sh   (렌더링된 트리 경로를 TREE 환경변수로 받는다)
"""
import base64, hashlib, http.client, http.server, importlib.machinery, importlib.util, json, os, re, socket, stat, subprocess, sys, tempfile, threading, time, unittest

PFX = "tst"
TREE = os.environ["TREE"]                       # render.py 가 만든 렌더링 트리(접두어 tst)
HERE = os.path.dirname(os.path.abspath(__file__))
KIT = os.path.dirname(HERE)
FR = tempfile.mkdtemp(prefix="onboard-test-")   # 가짜 root
ME = os.popen("id -un").read().strip()          # 회원·링크 서비스 계정 역할(현재 사용자)
PNG = base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")
PW = "Zk7Qm2"                                   # 시험용 초기 비밀번호(실제 비밀 아님)

UID = os.geteuid(); MYGROUP = os.popen("id -gn").read().strip()

def fake(src_rel, dst_rel, root_uid=None):
    """렌더링된 도구를 가짜 root 아래로 복사하면서 운영 경로·root 확인·계정 이름을 시험용으로 바꾼다."""
    s = open(os.path.join(TREE, src_rel), encoding="utf-8").read()
    s = re.sub(r'(?<=["\'=\s])/(?:etc|run|srv|opt|usr/local/sbin)/(?=tst)', FR + r"\g<0>", s)
    s = s.replace("os.geteuid() != 0", "False").replace("[[ $EUID -ne 0 ]]", "[[ 0 -ne 0 ]]")
    s = s.replace('LINK_USER = "tst-link"', f'LINK_USER = "{ME}"')
    s = re.sub(r"^ROOT_UID = 0", f"ROOT_UID = {UID if root_uid is None else root_uid}", s, flags=re.M)   # 시험은 root 가 아니므로 «root 소유» 기준을 현재 사용자로(소유자 확인 분기는 root_uid 를 다르게 줘서 따로 시험)
    s = s.replace('PFX_GROUP = "tst"', f'PFX_GROUP = "{MYGROUP}"')
    s = s.replace("DEADLINE, MAX_CONN = 15, 64", "DEADLINE, MAX_CONN = 3, 8")   # 시험이 오래 걸리지 않게 줄인 값(운영 15초·64)
    d = os.path.join(FR, dst_rel); os.makedirs(os.path.dirname(d), exist_ok=True)
    open(d, "w", encoding="utf-8").write(s); os.chmod(d, 0o755); return d

def setup_root():
    for d in (f"etc/{PFX}/secrets", f"run/{PFX}/member-secrets", f"srv/{PFX}/onboarding", "bin", "usr/local/sbin", f"opt/{PFX}/scripts"):
        os.makedirs(os.path.join(FR, d), exist_ok=True)
    os.chmod(os.path.join(FR, f"etc/{PFX}/secrets"), 0o700)
    global SERVER, LINKTOOL, DELIVER, SEAL
    SERVER = fake(f"host/sbin/{PFX}-link-server", f"usr/local/sbin/{PFX}-link-server")
    LINKTOOL = fake(f"host/sbin/{PFX}-member-link", f"usr/local/sbin/{PFX}-member-link")
    DELIVER = fake(f"host/sbin/{PFX}-onboard-deliver", f"usr/local/sbin/{PFX}-onboard-deliver")
    SEAL = fake(f"host/scripts/{PFX}-onboarding-seal", f"opt/{PFX}/scripts/{PFX}-onboarding-seal")
    b = os.path.join(FR, "bin")
    def sh(name, body): p = os.path.join(b, name); open(p, "w").write("#!/bin/bash\n" + body); os.chmod(p, 0o755)
    sh("getent", f'[ "$1" = shadow ] && echo "$2:!:${{FAKE_LASTCHG:-0}}:0:99999:7:::" || exit 2\n')   # 마지막 변경일 0 = 첫 로그인 변경 전
    sh("systemctl", f'echo "systemctl $*" >> {FR}/calls.log; env >> {FR}/envs.log; exit 0\n')
    sh("systemd-run", f'echo "systemd-run $*" >> {FR}/calls.log; env >> {FR}/envs.log; exit "${{FAKE_SYSTEMD_RUN_RC:-0}}"\n')
    sh("curl", 'case "${FAKE_CURL:-ok}" in\n  ok) printf "HTTP/2 404\\r\\ncache-control: no-store\\r\\nreferrer-policy: no-referrer\\r\\n\\r\\n";;\n  caddyok) printf "HTTP/2 200\\r\\ncontent-type: text/plain\\r\\n\\r\\n";;\n  *) exit 7;;\nesac\n')   # 공개 주소 점검용 가짜 curl: ok=링크 서비스의 404 · caddyok=Caddyfile 기본 응답 · 그 밖=연결 실패
    n = os.path.join(FR, f"usr/local/sbin/{PFX}-notify-mail")   # 가짜 SMTP 발송기: 받은 인자를 기록한다
    open(n, "w").write(f'#!/bin/bash\necho "$*" >> {FR}/mail.log\nenv >> {FR}/envs.log\nwhile [ $# -gt 0 ]; do [ "$1" = --link-file ] && {{ echo "LINKFILE mode=$(stat -c %a "$2") content=$(cat "$2") path=$2" >> {FR}/mail.log; }}; shift; done\n[ -n "$FAKE_MAIL_FAIL" ] && {{ echo "실패: 연결 거부 $(cat "${{@: -1}}" 2>/dev/null)" >&2; exit 1; }}\nexit 0\n'); os.chmod(n, 0o755)
    open(os.path.join(FR, f"etc/{PFX}/secrets/onboarding-notify-token"), "w").write("n8n-test-token\n"); os.chmod(os.path.join(FR, f"etc/{PFX}/secrets/onboarding-notify-token"), 0o600)

def free_port():
    s = socket.socket(); s.bind(("127.0.0.1", 0)); p = s.getsockname()[1]; s.close(); return p

def write_site(**kv):
    with open(os.path.join(FR, f"etc/{PFX}/site.env"), "w") as f:
        for k, v in kv.items(): f.write(f'{k}="{v}"\n')

def secret_file(name, text, mode=0o600):
    p = os.path.join(FR, f"etc/{PFX}/secrets/{name}"); open(p, "w").write(text); os.chmod(p, mode); return p

def member_files(user=ME, png=True):
    d = os.path.join(FR, f"srv/{PFX}/onboarding/{user}"); os.makedirs(d, exist_ok=True)
    for n in ("pairing.png", "pairing-url.txt", "print.html"):   # 앞선 시험이 남긴 링크·파일 정리
        if os.path.islink(os.path.join(d, n)): os.unlink(os.path.join(d, n))
    open(os.path.join(d, "pairing-url.txt"), "w").write("paseo://pair?offer=TESTOFFER123\n")
    if png: open(os.path.join(d, "pairing.png"), "wb").write(PNG)
    pf = os.path.join(FR, f"run/{PFX}/member-secrets/{user}.password"); open(pf, "w").write(PW + "\n"); os.chmod(pf, 0o600)
    return d, pf

def ENV(extra=None, **kw): return dict(os.environ, PATH=os.path.join(FR, "bin") + ":" + os.environ["PATH"], **(extra or {}), **kw)

class Hook(http.server.BaseHTTPRequestHandler):
    """가짜 webhook/n8n/텔레그램 수신기: 받은 요청을 기록한다."""
    got = []; status = 200
    def log_message(self, *a): pass
    def do_POST(self):
        n = int(self.headers.get("Content-Length", 0)); Hook.got.append((self.path, dict(self.headers), self.rfile.read(n).decode()))
        self.send_response(Hook.status); self.send_header("Content-Length", "2"); self.end_headers(); self.wfile.write(b"ok")

def start_hook():
    srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Hook); threading.Thread(target=srv.serve_forever, daemon=True).start(); return srv, srv.server_address[1]

LINK_PORT = None   # Channels 가 띄우는 시험용 링크 서비스 포트(deliver 의 발급 전 점검이 실제로 응답을 확인한다)

def run_deliver(**site):
    """deliver 실행. 반환: (rc, 표준 출력(로그로 갈 내용), 비밀 출력(터미널로만 갈 내용))."""
    write_site(**{"DOMAIN": "example.org", "BRAND": "Test", "ONBOARD_LINK_PORT": LINK_PORT, **site})
    d, pf = member_files(); sp = os.path.join(FR, "secret.out"); open(sp, "w").close()
    fd = os.open(sp, os.O_WRONLY)
    r = subprocess.run([sys.executable, DELIVER, "deliver", "--user", ME, "--email", "m@example.org", "--password-file", pf, "--secret-fd", str(fd)],
                       capture_output=True, text=True, env=ENV(), pass_fds=(fd,), timeout=60)
    os.close(fd)
    return r.returncode, r.stdout + r.stderr, open(sp).read()

def grp_name(gid):
    import grp
    return grp.getgrgid(gid).gr_name

def reset_calls():
    for n in ("calls.log", "mail.log", "envs.log"):
        try: os.unlink(os.path.join(FR, n))
        except OSError: pass
    Hook.got.clear(); Hook.status = 200

def calls(n="calls.log"):
    try: return open(os.path.join(FR, n)).read()
    except OSError: return ""

# ------------------------------------------------------------------ 1. 링크 서비스
class LinkService(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        setup_root(); cls.port = free_port()
        write_site(DOMAIN="example.org", BRAND="Test", ONBOARD_LINK_PORT=cls.port, ONBOARD_LINK_TTL_HOURS=24)
        cls.store = os.path.join(FR, f"run/{PFX}-link"); cls.logp = os.path.join(FR, "server.log")
        os.makedirs(cls.store, exist_ok=True)
        cls.proc = subprocess.Popen([sys.executable, "-I", SERVER], stdout=open(cls.logp, "w"), stderr=subprocess.STDOUT)
        for _ in range(50):
            try: socket.create_connection(("127.0.0.1", cls.port), timeout=0.2).close(); break
            except OSError: time.sleep(0.1)
        cls.n = 0; cls.tokens = []
    @classmethod
    def tearDownClass(cls): cls.proc.terminate(); cls.proc.wait()
    def ip(self):
        LinkService.n += 1; return f"192.0.2.{LinkService.n}"   # 시험마다 다른 «클라이언트 IP»(X-Forwarded-For)
    def req(self, method, path, body=None, ip=None, headers=None):
        c = http.client.HTTPConnection("127.0.0.1", self.port, timeout=10)
        h = {"X-Onboard-Client-IP": ip or self.ip(), **(headers or {})}   # Caddy 가 덮어쓰는 전용 헤더(시험에서는 직접 넣는다)
        if body is not None: h.setdefault("Content-Type", "application/x-www-form-urlencoded")
        c.request(method, path, body=body, headers=h); r = c.getresponse(); data = r.read().decode("utf-8", "replace"); hd = {k.lower(): v for k, v in r.getheaders()}; c.close()
        return r.status, hd, data
    def issue(self, ttl=None):
        member_files()
        cmd = [sys.executable, LINKTOOL, "issue", ME, "--machine"] + (["--ttl-hours", str(ttl)] if ttl else [])
        r = subprocess.run(cmd, capture_output=True, text=True, env=ENV()); self.assertEqual(r.returncode, 0, r.stderr)
        url = r.stdout.strip(); tok = url.rsplit("/", 1)[1]; self.tokens.append(tok); return tok
    def form(self, page): return re.search(r'name="f" value="([^"]+)"', page).group(1)
    def exists(self, tok): return os.path.exists(os.path.join(self.store, hashlib.sha256(tok.encode()).hexdigest() + ".json"))

    def test_01a_probe_path_is_not_counted_as_failure(self):   # 1.9.4: 서버 자신의 점검(preflight·--check·doctor)이 자기 IP 를 차단하면 안 된다
        ip = self.ip()
        for _ in range(30):   # 실패 한도(15분 10번)를 훨씬 넘겨도
            st, h, _ = self.req("GET", "/start/" + "P" * 22 + "/probe", ip=ip)
            self.assertEqual(st, 404); self.assertIn("no-store", h.get("cache-control", "")); self.assertEqual(h.get("referrer-policy"), "no-referrer")
        tok = self.issue(); st, _, page = self.req("GET", "/start/" + tok, ip=ip)   # 그 IP 로 진짜 링크가 열린다(차단되지 않음)
        self.assertEqual(st, 200); self.assertIn('name="f"', page)

    def test_01b_legacy_43_char_link_still_opens(self):   # 1.9.3 이하로 발급한 43자 링크가 업데이트 뒤에도 열려야 한다
        tok = self.issue(); legacy = "L" * 43
        src = os.path.join(self.store, hashlib.sha256(tok.encode()).hexdigest() + ".json"); rec = json.load(open(src))
        rec["h"] = hashlib.sha256(legacy.encode()).hexdigest()   # 기록 안의 해시도 같이 바꿔야 서버의 대조를 통과한다
        dst = os.path.join(self.store, rec["h"] + ".json"); json.dump(rec, open(dst, "w")); os.chmod(dst, 0o600); os.unlink(src)
        st, _, page = self.req("GET", "/start/" + legacy); self.assertEqual(st, 200); self.assertIn('name="f"', page)

    def test_01_issue_stores_only_hash(self):
        tok = self.issue(); self.assertEqual(len(tok), 22)                  # 128 비트 urlsafe = 22자(1.9.4~)
        names = os.listdir(self.store); self.assertEqual(names, [hashlib.sha256(tok.encode()).hexdigest() + ".json"])
        body = open(os.path.join(self.store, names[0])).read(); self.assertNotIn(tok, body)   # 원문 토큰은 기록에 없다
        self.assertEqual(stat.S_IMODE(os.stat(os.path.join(self.store, names[0])).st_mode), 0o600)
        self.assertEqual(stat.S_IMODE(os.stat(self.store).st_mode), 0o700)
    def test_02_get_does_not_consume(self):
        tok = self.issue()
        for _ in range(3):   # 메신저 미리보기 봇이 여러 번 열어도
            st, h, page = self.req("GET", f"/start/{tok}"); self.assertEqual(st, 200)
            self.assertIn("열기", page); self.assertNotIn(PW, page); self.assertNotIn("pairing", page.lower())
        self.assertTrue(self.exists(tok))
    def test_03_post_consumes_once(self):
        tok = self.issue(); ip = self.ip()
        _, _, page = self.req("GET", f"/start/{tok}", ip=ip); f = self.form(page)
        st, h, page = self.req("POST", f"/start/{tok}", f"f={f}", ip=ip); self.assertEqual(st, 200)
        self.assertIn(PW, page); self.assertIn("data:image/png;base64,", page); self.assertIn("TESTOFFER123", page); self.assertIn("한 번만", page)
        self.assertFalse(self.exists(tok))
        st2, _, p2 = self.req("POST", f"/start/{tok}", f"f={f}", ip=ip); self.assertNotEqual(st2, 200); self.assertNotIn(PW, p2)   # 재전송
        st3, _, p3 = self.req("GET", f"/start/{tok}", ip=ip); self.assertEqual(st3, 404); self.assertNotIn(PW, p3)
    def test_04_csrf_form_token(self):
        a, b = self.issue(), self.issue()   # 같은 회원이라 a 는 b 발급 때 폐기된다 → 다른 링크로 교차 시험은 회원 하나뿐이라 b 만 유효
        ip = self.ip()
        st, _, _ = self.req("POST", f"/start/{b}", "", ip=ip); self.assertEqual(st, 400)                    # 폼 토큰 없음
        _, _, page = self.req("GET", f"/start/{b}", ip=ip); f = self.form(page)
        st, _, p = self.req("POST", f"/start/{b}", "f=" + "x" * len(f), ip=ip); self.assertEqual(st, 400); self.assertNotIn(PW, p)   # 틀린 폼 토큰
        self.assertTrue(self.exists(b))                                                                       # 실패해도 링크는 살아 있다
        st, _, p = self.req("POST", f"/start/{b}", f"f={f}", ip=ip); self.assertEqual(st, 200); self.assertIn(PW, p)
    def test_05_bot_opens_first_human_still_works(self):
        tok = self.issue(); _, _, p1 = self.req("GET", f"/start/{tok}"); _, _, p2 = self.req("GET", f"/start/{tok}")   # 사람 폼 p1, 봇 폼 p2
        st, _, p = self.req("POST", f"/start/{tok}", f"f={self.form(p1)}"); self.assertEqual(st, 200); self.assertIn(PW, p)
    def test_06_race_only_one_wins(self):
        tok = self.issue(); forms = [self.form(self.req("GET", f"/start/{tok}")[2]) for _ in range(4)]; res = []
        ts = [threading.Thread(target=lambda f=f: res.append(self.req("POST", f"/start/{tok}", f"f={f}")[0])) for f in forms]
        [t.start() for t in ts]; [t.join() for t in ts]; self.assertEqual(sorted(res).count(200), 1)
    def test_07_expiry(self):
        tok = self.issue(); p = os.path.join(self.store, hashlib.sha256(tok.encode()).hexdigest() + ".json")
        rec = json.load(open(p)); rec["exp"] = int(time.time()) - 5; json.dump(rec, open(p, "w"))
        st, _, page = self.req("GET", f"/start/{tok}"); self.assertEqual(st, 404); self.assertNotIn(PW, page)
        tok2 = self.issue(ttl=1); rec = json.load(open(os.path.join(self.store, hashlib.sha256(tok2.encode()).hexdigest() + ".json")))
        self.assertAlmostEqual(rec["exp"] - rec["created"], 3600, delta=2)
    def test_08_bad_tokens_and_paths(self):
        tok = self.issue()   # «유효한» 토큰으로 변형 경로를 시험한다(무효 토큰이라 404 인 것은 증거가 못 된다)
        for path in ("//start/" + tok, "/START/" + tok, "/Start/" + tok, "/start/" + tok + "/", "/start/" + tok + "/extra", "/start//" + tok, "/start/%2e%2e/start/" + tok,
                     "/start/" + tok[:-1], "/start/" + tok + "A", "/start/short", "/start/" + "A" * 43, "/start/" + "../" * 5 + "etc/passwd",
                     "/start/%2e%2e%2f%2e%2e%2fetc%2fpasswd", "/start/" + "A" * 200, "/start/" + "a$b" * 20, "/start/", "/start", "/", "/admin"):
            st, _, page = self.req("GET", path); self.assertEqual(st, 404, path); self.assertNotIn("root:", page); self.assertNotIn("name=\"f\"", page)
            self.assertEqual(self.req("POST", path, "f=x")[0] in (400, 404), True, path)
        c = http.client.HTTPConnection("127.0.0.1", self.port, timeout=10)   # 절대형 요청줄
        c.putrequest("GET", "http://example.org/start/" + tok, skip_host=True); c.putheader("Host", "example.org"); c.putheader("X-Onboard-Client-IP", self.ip()); c.endheaders()
        self.assertEqual(c.getresponse().status, 404); c.close()
        self.assertTrue(self.exists(tok)); self.assertEqual(self.req("GET", f"/start/{tok}")[0], 200)   # 정확한 경로만 열린다
    def test_09_rate_limit_per_ip(self):
        ip = "198.51.100.7"
        for _ in range(10): self.assertEqual(self.req("GET", "/start/" + "A" * 43, ip=ip)[0], 404)
        st, h, _ = self.req("GET", "/start/" + "A" * 43, ip=ip); self.assertEqual(st, 429); self.assertIn("retry-after", h)
        tok = self.issue(); self.assertEqual(self.req("GET", f"/start/{tok}", ip=ip)[0], 429)         # 차단된 IP 는 올바른 링크도 못 연다
        self.assertEqual(self.req("GET", f"/start/{tok}", ip="198.51.100.8")[0], 200)                  # 다른 IP 는 영향 없음
    def test_10_headers(self):
        tok = self.issue(); ip = self.ip()
        r200 = self.req("GET", f"/start/{tok}", ip=ip); r404 = self.req("GET", "/start/" + "B" * 43); r405 = self.req("PUT", "/start/x")
        for st, h, _ in (r200, r404, r405):
            self.assertEqual(h["cache-control"], "no-store"); self.assertEqual(h["referrer-policy"], "no-referrer"); self.assertIn("noindex", h["x-robots-tag"])
            csp = h["content-security-policy"]; self.assertIn("default-src 'none'", csp); self.assertNotRegex(csp, r"https?:"); self.assertIn("frame-ancestors 'none'", csp)
            self.assertEqual(h["x-content-type-options"], "nosniff")
        self.assertNotRegex(r200[2], r'(src|href)="https?://')                                          # 외부 리소스 없음
        self.assertEqual(r405[1]["allow"], "GET, POST")
        nonce = re.search(r"nonce-([A-Za-z0-9_-]+)", r200[1]["content-security-policy"]).group(1); self.assertIn(f'nonce="{nonce}"', r200[2])
    def test_10b_font_route(self):
        st, h, b = self.req("GET", "/start/pretendard.woff2")
        self.assertEqual(st, 200); self.assertTrue(h["content-type"].startswith("font/woff2")); self.assertIn("max-age", h["cache-control"])
        self.assertIn("font-src 'self'", h["content-security-policy"]); self.assertNotEqual(self.req("POST", "/start/pretendard.woff2", body=b"x")[0], 200)
        tok = self.issue(); self.assertEqual(self.req("GET", f"/start/{tok}")[0], 200)                  # 글꼴 요청은 토큰을 소비하지도 실패 횟수를 세지도 않는다
    def test_11_methods_do_not_consume(self):
        tok = self.issue(); ip = self.ip()
        for m in ("HEAD", "PUT", "DELETE", "PATCH", "OPTIONS"): self.assertEqual(self.req(m, f"/start/{tok}", ip=ip)[0], 405, m)
        self.assertTrue(self.exists(tok))
    def test_12_body_limit(self):
        tok = self.issue(); ip = self.ip(); _, _, page = self.req("GET", f"/start/{tok}", ip=ip)
        st, _, _ = self.req("POST", f"/start/{tok}", "f=" + "A" * 5000, ip=ip); self.assertEqual(st, 413)
        c = http.client.HTTPConnection("127.0.0.1", self.port, timeout=5); c.request("POST", f"/start/{tok}", headers={"X-Onboard-Client-IP": ip, "Content-Type": "application/x-www-form-urlencoded"})
        self.assertIn(c.getresponse().status, (400, 411, 413)); self.assertTrue(self.exists(tok))
    def test_13_reissue_revokes_old(self):
        a = self.issue(); b = self.issue(); self.assertNotEqual(a, b)
        self.assertEqual(self.req("GET", f"/start/{a}")[0], 404); self.assertEqual(self.req("GET", f"/start/{b}")[0], 200)
    def test_14_issue_refusals(self):
        pf = os.path.join(FR, f"run/{PFX}/member-secrets/{ME}.password"); member_files()
        os.unlink(pf); r = subprocess.run([sys.executable, LINKTOOL, "issue", ME, "--machine"], capture_output=True, text=True, env=ENV())
        self.assertNotEqual(r.returncode, 0); self.assertIn("초기 비밀번호 파일이 없습니다", r.stderr); self.assertEqual(r.stdout, "")   # 봉인된 회원
        member_files(); r = subprocess.run([sys.executable, LINKTOOL, "issue", ME, "--machine"], capture_output=True, text=True, env=ENV(FAKE_LASTCHG="20400"))
        self.assertNotEqual(r.returncode, 0); self.assertIn("이미 바꾼", r.stderr)                                                        # 비밀번호가 이미 바뀜
        r = subprocess.run([sys.executable, LINKTOOL, "issue", "Bad Name", "--machine"], capture_output=True, text=True, env=ENV()); self.assertNotEqual(r.returncode, 0)
    def test_15_seal_revokes_link_and_files(self):
        tok = self.issue(); d, pf = member_files(); open(os.path.join(d, "print.html"), "w").write("x")
        r = subprocess.run(["bash", SEAL, ME], capture_output=True, text=True, env=ENV()); self.assertEqual(r.returncode, 0, r.stderr + r.stdout)
        self.assertEqual(self.req("GET", f"/start/{tok}")[0], 404); self.assertFalse(os.path.exists(pf))
        for f in ("print.html", "pairing.png", "pairing-url.txt"): self.assertFalse(os.path.exists(os.path.join(d, f)), f)
        r = subprocess.run([sys.executable, LINKTOOL, "issue", ME, "--machine"], capture_output=True, text=True, env=ENV()); self.assertNotEqual(r.returncode, 0)   # 봉인 뒤 재발급 거부
    def test_99_logs_have_no_secrets(self):
        time.sleep(0.3); log = open(self.logp).read(); self.assertIn("link=", log)
        for t in self.tokens: self.assertNotIn(t, log)
        self.assertNotIn(PW, log); self.assertNotIn("TESTOFFER123", log); self.assertNotIn("/start/", log); self.assertNotIn("Traceback", log)
        self.assertTrue(any(hashlib.sha256(t.encode()).hexdigest()[:8] in log for t in self.tokens))   # 로그에는 해시 앞 8자만
    def test_18_non_ascii_form_is_400_without_traceback(self):
        tok = self.issue(); ip = self.ip(); self.req("GET", f"/start/{tok}", ip=ip)
        for body in (b"f=\xff\xfe\xc3\x28", "f=한글토큰".encode(), b"\xff\xff", b"f=%ff"):
            c = http.client.HTTPConnection("127.0.0.1", self.port, timeout=10)
            c.request("POST", f"/start/{tok}", body=body, headers={"X-Onboard-Client-IP": ip, "Content-Type": "application/x-www-form-urlencoded"})
            r = c.getresponse(); r.read(); c.close(); self.assertEqual(r.status, 400, body)
        self.assertTrue(self.exists(tok)); time.sleep(0.2); self.assertNotIn("Traceback", open(self.logp).read())
    def test_19_same_form_token_race_single_winner(self):
        tok = self.issue(); f = self.form(self.req("GET", f"/start/{tok}")[2]); res = []
        ts = [threading.Thread(target=lambda: res.append(self.req("POST", f"/start/{tok}", f"f={f}")[0])) for _ in range(6)]
        [t.start() for t in ts]; [t.join() for t in ts]; self.assertEqual(res.count(200), 1, res)
    def test_20_forged_xff_cannot_bypass_ip_limit(self):
        for i in range(10): self.assertEqual(self.req("GET", "/start/" + "C" * 43, ip="203.0.113.9", headers={"X-Forwarded-For": f"10.9.9.{i}"})[0], 404)
        c = http.client.HTTPConnection("127.0.0.1", self.port, timeout=10)   # 전용 헤더 없이 XFF 만 바꿔 보내면 연결 상대(127.0.0.1)로 센다 — XFF 는 무시된다
        codes = []
        for i in range(12):
            c = http.client.HTTPConnection("127.0.0.1", self.port, timeout=10); c.request("GET", "/start/" + "D" * 43, headers={"X-Forwarded-For": f"10.8.8.{i}"}); r = c.getresponse(); r.read(); codes.append(r.status); c.close()
        self.assertEqual(codes[0], 404); self.assertEqual(codes[-1], 429); self.assertLessEqual(codes.index(429), 10)   # XFF 가 달라도 한 사람으로 센다(앞선 시험의 실패 몇 건이 이미 포함될 수 있음)
        self.assertEqual(self.req("GET", "/start/" + "C" * 43, ip="203.0.113.9", headers={"X-Forwarded-For": "10.1.1.1"})[0], 429)      # 전용 헤더 값으로는 차단 유지
        bad = self.req("GET", "/start/" + "E" * 43, headers={"X-Onboard-Client-IP": "not-an-ip"}); self.assertIn(bad[0], (404, 429))        # 형식 오류 → 연결 상대로 폴백(예외 없음)
    def test_21_total_deadline_cuts_slow_requests(self):
        t0 = time.time(); so = socket.create_connection(("127.0.0.1", self.port)); so.settimeout(1.5); so.sendall(b"GET /start/x HTTP/1.1\r\n"); closed = False
        while time.time() - t0 < 9:                     # 바이트를 계속 흘려 소켓 읽기 제한(10초)은 피하지만 총 시간 제한(시험용 3초)에는 걸린다
            try: so.sendall(b"X-A: b\r\n")
            except OSError: closed = True; break
            try:
                if so.recv(100) == b"": closed = True; break
            except socket.timeout: pass
            except OSError: closed = True; break
            time.sleep(0.5)
        so.close(); self.assertTrue(closed); self.assertLess(time.time() - t0, 7)
    def test_22_connection_cap_returns_503(self):
        held = [socket.create_connection(("127.0.0.1", self.port)) for _ in range(8)]; time.sleep(0.4)
        try:
            c = http.client.HTTPConnection("127.0.0.1", self.port, timeout=5); c.request("GET", "/start/" + "F" * 43, headers={"X-Onboard-Client-IP": self.ip()}); r = c.getresponse(); self.assertEqual(r.status, 503); c.close()
        finally: [h.close() for h in held]
        time.sleep(0.6); self.assertEqual(self.req("GET", "/start/" + "F" * 43)[0], 404)   # 연결이 정리되면 다시 받는다
    def test_22b_thread_start_failure_does_not_leak_connection_slots(self):
        """스레드를 못 만드는 상황(TasksMax 도달)을 흉내: 실패한 연결이 세마포어를 돌려주지 않으면 허용 수가 영구히 줄어 서비스가 503 으로 굳는다."""
        mod = importlib.machinery.SourceFileLoader("linksrv", SERVER).load_module()
        srv = mod.Server(("127.0.0.1", 0), mod.H); port = srv.server_address[1]
        threading.Thread(target=srv.serve_forever, daemon=True).start()
        real = threading.Thread.start; fail = [True]
        def start(t):
            if fail[0] and getattr(getattr(t, "_target", None), "__name__", "") == "process_request_thread": raise RuntimeError("can't start new thread")
            return real(t)
        threading.Thread.start = start
        try:
            for _ in range(mod.MAX_CONN * 3):   # 허용 수(시험용 8)의 3배 실패 — 누수가 있다면 이미 모두 소진
                so = socket.create_connection(("127.0.0.1", port)); so.settimeout(2)
                try: so.recv(10)
                except OSError: pass
                so.close()
        finally: fail[0] = False; threading.Thread.start = real
        try:
            self.assertEqual(srv._sem._value, mod.MAX_CONN)   # 반납됨
            c = http.client.HTTPConnection("127.0.0.1", port, timeout=5); c.request("GET", "/start/" + "G" * 43, headers={"X-Onboard-Client-IP": self.ip()}); r = c.getresponse(); self.assertEqual(r.status, 404); c.close()   # 503 으로 굳지 않음
        finally: srv.shutdown(); srv.server_close()
    def test_23_consumed_expired_unknown_look_identical(self):
        """1.9.7: 소비됨·만료·없는 링크는 같은 404 안내(토큰 존재 여부를 알려 주는 오라클 금지). 폼 토큰 오류(링크 살아 있음)만 별도."""
        tok = self.issue(); ip = self.ip(); f = self.form(self.req("GET", f"/start/{tok}", ip=ip)[2])
        st, _, p = self.req("POST", f"/start/{tok}", "f=" + "z" * len(f), ip=ip); self.assertEqual(st, 400); self.assertIn("다시 열어", p); self.assertIn("아직 사용되지 않았", p)   # 폼 토큰 오류 — 링크 살아 있음
        self.assertEqual(self.req("POST", f"/start/{tok}", f"f={f}", ip=ip)[0], 200)
        tok2 = self.issue(); pth = os.path.join(self.store, hashlib.sha256(tok2.encode()).hexdigest() + ".json")
        rec = json.load(open(pth)); rec["exp"] = int(time.time()) - 5; json.dump(rec, open(pth, "w"))
        norm = lambda page: re.sub(r"nonce[-=]\"?[\w-]+", "N", page)
        used = self.req("GET", f"/start/{tok}", ip=ip); expired = self.req("GET", f"/start/{tok2}", ip=ip); unknown = self.req("GET", "/start/" + "G" * 43, ip=ip)
        for st, h, p in (used, expired, unknown):
            self.assertEqual(st, 404); self.assertIn("이미 사용했거나 만료된 링크입니다. 관리자에게 새 링크 발급을 요청하세요", p); self.assertNotIn(PW, p)
            self.assertEqual(h.get("cache-control"), "no-store"); self.assertEqual(h.get("referrer-policy"), "no-referrer")
        self.assertEqual(norm(used[2]), norm(expired[2])); self.assertEqual(norm(used[2]), norm(unknown[2]))   # 본문까지 같다
        st, _, p = self.req("POST", f"/start/{tok}", f"f={f}", ip=ip); self.assertIn("이미 사용했거나 만료", p); self.assertNotIn(PW, p)   # 소비 뒤 POST 도 같은 안내
        st, _, p = self.req("GET", f"/start/{tok}/probe", ip=ip); self.assertEqual(st, 404)   # 점검용 경로(없는 주소)는 그대로 404
    def test_17_status_and_revoke_cli(self):
        self.issue(); r = subprocess.run([sys.executable, LINKTOOL, "status"], capture_output=True, text=True, env=ENV()); self.assertIn(ME, r.stdout)
        for line in r.stdout.splitlines(): self.assertNotRegex(line, r"[A-Za-z0-9_-]{40,}")
        r = subprocess.run([sys.executable, LINKTOOL, "revoke", ME], capture_output=True, text=True, env=ENV()); self.assertEqual(r.returncode, 0)
        r = subprocess.run([sys.executable, LINKTOOL, "status", ME], capture_output=True, text=True, env=ENV()); self.assertIn("링크 없음", r.stdout)

# ------------------------------------------------------------------ 2. 채널 선택 로직
class Channels(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        global LINK_PORT
        setup_root(); cls.srv, cls.hp = start_hook()
        LINK_PORT = free_port(); write_site(DOMAIN="example.org", BRAND="Test", ONBOARD_LINK_PORT=LINK_PORT)
        os.makedirs(os.path.join(FR, f"run/{PFX}-link"), exist_ok=True)
        cls.link_proc = subprocess.Popen([sys.executable, "-I", SERVER], stdout=subprocess.DEVNULL, stderr=subprocess.STDOUT)
        for _ in range(50):
            try: socket.create_connection(("127.0.0.1", LINK_PORT), timeout=0.2).close(); break
            except OSError: time.sleep(0.1)
    @classmethod
    def tearDownClass(cls): cls.link_proc.terminate(); cls.link_proc.wait()
    def setUp(self): reset_calls()
    def test_default_is_screen(self):
        rc, out, sec = run_deliver(); self.assertEqual(rc, 0)
        self.assertIn(PW, sec); self.assertNotIn(PW, out)                                 # 비밀은 비밀 출력으로만(로그로 가는 출력에는 없음)
        self.assertEqual(calls("mail.log"), ""); self.assertNotIn("systemd-run", calls())  # 직접 전달 — 자동 봉인 예약 없음
    def test_legacy_mail_mode_none(self):
        rc, out, sec = run_deliver(MAIL_MODE="none"); self.assertIn(PW, sec)
    def test_legacy_mail_mode_smtp_derives_smtp_screen(self):
        rc, out, sec = run_deliver(MAIL_MODE="smtp"); self.assertEqual(rc, 0)
        self.assertIn("--password-file", calls("mail.log")); self.assertNotIn(PW, sec)     # 메일이 성공했으므로 화면 표시는 하지 않는다
        self.assertIn("systemd-run", calls()); self.assertFalse(os.path.exists(os.path.join(FR, f"run/{PFX}/member-secrets/{ME}.password")))   # 예전과 같이 봉인 예약·비밀번호 파일 삭제
        os.environ["FAKE_MAIL_FAIL"] = "1"
        try: rc, out, sec = run_deliver(MAIL_MODE="smtp")
        finally: del os.environ["FAKE_MAIL_FAIL"]
        self.assertEqual(rc, 0); self.assertIn("경고: 전달 채널 smtp 실패", out); self.assertIn(PW, sec)   # 메일 실패 → screen 보루, 등록은 그대로 완료
        self.assertNotIn(PW, out)                                                          # 오류 문구에 비밀번호가 새지 않음(가림)
    def test_legacy_mail_mode_n8n(self):
        write_site(); path = f"http://127.0.0.1:{self.hp}"
        rc, out, sec = run_deliver(MAIL_MODE="n8n"); self.assertIn("n8n", out)             # 주소는 localhost:5678 고정 — 이 시험에서는 연결 실패 → screen 보루
        self.assertIn("경고: 전달 채널 n8n 실패", out); self.assertIn(PW, sec)
    def test_order_and_continue_after_failure(self):
        os.environ["FAKE_MAIL_FAIL"] = "1"
        try: rc, out, sec = run_deliver(ONBOARD_CHANNELS="smtp print link", ONBOARD_LINK_TTL_HOURS="2")
        finally: del os.environ["FAKE_MAIL_FAIL"]
        i = [out.index(x) for x in ("전달 채널 smtp", "전달 채널 print", "전달 채널 link")]; self.assertEqual(i, sorted(i))   # 목록 순서대로
        self.assertIn("경고: 전달 채널 smtp 실패", out); self.assertIn("성공: 전달 채널 print", out); self.assertIn("성공: 전달 채널 link", out)
        self.assertNotIn("화면 표시(screen)로 대신", out)                                   # print·link 가 성공했으므로 보루 불필요
        self.assertRegex(sec, r"https://example\.org/start/[A-Za-z0-9_-]{22}(?![A-Za-z0-9_-])"); self.assertNotIn(PW, sec)   # 링크 채널은 비밀번호가 아니라 링크만 화면에
    def test_all_fail_falls_back_to_screen_even_if_not_listed(self):
        os.environ["FAKE_MAIL_FAIL"] = "1"
        try: rc, out, sec = run_deliver(ONBOARD_CHANNELS="smtp webhook", ONBOARD_WEBHOOK_URL_FILE="/nonexistent")
        finally: del os.environ["FAKE_MAIL_FAIL"]
        self.assertEqual(rc, 0); self.assertIn("화면 표시(screen)로 대신", out); self.assertIn(PW, sec)
    def test_webhook_alone_does_not_count_as_delivery(self):
        u = secret_file("onboard-webhook-url", f"http://127.0.0.1:{self.hp}/hook\n")
        rc, out, sec = run_deliver(ONBOARD_CHANNELS="webhook", ONBOARD_WEBHOOK_ALLOW_HTTP="1"); self.assertEqual(len(Hook.got), 1)
        self.assertIn(PW, sec)                                                             # webhook 만으로는 비밀이 전달되지 않았으므로 화면 표시
    def test_unknown_channel_skipped(self):
        rc, out, sec = run_deliver(ONBOARD_CHANNELS="fax screen"); self.assertEqual(rc, 0); self.assertIn("알 수 없는 전달 채널 'fax'", out); self.assertIn(PW, sec)
    def test_screen_position_irrelevant(self):
        rc, out, sec = run_deliver(ONBOARD_CHANNELS="screen print"); self.assertIn("성공: 전달 채널 print", out); self.assertNotIn(PW, sec)   # print 가 성공 → screen 은 보루로만
    def test_link_failure_then_fallback(self):
        write_site(); d, pf = member_files(); os.unlink(pf)                                # 비밀번호 파일 없음 → deliver 가 일찍 끝난다
        write_site(ONBOARD_CHANNELS="link"); r = subprocess.run([sys.executable, DELIVER, "deliver", "--user", ME, "--password-file", pf], capture_output=True, text=True, env=ENV())
        self.assertEqual(r.returncode, 1); self.assertIn("읽을 수 없어", r.stdout)
        rc, out, sec = run_deliver(ONBOARD_CHANNELS="link")
        os.environ["FAKE_LASTCHG"] = "99999"
        try: rc, out, sec = run_deliver(ONBOARD_CHANNELS="link")
        finally: del os.environ["FAKE_LASTCHG"]
        self.assertEqual(rc, 0); self.assertIn("경고: 전달 채널 link 실패", out); self.assertIn(PW, sec)   # 링크를 못 만들면 화면 보루
    def test_link_preflight_service_down_falls_back_to_screen_without_issuing(self):
        st = os.path.join(FR, f"run/{PFX}-link"); [os.unlink(os.path.join(st, n)) for n in os.listdir(st)]   # 앞선 시험이 발급한 링크 정리
        rc, out, sec = run_deliver(ONBOARD_CHANNELS="link", ONBOARD_LINK_PORT=free_port())   # 아무도 듣지 않는 포트
        self.assertEqual(rc, 0); self.assertIn("전달 채널 link 실패 — 링크 서비스 점검 실패", out); self.assertIn("응답하지 않습니다", out)
        self.assertIn(PW, sec); self.assertNotIn("/start/", sec)                              # screen 보루가 비밀번호를 내보냈고 링크는 없다
        self.assertEqual(os.listdir(os.path.join(FR, f"run/{PFX}-link")), [])                  # 링크 파일 미발급
        self.assertNotIn("systemd-run", calls()); self.assertTrue(os.path.exists(os.path.join(FR, f"run/{PFX}/member-secrets/{ME}.password")))   # 봉인 예약 없음·비밀번호 파일 유지
    def test_link_preflight_ok_keeps_link_and_skips_screen(self):
        rc, out, sec = run_deliver(ONBOARD_CHANNELS="link"); self.assertEqual(rc, 0)
        self.assertIn("성공: 전달 채널 link", out); self.assertIn("/start/", sec); self.assertNotIn(PW, sec)
        self.assertIn("systemd-run", calls())                                                 # 링크가 살아 있으니 봉인 예약
    def test_link_preflight_public_path_caddy_default_or_unreachable_falls_back(self):
        st = os.path.join(FR, f"run/{PFX}-link"); [os.unlink(os.path.join(st, n)) for n in os.listdir(st)]
        for mode, why in (("caddyok", "이어지지 않습니다(응답 200)"), ("down", "연결하지 못했습니다")):
            reset_calls(); os.environ["FAKE_CURL"] = mode
            try: rc, out, sec = run_deliver(ONBOARD_CHANNELS="link")
            finally: del os.environ["FAKE_CURL"]
            self.assertEqual(rc, 0); self.assertIn("전달 채널 link 실패", out); self.assertIn(why, out); self.assertIn(PW, sec); self.assertNotIn("/start/", sec)
            self.assertEqual(os.listdir(os.path.join(FR, f"run/{PFX}-link")), [])
    def test_mail_link_only(self):
        rc, out, sec = run_deliver(ONBOARD_CHANNELS="smtp link", MAIL_LINK_ONLY="1"); m = calls("mail.log")
        argv = m.split("LINKFILE")[0]
        self.assertIn("--link-file", argv); self.assertNotIn("--password-file", m); self.assertNotIn("https://", argv)       # 링크는 명령줄(ps 에 보임)에 없다
        mm = re.search(r"LINKFILE mode=(\d+) content=(https://example\.org/start/\S+) path=(\S+)", m); self.assertTrue(mm); self.assertEqual(mm.group(1), "600")   # 0600 파일로 넘어갔고
        self.assertFalse(os.path.exists(mm.group(3)))                                                                         # 사용 뒤 삭제됨
        self.assertNotIn(PW, m + sec)
        reset_calls(); rc, out, sec = run_deliver(ONBOARD_CHANNELS="smtp", MAIL_LINK_ONLY="1")                  # link 없이 LINK_ONLY → 메일 안 보냄(fail closed)
        self.assertEqual(calls("mail.log"), ""); self.assertIn(PW, sec)
    def test_mail_with_link_default_sends_password_mail(self):
        run_deliver(ONBOARD_CHANNELS="smtp link"); self.assertIn("--password-file", calls("mail.log"))
    # ---- 1.9.6 MAIL_PASEO: 메일에 1회 열람 링크(= 비밀번호로 가는 길)가 있으므로 MAIL_LINK_ONLY 와 같은 «비밀 전달 성공» 판정
    def pw_file(self): return os.path.join(FR, f"run/{PFX}/member-secrets/{ME}.password")
    def test_paseo_mail_counts_as_secret_delivery_like_link_only(self):
        res = {}
        for k in ("MAIL_LINK_ONLY", "MAIL_PASEO"):
            reset_calls(); rc, out, sec = run_deliver(ONBOARD_CHANNELS="smtp link", **{k: "1"}); res[k] = (rc, "전달 채널 screen" in out, PW in sec, bool(re.search(r"--on-active=\d+s", calls())), os.path.exists(self.pw_file()), "/start/" in sec)
        self.assertEqual(res["MAIL_PASEO"], res["MAIL_LINK_ONLY"]); self.assertEqual(res["MAIL_PASEO"], (0, False, False, True, True, True))   # screen 보루 없음·링크 유효시간 기준 봉인
    def test_paseo_mail_argv_has_no_values(self):
        run_deliver(ONBOARD_CHANNELS="smtp link", MAIL_PASEO="1"); m = calls("mail.log"); argv = m.split("LINKFILE")[0]
        self.assertIn("--paseo", argv); self.assertIn("--link-file", argv); self.assertNotIn("--password-file", argv); self.assertNotIn("https://", argv); self.assertNotIn("TESTOFFER123", m)
        mm = re.search(r"LINKFILE mode=(\d+) content=(https://example\.org/start/\S+) path=(\S+)", m); self.assertTrue(mm); self.assertEqual(mm.group(1), "600"); self.assertFalse(os.path.exists(mm.group(3)))
    def test_paseo_mail_without_link_channel_fails_closed(self):
        rc, out, sec = run_deliver(ONBOARD_CHANNELS="smtp", MAIL_PASEO="1")
        self.assertEqual(calls("mail.log"), ""); self.assertIn("MAIL_PASEO=1 인데", out); self.assertIn(PW, sec)   # 메일 안 보냄·screen 보루
    def test_paseo_mail_failure_falls_through_to_link_and_screen_not_needed(self):
        os.environ["FAKE_MAIL_FAIL"] = "1"
        try: rc, out, sec = run_deliver(ONBOARD_CHANNELS="smtp link", MAIL_PASEO="1")
        finally: del os.environ["FAKE_MAIL_FAIL"]
        self.assertEqual(rc, 0); self.assertIn("전달 채널 smtp 실패", out); self.assertIn("성공: 전달 채널 link", out); self.assertNotIn("TESTOFFER123", out + sec)
    def test_paseo_plus_link_only_is_refused_at_runtime(self):
        rc, out, sec = run_deliver(ONBOARD_CHANNELS="smtp link", MAIL_PASEO="1", MAIL_LINK_ONLY="1")
        self.assertEqual(calls("mail.log"), ""); self.assertIn("동시에 1 일 수 없습니다", out)
    def test_default_mail_unchanged(self):
        rc, out, sec = run_deliver(ONBOARD_CHANNELS="smtp"); self.assertIn("--password-file", calls("mail.log")); self.assertNotIn("--paseo", calls("mail.log")); self.assertIn("--on-active=900s", calls()); self.assertFalse(os.path.exists(self.pw_file()))
    def test_registration_survives_every_channel_failing(self):
        os.environ["FAKE_MAIL_FAIL"] = "1"
        try: rc, out, sec = run_deliver(ONBOARD_CHANNELS="smtp n8n link webhook print", ONBOARD_WEBHOOK_URL_FILE="/nonexistent")
        finally: del os.environ["FAKE_MAIL_FAIL"]
        self.assertEqual(rc, 0)

    # ---- 3. webhook
    def hook(self, fmt, include="1", **extra):
        reset_calls()
        secret_file("onboard-webhook-url", f"http://127.0.0.1:{self.hp}/hook?k=SECRETKEY\n")
        secret_file("onboard-telegram.env", "TELEGRAM_BOT_TOKEN=123:BOTTOKEN\nTELEGRAM_CHAT_ID=-1001\n")
        return run_deliver(ONBOARD_CHANNELS="link webhook", ONBOARD_WEBHOOK_FORMAT=fmt, ONBOARD_WEBHOOK_ALLOW_HTTP="1", ONBOARD_WEBHOOK_INCLUDE_LINK=include,
                           ONBOARD_WEBHOOK_TELEGRAM_API=f"http://127.0.0.1:{self.hp}", **extra)
    def assert_no_secrets(self, body):
        for bad in (PW, "TESTOFFER123", "paseo://", "pairing", "base64"): self.assertNotIn(bad, body)
    def test_webhook_generic(self):
        rc, out, sec = self.hook("generic"); path, hd, body = Hook.got[0]; j = json.loads(body)
        self.assertEqual(path, "/hook?k=SECRETKEY"); self.assertEqual(j["event"], "member.created"); self.assertEqual(j["member"], ME)
        self.assertRegex(j["link_url"], r"^https://example\.org/start/[A-Za-z0-9_-]{22}$"); self.assert_no_secrets(body); self.assertNotIn("m@example.org", body)
        self.assertNotIn("SECRETKEY", out)                                                  # 주소(비밀)는 로그에도 안 나옴
    def test_webhook_default_has_no_link_even_when_link_channel_ran(self):
        for fmt in ("generic", "slack", "discord", "telegram"):
            rc, out, sec = self.hook(fmt, include="0"); body = Hook.got[0][2]
            self.assertNotIn("/start/", body); self.assertNotIn("link_url", body); self.assertIn("관리자에게 받으세요", body); self.assert_no_secrets(body)
            self.assertRegex(sec, r"https://example\.org/start/")                         # 링크는 관리자 화면에만
        rc, out, sec = self.hook("generic", include="0"); self.assertNotIn("1회 열람 링크 포함", out)
    def test_webhook_include_link_warns_in_check_and_test(self):
        secret_file("onboard-webhook-url", "https://hooks.example.org/x\n")
        write_site(ONBOARD_CHANNELS="link webhook", ONBOARD_WEBHOOK_INCLUDE_LINK="1")
        r = subprocess.run([sys.executable, DELIVER, "--check"], capture_output=True, text=True, env=ENV()); self.assertIn("경고: webhook 에 1회 열람 링크", r.stdout)
        write_site(ONBOARD_CHANNELS="webhook", ONBOARD_WEBHOOK_INCLUDE_LINK="1", ONBOARD_WEBHOOK_ALLOW_HTTP="1"); secret_file("onboard-webhook-url", f"http://127.0.0.1:{self.hp}/h\n")
        r = subprocess.run([sys.executable, DELIVER, "--test-webhook"], capture_output=True, text=True, env=ENV()); self.assertIn("경고: ONBOARD_WEBHOOK_INCLUDE_LINK=1", r.stdout)
    def test_webhook_slack_discord_telegram(self):
        _, out, _ = self.hook("slack"); b = json.loads(Hook.got[0][2]); self.assertEqual(list(b), ["text"]); self.assertIn(ME, b["text"]); self.assert_no_secrets(Hook.got[0][2])
        _, out, _ = self.hook("discord"); b = json.loads(Hook.got[0][2]); self.assertEqual(list(b), ["content"]); self.assert_no_secrets(Hook.got[0][2])
        _, out, _ = self.hook("telegram"); path, _, body = Hook.got[0]; b = json.loads(body)
        self.assertEqual(path, "/bot123:BOTTOKEN/sendMessage"); self.assertEqual(b["chat_id"], "-1001"); self.assertIn(ME, b["text"]); self.assert_no_secrets(body)
        self.assertNotIn("BOTTOKEN", out)
    def test_webhook_without_link_says_password_sent_separately(self):
        reset_calls(); secret_file("onboard-webhook-url", f"http://127.0.0.1:{self.hp}/h\n")
        run_deliver(ONBOARD_CHANNELS="webhook", ONBOARD_WEBHOOK_ALLOW_HTTP="1", ONBOARD_WEBHOOK_FORMAT="slack"); body = Hook.got[0][2]
        self.assertNotIn("/start/", body); self.assertIn("관리자에게 받으세요", body); self.assert_no_secrets(body)
    def test_webhook_rejects_http_by_default(self):
        reset_calls(); secret_file("onboard-webhook-url", f"http://127.0.0.1:{self.hp}/h\n")
        rc, out, sec = run_deliver(ONBOARD_CHANNELS="webhook"); self.assertEqual(Hook.got, []); self.assertIn("https://", out)
    def test_webhook_secret_file_must_be_private_and_under_secrets(self):
        reset_calls(); secret_file("onboard-webhook-url", f"http://127.0.0.1:{self.hp}/h\n", 0o644)
        rc, out, sec = run_deliver(ONBOARD_CHANNELS="webhook", ONBOARD_WEBHOOK_ALLOW_HTTP="1"); self.assertEqual(Hook.got, []); self.assertIn("권한이 너무 넓", out)
        outside = os.path.join(FR, "outside-url"); open(outside, "w").write(f"http://127.0.0.1:{self.hp}/h\n"); os.chmod(outside, 0o600)
        rc, out, sec = run_deliver(ONBOARD_CHANNELS="webhook", ONBOARD_WEBHOOK_ALLOW_HTTP="1", ONBOARD_WEBHOOK_URL_FILE=outside); self.assertEqual(Hook.got, []); self.assertIn("아래 파일", out)
    def test_webhook_http_error_reported_without_url(self):
        reset_calls(); secret_file("onboard-webhook-url", f"http://127.0.0.1:{self.hp}/h?k=SECRETKEY\n"); Hook.status = 500
        rc, out, sec = run_deliver(ONBOARD_CHANNELS="webhook", ONBOARD_WEBHOOK_ALLOW_HTTP="1"); self.assertIn("HTTP 500", out); self.assertNotIn("SECRETKEY", out); self.assertEqual(rc, 0)

    # ---- 4. print
    def test_print_creates_sheet_and_seal_removes(self):
        rc, out, sec = run_deliver(ONBOARD_CHANNELS="print"); p = os.path.join(FR, f"srv/{PFX}/onboarding/{ME}/print.html")
        self.assertTrue(os.path.isfile(p)); doc = open(p).read()
        for want in (ME, PW, "data:image/png;base64,", "ssh " + ME + "@", "첫 로그인"): self.assertIn(want, doc)
        self.assertEqual(stat.S_IMODE(os.stat(p).st_mode) & 0o007, 0)                       # 기타 사용자에게는 닫혀 있다
        self.assertNotIn(PW, out + sec)                                                      # 화면에는 경로 안내만
        self.assertNotIn("systemd-run", calls())                                             # 대면 전달용 — 자동 봉인 예약 없음
        r = subprocess.run(["bash", SEAL, ME], capture_output=True, text=True, env=ENV()); self.assertEqual(r.returncode, 0, r.stderr); self.assertFalse(os.path.exists(p))
    def test_print_html_escapes(self):
        d, pf = member_files(); open(pf, "w").write("<b>&x\n"); write_site(ONBOARD_CHANNELS="print")
        r = subprocess.run([sys.executable, DELIVER, "deliver", "--user", ME, "--password-file", pf], capture_output=True, text=True, env=ENV())
        doc = open(os.path.join(d, "print.html")).read(); self.assertIn("&lt;b&gt;&amp;x", doc); self.assertNotIn("<b>&x", doc)

    # ---- 온보딩 파일 안전(M1)·비밀 경로(M2·L6)
    def onboard_dir(self): return os.path.join(FR, f"srv/{PFX}/onboarding/{ME}")
    def test_print_refuses_symlinked_inputs_and_does_not_follow_print_html_link(self):
        d, pf = member_files(); victim = os.path.join(FR, "victim.txt"); open(victim, "w").write("KEEP")
        if os.path.exists(os.path.join(d, "print.html")): os.unlink(os.path.join(d, "print.html"))
        os.unlink(os.path.join(d, "pairing.png")); os.symlink(victim, os.path.join(d, "pairing.png"))      # 회원이 심은 심볼릭 링크
        write_site(ONBOARD_CHANNELS="print", DOMAIN="example.org"); sp = os.path.join(FR, "s.out"); open(sp, "w").close(); fd = os.open(sp, os.O_WRONLY)
        r = subprocess.run([sys.executable, DELIVER, "deliver", "--user", ME, "--password-file", pf, "--secret-fd", str(fd)], capture_output=True, text=True, env=ENV(), pass_fds=(fd,)); os.close(fd)
        self.assertIn("경고: 전달 채널 print 실패", r.stdout); self.assertIn("심볼릭 링크일 수", r.stdout); self.assertFalse(os.path.exists(os.path.join(d, "print.html")))
        os.unlink(os.path.join(d, "pairing.png")); open(os.path.join(d, "pairing.png"), "wb").write(PNG)
        os.symlink(victim, os.path.join(d, "print.html"))                                                  # print.html 자리에 링크
        rc, out, sec = run_deliver(ONBOARD_CHANNELS="print"); self.assertEqual(open(victim).read(), "KEEP")  # 링크를 따라 쓰지 않는다
        self.assertFalse(os.path.islink(os.path.join(d, "print.html"))); self.assertIn(PW, open(os.path.join(d, "print.html")).read())
    def test_symlinked_onboarding_dir_rejected(self):
        real = os.path.join(FR, "elsewhere"); os.makedirs(real, exist_ok=True); member_files()
        d = self.onboard_dir(); bak = d + ".bak"; os.rename(d, bak); os.symlink(real, d)
        try:
            rc, out, sec = run_deliver(ONBOARD_CHANNELS="print link")
            self.assertIn("안전하지 않습니다", out); self.assertNotIn("print.html", os.listdir(real))        # 링크 대상에 print.html 을 만들지 않았다(pairing 파일은 시험 준비 코드가 만든 것)
        finally: os.unlink(d); os.rename(bak, d)
    def test_root_owner_required(self):   # 소유자 확인 분기: «root» 기준 uid 를 일부러 현재 사용자와 다르게 둔 복사본
        alt_deliver = fake(f"host/sbin/{PFX}-onboard-deliver", f"usr/local/sbin/alt-deliver", root_uid=UID + 1)
        alt_link = fake(f"host/sbin/{PFX}-member-link", f"usr/local/sbin/alt-link", root_uid=UID + 1)
        d, pf = member_files(); write_site(ONBOARD_CHANNELS="print", DOMAIN="example.org"); sp = os.path.join(FR, "s.out"); open(sp, "w").close(); fd = os.open(sp, os.O_WRONLY)
        if os.path.exists(os.path.join(d, "print.html")): os.unlink(os.path.join(d, "print.html"))
        r = subprocess.run([sys.executable, alt_deliver, "deliver", "--user", ME, "--password-file", pf, "--secret-fd", str(fd)], capture_output=True, text=True, env=ENV(), pass_fds=(fd,)); os.close(fd)
        self.assertIn("안전하지 않습니다", r.stdout); self.assertFalse(os.path.exists(os.path.join(d, "print.html")))   # 폴더 소유자가 기준 uid 와 다르면 거부(파일 단위 소유자 확인은 비root 시험 환경에서 분리해 시험하지 못함)
        r = subprocess.run([sys.executable, alt_link, "issue", ME, "--machine"], capture_output=True, text=True, env=ENV()); self.assertNotEqual(r.returncode, 0); self.assertIn("안전하지 않습니다", r.stderr)
    def test_pairing_files_hardened_unless_n8n(self):
        d, pf = member_files()
        for n in ("pairing-url.txt", "pairing.png"): os.chmod(os.path.join(d, n), 0o664)
        run_deliver(ONBOARD_CHANNELS="print")
        for n in ("pairing-url.txt", "pairing.png"): self.assertEqual(stat.S_IMODE(os.stat(os.path.join(d, n)).st_mode), 0o600, n)
        for n in ("pairing-url.txt", "pairing.png"): os.chmod(os.path.join(d, n), 0o666)
        run_deliver(ONBOARD_CHANNELS="n8n")                                                  # n8n 채널: 컨테이너가 그룹으로 읽는다 → 그룹 읽기(0640) 유지, 기타·쓰기는 닫음
        for n in ("pairing-url.txt", "pairing.png"):
            st = os.stat(os.path.join(d, n)); self.assertEqual(stat.S_IMODE(st.st_mode), 0o640, n); self.assertEqual(grp_name(st.st_gid), MYGROUP)
    def test_print_html_mode_has_no_group_or_other_bits(self):
        run_deliver(ONBOARD_CHANNELS="print", ADMIN_USER="nobody-such"); p = os.path.join(self.onboard_dir(), "print.html")
        self.assertEqual(stat.S_IMODE(os.stat(p).st_mode), 0o600)
    def test_personal_group_rules(self):
        ld = importlib.machinery.SourceFileLoader("dlv", DELIVER); sp = importlib.util.spec_from_loader("dlv", ld); m = importlib.util.module_from_spec(sp); ld.exec_module(m)
        class U:
            def __init__(s, n, uid, gid): s.pw_name, s.pw_uid, s.pw_gid = n, uid, gid
        class G:
            def __init__(s, n, gid, mem): s.gr_name, s.gr_gid, s.gr_mem = n, gid, mem
        def run(users, groups, env_user="adm"):
            m.pwd = type("P", (), {"getpwnam": staticmethod(lambda n: next(u for u in users if u.pw_name == n)), "getpwall": staticmethod(lambda: users)})
            m.grp = type("G", (), {"getgrgid": staticmethod(lambda g: groups[g])})
            try: return m.personal_group_gid({"ADMIN_USER": env_user})
            except StopIteration: return None
        adm = U("adm", 1000, 1000)
        self.assertEqual(run([adm], {1000: G("adm", 1000, [])}), 1000)                          # 개인 그룹
        self.assertEqual(run([adm], {1000: G("adm", 1000, ["adm"])}), 1000)
        self.assertIsNone(run([adm], {1000: G("adm", 1000, ["bob"])}))                         # 다른 구성원이 있음
        self.assertIsNone(run([adm], {1000: G("staff", 1000, [])}))                            # 이름이 사용자 이름과 다름
        self.assertIsNone(run([adm, U("bob", 1001, 1000)], {1000: G("adm", 1000, [])}))        # 다른 사용자의 기본 그룹이기도 함
        self.assertIsNone(run([U("adm", 1000, 0)], {0: G("root", 0, [])}))                     # gid 0
        self.assertIsNone(run([U("root", 0, 1000)], {1000: G("root", 1000, [])}, "root"))      # root 계정
        self.assertIsNone(run([adm], {1000: G("adm", 1000, [])}, "ghost"))                     # 없는 계정
    def test_invalid_secret_fd_fails_without_stdout_fallback(self):
        reset_calls(); write_site(ONBOARD_CHANNELS="smtp print", DOMAIN="example.org"); d, pf = member_files()
        r = subprocess.run([sys.executable, DELIVER, "deliver", "--user", ME, "--email", "m@example.org", "--password-file", pf, "--secret-fd", "77"], capture_output=True, text=True, env=ENV())
        self.assertEqual(r.returncode, 1); self.assertIn("열려 있지 않습니다", r.stderr); self.assertNotIn(PW, r.stdout + r.stderr)
        self.assertEqual(calls("mail.log"), ""); self.assertFalse(os.path.exists(os.path.join(d, "print.html")))   # 채널은 하나도 실행되지 않았다
    def test_email_and_id_validation(self):
        write_site(ONBOARD_CHANNELS="smtp", DOMAIN="example.org"); d, pf = member_files()
        for bad in ("a@b.c\n", "a(comment)@example.org", "a b@example.org", "<a@example.org>", "a@exam_ple.org", "한글@example.org", "a@example", "a@@example.org"):
            r = subprocess.run([sys.executable, DELIVER, "deliver", "--user", ME, "--email", bad, "--password-file", pf, "--secret-fd", "1"], capture_output=True, text=True, env=ENV())
            self.assertEqual(r.returncode, 1, repr(bad)); self.assertIn("이메일 형식", r.stderr)
        r = subprocess.run([sys.executable, DELIVER, "deliver", "--user", ME + "\n", "--password-file", pf], capture_output=True, text=True, env=ENV()); self.assertEqual(r.returncode, 1)
        sys.path.insert(0, FR); nm = fake(f"host/sbin/{PFX}-notify-mail", "usr/local/sbin/alt-notify")
        ld = importlib.machinery.SourceFileLoader("nm", nm); sp = importlib.util.spec_from_loader("nm", ld); m = importlib.util.module_from_spec(sp); ld.exec_module(m)
        self.assertIsNone(m.ADDR_RE.fullmatch("a@b.c\n")); self.assertIsNone(m.USER_RE.fullmatch("bob\n")); self.assertTrue(m.ADDR_RE.fullmatch("first.last+tag@mail.example.org"))
    def test_no_secret_in_argv_or_env_of_children(self):
        secret_file("onboard-webhook-url", f"http://127.0.0.1:{self.hp}/hook?k=URLSECRET123\n"); reset_calls()
        run_deliver(ONBOARD_CHANNELS="smtp n8n link webhook print", MAIL_LINK_ONLY="1", ONBOARD_WEBHOOK_URL_FILE=os.path.join(FR, f"etc/{PFX}/secrets/onboard-webhook-url"), ONBOARD_WEBHOOK_ALLOW_HTTP="1", ONBOARD_WEBHOOK_INCLUDE_LINK="1")
        argv_env = calls() + calls("mail.log").split("LINKFILE")[0] + calls("envs.log")
        tok = re.search(r"/start/([A-Za-z0-9_-]{22})(?![A-Za-z0-9_-])", json.dumps([g[2] for g in Hook.got]) + open(os.path.join(FR, "secret.out")).read()).group(1)
        for secret in (PW, tok, "URLSECRET123", "n8n-test-token", "TESTOFFER123"): self.assertNotIn(secret, argv_env, secret)   # 자식 프로세스의 명령줄·환경변수에 없다
    def test_reissue_cancels_old_seal_reservation(self):
        reset_calls(); run_deliver(ONBOARD_CHANNELS="link", ONBOARD_LINK_TTL_HOURS="2"); first = calls(); time.sleep(1.1)
        reset_calls(); run_deliver(ONBOARD_CHANNELS="link", ONBOARD_LINK_TTL_HOURS="2"); c = calls()
        self.assertRegex(first, rf"systemd-run --quiet --on-active=7260s --unit={PFX}-onboarding-seal-{ME}-\d+ ")
        self.assertIn(f"systemctl stop {PFX}-onboarding-seal-{ME}.timer {PFX}-onboarding-seal-{ME}-*.timer", c)   # 옛 예약 중지
        self.assertLess(c.index("systemctl stop"), c.index("systemd-run"))                                            # 중지가 새 예약보다 먼저
        units = re.findall(r"--unit=(\S+)", first + c); self.assertEqual(len(units), len(set(units)))                 # 고유 이름
    def test_manual_member_link_issue_reschedules_seal(self):
        member_files(); reset_calls(); r = subprocess.run([sys.executable, LINKTOOL, "issue", ME], capture_output=True, text=True, env=ENV()); self.assertEqual(r.returncode, 0, r.stderr)
        c = calls(); self.assertIn("systemctl stop", c); self.assertRegex(c, rf"--unit={PFX}-onboarding-seal-{ME}-\d+")

    # ---- 53 단계: link 를 끄면 기록 삭제
    def test_stage53_off_branch_deletes_records(self):
        s = open(os.path.join(KIT, "stages", "53-onboard.sh")).read()
        s = s.replace("C=/etc/caddy", f"C={FR}/etc/caddy").replace('"/run/$PFX-link"', f'"{FR}/run/$PFX-link"')
        sp = os.path.join(FR, "53.sh"); open(sp, "w").write(s)
        os.makedirs(f"{FR}/etc/caddy", exist_ok=True); open(f"{FR}/etc/caddy/{PFX}-link.caddy", "w").write("handle /start/* {}\n")
        st = f"{FR}/run/{PFX}-link"; os.makedirs(st, exist_ok=True); open(f"{st}/abc.json", "w").write("{}"); open(f"{st}/def.json", "w").write("{}")
        reset_calls(); r = subprocess.run(["bash", sp], capture_output=True, text=True, env=ENV(PFX=PFX, ONBOARD_CHANNELS="screen", DOMAIN="example.org"))
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr); self.assertEqual(os.listdir(st), []); self.assertEqual(open(f"{FR}/etc/caddy/{PFX}-link.caddy").read(), "")
        self.assertIn("systemctl disable --now", calls())

    # ---- --check
    def test_check_reports_problems(self):
        write_site(ONBOARD_CHANNELS="webhook fax", ONBOARD_WEBHOOK_FORMAT="generic")
        secret_file("onboard-webhook-url", "http://example.org/x\n")
        r = subprocess.run([sys.executable, DELIVER, "--check"], capture_output=True, text=True, env=ENV()); self.assertEqual(r.returncode, 1)
        self.assertIn("알 수 없는 채널 'fax'", r.stdout); self.assertIn("https://", r.stdout)
        secret_file("onboard-webhook-url", "https://hooks.example.org/x\n"); write_site(ONBOARD_CHANNELS="webhook")
        r = subprocess.run([sys.executable, DELIVER, "--check"], capture_output=True, text=True, env=ENV()); self.assertEqual(r.returncode, 0, r.stdout)
        write_site(); r = subprocess.run([sys.executable, DELIVER, "--check"], capture_output=True, text=True, env=ENV()); self.assertIn("MAIL_MODE=none 에서 유도", r.stdout)

# ------------------------------------------------------------------ 5. 설치기(채널 → 설정 유도·검증·비밀 저장)
class Installer(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        ld = importlib.machinery.SourceFileLoader("dminst", os.path.join(KIT, "bin", "devmaru-install")); spec = importlib.util.spec_from_loader("dminst", ld)
        cls.m = importlib.util.module_from_spec(spec); ld.exec_module(cls.m); cls.etc = tempfile.mkdtemp(prefix="etc-"); cls.m.ETC = cls.etc
    def base(self, **kv): return {"PFX": "tst", "BRAND": "Test", "DOMAIN": "example.org", "ADMIN_USER": ME, "MODULES": "postgres caddy golden portal", **kv}
    def fin(self, **kv): return self.m.finalize(self.base(**kv))
    def err(self, **kv):
        old, self.m.ETC = self.m.ETC, tempfile.mkdtemp(prefix="etc2-")   # 이전 시험이 만든 비밀 파일이 «이미 있음» 으로 보이지 않게
        try:
            with self.assertRaises(self.m.PlanError) as e: self.fin(**kv)
        finally: self.m.ETC = old
        return str(e.exception)
    def test_defaults_and_legacy(self):
        self.assertEqual(self.fin()["ONBOARD_CHANNELS"], "link")   # 1.9.4: 아무것도 정하지 않으면 1회 열람 링크(옛 기본 screen). 옛 동작은 아래 두 줄
        self.assertEqual(self.fin(MAIL_MODE="none")["ONBOARD_CHANNELS"], "screen"); self.assertEqual(self.fin(ONBOARD_CHANNELS="screen")["ONBOARD_CHANNELS"], "screen")
        smtp = dict(MAIL_SMTP_HOST="smtp.example.org", MAIL_FROM="a@example.org")
        v = self.fin(MAIL_MODE="smtp", **smtp); self.assertEqual(v["ONBOARD_CHANNELS"], "smtp screen"); self.assertIn("mail", v["MODULES"].split())
        v = self.fin(MAIL_MODE="n8n"); self.assertEqual(v["ONBOARD_CHANNELS"], "n8n screen"); self.assertIn("n8n", v["MODULES"].split())
    def test_channels_drive_mail_mode(self):
        v = self.fin(ONBOARD_CHANNELS="link print"); self.assertEqual(v["MAIL_MODE"], "none"); self.assertEqual(v["ONBOARD_CHANNELS"], "link print")
        self.assertEqual((v["ONBOARD_LINK_TTL_HOURS"], v["ONBOARD_LINK_PORT"]), ("24", "8431")); self.assertNotIn("mail", v["MODULES"].split())
        v = self.fin(ONBOARD_CHANNELS="smtp link", MAIL_SMTP_HOST="smtp.example.org", MAIL_FROM="a@example.org", MAIL_LINK_ONLY="1"); self.assertEqual(v["MAIL_MODE"], "smtp")
        self.assertEqual(self.fin(ONBOARD_CHANNELS="webhook", ONBOARD_WEBHOOK_URL="https://h.example.org/x")["ONBOARD_CHANNELS"], "webhook screen")   # 비밀 전달 채널이 없으면 screen 보루 추가
    def test_validation(self):
        self.assertIn("알 수 없는 채널", self.err(ONBOARD_CHANNELS="fax"))
        self.assertIn("같이 쓸 수 없", self.err(ONBOARD_CHANNELS="smtp n8n"))
        self.assertIn("https://", self.err(ONBOARD_CHANNELS="webhook", ONBOARD_WEBHOOK_URL="http://h.example.org/x"))
        self.assertIn("주소", self.err(ONBOARD_CHANNELS="webhook"))
        self.assertIn("텔레그램" if False else "telegram", self.err(ONBOARD_CHANNELS="webhook", ONBOARD_WEBHOOK_FORMAT="telegram"))
        self.assertIn("MAIL_LINK_ONLY", self.err(ONBOARD_CHANNELS="link", MAIL_LINK_ONLY="1"))
        v = self.fin(ONBOARD_CHANNELS="smtp link", MAIL_SMTP_HOST="smtp.example.org", MAIL_FROM="a@example.org", MAIL_PASEO="1", MAIL_SHOW_SSH="0"); self.assertEqual((v["MAIL_PASEO"], v["MAIL_SHOW_SSH"]), ("1", "0"))
        self.assertIn("동시에 1", self.err(ONBOARD_CHANNELS="smtp link", MAIL_SMTP_HOST="smtp.example.org", MAIL_FROM="a@example.org", MAIL_LINK_ONLY="1", MAIL_PASEO="1"))
        self.assertIn("MAIL_PASEO", self.err(ONBOARD_CHANNELS="link", MAIL_PASEO="1"))                       # smtp 채널 없음
        self.assertIn("MAIL_PASEO", self.err(ONBOARD_CHANNELS="smtp", MAIL_SMTP_HOST="smtp.example.org", MAIL_FROM="a@example.org", MAIL_PASEO="1"))                 # link 채널 없음
        self.assertIn("MAIL_PASEO", self.err(ONBOARD_CHANNELS="smtp link", MAIL_SMTP_HOST="smtp.example.org", MAIL_FROM="a@example.org", MAIL_PASEO="2"))
        self.assertIn("MAIL_SHOW_SSH", self.err(ONBOARD_CHANNELS="smtp link", MAIL_SMTP_HOST="smtp.example.org", MAIL_FROM="a@example.org", MAIL_SHOW_SSH="x"))
        self.assertIn("ONBOARD_LINK_TTL_HOURS", self.err(ONBOARD_CHANNELS="link", ONBOARD_LINK_TTL_HOURS="0"))
        self.assertIn("ONBOARD_LINK_PORT", self.err(ONBOARD_CHANNELS="link", ONBOARD_LINK_PORT="80"))
        self.assertIn("ONBOARD_WEBHOOK_FORMAT", self.err(ONBOARD_CHANNELS="webhook", ONBOARD_WEBHOOK_FORMAT="x", ONBOARD_WEBHOOK_URL="https://h.example.org/x"))
        self.assertIn("INCLUDE_LINK", self.err(ONBOARD_CHANNELS="webhook", ONBOARD_WEBHOOK_URL="https://h.example.org/x", ONBOARD_WEBHOOK_INCLUDE_LINK="1"))   # link 없이 링크 포함 불가
        self.assertIn("INCLUDE_LINK", self.err(ONBOARD_CHANNELS="link", ONBOARD_WEBHOOK_INCLUDE_LINK="2"))
        v = self.fin(ONBOARD_CHANNELS="link webhook", ONBOARD_WEBHOOK_URL="https://h.example.org/x", ONBOARD_WEBHOOK_INCLUDE_LINK="1"); self.assertEqual(v["ONBOARD_WEBHOOK_INCLUDE_LINK"], "1")
        self.fin(ONBOARD_CHANNELS="webhook", ONBOARD_WEBHOOK_URL="http://127.0.0.1/x", ONBOARD_WEBHOOK_ALLOW_HTTP="1")   # 명시한 내부 시험용 예외
    def test_smtp_password_inputs_1_9_7(self):
        """1.9.7: MAIL_SMTP_PASSWORD_FILE(첫 줄·권한 검사)·MAIL_SMTP_PASSWORD 처리, 빈 값이면 중단, 저장돼 있으면 재적용 유지. 비밀은 오류에 안 찍힌다."""
        m = self.m; kw = dict(MAIL_MODE="smtp", MAIL_SMTP_HOST="smtp.example.org", MAIL_FROM="a@example.org", MAIL_SMTP_USER="u@example.org")
        d = tempfile.mkdtemp(prefix="pw-"); pf = os.path.join(d, "pw.txt")
        def put(text, mode):
            fd = os.open(pf, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600); os.write(fd, text.encode()); os.close(fd); os.chmod(pf, mode)
        def stored(v):
            m.store_mail_secret(v); return open(f"{m.ETC}/tst/secrets/mail-smtp-password").read()
        os.environ.pop("MAIL_SMTP_PASSWORD", None); os.environ.pop("MAIL_SMTP_PASSWORD_FILE", None)
        put("S3cretFirst\nsecond line\n", 0o600)
        v = self.fin(**kw, MAIL_SMTP_PASSWORD_FILE=pf); self.assertEqual(stored(v), "S3cretFirst"); self.assertNotIn("MAIL_SMTP_PASSWORD_FILE", v)   # 첫 줄만
        os.environ["MAIL_SMTP_PASSWORD_FILE"] = pf                                                                         # 환경변수로도 받는다
        try: v = self.fin(**kw); self.assertEqual(stored(v), "S3cretFirst")
        finally: os.environ.pop("MAIL_SMTP_PASSWORD_FILE")
        v = self.fin(**kw, MAIL_SMTP_PASSWORD="fromvalue"); self.assertEqual(stored(v), "fromvalue"); self.assertNotIn("MAIL_SMTP_PASSWORD", v)
        os.environ["MAIL_SMTP_PASSWORD"] = "fromenv"
        try: v = self.fin(**kw); self.assertEqual(stored(v), "fromenv"); self.assertNotIn("MAIL_SMTP_PASSWORD", os.environ)
        finally: os.environ.pop("MAIL_SMTP_PASSWORD", None)
        put("S3cretFirst\n", 0o644); msg = self.err(**kw, MAIL_SMTP_PASSWORD_FILE=pf); self.assertIn("600", msg); self.assertNotIn("S3cretFirst", msg)   # 권한 거부
        put("", 0o600); self.assertIn("비밀번호가 비어", self.err(**kw, MAIL_SMTP_PASSWORD_FILE=pf))                    # 빈 파일
        self.assertIn("비밀번호가 비어", self.err(**kw))                                                                    # 값 없음
        self.assertIn("읽을 수", self.err(**kw, MAIL_SMTP_PASSWORD_FILE=pf + ".none"))
        v = self.fin(MAIL_MODE="smtp", MAIL_SMTP_HOST="smtp.example.org", MAIL_FROM="a@example.org"); self.assertEqual(v["MAIL_MODE"], "smtp")   # 계정 없음(무인증 릴레이)은 비밀번호 불필요
        # 재적용: 이미 저장된 비밀번호가 있으면 입력 없이도 통과(기존 값 유지)
        old, m.ETC = m.ETC, tempfile.mkdtemp(prefix="etc3-")
        try:
            os.makedirs(f"{m.ETC}/tst/secrets"); open(f"{m.ETC}/tst/secrets/smtp.env", "w").write("SMTP_USER=u\nSMTP_PASSWORD=kept\n")
            v = self.fin(**kw); m.store_mail_secret(v); self.assertFalse(os.path.exists(f"{m.ETC}/tst/secrets/mail-smtp-password"))   # 새로 쓰지 않음
            open(f"{m.ETC}/tst/secrets/smtp.env", "w").write("SMTP_USER=u\nSMTP_PASSWORD=\n")  # 빈 저장값은 «있음» 이 아니다
            with self.assertRaises(m.PlanError): self.fin(**kw)
        finally: m.ETC = old
    def test_secrets_go_to_secrets_dir_not_site_env(self):
        v = self.fin(ONBOARD_CHANNELS="webhook", ONBOARD_WEBHOOK_URL="https://h.example.org/SECRETPATH"); self.m.store_onboard_secrets(v)
        p = f"{self.etc}/tst/secrets/onboard-webhook-url"; self.assertEqual(open(p).read().strip(), "https://h.example.org/SECRETPATH"); self.assertEqual(stat.S_IMODE(os.stat(p).st_mode), 0o600)
        self.assertNotIn("ONBOARD_WEBHOOK_URL", v); self.assertEqual(v["ONBOARD_WEBHOOK_URL_FILE"], p)
        site = os.path.join(self.etc, "site.env"); self.m.write_site(v, site); self.assertNotIn("SECRETPATH", open(site).read()); self.assertIn("ONBOARD_CHANNELS=", open(site).read())
        v = self.fin(ONBOARD_CHANNELS="webhook", ONBOARD_WEBHOOK_FORMAT="telegram", ONBOARD_WEBHOOK_TELEGRAM_BOT_TOKEN="1:TOK", ONBOARD_WEBHOOK_TELEGRAM_CHAT_ID="-5"); self.m.store_onboard_secrets(v)
        t = open(f"{self.etc}/tst/secrets/onboard-telegram.env").read(); self.assertIn("TELEGRAM_BOT_TOKEN=1:TOK", t); self.assertNotIn("ONBOARD_WEBHOOK_TELEGRAM_BOT_TOKEN", v)
        self.m.write_site(v, site); self.assertNotIn("TOK", open(site).read().replace("TOKEN", ""))

if __name__ == "__main__":
    try: unittest.main(verbosity=1)
    finally:
        import shutil; shutil.rmtree(FR, ignore_errors=True)
