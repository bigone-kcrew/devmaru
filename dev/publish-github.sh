#!/usr/bin/env bash
# 공개 저장소용 범용 GitHub 공개 도구(푸시 → 태그 → 릴리스). 점검을 통과한 상태에서만 올린다. force push 는 하지 않는다.
#   bash dev/publish-github.sh --dry-run     점검·tarball 빌드·변경 요약까지만(푸시·릴리스 없음)
#   bash dev/publish-github.sh               푸시 + 릴리스(tarball·.sha256·있으면 .sig 첨부)
#   bash dev/publish-github.sh --no-release  푸시만(문서 수정처럼 새 릴리스가 필요 없을 때)
# 저장소: 환경변수 DEVMARU_GH_REPO(owner/name). 없으면 이 폴더의 git remote(origin)·gh 에서 찾고, 못 찾으면 멈춘다.
# 흐름: check-release → make-kit.sh 로 tarball(기본 <루트>/out, DEVMARU_OUT_DIR) → 저장소 임시 clone 에 tarball 내용을 덮어쓰기(킷에서 지워진 옛 파일은 남는다; dev/·tests/ 는 일반 git 흐름으로 올린다)
#       → 요약 출력 → 커밋 → 푸시 → gh release create v<VERSION>(릴리스 노트 = CHANGELOG 의 «## <VERSION>» 절).
# 커밋 작성자·커미터는 공개하는 사람의 git 설정(git config --global user.name · user.email) 하나다. noreply 주소(…noreply…)이거나 비어 있으면 멈춘다.
#   GIT_AUTHOR_*·GIT_COMMITTER_* 환경변수가 있어도 이 값으로 덮어쓰고, 커밋 뒤 실제 값을 확인한다. 커밋에 Co-Authored-By trailer 를 넣지 않는다. 토큰은 gh 가 관리하며 이 스크립트가 읽거나 출력하지 않는다.
#   --skip-tree-test  푸시 전 CI 동일 점검을 건너뜀(비상용, 크게 경고)   --no-ci-wait  푸시 뒤 CI 결과를 기다리지 않음
# 푸시 전: tarball 의 모든 파일이 커밋 대상인지 + 커밋한 트리에서 check-release·run-all --fast·bash-n·pyast(= CI 와 같은 단계) 통과 확인(--dry-run 도 같음).
# 푸시 뒤: gh 가 있으면 그 커밋의 CI 를 최대 12분 기다려 실패하면 실패 항목과 함께 비영으로 끝낸다.
# 시험용 주소 치환: DEVMARU_GIT_BASE(기본 https://github.com).
set -euo pipefail
D="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$D/.." && pwd)"
if [ -d "$ROOT/kit" ]; then KIT="$ROOT/kit"; else KIT="$ROOT"; fi
DRY=0; NOREL=0; SKIPT=0; NOCI=0
for a in "$@"; do case "$a" in --dry-run) DRY=1;; --no-release) NOREL=1;; --skip-tree-test) SKIPT=1;; --no-ci-wait) NOCI=1;; -h|--help) sed -n '2,16p' "$0"; exit 0;; *) echo "알 수 없는 옵션: $a" >&2; exit 2;; esac; done
die(){ echo "실패: $*" >&2; exit 1; }
# --- 푸시 전 관문·푸시 후 CI 대기(루트 publish-github.sh 와 dev/publish-github.sh 가 같은 내용을 유지한다) ---
# 2026-12-18 사고: 전역 gitignore 가 파일 2개를 떨어뜨려 공개 main 이 불완전했고, 아무 점검도 이를 못 잡아 CI 가 3번 빨갰다.
tree_check(){ # <기대 파일 목록(한 줄에 경로 하나)> — 만든 트리의 모든 파일이 git 에 올라갈 목록(git add 뒤)에 있는지
  git -c core.quotepath=off ls-files | LC_ALL=C sort > "$W/have"
  local miss; miss=$(LC_ALL=C comm -23 <(LC_ALL=C sort -u "$1") "$W/have")
  [ -z "$miss" ] || { echo "실패: 만든 트리의 파일이 커밋 대상에서 빠졌습니다(전역 gitignore·.gitignore 의심) — 푸시하지 않습니다:" >&2; echo "$miss" | head -20 >&2; exit 1; }
  echo "== 트리 완전성: 통과($(wc -l < "$1") 개 모두 커밋 대상)"
}
gate(){ # 커밋한 바로 그 트리($W/r)에서 CI 와 같은 점검을 돌린다. 하나라도 실패하면 푸시하지 않는다
  if [ "$SKIPT" = 1 ]; then echo "!!!!!! 경고: --skip-tree-test — CI 와 같은 점검(check-release·run-all --fast·bash-n·pyast)을 건너뜁니다. 비상용이며 CI 가 빨개질 수 있습니다 !!!!!!" >&2; return 0; fi
  local bad=() n
  for n in "check-release|bash kit/check-release.sh" "run-all --fast|bash kit/tests/run-all.sh --fast" "bash-n|bash dev/ci-lint.sh bash-n" "pyast|bash dev/ci-lint.sh pyast"; do
    echo "== 푸시 전 점검: ${n%%|*}"
    if ${n#*|} > "$W/step.log" 2>&1; then grep -E '^-- 통과|^결과|^bash -n:|^ast.parse:' "$W/step.log" | tail -1
    else grep -E '^  실패|^FAIL|^---- ' "$W/step.log" | head -20; tail -15 "$W/step.log"; bad+=("${n%%|*}"); fi
  done
  [ ${#bad[@]} = 0 ] || { echo "실패: 푸시 전 점검 실패 — ${bad[*]} — 푸시하지 않습니다" >&2; exit 1; }
}
ci_wait(){ # <커밋> — 푸시한 커밋의 CI 결과를 최대 12분 기다린다. 실패·미확인이면 비영(0)으로 끝낸다
  [ "$NOCI" = 1 ] && { echo "안내: --no-ci-wait — CI 결과를 기다리지 않습니다"; return 0; }
  command -v gh >/dev/null || { echo "안내: gh 가 없어 CI 결과를 기다리지 않습니다"; return 0; }
  local id="" st="" cc="" t0=$SECONDS
  echo "== CI 대기(최대 12분): 커밋 ${1:0:7}"
  while [ $((SECONDS-t0)) -lt 720 ]; do
    # gh 2.23(데비안)에는 --commit 이 없어 오류가 묻히고 id 를 영영 못 찾았다(1.18.0 rc=3) — headSha 로 거른다
    id=$(gh run list --repo "$R" --workflow CI -L 30 --json databaseId,headSha --jq "map(select(.headSha==\"$1\"))|.[0].databaseId // empty" 2>/dev/null || true)
    if [ -n "$id" ]; then
      read -r st cc < <(gh run view "$id" --repo "$R" --json status,conclusion --jq '[.status,.conclusion]|@tsv' 2>/dev/null) || true
      [ "$st" = completed ] && break
    fi
    sleep "${CI_POLL:-20}"
  done
  [ "$st" = completed ] || { echo "실패: 12분 안에 CI 결과를 확인하지 못했습니다(실행 id ${id:-없음}) — gh run list --repo $R" >&2; exit 3; }
  echo "== CI 결과: $cc (실행 $id)"
  [ "$cc" = success ] && return 0
  echo "실패한 항목:" >&2; { gh run view "$id" --repo "$R" --log-failed 2>/dev/null | grep -E '실패|FAIL' | head -20 >&2; } || true
  exit 1
}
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
# 작성자: 공개하는 사람의 git 설정. noreply 주소는 받지 않는다(GitHub 의 noreply 주소는 다른 외부 계정으로 연결되는 일이 있었다).
LOGIN=$(git config --global user.name || true); EMAIL=$(git config --global user.email || true)   # 저장소별(.git/config) 값이 아니라 공개하는 사람의 전역 설정
[ -n "$LOGIN" ] && [ -n "$EMAIL" ] || die "커밋 작성자를 알 수 없습니다 — git config --global user.name <이름> · git config --global user.email <이메일>"
case "$EMAIL" in *noreply*) die "noreply 주소($EMAIL)는 커밋 작성자로 쓰지 않습니다 — git config --global user.email <실제 이메일>";; esac
echo "== 대상: $R · 버전 v$V · 커밋 작성자 $LOGIN <$EMAIL>"
bash "$KIT/check-release.sh" >/dev/null || die "릴리스 점검 실패 — bash $KIT/check-release.sh"
bash "$KIT/make-kit.sh" "$OUTD" >/dev/null
for f in "$N.tar.gz" "$N.tar.gz.sha256"; do [ -s "$OUTD/$f" ] || die "$OUTD/$f 가 없음"; done
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
git "${CRED[@]}" clone -q "$GIT/$R.git" "$W/r" || die "clone 실패: $GIT/$R.git"
cd "$W/r"; BR=$(git symbolic-ref --short HEAD 2>/dev/null || echo main)
tar -xzf "$OUTD/$N.tar.gz" -C "$W/r" --strip-components=1; find . -name __pycache__ -prune -exec rm -rf {} +
git -c core.excludesFile=/dev/null add -A   # 공개자 PC 의 전역 gitignore(postgres/·data/ 등)가 tree/images/postgres 같은 파일을 빠뜨린 사고(1.13~1.15, CI 6건) 방지
tar -tzf "$OUTD/$N.tar.gz" | grep -v '/$' | sed 's|^[^/]*/||;s|^\./||' > "$W/want"; tree_check "$W/want"
echo "== 변경 요약(이전 커밋 대비)"; git diff --cached --stat | tail -5
SIG=(); [ -s "$OUTD/$N.tar.gz.sig" ] && SIG=("$OUTD/$N.tar.gz.sig")
echo "== 계획: 브랜치 $BR 푸시$([ "$NOREL" = 1 ] || echo " → 릴리스 v$V 생성(첨부: $N.tar.gz · .sha256${SIG:+ · .sig})")"
if git diff --cached --quiet; then echo "안내: 변경이 없습니다(커밋 없음)"; else
  env GIT_AUTHOR_NAME="$LOGIN" GIT_AUTHOR_EMAIL="$EMAIL" GIT_COMMITTER_NAME="$LOGIN" GIT_COMMITTER_EMAIL="$EMAIL" \
    git -c user.name="$LOGIN" -c user.email="$EMAIL" commit -q -m "devmaru $V"
  got=$(git log -1 --format='%an <%ae>|%cn <%ce>|%B')
  [ "$got" = "$LOGIN <$EMAIL>|$LOGIN <$EMAIL>|devmaru $V" ] || die "커밋 작성자·커미터·메시지가 기대와 다릅니다 — 푸시하지 않습니다: $got"
fi
gate
if [ "$DRY" = 1 ]; then echo "안내: --dry-run 이므로 여기서 멈춥니다(푸시·릴리스 없음). 커밋 $(git rev-parse --short HEAD)"; exit 0; fi
if [ "$NOREL" = 0 ] && gh release view "v$V" --repo "$R" >/dev/null 2>&1; then die "릴리스 v$V 가 이미 있습니다 — 같은 버전을 다시 올리지 않습니다(푸시도 하지 않음)"; fi
git "${CRED[@]}" push origin "HEAD:$BR"
[ "$NOREL" = 0 ] || { echo "안내: --no-release 이므로 푸시까지만 했습니다(커밋 $(git rev-parse --short HEAD))"; ci_wait "$(git rev-parse HEAD)"; exit 0; }
NOTES="$W/notes"; awk -v v="$V" '$0 ~ "^## \\[?"v {f=1; next} f && /^## / {exit} f' "$KIT/CHANGELOG.md" > "$NOTES"
[ -s "$NOTES" ] || echo "변경 내역은 저장소의 CHANGELOG.md 를 보세요." > "$NOTES"
gh release create "v$V" --repo "$R" --target "$BR" --title "devmaru $V" --notes-file "$NOTES" "$OUTD/$N.tar.gz" "$OUTD/$N.tar.gz.sha256" ${SIG[@]+"${SIG[@]}"}
echo "공개 완료: https://github.com/$R/releases/tag/v$V — 익명 재검증: dev/release.sh --verify-only"
ci_wait "$(git rev-parse HEAD)"
