#!/usr/bin/env bash
# 회원 컨테이너 사이 차단(<접두어>-netiso, F2) 시험 — 가짜 docker·nft·systemctl(호출 기록)과 NETISO_* 환경변수만 쓴다. 실제 nft·docker·운영 경로 없음.
# 규칙 «문자열 생성»·상태 판정·롤백·doctor·85 단계·compose 고정 IP 일치를 확인한다. 실제 패킷 차단은 VM(rehearsal/security-f2-vm-test.sh)에서만 확인한다.
# 실행: bash kit/tests/netiso_test.sh
set -uo pipefail
source "$(dirname "$0")/admin_fake_lib.sh"
build_render "$T/r"; new_root "$T/r" "$T/fr"
TOOL="$R/host/sbin/tst-netiso"; LIB="$R/host/scripts/tst-netiso-lib.py"; DEF="$R/host/scripts/tst-netiso.default"
FK="$FR/fake"; CL="$FR/calls.log"; ETC="$FR/etc/tst"; mkdir -p "$FK"
cat > "$FR/bin/docker" <<EOF2
#!/bin/bash
echo "docker \$*" >> $CL
case "\$1" in
  network) n="\${@: -1}"; [ -e $FK/nonet-\$n ] && exit 1
    case "\$*" in *EnableIPv6*) echo "\$([ -e $FK/v6-\$n ] && echo true || echo false)|\$(cat $FK/subnet-\$n)";; *Containers*) cat $FK/ctrs-\$n 2>/dev/null; true;; esac;;
  inspect) n="\${@: -1}"; [ -e $FK/ip-\$n ] && cat $FK/ip-\$n || exit 1;;
esac
exit 0
EOF2
cat > "$FR/bin/nft" <<EOF2
#!/bin/bash
echo "nft \$*" >> $CL
case "\$1" in
  -c) [ -e $FK/nft_c_fail ] && { echo "Error: syntax error" >&2; exit 1; }; exit 0;;
  -f) [ -e $FK/nft_f_fail ] && { echo "Error: load failed" >&2; exit 1; }; touch $FK/table; exit 0;;
  list) [ -e $FK/table ] || { echo "Error: No such file or directory" >&2; exit 1; }
    printf 'table bridge tst_netiso {\n\tchain forward {\n\t\ttype filter hook forward priority %s; policy accept;\n\t\tip saddr 172.18.0.0/16 ip daddr 172.18.0.0/16 counter packets 5 bytes 300 drop\n\t\tip saddr 172.24.0.0/16 ip daddr 172.24.0.0/16 counter packets 2 bytes 100 drop\n\t}\n}\n' "\$(cat $FK/prio 2>/dev/null || echo filter)";;
  delete) [ -e $FK/table ] || { echo "Error: No such file or directory" >&2; exit 1; }; rm -f $FK/table;;
esac
EOF2
cat > "$FR/bin/systemctl" <<EOF2
#!/bin/bash
echo "systemctl \$*" >> $CL
case "\$1" in is-enabled) [ -e "$FK/en-\$2" ];; enable) touch "$FK/en-\$2";; disable) rm -f "$FK/en-\$2";; esac
EOF2
chmod +x "$FR/bin/docker" "$FR/bin/nft" "$FR/bin/systemctl"
export NETISO_ETC="$ETC" NETISO_DOCKER="$FR/bin/docker" NETISO_NFT="$FR/bin/nft" NETISO_SYSTEMCTL="$FR/bin/systemctl" NETISO_LIB="$LIB" NETISO_DEFAULT="$DEF" NETISO_LOCK="$FR/netiso.lock" NETISO_NOROOT=1
reset(){
  rm -rf "${FK:?}"/* "${ETC:?}"/*; : > "$CL"
  echo 172.18.0.0/16 > "$FK/subnet-tst-dev-net"; echo 172.24.0.0/16 > "$FK/subnet-db-clients"
  printf 'DOMAIN=example.org\nSECRET_X=abc def\n' > "$ETC/site.env"
}
tool(){ python3 "$TOOL" "$@" > "$FR/out" 2>&1; RC=$?; }
sum_(){ md5sum "$ETC/netiso.nft" 2>/dev/null | cut -d' ' -f1; }
# status/plan 의 JSON 에서 파이썬 식 하나를 평가한다(d = 파싱한 JSON)
js_(){ python3 -c "import json; d=json.load(open('$FR/out')); print($1)"; }

echo "== 규칙 문자열 생성(단위)"
python3 - "$LIB" "$DEF" > "$FR/unit.out" 2>&1 <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("nl", sys.argv[1]); L = importlib.util.module_from_spec(spec); spec.loader.exec_module(L)
rows, errs = L.parse_list(open(sys.argv[2]).read()); assert not errs and len(rows) == 5, (rows, errs)
nets = [("tst-dev-net", "172.18.0.0/16"), ("db-clients", "172.24.0.0/16")]
t = L.render("tst", rows, nets)
assert "priority filter" in t and "priority 0" not in t
assert t.startswith("add table bridge tst_netiso\ndelete table bridge tst_netiso\ntable bridge tst_netiso {")
assert "elements = { 172.18.255.2 . 3400, 172.18.255.3 . 3410, 172.18.255.5 . 3431, 172.24.255.10 . 5432 }" in t, t
assert "set svc_src { type ipv4_addr . ipv4_addr . inet_service; elements = { 172.18.255.5 . 172.18.255.4 . 11235 } }" in t, t
# 1.8.3 I1(기존 단언 변경 — 이유: 출발지·목적지 «둘 다 같은 서브넷» 조건은 출발지 위조·게이트웨이 헤어핀으로 우회돼 saddr/daddr 를 따로 막도록 규칙 형태를 바꿨다)
assert t.count("counter drop") == 4 and "ip saddr 172.18.0.0/16 counter drop" in t and "ip daddr 172.18.0.0/16 counter drop" in t
assert "ip saddr 172.18.0.0/16 ip daddr" not in t and "ip saddr 172.24.0.0/16 counter drop" in t and "ip daddr 172.24.0.0/16 counter drop" in t
# 허용 목록 예외·established 는 DROP 보다 «앞» 에 있어야 정상 통신·허용 목록이 깨지지 않는다(가장 앞의 drop 보다 모든 accept 가 먼저)
first_drop = t.index("counter drop")
for acc in ("ct state established,related accept", "ip daddr . tcp dport @svc accept", "ip saddr . ip daddr . tcp dport @svc_src accept", "ether type != ip accept"): assert t.index(acc) < first_drop, acc
assert "ether type != ip accept" in t
# 1.9.0: IPv6 drop 이 체인 첫 규칙이고 순서는 ip6 drop → != ip accept → ct established
assert t.index("ether type ip6 drop") < t.index("ether type != ip accept") < t.index("ct state established,related accept") and "type filter hook forward priority filter; policy accept;\n\t\tether type ip6 drop" in t
t2 = L.render("tst", [], nets); assert "elements" not in t2
assert L.check_rows(rows, nets) == [] and L.check_rows([("x", "10.0.0.5", 80, None)], nets)
assert L.check_rows([("x", "172.18.255.4", 80, "10.1.1.1")], nets)
r, e = L.parse_list("a 1.2.3.4 80\nbad line\nb 300.1.1.1 80\nc 1.2.3.4 70000\nd 1.2.3.4 80 # 주석\n"); assert len(r) == 2 and len(e) == 3, (r, e)
assert L.parse_live("hook forward priority filter; policy") == (True, 0) and L.parse_live("hook forward priority -200;")[0] is True
assert L.parse_live("hook forward priority 0;")[0] is False
assert L.parse_live("counter packets 5 bytes 300 drop\ncounter packets 2 bytes 9 drop\ncounter packets 7 bytes 1 accept")[1] == 7
print("ok")
PY
chk "렌더: priority filter·원소·빈 집합·검사·파싱·live 해석(단위 단언)" grep -qx ok "$FR/unit.out"
grep -qx ok "$FR/unit.out" || cat "$FR/unit.out"

echo "== plan: 아무것도 바꾸지 않는다"
reset; tool plan --json
chk "plan: rc 0·규칙·허용 서비스 5개·파일 없음·nft 변경 호출 없음" bash -c "[ $RC = 0 ] && [ ! -e '$ETC/netiso.nft' ] && [ \"\$(python3 -c \"import json; d=json.load(open('$FR/out')); print(len(d['services']), 'priority filter' in d['rules'])\")\" = '5 True' ] && ! grep -qE '^nft (-f|delete)' '$CL' && ! grep -q NETISO '$ETC/site.env'"

echo "== apply"
reset; tool apply
chk "apply: rc 0·파일·nft -c 다음 nft -f·유닛 enable·NETISO=on" bash -c "[ $RC = 0 ] && grep -q 'priority filter' '$ETC/netiso.nft' && [ -e '$FK/table' ] && [ -e '$FK/en-tst-netiso.service' ] && grep -qx 'NETISO=on' '$ETC/site.env' && grep -q SECRET_X '$ETC/site.env' && [ \"\$(grep -E '^nft -(c|f) ' '$CL' | cut -c1-6 | tr '\n' ' ')\" = 'nft -c nft -f ' ]"
tool status --json
chk "status: 정상(ok·표·파일 일치·priority·막은 패킷 7)" bash -c "[ $RC = 0 ] && [ \"\$(python3 -c \"import json; d=json.load(open('$FR/out')); print(d['ok'], d['mode'], d['table_exists'], d['in_sync'], d['priority_ok'], d['drop_packets'], d['problems'])\")\" = 'True on True True True 7 []' ]"
touch "$FK/en-nftables.service"; tool status --json
chk "status: nftables.service 켜짐 → 문제로 표시" test "$(js_ "d['ok'], any('flush ruleset' in p for p in d['problems'])")" = "False True"
rm -f "$FK/en-nftables.service"
echo 0 > "$FK/prio"; tool status --json
chk "status 회귀: 훅이 priority 0 이면 priority_ok false + 우회 경고" test "$(js_ "d['priority_ok'], d['ok'], any('priority filter' in p for p in d['problems'])")" = "False False True"
rm -f "$FK/prio"
echo "# 손으로 고침" >> "$ETC/netiso.nft"; tool status --json
chk "status: 파일이 설정과 다르면 in_sync false" test "$(js_ "d['in_sync'], d['ok']")" = "False False"
tool apply; chk "apply 재실행: 손댄 파일을 다시 생성(멱등)" bash -c "[ $RC = 0 ] && ! grep -q 손으로 '$ETC/netiso.nft'"
rm -f "$FK/table"; tool status --json
chk "status: 표가 없으면(fail-open) table_exists false·ok false·«열려 있습니다»" test "$(js_ "d['table_exists'], d['ok'], any('열려 있습니다' in p for p in d['problems'])")" = "False False True"

echo "== 관리자 추가분(/etc/tst/netiso.list)"
reset; printf '# 추가\nmycache 172.18.255.20 6379\n' > "$ETC/netiso.list"; tool apply
chk "추가분이 규칙에 합쳐진다" bash -c "[ $RC = 0 ] && grep -q '172.18.255.20 . 6379' '$ETC/netiso.nft'"

echo "== 거부(rc 2, 파일 불변)"
reset; tool apply; S0=$(sum_); : > "$CL"
printf 'evil 10.9.9.9 80\n' > "$ETC/netiso.list"; tool apply
chk "서브넷 밖 IP → rc 2·파일 불변·nft 변경 없음" bash -c "[ $RC = 2 ] && [ '$S0' = \"\$(md5sum '$ETC/netiso.nft' | cut -d' ' -f1)\" ] && grep -q '밖입니다' '$FR/out' && ! grep -qE '^nft (-c|-f)' '$CL'"
printf 'garbage line here now\n' > "$ETC/netiso.list"; tool apply
chk "형식 오류 줄 → rc 2·파일 불변" bash -c "[ $RC = 2 ] && [ '$S0' = \"\$(md5sum '$ETC/netiso.nft' | cut -d' ' -f1)\" ] && grep -q '형식 오류' '$FR/out'"
rm -f "$ETC/netiso.list"; touch "$FK/v6-tst-dev-net"; tool apply
chk "IPv6 켠 망 → rc 2·파일 불변" bash -c "[ $RC = 2 ] && [ '$S0' = \"\$(md5sum '$ETC/netiso.nft' | cut -d' ' -f1)\" ] && grep -q 'IPv6' '$FR/out'"
rm -f "$FK/v6-tst-dev-net"; touch "$FK/nonet-tst-dev-net" "$FK/nonet-db-clients"; tool apply
chk "대상 망이 하나도 없으면 rc 2" test "$RC" = 2
rm -f "$FK/nonet-db-clients"; tool apply
chk "망 하나(db-clients)만 있으면 그 망만 막는다" bash -c "[ $RC = 0 ] && grep -q 'comment \"db-clients\"' '$ETC/netiso.nft' && ! grep -q 'comment \"tst-dev-net\"' '$ETC/netiso.nft'"

echo "== 실패 시 이전 상태 유지(rc 1)"
reset; tool apply; S0=$(sum_); printf 'extra 172.18.255.30 81\n' > "$ETC/netiso.list"
touch "$FK/nft_c_fail"; : > "$CL"; tool apply
chk "nft -c 실패 → rc 1·이전 파일 유지·nft -f 호출 없음" bash -c "[ $RC = 1 ] && [ '$S0' = \"\$(md5sum '$ETC/netiso.nft' | cut -d' ' -f1)\" ] && grep -q '문법 검사 실패' '$FR/out' && ! grep -q '^nft -f' '$CL'"
rm -f "$FK/nft_c_fail"; touch "$FK/nft_f_fail"; tool apply
chk "nft -f 실패 → rc 1·이전 파일 복원" bash -c "[ $RC = 1 ] && [ '$S0' = \"\$(md5sum '$ETC/netiso.nft' | cut -d' ' -f1)\" ] && grep -q '적재 실패' '$FR/out'"
reset; touch "$FK/nft_f_fail"; tool apply
chk "처음 적용이 nft -f 에서 실패 → 파일을 남기지 않는다(부팅 때 반쪽 규칙 없음)" bash -c "[ $RC = 1 ] && [ ! -e '$ETC/netiso.nft' ] && ! grep -q NETISO=on '$ETC/site.env'"

echo "== 경고: 실행 중 서비스 IP 가 목록과 다름 · 목록 IP 를 다른 컨테이너가 사용"
reset; echo "172.18.0.5 " > "$FK/ip-kordoc"; echo "intruder=172.18.255.3/16 " > "$FK/ctrs-tst-dev-net"
tool plan --json
chk "plan 경고 2건(kordoc IP 불일치·.255.3 점유)·rc 0" bash -c "[ $RC = 0 ] && [ \"\$(python3 -c \"import json; d=json.load(open('$FR/out')); print(sum('kordoc' in w and '다릅니다' in w for w in d['warnings']), sum('intruder' in w for w in d['warnings']))\")\" = '1 1' ]"
tool apply; chk "경고가 있어도 apply 는 진행(그 서비스만 막힘 = fail-closed)" bash -c "[ $RC = 0 ] && grep -q '경고:' '$FR/out' && [ -e '$FK/table' ]"

echo "== off"
reset; tool apply; : > "$CL"; tool off
chk "off: rc 0·표 삭제 호출·유닛 disable·NETISO=off" bash -c "[ $RC = 0 ] && grep -q '^nft delete table bridge tst_netiso' '$CL' && [ ! -e '$FK/table' ] && [ ! -e '$FK/en-tst-netiso.service' ] && grep -qx 'NETISO=off' '$ETC/site.env' && ! grep -q NETISO=on '$ETC/site.env'"
tool status --json
chk "off 뒤 status: mode off·표 없음·문제 없음" test "$(js_ "d['mode'], d['table_exists'], d['problems']")" = "off False []"
tool off; chk "off 두 번째: 표가 이미 없어도 rc 0(멱등)" test "$RC" = 0
tool apply; chk "off 뒤 apply 로 다시 켠다(NETISO=on)" bash -c "[ $RC = 0 ] && grep -qx 'NETISO=on' '$ETC/site.env' && [ -e '$FK/table' ]"
tool bogus; chk "사용법 오류 rc 2" test "$RC" = 2

echo "== I1 사전 검사(precheck): 고정 IP 가 망 서브넷 안·비어 있어야 40 단계가 재생성한다"
reset 2>/dev/null; tool precheck; chk "precheck 통과: rc 0" test "$RC" = 0
printf 'evil 10.9.9.9 80\ngarbage line here now\n' > "$ETC/netiso.list"; tool precheck
chk "precheck 는 관리자 추가 목록의 오류를 보지 않는다(핵심 서비스 재생성을 막지 않는다)" test "$RC" = 0
rm -f "$ETC/netiso.list"; echo "192.168.50.0/24" > "$FK/subnet-tst-dev-net"; tool precheck
chk "서브넷이 고정 IP 와 안 맞으면 rc 2(거부)" bash -c "[ $RC = 2 ] && grep -q '밖입니다' '$FR/out'"
echo "172.18.0.0/16" > "$FK/subnet-tst-dev-net"; echo "stranger=172.18.255.2/16" > "$FK/ctrs-tst-dev-net"; tool precheck
chk "다른 컨테이너가 고정 IP 를 쓰고 있으면 rc 2(거부)" bash -c "[ $RC = 2 ] && grep -q 'stranger' '$FR/out'"
rm -f "$FK/ctrs-tst-dev-net"; touch "$FK/v6-tst-dev-net"; tool precheck
chk "IPv6 를 켠 망이면 rc 2(거부)" test "$RC" = 2
rm -f "$FK/v6-tst-dev-net"
echo "== I1 40-services: 사전 검사가 거부하면 이미 있는 고정 IP 서비스는 재생성하지 않는다(DB 정지 방지)"
S40="$FR/stage40"; sed -e "s#/usr/local/sbin/\$PFX-netiso#$FR/bin/tst-netiso#g" "$H/kit/stages/40-services.sh" > "$S40"
mkdir -p "$FR/o/compose/kordoc" "$FR/o/compose/plain" "$FR/kit/config" "$FR/st"; printf 'x:\n  ipv4_address: 172.18.255.2\n' > "$FR/o/compose/kordoc/compose.yml"; printf 'x: {}\n' > "$FR/o/compose/plain/compose.yml"
printf 'kordoc|compose|kordoc|kordoc|3|0||k\nplain|compose|plain|plain|3|0||p\n' > "$FR/kit/config/modules.list"
sed -i "s#^O=/opt/\$PFX#O=$FR/o#; /docker build/d" "$S40"
printf '#!/bin/bash\necho "docker $*" >> %s\ncase "$1" in inspect) if [ "$2" = -f ]; then echo running; else [ -z "${NOCTR:-}" ]; fi;; *) exit 0;; esac\n' "$CL" > "$FR/bin/docker"; chmod +x "$FR/bin/docker"
run40(){ : > "$CL"; rm -f "$FR/st/netiso-skip"; ( export PFX=tst KIT="$FR/kit" DEVMARU_MODULES="kordoc plain" INSTALL_STATE="$FR/st"; bash "$S40" ) > "$FR/out" 2>&1; }
printf '#!/bin/bash\n[ "$1" = precheck ] && exit %s\nexit 0\n' 0 > "$FR/bin/tst-netiso"; chmod +x "$FR/bin/tst-netiso"; run40
chk "사전 검사 통과: 고정 IP 서비스도 compose up(기존 동작)·마커 없음" bash -c "[ \$(grep -c 'compose up' '$CL') = 2 ] && [ ! -e '$FR/st/netiso-skip' ]"
printf '#!/bin/bash\n[ "$1" = precheck ] && { echo 거부됨; exit 2; }\nexit 0\n' > "$FR/bin/tst-netiso"; run40
chk "거부 + 컨테이너 있음: 고정 IP 서비스(kordoc)는 compose up 안 함·고정 IP 없는 서비스는 그대로·경고·마커" bash -c "[ \$(grep -c 'compose up' '$CL') = 1 ] && grep -q '재생성하지 않습니다' '$FR/out' && [ -e '$FR/st/netiso-skip' ]"
NOCTR=1 run40
chk "거부 + 컨테이너 없음(새 설치): 그대로 compose up(막으면 설치가 안 된다)" bash -c "[ \$(grep -c 'compose up' '$CL') = 2 ]"
printf '#!/bin/bash\n[ "$1" = precheck ] && exit 1\nexit 0\n' > "$FR/bin/tst-netiso"; run40
chk "검사 자체가 실패(rc 1)하면 예전처럼 진행" bash -c "[ \$(grep -c 'compose up' '$CL') = 2 ] && [ ! -e '$FR/st/netiso-skip' ]"
echo "== 85-units: 마커가 있으면 apply 하지 않는다(위 40 단계가 거부한 경우)"
python3 - "$H/kit/stages/85-units.sh" > "$FR/stage85m" <<'PY'
import sys
s = open(sys.argv[1]).read(); a = s.index("if [ -e \"${INSTALL_STATE"); b = s.index('[ "$bad" = 0 ]')
print(s[a:b])
PY
sed -i "s#/etc/\$PFX#$ETC#g; s#/usr/local/sbin/\$PFX-netiso#$FR/bin/tst-netiso#g" "$FR/stage85m"
printf '#!/bin/bash\necho "netiso $*" >> %s\n' "$CL" > "$FR/bin/tst-netiso"; : > "$CL"; : > "$FR/st/netiso-skip"; printf 'DOMAIN=x\n' > "$ETC/site.env"
( export PFX=tst INSTALL_STATE="$FR/st"; bash "$FR/stage85m" ) > "$FR/out" 2>&1
chk "85: 마커 → apply 호출 0건·경고(통신이 열려 있음)" bash -c "! grep -q '^netiso' '$CL' && grep -q '사전 검사가 거부' '$FR/out'"
echo "== 85-units: NETISO=off 면 apply 를 부르지 않는다"
python3 - "$H/kit/stages/85-units.sh" > "$FR/stage85" <<'PY'
import sys
s = open(sys.argv[1]).read(); a = s.index("if [ -e \"${INSTALL_STATE"); b = s.index('[ "$bad" = 0 ]')
print(s[a:b])
PY
sed -i "s#/etc/\$PFX#$ETC#g; s#/usr/local/sbin/\$PFX-netiso#$FR/bin/tst-netiso#g" "$FR/stage85"
printf '#!/bin/bash\necho "netiso $*" >> %s\n' "$CL" > "$FR/bin/tst-netiso"; chmod +x "$FR/bin/tst-netiso"
for v in "" "NETISO=on" "NETISO=off"; do
  printf 'DOMAIN=x\n%s\n' "$v" > "$ETC/site.env"; : > "$CL"; PFX=tst bash "$FR/stage85" > "$FR/out" 2>&1
  if [ "$v" = NETISO=off ]; then chk "85: NETISO=off → apply 호출 0건·건너뜀 안내" bash -c "! grep -q '^netiso' '$CL' && grep -q 건너뜀 '$FR/out'"
  else chk "85: '${v:-미설정}' → apply 1회" bash -c "[ \"\$(grep -c '^netiso apply' '$CL')\" = 1 ] && grep -q '성공: 회원 컨테이너 사이 차단' '$FR/out'"; fi
done
printf '#!/bin/bash\nexit 1\n' > "$FR/bin/tst-netiso"; printf 'DOMAIN=x\n' > "$ETC/site.env"; PFX=tst bash "$FR/stage85" > "$FR/out" 2>&1; RC=$?
chk "85: apply 실패해도 설치는 계속(경고만·fail-open 안내)" bash -c "[ $RC = 0 ] && grep -q '경고: 회원 컨테이너 사이 차단을 켜지 못했습니다' '$FR/out'"
python3 - "$H/kit/stages/85-units.sh" <<'PY' && ok "85: netiso 는 40-services 뒤 단계(85)에서 켠다(서비스 고정 IP 재생성 뒤)" || ng "85 단계 위치"
import sys; assert "netiso" in open(sys.argv[1]).read()
PY
chk "10-packages: nftables 설치 보장" grep -q 'command -v nft .*install .*nftables' "$H/kit/stages/10-packages.sh"
chk "devmaru-install 이 업데이트 때 NETISO 를 site.env 에 보존한다" grep -q '"AGENT_EXPIRES", "NETISO"' "$H/kit/bin/devmaru-install"

echo "== doctor 판정"
python3 - "$R/host/sbin/tst-doctor" > "$FR/doc-blk" <<'PY'
import sys
s = open(sys.argv[1]).read(); a = s.index("# 회원 컨테이너 사이 차단(F2)"); b = s.index("h=$(curl -ks", a)
print(s[a:b])
PY
sed -i "s#/usr/local/sbin/\$PFX-netiso#$FR/bin/tst-netiso#g" "$FR/doc-blk"
doc(){ printf '#!/bin/bash\n%s\n' "$1" > "$FR/bin/tst-netiso"; chmod +x "$FR/bin/tst-netiso"
  PFX=tst bash -c 'pass(){ echo "PASS $*"; }; fail(){ echo "FAIL $*"; }; wrn(){ echo "WARN $*"; }; . '"$FR/doc-blk" > "$FR/out" 2>&1; }
doc "echo '{\"ok\":true,\"mode\":\"on\",\"table_exists\":true,\"problems\":[]}'"
chk "doctor: 표 있음 → 성공 1줄·실패/경고 없음" bash -c "grep -q '^PASS 회원 컨테이너 사이 차단 nft 표 tst_netiso' '$FR/out' && ! grep -q '^FAIL\|^WARN' '$FR/out'"
doc "echo '{\"ok\":false,\"mode\":\"on\",\"table_exists\":false,\"problems\":[\"nft 표가 없습니다\"]}'"
chk "doctor: 표 없음(조용히 열린 상태) → 실패" grep -q '^FAIL 회원 컨테이너 사이 차단 nft 표가 없습니다' "$FR/out"
doc "echo '{\"ok\":true,\"mode\":\"off\",\"table_exists\":false,\"problems\":[]}'"
chk "doctor: NETISO=off → 경고(실패 아님)" bash -c "grep -q '^WARN 회원 컨테이너 사이 차단이 꺼져 있습니다' '$FR/out' && ! grep -q '^FAIL' '$FR/out'"
doc "echo '{\"ok\":false,\"mode\":\"on\",\"table_exists\":true,\"problems\":[\"훅 문제\",\"nftables.service 문제\"]}'"
chk "doctor: 표 있고 문제 2건 → 성공 1 + 경고 2" bash -c "[ \"\$(grep -c '^WARN 회원 컨테이너 사이 차단 — ' '$FR/out')\" = 2 ] && grep -q '^PASS' '$FR/out'"
doc "echo garbage"; chk "doctor: 상태를 못 읽으면 경고" grep -q '^WARN 회원 컨테이너 사이 차단 상태를 읽지 못했습니다' "$FR/out"

echo "== 킷 배선(렌더 결과)"
python3 - "$T/tree" "$DEF" > "$FR/wire.out" 2>&1 <<'PY'
import re, sys, ipaddress
tree, deff = sys.argv[1:3]
rows = [l.split("#")[0].split() for l in open(deff) if l.split("#")[0].strip()]
want = {}
for d in ("kordoc", "markitdown", "crawl4ai", "postgres"):
    t = open(f"{tree}/compose/{d}/compose.yml").read()
    for blk in re.split(r"\n  (?=[a-z0-9-]+:\n)", t.split("\nservices:\n", 1)[-1]):
        c = re.search(r"container_name: (\S+)", blk); ip = re.search(r"ipv4_address: ([0-9.]+)", blk)
        if c: want[c.group(1)] = ip.group(1) if ip else None
for name, ip, port, *_ in rows:
    assert want.get(name) == ip, f"{name}: compose {want.get(name)} != 목록 {ip}"
    assert ipaddress.ip_address(ip) in ipaddress.ip_network("172.24.0.0/16" if name == "postgres" else "172.18.0.0/16")
assert "ipv4_address" not in open(f"{tree}/compose/n8n/compose.yml").read()
db = open(f"{tree}/host/admin-bin/@@PFX@@-member-db-add").read(); assert "docker network connect --ip 172.24.255.10" in db
app = open(f"{tree}/host/sbin/@@PFX@@-app-sync").read(); assert "서버 격리 규칙(@@PFX@@-netiso)" in app and "같은 망의 컨테이너는 Caddy 를 거치지 않고" not in app
u = open(f"{tree}/host/systemd/@@PFX@@-netiso.service").read()
assert "Before=network-pre.target docker.service" in u and "ExecStart=/usr/sbin/nft -f /etc/@@PFX@@/netiso.nft" in u and "delete table bridge @@PFX@@_netiso" in u
print("ok")
PY
chk "compose 고정 IP = 허용 목록(서비스별)·서브넷 안·member-db-add --ip·app-sync 안내문·유닛" grep -qx ok "$FR/wire.out"
grep -qx ok "$FR/wire.out" || cat "$FR/wire.out"
chk "networks.list 에 고정 IP 자리 주석" grep -q '255.0/24' "$H/kit/config/networks.list"
if [ -f "$H/rehearsal/security-f2-vm-test.sh" ]; then chk "bash -n: VM 시험 스크립트" bash -n "$H/rehearsal/security-f2-vm-test.sh"; else echo "  건너뜀: VM 시험 스크립트(rehearsal/)는 소유자 작업 폴더에만 있다"; fi
finish
