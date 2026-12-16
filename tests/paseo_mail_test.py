#!/usr/bin/env python3
"""Paseo 연결 메일(MAIL_PASEO, 1.9.6) 시험 — 렌더된 notify-mail 을 가짜 root 아래에서 «진짜 SMTP 대화»로 가짜 서버에 보낸다(실제 Gmail 아님).
실행: bash kit/tests/paseo_mail_test.sh"""
import email, email.policy, os, re, socket, socketserver, subprocess, sys, tempfile, threading, unittest

TREE = os.environ["TREE"]; PFX = "tst"
FR = tempfile.mkdtemp(prefix="paseo-mail-"); UID = os.geteuid()
LINK = "https://paseo.example.org/pair#offer=SECRETLINKVALUE123"   # 시험용 가짜 값(페어링)
ONCE = "https://example.org/start/ONCETOKEN456"                    # 시험용 가짜 값(1회 열람)
PW = "Zk7Qm2"

class SMTPH(socketserver.StreamRequestHandler):
    def reply(self, t): self.wfile.write((t + "\r\n").encode()); self.wfile.flush()
    def handle(self):
        self.reply("220 fake"); data = None
        while True:
            l = self.rfile.readline()
            if not l: return
            c = l.decode().strip(); u = c.upper()
            if u.startswith("EHLO") or u.startswith("HELO"): self.reply("250 fake")
            elif u.startswith("MAIL") or u.startswith("RCPT"): self.reply("250 ok")
            elif u == "DATA":
                self.reply("354 go"); buf = []
                while True:
                    d = self.rfile.readline()
                    if d in (b".\r\n", b""): break
                    buf.append(d)
                SMTPH.mails.append(b"".join(buf)); self.reply("250 queued")
            elif u == "QUIT": self.reply("221 bye"); return
            else: self.reply("250 ok")
SMTPH.mails = []

def tool():
    s = open(os.path.join(TREE, f"host/sbin/{PFX}-notify-mail"), encoding="utf-8").read()
    s = re.sub(r'(?<=["\'=\s])/(?:etc|run|srv|opt|usr/local/sbin)/(?=tst)', FR + r"\g<0>", s)
    s = s.replace("os.geteuid() != 0", "False"); s = re.sub(r"^ROOT_UID = 0", f"ROOT_UID = {UID}", s, flags=re.M)
    p = os.path.join(FR, "notify-mail"); open(p, "w", encoding="utf-8").write(s); os.chmod(p, 0o755); return p

class T(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.srv = socketserver.ThreadingTCPServer(("127.0.0.1", 0), SMTPH); cls.srv.daemon_threads = True
        threading.Thread(target=cls.srv.serve_forever, daemon=True).start(); cls.port = cls.srv.server_address[1]
        cls.tool = tool(); os.makedirs(f"{FR}/etc/{PFX}/secrets", exist_ok=True); os.makedirs(f"{FR}/srv/{PFX}/onboarding/alice", exist_ok=True)
        os.chmod(f"{FR}/srv/{PFX}/onboarding", 0o755); os.chmod(f"{FR}/srv/{PFX}/onboarding/alice", 0o755)
        smtp = f"{FR}/etc/{PFX}/secrets/smtp.env"
        open(smtp, "w").write(f"SMTP_HOST=127.0.0.1\nSMTP_PORT={cls.port}\nSMTP_SECURITY=none\nMAIL_FROM=noreply@example.org\n"); os.chmod(smtp, 0o600)
        cls.site("")
    @classmethod
    def site(cls, extra): open(f"{FR}/etc/{PFX}/site.env", "w").write("SSH_PORT=22\n" + extra)
    def once_file(self, text=ONCE + "\n"):
        p = f"{FR}/once"; open(p, "w").write(text); os.chmod(p, 0o600); return p
    def setUp(self):
        SMTPH.mails.clear(); d = f"{FR}/srv/{PFX}/onboarding/alice"
        for n in os.listdir(d): os.unlink(os.path.join(d, n))
    def pair(self, text=LINK + "\n", png=False):
        d = f"{FR}/srv/{PFX}/onboarding/alice"; open(f"{d}/pairing-url.txt", "w").write(text)
        if png: open(f"{d}/pairing.png", "wb").write(b"\x89PNG fake")
    def run_tool(self, *args): return subprocess.run([sys.executable, self.tool, *args], capture_output=True, text=True, timeout=60)
    def send_paseo(self, user="alice", once=None): return self.run_tool("send", "--user", user, "--email", "m@example.org", "--paseo", "--link-file", once or self.once_file())
    def msg(self): return email.message_from_bytes(SMTPH.mails[-1], policy=email.policy.default)

    def test_a_contents_and_no_password_no_png(self):
        self.pair(png=True); r = self.send_paseo(); self.assertEqual(r.returncode, 0, r.stderr); m = self.msg()
        self.assertRegex(m["Subject"], r"^\[.+\] Paseo 연결 링크$")
        raw = SMTPH.mails[-1].decode("utf-8", "replace"); self.assertEqual([p.get_filename() for p in m.walk() if p.get_filename()], [])   # 첨부 없음
        txt = m.get_body(("plain",)).get_content(); h = m.get_body(("html",)).get_content()
        for part in (txt, h):
            self.assertIn("alice", part); self.assertIn("https://@@PORTAL@@/guide/".replace("@@PORTAL@@", re.search(r"https://([^/\s]+)/guide/", part).group(1)), part)
        self.assertEqual(txt.count(LINK), 1); self.assertEqual(txt.count(ONCE), 1); self.assertEqual(txt.count("ssh alice@"), 1)
        hrefs = re.findall(r'href="([^"]*)"', h); self.assertEqual(len(hrefs), 3); self.assertEqual(hrefs.count(LINK), 1); self.assertEqual(hrefs.count(ONCE), 1); self.assertTrue(any(x.endswith("/guide/") for x in hrefs))
        self.assertEqual(h.count(">" + LINK + "<"), 1)                                     # 복사용 주소(텍스트)
        for bad in (PW, "pairing.png", "image/png"): self.assertNotIn(bad, raw)
        self.assertIn("Paseo 로 연결하기", h); self.assertIn("초기 비밀번호 보기(한 번만 열림)", h); self.assertNotIn("초기 비밀번호:", txt)
    def test_a2_show_ssh_option(self):
        self.pair(); self.site("MAIL_SHOW_SSH=0\n"); self.send_paseo(); m = self.msg(); txt = m.get_body(("plain",)).get_content(); h = m.get_body(("html",)).get_content()
        self.assertNotIn("ssh ", txt); self.assertNotIn("ssh ", h); self.assertNotIn("터미널", txt + h)
        self.site("MAIL_SHOW_SSH=1\nSSH_PORT=2222\n"); self.send_paseo(); m = self.msg(); self.assertIn("ssh alice@", m.get_body(("plain",)).get_content()); self.assertIn("-p 2222", m.get_body(("html",)).get_content())
        self.site("")   # 기본(켬)
        self.send_paseo(); self.assertIn("ssh alice@", self.msg().get_body(("plain",)).get_content())
    def test_b_multipart_alternative_and_no_remote_resources(self):
        self.pair(); self.send_paseo(); m = self.msg(); self.assertEqual(m.get_content_type(), "multipart/alternative")
        self.assertEqual([p.get_content_type() for p in m.iter_parts()], ["text/plain", "text/html"]); h = m.get_body(("html",)).get_content()
        self.assertIsNone(re.search(r'(?:src|background|poster)\s*=', h, re.I)); self.assertIsNone(re.search(r"<link\b|@import|<img\b|<script\b|<iframe\b", h, re.I))
        self.assertIsNone(re.search(r"url\(", h, re.I)); self.assertEqual(sorted(re.findall(r'(?:src|href)="(https?://[^"]*)"', h)), sorted([LINK, ONCE, re.search(r'href="(https://[^"]*/guide/)"', h).group(1)]))   # 외부 자원 없음 — http(s) 는 클릭용 href 3개뿐
        self.assertIn("prefers-color-scheme: dark", h); self.assertIn("max-width:600px", h); self.assertIn("Malgun Gothic", h); self.assertIn("Apple SD Gothic Neo", h); self.assertIn("Noto Sans KR", h)
    def render(self, expr):
        return subprocess.run([sys.executable, "-I", "-c", "import importlib.machinery as M,importlib.util as U,sys\nl=M.SourceFileLoader('nm',sys.argv[1]);s=U.spec_from_loader('nm',l);m=U.module_from_spec(s);l.exec_module(m)\n" + "print(" + expr + ")", self.tool], capture_output=True, text=True)
    def test_c_html_escape(self):
        r = self.render("m.paseo_html('<script>alert(1)</script>&','a<b>','https://x.example/p?a=1&b=2','https://x.example/o?q=1&r=2','ssh a<b>@h')"); h = r.stdout
        self.assertEqual(r.returncode, 0, r.stderr); self.assertNotIn("<script>", h); self.assertIn("&lt;script&gt;alert(1)&lt;/script&gt;&amp;", h); self.assertIn("a&lt;b&gt;", h); self.assertIn("a=1&amp;b=2", h); self.assertIn("q=1&amp;r=2", h); self.assertNotIn("a<b>", h)
        r = self.render("m.paseo_html('x','a','https://x.example/p?a=1&b=\"2','https://x.example/o')"); self.assertNotEqual(r.returncode, 0); self.assertIn("ValueError", r.stderr)   # 링크의 따옴표는 형식 검사에서 거부
        r = self.render("m.paseo_html('x','a','https://x.example/p','http://x.example/o')"); self.assertNotEqual(r.returncode, 0)   # 1회 열람 링크는 https 만
    def test_c2_bad_link_formats_rejected(self):
        for bad in ("javascript:alert(1)", "http://insecure.example/x", "ftp://x.example/a", "https://x.example/a b", 'https://x.example/"onclick=1', "https://x.example/<b>"):
            SMTPH.mails.clear(); self.pair(bad + "\n"); r = self.send_paseo(); self.assertNotEqual(r.returncode, 0, bad); self.assertEqual(SMTPH.mails, [], bad); self.assertIn("형식", r.stderr)
        self.pair(); r = self.send_paseo(once=self.once_file("http://example.org/start/X\n")); self.assertNotEqual(r.returncode, 0); self.assertEqual(SMTPH.mails, [])   # 1회 열람 링크 형식 이상
        self.pair("paseo://pair?offer=ABC123\n"); r = self.send_paseo(); self.assertEqual(r.returncode, 0, r.stderr)   # Paseo 형식 허용
    def test_d_installer_rejects_both(self):
        s = open(os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "bin/devmaru-install"), encoding="utf-8").read()
        self.assertIn("MAIL_PASEO 와 MAIL_LINK_ONLY 는 동시에 1 일 수 없습니다", s); self.assertIn('"MAIL_LINK_ONLY", "MAIL_PASEO", "MAIL_SHOW_SSH"]', s)   # 동작 시험은 onboard_channels_test.py(Installer)
    def test_e_missing_or_empty_pairing_file_sends_nothing(self):
        r = self.send_paseo(); self.assertNotEqual(r.returncode, 0); self.assertEqual(SMTPH.mails, []); self.assertIn("없거나 비어", r.stderr)
        self.pair(); r = self.run_tool("send", "--user", "alice", "--email", "m@example.org", "--paseo"); self.assertNotEqual(r.returncode, 0); self.assertEqual(SMTPH.mails, [])   # 1회 열람 링크 파일 없음
        r = self.send_paseo(once=f"{FR}/nonexistent"); self.assertNotEqual(r.returncode, 0); self.assertEqual(SMTPH.mails, [])
        self.pair("\n"); r = self.send_paseo(); self.assertNotEqual(r.returncode, 0); self.assertEqual(SMTPH.mails, []); self.assertIn("없거나 비어", r.stderr)
        self.pair(LINK + "\n"); os.chmod(f"{FR}/srv/{PFX}/onboarding/alice/pairing-url.txt", 0o600); os.unlink(f"{FR}/srv/{PFX}/onboarding/alice/pairing-url.txt")
        os.symlink("/etc/passwd", f"{FR}/srv/{PFX}/onboarding/alice/pairing-url.txt"); r = self.send_paseo(); self.assertNotEqual(r.returncode, 0); self.assertEqual(SMTPH.mails, [])   # 심볼릭 링크 거부
        self.assertNotIn("root:", r.stdout + r.stderr)
    def test_g_existing_formats_unchanged(self):
        self.pair(png=True); pf = f"{FR}/pw"; open(pf, "w").write(PW + "\n"); os.chmod(pf, 0o600)
        r = self.run_tool("send", "--user", "alice", "--email", "m@example.org", "--password-file", pf); self.assertEqual(r.returncode, 0, r.stderr); m = self.msg()
        self.assertEqual(m.get_content_type(), "multipart/mixed"); self.assertIn(PW, m.get_body(("plain",)).get_content()); self.assertEqual([p.get_filename() for p in m.walk() if p.get_filename()], ["pairing.png"])
        self.assertIsNone(m.get_body(("html",))); self.assertRegex(m["Subject"], r"개발환경 계정이 만들어졌습니다$")
        lf = f"{FR}/lk"; open(lf, "w").write("https://example.org/start/TOK\n"); os.chmod(lf, 0o600)
        r = self.run_tool("send", "--user", "alice", "--email", "m@example.org", "--link-file", lf); self.assertEqual(r.returncode, 0, r.stderr); m = self.msg()
        self.assertEqual(m.get_content_type(), "text/plain"); b = m.get_content(); self.assertIn("https://example.org/start/TOK", b); self.assertNotIn(PW, b); self.assertNotIn("pairing", b.lower())
    def test_h_no_link_value_in_logs_errors_or_argv(self):
        self.pair(); r = self.send_paseo(); self.assertEqual(r.returncode, 0); self.assertNotIn("SECRETLINKVALUE123", r.stdout + r.stderr); self.assertNotIn("ONCETOKEN456", r.stdout + r.stderr)
        # SMTP 가 거부해도 오류 메시지에 값이 없다(서버 끊김)
        self.srv.shutdown(); self.srv.server_close(); SMTPH.mails.clear(); r = self.send_paseo(); self.assertNotEqual(r.returncode, 0); self.assertNotIn("SECRETLINKVALUE123", r.stdout + r.stderr); self.assertNotIn("ONCETOKEN456", r.stdout + r.stderr)
        # 명령줄: 이 도구를 부르는 쪽(onboard-deliver)이 링크를 인자로 넘기지 않는다 → --paseo 만(onboard_channels_test.py 가 검증). 여기서는 도구 소스에 인자로 링크를 받는 옵션이 없음을 확인
        self.assertNotIn("--paseo-url", open(self.tool, encoding="utf-8").read())
    def test_preview_files(self):
        for theme, flag in (("light", []), ("dark", ["--dark"])):
            out = f"{FR}/p-{theme}.html"; r = self.run_tool("preview", "--paseo", "--out", out, *flag); self.assertEqual(r.returncode, 0, r.stderr); h = open(out, encoding="utf-8").read()
            self.assertIn("https://example.org/pair/EXAMPLE", h); self.assertIn("@media " + ("all" if theme == "dark" else "not all"), h); self.assertNotIn("@@", h); self.assertIn("https://example.org/start/EXAMPLE", h); self.assertIn("ssh alice@", h)
        r = self.run_tool("preview", "--paseo", "--out", f"{FR}/p-nossh.html", "--no-ssh"); self.assertEqual(r.returncode, 0); self.assertNotIn("ssh alice@", open(f"{FR}/p-nossh.html", encoding="utf-8").read())
    def test_contrast_aa(self):   # 디자인 색 쌍(글자 / 배경)이 WCAG AA(4.5:1) 이상
        def L(c):
            r = [int(c[i:i + 2], 16) / 255 for i in (1, 3, 5)]; r = [x / 12.92 if x <= .03928 else ((x + .055) / 1.055) ** 2.4 for x in r]; return .2126 * r[0] + .7152 * r[1] + .0722 * r[2]
        def cr(a, b): x, y = sorted((L(a), L(b)), reverse=True); return (x + .05) / (y + .05)
        for fg, bg in (("#1f2328", "#ffffff"), ("#57606a", "#ffffff"), ("#57606a", "#f4f5f7"), ("#ffffff", "#2952d9"), ("#1f2328", "#f1f3f5"), ("#1d3fa8", "#e3eaff"),
                       ("#e8eaed", "#1a1d23"), ("#a0a7b0", "#1a1d23"), ("#a0a7b0", "#0f1115"), ("#0b1020", "#8aa9ff"), ("#e8eaed", "#11141a"), ("#c6d4ff", "#26334f"), ("#2952d9", "#f6f8fa"), ("#2952d9", "#ffffff"), ("#57606a", "#f6f8fa"), ("#8aa9ff", "#1a1d23"), ("#8aa9ff", "#14171c"), ("#a0a7b0", "#14171c"), ("#e8eaed", "#14171c")):
            self.assertGreaterEqual(cr(fg, bg), 4.5, (fg, bg, cr(fg, bg)))

if __name__ == "__main__": unittest.main()
