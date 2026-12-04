# @@PFX@@-netiso 의 순수 함수(문자열 생성·검사) — nft·docker 를 부르지 않는다. 시험은 이 파일을 직접 불러 단위로 돈다.
import ipaddress, re

NAME_RE = re.compile(r"^[a-z][a-z0-9_.-]{0,62}$")


def parse_list(text):
    """허용 목록 → ([(이름, IPv4, 포트, 출발IPv4|None)], [오류]). 줄 형식 `이름 IPv4 포트 [출발IPv4]`, `#` 주석. 정규식·ipaddress 로만 읽는다(source 안 함)."""
    rows, errs = [], []
    for n, line in enumerate(text.splitlines(), 1):
        f = line.split("#", 1)[0].split()
        if not f: continue
        try:
            if len(f) not in (3, 4) or not NAME_RE.match(f[0]) or not re.fullmatch(r"[0-9]{1,5}", f[2]) or not 1 <= int(f[2]) <= 65535: raise ValueError
            ip = str(ipaddress.IPv4Address(f[1])); src = str(ipaddress.IPv4Address(f[3])) if len(f) == 4 else None
        except ValueError:
            errs.append(f"{n}번째 줄 형식 오류(이름 IPv4 포트 [출발IPv4]): {' '.join(f)[:60]}"); continue
        rows.append((f[0], ip, int(f[2]), src))
    return rows, errs


def check_rows(rows, nets):
    """nets = [(망 이름, IPv4 CIDR)]. 목록의 모든 IP(출발지 포함)가 어느 한 서브넷 안에 있어야 한다."""
    cidrs = [ipaddress.ip_network(c) for _, c in nets]
    errs = []
    for name, ip, port, src in rows:
        for a in (ip, src):
            if a and not any(ipaddress.ip_address(a) in c for c in cidrs):
                errs.append(f"{name}: {a} 가 대상 망 서브넷({', '.join(str(c) for c in cidrs)}) 밖입니다 — compose 고정 IP 와 서브넷을 맞추세요")
    return errs


def render(pfx, rows, nets):
    """nft 텍스트. 훅은 반드시 `priority filter`(-200) — priority 0 은 br_netfilter 가 로드되면 규칙이 통째로 우회된다(F2 설계 T3d)."""
    t = f"{pfx}_netiso"
    svc = sorted({f"{ip} . {port}" for _, ip, port, src in rows if not src})
    svc_src = sorted({f"{src} . {ip} . {port}" for _, ip, port, src in rows if src})
    def nset(name, typ, els): return f"\tset {name} {{ type {typ}" + (f"; elements = {{ {', '.join(els)} }}" if els else "") + " }"
    out = [f"add table bridge {t}", f"delete table bridge {t}", f"table bridge {t} {{",
           nset("svc", "ipv4_addr . inet_service", svc), nset("svc_src", "ipv4_addr . ipv4_addr . inet_service", svc_src),
           "\tchain forward {", "\t\ttype filter hook forward priority filter; policy accept;",
           "\t\tether type ip6 drop", "\t\tether type != ip accept", "\t\tct state established,related accept",
           "\t\tip daddr . tcp dport @svc accept", "\t\tip saddr . ip daddr . tcp dport @svc_src accept"]
    # 1.9.0: IPv6 프레임은 모두 버린다(현재 이 망에 IPv6 흐름이 없다 — 도커 IPv6 끈 망·EnableIPv6 거부로 이미 없지만 그 동작에 기대지 않게 한 줄 더). ARP 는 계속 통과.
    # 주의: bridge 표라 이 호스트의 «모든» 브리지(LXD·libvirt 포함)에 걸린다 — 킷 전용 서버가 아니면 VM 에서 영향을 확인할 것.
    # 1.8.3 I1: 출발지·목적지를 «둘 다 같은 서브넷» 으로 묶으면 출발지 위조·게이트웨이 헤어핀으로 빠져나간다 → 허용·established 뒤에 saddr 와 daddr 를 따로 막는다.
    # 호스트↔컨테이너·인터넷 흐름은 bridge forward 를 지나지 않으므로 영향이 없다(허용 목록·ct established 는 위에서 이미 통과).
    for n, c in nets: out += [f'\t\tip saddr {c} counter drop comment "{n}"', f'\t\tip daddr {c} counter drop comment "{n}"']
    return "\n".join(out + ["\t}", "}", ""])


def parse_live(listing):
    """`nft list table` 출력 → (priority 가 filter/-200 인가, drop 규칙 패킷 합)."""
    prio = bool(re.search(r"hook forward priority (filter|-200)\b", listing))
    drops = sum(int(m) for m in re.findall(r"counter packets ([0-9]+) bytes [0-9]+ drop", listing))
    return prio, drops
