#!/usr/bin/env bash
# Caddy: 템플릿 + 선택 모듈을 합쳐 /etc/caddy/Caddyfile 을 만들고 검증·적용한다.
set -euo pipefail
O=/opt/$PFX; C=/etc/caddy
has(){ case " $DEVMARU_MODULES " in *" $1 "*) return 0;; esac; return 1; }
echo "== 웹 서버(Caddy)"
install -d -m 0755 "$C/members.d" "$C/sites.d" "$C/apps.d" /var/log/caddy
[ -e "$C/geo-allow.caddy" ] || cat > "$C/geo-allow.caddy" <<'X'
# 접속 허용 대역 스니펫 — 멤버 사이트·Paseo 블록이 import 하고 @allowed 에 맞는 요청만 통과시킨다.
# 기본은 모두 허용. 국가·대역을 제한하려면 remote_ip 뒤의 목록을 허용할 대역으로 바꾼다.
(geo_allow) {
	@allowed remote_ip 0.0.0.0/0 ::/0
}
X
# 접속 지역 제한 스니펫 — Caddyfile 과 멤버 사이트 블록이 import 한다. 기본(world)은 아무도 막지 않는 형태(내용은 $PFX-geo 가 만드는 것과 같아야 한다)
[ -e "$C/$PFX-geo.caddy" ] || cat > "$C/$PFX-geo.caddy" <<X
# $PFX-geo 가 만든 파일 — 직접 고치지 마세요(site.env 의 GEO_* 와 $PFX-geo set 으로 바꿉니다)
# mode=world (제한 없음)
(${PFX}_geo) {
	@geo_denied not remote_ip 0.0.0.0/0 ::/0
	handle @geo_denied {
		respond "접속 지역 제한" 403
	}
}
X
[ -e "$C/$PFX-shared.caddy" ] || : > "$C/$PFX-shared.caddy"
# 크롤링 방어 조각(선택 모듈 crawlguard, 1.9.0) — Caddyfile 템플릿이 import 한다. 파일이 없으면 «아무것도 안 하는 기본 형태» 를 만든다(내용은 라이브러리의 off_snippet 과 같다 —
# 모듈을 켜면 57 단계가 $PFX-crawlguard apply 로 채우고, 이미 있는 파일은 여기서 덮어쓰지 않는다). 색인 허용 앱 블록이 import crawlguard_index 를 써도 항상 정의돼 있게 한다.
[ -e "$C/$PFX-crawlguard.caddy" ] || { python3 - "$O/scripts/$PFX-crawlguard-lib.py" > "$C/$PFX-crawlguard.caddy.new" <<'PY' && mv "$C/$PFX-crawlguard.caddy.new" "$C/$PFX-crawlguard.caddy"
import importlib.util, sys
spec = importlib.util.spec_from_file_location("cg_lib", sys.argv[1]); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
sys.stdout.write(m.off_snippet())
PY
}
[ -e "$C/$PFX-link.caddy" ] || : > "$C/$PFX-link.caddy"   # 회원 안내 1회 열람 링크 연결 조각(53 단계가 채운다)
chown caddy:caddy /var/log/caddy 2>/dev/null || true
T=$(mktemp)
LC=""; [ "${TLS_MODE:-acme}" = internal ] && LC=$'\tlocal_certs\n'
# 전역: 헤더 읽기 10초 제한(slowloris — read_body 는 큰 업로드를 끊으므로 두지 않는다) · 기본(오류) 로그에서도 /start/ 뒤 경로(1회 열람 링크 토큰)를 지운다
LC+=$'\tservers {\n\t\ttimeouts {\n\t\t\tread_header 10s\n\t\t}\n\t}\n\tlog {\n\t\tformat filter {\n\t\t\twrap json\n\t\t\tfields {\n\t\t\t\trequest>uri regexp "(?i)(/+start/)[^?]*|\\?.*" "$1"\n\t\t\t}\n\t\t}\n\t}\n'
{ printf '{\n\temail %s\n%s}\n\n' "$ADMIN_EMAIL" "$LC"; cat "$O/caddy/Caddyfile.tmpl"
  has files && cat "$O/caddy/modules/files.caddy"; has cockpit && cat "$O/caddy/modules/cockpit.caddy"
  has n8n && cat "$O/caddy/modules/n8n.caddy"; has uptime-kuma && cat "$O/caddy/modules/uptime-kuma.caddy"; has smb && cat "$O/caddy/modules/smb-acme.caddy"
  # admin: 값(__ADMIN_*__)을 채우고, 사설 IP 블록은 ADMIN_LAN_ADDR 이 있을 때만 남긴다
  if has admin; then
    LANDEL='/^# >>> admin-lan$/,/^# <<< admin-lan$/d'; [ -n "${ADMIN_LAN_ADDR:-}" ] && LANDEL='/^# >>> admin-lan$/d;/^# <<< admin-lan$/d'
    sed -e "$LANDEL" -e "s|__ADMIN_WEB_CIDRS__|${ADMIN_WEB_CIDRS:-${ADMIN_CIDRS:-127.0.0.1/32}}|g" -e "s|__ADMIN_WEB_PORT__|${ADMIN_WEB_PORT:-8433}|g" \
      -e "s|__ADMIN_LOCAL_PORT__|${ADMIN_LOCAL_PORT:-8444}|g" -e "s|__ADMIN_LAN_ADDR__|${ADMIN_LAN_ADDR:-}|g" "$O/caddy/modules/admin.caddy"
  fi
  true; } > "$T"
[ -f "$C/Caddyfile" ] && cp -a "$C/Caddyfile" "$C/Caddyfile.bak.$(date +%Y%m%d-%H%M%S)"
install -m 0644 "$T" "$C/Caddyfile"; rm -f "$T"
if caddy validate --config "$C/Caddyfile" >/dev/null 2>&1; then echo "성공: caddy validate"
else caddy validate --config "$C/Caddyfile" 2>&1 | tail -5; echo "실패: Caddyfile 검증 실패"; exit 1; fi
# root 로 validate 하면 로그 파일이 root 소유로 생긴다 — caddy 가 못 연다
chown -R caddy:caddy /var/log/caddy
systemctl enable caddy >/dev/null 2>&1; systemctl reload-or-restart caddy
sleep 2; systemctl is-active --quiet caddy && echo "성공: caddy 동작 중" || { echo "실패: caddy 가 시작되지 않음(journalctl -u caddy)"; exit 1; }
echo "결과: 통과"
