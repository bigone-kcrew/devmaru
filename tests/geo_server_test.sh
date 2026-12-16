#!/usr/bin/env bash
# 접속 지역 제한 B(서버 전체, nftables 별도 테이블) CLI 시험 — 가짜 root·가짜 nft/systemd-run/systemctl/ss/sshd/docker(호출 기록)·고정 샘플(fixtures/geo)만 쓴다.
# 실제 nft 로 커널을 바꾸지 않는다. 호스트에 nft 가 있으면 생성된 .nft 를 `nft -c -f` 로 문법 검사만 하고(권한이 없으면 건너뜀), 없으면 건너뛴다.
# 실제 적재·부팅 유닛·실제 접속 차단은 VM 에서만 확인할 수 있다.
# 실행: bash kit/tests/geo_server_test.sh
set -uo pipefail
source "$(dirname "$0")/admin_fake_lib.sh"
build_render "$T/r"; new_root "$T/r" "$T/fr"
TOOL="$FR/usr/local/sbin/tst-geo"; CL="$FR/calls.log"; FK="$FR/fake"; GX="$H/kit/tests/fixtures/geo"; ALL="$FR/allout"
SITE="$FR/etc/tst/site.env"; NFTF="$FR/etc/tst/geo-server.nft"; PNFT="$FR/etc/tst/geo-server.pending.nft"; GEO="$FR/var/lib/tst/geo"; PEND="$FR/var/lib/tst/geo-server/pending.json"
SPSTATE="$FR/var/lib/tst/ssh-port/state.json"; TU=tst-geo-server-rollback; BU=tst-geo-server.service
mkdir -p "$FK" "$FR/etc/caddy/sites.d" "$FR/var/lib/tst" "$FR/opt/tst/scripts" "$FR/run"
cp "$R/host/scripts/tst-geo-lib.py" "$FR/opt/tst/scripts/tst-geo-lib.py"
sed -E -e "s#/(opt|srv|run|etc)/tst#$FR/\1/tst#g" -e "s#/usr/local/sbin/tst#$FR/usr/local/sbin/tst#g" -e "s#\"/var/lib/tst#\"$FR/var/lib/tst#g" -e "s#\"/etc/caddy#\"$FR/etc/caddy#g" \
  -e "s#\"/usr/s?bin/(caddy|systemctl|nft|systemd-run|sshd|ss|docker|who)\"#\"$FR/bin/\1\"#g" -e "s#https://[^\"]*/delegated-([a-z]+)-extended-latest#file://$GX/delegated-\1-extended-sample#" \
  -e 's/if os\.geteuid\(\) != 0:/if False:/' "$R/host/sbin/tst-geo" > "$TOOL"; chmod +x "$TOOL"
mk(){ sed -e "s#@FR@#$FR#g" > "$1"; chmod +x "$1"; }
mk "$FR/bin/nft" <<'EOF'
#!/bin/bash
echo "nft $*" >> @FR@/calls.log; FK=@FR@/fake
case "$1 $2 $3" in
  "list table inet") [ -e $FK/table ] && { echo "table inet x"; exit 0; }; exit 1;;
  "delete table inet") [ -e $FK/nft_del_fail ] && exit 1; rm -f $FK/table; exit 0;;
  "-c -f "*) [ -e $FK/nft_c_fail ] && { echo "Error: syntax error" >&2; exit 1; }; exit 0;;
  "-f "*) [ -e $FK/nft_f_fail ] && { echo "Error: load failed" >&2; exit 1; }; cp "$2" $FK/loaded; touch $FK/table; exit 0;;
esac
exit 1
EOF
mk "$FR/bin/systemctl" <<'EOF'
#!/bin/bash
echo "systemctl $*" >> @FR@/calls.log; FK=@FR@/fake
case "$*" in
  "is-active --quiet tst-geo-server-rollback.timer") [ -e $FK/timer ]; exit $?;;
  "stop tst-geo-server-rollback.timer"|"stop tst-geo-server-rollback.timer tst-geo-server-rollback.service") rm -f $FK/timer;;
  "enable tst-geo-server.service") [ -e $FK/enable_fail ] && exit 1; touch $FK/enabled;;
  "disable tst-geo-server.service") rm -f $FK/enabled;;
  "is-enabled --quiet tst-geo-server.service") [ -e $FK/enabled ]; exit $?;;
esac
exit 0
EOF
mk "$FR/bin/systemd-run" <<'EOF'
#!/bin/bash
echo "systemd-run $*" >> @FR@/calls.log
[ -e @FR@/fake/run_fail ] && exit 1
touch @FR@/fake/timer; exit 0
EOF
mk "$FR/bin/caddy" <<'EOF'
#!/bin/bash
echo "caddy $*" >> @FR@/calls.log; exit 0
EOF
mk "$FR/bin/who" <<'EOF'
#!/bin/bash
echo "who $*" >> @FR@/calls.log
cat @FR@/fake/who 2>/dev/null; exit 0
EOF
mk "$FR/bin/sshd" <<'EOF'
#!/bin/bash
echo "sshd $*" >> @FR@/calls.log
[ "$1" = -T ] || exit 0
[ -e @FR@/fake/sshd_fail ] && exit 255
for p in $(cat @FR@/fake/sshport); do echo "port $p"; done; echo "permitrootlogin no"
EOF
mk "$FR/bin/ss" <<'EOF'
#!/bin/bash
echo "ss $*" >> @FR@/calls.log
for p in $(cat @FR@/fake/sshport); do echo "LISTEN 0 128 0.0.0.0:$p 0.0.0.0:*"; done
EOF
mk "$FR/bin/docker" <<'EOF'
#!/bin/bash
echo "docker $*" >> @FR@/calls.log
[ -e @FR@/fake/docker_fail ] && exit 1
cat @FR@/fake/dockerps
EOF

ADMINIP=198.51.100.9; KRIP=1.11.0.5
reset(){ # 처음 상태: world·대역 목록 있음(NOLIST=1 이면 없음)·표/유닛/타이머 없음
  rm -rf "${GEO:?}" "${GEO:?}.new" "${GEO:?}.prev" "${FK:?}"/* "${FR:?}/var/lib/tst/geo-server" "${FR:?}/var/lib/tst/ssh-port" "${NFTF:?}" "${PNFT:?}"; rm -f "${FR:?}/etc/tst"/site.env.bak.*; : > "$CL"
  echo 22 > "$FK/sshport"; printf '0.0.0.0:2022->22/tcp, :::2022->22/tcp\n127.0.0.1:5432->5432/tcp\n0.0.0.0:8080->80/tcp\n' > "$FK/dockerps"
  printf 'DOMAIN=example.org\nADMIN_CIDRS="198.51.100.0/24 192.168.0.0/16"\nSSH_PORT=22\nMODULES="files"\nGEO_ALLOW_CIDRS=203.0.113.7/32\nSECRET_X=abc def\n' > "$SITE"
  printf '# Caddyfile\n' > "$FR/etc/caddy/Caddyfile"; rm -f "$FR/etc/caddy/tst-geo.caddy"
  [ "${NOLIST:-}" = 1 ] || "$TOOL" refresh --from-dir "$GX" >/dev/null 2>&1; "$TOOL" apply >/dev/null 2>&1; : > "$CL"
}
tool(){ "$TOOL" "$@" > "$FR/out" 2>&1; RC=$?; cat "$FR/out" >> "$ALL"; }
as(){ local ip=$1; shift; SSH_CONNECTION="$ip 5000 10.0.0.1 22" tool "$@"; }   # 접속 IP 를 정해 실행
noip(){ env -u SSH_CONNECTION "$TOOL" "$@" > "$FR/out" 2>&1; RC=$?; cat "$FR/out" >> "$ALL"; }
snap(){ { (cd "$FR" && find etc var -type f -exec md5sum {} + | sort); (cd "$FK" && ls | grep -E '^(table|enabled|timer)$'); } | md5sum | cut -d' ' -f1; }
nochange(){ [ "$(snap)" = "$BASE" ] && ! grep -qE '^(nft -f|nft delete|systemd-run|systemctl (enable|disable))' "$CL"; }
jq1(){ python3 -c "import json; d=json.load(open('$FR/out')); print($1)"; }; export -f jq1
: > "$ALL"

echo "== 생성된 .nft 구조(kr)"
reset; as $KRIP set server kr; chk "set server kr: rc 0" bash -c "[ $RC = 0 ]"; as $KRIP confirm server >/dev/null
chk "생성 파일: 생성물·직접 수정 금지 주석, 표 원자 교체(add·delete·table 순)" python3 - "$NFTF" <<'PY'
import sys
L = open(sys.argv[1]).read().splitlines()
assert "직접 수정" in L[0], L[0]
body = [l for l in L if l and not l.startswith("#")]
assert body[:3] == ["add table inet tst_geo", "delete table inet tst_geo", "table inet tst_geo {"], body[:3]
PY
chk "집합 4개(v4·v6, geo·allow)·flags interval·auto-merge(geo)" python3 - "$NFTF" <<'PY'
import re, sys
t = open(sys.argv[1]).read()
for n, ty in (("geo4", "ipv4_addr"), ("allow4", "ipv4_addr"), ("geo6", "ipv6_addr"), ("allow6", "ipv6_addr")):
    m = re.search(r"set %s \{\n\t\ttype %s; flags interval;( auto-merge;)?\n" % (n, ty), t); assert m, n
    assert n.startswith("geo") == bool(m.group(1)), n
PY
chk "geo 집합에 KR v4·v6 대역, 다른 나라(JP·US)는 없음" python3 - "$NFTF" <<'PY'
import re, sys
t = open(sys.argv[1]).read()
g4 = re.search(r"set geo4 \{.*?elements = \{(.*?)\}\n\t\}", t, re.S).group(1); g6 = re.search(r"set geo6 \{.*?elements = \{(.*?)\}\n\t\}", t, re.S).group(1)
assert "1.11.0.0/16" in g4 and "2001:200::/35" in g6
assert "1.0.16.0/20" not in g4 and "3.0.0.0/10" not in g4
PY
chk "allow 집합: 루프백·사설망·fc00::/7·ADMIN_CIDRS·GEO_ALLOW_CIDRS 항상 포함" python3 - "$NFTF" <<'PY'
import re, sys
t = open(sys.argv[1]).read()
a4 = re.search(r"set allow4 \{.*?elements = \{(.*?)\}\n\t\}", t, re.S).group(1); a6 = re.search(r"set allow6 \{.*?elements = \{(.*?)\}\n\t\}", t, re.S).group(1)
for n in ("127.0.0.0/8", "10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "198.51.100.0/24", "203.0.113.7/32"): assert n in a4, n
for n in ("::1/128", "fc00::/7"): assert n in a6, n
PY
chk "input 체인: 보호 포트 22 — geo4·allow4·geo6·allow6 accept 후 drop(IPv6 포함)" python3 - "$NFTF" <<'PY'
import re, sys
t = open(sys.argv[1]).read(); c = re.search(r"\tchain input \{\n(.*?)\n\t\}\n", t, re.S).group(1)
assert "hook input priority -5; policy accept;" in c and "ct state established,related accept" in c
rules = [l.strip() for l in c.splitlines() if l.strip().startswith("tcp dport")]
assert rules == ["tcp dport { 22 } ip saddr @geo4 accept", "tcp dport { 22 } ip saddr @allow4 accept", "tcp dport { 22 } ip6 saddr @geo6 accept", "tcp dport { 22 } ip6 saddr @allow6 accept", "tcp dport { 22 } drop"], rules
PY
chk "forward 체인: docker 게시 포트(2022·8080, 127.0.0.1 바인딩은 제외)를 ct original proto-dst 로 같은 판정" python3 - "$NFTF" <<'PY'
import re, sys
t = open(sys.argv[1]).read(); c = re.search(r"\tchain forward \{\n(.*?)\n\t\}\n", t, re.S).group(1)
assert "hook forward priority -5; policy accept;" in c
m = "ct status dnat ct original protocol tcp ct original proto-dst { 2022, 8080 }"
rules = [l.strip() for l in c.splitlines() if l.strip().startswith("ct status")]
assert rules == [m + " ip saddr @geo4 accept", m + " ip saddr @allow4 accept", m + " ip6 saddr @geo6 accept", m + " ip6 saddr @allow6 accept", m + " drop"], rules
assert "5432" not in t
PY
chk "닫는 중괄호는 새 줄(drop 줄이 } 로 끝나지 않음)·중괄호 균형·체인 닫힘은 단독 줄" python3 - "$NFTF" <<'PY'
import sys
t = open(sys.argv[1]).read(); L = t.splitlines()
for l in L:
    if "drop" in l: assert l.rstrip().endswith("drop"), l
assert t.count("{") == t.count("}") and L[-1] == "}", L[-1]
assert L.count("\t}") == 6          # set 4 + chain 2
PY
chk "nft 파일에 site.env 비밀·도메인이 없다" bash -c "! grep -qE 'abc def|example.org' '$NFTF'"
RN=$(PATH=/usr/sbin:/usr/bin:/sbin:/bin command -v nft || true)
if [ -n "$RN" ]; then
  out=$("$RN" -c -f "$NFTF" 2>&1); r=$?
  if [ $r = 0 ]; then ok "호스트 nft -c -f 문법 검사 통과"; elif grep -qiE 'permission|operation not permitted' <<<"$out"; then echo "  건너뜀: nft -c -f 는 이 환경에서 권한이 없다"; else ng "호스트 nft -c -f 문법 검사 실패: $out"; fi
else echo "  건너뜀: 이 호스트에 nft 가 없어 문법 검사(nft -c -f)는 하지 못했다 — VM 에서 확인"; fi
reset; printf 'DOMAIN=e.org\nADMIN_CIDRS="198.51.100.0/24"\nSSH_PORT=2200\n' > "$SITE"; echo "22 2200" > "$FK/sshport"; : > "$FK/dockerps"
as $KRIP set server kr >/dev/null; as $KRIP confirm server >/dev/null; chk "포트: sshd -T ∪ SSH_PORT(22·2200), 게시 포트 없으면 forward 체인 없음" bash -c "[ $RC = 0 ] && grep -qF 'tcp dport { 22, 2200 } drop' '$NFTF' && ! grep -q 'chain forward' '$NFTF'"

echo "== 타이머 먼저 → 문법 검사 → 적재 순서, 확정 대기"
reset; BASE=$(snap); : > "$CL"; as $KRIP set server kr; chk "rc 0·안내에 confirm 명령" bash -c "[ $RC = 0 ] && grep -q 'tst-geo confirm server' '$FR/out' && grep -q 120 '$FR/out'"
chk "호출 순서: systemd-run → nft -c -f → nft -f (가짜 명령 기록)" python3 - "$CL" <<'PY'
import sys
L = [" ".join(l.split()[:2]) for l in open(sys.argv[1]).read().splitlines()]
i = L.index("systemd-run --quiet"); c = L.index("nft -c"); f = L.index("nft -f")
assert i < c < f, L
PY
chk "타이머 인자: --unit=$TU·--on-active=120s·rollback server --auto" bash -c "grep '^systemd-run' '$CL' | grep -q -- '--unit=$TU' && grep '^systemd-run' '$CL' | grep -q -- '--on-active=120s' && grep '^systemd-run' '$CL' | grep -q 'tst-geo rollback server --auto'"
chk "확정 전: 표 적재됨·타이머 대기·부팅 유닛 아직 안 켬·site.env 모드 불변·대기 상태 파일 0600" bash -c "[ -e '$FK/table' ] && [ -e '$FK/timer' ] && [ ! -e '$FK/enabled' ] && ! grep -q GEO_SERVER '$SITE' && [ \"\$(stat -c %a '$PEND')\" = 600 ]"
as $KRIP status --json; chk "status: 확정 대기 — timer_pending·pending·표 있음·원소 수·보호 포트·경고" python3 - "$FR/out" <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); s = d["server"]
assert s["mode"] == "world" and s["table_exists"] and s["timer_pending"] and s["pending"] and not s["ssh_port_conflict"], s
assert s["protected_ports"]["input"] == [22] and s["protected_ports"]["forward"] == [2022, 8080], s["protected_ports"]
assert all(s["elements"][k] > 0 for k in ("geo4", "geo6", "allow4", "allow6")), s["elements"]
assert any("확정 대기" in p for p in d["problems"]), d["problems"]
PY
as $KRIP set server kr+ --countries JP; chk "대기 중 다른 변경은 거부(rc 2)" bash -c "[ $RC = 2 ] && grep -q '확정 대기' '$FR/out'"
: > "$CL"; as $KRIP confirm server; chk "confirm: rc 0" bash -c "[ $RC = 0 ]"
chk "  └ 타이머 해제·부팅 유닛 enable·대기 상태 삭제" bash -c "[ ! -e '$FK/timer' ] && [ -e '$FK/enabled' ] && [ ! -e '$PEND' ] && grep -q 'systemctl stop $TU.timer' '$CL' && grep -q 'systemctl enable $BU' '$CL'"
chk "  └ site.env: GEO_SERVER_MODE=kr, 다른 키(비밀 포함) 그대로, 백업 있음" bash -c "grep -qx 'GEO_SERVER_MODE=kr' '$SITE' && grep -q 'SECRET_X=abc def' '$SITE' && grep -q 'GEO_ALLOW_CIDRS=203.0.113.7/32' '$SITE' && ls '$FR'/etc/tst/site.env.bak.geo-* >/dev/null"
as $KRIP confirm server; chk "대기 없이 confirm 은 rc 1" bash -c "[ $RC = 1 ]"
as $KRIP status --json; chk "status: 확정 뒤 mode=kr·pending 없음·nft 파일 일치·문제 없음" python3 - "$FR/out" <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); s = d["server"]
assert s["mode"] == "kr" and s["countries"] == ["KR"] and s["table_exists"] and not s["pending"] and not s["timer_pending"] and s["in_sync"] and s["unit_enabled"], s
assert d["ok"], d["problems"]
PY

echo "== 타이머 만료(rollback --auto)·rollback"
reset; as $KRIP set server kr >/dev/null; as $KRIP rollback server --auto; chk "대기 중 rollback --auto: 표 삭제·nft 파일 삭제·타이머 정리·상태 삭제·site.env 불변" bash -c "[ $RC = 0 ] && [ ! -e '$FK/table' ] && [ ! -e '$NFTF' ] && [ ! -e '$FK/timer' ] && [ ! -e '$PEND' ] && ! grep -q GEO_SERVER '$SITE' && grep -q 'nft delete table inet tst_geo' '$CL'"
reset; as $KRIP set server kr >/dev/null; as $KRIP confirm server >/dev/null; as $KRIP rollback server
chk "확정 뒤 rollback server: 표 삭제·유닛 disable·nft 파일 삭제·모드 world 복원(site.env 키 삭제)" bash -c "[ $RC = 0 ] && [ ! -e '$FK/table' ] && [ ! -e '$FK/enabled' ] && [ ! -e '$NFTF' ] && ! grep -q GEO_SERVER '$SITE' && grep -q 'SECRET_X=abc def' '$SITE'"
as $KRIP rollback server; chk "rollback 멱등(rc 0)" bash -c "[ $RC = 0 ]"
reset; as $KRIP set server kr+ --countries JP >/dev/null; as $KRIP confirm server >/dev/null; cp "$NFTF" "$FR/prev.nft"; as $KRIP set server kr >/dev/null
chk "kr+ → kr 는 좁히는 방향: 타이머·확정 대기·확정본(NFTF)은 불변·새 규칙은 pending 파일에만" bash -c "[ -e '$FK/timer' ] && [ -e '$PEND' ] && cmp -s '$FR/prev.nft' '$NFTF' && ! grep -qF 1.0.16.0/20 '$PNFT' && cmp -s '$PNFT' '$FK/loaded'"
as $KRIP rollback server --auto; chk "  └ 만료 롤백은 «직전 확정 상태» 로 복원(표 유지·nft 파일 = 이전·모드 kr+ 유지)" bash -c "[ $RC = 0 ] && [ -e '$FK/table' ] && cmp -s '$FR/prev.nft' '$NFTF' && cmp -s '$FR/prev.nft' '$FK/loaded' && grep -qx 'GEO_SERVER_MODE=kr+' '$SITE' && [ -e '$FK/enabled' ]"

echo "== 넓히는 방향은 즉시 반영(타이머·확정 불필요)"
reset; as $KRIP set server kr >/dev/null; as $KRIP confirm server >/dev/null; : > "$CL"; as $KRIP set server kr+ --countries jp,US
chk "kr → kr+ JP,US: rc 0·타이머 없음·대기 상태 없음" bash -c "[ $RC = 0 ] && ! grep -q '^systemd-run' '$CL' && [ ! -e '$PEND' ] && [ ! -e '$FK/timer' ]"
chk "  └ nft 파일에 JP·US 대역·site.env 반영·바로 적재" bash -c "grep -qF 1.0.16.0/20 '$NFTF' && grep -qF 3.0.0.0/10 '$NFTF' && grep -qx 'GEO_SERVER_COUNTRIES=JP,US' '$SITE' && grep -qx 'GEO_SERVER_MODE=kr+' '$SITE' && cmp -s '$NFTF' '$FK/loaded'"
: > "$CL"; as $KRIP set server world; chk "→ world: 즉시 표 삭제·유닛 disable·파일 삭제·키 삭제(타이머 없음)" bash -c "[ $RC = 0 ] && [ ! -e '$FK/table' ] && [ ! -e '$FK/enabled' ] && [ ! -e '$NFTF' ] && ! grep -q GEO_SERVER '$SITE' && ! grep -q '^systemd-run' '$CL'"
reset; as 8.8.8.8 set server world; chk "world → world 는 접속 IP 와 무관하게 통과(아무것도 막지 않음)" bash -c "[ $RC = 0 ]"

echo "== 거부 경로 5종 — 각각 아무것도 바꾸지 않는다(표·유닛·타이머·site.env·nft 파일)"
reset; printf 'DOMAIN=e.org\nADMIN_CIDRS="127.0.0.1/32"\nSSH_PORT=22\nMODULES="files"\nSECRET_X=abc def\n' > "$SITE"; BASE=$(snap); : > "$CL"
as $KRIP set server kr; chk "① ADMIN_CIDRS 가 비어 있음(루프백만) → rc 2" bash -c "[ $RC = 2 ] && grep -q ADMIN_CIDRS '$FR/out'"; chk "  └ 변경 0건" nochange
as $KRIP plan server kr --json; chk "  └ plan 도 같은 거부(ok=false·rc 2)" bash -c "[ $RC = 2 ] && [ \"\$(python3 -c \"import json; d=json.load(open('$FR/out')); print(d['ok'], any('ADMIN_CIDRS' in e for e in d['errors']))\")\" = 'False True' ]"
as $KRIP set server kr --console-ok; chk "  └ --console-ok(콘솔 접근 있음 명시)면 진행(rc 0)" bash -c "[ $RC = 0 ] && [ -e '$FK/table' ]"
reset; BASE=$(snap); : > "$CL"
as 8.8.8.8 set server kr; chk "② 내 접속 IP 가 새 허용 집합에 없음 → rc 2" bash -c "[ $RC = 2 ] && grep -q '허용 집합에 없' '$FR/out'"; chk "  └ 변경 0건" nochange
for o in --force --i-know-this-blocks-me; do as 8.8.8.8 set server kr $o; chk "  └ 우회 옵션 '$o' 은 존재하지 않음(rc 2)·변경 0건" bash -c "[ $RC = 2 ] && [ '$(snap)' = '$BASE' ]"; done
as $ADMINIP set server kr; chk "  └ 반대로 ADMIN_CIDRS 의 IP 는 통과(rc 0)" bash -c "[ $RC = 0 ]"
reset; BASE=$(snap); : > "$CL"
noip set server kr; chk "③ 접속 IP 판정 불가(SSH_CONNECTION 없음) → rc 2" bash -c "[ $RC = 2 ] && grep -q '판정 불가' '$FR/out'"; chk "  └ 변경 0건" nochange
mkdir -p "$(dirname "$SPSTATE")"; echo '{"phase": "applied"}' > "$SPSTATE"; BASE=$(snap); : > "$CL"
as $KRIP set server kr; chk "④ ssh-port 변경 진행 중(상태 파일) → rc 2" bash -c "[ $RC = 2 ] && grep -q 'ssh-port' '$FR/out'"; chk "  └ 변경 0건" nochange
as $KRIP status --json; chk "  └ status ssh_port_conflict=true" bash -c "[ \"\$(jq1 \"d['server']['ssh_port_conflict']\")\" = True ]"
rm -f "$SPSTATE"
python3 -c "
import fcntl,os,time
fd=os.open('$FR/run/tst-ssh-port.lock',os.O_RDWR|os.O_CREAT); fcntl.flock(fd,fcntl.LOCK_EX); open('$FK/lockheld','w').close(); time.sleep(4)" & LP=$!
for i in 1 2 3 4 5 6 7 8 9 10; do [ -e "$FK/lockheld" ] && break; sleep 0.3; done
BASE=$(snap); : > "$CL"; as $KRIP set server kr; chk "④' ssh-port 락을 다른 프로세스가 쥐고 있어도 rc 2" bash -c "[ $RC = 2 ] && grep -q 'ssh-port' '$FR/out'"; wait $LP; rm -f "$FK/lockheld"
as $KRIP status --json; chk "  └ 락이 풀리면 status ssh_port_conflict=false" bash -c "[ \"\$(jq1 \"d['server']['ssh_port_conflict']\")\" = False ]"
NOLIST=1 reset; BASE=$(snap); : > "$CL"
as $KRIP set server kr; chk "⑤ 대역 목록이 없음(set server 는 내려받지 않는다) → rc 2(빈 집합 = 모두 차단이 되지 않게)" bash -c "[ $RC = 2 ] && grep -q '대역 목록' '$FR/out' && [ ! -d '$GEO' ]"; chk "  └ 변경 0건" nochange
reset; : > "$GEO/KR.v4"; rm -f "$GEO/KR.v6"; BASE=$(snap); : > "$CL"; as $KRIP set server kr; chk "⑤' KR 대역 파일이 비어 있음 → rc 2" bash -c "[ $RC = 2 ] && grep -q '대역이 목록에 없' '$FR/out'"; chk "  └ 변경 0건" nochange
reset; touch "$FK/sshd_fail"; BASE=$(snap); : > "$CL"; as $KRIP set server kr; chk "보호 포트를 알 수 없음(sshd -T 실패) → rc 1" bash -c "[ $RC = 1 ] && grep -q 'sshd -T' '$FR/out'"; chk "  └ 변경 0건" nochange

echo "== 입력 검증(rc 2·변경 0건)"
reset; BASE=$(snap); : > "$CL"
for a in "set server|사용" "set server asia|world · kr" "set server kr+|지정해야" "set server kr --countries JP|kr+ 에서만" "set server kr+ --countries XX|알 수 없는" "set server kr --timeout 29|30" "set server kr --timeout 901|30" "set server kr --timeout abc|30" "set server kr --timeout|사용" "confirm|사용" "rollback|사용" "confirm web|사용" "status --console-ok|사용" "refresh --timeout 60|사용"; do
  t=${a%%|*}; m=${a#*|}; as $KRIP $t; chk "$t 거부(rc 2, '$m')" bash -c "[ $RC = 2 ] && grep -q -- '$m' '$FR/out'"
done
chk "  └ 변경 0건" nochange
as $KRIP set server kr --timeout 45 >/dev/null; chk "--timeout 45 → --on-active=45s" grep -q -- '--on-active=45s' "$CL"

echo "== 실패 시 원복"
reset; BASE=$(snap); : > "$CL"; touch "$FK/run_fail"; as $KRIP set server kr; chk "타이머를 걸지 못하면 rc 1·적재하지 않음(nft 호출 없음)·변경 0건" bash -c "[ $RC = 1 ] && ! grep -q '^nft' '$CL' && [ '$(snap)' = '$BASE' ]"
reset; BASE=$(snap); : > "$CL"; touch "$FK/nft_c_fail"; as $KRIP set server kr; chk "문법 검사 실패 → rc 1·적재 안 함·타이머 해제·nft 파일·대기 상태 원복" bash -c "[ $RC = 1 ] && ! grep -q '^nft -f' '$CL' && [ ! -e '$FK/timer' ] && [ ! -e '$NFTF' ] && [ ! -e '$PEND' ] && [ '$(snap)' = '$BASE' ] && grep -q 'systemctl stop $TU.timer' '$CL'"
reset; BASE=$(snap); : > "$CL"; touch "$FK/nft_f_fail"; as $KRIP set server kr; chk "적재 실패 → rc 1·타이머 해제·nft 파일·대기 상태 원복·표 없음" bash -c "[ $RC = 1 ] && [ ! -e '$FK/timer' ] && [ ! -e '$NFTF' ] && [ ! -e '$PEND' ] && [ ! -e '$FK/table' ] && [ '$(snap)' = '$BASE' ] && grep -q '적재 실패' '$FR/out'"
reset; as $KRIP set server kr >/dev/null; as $KRIP confirm server >/dev/null; cp "$SITE" "$FR/site.good"; cp "$NFTF" "$FR/nft.good"; touch "$FK/nft_f_fail"; as $KRIP set server kr+ --countries JP
chk "넓히는 방향 적재 실패 → rc 1·site.env·nft 파일 이전 상태로 복구" bash -c "[ $RC = 1 ] && cmp -s '$FR/site.good' '$SITE' && cmp -s '$FR/nft.good' '$NFTF'"; rm -f "$FK/nft_f_fail"
reset; touch "$FK/enable_fail"; as $KRIP set server kr >/dev/null; as $KRIP confirm server; chk "confirm 때 유닛 enable 실패 → rc 1·타이머 유지(곧 롤백)·site.env 불변" bash -c "[ $RC = 1 ] && [ -e '$FK/timer' ] && ! grep -q GEO_SERVER '$SITE'"
reset; as $KRIP set server kr >/dev/null; touch "$FK/nft_del_fail"; as $KRIP rollback server --auto; chk "rollback 중 nft delete 실패 → rc 1·대기 상태 유지(재시도 가능)" bash -c "[ $RC = 1 ] && [ -e '$PEND' ]"

echo "== plan server(변경 0건)"
reset; BASE=$(snap); : > "$CL"
as $KRIP plan server kr --json; chk "plan: ok·좁히는 방향·내 접속 허용·막히는 포트 목록(input 22 · forward 2022,8080)" python3 - "$FR/out" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
assert d["ok"] and d["narrowing"] and d["client_ip"] == "1.11.0.5" and d["client_allowed"] is True and not d["errors"], d
assert d["blocked_ports"]["input"] == [22] and d["blocked_ports"]["forward"] == [2022, 8080] and d["timeout"] == 120, d
PY
as 8.8.8.8 plan server kr --json; chk "plan: 내 접속(해외 IP) 차단 → client_allowed=false·errors·rc 2" bash -c "[ $RC = 2 ] && [ \"\$(jq1 \"d['client_allowed'], d['ok'], len(d['errors'])\")\" = 'False False 1' ]"
as $KRIP plan server kr; chk "plan 텍스트: 보호 포트·접속 IP 허용 표시" bash -c "grep -q '22' '$FR/out' && grep -q '2022' '$FR/out' && grep -q '허용' '$FR/out'"
as $KRIP set server kr --plan; chk "set --plan 도 rc 0" bash -c "[ $RC = 0 ]"; chk "  └ 변경 0건" nochange
reset; as $KRIP set server kr >/dev/null; as $KRIP confirm server >/dev/null; as $KRIP plan server kr+ --countries JP --json; chk "kr → kr+ plan: narrowing=false(확정 불필요)" bash -c "[ \"\$(jq1 \"d['narrowing']\")\" = False ]"
NOLIST=1 reset; BASE=$(snap); : > "$CL"; as $KRIP plan server kr --json; chk "목록 없음: plan 은 list_missing=true(내려받지 않음·변경 0건)" bash -c "[ \"\$(jq1 \"d['list_missing']\")\" = True ] && [ ! -d '$GEO' ]"; chk "  └ 변경 0건" nochange

echo "== apply server(재생성: ssh-port 포트 변경 따라가기)"
reset; as $KRIP set server kr >/dev/null; as $KRIP confirm server >/dev/null; : > "$CL"
echo 2222 > "$FK/sshport"; sed -i 's/^SSH_PORT=22$/SSH_PORT=2222/' "$SITE"
noip apply server
chk "포트 22 → 2222: apply server rc 0(타이머 없음)·보호 포트가 2222 로·바로 적재" bash -c "[ $RC = 0 ] && ! grep -q '^docker' '$CL'  && grep -qF 'tcp dport { 2222 } drop' '$NFTF' && ! grep -qF 'tcp dport { 22 }' '$NFTF' && ! grep -q '^systemd-run' '$CL' && cmp -s '$NFTF' '$FK/loaded'"
as $KRIP status --json; chk "  └ status: 보호 포트 2222·일치·ok" bash -c "[ \"\$(jq1 \"d['server']['protected_ports']['input'], d['server']['in_sync'], d['ok']\")\" = '[2222] True True' ]"
echo 22 > "$FK/sshport"; sed -i 's/^SSH_PORT=2222$/SSH_PORT=22/' "$SITE"; as $KRIP status --json; chk "포트가 다시 바뀌면 status 가 «nft 파일이 낡음» 경고" bash -c "python3 -c \"import json; d=json.load(open('$FR/out')); assert not d['server']['in_sync'] and any('apply server' in p for p in d['problems']), d\""
mkdir -p "$(dirname "$SPSTATE")"; echo '{}' > "$SPSTATE"; BASE=$(snap); : > "$CL"; as $KRIP apply server; chk "ssh-port 진행 중이면 apply server 거부(rc 2)" bash -c "[ $RC = 2 ] && grep -q 'ssh-port' '$FR/out'"; chk "  └ 변경 0건" nochange; rm -f "$SPSTATE"
rm -f "$FK/table"; BASE=$(snap); : > "$CL"; as $KRIP apply server; chk "표가 없으면 apply server 거부(rc 2: set server 로 적용)" bash -c "[ $RC = 2 ] && grep -q 'set server' '$FR/out'"; chk "  └ 변경 0건" nochange
reset; BASE=$(snap); : > "$CL"; as $KRIP apply server; chk "world 에서 apply server 는 아무것도 하지 않음(rc 0)" bash -c "[ $RC = 0 ]"; chk "  └ 변경 0건" nochange

echo "== H1: 확정 대기 중 부팅 유닛이 읽는 확정본은 바뀌지 않는다"
UF0="$R/host/systemd/tst-geo-server.service"
reset; as $KRIP set server kr >/dev/null
chk "world → kr 대기 중: 확정본(geo-server.nft) 없음·새 규칙은 pending 파일에만·적재도 pending 파일로" bash -c "[ ! -e '$NFTF' ] && [ -e '$PNFT' ] && cmp -s '$PNFT' '$FK/loaded' && grep -q 'nft -f $PNFT' '$CL'"
chk "  └ 유닛 ExecStart·ConditionPathExists 는 확정본(geo-server.nft)만 읽는다(pending 은 읽지 않음)" bash -c "grep -q '^ExecStart=.*geo-server.nft\$' '$UF0' && ! grep -q pending '$UF0'"
as $KRIP status --json; chk "재부팅 시뮬레이션(타이머 사라짐): 올라올 확정본이 없고(= 표 없음 = world), status 는 «타이머 없는 확정 대기» 를 경고" bash -c "rm -f '$FK/timer'; [ ! -e '$NFTF' ]; as_dummy=1; true"
as $KRIP status --json; chk "  └ status 경고" bash -c "python3 -c \"import json; d=json.load(open('$FR/out')); assert any('타이머가 없' in p for p in d['problems']), d\""
reset; as $KRIP set server kr >/dev/null; as $KRIP confirm server >/dev/null; chk "confirm: pending → 확정본으로 교체(pending 삭제·확정본 = 적재본)" bash -c "[ ! -e '$PNFT' ] && [ -e '$NFTF' ] && cmp -s '$NFTF' '$FK/loaded'"
reset; as $KRIP set server kr >/dev/null; as $KRIP rollback server --auto >/dev/null; chk "롤백: pending 파일 정리" bash -c "[ ! -e '$PNFT' ] && [ ! -e '$NFTF' ]"

echo "== H2: apply server(재생성)는 보호 포트만 바꾸고 허용 집합은 확정본 그대로"
reset; as $KRIP set server kr >/dev/null; as $KRIP confirm server >/dev/null
python3 - "$NFTF" > "$FR/sets.before" <<'PY'
import re, sys
print(re.findall(r"(set \w+ \{.*?\n\t\}\n)", open(sys.argv[1]).read(), re.S))
PY
sed -i 's/^ADMIN_CIDRS=.*/ADMIN_CIDRS="203.0.114.0\/24"/; s/^GEO_ALLOW_CIDRS=.*/GEO_ALLOW_CIDRS=203.0.115.9\/32/' "$SITE"; rm -f "$GEO/manifest.json"
echo 2222 > "$FK/sshport"; sed -i 's/^SSH_PORT=22$/SSH_PORT=2222/' "$SITE"; : > "$CL"
noip apply server
python3 - "$NFTF" > "$FR/sets.after" <<'PY'
import re, sys
print(re.findall(r"(set \w+ \{.*?\n\t\}\n)", open(sys.argv[1]).read(), re.S))
PY
chk "ADMIN/예외 목록이 바뀌고 목록 파일이 없어져도 apply server 는 rc 0·집합은 확정본 그대로·포트만 2222" bash -c "[ $RC = 0 ] && cmp -s '$FR/sets.before' '$FR/sets.after' && grep -qF 'tcp dport { 2222 } drop' '$NFTF' && ! grep -q '203.0.114.0' '$NFTF' && ! grep -q '203.0.115.9' '$NFTF'"
chk "  └ 게시(forward) 포트도 확정본 그대로(docker ps 를 부르지 않음)" bash -c "grep -qF 'proto-dst { 2022, 8080 }' '$NFTF' && ! grep -q '^docker' '$CL'"
as $KRIP status --json; chk "  └ status: server_allow_pending=true(다음 set server 때 반영)" bash -c "[ \"\$(jq1 \"d['server']['server_allow_pending']\")\" = True ]"
rm -f "$NFTF"; BASE=$(snap); : > "$CL"; noip apply server; chk "확정본이 없으면 apply server 거부(rc 2)" bash -c "[ $RC = 2 ]"; chk "  └ 변경 0건" nochange

echo "== H3·M1: 자동 롤백은 락을 오래 기다리고, 대기가 없으면 아무것도 하지 않는다"
reset; as $KRIP set server kr >/dev/null
python3 -c "
import fcntl,os,time
fd=os.open('$FR/run/tst-geo-server.lock',os.O_RDWR|os.O_CREAT); fcntl.flock(fd,fcntl.LOCK_EX); open('$FK/lockheld','w').close(); time.sleep(3)" & LP=$!
for i in 1 2 3 4 5 6 7 8 9 10; do [ -e "$FK/lockheld" ] && break; sleep 0.3; done
T0=$(date +%s); as $KRIP rollback server --auto; T1=$(date +%s); wait $LP; rm -f "$FK/lockheld"
chk "락을 다른 프로세스가 3초 쥐고 있어도 rollback --auto 는 기다렸다가 롤백한다(rc 0·표 삭제)" bash -c "[ $RC = 0 ] && [ $((T1-T0)) -ge 2 ] && [ ! -e '$FK/table' ] && [ ! -e '$PEND' ]"
reset; : > "$CL"; as $KRIP rollback server --auto; chk "대기 상태가 없으면 rollback --auto 는 no-op(rc 0)·nft·유닛 호출 없음" bash -c "[ $RC = 0 ] && ! grep -qE '^(nft|systemctl disable)' '$CL'"
reset; as $KRIP set server kr >/dev/null; as $KRIP confirm server >/dev/null; : > "$CL"; as $KRIP rollback server --auto; chk "확정된 뒤 타이머가 늦게 떠도(--auto) 확정된 규칙을 지우지 않는다" bash -c "[ $RC = 0 ] && [ -e '$FK/table' ] && [ -e '$NFTF' ] && grep -qx 'GEO_SERVER_MODE=kr' '$SITE'"
reset; as $KRIP set server kr >/dev/null; : > "$CL"; as $KRIP confirm server >/dev/null
chk "confirm 은 타이머뿐 아니라 이미 시작된 .service 도 stop 한다" grep -q 'systemctl stop tst-geo-server-rollback.timer tst-geo-server-rollback.service' "$CL"
reset; as $KRIP set server kr >/dev/null; : > "$CL"; as $KRIP rollback server >/dev/null; chk "rollback 은 자기 .service 를 stop 하지 않는다(자살 방지)" bash -c "! grep -q 'rollback.service' '$CL'"
reset; as $KRIP set server kr >/dev/null; BASE=$(snap); : > "$CL"; as $KRIP set server kr+ --countries JP; chk "set server 는 대기 상태를 sshd -T·docker ps 보다 먼저 검사한다(두 명령 호출 없음)" bash -c "[ $RC = 2 ] && ! grep -qE '^(sshd|docker)' '$CL'"

echo "== M2: 손상된 pending 은 롤백을 중단한다(제한 해제로 진행하지 않음)"
reset; as $KRIP set server kr >/dev/null; echo '{broken' > "$PEND"; : > "$CL"; as $KRIP rollback server --auto
chk "손상 pending → rc 1·표 그대로·nft delete 호출 없음" bash -c "[ $RC = 1 ] && [ -e '$FK/table' ] && ! grep -q '^nft delete' '$CL' && grep -q '손상' '$FR/out'"

echo "== M3: confirm·rollback 은 geo-lib 가 없어도 돈다"
reset; as $KRIP set server kr >/dev/null; mv "$FR/opt/tst/scripts/tst-geo-lib.py" "$FR/lib.bak"
as $KRIP rollback server --auto; chk "lib 없음: rollback --auto rc 0·표 삭제" bash -c "[ $RC = 0 ] && [ ! -e '$FK/table' ]"
mv "$FR/lib.bak" "$FR/opt/tst/scripts/tst-geo-lib.py"; reset; as $KRIP set server kr >/dev/null; mv "$FR/opt/tst/scripts/tst-geo-lib.py" "$FR/lib.bak"
as $KRIP confirm server; chk "lib 없음: confirm rc 0" bash -c "[ $RC = 0 ] && [ -e '$NFTF' ]"; mv "$FR/lib.bak" "$FR/opt/tst/scripts/tst-geo-lib.py"

echo "== M4: 타이머 전에 reset-failed"
reset; as $KRIP set server kr >/dev/null; chk "systemctl reset-failed(.service·.timer) 가 systemd-run 보다 먼저" python3 - "$CL" <<'PY'
import sys
L = open(sys.argv[1]).read().splitlines()
i = next(n for n, l in enumerate(L) if l.startswith("systemctl reset-failed") and "tst-geo-server-rollback.service" in l and "tst-geo-server-rollback.timer" in l)
assert i < next(n for n, l in enumerate(L) if l.startswith("systemd-run")), L
PY

echo "== 롤백 타이머 정밀도(AccuracySec=1s)"
reset; as $KRIP set server kr >/dev/null; chk "geo: systemd-run 에 --timer-property=AccuracySec=1s" bash -c "grep '^systemd-run' '$CL' | grep -q -- '--timer-property=AccuracySec=1s'"

echo "== M5: 내 접속 IP 판정(SSH_CONNECTION·who 교차 확인)"
reset; BASE=$(snap); : > "$CL"; echo "alice pts/0 2026-11-29 10:00 (8.8.8.8)" > "$FK/who"; as $KRIP set server kr
chk "SSH_CONNECTION(한국)과 who(해외)가 다르면 거부(rc 2)" bash -c "[ $RC = 2 ] && grep -q '달라' '$FR/out'"; chk "  └ 변경 0건" nochange
echo "alice pts/0 2026-11-29 10:00 ($KRIP)" > "$FK/who"; as $KRIP set server kr; chk "둘이 같으면 통과(rc 0)" bash -c "[ $RC = 0 ]"
reset; echo "alice pts/0 2026-11-29 10:00 ($KRIP)" > "$FK/who"; noip set server kr; chk "SSH_CONNECTION 이 없어도 who 로 판정하면 통과(rc 0)" bash -c "[ $RC = 0 ]"
reset; echo "alice pts/0 2026-11-29 10:00 (8.8.8.8)" > "$FK/who"; BASE=$(snap); : > "$CL"; noip set server kr; chk "who 만 있고 해외 IP 면 허용 집합 밖이라 거부(rc 2)" bash -c "[ $RC = 2 ] && grep -q '허용 집합에 없' '$FR/out'"
reset; echo "alice tty1 2026-11-29 10:00" > "$FK/who"; BASE=$(snap); : > "$CL"; noip set server kr; chk "who 에 IP 가 없으면(콘솔) 판정 불가 → 거부" bash -c "[ $RC = 2 ] && grep -q '판정 불가' '$FR/out'"

echo "== M6: geo 는 ssh-port 락을 작업 내내 쥔다"
chk "도구가 ssh-port 락(LOCK_EX)을 잡는다(④' 시험이 실제 경합을 확인)" bash -c "grep -q 'SSHPORT_LOCK' '$TOOL' && grep -q 'LOCK_EX' '$TOOL'"

echo "== M7: B 가 켜져 있을 때 예외 목록 변경은 자동 반영하지 않고 알린다"
reset; as $KRIP set server kr >/dev/null; as $KRIP confirm server >/dev/null; cp "$NFTF" "$FR/nft.m7"; as $KRIP allow 203.0.113.9
chk "allow: 출력에 «다음 set server 때 반영» 안내·B 규칙 파일 불변" bash -c "[ $RC = 0 ] && grep -q 'set server' '$FR/out' && cmp -s '$FR/nft.m7' '$NFTF'"
as $KRIP status --json; chk "  └ status server_allow_pending=true" bash -c "[ \"\$(jq1 \"d['server']['server_allow_pending']\")\" = True ]"
reset; tool allow 203.0.113.9; chk "B 가 꺼져 있으면(world) 안내 없음" bash -c "! grep -q 'set server' '$FR/out'"
reset; as $KRIP set server kr >/dev/null; as $KRIP confirm server >/dev/null; as 203.0.113.7 unallow 203.0.113.7 --plan --json
chk "unallow --plan: B 에서 내 접속 IP 가 빠지면 server_client_allowed=false 로 경고" bash -c "[ \"\$(jq1 \"d['server_client_allowed']\")\" = False ]"

echo "== M8: 넓히기는 새 허용 집합이 현재 집합을 완전히 포함하고 포트가 늘지 않을 때만"
reset; as $KRIP set server kr+ --countries JP >/dev/null; as $KRIP confirm server >/dev/null; sed -i 's/^ADMIN_CIDRS=.*/ADMIN_CIDRS="203.0.114.0\/24"/' "$SITE"; : > "$CL"
as $KRIP set server kr+ --countries JP; chk "국가는 같아도 허용 집합이 줄면(ADMIN 대역 제거) 좁히기: 타이머·확정 대기" bash -c "[ $RC = 0 ] && grep -q '^systemd-run' '$CL' && [ -e '$PEND' ]"
reset; as $KRIP set server kr >/dev/null; as $KRIP confirm server >/dev/null; printf '0.0.0.0:2022->22/tcp\n0.0.0.0:8080->80/tcp\n0.0.0.0:9090->90/tcp\n' > "$FK/dockerps"; : > "$CL"
as $KRIP set server kr+ --countries JP; chk "보호 포트가 늘면(9090 게시) 국가를 넓혀도 좁히기: 타이머·확정 대기" bash -c "[ $RC = 0 ] && grep -q '^systemd-run' '$CL' && [ -e '$PEND' ]"
reset; as $KRIP set server kr >/dev/null; as $KRIP confirm server >/dev/null; : > "$CL"; as $KRIP set server kr; chk "같은 설정 재적용(집합·포트 동일)은 넓히기 취급: 타이머 없음" bash -c "[ $RC = 0 ] && ! grep -q '^systemd-run' '$CL'"

echo "== L1: ADMIN_CIDRS 가 사설망·루프백뿐이면 «비어 있음»"
reset; sed -i 's/^ADMIN_CIDRS=.*/ADMIN_CIDRS="10.0.0.0\/8 192.168.0.0\/16 127.0.0.1\/32"/' "$SITE"; BASE=$(snap); : > "$CL"; as $KRIP set server kr
chk "사설망뿐 → rc 2(ADMIN_CIDRS)" bash -c "[ $RC = 2 ] && grep -q ADMIN_CIDRS '$FR/out'"; chk "  └ 변경 0건" nochange

echo "== L6: refresh --auto 는 서버 모드가 켜져 있으면 웹이 world 여도 갱신"
reset; as $KRIP set server kr >/dev/null; as $KRIP confirm server >/dev/null; tool refresh --auto --json; chk "서버≠world·웹 world → 갱신함(skipped 아님)" bash -c "[ $RC = 0 ] && ! grep -q skipped '$FR/out'"
reset; tool refresh --auto --json; chk "둘 다 world → skipped" bash -c "grep -q skipped '$FR/out'"

echo "== doctor 용 status 경고(모드≠world)"
reset; as $KRIP set server kr >/dev/null; as $KRIP confirm server >/dev/null; rm -f "$FK/table"; as $KRIP status --json
chk "모드≠world 인데 표가 없음 → 경고" bash -c "python3 -c \"import json; d=json.load(open('$FR/out')); assert not d['ok'] and any('표가 없' in p for p in d['problems']), d\""
reset; as $KRIP set server kr >/dev/null; as $KRIP confirm server >/dev/null; python3 - "$GEO/manifest.json" <<'PY'
import json, sys, time
m = json.load(open(sys.argv[1])); m["updated_ts"] = int(time.time()) - 40 * 86400; json.dump(m, open(sys.argv[1], "w"))
PY
as $KRIP status --json; chk "대역 목록 40일 → 서버 전체 경고" bash -c "python3 -c \"import json; d=json.load(open('$FR/out')); assert any('서버 전체' in p and '일 지났' in p for p in d['problems']), d\""
reset; as $KRIP set server kr >/dev/null; rm -f "$FK/timer"; as $KRIP status --json; chk "대기 상태인데 타이머가 없음 → 경고" bash -c "python3 -c \"import json; d=json.load(open('$FR/out')); assert any('타이머가 없' in p for p in d['problems']), d\""
as $KRIP confirm server; chk "  └ 타이머 없는 confirm 은 rc 1(rollback server 후 다시)" bash -c "[ $RC = 1 ]"
reset; as $KRIP status --json; chk "world: 서버 경고 없음·ok" bash -c "python3 -c \"import json; d=json.load(open('$FR/out')); assert d['ok'] and d['server']['mode']=='world', d\""
as $KRIP status; chk "status 텍스트에 서버 전체 줄" grep -q '서버 전체' "$FR/out"

echo "== 비밀 비출력·웹 기능 무영향"
chk "지금까지 모든 출력에 site.env 비밀(abc def)이 없다" bash -c "! grep -q 'abc def' '$ALL'"
reset; tool set web kr; chk "web 변경은 그대로 동작(rc 0)·nft·타이머는 건드리지 않음" bash -c "[ $RC = 0 ] && ! grep -qE '^(nft|systemd-run)' '$CL' && grep -qx 'GEO_WEB_MODE=kr' '$SITE'"

echo "== 통합: 유닛·doctor·85-units·승인표·문서"
UF="$R/host/systemd/tst-geo-server.service"
chk "부팅 유닛: Type=oneshot·RemainAfterExit·ExecStart=nft -f /etc/tst/geo-server.nft·생성물 주석" bash -c "grep -qx 'Type=oneshot' '$UF' && grep -qx 'RemainAfterExit=yes' '$UF' && grep -qE '^ExecStart=/usr/sbin/nft -f /etc/tst/geo-server.nft\$' '$UF' && grep -q '직접 수정' '$UF' && grep -q 'WantedBy=multi-user.target' '$UF'"
chk "doctor 가 서버 전체 모드·nftables.service enabled 경고(문법 통과)" bash -c "grep -q 'nftables.service' '$R/host/sbin/tst-doctor' && grep -q 'smode=' '$R/host/sbin/tst-doctor' && bash -n '$R/host/sbin/tst-doctor'"
chk "85-units.sh: 유닛은 GEO_SERVER_MODE 가 world 가 아닐 때만 enable·문법 통과" bash -c "grep -q 'geo-server.service' '$H/kit/stages/85-units.sh' && grep -q 'GEO_SERVER_MODE' '$H/kit/stages/85-units.sh' && bash -n '$H/kit/stages/85-units.sh'"
chk "AGENTS.md 승인표: geo set server·rollback server = 접속 불가 위험·콘솔 접근" bash -c "grep -E 'geo set server' '$H/kit/AGENTS.md' | grep -q '콘솔 접근' && grep -E 'rollback server' '$H/kit/AGENTS.md' | grep -q '접속 불가'"
chk "OPERATIONS.md: B 사용법·확정·롤백·ufw 직접 끄기 주의" bash -c "grep -q 'set server' '$H/kit/docs/OPERATIONS.md' && grep -q 'confirm server' '$H/kit/docs/OPERATIONS.md' && grep -q 'DOCKER-USER' '$H/kit/docs/OPERATIONS.md' && grep -q 'rollback server' '$H/kit/docs/OPERATIONS.md'"
chk "OPERATIONS.md: --console-ok 는 SSH 셸에서 콘솔 확보 선언·sudo 환경 보존 안내" bash -c "grep -q 'preserve-env=SSH_CONNECTION' '$H/kit/docs/OPERATIONS.md' && grep -q '콘솔을 확보' '$H/kit/docs/OPERATIONS.md'"
chk "도구에 우회 옵션(--force·i-know)이 없다" bash -c "! grep -qE 'i-know|--force' '$R/host/sbin/tst-geo'"
finish
