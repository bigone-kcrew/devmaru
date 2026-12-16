#!/usr/bin/env python3
# <접두어>-crawlguard(선택 모듈, 1.9.0) 단위·통합 시험 — 가짜 root(CG_ROOT)·가짜 nft/caddy/systemctl(호출 기록)만 쓴다. 운영·네트워크 무접촉.
# 렌더된 트리가 필요하다: crawlguard_test.sh 가 만들어 CG_TREE 로 넘긴다. 직접 실행: CG_TREE=<렌더 폴더(접두어 tst)> python3 kit/tests/crawlguard_cases.py
import importlib.util, json, os, re, shutil, subprocess, sys, tempfile, unittest

if "CG_TREE" not in os.environ: sys.exit("직접 실행하지 않습니다 — bash kit/tests/crawlguard_test.sh 가 렌더 트리(CG_TREE)를 만들어 이 파일을 부릅니다")
TREE = os.environ["CG_TREE"]; PFX = "tst"
LIBP, CLI = f"{TREE}/host/scripts/{PFX}-crawlguard-lib.py", f"{TREE}/host/sbin/{PFX}-crawlguard"
CONF_DEFAULT = f"{TREE}/host/etc/crawlguard/crawlguard.conf.default"
spec = importlib.util.spec_from_file_location("cg", LIBP); L = importlib.util.module_from_spec(spec); spec.loader.exec_module(L)
NOW = 1796250000
CFG = L.parse_conf(open(CONF_DEFAULT).read())


def ev(ip, t, path="/", status=200, size=100, host="a.example.org", cg="", method="GET"):
    return {"ts": t, "ip": ip, "host": host, "path": path, "status": status, "size": size, "ua": "", "cg": cg, "method": method}


SCAN_PATHS = ["/.env", "/wp-login.php", "/xmlrpc.php", "/.git/config", "/a/b.php"]
def scan(ip, t): return [ev(ip, t - 4 + i, p, 404) for i, p in enumerate(SCAN_PATHS)]


class Lib(unittest.TestCase):
    def test_conf_defaults(self):
        c = CFG
        self.assertEqual((c["CG_CONN_MAX"], c["CG_REQ_PER_MIN"], c["CG_REQ_PER_HOUR"], c["CG_BYTES_PER_HOUR"], c["CG_SCAN_UNIQUE_60S"], c["CG_MIN_MONITOR_HOURS"]), (40, 300, 6000, 1 << 30, 30, 72))
        self.assertEqual(c["stages"], [600, 3600, 21600, 86400]); self.assertEqual(c["CG_MODE"], "monitor")
        self.assertEqual(c["users"], ["admin"], "면제 계정은 설치 때 ADMIN_USER 하나(렌더 기본 admin)"); self.assertEqual(c["CG_ROBOTS"], 1)
        self.assertEqual(L.parse_conf("")["users"], [], "설정 파일이 없으면 면제 계정 없음")
    def test_no_org_specific_values(self):
        src = open(LIBP).read() + open(CLI).read() + open(CONF_DEFAULT).read()
        for bad in ("ALI" + "O", "ali" + "o", "kr_guard", "k-" + "union", "do" + "ob", "20.20.20", "112.149", "211.168", "k" + "startup", "stream_close_delay", "INTRO", "SITEMAPS"): self.assertNotIn(bad, src, bad)   # 조직 고유 값 없음(검사기가 걸리지 않게 문자열을 쪼갬)
    def test_conf_rejects(self):
        for bad in ("CG_MODE=x", "CG_BAN_STAGES=10", "CG_REQ_PER_MIN=abc", "CG_BADBOT_UA=a b", "CG_NEWCONN_RATE=fast", "CG_SCAN_ACTION=abort", 'CG_NOINDEX_PATHS="api"', 'CG_NOINDEX_PATHS="/a{b}"', "CG_PORTS=x"):
            with self.assertRaises(ValueError, msg=bad): L.parse_conf(bad)
    def test_duration_allow(self):
        self.assertEqual([L.parse_duration(x) for x in ("90", "30m", "6h", "1d")], [90, 1800, 21600, 86400])
        with self.assertRaises(ValueError): L.parse_duration("1w")
        a = L.Allow(["10.0.0.0/8"], {"9.9.9.9": {"exp": NOW + 10}, "8.8.8.8": {"exp": NOW - 1}}, NOW)
        self.assertTrue(a("10.1.1.1") and a("127.0.0.1") and a("9.9.9.9")); self.assertFalse(a("8.8.8.8") or a("1.2.3.4"))

    def run_engine(self, events, **over):
        c = dict(CFG, **over); e = L.Engine(c, L.Allow([], {}, NOW)); out = {}
        for x in events:
            k = e.feed(x)
            if k: out.setdefault(x["ip"], []).extend(k)
        return out
    def test_scan(self):
        for path in ("/.env", "/a/wp-login.php", "/.ENV"): self.assertEqual(self.run_engine([ev("1.1.1.1", 100, path, 404)]), {}, path)
        self.assertEqual(self.run_engine([ev("1.1.1.1", 100 + i, "/.env", 404) for i in range(50)]), {})
        self.assertEqual(self.run_engine([ev("1.1.1.1", 100 + i, p, 404) for i, p in enumerate(SCAN_PATHS[:4])]), {})
        self.assertEqual(self.run_engine([ev("1.1.1.1", 100 + i, p, 404) for i, p in enumerate(SCAN_PATHS)]), {"1.1.1.1": ["scan"]})
        self.assertEqual(self.run_engine([ev("1.1.1.1", 100 + 20 * i, p, 404) for i, p in enumerate(SCAN_PATHS)]), {})
        self.assertEqual(self.run_engine([ev("1.1.1.1", 100 + i, f"/x{i}", 200, cg="scan") for i in range(5)]), {"1.1.1.1": ["scan"]})
    def test_enum_rate_hour_bytes(self):
        evs = [ev("2.2.2.2", 100 + i, f"/p{i}", 404) for i in range(30)]
        self.assertEqual(self.run_engine(evs), {"2.2.2.2": ["enum"]}); self.assertEqual(self.run_engine(evs[:29]), {})
        self.assertEqual(self.run_engine([ev("3.3.3.3", 100 + i * 0.1, f"/x{i%3}") for i in range(300)]), {})
        self.assertEqual(self.run_engine([ev("3.3.3.3", 100 + i * 0.1, f"/x{i%3}") for i in range(301)]), {"3.3.3.3": ["rate"]})
        self.assertEqual(self.run_engine([ev("4.4.4.4", 1000 + i * 0.5, "/k") for i in range(6001)]), {"4.4.4.4": ["hour"]})
        self.assertEqual(self.run_engine([ev("4.4.4.4", 1000 + i * 60, "/f", size=(1 << 30) // 20 + 1) for i in range(21)]), {"4.4.4.4": ["bytes"]})
    def test_allowed_floor_over(self):
        e = L.Engine(dict(CFG), L.Allow(["10.0.0.0/8"], {"9.9.9.9": {"exp": NOW + 5}}, NOW))
        self.assertEqual([[x for v in scan(ip, 100) for x in e.feed(v)] for ip in ("10.0.0.7", "9.9.9.9")], [[], []])
        e = L.Engine(dict(CFG), L.Allow([], {}, NOW), {"5.5.5.5": 500})
        self.assertEqual([x for v in scan("5.5.5.5", 400) for x in e.feed(v)], []); self.assertEqual([x for v in scan("5.5.5.5", 505) for x in e.feed(v)], ["scan"])
        e = L.Engine(CFG, L.Allow([], {}, NOW), {}); [e.feed(v) for v in scan("1.2.3.4", NOW - 100)]
        self.assertEqual(e.feed(ev("1.2.3.4", NOW - 90, "/.env", 404)), []); self.assertEqual(e.over, {"scan"}); e.feed(ev("1.2.3.4", NOW, "/")); self.assertEqual(e.over, set())
    def test_decide(self):
        self.assertEqual(L.decide({"scan"}, None, CFG, NOW), (2, 3600)); self.assertEqual(L.decide({"rate"}, None, CFG, NOW), (1, 600))
        self.assertEqual(L.decide({"rate"}, {"n": 1, "last": NOW - 100}, CFG, NOW), (2, 3600)); self.assertEqual(L.decide({"hour"}, {"n": 9, "last": NOW - 100}, CFG, NOW), (4, 86400))
        self.assertEqual(L.decide({"rate"}, {"n": 2, "last": NOW - 8 * 86400}, CFG, NOW), (1, 600))
    def test_ssh(self):
        U = {"admin"}; ts = "2026-12-03T06:40:00+09:00"
        good = f"{ts} h sshd-session[77]: Accepted publickey for admin from 39.7.231.5 port 5 ssh2: ED25519 SHA256:abc"
        self.assertEqual([(u, ip) for _, u, ip in L.parse_ssh_accepts([good, f"{ts} h sshd[2]: Accepted password for mallory from 6.6.6.6 port 22 ssh2"], U)], [("admin", "39.7.231.5")])
        forged = [f"{ts} h sshd-session[77]: Failed password for invalid user x from 1.1.1.1 port 1 ssh2: Accepted publickey for admin from 203.0.113.66 port 2 ssh2",
                  f"{ts} h logger[5]: Accepted publickey for admin from 203.0.113.66 port 2 ssh2", f"{ts} h sshd-session: Accepted publickey for admin from 203.0.113.66 port 2 ssh2",
                  f"x {ts} h sshd-session[77]: Accepted publickey for admin from 203.0.113.66 port 2 ssh2", f"{ts} h sshd-session[77]: Accepted publickey for admin from 203.0.113.66%eth0 port 2 ssh2"]
        self.assertEqual(L.parse_ssh_accepts(forged, U), [])
        acc = L.parse_ssh_accepts([good], U); t = acc[0][0]
        self.assertEqual(set(L.ssh_exempt_updates(acc, 86400, t + 100, {})), {"39.7.231.5"}); self.assertEqual(L.ssh_exempt_updates(acc, 86400, t + 90000, {}), {})

    def test_nft(self):
        t = L.gen_nft(CFG, ["10.0.0.0/8", "2001:db8::/32"], {"9.9.9.9": {"exp": NOW + 600}}, {"1.2.3.4": {"until": NOW + 60}}, NOW)
        self.assertIn(f"table inet {PFX}_crawlguard", t); self.assertIn(f"delete table inet {PFX}_crawlguard", t); self.assertIn("1.2.3.4 timeout 60s", t); self.assertIn("9.9.9.9 timeout 600s", t)
        lim = [l for l in t.splitlines() if "ct count over" in l or "limit rate over" in l]
        self.assertEqual(len(lim), 4); self.assertTrue(all("drop" not in l and "log prefix" in l for l in lim), "monitor 는 연결 제한에 drop 이 없다")
        self.assertIn("tcp dport { 80, 443 } ip saddr @ban4 counter drop", t); self.assertLess(t.index("@allow4 accept"), t.index("@ban4")); self.assertIn("priority -5", t)
        te = L.gen_nft(dict(CFG, CG_MODE="enforce"), [], {}, {}, NOW)
        self.assertTrue(all(l.rstrip().endswith("counter drop") for l in te.splitlines() if "ct count over" in l or "limit rate over" in l)); self.assertNotIn("elements", te)

    def test_caddy_snippets(self):
        t = L.gen_caddy(CFG)
        for bad in ("abort", "handle @cg_scan", "handle @cg_badbot", "429"): self.assertNotIn(bad, t, bad)   # monitor: 응답을 바꾸지 않는다
        self.assertIn("log_append ua {http.request.header.User-Agent}", t); self.assertIn("log_append @cg_scan cg scan", t); self.assertNotIn("request>headers", t)
        self.assertEqual(t.count("(crawlguard) {"), 1); self.assertEqual(t.count("(crawlguard_index) {"), 1)
        self.assertIn(f"root * /var/lib/{PFX}/crawlguard/www", t); self.assertIn('header Content-Type "text/plain; charset=utf-8"', t); self.assertIn("file_server", t); self.assertNotIn("User-agent", t)
        te = L.gen_caddy(dict(CFG, CG_MODE="enforce")); self.assertIn("handle @cg_scan {\n\t\trespond \"Forbidden\" 403", te); self.assertIn("handle @cg_badbot", te)
        self.assertIn('respond "Not Found" 404', L.gen_caddy(dict(CFG, CG_MODE="enforce", CG_SCAN_ACTION="404")))
        self.assertNotIn("file_server", L.gen_caddy(dict(CFG, CG_ROBOTS=0))); self.assertEqual(L.gen_www(dict(CFG, CG_ROBOTS=0)), {})
        idx = t.split("(crawlguard_index) {")[1]; self.assertIn("@cg_noindex path /api /api/* /webhook/*", idx); self.assertIn('header @cg_noindex X-Robots-Tag "noindex, nofollow"', idx)
        self.assertIn("/admin/x", L.gen_caddy(dict(CFG, CG_NOINDEX_PATHS="/admin/x")))
    def test_off_snippet_defines_both(self):
        o = L.off_snippet(); self.assertIn("(crawlguard) {", o); self.assertIn("(crawlguard_index) {", o); self.assertNotIn("log_append", o); self.assertNotIn("file_server", o)
        self.assertEqual(o.split("(crawlguard_index) {")[1], L.gen_caddy(CFG).split("(crawlguard_index) {")[1], "꺼진 조각의 색인 스니펫은 켠 조각과 같다")
    def test_robots(self):
        r = L.gen_robots(CFG); self.assertIn("User-agent: GPTBot\nDisallow: /\n", r); self.assertIn("Google-Extended", r); self.assertIn("User-agent: *\nAllow: /\nDisallow: /ops/\nDisallow: /start/\nDisallow: /webhook/\nDisallow: /oauth/\n", r)
        self.assertNotIn("\\n", r); self.assertNotIn("Sitemap", r); self.assertEqual(L.gen_www(CFG), {"robots.txt": r}); self.assertGreater(len(r.split("\n")), 30)
    UA_BAD = ["TLM-Audit-Scanner/1.0", "Mozilla/5.0 zgrab/0.x", "CensysInspect/1.1", "Nuclei - Open-source project", "masscan/1.3", "Mozilla/5.0 (compatible; Odin; https://docs.getodin.com/)", "l9scan/2.0", "Expanse, a Palo Alto Networks company"]
    UA_GOOD = ["Mozilla/5.0 modinx", "Mozilla/5.0 (Windows NT 10.0) Chrome/130.0 Safari/537.36", "Mozilla/5.0 (compatible; Googlebot/2.1)", "curl/8.5.0", "claude-code/2.0 (cli)", "Mozilla/5.0 Nucleic-Viewer", "myodin/1", "Mozilla/5.0 Palomar-Altos"]
    def test_badbot_and_scan_regex(self):
        rx = re.compile(L.badbot_regex(CFG))
        for ua in self.UA_BAD: self.assertTrue(rx.search(ua), ua)
        for ua in self.UA_GOOD: self.assertFalse(rx.search(ua), ua)
        for p in ("/%2eenv", "/%252eenv", "/.env", "/x.php", "/wp-login.php"): self.assertTrue(L.SCAN_RE.search(p), p)
        for p in ("/", "/static/a.js", "/docs/v1.2/a..b", "/robots.txt", "/%E2%9C%93", "/a%2eb.css", "/intro/", "/x/.../y"): self.assertFalse(L.SCAN_RE.search(p), p)
    def test_log_parse(self):
        l = json.dumps({"ts": 1.5, "request": {"client_ip": "1.2.3.4", "host": "h", "uri": "/%2eenv?x=1", "method": "GET"}, "status": 404, "size": 9, "ua": "curl/8", "cg": "scan"})
        e = L.parse_log_line(l); self.assertEqual((e["path"], e["ua"], e["cg"]), ("/.env", "curl/8", "scan")); self.assertIsNone(L.parse_log_line("garbage"))


FAKE = {"nft": '#!/bin/bash\necho "nft $*" >> "@R@/calls.log"\n[ "$1 $2" = "-c -f" ] && [ -e "@R@/fake/nft_c_fail" ] && { echo bad syntax; exit 1; }\n[ "$1" = "-f" ] && [ -e "@R@/fake/nft_f_fail" ] && { echo load failed; exit 1; }\n[ "$1 $2" = "list table" ] && [ -e "@R@/fake/no_table" ] && exit 1\nexit 0\n',
        "systemctl": '#!/bin/bash\necho "systemctl $*" >> "@R@/calls.log"\n[ "$1" = is-active ] && [ -e "@R@/fake/caddy_inactive" ] && exit 3\n[ "$1" = reload ] && [ -e "@R@/fake/reload_fail" ] && exit 1\nexit 0\n',
        "journalctl": '#!/bin/bash\nexit 1\n',
        # 가짜 caddy: 호출 기록 + validate 때 «정의되지 않은 crawlguard 스니펫 import»·«없는 조각 파일 import» 를 실제 Caddy 처럼 거부
        "caddy": r'''#!/usr/bin/env python3
import os, re, sys
R = "@R@"; open(R + "/calls.log", "a").write("caddy " + " ".join(sys.argv[1:]) + "\n")
if len(sys.argv) > 1 and sys.argv[1] == "validate":
    if os.path.exists(R + "/fake/caddy_fail"): print("validate failed"); sys.exit(1)
    cfg = sys.argv[sys.argv.index("--config") + 1]; seen, defs, uses = set(), set(), set(); todo = [cfg]
    while todo:
        f = todo.pop()
        if f in seen: continue
        seen.add(f); t = open(f, encoding="utf-8").read(); defs |= set(re.findall(r"^\((\w+)\)\s*\{", t, re.M))
        for m in re.finditer(r"^\s*import\s+(\S+)", t, re.M):
            x = m.group(1)
            if x.startswith("/"):
                x = x if x.startswith(R) else R + x
                if "crawlguard" in x and not os.path.exists(x): print("import file missing: " + x); sys.exit(1)
                if os.path.exists(x): todo.append(x)
            else: uses.add(x)
    bad = sorted(u for u in uses if u.startswith("crawlguard") and u not in defs)
    if bad: print("undefined snippet: " + ",".join(bad)); sys.exit(1)
sys.exit(0)
'''}
CADDYFILE = """{
\temail a@b.c
}
import /etc/caddy/tst-crawlguard.caddy
(access_log) {
\tlog {
\t\toutput file /var/log/caddy/access.log
\t}
\timport crawlguard
}
a.example.org {
\timport access_log
\trespond "ok"
}
"""


class Cli(unittest.TestCase):
    def setUp(self):
        self.t = tempfile.mkdtemp(); self.R = self.t + "/root"; os.makedirs(self.R + "/fake"); os.makedirs(self.R + "/bin")
        for n, b in FAKE.items(): open(f"{self.R}/bin/{n}", "w").write(b.replace("@R@", self.R)); os.chmod(f"{self.R}/bin/{n}", 0o755)
        for d in (f"etc/{PFX}/crawlguard", "etc/caddy", f"var/lib/{PFX}/crawlguard", "var/log/caddy", "run"): os.makedirs(f"{self.R}/{d}", exist_ok=True)
        self.log = f"{self.R}/var/log/caddy/access.log"; open(self.log, "w").close()
        self.cf, self.sn = self.R + "/etc/caddy/Caddyfile", f"{self.R}/etc/caddy/{PFX}-crawlguard.caddy"
        open(self.cf, "w").write(CADDYFILE); open(self.sn, "w").write(L.off_snippet())          # 50 단계가 만든 기본 상태
        open(f"{self.R}/etc/{PFX}/crawlguard/allow.txt", "w").write("10.0.0.0/8  # 내부망\n")
        self.confp = f"{self.R}/etc/{PFX}/crawlguard/crawlguard.conf"
        open(self.confp, "w").write(open(CONF_DEFAULT).read().replace("/var/log/caddy/access.log", self.log))
        self.env = dict(os.environ, CG_ROOT=self.R, CG_LIB=LIBP, CG_NOW=str(NOW), CG_NFT=f"{self.R}/bin/nft", CG_CADDY=f"{self.R}/bin/caddy", CG_SYSTEMCTL=f"{self.R}/bin/systemctl", CG_JOURNALCTL=f"{self.R}/bin/journalctl")
    def tearDown(self): shutil.rmtree(self.t)
    def cg(self, *a, now=None, env=None):
        e = dict(self.env, **(env or {}))
        if now: e["CG_NOW"] = str(now)
        r = subprocess.run([sys.executable, "-I", CLI, *a], env=e, capture_output=True, text=True); return r.returncode, r.stdout + r.stderr
    def calls(self): return open(self.R + "/calls.log").read() if os.path.exists(self.R + "/calls.log") else ""
    def conf_set(self, k, v): open(self.confp, "w").write(L.set_conf_key(open(self.confp).read(), k, v))
    def state(self): return json.load(open(f"{self.R}/var/lib/{PFX}/crawlguard/state.json"))
    def snip(self): return open(self.sn).read()
    def logs(self, events):
        with open(self.log, "w") as f:
            for e in events: f.write(json.dumps({"ts": e["ts"], "request": {"client_ip": e["ip"], "host": "a.example.org", "uri": e["path"], "method": "GET"}, "status": e["status"], "size": e.get("size", 10)}) + "\n")
        m = max([e["ts"] for e in events] + [NOW]); os.utime(self.log, (m, m))

    def test_apply_monitor_then_status(self):
        rc, out = self.cg("apply"); self.assertEqual(rc, 0, out)
        c = self.calls(); self.assertLess(c.index("nft -c -f"), c.index("nft -f")); self.assertLess(c.index("caddy validate"), c.index("systemctl reload caddy"))
        self.assertIn("log_append ua", self.snip()); self.assertTrue(os.path.exists(f"{self.R}/var/lib/{PFX}/crawlguard/www/robots.txt"))
        d = json.loads(self.cg("status", "--json")[1]); self.assertEqual(d["mode"], "monitor"); self.assertTrue(d["nft_table"]); self.assertTrue(d["caddyfile_wired"]); self.assertTrue(d["caddy_snippet_in_sync"]); self.assertEqual(d["warnings"], [])
        self.assertEqual(self.cg("plan")[0], 0)
    def test_apply_refused_when_caddy_inactive(self):
        open(self.R + "/fake/caddy_inactive", "w").close(); rc, out = self.cg("apply"); self.assertEqual(rc, 2); self.assertNotIn("nft -f", self.calls())
    def test_nft_syntax_failure_changes_nothing(self):
        open(self.R + "/fake/nft_c_fail", "w").close(); before = self.snip(); rc, out = self.cg("apply"); self.assertEqual(rc, 1); self.assertIn("문법 검사 실패", out)
        self.assertEqual(self.snip(), before); self.assertNotIn("nft -f", self.calls())
    def test_caddy_validate_failure_restores(self):
        self.assertEqual(self.cg("apply")[0], 0); good = self.snip()
        open(self.R + "/fake/caddy_fail", "w").close(); self.conf_set("CG_ROBOTS", "0"); rc, out = self.cg("apply"); self.assertEqual(rc, 1); self.assertIn("디스크는 바뀌지 않았습니다", out); self.assertEqual(self.snip(), good)
    def test_reload_failure_restores_snippet_and_nft(self):
        open(self.R + "/fake/reload_fail", "w").close(); before = self.snip(); rc, out = self.cg("apply"); self.assertEqual(rc, 1); self.assertIn("원복", out); self.assertEqual(self.snip(), before)
    def test_off_restores_default_and_keeps_config(self):
        self.assertEqual(self.cg("apply")[0], 0); rc, out = self.cg("off"); self.assertEqual(rc, 0, out)
        self.assertEqual(self.snip(), L.off_snippet()); self.assertFalse(os.path.exists(f"{self.R}/var/lib/{PFX}/crawlguard/www"))
        c = self.calls(); self.assertIn(f"nft delete table inet {PFX}_crawlguard", c); self.assertIn("disable --now", c); self.assertIn("reload caddy", c)
        self.assertTrue(os.path.exists(self.confp) and os.path.exists(f"{self.R}/var/lib/{PFX}/crawlguard/state.json")); self.assertEqual(self.cg("off", "--plan")[0], 0)
        n = self.calls().count("reload caddy"); self.assertEqual(self.cg("off")[0], 0); self.assertEqual(self.calls().count("reload caddy"), n, "이미 꺼져 있으면 reload 하지 않는다")
    def test_mode_gate_and_config_kept(self):
        self.assertEqual(self.cg("apply")[0], 0); self.assertEqual(self.cg("mode", "enforce")[0], 2)
        rc, out = self.cg("mode", "enforce", now=NOW + 71 * 3600); self.assertEqual(rc, 2); self.assertIn("최소 72시간", out)
        rc, out = self.cg("mode", "enforce", now=NOW + 73 * 3600); self.assertEqual(rc, 0, out)
        self.assertIn("CG_MODE=enforce", open(self.confp).read()); self.assertIn('respond "Forbidden" 403', self.snip())
        self.assertEqual(self.cg("apply", now=NOW + 74 * 3600)[0], 0); self.assertIn("CG_MODE=enforce", open(self.confp).read(), "update 가 apply 를 다시 불러도 모드를 monitor 로 되돌리지 않는다")
        self.assertEqual(self.cg("mode", "monitor", now=NOW + 75 * 3600)[0], 0); self.assertNotIn("handle @cg_scan", self.snip())
    def test_mode_force_and_failure_atomic(self):
        self.assertEqual(self.cg("apply")[0], 0); open(self.R + "/fake/nft_f_fail", "w").close(); old = self.snip()
        rc, out = self.cg("mode", "enforce", "--force"); self.assertEqual(rc, 1); self.assertIn("CG_MODE=monitor", open(self.confp).read()); self.assertEqual(self.snip(), old)
        os.unlink(self.R + "/fake/nft_f_fail"); self.assertEqual(self.cg("mode", "enforce", "--force")[0], 0)
    def test_judge_monitor_records_only(self):
        self.assertEqual(self.cg("apply")[0], 0); self.logs(scan("6.6.6.6", NOW - 10) + scan("10.1.1.1", NOW - 10))
        rc, out = self.cg("judge", "--json"); d = json.loads(out); self.assertEqual([r["ip"] for r in d["records"]], ["6.6.6.6"]); self.assertEqual(d["records"][0]["action"], "would")
        self.assertEqual(self.state()["bans"], {}); self.assertNotIn("add element", self.calls()); self.assertTrue(os.path.exists(f"{self.R}/var/lib/{PFX}/crawlguard/judge.jsonl"))
        self.assertEqual(json.loads(self.cg("judge", "--json", now=NOW + 60)[1])["found"], 0, "monitor 는 같은 IP 를 1시간에 한 번만 기록")
    def test_judge_enforce_bans_via_nft_without_caddy_reload(self):
        self.assertEqual(self.cg("apply")[0], 0); self.assertEqual(self.cg("mode", "enforce", "--force")[0], 0); n = self.calls().count("reload caddy")
        self.logs(scan("6.6.6.6", NOW - 10)); rc, out = self.cg("judge"); self.assertEqual(rc, 0, out)
        b = self.state()["bans"]["6.6.6.6"]; self.assertEqual((b["stage"], b["until"] - NOW), (2, 3600)); self.assertIn(f"nft add element inet {PFX}_crawlguard ban4", self.calls())
        self.assertEqual(self.calls().count("reload caddy"), n, "자동 차단은 nft 만 쓴다 — Caddy reload 없음(웹소켓 유지)")
        self.assertEqual(self.cg("unban", "6.6.6.6")[0], 0); self.assertEqual(self.state()["bans"], {})
    def test_allow_add_unbans_and_ban_manual(self):
        self.assertEqual(self.cg("apply")[0], 0); self.assertEqual(self.cg("ban", "add", "7.7.7.7", "--for", "2h")[0], 0); self.assertIn("7.7.7.7", self.state()["bans"])
        self.assertEqual(self.cg("ban", "add", "10.2.2.2")[0], 2, "허용 목록 IP 는 차단할 수 없다"); self.assertEqual(self.cg("ban", "add", "7.7.7.0/24")[0], 2)
        rc, out = self.cg("allow", "add", "7.7.7.0/24", "사무실"); self.assertEqual(rc, 0, out); self.assertEqual(self.state()["bans"], {}); self.assertIn("7.7.7.0/24", open(f"{self.R}/etc/{PFX}/crawlguard/allow.txt").read())
        self.assertEqual(self.cg("allow", "del", "7.7.7.0/24")[0], 0); self.assertEqual(self.cg("allow", "del", "9.9.9.0/24")[0], 2); self.assertEqual(self.cg("allow", "add", "nonsense")[0], 2)
    def test_learn_admin_ssh_login(self):
        self.assertEqual(self.cg("apply")[0], 0)
        ts = "2026-12-03T06:40:00+09:00"; af = self.t + "/auth.log"
        open(af, "w").write(f"{ts} h sshd-session[1]: Accepted publickey for admin from 39.7.231.5 port 5 ssh2: ED25519 SHA256:x\n{ts} h sshd-session[1]: Accepted password for alice from 6.6.6.6 port 5 ssh2\n")
        t0 = L.parse_ssh_accepts(open(af).read().splitlines(), {"admin"})[0][0]
        rc, out = self.cg("learn-ips", "--json", now=t0 + 100, env={"CG_AUTH_LOG": af}); self.assertEqual(rc, 0, out); d = json.loads(out)
        self.assertEqual((d["added"], d["ssh_logins_seen"]), (1, 1)); self.assertEqual(list(self.state()["dyn"]), ["39.7.231.5"])
        self.assertIn("alice", open(af).read()); self.assertNotIn("6.6.6.6", json.dumps(self.state()), "회원 로그인 IP 는 면제하지 않는다")
    def test_status_warnings(self):
        open(f"{self.R}/fake/no_table", "w").close(); open(self.cf, "w").write(CADDYFILE.replace("\timport crawlguard\n", ""))
        d = json.loads(self.cg("status", "--json")[1]); self.assertFalse(d["nft_table"]); self.assertFalse(d["caddyfile_wired"]); self.assertGreaterEqual(len(d["warnings"]), 2)
    def test_status_module_off(self):
        se = f"{self.R}/etc/{PFX}/site.env"
        open(se, "w").write('MODULES="files n8n"\n'); rc, out = self.cg("status"); self.assertEqual(rc, 0); self.assertIn("모드: 꺼짐", out); self.assertNotIn("monitor", out)
        self.assertEqual(json.loads(self.cg("status", "--json")[1])["mode"], "off")
        open(se, "w").write('MODULES="files crawlguard"\n'); self.assertIn("모드: monitor", self.cg("status")[1])
    def test_snippet_and_nft_rules_readonly(self):
        before = self.snip(); rc, out = self.cg("caddy-snippet", "--mode", "enforce"); self.assertEqual(rc, 0); self.assertIn("handle @cg_scan", out)
        rc, out = self.cg("nft-rules"); self.assertIn(f"table inet {PFX}_crawlguard", out); self.assertEqual(self.snip(), before)
    def test_usage(self):
        self.assertEqual(self.cg()[0], 2); self.assertEqual(self.cg("wire")[0], 2, "ops 전용 wire 는 킷에 없다"); self.assertEqual(self.cg("--help")[0], 0)


if __name__ == "__main__":
    unittest.main(verbosity=1)
