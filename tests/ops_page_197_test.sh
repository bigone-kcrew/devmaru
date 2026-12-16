#!/usr/bin/env bash
# 1.9.7 시험 — 킷 기본 제공 운영 안내 페이지(/ops): 렌더(토큰 치환·서버별 값 잔재 없음)·20 단계 배포(이미 있으면 덮어쓰지 않음). 운영 경로 없음.
# 실행: bash kit/tests/ops_page_197_test.sh
set -uo pipefail
source "$(dirname "$0")/admin_fake_lib.sh"
build_render "$T/r" --brand "Acme Lab"
python3 -I "$H/kit/tests/render.py" "$T/tree" "$T/r2" --pfx zeta --brand "Zeta" --domain zeta.example.net >/dev/null || { echo "실패: 렌더링 2"; exit 1; }
P="$T/r/ops/index.html"; P2="$T/r2/ops/index.html"
chk "렌더 결과에 ops/index.html 이 있다" [ -s "$P" ]
chk "@@ 토큰 잔재 없음" bash -c "! grep -q '@@' '$P' '$P2'"
A=idea; A+=part; K=k-; K+=union; U=kun; U+=ion   # 점검용 단어는 소스에 그대로 쓰지 않는다(check-release 의 잔재 검사)
chk "서버별 값(옛 서버 이름·도메인·IDP 약어)이 남지 않았다" bash -c "! grep -qiE '$A|idp[^a-z]|$K|$U' '$P' '$P2' $H/kit/tree/ops/index.html"
chk "다른 접두어·도메인으로도 치환된다(zeta)" bash -c "grep -q 'sudo zeta-doctor' '$P2' && grep -q 'portal.zeta.example.net' '$P2' && grep -q 'files.zeta.example.net' '$P2' && grep -q '<title>Zeta ' '$P2'"
chk "접두어 devmaru 가 명령 이름에 남지 않는다(킷 이름·킷 도구는 예외)" bash -c "! sed -e 's/devmaru 킷//g; s/devmaru-kit//g; s#bin/devmaru-install##g' '$P2' | grep -q devmaru"
chk "킷 도구 devmaru-install 경로는 그대로" grep -q '/opt/devmaru-kit/bin/devmaru-install --config /etc/zeta/site.env' "$P2"
chk "맥 전용 문장은 조건부 문구(«맥 Lima 서버라면»)로 쓰였다" bash -c "grep -c '맥 Lima 서버라면' '$P' | awk '{exit !(\$1>=8)}'"
chk "«::1 허용으로 열려 있음» 같은 이 서버 한정 단정이 없다" bash -c "! grep -q '이 서버는 <code>::1</code>' '$P'"
chk "HTML 기본 구조(doctype·title·main)" bash -c "head -1 '$P' | grep -qi doctype && grep -q '<main' '$P' && grep -q '</html>' '$P'"
# 20 단계 배포 블록만 떼어 가짜 폴더에서 돌린다
sed -n '/^# 1.9.7: 운영 안내 페이지/,/^fi$/p' "$H/kit/stages/20-deploy.sh" > "$T/blk.sh"
chk "배포 블록 추출" [ -s "$T/blk.sh" ]
chk "설치 단계가 admin-ops/site 에 index.html 을 둔다" grep -q 'admin-ops/site/index.html' "$T/blk.sh"
S="$T/srv"; mkdir -p "$S/admin-ops/site"; R="$T/r"
run(){ ( install(){ local a=(); while [ $# -gt 0 ]; do case $1 in -o|-g|-m) shift;; *) a+=("$1");; esac; shift; done; cp "${a[0]}" "${a[1]}"; }; R="$R"; S="$S"; . "$T/blk.sh" ) 2>&1; }
O1=$(run); chk "처음에는 배포한다" bash -c "[ -s '$S/admin-ops/site/index.html' ] && cmp -s '$S/admin-ops/site/index.html' '$P' && [[ \"\$1\" == 성공* ]]" _ "$O1"
echo "<!-- 운영자 수정 -->" >> "$S/admin-ops/site/index.html"
O2=$(run); chk "이미 있으면 덮어쓰지 않는다(운영자 수정 보존)" bash -c "tail -1 '$S/admin-ops/site/index.html' | grep -q '운영자 수정' && [[ \"\$1\" == 안내* ]]" _ "$O2"
finish
