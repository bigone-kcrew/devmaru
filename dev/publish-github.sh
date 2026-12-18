#!/usr/bin/env bash
# 공개 저장소용 범용 GitHub 공개 도구(푸시 → 태그 → 릴리스). 점검을 통과한 상태에서만 올린다. force push 는 하지 않는다.
#   bash dev/publish-github.sh --dry-run     점검·tarball 빌드·변경 요약까지만(푸시·릴리스 없음)
#   bash dev/publish-github.sh               푸시 + 릴리스(tarball·.sha256·있으면 .sig 첨부)
#   bash dev/publish-github.sh --no-release  푸시만(문서 수정처럼 새 릴리스가 필요 없을 때)
# 저장소: 환경변수 DEVMARU_GH_REPO(owner/name). 없으면 이 폴더의 git remote(origin)·gh 에서 찾고, 못 찾으면 멈춘다.
# 흐름: check-release → make-kit.sh 로 tarball(기본 <루트>/out, DEVMARU_OUT_DIR) → 저장소 임시 clone 에 tarball 내용을 덮어쓰기(킷에서 지워진 옛 파일은 남는다; dev/·tests/ 는 일반 git 흐름으로 올린다)
#       → 요약 출력 → 커밋 → 푸시 → gh release create v<VERSION>(릴리스 노트 = CHANGELOG 의 «## <VERSION>» 절).
# 커밋 작성자 이메일은 «gh api user» 의 id·login 으로 만든 <id>+<login>@users.noreply.github.com 이다(일반 noreply@users.noreply.github.com 은 GitHub 에서
#   «noreply» 라는 다른 외부 계정으로 연결된다). 커밋에 Co-Authored-By trailer 를 넣지 않는다. 토큰은 gh 가 관리하며 이 스크립트가 읽거나 출력하지 않는다.
# 시험용 주소 치환: DEVMARU_GIT_BASE(기본 https://github.com).
set -euo pipefail
D="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$D/.." && pwd)"
if [ -d "$ROOT/kit" ]; then KIT="$ROOT/kit"; else KIT="$ROOT"; fi
DRY=0; NOREL=0
for a in "$@"; do case "$a" in --dry-run) DRY=1;; --no-release) NOREL=1;; -h|--help) sed -n '2,13p' "$0"; exit 0;; *) echo "알 수 없는 옵션: $a" >&2; exit 2;; esac; done
die(){ echo "실패: $*" >&2; exit 1; }
V=$(tr -d '[:space:]' < "$KIT/VERSION"); N="devmaru-kit-$V"; GIT="${DEVMARU_GIT_BASE:-https://github.com}"; OUTD="${DEVMARU_OUT_DIR:-$ROOT/out}"
R="${DEVMARU_GH_REPO:-}"
if [ -z "$R" ]; then
  u=$(git -C "$ROOT" remote get-url origin 2>/dev/null || true)
  [[ "$u" =~ github\.com[:/]([^/]+/[^/]+)$ ]] && R="${BASH_REMATCH[1]%.git}"
fi
[ -n "$R" ] || { command -v gh >/dev/null && R=$(gh repo view --json nameWithOwner -q .nameWithOwner 2>/dev/null || true); }
[ -n "$R" ] || die "저장소를 알 수 없습니다. DEVMARU_GH_REPO=<owner>/<name> 을 지정하세요(예: DEVMARU_GH_REPO=myorg/devmaru)"
command -v gh >/dev/null || [ "$DRY" = 1 ] || die "gh(GitHub CLI)가 필요합니다 — gh auth login"
CRED=(-c credential.helper= -c "credential.helper=!gh auth git-credential")
# 작성자 이메일: 숫자 id 는 gh api user 로만 얻는다. 드라이런은 로그인이 없으면 자리 표시 이메일로 계속한다.
UID_=$(gh api user --jq .id 2>/dev/null || true); LOGIN=$(gh api user --jq .login 2>/dev/null || true)
if [ -n "$UID_" ] && [ -n "$LOGIN" ]; then EMAIL="$UID_+$LOGIN@users.noreply.github.com"
elif [ "$DRY" = 1 ]; then LOGIN=owner; EMAIL="0+owner@users.noreply.github.com"; echo "경고: gh 로그인 없음 — 드라이런이라 자리 표시 이메일($EMAIL)로 진행(실제 공개는 gh auth login 필요)"
else die "gh 로그인 정보를 얻지 못했습니다(gh auth login · gh api user --jq .id 확인)"; fi
echo "== 대상: $R · 버전 v$V · 커밋 작성자 $LOGIN <$EMAIL>"
bash "$KIT/check-release.sh" >/dev/null || die "릴리스 점검 실패 — bash $KIT/check-release.sh"
bash "$KIT/make-kit.sh" "$OUTD" >/dev/null
for f in "$N.tar.gz" "$N.tar.gz.sha256"; do [ -s "$OUTD/$f" ] || die "$OUTD/$f 가 없음"; done
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
git "${CRED[@]}" clone -q "$GIT/$R.git" "$W/r" || die "clone 실패: $GIT/$R.git"
cd "$W/r"; BR=$(git symbolic-ref --short HEAD 2>/dev/null || echo main)
tar -xzf "$OUTD/$N.tar.gz" -C "$W/r" --strip-components=1; find . -name __pycache__ -prune -exec rm -rf {} +
git -c core.excludesFile=/dev/null add -A   # 공개자 PC 의 전역 gitignore(postgres/·data/ 등)가 tree/images/postgres 같은 파일을 빠뜨린 사고(1.13~1.15, CI 6건) 방지
echo "== 변경 요약(이전 커밋 대비)"; git diff --cached --stat | tail -5
SIG=(); [ -s "$OUTD/$N.tar.gz.sig" ] && SIG=("$OUTD/$N.tar.gz.sig")
echo "== 계획: 브랜치 $BR 푸시$([ "$NOREL" = 1 ] || echo " → 릴리스 v$V 생성(첨부: $N.tar.gz · .sha256${SIG:+ · .sig})")"
if git diff --cached --quiet; then echo "안내: 변경이 없습니다(커밋 없음)"; else
  git -c user.name="$LOGIN" -c user.email="$EMAIL" commit -q -m "devmaru $V"
fi
if [ "$DRY" = 1 ]; then echo "안내: --dry-run 이므로 여기서 멈춥니다(푸시·릴리스 없음). 커밋 $(git rev-parse --short HEAD)"; exit 0; fi
if [ "$NOREL" = 0 ] && gh release view "v$V" --repo "$R" >/dev/null 2>&1; then die "릴리스 v$V 가 이미 있습니다 — 같은 버전을 다시 올리지 않습니다(푸시도 하지 않음)"; fi
git "${CRED[@]}" push origin "HEAD:$BR"
[ "$NOREL" = 0 ] || { echo "안내: --no-release 이므로 푸시까지만 했습니다(커밋 $(git rev-parse --short HEAD))"; exit 0; }
NOTES="$W/notes"; awk -v v="$V" '$0 ~ "^## \\[?"v {f=1; next} f && /^## / {exit} f' "$KIT/CHANGELOG.md" > "$NOTES"
[ -s "$NOTES" ] || echo "변경 내역은 저장소의 CHANGELOG.md 를 보세요." > "$NOTES"
gh release create "v$V" --repo "$R" --target "$BR" --title "devmaru $V" --notes-file "$NOTES" "$OUTD/$N.tar.gz" "$OUTD/$N.tar.gz.sha256" ${SIG[@]+"${SIG[@]}"}
echo "공개 완료: https://github.com/$R/releases/tag/v$V — 익명 재검증: dev/release.sh --verify-only"
