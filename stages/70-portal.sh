#!/usr/bin/env bash
# 포털: 정적 페이지를 공개 경로에 둔다.
set -euo pipefail
R=$RENDERED/portal; P=/srv/$PFX/public
echo "== 포털 배치"
install -d "$P/portal/guide" "$P/skills" "$P/tools" "$P/assets"
install -m 0644 "$R/portal.html" "$P/portal/index.html"
install -m 0644 "$R/guide.html" "$P/portal/guide/index.html"
install -m 0644 "$R/skills.html" "$P/skills/index.html"
install -m 0644 "$R/tools.html" "$P/tools/index.html"
for f in "$R"/static/*; do install -m 0644 "$f" "$P/portal/$(basename "$f")"; done
[ -e "$P/skills/index.json" ] || printf '{"schema_version":1,"generated_at":"%s","core_skills":[],"skills":[]}\n' "$(date -u +%FT%TZ)" > "$P/skills/index.json"
[ -e "$P/tools/index.json" ] || echo '{"schema_version":1,"tools":[]}' > "$P/tools/index.json"
# 1.9.6: Core 스킬 카드·도구 목록을 채운다(Golden 이미지 안 스킬·켜진 모듈 기준). 이 단계는 업데이트 때도 다시 돌아 skills.html 을 덮어쓰므로 카드도 여기서 다시 만든다.
"/usr/local/sbin/$PFX-portal-sync" || echo "경고: 포털 목록 채우기 실패 — sudo $PFX-portal-sync"
chmod -R a+rX "$P"
echo "성공: 포털 페이지 배치($P)"
echo "결과: 통과"
