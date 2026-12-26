#!/usr/bin/env bash
# 앱 폴더 규칙(1.21.1) — 서버 앱은 항상 app/<앱이름>/ (첫 앱도). <접두어>-app template 기본 폴더·앱이름 인자, publish 의 app/ 루트 경고,
# 스킬·포털 문구, 회원 컨테이너 /var/tmp 가 /tmp 와 같은 HDD 폴더에 연결되는지(NVMe 쓰기층 보호). 격리된 임시 폴더만 쓴다.
# 실행: bash kit/tests/app_dir_rule_test.sh
set -uo pipefail
source "$(dirname "$0")/admin_fake_lib.sh"
build_render "$T/r"
A=$(find "$T/r" -type f -name tst-app | head -1); S=$(find "$T/r" -path '*tst-publish/SKILL.md' | head -1); C=$(find "$T/r" -type f -name tst-dev-container-create | head -1)
[ -f "$A" ] && [ -f "$S" ] && [ -f "$C" ] || { echo "실패: 렌더된 파일 없음(A=$A S=$S C=$C)"; exit 1; }
export HOME="$T/home" AI_APP_ROOTS="$T/ws" AI_APP_DIR="$T/apps"; mkdir -p "$T/home" "$T/ws/proj" "$T/ws/solo" "$T/ws/other"
chk "렌더된 tst-app 문법" bash -n "$A"
cd "$T/ws/proj"
bash "$A" template fastapi >/dev/null 2>&1; chk "template 폴더 생략 → app/<종류>" test -f "$T/ws/proj/app/fastapi/.gitignore"
bash "$A" template django myapp >/dev/null 2>&1; chk "template 앱이름 → app/<앱이름>" test -f "$T/ws/proj/app/myapp/manage.py"
bash "$A" template node myapp >/dev/null 2>&1; rc=$?; chk "비어 있지 않은 앱 폴더는 거부(rc 2)" test "$rc" = 2
bash "$A" template node "$T/ws/proj/app/abs" >/dev/null 2>&1; chk "절대 경로 폴더는 그대로" test -f "$T/ws/proj/app/abs/.gitignore"
cd "$T/ws/solo"; bash "$A" template fastapi >/dev/null 2>&1; chk "다른 프로젝트도 app/<종류>" test -d "$T/ws/solo/app/fastapi"
cd /tmp; bash "$A" template fastapi >/dev/null 2>&1; rc=$?; chk "프로젝트 밖에서 폴더 생략하면 사용법 오류(rc 2)" test "$rc" = 2
w1=$(bash "$A" publish a1 8100 --dir "$T/ws/proj/app" 2>&1 >/dev/null | grep -c "경고: 앱을 app/ 루트")
chk "app/ 루트 지정 → 경고" test "$w1" = 1
w2=$(bash "$A" publish a1 8100 --dir "$T/ws/proj/app" 2>&1 >/dev/null | grep -c "경고: 앱을 app/ 루트")
chk "기존 기록과 같은 dir 로 다시 공개 → 경고 없음(예전 앱 보호)" test "$w2" = 0
w3=$(bash "$A" publish a2 8101 --dir "$T/ws/proj/app/myapp" 2>&1 >/dev/null | grep -c "경고: 앱을 app/ 루트")
chk "app/<앱이름> 지정 → 경고 없음" test "$w3" = 0
chk "경고가 있어도 공개 요청 기록은 만들어짐" test -f "$T/apps/a1.app"
chk "a2 기록의 dir=app/myapp" grep -q 'dir=.*app/myapp' "$T/apps/a2.app"
# 문구·연결
chk "스킬: 앱마다 app/<앱이름>/ (조건부 문구 «앱이 여럿이면» 없음)" bash -c "grep -q 'app/<앱이름>/' '$S' && ! grep -q '앱이 여럿이면' '$S'"
chk "스킬: template [앱이름|폴더]" grep -q 'template django|fastapi|node \[앱이름|폴더\]' "$S"
chk "포털 문구에 조건부 규칙 없음" bash -c "! grep -rq '앱이 여럿이면' '$H/kit/tree/portal' '$H/kit/tree/golden'"
chk "회원 컨테이너: /var/tmp 도 /tmp 와 같은 HDD 폴더(쓰기층 NVMe 보호)" grep -qF 'TMP_MOUNT="-v ${USER_TMP}:/tmp -v ${USER_TMP}:/var/tmp"' "$C"
finish
