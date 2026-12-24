# 릴리스 가이드

> 개발은 [DEVELOPING](DEVELOPING.md), 기여 규칙은 [CONTRIBUTING](CONTRIBUTING.md). 관리자가 받는 쪽은 [UPDATING](UPDATING.md).
>
> **두 가지 레이아웃.** 이 문서의 `kit/…` 경로는 둘 다에서 같습니다(공개 저장소에서는 `kit` 가 `.` 를 가리키는 링크).
> - **소유자 작업 폴더**: `kit/`(정본)·`dev/`·`publish-github.sh`(루트)·`kit/make-repo.sh` 가 있습니다.
> - **공개 저장소(clone)**: 루트에 `release.sh`·`make-kit.sh`·`dev/`(범용 `dev/publish-github.sh` 포함)·`check-release.sh` 가 있고 `make-repo.sh`·루트 `publish-github.sh` 는 **없습니다**.
> 아래에서 두 곳이 다른 명령은 «소유자 폴더 / 공개 저장소» 로 나눠 적었습니다.

## 0. 공개 전 승인

**릴리스 전 소유자 승인을 확인한다. 소유자가 위임 조건을 정해 두었다면 그 조건을 전부 만족할 때만, 하나라도 못 지키면 공개하지 않고 보고한다.** 위임 조건은 소유자가 정하며 이 저장소에는 적지 않습니다.

## 1. 버전 번호

| 올리는 경우 | 번호 |
|---|---|
| 기능 추가, 기존 설치가 그대로 동작(호환 유지) | 마이너 `1.N.0` |
| 수정·핀 갱신·문서 | 패치 `1.N.P` |
| 설치·업데이트 경로나 기본 동작이 깨질 때(예: 레이아웃·`site.env` 의미·기본값 «꺼짐→켜짐») | 메이저 |

버전 원천은 `kit/VERSION` 한 줄입니다. `install.sh`·`README.md` 의 `@@VERSION@@` 는 빌드가 채웁니다.

## 2. 체크리스트

| # | 할 일 | 명령·확인 |
|---|---|---|
| 1 | `kit/VERSION` 올리기, `kit/CHANGELOG.md` 의 `## 미공개 (X.Y.Z 예정)` 제목을 **`## X.Y.Z — 날짜 — 제목`** 으로 바꾸기 | `update` 와 릴리스 노트가 `## X.Y.Z` 형식 제목만 읽습니다. «미공개» 제목은 읽히지 않습니다 |
| 2 | 점검 | `bash kit/check-release.sh` → «결과: 통과» |
| 3 | 전체 시험 | `bash kit/tests/run-all.sh`(없으면 시험 안내의 개별 명령) — 실패 0 |
| 4 | 내부 문자열·비밀 검사 | check-release 에 포함 + 만들 문서·tarball 에 대한 `grep` (CONTRIBUTING 의 규칙) |
| 5 | tarball 만들기 | `bash kit/make-kit.sh <출력 폴더>`(두 레이아웃 모두) → `devmaru-kit-<V>.tar.gz` + `.sha256`. 출력 폴더를 생략하면 소유자 폴더는 `<루트>/out`, 공개 저장소는 `./out` |
| 6 | 보존본과 비교 | 직전 릴리스 tarball 을 풀어 `diff -r` — 바뀐 파일이 CHANGELOG 와 일치하는지 |
| 7 | 공개 | 아래 3절. 기본은 드라이런, 명시적으로만 공개 |
| 8 | 익명 재검증 | 아래 4절 |
| 9 | 사후 보고 | 소유자에게: 버전·변경 요약·시험 결과·못 한 것(VM·arm64·브라우저 실동작 등) |

설치·업데이트 경로를 바꾼 릴리스는 VM 에서 «새 설치» 와 «이전 버전 → 새 버전 update» 를 확인하고, 안 한 것은 CHANGELOG «알려진 한계» 에 씁니다.

## 3. 공개 방법

- **`dev/release.sh [--fast] [--baseline <tarball>] [--publish] [--sign-key <개인키>] [--verify-only]`**: 기본은 **드라이런** — ① `check-release.sh` ② 시험 일괄(`--fast` 는 장시간 시험 제외) ③ 임시 폴더에 tarball 빌드 ④ 내부 문자열 검사(저장소 루트의 로컬 파일 `.devmaru-denylist`: 단어 한 줄에 하나, `#` 주석 — 어떤 단어를 막을지는 소유자가 정함. **파일이 없으면 검사가 «실행되지 않았다» 는 경고를 크게 출력합니다**(판정은 그대로) — 공개 저장소에는 이 파일이 없으니 `dev/denylist.example` 을 복사해 만들 것) ⑤ `--baseline` tarball 과 `diff -r` → 요약. 하나라도 실패하면 즉시 중단. `--publish` 를 명시해야 공개하며, 공개 스크립트(기본: 소유자 폴더는 `<루트>/publish-github.sh`, 공개 저장소는 `dev/publish-github.sh`. `DEVMARU_PUBLISH_SCRIPT` 로 변경)를 부른 뒤 **익명 재검증**을 스크립트가 판정합니다: tarball ≡ 공개 `.sha256` · 로컬 산출물과 동일 · 최신 커밋 작성자·커미터 이메일이 기대값(publish 스크립트의 `AUTHOR_EMAIL=`, 없으면 전역 git 설정)과 같고 noreply 가 아님 · 커밋에 `Co-Authored-By` 없음. 서명 키(`--sign-key` 또는 환경변수 `DEVMARU_SIGN_KEY`)가 있으면 `.sig` 를 만들어 첨부, 없으면 sha256 만. `--verify-only` 는 익명 재검증만.
- 수동 경로 — **소유자 작업 폴더**: 루트의 `publish-github.sh`(`--dry-run`: 점검·트리 생성·변경 요약까지 · 인자 없음: 푸시+릴리스 · `--no-release`: 푸시만). 저장소 기본값은 소유자 저장소이고 `DEVMARU_GH_REPO` 로 바꿉니다. 릴리스 본문은 CHANGELOG 의 해당 버전 절입니다. force push 는 하지 않습니다.
- 수동 경로 — **공개 저장소**: `bash dev/publish-github.sh [--dry-run|--no-release]`(범용). 저장소는 `DEVMARU_GH_REPO=<owner>/<name>`(없으면 `git remote` origin·`gh repo view` 에서 찾고, 못 찾으면 멈춤). 순서: `check-release` → `make-kit.sh` 로 tarball(`./out`) → 임시 clone 에 tarball 내용을 덮어쓰기 → **변경 요약·계획 출력** → 커밋 → 푸시(force 없음) → `gh release create v<V>`(tarball·`.sha256`·있으면 `.sig` 첨부, 본문은 CHANGELOG 의 `## <V>` 절). 커밋 작성자·커미터는 공개하는 사람의 전역 git 설정(`git config --global user.name`·`user.email`) 하나이고 noreply 주소이면 멈춥니다(`GIT_AUTHOR_*` 환경변수도 이 값으로 덮어씀), `Co-Authored-By` 는 넣지 않습니다. 이미 같은 태그의 릴리스가 있으면 푸시 전에 멈춥니다. tarball 에 없는 파일(`dev/`·`tests/`·`.github/`)과 킷에서 지운 옛 파일 정리는 일반 `git` 흐름으로 합니다.
- 공개 저장소에서의 전체 흐름 예: `DEVMARU_GH_REPO=<owner>/<name> bash dev/release.sh --baseline <직전 tarball> --publish`(드라이런은 `--publish` 없이).

### 3-1. 푸시 전 관문과 CI 대기 (두 공개 스크립트 공통)

2026-12-18 에 전역 gitignore 가 파일 2개를 떨어뜨려 공개 `main` 이 불완전했고 CI 가 연달아 빨개졌습니다. 그래서 `publish-github.sh`(소유자 폴더)·`dev/publish-github.sh`(공개 저장소)는 푸시 **전에** 다음을 하고, 하나라도 실패하면 푸시하지 않습니다(`--dry-run` 도 여기까지 똑같이 돕니다).

1. **트리 완전성**: 만든 트리(소유자 폴더는 `make-repo.sh` 결과, 공개 저장소는 tarball 목록)의 모든 파일이 `git add` 뒤 커밋 대상에 있는지 비교 — 빠진 파일 이름을 출력하고 멈춥니다.
2. **CI 와 같은 점검**을, 커밋한 바로 그 임시 clone 에서: `bash kit/check-release.sh` · `bash kit/tests/run-all.sh --fast` · `bash dev/ci-lint.sh bash-n` · `bash dev/ci-lint.sh pyast`. 실패한 항목 이름을 출력합니다. 비상시에만 `--skip-tree-test` 로 건너뛸 수 있고(크게 경고, 트리 완전성은 그대로 검사), CI 가 빨개질 수 있습니다.

푸시(·릴리스) **뒤**에는 `gh` 가 있으면 그 커밋의 `CI` 워크플로 실행을 최대 12분 기다려 결론을 출력합니다. 실패하면 실패 단계(`gh run view --log-failed` 에서 `실패|FAIL` 줄 20개까지)를 보이고 비영으로 끝나며, 12분 안에 끝나지 않으면 종료 코드 3 입니다. `--no-ci-wait` 로 건너뜁니다. 시험은 `kit/tests/publish_gate_test.sh`(로컬 bare 저장소·가짜 `gh`).

## 4. 익명 재검증 (로그인 없이)

```bash
R=bigone-kcrew/devmaru; V=<버전>
curl -s -o /dev/null -w '%{http_code}\n' https://raw.githubusercontent.com/$R/main/install.sh
curl -sIL -o /dev/null -w '%{http_code}\n' https://github.com/$R/releases/download/v$V/devmaru-kit-$V.tar.gz
curl -fsSLO https://github.com/$R/releases/download/v$V/devmaru-kit-$V.tar.gz; curl -fsSLO https://github.com/$R/releases/download/v$V/devmaru-kit-$V.tar.gz.sha256; sha256sum -c devmaru-kit-$V.tar.gz.sha256
```

모두 200·«OK» 여야 하고, 받은 tarball 을 보존본과 `diff -r` 합니다(서버의 `update` 는 `releases/latest` 와 `.sha256` 을 씁니다).

## 5. 계정·토큰·서명 키 — «위치만»

| 항목 | 위치 |
|---|---|
| GitHub 계정·저장소 쓰기 권한 | 저장소 `bigone-kcrew/devmaru`, 소유자 계정. 공동 관리자는 소유자가 지정 |
| 토큰 | `gh auth login` 으로 `gh` 가 관리(스크립트는 읽거나 출력하지 않음). 상태: `gh auth status` |
| 서명 키(선택) | 소유자가 보관. `bash kit/sign-release.sh <tarball> <개인키 파일>` → `<tarball>.sig`(`ssh-keygen -Y sign`, 네임스페이스 `devmaru-release`). 관리자 PC 의 신뢰 목록 `~/.config/devmaru-fleet/release-allowed-signers`([FLEET](FLEET.md)). **키가 있으면 `.sig`, 없으면 sha256 만** |

값·키 파일은 저장소에 두지 않습니다.

## 6. 인계

사람 쪽에서 받아야 하는 정보(이 저장소에는 적지 않습니다): **위임 조건**(소유자 승인을 사전에 위임받았는지·조건)·**서명 키**(쓰는 경우)·**저장소 공동 관리자 지정** — 모두 소유자에게서 받습니다. 직전 릴리스 보존본은 GitHub 릴리스 페이지에서 `devmaru-kit-<직전V>.tar.gz` 를 받아 `--baseline` 으로 씁니다. 저장소 이름은 `DEVMARU_GH_REPO`, 커밋 작성자용 숫자 id 는 `gh api user --jq .id` 로 확인합니다.

1. 소유자가 새 담당을 저장소 공동 관리자로 지정(웹 설정, 소유자 몫).
2. 새 담당이 `gh auth login` 후 `gh api repos/bigone-kcrew/devmaru --jq .permissions` 로 쓰기 권한 확인.
3. 서명을 쓴다면 키를 안전하게 넘기거나 새 키를 만들고, 공개키를 신뢰 목록에 넣은 새 릴리스를 안내(옛 키 서명은 새 키로 검증되지 않음).
4. 새 담당은 드라이런으로 전체 흐름을 한 번 돌려 본 뒤 첫 릴리스를 소유자 승인 아래 진행.

## 7. 실패 시

| 상황 | 대응 |
|---|---|
| 점검·시험 실패 | 공개하지 않고 원인 수정 |
| 푸시는 됐고 릴리스 생성 실패 | 같은 버전으로 `gh release create` 재시도(태그 `v<V>`), 첨부 2개 확인 |
| 공개 뒤 결함 발견 | 이력을 고치지 말고 **패치 버전**으로 수정 릴리스. 심각하면 릴리스 설명에 경고를 추가하고 소유자에게 보고 |
| 익명 재검증 실패 | 원인 확인 전까지 «공개 완료» 로 보고하지 않음 |
| 위임 조건 불충족 | 공개하지 않고 보고 |

---
구현 상태 확인: `ls dev/release.sh kit/check-release.sh kit/make-kit.sh kit/sign-release.sh dev/publish-github.sh`(소유자 작업 폴더에는 루트 `publish-github.sh` 도) — `dev/release.sh` 가 없으면 위 2절의 수동 명령을 순서대로 실행하세요. 옵션 전체는 `dev/release.sh --help`.
