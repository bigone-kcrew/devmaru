# @@PFX@@-geo 공용 라이브러리(파이썬 표준 라이브러리만) — 접두어·경로를 모른다(순수 함수). 직접 실행하지 않는다.
#   RIR delegated-*-extended 파일 파싱 · 국가별 대역 집계 · Caddy 스니펫 생성 · 국가코드·CIDR 검증
import ipaddress, re

REGISTRIES = ("apnic", "arin", "ripencc", "lacnic", "afrinic")
# ISO 3166-1 alpha-2 (RIR 이 쓰는 값 포함). 목록에 없는 코드는 설정에서 거부한다.
ISO = frozenset("""AD AE AF AG AI AL AM AO AQ AR AS AT AU AW AX AZ BA BB BD BE BF BG BH BI BJ BL BM BN BO BQ BR BS BT BV BW BY BZ
CA CC CD CF CG CH CI CK CL CM CN CO CR CU CV CW CX CY CZ DE DJ DK DM DO DZ EC EE EG EH ER ES ET FI FJ FK FM FO FR GA GB GD GE GF
GG GH GI GL GM GN GP GQ GR GS GT GU GW GY HK HM HN HR HT HU ID IE IL IM IN IO IQ IR IS IT JE JM JO JP KE KG KH KI KM KN KP KR KW
KY KZ LA LB LC LI LK LR LS LT LU LV LY MA MC MD ME MF MG MH MK ML MM MN MO MP MQ MR MS MT MU MV MW MX MY MZ NA NC NE NF NG NI NL
NO NP NR NU NZ OM PA PE PF PG PH PK PL PM PN PR PS PT PW PY QA RE RO RS RU RW SA SB SC SD SE SG SH SI SJ SK SL SM SN SO SR SS ST
SV SX SY SZ TC TD TF TG TH TJ TK TL TM TN TO TR TT TV TW TZ UA UG UM US UY UZ VA VC VE VG VI VN VU WF WS YE YT ZA ZM ZW""".split())

# 어떤 모드에서도 항상 허용하는 대역: 루프백·링크로컬·사설망(RFC1918·ULA)
ALWAYS = ("127.0.0.0/8", "::1/128", "10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "169.254.0.0/16", "fe80::/10", "fc00::/7")


class ParseError(Exception): pass


def parse_countries(s):
    """'jp, US' → ['JP','US'] (정렬·중복 제거). ISO 목록에 없으면 ValueError."""
    out = sorted({c.strip().upper() for c in re.split(r"[,\s]+", s or "") if c.strip()})
    bad = [c for c in out if c not in ISO]
    if bad: raise ValueError("알 수 없는 국가 코드: " + " ".join(bad))
    return out


def parse_cidr(s):
    """CIDR(또는 호스트 주소)을 검증해 정규화 문자열로. 0.0.0.0/0 처럼 전체를 여는 값도 허용하지 않는다(예외 목록 오용 방지)."""
    try: n = ipaddress.ip_network(s.strip(), strict=False)
    except ValueError: raise ValueError(f"CIDR 형식이 아닙니다: {s!r}")
    if n.prefixlen == 0: raise ValueError("접두 길이 0(전체)은 예외로 둘 수 없습니다 — 모드를 world 로 바꾸세요")
    return str(n)


def parse_delegated(text):
    """RIR delegated 파일 → (registry, {CC: {'v4': [net…], 'v6': [net…]}}, bad_lines).
    헤더(버전)·summary·주석·빈 줄은 건너뛴다. allocated/assigned 만 쓴다. 형식이 맞지 않는 데이터 줄은 bad 로 센다."""
    reg, out, bad, seen = None, {}, 0, 0
    for raw in text.splitlines():
        line = raw.strip()
        if not line or line.startswith("#"): continue
        f = line.split("|")
        if f[0].isdigit() or (len(f) >= 6 and f[5] == "summary"):   # 버전 헤더 · summary 줄
            if f[0].isdigit() and len(f) >= 2 and f[1] in REGISTRIES: reg = reg or f[1]
            continue
        if len(f) < 7 or f[2] not in ("ipv4", "ipv6", "asn"): bad += 1; continue
        if f[2] == "asn": continue
        reg = reg or f[0]
        if f[6] not in ("allocated", "assigned"): continue
        cc = f[1].upper()
        if not re.fullmatch(r"[A-Z]{2}", cc): bad += 1; continue
        try:
            if f[2] == "ipv4":
                a = ipaddress.IPv4Address(f[3]); n = int(f[4])
                if n <= 0: raise ValueError
                nets = list(ipaddress.summarize_address_range(a, ipaddress.IPv4Address(int(a) + n - 1)))
            else:
                nets = [ipaddress.IPv6Network(f"{f[3]}/{int(f[4])}", strict=True)]
        except (ValueError, OverflowError): bad += 1; continue
        seen += 1; out.setdefault(cc, {"v4": [], "v6": []})["v4" if f[2] == "ipv4" else "v6"].extend(nets)
    if not seen: raise ParseError("읽을 수 있는 대역 줄이 없습니다(형식이 바뀌었거나 파일이 비었습니다)")
    return reg, out, bad


def merge(parts):
    """parse_delegated 결과들을 합치고 국가별로 정렬·중복·인접 병합한다 → {CC: {'v4': [...], 'v6': [...]}}"""
    acc = {}
    for p in parts:
        for cc, d in p.items():
            a = acc.setdefault(cc, {"v4": [], "v6": []}); a["v4"] += d["v4"]; a["v6"] += d["v6"]
    return {cc: {k: sorted(ipaddress.collapse_addresses(v)) for k, v in d.items()} for cc, d in sorted(acc.items())}


def total(data):
    """대역 수 합계(국가별 v4+v6). data 는 merge 결과."""
    return sum(len(d["v4"]) + len(d["v6"]) for d in data.values())


def allowed_nets(cc_nets, admin_cidrs, allow_cidrs):
    """허용 대역 = 선택 국가 ∪ 항상 허용 ∪ ADMIN_CIDRS ∪ 예외 CIDR → 병합된 문자열 목록. 잘못된 ADMIN 값은 건너뛴다(예외 값은 호출 전에 검증됨)."""
    nets = [ipaddress.ip_network(c) for c in ALWAYS] + list(cc_nets)
    for c in list(admin_cidrs) + list(allow_cidrs):
        try: nets.append(ipaddress.ip_network(c.strip(), strict=False))
        except ValueError: pass
    v4 = [n for n in nets if n.version == 4]; v6 = [n for n in nets if n.version == 6]
    return [str(n) for n in sorted(ipaddress.collapse_addresses(v4))] + [str(n) for n in sorted(ipaddress.collapse_addresses(v6))]


def snippet(pfx, mode, countries, cidrs, world_hosts=()):
    """Caddy 스니펫 텍스트. mode 'world' 면 «아무도 막지 않는» 같은 구조의 스니펫(빈 스니펫은 import 가 깨질 수 있어 쓰지 않는다).
    cidrs 는 허용 대역 전체(allowed_nets 결과)여야 하며 비어 있으면 ValueError — 빈 목록이 «모두 차단» 이 되지 않게 한다."""
    head = f"# {pfx}-geo 가 만든 파일 — 직접 고치지 마세요(site.env 의 GEO_* 와 {pfx}-geo set 으로 바꿉니다)\n"
    if mode == "world":
        return head + f"# mode=world (제한 없음)\n({pfx}_geo) {{\n\t@geo_denied not remote_ip 0.0.0.0/0 ::/0\n\thandle @geo_denied {{\n\t\trespond \"접속 지역 제한\" 403\n\t}}\n}}\n"
    if not cidrs: raise ValueError("허용 대역이 비어 있어 스니펫을 만들지 않습니다")
    L = [head + f"# mode={mode} countries={','.join(countries)}", f"({pfx}_geo) {{", "\t@geo_denied {"]
    for i in range(0, len(cidrs), 100): L.append("\t\tnot remote_ip " + " ".join(cidrs[i:i + 100]))
    if world_hosts: L.append("\t\tnot host " + " ".join(sorted(world_hosts)))   # 예외 사이트(이 호스트는 제한하지 않는다)
    L += ["\t}", "\thandle @geo_denied {", "\t\trespond \"접속 지역 제한\" 403", "\t}", "}"]
    return "\n".join(L) + "\n"
