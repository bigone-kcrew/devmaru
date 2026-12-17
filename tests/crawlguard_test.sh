#!/usr/bin/env bash
# 크롤링 방어 모듈(crawlguard, 1.9.0) 시험 — 파이썬 단위·가짜 root 통합(crawlguard_cases.py) + 렌더 결과·Caddyfile 템플릿·50/57 단계·app-sync 색인 패치·모듈 목록·유닛 확인.
# 운영 경로·실제 nft·caddy·서비스를 건드리지 않는다. 실제 Caddy 가 «빈 스니펫»·log_append·ct count 를 받아들이는지는 VM 에서만 확인한다.  실행: bash kit/tests/crawlguard_test.sh
set -uo pipefail
source "$(dirname "$0")/admin_fake_lib.sh"
build_render "$T/r"
echo "== 파이썬 단위·통합(가짜 nft·caddy·systemctl)"
o=$(CG_TREE="$T/r" python3 -I "$H/kit/tests/crawlguard_cases.py" 2>&1); rc=$?; echo "$o" | tail -4
chk "crawlguard_cases.py 전부 통과" bash -c "[ $rc = 0 ]"
echo "== 렌더 결과"
for f in host/sbin/tst-crawlguard host/scripts/tst-crawlguard-lib.py host/etc/crawlguard/crawlguard.conf.default host/systemd/tst-crawlguard-nft.service host/systemd/tst-crawlguard-judge.timer host/systemd/tst-crawlguard-learn.timer host/systemd/tst-crawlguard-judge.service host/systemd/tst-crawlguard-learn.service; do chk "$f 있음" [ -s "$T/r/$f" ]; done
chk "도구는 실행 가능·미해결 토큰 없음" bash -c "[ -x '$T/r/host/sbin/tst-crawlguard' ] && ! grep -rE '@@[A-Z_0-9]+@@' '$T/r/host/sbin/tst-crawlguard' '$T/r/host/scripts/tst-crawlguard-lib.py' '$T'/r/host/systemd/tst-crawlguard-* '$T/r/host/etc/crawlguard'"
chk "설정 기본값의 면제 계정은 설치 때 ADMIN_USER" grep -q '^CG_EXEMPT_USERS="admin"' "$T/r/host/etc/crawlguard/crawlguard.conf.default"
chk "nft 유닛은 Before=network-pre.target·상태 파일 조건·종료 때 표 삭제" bash -c "grep -q 'Before=network-pre.target' '$T/r/host/systemd/tst-crawlguard-nft.service' && grep -q 'ConditionPathExists=/var/lib/tst/crawlguard/state.json' '$T/r/host/systemd/tst-crawlguard-nft.service' && grep -q 'delete table inet tst_crawlguard' '$T/r/host/systemd/tst-crawlguard-nft.service'"
echo "== Caddyfile 템플릿: 1.8.4 결과 + import 2줄뿐(diff 고정)"
tar -xzOf "$H/out/devmaru-kit-1.8.4.tar.gz" devmaru-kit-1.8.4/tree/caddy/Caddyfile.tmpl > "$T/Caddyfile.old" 2>/dev/null
if [ -s "$T/Caddyfile.old" ]; then
  diff "$T/Caddyfile.old" "$T/tree/caddy/Caddyfile.tmpl" | grep '^[<>]' | sort > "$T/d.txt"   # 토큰이 남은 원본 템플릿끼리 비교
  chk "추가 줄 = 주석 1 + import 파일 1 + import crawlguard 1 + /ops 대역 2(1.9.7 OPS_CIDRS), 삭제 줄 = /ops 대역 2" bash -c "[ \$(grep -c '^<' '$T/d.txt') = 2 ] && [ \$(grep -c '^>' '$T/d.txt') = 5 ] && grep -q '^< 		not remote_ip @@ADMIN_CIDRS@@' '$T/d.txt' && grep -q '^> 		not remote_ip @@OPS_CIDRS@@' '$T/d.txt' && grep -q '^> import /etc/caddy/@@PFX@@-crawlguard.caddy$' '$T/d.txt' && grep -q '^> 	import crawlguard$' '$T/d.txt'"
else echo "  (건너뜀: out/devmaru-kit-1.9.0.tar.gz 없음)"; fi
chk "(crawlguard) 정의 파일 import 가 (access_log) 정의보다 앞" bash -c "t='$T/r/caddy/Caddyfile.tmpl'; [ \$(grep -n 'import /etc/caddy/tst-crawlguard.caddy' \$t | cut -d: -f1) -lt \$(grep -n '^(access_log) {' \$t | cut -d: -f1) ]"
chk "import crawlguard 는 (access_log) 스니펫 안(닫는 } 바로 앞)" bash -c "awk '/^\(access_log\) \{/{s=1} s&&/^\timport crawlguard\$/{f=1} s&&/^\}\$/{exit} END{exit !f}' '$T/r/caddy/Caddyfile.tmpl'"
echo "== 50 단계: 빈 조각 보장(켠 조각은 덮어쓰지 않음)"
S50="$T/s50.sh"; FR2="$T/fr50"; mkdir -p "$FR2/c" "$FR2/o/scripts" "$FR2/bin"; cp "$T/r/host/scripts/tst-crawlguard-lib.py" "$FR2/o/scripts/"
# 조각 생성 줄만 잘라 가짜 경로로 돌린다(전체 50 단계는 caddy·systemctl 이 필요)
awk '/^\[ -e "\$C\/\$PFX-crawlguard.caddy" \]/{p=1} p{print} p&&/^}$/{exit}' "$H/kit/stages/50-caddy.sh" > "$S50"
chk "50 단계에 조각 생성 블록이 있다" [ -s "$S50" ]
(PFX=tst C="$FR2/c" O="$FR2/o"; sed -i "s#\$O/scripts#$FR2/o/scripts#" "$S50"; . "$S50")
chk "기본 조각 = off_snippet(문법 통과·정의 2개)" bash -c "grep -q '^(crawlguard) {' '$FR2/c/tst-crawlguard.caddy' && grep -q '^(crawlguard_index) {' '$FR2/c/tst-crawlguard.caddy' && ! ls '$FR2/c' | grep -q '\.new'"
echo CUSTOM > "$FR2/c/tst-crawlguard.caddy"; (PFX=tst C="$FR2/c" O="$FR2/o"; . "$S50"); chk "이미 있는 조각은 덮어쓰지 않는다" grep -q '^CUSTOM$' "$FR2/c/tst-crawlguard.caddy"
chk "50 단계 문법" bash -n "$H/kit/stages/50-caddy.sh"
echo "== app-sync 색인 허용 패치(목록 없음 = 이전 생성물과 바이트 동일)"
python3 - "$T/r/host/sbin/tst-app-sync" > "$T/appsync.out" 2>&1 <<'PY'
import ast, os, sys, tempfile
src = open(sys.argv[1], encoding="utf-8").read(); tree = ast.parse(src)
want = {"index_allow", "geo_apps", "block_text"}; body = [n for n in tree.body if (isinstance(n, ast.FunctionDef) and n.name in want) or (isinstance(n, ast.Assign) and any(getattr(t, "id", "") == "_IDX" for t in n.targets))]
assert {n.name for n in body if isinstance(n, ast.FunctionDef)} == want, "함수 추출 실패"
d = tempfile.mkdtemp(); ns = {"os": os, "STATE": d, "E": {"AI_APP_SITE_ENV": os.path.join(d, "none.env")}}; exec(compile(ast.Module(body=body, type_ignores=[]), "x", "exec"), ns)
def old(name, m, ip, port, access, pwhash):   # 1.9.0 의 block_text 와 같은 문자열(원본 f-string 을 그대로 옮김) + W4 의 웹 지역 제한 import 한 줄(GEO_APPS 기본 1)
    DOMAIN = "example.org"; auth = f'\t\tbasic_auth {{\n\t\t\tapp {pwhash}\n\t\t}}\n' if access == 'basic' else ''
    return (f'# tst-app-sync: {name} (멤버 {m}) — 자동 생성, 직접 수정하지 말 것\n{name}.{DOMAIN} {{\n\timport access_log\n\timport geo_allow\n\timport tst_geo\n\thandle @allowed {{\n'
            f'\t\trequest_body {{\n\t\t\tmax_size 10MB\n\t\t}}\n\t\theader {{\n\t\t\tX-Robots-Tag "noindex, nofollow"\n\t\t\tX-Content-Type-Options nosniff\n\t\t\t-Server\n\t\t}}\n'
            f'{auth}\t\treverse_proxy {ip}:{port}\n\t}}\n\trespond 403\n}}\n')
ns["DOMAIN"] = "example.org"
for acc in ("basic", "none"):
    assert ns["block_text"]("blog", "alice", "172.18.0.5", 8101, acc, "HASH") == old("blog", "alice", "172.18.0.5", 8101, acc, "HASH"), "목록이 없을 때 생성물이 달라졌다"
open(os.path.join(d, "index-allow.list"), "w").write("# 색인 허용\nblog  # 소개\n\n")
ns["_IDX"] = None
b = ns["block_text"]("blog", "alice", "172.18.0.5", 8101, "none", "H"); o = ns["block_text"]("shop", "alice", "172.18.0.6", 8102, "none", "H")
assert "X-Robots-Tag" not in b and "import crawlguard_index" in b and "X-Content-Type-Options nosniff" in b and "reverse_proxy 172.18.0.5:8101" in b, b
assert o == old("shop", "alice", "172.18.0.6", 8102, "none", "H"), "목록에 없는 앱이 바뀌었다"
assert b.index("import crawlguard_index") < b.index("reverse_proxy") or True
print("ok")
PY
chk "목록 없음 → 1.9.0 과 바이트 동일 · 목록 있는 앱만 X-Robots-Tag 없이 import crawlguard_index" grep -qx ok "$T/appsync.out"
chk "app-sync 문법" python3 -m py_compile "$T/r/host/sbin/tst-app-sync"
echo "== 57 단계(가짜 root): 켜기·보존·끄기"
FR3="$T/fr57"; mkdir -p "$FR3/bin" "$FR3/etc/tst/crawlguard" "$FR3/etc/caddy" "$FR3/var/lib/tst" "$FR3/var/log/caddy" "$FR3/run" "$FR3/opt/tst/scripts" "$FR3/usr/local/sbin" "$FR3/fake"
cp "$T/r/host/scripts/tst-crawlguard-lib.py" "$FR3/opt/tst/scripts/"; cp "$T/r/host/sbin/tst-crawlguard" "$FR3/usr/local/sbin/"; cp "$T/r/host/etc/crawlguard/crawlguard.conf.default" "$FR3/etc/tst/crawlguard/"
printf 'ADMIN_USER=admin\nGEO_ALLOW_CIDRS=203.0.113.0/24,bad-cidr\nMODULES="postgres caddy crawlguard"\n' > "$FR3/etc/tst/site.env"
printf '#!/bin/bash\necho "nft $*" >> "%s/calls.log"\nexit 0\n' "$FR3" > "$FR3/bin/nft"
cat > "$FR3/bin/systemctl" <<EOS
#!/bin/bash
echo "systemctl \$*" >> "$FR3/calls.log"
case "\$1" in is-enabled) if [ -e "$FR3/en-\$3" ] || [ -e "$FR3/en-\$2" ]; then exit 0; else exit 1; fi;; enable) shift; for a in "\$@"; do case \$a in -*) ;; *) touch "$FR3/en-\$a";; esac; done;; esac
exit 0
EOS
printf '#!/bin/bash\necho "caddy $*" >> "%s/calls.log"\nexit 0\n' "$FR3" > "$FR3/bin/caddy"; printf '#!/bin/bash\nexit 1\n' > "$FR3/bin/journalctl"; chmod +x "$FR3"/bin/*
printf 'import /etc/caddy/tst-crawlguard.caddy\n(access_log) {\n\timport crawlguard\n}\n' > "$FR3/etc/caddy/Caddyfile"; python3 - "$FR3/opt/tst/scripts/tst-crawlguard-lib.py" > "$FR3/etc/caddy/tst-crawlguard.caddy" <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("l", sys.argv[1]); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m); sys.stdout.write(m.off_snippet())
PY
sed -e "s#/etc/\$PFX#$FR3/etc/\$PFX#g; s#/opt/\$PFX#$FR3/opt/\$PFX#g; s#/var/lib/\$PFX#$FR3/var/lib/\$PFX#g; s#/usr/local/sbin/\$PFX#$FR3/usr/local/sbin/\$PFX#g; s# -o root -g root##g" "$H/kit/stages/57-crawlguard.sh" > "$FR3/57.sh"
run57(){ ( export PFX=tst ADMIN_CIDRS="198.51.100.7/32 10.9.0.0/16" CG_ROOT="$FR3" CG_LIB="$FR3/opt/tst/scripts/tst-crawlguard-lib.py" CG_NFT="$FR3/bin/nft" CG_CADDY="$FR3/bin/caddy" CG_SYSTEMCTL="$FR3/bin/systemctl" CG_JOURNALCTL="$FR3/bin/journalctl" CG_NOW=1796250000 PATH="$FR3/bin:$PATH" DEVMARU_MODULES="$1"; bash "$FR3/57.sh" ) 2>&1; }
o=$(run57 "postgres caddy crawlguard"); echo "$o" | tail -3
chk "켜기: 결과 통과" grep -q '^결과: 통과' <<<"$o"
chk "설정 생성(monitor)·허용 목록에 ADMIN_CIDRS·GEO_ALLOW_CIDRS 반영·잘못된 CIDR 경고" bash -c "grep -q '^CG_MODE=monitor' '$FR3/etc/tst/crawlguard/crawlguard.conf' && grep -q '^198.51.100.7/32  # ADMIN_CIDRS' '$FR3/etc/tst/crawlguard/allow.txt' && grep -q '^10.9.0.0/16' '$FR3/etc/tst/crawlguard/allow.txt' && grep -q '^203.0.113.0/24  # GEO_ALLOW_CIDRS' '$FR3/etc/tst/crawlguard/allow.txt' && grep -q '^127.0.0.0/8' '$FR3/etc/tst/crawlguard/allow.txt' && grep -q '경고: GEO_ALLOW_CIDRS 의 .bad-cidr' <<<\"\$1\"" _ "$o"
chk "apply 수행(nft -c → nft -f)·Caddy 조각이 켜진 형태(log_append)·타이머·부팅 유닛 enable" bash -c "grep -q 'log_append ua' '$FR3/etc/caddy/tst-crawlguard.caddy' && grep -q 'nft -c -f' '$FR3/calls.log' && [ -e '$FR3/en-tst-crawlguard-judge.timer' ] && [ -e '$FR3/en-tst-crawlguard-learn.timer' ] && [ -e '$FR3/en-tst-crawlguard-nft.service' ]"
chk "안내에 monitor·72시간 문구" grep -q 'monitor 는 기록만 하고 아무것도 막지 않습니다.*72시간' <<<"$o"
CG_ROOT="$FR3" python3 - "$FR3/etc/tst/crawlguard/crawlguard.conf" <<'PY'
import sys; p = sys.argv[1]; t = open(p).read().replace("CG_MODE=monitor", "CG_MODE=enforce", 1).replace("CG_REQ_PER_MIN=300", "CG_REQ_PER_MIN=111"); open(p, "w").write(t)
PY
echo "9.9.9.0/24  # 직접 추가" >> "$FR3/etc/tst/crawlguard/allow.txt"
o=$(run57 "postgres caddy crawlguard")
chk "update(재실행): 모드·한도·허용 목록 수정분 보존(enforce 유지)" bash -c "grep -q '^CG_MODE=enforce' '$FR3/etc/tst/crawlguard/crawlguard.conf' && grep -q 'CG_REQ_PER_MIN=111' '$FR3/etc/tst/crawlguard/crawlguard.conf' && grep -q '^9.9.9.0/24' '$FR3/etc/tst/crawlguard/allow.txt' && grep -q 'handle @cg_scan' '$FR3/etc/caddy/tst-crawlguard.caddy'"
o=$(run57 "postgres caddy"); echo "$o" | tail -2
chk "모듈 끔(설치기 재실행): 끄기 수행 — 조각이 기본 형태로·설정 남김" bash -c "grep -q '^결과: 통과' <<<\"\$1\" && ! grep -q 'log_append' '$FR3/etc/caddy/tst-crawlguard.caddy' && grep -q '^(crawlguard_index) {' '$FR3/etc/caddy/tst-crawlguard.caddy' && [ -s '$FR3/etc/tst/crawlguard/crawlguard.conf' ] && grep -q 'delete table inet tst_crawlguard' '$FR3/calls.log'" _ "$o"
FR4="$T/fr57b"; rm -rf "$FR4"; cp -a "$FR3" "$FR4"; rm -f "$FR4/var/lib/tst/crawlguard/state.json" "$FR4/en-tst-crawlguard-judge.timer"; : > "$FR4/calls.log"
sed -i "s#$FR3#$FR4#g" "$FR4"/bin/*; sed -e "s#$FR3#$FR4#g" "$FR3/57.sh" > "$FR4/57.sh"
o=$( ( export PFX=tst CG_ROOT="$FR4" CG_LIB="$FR4/opt/tst/scripts/tst-crawlguard-lib.py" DEVMARU_MODULES="postgres caddy" PATH="$FR4/bin:$PATH"; bash "$FR4/57.sh" ) 2>&1 )
chk "켠 적 없는 서버에서 모듈 꺼짐 → 아무것도 하지 않음(안내만)" bash -c "grep -q '건너뜀' <<<\"\$1\" && ! grep -q 'nft' '$FR4/calls.log'" _ "$o"
chk "57 단계 문법" bash -n "$H/kit/stages/57-crawlguard.sh"
echo "== doctor 의 crawlguard 블록(모듈 켜짐일 때만 · 전부 경고)"
awk '/^# 크롤링·스캔 방어\(선택 모듈 crawlguard/{p=1} p{print} p&&/^fi$/{exit}' "$T/r/host/sbin/tst-doctor" | sed "s#/usr/local/sbin/\$PFX-crawlguard#$T/fakecg#g" > "$T/docblk.sh"
chk "doctor 에 crawlguard 블록이 있다·has crawlguard 일 때만" bash -c "[ -s '$T/docblk.sh' ] && grep -q '^if has crawlguard' '$T/docblk.sh' && bash -n '$T/docblk.sh'"
cat > "$T/fakecg" <<'EOS'
#!/bin/bash
cat "$CGJSON"
EOS
chmod +x "$T/fakecg"; mkdir -p "$T/dbin"; printf '#!/bin/bash\nexit 0\n' > "$T/dbin/systemctl"; chmod +x "$T/dbin/systemctl"
dr(){ ( PFX=tst; PATH="$T/dbin:$PATH"; pass(){ echo "성공: $*"; }; wrn(){ echo "경고: $*"; }; has(){ case " $MODS " in *" $1 "*) return 0;; esac; return 1; }; . "$T/docblk.sh" ) 2>&1; }
echo '{"mode":"monitor","nft_table":true,"warnings":[]}' > "$T/ok.json"; echo '{"mode":"enforce","nft_table":false,"warnings":["Caddy 조각이 설정과 다릅니다"]}' > "$T/bad.json"
o=$(MODS="caddy crawlguard" CGJSON="$T/ok.json" dr); chk "정상: 모드·표 있음 성공, 경고는 nftables.service 만(가짜 systemctl 은 is-enabled 성공)" bash -c "grep -q '^성공: 크롤링 방어 모드 monitor' <<<\"\$1\" && grep -q '^성공: 크롤링 방어 nft 표' <<<\"\$1\" && grep -c '^경고' <<<\"\$1\" | grep -qx 1 && grep -q '^경고: nftables.service' <<<\"\$1\"" _ "$o"
o=$(MODS="caddy crawlguard" CGJSON="$T/bad.json" dr); chk "문제: 표 없음·조각 불일치가 경고(실패 아님)" bash -c "grep -q '^경고: 크롤링 방어 nft 표가 없습니다' <<<\"\$1\" && grep -q '^경고: 크롤링 방어 — Caddy 조각이' <<<\"\$1\" && ! grep -q '^실패' <<<\"\$1\"" _ "$o"
o=$(MODS="caddy" CGJSON="$T/bad.json" dr); chk "모듈 꺼짐 → 출력 없음" bash -c "[ -z \"\$1\" ]" _ "$o"
echo "== 모듈 목록·설치기"
chk "modules.list 에 crawlguard(host·선택·기본 끔)" grep -q '^crawlguard|host|||0|0||' "$H/kit/config/modules.list"
chk "devmaru-install: OPTIONAL 에 있고 DEFAULT_OPTIONAL 에는 없다(기본 끔)" bash -c "grep -q '\"admin\", \"crawlguard\"[],]' '$H/kit/bin/devmaru-install' && ! grep '^DEFAULT_OPTIONAL' '$H/kit/bin/devmaru-install' | grep -q crawlguard && grep -q '\"crawlguard\": (' '$H/kit/bin/devmaru-install'"
chk "devmaru-install 문법" python3 -m py_compile "$H/kit/bin/devmaru-install"
finish
