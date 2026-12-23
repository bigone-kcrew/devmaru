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
# obsidian 모듈(1.14.0): vault.caddy 가 쓰는 환경 변수(관리자 이름 접두어·CouchDB 포트)를 0600 파일 + caddy 서비스 드롭인으로 넘긴다 — Caddyfile(0644)에는 값을 넣지 않는다.
# 켠 서버에서만 만든다. 드롭인은 EnvironmentFile=- 라 파일이 없어도 caddy 는 시작한다(그때 관리자 차단은 기본 이름 admin 기준이므로 59 단계의 H3 자체 점검이 잡는다).
if has obsidian && [ -s "$O/config/env/vault.env" ]; then
  install -d -m 0700 "/etc/$PFX/secrets"; VENVF="/etc/$PFX/secrets/vault-caddy.env"; VDROP=/etc/systemd/system/caddy.service.d/$PFX-vault-env.conf
  { "/usr/local/sbin/$PFX-vault-couchdb-init" --caddy-env "$O/config/env/vault.env"; printf 'VAULT_PORT=%s\n' "$(sed -n 's/^VAULT_PORT=//p' "$O/config/env/vault.env" | head -1)"; } | while IFS= read -r l; do printf "%s='%s'\n" "${l%%=*}" "${l#*=}"; done > "$VENVF.new" \
    && chmod 0600 "$VENVF.new" && mv "$VENVF.new" "$VENVF" || { echo "실패: vault Caddy 환경 파일 생성 실패"; exit 1; }
  install -d -m 0755 /etc/systemd/system/caddy.service.d
  printf '%s\n' "# $PFX obsidian 모듈 — vault.caddy 의 환경 변수(관리자 이름 접두어·포트)" '[Service]' "EnvironmentFile=-$VENVF" > "$VDROP.new" && chmod 0644 "$VDROP.new" && mv "$VDROP.new" "$VDROP"
  systemctl daemon-reload
  echo "성공: vault Caddy 환경($VENVF · caddy 드롭인)"
fi
chown caddy:caddy /var/log/caddy 2>/dev/null || true
T=$(mktemp)
LC=""; [ "${TLS_MODE:-acme}" = internal ] && LC=$'\tlocal_certs\n'
# 전역: 헤더 읽기 10초 제한(slowloris — read_body 는 큰 업로드를 끊으므로 두지 않는다) · 기본(오류) 로그에서도 /start/ 뒤 경로(1회 열람 링크 토큰)를 지운다
# 1.17.0: grace_period 3s — 무한 grace 면 restart 때 caddy.service TimeoutStopSec(5s)에 걸려 SIGKILL → OnFailure 거짓 알림(실측). 3s 로 그 안에 끝낸다
LC+=$'\tgrace_period 3s\n'
LC+=$'\tservers {\n\t\ttimeouts {\n\t\t\tread_header 10s\n\t\t}\n\t}\n\tlog {\n\t\tformat filter {\n\t\t\twrap json\n\t\t\tfields {\n\t\t\t\trequest>uri regexp "(?i)(/+start/)[^?]*|\\?.*" "$1"\n\t\t\t}\n\t\t}\n\t}\n'
{ printf '{\n\temail %s\n%s}\n\n' "$ADMIN_EMAIL" "$LC"; cat "$O/caddy/Caddyfile.tmpl"
  has files && cat "$O/caddy/modules/files.caddy"; has obsidian && cat "$O/caddy/modules/vault.caddy"; has cockpit && cat "$O/caddy/modules/cockpit.caddy"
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
# 보안 점검 2026-12-23(H1): Caddy 관리 API 를 127.0.0.1:2019(같은 호스트 누구나) 대신 유닉스 소켓(/run/caddy/admin.sock, caddy 소유 0200)으로.
#   CADDY_ADMIN 은 서버와 «systemctl reload caddy»(ExecReload) 둘 다에 적용된다. 드롭인이 새로 생기거나 바뀌면 reload 가 아니라 restart(1~3초 끊김) 1회.
ADROP=/etc/systemd/system/caddy.service.d/$PFX-admin-socket.conf
ANEW=$(printf '%s\n' "# $PFX — Caddy 관리 API 유닉스 소켓(보안 점검 H1). 손으로 reload: caddy reload --config $C/Caddyfile --address unix//run/caddy/admin.sock" '[Service]' 'Environment=CADDY_ADMIN=unix//run/caddy/admin.sock' 'RuntimeDirectory=caddy' 'RuntimeDirectoryMode=0750')
CRESTART=0
if [ "$(cat "$ADROP" 2>/dev/null)" != "$ANEW" ]; then
  # 먼저 옛 관리 주소로 reload 해 돌고 있는 caddy 가 grace_period 3s 를 받게 한다 — 아니면 아래 restart 가 옛 무한 grace 로 TimeoutStopSec 를 넘겨 SIGKILL(거짓 실패 알림)
  systemctl is-active --quiet caddy && systemctl reload caddy >/dev/null 2>&1 || true
  install -d -m 0755 /etc/systemd/system/caddy.service.d; printf '%s\n' "$ANEW" > "$ADROP.new" && chmod 0644 "$ADROP.new" && mv "$ADROP.new" "$ADROP"; systemctl daemon-reload; CRESTART=1
fi
systemctl enable caddy >/dev/null 2>&1; if [ $CRESTART = 1 ]; then systemctl restart caddy; else systemctl reload-or-restart caddy; fi
sleep 2; systemctl is-active --quiet caddy && echo "성공: caddy 동작 중" || { echo "실패: caddy 가 시작되지 않음(journalctl -u caddy)"; exit 1; }
SB=/usr/local/sbin
# >>> domain-resync (1.9.3)
# 도메인을 바꿔 다시 설치해도 회원 블록(sites.d·members.d·apps.d)은 만들 때만 쓰는 파일이라 옛 이름으로 남고, Caddy 가 옛 이름으로 인증서를 계속 요청한다.
# 도구가 만든 블록(첫 줄 표시)인데 주소 줄이 지금 DOMAIN 이 아니면 그 도구로 다시 쓴다. 저장한 상태 없이 파일 내용으로 판단하므로
# 같은 도메인이면 아무것도 호출하지 않고, site.env 를 먼저 고친 뒤 update 하거나 --resume 해도 동작한다. 도구 실패는 경고만 한다(설치는 계속).
stale(){ # <폴더> <도구> — 주소가 <이름>.<접미사> 가 아닌 도구 블록의 이름들(접미사: site·app=DOMAIN, paseo=paseo.DOMAIN)
  local f m sfx=$DOMAIN; [ "$2" = paseo-caddy ] && sfx=paseo.$DOMAIN
  for f in "$C/$1"/*.caddy; do
    [ -e "$f" ] || continue; m=$(basename "$f" .caddy)
    grep -q "^# $PFX-$2: $m " "$f" && ! grep -qxF "$m.$sfx {" "$f" && echo "$m"
  done; return 0; }
# 도구에는 렌더 때 DOMAIN 이 박혀 있다 — --only 로 20 단계를 건너뛰면 도구가 옛 도메인으로 다시 쓰므로, 호출 뒤 주소를 다시 확인해 «성공» 을 말한다
still(){ stale "$1" "$2" | grep -x "$3" >/dev/null; }   # -q 를 쓰면 grep 이 먼저 끝나 stale 이 SIGPIPE(141)를 맞고 pipefail 아래서 «남지 않음» 으로 오판한다(회원 2명 이상)
STALE_TOOL_HINT="도구가 옛 도메인으로 렌더돼 있습니다(--only 로 일부 단계만 돌렸나요?). 20 단계부터 전체를 다시 적용하세요: sudo python3 /opt/devmaru-kit/bin/devmaru-install --config /etc/$PFX/site.env --yes"
for m in $(stale sites.d site-caddy); do   # 스스로 공용 락을 잡는다 — flock 으로 감싸지 않는다
  if "$SB/$PFX-site-caddy" add "$m" 2>&1 | sed 's/^/    /'; then
    if still sites.d site-caddy "$m"; then echo "경고: 회원 웹 블록이 옛 도메인으로 남음 — $m: $STALE_TOOL_HINT"; else echo "성공: 회원 웹 블록 새 도메인으로 — $m.$DOMAIN"; fi
  else echo "경고: 회원 웹 블록이 옛 도메인으로 남음 — sudo $PFX-site-caddy add $m"; fi
done
for m in $(stale members.d paseo-caddy); do
  if flock /run/$PFX-paseo-caddy.lock "$SB/$PFX-paseo-caddy" add "$m" 2>&1 | sed 's/^/    /'; then
    if still members.d paseo-caddy "$m"; then echo "경고: Paseo 직접 연결 블록이 옛 도메인으로 남음 — $m: $STALE_TOOL_HINT"; else echo "성공: Paseo 직접 연결 블록 새 도메인으로 — $m.paseo.$DOMAIN"; fi
  else echo "경고: Paseo 직접 연결 블록이 옛 도메인으로 남음(개발환경이 꺼져 있으면 켠 뒤) — sudo flock /run/$PFX-paseo-caddy.lock $PFX-paseo-caddy add $m"; fi
done
if [ -n "$(stale apps.d app-sync)" ]; then
  if "$SB/$PFX-app-sync" 2>&1 | sed 's/^/    /'; then
    if [ -n "$(stale apps.d app-sync)" ]; then echo "경고: 회원 앱 블록이 옛 도메인으로 남음 — $STALE_TOOL_HINT"; else echo "성공: 회원 앱 블록 다시 맞춤($PFX-app-sync)"; fi
  else echo "경고: 회원 앱 블록 동기화 실패 — 1분 타이머가 다시 시도합니다(sudo $PFX-app-sync)"; fi
fi
# <<< domain-resync
echo "결과: 통과"
