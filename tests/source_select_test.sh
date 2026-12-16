#!/usr/bin/env bash
# 배포처 선택 시험(install.sh · @@PFX@@-update): 실제 네트워크 없이 가짜 curl 로 선택된 주소를 확인한다.
# 실행: bash kit/tests/source_select_test.sh
set -uo pipefail
H="$(cd "$(dirname "$0")/../.." && pwd)"; T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
INSTALL="$H/kit/install.sh"; UPDATE="$H/kit/tree/host/sbin/@@PFX@@-update"
pass=0; fail=0
ok()  { pass=$((pass+1)); echo "  성공: $1"; }
bad() { fail=$((fail+1)); echo "  실패: $1 (기대: $2 · 실제: $3)"; }
eq()  { [ "$2" = "$3" ] && ok "$1" || bad "$1" "$2" "$3"; }

# --- install.sh: REF= 줄부터 DEVMARU_URL= 줄까지만 뽑아 실행한다
sed -n '/^  REF=/,/^  DEVMARU_URL=/p' "$INSTALL" > "$T/inst.block"
run_inst() { ( export DEVMARU_REF=1.3.0; unset DEVMARU_BASE DEVMARU_URL DEVMARU_SOURCE DEVMARU_GH_REPO; for kv in "$@"; do export "$kv"; done; . "$T/inst.block" 2>&1; echo "$DEVMARU_URL" ); }
echo "== install.sh"
GH=https://github.com/bigone-kcrew/devmaru/releases/download/v1.3.0/devmaru-kit-1.3.0.tar.gz
GL='https://gitlab.aigov.go.kr/api/v4/projects/bigone-kised%2Fdevmaru/packages/generic/devmaru-kit/1.3.0/devmaru-kit-1.3.0.tar.gz'
eq "기본은 GitHub"                      "$GH" "$(run_inst)"
eq "DEVMARU_SOURCE=gitlab"              "$GL" "$(run_inst DEVMARU_SOURCE=gitlab)"
eq "DEVMARU_BASE 는 예전 방식 그대로"    "https://mirror.example.org/kit/1.3.0/devmaru-kit-1.3.0.tar.gz" "$(run_inst DEVMARU_BASE=https://mirror.example.org/kit)"
eq "DEVMARU_URL 이 있으면 그대로"        "https://x.example.org/k.tgz" "$(run_inst DEVMARU_URL=https://x.example.org/k.tgz)"
eq "DEVMARU_GH_REPO 로 저장소 지정"      "https://github.com/org/repo/releases/download/v1.3.0/devmaru-kit-1.3.0.tar.gz" "$(run_inst DEVMARU_GH_REPO=org/repo)"
out="$(run_inst DEVMARU_SOURCE=nope)"; case "$out" in *"github 또는 gitlab"*) ok "알 수 없는 배포처는 거부";; *) bad "알 수 없는 배포처는 거부" "오류 문구" "$out";; esac

# --- update: SOURCE= 줄부터 «안내: 현재 버전» 줄 직전까지
awk '/^# 배포처: github/{f=1} /^echo "안내: 현재 버전/{f=0} f' "$UPDATE" > "$T/upd.block"
mkdir -p "$T/bin"
cat > "$T/bin/curl" <<'STUB'
#!/usr/bin/env bash
# 가짜 curl: 요청 URL 을 기록하고, 시험이 정한 응답을 돌려준다
echo "$*" >> "$CURL_LOG"
for a in "$@"; do u="$a"; done
case "$u" in
  https://api.github.com/*/releases/latest) [ "${GH_OK:-1}" = 1 ] && echo '{"tag_name":"v1.3.0"}' || exit 22;;
  */releases?per_page=1)                    [ "${GL_OK:-1}" = 1 ] && echo '[{"tag_name":"v1.2.1"}]' || exit 22;;
  *) exit 22;;
esac
STUB
chmod +x "$T/bin/curl"
run_upd() {  # 환경변수들 + 마지막 인자 아님 — URL 인자는 UPD_URL, 설치 때 쓴 주소는 SRC_URL
  ( export PATH="$T/bin:$PATH" CURL_LOG="$T/curl.log"; : > "$CURL_LOG"; unset DEVMARU_SOURCE DEVMARU_API DEVMARU_GH_REPO GH_OK GL_OK
    for kv in "$@"; do export "$kv"; done
    URL="${UPD_URL:-}"; SRC="${SRC_URL:-}"; export URL SRC
    set +e; . "$T/upd.block" 2>&1; echo "URL=$URL" )
}
echo "== @@PFX@@-update"
eq "기본은 GitHub 최신 릴리스"         "URL=https://github.com/bigone-kcrew/devmaru/releases/download/v1.3.0/devmaru-kit-1.3.0.tar.gz" "$(run_upd | tail -1)"
eq "DEVMARU_SOURCE=gitlab"             "URL=https://gitlab.aigov.go.kr/api/v4/projects/bigone-kised%2Fdevmaru/packages/generic/devmaru-kit/1.2.1/devmaru-kit-1.2.1.tar.gz" "$(run_upd DEVMARU_SOURCE=gitlab | tail -1)"
eq "DEVMARU_API 지정 시 예전처럼 GitLab" "URL=https://gl.example.org/api/v4/projects/p/packages/generic/devmaru-kit/1.2.1/devmaru-kit-1.2.1.tar.gz" "$(run_upd DEVMARU_API=https://gl.example.org/api/v4/projects/p | tail -1)"
eq "인자로 준 주소가 우선"              "URL=https://x.example.org/k.tgz" "$(run_upd UPD_URL=https://x.example.org/k.tgz | tail -1)"
out="$(run_upd GH_OK=0 SRC_URL=https://old.example.org/kit.tgz)"; eq "조회 실패 시 설치 때 쓴 주소" "URL=https://old.example.org/kit.tgz" "$(echo "$out" | tail -1)"
case "$out" in *"경고: 최신 버전을 조회하지 못해"*) ok "조회 실패 경고 출력";; *) bad "조회 실패 경고 출력" "경고 문구" "$out";; esac
out="$(run_upd GH_OK=0)"; case "$out" in *"릴리스 주소를 알 수 없습니다"*) ok "주소를 전혀 모르면 실패";; *) bad "주소를 전혀 모르면 실패" "실패 문구" "$out";; esac
out="$(run_upd DEVMARU_SOURCE=nope)"; case "$out" in *"github 또는 gitlab"*) ok "알 수 없는 배포처는 거부";; *) bad "알 수 없는 배포처는 거부" "오류 문구" "$out";; esac
echo; echo "결과: 성공 $pass · 실패 $fail"; [ "$fail" = 0 ]
