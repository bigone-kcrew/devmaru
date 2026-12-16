#!/usr/bin/env python3
"""admin_pam.py 시험(T2) — 가짜 libpam 주입. 실행: python3 -I kit/tests/admin_pam_test.py
실제 libpam 인증은 하지 않는다(실제 검사는 VM 시험 T18). 호스트에 libpam 이 있는지만 확인해 출력한다."""
import sys; sys.dont_write_bytecode = True
import contextlib, ctypes, ctypes.util, importlib.util, io, logging, os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
MOD = os.path.join(os.path.dirname(os.path.dirname(HERE)), "kit/tree/host/libexec/@@PFX@@-admin/admin_pam.py")
spec = importlib.util.spec_from_file_location("admin_pam", MOD); M = importlib.util.module_from_spec(spec); spec.loader.exec_module(M)
P = F = 0
HOST_PAM = ctypes.util.find_library("pam")   # 확인만 한다
def chk(name, cond):
    global P, F
    if cond: P += 1
    else: F += 1; print("실패:", name)

SECRET = "Zq9-unique-pw-marker"
_real = ctypes.CDLL(ctypes.util.find_library("c"), use_errno=True)
_real.calloc.restype = ctypes.c_void_p; _real.calloc.argtypes = [ctypes.c_size_t, ctypes.c_size_t]
_real.strdup.restype = ctypes.c_void_p; _real.strdup.argtypes = [ctypes.c_char_p]
_real.free.restype = None; _real.free.argtypes = [ctypes.c_void_p]

class FakeLibc:   # 실제 libc 를 감싸 할당·해제를 센다
    def __init__(self): self.live = set(); self.allocs = 0; self.frees = 0; self.fail_strdup = False; self.fail_calloc = False
    def calloc(self, n, sz):
        if self.fail_calloc: return None
        p = _real.calloc(n, sz); self.live.add(p); self.allocs += 1; return p
    def strdup(self, b):
        if self.fail_strdup: return None
        p = _real.strdup(b); self.live.add(p); self.allocs += 1; return p
    def free(self, p):
        if p: self.live.discard(p); self.frees += 1; _real.free(p)

class FakePam:
    """PAM 역할: 대화 콜백을 메시지 유형별로 부르고, 응답은 PAM 처럼 free() 로 해제한다."""
    def __init__(self, libc, styles=(M.PAM_PROMPT_ECHO_OFF,), start=0, auth="ok", acct=0, raise_in=None):
        self.libc, self.styles, self.start, self.auth, self.acct, self.raise_in = libc, styles, start, auth, acct, raise_in
        self.calls = []; self.got = []; self.service = self.user = None; self.conv_rc = None
    def pam_start(self, service, user, conv_ref, handle_ref):
        self.calls.append("start"); self.service, self.user = service, user; self.pc = conv_ref._obj
        return self.start
    def pam_authenticate(self, handle, flags):
        self.calls.append("auth")
        if self.raise_in == "auth": raise RuntimeError("fake boom")
        n = len(self.styles); msgs = (ctypes.POINTER(M._Msg) * n)(); keep = []
        for i, st in enumerate(self.styles): m = M._Msg(st, b"Password: "); keep.append(m); msgs[i] = ctypes.pointer(m)
        out = ctypes.POINTER(M._Resp)()
        self.conv_rc = self.pc.conv(n, msgs, ctypes.byref(out), None)
        if self.conv_rc == 0:
            for i in range(n):
                r = out[i]; self.got.append(ctypes.string_at(r.resp).decode() if r.resp else None)
                self.libc.free(r.resp)
            self.libc.free(ctypes.cast(out, ctypes.c_void_p).value)
        if self.auth == "ok" and self.conv_rc == 0 and SECRET in self.got: return 0
        return 7 if self.auth != "ok" or self.conv_rc != 0 else 7   # PAM_AUTH_ERR
    def pam_acct_mgmt(self, handle, flags): self.calls.append("acct"); return self.acct
    def pam_end(self, handle, status): self.calls.append("end"); return 0

def run(user="alice", pw=SECRET, svc="tst-admin", **kw):
    libc = FakeLibc(); fp = FakePam(libc, **kw)
    err, logs = io.StringIO(), io.StringIO(); h = logging.StreamHandler(logs); logging.getLogger().addHandler(h)
    try:
        with contextlib.redirect_stderr(err), contextlib.redirect_stdout(io.StringIO()): r = M.authenticate(user, pw, svc, _lib=(fp, libc))
    finally: logging.getLogger().removeHandler(h)
    return r, fp, libc, err.getvalue() + logs.getvalue()

r, fp, libc, out = run(); chk("① 성공 → True·호출 순서 start,auth,acct,end", r is True and fp.calls == ["start", "auth", "acct", "end"])
chk("① 서비스·사용자 이름이 PAM 에 그대로 전달", fp.service == b"tst-admin" and fp.user == b"alice")
chk("① 응답 메모리를 PAM 이 해제(할당 2 = 해제 2, 남은 것 없음)", libc.allocs == 2 and libc.frees == 2 and not libc.live)
r, fp, libc, out = run(auth="bad"); chk("② 비밀번호 틀림 → False·acct 호출 안 함·end 호출", r is False and fp.calls == ["start", "auth", "end"])
r, fp, libc, out = run(acct=13); chk("③ 계정 만료(acct_mgmt 실패) → False·end 호출", r is False and fp.calls == ["start", "auth", "acct", "end"])
r, fp, libc, out = run(start=4); chk("④ pam_start 실패 → False·end 호출 안 함(핸들 없음)", r is False and fp.calls == ["start"])
styles = (M.PAM_TEXT_INFO, M.PAM_PROMPT_ECHO_ON, M.PAM_PROMPT_ECHO_OFF, M.PAM_ERROR_MSG, M.PAM_PROMPT_ECHO_OFF)
r, fp, libc, out = run(styles=styles)
chk("⑤ ECHO_OFF 에서만 비밀번호 제공(그 밖은 빈 응답)", fp.got == [None, None, SECRET, None, SECRET] and r is True and not libc.live)
r, fp, libc, out = run(styles=(M.PAM_PROMPT_ECHO_ON,)); chk("⑤ ECHO_ON 만 오면 비밀번호를 주지 않아 인증 실패", fp.got == [None] and r is False)
r, fp, libc, out = run(raise_in="auth"); chk("⑥ pam 호출이 예외를 내도 False·예외가 밖으로 안 나감·end 호출", r is False and fp.calls == ["start", "auth", "end"])
for kw in ({}, {"auth": "bad"}, {"raise_in": "auth"}, {"acct": 13}): chk("⑥ 비밀번호가 stderr·로그에 없음 %s" % kw, SECRET not in run(**kw)[3])
chk("⑥ PamError·repr 에 비밀번호 없음", SECRET not in repr(M.PamError("libpam 을 찾을 수 없습니다")))
for u in ("", "Alice", "al ice", "alice\n", "al\x00ce", "a" * 33, "ａlice", "al/ce", None, 5): 
    r, fp, _, _ = run(user=u); chk("⑦ 잘못된 user 거부 %r (PAM 호출 0회)" % (u,), r is False and fp.calls == [])
for s in ("", "Tst", "tst_admin", "tst admin", "tst-admin\n", "x" * 41, "../x", None): 
    r, fp, _, _ = run(svc=s); chk("⑦ 잘못된 service 거부 %r" % (s,), r is False and fp.calls == [])
for p in ("", "a\x00b", "x" * 1025, None, b"bytes"): 
    r, fp, _, _ = run(pw=p); chk("⑦ 잘못된 비밀번호 입력 거부 %r (PAM 호출 0회)" % (str(p)[:10],), r is False and fp.calls == [])
for kw in ({}, {"auth": "bad"}, {"acct": 13}, {"raise_in": "auth"}): chk("⑧ pam_end 가 정확히 1번 %s" % kw, run(**kw)[1].calls.count("end") == 1)
libc = FakeLibc(); libc.fail_strdup = True; fp = FakePam(libc)
chk("메모리 부족(strdup 실패) → conv 오류·False·누수 없음", M.authenticate("alice", SECRET, "tst-admin", _lib=(fp, libc)) is False and fp.conv_rc == M.PAM_CONV_ERR and not libc.live)
libc = FakeLibc(); libc.fail_calloc = True; fp = FakePam(libc)
chk("calloc 실패 → conv 오류·False", M.authenticate("alice", SECRET, "tst-admin", _lib=(fp, libc)) is False and fp.conv_rc == M.PAM_CONV_ERR)
chk("libpam 이 없으면(로드 실패) False", (lambda: (setattr(M, "_libs", None), setattr(M.ctypes.util, "find_library", lambda n: None), M.authenticate("alice", SECRET, "tst-admin"))[-1])() is False)

print("정보: 이 호스트의 libpam = %s (실제 인증은 시도하지 않음 — T18 VM 시험 몫)" % HOST_PAM)
print("통과 %d · 실패 %d" % (P, F)); sys.exit(1 if F else 0)
