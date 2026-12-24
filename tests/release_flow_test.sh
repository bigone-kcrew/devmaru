#!/usr/bin/env bash
# dev/release.sh 흐름 시험 — 모든 외부 호출(curl·gh·publish 스크립트·git 원격)을 가짜로 바꿔 드라이런·중단·공개·익명 재검증 판정·서명 첨부를 확인한다. 실제 공개·네트워크 없음.
# 실행: bash kit/tests/release_flow_test.sh
set -uo pipefail
K="$(cd "$(dirname "$0")/.." && pwd)"; REL="$(cd "$K/.." && pwd)/dev/release.sh"; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; P=0; F=0
ok(){ P=$((P+1)); echo "  성공: $*"; }; ng(){ F=$((F+1)); echo "  실패: $*"; }
chk(){ local d="$1"; shift; if "$@"; then ok "$d"; else ng "$d"; fi }
R="$T/root"; SRV="$T/srv"; mkdir -p "$R/dev" "$R/kit/tests" "$SRV/files" "$SRV/git/o" "$T/bin"; cp "$REL" "$R/dev/release.sh"; cp "$K/sign-release.sh" "$R/kit/" 2>/dev/null || cp "$(dirname "$REL")/sign-release.sh" "$R/kit/"
echo 9.9.9 > "$R/kit/VERSION"; echo hello > "$R/kit/stub-content"; printf '## 9.9.9 — 시험\n- 시험 노트\n\n## 9.9.8 — 옛\n- 옛 노트\n' > "$R/kit/CHANGELOG.md"
cat > "$R/kit/check-release.sh" <<'X'
#!/bin/bash
echo "결과: 통과"; [ ! -e "$(dirname "$0")/FAIL_CHECK" ]
X
cat > "$R/kit/tests/run-all.sh" <<'X'
#!/bin/bash
touch "$(dirname "$0")/RAN_ALL"; echo "-- 통과 3 · 실패 0 · 건너뜀 0"; exit 0
X
cat > "$R/kit/make-kit.sh" <<'X'
#!/bin/bash
H=$(cd "$(dirname "$0")" && pwd); V=$(cat "$H/VERSION"); mkdir -p "$1"; W=$(mktemp -d); mkdir "$W/devmaru-kit-$V"; cp -a "$H/VERSION" "$H/stub-content" "$H/CHANGELOG.md" "$H/check-release.sh" "$H/tests" "$W/devmaru-kit-$V/"; echo "x = 1" > "$W/devmaru-kit-$V/tests/fake.py"
tar -C "$W" -czf "$1/devmaru-kit-$V.tar.gz" "devmaru-kit-$V"; ( cd "$1" && sha256sum "devmaru-kit-$V.tar.gz" > "devmaru-kit-$V.tar.gz.sha256" ); rm -rf "$W"
X
cat > "$R/kit/make-repo.sh" <<'X'
#!/bin/bash
mkdir -p "$1"; cp "$(dirname "$0")/stub-content" "$1/"
X
cat > "$R/publish-github.sh" <<'X'
#!/bin/bash
# 가짜 publish: 로컬 산출물을 out/ 에 만들고 «GitHub» 서버 폴더에 올린다
AUTHOR_EMAIL=owner@example.org
H=$(cd "$(dirname "$0")" && pwd); DEVMARU_GH_REPO="${DEVMARU_GH_REPO:-o/r}"; touch "$SRV/PUBLISHED"; mkdir -p "$H/out"; bash "$H/kit/make-kit.sh" "$H/out"
[ -e "$SRV/NO_UPLOAD" ] || cp "$H"/out/devmaru-kit-*.tar.gz* "$SRV/files/"; [ -e "$SRV/BAD_SHA" ] && echo 0000 > "$SRV/files/devmaru-kit-9.9.9.tar.gz.sha256"; exit 0
X
cat > "$T/bin/curl" <<'X'
#!/bin/bash
out=""; w=0; url=""
while [ $# -gt 0 ]; do case "$1" in -o) out=$2; shift;; -w) w=1; shift;; --retry) shift;; -*) ;; *) url=$1;; esac; shift; done
f="$SRV/files/$(basename "$url")"
if [ $w = 1 ]; then [ -e "$f" ] && printf 200 || printf 404; exit 0; fi
[ -e "$f" ] || exit 22; cp "$f" "$out"
X
cat > "$T/bin/gh" <<'X'
#!/bin/bash
echo "gh $*" >> "$SRV/gh.log"; [ "$1 $2" = "release upload" ] && cp "$4" "$SRV/files/"
case "$1 $2" in
  "api user") case "$*" in *.id*) echo 12345;; *.login*) echo owner;; esac;;
  "release view") [ -e "$SRV/RELEASE_EXISTS" ] || exit 1;;
  "release create") for a in "$@"; do [ -f "$a" ] && cp "$a" "$SRV/files/"; done;;
  "repo view") exit 1;;
  "run list") echo 111;;
  "run view") printf 'completed\tsuccess\n';;
esac; exit 0
X
chmod +x "$T/bin/curl" "$T/bin/gh"
mkrepo(){ rm -rf "$SRV/git/o/r.git"; git init -q "$SRV/git/o/r.git"; ( cd "$SRV/git/o/r.git" && echo x > f && mkdir dev && cp "$(dirname "$REL")/ci-lint.sh" dev/ && ln -s . kit && git add -A && GIT_AUTHOR_NAME=a GIT_AUTHOR_EMAIL="$1" GIT_COMMITTER_NAME=a GIT_COMMITTER_EMAIL="$1" git commit -q -m "$2" ); }
GOODMAIL=owner@example.org
printf '[user]\n\tname = owner\n\temail = owner@example.org\n' > "$T/gitconfig"; export GIT_CONFIG_GLOBAL="$T/gitconfig"   # 공개하는 사람의 git 설정(가짜)
reset(){ rm -rf "$SRV/PUBLISHED" "$SRV/NO_UPLOAD" "$SRV/BAD_SHA" "$SRV/gh.log" "$SRV/files"/* "$R/out" "$R/kit/FAIL_CHECK" "$R/kit/tests/RAN_ALL" "$R/.devmaru-denylist"; echo ok > "$SRV/files/install.sh"; mkrepo "$GOODMAIL" "devmaru 9.9.9"; }
run(){ env PATH="$T/bin:$PATH" SRV="$SRV" DEVMARU_GH_REPO=o/r DEVMARU_GIT_BASE="$SRV/git" DEVMARU_GH_BASE=https://x DEVMARU_RAW_BASE=https://y bash "$R/dev/release.sh" "$@" > "$T/out.txt" 2>&1; }
echo "== 드라이런"
reset; run; rc=$?; chk "드라이런 통과·공개 스크립트 호출 없음·out/ 없음" bash -c "[ $rc = 0 ] && grep -q '드라이런 통과' '$T/out.txt' && [ ! -e '$SRV/PUBLISHED' ] && [ ! -e '$R/out' ]"
chk "denylist 없음은 건너뜀·baseline 없음은 건너뜀" bash -c "grep -q '건너뜀: .devmaru-denylist' '$T/out.txt' && grep -q '건너뜀: --baseline' '$T/out.txt'"
mkdir "$T/b" && ( bash "$R/kit/make-kit.sh" "$T/b" ) && run --baseline "$T/b/devmaru-kit-9.9.9.tar.gz"; chk "같은 baseline: diff -r 0" grep -q '기준선과 diff -r 0' "$T/out.txt"
echo changed > "$R/kit/stub-content"; run --baseline "$T/b/devmaru-kit-9.9.9.tar.gz"; chk "다른 baseline: 정보로 표시(실패 아님)" bash -c "grep -q '기준선과 다른 항목' '$T/out.txt' && grep -q '드라이런 통과' '$T/out.txt'"; echo hello > "$R/kit/stub-content"
printf '# 주석\nsecretword\n' > "$R/.devmaru-denylist"; echo "has secretword inside" > "$R/kit/stub-content"; run; rc=$?; chk "denylist 단어가 내용에 있으면 중단(rc 1)" bash -c "[ $rc = 1 ] && grep -q 'denylist 단어가 공개 대상에 있음' '$T/out.txt'"
echo hello > "$R/kit/stub-content"; run; chk "denylist 단어가 없으면 통과" grep -q 'denylist 1개 단어' "$T/out.txt"
reset; touch "$R/kit/FAIL_CHECK"; run --publish; rc=$?; chk "check-release 실패 → 즉시 중단(시험·공개 안 함)" bash -c "[ $rc = 1 ] && [ ! -e '$R/kit/tests/RAN_ALL' ] && [ ! -e '$SRV/PUBLISHED' ]"
echo "== --publish"
reset; run --publish; rc=$?; chk "정상 공개 → 재검증 통과(rc 0)" bash -c "[ $rc = 0 ] && grep -q '공개·재검증 통과' '$T/out.txt' && grep -q '최신 커밋에 Co-Authored-By 없음' '$T/out.txt'"
chk "키가 없으면 서명 건너뜀·gh 업로드 없음" bash -c "grep -q '서명 키 없음' '$T/out.txt' && [ ! -e '$SRV/gh.log' ]"
if command -v ssh-keygen >/dev/null; then
  ssh-keygen -q -t ed25519 -N '' -f "$T/key" -C test >/dev/null; reset; run --publish --sign-key "$T/key"; rc=$?
  chk "키가 있으면 .sig 생성·gh 로 첨부·익명 다운로드 확인" bash -c "[ $rc = 0 ] && grep -q 'release upload v9.9.9' '$SRV/gh.log' && grep -q '서명 .sig 익명 다운로드' '$T/out.txt' && [ -s '$R/out/devmaru-kit-9.9.9.tar.gz.sig' ]"
else echo "  건너뜀: ssh-keygen 없음 — 서명 시험"; fi
reset; mkrepo "$GOODMAIL" $'devmaru 9.9.9\n\nCo-Authored-By: X <x@example.org>'; run --publish; rc=$?; chk "커밋 본문에 Co-Authored-By → 판정 실패(rc 1)" bash -c "[ $rc = 1 ] && grep -q 'Co-Authored-By 가 있습니다' '$T/out.txt'"
reset; mkrepo 12345+owner@users.noreply.github.com "devmaru 9.9.9"; run --publish; rc=$?; chk "noreply 이메일 커밋 → 판정 실패" bash -c "[ $rc = 1 ] && grep -q 'noreply 주소입니다' '$T/out.txt'"
reset; mkrepo other@example.org "devmaru 9.9.9"; run --publish; rc=$?; chk "publish 스크립트의 AUTHOR_EMAIL 과 다른 이메일 → 판정 실패" bash -c "[ $rc = 1 ] && grep -q '기대값(owner@example.org)과 다릅니다' '$T/out.txt'"
reset; touch "$SRV/BAD_SHA"; run --publish; rc=$?; chk ".sha256 불일치 → 판정 실패" bash -c "[ $rc = 1 ] && grep -q '공개된 .sha256' '$T/out.txt'"
reset; touch "$SRV/NO_UPLOAD"; run --publish; rc=$?; chk "릴리스 자산이 없으면(익명 다운로드 불가) 실패" bash -c "[ $rc = 1 ] && grep -q '익명 다운로드 실패' '$T/out.txt'"
reset; mv "$R/publish-github.sh" "$R/pg.bak"; run --publish; rc=$?; chk "publish 스크립트가 없으면 실패" bash -c "[ $rc = 1 ] && grep -q 'publish 스크립트가 없음' '$T/out.txt'"; mv "$R/pg.bak" "$R/publish-github.sh"
reset; run --publish; run --verify-only; rc=$?; chk "--verify-only 는 재검증만" bash -c "[ $rc = 0 ] && ! grep -q 'check-release' '$T/out.txt' && grep -q '익명 tarball ≡ 공개 .sha256' '$T/out.txt'"
echo "== 공개 저장소 레이아웃: dev/publish-github.sh(범용)"
R2="$T/pub"; rm -rf "$R2"; mkdir -p "$R2"; cp -a "$R/kit" "$R/dev" "$R2/"; rm -rf "$R2/kit/FAIL_CHECK" "$R2/kit/make-repo.sh"; cp "$(dirname "$REL")/publish-github.sh" "$R2/dev/"
mkbare(){ rm -rf "$SRV/git/o/r.git" "$T/seed"; git init -q --bare -b main "$SRV/git/o/r.git"; git init -q -b main "$T/seed"; ( cd "$T/seed" && echo x > f && mkdir dev && cp "$(dirname "$REL")/ci-lint.sh" dev/ && ln -s . kit && git add -A && git -c user.name=a -c user.email="$GOODMAIL" commit -q -m "devmaru 9.9.9" && git push -q "$SRV/git/o/r.git" main ); }
reset2(){ rm -rf "$SRV/PUBLISHED" "$SRV/RELEASE_EXISTS" "$SRV/gh.log" "$SRV/files"/* "$R2/out" "$R2/.devmaru-denylist"; echo ok > "$SRV/files/install.sh"; mkbare; }
pub(){ env PATH="$T/bin:$PATH" SRV="$SRV" DEVMARU_GH_REPO=o/r DEVMARU_GIT_BASE="$SRV/git" bash "$R2/dev/publish-github.sh" "$@" > "$T/out.txt" 2>&1; }
rel2(){ env PATH="$T/bin:$PATH" SRV="$SRV" DEVMARU_GH_REPO=o/r DEVMARU_GIT_BASE="$SRV/git" DEVMARU_GH_BASE=https://x DEVMARU_RAW_BASE=https://y bash "$R2/dev/release.sh" "$@" > "$T/out.txt" 2>&1; }
ncommits(){ git -C "$SRV/git/o/r.git" rev-list --count main; }
reset2; pub --dry-run; rc=$?; chk "--dry-run: 계획·요약 출력, 푸시·릴리스 없음" bash -c "[ $rc = 0 ] && grep -q '== 계획' '$T/out.txt' && grep -q '변경 요약' '$T/out.txt' && grep -q 'dry-run' '$T/out.txt' && [ \$(git -C '$SRV/git/o/r.git' rev-list --count main) = 1 ] && ! grep -q 'release create' '$SRV/gh.log'"
reset2; pub; rc=$?; chk "정상: 푸시(force 없음)·릴리스 생성·tarball+sha256 첨부·노트 파일" bash -c "[ $rc = 0 ] && [ \$(git -C '$SRV/git/o/r.git' rev-list --count main) = 2 ] && grep -q 'release create v9.9.9 --repo o/r' '$SRV/gh.log' && [ -s '$SRV/files/devmaru-kit-9.9.9.tar.gz' ] && [ -s '$SRV/files/devmaru-kit-9.9.9.tar.gz.sha256' ]"
chk "커밋 작성자·커밋터 = 공개하는 사람의 git 설정(owner@example.org), trailer 없음" bash -c "[ \$(git -C '$SRV/git/o/r.git' log -1 --format=%ae) = owner@example.org ] && [ \$(git -C '$SRV/git/o/r.git' log -1 --format=%ce) = owner@example.org ] && ! git -C '$SRV/git/o/r.git' log -1 --format=%B | grep -qi co-authored"
reset2; GIT_AUTHOR_EMAIL=1+x@users.noreply.github.com GIT_COMMITTER_EMAIL=1+x@users.noreply.github.com pub; chk "GIT_AUTHOR_EMAIL·GIT_COMMITTER_EMAIL 환경변수(noreply)는 무시" bash -c "[ \$(git -C '$SRV/git/o/r.git' log -1 --format=%ae%ce) = owner@example.orgowner@example.org ]"
reset2; printf '[user]\n\tname = owner\n\temail = 1+owner@users.noreply.github.com\n' > "$T/gitconfig2"; GIT_CONFIG_GLOBAL="$T/gitconfig2" pub; rc=$?; chk "git 설정 이메일이 noreply 면 푸시 전에 중단" bash -c "[ $rc = 1 ] && grep -q 'noreply 주소' '$T/out.txt' && [ \$(git -C '$SRV/git/o/r.git' rev-list --count main) = 1 ]"
chk "스크립트에 force push 없음" bash -c "! grep -E 'push[^#]*(--force|-f |--force-with-lease)' '$R2/dev/publish-github.sh'"
reset2; touch "$SRV/RELEASE_EXISTS"; pub; rc=$?; chk "같은 버전 릴리스가 이미 있으면 푸시 전에 중단" bash -c "[ $rc = 1 ] && grep -q '이미 있습니다' '$T/out.txt' && [ \$(git -C '$SRV/git/o/r.git' rev-list --count main) = 1 ]"
reset2; mkdir -p "$R2/out"; echo sig > "$R2/out/devmaru-kit-9.9.9.tar.gz.sig"; pub; chk ".sig 가 있으면 첨부" bash -c "grep -q 'tar.gz.sig' '$SRV/gh.log'"
reset2; pub --no-release; rc=$?; chk "--no-release: 푸시만" bash -c "[ $rc = 0 ] && [ \$(git -C '$SRV/git/o/r.git' rev-list --count main) = 2 ] && ! grep -q 'release create' '$SRV/gh.log'"
reset2; env PATH="$T/bin:$PATH" SRV="$SRV" DEVMARU_GIT_BASE="$SRV/git" bash "$R2/dev/publish-github.sh" --dry-run > "$T/out.txt" 2>&1; rc=$?; chk "저장소를 알 수 없으면(DEVMARU_GH_REPO 없음·remote 없음) 명확한 오류" bash -c "[ $rc = 1 ] && grep -q 'DEVMARU_GH_REPO' '$T/out.txt'"
reset2; rel2 --publish; rc=$?; chk "release.sh --publish: 루트에 publish-github.sh 가 없으면 dev/publish-github.sh 로 공개·익명 재검증 통과" bash -c "[ $rc = 0 ] && grep -q 'publish-github.sh' '$T/out.txt' && grep -q '공개·재검증 통과' '$T/out.txt' && grep -q '최신 커밋에 Co-Authored-By 없음' '$T/out.txt'"
chk "denylist 없음: 눈에 띄는 «검사 안 됨» 경고 + 작성 안내(판정은 통과)" bash -c "grep -q '경고: 내부 문자열 검사가 «실행되지 않았습니다»' '$T/out.txt' && grep -q 'denylist.example' '$T/out.txt'"
echo "통과 $P · 실패 $F"; [ "$F" = 0 ] && echo "결과: 통과" || { echo "결과: 실패"; exit 1; }
