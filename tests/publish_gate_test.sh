#!/usr/bin/env bash
# 공개 스크립트(dev/publish-github.sh · 소유자 폴더의 publish-github.sh)의 푸시 전 관문·푸시 후 CI 대기 시험 — 원격은 로컬 bare 저장소, gh·curl 은 가짜. 네트워크 없음.
#   확인: 트리 파일 누락 감지 · 시험 실패 시 푸시 전 중단 · --skip-tree-test 경고 · --dry-run 도 점검 · CI 실패 → 비영 · 성공 경로 · --no-ci-wait
# 실행: bash kit/tests/publish_gate_test.sh
set -uo pipefail
K="$(cd "$(dirname "$0")/.." && pwd)"; ROOT="$(cd "$K/.." && pwd)"; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; P=0; F=0
ok(){ P=$((P+1)); echo "  성공: $*"; }; ng(){ F=$((F+1)); echo "  실패: $*"; }
chk(){ local d="$1"; shift; if "$@"; then ok "$d"; else ng "$d"; [ -z "${DBG:-}" ] || echo "    >> $*"; fi }
SRV="$T/srv"; mkdir -p "$SRV/git/o" "$T/bin"
printf '[user]\n\tname = owner\n\temail = owner@example.org\n' > "$T/gitconfig"; export GIT_CONFIG_GLOBAL="$T/gitconfig"   # 1.18.1: dev 공개 도구는 공개하는 사람의 전역 git 설정을 작성자로 쓴다(CI 러너에는 없음)
# 가짜 gh: 로그인·릴리스·CI 실행 조회. CI_CONC 로 결론을 정한다.
cat > "$T/bin/gh" <<'X'
#!/bin/bash
echo "gh $*" >> "$SRV/gh.log"
case "$1 $2" in
  "api user") case "$*" in *.id*) echo 12345;; *.login*) echo owner;; esac;;
  "release view") exit 1;;
  "run list") echo 111;;
  "run view") case "$*" in *--log-failed*) echo "  실패: fake_step"; echo "FAIL fake_test";; *) printf 'completed\t%s\n' "${CI_CONC:-success}";; esac;;
esac; exit 0
X
printf '#!/bin/bash\necho 200\n' > "$T/bin/curl"; chmod +x "$T/bin/gh" "$T/bin/curl"
# 가짜 시험 도구(저장소 안에서 CI 처럼 도는 것들)
mkfake(){ # <폴더> — kit/ 정본 흉내
  local k="$1"; mkdir -p "$k/tests"; echo 'x = 1' > "$k/tests/fake.py"; echo 9.9.9 > "$k/VERSION"; printf '## 9.9.9 — 시험\n- 노트\n' > "$k/CHANGELOG.md"
  printf '#!/bin/bash\necho "결과: 통과"\n' > "$k/check-release.sh"
  cat > "$k/tests/run-all.sh" <<'X'
#!/bin/bash
echo "run-all $*" >> "$SRV/ran.log"
[ -z "${RUNALL_FAIL:-}" ] || { echo "  실패: fake_one_test.sh"; exit 1; }
echo "-- 통과 1 · 실패 0 · 건너뜀 0"
X
  cat > "$k/make-kit.sh" <<'X'
#!/bin/bash
H=$(cd "$(dirname "$0")" && pwd); V=$(cat "$H/VERSION"); mkdir -p "${1:-$H/../out}"; O=$(cd "${1:-$H/../out}" && pwd); W=$(mktemp -d); mkdir "$W/devmaru-kit-$V"
cp -a "$H/VERSION" "$H/CHANGELOG.md" "$H/check-release.sh" "$H/tests" "$W/devmaru-kit-$V/"
if [ -n "${LOSE_FILE:-}" ]; then echo x > "$W/devmaru-kit-$V/lost.txt"; echo lost.txt > "$W/devmaru-kit-$V/.gitignore"; fi   # git add 가 떨어뜨리는 파일 흉내
tar -C "$W" -czf "$O/devmaru-kit-$V.tar.gz" "devmaru-kit-$V"; ( cd "$O" && sha256sum "devmaru-kit-$V.tar.gz" > "devmaru-kit-$V.tar.gz.sha256" ); rm -rf "$W"
X
  cat > "$k/make-repo.sh" <<'X'
#!/bin/bash
H=$(cd "$(dirname "$0")" && pwd); mkdir -p "$1/dev"; cp -a "$H/VERSION" "$H/CHANGELOG.md" "$H/check-release.sh" "$1/"; cp -a "$H/tests" "$1/tests"; cp "$H/../dev/ci-lint.sh" "$1/dev/"; ln -s . "$1/kit"
if [ -n "${LOSE_FILE:-}" ]; then echo x > "$1/lost.txt"; echo lost.txt > "$1/.gitignore"; fi
X
  chmod +x "$k"/*.sh "$k/tests/run-all.sh"
}
mkorigin(){ # 시작 저장소: kit -> . 링크 + dev/ci-lint.sh + 이전 파일(루트 방식은 전부 지우고 다시 채움)
  rm -rf "$SRV/git/o/r.git" "$T/seed"; git init -q --bare -b main "$SRV/git/o/r.git"; git clone -q "$SRV/git/o/r.git" "$T/seed" 2>/dev/null
  ( cd "$T/seed" && mkdir dev && cp "$ROOT/dev/ci-lint.sh" dev/ && ln -s . kit && echo old > old.txt && git add -A && git -c user.name=a -c user.email=a@x commit -q -m seed && git push -q origin HEAD:main ) 2>/dev/null
}
head_(){ git --git-dir="$SRV/git/o/r.git" rev-parse main; }
for S in dev root; do
  if [ $S = dev ]; then SRC="$ROOT/dev/publish-github.sh"; else SRC="$ROOT/publish-github.sh"; fi
  [ -f "$SRC" ] || { echo "== $S: 건너뜀(이 레이아웃에는 $SRC 없음)"; continue; }
  echo "== $S 스크립트"; R="$T/w-$S"; rm -rf "$R"; mkdir -p "$R/dev"; cp "$SRC" "$R/dev/publish-github.sh"; cp "$ROOT/dev/ci-lint.sh" "$R/dev/"; mkfake "$R/kit"
  [ $S = root ] && cp "$SRC" "$R/publish-github.sh"
  if [ $S = dev ]; then PUB="$R/dev/publish-github.sh"; else PUB="$R/publish-github.sh"; fi
  run(){ rm -f "$SRV/gh.log" "$SRV/ran.log"; env PATH="$T/bin:$PATH" SRV="$SRV" DEVMARU_GH_REPO=o/r DEVMARU_GIT_BASE="$SRV/git" CI_POLL=0 "$@" > "$T/out.txt" 2>&1; local r=$?; [ -z "${DBG:-}" ] || cat "$T/out.txt"; return $r; }
  mkorigin; b=$(head_)
  run bash "$PUB" --no-release; rc=$?
  chk "$S 성공 경로: rc 0·푸시됨·CI 성공 표시·점검 4종 실행" bash -c "[ $rc = 0 ] && [ '$(head_)' != '$b' ] && grep -q 'CI 결과: success' '$T/out.txt' && grep -q 'run-all --fast' '$SRV/ran.log' && grep -q 'bash-n' '$T/out.txt' && grep -q 'pyast' '$T/out.txt' && grep -q '트리 완전성: 통과' '$T/out.txt'"
  mkorigin; b=$(head_)
  run bash "$PUB"; rc=$?
  chk "$S 릴리스 경로: rc 0·릴리스 생성 호출·CI 확인" bash -c "[ $rc = 0 ] && grep -q 'release create v9.9.9' '$SRV/gh.log' && grep -q 'run list' '$SRV/gh.log'"
  mkorigin; b=$(head_)
  run env LOSE_FILE=1 bash "$PUB"; rc=$?
  chk "$S 누락 파일 감지 → 비영·푸시 안 함·파일 이름 출력" bash -c "[ $rc != 0 ] && [ '$(head_)' = '$b' ] && grep -q 'lost.txt' '$T/out.txt' && ! grep -q 'run-all' '$SRV/ran.log' 2>/dev/null"
  run env RUNALL_FAIL=1 bash "$PUB"; rc=$?
  chk "$S 시험 실패 → 푸시 전 중단(실패 항목 이름 출력)" bash -c "[ $rc != 0 ] && [ '$(head_)' = '$b' ] && grep -q 'fake_one_test.sh' '$T/out.txt' && grep -q '푸시하지 않습니다' '$T/out.txt' && ! grep -q 'release create' '$SRV/gh.log' 2>/dev/null"
  run env RUNALL_FAIL=1 bash "$PUB" --dry-run; rc=$?
  chk "$S --dry-run 도 점검을 돌리고 실패하면 비영" bash -c "[ $rc != 0 ] && grep -q 'run-all' '$SRV/ran.log'"
  run bash "$PUB" --dry-run; rc=$?
  chk "$S --dry-run 통과: 점검 실행·푸시 없음" bash -c "[ $rc = 0 ] && [ '$(head_)' = '$b' ] && grep -q 'run-all' '$SRV/ran.log' && grep -q '여기서 멈춥니다' '$T/out.txt'"
  run env RUNALL_FAIL=1 bash "$PUB" --skip-tree-test --no-release --no-ci-wait; rc=$?
  chk "$S --skip-tree-test: 크게 경고·점검 건너뜀·푸시됨" bash -c "[ $rc = 0 ] && grep -q '!!!!!! 경고: --skip-tree-test' '$T/out.txt' && [ ! -e '$SRV/ran.log' ] && [ '$(head_)' != '$b' ]"
  mkorigin; b=$(head_)
  run env CI_CONC=failure bash "$PUB" --no-release; rc=$?
  chk "$S CI 실패 → 비영·실패 단계 출력" bash -c "[ $rc = 1 ] && grep -q 'CI 결과: failure' '$T/out.txt' && grep -q 'fake_step' '$T/out.txt'"
  mkorigin
  run bash "$PUB" --no-release --no-ci-wait; rc=$?
  chk "$S --no-ci-wait: CI 조회 안 함" bash -c "[ $rc = 0 ] && ! grep -q 'run list' '$SRV/gh.log' 2>/dev/null"
done
echo "== 결과: 성공 $P · 실패 $F"; [ "$F" = 0 ]
