#!/usr/bin/env python3
"""admin_common.py 시험(T1). 실행: python3 -I kit/tests/admin_common_test.py  (단독 실행, 운영 경로 미사용)"""
import sys; sys.dont_write_bytecode = True
import importlib.util, json, os, stat, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
MOD = os.path.join(os.path.dirname(os.path.dirname(HERE)), "kit/tree/host/libexec/@@PFX@@-admin/admin_common.py")
spec = importlib.util.spec_from_file_location("admin_common", MOD); C = importlib.util.module_from_spec(spec); spec.loader.exec_module(C)
P = F = 0
def chk(name, cond):
    global P, F
    if cond: P += 1
    else: F += 1; print("실패:", name)
def raises(f, *a, **k):
    try: f(*a, **k)
    except Exception: return True
    return False
T = tempfile.mkdtemp(prefix="admin-common-test-")

# ── 정규식 ──
for s in ("alice", "a1", "bob99", "a" * 32): chk("웹 ID 허용 " + s, C.valid_web_id(s))
for s in ("a", "a" * 33, "Alice", "1abc", "a_b", "a-b", "alice\n", "\nalice", "al\x00ce", "alice ", "ａlice", "al１ce", "alicé", "", None): chk("웹 ID 거부 %r" % (s,), not C.valid_web_id(s))
for s in ("a_b", "a-b", "bob-2"): chk("일반 ID 허용 " + s, C.valid_user_id(s))
for s in ("A_b", "a b", "a-b\n", "a\x00", "_ab", "a" * 33): chk("일반 ID 거부 %r" % s, not C.valid_user_id(s))
for s in ("a@example.org", "a.b+c@mail.example.org"): chk("이메일 허용 " + s, C.valid_email(s))
for s in ("a@b", "a@example.org\n", "a b@example.org", "(a)@example.org", '"a"@example.org', "é@example.org", "a@example.org\x00", "a@ex_ample.org", "@example.org", "x" * 65 + "@example.org"): chk("이메일 거부 %r" % s, not C.valid_email(s))
rp = os.path.join(T, "reserved"); open(rp, "w").write("# 주석\nadmin\n\nFiles  # 뒤 주석\nportal\n")
R = C.load_reserved(rp)
chk("예약 목록 로드(주석·빈 줄·소문자화)", R == frozenset({"admin", "files", "portal"}) and isinstance(R, frozenset))
chk("예약 판정", C.is_reserved("admin", R, "hubx") and C.is_reserved("hubx", R, "hubx") and C.is_reserved("HUBX", R, "hubx") and not C.is_reserved("alice", R, "hubx"))
chk("예약 파일 없으면 예외", raises(C.load_reserved, os.path.join(T, "none")))

# ── TOTP: RFC 6238 부록 B (SHA1). 비밀 ASCII "12345678901234567890". 부록 B 는 8자리(예 t=59 → 94287082)이고,
#   TOTP 는 31비트 값을 10^digits 로 나눈 나머지이므로 6자리 = 8자리 값의 «마지막 6자리»(94287082 → 287082).
SEC = __import__("base64").b32encode(b"12345678901234567890").decode()
for t, eight in ((59, "94287082"), (1111111109, "07081804"), (1111111111, "14050471"), (1234567890, "89005924"), (2000000000, "69279037"), (20000000000, "65353130")):
    chk("RFC 6238 벡터 t=%d" % t, C.totp_code(SEC, t) == eight[-6:])
now = 1111111109; st = now // 30
ok, u = C.totp_verify(SEC, C.totp_code(SEC, now), now, 0); chk("현재 단계 허용", ok and u == st)
for d, want in ((-1, True), (1, True), (-2, False), (2, False)):
    ok, u = C.totp_verify(SEC, C.totp_code(SEC, now + d * 30), now, 0); chk("단계 오차 %+d → %s" % (d, want), ok is want and (u == st + d if want else u == 0))
ok, u = C.totp_verify(SEC, C.totp_code(SEC, now), now, st); chk("같은 단계 재사용 거부", not ok and u == st)
ok, u = C.totp_verify(SEC, C.totp_code(SEC, now - 30), now, st); chk("이전 단계 거부(last_used 이하)", not ok)
ok, u = C.totp_verify(SEC, C.totp_code(SEC, now + 30), now, st); chk("이후 단계는 허용·단계 번호 반환", ok and u == st + 1)
good = C.totp_code(SEC, now)
for bad in (good + "\n", "\n" + good, good[:5], good + "0", " " + good, "abcdef", "１２３４５６", "".join(chr(0x0660 + int(c)) for c in good), "", None, 123456, good.encode()):
    chk("잘못된 코드 거부 %r" % (bad,), C.totp_verify(SEC, bad, now, 0)[0] is False)
chk("잘못된 비밀은 실패 처리", C.totp_verify("!!!", good, now, 0) == (False, 0))
s1, s2 = C.new_secret(), C.new_secret()
chk("비밀 생성(base32 32자·20바이트·매번 다름)", s1 != s2 and len(s1) == 32 and len(__import__("base64").b32decode(s1)) == 20)
u = C.otpauth_uri("ABC234", "ad min@x", "My Brand&Co")
chk("otpauth URI 퍼센트 인코딩", u.startswith("otpauth://totp/My%20Brand%26Co:ad%20min%40x?secret=ABC234&issuer=My%20Brand%26Co") and " " not in u)

# ── 복구 코드 ──
codes = C.new_recovery_codes(10)
chk("복구 코드 10개·형식·중복 없음", len(codes) == 10 and len(set(codes)) == 10 and all(__import__("re").fullmatch(r"[a-z2-9]{4}-[a-z2-9]{4}-[a-z2-9]{4}", c) for c in codes) and not any(set(c) & set("ilo01") for c in codes))
hs = [C.hash_recovery(c, os.urandom(16)) for c in codes]
chk("해시에 원문 없음·솔트가 달라 해시도 다름", all(c.replace("-", "") not in h for c, h in zip(codes, hs)) and C.hash_recovery(codes[0], b"s" * 16) == C.hash_recovery(codes[0], b"s" * 16) and C.hash_recovery(codes[0], b"a" * 16) != C.hash_recovery(codes[0], b"b" * 16))
chk("복구 코드 인덱스 반환", C.verify_recovery(codes[3], hs) == 3 and C.verify_recovery(codes[3].upper().replace("-", " "), hs) == 3)
left = hs[:3] + hs[4:]
chk("폐기한 코드는 거부(호출 쪽이 항목을 지움)", C.verify_recovery(codes[3], left) is None and C.verify_recovery(codes[4], left) == 3)
for bad in ("", "abcd-efgh-ijkl", codes[0] + "x", codes[0][:-1], None, "zzzz-zzzz-zzzz"): chk("틀린 복구 코드 거부 %r" % (bad,), C.verify_recovery(bad, hs) is None)

# ── 비밀 파일 ──
pf = os.path.join(T, "totp.json")
C.dump_totp_file(pf, SEC, hs, 7)
chk("비밀 파일 0600", stat.S_IMODE(os.stat(pf).st_mode) == 0o600)
d = C.load_totp_file(pf); chk("비밀 파일 왕복", d["secret"] == SEC and d["recovery"] == hs and d["last_step"] == 7)
C.write_secret_file(pf, "새 값"); chk("덮어쓰기 뒤에도 0600·임시 파일 남지 않음", stat.S_IMODE(os.stat(pf).st_mode) == 0o600 and open(pf, encoding="utf-8").read() == "새 값" and os.listdir(T).count("totp.json") == 1 and not [f for f in os.listdir(T) if ".tmp." in f])
os.chmod(pf, 0o644); chk("권한이 넓은 기존 파일은 쓰기·읽기 거부", raises(C.write_secret_file, pf, "x") and raises(C.load_totp_file, pf)); os.chmod(pf, 0o600)
chk("소유자 불일치 거부", raises(C.write_secret_file, pf, "x", uid=os.geteuid() + 1))
ln = os.path.join(T, "link"); os.symlink(pf, ln); chk("심볼릭 링크 거부", raises(C.write_secret_file, ln, "x") and raises(C.load_totp_file, ln))
# 원자성: 쓰기 중 실패(디렉터리를 대상으로 replace)해도 임시 파일이 남지 않고 원본 보존
dd = os.path.join(T, "adir"); os.mkdir(dd)
chk("replace 실패 시 임시 파일 정리", raises(C.write_secret_file, dd, "x") and not [f for f in os.listdir(T) if ".tmp." in f])
open(os.path.join(T, "bad.json"), "w").write("{}"); os.chmod(os.path.join(T, "bad.json"), 0o600)
chk("형식이 틀린 TOTP 파일 거부", raises(C.load_totp_file, os.path.join(T, "bad.json")))

# ── 마스킹 표 (입력 → 기대 결과, 셸 mask-lib 의 규칙 1개씩) ──
tok = "a" * 36
TABLE = [
    ("개인키", "-----BEGIN RSA PRIV" + "ATE KEY-----MIIE abc", "[MASKED:private-key]"),
    ("URL 비밀번호", "postgres://user:fakepw@db:5432/x", "postgres://[MASKED]@db:5432/x"),
    ("gh 토큰", "t=ghp_" + tok, "t=[MASKED:token]"), ("github_pat", "github_pat_" + "B" * 40, "[MASKED:token]"),
    ("sk 토큰", "k sk-" + "b" * 30, "k [MASKED:token]"), ("sk 줄 처음", "sk-" + "b" * 30, "[MASKED:token]"),
    ("slack", "xo" + "xb-1234567890-abc", "[MASKED:token]"), ("AIza", "AIza" + "c" * 35, "[MASKED:token]"), ("AKIA", "AKIA" + "C" * 16, "[MASKED:token]"),
    ("JWT", "eyJ" + "d" * 12 + "." + "e" * 12 + "." + "f" * 8, "[MASKED:jwt]"),
    ("offer 링크", "https://app.example/#offer=" + "g" * 30, "https://app.example/#offer=[MASKED:link]"), ("pairing 링크", "pairing=" + "h" * 20, "pairing=[MASKED:link]"),
    ("40자 hex", "sha " + "a1" * 32, "sha [MASKED:hex]"),
    ("Bearer", "Authorization: Bearer abcdef1234567890xyz", "Authorization: [MASKED] [MASKED]"),   # 셸 sed 와 같은 결과(Bearer 규칙 뒤 AUTH 키 규칙이 «Bearer» 를 다시 덮음)
    ("Basic", "x Basic dXNlcjpwYXNz", "x Basic [MASKED]"),
    ("PASSWORD=", "POSTGRES_PASSWORD=hunter2-fake", "POSTGRES_PASSWORD=[MASKED]"),
    ("key: 따옴표", 'api_key: "fake-value-123"', "api_key: [MASKED]"), ("작은따옴표", "secret = 'a b c'", "secret = [MASKED]"),
    ("이메일", "mail alice@example.org ok", "mail [MASKED:email]@example.org ok"),
    ("일반 문장 유지", "member alice created, port 8080", "member alice created, port 8080"),
]
for name, src, want in TABLE:
    got = C.mask(src); chk("마스킹 %s: %r → %r (실제 %r)" % (name, src[:30], want, got), got == want)
chk("여러 줄은 줄별 처리·개행 유지", C.mask("a=1\nTOKEN=zzz\nb=2\n") == "a=1\nTOKEN=[MASKED]\nb=2\n")
big = "\n".join([f"gh{'p'}_{tok}", "sk-" + "b" * 30, "AKIA" + "C" * 16, "POSTGRES_PASSWORD=hunter2-fake", "url=postgres://user:fakepw@db/x", "sha " + "a1" * 32])
chk("마스킹 뒤 강한 패턴·가짜 비밀 0건(셸 selftest 와 같은 기준)", C.HIGH.search(big) and not C.HIGH.search(C.mask(big)) and not any(x in C.mask(big) for x in ("hunter2-fake", "fakepw")))

# ── 감사 기록 ──
ap = os.path.join(T, "audit.log")
C.audit_write(ap, {"event": "login_ok", "user": "alice", "ip": "10.0.0.1", "via": "lan", "op": "auth.login", "result": "ok", "rc": 0, "dur": 1.5,
                   "password": "pw-secret", "totp": "123456", "token": "tk", "cookie": "c", "recovery": "abcd", "output": "raw",
                   "args": {"id": "bob", "email": "bob@example.org", "password": "p"}})
L = open(ap).read().splitlines(); r = json.loads(L[0])
chk("감사: 한 줄 JSON·필수 필드(ts ISO·event·user·ip·op·result)", len(L) == 1 and r["event"] == "login_ok" and r["user"] == "alice" and r["op"] == "auth.login" and r["result"] == "ok" and __import__("re").fullmatch(r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ", r["ts"]))
chk("감사: 허용 목록 밖 키(password·totp·token·cookie·recovery·output) 버림", not any(k in r for k in ("password", "totp", "token", "cookie", "recovery", "output")) and "pw-secret" not in L[0] and "123456" not in L[0])
chk("감사: args 값은 마스킹(이메일)", r["args"]["id"] == "bob" and r["args"]["email"] == "[MASKED:email]@example.org")
C.audit_write(ap, {"event": "x\n{\"event\":\"forged\"}\r\x00\u2028y", "user": "a\nb", "reason": "z" * 1000, "args": {"k\ney": "v", "ok": "a\nb"}})
L = open(ap).read().splitlines(); chk("감사: 개행·제어문자 주입으로 줄이 늘지 않음", len(L) == 2 and json.loads(L[1])["event"].startswith("x "))
r = json.loads(L[1]); chk("감사: 문자열 길이 상한·잘못된 args 키 버림·값 개행 제거", len(r["reason"]) == 200 and "k\ney" not in r["args"] and r["args"]["ok"] == "a b")
chk("감사: 파일 권한 0600", stat.S_IMODE(os.stat(ap).st_mode) == 0o600)
many = {"event": "e", "args": {("k%d" % i): "v" * 200 for i in range(16)}, "reason": "r" * 200, "op": "o" * 200, "user": "u" * 200}
C.audit_write(ap, many); L = open(ap).read().splitlines(); chk("감사: 한 줄 길이 상한(4096) 이내", len(L) == 3 and all(len(x) < 4096 for x in L))
chk("감사: event 없으면 거부", raises(C.audit_write, ap, {"user": "a"}))
lnk = os.path.join(T, "alink"); os.symlink(ap, lnk); chk("감사: 심볼릭 링크 대상 거부(O_NOFOLLOW)", raises(C.audit_write, lnk, {"event": "e"}))
chk("감사: 마스킹 — 값에 토큰이 들어와도 기록되지 않음", "ghp_" not in (C.audit_write(ap, {"event": "e", "reason": "ghp_" + tok}) or open(ap).read()))

print("통과 %d · 실패 %d" % (P, F)); sys.exit(1 if F else 0)
