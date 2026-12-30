#!/usr/bin/env bash
# Kordoc 풀(선택 모듈 kordoc-pool): LB(haproxy) + 일반 풀(문서·텍스트) + 무거운 풀(OCR·큰 스캔) + 자동 켜기/끄기 컨트롤러. 선택: GPU(site.env KORDOC_POOL_GPU=1).
# 켬: <접두어>-kordoc-pool-setup apply(풀 컨테이너 생성·컨트롤러 켬·회원 망 허용 목록·관리형 MCP 호출처). 업데이트 때 kordoc 판이 바뀌었으면 풀 이미지도 새 판으로 교체한다.
# 꺼짐: 켠 적 있을 때만 걷어낸다(이미지·모델 볼륨·설정은 남김). 단일 kordoc 컨테이너는 어느 쪽이든 그대로 둔다. 이 단계는 65(관리형 MCP 의존성) 뒤에 돈다.
set -uo pipefail
TOOL=/usr/local/sbin/$PFX-kordoc-pool-setup
echo "== Kordoc 풀(kordoc-pool)"
case " $DEVMARU_MODULES " in *" kordoc-pool "*) ON=1;; *) ON=0;; esac
if [ "$ON" = 0 ]; then
  if [ -x "$TOOL" ] && { docker inspect kordoc-lb >/dev/null 2>&1 || systemctl is-enabled --quiet "$PFX-kordoc-pool.service" 2>/dev/null; }; then
    if "$TOOL" off; then echo "결과: 통과"; else echo "실패: 풀 끄기가 일부 실패했습니다(sudo $PFX-kordoc-pool-setup status)"; echo "결과: 실패"; exit 1; fi
  else echo "안내: kordoc-pool 모듈을 선택하지 않아 건너뜀"; echo "결과: 통과"; fi
  exit 0
fi
[ -x "$TOOL" ] && [ -x "/usr/local/sbin/$PFX-kordoc-pool" ] && [ -r "/opt/$PFX/compose/kordoc-pool/compose.yml" ] || { echo "실패: kordoc 풀 도구·compose 가 없습니다(20 단계를 다시 실행하세요)"; echo "결과: 실패"; exit 1; }
cores=$(nproc 2>/dev/null || echo 0); memg=$(awk '/MemTotal/{print int($2/1048576)}' /proc/meminfo)
{ [ "$cores" -lt 8 ] || [ "$memg" -lt 16 ]; } && echo "경고: 이 서버는 코어 ${cores}개·메모리 ${memg}GB 입니다 — 풀은 코어 8개·메모리 16GB 이상을 권장합니다(작으면 상한을 줄여 만들지만 단일 kordoc 이 더 나을 수 있음)"
if "$TOOL" apply; then echo "안내: 단일 kordoc 컨테이너는 그대로 있습니다(되돌리기·판 기준). 끄려면 MODULES 에서 kordoc-pool 을 빼고 설치기를 다시 실행하세요"; echo "결과: 통과"
else echo "실패: kordoc 풀 설치 실패 — sudo $PFX-kordoc-pool-setup status · docker logs kordoc-lb"; echo "결과: 실패"; exit 1; fi
