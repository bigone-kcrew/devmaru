#!/usr/bin/env bash
set -uo pipefail
echo "== 최종 점검"
# 접근 정책을 모든 모듈(파일 서비스·SMB)에 맞춘다(멱등). 정책은 site.env 의 WORKSPACE_OTHERS · SHARED_DEFAULT
"/usr/local/sbin/$PFX-access" apply --all >/dev/null 2>&1 || echo "경고: 접근 정책 적용 실패 — sudo $PFX-access apply --all"
# Paseo 직접 연결 블록을 컨테이너 IP·웹 지역 제한(GEO_APPS)에 맞춘다 — 어긋난 블록만 다시 쓰고 Caddy reload(실패하면 그 블록을 되돌림). 킷은 sync 타이머를 켜지 않으므로 update 직후 여기서 한 번
[ ! -x "/usr/local/sbin/$PFX-paseo-caddy-sync" ] || "/usr/local/sbin/$PFX-paseo-caddy-sync" >/dev/null 2>&1 || echo "경고: Paseo 직접 연결 블록 맞추기 실패 — sudo $PFX-paseo-caddy-sync"
"/usr/local/sbin/$PFX-doctor"
