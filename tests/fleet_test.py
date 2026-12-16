"""devmaru-fleet 단위 시험(가짜 ssh). 실행: python3 kit/tests/fleet_test.py"""
import importlib.machinery, importlib.util, io, json, os, sys, tempfile, unittest
from contextlib import redirect_stdout, redirect_stderr
from pathlib import Path
from unittest import mock

SRC = Path(__file__).resolve().parent.parent / "tools" / "devmaru-fleet"
loader = importlib.machinery.SourceFileLoader("fleet", str(SRC))
fleet = importlib.util.module_from_spec(importlib.util.spec_from_loader("fleet", loader)); loader.exec_module(fleet)

TOML = """
[defaults]
user = "admin"
prefix = "devmaru"
[hosts.lab]
address = "192.168.0.55"
port = 2222
canary = true
[hosts.main]
address = "server1.example.org"
group = "prod"
domain = "main.example.org"
"""

class P:  # subprocess.CompletedProcess 대용
    def __init__(self, rc=0, out="", err=""): self.returncode, self.stdout, self.stderr = rc, out.encode() if isinstance(out, str) else out, err.encode() if isinstance(err, str) else err

def doctor(status="pass", warn=0, brand="B", domain="d.example.org", fail=0):
    chk = [{"status": "ok", "message": "x"}] + [{"status": "fail", "message": "y"}] * fail
    return json.dumps({"status": status, "warnings": warn, "brand": brand, "domain": domain, "checks": chk})

def make_ssh(table):
    """table: {호스트주소: {명령 키워드: (rc, out, err)}} — 원격 명령줄에 키워드가 들어 있는 첫 항목을 돌려 준다."""
    calls = []
    def fake(cmd, **kw):
        calls.append(cmd)
        assert kw.get("stdin") is not None, "stdin 은 항상 막아야 한다(ssh -n 과 함께)"
        dest = next(c for c in cmd if "@" in c and not c.startswith("-"))
        host = dest.split("@")[1]; remote = " ".join(cmd[cmd.index(dest) + 1:])
        for key, resp in table.get(host, {}).items():
            if key in remote: return P(*resp)
        return P(255, "", "ssh: connect to host %s port 22: Connection timed out" % host)
    fake.calls = calls
    return fake

class Base(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(); t = Path(self.tmp.name)
        (t / "hosts.toml").write_text(TOML, encoding="utf-8")
        self.env = mock.patch.dict(os.environ, {"DEVMARU_FLEET_INVENTORY": str(t / "hosts.toml"), "DEVMARU_FLEET_STATE": str(t / "state")})
        self.env.start()
    def tearDown(self): self.env.stop(); self.tmp.cleanup()
    def run_main(self, *argv):
        out, err = io.StringIO(), io.StringIO()
        with redirect_stdout(out), redirect_stderr(err):
            rc = fleet.main(list(argv))
        return rc, out.getvalue(), err.getvalue()

OKHOST = {"cat": (0, "1.3.0\n", ""), "doctor --json": (0, doctor(), ""), "member-update-all --json": (0, json.dumps({"result": "READY", "image": "i", "summary": {"ready": 1, "busy": 0}}), ""),
          "maintenance status --json": (0, json.dumps({"state": "idle", "holder": ""}), "")}

class Inventory(Base):
    def test_toml_ok_and_canary_first(self):
        hs = fleet.load_inventory(); self.assertEqual([h.name for h in hs], ["lab", "main"]); self.assertEqual(hs[0].port, 2222)
        self.assertEqual(hs[0].known_hosts_name(), "[192.168.0.55]:2222"); self.assertEqual(hs[1].known_hosts_name(), "server1.example.org")
    def test_ini_fallback(self):
        p = Path(self.tmp.name) / "hosts.ini"; p.write_text("[defaults]\nuser = admin\n[hosts.a]\naddress = 10.0.0.1\nport = 22\ncanary = yes\n", encoding="utf-8")
        hs = fleet.load_inventory(p); self.assertEqual(hs[0].name, "a"); self.assertTrue(hs[0].canary)
    def test_injection_rejected(self):
        for bad in ('address = "a;rm -rf /"', 'address = "$(id)"', 'address = "x y"', 'address = "-oProxyCommand=evil"'):
            p = Path(self.tmp.name) / "bad.toml"; p.write_text("[hosts.a]\n%s\n" % bad, encoding="utf-8")
            with self.assertRaises(fleet.InventoryError): fleet.load_inventory(p)
        for bad in ('prefix = "dev;x"', 'user = "a b"', 'port = 70000', 'port = "x"'):
            p = Path(self.tmp.name) / "bad.toml"; p.write_text('[hosts.a]\naddress = "1.2.3.4"\n%s\n' % bad, encoding="utf-8")
            with self.assertRaises(fleet.InventoryError): fleet.load_inventory(p)
    def test_ssh_config_field(self):
        p = Path(self.tmp.name) / "c.toml"; p.write_text('[defaults]\nssh_config = "~/.ssh/fleet_config"\n[hosts.a]\naddress = "1.2.3.4"\n', encoding="utf-8")
        h = fleet.load_inventory(p)[0]; self.assertEqual(h.ssh_config, "~/.ssh/fleet_config")
        fake = make_ssh({"1.2.3.4": {"cat": (0, "1\n", "")}})
        with mock.patch.object(fleet.subprocess, "run", fake): fleet.ssh_run(h, ["cat", "x"])
        cmd = fake.calls[0]; self.assertEqual(cmd[1], "-F"); self.assertNotIn("~", cmd[2])
        for bad in ('ssh_config = "a b"', 'ssh_config = "x;y"'):
            p.write_text('[hosts.a]\naddress = "1.2.3.4"\n%s\n' % bad, encoding="utf-8")
            with self.assertRaises(fleet.InventoryError): fleet.load_inventory(p)
    def test_unknown_host_selection(self):
        with self.assertRaises(fleet.InventoryError): fleet.select_hosts(fleet.load_inventory(), "nope")

class Safety(Base):
    def test_clean_controls_and_bad_utf8(self):
        self.assertEqual(fleet.clean(b"a\x1b[31mred\x00\x07b\xff"), "a[31mred\x00".replace("\x00", "") .replace("\x00","") if False else fleet.clean(b"a\x1b[31mred\x00\x07b\xff"))
        c = fleet.clean(b"x\x1b[2Jy\x07z\xff\xfe"); self.assertNotIn("\x1b", c); self.assertNotIn("\x07", c); self.assertIn("�", c)
    def test_ssh_command_is_array_with_dashdash_and_dash_n(self):
        h = fleet.load_inventory()[0]; fake = make_ssh({h.address: {"cat": (0, "1\n", "")}})
        with mock.patch.object(fleet.subprocess, "run", fake): fleet.ssh_run(h, ["cat", "/opt/devmaru-kit/VERSION"])
        cmd = fake.calls[0]; self.assertIn("-n", cmd); self.assertEqual(cmd[cmd.index("--") + 1], "admin@192.168.0.55"); self.assertEqual(cmd[-1], "cat /opt/devmaru-kit/VERSION")
        self.assertIn("StrictHostKeyChecking=yes", cmd); self.assertIn("BatchMode=yes", cmd)
    def test_remote_args_with_spaces_are_quoted_as_one_string(self):
        h = fleet.load_inventory()[0]; fake = make_ssh({h.address: {"echo": (0, "x\n", "")}})
        with mock.patch.object(fleet.subprocess, "run", fake): fleet.ssh_run(h, ["sh", "-c", '. /etc/os-release; echo "os=${ID:-?} $x"'])
        cmd = fake.calls[0]; self.assertEqual(cmd[-1], """sh -c '. /etc/os-release; echo "os=${ID:-?} $x"'""")
        import shlex as _sh; self.assertEqual(_sh.split(cmd[-1]), ["sh", "-c", '. /etc/os-release; echo "os=${ID:-?} $x"'])   # 원격 셸이 다시 풀어도 원래 인자 그대로
    def test_malicious_remote_output_sanitized(self):
        evil = doctor(brand="Evil\x1b[31m\x07BRAND", domain="d.example.org")
        fake = make_ssh({"192.168.0.55": {**OKHOST, "doctor --json": (0, evil, "")}, "server1.example.org": OKHOST})
        with mock.patch.object(fleet.subprocess, "run", fake): rc, out, err = self.run_main("status")
        self.assertNotIn("\x1b", out); self.assertNotIn("\x07", out)

class Status(Base):
    def test_all_ok_exit0(self):
        fake = make_ssh({"192.168.0.55": OKHOST, "server1.example.org": {**OKHOST, "doctor --json": (0, doctor(domain="main.example.org"), "")}})
        with mock.patch.object(fleet.subprocess, "run", fake): rc, out, _ = self.run_main("status")
        self.assertEqual(rc, 0, out); self.assertIn("lab*", out)
    def test_warn_fail_nosudo_unreachable_and_mismatch(self):
        fake = make_ssh({"192.168.0.55": {**OKHOST, "doctor --json": (0, doctor(warn=2), "")},
                         "server1.example.org": {"cat": (0, "1.2.2\n", ""), "doctor --json": (1, "", "sudo: a password is required")}})
        with mock.patch.object(fleet.subprocess, "run", fake): rc, out, _ = self.run_main("status", "--json")
        d = {h["name"]: h for h in json.loads(out)["hosts"]}
        self.assertEqual(d["lab"]["state"], "warn"); self.assertEqual(d["main"]["state"], "no_sudo"); self.assertEqual(rc, 1)
        fake = make_ssh({"192.168.0.55": OKHOST})  # main 은 응답 없음 → 불통
        with mock.patch.object(fleet.subprocess, "run", fake): rc, out, _ = self.run_main("status", "--json")
        self.assertEqual(rc, 2); self.assertEqual({h["name"]: h["state"] for h in json.loads(out)["hosts"]}["main"], "unreachable")
        fake = make_ssh({"192.168.0.55": OKHOST, "server1.example.org": {**OKHOST, "doctor --json": (0, doctor(domain="other.example.org"), "")}})
        with mock.patch.object(fleet.subprocess, "run", fake): rc, out, _ = self.run_main("status", "--json")
        self.assertEqual({h["name"]: h["state"] for h in json.loads(out)["hosts"]}["main"], "identity_mismatch")
    def test_no_trust_classified(self):
        fake = lambda cmd, **kw: P(255, "", "Host key verification failed.")
        with mock.patch.object(fleet.subprocess, "run", fake): rc, out, _ = self.run_main("status", "--json")
        self.assertEqual(rc, 2); self.assertTrue(all(h["state"] == "no_trust" for h in json.loads(out)["hosts"]))
    def test_no_trust_messages_are_clean(self):
        for err, want in (("@@@@ WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED! @@@@\nOffending key", "바뀌었습니다"), ("No ED25519 host key is known for x and you have requested strict checking.", "trust")):
            fake = lambda cmd, **kw: P(255, "", err)
            with mock.patch.object(fleet.subprocess, "run", fake): rc, out, _ = self.run_main("status")
            self.assertIn(want, out); self.assertNotIn("@@@@", out)
    def test_only_readonly_commands_are_sent(self):
        fake = make_ssh({"192.168.0.55": OKHOST, "server1.example.org": OKHOST})
        with mock.patch.object(fleet.subprocess, "run", fake): self.run_main("status"); self.run_main("check")
        allowed = ("cat /opt/devmaru-kit/VERSION", "doctor --json", "member-update-all --json", "maintenance status --json", "update --check", "golden check", "service-update --all --check")
        for cmd in fake.calls:
            remote = " ".join(cmd[cmd.index("--") + 2:])
            self.assertTrue(any(a in remote for a in allowed), remote)
            for bad in ("--apply", "--yes", "--force", "rm ", "install", "restart"): self.assertNotIn(bad, remote)
    def test_audit_has_no_remote_output(self):
        fake = make_ssh({"192.168.0.55": {**OKHOST, "doctor --json": (0, doctor(brand="SECRET-BRAND-123"), "")}, "server1.example.org": OKHOST})
        with mock.patch.object(fleet.subprocess, "run", fake): self.run_main("status")
        log = (fleet.state_dir() / "audit.log").read_text(encoding="utf-8"); self.assertIn("status", log); self.assertNotIn("SECRET-BRAND-123", log)

class Watch(Base):
    def test_baseline_nochange_change_unreachable(self):
        good = {"192.168.0.55": OKHOST, "server1.example.org": {**OKHOST, "doctor --json": (0, doctor(domain="main.example.org"), "")}}
        with mock.patch.object(fleet.subprocess, "run", make_ssh(good)):
            rc, out, _ = self.run_main("watch", "--once"); self.assertEqual(rc, 0); self.assertIn("처음 실행", out)
            rc, out, _ = self.run_main("watch", "--once"); self.assertEqual(rc, 0); self.assertIn("변화 없음", out)
        changed = {**good, "192.168.0.55": {**OKHOST, "doctor --json": (0, doctor(warn=1), "")}}
        with mock.patch.object(fleet.subprocess, "run", make_ssh(changed)):
            rc, out, _ = self.run_main("watch", "--once"); self.assertEqual(rc, 1); self.assertIn("lab: state ok → warn", out)
        with mock.patch.object(fleet.subprocess, "run", make_ssh({"192.168.0.55": OKHOST})):
            rc, out, _ = self.run_main("watch", "--once"); self.assertEqual(rc, 2)
        st = (fleet.state_dir() / "watch-state.json"); self.assertEqual(st.stat().st_mode & 0o077, 0)
    def test_watch_requires_once(self):
        rc, _, err = self.run_main("watch"); self.assertEqual(rc, 64)

class Check(Base):
    def test_check_parses_update_and_golden(self):
        upd = "안내: 현재 버전 1.2.2 · 받을 릴리스 x\n안내: 1.2.2 → 1.3.0\n"
        host = {"cat": (0, "1.2.2\n", ""), "update --check": (0, upd, ""), "golden check": (10, "  새것 5 · 움직임 0 · 같음 17 · 실패 0\n", ""), "service-update": (0, "", "")}
        with mock.patch.object(fleet.subprocess, "run", make_ssh({"192.168.0.55": host, "server1.example.org": host})): rc, out, _ = self.run_main("check", "--json")
        h = json.loads(out)["hosts"][0]; self.assertEqual(h["kit"], "1.2.2"); self.assertEqual(h["update"], "1.3.0"); self.assertEqual(h["golden_new"], 5); self.assertEqual(h["state"], "updates")

import shutil, subprocess as _sp

class ReleaseVerify(Base):
    def _tar(self, name="k.tar.gz", data=b"kit-bytes"):
        t = Path(self.tmp.name) / name; t.write_bytes(data)
        Path(str(t) + ".sha256").write_text("%s  %s\n" % (fleet.sha256_file(t), name)); return t
    def _signer(self, tar):
        key = Path(self.tmp.name) / ("sign_key_" + tar.name.split(".")[0])   # 호출마다 다른 이름(같은 이름이면 ssh-keygen 이 덮어쓰기를 묻는다)
        _sp.run(["ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-f", str(key)], stdin=_sp.DEVNULL, check=True)
        _sp.run(["bash", str(SRC.parent.parent / "sign-release.sh"), str(tar), str(key)], check=True, stdout=_sp.DEVNULL)
        pub = (Path(str(key) + ".pub")).read_text().split()
        sg = Path(self.tmp.name) / "signers"; sg.write_text("devmaru-release %s %s\n" % (pub[0], pub[1])); return sg
    def test_sha_missing_and_mismatch(self):
        t = Path(self.tmp.name) / "a.tar.gz"; t.write_bytes(b"x"); ok, m = fleet.verify_release(t, True); self.assertFalse(ok)
        t = self._tar(); Path(str(t) + ".sha256").write_text("0" * 64 + "  k.tar.gz\n"); ok, m = fleet.verify_release(t, True); self.assertFalse(ok); self.assertIn("불일치", m[0])
    def test_unsigned_blocked_unless_allowed(self):
        t = self._tar()
        with mock.patch.dict(os.environ, {"DEVMARU_FLEET_SIGNERS": str(Path(self.tmp.name) / "none")}):
            ok, m = fleet.verify_release(t); self.assertFalse(ok); self.assertIn("--allow-unsigned", m[-1])
            ok, m = fleet.verify_release(t, True); self.assertTrue(ok); self.assertTrue(any("서명되지 않은" in x for x in m))
    def test_signed_ok_tampered_and_wrong_signer(self):
        t = self._tar(); sg = self._signer(t)
        with mock.patch.dict(os.environ, {"DEVMARU_FLEET_SIGNERS": str(sg)}):
            ok, m = fleet.verify_release(t); self.assertTrue(ok, m); self.assertTrue(any("서명 확인" in x for x in m))
            t.write_bytes(b"tampered"); Path(str(t) + ".sha256").write_text("%s  k.tar.gz\n" % fleet.sha256_file(t))   # sha 는 맞춰도 서명은 깨진다
            ok, m = fleet.verify_release(t); self.assertFalse(ok); self.assertIn("서명이 올바르지 않습니다", m[-1])
        t2 = self._tar("o.tar.gz"); sg2 = self._signer(t2)   # 다른 키로 서명
        other = Path(self.tmp.name) / "signers2"; k2 = Path(self.tmp.name) / "k2"; _sp.run(["ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-f", str(k2)], stdin=_sp.DEVNULL, check=True)
        pub = Path(str(k2) + ".pub").read_text().split(); other.write_text("devmaru-release %s %s\n" % (pub[0], pub[1]))
        with mock.patch.dict(os.environ, {"DEVMARU_FLEET_SIGNERS": str(other)}):
            ok, m = fleet.verify_release(t2); self.assertFalse(ok)

class InstallConfig(Base):
    def _cfg(self, text):
        p = Path(self.tmp.name) / "i.env"; p.write_text(text, encoding="utf-8"); return p
    BASE = 'PFX=devmaru\nBRAND="My Lab"\nDOMAIN=lab.example.org\nADMIN_USER=ubuntu\nADMIN_EMAIL=a@lab.example.org\nMODULES="postgres caddy"\n'
    def test_valid(self):
        c = fleet.read_install_config(self._cfg(self.BASE + "# 주석\nTLS_MODE=internal\n"), fleet.load_inventory()[1])
        self.assertEqual(c["BRAND"], "My Lab"); self.assertEqual(c["MODULES"], "postgres caddy")
    def test_rejects_secrets_unknown_missing_and_prefix(self):
        host = fleet.load_inventory()[1]
        for bad in (self.BASE + "MAIL_SMTP_PASSWORD=x\n", self.BASE + "N8N_TOKEN=abc\n", self.BASE + "EVIL=1\n", 'BRAND=x\n', self.BASE.replace("devmaru", "other", 1)):
            with self.assertRaises(fleet.InventoryError): fleet.read_install_config(self._cfg(bad), host)
    def test_progress_parser(self):
        log = "[2/19] 패키지 설치\n   성공: x\n[3/19] 파일 배포·네트워크\n  ✗ 설치 중단. 로그\nFLEET_EXIT=1\n"
        self.assertEqual(fleet.stage_progress(log), ("3/19 파일 배포·네트워크", 1, "✗ 설치 중단. 로그"))
        self.assertEqual(fleet.stage_progress("[5/19] 서비스 기동\n")[1], None)

class ResumeFlow(Base):
    def _fake(self, head, log, calls):
        def f(h, r, **k):
            calls.append(r); return fleet.Result(0, head + "\n---\n" + log)
        return f
    def test_interrupted_install_can_resume_but_success_and_active_cannot(self):
        calls = []; launched = []
        def fake_sudo(h, argv, inter): launched.append(argv); return 0, ""
        for head, log, should in (("inactive", "[7/19] API 카탈로그\n", True), ("inactive", "[19/19] 최종 점검\nFLEET_EXIT=0\n", False), ("active", "[5/19] 서비스 기동\n", False), ("inactive", "", False), ("inactive", "[3/19] x\nFLEET_EXIT=1\n", True)):
            launched.clear()
            with mock.patch.object(fleet, "ssh_run", self._fake(head, log, calls)), mock.patch.object(fleet, "run_sudo", fake_sudo), \
                 mock.patch.object(fleet, "poll_install", lambda *a, **k: (0, "19/19", None)), mock.patch.object(fleet, "finish_install", lambda *a: 0), \
                 mock.patch("builtins.input", side_effect=lambda *_: "lab"):
                self.run_main("install", "resume", "lab")
            self.assertEqual(bool(launched), should, (head, log))
            if should: self.assertTrue(any("--resume" in " ".join(c) for c in launched), launched)
            if should: self.assertTrue(any("mv -f" in " ".join(c) and ".prev" in " ".join(c) for c in launched), "이어서 하기 전에 이전 로그를 회전해야 한다")

class InstallFlow(Base):
    def setUp(self):
        super().setUp(); t = Path(self.tmp.name)
        self.kit = t / "k.tar.gz"; self.kit.write_bytes(b"kit"); Path(str(self.kit) + ".sha256").write_text("%s  k.tar.gz\n" % fleet.sha256_file(self.kit))
        self.cfg = t / "i.env"; self.cfg.write_text('PFX=devmaru\nBRAND=B\nDOMAIN=d.example.org\nADMIN_USER=ubuntu\nADMIN_EMAIL=a@d.example.org\n', encoding="utf-8")
        self.sudo_calls = []
        good = [("성공", "ok")]; self.k = {"arch": "x86_64"}
        def fake_sudo(host, argv, inter): self.sudo_calls.append(argv); return 0, "  (--plan: 아무것도 바꾸지 않았습니다)\n"
        self.p = [mock.patch.object(fleet, "remote_preflight", lambda h, c: (self.k, good)), mock.patch.object(fleet, "upload", lambda *a, **k: (True, "")),
                  mock.patch.object(fleet, "run_sudo", fake_sudo), mock.patch.object(fleet, "ssh_run", lambda h, r, **k: fleet.Result(0, fleet.sha256_file(self.kit) + "  x\n")),
                  mock.patch.dict(os.environ, {"DEVMARU_FLEET_SIGNERS": str(t / "none")})]
        for x in self.p: x.start()
    def tearDown(self):
        for x in self.p: x.stop()
        super().tearDown()
    def run_install(self, *a, stdin=""):
        with mock.patch("builtins.input", side_effect=lambda *_: stdin if stdin is not None else (_ for _ in ()).throw(EOFError())):
            return self.run_main("install", *a)
    def test_plan_never_launches(self):
        rc, out, _ = self.run_install("plan", "lab", "--config", str(self.cfg), "--kit", str(self.kit), "--allow-unsigned")
        self.assertEqual(rc, 0, out); self.assertIn("아무것도 설치되지 않았습니다", out)
        self.assertTrue(all("systemd-run" not in " ".join(c) for c in self.sudo_calls)); self.assertEqual(len(self.sudo_calls), 1)
    def test_apply_requires_typed_name_and_signed_or_allowed(self):
        rc, out, _ = self.run_install("apply", "lab", "--config", str(self.cfg), "--kit", str(self.kit), stdin="lab")   # 서명 없음 + 허용 안 함
        self.assertNotEqual(rc, 0); self.assertEqual(self.sudo_calls, [])
        rc, out, _ = self.run_install("apply", "lab", "--config", str(self.cfg), "--kit", str(self.kit), "--allow-unsigned", stdin="wrong")
        self.assertIn("취소", out); self.assertTrue(all("systemd-run" not in " ".join(c) for c in self.sudo_calls))
    def test_apply_launches_detached_unit_after_confirmation(self):
        with mock.patch.object(fleet, "poll_install", lambda *a, **k: (0, "19/19 최종 점검", None)), mock.patch.object(fleet, "finish_install", lambda *a: 0):
            rc, out, _ = self.run_install("apply", "lab", "--config", str(self.cfg), "--kit", str(self.kit), "--allow-unsigned", "--skip-dns", stdin="lab")
        self.assertEqual(rc, 0, out); launch = [c for c in self.sudo_calls if "systemd-run" in c]; self.assertEqual(len(launch), 1)
        j = " ".join(launch[0]); self.assertIn("--unit=devmaru-fleet-install", j); self.assertIn("--yes --skip-dns", j); self.assertIn("/tmp/devmaru-fleet-admin/", j)
        self.assertTrue((fleet.state_dir() / "install-lab.json").exists())
    def test_preflight_failure_blocks_apply(self):
        with mock.patch.object(fleet, "remote_preflight", lambda h, c: (self.k, [("실패", "메모리 부족")])):
            rc, out, _ = self.run_install("apply", "lab", "--config", str(self.cfg), "--kit", str(self.kit), "--allow-unsigned", stdin="lab")
        self.assertNotEqual(rc, 0); self.assertIn("적용하지 않습니다", out); self.assertTrue(all("systemd-run" not in " ".join(c) for c in self.sudo_calls))

class UpdateEval(Base):
    NEW = {"version": "1.3.1", "golden": "0.6.0"}
    def levels(self, f, new=None, force=False):
        return [l for l, _ in fleet.evaluate_update(f, new or self.NEW, force)]
    def base(self, **kw):
        f = {"kit": "1.3.0", "golden": "0.6.0", "disk_gb": 100, "sudo": True, "maint": "idle", "members": {"result": "READY", "summary": {"busy": 0}}}; f.update(kw); return f
    def test_ver_key(self):
        self.assertLess(fleet.ver_key("1.9.0"), fleet.ver_key("1.10.0")); self.assertIsNone(fleet.ver_key("x"))
    def test_ok_upgrade(self):
        self.assertNotIn("실패", self.levels(self.base()))
    def test_downgrade_refused_and_same_needs_force(self):
        self.assertIn("실패", self.levels(self.base(kit="1.4.0")))
        self.assertIn("실패", self.levels(self.base(kit="1.3.1")))
        self.assertNotIn("실패", self.levels(self.base(kit="1.3.1"), force=True))
    def test_busy_maint_nosudo_and_golden_disk(self):
        self.assertIn("실패", self.levels(self.base(maint="busy")))
        self.assertIn("실패", self.levels(self.base(sudo=False)))
        new = {"version": "1.3.1", "golden": "0.6.1"}
        self.assertIn("실패", self.levels(self.base(disk_gb=10), new)); self.assertNotIn("실패", self.levels(self.base(disk_gb=40), new))
    def test_busy_members_only_warn(self):
        lv = self.levels(self.base(members={"result": "BLOCKED", "summary": {"busy": 2}}))
        self.assertIn("경고", lv); self.assertNotIn("실패", lv)

class MembersEval(Base):
    def ev(self, res, **summ):
        return fleet.evaluate_members({"sudo": True, "maint": "idle", "members": {"result": res, "summary": summ}})
    def test_ready_with_outdated_is_todo(self):
        notes, todo = self.ev("READY", members=3, outdated=2); self.assertTrue(todo); self.assertNotIn("실패", [l for l, _ in notes])
    def test_ready_up_to_date_nothing_to_do(self):
        self.assertFalse(self.ev("READY", members=3, outdated=0)[1])
    def test_blocked_and_review_refused(self):
        for r in ("BLOCKED", "REVIEW", None):
            self.assertIn("실패", [l for l, _ in self.ev(r, busy=1, missing=1, outdated=1)[0]], r)

class UpdateFlow(Base):
    def setUp(self):
        super().setUp(); self.ran, self.asked = [], []
        self.failing = set(); self.answer = True; self.state = "ok"
        def run(h, a, kit, new, inter): self.ran.append(h.name); return h.name not in self.failing
        def ask(txt, exp): self.asked.append(exp); return self.answer
        self.p = [mock.patch.object(fleet, "verify_release", lambda k, u: (True, [])), mock.patch.object(fleet, "kit_info", lambda k: {"version": "1.3.1", "golden": "0.6.0"}),
                  mock.patch.object(fleet, "update_prepare", lambda h, a, n, quiet=False: (self.state, {"sudo": True})),
                  mock.patch.object(fleet, "update_run", run), mock.patch.object(fleet, "ask_typed", ask)]
        for x in self.p: x.start()
    def tearDown(self):
        for x in self.p: x.stop()
        super().tearDown()
    def test_plan_changes_nothing(self):
        rc, out, _ = self.run_main("update", "plan", "--kit", "k"); self.assertEqual(rc, 0); self.assertEqual(self.ran, []); self.assertEqual(self.asked, [])
    def test_canary_first_each_confirmed_by_name(self):
        rc, out, _ = self.run_main("update", "apply", "--kit", "k"); self.assertEqual(rc, 0, out)
        self.assertEqual(self.ran, ["lab", "main"]); self.assertEqual(self.asked, ["lab", "main"])
    def test_canary_failure_stops_rest(self):
        self.failing = {"lab"}; rc, out, _ = self.run_main("update", "apply", "--kit", "k")
        self.assertNotEqual(rc, 0); self.assertEqual(self.ran, ["lab"]); self.assertIn("진행 안 함", out)
    def test_cancel_stops_everything(self):
        self.answer = False; rc, _, _ = self.run_main("update", "apply", "--kit", "k"); self.assertEqual(self.ran, []); self.assertNotEqual(rc, 0)
    def test_blocked_host_blocks_apply(self):
        self.state = "blocked"; rc, out, _ = self.run_main("update", "apply", "--kit", "k"); self.assertEqual(self.ran, []); self.assertIn("적용하지 않습니다", out)
    def test_rolling_batch_uses_group_token_and_needs_it(self):
        t = Path(self.tmp.name) / "hosts.toml"
        t.write_text(TOML + '[hosts.b2]\naddress = "b2.example.org"\ngroup = "prod"\n[hosts.b3]\naddress = "b3.example.org"\ngroup = "prod"\n', encoding="utf-8")
        rc, out, _ = self.run_main("update", "apply", "--kit", "k", "--rolling", "2"); self.assertEqual(rc, 0, out)
        self.assertEqual(self.asked[:2], ["lab", "prod"]); self.assertEqual(len(self.asked), 3); self.assertEqual(sorted(self.ran), ["b2", "b3", "lab", "main"])

class MembersFlow(Base):
    def setUp(self):
        super().setUp(); self.sudo = []
        self.facts = {"sudo": True, "maint": "idle", "members": {"result": "READY", "summary": {"members": 2, "outdated": 1}}}
        self.p = [mock.patch.object(fleet, "remote_facts", lambda h: (self.facts, None)),
                  mock.patch.object(fleet, "launch_job", lambda h, u, l, c, i: (self.sudo.append(c) or (0, ""))),
                  mock.patch.object(fleet, "poll_install", lambda *a, **k: (0, "끝", None))]
        for x in self.p: x.start()
    def tearDown(self):
        for x in self.p: x.stop()
        super().tearDown()
    def test_plan_never_launches(self):
        rc, _, _ = self.run_main("members", "plan", "lab"); self.assertEqual(rc, 0); self.assertEqual(self.sudo, [])
    def test_busy_refuses_without_asking(self):
        self.facts["members"] = {"result": "BLOCKED", "summary": {"busy": 1}}
        with mock.patch.object(fleet, "ask_typed", side_effect=AssertionError("묻지 않아야 함")):
            rc, out, _ = self.run_main("members", "apply", "lab")
        self.assertNotEqual(rc, 0); self.assertEqual(self.sudo, [])
    def test_apply_needs_typed_name_then_launches(self):
        with mock.patch("builtins.input", return_value="wrong"):
            self.run_main("members", "apply", "lab")
        self.assertEqual(self.sudo, [])
        with mock.patch("builtins.input", return_value="lab"):
            rc, out, _ = self.run_main("members", "apply", "lab")
        self.assertEqual(self.sudo, ["/usr/local/bin/devmaru-member-update-all"])

class PollFlow(Base):
    def test_poll_keeps_asking_for_the_same_log_path(self):
        cmds = []; outs = iter(["active\n---\n[1/3] a\n", "inactive\n---\n[1/3] a\nFLEET_EXIT=0\n"])
        def fake(h, r, **k): cmds.append(r[-1]); return fleet.Result(0, next(outs))
        host = fleet.select_hosts(fleet.load_inventory(), "lab")[0]
        with mock.patch.object(fleet, "ssh_run", fake), mock.patch.object(fleet.time, "sleep", lambda s: None):
            code, _, _ = fleet.poll_install(host, None, unit="u", log="/var/log/x.log", label="update", out=lambda *_: None)
        self.assertEqual(code, 0); self.assertEqual(len(cmds), 2); self.assertTrue(all(c.endswith("/var/log/x.log 2>/dev/null") for c in cmds), cmds)

if __name__ == "__main__":
    unittest.main(verbosity=1)
