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
[ "$bad" = 0 ] && echo "결과: 통과" || { echo "결과: 실패"; exit 1; }
