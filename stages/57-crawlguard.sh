#!/usr/bin/env bash
# 크롤링·스캔 방어(선택 모듈 crawlguard, 1.9.0): 설정·허용 목록 만들기 → <접두어>-crawlguard apply(nft 문법 검사 → 적재 + Caddy 조각 validate → reload) → 타이머·부팅 유닛 켜기.
# 기본 모드는 monitor(기록만 — 어떤 요청도 막지 않는다). 이미 있는 설정·상태·허용 목록·모드는 보존한다(update 때 enforce 가 monitor 로 돌아가지 않는다).
# 모듈을 끄고 설치기를 다시 실행하면 «끄기»(타이머·nft 표·Caddy 조각 되돌림, 설정·상태는 남김). 이 단계는 50(Caddy) 뒤에 돈다 — Caddyfile 이 조각 파일을 import 한다.
set -uo pipefail
O=/opt/$PFX; E=/etc/$PFX/crawlguard; V=/var/lib/$PFX/crawlguard; TOOL=/usr/local/sbin/$PFX-crawlguard
echo "== 크롤링 방어(crawlguard)"
case " $DEVMARU_MODULES " in *" crawlguard "*) ON=1;; *) ON=0;; esac
if [ "$ON" = 0 ]; then
  # 꺼짐: 켜 둔 적이 있을 때(상태 파일·타이머)만 끄기를 돌린다 — 켠 적 없는 서버는 아무것도 하지 않는다
  if [ -e "$V/state.json" ] || systemctl is-enabled --quiet "$PFX-crawlguard-judge.timer" 2>/dev/null; then
    if "$TOOL" off; then echo "성공: 크롤링 방어 끔(설정·상태는 $E · $V 에 남김 — 다시 켜면 이어서 씁니다)"; else echo "실패: 크롤링 방어 끄기가 일부 실패했습니다(sudo $PFX-crawlguard status)"; echo "결과: 실패"; exit 1; fi
  else echo "안내: crawlguard 모듈을 선택하지 않아 건너뜀"; fi
  echo "결과: 통과"; exit 0
fi
[ -x "$TOOL" ] && [ -r "$O/scripts/$PFX-crawlguard-lib.py" ] || { echo "실패: crawlguard 도구가 없습니다(20 단계를 다시 실행하세요)"; echo "결과: 실패"; exit 1; }
install -d -o root -g root -m 0755 "$E" "$V"
[ -e "$E/crawlguard.conf" ] || { install -m 0644 "$E/crawlguard.conf.default" "$E/crawlguard.conf" && echo "성공: 설정 $E/crawlguard.conf 생성(모드 monitor)"; } || { echo "실패: 기본 설정($E/crawlguard.conf.default)이 없습니다"; echo "결과: 실패"; exit 1; }
# 고정 허용 목록: 루프백·사설망 + ADMIN_CIDRS + GEO_ALLOW_CIDRS — 없을 때만 만든다(이후 변경은 `$PFX-crawlguard allow add|del`)
if [ ! -e "$E/allow.txt" ]; then
  GEO=$(sed -n 's/^GEO_ALLOW_CIDRS=//p' "/etc/$PFX/site.env" 2>/dev/null | tail -1 | tr -d "'\"")
  python3 - "$E/allow.txt" "${ADMIN_CIDRS:-}" "$GEO" <<'PY' || { echo "실패: 허용 목록 생성 실패"; echo "결과: 실패"; exit 1; }
import ipaddress, os, re, sys
out, admin, geo = sys.argv[1:4]
rows = [("127.0.0.0/8", "루프백"), ("::1/128", "루프백(IPv6)"), ("10.0.0.0/8", "내부망"), ("172.16.0.0/12", "내부망·docker"), ("192.168.0.0/16", "내부망"), ("fc00::/7", "내부망(IPv6)")]
seen = {c for c, _ in rows}
for label, val in (("ADMIN_CIDRS", admin), ("GEO_ALLOW_CIDRS", geo)):
    for c in [x for x in re.split(r"[,\s]+", val) if x]:
        try: n = str(ipaddress.ip_network(c, strict=False))
        except ValueError: print(f"경고: {label} 의 {c!r} 는 CIDR 형식이 아니라 허용 목록에 넣지 않았습니다"); continue
        if n not in seen: seen.add(n); rows.append((n, label))
tmp = out + ".new"
with open(tmp, "w", encoding="utf-8") as f:
    f.write("# 고정 허용 목록 — 한 줄에 CIDR 하나, # 뒤는 메모. 한도·자동 차단을 받지 않는다. 관리: " + os.environ.get("PFX", "") + "-crawlguard allow add|del|list\n")
    for c, note in rows: f.write(f"{c}  # {note}\n")
os.chmod(tmp, 0o644); os.replace(tmp, out)
print(f"성공: 허용 목록 {out} 생성({len(rows)}개 — 루프백·사설망·ADMIN_CIDRS·GEO_ALLOW_CIDRS)")
PY
fi
if ! "$TOOL" apply; then echo "실패: $PFX-crawlguard apply 실패 — 아무것도 켜지 않았습니다(원인은 위 메시지 · sudo $PFX-crawlguard plan --show)"; echo "결과: 실패"; exit 1; fi
bad=0
systemctl daemon-reload
if systemctl enable --now "$PFX-crawlguard-judge.timer" "$PFX-crawlguard-learn.timer" >/dev/null 2>&1; then echo "성공: 타이머 $PFX-crawlguard-judge.timer · $PFX-crawlguard-learn.timer"; else echo "실패: 크롤링 방어 타이머를 켜지 못함"; bad=1; fi
if systemctl enable "$PFX-crawlguard-nft.service" >/dev/null 2>&1; then echo "성공: 부팅 복원 유닛 $PFX-crawlguard-nft.service"; else echo "실패: $PFX-crawlguard-nft.service 를 켜지 못함(재부팅하면 nft 표가 사라집니다)"; bad=1; fi
"$TOOL" learn-ips >/dev/null 2>&1 || echo "경고: 첫 learn-ips 실패(타이머가 다시 시도) — 관리자 SSH 로그인 IP 가 아직 면제되지 않았습니다"
"$TOOL" status | sed 's/^/  /'
MODE=$("$TOOL" status --json 2>/dev/null | python3 -c 'import json,sys; print(json.load(sys.stdin)["mode"])' 2>/dev/null)
echo "안내: 모드 ${MODE:-?} — monitor 는 기록만 하고 아무것도 막지 않습니다. 기록: $V/judge.jsonl · enforce 는 72시간 이상 지켜본 뒤 sudo $PFX-crawlguard mode enforce (docs/CRAWLGUARD.md)"
[ "$bad" = 0 ] && echo "결과: 통과" || { echo "결과: 실패"; exit 1; }
