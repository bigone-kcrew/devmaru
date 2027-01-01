# kordoc 풀 컨트롤러 단위 시험(판단 로직·가드·교대·최소 개수). 짝: kordoc_pool_test.sh(POOL_CTL=렌더된 @@PFX@@-kordoc-pool). 운영 환경·docker 를 부르지 않는다(가짜 환경).
import importlib.machinery, importlib.util, os, sys, unittest
sys.dont_write_bytecode = True
P = os.environ["POOL_CTL"]   # 렌더된 컨트롤러 경로(kordoc_pool_test.sh 가 정한다) — 단독 실행 불가
spec = importlib.util.spec_from_loader("pool", importlib.machinery.SourceFileLoader("pool", P)); pool = importlib.util.module_from_spec(spec); spec.loader.exec_module(pool)
IMG = "kordoc:4.26.29-api1.15.0-20261229r1"

class FakeEnv:
    def __init__(self, cfg):
        self.cfg = cfg; self.t = 1_000_000.0; self.min = 30; self.run = {"kordoc-g1": IMG, "kordoc-h1": IMG}
        self.sv = {}; self.q = {"be_general": 0, "be_heavy": 0}; self.s = {}; self.rss = {}; self.calls = []; self.logs = []; self.alerts = []
        self.hostv = {"mem_avail_mb": 12000, "load1": 2.0, "psi_io": 5.0}; self.embed = None; self.frz = None; self.health = None; self.up_at = {}
        for p, pc in cfg["pools"].items():
            for cn, sv in pc["members"]: self.sv[sv] = {"backend": pc["backend"], "status": "UP", "scur": 0, "cn": cn}
        for cn in self.run: self.up_at[cn] = self.t - 100
        for sv in ("g2", "g3", "h2", "h3"): self.sv[sv]["status"] = "DRAIN"
    def now(self): return self.t
    def minute(self): return self.min
    def running(self): return dict(self.run)
    def lb_stats(self):
        sv = {}
        for k, v in self.sv.items():
            ok = v["cn"] in self.run and self.t - self.up_at.get(v["cn"], 0) >= 2
            sv[k] = {"backend": v["backend"], "status": v["status"], "check": "L7OK" if ok else "L4CON", "scur": v["scur"]}
        be = {b: {"qcur": self.q[b], "scur": sum(v["scur"] for v in self.sv.values() if v["backend"] == b)} for b in self.q}
        return {"be": be, "sv": sv}
    def lb_admin(self, backend, server, action):
        self.calls.append(("admin", server, action)); self.sv[server]["status"] = "DRAIN" if action == "drain" else "UP"
    def start(self, c): self.calls.append(("start", c)); self.run[c] = IMG; self.up_at[c] = self.t
    def stop(self, c): self.calls.append(("stop", c)); self.run.pop(c, None)
    def rss_mb(self, c): return self.rss.get(c, 500)
    def host(self): return dict(self.hostv)
    def embed_busy(self): return self.embed
    def freeze(self): return self.frz
    def container_health(self, c): return {"kordoc": "4.26.29", "api": "1.15.0", "capabilities": ["parse.odt"]}
    def write_health(self, d): self.health = d
    def log(self, m): self.logs.append(m)
    def alert(self, lv, key, msg): self.alerts.append((lv, key, msg))
    def started(self): return [c[1] for c in self.calls if c[0] == "start"]
    def stopped(self): return [c[1] for c in self.calls if c[0] == "stop"]

def mk(**over):
    cfg = pool.load_cfg("/nonexistent"); cfg.update(dict(up_sec=6, down_sec=20, cooldown=3, recycle_sec=60, recycle_rss_mb=1024, embed_release_sec=0, quiet_minutes=[55, 56, 57, 58, 59, 0, 1, 2, 3, 4, 5], embed_windows=[["00:45", 120], ["04:35", 120], ["14:05", 120], ["17:20", 120]])); cfg.update(over)   # 킷 기본값은 비어 있다 — 이 시험은 규칙을 켜 두고 판단을 본다(기본값은 아래 test_defaults_have_no_time_rules)
    e = FakeEnv(cfg); c = pool.Controller(e, cfg); return e, c

def run_ticks(e, c, n):
    for _ in range(n): e.t += 1; c.tick()

class T(unittest.TestCase):
    def test_scale_up_heavy_until_cap(self):
        e, c = mk(); run_ticks(e, c, 3); e.q["be_heavy"] = 2; run_ticks(e, c, 5); self.assertEqual(e.started(), [])        # 6초 전에는 안 켠다
        run_ticks(e, c, 3); self.assertEqual(e.started(), ["kordoc-h2"])
        run_ticks(e, c, 20); self.assertEqual(e.started(), ["kordoc-h2", "kordoc-h3"]); run_ticks(e, c, 20); self.assertEqual(len(e.started()), 2)   # 상한 3
        self.assertEqual(e.sv["h2"]["status"], "UP"); self.assertEqual(e.sv["h3"]["status"], "UP")                                        # L7OK 뒤 투입
    def test_scale_down_idle_to_min(self):
        e, c = mk(); e.run.update({"kordoc-h2": IMG, "kordoc-h3": IMG}); e.sv["h2"]["status"] = e.sv["h3"]["status"] = "UP"; e.up_at.update({"kordoc-h2": e.t - 99, "kordoc-h3": e.t - 99}); e.rss.update({"kordoc-h2": 1500, "kordoc-h3": 900})
        run_ticks(e, c, 80); self.assertEqual(e.stopped(), ["kordoc-h2", "kordoc-h3"])           # RSS 가 큰 것부터, 최소 1개(h1)는 유지
        self.assertEqual([x for x in e.run if x.startswith("kordoc-h")], ["kordoc-h1"]); run_ticks(e, c, 100); self.assertEqual(len(e.stopped()), 2)
    def test_general_pool_scales_to_its_own_max(self):
        e, c = mk(); e.q["be_general"] = 4; run_ticks(e, c, 40); self.assertEqual(e.started(), ["kordoc-g2"])    # 일반 풀 max 2
    def test_inflight_blocks_stop(self):
        e, c = mk(); e.run["kordoc-h2"] = IMG; e.sv["h2"]["status"] = "UP"; e.up_at["kordoc-h2"] = e.t - 99; e.rss["kordoc-h2"] = 2000; e.sv["h2"]["scur"] = 1
        run_ticks(e, c, 40); self.assertEqual(e.stopped(), [])                            # drain 은 시작해도 진행 요청이 있는 동안 정지 안 함
        self.assertEqual(e.sv["h2"]["status"], "DRAIN"); e.sv["h2"]["scur"] = 0; run_ticks(e, c, 3); self.assertEqual(e.stopped(), ["kordoc-h2"])
    def test_guards_block_start(self):
        for name, setter, reason in [("mem", lambda e: e.hostv.update(mem_avail_mb=3000), "memory"), ("load", lambda e: e.hostv.update(load1=12.0), "load"),
                                     ("psi", lambda e: e.hostv.update(psi_io=90.0), "io-psi"), ("freeze", lambda e: setattr(e, "frz", "kordoc-update-work"), "kordoc-update-work"),
                                     ("quiet", lambda e: setattr(e, "min", 57), "quiet-minute")]:
            e, c = mk(); setter(e); e.q["be_heavy"] = 3; run_ticks(e, c, 20); self.assertEqual(e.started(), [], name); self.assertTrue(any(reason in l for l in e.logs), name)
    def test_image_mismatch_blocks(self):
        e, c = mk(); e.run["kordoc-g1"] = "kordoc:4.26.28-api1.15.0-20261220r1"; e.q["be_heavy"] = 3; run_ticks(e, c, 20); self.assertEqual(e.started(), []); self.assertTrue(any("image-mismatch" in l for l in e.logs))
    def test_embedding_cap_drains_extras_then_recovers(self):
        e, c = mk(); e.run.update({"kordoc-h2": IMG, "kordoc-h3": IMG}); e.sv["h2"]["status"] = e.sv["h3"]["status"] = "UP"; e.up_at.update({"kordoc-h2": e.t - 99, "kordoc-h3": e.t - 99}); e.rss.update({"kordoc-h2": 1700, "kordoc-h3": 1600, "kordoc-h1": 800})
        e.embed = "delta-window"; run_ticks(e, c, 6); self.assertEqual(sorted(e.stopped()), ["kordoc-h2", "kordoc-h3"]); self.assertIn("kordoc-h1", e.run)
        e.q["be_heavy"] = 2; run_ticks(e, c, 30); self.assertEqual(e.started(), [])                       # 임베딩 중엔 다시 안 켠다
        e.embed = None; run_ticks(e, c, 30); self.assertTrue(e.started())                                  # 끝나면 부하에 맞춰 켠다
    def test_reconcile_after_lb_restart(self):
        e, c = mk()
        for sv in ("g2", "g3", "h2", "h3"): e.sv[sv]["status"] = "UP"                                       # LB 재시작 직후: 전부 UP
        run_ticks(e, c, 2); self.assertEqual({x[1] for x in e.calls if x[0] == "admin" and x[2] == "drain"}, {"g2", "g3", "h2", "h3"}); self.assertEqual(e.sv["h1"]["status"], "UP")
    def test_total_max(self):
        e, c = mk(total_max=3); e.q["be_heavy"] = 3; e.q["be_general"] = 3; run_ticks(e, c, 40); self.assertEqual(len(e.started()), 1)
    def test_rotation_recycles_heavy_memory(self):
        e, c = mk(); e.rss["kordoc-h1"] = 1800; e.busy = None; run_ticks(e, c, 70)
        self.assertEqual(e.started(), ["kordoc-h2"]); run_ticks(e, c, 10); self.assertIn("kordoc-h1", e.stopped()); self.assertIn("kordoc-h2", e.run); self.assertNotIn("kordoc-h1", e.run)
    def test_no_rotation_right_after_controller_start(self):
        e, c = mk(); e.rss["kordoc-h1"] = 1800; run_ticks(e, c, 30); self.assertEqual(e.started(), [])        # recycle_sec(60) 전에는 교대 안 함
        run_ticks(e, c, 45); self.assertEqual(e.started(), ["kordoc-h2"])
    def test_no_rotation_when_small(self):
        e, c = mk(); e.rss["kordoc-h1"] = 300; run_ticks(e, c, 120); self.assertEqual(e.started(), [])
    def test_defaults_have_no_time_rules(self):
        d = pool.load_cfg("/nonexistent"); self.assertEqual(d["quiet_minutes"], []); self.assertEqual(d["embed_windows"], [])
        e, c = mk(quiet_minutes=[]); e.min = 58; e.q["be_heavy"] = 3; run_ticks(e, c, 20); self.assertTrue(e.started())   # 쉬는 분이 없으면 정각 직전에도 켠다
    def test_quiet_minute_defers_stop(self):
        e, c = mk(); e.run["kordoc-h2"] = IMG; e.sv["h2"]["status"] = "UP"; e.up_at["kordoc-h2"] = e.t - 99; run_ticks(e, c, 30); n = len(e.stopped()); self.assertEqual(n, 1)
        e2, c2 = mk(); e2.min = 58; e2.run["kordoc-h2"] = IMG; e2.sv["h2"]["status"] = "UP"; e2.up_at["kordoc-h2"] = e2.t - 99; run_ticks(e2, c2, 30); self.assertEqual(e2.stopped(), [])
    def test_health_json_aggregates(self):
        e, c = mk(); e.sv["g1"]["scur"] = 2; e.sv["h1"]["scur"] = 1; e.q["be_heavy"] = 1; run_ticks(e, c, 2); h = e.health; self.assertEqual(h["ts"], int(e.t))      # 파일을 쓴 시각(LB 의 오래됨 판정용)
        self.assertEqual((h["activeJobs"], h["queuedJobs"], h["concurrency"], h["kordoc"], h["api"]), (3, 1, 4, "4.26.29", "1.15.0")); self.assertTrue(h["ok"] and h["status"] == "ok")

class TMin(unittest.TestCase):
    def test_min_two_fills_without_queue_even_when_load_is_high(self):
        e, c = mk(); c.c["pools"]["general"]["min"] = 2; e.hostv["load1"] = 12.0                      # 호스트 load 가 높아도 최소 개수는 채운다
        run_ticks(e, c, 8); self.assertEqual(e.started(), ["kordoc-g2"]); self.assertEqual(e.sv["g2"]["status"], "UP")
        run_ticks(e, c, 60); self.assertEqual(e.stopped(), [])                                           # 최소 아래로는 끄지 않는다
    def test_min_blocked_by_low_memory(self):
        e, c = mk(); c.c["pools"]["heavy"]["min"] = 2; e.hostv["mem_avail_mb"] = 3000; run_ticks(e, c, 12); self.assertEqual(e.started(), [])
    def test_embed_rate_releases_only_after_quiet_period(self):
        e, c = mk(embed_release_sec=420); c.c["pools"]["heavy"]["min"] = 1; e.run["kordoc-h2"] = IMG; e.sv["h2"]["status"] = "UP"; e.up_at["kordoc-h2"] = e.t - 99
        e.embed = "embed-rate"; run_ticks(e, c, 6); self.assertEqual(len(e.stopped()), 1)          # 켜지면 상한 1: 2대째를 내린다(어느 쪽이든 한 대)
        e.embed = None; run_ticks(e, c, 60); self.assertEqual(e.started(), [])                           # 호출률이 내려가도 7분 전에는 풀지 않는다(켜기 금지 유지)
        e.q["be_heavy"] = 3; run_ticks(e, c, 60); self.assertEqual(e.started(), [])
        run_ticks(e, c, 400); self.assertTrue(e.started())                                                # 7분 지나면 풀려 부하에 맞춰 켠다
        self.assertTrue(any("임베딩 상한 해제" in l for l in e.logs)); self.assertTrue(any("임베딩 상한 켬" in l for l in e.logs))
    def test_embed_rate_return_resets_release_timer(self):
        e, c = mk(embed_release_sec=420); e.embed = "embed-rate"; run_ticks(e, c, 3); e.embed = None; run_ticks(e, c, 300)
        e.embed = "embed-rate"; run_ticks(e, c, 3); e.embed = None; run_ticks(e, c, 300); e.q["be_heavy"] = 3; run_ticks(e, c, 60)
        self.assertEqual(e.started(), [])                                                                 # 중간에 다시 몰렸으니 타이머가 처음부터 — 아직 풀리지 않았다
        run_ticks(e, c, 200); e.q["be_heavy"] = 3; run_ticks(e, c, 60); self.assertTrue(e.started())
    def test_no_embed_state_when_never_busy(self):
        e, c = mk(embed_release_sec=420); e.q["be_heavy"] = 3; run_ticks(e, c, 20); self.assertTrue(e.started()); self.assertFalse(any("임베딩 상한" in l for l in e.logs))
    def test_min_kept_above_embedding_cap(self):
        e, c = mk(); c.c["pools"]["heavy"]["min"] = 2; e.embed = "delta-window"; run_ticks(e, c, 20); self.assertEqual(e.started(), ["kordoc-h2"]); run_ticks(e, c, 20); self.assertEqual(e.stopped(), [])

class TFreeze(unittest.TestCase):
    def test_old_update_work_dirs_do_not_freeze_but_recent_do(self):
        import tempfile, time
        d = tempfile.mkdtemp(); os.makedirs(d + "/work/4.26.13"); cfg = pool.load_cfg("/nonexistent")
        cfg.update(freeze_paths=[], update_work_glob=d + "/work/*", maint_lock=d + "/lock")
        old = time.time() - 3 * 86400; os.utime(d + "/work/4.26.13", (old, old))
        e = pool.Env(cfg, dry=True); self.assertIsNone(e.freeze())                      # 옛 폴더만 있으면 통과
        os.makedirs(d + "/work/4.26.30"); self.assertEqual(e.freeze(), "kordoc-update-work")   # 방금 만든 폴더 = 교체 진행 중
        os.makedirs(d + "/f"); cfg["freeze_paths"] = [d + "/f"]; self.assertEqual(e.freeze(), "freeze-file")

if __name__ == "__main__": unittest.main(verbosity=2)
