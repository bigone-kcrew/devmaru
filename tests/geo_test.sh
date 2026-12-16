#!/usr/bin/env bash
# 접속 지역 제한(@@PFX@@-geo) CLI 시험 — 가짜 root·가짜 caddy/systemctl(호출 기록)·고정 샘플(fixtures/geo)만 쓴다. 실제 네트워크·caddy·운영 경로 없음.
# RIR 주소는 file:// 로 바꿔 고정 샘플을 «내려받는다». 실제 국가 IP 접속 시험은 하지 못한다(VM 단계).
# 실행: bash kit/tests/geo_test.sh
set -uo pipefail
source "$(dirname "$0")/admin_fake_lib.sh"
build_render "$T/r"; new_root "$T/r" "$T/fr"
TOOL="$FR/usr/local/sbin/tst-geo"; CL="$FR/calls.log"; FK="$FR/fake"; GX="$H/kit/tests/fixtures/geo"
SITE="$FR/etc/tst/site.env"; SNIP="$FR/etc/caddy/tst-geo.caddy"; GEO="$FR/var/lib/tst/geo"; SRC="$T/src"
mkdir -p "$FK" "$FR/etc/caddy/sites.d" "$FR/var/lib/tst" "$FR/opt/tst/scripts" "$SRC"
cp "$R/host/scripts/tst-geo-lib.py" "$FR/opt/tst/scripts/tst-geo-lib.py"
sed -E -e "s#/(opt|srv|run|etc)/tst#$FR/\1/tst#g" -e "s#\"/var/lib/tst#\"$FR/var/lib/tst#g" -e "s#\"/etc/caddy#\"$FR/etc/caddy#g" \
  -e "s#\"/usr/bin/(caddy|systemctl)\"#\"$FR/bin/\1\"#g" -e "s#https://[^\"]*/delegated-([a-z]+)-extended-latest#file://$SRC/delegated-\1-extended-sample#" \
  -e 's/if os\.geteuid\(\) != 0:/if False:/' "$R/host/sbin/tst-geo" > "$TOOL"; chmod +x "$TOOL"
cat > "$FR/bin/caddy" <<EOF2
#!/bin/bash
echo "caddy \$*" >> $CL
[ -e $FK/caddy_fail ] && { echo "Error: invalid" >&2; exit 1; }
f=$FR/etc/caddy/tst-geo.caddy; [ "\$(tr -cd '{' < \$f | wc -c)" = "\$(tr -cd '}' < \$f | wc -c)" ] || exit 1
exit 0
EOF2
cat > "$FR/bin/systemctl" <<EOF2
#!/bin/bash
echo "systemctl \$*" >> $CL
[ -e $FK/reload_fail ] && exit 1
exit 0
EOF2
chmod +x "$FR/bin/caddy" "$FR/bin/systemctl"

reset(){
  rm -rf "${GEO:?}" "${GEO:?}.new" "${GEO:?}.prev" "${FK:?}"/* "${FR:?}/etc/caddy/sites.d"/* "${SRC:?}"/*; rm -f "${FR:?}/etc/tst"/site.env.bak.*; : > "$CL"; cp "$GX"/delegated-* "$SRC/"
  printf 'DOMAIN=example.org\nADMIN_CIDRS="198.51.100.0/24 192.168.0.0/16"\nSECRET_X=abc def\n' > "$SITE"
  printf '# Caddyfile\n' > "$FR/etc/caddy/Caddyfile"; rm -f "$SNIP"
}
tool(){ "$TOOL" "$@" > "$FR/out" 2>&1; RC=$?; }
snap(){ (cd "$FR" && find etc var -type f -exec md5sum {} + | sort) | md5sum | cut -d' ' -f1; }

echo "== world 기본: 설치 때는 아무것도 막지 않는다"
reset; tool status --json; chk "status: world·목록 없음(스니펫 아직 없음)" bash -c "[ $RC = 0 ] && python3 -c \"import json; d=json.load(open('$FR/out')); assert d['mode']=='world' and not d['data']['present'] and not d['snippet']['exists']\""
tool apply; chk "apply: world 스니펫 생성(rc 0)" bash -c "[ $RC = 0 ] && grep -q 'mode=world' '$SNIP' && grep -q 'not remote_ip 0.0.0.0/0 ::/0' '$SNIP'"
tool status --json; chk "status: 이제 일치·경고 없음" bash -c "[ \"\$(python3 -c \"import json; d=json.load(open('$FR/out')); print(d['ok'] and d['snippet']['in_sync'])\")\" = True ]"
tool refresh --auto; chk "refresh --auto 는 world 에서 아무것도 받지 않는다" bash -c "[ $RC = 0 ] && [ ! -d '$GEO' ] && grep -q '갱신하지' '$FR/out'"
python3 - "$H/kit/stages/50-caddy.sh" > "$FR/stage-snip" <<'PY'
import re, sys
s = open(sys.argv[1]).read(); m = re.search(r'\$PFX-geo\.caddy" <<X\n(.*?)\nX\n', s, re.S)
print(m.group(1).replace("${PFX}", "tst").replace("$PFX", "tst"))
PY
chk "50-caddy.sh 의 기본 스니펫 = 도구가 만드는 world 스니펫" cmp -s "$FR/stage-snip" "$SNIP"

echo "== set web: 처음 제한을 고르면 대역 목록을 내려받는다"
reset; tool apply; BASE=$(snap)
tool plan web kr; chk "plan web kr: rc 0·내려받기 필요 표시·변경 0건" bash -c "[ $RC = 0 ] && grep -q 내려받습니다 '$FR/out' && [ \"$(snap)\" = \"$BASE\" ]"
tool set web kr --plan; chk "set --plan 도 변경 0건(목록도 안 받음)" bash -c "[ $RC = 0 ] && [ \"$(snap)\" = \"$BASE\" ] && [ ! -d '$GEO' ]"
tool set web kr --json; chk "set web kr: rc 0(file:// 로 5개 RIR 내려받음)" bash -c "[ $RC = 0 ]"
chk "  └ 목록·manifest 생성(KR v4 5개·v6 1개, 출처 5개)" python3 - "$GEO" <<'PY'
import json, sys, os
m = json.load(open(os.path.join(sys.argv[1], "manifest.json")))
assert len(m["sources"]) == 5 and m["total"] > 0 and m["countries"]["KR"] == [5, 1], m["countries"]["KR"]
assert os.path.exists(os.path.join(sys.argv[1], "KR.v4")) and os.path.exists(os.path.join(sys.argv[1], "KR.v6"))
PY
chk "  └ site.env: GEO_WEB_MODE=kr, 다른 키(비밀 포함) 그대로, 백업 1개" bash -c "grep -qx 'GEO_WEB_MODE=kr' '$SITE' && grep -q 'SECRET_X=abc def' '$SITE' && grep -q 'ADMIN_CIDRS=' '$SITE' && [ \$(ls '$FR/etc/tst'/site.env.bak.geo-* | wc -l) = 1 ]"
chk "  └ 스니펫: KR(v4·v6)·사설망·루프백·ADMIN_CIDRS 포함, JP·US 대역 없음" bash -c "for n in 1.11.0.0/16 1.16.0.0/15 1.230.4.0/24 2001:200::/35 10.0.0.0/8 127.0.0.0/8 172.16.0.0/12 ::1/128 fc00::/7 198.51.100.0/24; do grep -qF \"\$n\" '$SNIP' || { echo 없음 \$n; exit 1; }; done; ! grep -qE '1\.0\.16\.0/20|3\.0\.0\.0/10|(^| )2\.16\.0\.0' '$SNIP'"
chk "  └ caddy validate → reload 순서로 호출" bash -c "[ \"\$(grep -E '^(caddy validate|systemctl reload)' '$CL' | tail -2 | cut -d' ' -f1-2 | tr '\n' ,)\" = 'caddy validate,systemctl reload,' ]"
chk "  └ 스니펫 구조: handle @geo_denied → 403" grep -q 'handle @geo_denied' "$SNIP"
tool set web kr; chk "같은 모드 다시 설정은 멱등(reload 안 함)" bash -c "[ $RC = 0 ] && grep -q '변화 없음' '$FR/out'"
tool status --json; chk "status: kr·KR 대역 수 표시·일치" bash -c "python3 -c \"import json; d=json.load(open('$FR/out')); assert d['mode']=='kr' and d['countries']==['KR'] and d['snippet']['in_sync'] and d['data']['countries']['KR']==[5,1] and d['ok'], d\""

echo "== kr+ / 입력 검증(거부는 rc 2·변경 0건)"
BASE=$(snap); : > "$CL"
for a in "web kr+ --countries XX|알 수 없는" "web kr+|지정해야" "web kr --countries JP|kr+ 에서만" "web asia|world · kr" "web kr+ --countries JP extra|알 수 없는 인자" "mars kr|사용" "web|사용"; do
  t=${a%%|*}; m=${a#*|}; tool set $t; chk "set $t 거부(rc 2, '$m')" bash -c "[ $RC = 2 ] && grep -q -- '$m' '$FR/out'"
done
chk "  └ 거부 뒤 변경 0건·caddy 호출 없음" bash -c "[ \"$(snap)\" = \"$BASE\" ] && ! grep -q '^caddy' '$CL'"
tool set web kr+ --countries jp,US; chk "kr+ JP,US: rc 0" bash -c "[ $RC = 0 ]"
chk "  └ 스니펫에 KR·JP·US 대역, site.env 에 GEO_WEB_COUNTRIES=JP,US" bash -c "grep -qF 1.0.16.0/20 '$SNIP' && grep -qF 3.0.0.0/10 '$SNIP' && grep -qF 1.11.0.0/16 '$SNIP' && grep -qx 'GEO_WEB_COUNTRIES=JP,US' '$SITE' && grep -qx 'GEO_WEB_MODE=kr+' '$SITE'"
tool set web world; chk "world 로 되돌림: GEO_WEB_MODE 줄 삭제·스니펫 world·목록은 보관" bash -c "[ $RC = 0 ] && ! grep -q '^GEO_WEB_MODE' '$SITE' && grep -q 'mode=world' '$SNIP' && [ -d '$GEO' ]"

echo "== 안전: 목록이 없거나 비면 «모두 차단» 대신 거부·이전 유지"
reset; tool set web kr
: > "$GEO/KR.v4"; rm -f "$GEO/KR.v6"; : > "$CL"; tool set web kr+ --countries JP; chk "KR 대역 파일이 비면 거부(rc 2)" bash -c "[ $RC = 2 ] && grep -q '대역이 목록에 없' '$FR/out'"
chk "  └ 스니펫·site.env 그대로(모두 차단 안 됨)·caddy 호출 없음" bash -c "grep -qx 'GEO_WEB_MODE=kr' '$SITE' && ! grep -q '^caddy' '$CL' && grep -qF 1.11.0.0/16 '$SNIP' && grep -qF 10.0.0.0/8 '$SNIP'"
tool status --json; chk "  └ status 가 목록 문제를 경고" bash -c "python3 -c \"import json; d=json.load(open('$FR/out')); assert not d['ok'] and any('KR' in p for p in d['problems']), d\""
reset; tool set web kr; rm -f "$GEO/manifest.json"; : > "$CL"; tool apply; chk "manifest 가 없으면 apply 거부(rc 2)·스니펫 유지" bash -c "[ $RC = 2 ] && grep -qF 1.11.0.0/16 '$SNIP' && ! grep -q '^caddy' '$CL'"
reset; tool set web kr; echo '{broken' > "$GEO/manifest.json"; tool apply; chk "manifest 손상 → rc 1·스니펫 유지" bash -c "[ $RC = 1 ] && grep -qF 1.11.0.0/16 '$SNIP'"
reset; rm -f "${SRC:?}"/*; tool set web kr; chk "내려받기 실패(원본 없음) → rc 2·모드 변경 안 됨·스니펫 안 생김" bash -c "[ $RC = 2 ] && grep -q 'from-dir' '$FR/out' && ! grep -q GEO_WEB_MODE '$SITE' && [ ! -e '$SNIP' ] && [ ! -d '$GEO' ]"

echo "== caddy validate·reload 실패 시 원복"
reset; tool set web kr; cp "$SNIP" "$FR/snip.good"; cp "$SITE" "$FR/site.good"; touch "$FK/caddy_fail"; : > "$CL"; tool set web kr+ --countries JP
chk "validate 실패 → rc 1" bash -c "[ $RC = 1 ] && grep -q 'validate 실패' '$FR/out'"
chk "  └ 스니펫·site.env 이전 상태로 복구, reload 안 함" bash -c "cmp -s '$FR/snip.good' '$SNIP' && cmp -s '$FR/site.good' '$SITE' && ! grep -q '^systemctl reload' '$CL'"
rm -f "$FK/caddy_fail"; touch "$FK/reload_fail"; tool set web kr+ --countries JP
chk "reload 실패 → rc 1·스니펫·site.env 복구" bash -c "[ $RC = 1 ] && cmp -s '$FR/snip.good' '$SNIP' && cmp -s '$FR/site.good' '$SITE'"
rm -f "$FK/reload_fail"
reset; touch "$FK/caddy_fail"; tool set web kr; chk "첫 설정에서 validate 실패 → 스니펫 파일 안 남김·site.env 복구" bash -c "[ $RC = 1 ] && [ ! -e '$SNIP' ] && ! grep -q GEO_WEB_MODE '$SITE'"

echo "== 예외 IP·예외 사이트"
reset; tool set web kr; tool allow 203.0.113.7; chk "allow 203.0.113.7 → /32 로 정규화돼 스니펫·site.env 에 반영" bash -c "[ $RC = 0 ] && grep -qF 203.0.113.7/32 '$SNIP' && grep -qx 'GEO_ALLOW_CIDRS=203.0.113.7/32' '$SITE'"
for c in "999.1.1.1" "0.0.0.0/0" "::/0" "abc" "1.2.3.4/33"; do BASE=$(snap); tool allow "$c"; chk "allow '$c' 거부(rc 2)·변경 0건" bash -c "[ $RC = 2 ] && [ \"$(snap)\" = \"$BASE\" ]"; done
tool allow 2001:db8::/32; chk "IPv6 예외도 허용" grep -qF 2001:db8::/32 "$SNIP"
BASE=$(snap); tool allow 198.18.0.0/15 --plan; chk "allow --plan 은 변경 0건" bash -c "[ $RC = 0 ] && [ \"$(snap)\" = \"$BASE\" ]"
tool unallow 203.0.113.7; chk "unallow → 스니펫에서 제거(다른 예외는 유지)" bash -c "[ $RC = 0 ] && ! grep -qF 203.0.113.7 '$SNIP' && grep -qF 2001:db8::/32 '$SNIP'"
tool unallow 203.0.113.7; chk "없는 예외 unallow 는 거부(rc 2)" bash -c "[ $RC = 2 ]"
tool exempt alice; chk "exempt alice → not host alice.example.org" bash -c "[ $RC = 0 ] && grep -q 'not host alice.example.org' '$SNIP' && grep -qx 'GEO_WEB_WORLD_SITES=alice' '$SITE'"
tool exempt 'Bad;Name'; chk "exempt 이름 검증(rc 2)" bash -c "[ $RC = 2 ]"
tool unexempt alice; chk "unexempt → not host 줄 사라짐" bash -c "[ $RC = 0 ] && ! grep -q 'not host' '$SNIP'"
reset; tool allow 203.0.113.7; chk "world 에서 allow: site.env 만 바뀌고 스니펫은 world" bash -c "[ $RC = 0 ] && ! grep -q 'not remote_ip 1\\.' '$SNIP' && grep -qx 'GEO_ALLOW_CIDRS=203.0.113.7/32' '$SITE'"

echo "== 지금 접속 허용 여부(plan)"
reset; tool set web kr
for c in "1.11.0.5|True|KR 대역 IP" "8.8.8.8|False|해외 IP" "198.51.100.9|True|ADMIN_CIDRS IP(항상 허용)" "192.168.1.5|True|사설망 IP(항상 허용)"; do
  ip=${c%%|*}; r=${c#*|}; want=${r%%|*}; d=${r#*|}
  SSH_CONNECTION="$ip 5000 10.0.0.1 22" tool plan web kr --json; chk "$d: client_allowed=$want" bash -c "[ \"\$(python3 -c \"import json; print(json.load(open('$FR/out'))['client_allowed'])\")\" = $want ]"
done

echo "== refresh: 거부 기준·오프라인"
reset; tool set web kr; H0=$(md5sum "$GEO/manifest.json" | cut -d' ' -f1); P0=$(md5sum "$SNIP" | cut -d' ' -f1)
nochg(){ [ "$(md5sum "$GEO/manifest.json" | cut -d' ' -f1)" = "$H0" ] && [ "$(md5sum "$SNIP" | cut -d' ' -f1)" = "$P0" ] && [ ! -d "$GEO.new" ]; }
W="$T/w"; mkdir -p "$W"; cp "$GX"/delegated-* "$W/"
python3 - "$W" <<'PY'
import sys, os
w = sys.argv[1]; p = os.path.join(w, "delegated-apnic-extended-sample")
lines = open(p).read().splitlines()
open(p, "w").write("\n".join(lines[:2] + [l for l in lines if "|JP|ipv4|1.0.16.0|" in l]) + "\n")   # apnic 가 거의 비어 대역 수가 30% 넘게 준다
PY
tool refresh --from-dir "$W"; chk "대역 수 30% 넘게 급감 → 거부(rc 2)·이전 목록·스니펫 유지" bash -c "[ $RC = 2 ] && grep -q '30%' '$FR/out'"; chk "  └ 변경 0건" nochg
tool refresh --from-dir "$W" --plan; chk "급감은 --plan 에서도 같은 거부" bash -c "[ $RC = 2 ]"
head -c -20 "$GX/delegated-apnic-extended-sample" > "$W/delegated-apnic-extended-sample"
tool refresh --from-dir "$W"; chk "받다 만 파일(잘린 줄) → 거부/실패·이전 유지" bash -c "[ $RC -ne 0 ] && grep -qE '형식|30%' '$FR/out'"; chk "  └ 변경 0건" nochg
cp "$GX"/delegated-apnic-extended-sample "$W/"; echo "<html>403 Forbidden</html>" > "$W/delegated-arin-extended-sample"
tool refresh --from-dir "$W"; chk "형식이 바뀐/HTML 응답 → rc 1·이전 유지" bash -c "[ $RC = 1 ] && grep -q '읽을 수 있는 대역' '$FR/out'"; chk "  └ 변경 0건" nochg
cp "$GX"/delegated-arin-extended-sample "$W/"; rm -f "$W/delegated-afrinic-extended-sample"
tool refresh --from-dir "$W"; chk "RIR 하나 누락(부분 실패) → rc 2·이전 유지" bash -c "[ $RC = 2 ] && grep -q afrinic '$FR/out'"; chk "  └ 변경 0건" nochg
cp "$GX"/delegated-afrinic-extended-sample "$W/"; echo "00000000000000000000000000000000  delegated-arin-extended-sample" > "$W/delegated-arin-extended-sample.md5"
tool refresh --from-dir "$W"; chk "체크섬 파일이 있고 다르면 → rc 1·이전 유지" bash -c "[ $RC = 1 ] && grep -q md5 '$FR/out'"; chk "  └ 변경 0건" nochg
echo "$(md5sum "$W/delegated-arin-extended-sample" | cut -d' ' -f1)  delegated-arin-extended-sample" > "$W/delegated-arin-extended-sample.md5"
tool refresh --from-dir "$W" --plan; chk "체크섬이 맞으면 통과(--plan)" bash -c "[ $RC = 0 ] && grep -q '거부 기준 통과' '$FR/out'"; chk "  └ 변경 0건" nochg
rm -f "${W:?}"/*.md5; echo "apnic|KR|ipv4|1.99.0.0|256|20110412|allocated|zz" >> "$W/delegated-apnic-extended-sample"
tool refresh --from-dir "$W" --json; chk "정상 갱신(rc 0, 오프라인 불러오기)" bash -c "[ $RC = 0 ] && [ \"\$(python3 -c \"import json; print(json.load(open('$FR/out'))['ok'])\")\" = True ]"
chk "  └ 새 KR 대역이 스니펫에 반영(kr 모드라 재생성)·직전 목록은 geo.prev 에 보관" bash -c "grep -qF 1.99.0.0/24 '$SNIP' && [ -d '$GEO.prev' ] && [ ! -d '$GEO.new' ]"
tool refresh --from-dir "$W/none"; chk "없는 --from-dir → rc 2" bash -c "[ $RC = 2 ]"

echo "== status 경고(30일 초과·불일치·프록시·사이트 블록)"
reset; tool set web kr
python3 - "$GEO/manifest.json" <<'PY'
import json, sys, time
m = json.load(open(sys.argv[1])); m["updated_ts"] = int(time.time()) - 40 * 86400; json.dump(m, open(sys.argv[1], "w"))
PY
tool status --json; chk "목록 40일 → stale=true·경고" bash -c "python3 -c \"import json; d=json.load(open('$FR/out')); assert d['data']['stale'] and not d['ok'] and any('일 지났' in p for p in d['problems']), d\""
reset; tool set web kr; echo "# 손으로 고침" >> "$SNIP"; tool status --json; chk "스니펫을 손으로 고치면 in_sync=false·경고" bash -c "python3 -c \"import json; d=json.load(open('$FR/out')); assert not d['snippet']['in_sync'] and any('다릅니다' in p for p in d['problems']), d\""
tool apply; chk "apply 로 다시 일치" bash -c "[ $RC = 0 ] && ! grep -q 손으로 '$SNIP'"
reset; tool set web kr; printf 'x {\n\ttrusted_proxies static 10.0.0.0/8\n}\n' > "$FR/etc/caddy/Caddyfile"; tool status --json; chk "trusted_proxies 가 있으면 프록시 경고" bash -c "python3 -c \"import json; d=json.load(open('$FR/out')); assert d['proxy_warning'] and any('trusted_proxies' in p for p in d['problems']), d\""
reset; tool set web kr; printf 'a.example.org {\n\timport geo_allow\n\thandle @allowed {\n\t}\n}\n' > "$FR/etc/caddy/sites.d/alice.caddy"; tool status --json
chk "import 없는 사이트 블록 경고(제한이 적용되지 않음)" bash -c "python3 -c \"import json; d=json.load(open('$FR/out')); assert d['sites_without_import']==['alice'] and any('alice' in p for p in d['problems']), d\""
reset; tool apply; tool status --json; chk "world 에서는 목록·프록시·사이트 경고 없음" bash -c "python3 -c \"import json; d=json.load(open('$FR/out')); assert d['mode']=='world' and d['ok'], d\""

echo "== 사용법"
tool; chk "인자 없음 rc 2" bash -c "[ $RC = 2 ]"; tool bogus; chk "알 수 없는 명령 rc 2" bash -c "[ $RC = 2 ]"; tool status extra; chk "status 여분 인자 rc 2" bash -c "[ $RC = 2 ]"; tool apply --auto; chk "--auto 는 refresh 에서만 rc 2" bash -c "[ $RC = 2 ]"

echo "== 통합: patches·Caddyfile·유닛·doctor·조직 이름"
chk "site-caddy 블록 생성에 geo import 가 handle @allowed 앞" grep -qP 'import geo_allow" "\timport tst_geo" "\thandle @allowed' "$R/host/sbin/tst-site-caddy"
chk "Caddyfile 템플릿: 스니펫 import 와 포털 블록 import" bash -c "grep -q '^import /etc/caddy/tst-geo.caddy' '$R/caddy/Caddyfile.tmpl' && grep -q 'import tst_geo' '$R/caddy/Caddyfile.tmpl'"
chk "geo-refresh 서비스·타이머(--auto)" bash -c "grep -q 'tst-geo refresh --auto' '$R/host/systemd/tst-geo-refresh.service' && grep -q 'OnCalendar' '$R/host/systemd/tst-geo-refresh.timer'"
chk "85-units.sh 가 geo-refresh 타이머를 켠다" grep -q 'db-policy geo-refresh' "$H/kit/stages/85-units.sh"
chk "doctor 가 geo status 를 점검(문법 통과)" bash -c "grep -q 'PFX-geo' '$R/host/sbin/tst-doctor' && bash -n '$R/host/sbin/tst-doctor'"
finish
