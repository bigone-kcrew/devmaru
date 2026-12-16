# 기여 가이드

> 개발 방법은 [DEVELOPING](DEVELOPING.md), 릴리스는 [RELEASING](RELEASING.md), 시험은 [시험 안내](../tests/README.md) 를 보세요.

## 규칙

| 규칙 | 이유·방법 |
|---|---|
| **비밀 금지** — 토큰·비밀번호·개인키·페어링 링크·실제 `*.env` 를 넣지 않습니다 | `kit/check-release.sh` 의 «비밀 패턴» 검사가 잡습니다(GitHub·OpenAI·Slack·AWS·Google 키 형식, 개인키 블록). 값이 필요하면 `site.env`·`/etc/<접두어>/secrets/` 같은 «위치»만 적습니다 |
| **내부 문자열 금지** — 특정 조직·운영 서버·회원의 이름·도메인·개인 경로를 코드·문서·시험에 쓰지 않습니다 | 이름은 토큰(`@@PFX@@`·`@@BRAND@@`·`@@DOMAIN@@`)이나 `example.org`·`<접두어>` 로. `check-release.sh` 가 kit 소스·`kit/tree`·렌더 결과의 잔여를 검사합니다 |
| **pre-commit 훅** | 비밀·내부 문자열을 커밋 전에 검사합니다. 설치(저장소 루트): `ln -sf ../../dev/hooks/pre-commit .git/hooks/pre-commit` — 내부 단어는 로컬 `.devmaru-denylist`(예시 `dev/denylist.example`)에서 읽습니다. PR 에서는 `.github/workflows/ci.yml` 이 `check-release.sh`·`run-all.sh --fast`·`dev/ci-lint.sh`(문법·shellcheck)를 돌립니다 |
| **시험 필수** | 변경한 영역의 시험을 돌리고 통과해야 합니다. 새 동작에는 시험을 추가합니다(시험 안내 «시험 추가») |
| **작은 커밋** | 문서·기능·시험 묶음별로 나눕니다. 메시지는 무엇을·왜 |
| **한국어 문서** | 표·체크리스트 위주, 실제로 존재하는 명령·경로만 적습니다 |

## 커밋 작성자와 trailer

- 작성자 이메일은 GitHub noreply 형식 **`<숫자 id>+<계정>@users.noreply.github.com`** 을 씁니다.
  일반 `noreply@users.noreply.github.com` 은 GitHub 에서 «noreply» 라는 **다른 외부 계정**으로 연결되어 기여자(contributors)에 그 계정이 올라간 적이 있습니다(확인한 사례가 있습니다 — 그래서 릴리스 도구 `dev/publish-github.sh` 는 `gh api user` 의 id·계정으로 만든 주소만 씁니다). 숫자 id 는 `gh api user --jq .id` 로 확인합니다.
- 커밋 메시지에 **`Co-Authored-By:` trailer 를 넣지 않습니다.** 공동 작성자 주소가 저장소 기여자로 보이는 것을 소유자가 원하지 않아 릴리스 스크립트(`dev/publish-github.sh`)가 trailer 없이 커밋합니다. 이미 올라간 이력은 force push 없이는 못 고칩니다 — force push 는 소유자 승인 사항입니다.

## PR 체크리스트

- [ ] 관련 시험 통과(`bash kit/tests/<이름>_test.sh` 또는 `bash kit/tests/run-all.sh`) 와 `bash kit/check-release.sh` 통과
- [ ] 비밀·내부 문자열 없음(훅 또는 `check-release.sh`)
- [ ] `kit/CHANGELOG.md` 의 `## 미공개` 절에 항목 추가(버전 번호는 올리지 않음 — 릴리스 담당이 정함)
- [ ] 문서 갱신(README 표·해당 `kit/docs/*.md`), 새 명령·경로는 실제로 존재
- [ ] 설치·업데이트 경로(`stages/`·`bin/`·`install.sh`·Golden Dockerfile·유닛)를 바꿨다면 VM 시험 필요 여부를 PR 에 적음([DEVELOPING](DEVELOPING.md) 3절)
- [ ] 핀을 바꿨다면 [PINS](PINS.md) 절차(운영 검증값 근거) 이행
- [ ] 작성자 이메일 noreply id 형식, trailer 없음

## 보안 취약점 신고

- 공개 이슈에 **취약점 상세·재현 값·비밀을 쓰지 마세요.**
- 저장소의 Security 탭에 «Report a vulnerability» 가 켜져 있으면 그것을 쓰세요(켜져 있는지는 **확인 못 함** — 저장소 설정 사항).
- 안 보이면 상세 없이 «보안 문의가 있다» 는 이슈를 열어 비공개 연락 수단을 요청하세요.
- 서버에서 진단 묶음을 첨부해야 한다면 [SUPPORT](SUPPORT.md) 의 마스킹 규칙과 «직접 열어 확인» 을 따르세요.
- 사후 지원이 없는 경우: 응답이 늦을 수 있습니다. 이미 설치한 서버는 [UPDATING](UPDATING.md) 의 되돌리기·고정 방법으로 스스로 보호할 수 있습니다.

---
구현 상태 확인: `ls dev/hooks/pre-commit .github` — 없으면 훅 대신 커밋 전 `bash kit/check-release.sh` 를 수동으로 실행하세요.
