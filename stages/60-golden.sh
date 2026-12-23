#!/usr/bin/env bash
# Golden 이미지(회원 개발환경): 업스트림 재료를 받아 설치 서버에서 직접 빌드한다(수십 분, 인터넷 필요).
set -uo pipefail
case " $DEVMARU_MODULES " in *" golden "*) ;; *) echo "안내: golden 모듈을 선택하지 않아 건너뜀"; echo "결과: 통과"; exit 0;; esac
O=/opt/$PFX; D=$O/images/dev; VER=$(cat "$D/GOLDEN_VERSION" 2>/dev/null || cat "$KIT/VERSION"); IMG=$PFX-dev:$VER   # Golden 버전은 킷 버전과 따로 센다(golden/GOLDEN_VERSION)
# 포인터(GOLDEN_IMAGE)가 이 킷의 이전 이미지를 가리키면 새 이미지로 옮긴다. 운영자가 promote 로 더 높은 버전을 올렸으면 건드리지 않는다.
move_pointer(){ local P=$O/config/dev-container.env cur; cur=$(sed -n "s/^GOLDEN_IMAGE=$PFX-dev://p" "$P" 2>/dev/null)
  [ -n "$cur" ] && [ "$cur" != "$VER" ] && [ "$(printf '%s\n%s\n' "$cur" "$VER" | sort -V | tail -1)" = "$VER" ] || return 0
  sed -i "s|^GOLDEN_IMAGE=.*|GOLDEN_IMAGE=$IMG|" "$P" && echo "안내: Golden 포인터 $cur → $VER (되돌리려면 $P 의 GOLDEN_IMAGE 를 이전 값으로)"; }
# 1.9.3: Golden 이미지에는 도메인이 구워진다(회원 도구의 주소·스킬 허브 portal.<도메인> 등). 같은 버전이면 다시 빌드하지 않으므로, 도메인을 바꾼 뒤에는
# 회원이 쓰는 이미지(GOLDEN_IMAGE)가 옛 도메인일 수 있다 — 이미지 안 $PFX-site 의 DOM= 값을 보고 다르면 경고만 한다(자동 재빌드는 수십 분 걸리고 회원 갱신이 따라야 해서 하지 않는다).
domain_check(){ local gi old; gi=$(sed -n 's/^GOLDEN_IMAGE=//p' "$O/config/dev-container.env" 2>/dev/null | tail -1); [ -n "$gi" ] || return 0
  old=$(docker run --rm --pull never --network none --entrypoint sed "$gi" -n 's/.*; DOM=\([^;]*\);.*/\1/p' "/usr/local/bin/$PFX-site" 2>/dev/null | head -1)
  [ -n "$old" ] && [ "$old" != "$DOMAIN" ] || return 0
  echo "경고: 회원 개발환경 이미지($gi)에 옛 도메인($old)이 남아 있습니다 — 회원 도구·스킬 허브 주소가 옛 이름입니다"
  if [ "$gi" = "$IMG" ]; then echo "경고: 다시 빌드: sudo env GOLDEN_REBUILD=1 python3 $KIT/bin/devmaru-install --config /etc/$PFX/site.env --yes --only 60 → 그다음 sudo $PFX-member-update-all --check · sudo $PFX-member-update-all"
  else echo "경고: 승격한 이미지입니다 — sudo $PFX-golden rc 로 새로 빌드·검증하고 promote 한 뒤 sudo $PFX-member-update-all (docs/GOLDEN.md)"; fi; }
echo "== Golden 이미지 빌드"
# 1.13.0: 최소 버전·평가한 Paseo(releases/mins.conf) — 없을 때만 처음 값을 놓는다(운영자가 고친 값은 그대로)
[ -e "$D/releases/mins.conf" ] || { [ -f "$D/releases/mins.conf.seed" ] && install -m 0644 "$D/releases/mins.conf.seed" "$D/releases/mins.conf" && echo "안내: $D/releases/mins.conf 를 처음 값으로 만들었습니다"; }
# 1.16.0: 킷 이미지가 싣는 Paseo 는 킷이 평가한 값이다 — 기존 mins.conf 의 PASEO_EVALUATED 가 seed 보다 낮을 때만 seed 값으로 올린다(운영자가 더 높게 고친 값은 그대로)
mins_raise(){ local m=$D/releases/mins.conf sv cv; sv=$(sed -n 's/^PASEO_EVALUATED=//p' "$D/releases/mins.conf.seed" 2>/dev/null | tail -1); cv=$(sed -n 's/^PASEO_EVALUATED=//p' "$m" 2>/dev/null | tail -1)
  [ -n "$sv" ] && [ -n "$cv" ] && [ "$cv" != "$sv" ] && [ "$(printf '%s\n%s\n' "$cv" "$sv" | sort -V | tail -1)" = "$sv" ] || return 0
  sed -i "s/^PASEO_EVALUATED=.*/PASEO_EVALUATED=$sv/" "$m" && echo "안내: $m 의 PASEO_EVALUATED $cv → $sv (킷 Golden 이 싣는 평가한 Paseo)"; }
mins_raise
if docker image inspect "$IMG" >/dev/null 2>&1 && [ "${GOLDEN_REBUILD:-0}" != 1 ]; then
  echo "안내: 이미 있음 — $IMG (다시 빌드하려면 GOLDEN_REBUILD=1)"; move_pointer; domain_check; echo "결과: 통과"; exit 0; fi
echo "  > 1/2 업스트림 재료 내려받기(스킬·플러그인·agent-browser 등)"
( cd "$D" && bash ./fetch-upstream.sh ) || { echo "실패: 업스트림 재료 내려받기 실패"; echo "결과: 실패"; exit 1; }
echo "  > 2/2 이미지 빌드 시작: $IMG (음성 모델 ${GOLDEN_VOICE:-0} · 사무 문서 도구 ${GOLDEN_OFFICE:-1}) — 처음에는 수십 분 걸립니다"
LOG=/var/log/$PFX-golden-build.log; : > "$LOG"
( while sleep 60; do echo "  > 빌드 진행 중… 경과 ${SECONDS}초 — $(tail -n1 "$LOG" | cut -c1-90)"; done ) & TICK=$!
trap 'kill $TICK 2>/dev/null' EXIT
S=$SECONDS
if DOCKER_BUILDKIT=1 docker build --progress=plain --build-arg "INSTALL_VOICE_MODELS=${GOLDEN_VOICE:-0}" --build-arg "INSTALL_OFFICE=${GOLDEN_OFFICE:-1}" ${DEPS_MIN_AGE_HOURS:+--build-arg "DEPS_MIN_AGE_HOURS=$DEPS_MIN_AGE_HOURS"} -t "$IMG" "$D" >> "$LOG" 2>&1; then
  echo "성공: Golden 이미지 $IMG ($((SECONDS-S))초, 로그 $LOG)"; move_pointer; domain_check
  echo "결과: 통과"
else
  echo "실패: Golden 빌드 실패 — 마지막 줄:"; tail -n 15 "$LOG" | cut -c1-160 | sed 's/^/  > /'
  echo "결과: 실패"; exit 1
fi
