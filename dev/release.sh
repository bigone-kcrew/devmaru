#!/usr/bin/env bash
# 릴리스 도우미 — 기본은 드라이런(아무것도 푸시하지 않는다). 하나라도 실패하면 즉시 중단한다.
#   사용: dev/release.sh [--fast] [--baseline <tarball>] [--publish] [--sign-key <개인키>] [--verify-only]
#   드라이런 순서: 1 check-release → 2 시험 일괄(--fast 면 장시간 시험 제외) → 3 임시 폴더에 tarball 빌드 → 4 내부 문자열 검사
#                  (.devmaru-denylist — 저장소 루트의 로컬 파일, 단어 한 줄에 하나·# 주석. 없으면 «검사 안 됨» 경고 — dev/denylist.example 참고) → 5 --baseline 과 diff -r(없으면 건너뜀) → 요약
#   --publish    publish 스크립트(기본: 소유자 작업 폴더면 <루트>/publish-github.sh, 공개 저장소면 dev/publish-github.sh — DEVMARU_PUBLISH_SCRIPT 로 변경)를 부른 뒤 익명 재검증을 판정까지 한다:
#                  릴리스 tarball·.sha256 을 인증 없이 받아 sha256 일치 · 최신 커밋 작성자·커미터 이메일이 기대값(publish 스크립트의 AUTHOR_EMAIL=, 없으면 git config --global user.email)과 같고 noreply 가 아님 · 커밋 본문에 Co-Authored-By 없음.
#                  서명 키(--sign-key 또는 DEVMARU_SIGN_KEY)가 있으면 sign-release.sh 로 .sig 를 만들어 첨부, 없으면 sha256 만.
#   --verify-only  1~5 와 publish 를 건너뛰고 익명 재검증만(로컬 out/ 의 같은 버전 파일과 비교).
#   저장소 이름은 DEVMARU_GH_REPO, 없으면 publish 스크립트의 기본값·git remote(origin) 에서 읽는다. 시험용 주소 치환: DEVMARU_GH_BASE · DEVMARU_RAW_BASE · DEVMARU_GIT_BASE.
set -euo pipefail
D="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$D/.." && pwd)"
if [ -d "$ROOT/kit" ]; then KIT="$ROOT/kit"; else KIT="$ROOT"; fi
FAST=0; BASE=""; PUB=0; KEY="${DEVMARU_SIGN_KEY:-}"; VONLY=0
while [ $# -gt 0 ]; do case "$1" in
  --fast) FAST=1;; --publish) PUB=1;; --verify-only) VONLY=1;;
  --baseline) BASE="${2:?--baseline <tarball>}"; shift;; --sign-key) KEY="${2:?--sign-key <개인키>}"; shift;;
  -h|--help) sed -n '2,10p' "$0"; exit 0;; *) echo "알 수 없는 옵션: $1" >&2; exit 2;; esac; shift; done
PS="${DEVMARU_PUBLISH_SCRIPT:-$ROOT/publish-github.sh}"; [ -n "${DEVMARU_PUBLISH_SCRIPT:-}" ] || [ -f "$PS" ] || PS="$D/publish-github.sh"   # 소유자 폴더의 기존 스크립트 우선, 없으면(공개 저장소) 범용 dev/publish-github.sh
V=$(tr -d '[:space:]' < "$KIT/VERSION"); N="devmaru-kit-$V"
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT; SUM=()
die(){ echo "실패: $*"; echo "== 요약(중단)"; printf '  %s\n' "${SUM[@]:-}"; if [ "${PUBLISHED:-0}" = 1 ]; then echo "결과: 중단 — 이미 공개된 뒤의 단계가 실패했습니다. 공개물을 확인하고 필요하면 수동으로 바로잡으세요(--verify-only 로 재검증)"; else echo "결과: 중단 — 아무것도 공개하지 않았습니다"; fi; exit 1; }
step(){ echo; echo "== $1"; }
ok(){ SUM+=("통과: $1"); echo "성공: $1"; }
skip(){ SUM+=("건너뜀: $1"); echo "건너뜀: $1"; }

verify_anon(){   # 익명 재검증 — 인증 없이 받아 판정한다
  local R="$1" gh="${DEVMARU_GH_BASE:-https://github.com}" raw="${DEVMARU_RAW_BASE:-https://raw.githubusercontent.com}" git="${DEVMARU_GIT_BASE:-https://github.com}"
  local OUTD="${DEVMARU_OUT_DIR:-$ROOT/out}" A="$W/anon"; mkdir -p "$A"
  local cu=(env -u GH_TOKEN -u GITHUB_TOKEN curl -fsSL --retry 2)
  "${cu[@]}" -o "$A/$N.tar.gz" "$gh/$R/releases/download/v$V/$N.tar.gz" || die "익명 다운로드 실패: tarball"
  "${cu[@]}" -o "$A/$N.tar.gz.sha256" "$gh/$R/releases/download/v$V/$N.tar.gz.sha256" || die "익명 다운로드 실패: .sha256"
  local got want loc; got=$(sha256sum "$A/$N.tar.gz" | awk '{print $1}'); want=$(awk '{print $1}' "$A/$N.tar.gz.sha256")
  [ "$got" = "$want" ] || die "받은 tarball 해시($got)가 공개된 .sha256($want)과 다릅니다"
  ok "익명 tarball ≡ 공개 .sha256 ($got)"
  if [ -s "$OUTD/$N.tar.gz" ]; then loc=$(sha256sum "$OUTD/$N.tar.gz" | awk '{print $1}'); [ "$loc" = "$got" ] || die "공개본이 로컬 $OUTD/$N.tar.gz($loc)와 다릅니다"; ok "공개본 ≡ 로컬 빌드 산출물"; else skip "로컬 산출물($OUTD/$N.tar.gz) 없음 — 공개본과 비교하지 못함"; fi
  [ "$("${cu[@]}" -o /dev/null -w '%{http_code}' "$raw/$R/main/install.sh" 2>/dev/null || true)" = 200 ] && ok "익명으로 install.sh 열람(200)" || die "익명으로 install.sh 를 열 수 없음"
  git -c credential.helper= clone -q "$git/$R.git" "$A/repo" || die "익명 clone 실패"
  local ae ce body; ae=$(git -C "$A/repo" log -1 --format=%ae); ce=$(git -C "$A/repo" log -1 --format=%ce); body=$(git -C "$A/repo" log -1 --format=%B)
  local exp; exp=$(sed -n 's/^AUTHOR_EMAIL=//p' "$PS" 2>/dev/null | head -1); [ -n "$exp" ] || exp=$(git config --global user.email || true)
  [ -n "$exp" ] || die "기대하는 커밋 이메일을 알 수 없습니다(publish 스크립트의 AUTHOR_EMAIL= 또는 git config user.email)"
  for e in "$ae" "$ce"; do case "$e" in *noreply*) die "최신 커밋 이메일이 noreply 주소입니다: $e";; esac; [ "$e" = "$exp" ] || die "최신 커밋 이메일($e)이 기대값($exp)과 다릅니다"; done
  ok "최신 커밋 작성자·커밋터 이메일 = $exp(noreply 아님)"
  if grep -qi '^co-authored-by:' <<<"$body"; then die "최신 커밋 본문에 Co-Authored-By 가 있습니다"; fi
  ok "최신 커밋에 Co-Authored-By 없음"
  if [ -s "$A/../signed" ]; then "${cu[@]}" -o "$A/$N.tar.gz.sig" "$gh/$R/releases/download/v$V/$N.tar.gz.sig" || die "익명 다운로드 실패: .sig"; ok "서명 .sig 익명 다운로드"; fi
}

repo_name(){ local r="${DEVMARU_GH_REPO:-}" u; [ -n "$r" ] || r=$(sed -n 's/.*DEVMARU_GH_REPO:-\([^}]*\)}.*/\1/p' "$PS" 2>/dev/null | head -1)
  [ -n "$r" ] || { u=$(git -C "$ROOT" remote get-url origin 2>/dev/null || true); [[ "$u" =~ github\.com[:/]([^/]+/[^/]+)$ ]] && r="${BASH_REMATCH[1]%.git}"; }; [ -n "$r" ] && echo "$r"; }
need_repo(){ R=$(repo_name) || true; [ -n "$R" ] || die "저장소 이름을 알 수 없음(DEVMARU_GH_REPO 를 지정)"; }

if [ "$VONLY" = 1 ]; then step "익명 재검증만"; need_repo; verify_anon "$R"; echo "결과: 통과"; exit 0; fi

step "1. check-release"; bash "$KIT/check-release.sh" > "$W/cr.log" 2>&1 && ok "check-release" || { tail -15 "$W/cr.log"; die "check-release"; }
step "2. 시험 일괄($([ $FAST = 1 ] && echo --fast || echo 전체))"
RA=("$KIT/tests/run-all.sh"); [ $FAST = 1 ] && RA+=(--fast)
bash "${RA[@]}" > "$W/ra.log" 2>&1 && ok "run-all: $(grep '^-- 통과' "$W/ra.log")" || { tail -25 "$W/ra.log"; die "시험 실패"; }
step "3. tarball 빌드(임시 폴더)"; mkdir -p "$W/out"
if [ -f "$KIT/make-kit.sh" ]; then bash "$KIT/make-kit.sh" "$W/out" > "$W/mk.log" 2>&1 || { tail "$W/mk.log"; die "make-kit.sh"; }; else bash "$ROOT/release.sh" "$W/out" > "$W/mk.log" 2>&1 || { tail "$W/mk.log"; die "release.sh"; }; fi
[ -s "$W/out/$N.tar.gz" ] || die "tarball 이 만들어지지 않음"; ( cd "$W/out" && sha256sum -c "$N.tar.gz.sha256" >/dev/null ) || die ".sha256 불일치"
ok "tarball $N.tar.gz ($(sha256sum "$W/out/$N.tar.gz" | cut -c1-16)…)"; mkdir "$W/x"; tar -xzf "$W/out/$N.tar.gz" -C "$W/x"
step "4. 내부 문자열 검사(.devmaru-denylist)"
DL="$ROOT/.devmaru-denylist"
if [ -s "$DL" ]; then
  sed 's/#.*//;s/^[[:space:]]*//;s/[[:space:]]*$//;/^$/d' "$DL" > "$W/deny"
  # 공개 대상 = tarball 내용 + (소유자 폴더면) 만들어질 공개 저장소 트리 / (공개 저장소면) 저장소 자신
  if [ -f "$KIT/make-repo.sh" ]; then bash "$KIT/make-repo.sh" "$W/repo" >/dev/null 2>&1 || die "make-repo.sh"; PUBT="$W/repo"; else PUBT="$ROOT"; fi
  n=$(grep -rIiF -l --exclude-dir=.git --exclude=.devmaru-denylist -f "$W/deny" "$W/x" "$PUBT" 2>/dev/null || true)
  [ -z "$n" ] || { echo "$n" | head -20; die "denylist 단어가 공개 대상에 있음($(echo "$n" | wc -l)개 파일)"; }
  ok "denylist $(wc -l < "$W/deny")개 단어 — 공개 대상에 0건"
else
  echo "경고: ============================================================"
  echo "경고: 내부 문자열 검사가 «실행되지 않았습니다» — .devmaru-denylist 가 없거나 비어 있음"
  echo "경고: 공개 전에 막을 단어(조직·서버·도메인·개인 경로 등)를 $DL 에 한 줄에 하나씩 적으세요(dev/denylist.example 참고, 파일은 커밋되지 않음)"
  echo "경고: ============================================================"
  skip ".devmaru-denylist 없음(또는 비어 있음) — 내부 문자열 검사 안 됨(경고)"; fi
step "5. 기준선 tarball 비교"
if [ -n "$BASE" ]; then
  mkdir "$W/b"; tar -xzf "$BASE" -C "$W/b" || die "기준선 tarball 을 풀 수 없음: $BASE"
  if diff -rq "$W/b" "$W/x" > "$W/diff.txt"; then ok "기준선과 diff -r 0"; else SUM+=("정보: 기준선과 다른 항목 $(wc -l < "$W/diff.txt")개(릴리스 변경이면 정상 — 목록 아래)"); echo "정보: 기준선과 다른 항목 $(wc -l < "$W/diff.txt")개:"; head -20 "$W/diff.txt"; fi
else skip "--baseline 없음"; fi

if [ "$PUB" = 0 ]; then step "요약(드라이런 — 푸시·공개 없음)"; printf '  %s\n' "${SUM[@]}"; echo "결과: 드라이런 통과 — 공개하려면 --publish"; exit 0; fi

step "6. 공개($(basename "$PS"))"
[ -f "$PS" ] || die "publish 스크립트가 없음($PS) — 소유자 작업 폴더의 publish-github.sh 또는 dev/publish-github.sh 가 필요"
need_repo; PUBLISHED=1; bash "$PS" || die "publish 스크립트 실패(위 출력) — 일부가 공개됐을 수 있으니 확인(--verify-only)"; ok "publish 스크립트 완료"
OUTD="${DEVMARU_OUT_DIR:-$ROOT/out}"
if [ -n "$KEY" ]; then
  S="$KIT/sign-release.sh"; [ -f "$S" ] || S="$D/sign-release.sh"; [ -f "$S" ] || die "sign-release.sh 를 찾을 수 없음"
  [ -f "$KEY" ] || die "서명 키 파일이 없음: $KEY"
  bash "$S" "$OUTD/$N.tar.gz" "$KEY" >/dev/null || die "서명 실패"; gh release upload "v$V" "$OUTD/$N.tar.gz.sig" --repo "$R" --clobber || die ".sig 첨부 실패"
  echo yes > "$W/signed"; ok "서명 .sig 생성·첨부"
else skip "서명 키 없음 — sha256 만 공개"; fi
step "7. 익명 재검증"; verify_anon "$R"
step "요약"; printf '  %s\n' "${SUM[@]}"; echo "결과: 공개·재검증 통과 (v$V)"
