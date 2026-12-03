#!/usr/bin/env bash
# 주기 작업(systemd 타이머) 켜기: 회원 사이트 공개 동기화 · 앱 동기화 · DB 정책 · 접속 지역 대역 목록 갱신(제한을 켠 경우에만 동작) · 초기 비밀번호 만료 점검(INITIAL_PASSWORD_DAYS=0 이면 아무것도 안 함). 백업 타이머는 사용자가 정한다.
set -uo pipefail
echo "== 주기 작업 켜기"
bad=0
for t in site-sync app-sync db-policy geo-refresh member-password-expire; do
  if systemctl enable --now "$PFX-$t.timer" >/dev/null 2>&1; then echo "성공: $PFX-$t.timer"; else echo "실패: $PFX-$t.timer 를 켜지 못함"; bad=1; fi
done
# 접속 지역 제한(서버 전체) 부팅 유닛: 모드가 world 가 아닐 때만 켠다(설치 때 아무것도 막지 않는다). enable 만 하고 지금 적재하지는 않는다
case "$(sed -n 's/^GEO_SERVER_MODE=//p' "/etc/$PFX/site.env" 2>/dev/null | tail -1 | tr -d "\"'")" in
  ""|world) ;;
  *) if systemctl enable "$PFX-geo-server.service" >/dev/null 2>&1; then echo "성공: $PFX-geo-server.service"; else echo "실패: $PFX-geo-server.service 를 켜지 못함"; bad=1; fi;;
esac
# 회원 컨테이너 사이 차단(F2): 40-services 의 compose 재생성(공용 도구 고정 IP) «뒤» 에 켠다 — 먼저 켜면 그 사이 회원이 공용 도구를 못 쓴다.
# site.env NETISO=off 면(관리자가 netiso off 로 껐다) 다시 켜지 않는다. 실패해도 설치는 계속한다(통신은 열린 채 — fail-open, doctor 가 실패로 표시).
if [ -e "${INSTALL_STATE:-/nonexistent}/netiso-skip" ]; then echo "경고: 고정 IP 사전 검사가 거부돼 회원 컨테이너 사이 차단을 켜지 않았습니다 — 회원 컨테이너끼리 통신이 열려 있습니다(sudo $PFX-netiso plan)"
elif [ "$(sed -n 's/^NETISO=//p' "/etc/$PFX/site.env" 2>/dev/null | tail -1 | tr -d "'\"")" != off ]; then
  if "/usr/local/sbin/$PFX-netiso" apply; then echo "성공: 회원 컨테이너 사이 차단"; else echo "경고: 회원 컨테이너 사이 차단을 켜지 못했습니다 — 회원 컨테이너끼리 통신이 열려 있습니다(sudo $PFX-netiso plan)"; fi
else echo "건너뜀: 회원 컨테이너 사이 차단은 NETISO=off 로 꺼져 있습니다(켜기: sudo $PFX-netiso apply)"; fi
[ "$bad" = 0 ] && echo "결과: 통과" || { echo "결과: 실패"; exit 1; }
