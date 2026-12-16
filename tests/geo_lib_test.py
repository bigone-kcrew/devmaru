#!/usr/bin/env python3
"""geo-lib 단위 시험 — 고정 샘플(fixtures/geo)만 쓴다. 네트워크 없음. 실행: python3 kit/tests/geo_lib_test.py"""
import importlib.util, ipaddress, os, sys

H = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
FX = os.path.join(H, "kit", "tests", "fixtures", "geo")
spec = importlib.util.spec_from_file_location("geo_lib", os.path.join(H, "kit", "tree", "host", "scripts", "@@PFX@@-geo-lib.py"))
L = importlib.util.module_from_spec(spec); spec.loader.exec_module(L)
PASS = FAIL = 0


def chk(desc, cond):
    global PASS, FAIL
    if cond: PASS += 1; print("  성공:", desc)
    else: FAIL += 1; print("  실패:", desc)


def raises(exc, f, *a):
    try: f(*a)
    except exc: return True
    except Exception: return False
    return False


def load(n): return L.parse_delegated(open(os.path.join(FX, f"delegated-{n}-extended-sample")).read())


print("== 파서: 각 RIR 형식")
reg, apnic, bad = load("apnic")
chk("등록기관 apnic · 불량 줄 0", reg == "apnic" and bad == 0)
chk("헤더·summary·주석·빈 줄·asn·available·reserved 는 무시(국가 KR·JP 만)", sorted(apnic) == ["JP", "KR"])
kr4 = [str(n) for n in ipaddress.collapse_addresses(apnic["KR"]["v4"])]
chk("비 2의 거듭제곱 count 196608 → /15 + /16 (1.11.0.0/16 과 인접 병합 안 됨)", kr4 == ["1.11.0.0/16", "1.16.0.0/15", "1.18.0.0/16", "1.230.0.0/22", "1.230.4.0/24"] or
    kr4 == ["1.11.0.0/16", "1.16.0.0/15", "1.18.0.0/16", "1.230.0.0/22", "1.230.4.0/24"])
chk("count 1280 → /22 + /24", "1.230.0.0/22" in kr4 and "1.230.4.0/24" in kr4)
chk("IPv6 prefix 줄", [str(n) for n in apnic["KR"]["v6"]] == ["2001:200::/35"])
reg, arin, _ = load("arin")
chk("arin: assigned 도 포함", [str(n) for n in arin["US"]["v4"]] == ["3.0.0.0/10", "4.0.0.0/8"])
for n in ("ripencc", "lacnic", "afrinic"): chk(f"{n} 파싱", load(n)[0] == n)

print("== 파서: 깨진 입력")
chk("빈 파일 → ParseError", raises(L.ParseError, L.parse_delegated, ""))
chk("형식 바뀐 파일(파이프 없음) → ParseError 또는 불량 줄", raises(L.ParseError, L.parse_delegated, "<html>not found</html>\n"))
_, d, bad = L.parse_delegated("apnic|KR|ipv4|1.2.3.0|256|2011|allocated|x\napnic|KR|ipv4|garbage|256|2011|allocated|x\napnic|K1|ipv4|1.2.4.0|256|2011|allocated|x\napnic|KR|ipv4|1.2.5.0|abc|2011|allocated|x\n")
chk("잘못된 주소·국가코드·count 는 불량 줄로 세고 나머지는 읽는다", bad == 3 and len(d["KR"]["v4"]) == 1)

print("== 병합·집계")
m = L.merge([apnic, arin, load("ripencc")[1]])
chk("국가별 정렬", list(m) == sorted(m))
dup = L.merge([{"KR": {"v4": [ipaddress.ip_network("1.0.0.0/24"), ipaddress.ip_network("1.0.1.0/24")], "v6": []}},
               {"KR": {"v4": [ipaddress.ip_network("1.0.0.0/24")], "v6": []}}])
chk("중복·인접 병합(1.0.0.0/24+1.0.1.0/24 → /23)", [str(n) for n in dup["KR"]["v4"]] == ["1.0.0.0/23"])
chk("total = v4+v6 합", L.total(dup) == 1 and L.total(m) == sum(len(x["v4"]) + len(x["v6"]) for x in m.values()))

print("== 검증")
chk("국가코드 정규화·정렬", L.parse_countries("jp, us KR") == ["JP", "KR", "US"])
chk("없는 국가코드 거부", raises(ValueError, L.parse_countries, "JP,XX"))
chk("CIDR 정규화", L.parse_cidr("203.0.113.7") == "203.0.113.7/32" and L.parse_cidr("10.1.2.3/8") == "10.0.0.0/8")
chk("잘못된 CIDR·전체 개방(/0) 거부", raises(ValueError, L.parse_cidr, "1.2.3") and raises(ValueError, L.parse_cidr, "0.0.0.0/0") and raises(ValueError, L.parse_cidr, "::/0"))

print("== 허용 대역·스니펫")
kr = apnic["KR"]["v4"] + apnic["KR"]["v6"]
c = L.allowed_nets(kr, ["198.51.100.0/24"], ["203.0.113.5/32"])
for n in ("127.0.0.0/8", "10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "::1/128", "fc00::/7", "198.51.100.0/24", "203.0.113.5/32", "2001:200::/35"):
    chk(f"허용 목록에 {n}", n in c)
chk("JP 대역은 없음", "1.0.16.0/20" not in c)
chk("ADMIN_CIDRS 에 잘못된 값이 섞여도 건너뛴다", "10.0.0.0/8" in L.allowed_nets([], ["bogus", ""], []))
s = L.snippet("tst", "kr", ["KR"], c)
chk("kr 스니펫: 이름·not remote_ip·403", "(tst_geo) {" in s and "not remote_ip" in s and 'respond "접속 지역 제한" 403' in s and "handle @geo_denied" in s)
chk("kr 스니펫에 허용 대역 전부 포함", all(n in s for n in c))
chk("허용 대역이 비면 스니펫 거부(빈 목록 = 모두 차단 방지)", raises(ValueError, L.snippet, "tst", "kr", ["KR"], []))
w = L.snippet("tst", "world", [], [])
chk("world 스니펫은 누구도 거부하지 않는다(전체 허용만 not 으로 건 형태)", "not remote_ip 0.0.0.0/0 ::/0" in w and "mode=world" in w)
big = L.snippet("tst", "kr", ["KR"], [f"10.{i // 256}.{i % 256}.0/24" for i in range(250)])
chk("대역이 많으면 not remote_ip 줄을 100개씩 나눈다(줄 3개)", big.count("not remote_ip") == 3)
chk("예외 사이트는 not host 로 제외", "not host a.example.org b.example.org" in L.snippet("tst", "kr", ["KR"], c, ["b.example.org", "a.example.org"]))
chk("중괄호 균형", s.count("{") == s.count("}") and big.count("{") == big.count("}"))

print(f"통과 {PASS} · 실패 {FAIL}"); sys.exit(1 if FAIL else 0)
