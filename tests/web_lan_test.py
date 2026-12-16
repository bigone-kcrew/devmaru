#!/usr/bin/env python3
"""웹 설치 화면 «같은 내부망 접속(--lan)» 시험. 실행: python3 -I kit/tests/web_lan_test.py  (표준 라이브러리만, /tmp 아래만 쓴다, 127.0.0.1 에서만 연결)
가짜 ip·ufw·qrencode(PATH 앞에 둔 스텁)만 쓴다 — 실제 ufw·실제 qrencode 렌더링·실제 모바일 접속은 시험하지 않는다."""
import sys; sys.dont_write_bytecode = True
import http.client, importlib.machinery, importlib.util, ipaddress, os, re, signal, socket, subprocess, tempfile, time, types

HERE = os.path.dirname(os.path.abspath(__file__)); INSTALL = os.path.join(os.path.dirname(HERE), "bin", "devmaru-install")
P = F = 0
def chk(name, cond):
    global P, F
    if cond: P += 1
    else: F += 1; print("실패:", name)

TMP = tempfile.mkdtemp(prefix="tst-lan-"); BIN = os.path.join(TMP, "bin"); os.makedirs(BIN)
UFWLOG, QRIN, QRARG = (os.path.join(TMP, x) for x in ("ufw.log", "qr.stdin", "qr.argv"))
def stub(name, body): p = os.path.join(BIN, name); open(p, "w").write("#!/bin/sh\n" + body + "\n"); os.chmod(p, 0o755)
def setip(lines): stub("ip", "cat <<'EOF2'\n" + "\n".join(lines) + "\nEOF2")
IPS = ["1: lo    inet 127.0.0.1/8 scope host lo", "2: eth0    inet 192.168.0.5/24 brd x scope global eth0", "3: docker0    inet 172.17.0.1/16 scope global docker0",
       "4: br-abc    inet 172.18.0.1/16 scope global br-abc", "5: veth1    inet 10.5.5.5/24 scope global veth1", "6: wg0    inet 100.64.1.2/32 scope global wg0", "7: eth1    inet 203.0.113.9/24 scope global eth1", "8: eth2    inet 10.1.2.3/16 scope global eth2"]
setip(IPS)
def ufw(state="active", rules=""): stub("ufw", f'echo "$*" >> {UFWLOG}\n[ "$1" = status ] && {{ echo "Status: {state}"; printf "%s\\n" "{rules}"; }}\nexit 0')
ufw()
stub("qrencode", f'echo "$*" >> {QRARG}\ncat > {QRIN}')
os.environ["PATH"] = BIN + ":" + os.environ["PATH"]

l = importlib.machinery.SourceFileLoader("di", INSTALL); sp = importlib.util.spec_from_loader("di", l); m = importlib.util.module_from_spec(sp); l.exec_module(m)
A = lambda **k: types.SimpleNamespace(**dict(dict(lan=False, tunnel=False, bind=None, port=8765), **k))

# ── ① 사설 IP 후보 ──
r = m.private_ifaces()
chk("① 후보: 192.168.0.5/24 · 10.1.2.3/16 만(루프백·docker0·br-*·veth·CGNAT·공인 제외)", [(ip, str(n)) for ip, n in r] == [("192.168.0.5", "192.168.0.0/24"), ("10.1.2.3", "10.1.0.0/16")])
setip(["1: lo    inet 127.0.0.1/8 scope host lo", "2: eth0    inet 203.0.113.9/24 scope global eth0"]); chk("① 공인 IP 만 있으면 후보 없음", m.private_ifaces() == [])
setip(IPS)

# ── ② 선택 로직 ──
TTYF = os.path.join(TMP, "tty"); open(TTYF, "w").close()
ans = []; m.tty_ask = lambda prompt, default: None if not os.path.exists(m.TTY) else (ans.pop(0) if ans else default)
def ch(a, answers=(), tty=True):
    ans[:] = list(answers); m.TTY = TTYF if tty else os.path.join(TMP, "none")
    try: return m.choose_access(a)
    except SystemExit as e: return ("exit", str(e.code))
LAN1 = ("192.168.0.5", ipaddress.ip_network("192.168.0.0/24"))
chk("② 터미널 없음·플래그 없음 → loopback(질문 없이 내부망을 열지 않음)", ch(A(), tty=False) == ("127.0.0.1", None))
chk("② 터미널에서 Enter(기본) → 내부망·사설 IP 여럿이면 번호 질문(기본 1번 → 192.168.0.5)", ch(A(), []) == LAN1)
chk("② 터미널에서 2 → loopback(SSH 터널)", ch(A(), ["2"]) == ("127.0.0.1", None))
chk("② 내부망 + 번호 2 → 10.1.2.3, 서브넷 10.1.0.0/16", ch(A(), ["1", "2"]) == ("10.1.2.3", ipaddress.ip_network("10.1.0.0/16")))
setip(IPS[:2] + ["3: docker0    inet 172.17.0.1/16 scope global docker0"]); chk("② 후보가 하나면 번호 질문 없이 그 IP", ch(A(), ["1"]) == LAN1)
chk("② --lan(비대화형·후보 하나) → 그 IP", ch(A(lan=True), tty=False) == LAN1)
chk("② --tunnel·--bind 127.0.0.1 → 질문 없이 loopback(터미널이 있어도)", ch(A(tunnel=True), []) == ("127.0.0.1", None) and ch(A(bind="127.0.0.1"), []) == ("127.0.0.1", None))
chk("② --lan 과 --tunnel 동시 → 종료", ch(A(lan=True, tunnel=True), tty=False)[0] == "exit")
setip(IPS); chk("② --lan 인데 후보가 여럿이고 터미널 없음 → 종료(--bind 로 지정하라)", ch(A(lan=True), tty=False)[0] == "exit" and "--bind" in ch(A(lan=True), tty=False)[1])
chk("② --lan --bind 10.1.2.3 → 그 IP", ch(A(lan=True, bind="10.1.2.3"), tty=False)[0] == "10.1.2.3")
chk("② --bind 만 사설 IP 로 줘도 내부망 모드", ch(A(bind="192.168.0.5"), tty=False)[1] == ipaddress.ip_network("192.168.0.0/24"))
x = ch(A(bind="0.0.0.0"), tty=False); chk("② --bind 0.0.0.0 거부", x[0] == "exit" and "0.0.0.0" in x[1])
chk("② --bind 가 이 서버의 사설 IP 가 아니면 거부(공인·남의 주소)", ch(A(bind="203.0.113.9"), tty=False)[0] == "exit" and ch(A(bind="192.168.9.9"), tty=False)[0] == "exit")
setip(["1: lo    inet 127.0.0.1/8 scope host lo", "2: eth0    inet 203.0.113.9/24 scope global eth0"])
x = ch(A(lan=True), tty=False); chk("② 공인 IP 만 있는 서버: --lan 거부(사유 설명)", x[0] == "exit" and "공인 IP" in x[1])
chk("② 공인 전용 서버는 질문하지 않고 loopback(사유만 출력)", ch(A(), ["1"]) == ("127.0.0.1", None))
setip(IPS)
m.tty_ask = importlib.machinery.SourceFileLoader("di2", INSTALL).load_module().tty_ask; m.TTY = os.path.join(TMP, "none")
chk("② tty_ask: 터미널(/dev/tty)이 없으면 None", m.tty_ask("x", "1") is None)

# ── ③ 서버: 서브넷 검사·토큰·ufw·QR·종료 경로 ──
DRV = os.path.join(TMP, "drv.py")
open(DRV, "w").write(f'''import importlib.machinery, importlib.util, ipaddress, sys, types
l = importlib.machinery.SourceFileLoader("di", {INSTALL!r}); sp = importlib.util.spec_from_loader("di", l); m = importlib.util.module_from_spec(sp); l.exec_module(m)
m.TTY = "/nonexistent"; port, net, mode = int(sys.argv[1]), sys.argv[2], sys.argv[3]
if mode == "boom": m.show_qr = lambda url: (_ for _ in ()).throw(RuntimeError("boom"))
m.web_serve("127.0.0.1", port, types.SimpleNamespace(skip_golden=False, skip_dns=True), ipaddress.ip_network(net))
''')
def free_port():
    with socket.socket() as s: s.bind(("127.0.0.1", 0)); return s.getsockname()[1]
def start(net, mode="ok"):
    for f in (UFWLOG, QRIN, QRARG):
        if os.path.exists(f): os.remove(f)
    port = free_port(); out = open(os.path.join(TMP, "out"), "w")
    p = subprocess.Popen([sys.executable, "-I", DRV, str(port), net, mode], stdout=out, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL)
    for _ in range(100):
        try: socket.create_connection(("127.0.0.1", port), 1).close(); break
        except OSError: time.sleep(0.05)
    time.sleep(0.2); return p, port
def get(port, path, cookie=None):
    c = http.client.HTTPConnection("127.0.0.1", port, timeout=5); c.request("GET", path, headers={"Cookie": cookie} if cookie else {}); r = c.getresponse(); b = r.read(); c.close(); return r.status, b
def token_of(): return re.search(r"\?t=([0-9a-f]{32})", open(os.path.join(TMP, "out")).read())[1]
def stop(p, sig=signal.SIGINT):
    p.send_signal(sig)
    try: p.wait(10)
    except subprocess.TimeoutExpired: p.kill()
    return p.returncode
def ulog(): return open(UFWLOG).read() if os.path.exists(UFWLOG) else ""

ufw("active"); p, port = start("127.0.0.0/8"); t = token_of(); out = open(os.path.join(TMP, "out")).read()
chk("③ 같은 서브넷 + 토큰 → 200", get(port, f"/?t={t}")[0] == 200)
chk("③ 같은 서브넷이라도 토큰 없음·틀림 → 403", get(port, "/")[0] == 403 and get(port, "/?t=" + "0" * 32)[0] == 403 and get(port, "/api/init")[0] == 403)
chk("③ 쿠키 토큰이 있으면 API 허용(기존 동작 유지)", get(port, "/api/init", f"devmarutok={t}")[0] == 200)
chk("③ 출력: 서버 IP·내부망·HTTP 경고·주소(토큰)", "서버 IP: 127.0.0.1 · 내부망: 127.0.0.0/8" in out and "HTTP" in out and f"http://127.0.0.1:{port}/?t={t}" in out)
chk("③ ufw: 서브넷→포트 TCP 임시 허용을 추가", f"allow from 127.0.0.0/8 to any port {port} proto tcp" in ulog() and "delete" not in ulog())
chk("③ QR: qrencode 에 주소를 표준입력으로 전달(인자에는 토큰 없음)", t in open(QRIN).read() and t not in open(QRARG).read() and "-t ANSIUTF8" in open(QRARG).read())
rc = stop(p); chk("③ Ctrl+C(SIGINT) 종료 → ufw 규칙 제거", f"delete allow from 127.0.0.0/8 to any port {port} proto tcp" in ulog() and "제거했습니다" in open(os.path.join(TMP, "out")).read())
p, port = start("127.0.0.0/8"); stop(p, signal.SIGTERM); chk("③ SIGTERM 종료 → ufw 규칙 제거", "delete allow" in ulog())
p, port = start("127.0.0.0/8"); stop(p, signal.SIGHUP); chk("③ SIGHUP(터미널 닫힘) 종료 → ufw 규칙 제거", "delete allow" in ulog())
p, port = start("127.0.0.0/8", "boom") if False else (None, None)
f = free_port(); out = open(os.path.join(TMP, "out"), "w")
for fn in (UFWLOG, QRIN, QRARG):
    if os.path.exists(fn): os.remove(fn)
rc = subprocess.run([sys.executable, "-I", DRV, str(f), "127.0.0.0/8", "boom"], stdout=out, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL, timeout=20).returncode
chk("③ 예외로 죽어도(QR 단계 예외) ufw 규칙 제거·종료 코드 ≠ 0", rc != 0 and f"allow from 127.0.0.0/8 to any port {f} proto tcp" in ulog() and "delete allow" in ulog())
ufw("active", "{PORT}/tcp ALLOW 127.0.0.0/8")
f = free_port(); ufw("active", f"{f}/tcp                     ALLOW       127.0.0.0/8")
os.remove(UFWLOG) if os.path.exists(UFWLOG) else None
def start_port(net, port):
    out = open(os.path.join(TMP, "out"), "w"); p = subprocess.Popen([sys.executable, "-I", DRV, str(port), net, "ok"], stdout=out, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL)
    for _ in range(100):
        try: socket.create_connection(("127.0.0.1", port), 1).close(); break
        except OSError: time.sleep(0.05)
    return p
p = start_port("127.0.0.0/8", f); time.sleep(0.2); stop(p)
chk("③ 같은 규칙이 이미 있으면 추가도 제거도 하지 않는다", "allow from" not in ulog() and "delete" not in ulog())
ufw("inactive"); p, port = start("127.0.0.0/8"); stop(p); chk("③ ufw 꺼짐 → 규칙을 건드리지 않음(allow·delete 없음)", "allow" not in ulog() and "delete" not in ulog())
os.remove(os.path.join(BIN, "ufw")); p, port = start("127.0.0.0/8"); chk("③ ufw 없음 → 문제없이 동작", get(port, "/?t=" + token_of())[0] == 200); stop(p)
ufw("active"); p, port = start("10.9.9.0/24"); t = token_of()
chk("③ 서브넷 밖 클라이언트는 토큰이 맞아도 403(페이지·API·글꼴 모두)", get(port, f"/?t={t}")[0] == 403 and get(port, "/api/init", f"devmarutok={t}")[0] == 403 and get(port, "/static/pretendard.woff2")[0] == 403)
stop(p)
os.remove(os.path.join(BIN, "qrencode")); p, port = start("127.0.0.0/8"); t = token_of(); out = open(os.path.join(TMP, "out")).read()
chk("③ qrencode 없음(터미널 없음) → 주소 글자만 출력·서버는 정상", f"주소: http://127.0.0.1:{port}/?t={t}" in out and get(port, f"/?t={t}")[0] == 200); stop(p)

# ── ④ 기본(loopback) 경로는 그대로 ──
src = open(INSTALL, encoding="utf-8").read()
chk("④ 소스에 0.0.0.0 바인드·shell=True 없음·--lan 인자 있음", 'ThreadingHTTPServer(("0.0.0.0"' not in src and "shell=True" not in src and '"--lan"' in src)
import shutil; shutil.rmtree(TMP, ignore_errors=True)
print("통과 %d · 실패 %d" % (P, F)); sys.exit(1 if F else 0)
