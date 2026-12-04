#!/usr/bin/env python3
# @@PFX@@-crawlguard-lib — 순수 함수 모음(문자열 생성·로그 판정·상태 계산). 파일·nft·caddy 를 건드리지 않는다. 표준 라이브러리만.
#   단독 실행: python3 @@PFX@@-crawlguard-lib.py replay [--days 7] [--tier 중간] [--log-dir /var/log/caddy]  — 과거 로그를 읽기 전용으로 재생(상태·nft·caddy 무변경, IP 는 마지막 옥텟을 가려 출력)
import collections, datetime, gzip, ipaddress, json, os, re, sys, urllib.parse

PFX = "@@PFX@@"
TABLE = f"{PFX}_crawlguard"
WWW_DIR = f"/var/lib/{PFX}/crawlguard/www"      # robots.txt 정적 파일 위치 — Caddy file_server 가 그대로 준다(본문을 Caddyfile 문자열에 넣지 않는다)

# ---------------- 설정 ----------------
DEFAULTS = {  # 키: (기본값, 형변환)
    "CG_MODE": ("monitor", str),
    "CG_CONN_MAX": (40, int), "CG_NEWCONN_RATE": ("20/second", str), "CG_NEWCONN_BURST": (60, int),
    "CG_REQ_PER_MIN": (300, int), "CG_REQ_PER_HOUR": (6000, int), "CG_BYTES_PER_HOUR": (1073741824, int),
    "CG_SCAN_UNIQUE_60S": (30, int), "CG_SCAN_PATH_HITS": (5, int),   # 스캐너 경로 «고유» 적중 수(60초) — 1~4회는 판정하지 않고(Caddy 403·로그만) 이 수 이상이면 scan
    "CG_BAN_STAGES": ("600,3600,21600,86400", str), "CG_OFFENSE_MEMORY": (604800, int),
    "CG_EXEMPT_USERS": ("", str), "CG_LEARN_TTL": (86400, int),   # 면제 계정: 설치 때 ADMIN_USER 하나(회원은 면제하지 않는다 — 회원 = 외부인일 수 있음)
    "CG_MIN_MONITOR_HOURS": (72, int),
    "CG_SCAN_ACTION": ("403", str),                       # enforce 때 스캐너 경로 응답: 403 | 404 (abort 는 로그에 status·UA 가 남지 않아 지원하지 않는다)
    "CG_PORTS": ("80 443", str),
    "CG_ROBOTS": (1, int),                                # 1: 모든 호스트의 /robots.txt 에 AI 학습 크롤러 Disallow 를 응답(앱·사이트가 직접 둔 robots.txt 보다 우선)
    "CG_NOINDEX_PATHS": ("/api /api/* /webhook/*", str),  # 색인 허용 앱(index-allow.list)에서도 noindex 를 계속 붙이는 경로
    "CG_BADBOT_UA": ("tlm-audit|l9scan|zgrab($|[^a-z])|censys|nuclei($|[^a-z])|masscan($|[^a-z])|wp-safe-scanner|cms-checker|palo.alto|odin($|[^a-z])", str),   # 앞 경계는 badbot_regex 가 모두에 붙인다(modinx 오탐 방지). 짧은 이름은 뒤 경계도 직접 적는다
    "CG_ACCESS_LOG": ("/var/log/caddy/access.log", str),
}
AI_BOTS = ["GPTBot", "ClaudeBot", "anthropic-ai", "CCBot", "Bytespider", "Google-Extended", "Applebot-Extended", "meta-externalagent", "cohere-ai", "Diffbot", "Omgilibot"]
BIZ_DISALLOW = ["/ops/", "/start/", "/webhook/", "/oauth/"]   # 크롤러가 따라갈 이유가 없는 업무 경로
SCAN_PATTERN = r"(?i)(^/(%2e|%252e)|%252e%252e|^/(\.env|\.git|\.aws|\.ssh|\.ds_store|\.config|\.composer|wp-(admin|login|content|includes)|xmlrpc\.php|phpmyadmin|cgi-bin|vendor/phpunit|actuator|server-status|boaform|hnap1)(/|$|\.)|\.php$)"
SCAN_RE = re.compile(SCAN_PATTERN)
# 로그 줄 «전체» 일치(short-iso: «시각 호스트 sshd[-session][pid]: Accepted <방식> for <계정> from <IP> port N ssh2[: 키 정보]»). 계정은 [A-Za-z0-9._-] 만, IP 는 16진·점·콜론만(뒤에서 ip_address 로 다시 검증)
SSH_RE = re.compile(r"^\S+ \S+ sshd(?:-session)?\[\d+\]: Accepted (publickey|password|keyboard-interactive/pam|hostbased|gssapi-with-mic) for ([A-Za-z0-9._-]+) from ([0-9A-Fa-f:.]+) port \d+ ssh2(?:: .*)?$")
TS_RE = re.compile(r"^(\d{4}-\d\d-\d\d)[T ](\d\d:\d\d:\d\d)(?:[.,]\d+)?(Z|[+-]\d\d:?\d\d)?")


def parse_conf(text):
    raw = {}
    for line in (text or "").splitlines():
        k, s, v = line.split("#")[0].strip().partition("=")
        if s: raw[k.strip()] = v.strip().strip("'\"")
    cfg = {}
    for k, (d, conv) in DEFAULTS.items():
        try: cfg[k] = conv(raw[k]) if k in raw else d
        except ValueError: raise ValueError(f"{k} 값이 이상합니다: {raw[k]!r}")
    if cfg["CG_MODE"] not in ("monitor", "enforce"): raise ValueError(f"CG_MODE 는 monitor|enforce: {cfg['CG_MODE']!r}")
    if cfg["CG_SCAN_ACTION"] not in ("403", "404"): raise ValueError("CG_SCAN_ACTION 은 403|404 (abort 는 접근 로그에 status·UA·cg 가 남지 않아 지원하지 않습니다)")
    try: cfg["stages"] = [int(x) for x in cfg["CG_BAN_STAGES"].split(",")]
    except ValueError: raise ValueError("CG_BAN_STAGES 는 초 단위 쉼표 목록(예 3600,21600,86400)")
    if not cfg["stages"] or min(cfg["stages"]) < 60: raise ValueError("CG_BAN_STAGES 가 비었거나 60초 미만")
    try: re.compile(cfg["CG_BADBOT_UA"])
    except re.error as e: raise ValueError(f"CG_BADBOT_UA 정규식 오류: {e}")
    if re.search(r'["\s{}`]', cfg["CG_BADBOT_UA"]): raise ValueError("CG_BADBOT_UA 에 공백·따옴표·중괄호는 쓸 수 없습니다")
    if re.search(r'["{}`]', cfg["CG_NOINDEX_PATHS"]) or not all(p.startswith("/") for p in cfg["CG_NOINDEX_PATHS"].split()): raise ValueError("CG_NOINDEX_PATHS 는 /로 시작하는 경로를 공백으로 구분(따옴표·중괄호 불가)")
    if not re.fullmatch(r"\d+/(second|minute|hour)", cfg["CG_NEWCONN_RATE"]): raise ValueError("CG_NEWCONN_RATE 형식: 20/second")
    try: cfg["ports"] = [int(p) for p in cfg["CG_PORTS"].split()]
    except ValueError: raise ValueError("CG_PORTS 는 공백으로 구분한 포트 번호")
    cfg["users"] = cfg["CG_EXEMPT_USERS"].split()
    return cfg


def set_conf_key(text, key, value):
    out, done = [], False
    for line in (text or "").splitlines():
        if line.split("#")[0].strip().startswith(key + "="): out.append(f"{key}={value}"); done = True
        else: out.append(line)
    if not done: out.append(f"{key}={value}")
    return "\n".join(out) + "\n"


def parse_duration(s):
    m = re.fullmatch(r"(\d+)([smhd]?)", str(s).strip())
    if not m: raise ValueError(f"기간 형식 오류: {s!r} (예 3600, 30m, 6h, 1d)")
    return int(m.group(1)) * {"": 1, "s": 1, "m": 60, "h": 3600, "d": 86400}[m.group(2)]


def parse_allow(text):
    """allow.txt → [(CIDR 문자열, 메모)]. 형식이 틀리면 ValueError."""
    out = []
    for line in (text or "").splitlines():
        body, _, note = line.partition("#")
        body = body.strip()
        if body: out.append((str(ipaddress.ip_network(body, strict=False)), note.strip()))
    return out


def mask_ip(ip):
    if ":" in ip: return ":".join(ip.split(":")[:3]) + "::x"
    return ".".join(ip.split(".")[:3]) + ".x"


def fmt_ts(t): return datetime.datetime.fromtimestamp(t).strftime("%Y-%m-%d %H:%M:%S")


# ---------------- 허용 판정 ----------------
class Allow:
    def __init__(s, cidrs, dyn=None, now=0):
        s.nets = [ipaddress.ip_network(c, strict=False) for c in cidrs]
        s.dyn, s.now, s.cache = dyn or {}, now, {}
    def __call__(s, ip):
        r = s.cache.get(ip)
        if r is None:
            try: a = ipaddress.ip_address(ip)
            except ValueError: return True          # 해석 못 하는 주소는 판정하지 않는다
            d = s.dyn.get(ip)
            r = a.is_loopback or (d is not None and d["exp"] > s.now) or any(a in n for n in s.nets if n.version == a.version)
            s.cache[ip] = r
        return r


# ---------------- 로그 읽기 ----------------
def parse_log_line(line):
    try:
        d = json.loads(line); r = d["request"]
        ip = r.get("client_ip") or r["remote_ip"]
        return {"ts": float(d["ts"]), "ip": ip, "host": r.get("host", ""), "path": urllib.parse.unquote(r.get("uri", "").split("?")[0]),
                "status": int(d.get("status", 0)), "size": int(d.get("size", 0) or 0), "ua": str(d.get("ua", ""))[:200], "cg": d.get("cg", ""), "method": r.get("method", "")}
    except (ValueError, KeyError, TypeError, AttributeError):
        return None


def _first_ts(f, pos):
    f.seek(pos); f.readline(); l = f.readline()
    if not l: return None
    try: return float(json.loads(l)["ts"])
    except (ValueError, KeyError, TypeError): return None


def iter_file(path, since):
    """로그 한 파일에서 ts >= since 줄만 순서대로. 평문은 바이트 이분 탐색으로 앞부분을 건너뛴다(로그는 시간순)."""
    if path.endswith(".gz"):
        with gzip.open(path, "rt", errors="replace") as f:
            for l in f: yield l
        return
    with open(path, "rb") as f:
        lo, hi = 0, os.fstat(f.fileno()).st_size
        while hi - lo > 1 << 20:                     # 1MiB 안쪽이면 그냥 읽는다
            mid = (lo + hi) // 2; t = _first_ts(f, mid)
            if t is None or t >= since: hi = mid
            else: lo = mid
        f.seek(lo)
        for l in f: yield l.decode("utf-8", "replace")


def log_files(access_log, since):
    """현재 로그 + 롤링본 중 since 이후에 쓰인 것(mtime 기준), 오래된 것부터."""
    d, base = os.path.split(access_log); stem = os.path.splitext(base)[0]
    c = []
    try: names = os.listdir(d)
    except OSError: return []
    for n in names:
        if n == base or (n.startswith(stem + "-") and (n.endswith(".log") or n.endswith(".gz"))):
            p = os.path.join(d, n)
            try: m = os.stat(p).st_mtime
            except OSError: continue
            if m >= since: c.append((m, p))
    return [p for _, p in sorted(c)]


def read_events(access_log, since, until=None):
    for p in log_files(access_log, since):
        for l in iter_file(p, since):
            e = parse_log_line(l)
            if e and e["ts"] >= since and (until is None or e["ts"] <= until): yield e


# ---------------- 판정 엔진 ----------------
class Engine:
    """IP 별 슬라이딩 창. feed(이벤트) 는 이번에 «처음» 넘은 규칙 이름 목록을 돌려준다(rate·hour·bytes·scan·enum). 이벤트는 시간순이어야 한다."""
    def __init__(s, cfg, allow, floors=None):
        s.cfg, s.allow, s.floors = cfg, allow, floors or {}
        s.st = {}; s.over = set()
    def feed(s, e):
        ip, t = e["ip"], e["ts"]; s.over = set()          # s.over: 이 이벤트 시점에 «지금도» 한도를 넘은 규칙(이미 발화한 것 포함) — judge 가 계속되는 위반의 재판정에 쓴다
        if t <= s.floors.get(ip, 0) or s.allow(ip): return []
        c = s.cfg; z = s.st.get(ip)
        if z is None:
            z = s.st[ip] = {"hr": collections.deque(), "mn": collections.deque(), "bytes": 0, "u": collections.deque(), "uc": collections.Counter(),
                            "sc": collections.deque(), "scc": collections.Counter(), "fired": set()}
        z["hr"].append((t, e["size"])); z["bytes"] += e["size"]
        while z["hr"][0][0] < t - 3600:
            _, b = z["hr"].popleft(); z["bytes"] -= b
        m = z["mn"]; m.append(t)
        while m[0] < t - 60: m.popleft()
        new = []
        def fire(k):
            s.over.add(k)
            if k not in z["fired"]: z["fired"].add(k); new.append(k)
        if len(m) > c["CG_REQ_PER_MIN"]: fire("rate")
        if len(z["hr"]) > c["CG_REQ_PER_HOUR"]: fire("hour")
        if z["bytes"] > c["CG_BYTES_PER_HOUR"]: fire("bytes")
        if e["status"] in (403, 404):
            z["u"].append((t, e["path"])); z["uc"][e["path"]] += 1
            while z["u"][0][0] < t - 60:
                _, p = z["u"].popleft(); z["uc"][p] -= 1
                if not z["uc"][p]: del z["uc"][p]
            if len(z["uc"]) >= c["CG_SCAN_UNIQUE_60S"]: fire("enum")
        if SCAN_RE.search(e["path"]) or e["cg"] == "scan":
            z["sc"].append((t, e["path"])); z["scc"][e["path"]] += 1                 # 스캐너 경로는 «고유 경로 수» 로 센다(같은 경로 반복·1회 적중은 판정하지 않는다)
            while z["sc"][0][0] < t - 60:
                _, p = z["sc"].popleft(); z["scc"][p] -= 1
                if not z["scc"][p]: del z["scc"][p]
            if len(z["scc"]) >= c["CG_SCAN_PATH_HITS"]: fire("scan")
        return new


def decide(kinds, offense, cfg, now):
    """위반 종류 → (단계, 지속 초). 속도·시간당·전송량 첫 위반은 10분, 열거·스캐너(scan/enum)는 첫 판정부터 1h(2단계)에서 시작(의도적 행위라 10m 임시 차단이 의미 없음).
    재위반 기억 CG_OFFENSE_MEMORY(7일) 안에 다시 걸리면 다음 단계, 그보다 오래되면 처음부터. 자동 차단은 항상 nft 집합이다(Caddy reload 가 없어 웹소켓·SSE 가 끊기지 않는다)."""
    n = offense["n"] if offense and now - offense["last"] < cfg["CG_OFFENSE_MEMORY"] else 0
    stage = min(n + 1 + (1 if set(kinds) & {"scan", "enum"} else 0), len(cfg["stages"]))
    return stage, cfg["stages"][stage - 1]


# ---------------- SSH 로그인(동적 면제) ----------------
def parse_log_ts(line):
    m = TS_RE.match(line)
    if not m: return None
    d = datetime.datetime.fromisoformat(f"{m.group(1)}T{m.group(2)}")
    z = m.group(3)
    if not z: return d.timestamp()          # 표기 없는 시각 = 로컬
    if z == "Z": return d.replace(tzinfo=datetime.timezone.utc).timestamp()
    sign = 1 if z[0] == "+" else -1; hh, mm = int(z[1:3]), int(z[-2:])
    return (d - sign * datetime.timedelta(hours=hh, minutes=mm)).replace(tzinfo=datetime.timezone.utc).timestamp()


def parse_ssh_accepts(lines, users):
    """[(ts, user, ip)] — 대상 계정의 성공한 로그인만. 비밀번호·공개키·키보드대화 모두."""
    out = []
    for l in lines:
        m = SSH_RE.match(l)
        if not m or m.group(2) not in users: continue
        t = parse_log_ts(l)
        try: ip = str(ipaddress.ip_address(m.group(3)))
        except ValueError: continue
        if "%" in m.group(3) or ip != m.group(3).lower(): continue          # scope·비정규 표기는 버린다(정규 형식만)
        if t is not None: out.append((t, m.group(2), ip))
    return out


def ssh_exempt_updates(accepts, ttl, now, dyn):
    """로그인 목록 → 갱신할 dyn 항목 {ip: {exp,user,src}}. 이미 더 늦게 만료되는 항목은 그대로 둔다. 이미 지난 만료는 버린다."""
    up = {}
    for t, u, ip in sorted(accepts):
        exp = t + ttl
        if exp <= now: continue
        if exp > max(up.get(ip, {}).get("exp", 0), dyn.get(ip, {}).get("exp", 0)): up[ip] = {"exp": exp, "user": u, "src": "ssh"}
    return up


# ---------------- nft ----------------
def gen_nft(cfg, allow_cidrs, dyn, bans, now):
    """nft 표 전체 파일 문자열(원자 교체: add table → delete table → table). dyn·bans 의 남은 시간을 그대로 싣는다. 모니터링 모드는 연결 제한 규칙에 drop 이 없다."""
    enforce = cfg["CG_MODE"] == "enforce"
    a4 = [c for c in allow_cidrs if ":" not in c]; a6 = [c for c in allow_cidrs if ":" in c]
    def timed(d, key, fam):
        r = []
        for ip, v in sorted(d.items()):
            left = int(v[key] - now)
            if left >= 1 and (":" in ip) == (fam == 6) and not (ip.count("/")): r.append(f"{ip} timeout {left}s")
        return r
    d4, d6, b4, b6 = timed(dyn, "exp", 4), timed(dyn, "exp", 6), timed(bans, "until", 4), timed(bans, "until", 6)
    L = [f"# {PFX}-crawlguard 가 만든 파일 — 직접 수정 금지(모드: {cfg['CG_MODE']}). {PFX}-crawlguard apply 로 다시 만든다", f"add table inet {TABLE}", f"delete table inet {TABLE}", f"table inet {TABLE} {{"]
    def sdef(name, typ, flags, elems, extra=""):
        L.append(f"\tset {name} {{\n\t\ttype {typ}\n\t\tflags {flags}\n" + (f"\t\t{extra}\n" if extra else "") + (f"\t\telements = {{ {', '.join(elems)} }}\n" if elems else "") + "\t}")
    sdef("allow4", "ipv4_addr", "interval", a4, "auto-merge"); sdef("allow6", "ipv6_addr", "interval", a6, "auto-merge")
    sdef("dyn4", "ipv4_addr", "timeout", d4, "size 4096"); sdef("dyn6", "ipv6_addr", "timeout", d6, "size 4096")
    sdef("ban4", "ipv4_addr", "timeout", b4, "size 65536"); sdef("ban6", "ipv6_addr", "timeout", b6, "size 65536")
    sdef("cc4", "ipv4_addr", "dynamic", [], "size 65536"); sdef("cc6", "ipv6_addr", "dynamic", [], "size 65536")
    sdef("rate4", "ipv4_addr", "dynamic,timeout", [], "size 65536\n\t\ttimeout 1m"); sdef("rate6", "ipv6_addr", "dynamic,timeout", [], "size 65536\n\t\ttimeout 1m")
    ports = "{ " + ", ".join(map(str, cfg["ports"])) + " }"
    act = "counter drop" if enforce else 'counter limit rate 6/minute log prefix "crawlguard-%s "'
    L.append("\tchain input {\n\t\t# -5: ufw(filter 0)·docker 보다 먼저, 다른 nft 표(geo·netiso)와 독립. 허용 집합이 맨 앞(accept 는 이 표에서만 끝난다)")
    L += ["\t\ttype filter hook input priority -5; policy accept;", '\t\tiifname "lo" accept',
          "\t\tip saddr @allow4 accept", "\t\tip6 saddr @allow6 accept", "\t\tip saddr @dyn4 accept", "\t\tip6 saddr @dyn6 accept",
          f"\t\ttcp dport {ports} ip saddr @ban4 counter drop", f"\t\ttcp dport {ports} ip6 saddr @ban6 counter drop",
          "\t\tudp dport 443 ip saddr @ban4 counter drop", "\t\tudp dport 443 ip6 saddr @ban6 counter drop"]
    for f, ipk in (("4", "ip"), ("6", "ip6")):
        L.append(f"\t\ttcp dport {ports} ct state new add @cc{f} {{ {ipk} saddr ct count over {cfg['CG_CONN_MAX']} }} " + (act if enforce else act % "cc"))
        L.append(f"\t\ttcp dport {ports} ct state new add @rate{f} {{ {ipk} saddr limit rate over {cfg['CG_NEWCONN_RATE']} burst {cfg['CG_NEWCONN_BURST']} packets }} " + (act if enforce else act % "rate"))
    L.append("\t}\n}\n")
    return "\n".join(L)


# ---------------- Caddy ----------------
def gen_robots(cfg):
    """모든 호스트 공통 robots.txt: AI 학습 크롤러 Disallow + 그 외는 허용(색인 여부는 응답 헤더 X-Robots-Tag 가 정한다) + 크롤러가 따라갈 이유 없는 업무 경로 Disallow."""
    rules = "Allow: /\n" + "".join(f"Disallow: {p}\n" for p in BIZ_DISALLOW)
    return "".join(f"User-agent: {b}\nDisallow: /\n\n" for b in AI_BOTS) + f"User-agent: *\n{rules}"


def gen_www(cfg):
    """{상대경로: 본문} — WWW_DIR 아래에 설치할 정적 파일. 줄바꿈은 실제 개행이다."""
    return {"robots.txt": gen_robots(cfg)} if cfg["CG_ROBOTS"] else {}


def badbot_regex(cfg):
    """악성 UA 정규식 — 모든 항목 앞에 «영문·숫자가 아닌 문자 또는 문자열 시작» 경계를 붙여 부분 문자열 오탐(modinx 의 odin)을 막는다."""
    return f"(?i)(^|[^a-z0-9])({cfg['CG_BADBOT_UA']})"


def index_snippet(cfg):
    """(crawlguard_index) — 색인 허용 앱(index-allow.list)의 블록이 X-Robots-Tag 대신 import 한다. API·웹훅 경로는 색인 앱에서도 noindex(JSON 이 색인되지 않게)."""
    return ["(crawlguard_index) {", f"\t@cg_noindex path {cfg['CG_NOINDEX_PATHS']}", '\theader @cg_noindex X-Robots-Tag "noindex, nofollow"', "}"]


def gen_caddy(cfg):
    """/etc/caddy/<접두어>-crawlguard.caddy 문자열. (crawlguard)=사이트마다 들어가는 본체, (crawlguard_index)=색인 허용 앱용.
    모니터링 모드: log_append 만(응답 불변; robots 제외). enforce: 스캐너·악성 UA 에 403/404. 자동 차단은 nft 만 쓰므로 Caddy 조각은 판정 결과로 바뀌지 않는다(reload 없음)."""
    enforce = cfg["CG_MODE"] == "enforce"
    L = [f"# {PFX}-crawlguard 가 만든 파일 — 직접 수정 금지(모드: {cfg['CG_MODE']}). 바꾸려면 {PFX}-crawlguard apply / mode 를 쓴다",
         "(crawlguard) {", f"\t@cg_scan path_regexp cg_scan {SCAN_PATTERN}", f'\t@cg_badbot header_regexp cg_badbot User-Agent "{badbot_regex(cfg)}"',
         "\tlog_append ua {http.request.header.User-Agent}", "\tlog_append @cg_scan cg scan", "\tlog_append @cg_badbot cg badbot"]
    if enforce:
        L += ["\thandle @cg_scan {", '\t\trespond "Forbidden" 403' if cfg["CG_SCAN_ACTION"] == "403" else '\t\trespond "Not Found" 404', "\t}", "\thandle @cg_badbot {", '\t\trespond "Forbidden" 403', "\t}"]
    if cfg["CG_ROBOTS"]:
        L += ["\t@cg_robots path /robots.txt", "\thandle @cg_robots {", f"\t\troot * {WWW_DIR}", '\t\theader Content-Type "text/plain; charset=utf-8"', "\t\tfile_server", "\t}"]
    L += ["}", ""] + index_snippet(cfg)
    return "\n".join(L) + "\n"


def off_snippet():
    """모듈이 꺼져 있을 때의 조각(50 단계가 처음 만드는 기본 파일과 같다) — 아무 동작도 하지 않는 형태. 색인 앱이 import crawlguard_index 를 써도 깨지지 않는다.
    (crawlguard) 본문이 비면 Caddy 가 거부할 수 있어 무해한 한 줄(없는 응답 헤더 지우기)을 둔다."""
    return "\n".join([f"# {PFX}-crawlguard 조각 — 모듈이 꺼져 있어 아무것도 하지 않는 기본 형태(켜면 {PFX}-crawlguard 가 채운다). 직접 고치지 마세요",
                      "(crawlguard) {", "\theader -X-Crawlguard-Off", "}", ""] + index_snippet(parse_conf("")) ) + "\n"


# ---------------- 재생(읽기 전용) ----------------
def replay(access_log, days, allow_cidrs, cfg, out=sys.stdout):
    now = max((os.stat(p).st_mtime for p in log_files(access_log, 0)), default=0)
    since = now - days * 86400
    eng = Engine(cfg, Allow(allow_cidrs, now=now)); hits = {}; ips = set(); total = 0
    for e in read_events(access_log, since):
        total += 1; ips.add(e["ip"])
        k = eng.feed(e)
        if k: hits.setdefault(e["ip"], set()).update(k)
    by = collections.Counter(k for v in hits.values() for k in v)
    print(f"재생 {days}일: 이벤트 {total} · 고유 IP {len(ips)} · 걸린 IP {len(hits)} · 규칙별 {dict(by)}", file=out)
    for ip, v in sorted(hits.items(), key=lambda kv: (-len(kv[1]), kv[0]))[:40]: print("   ", mask_ip(ip), sorted(v), file=out)
    return hits


if __name__ == "__main__":
    a = sys.argv[1:]
    if a[:1] != ["replay"]: print(__doc__); sys.exit(2)
    g = lambda f, d: a[a.index(f) + 1] if f in a else d
    cfg = parse_conf(""); allow = ["127.0.0.0/8", "10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16"]
    tiers = {"보수": (120, 3000, 300e6, 15), "중간": (300, 6000, 1e9, 30), "관대": (600, 12000, 3e9, 60)}
    pm, ph, bh, uq = tiers[g("--tier", "중간")]
    cfg.update(CG_REQ_PER_MIN=pm, CG_REQ_PER_HOUR=ph, CG_BYTES_PER_HOUR=int(bh), CG_SCAN_UNIQUE_60S=uq)
    replay(os.path.join(g("--log-dir", "/var/log/caddy"), "access.log"), int(g("--days", 7)), allow, cfg)
