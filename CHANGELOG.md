# 📝 변경 내역

> 데브마루의 버전별 변경 내역입니다. 최신 버전이 위에 있습니다.
>
> 업데이트할 때 `sudo <접두어>-update` 가 **현재 버전 이후의 변경 내역을 먼저 보여 주고**, 확인한 뒤에 적용합니다.
>
> 변경 내역만 보려면 `sudo <접두어>-update --check` 를 쓰세요(아무것도 바꾸지 않습니다).

---

## 1.23.1 — 2027-01-01 — 자동 OCR 이 멀쩡한 글자층을 덮어쓰던 문제 수정(래퍼 API 1.18.2)

> **업데이트**: `sudo <접두어>-update` 만 하면 됩니다(Kordoc 이미지가 새로 빌드됩니다). 1.23.0 의 자동 OCR 을 쓰고 있다면 받으시길 권합니다.

### 🐞 고친 것
- 1.23.0 의 «OCR 을 안 준 PDF 는 필요하면 자동 OCR» 이 **글자층이 멀쩡한 PDF 를 오독으로 덮어쓰는** 경우가 있었습니다. 목록 기호 같은 특수문자 때문에 엔진이 전 쪽을 `NEEDS_OCR`(`제어문자 비율 높음`)로 보면 OCR 글이 글자층 대신 쓰여 «배우자» 가 «본자 인녀» 처럼 바뀌었습니다(공개 내규 36쪽 PDF 로 확인).
- 이제 그 까닭(`high_control`·`high_pua`)뿐이고 그림 신호가 없으면 **OCR 결과와 첫 결과의 한글 낱말을 견줘** 글자층이 맞으면 첫 결과(`ocrCheck:"textlayer-kept"`), 글꼴이 깨진 PDF 로 보이면 OCR 결과 + `ocr=force` 안내 `notice` 를 돌려줍니다. 기준과 한계는 `docs/KORDOC-POOL.md` §3-1.
- 기준은 실제 문서 실측(멀쩡한 문서 전체 일치율 0.942 이상, 깨진 글꼴 0.557 이하)으로 정했고 환경변수로 조정할 수 있습니다. 공백·기호를 무시하고 견주며, 쪽 경계로 밀린 문단은 앞뒤 1쪽 창으로 흡수합니다.
- **시험**: 판정 함수 단위 13건(쪽 경계 이동·마지막 쪽 경계·한 쪽만 다름·서식 공백·기호뿐 쪽 등), 래퍼를 격리 컨테이너로 돌린 통합 37건(표본: 멀쩡한 글자층 → 유지, 깨진 글꼴 2쪽·앞 5쪽 멀쩡+뒤 깨짐 → 깨짐 판정, 진짜 스캔·`ocr=true` 명시 → 변화 없음). 킷 동기화 시험 14건. **VM 설치 시험·이미지 실제 빌드는 하지 않았습니다.**
- **MCP 경로도 같은 판정**: 관리형 MCP 의 `parse_document`·`parse_pages` 에 `ocr` 를 안 주면(명시한 `false`·`true`·`force` 는 그대로) 래퍼가 도구 실행 전에 첫 변환 신호로 자동 OCR 을 정합니다(풀이 있으면 무거운 풀로 요청을 넘김). 안내문은 MCP 가 `notice` 필드를 못 보므로 응답 `content` 맨 앞 «[안내 / Notice] …» 항목으로 들어갑니다. 공식 도구 중 `ocr` 인자가 있는 것은 이 둘뿐이라 `parse_chunks`·`parse_table`·`parse_form` 은 공식 기본 동작 그대로입니다.
- 알려 둔 한계: 깨진 쪽의 까닭이 엔진에 잡히지 않으면(OCR 이 읽지 않는 쪽) 판정에서 빠집니다. 낱말 ≥30 쪽 규칙은 깨진 표본에서 쓰인 적이 없고, «기호뿐 쪽» 판정에 쓴 멀쩡한 표본은 적습니다.

## 1.23.0 — 2027-01-01 — PDF 의 OCR 필요한 쪽 자동 처리(Kordoc 4.26.33 · 래퍼 API 1.18.1 · thin MCP 0.6.8) · 풀 LB 개선

> **업데이트 순서**: `sudo <접두어>-update` 만 하면 됩니다(Kordoc 이미지·관리형 MCP·풀이 같이 바뀝니다). 풀(`kordoc-pool`)을 쓰면 풀 컨테이너가 새 판으로 다시 만들어집니다 — 변환 중이 아닐 때 하세요.

### ✨ 바뀐 것 — Kordoc 래퍼 1.15.0 → 1.18.1 · Kordoc 4.26.25 → 4.26.33
- **OCR 을 안 준 PDF 는 OCR 이 필요하면 자동으로 OCR** — 먼저 OCR 없이 변환하고, 쪽이 빠졌거나(`NEEDS_OCR`·`SKIPPED_IMAGE`) 작은 그림이 남아 있으면(그림 블록, 엔진은 쪽 넓이 5% 미만 그림을 경고 없이 건너뜀) `ocr=true` 로 다시 변환합니다(풀이 있으면 무거운 풀로). 이전에는 일부 쪽·작은 표·산식 그림이 조용히 빠졌습니다. `ocr=false` 를 명시하면 그대로 끄고 응답에 `notice` 만 붙습니다. 자세한 내용은 `docs/KORDOC-POOL.md` §3-1.
- 응답에 `ocrAuto`(자동 재변환 여부)·`notice`(빠진 내용 안내) 필드가 생겼습니다. `?ocr=` 를 읽고 폼과 다르면 400 입니다. 재요청 실패·시간 초과(기본 150초)면 첫 결과 + `notice`, `OCR_FAILED` 는 한 번 더. 컨테이너 로그에 수치만 담긴 한 줄(`"ev":"ocr_auto"`).
- 래퍼 1.16.0~1.17.0 의 변경이 함께 들어갑니다: 공식 ParseOptions 11개 REST 연결, `/v1/mcp/call` 보강(파일 16개 상한·요청 합계·동시 4건 초과 시 503). 운영 서버(개발 서버)에서 쓰던 래퍼와 같은 파일입니다(브랜드·접두어만 치환).
- Kordoc 4.26.25 → 4.26.33: 4.26.32 `ocr:true` 가 글자 몇 개만 깨진 줄을 OCR 로 채움, 4.26.33 스캔본 가장자리 구멍·점 로고 제거(`OCR_MARGIN_GLYPH`) 등(이슈 #514·#515). `package.json`·`package-lock.json` 은 운영 4.26.33 이미지 안 파일과 같습니다(이름 치환만).
- 관리형 MCP `kordoc` 0.6.5 → 0.6.8: 입력 파일 + 그림 폴더 16개 상한 안내·503 `retry-after` 재시도(0.6.6), 풀 표식 헤더(0.6.7), 공식 4.26.33 도구 설명 갱신(0.6.8). 도구 목록·호출 방식은 같습니다. 새 설명은 새 세션부터 보입니다.

### ✨ 바뀐 것 — Kordoc 풀(선택 모듈 `kordoc-pool`)
- **`/health` 를 LB 가 직접 답합니다(`health.lua`)** — 컨트롤러의 `health.json` 이 30초 넘게 오래됐거나 없거나 `ok:true` 가 아니면 503. `kordoc-health`(nginx) 컨테이너는 없어지고 `setup apply` 가 남은 것을 걷어냅니다.
- **우선순위를 «등급»으로**: 회원 표식은 등급 0, 그 밖은 등급 1(옛 +30초 방식은 오래 기다린 일괄 요청이 새 회원 요청을 앞지를 수 있었음). 로그에 `{Host|출처}` 캡처, `/health`·stats 는 로그에서 제외.
- 무거운 풀 컨테이너에 `KORDOC_POOL=heavy`, 풀 컨테이너에 재요청 주소 `KORDOC_RETRY_BASE=http://kordoc-lb:3400` 를 줍니다.
- 컨트롤러는 변경 없음(이미 `ts`·임베딩 해제 지연·기본값 정리가 들어 있음).
- **시험**: 컨트롤러 단위·렌더·설치기·compose·`haproxy.cfg` 라우팅(15건, 실제 haproxy: 헤더>쿼리>크기·회원 표식·`/health` 신선·오래됨·없음)·래퍼↔MCP 동기화 13건. 래퍼 자체는 운영 서버에서 28건(자동 OCR·알림·모델 없는 컨테이너·시간 한도 등)을 통과했습니다. **VM 에서 풀 컨테이너를 새로 설치해 본 시험은 하지 않았습니다.**
- 알려 둔 한계: 이전 Golden 의 회원 CLI `kordoc-api` 는 `--ocr` 를 안 줘도 `ocr=false` 를 명시해 보내므로 이 동작이 CLI 에는 닿지 않습니다(Golden 갱신 때 반영). `ocr=false` 를 명시하는 호출자는 `notice` 를 확인해야 합니다.

## 1.22.0 — 2026-12-30 — Kordoc 풀(선택 모듈 `kordoc-pool`)

- **새 선택 모듈 `kordoc-pool`(기본 꺼짐)** — Kordoc 앞에 LB(HAProxy)를 두고 **일반 풀(문서·텍스트)·무거운 풀(OCR·큰 스캔)** 로 나눠 컨테이너를 **자동으로 켜고 끕니다**(컨트롤러 `<접두어>-kordoc-pool`, 대기열 6초 이상이면 켬·10분 한가하면 끔). 회원 요청이 대기열에서 앞서고, OCR 이 일반 문서를 막지 않습니다. 선택: **GPU OCR** — NVIDIA GPU 가 감지되면 설치기가 «GPU 를 쓸까요?» 를 묻습니다(`site.env` `KORDOC_POOL_GPU`; 묻지 못하는 설치는 0). 설명·한계: [docs/KORDOC-POOL.md](docs/KORDOC-POOL.md).
- 설치 단계 `66-kordoc-pool.sh`·도구 `<접두어>-kordoc-pool-setup`(apply·upgrade·off·status)·`<접두어>-kordoc-pool`(컨트롤러)·compose `compose/kordoc-pool/`·doctor 점검(경고만)·설치기 모듈·웹 설치 화면 GPU 카드·시험 `kordoc_pool_test.sh`.
- **관리형 MCP `kordoc`(0.6.5, 번호 그대로)** — OCR 요청에 `X-Kordoc-Ocr`·`X-Kordoc-Source: member` 헤더, 한 프로세스의 동시 OCR 1건 제한, 기본 타임아웃 600→3600초. 풀 없는 단일 Kordoc 에서는 헤더가 무시된다(동작 그대로). 풀을 켜면 setup 이 기본 호출처를 `kordoc-lb` 로 바꾼다.
- **이번 릴리스의 시험 범위**: 컨트롤러 판단(단위 19)·렌더·설치기의 GPU 확인 질문(8)·`docker compose config`(CPU·GPU 변형)·실제 `haproxy.cfg` 의 LB 라우팅 13건·전체 빠른 시험·check-release. **못 한 것**: LXD VM 회귀, 풀 컨테이너를 실제 호스트에서 `<접두어>-kordoc-pool-setup apply` 로 띄우는 일, GPU 이미지 빌드·다른 GPU 에서의 결과 동일성, `upgrade`(판 교체)·netiso 적용. 개발 서버에서 운영 중인 같은 구성(LB·풀·컨트롤러·GPU OCR)의 일반화이므로 **켜는 서버에서 첫 설치 때 예상 밖 문제가 있을 수 있습니다** — 기본 꺼짐이고, 끄면(`MODULES` 에서 제거 후 설치기 재실행) 단일 Kordoc 으로 돌아갑니다. 설계 근거와 한계는 [docs/KORDOC-POOL.md](docs/KORDOC-POOL.md) 4절.

## 1.21.2 — 2026-12-28 — Kordoc 4.26.25 · thin MCP 0.6.5 · Golden 1.4.6(pnpm 12.31.0 · Claude Code 2.1.358)

> **업데이트 순서**: `sudo <접두어>-update` 뒤 **`sudo <접두어>-member-update-all`** 까지 이어 하세요(Golden 1.4.5 → 1.4.6, 회원 컨테이너 재생성 필요). `update` 는 Kordoc 컨테이너를 새 이미지로 다시 만들므로 그 사이 **몇십 초** 변환 요청이 실패할 수 있습니다.

### ✨ 바뀐 것 — Kordoc 4.26.15 → 4.26.25(래퍼 API 1.15.0 그대로) · thin MCP 0.6.3 → 0.6.5
- 이미지 태그 `kordoc:4.26.25-api1.15.0-20261228r1`. `package.json`·`package-lock.json` 은 원본 운영 4.26.25 이미지 안 파일과 같습니다(이름 치환과 `kordoc` 버전·`integrity` 만 다름).
- 엔진: **스캔 PDF OCR 의 띄어쓰기**, **붉은 직인 제거**, 색인 탭, 병합 칸이 있는 표, 깨진 글자층 처리(이슈 #485~#489)가 고쳐졌습니다. 4.26.21~24 는 주로 patch·양식 채우기 수정이고 읽기 결과는 XLSX 범위 링크·DOCX pages 정도만 바뀝니다.
- 원본 운영의 A/B 비교(367쌍, 같음 342 · 서식만 21 · 둘 다 실패 2 · 내용 변화 1 — 숫자 «②» 를 «2» 로 잘못 읽던 OCR 이 바로잡힌 것, 한글 손실 0, 결정성 30/30)로 확인한 판입니다. 같은 문서를 다시 변환하면 OCR 결과(띄어쓰기·직인)가 이전과 다를 수 있습니다.
- thin MCP 0.6.5: 공식 도구 설명 갱신(OCR 글자층·표 `header_rows`·위아래첨자·필드 서식 설명), 도구 25개·호출 방식 그대로. 새 설명은 **새 세션부터** 보입니다.
- 래퍼 `server.mjs` 는 바꾸지 않았습니다. 킷의 래퍼에는 보안 1223(`/v1/mcp/call` 동시 요청·파일 수 상한·경로 인자 검사)이 이미 들어 있어 원본 운영본보다 앞서 있습니다.

### ✨ 바뀐 것 — Golden 이미지 1.4.5 → 1.4.6(원본 운영 Golden 0.6.11 핀 중 «게시 48시간 지난 판»)
- 올림: pnpm 12.30.1 → **12.31.0** · Claude Code 2.1.351 → **2.1.358**. 나머지 핀(uv·Bun·gh·glab·Playwright·Codex·Paseo)은 그대로입니다.
- 회차 검사 `releases/1.4.6.checks` 는 1.4.5 와 같은 항목입니다(기대값은 Dockerfile ARG·mins.conf 에서 읽음).

### ⚠️ 알아 둘 것
- 이 릴리스는 VM 새 설치 시험을 하지 않았습니다(변경 경로가 Kordoc 입력·태그와 Golden 핀뿐). 정적 시험·`check-release`·CI 로 확인합니다.

## 1.21.1 — 2026-12-27 — 서버 앱 폴더는 항상 app/<앱이름>/ · 회원 컨테이너 /var/tmp 를 HDD 로

### ✨ 바뀐 것 — 앱 폴더 규칙
- 서버 앱 소스는 «앱마다 폴더 하나»인 `app/<앱이름>/` 에 둡니다(**첫 앱도 같습니다**, 가상환경도 `app/<앱이름>/.venv`). 예전 문구(«앱이 여럿이면 `app/<앱이름>/`»)는 첫 앱이 `app/` 루트에 놓이고 나중 앱이 그 안에 섞이는 문제가 있었습니다.
- `<접두어>-app template django|fastapi|node [앱이름|폴더]`: 폴더를 생략하면 `app/<종류>/`, 앱이름만 주면 `app/<앱이름>/`, 절대 경로는 그대로입니다.
- `<접두어>-app publish`: `--dir` 이 프로젝트 `app/` 루트면 «다른 앱과 섞입니다» 경고만 냅니다(막지 않습니다). 이미 그 폴더로 공개한 앱을 다시 공개할 때는 경고하지 않습니다(기존 앱 보호).
- 스킬(`<접두어>-publish`)·포털 안내(guide, agent-project-brief) 문구를 같은 규칙으로 고쳤습니다.

### 🛡️ 바뀐 것 — 회원 컨테이너 /var/tmp
- 회원 컨테이너의 `/var/tmp` 가 `/tmp` 와 같은 HDD 폴더(`<회원 루트>/tmp`)에 연결됩니다. 연결이 없으면 컨테이너 쓰기층(NVMe)에 쌓여 운영 서버에서 이틀에 74GB 가 늘었습니다. 컨테이너를 다시 만들 때 적용됩니다. 쓰기층 상한은 ext4 라서 걸 수 없어 마운트로 막습니다.

### 🔎 한계
- 시험은 가짜 환경에서 했고(`tests/app_dir_rule_test.sh`, 16개) 실제 회원 컨테이너 재생성·VM 설치는 하지 못했습니다. 기존에 `app/` 루트에 둔 앱은 옮기지 않습니다(옮기면 시작 명령·가상환경 경로가 바뀝니다).

---

## 1.21.0 — 2026-12-26 — PostgreSQL 19(새 설치 기본) · 기존 설치는 메이저 변경 보호

> **업데이트**: 기존 설치에서 `sudo <접두어>-update` 를 하면 **PostgreSQL 은 지금 18 로 유지**됩니다(보류 안내가 나옵니다). 다른 서비스는 평소처럼 올라갑니다. 데이터 이행은 선택이며 [POSTGRES](docs/POSTGRES.md) 를 보세요. **새 설치**는 처음부터 19 입니다.

### ✨ 바뀐 것 — 새 설치의 PostgreSQL 이 19.0 + pgvector 1.0.0
- 이미지 `<접두어>-postgres:19-pgvector100-bigm`(공식 `postgres:19.0-bookworm` digest 고정 · pgvector v1.0.0 커밋 검증 · pg_bigm v1.2-20261118). 이미지는 운영 서버에서 실제로 빌드하고 기동해 `vector`·`pg_bigm` 확장 생성까지 확인했습니다(시험용 이미지는 삭제).
- 운영 서버는 12-19~12-26 에 세 PostgreSQL(공용 `postgres`·`memory-db`·ALIO 전용)을 모두 19.0 으로 올렸습니다(pgvector 0.8.7 → 1.0.0).

### 🛡️ 바뀐 것 — PostgreSQL 메이저 변경 보호
- PostgreSQL 은 **데이터 디렉터리가 메이저에 묶여** 19 서버가 18 데이터를 읽지 못합니다. 킷의 `update` 는 이미지 태그만 바꾸므로 18 설치에 19 이미지를 주면 DB 가 올라오지 않습니다(n8n·회원 DB 모두 멈춤).
- 그래서 `<접두어>-update`·설치기 재실행은 메이저가 다르면 **compose 의 image 줄을 지금 이미지로 되돌려 보류**하고 이유와 수동 이행 문서를 안내합니다(`--check` 에서도 미리 한 줄). 같은 메이저 안 변경은 그대로 진행. 새 설치(컨테이너·데이터 없음)는 새 핀.
- **자동 변환은 하지 않습니다.** 변환 경로를 실제 환경에서 시험하지 못한 채 넣지 않았습니다. 수동 덤프-복원 절차와 운영에서 겪은 함정(18 의 `io_workers` 가 19 에서 사라져 설정을 그대로 옮기면 기동 거부)은 [POSTGRES](docs/POSTGRES.md) 에 적었습니다.
- 시험 `tests/pg_major_guard_test.sh`(가짜 docker 로 새 설치·보류·같은 메이저·판단 불가·status·연결 점검).

### 🔎 한계
- 새 설치 경로의 **실제 설치(VM)** 와 기존 18 설치의 **보류 동작(실서버)** 은 이번에도 시험하지 못했습니다(이미지 빌드·기동만 확인). 자동 변환 도구는 후속 과제입니다.

---

## 1.20.0 — 2026-12-26 — 서비스 버전 현행화(Kordoc 4.26.15 · Crawl4AI 0.9.7 · n8n 3.8.2 · Ollama 0.40.26 · MarkItDown 0.1.10)

> **업데이트 순서**: `sudo <접두어>-update` 한 번이면 됩니다. Kordoc·Crawl4AI·n8n·Ollama·MarkItDown 컨테이너가 새 이미지로 다시 만들어지므로 그 사이 **몇 분** 해당 서비스가 멈춥니다(n8n 은 같은 메이저라 보호 로직이 개입하지 않습니다). 회원 컨테이너(Golden)는 이번에 바뀌지 않았습니다.

### ✨ 바뀐 것 — Kordoc 4.26.9 → 4.26.15(래퍼 API 1.15.0 그대로) · thin MCP 0.6.1 → 0.6.3
- 엔진: 스캔 PDF·이미지 OCR 이 줄을 **워커 스레드로 나눠 읽어** 빨라지고(운영 실측 CPU 시간 약 1/3~1/4), PDF 문단 재구성이 원본에 더 가까워졌으며, HWP·HWPX 쪽 번호가 맞아지고 PDF·엑셀의 숨긴 글을 `INVISIBLE_TEXT` 경고로 알립니다(4.26.14 의 흰 글자 알림 포함). 본문 구조는 그대로이고 PDF 문단 경계가 달라질 수 있어, 쪽·문단 해시를 저장해 두고 비교하는 쪽은 다시 읽어야 합니다.
- thin MCP 는 공식 도구 설명 갱신(0.6.1 → 0.6.3, 도구 25개·호출 방식 그대로). 새 설명은 **새 세션부터** 보입니다.
- **OCR 설정 기본값 추가**: `compose/kordoc/compose.yml` 에 `KORDOC_ORT_PROVIDERS=cpu`·`KORDOC_ORT_THREADS=2` 를 넣었습니다. 4.26.15 에서 OCR 워커 수 기본값이 «코어의 80%(최대 8)» 로 바뀌어, 동시 처리 건수와 곱해져 코어보다 많아질 수 있고 OCR 한 건당 메모리도 약 300MB 늘기 때문입니다. 운영 실측(10코어·메모리 한도 6g~8g·동시 3): 워커 2 에서 일반 OCR peak 1.5GB, 33쪽 스캔 1건 peak 2.4GB. 코어가 많고 한도가 넉넉하면 `KORDOC_ORT_THREADS` 를 올려도 됩니다.

### ✨ 바뀐 것 — Crawl4AI 0.9.6 → 0.9.7(보안 릴리스)
- 공식 보안 수정 6건(iframe 처리 JS 주입·표 헤더 `colspan` 메모리·robots.txt ReDoS·API 결과 캐시의 호출자 분리·스크롤·화면 크기 상한). 래퍼(`crawl4ai-api`)는 그대로입니다.
- 참고(운영 시험): `wait_until=commit` 으로 부르면 페이지에 따라 표가 빠진 불완전한 결과가 두 버전 모두에서 간헐적으로 나왔고, 요청에 `delay_before_return_html=2` 를 더하면 사라졌습니다. 로드가 끝나기를 기다리지 않는 설정을 쓰는 호출이 있다면 참고하세요(킷의 기본 호출은 바꾸지 않았습니다).

### ✨ 바뀐 것 — 나머지 핀
- n8n 3.8.1 → **3.8.2** · Ollama 0.40.25 → **0.40.26** · MarkItDown 0.1.9 → **0.1.10**(이미지 태그 0.1.3).

### 🔎 다음 릴리스 후보(이번에 넣지 않음)
- **PostgreSQL 19 새 설치 기본값**: 운영은 18.7 → 19.0 으로 올렸지만(pgvector 0.8.7 → 1.0.0), 킷의 `update` 는 이미지 태그만 바꿔서 18 데이터가 있는 기존 설치에 19 이미지를 주면 **기동하지 못합니다**. n8n 때처럼 «메이저 변경 보호»와 변환 경로(`pg_upgrade`)를 함께 만들 때까지 새 설치도 18 로 둡니다. 운영에서 겪은 함정 하나: 18 의 `io_workers` 설정은 19 에서 사라져(→ `io_min_workers`·`io_max_workers`) 설정 파일을 그대로 옮기면 기동이 거부됩니다.

---

## 1.19.0 — 2026-12-25 — `member-update-all --force-user` · Golden 1.4.5(Codex 0.180.0 · Paseo 0.22.4)

> **업데이트 순서**: `sudo <접두어>-update` 뒤 **`sudo <접두어>-member-update-all`** 까지 이어 하세요(Golden 1.4.4 → 1.4.5, 회원 컨테이너 재생성 필요). `update` 가 Golden 새 이미지를 빌드합니다(60 단계, 수십 분·인터넷 필요).

### ✨ 바뀐 것 — 회원 1명만 «작업 중» 무시: `member-update-all --force-user <ID>`
- 지정한 회원 **1명**의 «작업 중» 판정(tmux 세션 수 또는 golden-auto 켬이면 busy 판정)만 무시하고 갱신합니다. 그 회원의 열린 세션(tmux·에이전트)은 끊깁니다 — 실행하면 경고 줄을 내고 `logger`(journal)에 «force-user <ID> (by <sudo 사용자>)» 를 남깁니다.
- 다른 옵션과 함께 쓸 수 있습니다(`--check`·`--skip-busy`·`--skip-busy --deadline`). 다른 회원이 작업 중이면 `--skip-busy` 없이는 기존대로 전체 BLOCKED 입니다(강제는 지정한 1명에게만).
- 없는 ID·정지 회원·갱신 제외 회원·잘못된 ID·두 번 지정은 아무것도 바꾸기 전에 거부합니다. 옵션이 없으면 동작이 예전과 같습니다. 웹 원클릭·golden-auto·`--json` 은 이 옵션을 쓰지 않습니다.
- 배경: 작업 중인 회원 때문에 갱신이 막혔을 때 임시 사본에서 판정 도구를 바꿔 우회하던 일을 정식 옵션으로 만들었습니다.

### ✨ 바뀐 것 — Golden 이미지 1.4.4 → 1.4.5
- 올림: Codex 0.178.0 → **0.180.0**(npm 게시 2026-12-23 01:52 UTC, 이 릴리스 시각 06:00 UTC 기준 52시간) · Paseo 0.21.5 → **0.22.4**(npm 게시 2026-12-23 01:22 UTC, 52시간. 원본 운영 Golden 0.6.10 이 평가·채택한 값이라 `PASEO_EVALUATED` 도 0.22.4).
- **보류**(게시 48시간 미달 — 1.4.4 값 그대로): Claude Code 2.1.358(npm 게시 12-24 03:45 UTC, 26시간) · Antigravity 1.6.4(GitHub 게시 12-24 04:25 UTC, 26시간). 다음 릴리스 또는 `golden-auto` 로 올라갑니다.
- 회차 검사 `releases/1.4.5.checks` 는 1.4.4 와 같은 항목입니다(기대값은 Dockerfile ARG·mins.conf 에서 읽음).

### 해당 없음(원본 운영 서버의 자동화 중 킷에 구조가 없는 것)
- kordoc A/B 판정·canary·thin MCP 자동 재생성·최신 버전 캐시·canary 예약 타이머는 원본 운영 서버의 `service-update` 하네스 기능입니다. 킷의 `service-update` 는 compose 이미지 교체 도구라 같은 구조가 없어 옮기지 않았습니다.

### ⚠ 호환 영향
- Golden 1.4.5 새 이미지 빌드와 회원 컨테이너 재생성(`member-update-all`)이 필요합니다.

### ⚠️ 이번 릴리스의 시험 범위
- ✅ 전체 시험 `run-all` 통과 **107** / 실패 0 / 건너뜀 2(1.18.1: 106). 새 시험 `member_force_1190_test.sh`(23항목: --check·적용·거부·옵션 조합). `check-release.sh` 통과.
- **VM 미실시**(가짜 root·가짜 docker 시험만). Golden 1.4.5 이미지는 이 릴리스에서 새로 빌드해 보지 않았다(Dockerfile ARG 두 줄·mins.conf.seed·checks 만 바뀜 — 설치 단계 60 이 빌드).

---

## 1.18.1 — 2026-12-25 — 공급망 숙성 72시간 → 48시간 · Golden 1.4.4(glab 1.141.0) · README 정비 · 릴리스 커밋 작성자 규칙

> **업데이트 순서**: `sudo <접두어>-update` 뒤 **`sudo <접두어>-member-update-all`** 까지 이어 하세요(Golden 1.4.3 → 1.4.4, 회원 컨테이너 재생성 필요). `update` 가 Golden 새 이미지를 빌드합니다(60 단계, 수십 분·인터넷 필요).

### ✨ 바뀐 것 — 공급망 숙성 규칙 72시간 → 48시간
- Golden 빌드의 «게시 뒤 N시간 지난 판만»(`DEPS_MIN_AGE_HOURS`, npm `--before`·uv `--exclude-newer`) 기본값이 **48** 이 됐습니다. 값은 Golden `Dockerfile` 의 `ARG DEPS_MIN_AGE_HOURS` **한 곳**에서 정합니다.
- 선택 모듈 `golden-auto` 의 채택 기준도 숫자를 따로 두지 않고 설치된 Golden `Dockerfile` 의 같은 ARG 를 읽습니다(전에는 스크립트 안에 72 고정). ARG 를 읽지 못하면 그 주는 채택하지 않고 멈춥니다(주의 알림).
- 끄기·바꾸기는 전과 같습니다: `DEPS_MIN_AGE_HOURS=0`(설정 파일·환경 변수)로 빌드 숙성 규칙을 끔. 크롤링 방어(`crawlguard`)의 «monitor 72시간 뒤 enforce» 는 다른 규칙이라 그대로입니다.

### ✨ 바뀐 것 — Golden 이미지 1.4.3 → 1.4.4
- 올림: glab 1.139.0 → **1.141.0**(GitLab 게시 2026-12-22 12:18 UTC, amd64·arm64 체크섬은 상류 `checksums.txt` 와 내려받은 파일로 대조).
- **보류**(이 릴리스 시각 2026-12-24 14:26 UTC 기준 게시 48시간 미달 — 1.4.3 값 그대로): Claude Code 2.1.358(npm 게시 2026-12-24 03:45 UTC, 48시간은 12-26 03:45) · Codex 0.180.0(12-23 01:52 UTC → 12-25 01:52) · Paseo 0.22.4(12-23 01:22 UTC → 12-25 01:22) · Antigravity 1.6.4(GitHub 게시 12-24 04:25 UTC → 12-26 04:25). 다음 릴리스 또는 `golden-auto`(숙성 뒤 자동 채택, Paseo 는 평가값일 때만)로 올라갑니다.
- 회차 검사 `releases/1.4.4.checks` 는 1.4.3 과 같은 항목입니다(glab 버전도 이미 Dockerfile ARG 와 대조).

### 📖 README 정비(처음 보는 분용)
- GitHub 첫 화면 README 를 «이게 무엇인가요 · 누구를 위한 것인가요 · 설치 3단계 · 설치가 끝나면 첫 할 일 · 더 읽을 문서» 로 줄였습니다(341줄 → 82줄). 전문용어는 처음 나올 때 짧게 풀었습니다.
- 옮긴 내용: 구성·회원/관리자가 하는 일·설치 옵션·만든 방식·함께 쓰는 오픈소스·한계와 시험 범위 → 새 문서 [데브마루 자세히 보기](docs/OVERVIEW.md), 웹 관리 화면 설명과 화면 → 새 문서 [웹 관리 화면](docs/ADMIN-WEB.md). 맥 미니·웹 화면·Windows 설치 순서는 이미 [설치 가이드](docs/INSTALL.md)·[맥 미니](docs/MAC.md) 에 있어 README 에서는 링크만 남겼습니다. 내용은 지우지 않고 옮겼습니다.
- 스크린샷: README·새 문서에 직접 보이는 5장(웹 설치 모음·회원 목록·최종 삭제·휴대폰 메뉴·서버 전체 접속 지역)의 문구·표 열·메뉴를 현재 화면 코드와 대조해 바뀐 것이 없어 그대로 두었습니다. 링크로만 걸린 나머지 화면(Golden·서비스·접속 지역(웹)·첫 설정·진행 로그·두 번째 설치 모음)은 대조하지 않았습니다. 모든 이미지에 메타데이터(텍스트 청크) 없음, 화면 값은 예시(`example.org`·가짜 회원)만.

### 🔧 릴리스 도구 — 커밋 작성자 규칙(공개 저장소 `dev/`)
- `dev/publish-github.sh` 는 공개하는 사람의 **전역 git 설정**(`git config --global user.name`·`user.email`) 하나로 커밋·커미터를 정하고, **noreply 주소이면 멈춥니다**(전에는 `gh api user` 로 만든 GitHub noreply 주소). `GIT_AUTHOR_*`·`GIT_COMMITTER_*` 환경변수가 있어도 이 값으로 덮어쓰고, 커밋 뒤 실제 작성자·커미터·메시지를 확인해 다르면 푸시하지 않습니다.
- `dev/release.sh` 익명 재검증: 최신 커밋 작성자·커미터 이메일이 기대값(publish 스크립트의 `AUTHOR_EMAIL=`, 없으면 전역 git 설정)과 같고 noreply 가 아닌지 봅니다. 문서([기여](docs/CONTRIBUTING.md)·[릴리스](docs/RELEASING.md))·PR 양식도 같이 바꿨습니다.
- CI 결과 대기: `gh run list --commit` 이 없는 gh(2.23 등)에서 실행 id 를 못 찾던 것을 `headSha` 로 거르게 고쳤습니다.

### ⚠ 호환 영향
- Golden 1.4.4 새 이미지 빌드와 회원 컨테이너 재생성(`member-update-all`)이 필요합니다.
- 숙성 시간을 바꾸려면 설치된 Golden `Dockerfile` 의 ARG 한 줄만 고치면 빌드와 `golden-auto` 가 함께 따릅니다.

### ⚠️ 이번 릴리스의 시험 범위
- ✅ 전체 시험 `run-all` 통과 **106** / 실패 0 / 건너뜀 2(1.18.0: 104). 새 시험 `doc_links_1181_test.py`(README·AGENTS·docs 의 상대 링크·앵커 깨짐 0, README 5개 절·120줄 이하), `release_flow_test.sh` 에 작성자 규칙 항목(noreply 커밋·기대값과 다른 이메일 판정 실패, 환경변수 noreply 무시, 전역 설정이 noreply 면 푸시 전 중단), 새 시험 `deps_min_age_1181_test.py`(ARG 48 한 줄·빌드 줄 7개가 같은 ARG 사용·golden-auto 숫자 고정 없음·47/49시간 경계·ARG 24 로 바꾸면 기준도 24·ARG 못 읽으면 멈춤 8항목), `golden_auto_test.py` 를 Dockerfile ARG 고정 사본으로 갱신. `check-release.sh` 통과.
- ⬜ **VM 미실시**. ⬜ 실제 Golden 1.4.4 이미지 빌드·selftest·canary(이 환경에 docker 없음). ⬜ arm64 Golden 빌드(체크섬만 확인).

## 1.18.0 — 2026-12-24 — Golden 1.4.3(원본 운영 Golden 0.6.9 핀 일부) · Kordoc 4.26.9 · 관리형 MCP 0.6.1 · n8n 3.8.1 · Ollama 0.40.25 · Golden 조회 토큰 파일 · 앱 공개 동기화 시간 초과 처리

> **업데이트 순서**: `sudo <접두어>-update` 뒤 **`sudo <접두어>-member-update-all`** 까지 이어 하세요(Golden 1.4.2 → 1.4.3, 회원 컨테이너 재생성 필요). `update` 는 Kordoc 이미지를 다시 빌드·재시작하고(40 단계), n8n·Ollama 컨테이너를 새 이미지로 다시 만들며, Golden 새 이미지를 빌드합니다(60 단계, 수십 분·인터넷 필요). 회원에게 «Agent 세션을 다시 시작하세요» 라고 안내하세요(관리형 MCP 도구 설명이 바뀌었습니다).

### ✨ 바뀐 것 — Golden 이미지 1.4.2 → 1.4.3(원본 운영 Golden 0.6.9 핀 중 «게시 72시간 지난 판» 만)
- 올림: uv 0.13.17 → **0.14.0**(이미지 digest 도 같은 판으로) · pnpm 12.29.0 → **12.30.1** · Bun 1.4.5 → **1.5.0** · gh 2.107.0 → **2.108.0**(amd64·arm64 체크섬) · Playwright 1.66.0 → **1.66.1** · XlsxWriter 3.3.6 → **3.3.7**.
- **보류**(공급망 72시간 숙성 규칙 — 이 릴리스 시각 기준 게시 72시간이 안 됨, 원본 운영은 이미 씀): Claude Code 2.1.358 · Codex 0.180.0 · Paseo 0.22.4(npm `--before` 로 빌드가 실패함) · Antigravity 1.6.4 · glab 1.141.0(빌드는 되지만 Golden 자동 업데이트와 같은 «72시간» 기준을 지킴). Golden 1.4.3 은 이 도구들을 1.4.2 값 그대로 둡니다 — 다음 릴리스 또는 선택 모듈 `golden-auto`(숙성 뒤 자동 채택, Paseo 는 평가값일 때만)로 올라갑니다.
- 문서 스킬 4종(docx·pdf·pptx·xlsx)과 그 도구는 1.4.2(킷 1.17.0)에 이미 들어 있어 바뀐 것이 없습니다. 회차 검사 `releases/1.4.3.checks` 는 1.4.2 와 같은 항목입니다(기대값은 Dockerfile ARG 에서 읽음).

### ✨ 바뀐 것 — Kordoc 4.25.106 → 4.26.9 / API 1.15.0 그대로 · 관리형 MCP 0.6.0 → 0.6.1
- 이미지 태그 `kordoc:4.26.9-api1.15.0-20261224r1`. 빌드 입력 중 `package.json`·`package-lock.json` 은 원본 운영의 4.26.9 이미지 안 파일과 같습니다(이름 치환만 다름 — lock 은 `kordoc` 한 항목만 바뀜). `Dockerfile`·`src/server.mjs`(1.17.0 의 `/v1/mcp/call` 상한 포함)는 그대로입니다.
- 관리형 MCP `managed-mcp/kordoc` 0.6.1: 원본 운영본과 같습니다(접두어·브랜드 치환만 다름). 0.6.0 과의 차이는 공식 kordoc-mcp(4.26.5) 도구 설명 3곳(쪽 다시 세기 `pageMode=reflow` 가 기본 켬으로 바뀐 것)과 버전 표기뿐 — 도구 이름·인자는 같습니다.
- 같은 문서를 다시 변환하면 결과가 이전과 다를 수 있습니다(엔진 변경).

### ✨ 바뀐 것 — 서비스 핀
- **n8n 3.5.6 → 3.8.1**(같은 메이저 — 메이저 보호 대상 아님, 백업 권장 안내만). 3.8 은 기동 때 **비활성 워크플로의 웹훅 등록을 비웁니다**(원본 운영 실측) — 활성 워크플로의 웹훅은 그대로입니다.
- **Ollama 0.40.19 → 0.40.25**(원본 운영에서 교체 전·후 임베딩 코사인 유사도 1.0 확인).

### ✨ 바뀐 것 — Golden 조회의 GitHub 토큰 파일
- `golden check`(웹 «Golden» 탭·원클릭 업데이트의 판정)가 `GITHUB_TOKEN` 환경변수가 없으면 `/etc/<접두어>/golden-auto/github.token` 을 읽어 api.github.com 조회에 `Authorization: Bearer` 를 붙입니다 — 익명 시간당 60회(회원 컨테이너와 같은 IP 공유) 대신 5000회. **root 소유 0600 일 때만** 쓰고, 파일이 없거나 권한이 다르면 지금처럼 익명입니다. 값은 출력하지 않습니다. `golden-auto` 모듈을 켜지 않아도 파일만 두면 됩니다. 조회 한도 초과 안내 문구도 이 파일을 가리킵니다.

### 🐛 고친 것 — 앱 공개 동기화(`app-sync`) 거짓 실패 알림
- 회원 도우미 호출이 시간 초과(40초)하면 그 회원은 **그 주기만 건너뛰고**(기록 남김) 다음 주기(1분 뒤)에 다시 봅니다. 회원 호출 전체는 100초 안에서 끝냅니다(남은 시간이 5초 미만이면 새로 부르지 않음). 전에는 디스크 I/O 포화 때 한 회원의 호출 여러 개가 40초씩 걸려 유닛 `TimeoutStartSec`(120초)에 걸렸고, 서비스 전체가 실패로 끝났습니다(원본 운영 실측, `OnFailure` 를 단 서버에서 거짓 알림). 건너뛴 회원의 공개 상태는 지금처럼 바꾸지 않습니다(읽기 실패와 같은 처리).

### ⚠ 호환 영향
- Golden 1.4.3 새 이미지 빌드와 회원 컨테이너 재생성(`member-update-all`)이 필요합니다.
- n8n·Ollama·Kordoc 컨테이너가 `update` 중 다시 만들어집니다(짧은 끊김).
- uv 0.14 는 마이너 변경입니다 — 회원이 uv 출력·동작에 기대는 스크립트가 있으면 확인하세요.

### ⚠️ 이번 릴리스의 시험 범위
- ✅ 전체 시험 `run-all` 통과 **104** / 실패 0 / 건너뜀 2(1.17.1: 103). 새 시험 `app_sync_slow_member_1180_test.py`(시간 초과 회원 건너뜀·같은 주기 재호출 없음·예산 소진 8항목), `golden_update_all_test.sh` 에 토큰 파일 항목(7번: root 0600 만·환경변수 우선·api.github.com 에만), `kordoc_sync_116_test.sh`·`n8n_major_guard_test.sh` 기대값 갱신. `check-release.sh` 통과.
- ✅ 새 핀의 체크섬·digest·게시 시각은 상류(GitHub 릴리스 체크섬 파일·ghcr 매니페스트·npm·PyPI·Docker Hub)에서 직접 확인했습니다.
- ⬜ **VM 미실시**(새 설치·update 회귀 없음). ⬜ 실제 Golden 1.4.3 이미지 빌드·selftest·canary, Kordoc 4.26.9 이미지 빌드(이 환경에 docker 없음) — 원본 운영에서는 같은 판(Golden 0.6.9, Kordoc 4.26.9)이 동작 중입니다. ⬜ arm64 Golden 빌드(체크섬만 확인).

## 1.17.1 — 2026-12-23 — 회원 SSH 관문 새 설치 기본 켬 · 디스크 기준 정리(VM 실측 반영)

> **업데이트 순서**: `sudo <접두어>-update` 만으로 끝납니다(Golden 1.4.2 그대로 — `member-update-all` 불필요). 기존 서버의 회원 SSH 관문은 **바뀌지 않습니다**(아래).

### 🔒 보안
- **회원 SSH 관문 새 설치 기본 켬**(`MEMBER_SSH_GATE=1`): 1.17.0 VM 실측에서 관문을 켜도 `scp`(sftp·`-O`)·`sftp`·원격 명령·대화형 로그인이 그대로 개발환경 안에서 동작했고, 끄면 원격 명령 때 회원 `~/.bashrc` 가 **호스트에서** 회원 권한으로 실행되고 에이전트 전달이 열렸습니다.
  - **기존 서버**(`site.env` 에 키 없음): 지금 동작(꺼짐)을 유지하고, `update` 끝에 «보안 권장: MEMBER_SSH_GATE=1» 안내를 냅니다. doctor·setup-check 는 꺼져 있으면(키 없음·`0`) 경고 1줄. 켜는 법: `site.env` 에 `MEMBER_SSH_GATE=1` 을 적고 `sudo python3 /opt/devmaru-kit/bin/devmaru-install --config /etc/<접두어>/site.env --yes --only 20`(또는 다음 `update`). 바뀌는 것은 [운영](docs/OPERATIONS.md).
  - 명시한 `MEMBER_SSH_GATE=0` 은 그대로 둡니다(`update` 안내도 나오지 않음, doctor 경고는 남음).
- **정정**: 1.17.0 변경 내역의 «호스트의 `~/.bashrc`·`~/.ssh/rc` 가 ForceCommand 보다 먼저 도는 우회» 중 `~/.ssh/rc` 부분은 실측과 다릅니다 — OpenSSH 10.2 는 `ForceCommand` 가 있으면 `~/.ssh/rc` 를 원래 실행하지 않고, 유닉스 소켓 전달도 관문과 상관없이(`AllowTcpForwarding no`) 거부됩니다. 관문이 실제로 닫는 것은 호스트 `~/.bashrc` 실행과 에이전트 전달입니다.

### ✨ 바뀐 것
- **디스크 권장 80GB 이상**(README·INSTALL): 60GB 는 설치는 되지만 Golden 이 바뀌는 `update` 여유가 부족합니다(VM 실측).
- **사전 점검 `/srv` 여유 30GB 미만**: 새 설치와 Golden 버전이 바뀌는 `update` 는 지금처럼 실패, **Golden 버전이 그대로인 `update` 는 경고만**(재빌드 없음 — `devmaru-fleet` 의 가드와 같은 규칙).

### ⚠️ 이번 릴리스의 시험 범위
- ✅ 전체 시험 `run-all` 통과 **103** / 실패 0 / 건너뜀 2(새 시험 `ssh_gate_default_1171_test.sh` — 관문 기본값 새 설치·update·명시 0, update 안내, doctor 경고, 사전 점검 분기 19항목; `setup_check_test.py` 에 관문 항목 추가), `check-release.sh` 통과.
- ⬜ 1.17.1 자체의 VM 설치·update 는 하지 않았습니다(근거는 1.17.0 VM 실측).

## 1.17.0 — 2026-12-23 — 보안 점검(관리 API·웹 관리 화면 소켓, 컨테이너 pids 한도, 공급망 72시간 숙성) · 회원 SSH 관문(선택) · 회원별 한도 덮어쓰기 · Golden 1.4.2(문서 스킬 4종, Core 22→26)

> **업데이트 순서**: `sudo <접두어>-update` 뒤 **`sudo <접두어>-member-update-all`** 까지 이어 하세요(Golden 1.4.1 → 1.4.2, 회원 컨테이너 재생성 필요). `update` 중 **caddy 가 한 번 재시작**(1~3초 끊김)하고 Kordoc 이미지를 다시 빌드합니다.

### ➕ 추가
- **회원별 한도 덮어쓰기**: `/opt/<접두어>/config/members/<ID>.quota`(한 줄에 `KEY=값`)로 회원마다 전역 한도를 달리 줍니다 — `APP_MAX_APPS`·`APP_DEFAULT_DAYS`·`APP_MAX_DAYS`(`app-sync`), `SITE_MAX_PROJECTS`(`site-sync`), `DB_CONNLIMIT`(`db-policy`·`member-db-setup`, 회원 DB role 의 CONNECTION LIMIT). 파일이 없거나 이름·값이 이상하면 전역 값을 씁니다.
- **회원 SSH 관문(선택, 기본 꺼짐)**: `/etc/<접두어>/site.env` 에 `MEMBER_SSH_GATE=1` 을 적고 `update` 하면 sshd 회원 블록에 `AllowAgentForwarding no`·`AllowStreamLocalForwarding no`·`PermitUserRC no` 가 들어가고, 로그인 셸이 `/bin/bash` 인 회원(관리자 제외)과 새 회원의 로그인 셸이 `<접두어>-ssh-entry` 가 됩니다. 호스트의 `~/.bashrc`·`~/.ssh/rc` 가 ForceCommand 보다 먼저 도는 우회를 닫습니다. **꺼 두면(키 없음·0) sshd 설정 파일과 회원 셸은 1.16.0 과 바이트 단위로 같습니다.**
  - **켜면 안 되는 것**: `ssh -A`(에이전트 전달), 유닉스 소켓 전달(`-L/-R <소켓 경로>`), `~/.ssh/rc`, 호스트 쪽 `~/.bashrc`·`~/.profile`. TCP 포트 전달(`-L/-R <포트>`)은 관문과 상관없이 원래 막혀 있습니다.
  - **켜면 확인할 것**: `scp`·`sftp`·`ssh 회원@서버 '명령'` 은 지금처럼 개발환경 안에서 실행되도록 했고 진입점은 시험으로 확인했지만, 실제 sshd 에서는 확인하지 못했습니다 — 켠 뒤 회원 한 명으로 먼저 확인하세요. 되돌리기는 [운영](docs/OPERATIONS.md) 참고.
- **Golden Core Skill 22 → 26**: anthropics/skills 의 `docx`·`pdf`·`pptx`·`xlsx`(Apache-2.0, 폴더마다 LICENSE.txt, 상류 원문 그대로 — 커밋 `c82f95b` 고정·내용 sha256 검사)와 쓰는 도구(poppler-utils·qpdf·pandoc, 파이썬 pypdf·pdfplumber·pdf2image·openpyxl·defusedxml, npm docx·pptxgenjs). 상류 tarball 은 저장소에 없고 빌드 전에 `fetch-upstream.sh` 가 받습니다. 이미지가 약 270MiB 커집니다(추정, 대부분 pandoc). 고지는 THIRD_PARTY.md.

### 🔒 보안
- **Caddy 관리 API**를 `127.0.0.1:2019`(같은 호스트 누구나) 대신 유닉스 소켓 `/run/caddy/admin.sock` 으로 옮겼습니다(caddy 드롭인 `<접두어>-admin-socket.conf`). 드롭인이 처음 생기거나 바뀔 때만 caddy 를 한 번 restart 합니다. **`localhost:2019` 를 쓰던 스크립트는 깨집니다** — `caddy reload --config /etc/caddy/Caddyfile --address unix//run/caddy/admin.sock`.
- **Caddy 전역 `grace_period 3s`**: 무한 grace 로 restart 하면 caddy.service 의 `TimeoutStopSec`(5s)에 걸려 SIGKILL 되고 `OnFailure` 거짓 실패 알림이 났습니다(운영 서버 실측). 드롭인을 바꾸기 전에 한 번 reload 해 돌고 있는 caddy 도 새 grace 로 멈추게 했습니다.
- **웹 관리 화면(선택 모듈 `admin`)**이 127.0.0.1 TCP 포트 대신 유닉스 소켓 `/run/<접두어>-admin-web/web.sock`(2750 웹계정:caddy)에서만 듣습니다 — 같은 호스트의 다른 계정이 `X-Admin-*` 헤더를 위조해 직접 붙을 길을 닫습니다. 새 설치·업데이트 모두 적용. **포트(`ADMIN_WEB_PORT`)로 직접 붙던 도구는 깨집니다.** doctor·setup-check 가 소켓을 봅니다.
- **회원 컨테이너 `--pids-limit 4096`(기본 켬)**: 포크 폭탄이 호스트 PID 를 고갈시키지 않게(스레드 포함). `dev-container.env` 의 `DEV_PIDS_LIMIT` 로 조정, `0` 이면 한도 없음. 기존 회원은 컨테이너 재생성 때 적용. `SECCOMP_PROFILE=default`(도커 기본 seccomp)는 선택이고 기본은 `unconfined` 그대로입니다(bwrap·Codex·Claude 샌드박스).
- **Golden 공급망**: uv 이미지 digest 고정(`UV_DIGEST`, `golden rc` 가 uv 판을 올릴 때 함께 바꿈), 전이 의존성까지 **게시 72시간이 지난 판만** 받습니다(npm `--before`·uv `--exclude-newer`, `DEPS_MIN_AGE_HOURS=72` 기본). 방금 나온 판으로 직접 빌드하려면 `site.env` 에 `DEPS_MIN_AGE_HOURS=0`(설치·`update`), RC 는 `sudo DEPS_MIN_AGE_HOURS=0 <접두어>-golden rc`.
- **Kordoc `/v1/mcp/call` 상한**: 파일 파트 16개, 요청 합계 크기(기본 = 파일 하나 상한, `KORDOC_MCP_CALL_MAX_TOTAL_MB`), 동시 접수 4(`KORDOC_MCP_CALL_MAX_INFLIGHT`) — 넘으면 413/503. 경로 인자는 `@@ROOT@@/…` 만 받습니다. 이미지 태그 `kordoc:4.25.106-api1.15.0-20261223r1`.
- Obsidian vault(선택 모듈 `obsidian`) 회원 링크 처리 수정(`vault-admin`), doctor·setup-check 점검 항목 추가.

### ✨ 바뀐 것 — Golden 이미지 1.4.1 → 1.4.2
- 위 문서 스킬 4종·공급망 규칙. 도구 핀(Claude Code·Codex·Paseo 등)은 1.4.1 과 같습니다. 회차 검사 `releases/1.4.2.checks`(1.4.1 항목 + 문서 스킬 4종·도구 확인).

### ⚠ 호환 영향
- Golden 1.4.2 새 이미지 빌드(수십 분)와 회원 컨테이너 재생성(`member-update-all`)이 필요합니다. 회원에게 «Agent 세션 다시 시작» 을 안내하세요.
- caddy 1회 restart(1~3초 끊김), `localhost:2019`·웹 관리 화면 TCP 포트에 직접 붙던 도구는 깨짐(위 보안 절).
- 72시간 숙성 때문에, 게시된 지 72시간이 안 된 판으로 핀을 올리면 Golden 빌드가 실패할 수 있습니다(`DEPS_MIN_AGE_HOURS=0` 으로 우회).
- 회원 컨테이너의 프로세스·스레드가 4096개를 넘는 작업(큰 병렬 빌드 등)은 `fork` 실패가 날 수 있습니다(`DEV_PIDS_LIMIT` 로 올림).
- 회원 SSH 관문은 기본 꺼짐이라 켜지 않으면 영향 없음.

### ⚠️ 이번 릴리스의 시험 범위
- ✅ 전체 시험 `run-all` 통과 **102** / 실패 0 / 건너뜀 2(1.16.0: 97 — 새 시험 5개: `sec_1223_boundary_test.sh`(관문 켬·끔, pids 0, grace_period 포함 20)·`member_quota_test.py`·`golden_coredocs_test.sh`·`kordoc_mcp_call_guard_test.sh`·`vault_c1_link_test.sh`), `check-release.sh`(비밀 패턴·내부 식별자·두 접두어 렌더링) 통과. 문서 스킬 상류(커밋 `c82f95b`)의 폴더별 LICENSE.txt 가 Apache-2.0 이고 내용 sha256 이 Dockerfile 값과 같음을 확인.
- ❌ **확인 못 한 것**: 새 설치·업데이트 VM 회귀(관문 켬/끔, 소켓 전환, caddy restart·grace) · 실제 sshd 에서 관문(`sshd -t`, `~/.bashrc` 우회가 닫히는지, scp·sftp·원격 명령) · **실제 Golden 1.4.2 이미지 빌드**(72시간 숙성·문서 스킬 포함)·selftest·canary · seccomp=default 에서 bwrap · 소켓 전환 뒤 실제 브라우저·Caddy 경유 동작 · Kordoc 이미지 실제 빌드(이 환경에 docker 없음).

---

## 1.16.0 — 2026-12-20 — Kordoc 4.25.106 / API 1.15.0 · 관리형 MCP 0.6.0(공식 kordoc-mcp 와 같은 응답) · Golden 1.4.1 · Golden 자동 업데이트(선택 모듈) · 용어 통일

> 1.15.1 은 따로 내지 않고 이 버전에 합쳤습니다(용어 통일·윤문·릴리스 절차 강화).
>
> **업데이트 순서**: `sudo <접두어>-update` 뒤 **`sudo <접두어>-member-update-all`** 까지 이어 하세요(Golden 1.4.0 → 1.4.1, 회원 컨테이너 재생성 필요). `update` 는 Kordoc 이미지 재빌드·재시작(40 단계 `compose up -d --build`)과 Golden 새 이미지 빌드(60 단계, 수십 분·인터넷 필요)를 함께 합니다. **회원에게는 «Agent 세션을 다시 시작하세요»** 라고 안내하세요(열려 있던 세션은 옛 Kordoc 도구 목록을 들고 있습니다).

### ✨ 바뀐 것 — Kordoc 서비스 4.25.73 / API 1.14.0 → 4.25.106 / API 1.15.0
- 이미지 태그 `kordoc:4.25.106-api1.15.0-20261219r1`. 빌드 입력(`Dockerfile`·`package.json`·`package-lock.json`·`src/server.mjs`·`inspect-kordoc.mjs`)은 원본 운영에서 2026-12-19 교체에 쓴 것과 같습니다(운영 이미지 안 파일과 sha256 대조 — 차이는 접두어·브랜드 치환과 내부 환경 이름이 든 주석 한 줄뿐). 의존성 lock 은 `kordoc` 한 항목만 바뀝니다. Dockerfile 은 그대로입니다.
- kordoc 4.25.74~4.25.106(33개 릴리스): 악성 입력 대비 보안·자원 수정(HWP 저장 worker, PDF·PPTX·DOCX·XLS 의 압축 폭탄·제곱 비용 등), `.ppt` 읽기, 가리기 `keep`, 양식 명단 일괄 채우기, 쪽 번호 계산 개선 등. **기본 출력이 바뀌는 수정이 많습니다**(쪽 번호·PDF 줄·표·XLSX 숫자 표기) — 같은 문서를 다시 변환하면 결과가 이전과 다를 수 있습니다.
- **API 1.15.0**: 새 경로 `/v1/mcp/call` 하나를 더했습니다(공식 kordoc-mcp 도구 23개 가운데 하나를 격리된 작업 폴더·오프라인으로 실행하고 결과를 그대로 돌려줌, `/health` 지원 기능 `mcp.call`). **기존 REST 경로의 요청·응답 형식은 그대로**입니다(엔진 차이로 내용은 달라질 수 있음).

### ✨ 바뀐 것 — 관리형 MCP(`managed-mcp/kordoc`) 0.5.0 → 0.6.0
- 원본 운영본 그대로(운영 `server.mjs` 와 sha256 대조, 접두어·브랜드 치환만 다름). 공식 도구 23개를 중앙 래퍼 `/v1/mcp/call` 로 돌려 **도구 정의·안내(instructions)·응답 글이 공식 kordoc-mcp 와 같습니다**. `health`·`validate_hwpx` 는 종전처럼 헬퍼(`kordoc-api`)를 씁니다(도구 25개, 이름 그대로).
- 설치 렌더러가 래퍼↔MCP 사이의 경로 표식 `@@ROOT@@` 를 치환하지 않게 했습니다(`lib/devmaru_render.py` 의 `KEEP` — 이 표식이 설치 토큰으로 오인되면 배포 단계 20 이 «미해결 토큰» 으로 멈춥니다).

### ✨ 바뀐 것 — Golden 이미지 1.4.0 → 1.4.1(원본 운영 Golden 0.6.8 핀 동기화)
| 도구 | 1.4.0 | 1.4.1 |
|---|---|---|
| Claude Code | 2.1.346 | 2.1.351 |
| Codex | 0.177.4 | 0.178.0 |
| Paseo | 0.21.3 | 0.21.5 |
| Antigravity(`agy`) | 1.5.30 | 1.5.32 |
| uv | 0.13.15 | 0.13.17 |

- Claude Code·Codex·Paseo 는 npm 버전, uv 는 이미지 태그 핀이고(빌드가 설치 버전을 검사), Antigravity 의 x86_64 sha256·URL 은 원본 운영 Dockerfile 값 그대로이며 GitHub 릴리스 digest 와 같은지 다시 확인했습니다. Antigravity arm64 값은 같은 릴리스의 digest(`agy_cli_linux_arm64.tar.gz`)입니다. 원본 운영에서 보류한 항목(agent-browser·glab·gh 새 버전)은 킷도 올리지 않았습니다. Core 스킬 목록·개수는 바뀌지 않았습니다.
- 평가한 Paseo(`releases/mins.conf.seed` 의 `PASEO_EVALUATED`)를 0.21.5 로 올렸습니다(원본 운영에서 2026-12-17 평가 통과). **설치 단계 60 은 기존 서버의 `releases/mins.conf` 에서 `PASEO_EVALUATED` 가 seed 보다 낮을 때만 그 한 줄을 seed 값으로 올립니다**(운영자가 더 높게 고친 값·다른 줄은 그대로). 이렇게 하지 않으면 회차 검사(`releases/1.4.1.checks`)의 «Paseo = 평가한 버전» 이 기존 서버에서 실패합니다.
- 회차 검사 `releases/1.4.1.checks`(항목은 1.4.0 과 같음).
- Core 스킬 `kordoc` 의 `references/parse-options.md` 정정: `--ocr-lines` 는 헬퍼(`kordoc-api`) 전용이고 MCP 도구에는 `ocr_lines` 가 없습니다(옛 표기 «MCP: parse_document only, ocr_lines …» 를 고침).

### ➕ 추가 — 선택 모듈 `golden-auto`(Golden 자동 업데이트, 기본 꺼짐)
- **Golden 자동 업데이트(선택 모듈 `golden-auto`, 기본 꺼짐)**: 매주 일요일 01:10 무인 흐름(후보 계산 → RC·승격 → 회원 갱신 → 점검 → 옛 이미지 정리), 하드 스톱 04:25. 게시 72시간 지난 AUTO 패치·마이너만 채택(★major·손 핀·평가 전 Paseo 는 건너뜀), RC·selftest·canary·승격 FAIL 은 회차 중단. 작업 중인 회원은 다시 만들지 않고 매일 03:10 재시도(7일 넘으면 주의). 알림은 `apps/config.json` 웹훅 + `golden-auto.conf` 의 메일(없으면 로그만), 월요일 하트비트. 사이트별 조건은 `guards.d`(GA_PHASE=start|rc|members)·`veto.d`. 설명: [docs/GOLDEN-AUTO.md](docs/GOLDEN-AUTO.md).
  - **모듈을 켜도 자동 실행 타이머(주간·매일·하트비트)는 관리자가 직접 켭니다**(`systemctl enable --now <접두어>-golden-auto.timer <접두어>-golden-auto-members.timer <접두어>-golden-auto-heartbeat.timer`). 설치 단계 61 은 설정·폴더와 «작업 중 판정 표본» 타이머(`<접두어>-member-busy-sample.timer`, 5분마다)만 켭니다. 모듈을 끄고 설치기를 다시 돌리면 타이머 4개를 끕니다(설정·상태는 남김). `golden` 모듈이 필요합니다.
  - 메모리 기준(`MEM_START_GIB`·`MEM_ABORT_GIB`)은 기본 0(보지 않음)입니다.
  - 새 도구 `<접두어>-golden-auto`(run·members·heartbeat·status·onfailure) · `<접두어>-member-busy`(check·sample), 유닛 9개, 설치 단계 `61-golden-auto.sh`.
  - `golden update-all --pin-file · --no-members`, `member-update-all --skip-busy --deadline`, `notify-mail notice --subject` 추가(옵션을 주지 않으면 예전과 같음).

### 🎨 용어 통일·윤문(동작 변경 없음)
- **용어 통일·윤문(동작 변경 없음)**: 새 용어 사전 [`docs/TERMS.md`](docs/TERMS.md)(개념마다 표준어 하나, 쓰지 않는 말, 상태 칩 표, 문장 규칙)을 웹 관리 화면·명령 출력·설치 화면·문서에 적용했습니다.
  - 바뀐 말: 사이트·앱·공용 «공개 끄기/공용 끄기» → **공개 중단**, «일시정지/일시 정지» → **정지**, vault «비우기» → **영구 삭제**, 회원 삭제의 «7일 보관·보관 기한» → **유예 기간**, 회원 DB 의 «보관» → **잠금**(잠금 표시), 비밀·암호문의 «보관» → **저장**(«서버에 저장됨»), «롤백»(설명 문장) → **되돌리기**, «멤버» → **회원**, «운영자»(사람) → **관리자**, 확인 칸 라벨 → «확인 입력: «값»»(틀리면 «확인 입력이 맞지 않습니다(입력할 값: «…»)»), «점검 새로고침» → «점검 다시 실행», «브라우저를 닫아도 계속 돕니다» → «…계속 진행됩니다», 한다체로 끝나던 명령 메시지 → 합쇼체.
  - 새 시험 `tests/terms_lint_test.py`: TERMS.md 의 «금지 표현» 블록을 읽어 화면·명령 출력·설치 화면·문서에 다시 들어오면 실패합니다(주석·docstring·CHANGELOG·회원용 포털·Golden 안 문서 제외, 바꾸면 안 되는 출력 줄은 허용 목록).
  - **바꾸지 않은 것**: 명령 이름·옵션(`rollback` 등), JSON 키, 종료 코드, 확인 입력 값(«서버 전체 제한»·«회원 갱신»·«보관 줄이기»·ID), 다른 도구가 찾는 출력 줄(방화벽 «롤백 대기 중/롤백 타이머 없음», service-update «롤백 완료/롤백 후에도 올라오지 않음/롤백합니다», member-db-setup «보관 중인 role»·«멤버는 컨테이너에서»), 웹 오류 코드와 짝인 문구, 생성되는 설정 파일 주석 일부, 도구 머리 주석을 그대로 보여 주는 도움말, 회원용 포털 안내(`tree/portal`)·Golden 이미지 안 문서(`tree/golden`).
  - README 화면 2장(`admin-overview.png`·`admin-delete-vault.png`)을 가짜 데이터로 다시 찍었습니다(배지 «정지», «유예 기간», «확인 입력: «dave»»).
  - 시험 문구 단언 변경(구조 단언 — form action·필드 이름·csrf·step-up·종료 코드 — 은 그대로): admin_golden·admin_service_update·admin_geo_server_web·admin_vault_delete·admin_lifecycle·admin_member_ops·admin_status_publish_db·admin_ssh_port.

### 🛠 릴리스 도구
- 공개 스크립트(`publish-github.sh`·`dev/publish-github.sh`): 푸시 전에 트리 완전성과 CI 와 같은 점검(check-release·run-all --fast·bash-n·pyast)을 돌려 실패하면 푸시하지 않고, 푸시 뒤에는 CI 결과를 기다려 실패를 알립니다(`--skip-tree-test`·`--no-ci-wait`). 절차는 `docs/RELEASING.md` 3-1.

### ⚠ 호환 영향
- **Kordoc MCP 도구의 응답 형식이 바뀝니다(관리형 MCP 0.6.0).** 응답이 JSON(`{success, markdown, blocks, …}`)에서 공식 kordoc-mcp 의 한국어 글(`[포맷: … | 페이지: N]` + 문서 구조·경고 + 본문)로 바뀝니다. 응답마다 **200,000자 상한**이 있고 넘으면 절단 안내와 함께 `char_offset` 등으로 **이어 받기**를 합니다(0.5.0 은 상한이 없어 큰 문서가 통째로 대화에 들어갔습니다). 공식에 없던 확장 인자 13종(`ocr_lines`·`images`·`password_file`·`pages`·`image_format` 등)은 MCP 에서 사라졌습니다 — 필요하면 헬퍼 `kordoc-api` 를 쓰세요(헬퍼·REST 는 그대로). `parse_pages` 의 `ocr: "force"` 는 거절됩니다. 새 인자(`char_offset`·`chunk_offset`·`reflow_pages`·`row_pages`·`keep`·`rows_file` 등)를 쓸 수 있습니다.
- **회원 안내: Agent 세션 다시 시작.** 이미 열린 세션은 옛 도구 목록을 들고 있어, 세션(또는 MCP)을 다시 띄워야 새 도구 정의가 보입니다.
- **업데이트 중 잠깐 Kordoc MCP 공식 도구가 실패할 수 있습니다.** MCP 0.6.0 은 배포 단계(20)에서 놓이고 API 1.15.0 은 서비스 단계(40)의 재빌드가 끝나야 뜨므로, 그 사이(이미지 빌드 시간)에는 공식 도구가 HTTP 404 로 실패합니다. 업데이트가 끝나면 풀립니다. 40 단계가 실패하면 MCP 만 새 판이 되어 공식 도구가 계속 실패하니, 단계 40 을 고친 뒤 다시 실행하세요.
- **Kordoc 변환 결과가 이전과 다를 수 있습니다**(쪽 번호·PDF 줄·표·XLSX 숫자 표기 — 위 엔진 변경). 결과를 저장해 비교하는 쪽은 확인하세요.
- **회원 DB 알림 제목(표시 문구)**: `db-policy` 의 회원 DB 알림 제목 5개가 바뀌었습니다 — `[멤버 DB 보관 시작]` → `[회원 DB 잠금]`, `[멤버 DB 삭제]`·`[멤버 DB 삭제 임박]`·`[멤버 DB 정리 실패]`·`[멤버 DB 덤프 삭제]` → `[회원 DB …]`(«멤버» → «회원»). 이 제목으로 메일·채팅 필터를 거는 곳은 새 제목으로 고치세요. 앱 알림(`app-sync`)은 제목 그대로이고 본문의 «멤버» 만 «회원» 으로 바뀌었습니다. 그 밖의 알림 제목·기계가 읽는 출력은 바뀌지 않았습니다.
- Golden 1.4.1 새 이미지 빌드(수십 분)와 회원 컨테이너 재생성(`member-update-all`)이 필요합니다. `golden` 모듈을 뺀 설치는 해당 없음.
- **`golden-auto` 모듈을 켜면** `member-update-all`(웹·CLI 원클릭 `golden update-all` 포함, 수동 실행도)의 «작업 중» 판정이 tmux 대신 `<접두어>-member-busy`(최근 15분 CPU·새 에이전트 프로세스)로 바뀝니다 — 도구 없음·오류·상태 모름은 «작업 중» 으로 보고 다시 만들지 않습니다. 회원 갱신 표의 머리 글자가 `BUSY` 입니다. 표본 타이머가 꺼지면 모든 회원이 «작업 중» 으로 보여 갱신이 미뤄집니다. 모듈을 켜지 않은 서버는 예전과 같습니다(tmux 판정·멈춘 컨테이너 재생성).

### ⚠️ 이번 릴리스의 시험 범위
- ✅ 전체 시험 `run-all` 통과 **97** / 실패 0 / 건너뜀 2(1.15.0: 91 — 새 시험 6개), `check-release.sh` 통과, `ci-lint` bash-n 292·pyast 104 오류 0. 새 시험: `kordoc_sync_116_test.sh`(13 — 버전 표기 일치·렌더가 `@@ROOT@@` 를 남김·두 server.mjs `node --check`, 렌더러 수정 전 사본으로는 4개 실패) · `golden_mins_raise_test.sh`(8 — 단계 60 수정 전 사본으로는 5개 실패) · `golden_auto_test.py`(127) · `golden_auto_kit_test.sh`(40) · `terms_lint_test.py`.
- ✅ Kordoc 래퍼 1.15.0 + thin MCP 0.6.0 로컬 시험(킷 트리를 접두어 `devmaru` 로 렌더한 파일로, 실제 래퍼를 띄우고 kordoc 4.25.106 공식 MCP 와 23개 도구 골든 대조·200,000자 절단·이어 받기 포함) **119 / 0**.
- ✅ 원본 운영과 대조(읽기 전용): 운영 Kordoc 이미지 안 `src/server.mjs`·`package.json`·`package-lock.json` 과 킷 빌드 입력의 원본이 sha256 같음, 운영 thin MCP `server.mjs` sha256 같음, 운영 Golden Dockerfile 0.6.7→0.6.8 차이가 위 5개 ARG(Antigravity URL·sha256 포함)뿐임을 확인
- ❌ **확인 못 한 것**: `golden-auto` 의 **새 설치 VM 시험·실서버 시험**(타이머 실제 발화·실제 RC·승격·회원 갱신) · 유휴 회원의 Paseo 세션 복구 시험 · systemd 유닛 `systemd-analyze verify` · **새 설치·업데이트 VM 회귀(LXD 시험 VM 없음)** · **Kordoc 4.25.106 이미지 빌드**(이 환경에 docker 없음, 원본 운영 서버 자원 보호로 빌드하지 않음 — 원본 운영에서는 같은 빌드 입력으로 2026-12-19 교체·A/B 를 마쳤습니다) · **Golden 1.4.1 빌드·selftest·canary**(원본 운영 0.6.8 은 같은 핀으로 원클릭 승격까지 끝남) · arm64(Antigravity arm64 는 digest 만 대조) · 업데이트 중 MCP 404 구간의 실측 · 실제 브라우저에서의 웹 관리 화면 JavaScript 동작(용어 변경분) · ShellCheck(이 환경에 없음).

---

## 1.15.0 — 2026-12-18 — 웹 관리 메뉴 재구성·단추 위험 등급 · 회원 삭제 때 vault 함께 영구 삭제

### ➕ 추가
- **회원 최종 삭제 + vault 함께 영구 삭제**(선택 모듈 `obsidian`): 웹 관리 화면의 최종 삭제 폼에, 그 회원의 vault 가 레지스트리에 있을 때만 «vault 도 함께 영구 삭제» 체크가 보입니다(기본 체크). 체크하면 같은 작업(job)에서 회원 삭제(`member-lifecycle final-delete`)가 rc 0 으로 끝난 **뒤** `<접두어>-vault-admin purge <ID> --yes` 를 이어서 실행합니다.
  - 위조 값(`vault` 가 `1` 이 아닌 값)은 인증 코드를 쓰기 전에 400 으로 거부, vault 도구·레지스트리를 믿을 수 없으면(있는데 못 읽음·쓰기 가능 등) 코드를 쓰기 전에 «vault 도구를 확인할 수 없어 vault 함께 삭제를 진행할 수 없습니다. 체크를 해제하면 보관으로 남기고 삭제할 수 있습니다» 로 거부합니다.
  - 회원 삭제가 실패하면 purge 는 시도하지 않습니다. purge 가 실패해도(rc 1·2·75·시간 초과) 회원 삭제는 끝난 것으로 두고 «회원 삭제는 끝났습니다. vault 는 보관(retired) 상태로 남았습니다» + 종료 코드별 고정 사유 + 서버에서 이어갈 명령(`purge <ID> --plan` → `--yes`)을 보여 줍니다(도구 출력은 화면에 싣지 않음).
  - 감사 기록: `job_start` 의 `purge_vault=1|0`, `job_purge`(결과·종료 코드). `member.lifecycle` 응답에 `vaults`(레지스트리의 ID 목록)가 추가됩니다. 자동 삭제(`ADMIN_AUTO_DELETE`)·셸 `final-delete` 는 전과 같이 vault 를 보관으로 둡니다.
  - 도우미 옵션 `--vault-admin`·`--vault-registry`(기본 `/usr/local/sbin/<접두어>-vault-admin`·`/opt/<접두어>/config/vaults.json`).

### 🎨 바뀜 — 웹 관리 화면(모양·메뉴만, 동작·주소·권한 변경 없음)
- **메뉴 5그룹**: 개요 · 회원(목록·등록) · 공개 · 서버(Golden·서비스·디스크 정리·시스템 설정) · 접근·기록(접속 지역·관리 기록). 위 줄 그룹, 아래 줄 탭. 로그아웃·라이트/다크·«재확인»(작은 링크)은 휴대폰에서도 항상 보입니다. 건너뛰기 링크·`main#main`·`nav` 이름 추가. **모든 주소는 그대로**(북마크 유지).
- **로그인 뒤·`/` 의 첫 화면이 «개요(상태)»** 로 바뀌었습니다(전에는 회원 목록). 상태 화면 맨 아래 «최근 관리자 활동» 은 `#audit` 앵커로 «관리 기록» 탭이 가리킵니다(별도 화면 없음).
- **단추 역할**: 기본(primary)·보조(`secondary`, 예전 `ghost`·`outline` 은 같은 모양의 별칭)·조용한(`quiet`, JavaScript 가 있으면 확인 상자마다 «취소»)·위험(`destructive`, L3·L4 만). **Golden 원클릭 업데이트는 빨간 단추 + 경고 상자**(도우미 계약 그대로), 디스크 정리는 이미지·canary·빌드 캐시가 보조 단추, 백업·아카이브만 빨강, 회원 최종 삭제 폼은 L4 표시(`.l4`).
- **확인 입력 칸**: 정답을 placeholder 로 보여 주지 않고 라벨에 대상을 표시(«확인: «ID» 를 그대로 입력»).
- **상태 칩 어휘**: `CURRENT`→«최신», `OLD`→«갱신 필요», `READY/BLOCKED/REVIEW`→«준비됨/막힘/확인 필요», 정비 락 `idle/busy`→«없음/진행 중», 컨테이너 `running`→«실행 중»·없음→«컨테이너 없음»·멈춤 — 영어 원값은 `title` 에 남깁니다.
- **접근성·대비**: 입력 칸·보조 단추 테두리 3:1, 경고 글자 4.5:1, 다크 빨강 단추 글자 4.5:1(텍스트용 빨강 `--destructive-fg` 분리), `role="alert"` 는 오류 결과에만(정적 경고 제거). CSS 는 글자 크기 6단계·간격 토큰·다크 변수 한 벌 원본으로 정리.
- 아직 안 한 것(1.15.x 예정): **문구 통일**(삭제·중단·되돌리기·갱신 용어 사전 전체 적용), **작업(job) 결과·오류 화면 위치 통일**.

### ⚠ 호환 영향
- 화면 동작·경로·권한·보안 헤더 변경 없음. 바뀐 것은 메뉴 배치·첫 화면·표시 문구(칩)·단추 색입니다. 모듈 `obsidian` 을 켜지 않은 서버에는 vault 체크가 나타나지 않습니다.
- 시험 문구·메뉴 단언 변경: admin_web·admin_status_publish_db·admin_disk·admin_geo_web·admin_golden·admin_lifecycle(감사 `purge_vault`).

### ⚠️ 이번 릴리스의 시험 범위
- ✅ 전체 시험 `run-all` 통과 **91** / 실패 0 / 건너뜀 2(1.14.0: 90/0/2 — 새 시험 `admin_vault_delete_test.py` 44항목), `check-release.sh` 통과. vault 함께 삭제는 가짜 도구·가짜 레지스트리로 실제 도우미·웹 프로세스에 확인: 위조 값 거부(코드 미소비)·도구/레지스트리 미신뢰 거부·정상 순서(삭제 → purge)·purge rc 1/2/75/기타 실패 화면·삭제 실패 시 purge 0·감사 `purge_vault`.
- ✅ 시험용 VM(LXD, 새 Ubuntu 26.04): **공개 v1.14.0 → 1.15.0 업데이트**(모듈 `admin` 꺼짐 — 웹 관리 유닛·서비스 없음) · 모듈 켠 뒤 로그인 화면 200(건너뛰기 링크·`main#main`·CSP 그대로)·`/` → `/status` 이동·로그인 전 화면은 로그인으로·`admin.css`(다크 변수 치환 완료)·`admin.js` 200·도우미·웹 서비스 active. 가짜 데이터 화면을 Playwright 로 1280·390(다크) 캡처해 메뉴 넘침 없음·로그아웃 보임 확인.
- ❌ 확인 못 한 것: **실제 설치본에서 로그인한 뒤의 화면**(TOTP 등록 없이 확인 — 로그인 후 화면은 가짜 도우미 시험만) · 실제 `obsidian` 모듈이 켜진 서버에서 purge 까지의 종단(가짜 `vault-admin` 으로만) · 실제 스크린 리더·실제 브라우저 대비 측정(대비는 색 값으로 계산) · arm64 · 문서의 화면 모음 중 geo-server·setup-check·admin-progress-dark 는 이전 화면 그대로(새 헤더 아님).

---

## 1.14.0 — 2026-12-18 — Obsidian 노트 동기화(선택 모듈 `obsidian`) · 웹 관리·설치 화면 디자인 정리

### ➕ 추가 — 선택 모듈 `obsidian`
- **선택 모듈 `obsidian`**(기본 꺼짐, 회원별 옵트인): 폰·PC 의 Obsidian(Self-hosted LiveSync)과 회원 `~/vault` 폴더를 CouchDB 로 실시간 동기화하고 회원의 AI 가 그 폴더를 읽고 씁니다. 호스트 `vault.<도메인>`, E2EE·NFC 기본. 설명: [docs/OBSIDIAN.md](docs/OBSIDIAN.md).
- 도구: `<접두어>-member-vault-setup` · `-vault-admin`(status·enable·disable·conflicts·rotate·rotate-credentials·retire·**purge**·**pass-show**·**pass-clear**) · `-vault-deliver`(터미널·웹훅) · `-vault-couchdb-init` · `-vault-setup-uri` · `-vault-compact`(타이머는 켜지 않음) · `-member-recreate-one`(회원 1명의 개발환경만 재생성).
- 설치 단계 `59-obsidian.sh`: 켜면 `vault-couchdb` 기동·init·H3 자체 점검. 끄면 **정지만**(데이터 보존). 켠 적 없는 서버에서는 아무것도 하지 않음.
- `doctor`(모듈이 켜져 있을 때만)·DR 백업(CouchDB 중지 복사 + 회원 비밀)·`member-remove`(retire)·`member-suspend`(데몬 정지·재개) 훅, 예약 회원 ID `vault`·`obsidian`·`md`.
- **안내 페이지 `/open`**: `https://vault.<도메인>/open#<Setup URI>` 정적 페이지(URI 는 `#조각`이라 서버·로그에 가지 않음, 엄격한 CSP). 모듈을 켜면 페이지는 생기고, `vault-deliver.env` 의 `VAULT_OPEN_PAGE=1`(기본 0)일 때만 `vault-deliver` 웹훅 본문에 `open_url` 이 추가됩니다.
- **URI 암호문 임시 보관**: 발급·`vault-deliver` 성공 뒤 URI 만료까지 `uri-pass.keep`(root 0600)에 보관, `vault-admin pass-show <ID> --passphrase-fd N`(fd 로만 출력)·`pass-clear`. `status` 는 `pass_saved_until` 만 표시. 만료분은 아무 vault-admin 호출·compaction 때 삭제, DR 백업에서는 제외.
- **`vault-admin purge <ID> [--plan] --yes`**: 보관(retired)된 vault 를 DB→사용자→폴더→비밀→레지스트리 순으로 영구 삭제해 같은 ID 를 다시 쓸 수 있게 합니다(보관 상태·계정 없음·데몬 없음·경로 안전을 확인, rc 0/1/2/75, 백업은 건드리지 않음).

### 🎨 화면 — 웹 관리·설치 화면
- **웹 관리 화면**: 탭 아이콘(파비콘, 인라인 SVG)·`theme-color`(라이트/다크)·제목 «화면명 · <브랜드> 관리», 현재 메뉴 `aria-current`(JavaScript 없이도 표시)·키보드 포커스 표시·좁은 화면에서 메뉴 가로 스크롤.
- 공통 스타일 정리(기존 색 변수만 사용): 단추 h-9/h-8·입력 h-9·경고 상자 왼쪽 강조·빈 상태 표시, 700px 이하에서 표가 카드로 바뀜(긴 기록 표 15행 초과는 가로 스크롤 유지).
- **웹 공개 › 앱**: 표 → 행 목록. 행마다 «관리 ▾» 패널(운영 지정/해제, 위험 패널 «공개 중단»), 중단된 앱은 «중단 해제» 단추. 보내는 폼·검사는 이전과 같습니다.
- **설치 마법사**(`--web`): 탭 아이콘·`theme-color` 추가(나머지 화면 그대로).

### ⚠ 호환 영향
- 모듈을 켜지 않은 서버는 업데이트해도 obsidian 쪽 변화가 없습니다(도구·훅 파일 추가만 — 회원 컨테이너 재생성·Golden 재빌드·폴더·컨테이너·Caddy 조각·타이머 없음). 회원 컨테이너의 `~/vault` 마운트는 **그 회원의 폴더가 있을 때** 컨테이너를 다음에 만들 때만 적용됩니다.
- **DR 백업에 E2EE 암호문이 DB 와 같이 들어갑니다**(DR 하나로 노트를 복호할 수 있음 — 신뢰 경계는 DR 저장소 암호). 단 URI 암호문 임시 보관 파일은 제외됩니다. 자세히는 [docs/OBSIDIAN.md](docs/OBSIDIAN.md).
- 화면: 동작·경로·권한·보안 헤더 변경 없음(CSP 는 이미 `img-src 'self' data:`). 포털·운영 안내 페이지는 이미 같은 아이콘·메타가 있어 변경 없음.
- 확인 못 함: arm64, 폰·PC 에서 Obsidian 앱의 실제 동기화, 실제 DR 복원, 고객 환경 같은 설치에서의 n8n·SMTP 발송(이 킷에는 메일 워크플로가 없음), 실제 브라우저에서의 웹 관리 화면(가짜 도우미로 만든 화면과 Playwright 캡처만).

### ⚠️ 이번 릴리스의 시험 범위
- ✅ 시험용 VM(LXD)에서 확인: 공개 1.13.0 → 1.14.0 업데이트(모듈 꺼짐 — 흔적 0) · 모듈 켜기 · 실제 Caddy 에서 `/open` · URI 암호문 보관(pass keep) · rotate · purge 후 재발급 · 끄기/다시 켜기. docker 시험(couchdb·security·setup-uri·member-setup·sync·restore). 전체 시험 `run-all` 통과 90 / 실패 0 / 건너뜀 2, `check-release.sh` 통과.
- ✅ 운영 서버(참조 설치)와 실제 폰에서 확인: `open_url` 메일 버튼 표시(n8n Code 노드에서 정규식으로 검사) · 폰 브라우저에서 `/open` 열림 · «URI 복사»·«Obsidian 에서 열기»(`obsidian://`) 동작 · 실제 LiveSync Setup URI 의 문자 집합이 `/open` 의 검증 정규식을 통과함.
- ❌ 확인 못 한 것: 폰·PC 에서 URI 를 가져온 뒤 Obsidian 앱의 실제 동기화 · Gmail iOS 앱의 전체 선택(앱이 `user-select` 를 무시함 — `/open` 페이지가 그 대응) · 전체 `dr-backup-create` 와 DR 복원 · arm64 · 로그인 화면 밖의 웹 관리 화면(실제 브라우저) · VM 에서의 정비 락(rc 75) · 고객 환경 같은 새 설치에서의 실제 SMTP·n8n 발송 · vault 모듈 롤백 순서(이번에 문서화: 먼저 모듈을 끄고 되돌리기).

---

## 1.13.0 — 2026-12-16 — 스스로 유지되는 킷(개발 도구·문서·CI) · Golden 1.4.0

### 🏗 구조: 설치 트리 동결 — 공개 저장소만으로 유지 가능
- 설치 트리(`kit/tree`)를 **정본으로 동결**했습니다. 운영 서버에서 파생하던 옛 렌더 파이프라인(export-kit·패치 283항목·스냅샷)은 은퇴했고, 운영 서버의 변경은 «차이 확인 → `kit/tree` 수정 → 시험 → CHANGELOG» 로 반영합니다(docs/DEVELOPING.md).
- 릴리스 tarball 의 설치 레이아웃(`VERSION`·`install.sh`·`CHANGELOG.md`·`tree/…`)은 **그대로**이며, 동결 직후 tarball 의 `tree/` 는 1.12.2 와 내용이 같았습니다(이번 릴리스의 변경은 아래 항목뿐).
- tarball 에 담는 파일 목록을 `kit/FILES.list` 한 곳으로 합쳤습니다. git 이 보존하지 못하는 파일 권한은 `kit/PERMS.list` 로 관리하고 `check-release` 가 검사합니다.


### ⚠ 호환 영향
- **Golden 이미지 번호 1.3.2 → 1.4.0.** `sudo <접두어>-update` 는 설치 단계 60 에서 새 번호의 이미지(`<접두어>-dev:1.4.0`)가 없으므로 **새로 빌드합니다(수십 분·인터넷 필요)**. 빌드가 끝나면 포인터(`GOLDEN_IMAGE`)가 이전 킷 이미지를 가리킬 때만 1.4.0 으로 옮기고, 운영자가 `promote` 로 더 높은 버전을 올렸으면 그대로 둡니다(기존 동작). **회원 컨테이너는 `sudo <접두어>-member-update-all`(또는 `golden update-all`) 전까지 이전 이미지 그대로**입니다. 설치 때 `golden` 모듈을 빼면 빌드하지 않습니다.
- **Vercel CLI(`vercel`)를 Golden 에서 뺐습니다.** 기본 스킬·에이전트 지침·안내·관리 도구 어디에서도 쓰지 않아서입니다(원본 운영 Golden 0.6.7 과 같은 결정). 새 이미지로 갱신된 회원이 계속 쓰려면 개인 설치: 한 번만 `npx vercel@latest <명령>`, 계속 쓸 때 `npm i -g vercel`(홈 `~/.local` 에 설치 — 이미지가 바뀌어도 남음). 홈의 Vercel 설정·로그인 정보는 이미지 교체로 지워지지 않습니다.

### 🧪 Golden 1.4.0 (원본 운영 Golden 0.6.7 핀 동기화)
- 핀: uv 0.13.15 · pnpm 12.29.0 · glab 1.139.0 · gh 2.107.0 · XlsxWriter 3.3.6 · Playwright 1.66.0 · Claude Code 2.1.346 · Codex 0.177.4 · Paseo 0.21.3 · Antigravity 1.5.30 · ponytail 5.4.0(`4b36f09`, 스킬 본문 sha256 그대로) · superpowers 7.1.0(`522986d`). SHA256·URL·commit 은 운영 Dockerfile 값 그대로, arm64 값(gh·glab·Antigravity)은 각 상류의 공개 체크섬(gh·glab checksums.txt, GitHub 릴리스 digest)과 대조한 값입니다.
- 회차 검사 `releases/1.4.0.checks`: 1.3.2 항목 + Vercel 없음(Dockerfile·이미지·회원 준비 스크립트·Golden 도구·mins.conf) · ponytail commit = ARG · 최소 버전·평가한 Paseo.
- `releases/mins.conf`(새): 사람이 적는 «평가한 값»(최소 버전 `MIN_*`·평가한 Paseo `PASEO_EVALUATED`). 설치 단계 60 이 없을 때만 `mins.conf.seed` 에서 만들고 업데이트는 덮어쓰지 않습니다.
- `<접두어>-golden changes <버전> [--plan]`(새): `rc` 가 남긴 `Dockerfile.pre-<버전>` 과의 ARG 차이로 `releases/<버전>.changes` 를 자동 작성(있으면 그대로, ARG 밖 변경이면 종료 2 — 사람이 작성).

### 🔁 Golden 원클릭(`update-all`)·`rc`
- `rc` 자동 채택에 PyPI 4종(python-pptx · lxml · Pillow · XlsxWriter)을 더했고 Vercel 을 뺐습니다.
- `update-all`: 손으로 vendoring 할 항목(AUTO 밖 새 버전)이 있어도 멈추지 않고 **현재 핀을 유지한 채 «보류됨» 으로 남기고 진행**합니다(출력 · 자동 작성 변경 내용 파일 끝 «보류(…)» 한 줄). 종전 동작은 `--strict-manual`.
- `update-all` **Paseo 평가 관문**: 업스트림 Paseo 새 버전이 `mins.conf` 의 `PASEO_EVALUATED` 와 다르면 ① 에서 멈춥니다(포인터 불변). 자동 평가 하네스는 넣지 않았습니다(사람이 평가한 뒤 값을 올림).

### 🐛 수정
- **`<접두어>-update` 가 운영자가 켠 외부 MCP 서비스 목록을 덮어쓰던 것.** 배포 단계(20)가 `managed-mcp/` 를 통째로 동기화하며 `remote-services.json`(`<접두어>-mcp-remote enable` 로 켠 서비스 목록)을 킷의 빈 목록으로 되돌렸습니다. 이제 **이미 있으면 그대로 두고**(처음 설치 때만 놓음) `remote-services.candidates.json` 과 도구는 이전처럼 킷 것으로 갱신합니다. 시험: `tests/deploy_mcp_keep_test.sh`.

### 🛠 개발·릴리스 도구(공개 저장소)
- 공개 저장소에 `make-kit.sh` 를 포함하고(`bash kit/make-kit.sh`, 출력 기본 `./out`), 범용 `dev/publish-github.sh`(`DEVMARU_GH_REPO`·`--dry-run`·`--no-release`, force push 없음, noreply id 작성자, trailer 없음)를 더해 **공개 저장소만으로 릴리스**할 수 있습니다. `dev/release.sh --publish` 는 소유자 작업 폴더에서는 기존 스크립트를, 공개 저장소에서는 이것을 씁니다.
- 내부 문자열 검사(`.devmaru-denylist`)가 없으면 `check-release.sh`·`dev/release.sh` 가 눈에 띄는 «검사 안 됨» 경고와 작성 안내를 출력합니다(판정은 그대로). 예시 `dev/denylist.example`.
- `devmaru-dev scaffold service` 가 compose 에 접두어 토큰(`@@PFX@@`)을 넣고 «남은 일» 을 module 스캐폴드와 같은 형식으로 나열합니다.

### 🧹 공개 문구 정리
- `managed-mcp/remote-services.candidates.json`: 특정 외부 서비스 후보를 빼고 **빈 목록 + 사용법(`_usage`)·형식 예시(`_example`)** 로 바꿨습니다. `<접두어>-mcp-remote list` 는 후보가 없으면 더하는 방법을 안내합니다.
- 쓰이지 않던 옛 사본 `managed-mcp/bin/<접두어>-mcp-sync-0.4.7-rc1`(킷에 없는 서비스 주소를 등록하던 원본 서버 시절 파일, 참조 0)을 뺐습니다. 기존 설치에 남은 사본은 지우지 않습니다(배포는 rsync 덮어쓰기라 삭제하지 않음).
- README(대체 배포처 안내·외부 MCP 후보 문구) · THIRD_PARTY · `docs/OPERATIONS.md`(외부 MCP 예시) · `docs/ACCESS.md` 의 특정 조직·서비스 이름을 일반 문구로 바꿨습니다.

### 📚 문서
- 새 문서: `docs/DEVELOPING.md`(개발 가이드) · `CONTRIBUTING.md`(기여 규칙) · `RELEASING.md`(릴리스) · `UPDATING.md`(운영자 업데이트) · `PINS.md`(고정 버전 위치) · `tests/README.md`(시험 안내). 사후 지원이 없어도 새 개발자·AI 가 문서만으로 시험·핀 갱신·릴리스를 할 수 있게 하는 것이 목적입니다.
- 현행화: `ROADMAP.md`(1.12.2 기준으로 정리), `ARCHITECTURE.md`(단계 53·57·58 추가·보안 점검 서술·저장소 밖 파일 참조 제거), `README.md`(문서 표·Uptime Kuma 선택·미검증 표기·스킬 22종 검증 근거), `THIRD_PARTY.md`(PINS 링크), `SUPPORT.md`(지원 범위), `docs/changelog-parts/README.md`(미사용 표기).

## 1.12.2 — 2026-12-13 — n8n 3.5.6 · 메이저 변경 보호

> **이미 설치된 서버(n8n 2.x):** `<접두어>-update` 를 그냥 실행하면 n8n 은 **지금 이미지(2.x)로 보류**됩니다 — 다른 서비스는 평소처럼 갱신됩니다. 3.x 로 옮기려면 명시 옵션이 필요하고, 그때 백업·검사가 먼저 돕니다(아래). **새 설치**는 처음부터 3.5.6 입니다. n8n 모듈을 쓰지 않는 서버는 영향이 없습니다.

### ✨ 바뀐 것
- **n8n** 2.47.5 → **3.5.6**(새 설치). 2.47.5 의 보안 권고(표현식 샌드박스 탈출·편집기 저장형 XSS·OAuth padding oracle 등)가 3.5.6 에서 수정되었습니다. env·compose 구성은 그대로이며 운영 서버가 같은 구성으로 3.5.6(12-11~, 3.4.3 은 12-04~)을 쓰고 있습니다.
- **메이저 변경 보호.** 배포 단계(20)가 compose 를 새 값으로 덮어쓴 직후, 실행 중인 n8n(없으면 덮어쓰기 전 compose)의 메이저가 새 핀과 다르면 n8n compose 의 `image:` 줄을 **지금 이미지로 되돌립니다**(«경고: n8n 메이저 변경 보류»). `--yes` 여도 같습니다.
  - 허용: `sudo <접두어>-update --force --n8n-major-ok`(1.12.2 이상의 update) · 1.12.1 이하에서 올릴 때는 `sudo DEVMARU_N8N_MAJOR_OK=1 <접두어>-update` · 설치기 `--n8n-major-ok`. 허용하면 정비 락 아래에서 n8n 정지 → `pg_dump -Fc`(n8n DB) + 데이터 폴더 tar → `pg_restore -l` 검사를 `/var/backups/<접두어>/n8n-pre-<새 버전>-<시각>/`(0700)에 하고, **실패하면 이미지를 바꾸지 않고 n8n 을 다시 켠 뒤 설치를 중단**합니다. 성공하면 백업 경로와 되돌리는 방법을 출력하고 같은 폴더의 `README.txt` 에 남깁니다.
  - 같은 메이저 안의 변경(예: 3.5.6 → 3.5.7)은 예전처럼 진행하고 백업 권장 안내만 냅니다. 데이터는 있는데 이전 이미지를 전혀 알 수 없으면(컨테이너·이전 compose 없음) 보류할 수 없어 옵션 없이는 중단합니다.
  - 읽기 전용 표시: `<접두어>-update --check`(변경 내역 구역 끝, 웹 «킷 업데이트 확인» 에도 보임) · `devmaru-install --plan`.
- **되돌리기**(3.x → 2.x): n8n compose down → `image:` 를 이전 값으로 → `drop/create database` + `pg_restore` → 데이터 폴더를 tar 로 복원 → up. 자세한 것은 [docs/N8N.md](docs/N8N.md#메이저-버전-변경-보호-1122).

### ⚠️ 알려진 한계
- **실제 docker 기동은 하지 못했습니다.** 보호 코드는 가짜 docker·psql 로만 시험했고(`kit/tests/n8n_major_guard_test.sh`), 3.5.6 의 새 설치·2.x DB 이행·워크플로 템플릿 2종 동작·되돌리기 절차는 VM 에서 확인 전입니다.
- 1.12.1 이하의 `<접두어>-update --check` 는 옛 도구라 «보류» 줄을 보여 주지 않습니다(변경 내역의 이 항목만 보임). 보호 자체는 새 릴리스의 설치 단계에서 돌기 때문에 옛 update 로 올려도 적용됩니다.
- 보호는 «이미지가 바뀌는» 경로(update·설치기 재실행)만 막습니다. 2.x 백업을 3.x 서버에 `<접두어>-restore` 하거나 compose 를 직접 고치는 경우는 막지 않습니다.
- 3.x 의 CLI 게시 명령에 적용되는 «workflow review» 규칙의 기본값과, 3.4.4~3.5.x 의 표현식 엔진 변경이 템플릿에 주는 영향은 확인하지 못했습니다.

## 1.12.1 — 2026-12-13 — 이미지·패키지 핀을 운영 검증값으로 갱신

> **이미 설치된 서버:** `<접두어>-update` 가 compose 를 새 값으로 덮어쓰고 해당 서비스를 다시 올립니다(Ollama·Crawl4AI·Kordoc 이미지 교체). 데이터 형식이 바뀌는 변경은 없습니다. n8n 은 이번에 **올리지 않았습니다**(아래).

### ✨ 바뀐 것
- **Kordoc** 4.25.58 → 4.25.73 (`package.json`·`package-lock.json`·이미지 태그 `kordoc:4.25.73-api1.14.0-20261211r1`). 래퍼 코드·다른 의존성은 그대로입니다(운영 빌드 입력과 비교해 이름 치환 외 차이 없음).
- **Ollama** 0.40.16 → 0.40.19.
- **Crawl4AI 엔진** 0.9.5 → 0.9.6.

### ⚠️ 알려진 한계
- **n8n 은 2.47.5 그대로입니다.** 이 버전은 알려진 보안 권고(표현식 샌드박스 탈출·편집기 저장형 XSS 등)가 여럿 있습니다. 3.x(운영 3.5.6)로 올리면 `<접두어>-update` 가 **기존 설치도 백업 없이 3.x 로 올려** 되돌릴 수 없는 이행(암호화 키 재암호화·저장 폴더 이름 변경)이 일어나므로, 업데이트 경로 보호를 넣은 뒤 별도 릴리스로 올립니다. 그 전까지 n8n 은 관리자 대역에서만 열립니다(웹훅 제외).
- 실제 docker 빌드·VM 새 설치는 시험하지 않았습니다(정적 점검만).

## 1.12.0 — 2026-12-11 — «검증된 latest 채널» 준비(1단계) · 이미지 빌드 입력 정적 규칙

> **서버의 기본 동작은 그대로입니다.** 채널 기본값은 `stable` 이고 latest 매니페스트는 아직 게시되지 않았습니다. 업데이트 도구는 «적용 결과를 기록»하고 «기록을 보여 줄» 뿐 어떤 버전을 올릴지 정하는 데 쓰지 않습니다.

### ✨ 바뀐 것
- **`<접두어>-versions`(새 도구).** 매니페스트 스키마 검증(`validate`)·채널 판정(`status`)·서버 lock 기록/읽기(`lock …`)·매니페스트 받기(`fetch`). 만료 필드 `generated_at`·`status`(active|maintenance|archived)·`soft_expire_days`·`hard_expire_days` 를 스키마에 포함하며, hard 를 넘으면 latest 도 stable 로 간주합니다. 서명은 선택 기능(키 없음 → sha256 만, 키가 있는데 틀림 → 매니페스트 무시). 조회 타임아웃 5초·크기 256KiB·되감기 거부, 실패는 조용히 캐시로 대체합니다.
- **`site.env` 키 3개** `UPDATE_CHANNEL`·`CHANNEL_URL`·`CHANNEL_PUBKEYS` — 설치기 재실행·`<접두어>-update` 가 지우지 않습니다(이름의 `_URL`·`KEY` 때문에 보존 목록에 넣어야 남습니다).
- **lock 기록.** `service-update --apply` 와 `golden update-all`(승격·되돌리기)이 성공하면 `/var/lib/<접두어>/versions/lock.json`(+history·last-run.json)에 적용 값을 기록합니다. 기록 실패는 업데이트를 막지 않습니다. plan·check·status 에 기록이 있으면 한 줄이 더해집니다.
- **정적 규칙(시험).** `build_inputs_test.sh` 가 모든 Dockerfile·compose 에 R1(FROM digest)·R2(apt-mark hold 와 install 금지)·R4(npm 정확한 버전)·R6(curl|sh 체크섬)·R8(compose 정확한 태그)을 검사합니다. 지금 통과하지 못하는 입력 7건은 사유와 함께 허용 목록에 있고(Dockerfile 은 수정하지 않았습니다), 목록이 낡아도 시험이 실패합니다.

### ⚠️ 알려진 한계
- latest 채널은 아직 쓸 수 없습니다(CI·게시·서명 키 없음). 정적 규칙 R3·R5·R7·R9~R11 은 후속입니다.
- 실제 `docker`·서버 적용은 시험하지 않았습니다(가짜 docker 로 연결만 확인).

## 1.11.0 — 2026-12-10 — 설정 키 3개(관리자 목록·보관 끄기)·ACL 접근 판정 공용 라이브러리

> **기본 동작은 그대로입니다.** 새 설정 키(`ADMIN_USERS`·`MEMBER_SECRET_KEEP`)를 `site.env` 에 쓰지 않으면 `member-password` 는 1.10.2 와 똑같이 동작합니다(같은 출력·같은 호출). 바뀌는 것은 `<접두어>-access verify` 의 **판정 방식**뿐이며, 접근 가능 여부는 같은 결과가 나오도록 했습니다(아래 «알려진 한계»).

### ✨ 바뀐 것
- **`ADMIN_USERS`(쉼표 목록, 기본 비어 있음).** `<접두어>-member-password` 가 회원 목록에서 뺄 관리자 계정들입니다. 기존 `ADMIN_USER` 와 `<접두어>-agent` 제외는 그대로이고 합집합입니다(회원 홈 폴더 아래에 관리자 홈이 함께 있는 서버용). `status`·`expire`·`reset` 모두 같은 목록을 씁니다.
- **링크 없이 재발급.** `ONBOARD_CHANNELS` 를 **지정했고** `link` 가 없으면 `reset` 이 링크 도구(`<접두어>-member-link`)를 부르지 않습니다(옛 링크 폐기 호출도 하지 않음). 키가 없으면 지금처럼 항상 부릅니다.
- **`MEMBER_SECRET_KEEP`(기본 1 = 지금 동작).** `0` 이면 `reset` 이 평문 임시 비밀번호 파일(`/run/<접두어>/member-secrets/<ID>.password`)을 만들지 않고(옛 파일은 삭제) 봉인 예약(`systemd-run --on-active … SEAL`)도 걸지 않으며 링크도 만들지 않습니다. 새 비밀번호는 `--secret-fd`·표준 출력으로만 한 번 나오고 안내 문구에서 봉인 언급이 빠집니다. 재발급 기한 예약(`pwexpire`)은 그대로입니다.
- **설치기 왕복 보존.** 위 두 키를 설치기 재실행·`<접두어>-update` 가 `site.env` 에서 지우지 않습니다(`MEMBER_SECRET_KEEP` 는 이름에 `SECRET` 이 있어 «비밀로 보이는 키» 규칙에 걸리므로 보존 목록에 넣어야 남습니다). `site.env.example`·`OPERATIONS.md` 에 설명을 더했습니다.
- **ACL 접근 판정 공용 라이브러리 `<접두어>-acl-lib.sh`.** `acl_hdr`·`acl_eff`·`reach`·`acl_can` 을 순수 bash+awk+`getfacl` 로 둡니다. `<접두어>-access verify` 가 이것으로 «이 회원이 이 경로를 읽고·쓰고·통과할 수 있나» 를 **ACL 메타데이터(소유자 → 이름 사용자 → 그룹들 → other 순서의 POSIX 규칙, 마스크 반영 `#effective`, 상위 폴더 통과 x)로 계산**합니다. 전에는 회원 계정으로 바꿔 `setpriv … test` 를 실행했는데, 일부 서버에서 접근 가능한 경로도 항상 거부(rc 1)해 `verify` 가 오판했습니다(원인 미상, 2026-12-10 실측).

### ⚠️ 알려진 한계
- `verify` 는 이제 **메타데이터만** 봅니다. 읽기 전용 마운트·불변 속성(`chattr +i`)·SELinux·root(uid 0) 우회는 반영하지 않고, 실제 접근·쓰기는 시험하지 않습니다(컨테이너 안 쓰기·SFTPGo·Samba 는 별도 확인).
- `PRIVATE_ADMIN_ACL`(`.private` 에 관리자 ACL 을 넣을지)은 만들지 않았습니다: 해당 코드는 Golden 이미지 안의 `workspace-create` 이고 컨테이너에서는 `site.env` 를 읽지 못합니다. D1 결정과 함께 다음 후보로 남습니다.

### 🧪 확인한 것
- 로컬 시험 전체(`member_password_test.sh` 에 1.11.0 키 시험 19건, 새 `acl_lib_test.sh` 57건, `site_env_roundtrip_test.sh` 에 보존 시험)와 릴리스 점검. 키 없음 ≡ 기본값 명시(호출 기록·출력 동일)를 시험으로 확인했습니다.
- 못 한 것: 실제 커널 ACL 과 `acl_can` 의 일치(가짜 `getfacl` 고정 입력으로만 확인 — 서버 VM 시험 필요).

## 1.10.3 — 2026-12-11 — 새 설치 40단계 실패 수정(postgres·Kordoc 이미지 빌드) · 디스크 정리 «아직 백업 없음»

**이 버전 이전(1.10.2 이하)으로 새로 설치하면 40단계(서비스 이미지 빌드)에서 멈출 수 있었습니다.** 새 설치는 1.10.3 이상을 쓰세요. 이미 설치된 서버는 영향이 없지만, 이미지를 다시 빌드하는 업데이트에는 같은 수정이 적용됩니다.

- **postgres 이미지 빌드 실패(수정).** Dockerfile 이 glibc 를 고정(`apt-mark hold libc6`)한 채 `build-essential` 을 설치해, 현재 저장소의 `libc6-dev` 가 요구하는 더 새 `libc6` 와 충돌했습니다(`E: held broken packages`). 이제 **멀티스테이지**입니다 — 컴파일(pgvector·pg_bigm)은 빌더 단계에서 하고, 최종 이미지는 다이제스트로 고정한 `-bookworm` 베이스 그대로(glibc·텍스트 정렬 규칙 불변)에 빌드 결과물(`.so`·제어·SQL 파일)만 복사합니다. 소스 커밋 검증·고정 베이스는 그대로입니다.
- **Kordoc 이미지 빌드 실패(수정).** 킷의 `compose/kordoc` 의 `package.json`·`package-lock.json` 이 옛 사본(Kordoc 4.24.21)으로 덮어써져 Dockerfile(4.25.58 용)의 선택 의존성 검사(`@rhwp/core`·`libheif-js`)가 `ERR_MODULE_NOT_FOUND` 로 실패했습니다. 옛 사본을 없애 이제 운영 소스의 4.25.58 파일이 그대로 나갑니다.
- **디스크 정리 `status`.** 백업이 한 번도 없으면 `[backups] 확인 못 함 — … 해석하지 못했습니다` 대신 «아직 백업 없음» 을 보여 줍니다(백업이 1건 이상이면 동작 불변).
- 시험: 이미지 빌드 입력 정적 시험(`kit/tests/build_inputs_test.sh`)과 디스크 정리 «백업 0건» 시험을 추가했습니다.
- **한계:** 위 두 이미지의 **실제 빌드는 이 릴리스를 만들 때 확인하지 못했습니다**(정적 점검만). VM 새 설치에서 40단계 통과를 확인해야 합니다.

---

## 1.10.2 — 2026-12-10 — 웹 쓰기 폼 중복 제출 방지·성공 배너 · 안내 시간 표기 일치 · `.private` 문구 정정

> **동작 변경:** 웹 관리 화면에서 **같은 입력을 같은 세션이 «동시에» 두 번 보내면 두 번째는 409(처리 중)로 거절**됩니다(더블클릭 방지). 그 밖의 서버 동작·설정은 그대로입니다. 업데이트 뒤 별도 작업은 없습니다(웹 관리 서비스는 업데이트 때 다시 시작됩니다).

### ✨ 바뀐 것
- **쓰기 폼 중복 제출 방지.** 웹 관리 화면의 상태를 바꾸는 폼(회원 등록·웹 공개·한도·DB·비밀번호 재발급·정지/삭제 등) 제출 버튼이 누르는 즉시 비활성화되고 «적용 중…» 으로 바뀝니다. 공통 스크립트(`/static/admin.js`, 기존 CSP `script-src 'self'` 그대로)로 **덧붙인 기능**이라 JavaScript 가 꺼져 있어도 폼은 예전처럼 동작합니다. 로그인·로그아웃 폼과 읽기 전용 화면(GET)은 대상이 아닙니다. 뒤로 가기로 돌아오면 버튼이 다시 활성화됩니다.
- **서버 쪽 방어.** 같은 세션·같은 주소·같은 입력(csrf 제외)의 요청이 아직 처리 중이면 두 번째는 409 «이미 처리 중» 입니다. 처리가 끝난 뒤의 같은 요청은 막지 않습니다(실패 뒤 곧바로 다시 시도하는 것을 막지 않기 위함).
- **성공 배너.** 한도 변경·초기화, 웹 공개 켜기/끄기, 공용 정적, 앱 작업, DB 생성/암호 교체, SSH 포트, 안내 링크·봉인 등 쓰기 성공 화면 맨 위에 초록 배너(작업명 · 완료 · 소요 초)가 뜹니다. 비밀 값은 넣지 않습니다. DB 생성·암호 교체에는 «새 암호는 회원 `~/.pgpass` 에만 저장되며 화면에 표시되지 않습니다» 안내가 붙습니다.
- **안내 시간 표기 일치.** 1회 열람 링크 화면은 재발급으로 만든 임시 비밀번호에 «발급 후 N시간 안에»(상태 파일의 `ttl_hours` 를 `member-link` 가 링크 내용에 `pw_hours` 로 담음), 신규 회원에는 종전대로 «N일 안에» 를 보입니다. 첫 로그인 안내(회원 권한으로 실행되어 root 전용 상태 파일을 읽을 수 없음)는 신규 «N일» 과 함께 «관리자가 재발급해 준 임시 비밀번호는 N시간»(`RESET_PASSWORD_HOURS`, 끄면 생략)을 같이 보입니다. 실제 잠금 기한은 1.10.1 과 같습니다(문구만 바뀜).
- **문구 정정.** `ACCESS.md`·운영 안내의 «`.private` 는 어떤 정책에서도 열리지 않음» 을 «관리자 계정에도 열리지 않음(서버 최고 권한 root 는 예외)» 로 바로잡았습니다(문구만).

### ⚠️ 알려진 한계
- 재발급·삭제 등 작업 진행(job) 화면과 «진행 중» 화면은 기존 «완료» 표시 그대로입니다(소요 시간 배너는 즉시 끝나는 쓰기 화면에만).
- 서버 쪽 중복 거절은 «처리 중» 인 동안만 막습니다. 응답이 끝난 직후 같은 입력을 다시 보내는 것은 정상 재시도로 봅니다.

## 1.10.1 — 2026-12-10 — 재발급 임시 비밀번호 기한을 «시간 단위» 로

> **동작 변경(꼭 읽으세요):** 이제 **«비밀번호 재발급»(`<접두어>-member-password reset`·웹 화면)으로 만든 임시 비밀번호는 기본 6시간 안에** 첫 SSH 로그인으로 바꿔야 합니다(전에는 `INITIAL_PASSWORD_DAYS`, 기본 7일). 6시간이 지나면 그 회원의 **비밀번호 로그인만** 잠기고(Paseo·컨테이너는 영향 없음) 다시 재발급해야 합니다. **예전처럼 일 단위로 하려면 `site.env` 에 `RESET_PASSWORD_HOURS=0`** 을 적으세요. **신규 회원의 초기 비밀번호는 지금처럼 일 단위(`INITIAL_PASSWORD_DAYS`)** 입니다.

### ✨ 바뀐 것
- **`RESET_PASSWORD_HOURS`(site.env, 기본 6 · 허용 1~168 · 0=끔).** 잘못된 값은 `INITIAL_PASSWORD_DAYS` 처럼 경고하고 기본값을 씁니다. `INITIAL_PASSWORD_DAYS=0`(기한 끔)이면 재발급 기한도 없습니다. 설치기를 `--config` 로 다시 돌려도 site.env 의 이 값은 유지됩니다.
- **시간 단위가 실제로 지켜집니다.** `reset` 이 적용한 시간을 상태 파일(`member-password.json`)에 `ttl_hours` 로 남기고, 기한 +60초 뒤 그 회원만 점검해 잠그는 systemd 일회성 타이머(`<접두어>-pwexpire-<ID>-<시각>`)를 예약합니다(일일 03:40 타이머만으로는 최대 24시간 늦기 때문). 같은 회원의 재발급·`forget`(회원 삭제) 때 옛 예약은 정리하고, 예약이 실패하면 경고만 하며 일일 타이머가 대신 잠급니다. 이미 발급된 임시 비밀번호는 발급 당시의 기한을 유지합니다.
- **표시:** `member-password status` 는 재발급 회원을 «사용 전 N시간 남음»(시간 단위 올림)으로 보입니다. `status --json` 은 기존 `days_left`(올림한 일수)를 그대로 두고 새 선택 필드 `hours_left` 를 더했습니다(재발급 기록이 없으면 `null`). 웹 관리 화면의 회원 목록·상세 배지도 «사용 전 N시간 남음» 이 되고, 비밀번호 재발급 완료 화면의 안내문은 «재발급 후 N시간 안에» 로 바뀝니다.
- 문서: [운영](docs/OPERATIONS.md) 에 설정·예약 설명 추가, `site.env.example` 에 `INITIAL_PASSWORD_DAYS`·`RESET_PASSWORD_HOURS` 예시 추가.

### ⚠️ 알려진 한계
- 1회 열람 링크 화면·첫 로그인 안내(PAM, 현재 미연결) 문구는 재발급에도 일 단위(`INITIAL_PASSWORD_DAYS`)로 나옵니다(다음 버전에서 맞출 예정). 실제 잠금 기한은 위 시간 단위가 적용됩니다.

## 1.10.0 — 2026-12-10 — Golden 1.3.2(원본 운영 0.6.6 동기화) · Kordoc 4.25.58 / API 1.14.0 · 관리형 MCP 0.5.0 · 빌드 캐시 정리 플래그 감지

> **업데이트 순서**: `sudo <접두어>-update` 뒤 **`sudo <접두어>-member-update-all`** 까지 이어 하세요(Golden 1.3.1 → 1.3.2, 회원 컨테이너 재생성 필요). `update` 는 Golden 새 이미지 빌드(수십 분, 인터넷 필요)와 Kordoc 이미지 재빌드·재시작(40 단계 `compose up -d --build`)을 함께 합니다 — Kordoc 은 재빌드·재기동 동안 잠시 응답하지 않습니다.

### ✨ 바뀐 것 — Golden 이미지 1.3.1 → 1.3.2
원본 운영 환경의 Golden 0.6.6(2026-12-10 승격) 핀을 그대로 가져왔습니다. 킷 전용 차이(`openssh-sftp-server`·ping 파일 capability 제거·arm64 핀·`INSTALL_OFFICE`)는 그대로입니다.

| 도구 | 1.3.1 | 1.3.2 |
|---|---|---|
| Claude Code | 2.1.336 | 2.1.337 |
| Codex | 0.173.0 | 0.175.0 |
| Paseo | 0.19.1 | **0.20.3** |
| Vercel CLI | 68.6.0 | 68.9.0 |
| Antigravity(`agy`) | 1.5.23 | 1.5.27 |
| gh · glab | 2.106.0 · 1.135.0 | 2.106.1 · 1.138.0 |
| pnpm · uv | 12.26.0 · 0.13.12 | 12.28.0 · 0.13.13 |
| Node.js(deb) | 24.23.0 | 24.24.0 |
| archify 스킬 | 3.3.4 | 3.3.5 |

- x86_64 sha256 은 원본 운영 Dockerfile 의 값이고, 공식 체크섬 파일(gh·glab)과 직접 내려받은 파일(Antigravity·archify)로 같은 값임을 다시 확인했습니다. arm64 값(gh·glab)은 공식 체크섬 파일에서, Antigravity arm64 는 직접 내려받아 계산했습니다(파일이 aarch64 실행 파일이고 버전 문자열 1.5.27 을 담고 있음을 확인).
- 이미지 안 `kordoc-api` 헬퍼와 `kordoc` Core 스킬을 원본 운영본으로 맞췄습니다(1.9.0 에서는 킷 Kordoc 서비스가 API 1.11 이라 일부러 두었던 것). 새로 안내하는 명령: `memo` · `convert-hwpx` · `pack-build` · `pack-info` · HWP 5 저장(`-o *.hwp`) · `redact --use-model` · 사무 문서 변환 참고(`references/office-convert.md`).
- 회차 검사는 `releases/1.3.2.checks` 입니다(검사 항목은 1.3.1 과 같고, 기대값은 Dockerfile ARG 에서 읽습니다). 옛 `1.3.1.checks` 는 뺐습니다. Core 스킬 개수(킷 22개)는 바뀌지 않았습니다.

### ✨ 바뀐 것 — Kordoc 서비스 4.24.68 / API 1.11.0 → 4.25.58 / API 1.14.0
- 이미지 태그 `kordoc:4.25.58-api1.14.0-20261209r1`. 빌드 입력(Dockerfile·`package.json`·`package-lock.json`·`src/server.mjs`)은 원본 운영에서 2026-12-09 교체에 쓴 것과 같습니다. Dockerfile 에 `KORDOC_NO_HANCOM=1`(리눅스에는 한/글 자체 저장 엔진이 없음)과 선택 의존성(`@rhwp/core`·`libheif-js`) 빌드 확인이 들어갑니다.
- API 1.12.0~1.14.0 에서 늘어난 것: 메모 달기 · HWP→HWPX 변환 · 기관팩(`.kpack`) 만들기·정보 · HWP 5 저장 · HEIC/HEIF 입력(1.12) / 개인정보 가리기의 학습 모델(이름·주소, 151 MB 모델을 내려받아야 해서 **기본 거부** — 서버에 `KORDOC_ALLOW_MODEL_DOWNLOAD=1` 일 때만) · `/health` 지원 기능 목록(1.13) / 글쓰기 규칙(`writing-guide`) · 견본과 견주는 검수 · 고치기의 그림 교체 · PDF 그림 추출 상한 · 그림 설명(alt) · 요청 옵션의 서버 경로 키 거부(1.14). 기존 API 는 그대로입니다.
- **관리형 MCP(`managed-mcp/kordoc`) 0.5.0** — 원본 운영본 그대로. 새 기능(`writing_guide`·`lint_document` 의 견본 비교·`patch_document` 의 그림 교체)만 중앙 REST 를 직접 부르고(주소·토큰·제한 시간은 헬퍼와 같은 환경변수 `KORDOC_API_BASE`·`KORDOC_API_TOKEN`·`KORDOC_API_TIMEOUT`), 종전 도구는 종전처럼 헬퍼를 탑니다. 이미 열린 세션은 MCP 를 다시 띄울 때 반영됩니다.

### 🐛 고친 것
- **`<접두어>-disk-clean run buildcache` 가 docker 29 에서 실패하던 결함** — docker 29 의 `builder prune` 에는 `--keep-storage` 가 없습니다(`--reserved-space` 로 바뀜). 이제 실행 직전 `docker builder prune --help` 를 보고 `--reserved-space` 가 있으면 그것을, 없고 `--keep-storage` 가 있으면 그것을 씁니다. **둘 다 없으면 거부합니다**(종료 코드 2, 아무것도 지우지 않음 — `prune -a`·`system prune` 같은 일괄 정리로 대신하지 않습니다). 보관량은 그대로 10 GB 입니다. 두 플래그의 의미(보관량 / 항상 남길 공간)가 달라 실제로 남는 양은 다를 수 있습니다.
- 포털 Guide 의 «ssh 별칭» 예시가 원본 운영 서버 이름이던 것을 이 서버의 접두어로 바꿨습니다(`Host <접두어>` · `ssh <접두어>`).
- 릴리스 tarball 에 시험이 만든 파이썬 캐시(`tree/host/scripts/__pycache__/*.pyc`)가 들어가던 것을 뺐습니다.

### ⚠️ 알아 둘 것
- **Paseo 0.20** — MCP 서버가 붙은 Claude 세션은 Claude Code 2.1.326 이상을 요구합니다(이미지는 2.1.337). 데몬 암호를 재시작 없이 바꾸고(`set-password --remove` 추가) 바꾸면 다른 원격 세션이 끊깁니다. 릴레이 트래픽 형식이 바뀌어 **오래된 Paseo 앱은 접속이 안 될 수 있습니다** — 회원에게 앱 업데이트를 안내하세요. `config.json` 형식은 0.19.1 과 같습니다.
- **Codex 0.175** — `-c`/`--config` 는 옛 키만 받습니다(폐기 예고). 이미지와 Paseo 는 이 옵션을 쓰지 않습니다.
- **Antigravity 1.5.26+** — `agy acp` 의 클라이언트 MCP 가 기본 «지연 로드» 로 바뀌어 Antigravity 에이전트에서 MCP 도구가 보이는 방식이 달라질 수 있습니다. 1.5.27 부터 `hooks.json` PreToolUse 의 ask/deny 가 실제로 적용됩니다.
- Kordoc 서비스의 npm 의존성은 원본 운영과 같게 두었습니다. `npm audit --omit=dev` 는 1.9.9 의 잠금 파일과 같은 권고(cross-spawn · glob · minimatch)에 `ws` 1건이 더해진 5건을 보고합니다(운영과 같은 상태, 이번 범위에서 고치지 않음).

### 🔜 다음 후보(이번 버전에서 뺀 것과 사유)
- **`.private` 접근 규약**(`workspace-create` 가 관리자 ACL 을 `.private` 까지 재귀 적용 ↔ 문서 «어떤 정책에서도 안 열림») — 닫을지 여는지 결정(D1)이 먼저입니다. 결정 전에는 바꾸지 않습니다.
- **정비 락 보정**(잡기 3초 재시도 · 락 파일 0600 · root 아닐 때 확인 · `golden-rc` 의 락 경로 · canary·DR 백업의 재진입 락) — canary 에 락을 넣으면 RC 밖 호출 경로가 영향을 받는데 그 경로를 전부 확인하지 못했습니다.
- **Golden 원클릭 GitHub 한도**(시작 전 남은 횟수 확인 · 토큰 파일 · `GOLDEN.md` 의 `--refresh` 설명 정정) — 토큰 파일은 새 비밀이라 백업·이관 제외 목록까지 함께 설계해야 합니다.
- **DR 운영자 홈 제외 목록 · 비정상 종료 뒤 평문 스테이징 점검**, **하이픈 접두어용 토큰 분리**(`PFX_ENV`), **`age` 포함·에이전트 지침의 `.private` 한계 문구·회원 workspace 백업** — 결정 대기이거나 템플릿 여러 곳을 건드려 따로 시험이 필요합니다.
- 원클릭 «진행 표시» 는 검토만 했습니다: 킷의 `golden rc` 는 이미 하위 단계 `[n/5]`·경과 시간·빌드 단계 진행을 터미널에 내므로 고칠 것이 없었습니다(멈춘 듯 보인 것은 원본 운영의 별도 RC 도구가 로그로만 보낸 경우).

### 🧪 확인한 것 · 못 한 것
- 확인: 로컬 시험 전체(가짜 docker·가짜 도구), 빌드 캐시 정리의 새 시험(docker 29 help → `--reserved-space` · 옛 help → `--keep-storage` · 둘 다 없음 → 거부·prune 0), 릴리스 점검(`check-release.sh`), 접두어 `devmaru`·`myorg` 렌더링, 공개본의 운영 고유 문자열·비밀 패턴 0, 바뀐 셸 파일의 `bash -n`.
- 못 한 것: **실제 Golden 1.3.2 빌드·selftest·canary**(원본 운영 0.6.6 은 같은 핀으로 RC·승격·회원 재생성까지 끝났지만, 킷 이미지는 시험 VM 이 없어 빌드하지 않았습니다) · arm64 빌드 · **킷 서버에서 Kordoc 4.25.58 이미지 빌드·OCR·새 API 호출**(원본 운영에서는 교체·verify·첫 실제 변환 86건 정상) · 실제 docker 29 에서 `builder prune --reserved-space` 실행 · 1.9.9 → 1.10.0 `update` 경로 · Paseo 0.20 과 옛 휴대폰 앱의 릴레이 접속 · ShellCheck(이번 작업 환경에 없음).

---

### ⚠️ 이번 릴리스의 시험 범위
- 전체 시험(`ran=70 fails=0`)·`check-release.sh`·접두어 렌더(devmaru·myorg)·비밀 검사는 통과했습니다. 원본 운영 환경에서는 같은 핀과 빌드 입력으로 RC 빌드·승격·회원 컨테이너 교체·검증까지 끝났습니다(2026-12-10).
- **LXD 시험 VM 에서의 전체 설치·`update` 경로 회귀, 킷 Golden 1.3.2 와 Kordoc 4.25.58 이미지의 새 빌드, arm64 빌드, ShellCheck 는 이번 릴리스에서 수행하지 못했습니다.** 업데이트 중 문제가 생기면 이슈로 알려 주세요.

## 1.9.9 — 2026-12-09 — 디스크 정리(CLI·웹) · 보관 기간 화면 설정

- 🧹 **`sudo <접두어>-disk-clean`** — `status [--json]`(항목별 용량·정리 가능량·보호 항목과 이유, 읽기 전용) · `plan <항목>`(지울 목록·확보 용량·계획 지문, 변경 없음) · `run <항목> [--yes] [--expect <지문>]`(정비 락을 잡고 지움). 항목은 `images`(옛 Golden 이미지·dangling) · `canary`(남은 canary 컨테이너·데이터) · `buildcache`(빌드 캐시) · `backups`(보관 기간을 넘긴 DR 스냅샷) · `archives`(이미지 아카이브·`<접두어>-migrate export` 이관 묶음). Golden 포인터·`last-promote.json`·원클릭 업데이트 상태 파일·canary 보존 규칙·`backup-retention` 의 보관 일수·최소 3개 규칙을 그대로 씁니다.
- 🛡 **보호 규칙(고정, 우회 옵션 없음)** — 현재 stable · 직전 stable(되돌리기 기록의 이전 포인터와 바로 아래 버전) · 컨테이너(멈춘 것 포함)가 쓰는 이미지 · 승격 전 RC(진행 중·승격 대기)와 그 canary 는 지우지 않습니다. 그 밖의 Golden 은 현재·직전 말고 최근 2개를 남깁니다. 이미지는 태그·ID 를 지정한 `docker image rm` 만 쓰고 `image prune -a`·`system prune`·`builder prune -a` 같은 일괄 삭제는 쓰지 않습니다. 빌드 캐시는 RC 빌드 중이거나 «RC 검증은 끝났고 승격 전» 이면 거부하고, 디스크 여유가 60 GiB(Golden RC 기준) 이상이면 «필요 없음» 으로 안내합니다(정리할 때는 `--keep-storage 10GB`). 백업은 가장 최근 것과 최신 3개를 남기고 `<접두어>-dr` 태그만, 외부(Drive 등) 복사본은 건드리지 않습니다. 아카이브는 종류별 최신 N개(기본 2)를 남기고, 이관 묶음은 이름·크기만 보고 열지 않습니다.
- 🎯 **계획과 정확히 같은 항목만** — `run` 은 계획을 다시 계산해 지문이 다르면(그사이 이미지·컨테이너·파일이 바뀌면) 아무것도 지우지 않고 거부합니다(종료 코드 3). 도중에 하나라도 실패하면 그 자리에서 멈추고 보고합니다. 출력·웹 작업 로그에는 집계만 남고, 지운 이름은 `/var/lib/<접두어>/disk-clean/`(root 0600)에 남습니다.
- 🖥 **웹 «디스크 정리» 탭** — 항상 읽기 전용 현황(항목별 용량·정리 가능량·보호 항목과 이유·지울 목록)을 보여 줍니다. 이미지·canary·빌드 캐시는 항목별 버튼 1개 + 인증 코드 한 번(같은 폼, 별도 «계획 보기» 단계 없음), 백업·아카이브는 «백업 N개 삭제» 같은 확인 문구를 직접 입력해야 합니다. 정비 락·진행 중 작업(Golden 포함)이 있으면 버튼을 숨기고, 도우미가 step-up 을 쓰기 전에 지문·확인 문구·락을 다시 확인합니다(거부되면 인증 코드는 소비되지 않음). 정리는 백그라운드 작업이며 Golden 작업과 동시에 돌지 않습니다.
- ⏳ **보관 기간을 화면에서** — 백업 보관 일수(`BACKUP_RETENTION_DAYS`, 기존 키)와 아카이브 보관 개수(새 키 `DISK_ARCHIVES_KEEP`, 1~100, 기본 2)를 웹·CLI(`set backup-days|archives-keep <N> [--plan]`)에서 바꿉니다. «지금 설정대로면 삭제될 개수» 와 «줄이면 더 많이 지워진다» 경고를 보여 주고, 줄일 때는 인증 코드에 더해 확인 문구 «보관 줄이기» 를 입력합니다. 설정만 바꾸며 삭제는 정리 버튼(백업은 성공한 백업 직후의 자동 보관 정리 포함) 때 일어납니다.
- ✅ 확인한 것: 가짜 docker·가짜 restic·가짜 파일 시스템으로 분류·plan=run 일치·계획 뒤 상태 변경 거부·무작위 조합 60개에서 보호 항목 불변·빌드 캐시 거부 조건·최신 백업 3개 보존·일괄 prune 호출 0·정비 락 거부·이관 묶음 미열람·웹 흐름(버튼 1개·TOTP 1회·확인 문구·보관 설정 경고). 확인 못 한 것: 실서버 docker·restic 의 실제 동작(특히 `builder prune --keep-storage` 의 docker 버전별 동작)과 실제 용량 계산(공유 레이어 때문에 실제 확보량은 표시보다 적을 수 있음).

---

## 1.9.8 — 2026-12-08 — Golden 원클릭 업데이트 · 되돌리기 · 업스트림 조회 캐시

- 🚀 **Golden 원클릭 업데이트** — `sudo <접두어>-golden update-all`(웹 «Golden» 탭의 «업데이트 시작» 버튼 + TOTP 한 번). 버전 확인 → RC 빌드·selftest·canary → 승격 계획·승격 → 회원 컨테이너 갱신을 기존 명령 그대로 순서대로 부릅니다. 새 빌드·검증 로직은 없고, 시작부터 끝까지 정비 락을 잡습니다. CLI 는 시작 전에 요약과 `[y/N]` 을 한 번 묻고, `--yes` 면 묻지 않습니다.
- 🛑 **멈추는 조건** — ① 새 항목이 핀 숫자만 바꾸면 되는 것뿐이 아님(★major·손으로 vendoring 할 항목) ② golden check 이상(조회 실패·조회 한도 초과·manifest) ③ 디스크 여유가 기준(웹 RC 와 같은 60 GiB) 미만 ④ 정비 락 사용 중(백업·다른 Golden 작업 포함) ⑤ RC 빌드·selftest·canary·승격 계획·승격 실패. 하나라도 어긋나면 그 자리에서 멈추고 «중단: <조건> — <사유>» 를 남깁니다. 승격 전에 멈추면 stable 포인터는 바뀌지 않습니다(강제 옵션 없음, 승격의 `--plan`·변경 내용 파일·selftest·canary 재실행 요건을 그대로 거칩니다 — 변경 내용 파일이 없으면 채택 목록으로 자동 작성). commit 핀이 움직인 항목(원래 따라가지 않음)과 지난번 대기 회원 때문에 «포인터와 다른 컨테이너» 가 있는 것은 막지 않습니다.
- 👥 **작업 중인 회원은 대기** — 회원 갱신은 tmux 세션이 없는 회원만 컨테이너를 다시 만들고, 작업 중인 회원은 «대기» 로 남깁니다(세션을 끊지 않음, 지우기 직전에 한 번 더 확인). 새 옵션 `<접두어>-member-update-all --skip-busy`. 다시 실행하면 업스트림이 그대로일 때 RC·승격을 건너뛰고 대기했던 회원만 갱신합니다. 작업 로그에는 회원 이름 없이 집계만 남고, 상세는 root 전용 파일(`/var/lib/<접두어>/golden-update/`)에 둡니다.
- ↩ **되돌리기** — 승격 직전에 이전 stable 포인터를 기록하고 `sudo <접두어>-golden rollback`(웹 «이전 버전으로 되돌리기» + TOTP)으로 포인터를 복원한 뒤 작업 중이 아닌 회원 컨테이너를 이전 이미지로 다시 만듭니다. 포인터가 기록과 다르거나 이전 이미지가 없으면 거부합니다.
- 🔢 **버전 자동 부여 · RC 번호** — `golden rc` 를 버전 없이 부르면 stable 에서 patch 를 올리고, 이미 쓴 번호(manifest·stable 태그가 있는 번호)는 건너뜁니다. minor·major 는 직접 주고 경고가 나옵니다. 같은 버전 RC 가 이미 있으면 **이전에는 `-rc1` 태그를 새 빌드로 덮어썼지만** 이제 `rc2`·`rc3` … 으로 올리고, `Dockerfile.pre-<버전>` 원본 백업도 덮어쓰지 않습니다. `promote` 는 `--from` 이 없으면 가장 큰 RC 번호를 씁니다. `golden rc --next` 는 다음 자동 버전만 출력합니다. 웹 RC 폼의 버전은 선택 입력이 되고 «다음 후보» 를 미리 보여 줍니다.
- 🔒 **승격도 정비 락** — `golden promote`(`--plan` 제외)가 정비 락을 잡습니다.
- 🌐 **업스트림 조회 캐시** — `golden check` 가 GitHub API 를 인증 없이 불러 시간당 60회 한도(HTTP 403)에 걸리면 웹 화면을 열 때마다 여러 행이 «조회 실패» 가 됐습니다. 이제 최신 버전 조회 결과를 30분 캐시하고(root 전용 0600·원자 쓰기, 핀·판정은 매번 다시 계산), 한도에 걸린 행은 직전 성공 값과 그 시각으로 보여 줍니다. `--refresh` 는 캐시를 쓰지 않고, 원클릭 업데이트는 `--refresh` 로 판정해 한도 오류가 있으면 «판정 불가» 로 멈춥니다. `GITHUB_TOKEN` 이 있으면 GitHub API 에 인증 헤더를 보냅니다(CLI 에서만 — 웹 도우미는 환경변수를 넘기지 않습니다).
- ✅ 확인한 것: 가짜 docker·가짜 도구로 전체 순서·조건별 중단과 포인터 불변·RC 번호 증가·검증된 RC 재사용·되돌리기·작업 중 회원 대기·캐시 동작·웹 화면(버튼 1개·TOTP 1회·계획 단계 없음). 확인 못 한 것: 실서버의 실제 Golden 빌드·승격·회원 컨테이너 재생성, 실제 GitHub 한도 응답.

---

## 1.9.7 — 2026-12-08 — 메일 비밀번호 전달 · 운영 안내 페이지 기본 제공 · 사소한 보완 6건

- 🔑 **SMTP 비밀번호 전달 결함** — `docs/MAIL.md` 가 안내한 `MAIL_SMTP_PASSWORD_FILE` 을 설치기가 환경변수로는 읽지 않았고, `MAIL_SMTP_PASSWORD` 가 `sudo -E` 로 전달되지 않아 **빈 비밀번호가 저장되는** 일이 있었습니다. 이제 `MAIL_SMTP_PASSWORD_FILE`(설정 파일 키 또는 환경변수 · 파일 **첫 줄**만 · root 소유 600/400 이 아니면 거부)과 `MAIL_SMTP_PASSWORD` 를 모두 처리하고, SMTP 계정이 있는데 비밀번호가 비어 있으면 «SMTP 비밀번호가 비어 있습니다» 로 **설치 계획 단계에서 중단**합니다. 이미 저장된 비밀번호가 있는 재적용(`update`·`--only 52`)은 입력 없이도 기존 값을 유지합니다. 비밀번호는 화면·로그·오류 문장에 나오지 않습니다.
- 🌐 **도메인 자체(@) DNS 점검** — 1회 열람 링크(`https://<도메인>/start/…`)는 `@` A 레코드가 없으면 열리지 않습니다. `link` 채널을 쓸 때 설치 사전 점검의 DNS 경고에 이 사실을 덧붙이고(`--skip-dns` 면 그대로 건너뜀), `<접두어>-doctor` 가 «도메인 자체가 이 서버를 가리키는지» 를 경고로 알려 줍니다(`TLS_MODE=internal` 이면 점검하지 않음).
- 🔗 **소비된 링크 안내** — 이미 열었거나, 만료됐거나, 모르는 1회 열람 링크는 모두 **똑같은** 안내 화면(404 · no-store · no-referrer 그대로)에 «이미 사용했거나 만료된 링크입니다. 관리자에게 새 링크 발급을 요청하세요» 를 보입니다. 토큰이 존재했는지 알려 주는 구분은 하지 않습니다(옛 «이미 열린 링크»·«기간이 지난 링크» 문구 제거). `/start/<토큰>/probe` 같은 점검 경로와 `onboard-deliver --check` 의 404 기대는 그대로입니다.
- 📖 **운영 안내 페이지(`/ops`) 기본 제공** — 설치 단계(20)가 `/srv/<접두어>/admin-ops/site/index.html` 에 운영 안내 페이지를 둡니다. 도메인·접두어·서비스 이름이 치환되고, 맥(Lima) 전용 내용은 «맥 Lima 서버라면» 조건부로 적혀 있습니다. **이미 파일이 있으면 덮어쓰지 않습니다**(운영자가 고쳤을 수 있음. 새 판으로 바꾸려면 파일을 지우고 `--only 20`).
- 🧭 **`OPS_CIDRS`(선택)** — `/ops` 만 따로 여는 허용 대역. site.env 에 없으면 `ADMIN_CIDRS` 와 같아 **기존 설치는 동작이 그대로**입니다(Cockpit·n8n 등은 계속 `ADMIN_CIDRS`). 설치기 검증·설치 마법사(고급 설정)·`site.env.example`·INSTALL.md 에 반영.
- 🗑 **회원 삭제 버튼 위치** — 웹 관리 화면의 회원 목록 각 행에 «삭제» 바로가기(상세의 정지·삭제 구역으로 이동)와 회원 상세 위쪽 «정지·삭제로 이동» 링크를 넣었습니다. 수명주기 정보를 읽지 못해 버튼을 숨길 때는 원인 점검 명령(`<접두어>-member-lifecycle status --json`)을 안내합니다. step-up 인증·확인 입력 로직은 그대로입니다.
- ✅ 확인한 것: 위 6건 각각의 단위 시험(설치기 함수·렌더 결과·가짜 getent/curl·화면 문자열·링크 서버 실제 HTTP). 확인 못 한 것: 실제 서버·브라우저에서의 렌더링, 실제 SMTP 서버로의 발송, 실제 DNS.

---

## 1.9.6 — 2026-12-08 — Paseo 연결 중심 메일 · 메일 디자인

- ✉ **`MAIL_PASEO=1`** — `smtp` + `link` 일 때 메일을 «Paseo 연결 중심» 으로 보냅니다: 큰 «Paseo 로 연결하기» 버튼·복사용 페어링 주소 · 회원 ID · 첫 로그인(터미널) ssh 한 줄 · 안내 페이지 링크 · 보조 버튼 «초기 비밀번호 보기(한 번만 열림)»(1회 열람 링크). 메일 본문에 비밀번호·`pairing.png` 첨부는 없습니다. 기본 0. `MAIL_LINK_ONLY=1` 과 동시에 1 이면, 또는 `smtp`·`link` 채널이 없으면 설치 설정 검증이 거부합니다. 1회 열람 링크는 `MAIL_LINK_ONLY` 와 같은 경로(0600 임시 파일 → `--link-file`)로 받고 페어링 주소는 온보딩 폴더의 `pairing-url.txt` 에서 파일로만 읽습니다. 설치 마법사에도 체크 칸을 넣었습니다.
- 🖥 **`MAIL_SHOW_SSH`**(기본 1) — 0 이면 메일의 «첫 로그인(터미널)» ssh 줄을 뺍니다. 맥(Lima)처럼 외부 SSH 가 열려 있지 않은 서버에서는 잘못된 안내가 되기 때문입니다.
- 🎨 **메일 디자인** — `multipart/alternative`(글 + HTML). 인라인 CSS · 표 레이아웃 · 최대 600px · 숨은 미리보기 문구 · 라이트/다크 모드. 외부 이미지·글꼴·추적 픽셀 없음. 동적 값은 모두 HTML 이스케이프하고 페어링 링크는 `https://`·`paseo://`, 1회 열람 링크는 `https://` 형식만 받습니다. 미리보기: `<접두어>-notify-mail preview --paseo --out <파일> [--dark] [--no-ssh]`(발송·root 불필요).
- 🔑 **전달 의미** — 메일에 1회 열람 링크(= 초기 비밀번호로 가는 길)가 있으므로 `onboard-deliver` 는 `MAIL_LINK_ONLY=1` 과 **같은 성공 판정·봉인 예약**을 씁니다(성공하면 `screen` 보루 없음·링크 유효시간 뒤 온보딩 파일 삭제). 기본 형식과 `MAIL_LINK_ONLY=1` 은 **동작이 그대로**입니다.
- ⚠ **위험** — Paseo 페어링 링크는 영구 접속 열쇠라 메일함에 남습니다(메일 계정 접근 = 개발환경 접근). 링크 발급 실패나 페어링 파일 없음이면 메일을 보내지 않고 실패 한 줄(값 비노출)로 다음 채널에 넘깁니다. 링크 값은 명령줄·로그·오류에 남기지 않습니다.
- 🧭 **포털 Skills·Tools 자동 채움** — 새 설치의 포털 `/skills/`·`/tools/` 가 비어 있던 문제를 고칩니다: `<접두어>-portal-sync` 가 Golden 이미지의 Core 스킬(카드 포함)과 켠 모듈의 도구 목록을 채우고 기존 Catalog·수동 항목은 보존합니다. 선택 설치용 Catalog 스킬은 킷에 넣지 않습니다(서드파티·크기).
- 📝 **문서** — `MAIL.md`: 비밀번호 환경변수는 `sudo --preserve-env=MAIL_SMTP_PASSWORD` 로(`sudo -E` 는 값이 전달되지 않아 빈 비밀번호가 저장된 사례). `MAC.md`: DNS `@` 필수(1회 열람 링크)·맥 관리 화면 접속 방법.
- ✅ 확인한 것: 가짜 SMTP 서버로 실제 SMTP 대화·메시지 구조(링크 3개·비밀번호/첨부 없음·원격 자원 없음·이스케이프·형식 거부)·`onboard-deliver` 성공 판정(`MAIL_LINK_ONLY` 와 동일)·기존 형식 불변·색 대비(AA) 계산. 확인 못 한 것: 실제 Gmail·Outlook·휴대폰 메일 앱의 렌더링(다크 모드 반전·`paseo://` 링크 클릭 동작 포함).

---

## 1.9.5 — 2026-12-07 — 맥 설치 도우미(install-mac.sh)

### 새 기능
- 저장소 루트에 `install-mac.sh`(릴리스 tarball 에도 포함). 맥 터미널에서 `curl -fsSL <저장소 raw 주소>/install-mac.sh | bash`(sudo 없음, README 참고). 서버 킷 자체는 바뀌지 않았습니다.

### 동작
- 점검(Darwin·arm64, Intel 은 `DEVMARU_MAC_FORCE=1` 일 때만) → 명령줄 도구·Homebrew 는 **없으면 자동 설치하지 않고 명령을 안내하고 종료** → Lima 가 없으면 `brew install lima` 만 자동 → 도메인·서비스 이름·이메일·TLS(acme/internal=`--skip-dns`)·VM 사양 질문(`/dev/tty`, 없거나 `DEVMARU_MAC_YES=1` 이면 환경변수) → `~/.devmaru-mac/lima-<이름>.yaml`(docs/MAC.md 와 같은 정의) → `limactl start`·`autostart enable` → VM 안에 `~/devmaru-site.env` 와 실행기를 쓰고 `nohup` 으로 설치 → 15초마다 `[n/22]` 단계 감시 → `devmaru-doctor` 결과·다음 할 일.
- 다시 실행하면 같은 이름 VM 은 재생성하지 않고 이어서: 진행 중이면 감시만, 미완료면 `devmaru-install --resume`, 완료면 점검만. `limactl delete`·`rm -rf` 는 쓰지 않습니다. 실패하면 비밀 값(password·token·secret)을 가린 로그 끝 40줄과 재실행 안내를 보여 줍니다.
- 설정 파일을 깨는 문자(따옴표·`#`·`$`·백틱·개행 등)는 서비스 이름·이메일에서 거부합니다. macOS 기본 bash 3.2 에서 안 되는 구문(연관 배열·`${v,,}`·`mapfile`)을 쓰지 않았습니다.
- docs/MAC.md 에 «빠른 방법» 절과 «설치 뒤 VM 사양 바꾸기» 절 추가.

### 한계
- 명령줄 도구·Homebrew 설치는 사람이 합니다. n8n·admin 모듈은 넣지 않습니다(Lima 의 접속자 IP 문제). 설치 뒤 VM 사양 변경 시 정지가 반드시 필요한지·디스크를 줄일 수 있는지는 확인하지 못했습니다.

- **사양 관측(x86 시험 VM):** 메모리 8GiB·스왑 없는 VM 에서 회원 개발환경 컨테이너가 10여 개 동시에 떠 있으면 가용 메모리가 바닥나 서비스가 응답하지 않았습니다(1.9.4 검증 중 시험 회원이 남아 발생 — 킷 결함은 아님). 도우미의 기본 메모리는 맥 전체의 절반(8~24GiB)이며 `docs/MAC.md` 의 사양 행에 같은 관측을 적었습니다. 회원이 적어도 16GiB 이상으로 시작하는 것이 안전합니다.

### 확인한 것 / 확인 못 한 것
- 확인: 가짜 명령(uname·sysctl·brew·limactl 등)으로 점검·yaml·분기·감시 루프·실패 경로·위험 문자 거부·맥 쪽 sudo 없음을 시험(`tests/install_mac_test.sh`), 생성된 VM 안 스크립트를 리눅스에서 실제 실행해 site.env 를 셸로 읽는 것까지.
- **확인 못 함:** 실제 macOS 에서의 실행, 실제 `limactl`·`brew` 와의 동작(`limactl list -q`·`list --format '{{.Status}}'`·`shell … -- bash -s` 의 표준입력 전달 포함), bash 3.2 에서의 실제 동작(코드상 호환만 검토), `limactl shell` 로 띄운 `setsid nohup` 프로세스가 세션 종료 뒤에도 살아남는지.

---

## 1.9.4 — 2026-12-07 — 회원 안내 기본 채널을 1회 열람 링크로 · 링크 주소 22자 · 링크 서비스 보강

> 초기 비밀번호를 화면에서 복사해 메신저로 보내지 않게 하려는 결정입니다. **새 설치에만 적용**되고, 이미 설치한 서버는 `update` 해도 채널이 바뀌지 않습니다. 회원 컨테이너를 다시 만들 필요도 없습니다(`member-update-all` 불필요).

### ⚠️ 동작이 바뀌는 점
- **새 설치에서 `ONBOARD_CHANNELS` 도 `MAIL_MODE` 도 정하지 않으면 기본 채널이 `screen` 에서 `link` 로 바뀝니다.** 회원 등록 때 화면에 비밀번호 대신 `https://<도메인>/start/<토큰>`(1회 열람 링크, 24시간 유효)이 표시되고, 회원이 링크를 열면 한 번만 비밀번호·접속 방법·Paseo QR 이 보입니다. 링크 발급이 실패하거나 링크 서비스가 못 떠 있으면 등록은 끝나고, 기존 규칙대로 `screen` 이 «마지막 보루» 로 자동 실행되어 비밀번호가 화면에 표시됩니다.
- **그대로인 것:** `MAIL_MODE=smtp|n8n` 로 정한 경우(`smtp screen`·`n8n screen` 유도), `MAIL_MODE=none` 을 직접 적은 경우(`screen`), 사람이 `ONBOARD_CHANNELS` 를 직접 적은 경우, 그리고 **이미 설치된 서버**. 설치기는 설치 때 `MAIL_MODE`(1.0.0 부터)와 `ONBOARD_CHANNELS`(1.4.0 부터)를 `site.env` 에 저장하므로, `update`(= 설치기를 `--config site.env` 로 다시 실행)는 저장된 값을 그대로 읽습니다. `MAIL_MODE` 도 `ONBOARD_CHANNELS` 도 없는 `site.env` 는 `MAIL_MODE` 를 저장하지 않는 설치기 이전(1.0.0 이전)에만 가능한데, 그런 릴리스는 공개된 적이 없습니다.
- **옛 동작으로 돌리려면** `site.env` 에 `ONBOARD_CHANNELS=screen` 한 줄(새 설치는 설정 파일에 같은 줄). 적용: `sudo python3 /opt/devmaru-kit/bin/devmaru-install --config /etc/<접두어>/site.env --yes --only 53`(link 서비스를 끄고 Caddy `/start/*` 연결을 지웁니다).
- 설치 마법사(웹)는 «1회 열람 링크» 체크박스가 **기본 선택**입니다(마법사는 늘 `ONBOARD_CHANNELS` 를 직접 적어 보내므로 체크를 풀면 `screen` 만 보냅니다).

### 🔗 링크 주소가 짧아졌습니다 (43자 → 22자)
- 새로 발급하는 1회 열람 링크의 토큰이 **128비트(22자)** 입니다(`https://<도메인>/start/<22자>`). 1.9.3 까지는 256비트·43자였습니다. 128비트도 추측은 현실적이지 않고, 서버에는 sha256 해시만 두며, IP 별 실패 제한(15분 10번)은 그대로입니다.
- **이미 발급한 43자 링크는 업데이트 뒤에도 계속 열립니다**(서버의 형식 검사를 22~86자로 넓힘). 시험 `test_01b` 가 확인합니다.

### 🛡 링크 서비스 보강 (독립 보안 검토 반영)
이 서비스가 새 서버의 기본 경로가 되므로 독립 검토(코드 읽기)를 거쳐 중간 등급 2건을 고쳤습니다.
- **동시 연결이 몰리면 서비스가 503 만 내는 상태로 굳던 것**: 연결 하나가 스레드 둘(처리 + 기한용 Timer)을 써서 `TasksMax=64` 에 연결 약 31개에서 닿고, 스레드를 못 만들면 연결 수 제한용 세마포어가 반납되지 않아 허용 수가 영구히 줄었습니다(프로세스는 살아 있어 재시작도 안 됨). → 반납을 보장하고(`process_request` 를 감쌈), 연결마다 만들던 Timer 를 감시 스레드 하나로 바꾸고, `TasksMax` 를 128 로 올렸습니다. 총 제한 시간(15초)이 최대 1초 늦게 끊길 수 있습니다.
- **링크 서비스가 응답하지 않는데도 «전달 성공» 으로 처리돼 screen 보루가 실행되지 않던 것**: 링크는 파일만 쓰면 성공으로 쳤기 때문에, 서비스가 죽었거나 Caddy 의 `/start/*` 연결이 없으면(`Caddy OK` 200 으로 떨어짐) 관리자 화면에 비밀번호가 안 나오고 회원은 죽은 링크를 받았으며, 봉인까지 예약돼 비밀번호 파일이 지워졌습니다. → **발급 전에** 서비스(127.0.0.1)와 공개 경로(`https://<도메인>/start/<임의>` 를 서버 안에서 `--resolve` 로 열어 «Caddy OK» 가 아닌지)를 점검하고, 실패하면 링크를 발급하지 않고 screen 보루로 떨어집니다. 관리자 화면에 이유가 한 줄로 나옵니다. 점검 요청은 `/start/<임의>/probe` 처럼 토큰 형태를 벗어난 경로로 보내 링크 서비스가 **실패로 세지 않고**(차단 중인 IP 에도 404 로 답함) 서버 자신의 IP(127.0.0.1)가 점검 때문에 15분 차단되지 않습니다(`onboard-deliver` 의 발급 전 점검·`member-link --check`·`doctor` 모두 같음; 등록마다 점검 요청 2건이 실패로 쌓여 5번 등록하면 서버 자신이 차단되던 것을 x86 VM 회귀에서 발견해 고침). 429 도 «살아 있다» 는 증거로 인정합니다. 인증서를 아직 받지 못해 443 이 열리지 않은 초기 상태에서는 점검이 실패해 screen 으로 떨어지며(회원도 링크를 못 여니 맞는 동작), 도메인 DNS 나 자체 서명 인증서는 영향이 없습니다(`--resolve`·`-k`).
- 문서(`ONBOARDING.md`)를 고쳤습니다: **링크가 새면 비밀번호뿐 아니라 Paseo 페어링 키도 교체해야 합니다**(페어링 링크는 영구 자격증명 — 킷 문서에 교체 절차는 없음, 확인 못 함), 응답 설명의 불일치, 로그 점검 명령(토큰 모양을 세도록), 소비가 응답보다 먼저라 도중에 끊기면 재발급이 필요하다는 점, NAT·프록시 뒤에서 IP 별 제한이 공유되는 점, `/start/*` 에는 접속 지역 제한이 없다는 점, 재부팅 때 디스크의 페어링 파일이 남을 수 있다는 점.

### 🐛 그 밖에 고친 것
- **설정 파일에서 따옴표 없는 `#` 가 든 값이 조용히 잘리던 것**(1.9.2 부터: `PW=a#b` → `a`, `URL=https://h/p#f` → `https://h/p`)을 새 설정 파일(`--config`)에서는 오류로 멈춥니다(`#` 가 든 값은 따옴표로 감싸세요). 공백 뒤 `#` 주석과 따옴표로 감싼 `#` 는 그대로 됩니다. 설치된 `site.env` 는 예전처럼 읽어 update 가 멈추지 않습니다.
- **백업 타이머를 켠 뒤에도 update 때마다 «꺼져 있습니다» 경고가 나오던 것**: 켜져 있으면 안내만 냅니다(80 단계·설치 끝 체크리스트).

### 알려진 한계 (이번에 고치지 않음)
- 디스크의 페어링 파일(`/srv/<접두어>/onboarding/<ID>/pairing-*`)은 재부팅 때 봉인 타이머가 사라지면 남을 수 있고, 부팅 때 정리하는 장치가 아직 없습니다.
- 링크 안내 내용(비밀번호·QR)은 링크 유효 시간 동안 `/run` 에 평문입니다(토큰으로 봉인하는 방식은 후속 과제).
- 앞단에 프록시·CDN 을 두면 IP 별 실패 제한이 접속자 전체에 공유됩니다.

### 문서·표시
- `ONBOARDING.md`(«기본» 행·머리말)·`INSTALL.md`·`SMALL-COMPANY.md` 8절(새 설치는 한 줄 추가 단계 불필요, 1.9.3 이하 서버는 필요)·`site.env.example`·설치 끝 체크리스트의 «첫 회원» 안내를 새 기본값에 맞췄습니다.

### 🧪 확인한 것 · 못 한 것
- **확인(코드·시험):** 새 시험 `onboard_default_link_test.sh` 13건 — 설정 없음→`link`, `MAIL_MODE=smtp|n8n`→`smtp screen`·`n8n screen`, `MAIL_MODE=none`·직접 지정 `screen`/`print`/`link` 유지, 저장된 `site.env`(`screen`·옛 `MAIL_MODE=none` 만 있는 것·`print link`)를 update 처럼 읽어 다시 돌려도 불변. link 에 필요한 것(Caddy 필수 모듈, 20 단계 `link-server` 배포, 53 단계에 모듈 조건 없음, 50 단계 Caddyfile 의 `-link.caddy` import)이 기본 모듈 경로에서 빠짐없이 켜지는 것을 코드로 확인. 링크 실패→`screen` 보루는 `onboard-deliver` 코드와 기존 시험(`onboard_channels_test`)이 덮습니다.
- **시험 수정:** `onboard_channels_test.py` 의 «기본은 screen» 단언 한 줄을 «기본은 link» 로 고치고, `MAIL_MODE=none`·`screen` 직접 지정이 `screen` 인 단언을 더했습니다(옛 기본값을 단언하던 유일한 곳).
- **확인 못 함:** 실제 서버·VM 에서의 새 설치와 `update`(link 서비스 기동·Caddy `/start/*`·실제 링크 열람 종단), 외부 DNS·443 이 없는 환경(내부망·`TLS_MODE=internal`)에서 링크가 회원에게 열리는지. 링크는 공개 도메인 443 이 필요하므로, 그런 환경의 새 설치는 링크를 열 수 없어 관리자가 `ONBOARD_CHANNELS=screen` 으로 돌려야 할 수 있습니다.

---

## 1.9.3 — 2026-12-06 — 새 설치 결함 수정(uid 1000 없는 환경 · db-policy · 설정 파일 따옴표) · 포털 페이지 조립

> 맥(Apple Silicon)에서 Ubuntu 26.04 arm64 가상 머신(Lima)에 처음 설치해 보다가 드러난 결함입니다. 새 설치 결함 3건은 **이미 설치한 서버에는 영향이 없습니다**(그 단계는 이미 지났습니다). 다만 **포털 페이지 조립 결함은 모든 이전 릴리스에 있었으므로, 기존 서버도 `update` 뒤 포털이 정상 모양으로 바뀝니다.** 업데이트 뒤 회원 컨테이너를 다시 만들 필요는 없습니다(`member-update-all` 불필요).
>
> ⚠️ **동작이 바뀝니다:** n8n 은 `ADMIN_CIDRS`(관리자 대역) 밖에서 403 이 되고, SFTPGo 관리자 화면(`/web/admin*`)도 마찬가지입니다. 직원 PC 에서 n8n 을 쓰는 서버는 update 전에 그 대역을 `ADMIN_CIDRS` 에 더하세요(아래 «공개 인터넷 노출 면»).

### 🐛 고친 것
- **새 설치가 «uid 1000 사용자가 없는 서버» 에서 20단계(파일 배포)에서 멈추던 것**을 고쳤습니다. 1.8.3 에서 uid 1000 을 서비스 계정으로 선점하는 보안 수정을 넣으면서, `getent passwd 1000` 이 사용자 없음(종료 코드 2)일 때 `set -euo pipefail` 때문에 단계가 그 줄에서 끝났습니다. 일반 Ubuntu 서버는 첫 사용자가 uid 1000 이라 드러나지 않았고, Lima 가상 머신(사용자가 호스트 uid 를 따름)·일부 클라우드 이미지·uid 1000 을 지운 서버에서 새 설치가 항상 실패했습니다. 이제 사용자가 없으면 의도대로 `<접두어>-files` 계정이 uid 1000 을 선점합니다.
- **`backup` 모듈 없이 설치하면 `<접두어>-db-policy.service` 가 매번 실패하던 것**을 고쳤습니다. 유닛의 `ReadWritePaths` 에 있는 `/srv/<접두어>/backups` 폴더가 없으면 `systemd` 가 시작 단계에서 `226/NAMESPACE` 로 실패하고 `doctor` 가 «실패한 systemd 유닛» 경고를 냈습니다. 경로 앞에 `-` 를 붙여 폴더가 없으면 무시합니다.
- **설정 파일(`--config`)의 값에 공백이 있는데 따옴표가 없으면 첫 단어만 읽고 나머지를 조용히 버리던 것**을 오류로 바꿨습니다(예: `MODULES=postgres caddy golden` 이 `postgres` 로 읽혀 필수 모듈만 설치되고 `ADMIN_CIDRS` 도 잘림). 이제 줄 번호와 키 이름, `KEY="a b"` 형태 안내와 함께 설치를 멈춥니다. **사람이 새로 쓴 설정 파일에만 적용**하고, `update` 가 다시 읽는 설치된 `/etc/<접두어>/site.env` 는 예전처럼 읽어 옛 서버의 `update` 가 멈추지 않습니다. **공백이 있는 값은 따옴표로 감싸야 합니다.** 문서(`INSTALL.md` 의 «AI 에이전트에게 설치 맡기기»)에도 적었습니다.
- **포털 페이지(`https://portal.<도메인>/` · Guide · Skills · Tools)가 조립되지 않은 채 배포되던 것**을 고쳤습니다. 화면에 `favicon`·`theme_init`·`nav` 같은 글자가 보이고 공통 CSS·JS·상단 메뉴가 빠져 있었습니다(HTML 에 `{{FAVICON}}`·`{{THEME_INIT}}`·`{{SHARED_CSS}}`·`{{NAV}}`·`{{SHARED_JS}}` 조각이 그대로 남음). 킷을 만들 때 조립 전 템플릿을 실으면서 조립 부품(공통 CSS·JS·메뉴 등)만 지웠기 때문이며, **공개된 모든 이전 릴리스에 있던 결함**입니다. 이제 킷을 만들 때 페이지를 완성본으로 조립해 싣습니다(Skills 페이지의 Superpowers 목록은 채우고, Core Skill 목록은 «개발환경에서 `ls /opt/<접두어>/skills` 로 확인» 안내로 대신합니다). **기존 서버는 `<접두어>-update` 뒤 포털이 정상으로 바뀝니다**(포털 배치 단계가 페이지를 새 완성본으로 덮어씁니다). 릴리스 점검(`check-release.sh`)에 조각이 남은 `.html` 을 막는 검사를 더했습니다.
- **포털 Skills 페이지의 «Core Skill 24개» 가 22개로 바뀌었습니다.** 운영 서버의 개수(24)가 6곳(메타·요약·제목·본문)에 그대로 남아 있었고, 킷 Golden 의 Core 스킬은 22종입니다(`golden-check` 게이트·README·canary 와 같은 값). 6곳을 모두 같은 값으로 맞췄고 원문이 바뀌면 내보내기가 멈춥니다.

### 공개 인터넷 노출 면 (1.9.3)

- **n8n 은 관리자 대역만**: `n8n.<도메인>` 을 `ADMIN_CIDRS` 밖에서 열면 403. 대역 밖에서는 외부 서비스가 부르는 운영 웹훅 `/webhook/*` 만 통과한다(회원 등록·운영 알림 웹훅 `/webhook[-test]/<접두어>-member-onboarding*`·`ops-notify*` 의 404 는 그대로, 404 규칙이 먼저). n8n 은 처음 여는 사람이 소유자 계정을 만들므로, 설치 중(40 단계 기동 ~ 50 단계 Caddy 공개 ~ 60 단계 Golden 빌드) 낯선 사람이 선점할 수 있었다. 별도 키(`N8N_WEB_CIDRS`)는 두지 않았다 — 값을 채우는 50 단계·렌더러를 함께 바꿔야 해서다. 넓히려면 `ADMIN_CIDRS` 에 대역을 더하고 update(`docs/N8N.md`).
- **SFTPGo 관리자 화면 `/web/admin*` 은 관리자 대역만**(대역 밖 403). 회원 화면 `/web/client`·API·SFTP 는 그대로. 설치기·도구는 `127.0.0.1:8080` 을 직접 불러 영향 없다.
- **SFTPGo defender 켬**(`SFTPGO_COMMON__DEFENDER__ENABLED`, 임계값·차단 시간은 SFTPGo 기본값: 30분 안 점수 15 → 30분 차단). 웹 로그인 실패가 Caddy 를 거쳐 도커 게이트웨이 IP 하나로 세어져 웹 전체·도구 API 가 함께 막히지 않도록, 도커 내부망(사설 대역)에서 온 연결만 `X-Forwarded-For` 를 믿게 했다(`SFTPGO_HTTPD__BINDINGS__0__PROXY_ALLOWED`·`CLIENT_IP_PROXY_HEADER`). 풀기: 관리자 화면 차단 목록 또는 `docker restart sftpgo`(`docs/FIREWALL.md`).
- **백업 경고**: 80 단계·`<접두어>-setup-check`·설치 끝 체크리스트가 «정기 타이머 꺼짐(기본)·회원 workspace 는 백업 대상 아님·저장소가 같은 서버 디스크» 를 경고한다. setup-check 는 타이머가 꺼져 있으면 ⚠(`backup_timer`), 범위는 ❔(`backup_scope`, 고정된 사실이라 사람 확인 항목). 타이머 기본값·doctor 판정은 바꾸지 않았다.
- **포털 Guide**: 킷에 없는 `https://api.<도메인>/kordoc/` 를 외부에서 쓰라던 안내를 «이 서버에는 Kordoc 외부 공개 주소가 없다 — 개발환경 안에서 관리형 MCP·Core Skill 로 쓴다» 로 바꿨다(«Kordoc 외부 API» 절은 앵커만 남긴 짧은 안내).
- **동작이 바뀌는 점**: n8n 을 쓰던 서버는 update 뒤 `ADMIN_CIDRS` 밖에서 n8n 화면·`/rest`·공개 API·`/form`·`/webhook-test`·`/webhook-waiting` 이 403 이 된다(회원 n8n 초대·회원 사용 포함). 필요한 대역을 `ADMIN_CIDRS` 에 더하고 update 하면 열린다(이 값은 Cockpit·Uptime Kuma·SFTPGo 관리자 화면·방화벽 관리자 대역에도 같이 쓰인다). SFTPGo 관리자 화면도 대역 밖에서 403. SFTPGo 컨테이너는 환경변수가 바뀌어 update 때 다시 만들어진다. 같은 공유기 뒤 여러 명이 비밀번호를 거듭 틀리면 그 IP 가 30분 막힐 수 있다.
- **확인한 것**: `tests/exposure_193_test.sh`(렌더된 n8n·files 블록의 대역·404→403 순서·웹훅 예외, compose defender·프록시 변수, 체크리스트·80 단계·setup-check 가짜 root 의 백업 경고, Guide 문구·앵커, N8N.md 25건), 수정 전 트리에서 18건 실패(음성 대조). Caddy 문서로 «이름 있는 matcher 를 쓴 같은 지시어는 적힌 순서 유지»·«matcher 집합 안 줄은 AND» 확인. SFTPGo 문서로 defender 가 SFTP·HTTP 를 보호함, 환경변수 규칙(`SFTPGO_` + `__` 로 구조 탐색), `proxy_allowed`·`client_ip_proxy_header` 의미 확인.
- **독립 검토 반영**: ① SFTPGo 관리자 토큰 발급 `/api/v2/token` 도 대역 밖 403(관리자 비밀번호 대입 시도 면 제거; 회원용 `/api/v2/user/token` 과 다른 경로라 영향 없음, 도구는 127.0.0.1:8080 직접 호출). ② `/srv/<접두어>/backups` 를 20 단계가 항상 만든다(backup 모듈 없이 설치하면 회원 DB 자동 정리가 매일 «덤프 실패 — 삭제하지 않음» 으로 실패하던 것; 데이터 손실은 없었음). ③ 설정 파일 오류 메시지가 비밀 키(`…PASSWORD`·`…TOKEN`·`…_URL` 등)의 값은 찍지 않는다. ④ Golden 도메인 확인이 이미지를 내려받지 않는다(`--pull never`).
- **알려진 한계(이번에 고치지 않음)**: SFTPGo 가 `X-Forwarded-For` 를 믿는 범위가 사설 대역 전체(10/8·172.16/12·192.168/16)라, 같은 서버의 다른 컨테이너(n8n 워크플로 등)가 임의 IP 로 로그인 실패를 쌓아 관리자를 30분 차단할 수 있다(공개 인터넷에서는 위조 불가: Caddy 가 XFF 를 다시 쓰고 8080 은 127.0.0.1 게시). 설정 파일 값의 `#` 는 따옴표 없이 쓰면 주석으로 읽혀 잘린다(1.9.2 부터) — `#` 가 든 값은 따옴표로 감쌀 것. 백업 «타이머 꺼짐» 경고는 타이머를 켠 뒤에도 update 때 계속 나온다. 대역 밖에서는 n8n `/webhook-waiting`·`/form` 도 403 이다.
- **확인 못 한 것**: 실제 `caddy validate`(샌드박스에 caddy 없음 — 텍스트 단언만), 실제 SFTPGo 컨테이너에서 defender 가 켜지고 웹 로그인 실패가 실제 접속 IP 로 세어지는지(도커 userland-proxy 경로의 출발 IP 포함), `SFTPGO_COMMON__DEFENDER__ENABLED` 이름은 문서 규칙에서 도출(문서에 이 변수 이름 자체는 없음).

### 도메인을 바꿔 다시 적용할 때 옛 도메인이 남던 문제

- **고친 것**: `DOMAIN` 을 바꿔 설치기를 다시 적용해도 회원 웹 블록(`sites.d`)·Paseo 직접 연결 블록(`members.d`)이 옛 이름으로 남아, Caddy 가 옛 이름으로 인증서를 계속 요청하던 문제(맥 VM 에서 sslip.io → acme 도메인 변경 때 확인). 50 단계가 끝에 도구가 만든 블록(첫 줄 표시) 중 주소가 지금 도메인이 아닌 것을 `<접두어>-site-caddy add` · `<접두어>-paseo-caddy add`(Paseo 락 아래)로 다시 쓰고, 앱 블록이 어긋나 있으면 `<접두어>-app-sync` 를 한 번 부른다.
- **`--only` 주의**: 서버의 `<접두어>-site-caddy` 등에는 렌더할 때 `DOMAIN` 이 박혀 있어, 20 단계를 건너뛰고 `--only 30,50,60` 만 돌리면 블록이 바뀌지 않는다. 50 단계는 도구를 부른 뒤 주소를 다시 확인해 «성공» 대신 경고(전체 재적용 안내)를 낸다(x86 VM 실측으로 발견). 도메인을 바꿀 때는 `--only` 없이 전체를 다시 적용한다.
- **n8n**: 30 단계가 `n8n.env` 의 `N8N_HOST` 가 지금 값과 다르면 `N8N_HOST` 와, 옛 기본값(`https://<옛 N8N_HOST>/`)인 `N8N_EDITOR_BASE_URL`·`N8N_WEBHOOK_URL` 만 바꾼다(비밀·다른 키 불변, `n8n.env.bak.<시각>` 백업). 재기동은 40 단계 compose up 에 맡긴다.
- **Golden**: 60 단계가 회원이 쓰는 이미지(`GOLDEN_IMAGE`) 안 `<접두어>-site` 의 도메인을 읽어 다르면 경고와 재빌드 명령(킷 버전 이미지는 `GOLDEN_REBUILD=1 … --only 60`, 승격 이미지는 `golden rc`·`promote`)과 `member-update-all` 을 안내한다. 자동 재빌드는 하지 않는다.
- **동작이 바뀌는 점**: 판단은 저장한 상태(옛 DOMAIN) 없이 파일 내용으로 한다 — `site.env` 를 먼저 고친 뒤 update 하거나 `--resume` 해도 동작한다. 같은 도메인이면 도구를 부르지 않는다. 도구 실패는 경고(회원 ID·수동 명령)만 남기고 설치는 계속된다. 관리자가 직접 쓴 블록(표시 없음)은 건드리지 않는다.
- **문서**: OPERATIONS.md «도메인 바꾸기» — 절차, 자동/수동 표, 인증서 발급 한도.
- **확인한 것**: `tests/domain_change_193_test.sh`(가짜 도구로 바뀐 도메인·같은 도메인·첫 설치·도구 실패·n8n 세 키·Golden 경고 30건), 1.9.2 단계로 돌리면 실패(음성 대조).
- **확인 못 한 것**: 실제 서버·VM 에서의 재적용(Caddy reload·인증서 발급), compose 가 env_file 변경만으로 n8n 을 재생성하는지 실측, 옛 Golden(`<접두어>-site` 에 `DOM=` 줄이 없는 버전)은 경고가 나오지 않음, 앱 안 `APP_HOST` 등 앱 자체 설정, Paseo 페어링 링크.

### 문서 (1.9.3, 소규모 회사 도입)
- 새 문서 `docs/SMALL-COMPANY.md` «소규모 회사 시작 안내서» (14절): 대상·필요한 것·DNS(`@`·`*` 두 줄/호스트별 목록, `dig`)·포트(80·443·UDP 443·22·2022)·설치 직후 30분·공개 면 점검표·인증서 실패 대처·link 채널로 첫 회원 안내·회원 사용·백업·업데이트 순서·도메인 없이 쓰기·site.env 따옴표. 모두 코드(`50-caddy.sh`·`Caddyfile.tmpl`·`devmaru-install`·`00-preflight.sh`)와 기존 문서(FIREWALL·ONBOARDING·OPERATIONS)로 확인한 사실만 썼습니다.
- `docs/INSTALL.md` 정정: 포트 행·공유기 포워딩 행에 SSH 포트 추가, SFTP 2022 를 «선택·방화벽 적용 시 관리자 대역 밖 차단» 으로 FIREWALL.md 와 맞춤, DNS 최소 목록에 `ssh.` 추가(사전 점검이 보는 호스트는 도메인·포털·admin 뿐임을 명시), 킷 내려받는 곳을 GitHub 기본으로, 단계 수 12 → 22, 공인 인증서 실제 발급 확인(2026-12-07 맥 미니 Lima VM·arm64, 9개 이름 성공, LTE 접속; 접속자 IP 가 `::1` 로 보이는 한계) 반영, 사무실 안 접속(헤어핀 NAT) 안내.
- `README.md` 문서 표에 SMALL-COMPANY.md 한 줄.
- 확인 못 한 것: 회원 수별 사양, 헤어핀 NAT 동작, Let's Encrypt 현재 한도 값(일반 안내 기준 주당 50개), x86 서버에서의 acme 실제 발급.

### 🧪 확인한 것 · 못 한 것
- 시험 `mac_spike_fixes_test.sh`(14건)가 세 결함을 확인합니다. 수정 전 줄이 같은 조건에서 실제로 실패하는 것도 확인했습니다.
- 맥 미니(Apple M4 Pro, 48GB)의 Lima 가상 머신(Ubuntu 26.04.1 arm64, 6코어·24GiB)에서 1.9.2 로 설치해 본 결과(결함 3건 외): 22단계 통과(1046초), Golden 1.3.1 arm64 빌드, `golden selftest` 30/0, `golden canary` 24/0, `pg_bigm`·`pgvector` arm64 컴파일, `kordoc` OCR(한글·영문)·`markitdown`·Playwright Chromium 동작, 회원 4명 동시 부하(Chromium·메모리·CPU)와 맥 재부팅 후 자동 복구(Lima 자동 시작, 컨테이너 전부 정상). arm64 는 아직 «시험 중» 이라 사전 점검 경고는 그대로 둡니다.
- 못 한 것: 위 결함 수정 뒤 맥에서의 깨끗한 설치 재확인은 1.9.3 공개 전 확인 중입니다(이 절을 쓰는 시점에는 결과 없음). 맥 호스트의 SSH·LAN 으로 나가는 회원 컨테이너 연결을 막는 기능은 이번에 넣지 않았습니다(후속 과제).
- 포털: 시험 `portal_assembled_test.sh`(32건)가 네 페이지의 조각 0개·공통 CSS·파비콘·메뉴 현재 위치를 확인하고, 수정 전 트리에서는 실패하는 것도 확인했습니다. 못 한 것: 실제 서버(VM·맥)에 설치·업데이트해 브라우저로 본 확인은 하지 않았습니다(로컬 렌더 결과를 브라우저로 열어 본 것만).

---

## 1.9.2 — 2026-12-05 — 웹 관리 화면 폼 폭 정리 · 스크린샷 교체

> 화면(CSS·마크업)만 바뀝니다. **업데이트 뒤 회원 컨테이너를 다시 만들 필요가 없고**(`member-update-all` 불필요), 서버 설정·데이터·입력 이름·주소는 바뀌지 않습니다. 웹 관리 화면(`admin` 모듈)이 있는 서버에서만 보입니다.

### 🐛 고친 것
- 웹 관리 화면에서 폼 카드만 왼쪽에 좁게 남던 곳을 표와 같은 폭으로 맞췄습니다.
  - 접속 지역의 «웹(A)»·«서버 전체 변경» 폼은 위 표와 같은 폭입니다(1.9.1 에서 2열로 바꾸면서 최대 폭 52rem 을 남겨 오른쪽이 비던 것을 없앴습니다).
  - 입력이 둘 이상인 «회원 등록» 은 2열(좁은 화면은 1열)입니다.
  - 입력이 하나인 Golden «승격»·시스템 설정 «새 포트 계획 보기»·접속 지역 «되돌리기» 는 한 줄 배치입니다(입력이 남는 폭을 쓰고 버튼은 오른쪽).
  - «재확인» 은 로그인과 같은 가운데 카드로 바꿨습니다. 눌러서 여는 작업 상자는 연 폭을 30rem 으로 통일했고, 안내 문단 바로 뒤 작업 버튼 줄의 간격을 띄웠습니다.
- README·문서의 스크린샷 3장(`geo.png`·`geo-server.png`·`golden.png`)을 새 화면으로 교체했습니다.

### 🧪 확인한 것 · 못 한 것
- 시험 VM(LXD, Ubuntu 26.04 x86_64)에서 1.9.1 → 이 버전으로 `update --force`(22단계 통과) 뒤 실제 관리 화면을 폭 1280·400, 라이트·다크로 찍어 확인했습니다(회원 목록·상세·등록, 상태, 웹 공개, Golden, 서비스, 접속 지역, 시스템 설정, 재확인, 로그인). 화면 시험 7개 통과: admin-b1 39/0 · golden-ui 11/0 · service-ui 17/0 · service-apply 9/0 · geo-ui 83/0 · geo-server-ui 66/0 · admin-b2 34/0. 단위 시험의 마크업 단언을 5개 파일에 추가했습니다.
- 못 한 것: 접속 지역 «되돌리기»(확정 대기 상태)·시스템 설정 «진행 중인 변경» 상태의 실제 화면 캡처(단위 시험과 VM 화면 시험으로만 확인), 회원 등록 결과·진행 화면, 400px 다크는 핵심 화면만. 작업 상자 안 «한도 변경»(입력 3개)은 좁은 상자 그대로입니다. 전체 회귀 17개는 이번에 다시 돌리지 않았습니다(화면 외 코드는 바뀌지 않았고, 직전 1.9.1 에서 17/17).

---

## 1.9.1 — 2026-12-05 — Golden 1.3.1(ping 파일 capability 제거) · 신규 설치 NET_RAW 제거 · 회원 폴더 최상위 root 소유(5B) · uid-move apply · 지역 제한 화면 2열 · README 정리

> **업데이트 순서**: `sudo <접두어>-update` 뒤 **`sudo <접두어>-member-update-all`** 까지 이어 하세요(Golden 1.3.0 → 1.3.1, 회원 컨테이너 재생성 필요). 기존 서버의 NET_RAW 설정은 바뀌지 않습니다.

### 🔄 동작이 바뀌는 점
- **신규 설치는 회원 컨테이너에서 `NET_RAW` 를 뺍니다(`DEV_CAP_DROP_NET_RAW=1`).** 1.9.0 에서 기본 끔으로 미룬 이유(Golden 의 `/usr/bin/ping` 파일 capability 때문에 ping 이 실행되지 않음)를 Golden 1.3.1 에서 없앴습니다.
  - **기존 서버는 그대로입니다.** 키가 없으면 0(제거 안 함)으로 보고, `update` 는 `dev-container.env` 를 다시 쓰지 않습니다(1.9.0 신규 설치는 `0` 이 적혀 있어 역시 그대로). 켜려면 `member-update-all` 로 Golden 1.3.1 이 된 뒤 `DEV_CAP_DROP_NET_RAW=1` 로 바꾸고 다시 `member-update-all` — [OPERATIONS.md](docs/OPERATIONS.md).
  - `golden canary` 는 NET_RAW 를 뺀 상태에서도 ping 이 안 되면 이제 **FAIL** 입니다(1.9.0 은 INFO). 1.3.0 이하 Golden 에 `DEV_CAP_DROP_NET_RAW=1` 을 쓰면 canary 가 실패로 알려 줍니다.
- **`update`(와 설치)의 마지막 점검 단계가 `<접두어>-paseo-caddy-sync` 를 한 번 부릅니다.** 1.9.0 에서는 Paseo 직접 연결 블록의 지역 제한 import 가 `member-update-all` 때에야 붙었는데, 이제 `update` 직후 붙습니다. 어긋난 블록만 다시 쓰고(`caddy validate` 뒤 reload, 실패하면 그 블록을 되돌림) 실패해도 설치는 멈추지 않고 경고만 냅니다. 블록이 없으면 아무것도 하지 않습니다. 킷은 여전히 sync 타이머를 켜지 않습니다.

### ✨ 바뀐 것 — Golden 이미지 1.3.0 → 1.3.1
- `/usr/bin/ping` 의 파일 capability(`cap_net_raw=ep`)를 OS 업데이트 레이어 뒤에서 뺍니다(`setcap -r`). ping 은 비특권 ICMP 소켓(컨테이너 `net.ipv4.ping_group_range`, Docker 기본 `0 2147483647`)으로 동작합니다. 도구 버전은 1.3.0 과 같습니다.
- 회차 검사 `releases/1.3.1.checks`(1.3.0 판을 대신함): 1.3.0 항목 + «ping 에 파일 capability 없음» + «`--cap-drop NET_RAW`·비-root 로 `ping 127.0.0.1`».
- **원본 운영 Golden(0.6.5)에는 이 변경이 없습니다** — 운영 Golden 은 다음 운영 릴리스에서 반영이 필요합니다(후속 과제). 킷 Golden 은 이 한 단계만큼 운영과 다릅니다.

### 🐛 고친 것
- 시험 `crawlguard_test.sh` 의 Caddyfile 템플릿 비교 기준을 1.9.0 tarball 에서 1.8.4 tarball 로 바꿨습니다(최종 1.9.0 tarball 에는 이미 import 2줄이 있어 비교가 늘 실패했음 — 시험만의 문제).

### 🔒 회원 폴더 최상위 root 소유(5B) · uid-move apply/rollback

**동작이 바뀌는 점**
- **새로 설치하는 서버**는 회원 폴더 최상위 `/srv/<접두어>/users/<ID>` 가 `root:<접두어> 2750`(ACL: 회원·SFTPGo `r-x`, 마스크 `r-x`)입니다. 회원은 `workspace`·`agent-config`·`tmp`·`home-cache` **안쪽**에만 씁니다. 20 단계가 «회원 폴더 상위(users)가 아직 없는» 설치에만 `site.env` 에 `USERS_TOP_ROOT=1` 을 적고, 이 값이 user-add·SFTPGo 계정 생성·Samba 설정·doctor 의 기준입니다.
  - 파일 서비스(SFTPGo 웹·SFTP 2022)의 홈과 Samba `[homes]` 경로가 `users/<ID>/workspace` 입니다 — 회원이 보는 첫 화면이 workspace.
  - 회원이 SFTPGo·Samba·rootless docker 로 `workspace` 등을 이름 바꾸거나 링크로 바꿔치는 경로(설계 S3·S4·S8~S11, 재부팅 때 바인드 원본 바꿔치기 S10)가 닫힙니다.
- **기존 서버는 업데이트가 바꾸지 않습니다.** 새 명령 `sudo <접두어>-users-lock plan|apply|rollback <기록>` 으로만 바꿉니다. `apply` 는 계획을 보여 준 뒤 확인 문구 `users-lock` 을 다시 입력해야 실행하고(`--yes` 없음), SFTPGo 가 꺼져 있으면 바꾸지 않고 멈춥니다. 회원마다 «SFTPGo 홈 → 최상위 잠금» 순서로 바꾸고 진행 `[i/n]` 을 출력합니다. 실행 중인 개발환경·tmux 는 멈추지 않습니다(컨테이너에는 최상위가 마운트되지 않음).
- `<접두어>-users-lock enforce`: `USERS_TOP_ROOT=1` 인 서버에서 어긋난 것(이관 rsync·복원이 되살린 회원 소유 최상위, 옛 SFTPGo 홈)만 확인 없이 다시 맞춥니다. **업데이트(20 단계)가 매번 부릅니다** — `USERS_TOP_ROOT=1` 이 아니면 아무것도 하지 않습니다. 이관 안내 5-1(모드 교정)에도 추가.
- `<접두어>-access apply` 는 최상위 **소유자**를 보고 권한을 정합니다(root 소유면 `r-x`, 회원 소유면 예전 `rwx`) — 기존 서버에서 접근 정책 재적용이 권한을 바꾸지 않습니다.
- `doctor`: 회원 폴더 최상위 소유를 점검합니다 — `USERS_TOP_ROOT=1` 서버는 root 소유가 아닌 개수(→ `enforce`)와 최상위에 남은 회원 파일 개수를 경고, 그 밖의 서버는 «5B 미적용 — `users-lock plan`» 경고(기존 서버에서 업데이트 뒤 새 경고 1건이 생깁니다).
- 최상위에 이미 있던 회원 파일·폴더는 **옮기지 않습니다**. 바뀐 뒤 회원은 내용은 고칠 수 있지만 이름 바꾸기·삭제는 못 합니다. 옮기는 방법은 docs/ACCESS.md «최상위에 남은 파일».
- `<접두어>-uid-move apply <회원ID> [--uid N]` · `rollback <기록>` 추가(1.9.0 은 plan 만). 계획을 보여 준 뒤 **회원 ID 를 다시 입력해야** 실행합니다(`--yes` 없음). 순서: 사전 거부(컨테이너 밖 프로세스 — SSH 세션·rootless docker, tmux 작업 중, 새 uid 없음) → 그 회원 개발환경 정지(`running`·`restarting`) → 정지 뒤 **컨테이너 밖** 프로세스만 다시 확인(`usermod` 는 호스트 프로세스만 막고 다른 컨테이너 안 프로세스는 막지 않음 — sftpgo 등 uid 1000 으로 도는 다른 컨테이너는 멈추지 않음) → 바꿀 파일 목록 기록 → `usermod`·`groupmod` → 목록 파일 소유 변경(신뢰 폴더에서 O_NOFOLLOW 로 한 단계씩 — 중간 폴더 링크 바꿔치기를 따라가지 않음) → uid 1000 을 `<접두어>-files` 로 선점 → `access apply --all` → 개발환경 재생성·시작. `shared` 의 uid 1000 파일은 바꾸지 않고 개수만 출력합니다. 최근 24시간 백업이 없으면 경고. Samba 모듈이 있으면 apply·rollback 의 `usermod` 직후 Samba idmap 캐시를 비웁니다(`net -s <smb.conf> cache flush` — 캐시에 옛 uid 가 남으면 회원 Samba 로그인이 `NT_STATUS_LOGON_FAILURE`; 실패해도 멈추지 않고 경고·수동 명령 안내).
- 이관 안내: 옛 서버의 uid 1000 이 회원이면 이관 **전에 옛 서버에서** `uid-move apply` 로 먼저 옮기면 `mig-accounts.sh` 의 «uid 불일치» 정지를 피합니다.

**위험**
- 5B 적용 직후 회원의 웹 파일·SFTP·네트워크 드라이브 첫 화면이 바뀝니다(회원 안내 필요). 이미 연결된 Samba 드라이브는 다시 연결해야 새 경로가 보일 수 있습니다.
- 최상위에 회원 파일이 많은 서버는 사람이 정리해야 합니다(`doctor` 개수 경고).
- `users-lock enforce` 는 확인 없이 돕니다 — 단, `USERS_TOP_ROOT=1`(새 설치 또는 관리자가 `apply` 로 확인한 서버)에서만이고 변경마다 기록을 남깁니다.
- `uid-move apply` 는 그 회원의 개발환경을 재생성하는 동안 그 회원의 작업을 멈춥니다. rollback 은 apply **직후에만** 권장 — 그 사이 새로 생긴 파일은 새 uid 로 남습니다(개수를 알려 줌). **rollback 뒤 그 회원 개발환경은 뜨지 않을 수 있습니다** — Golden 이미지 안에 uid 1000 사용자가 있어 호스트 uid 1000 회원은 `useradd: UID 1000 is not unique` 로 초기화에 실패합니다. rollback 은 시작할 때 경고하고, 재생성이 실패하면 rc 1 로 알리되 호스트 uid·소유 복원은 유지하며 «새 uid 로 다시 apply» 를 안내합니다. 킷 밖 경로(회원이 호스트 다른 곳에 둔 파일, 외부 백업의 소유 정보)는 바꾸지 않습니다.
- 회원 uid 를 옮긴 뒤 그 회원은 공용 sticky 폴더(`/shared/workspaces`)에서 자기 옛 파일(uid 1000)을 지우지 못합니다.

**되돌리는 법**
- 5B(기존 서버): `sudo <접두어>-users-lock rollback /var/lib/<접두어>/users-lock/<시각>` — 기록(바꾸기 전 소유·모드 `tops.tsv`, 바꾼 최상위의 `getfacl` 출력 `tops.acl`, `site.env.bak`·`smb.conf.bak`, SFTPGo 옛 홈 `sftpgo.tsv`)대로 최상위 소유·ACL·모드, SFTPGo 홈, Samba 경로, `USERS_TOP_ROOT` 를 되돌립니다. 여러 번 실행해도 결과가 같습니다. 되돌린 뒤에는 업데이트의 `enforce` 가 다시 잠그지 않습니다(`USERS_TOP_ROOT` 가 지워지므로) — 단, 새 설치 서버(원래 `USERS_TOP_ROOT=1`)에서 `enforce` 기록을 되돌리면 표시가 남아 다음 업데이트가 다시 잠급니다.
- uid-move: `sudo <접두어>-uid-move rollback /var/lib/<접두어>/uid-move/<시각>` — 회원 ID 재입력. `<접두어>-files`(apply 가 만든 경우) 삭제 → `usermod -u 1000`·`groupmod -g 1000` → 기록(`files.jsonl`)의 원래 uid·gid 로 → 접근 정책 재적용 → 개발환경 재생성. 중간 실패 뒤에도 같은 명령으로 되돌립니다(이미 원래 값인 단계는 건너뜀).

**아직 확인하지 못한 것**(나머지는 아래 «확인한 것»에 VM 결과를 적었습니다)
- Paseo 앱 실기기 접속, rootless docker 를 쓰는 회원, `uid-move apply --uid N` 지정, apply 중간 실패 재현, 이미 연결돼 있던 Samba 드라이브가 설정을 다시 읽은 뒤 어떻게 보이는지.
- `uid-move` 가 uid 변경 직후 Samba idmap 캐시를 비우는 동작(`net cache flush`)은 가짜 `net` 으로만 시험했습니다 — VM 에서는 캐시를 수동으로 비운 뒤 로그인되는 것만 확인했고, 자동 호출 경로는 다시 확인하지 않았습니다. apply 방향에서 캐시의 옛 uid 가 다른 계정으로 풀려 세션 그룹이 섞일 가능성도 확인하지 못했습니다.
- 이전 문서의 «`setfacl --restore` 가 owner·group·setgid 를 되살리는지», «SFTPGo 홈을 workspace 로 바꾼 뒤 웹·SFTP·`/shared`», «Samba `[homes]` 쓰기», «`usermod` 가 컨테이너 정지 뒤 거부되지 않는지», «5B apply 중 실행 중 컨테이너가 멈추지 않는지» 는 VM 에서 확인했습니다(아래).

### 🖥️ 화면 · 문서
- 웹 관리 화면: 접속 지역 «웹(A)»·«서버 전체» 폼이 왼쪽 일부 폭만 쓰던 것을 2열 배치로 바꿨습니다(좁은 화면은 1열). 다른 폼은 그대로입니다.
- README: 설명 중심으로 위쪽을 다시 구성하고 스크린샷을 줄였으며, 깨진 문장·표·긴 줄과 낡은 문장(메일·SMB·보안 스캔)을 바로잡았습니다. `docs/ARCHITECTURE.md` 의 보안 스캔 문단도 현재 방식에 맞췄습니다.

### 🧪 확인한 것 · 못 한 것
- 시험 VM(LXD, Ubuntu 26.04 x86_64) — **1.8.4(회원 4명) → 1.9.1 업데이트**: Golden 1.3.1 빌드(포인터 1.2.2→1.3.1) · `dev-container.env` 에 `DEV_CAP_DROP_NET_RAW` 키가 생기지 않음(= 0) · `member-update-all` 뒤 회원 컨테이너 4개 `CapDrop` 비어 있음(동작 변화 없음) · 미리 만든 옛 Paseo 직접 연결 블록(지역 제한 import 없음)에 **`update` 직후** import 가 붙고 `caddy validate` 통과·Caddy active.
- 같은 VM 에서 `DEV_CAP_DROP_NET_RAW=1` 로 회원 4명 재생성: `CapDrop=[CAP_NET_RAW]`·PID 1 bounding set 에 net_raw 없음 · Golden ping 파일 capability 없음 · 회원 권한 `ping 127.0.0.1`(4명)·`ping 8.8.8.8` 성공 · 컨테이너 root 의 AF_PACKET raw 소켓 거부 · **`golden canary` PASS 24 · FAIL 0**(ping OK, canary 컨테이너도 NET_RAW 없음) · `golden selftest` 30·0 · `releases/1.3.1.checks` OK 31 · FAIL 0 · Playwright 1.65.2 `chromium.launch()` 로 페이지 열기·agent-browser 열기/snapshot · `codex sandbox` 명령 · `claude --version` · Paseo 데몬(4명) · kordoc `/health` 200·`kordoc-api health` · 회원 DB `psql select 1` · netiso 종단 시험(회원 A→B 앱 포트 차단·공용 도구 포트 허용·재생성·docker 재시작·off/apply) 54/0. 비교: Golden 1.2.2 는 `ping` 에 `cap_net_raw=ep` 가 있어 `--cap-drop NET_RAW` 에서 ping 이 126(실행 불가), 1.3.1 은 0.
- 같은 VM 에서 키를 원래대로(없음) 되돌리고 재생성 → `CapDrop` 비어 있음.
- **clean-26.04 깨끗한 설치**(1.9.1): `dev-container.env` 에 `DEV_CAP_DROP_NET_RAW=1` · Golden 1.3.1 처음부터 빌드 · canary PASS 24 · FAIL 0(NET_RAW 없음) · 기존 회귀 묶음 **17/17**(방화벽 SSH 포트·방화벽 off·내부망 웹 설치 2·접속 지역 B 2·TOTP 최초 등록·웹 화면 5·관리 핵심 2·백업 보관·초기 비밀번호 2). 방화벽 SSH 포트 시험 중 시험용 임시 스냅샷 때문에 시험 호스트 여유가 일시 31G 까지 내려갔다가 100G 로 돌아왔습니다.
- bubblewrap 의 `--unshare-net`(«loopback: Failed RTM_NEWADDR: Operation not permitted»)·`--unshare-user`(uid map 거부)는 **NET_RAW 를 뺀 상태와 뺀 적 없는 상태 모두** 같은 오류로 실패합니다 — 이번 변경과 무관한 기존 상태입니다(회원 컨테이너에 NET_ADMIN 이 없음). `codex sandbox` 는 두 상태 모두 동작합니다.
- **5B(회원 폴더 최상위 root 소유)**: 새 설치(최상위 `root:<접두어> 2750`·ACL)·기존 서버 `users-lock apply`·`enforce`·`rollback` 왕복, 적용 상태에서 SFTPGo(웹·SFTP)·Samba 드라이브·5A sftp(컨테이너 안)·tmux·Paseo 프로세스 정상, 이관 모의(rsync 로 회원 소유 최상위가 되살아난 상태 → `enforce` 로 복구).
- **uid-move**: files 모듈 서버(sftpgo 가 uid 1000 으로 도는 상태)에서 `apply` 성공 · `restarting` 상태 회원도 정지 후 새 uid 로 재생성·기동 · 다른 회원 개발환경·sftpgo 무중단 · `rollback` 왕복 · rollback 뒤 다시 `apply` 로 정상 복귀. rollback 은 Golden 이미지의 uid 1000 사용자와 겹쳐 그 회원 개발환경이 뜨지 않을 수 있어(실측) 시작할 때 경고하고 «새 uid 로 다시 apply» 를 안내합니다. rollback 뒤 Samba 로그인 실패(idmap 캐시)는 `net cache flush` 로 풀리는 것을 확인해 자동 처리로 넣었습니다.
- **화면 2열**: 접속 지역 폼이 1280px 에서 2열·400px 에서 1열, 라이트·다크 모두 확인.
- 못 한 것(5B·uid-move·화면): 실제 Paseo 앱(기기) 접속 · rootless docker 를 쓰는 회원의 uid-move · `uid-move apply --uid N` 지정 · apply 중간 실패 재현 · 이미 연결돼 있던 Samba 드라이브의 동작 · **Samba 캐시 자동 비우기는 가짜 `net` 으로만 시험했고 VM 에서 다시 확인하지 않았습니다.**
- 못 한 것: 로그인한 Claude Code 의 샌드박스 명령 실행(계정 없음 — bwrap 결과는 위와 같음) · 실제 Paseo 앱 접속 · arm64 빌드 · `golden rc` 전체 흐름 · 1.9.0 신규 설치(`=0` 이 적힌 서버)에서의 1.9.1 업데이트(코드상 `mk` 가 기존 파일을 다시 쓰지 않음을 시험으로 고정) · 운영 Golden(0.6.5)에 같은 변경 반영.

---

## 1.9.0 — 2026-12-04 — Golden 1.3.0 · sftp 를 개발환경 안으로 · 앱·Paseo 지역 제한 · 크롤링 방어(선택) · 재부팅 점검

> **업데이트 순서**: `sudo <접두어>-update` 직후 **`sudo <접두어>-member-update-all`** 까지 이어 하세요. 새 Golden 이미지와 sftp 경로 변경은 회원 컨테이너를 다시 만들어야 적용됩니다(작업 중인 회원은 `--check` 로 먼저 확인).

### 🔄 동작이 바뀌는 점
- **회원의 SFTP 가 개발환경(컨테이너) 안에서 돕니다.** 회원의 `sftp`(와 OpenSSH 9 이상 `scp` 기본)가 호스트 `sftp-server` 대신 `member-shell --sftp` → 컨테이너 안 `/usr/lib/openssh/sftp-server` 로 갑니다. 호스트 파일시스템 전체 읽기·`/tmp` 쓰기가 이 경로에서 사라집니다. 회원이 보는 경로가 **`/workspace`·`/home/<ID>`(컨테이너 시점)** 로 바뀌고, 컨테이너가 꺼져 있으면 sftp 가 안 됩니다. Golden 에 `openssh-sftp-server` 를 넣었고 끄는 설정은 없습니다. sudoers 에 `member-shell --sftp` 한 항목이 추가됩니다.
  - **옛 Golden 컨테이너에서는 sftp 가 실패**하며 호스트 sftp 로 되돌아가지 않습니다(`update` 와 `member-update-all` 사이). 도구는 «개발환경 갱신이 필요합니다» 를 내지만 sshd 가 subsystem 의 stderr 를 버리므로 **회원 화면에는 «Connection closed» 로만** 보입니다.
  - 파일 서비스(SFTPGo, 포트 2022)는 바뀌지 않습니다. `users/<ID>` 최상위 root 소유화는 이번 범위가 아닙니다.
- **앱·Paseo 주소에도 웹 접속 지역 제한이 걸립니다.** `<접두어>-app-sync`(앱)·`<접두어>-paseo-caddy`(Paseo 직접 연결)가 만드는 블록이 `<접두어>_geo` 스니펫을 import 하지 않아, 지금까지는 `geo set web kr` 을 해도 앱·Paseo 주소는 제한되지 않았습니다. 이제 기본으로 같은 제한이 걸리고, 앱·Paseo 만 풀려면 `site.env` 에 `GEO_APPS=0`(사이트·포털 제한은 그대로, `update` 때 보존).
  - 기존 블록 반영: 앱은 `app-sync`(1분 타이머)가 import 유무까지 비교해 다시 씁니다. **Paseo 블록은 `member-update-all` 때 또는 `sudo <접두어>-paseo-caddy-sync` 를 실행할 때** 다시 써집니다(킷은 `paseo-caddy-sync` 타이머를 켜지 않습니다).
- **개인 프로젝트 작업공간의 기본 «관리자 ACL» 대상**(`<접두어>-workspace-create`)이 원본 운영 계정 이름 리터럴이던 것을 **이 서버의 관리자 계정(`ADMIN_USER`)** 으로 고쳤습니다(`AI_WS_ADMIN_USERS` 로 지정하면 그 값). DR 백업 안의 `operator/crontab-<관리자>.txt`·`home-<관리자>/` 이름도 관리자 계정 이름을 씁니다(복원 도구는 이 이름을 읽지 않음). 릴리스 점검(`check-release.sh`·export 잔여 검사)이 앞뒤에 `-` 가 붙은 이름까지 잡도록 넓혔습니다.
- **회원 컨테이너 사이 IPv6 프레임 차단**: `<접두어>-netiso` 의 nft 체인 첫 규칙으로 `ether type ip6 drop` 을 넣었습니다(ARP 는 통과). 이 표는 bridge 계열이라 **이 호스트의 모든 브리지**(LXD·libvirt 포함)에 걸립니다 — 킷 전용 서버가 아니면 다른 브리지의 IPv6 가 끊기지 않는지 확인하세요. `update` 의 netiso apply 로 적용(nft 원자 교체, 컨테이너 재시작 없음), 되돌리기는 이전 킷의 `<접두어>-netiso apply` 또는 `<접두어>-netiso off`.
- 웹 관리·Caddy: Caddyfile 템플릿에 crawlguard 조각 import 2줄이 생깁니다(모듈이 꺼져 있으면 «아무것도 안 하는 기본 형태» 라 동작은 같음).

### ✨ 바뀐 것 — Golden 이미지 1.2.2 → 1.3.0
- 회원 개발환경(Golden) 이미지의 도구를 올렸습니다. `<접두어>-update` 가 새 이미지 `<접두어>-dev:1.3.0` 을 빌드하고(수십 분, 인터넷 필요) 포인터를 옮깁니다. 회원 컨테이너는 `member-update-all` 로 재생성할 때 새 이미지를 씁니다.

| 도구 | 1.2.2 | 1.3.0 |
|---|---|---|
| Paseo | 0.16.0 | **0.19.1** |
| Claude Code | 2.1.326 | 2.1.336 |
| Codex | 0.169.0 | 0.173.0 |
| Vercel CLI | 65.16.0 | **68.6.0**(메이저 3회) |
| Antigravity(`agy`) | 1.5.9 | 1.5.23 |
| gh · glab | 2.104.0 · 1.130.0 | 2.106.0 · 1.135.0 |
| pnpm · uv · Bun | 12.21.0 · 0.13.8 · 1.4.4 | 12.26.0 · 0.13.12 · 1.4.5 |
| Node.js(deb) | 24.22.3 | 24.23.0 |
| Playwright | 1.65.1 | 1.65.2 |
| lxml · XlsxWriter | 6.1.3 · 3.3.1 | 6.2.1(보안 수정) · 3.3.5 |
| agent-browser | 0.43.0 | 0.45.0 |
| archify 스킬 | 3.2.0 | 3.3.4 |
| ui-ux-pro-max 스킬 묶음 | `e59ff37` | `eceaaca` |
| Superpowers · ponytail · effective-html | 7.0.2 · 5.3.3 · `5ce160a` | 그대로 |
| openssh-sftp-server | 없음 | **추가**(회원 sftp 용) |

- 바이너리 sha256 은 x86_64 값이 원본 운영 환경에서 검증된 값과 같음을 직접 내려받아 확인했고, arm64 값(gh·glab·Antigravity·agent-browser)은 직접 내려받아 계산한 뒤 업스트림 체크섬 파일(gh·glab)·GitHub 릴리스 digest(Antigravity·agent-browser)와 대조했습니다.
- 이미지 안 정리: 옛 Antigravity ACP 정리 스크립트(`<접두어>-paseo-agy-acp-cleanup`, 이미지에는 들어가지 않던 파일)를 소스에서 뺐습니다. Node 버전은 `NODEJS_DEB_VERSION` 하나에서 파생합니다(`ARG NODE_VERSION` 없음 — `golden check`·`selftest` 도 이에 맞춤).
- Golden 도구: `selftest` 에 사무 문서 도구(LibreOffice·한글 글꼴) 확인, `canary` 에 한글 pptx→pdf 변환·`ping (회원 권한)`·`sftp-server` 확인과 ping 파일 capability 진단(INFO)이 생겼습니다. 회차 검사 `releases/1.3.0.checks` 가 도구 버전(= Dockerfile ARG) · Core 스킬 22개 · 회귀 방지(ACP·memory 스킬·옛 Superpowers 경로) · tmux 트루컬러 · agent-browser 스모크 · Paseo 도구 설정 보존을 봅니다(옛 `1.2.0.checks` 는 뺐습니다).

### ✨ 추가
- **선택 모듈 `crawlguard` — 크롤링·스캔 방어(기본 꺼짐).** 켜면 **monitor(기록만)** 로 시작하고, **72시간 이상** 지난 뒤 사람이 `<접두어>-crawlguard mode enforce` 로 올립니다. IP 별 nft 연결 한도·접근 로그 판정·자동 차단(10분→1시간→6시간→24시간, nft 만 써서 Caddy reload 없음)·접근 로그 UA 기록·스캐너 경로/악성 UA 403(enforce)·모든 호스트 `robots.txt` 에서 AI 학습 크롤러 거절. 자동 면제는 `ADMIN_USER` 의 SSH 로그인 IP 뿐입니다. 설명: [docs/CRAWLGUARD.md](docs/CRAWLGUARD.md).
  - 새 설치 단계 `57-crawlguard.sh`: 설정·허용 목록 생성(있으면 보존 — update 가 enforce 를 monitor 로 되돌리지 않음) → `apply` → 타이머·부팅 유닛. 모듈을 빼고 설치기를 다시 실행하면 끕니다(조각을 기본 형태로, 설정·상태는 남김).
  - `/etc/<접두어>/apps/index-allow.list` 에 적은 앱만 앱 주소의 `X-Robots-Tag: noindex` 를 빼고 API·웹훅 경로에만 noindex 를 둡니다(목록 파일이 없으면 `app-sync` 생성물은 이전과 바이트 단위로 같음).
  - `<접두어>-crawlguard status` 는 모듈이 꺼져 있으면 «모드: 꺼짐» 을 보여 줍니다. `doctor` 는 모듈이 켜져 있을 때만 모드·nft 표·타이머·조각 일치·부팅 유닛을 «경고» 로 점검합니다.
  - 한계: 판정은 443 접근 로그만 보고, 공용 NAT 뒤 사용자는 합산됩니다. 검색엔진 공식 IP 예외·지역 제한(geo)과의 결합은 없습니다.
- **`doctor` 재부팅 대비 점검 R1~R8**(읽기 전용, **전부 «경고»** — 설치(90 단계)·fleet 상태가 «실패» 로 바뀌지 않음): 재부팅 필요(`/var/run/reboot-required`) · 재시작 정책이 없는 실행 중 컨테이너(회원 컨테이너는 이름 없이 개수만) · 부팅 복원 유닛(netiso·geo-server·crawlguard-nft)과 docker·containerd·caddy·ssh 의 enabled · 실패한 systemd 유닛. NVIDIA GPU 가 있는 서버에서만 드라이버 모듈↔라이브러리 불일치, CDI 사양↔설치된 드라이버, 영향받는 GPU 컨테이너 수를 추가로 봅니다. `nftables.service` 가 켜져 있으면 표가 사라진다는 경고는 geo(서버 전체)·crawlguard 점검에 있습니다. 설치 직후 apt 가 만든 `reboot-required` 때문에 «통과 (경고 N)» 의 N 이 늘 수 있습니다(실패 아님).
- **`<접두어>-uid-move plan [<회원ID>] [--json]`**(읽기 전용): 호스트 uid 1000 이 회원이면 파일 서비스(SFTPGo, uid 1000)의 ACL 이 곧 그 회원의 권한이 되어 전원 데이터에 접근할 수 있습니다(`doctor` 가 경고하고 이 명령을 가리킴). uid 1000 의 주인, 옮길 때의 새 uid 후보, 트리별(`/home`·`users`·`nvme/members`) 바꿀 파일 수, 공용의 uid 1000 파일 수, 호스트 프로세스, 컨테이너 상태를 보여 줍니다(파일 내용은 읽지 않음). **uid 를 실제로 옮기는 apply·rollback 은 없습니다**(대상 서버가 확인된 뒤 별도 릴리스). 옛 서버를 `migrate-live` 로 옮기기 전 확인용으로도 씁니다.
- 회원 컨테이너 `NET_RAW` 제거 설정 `DEV_CAP_DROP_NET_RAW`(아래 «NET_RAW 는 기본으로 끔» 참고).

### 🐛 고친 것
- 회원 삭제 수명주기 유닛(`<접두어>-member-lifecycle.service`)에서 `User=root` 줄을 지웠습니다. 1.8.4 의 관리 도우미 유닛과 같은 조합(`User=root` + `NoNewPrivileges` + `Protect*`)이라 CAP_SETUID 를 잃는 잠재 결함이었습니다(지금 이 유닛이 부르는 도구는 uid 를 바꾸지 않아 실제로 깨진 곳은 없었습니다). 시스템 유닛의 기본값이 root 라 동작은 같습니다.
- 1.8.3·1.8.4 의 «도우미에 CAP_SETUID 없음» 이라는 소스 주석을 사실(원인은 `User=root` 명시와 `NoNewPrivileges`·`Protect*` 의 조합, 1.8.4 에서 해결)대로 고쳤습니다(동작 변화 없음).
- 앱·Paseo 블록의 지역 제한 누락, 공개본의 운영 계정 이름 누출(위 «동작이 바뀌는 점»).

### ⚠️ 알아 둘 것
- **NET_RAW 는 기본으로 끔(`DEV_CAP_DROP_NET_RAW=0`).** 1.8.3 에서 예고한 `--cap-drop NET_RAW`(컨테이너 root 를 얻은 사람이 AF_PACKET 으로 ARP 를 속이는 길을 닫는 한 겹)는 코드와 설정 키(`/opt/<접두어>/config/dev-container.env`)만 넣고 **기본값은 제거하지 않음**으로 두었습니다. 시험 VM 에서 Golden 의 `/usr/bin/ping` 에 파일 capability `cap_net_raw=ep` 가 있어, NET_RAW 를 빼면 회원 권한에서 ping 이 **실행 자체가 안 되고**(`DEV_PING_GROUP_RANGE` 의 비특권 ICMP 소켓 보완도 소용없음) canary 가 실패했기 때문입니다. 키가 없는 기존 서버는 0 으로 보아 동작 변화가 없고, 신규 설치는 0 을 적습니다. `1` 로 켜면 회원 컨테이너·canary 가 `--cap-drop NET_RAW` 로 만들어지고(재생성 때 적용) canary 는 ping 실패를 FAIL 대신 «INFO»(알려진 한계)로 알려 줍니다. **켜려면 Golden 에서 ping 의 파일 capability 를 먼저 없애야 합니다** — 다음 릴리스(1.9.1) 과제로 Golden Dockerfile 에 `setcap -r /usr/bin/ping` 을 넣고(비특권 ICMP 는 `DEV_PING_GROUP_RANGE` 로) 기본값을 다시 정하는 안을 검토합니다. netiso(회원 컨테이너 사이 L3 차단)는 그대로 동작합니다.
- **Paseo 0.19 — 릴레이 접속 보호 모드가 기본으로 켜집니다.** 재전송 방지 보호를 협상하지 못하는 오래된 Paseo 앱(0.13 이전)은 릴레이 접속이 거절됩니다. 접속이 안 되면 앱을 최신으로 올리세요.
- **Paseo 0.19 — 페어링 링크(QR)가 한 번 바뀝니다**(보호 모드 표시가 링크에 들어감). 데몬 키는 그대로라 그 뒤로는 다시 고정됩니다. 이미 연결된 기기가 새 링크 없이 계속 붙는지는 확인하지 못했습니다. 재생성 뒤 접속이 안 되는 회원에게는 웹 관리 화면 «페어링 갱신»(또는 `<접두어>-paseo-pair-create`)으로 새 링크를 전달하세요.
- **Paseo 0.19 — Paseo 도구가 업스트림 기본값대로 «켜짐»** 입니다. 에이전트 세션에 «다른 에이전트 만들기·메시지·예약» 같은 Paseo 도구가 붙어 토큰 사용이 늘고 동작이 달라질 수 있습니다. 이미지는 이 설정 키를 쓰지 않으며(이전 이미지로 되돌려도 남는 설정 없음), 회원이 `paseo daemon config set daemon.mcp.injectIntoAgents false` 로 끈 값은 유지됩니다. 원본 운영 환경이 다음 회차에 사용량·동작을 점검한 뒤 기본값을 다시 정하면 킷도 따를 예정입니다.
- Paseo 0.19.1 에는 «Claude Code 버전을 알아내지 못한 드문 경우 MCP 설정(인증 헤더 포함)이 프로세스 인자로 넘어가 같은 컨테이너의 `ps` 로 보일 수 있는» 문제의 수정이 아직 없습니다(이 이미지의 Claude Code 는 버전을 정상으로 알려 줍니다).
- 사용법이 바뀐 도구(릴리스 노트 요약 기준): Vercel `env pull` 이 기록 줄을 남기고 다른 프로젝트에서 받은 파일이면 나머지 변수를 지움 · `.vercel` 이 링크면 오류 · Claude Code `--allowedTools`/`--tools` 는 쉼표로 구분한 한 값 · agent-browser 0.44+ 는 알 수 없는 플래그 거부·빈 `AGENT_BROWSER_ALLOWED_DOMAINS` 오류 · pnpm 12.23 의 variant 관련 호환성 변경 · Antigravity 헤드리스 `--conversation` 에 없는 ID 를 주면 오류.
- **archify 라이선스가 MIT 에서 Apache-2.0 으로 바뀌었습니다**(v3.3.0 부터, 아카이브에 이전 MIT 사본 동봉). `THIRD_PARTY.md` 를 맞췄습니다.
- 이미지 안 `kordoc-api` 헬퍼와 kordoc 스킬은 바꾸지 않았습니다(킷의 kordoc 서비스가 API 1.11 이라 1.12+ 기능을 안내하지 않으려고). `<접두어>-publish` 스킬의 «앱 5개» 도 킷 기본값(`max_apps` 5)에 맞춰 그대로입니다.
- 서버의 `golden/upstream/` 에 옛 버전 재료 파일(예: `archify-v3.2.0.zip`)이 남아 있어도 빌드에 쓰지 않습니다. 디스크가 아까우면 지워도 됩니다(`fetch-upstream.sh` 가 필요한 것을 다시 받습니다).

### 🧪 확인한 것 · 못 한 것
- 시험 VM(LXD, Ubuntu 26.04 x86_64)에서 확인 — Golden: 깨끗한 설치에서 Golden 1.3.0 실제 빌드(약 8분) · 1.8.4 → 1.9.0 업데이트(새 이미지 빌드·포인터 이동) 뒤 `member-update-all` 로 회원 4명 재생성 · `releases/1.3.0.checks`(29 OK) · `golden selftest`(30/0) · `golden canary`(20/0, 한글 pptx→pdf·MCP 3종 연결 포함) · 수명주기 유닛 `User=` 없음·`systemctl start` 성공 · 페어링 링크가 Paseo 0.19 뒤 첫 재발급에서 한 번 바뀌고 그다음 재발급에서는 같음.
- 시험 VM 에서 확인 — 나머지: 1.8.4 → 1.9.0 업데이트 뒤 Caddyfile 은 crawlguard import 2줄만 추가·`caddy validate` 통과 · netiso 표에 `ether type ip6 drop` · doctor 재부팅 점검·crawlguard·`uid-move plan` 의 VM 시험 묶음 통과 · 옛 Golden 에서 sftp 실패(호스트로 되돌아가지 않음) → `member-update-all` 뒤 sftp 의 작업 폴더가 `/workspace` · 기존 앱·Paseo 블록에 지역 제한 import 가 붙고 외부 대역에서 앱 403 · `GEO_APPS=0` 이 `update` 뒤에도 보존 · `workspace-create` 의 ACL 이 관리자 계정으로 · 기존 회귀 묶음 17/17.
- NET_RAW 기본값을 0 으로 바꾼 뒤 시험 VM 재시험: 1.8.4 → 1.9.0 업데이트·Golden 1.3.0 빌드·`member-update-all`(회원 4명) 뒤 회원 컨테이너 4개 모두 `CapDrop` 비어 있음 · 회원 권한 ping 성공 · `golden canary` PASS 24 · FAIL 0(`ping (회원 권한)` OK) · `crawlguard status` 가 «모드: 꺼짐» · doctor 통과(경고는 canary 컨테이너의 재시작 정책 1건). Paseo 블록의 지역 제한 import 는 `update` 직후가 아니라 `member-update-all` 뒤에 붙음을 확인했습니다. `DEV_CAP_DROP_NET_RAW=1` 로 켜면 회원 컨테이너·canary 가 `CAP_NET_RAW` 를 빼고 만들어지고, 회원 권한 ping 은 실패하며 canary 는 그것을 INFO 로 알리고 FAIL 0 · 키를 지우고 재생성하면 원래대로 돌아옴.
- 못 한 것: 실제 Paseo 앱(휴대폰·데스크톱)으로 릴레이 접속·기존 연결 유지 확인, arm64 빌드, `golden rc` 전체 흐름(빌드는 설치 단계로, selftest·canary·checks 는 따로 돌림), 실제 해외 IP·실제 크롤러 트래픽으로 crawlguard 판정, LXD·libvirt 브리지가 함께 있는 킷 외 서버에서 IPv6 차단 영향, NVIDIA GPU 서버에서 doctor GPU 항목, `uid-move` 의 apply(없음).

---

## 1.8.4 — 2026-12-04 — 웹 «앱» 기능 복구

### 🐛 고친 것
- **웹 관리 화면 «웹 공개 → 앱» 의 중단·중단 해제·운영 지정·해제가 서버의 모든 앱 공개 주소를 내리던 문제(1.8.0 부터)**: 버튼을 누르면 도우미가 부르는 `app-sync` 가 회원 폴더를 읽지 못해(`setpriv: setresuid failed: Operation not permitted`) 앱이 하나도 없는 것으로 보고 모든 앱의 공개 주소를 내렸다가, 약 1분 뒤 타이머가 복구했습니다. 화면에는 «완료»로 보였습니다. 원인은 관리 도우미 유닛에 `User=root` 를 명시한 것이 `NoNewPrivileges`·`Protect*` 설정과 겹쳐 도우미의 CAP_SETUID 가 빠진 것입니다. 그 줄을 지웠습니다(도우미는 기본값으로 그대로 root 로 돕니다).

### ⚠️ 알아 둘 것
- 1.8.3 변경 내역의 «`NoNewPrivileges`·`Protect*` 때문에 도우미에 CAP_SETUID 가 없다» 는 진단은 절반만 맞았습니다. 실제 방아쇠는 `User=root` 명시였습니다. 1.8.3 의 링크를 따라가지 않는 방식(`<접두어>-safedir.py`·`<접두어>-fdacl.py`) 자체는 그대로 유효합니다.
- 업데이트 때 관리 도우미 유닛이 다시 쓰이고 재시작됩니다(관리 화면이 잠깐 끊깁니다).
- 회원 삭제 수명주기 유닛도 같은 조합(`User=root`·`NoNewPrivileges`)이지만, 호스트에서 uid 를 바꾸는 도구를 부르지 않아 이번에 바꾸지 않았습니다.

---

## 1.8.3 — 2026-12-02 — 보안 보강(회원 → root 경로 차단 · 회원 간 네트워크 격리 · 설정 보존)

> ⚠️ **보안 업데이트 — 모든 서버에 권장합니다.** 회원(또는 회원 컨테이너를 장악한 사람)이 root 권한을 얻을 수 있던 경로를 닫았습니다. 업데이트 전에 `/etc/<접두어>/site.env` 를 백업해 두세요(아래 «설정 보존» 참고).

### 🔒 보안
- **회원 → root 권한 상승 차단(치명)**: 이전에는 `/opt/<접두어>`·`/srv/<접두어>` 가 회원 그룹 쓰기(2775)여서, 회원이 SFTP 로 `/opt/<접두어>/scripts` 를 바꿔치기해 `sudo` 로 허용된 `member-shell` 을 root 로 실행시킬 수 있었습니다(시험 VM 에서 재현). 이제 `/opt/<접두어>` 는 `root:root 0755`, `/srv/<접두어>` 와 `users`·`public`·`services` 는 `2755`, 회원 공용 `shared` 만 `3775`(sticky)입니다. `<접두어>-update` 가 기존 서버의 모드를 고칩니다.
- **심볼릭 링크 추종 차단**: 회원이 자기 폴더를 링크로 바꿔 root 도구(접근 정책 적용·Golden 갱신·회원 갱신·워크스페이스 생성 등)가 엉뚱한 대상에 권한을 걸게 하는 경로를 막았습니다. root 도구는 링크를 따라가지 않는 방식(경로를 `O_NOFOLLOW` 로 한 단계씩 열어 fd 로만 폴더 생성·소유 변경·ACL 적용 — 새 `<접두어>-safedir.py`·`<접두어>-fdacl.py`)으로 회원 폴더를 다룹니다. 웹 관리 화면의 도우미(CAP_SETUID 가 없는 환경)에서도 동작하도록 uid 를 바꾸는 명령은 쓰지 않습니다.
- **회원 컨테이너끼리 통신 차단**: 같은 Docker 네트워크의 다른 회원 컨테이너(앱·Paseo 포트 등)로 인증 없이 닿던 문제를 새 `<접두어>-netiso`(nftables bridge 표)로 막았습니다. 공용 도구(kordoc·markitdown·crawl4ai·postgres)는 고정 IP·포트로만 허용합니다. 업데이트 때 이 서비스 컨테이너들이 고정 IP 로 **잠깐 재시작**됩니다(회원 컨테이너는 재시작되지 않음). 문제가 있으면 `sudo <접두어>-netiso off`.
- **관리 화면 step-up 강화**: 초기 비밀번호·페어링 링크를 내주는 «회원 등록»·«안내 링크 발급»·«페어링 갱신» 이 인증 코드(재인증)를 요구합니다. 로그인 직후에는 새 코드가 나올 때까지(최대 30초) 기다려야 할 수 있습니다. 내려받기 허가 시간은 1시간에서 10분으로 줄었습니다.
- **페어링 파일**: 기본 권한을 `0600 root:root` 로 했습니다(n8n 전달 채널을 쓸 때만 그룹 읽기 유지).
- **`doctor` 검사 추가**: root 로 실행되는 경로 체인이 회원 쓰기 불가인지, 최상위 폴더의 그룹/기타 쓰기, netiso 표 상태, 호스트 uid 1000 이 회원인지.
- 호스트 uid 1000 은 SFTPGo 컨테이너용 ACL 에 쓰이므로, 비어 있으면 잠긴 서비스 계정 `<접두어>-files` 가 선점해 회원이 받지 못하게 합니다.

### 🐛 고친 것
- **`update` 가 설정을 지우던 문제(1.8.0 부터)**: `<접두어>-update` 가 설치기를 다시 돌릴 때 `site.env` 를 목록에 있는 키만으로 새로 써서, 관리 화면·CLI 로 설정한 **접속 지역 제한(`GEO_*`)과 백업 보관일(`BACKUP_RETENTION_DAYS`)이 지워졌습니다.** 이제 목록 밖 키를 보존합니다(비밀로 보이는 키는 제외). 1.8.0~1.8.2 에서 이미 업데이트했다면 설정이 기본값으로 돌아갔을 수 있으니 **접속 지역과 백업 보관일을 다시 확인**하세요(복구 방법: `docs/OPERATIONS.md`).
- 이관 안내에 모드 교정 단계를 넣었습니다(옛 서버의 2775 모드가 따라오지 않게).
- 회원 한 명의 준비 단계가 실패해도 `member-update-all`·`member-runtime-recreate-all` 이 나머지 회원 처리를 계속합니다(끝에 실패 목록).

### ⚠️ 알아 둘 것
- 호스트 SFTP 가 회원 uid 로 호스트 파일시스템을 읽고 쓰는 구조 자체와, `users/<ID>` 의 root 소유화는 이번에 바꾸지 않았습니다(후속 과제).
- netiso 는 컨테이너 root 의 `CAP_NET_RAW`(ARP 스푸핑)까지는 막지 못합니다. IPv6 차단(`ether type ip6`)과 `--cap-drop NET_RAW` 는 영향 확인 후 적용할 예정입니다.
- 이미 uid 1000 이 회원인 기존 서버는 uid 1000 문제가 고쳐지지 않습니다(`doctor` 가 경고).
- 홈 최상위가 root 소유인 옛 설치는 새 방식에서 거부됩니다(`member-update-all` 은 그 회원을 건너뛰고 끝에 목록을 알립니다).
- 웹 관리 화면의 «앱» 기능(목록·종료·유지)은 호스트에서 회원 uid 로 내려가는 `app-sync` 를 부르는데, 관리 도우미 환경(CAP_SETUID 없음)에서는 동작하지 않을 수 있습니다(1.8.0 부터. 아직 실제 앱으로 확인하지 못했고 후속 과제입니다). → 1.8.4 에서 고침

---

## 1.8.2 — 2026-11-30 — arm64 준비(미시험)

### ✨ 새로 생긴 것
- **arm64 (Apple Silicon·Ubuntu arm64) 준비**: Golden 이미지가 gh · glab · Antigravity · agent-browser 를 빌드하는 머신의 아키텍처에 맞게 받습니다(x64 로 고정돼 있었음). arm64 자산의 sha256 은 직접 내려받아 확인했습니다. x86_64 는 값·동작이 그대로입니다.

### ⚠️ 알아 둘 것
- **arm64 는 시험하지 않았습니다.** 설치기는 arm64 에서 경고를 내고 `DEVMARU_FORCE=1` 이 있어야 진행합니다. 실제 arm64 빌드·selftest·canary 는 아직 해 보지 못했습니다.
- `golden-rc` 로 Antigravity 를 올리면 arm64 용 `ANTIGRAVITY_URL_ARM64`·`ANTIGRAVITY_SHA256_ARM64` 는 자동으로 올라가지 않습니다(빌드의 버전 검사에서 실패하므로 조용히 어긋나지는 않음).

---

## 1.8.1 — 2026-11-30 — 초기 비밀번호 만료·재발급 · 백업 보관 정책

### ✨ 새로 생긴 것

- **초기 비밀번호 만료·재발급.** 회원의 초기 비밀번호를 **`INITIAL_PASSWORD_DAYS`(site.env, 기본 7일 · 0=끔 · 허용 0·1~90)** 안에 바꾸지 않으면 **비밀번호 로그인만** 잠급니다(`passwd -l` — 계정 잠금 `usermod -L`·계정 만료 `chage -E` 는 쓰지 않습니다. **컨테이너(Paseo·`docker exec`)·Paseo 앱은 영향이 없고, 비밀번호를 한 번이라도 바꾼 회원은 SSH 키·sftp 도 그대로**(비밀번호 로그인만 거부)입니다. **단 한 번도 안 바꾼 회원(만료로 잠기는 대상 전부)은 잠금 전에도 호스트 SSH 가 «비밀번호 변경 요구» 단계에서 막혀 있고, 잠금 뒤에는 변경이 안 되어 재발급 전까지 호스트 SSH 접속이 안 됩니다** — 잠기면 호스트 SSH 는 재발급 후 새 임시 비밀번호로 첫 로그인해 변경해야 다시 쓸 수 있고, Paseo 만 쓰면 영향 없습니다). 이미 비밀번호를 바꾼 회원·관리자·에이전트 계정·정지/삭제 중 회원은 제외하고, 잠금 사유·시각을 기록합니다(멱등).
  - 새 CLI `<접두어>-member-password status [<ID>] [--json]`(사용 전 N일 남음 / 만료됨(잠금) / 변경됨 / 제외, 만료 임박 목록) · `reset <ID>`(새 임시 비밀번호 + `chage -d 0` + 잠금 해제 + 기한 새로 시작 + 새 1회 열람 링크 — 새 비밀번호는 **터미널에 한 번만** 표시되고 로그·감사·상태 파일에 남지 않음) · `expire`(일일 타이머 `<접두어>-member-password-expire.timer` 가 부름, 설치 85 단계가 켬).
  - **이 기능 이전에 만든 회원은 «기능이 처음 점검한 때부터 N일»** 로 시작하므로 업데이트 직후 한꺼번에 잠기지 않습니다(회원 생성·재발급 시각이 그보다 늦으면 그 시각이 기준).
  - 웹 관리 화면: 회원 목록·상세에 «초기 비밀번호: 사용 전 N일 남음 / 만료됨 / 변경됨» 과 **«비밀번호 재발급»** 버튼(TOTP step-up + 회원 ID 재입력 + 감사, 새 비밀번호는 회원 등록 화면처럼 완료 화면에서 한 번만 표시). **기한 안내는 회원이 실제로 받는 곳에 넣었습니다:** 1회 열람 링크 화면(«터미널(SSH)·파일 서비스를 쓸 때» 카드)과 웹 관리 화면의 회원 등록 완료·비밀번호 표시 화면에 «발급 후 N일 안에 SSH 로 첫 로그인해 바꾸지 않으면 비밀번호 로그인이 잠깁니다» 가 나옵니다(`INITIAL_PASSWORD_DAYS` 를 읽고 0 이면 생략·잘못된 값이면 7). 첫 로그인 안내 스크립트(`<접두어>-first-login-notice`)에도 기한 문구를 넣었으나 **이 스크립트는 원래부터 sshd·profile 에 연결돼 있지 않아 화면에 나오지 않습니다** — PAM 연결은 sshd 접속에 영향을 줄 수 있어 이번 릴리스에서 하지 않았습니다(ROADMAP). `doctor`·`setup-check` 에 «만료돼 잠긴 회원 수·만료 임박 수» 집계 항목(회원 이름 없음)이 생겼고, 회원 시작 안내(`docs/MEMBER-GUIDE.md`)에 기한·재발급 요청·SSH 키 등록 안내를 넣었습니다.
  - 리허설 VM 에서 실제 `chage`·`passwd -l`·sshd 로 확인했습니다(경계 6일 23시간 안 잠김/7일 1시간 잠김, 키 로그인은 비밀번호를 바꾼 회원에게만 유지, 재발급 뒤에는 새 임시 비밀번호만 통함).
  - 정지한 회원을 **재개하면 만료로 잠겨 있던 비밀번호 잠금을 즉시 다시 겁니다**(`member-suspend resume`·`member-lifecycle cancel` 이 `member-password expire <ID>` 를 부름 — 실패해도 재개 결과는 그대로, 다음 일일 점검에서 다시 잠김). `expire [<ID>]`·`forget <ID>` 서브명령이 생겼습니다.
  - 설정 주의: `INITIAL_PASSWORD_DAYS`·`BACKUP_RETENTION_DAYS` 처럼 site.env 에 직접 적은 값은 `<접두어>-update` 로는 유지되지만, 처음 설치 때 쓴 별도 설정 파일로 설치기를 다시 돌리면 그 파일의 값이 우선합니다(OPERATIONS 참고).
- **백업 보관(retention) 정책.** 새 CLI `<접두어>-backup-retention status|plan|set <일수>|run [--json]`. 지금까지 DR 백업(restic, 태그 `<접두어>-dr`)은 `forget`·`prune` 이 없어 스냅샷이 계속 쌓였습니다. 이제 **성공한 `backup-run` 직후 자동으로** `restic forget --tag <접두어>-dr --keep-within <N>d --keep-last 3 --prune` 을 실행합니다.
  - 보관 일수는 site.env 의 `BACKUP_RETENTION_DAYS`(7~3650, **미설정이면 기본 30 — 설치 때 쓰지 않아도 동작**)입니다. `--keep-within` 은 «가장 최근 스냅샷 기준» 이라 백업이 멈춰도 전부 지워지지 않고, `--keep-last 3` 으로 최소 3개는 항상 남습니다. 해당 태그의 스냅샷에만 적용하며 다른 태그·저장소 전체는 건드리지 않습니다.
  - `plan [일수]` 와 `set <일수>` 는 바꾸기 전에 `forget --dry-run` 으로 **«지워질 스냅샷 수·남을 수»** 를 보여 줍니다(용량은 restic 이 미리 알려 주지 않아 «추정 불가»). `set --plan` 은 설정을 바꾸지 않고 미리보기만, `set` 은 site.env 를 `.bak.<날짜>` 로 백업한 뒤 원자적으로 바꿉니다. **일수를 줄이면 다음 정리 때 오래된 백업이 지워지며 되돌릴 수 없습니다.**
  - 보관 정리가 실패해도 **백업 결과(PASS)는 그대로**이고 `backup-last.status` 의 형식도 바뀌지 않습니다. 정리 결과(지운·남은 수, 실패 여부)는 `/var/lib/<접두어>/backup-retention.status` 에 남고, `status`·`doctor`·`setup-check` 가 보관 일수·스냅샷 수·마지막 정리 결과를 보여 줍니다(실패는 경고).
  - 정비 락을 써서 백업·다른 정비 작업과 겹치지 않습니다(이미 실행 중이면 종료 코드 75). 저장소 암호는 파일 경로로만 넘기며 출력하지 않습니다. 웹 관리 화면에는 넣지 않았습니다(CLI·doctor·setup-check).

### 🐛 고친 것

- **회원 삭제 뒤 정지 상태 파일·봉인 타이머가 남던 문제.** `<접두어>-member-remove`(웹 최종 삭제·`member-lifecycle final-delete` 도 이것을 부름)가 웹 정지 상태 파일(`/var/lib/<접두어>/admin/members/<ID>.json`·`.lock`)과 안내 봉인 예약 타이머를 지우지 않아, 같은 ID 로 다시 만들면 옛 상태를 물려받을 수 있었습니다. 이제 같이 정리하고 초기 비밀번호 기한 기록도 지웁니다. 정지 표시 파일(`/opt/<접두어>/config/members/<ID>.suspended`)과 수명주기 기록(`<ID>.lifecycle.json`)도 포함합니다 — 남아 있으면 같은 ID 로 다시 만든 회원이 «정지·삭제 중» 으로 오인되어 초기 비밀번호 만료가 영구히 적용되지 않고 `member-suspend` 도구 사이에 모순이 생겼습니다. 최종 삭제(`final-delete`)는 `member-remove` 가 끝난 뒤 수명주기 기록을 다시 쓰므로, 새 회원을 만들 때(`member-add`, 계정이 없는 ID 에 한해)도 옛 잔여물을 치우고, `member-password` 는 삭제 시각보다 나중에 만든 계정이면 옛 삭제 기록을 무시합니다.

### ⚠️ 알려진 한계

- **비밀번호를 한 번도 바꾸지 않은 회원이 기한을 넘기면** 호스트 SSH 는 SSH 키로도 쓸 수 없습니다(처음 로그인에는 «비밀번호 변경»이 필요하기 때문). 관리자가 «비밀번호 재발급»을 하고 회원이 새 임시 비밀번호로 처음 로그인해 바꿔야 다시 쓸 수 있습니다. 컨테이너(Paseo·`docker exec`)는 영향이 없고, 비밀번호를 한 번이라도 바꾼 회원은 SSH 키·sftp 가 그대로입니다(리허설 VM 에서 실제 sshd 로 확인).
- **첫 로그인 안내 스크립트(`<접두어>-first-login-notice`)는 이 버전에서도 sshd 에 연결돼 있지 않습니다**(이전 버전부터). 기한 안내는 1회 열람 링크 화면·관리자 전달 화면·회원 안내 문서로 합니다. 연결은 후속 과제입니다(`docs/ROADMAP.md`).
- 백업 보관은 CLI(`<접두어>-backup-retention`)로만 설정합니다(웹 화면 없음). 지워질 용량은 restic 이 미리 알려 주지 않아 «추정 불가»로 표시하며, 보관 일수를 줄여 정리를 실행하면 **지운 백업은 되돌릴 수 없습니다**(`plan` 으로 먼저 확인).
- `site.env` 에 직접 넣은 설정(`INITIAL_PASSWORD_DAYS`·`BACKUP_RETENTION_DAYS` 등)은 `<접두어>-update` 로 다시 적용해도 유지되지만, 처음 설치 때 쓴 별도 설정 파일(cfg)로 설치기를 다시 돌리면 cfg 값이 우선합니다(같은 값을 cfg 에도 쓰세요).

---

## 1.8.0 — 2026-11-30 — 접속 지역 제한(웹·서버 전체) · Golden·서비스 웹 지원 · 첫 설정 점검 · 내부망 웹 설치

### ✨ 새로 생긴 것

- **접속 지역 제한(웹 80/443).** 새 CLI `<접두어>-geo` 와 웹 관리 화면 «접속 지역» 탭. 회원 사이트·포털을 «전 세계(`world`) / 한국만(`kr`) / 한국 + 선택 국가(`kr+`, 예 `JP,US`)» 로 제한합니다. **설치 때는 아무것도 막지 않습니다(기본 `world`).** 설치기는 접속 지역을 묻지도 설정하지도 않습니다.
  - 국가별 대역 데이터는 5대 RIR 의 공개 `delegated-*-extended-latest` 파일입니다. **처음 제한을 고를 때(또는 `refresh`) 내려받습니다.** 인터넷이 막힌 서버는 파일을 따로 받아 `refresh --from-dir <폴더>` 로 불러옵니다. 주 1회 갱신 타이머는 제한 중일 때만 갱신합니다.
  - 항상 허용: 루프백·사설망·`ADMIN_CIDRS`·관리자가 적은 예외 IP/대역(`allow`/`unallow`). 회원 사이트별 예외(`exempt`/`unexempt` — 그 사이트만 제한하지 않음)도 있습니다.
  - 안전 장치: 스니펫(`/etc/caddy/<접두어>-geo.caddy`)은 `caddy validate` 를 통과할 때만 반영하고 실패하면 되돌립니다. 대역 목록이 없거나 비어 있으면 변경을 거부합니다(«모두 차단» 이 되지 않음). 새 목록의 대역 수가 직전보다 30% 넘게 줄면 갱신을 거부합니다. `doctor` 가 목록 30일 초과·스니펫 불일치를 경고합니다. 모든 변경 명령에 `--plan` 이 있습니다.
  - 웹 화면: 현황(모드·갱신 시각·국가별 대역 수·예외)과 변경 전 **미리보기에서 «지금 보고 있는 내 접속이 허용되는가» 를 보여 줍니다.** 허용 범위를 **좁히는** 변경은 내 접속이 허용될 때만 적용됩니다. 적용은 인증 코드(TOTP)가 필요하고 감사 로그에 남습니다.
  - **한계(화면 맨 위에도 항상 표시):** RIR 할당 기준이라 «실제 위치» 가 아니며, VPN·프록시·해외 로밍·CDN 은 우회되거나 오차가 있습니다. **접근 통제의 유일한 수단으로 쓰지 마세요.** 앞단 프록시(`trusted_proxies`)가 있으면 판정이 어긋날 수 있습니다.
- **접속 지역 제한 — 서버 전체(SSH 포함).** `<접두어>-geo set|plan server <world|kr|kr+> [--countries …] [--timeout N]`, `confirm server`, `rollback server`, `apply server`. nftables **별도 표**(`inet <접두어>_geo`)를 써서 `ipset` 패키지가 필요 없고 ufw 와 함께 쓸 수 있으며, 호스트 SSH 와 docker 가 게시한 포트(forward)를 같이 제어합니다. **설치 때는 이것도 아무것도 막지 않습니다(기본 `world`).**
  - 잠금 방지: 타이머를 **먼저** 걸고 규칙을 적재한 뒤 확정을 기다리며, 확정하지 않으면 자동 롤백합니다. 확정 대기 중의 새 규칙은 별도 파일에만 있고 부팅 유닛은 확정본만 읽으므로, 대기 중에 재부팅해도 확정 전 규칙이 남지 않습니다. 루프백·사설망·`ADMIN_CIDRS`·예외는 항상 허용하고, 기존 연결(established)은 유지합니다.
  - 내 접속 IP 판정(`SSH_CONNECTION`·`who -m`): 불일치하거나 판정할 수 없으면 거부하며 우회 옵션은 없습니다. 허용 범위를 **좁히는** 변경만 확정이 필요합니다. `ssh-port` 변경 중에는 서로 거부하고, 대역 목록이 없으면 거부합니다. `ssh-port confirm` 으로 포트가 바뀌면 보호 포트가 따라갑니다.
  - 웹 «접속 지역» 탭의 «서버 전체(SSH 포함)» 영역: 적용하려면 브라우저 IP 와 «SSH 로 접속할 내 IP» **둘 다** 허용 집합에 있어야 합니다. `--console-ok` 는 CLI 전용이라 `ADMIN_CIDRS` 가 비어 있으면 웹에서는 켤 수 없습니다. 확정 대기 카운트다운이 보이고, 확정에는 «새 SSH 접속 확인» 체크와 인증 코드(step-up)가 필요합니다. 대기 중 되돌리기는 로그인만 하면 됩니다.
  - 실제 VM·실제 nft 로 확인한 것: 가짜 공인 클라이언트(네임스페이스)로 22 와 docker 게시 포트(2022)의 차단·허용·롤백, 타이머 만료 자동 롤백, 재부팅 지속성(확정본은 부팅 때 복원, 확정 대기 중 재부팅은 확정 전 규칙을 복원하지 않음), `ssh-port` 변경 때 보호 포트 추종, 웹에서의 두 IP 검사·카운트다운·확정·해제.
- **Golden 웹 지원(«Golden» 탭).** 현황·업스트림 대조, RC 빌드(백그라운드), 승격(`--plan` 확인 뒤), 회원 컨테이너 갱신을 웹에서 합니다. CLI(`<접두어>-golden`·`member-update-all`)가 정본이고 웹은 root 도우미를 통해 같은 명령을 부릅니다. RC·승격은 인증 코드·정비 락·디스크 여유 등을 확인하고, **회원 갱신은 활성 tmux 가 0 일 때(READY)만** 시작합니다(BLOCKED 면 거부, 강제 옵션 없음). 작업은 **브라우저를 닫아도 계속** 돕니다. 회원 이름·대화 제목은 화면·감사 로그에 나오지 않습니다(집계만). 자세한 조건: [GOLDEN](docs/GOLDEN.md).
- **서비스 업데이트 웹 지원(«서비스» 탭).** compose 서비스를 점검·계획·적용합니다. 적용은 **서비스 하나씩**(`--all` 적용은 웹에 없음)이며, 백업·이미지 받기·올리기·헬스 확인을 거치고 **실패하면 CLI 가 자동으로 이전 이미지·설정으로 롤백**합니다. 인증 코드와 서비스 이름 재입력이 필요하고, 정비 작업·진행 중인 서비스 업데이트가 없고 30분 안에 성공한 계획과 최근 백업 기록이 있을 때만 시작합니다. 같은 탭의 «킷 업데이트 확인» 카드는 현재·최신 버전과 변경 내역을 **읽기 전용으로 보여 줍니다.** **OS(apt) 업데이트와 킷 업데이트 적용은 웹에 없습니다** — 킷 적용은 서버에서 `sudo <접두어>-update` 로 합니다.
- **설치 후 첫 설정 자동 점검 `<접두어>-setup-check`.** 설치한 모듈별로 서버가 직접 확인해 ✅ 완료 · ⬜ 할 일 · ⚠ 문제 · ❔ 수동 확인 으로 보여 줍니다. 읽기 전용이며 비밀은 출력하지 않습니다(파일은 «있다/없다», 회원은 명수만). `--json`·`--no-doctor` 를 지원하고, 종료 코드 3 은 «할 일 또는 문제 있음(정보용)» 입니다. 설치가 끝나는 화면(터미널·웹)과 웹 관리 화면 «상태» 의 «첫 설정» 카드에서도 볼 수 있습니다. **n8n 소유자 계정 생성과 Uptime Kuma 초기 설정은 자동으로 확인할 방법이 없어 ❔ 로 남습니다**(시험 메일 발송 여부·백업 암호의 서버 밖 보관도 마찬가지).
- **웹 설치 화면의 내부망 접속.** 서버에 사설 IP 가 있고 터미널이 있으면 기본이 «같은 내부망의 PC·모바일(QR)» 입니다. SSH 터널은 선택(`--tunnel`)이고, 비대화형으로는 `--web --lan` 을 씁니다. 선택한 **사설 IP 에만 바인드**하고 **같은 서브넷의 기기만** 접속할 수 있으며(그 밖은 403) **토큰이 필수**입니다. ufw 가 켜져 있으면 그 서브넷→포트 TCP 허용 규칙을 임시로 추가했다가 종료 때(Ctrl+C·종료 신호·오류 포함) 제거합니다. **사설 IP 가 없거나 질문할 터미널이 없으면 SSH 터널(127.0.0.1)** 로 엽니다. QR 은 화면에만 출력하고 파일로 저장하지 않으며, 주소는 HTTP 라 암호화되지 않습니다.
- **회원 시작 안내에 «Claude·Codex 구독 로그인» 절**을 넣었습니다(`docs/MEMBER-GUIDE.md`). Paseo 앱 터미널에서 Claude Code(`claude`)·Codex(`codex login --device-auth`)에 구독 계정으로 로그인하는 순서입니다. 구독 로그인에는 만료일(실제 서버에서 로그인한 날부터 약 4주로 관측)이 있어 지나면 다시 로그인해야 한다는 안내(`loginEnded: time_limit`)도 넣었습니다.

### 🐛 고친 것

- **확정한 방화벽을 끄는 명령 `<접두어>-firewall off` 를 추가했습니다.** `confirm` 이 백업을 지워 확정 뒤에는 `rollback` 이 동작하지 않았고, `ufw disable` 로 직접 끄면 키트의 DOCKER-USER 규칙이 남아 도커 게시 포트(SFTP 2022 등)가 계속 막혔습니다. `off` 는 ufw 를 끄고 키트 규칙만 제거합니다(ufw 규칙 파일은 보존·멱등·확정 대기 중이면 거부).
- **업데이트(`<접두어>-update`·설치기 재실행) 뒤에도 웹 관리 서비스가 옛 코드로 계속 돌던 문제.** 54 단계가 유닛 파일뿐 아니라 프로그램 파일(도우미·웹·공용 모듈)의 변경도 감지해 서비스를 재시작합니다(코드 해시를 기억해 비교하므로 바뀐 것이 없으면 로그인 세션을 끊지 않습니다).
- **n8n 모듈이 없는 서버에서 DR 백업이 항상 실패하던 문제.** n8n 데이터 폴더·데이터베이스가 없으면 «건너뜀» 으로 표시하고 나머지를 백업합니다(n8n 이 있으면 이전과 같이 덤프하고, 덤프가 비면 실패).
- **`<접두어>-ssh-port`·`<접두어>-firewall` 의 자동 롤백 타이머가 최대 1분 늦게 발동하던 문제.** `systemd-run` 기본 정밀도 때문이었고 `AccuracySec=1s` 로 고쳤습니다(서버 전체 접속 지역 제한을 만들면서 발견).
- **설치 직후 정전·강제 종료 때 방금 쓴 설정(Caddyfile·PAM 파일 등)이 0바이트로 남을 수 있던 약점.** 설치기가 마지막에 디스크 동기화(`sync`)를 합니다. 0바이트 설정이 남으면 Caddy 가 부팅 때 올라오지 못하므로(`adapting config using caddyfile: EOF`), 그런 경우 설치기를 다시 실행하세요(50단계가 정상 파일을 다시 만듭니다). 리허설 VM 에서 실행 중인 VM 을 스냅샷으로 되돌리다 이 상태를 만나 발견했습니다.
- **릴리스 점검 `check-release.sh` 의 README 버전 검사(2a)가 실패해도 통과로 나오던 문제**(릴리스 도구). 이제 실제로 실패를 잡습니다.
- **`setup-check` 가 관리 화면 응답을 HTTP 421 에서도 정상으로 보던 문제.** 관리 화면은 허용된 Host 만 받으므로(아니면 421) 실제 주소의 Host 헤더로 확인하고 2xx·3xx 만 정상으로 봅니다.

### 🔧 바뀐 것

- 새 CLI: `<접두어>-geo`, `<접두어>-setup-check`(+ 주간 타이머 `<접두어>-geo-refresh.timer`). 새 설정 키(`site.env`): `GEO_WEB_MODE`·`GEO_WEB_COUNTRIES`·`GEO_ALLOW_CIDRS`·`GEO_WEB_WORLD_SITES`. 기본값은 모두 «제한 없음» 입니다.
- 이 버전 **이전에 만든 회원 사이트 블록에는 접속 지역 제한이 적용되지 않습니다**(`geo status` 가 경고). `<접두어>-site-caddy remove <ID>` 후 `add <ID>` 로 다시 만드세요. 기존의 수동 스니펫 `/etc/caddy/geo-allow.caddy` 는 그대로 남아 계속 import 되지만, 새로 제한하려면 `<접두어>-geo` 를 쓰세요.
- 새 설정 키(`site.env`): `GEO_SERVER_MODE`·`GEO_SERVER_COUNTRIES`. 부팅 유닛 `<접두어>-geo-server.service` 는 `confirm server` 뒤에만 켜집니다.
- 문서: 운영 가이드(접속 지역 제한·첫 설정 점검·«서비스» 탭), `GOLDEN.md`(«Golden» 탭), 설치 가이드(내부망·터널 접속, 첫 설정 점검), `AGENTS.md` 의 승인 표(`geo set`·`service-update --apply`·Golden 웹 작업)를 갱신했습니다.

### ⚠️ 알려진 한계

- **실제 해외 IP 에서의 접속 시험은 하지 못했습니다.** 허용·차단은 시험용 대역 목록(서버 전체는 가짜 공인 클라이언트)으로만 확인했습니다.
- **서버 전체 제한(B)이 다루지 않는 것:** UDP 포트(SMB QUIC 등)·포트 범위 게시·docker 를 거치지 않는 호스트 서비스. `nftables.service` 를 켜 두면 부팅 때 규칙이 지워질 수 있습니다(`doctor` 가 경고). 방화벽을 `ufw disable` 로 직접 끄면 키트의 DOCKER-USER 규칙이 남아 도커 게시 포트가 계속 막힙니다 — 확정(`confirm`) 전이면 `<접두어>-firewall rollback`, **확정 뒤에는 `<접두어>-firewall off`** 를 쓰세요(`rollback` 은 `confirm` 이 백업을 지우므로 확정 뒤에는 동작하지 않습니다).
- 접속 지역은 RIR 할당 기준이라 실제 위치와 다를 수 있고 VPN 으로 우회됩니다.
- **내부망 웹 설치를 휴대폰에서 실제로 접속해 보지 못했습니다.** 공유기의 Wi-Fi 기기 격리(AP isolation)가 켜져 있으면 같은 내부망이어도 접속되지 않을 수 있으나 확인하지 못했습니다. 설치 화면을 강제 종료(`kill -9`)하면 ufw 임시 규칙이 남을 수 있습니다(`sudo ufw status` 로 확인).
- **OS(apt) 업데이트와 킷 업데이트 적용은 웹에 없습니다.** 웹의 서비스 업데이트는 서비스 하나씩이며 `--all` 적용은 없습니다. DB 데이터는 롤백 때 자동으로 복원되지 않습니다(덤프 복원 안내만 표시).
- 아직 정하지 못한 것: **Paseo 전용 회원의 초기 비밀번호 만료 정책**, **restic 보관(retention) 정책.**
- 화면은 개발 도구의 Chromium 으로만 확인했습니다.

---

## 1.7.0 — 2026-11-29 — 웹 관리 화면(3단계): 자원 한도·SSH 포트·상태·웹 공개·DB

### ✨ 새로 생긴 것

- **회원별 자원 한도.** 상세 화면(또는 `sudo <접두어>-member-limits get|set|reset <ID>`)에서 메모리·swap·CPU 를 바꿉니다. 실행 중인 컨테이너는 **재생성 없이** 바로 적용되어 tmux·에이전트 세션이 유지됩니다(VM 에서 확인). 현재 메모리 사용량보다 낮게 줄이면 거부하고, 인증 코드를 한 번 더 입력해야 적용됩니다. 값 범위(메모리 512m~호스트 총량, CPU 0.5~코어 수, swap ≥ 메모리)를 검사합니다. 정지한 회원이나 컨테이너가 없는 회원은 파일만 바꾸고 «컨테이너를 다시 만들 때 적용» 으로 안내합니다.
- **설치 뒤 SSH 포트 변경 `<접두어>-ssh-port`**(웹 «시스템 설정» 화면과 셸). `plan` 으로 확인한 뒤 `apply` 하면 **옛 포트와 새 포트를 동시에** 듣게 하고 자동 롤백 타이머를 예약합니다. 새 포트로 접속해 보고 `confirm` 하면 옛 포트를 닫고 안내용 `SSH_PORT` 를 바꿉니다. 확정하지 않으면 자동으로 원래대로 돌아옵니다(몇 십 초 걸릴 수 있음). 우분투의 `ssh.socket`(소켓 활성화)과 방화벽 도구를 함께 다룹니다. 접속이 끊기지 않는지 리허설 VM 에서 apply·confirm·수동 롤백·자동 롤백을 모두 확인했습니다.
- **서비스 상태 화면(«상태»).** 서비스 컨테이너(헬스·재시작 횟수·OOM)·점검(doctor) 결과·정비 락·백업 마지막 결과·회원 갱신 준비·디스크 여유·최근 관리자 활동. 회원 홈·대화·세션 제목·tmux 세션 이름은 수집하지 않습니다(tmux 는 개수만). 새 CLI `<접두어>-status-collect`.
- **웹 공개 관리(«웹 공개»).** 공용 사이트 켜기·끄기, 회원별 공개 블록 켜기·끄기, 서버 앱 목록과 중단·재개·유지. 공개를 끄는 동작은 확인 상자를 거칩니다.
- **회원 DB 관리.** 회원 상세에서 DB 이름·크기·연결 수를 보고, DB 만들기·암호 교체(인증 코드 필요, 암호는 화면·로그 어디에도 표시하지 않음). 새 CLI `<접두어>-member-db-info`.
- 회원 상세 화면에 «자원 한도»·«웹 공개»·«데이터베이스» 절이 생겼습니다.

### 🔧 바뀐 것

- **GitHub README 를 갱신했습니다**: 운영자용 «웹 관리 화면» 절과 화면 스크린샷, 문서 표. README 의 버전 표기는 이제 빌드가 현재 `VERSION` 으로 채웁니다(이전에는 1.5.0·1.6.0 이 공개된 뒤에도 «1.4.6» 으로 남아 있었습니다). 릴리스 점검(`check-release`)이 README 에 고정 버전이 있으면 실패합니다.
- `AGENTS.md` 의 «승인이 필요한 명령» 표에 `member-suspend`·`member-lifecycle`·`member-archive`·`member-limits`·`ssh-port` 를 추가했습니다(`ssh-port` 는 «잘못하면 접속할 수 없게 됨»).
- 설치 점검 목록과 doctor 의 admin 점검에 새 CLI 4개(member-limits·ssh-port·status-collect·member-db-info)가 들어갔습니다.

### ⚠️ 알려진 한계

- 접근 정책·서비스 키(kordoc·Crawl4AI) 화면과 업데이트 화면은 아직 없습니다(다음 버전).
- SSH 포트 변경은 방화벽이 «적용된 상태» 이면 방화벽 규칙을 킷 규칙으로 교체합니다(사용자가 직접 만든 ufw 규칙은 교체 대상). 적용~확정 사이에 서버가 재부팅하면 자동 롤백 타이머가 사라져 두 포트가 열린 채 남습니다. 콘솔 접근을 확보한 뒤 바꾸세요. 확정은 **새 포트로 접속한 세션**에서 하는 것을 권합니다(옛 포트 세션이면 방화벽 정리가 경고로 끝날 수 있습니다).
- 서버 앱이 있는 경우의 `app-sync --list` 파싱은 실제 출력이 아니라 소스에서 읽은 형식으로 합성한 사본으로 시험했습니다. 회원의 «마지막 접속» 은 접속 기록 대신 컨테이너 시작 시각을 보여 줍니다.
- 알림 기준(백업 10일 초과·재시작 5회 이상·디스크 여유 10%·5%)은 임의 값입니다.
- 화면은 개발 도구의 Chromium 으로만 확인했습니다.

---

## 1.6.0 — 2026-11-28 — 웹 관리 화면(2단계): 정지·삭제 수명주기·내려받기

### ✨ 새로 생긴 것

- **회원 일시 정지·재개.** 웹 상세 화면(또는 `sudo <접두어>-member-suspend suspend|resume|status <ID>`)에서 회원의 접속 경로를 한꺼번에 막고, 재개하면 **정지 전 상태 그대로만** 되돌립니다(원래 꺼져 있던 것은 켜지 않음). 막는 곳: SSH 비밀번호·키 로그인(계정 잠금 + 만료), 열린 SSH 세션, 개발 컨테이너, 파일 서비스(SFTPGo), Samba, PostgreSQL 로그인, Paseo 직접 연결·회원 정적 사이트·앱, 아직 열지 않은 안내 링크. 일부 단계가 실패해도 계속하고 «부분 정지» 로 표시하며, 같은 명령을 다시 실행하면 실패한 단계만 재시도합니다. 정지 중에는 `member-update-all`·`member-runtime-recreate-all` 이 컨테이너를 되살리지 않습니다.
- **삭제 수명주기: 정지 → 아카이브 → 보관 → 관리자 최종 삭제.** «삭제 요청» 은 회원을 정지하고 아카이브를 만든 뒤 보관 기간(`ADMIN_RETENTION_DAYS`, 기본 7일) 동안 기다립니다. 그 사이에는 «삭제 취소» 로 완전히 되돌릴 수 있고, 기한이 지나면 «삭제 가능» 으로 표시됩니다. **최종 삭제는 관리자가 인증 코드와 삭제 대상 ID 를 직접 입력해야** 실행됩니다. 자동 삭제는 기본 꺼짐(`ADMIN_AUTO_DELETE=0`)입니다. 일일 타이머가 기한 1일 전·도래 때 알림(메일 모듈이나 webhook 이 있으면, 회원 ID 와 날짜만)을 보내고, 삭제 뒤 `ADMIN_ARCHIVE_KEEP_DAYS`(기본 30일)가 지난 아카이브를 정리합니다.
- **회원 아카이브 `<접두어>-member-archive`.** 회원 데이터·홈·DB 덤프·킷 메타를 `zstd` 로 묶고 MANIFEST·sha256 으로 검증합니다. 온보딩 파일과 초기 비밀번호는 **절대 넣지 않고**, SFTPGo 사용자 정보에서는 비밀번호 필드를 뺍니다. 여유 용량이 부족하면 아무것도 만들지 않고 거부합니다. 아카이브는 root 전용(0700) 폴더(`/srv/<접두어>/archives/members/`)에 있습니다.
- **아카이브 내려받기.** 웹 화면에서 인증 코드를 입력하면 구성요소별로 내려받을 수 있습니다. 파일은 root 도우미가 열어서 넘기고(웹 계정은 아카이브 폴더를 읽지 못함), 이어받기(Range)를 지원하며, 허가는 세션에 묶여 1시간 유효합니다. 내려받는 파일은 암호화하지 않습니다.
- **상세 화면 상태 표시**: 정지·부분 정지·삭제 예정(D-n)·삭제 가능, 목록의 «수명주기» 열, «삭제 가능 N명» 배너.
- **설치 질문에 «회원이 접속할 SSH 포트(기본 22)» 추가.** sshd 가 이미 다른 포트를 듣고 있으면 그 값을 제안합니다. 킷은 sshd 포트를 바꾸지 않습니다. doctor 가 sshd 동작과 포트 일치를 점검합니다.
- 새 CLI: `<접두어>-member-suspend`, `<접두어>-member-archive`, `<접두어>-member-lifecycle`(+ 일일 타이머 `<접두어>-member-lifecycle.timer`).

### 🔧 바뀐 것

- 설치 20 단계가 `ssh` 서비스를 명시적으로 켭니다(켜지 못하면 경고).
- 새 설정 키 `ADMIN_AUTO_DELETE`(0|1)가 `site.env` 에 추가됩니다. 기존 서버는 값이 없으면 꺼짐으로 동작합니다.
- 링크 페이지·웹 관리 화면의 스크롤바 때문에 열기 전후 화면이 옆으로 밀리던 것을 고정했습니다(`scrollbar-gutter`).
- `<접두어>-notify-mail`·`<접두어>-onboard-deliver` 에 `notice` 서브커맨드(수명주기 알림용)가 추가됐습니다.

### ⚠️ 알려진 한계

- 자원 한도·웹 공개·회원 DB·서비스 키·접근 정책 화면과, 설치 뒤 웹에서 SSH 포트를 바꾸는 기능은 아직 없습니다(다음 버전).
- 삭제된 회원의 아카이브는 킷의 백업에 포함되지 않습니다(백업 도구가 `/srv` 전체를 올리지 않음). 서버 밖에 보관하려면 내려받기를 쓰세요.
- Samba 의 이미 열린 접속은 끊지 않고 계정 비활성에만 의존합니다. 외부 원격 MCP 토큰은 킷이 폐기할 수 없어 화면 안내만 합니다.
- 대용량(수십 GB) 아카이브의 생성·내려받기와 브라우저별 이어받기는 확인하지 못했습니다. 브라우저 화면은 개발 도구의 Chromium 으로만 확인했습니다.

---

## 1.5.0 — 2026-11-28 — 웹 관리 화면(1단계)

### ✨ 새로 생긴 것

- **웹 관리 화면(선택 모듈 `admin`, 기본 꺼짐).** `admin.<도메인>` 에서 관리자 한 명이 회원 목록·상세를 보고, 회원을 등록하고, 안내 링크 발급·폐기·상태, 봉인, 페어링 갱신을 할 수 있습니다. 로그인은 **관리자 리눅스 계정 비밀번호 + 인증 앱(TOTP) 코드**입니다. TOTP 는 설치 뒤 서버에서 `sudo <접두어>-admin-setup totp-enroll` 로 등록합니다(터미널에 QR·복구 코드가 한 번만 표시).
- **접속 경로 3가지**: 공개 도메인, 사설 IP(`ADMIN_LAN_ADDR`, 내부 인증서라 브라우저 경고가 정상), 로컬(SSH 터널 → `https://localhost:8444`). 평문 HTTP 는 없습니다.
- **구조**: 화면(웹, 비특권 계정)은 표시와 중계만 하고, 인증·세션·작업 실행은 root 도우미가 판단합니다. 도우미는 허용된 작업 목록만 실행하고, 비밀(초기 비밀번호·링크)은 별도 파이프로 받아 메모리에만 두며 **한 번만 보여 줍니다**. 로그인 실패 제한, 감사 로그(`/var/log/<접두어>/admin-audit.log`, 주간 회전), 예약 ID·이메일 검사가 있습니다.
- **디자인**: shadcn 스타일, Pretendard 글꼴(SIL OFL, 같은 출처에서 제공), 라이트/다크 전환 버튼, 터미널 모양의 진행 로그.
- **회원 상세에 온보딩 상태 표시**(봉인 여부, 페어링 파일 수, 초기 비밀번호 서버 보관 여부).
- **회원 안내 링크 페이지 개편**: 같은 디자인, 순서 안내(1. Paseo QR, 2. SSH·파일 서비스를 쓸 때만 초기 비밀번호), 터미널 모양 블록.
- 새 도구: `<접두어>-member-list`(회원 목록 JSON, 대화 제목은 읽지 않음), `<접두어>-admin-setup`(TOTP 등록·재설정·잠금 해제·상태).
- 설치 마지막 «첫 설정 체크리스트»와 `docs/INSTALL.md`, `docs/FIREWALL.md` 에 웹 관리 화면 안내를 넣었습니다. doctor 가 웹 관리 점검을 합니다.

### 🔧 바뀐 것

- **같은 이메일로는 회원을 등록할 수 없습니다**(대소문자 무시, 웹·터미널 공통). n8n 자동 등록의 초대가 이메일이 유일해야 하고 한 주소로 두 회원의 안내가 섞이는 것을 막기 위해서입니다. **이미 등록된 회원은 영향이 없습니다.**
- 회원 등록 때 `fd 3` 이 이미 열려 있으면(웹 도우미) 그것을 비밀 출력으로 씁니다. 터미널 실행은 이전과 같습니다.
- 예약된 회원 ID(서비스 호스트 이름 등)를 거부합니다. 정지 표시(`<ID>.suspended`)가 있는 회원은 `member-update-all`·`member-runtime-recreate-all` 이 건너뜁니다. 회원별 자원 한도 파일(`<ID>.limits`)을 컨테이너 생성이 읽습니다.
- 링크·웹 화면의 `Referrer-Policy` 중 웹 관리 화면은 `same-origin` 입니다(브라우저가 `no-referrer` 에서 폼 제출의 출처를 `null` 로 보내 로그인이 거부되는 문제를 피하기 위해).

### ⚠️ 알려진 한계

- 일시 정지·재개, 정지 후 보관·삭제, 자원 한도 화면, 웹 공개·DB 관리, 서비스 키, 백업·내려받기는 아직 없습니다(다음 버전).
- 브라우저 화면은 개발 도구의 Chromium 으로만 확인했습니다. 실제 브라우저별 모습·스크린리더는 확인하지 못했습니다.
- 로그인 실패 잠금은 단위 시험으로만 확인했고 실제 설치에서는 실측하지 않았습니다.
- 안내 링크 발급은 전달 채널에 `link` 가 켜져 있어야 합니다(`ONBOARD_CHANNELS`).

---

## 1.4.6 — 2026-11-26 — tmux 트루컬러 해제 방법 정정

> 코드·설정 변경 없이 1.4.5 변경 내역의 안내 한 줄을 바로잡았습니다.

### 🐛 고친 것

- 1.4.5 변경 내역이 «색이 어긋나면 `/etc/tmux.conf` 의 두 줄을 지우면 된다» 고 안내했지만, `/etc/tmux.conf` 는 이미지에 들어 있는 파일이라 멤버가 바꿀 수 없고 이미지를 교체하면 되돌아옵니다. **올바른 방법:** 멤버가 홈의 `~/.tmux.conf` 에 `set -s -u terminal-features` 한 줄을 적으면 이미지가 선언한 RGB 항목(과 tmux 기본 기능 목록의 추가분)이 취소되어, 이전처럼 클라이언트가 `COLORTERM=truecolor` 를 넘길 때만 트루컬러가 켜집니다. tmux 는 `/etc/tmux.conf` 다음에 `~/.tmux.conf` 를 읽으며(이미지에서 시험으로 확인), 적은 뒤에는 tmux 를 새로 열거나 `tmux source-file ~/.tmux.conf` 를 실행하세요. 이미지 자체를 바꾸려는 운영자는 `/opt/<접두어>/images/dev/tmux.conf` 의 `terminal-features` 두 줄을 지우고 이미지를 다시 만듭니다.

---

## 1.4.5 — 2026-11-26 — tmux 트루컬러(24비트 색)

### ✨ 새로 생긴 것

- **개발환경 이미지의 tmux 가 24비트 색(트루컬러)을 항상 씁니다.** 이전에는 접속하는 터미널이 `COLORTERM=truecolor` 를 넘길 때만 켜져서, 그것을 넘기지 않는 클라이언트(앱 터미널·일부 SSH 클라이언트)에서는 256색까지만 보였습니다. 이제 `/etc/tmux.conf` 가 `xterm*`(xterm-256color 등)과 `tmux*`(tmux 안의 tmux) 터미널에 RGB 기능을 선언하고 `default-terminal` 을 `tmux-256color` 로 명시합니다.
- 확인: tmux 3.6(Ubuntu 패키지 3.6a)에서 `COLORTERM` 없이 `TERM=xterm-256color` 로 접속해도 클라이언트 기능에 RGB 가 잡히는 것을 확인했습니다(`TERM=screen-256color`·`linux` 는 RGB 를 선언하지 않습니다). 24비트 색을 지원하지 않는 터미널에서는 색이 어긋날 수 있고, 그 경우 멤버가 홈의 `~/.tmux.conf` 에 `set -s -u terminal-features` 한 줄을 적으면 됩니다(1.4.6 에서 정정 — 아래 참고).
- 이미 만들어 둔 이미지에는 적용되지 않습니다 — **이미지를 다시 만드는 릴리스(`golden`)부터** 적용됩니다.

---

## 1.4.4 — 2026-11-24 — 연결 파일에 공용 폴더(선택) 추가

### ✨ 새로 생긴 것

- `smb-connect.bat` 이 **내 폴더와 함께 공용 폴더(`shared`)도 연결**할 수 있습니다. 두 번째 드라이브 문자를 입력하면 공용 폴더가 연결되고, **그냥 Enter 를 누르면 건너뜁니다.** 같은 문자를 두 번 쓰면 안내하고 중단합니다. 비밀번호는 한 번만 묻습니다. 시험(`kit/tests/smb_bat_test.sh`)에 공용 연결 줄·선택 건너뛰기·두 줄 모두 QUIC 옵션 확인을 추가했습니다. 실제 Windows 에서 공용 연결과 «Enter 로 건너뛰기» 동작은 **확인 중**입니다.
- 1.4.3 의 연결 파일로 만든 드라이브가 **재부팅 뒤에도 보이는 것**을 Windows 11 PC 1대에서 확인했습니다(비밀번호를 다시 묻지 않는지는 별도로 확인하지 않았습니다).

---

## 1.4.3 — 2026-11-24 — Windows «연결 파일»(smb-connect.bat) 자동 생성

### ✨ 새로 생긴 것

- 🗄 **SMB 모듈이 `smb-connect.bat` 을 만들어 포털에 둡니다**(`https://<포털 주소>/smb-connect.bat`). 서버 이름과 QUIC 포트는 설치 설정에서 채우고 **비밀번호는 넣지 않습니다**. 회원은 파일을 내려받아 더블클릭하고 ID · 드라이브 문자 · 비밀번호만 입력하면 됩니다(PowerShell 명령을 입력할 필요 없음). 포털 Guide 의 네트워크 드라이브 절에 «연결 파일 받기» 링크가 생겼습니다.
- 시험: `kit/tests/smb_bat_test.sh`(생성 파일의 치환·CRLF·UTF-8·BOM 없음·QUIC 포트 반영·tcp 만 쓸 때·멱등). 실제 Windows 에서의 동작은 PC 1대에서 확인했습니다(연결·탐색기 표시). 이 파일로 만든 연결이 재부팅 뒤에도 유지되는지는 확인 중입니다.

### 🔧 바뀐 것

- 포털 Guide 의 네트워크 드라이브 절에 `cmdkey` 로 비밀번호를 저장하는 직접 명령 방식(1.4.2)을 반영했습니다(이전 설치의 Guide 는 옛 `-Credential` 예제였습니다).
- [SMB 가이드](docs/SMB.md) 에 «연결 파일 받기» 안내를 추가했습니다.

---

## 1.4.2 — 2026-11-24 — SMB 안내 문서: 재부팅해도 유지되는 Windows 연결

> 코드 변경 없이 [SMB 가이드](docs/SMB.md) 의 Windows 연결 방법만 고쳤습니다.

### 🔧 바뀐 것

- Windows 11 연결 절차를 **`cmdkey` 로 비밀번호를 한 번 저장한 뒤 `New-SmbMapping -Persistent $true`**(`-Credential` 없이)로 바꿨습니다. 이전 예(`-Credential $cred -Persistent $true`)는 연결은 되지만 비밀번호가 저장되지 않아 재부팅 때마다 다시 물었습니다.
- 알려진 오류와 대처를 적었습니다: `-SaveCredentials` 를 `-Persistent` 와 함께 쓰면 «매개 변수가 틀립니다» · 이미 쓰는 드라이브 문자 · 재부팅 직후 «연결 끊김» 표시 · 비밀번호를 바꾼 뒤 `cmdkey` 재등록.
- 확인한 범위를 적었습니다: 외부 Windows 11 PC 1대에서 연결과 재부팅 뒤 자동 재연결, 서버 쪽은 임시 Samba 서버와 Linux 클라이언트로 QUIC 접속·인증·읽기/쓰기. 다른 PC·Windows 빌드는 확인하지 못했습니다.

---

## 1.4.1 — 2026-11-23 — `onboarding-seal` 명령이 PATH 에 없던 문제

### 🐛 고친 것

- 문서(INSTALL·OPERATIONS)와 `member-add` 안내가 `sudo <접두어>-onboarding-seal <ID>` 로 쓰라고 하는데, 설치가 이 명령을 `/opt/<접두어>/scripts/` 에만 두어 **«command not found»** 가 났습니다. 이제 설치(20 단계)가 `/usr/local/sbin/<접두어>-onboarding-seal` 링크를 만듭니다. 1.4.0 을 쓰던 서버는 `sudo <접두어>-update` 뒤 링크가 생기고, 급하면 전체 경로(`/opt/<접두어>/scripts/<접두어>-onboarding-seal <ID>`)로 실행해도 됩니다.
- 가상 머신(LXD)에 새로 설치해 확인했습니다: 링크 열람(GET 은 소비하지 않음·POST 1회·재사용 거부), Caddy 로그에 토큰이 남지 않음, `//start/`·대문자·끝 슬래시 404, 링크 서비스는 127.0.0.1 만, 봉인 뒤 재발급 거부.

---

## 1.4.0 — 2026-11-23 — 회원 안내 «전달 채널» · 1회 열람 링크 · webhook · 출력용 안내문

> 회원 등록 때 초기 비밀번호·Paseo QR 을 전달하는 방식을 **채널 목록**(`ONBOARD_CHANNELS`)으로 일반화했습니다. **설정이 없으면 예전과 같이 동작**합니다(`MAIL_MODE` 에서 유도: none→화면 · smtp→메일 · n8n→n8n). 자세한 내용은 [docs/ONBOARDING.md](docs/ONBOARDING.md).

### ✨ 새로 생긴 것

- 🔗 **`link` 채널 — 1회 열람 링크.** 링크를 열면 확인 화면만 나오고(GET 은 소비하지 않음 — 메신저·메일 보안 검사기가 먼저 열어도 안전), «열기»(POST·1회용 폼 토큰)를 눌러야 초기 비밀번호·QR 이 **한 번** 보입니다. 24시간(`ONBOARD_LINK_TTL_HOURS`)·1회 후 폐기, 토큰은 256비트·서버에는 sha256 해시만, IP 별 실패 제한, 엄격한 응답 헤더·CSP. 표준 라이브러리 파이썬 서비스(`<접두어>-link`, 전용 계정·127.0.0.1·systemd 하드닝), Caddy 는 `/start/*` 로 프록시. 관리 명령 `<접두어>-member-link issue|revoke|status|--check`.
- 📣 **`webhook` 채널** — `generic`(JSON) · `slack` · `discord` · `telegram`. 비밀번호·QR·페어링 링크는 **싣지 않고**(회원 ID·생성 사실·링크 채널이 만든 1회 열람 링크만), https 만 허용, 주소·토큰은 `/etc/<접두어>/secrets/` 의 root 전용 파일.
- 🖨 **`print` 채널** — 온보딩 폴더에 한 장짜리 출력용 안내문(`print.html`). `onboarding-seal` 이 지웁니다.
- ✉ **`MAIL_LINK_ONLY=1`** — `smtp` + `link` 일 때 메일에 비밀번호·QR 대신 링크만 보냅니다.
- 🧰 새 명령 `<접두어>-onboard-deliver`(채널 순회·`--check`·`--test-webhook`), 설치 단계 `53`(전달 채널 준비), 웹 설치 화면 «고급 설정» 의 채널 체크박스, `doctor` 의 전달 채널 점검.

### 🔧 바뀐 것

- 회원 등록(`member-add`)이 채널 목록을 순서대로 시도하고, 한 채널이 실패해도 다음을 계속합니다. 비밀을 전달한 채널이 없으면 화면 표시가 마지막 보루입니다. 비밀(초기 비밀번호·링크)은 터미널로만 나가고 **회원 등록 로그 파일에는 남지 않습니다**.
- `onboarding-seal` 이 링크 폐기·초기 비밀번호 파일 삭제·`print.html` 삭제를 같이 하고, `member-remove` 가 링크를 폐기합니다.
- 웹 설치 화면의 메일 항목은 «SMTP» 만 두었습니다(n8n 으로 보내기는 «고급 설정»).
- Caddy 접근 로그가 `/start/` 뒤 경로(토큰)를 지웁니다.
- 문서: [ONBOARDING.md](docs/ONBOARDING.md) 신설, [MAIL.md](docs/MAIL.md) 에 Gmail 등 외부 SMTP 안내, [N8N.md](docs/N8N.md) 에 «SMTP 자격증명» 안내.

### 🔒 보안 보강 (독립 검토 반영)

- 온보딩 폴더를 `0750 root:<접두어>`(그룹 쓰기 없음)로 만들고, 페어링 파일은 기본 `0600 root:root`(n8n 채널만 그룹 읽기). 읽기·쓰기는 `lstat`/`O_NOFOLLOW`/`fstat`(일반 파일·root 소유)로 확인하고 `print.html` 은 `O_EXCL` 로 만든 뒤 `fchown`/`fchmod`.
- 메일 링크를 명령줄이 아니라 0600 임시 파일(`--link-file`)로 전달. 비밀을 명령줄·환경변수로 넘기는 호출이 없는지 전수 점검.
- 링크 서비스: 요청 총 시간 15초·동시 연결 64 상한(초과 503)·비ASCII 입력도 400(바이트 비교)·정확히 `/start/<토큰>` 만 허용·`X-Forwarded-For` 대신 Caddy 가 덮어쓰는 `X-Onboard-Client-IP` 만 신뢰·안내 문구 구분(이미 열림/기간 지남/다시 열어 주세요)·systemd `IPAddressDeny=any`.
- Caddy: `/start/*` 접근 로그 생략(`log_skip`)·로그 필터를 `(?i)(/+start/)[^?]*|\?.*` 로(기본 오류 로그에도 적용)·헤더 읽기 10초 제한.
- webhook 에 링크를 싣는 것은 `ONBOARD_WEBHOOK_INCLUDE_LINK=1`(기본 0)일 때만. `--secret-fd` 가 열려 있지 않으면 표준 출력으로 돌리지 않고 실패. 이메일·ID 검증은 `fullmatch` 와 ASCII 문자 집합.
- print.html 그룹 읽기는 관리자의 «개인 그룹»일 때만. link 를 끄면 남은 기록 삭제, 재발급 때 옛 봉인 예약 취소·새 예약.
- **초기 비밀번호 6자 → 12자**(회원 등록 패치). 첫 로그인 전까지 SSH 비밀번호 인증이 열려 있어 6자(약 35비트)는 짧다는 검토 결과입니다.

### ⚠ 알아 둘 것

- 기존 설치를 업데이트한 뒤 `link` 를 켜려면 Caddy 설정을 다시 만들어야 합니다: `sudo python3 /opt/devmaru-kit/bin/devmaru-install --config /etc/<접두어>/site.env --yes --only 50,53`.
- 이 버전의 새 채널은 실제 메일·메신저 발송, 실서버 설치, 공인 도메인 접근으로는 시험하지 못했습니다(자동 시험은 가짜 서버·가짜 root 기준).

---

## 1.3.0 — 2026-11-22 — 원격 관리(fleet) · 라이브 서버 이관 · GitHub 배포

> 이 버전부터 **GitHub 릴리스**에서 배포합니다(GitLab 저장소는 점검 중). 1.2.2 는 별도 릴리스 없이 이 버전에 포함됩니다.

### ✨ 새로 생긴 것

- 🟢 **`<접두어>-member-update-all --json`** — `--check` 결과를 JSON 으로(`result` READY/BLOCKED/REVIEW · `image` · `summary` 집계). **회원 ID 는 넣지 않으며**, `--json --members` 일 때만 회원별 행(ID 포함)을 냅니다. 종료 코드: 0 READY · 2 BLOCKED(작업 중인 회원이 있음) · 3 REVIEW(개발 컨테이너가 없는 회원) · 1 오류. 기존 `--check` 의 출력·종료 코드는 그대로입니다(BUSY 여도 0).
- 🔒 **공통 정비 락 `/run/<접두어>-maintenance.lock`** — 서버 전체에서 **상태를 바꾸는 정비 작업이 한 번에 하나만** 돌게 합니다: `update` 적용 · `service-update --apply` · `restore apply` · `member-update-all`(적용) · `golden-rc` · `backup-run`. 다른 정비가 실행 중이면 안내를 내고 **종료 코드 75** 로 끝납니다. `--check`·`--plan` 같은 읽기 전용 명령은 락 때문에 막히지 않습니다. 하위 명령은 재진입을 허용합니다(`<접두어>-maint-lib.sh`). 상태는 `sudo <접두어>-maintenance status [--json]`(idle/busy, 읽기 전용).
- 🙈 **마스킹 규칙 공유** — `support-bundle` 의 비밀 마스킹을 `<접두어>-mask-lib.sh` 로 옮겼고, 같은 규칙을 파이프로 쓰는 `<접두어>-mask` 명령을 추가했습니다(`--selftest` 포함). 규칙은 한 곳에서만 고칩니다.
- 🛡 **`agent` 모듈 허용 목록에 읽기 전용 점검 추가** — `golden check` · `member-update-all --check|--json` · `service-update --all --plan|--check` · `maintenance status [--json]`. 인자가 한 칸이라도 다르면 허용되지 않습니다(`member-update-all` 인자 없음, `--json --members`, `--apply`, `golden rc|promote` 등은 거부).

- 🛰 **`devmaru-fleet` 1단계(읽기 전용 원격 점검)** — 관리자 PC 에서 여러 서버를 SSH 로 점검하는 단일 파일 도구(`tools/devmaru-fleet`, Python 표준 라이브러리만): `status`(상태·회원 READY/BUSY 집계·정비 락·킷 버전) · `check`(갱신 가능 여부) · `watch --once`(직전과 비교해 달라진 것만) · `trust`(호스트 키 지문 확인 후 등록) · `doctor`(관리자 PC 점검) · `list` · `log`. 서버에는 아무것도 설치하지 않고 **읽기 전용 명령만** 실행하며(`agent` 모듈의 제한 sudo), 회원 ID·비밀·개인키는 다루지 않습니다. 사용법은 `docs/FLEET.md`.

- 🚀 **`devmaru-fleet` 2단계(원격 설치)** — `verify-release`(sha256 + 서명 `ssh-keygen -Y verify`, 서명 없으면 `--allow-unsigned` 필요) · `install plan`(서버에는 업로드한 파일 외 아무것도 설치하지 않고, 읽기 점검과 원격 `devmaru-install --plan` 만) · `install apply`(서버 이름 직접 입력, `systemd-run` 분리 실행 — 연결이 끊겨도 서버에서 계속) · `install status [--follow]` · `install resume`(재부팅·강제 중지·실패 뒤 이어서). 설치 설정에 비밀 키가 있으면 거부합니다. 발행자용 `sign-release.sh` 추가.
- 🔄 **`devmaru-fleet` 3단계(갱신)** — `update plan|apply|status`(서명 검증 → 서버별 가드 → canary 먼저 → 서버 이름 확인 → 분리 실행 → 킷 버전·doctor 확인, 실패하면 이후 서버 중단, `--rolling N`) · `members plan|apply|status`(작업 중인 회원·컨테이너 없는 회원이 있으면 거부). 다운그레이드·정비 중·Golden 재빌드 디스크 부족은 거부합니다.
- 🌐 **배포처 선택 `DEVMARU_SOURCE=github|gitlab`(기본 github)** — 설치 스크립트(`install.sh`)와 `<접두어>-update` 가 최신 릴리스를 GitHub 에서 찾습니다. 예전 방식(`DEVMARU_BASE` · `DEVMARU_API` · 인자로 준 주소)은 그대로 동작하고, 조회에 실패하면 설치 때 쓴 주소로 되돌아갑니다. ⚠️ GitLab 에서 설치한 서버도 이 버전부터 기본 조회처가 GitHub 로 바뀝니다(되돌리려면 `DEVMARU_SOURCE=gitlab`).
- 🚚 **라이브 서버 이관 애드온 `tools/devmaru-migrate-live`** — 수백 GB 서버를 두 서버가 켜진 채 옮기는 관리자 셸 도구 묶음과 플레이북(`docs/MIGRATE-LIVE.md`). 설정 파일 기반 rsync 그룹 전송(시험 실행 기본·`--seed`·`--final --stopped`·이름 기준 uid/gid 보정) · 정지 확인(루트리스 도커·상주 프로세스·`postmaster.pid`) · 최종 동기화와 «일치» 표 · 회원 계정·해시(지문만 표시) · 도커 이미지 전송과 ID 대조(config 해시 보조) · `docker run` 컨테이너 export · 구/신 서버 목록 비교(누락 헬퍼·드롭인·링크·NIC 고정 방화벽) · netplan IP 교체(콘솔 `netplan try` / 원격 자동 원복 타이머). 기존 `<접두어>-migrate`(암호화 묶음)와는 용도가 다릅니다. 가짜 ssh·rsync·docker 로 분기 시험만 했고 이 판 자체는 실서버에서 실행하지 않았습니다.

### ✅ 확인한 것 (Ubuntu 26.04 VM)
`--json` 의 READY/BLOCKED/오류 종료 코드와 기존 `--check` 호환 · 락 점유 중 `member-update-all`·`service-update`·`golden-rc`·`update --force` 가 75 로 막히고 읽기 전용 명령은 통과 · 재진입 · 락 해제 뒤 정상 동작 · `support-bundle` 번들에 강한 비밀 패턴 0건 · 에이전트 계정으로 허용 7개 통과·거부 8개 거부.
`devmaru-fleet`: 단위 시험 47개(가짜 ssh·실제 `ssh-keygen` 서명) + 별도 리허설 서버에서 실제 VM 으로 — 서명 릴리스 검증 · `trust` · `install plan`(서버에 업로드한 파일 외 변화 없음) · `install apply`(클라이언트를 강제 종료해도 서버 설치 계속, `status --follow` 로 다시 붙어 완료, doctor pass) · 서버 설치 유닛 강제 중지 뒤 `install resume`(5단계부터 이어서 완료) · 이미 설치된 서버는 거부. 3단계(update·members)는 실제 VM 에서 서명한 새 킷으로 — `update plan`(서버 무변화) · `update apply`(canary, 단계 진행 표시, 킷 버전·doctor pass 확인) · 다운그레이드·같은 버전(--force 없이)·정비 락 중 거부(묻기 전에 막음) · `--force` 재적용. 확인하지 못한 것: 서버 여러 대 `--rolling`(단위 시험만), Golden 재빌드가 필요한 갱신의 원격 실행, `members apply` 실서버 실행.
⚠️ `restore apply`·`backup-run` 의 락은 이 VM 에 backup 모듈이 없어 동작까지는 못 보고 문법·훅 위치만 확인했습니다.

---

## 1.2.2 — 2026-11-17

### 🔧 개선

- 🧰 **Golden 이미지 갱신(운영 서버 Golden 0.6.0 반영)** — Claude Code 2.1.326 · Codex 0.169.0 · Paseo 0.16.0 · Antigravity 1.5.9 · Vercel CLI 65.16.0 · pnpm 12.21.0 · Playwright 1.65.1. Dockerfile 의 설치 순서를 정리해 빌드 캐시가 더 잘 맞고, 이미지에 남던 npm 캐시(`/root/.npm`)를 지웠습니다(운영 서버 실측 이미지 약 1.25GB 감소).
- 🧩 **스킬 갱신** — effective-html 번들이 8종(`one-pager` 추가)으로 늘어 Core 스킬이 22종이 됩니다. ui-ux-pro-max · agent-browser 0.43.0 · superpowers 플러그인 v7.0.2 로 올렸습니다(커밋 고정은 `golden/fetch-upstream.sh`).
- 📜 **회원 기본 전역 지침 갱신** — `config/agent-defaults` 가 `2026.11.19-1` 로 바뀌었습니다. `agent-config-link` 가 Antigravity 의 전역 지침(`~/.gemini/config/AGENTS.md`)도 연결합니다. 이미 있는 회원 파일은 덮어쓰지 않으므로(`KEEP`) **새로 만드는 회원에게만** 새 기본값이 적용됩니다.
- 🚀 **`ai-app renew` 가 앱 디렉터리 설정(dir)을 보존**하고, `kordoc-api` 에 OCR·메모·QR 코드 등 새 옵션(`--ocr-rec auto|printed`, `--ocr-det medium`, `--memos` 등, Kordoc REST API 1.11.0)을 반영했습니다.
- 🐤 **`golden canary` 가 옛 canary 데이터를 정리합니다** — 기본은 «목록만» 보여 주고, `AI_CANARY_PRUNE=apply` 일 때만 지웁니다(이번 버전 + 높은 2개 + 떠 있는 canary 는 보존).
- 📦 **서비스 이미지 갱신** — Kordoc 4.24.68(API 1.11.0), n8n 2.47.5, Ollama 0.40.16. 관리형 MCP(kordoc · markitdown · crawl4ai)의 MCP SDK 를 1.32.2 로 올렸습니다.
- 🩹 **설치기가 단계 출력의 깨진 UTF-8 에서 멈추던 것을 고쳤습니다**(`UnicodeDecodeError`) — Golden 빌드 진행 줄을 `cut -c` 가 바이트 단위로 자르면(한글·`…` 가 섞인 빌드 로그) 문자가 중간에서 끊겨 설치기가 중단되던 것을 `errors="replace"` 로 읽도록 바꿨습니다.
- 🩹 **모듈을 일부만 골라 설치한 서버에서 막히던 곳을 고쳤습니다**(Ubuntu 26.04 새 설치 시험에서 확인):
  - `openssh-server` 가 없는 최소 이미지에서 3단계(파일 배포)가 `/etc/ssh/sshd_config.d` 때문에 멈추던 것 → 기본 도구에 `openssh-server` 를 추가했습니다.
  - **막 설치돼 아직 접속을 한 번도 받지 않은 sshd** 에서 3단계 검증(`sshd -t`)이 «Missing privilege separation directory: /run/sshd» 로 실패하던 것(Ubuntu 26.04 의 소켓 활성화 sshd) → 검증 전에 `/run/sshd` 를 만듭니다(`agent-setup` 도 같습니다).
  - **files 모듈을 고르지 않으면 `member-add` 가 «SFTPGo API key unavailable» 로 실패**하던 것 → SFTPGo 계정만 건너뛰고 나머지는 진행합니다(회원 삭제 `member-remove` 도 같은 조건).
  - **n8n 모듈을 고르지 않으면 회원 DB 발급이 «database "n8n" does not exist» 로 실패**하던 것 → n8n 이 설치된 경우에만 보호 DB 목록에 넣습니다.
- 📄 **사무 문서 도구를 기본으로 포함합니다** — LibreOffice(Impress·Writer·Calc)와 한글 글꼴(Noto CJK·Nanum)이 개발환경 이미지에 들어가 pptx·docx·xlsx 를 변환·확인할 수 있습니다(`soffice --headless --convert-to`). 이미지가 약 **+0.6GB** 늘고 빌드 때 Ubuntu 저장소에서 내려받습니다. 용량이 부담이거나 저장소에 접근할 수 없으면 설정 파일(또는 마법사)에서 `GOLDEN_OFFICE=0` 으로 제외하세요.
- 🪟 **Windows 11 설치 안내 + WSL2 준비 스크립트(실험적)** — `docs/INSTALL.md` 에 «Windows PC 에 설치하려면» 절을 추가했습니다. **권장은 Hyper-V·VirtualBox 의 Ubuntu 26.04 VM**(Windows 위에서 직접 시험하지는 못함)이고, WSL2 는 `windows/install-windows.ps1` 로 지원합니다(**실험적**). 이 스크립트는 distro 설치, 부팅 때 distro 를 켜 두는 작업, mirrored 네트워킹(또는 `-Network portproxy`), 같은 LAN 에서만 열리는 방화벽 규칙, 회원 SSH 포트(기본 2222)를 준비하며 `-Apply` 없이 실행하면 계획만 보여 주고 `-Uninstall` 로 되돌립니다. 시험한 범위는 Windows 11 Pro 10.0.26300 · WSL 2.7.3 한 대(스크립트로 만든 distro 에 처음부터 설치, 재부팅 뒤 자동 복구, mirrored·portproxy 두 방식)이며, 사전 점검은 WSL 을 감지하면 경고를 냅니다(차단하지 않음).
- README · ROADMAP 의 버전·스킬 수 표기를 현재 값에 맞췄습니다.

### ✅ 이번 버전에서 확인한 것 · ⚠️ 확인하지 못한 것

**확인한 것** (Ubuntu 26.04 VM 과 Windows 11 WSL2 에서 직접 시험)
- 깨끗한 VM 에서 **처음부터 설치**(최소 모듈 · files·n8n 포함 두 가지)와 회원 등록·DB 발급·회원 SSH 경계(컨테이너 안에서만 실행)·한글 문서 변환.
- **1.2.1 → 1.2.2 `devmaru-update`**: 새 킷 받기·sha256 검증·변경 내역 표시·적용(Golden 이미지 재빌드 포함, 약 9분), 설정·회원 데이터 유지. 실행 중인 회원 컨테이너는 이전 이미지 그대로이고 `member-update-all` 로 바꿉니다(설계대로).
- WSL2 에서 재부팅 뒤 자동 복구(약 2분), 두 네트워크 방식(mirrored · portproxy)과 전환·`-Uninstall`.

**확인하지 못한 것**
- 자동 로그인이 꺼진 Windows PC, 다른 Windows 빌드, 회원이 많을 때의 부하.
- 방화벽·Samba·Cockpit 모듈, 실제 공인 도메인 인증서(`TLS_MODE=acme`)로의 설치.
- 이번 시험은 모두 한 번씩이며, 회원 수십 명 규모나 장기 운영은 시험하지 않았습니다.

### ⬆️ 1.2.1 에서 올릴 때 알아 둘 것

`sudo <접두어>-update` 로 올립니다. Golden 소스가 바뀌어 이미지를 **다시 빌드**하며(콜드 빌드 수십 분 걸릴 수 있음), 이미지 태그는 `1.2.2` 가 됩니다. 이후 `<접두어>-member-update-all` 로 회원 컨테이너를 새 이미지로 바꿉니다. 설정·회원 데이터는 그대로입니다.

---

## 1.2.1 — 2026-11-06

### 🔧 개선

- 🚢 **`service-update` 롤백이 태그·설정 변경도 되돌립니다** — 성공할 때마다 compose 디렉터리를 `last-good` 으로 저장하고, 올린 뒤 헬스가 실패하면 그것으로 복원합니다(이전에는 바꾼 compose 로 돌아가 이전 버전으로 못 돌아갔습니다). last-good 이 없으면 이미지 줄만 되돌립니다. 실패한 변경은 `compose.yml.failed-<시각>` 으로 남습니다. 데이터·DB 는 여전히 자동 복원하지 않습니다. → [서비스 업데이트](docs/SERVICE-UPDATE.md)
- 🔥 **방화벽이 docker 게시 포트에도 적용됩니다** — `apply` 가 `/etc/ufw/after.rules` 에 `DOCKER-USER` 블록을 넣습니다(자동 롤백·`rollback` 때 함께 원복). `plan` 이 docker 게시 포트의 허용/차단을 보여 줍니다. **주의:** 방화벽을 적용하면 SFTP 2022 가 외부에서 실제로 막힙니다. 외부에서 Files(SFTP)를 쓰려면 `ADMIN_CIDRS` 로 대역을 열어야 합니다. → [방화벽](docs/FIREWALL.md)
- 👤 **`member-add` 가 기존 회원 컨테이너 갱신을 안내합니다** — `WORKSPACE_OTHERS=read` 이고 다른 회원 컨테이너가 있으면 완료 메시지에 `member-update-all` 안내가 나옵니다(자동 재생성은 하지 않습니다). `doctor` 경고에도 같은 명령이 나옵니다.
- 🧪 **Golden 도구 정리** — `rc` 가 끝날 때 `releases/<버전>.changes` 작성 안내를 냅니다(없으면 `promote` 가 멈춥니다). `promote` 오류 문구에 할 일을 적었고, 승격 뒤 단발 빌드 이미지로 롤백했을 때 `check` 가 거짓 경고(종료 1)를 내던 것을 고쳤습니다. 파일로 돌릴 때 `rc` 출력 순서가 뒤섞이던 것도 바로잡았습니다.
- 📖 `docs/GOLDEN.md`: Ubuntu 26.04 의 sudo 는 `-E` 를 무시하므로 `sudo CANARY_USER=… ` · `sudo GOLDEN_VOICE=1 …` 형태로 정정했습니다.
- README 의 버전 표기를 현재 버전에 맞췄습니다.

### ✅ 이번 버전에서 확인한 것

공개 한 줄 설치로 1.2.0 새 설치, `devmaru-update` 의 GitLab 최신 릴리스 조회와 1.1.0→1.2.0 업데이트, `golden check|rc|selftest|canary|promote` 와 롤백·`member-update-all` 한 바퀴, `service-update` 실제 헬스 실패 롤백, 방화벽 자동 롤백. **아직 시험하지 못한 것:** 공인 인증서(Let's Encrypt) 발급, SMB 의 QUIC·Windows 접속, 메일 STARTTLS·인증, 방화벽 규칙의 재부팅 후 유지.

### ⬆️ 1.2.0 에서 올릴 때 알아 둘 것

`sudo <접두어>-update` 로 올립니다. Golden 이미지는 바뀌지 않아 다시 빌드하지 않으며, 설정·회원은 그대로 유지됩니다.

---

## 1.2.0 — 2026-11-05

### ✨ 새로 생긴 것

- 🔒 **회원 SSH 경계** — `ssh 회원@서버 '명령'` 이 호스트에서 실행되던 것을 막았습니다. 회원 그룹(관리자 계정 제외)은 sshd `ForceCommand` 로 모든 로그인·명령이 자기 개발환경(dev-<ID>) 안에서 실행되고, 포트 전달(-L)은 꺼집니다. sftp 는 파일 전송만 호스트에서 회원 권한으로 허용합니다. 포트 전달이 필요하면 `/etc/ssh/sshd_config.d/10-<접두어>.conf` 의 `AllowTcpForwarding` 을 바꿉니다.
- 🤖 **`agent` 모듈(선택, 기본 꺼짐)** — AI 에이전트 전용 계정 `<접두어>-agent`(SSH 키 전용 · 비밀번호 잠금 · 만료일), 키 관리 `<접두어>-agent-key add|remove|expire|status`
- 🛡 **제한된 sudo** — 점검·계획·백업 등 읽기성 명령만 비밀번호 없이(정확한 명령줄), 파괴적 명령은 사람 승인. `visudo -c` 실패 시 되돌림
- 📜 **감사 로그** — `/var/log/<접두어>/agent-audit.log`(sudo 로 실행된 명령, 주간 회전), `<접두어>-agent-audit [--tail N]` → [에이전트 계정](docs/AGENT.md)
- ♻️ **복구·이관** — `<접두어>-restore`(`list` · `plan`(기본) · `apply db|config|members|all`)와 `<접두어>-migrate export|import`(gpg 암호 묶음, 접두어·킷·Golden 버전 불일치 점검, 회원 workspace 는 rsync 안내로 분리). 둘 다 파괴적이라 에이전트 sudo 허용 목록에 넣지 않았습니다. → [복구·이관](docs/RECOVERY.md)
- 🚢 **서비스 개별 업데이트** — `<접두어>-service-update <서비스>|--all [--plan|--check|--apply]`: 백업 → 올리기 → 헬스 확인 → 실패 시 롤백. 기본은 `--plan`. → [서비스 업데이트](docs/SERVICE-UPDATE.md)
- 🔥 **방화벽 기본 구성(제안형)** — `<접두어>-firewall plan|apply|status|confirm|rollback`(ufw). 설치기는 적용하지 않고, apply 는 현재 SSH 접속을 점검한 뒤 적용하며 `confirm` 이 없으면 자동 롤백합니다. → [방화벽](docs/FIREWALL.md)
- 📂 **컨테이너 안 읽기 전용 마운트** — `WORKSPACE_OTHERS=read` 이면 다른 회원 workspace 가 컨테이너의 `/members/<회원>` 에 읽기 전용으로 보입니다. `SHARED_DEFAULT=ro`·readers/writers 는 `/shared` ACL 이 컨테이너 안에서도 적용됩니다. 기존 컨테이너는 `member-update-all` 로 재생성해야 반영됩니다. `access status` 가 어긋난 컨테이너를 알려 줍니다.
- 🧪 **Golden 갱신 도구** — `<접두어>-golden check|rc|selftest|canary|promote|progress`: `check`(읽기 전용) → `rc`(RC 빌드·selftest·canary) → `promote`(사람이 직접 승격) → `member-update-all`. 단발 빌드(설치·`update`)는 그대로입니다. 이미지 버전을 킷 버전과 분리했습니다(`GOLDEN_VERSION`). → [Golden](docs/GOLDEN.md)
- 🩺 **진단 묶음** — `<접두어>-support-bundle`: 비밀을 제외·마스킹한 진단 묶음(tar.gz, 권한 600)을 만듭니다(읽기 전용). `--selftest` 로 마스킹만 시험할 수 있습니다. → [지원](docs/SUPPORT.md)
- 👋 **회원 안내 템플릿** — 관리자가 회원에게 전달하는 시작 안내 한 장. → [회원 안내](docs/MEMBER-GUIDE.md)

### 🗑 제거

- 회원 기본 지침(`AGENTS.md`·`CLAUDE.md`)의 «Memory» 절을 뺐습니다 — 킷에 `memory` MCP 가 없어 에이전트가 없는 도구를 찾던 안내입니다. 호출 대상이 없는 Golden 스킬 `memory-save` · `memory-forget` · `memory-status` 는 킷에 실리지 않으며(1.1.0 킷에도 없었음), 옛 설치의 `images/dev/skills/` 에 남은 폴더가 있으면 `update` 가 지웁니다.

### 🔧 개선

- 설치 끝 체크리스트에 mail·smb 안내를 추가하고(해당 모듈을 골랐을 때만), `doctor` 에 smb 점검 2건을 더했습니다.
- `<접두어>-update` 가 새 Golden 을 빌드한 뒤 `GOLDEN_IMAGE` 포인터가 이전 킷 이미지를 가리키고 있으면 새 이미지로 옮깁니다(종전에는 처음 설치한 버전에 머물렀습니다). `promote` 로 더 높은 버전을 올린 서버는 건드리지 않습니다.
- 설치 가이드에 «준비물·하드웨어 기준», «DNS·포트 준비», «자주 나는 실패와 대처»를 추가했습니다(공인 인증서 발급은 아직 시험하지 못했음을 명시).
- 리허설 도구(`rehearsal/run.sh`)가 apt-daily 타이머를 막고 `systemd-run` 으로 설치기를 실행합니다(개발자용).

---

## 1.1.0 — 2026-11-04

### ✨ 새로 생긴 것

- 🔐 **접근 정책** — 관리자가 설정으로 정합니다.
  - `WORKSPACE_OTHERS=none|read` — 다른 회원이 내 workspace 를 읽을 수 있는지 (기본 `none`)
  - `SHARED_DEFAULT=rw|ro` — 공유 공간에서 회원의 기본 권한 (기본 `rw`)
  - 프로젝트별 `--readers` · `--writers`, 관리 명령 `<접두어>-access`(`status` · `set` · `apply` · `verify`)
  - 폴더 권한(ACL) · 파일 서비스(SFTPGo) · Windows 공유(Samba)를 함께 맞춥니다. → [접근 정책](docs/ACCESS.md)
- 🤖 **AI 에이전트와 함께 설치·운영** — Claude Code · Codex 가 읽는 안내서 `AGENTS.md` 와 [사용 가이드](docs/ADMIN-AGENT.md), `doctor --json` 을 추가했습니다.
- 📊 **`doctor --json`** — 점검 결과를 JSON 으로 출력합니다(자동화·에이전트용).
- 🔁 **업데이트가 변경 내역을 보여 줍니다** — `<접두어>-update` 는 최신 릴리스를 조회해 현재 버전 이후의 변경 내역을 보여 주고 확인을 받습니다.
  `--check` 로 확인만, `--yes` 로 질문 없이 적용할 수 있습니다.
- 📖 **문서** — [운영 가이드](docs/OPERATIONS.md)(회원 추가·삭제, DB, 웹 공개, 업데이트, 백업) · [설치 화면 둘러보기](docs/INSTALL-SCREENS.md)(터미널·웹 화면 스크린샷)

- ✉️ **메일 자동 발송 모듈** — SMTP 직접 발송 → n8n 웹훅 → 화면 수동 전달 순으로 대체합니다. → [메일](docs/MAIL.md)
- 🗄 **SMB 모듈(선택)** — Samba + SMB over QUIC(실패 시 tcp:445). QUIC 적재·Windows 11 접속은 미검증. → [SMB](docs/SMB.md)
- 🔁 **n8n 사용/미사용 선택과 워크플로 템플릿**(`member-onboarding`, `ops-notify`, 기본 비활성) → [n8n](docs/N8N.md)
- ✅ **첫 설정 체크리스트** — 설치 끝 화면(터미널·웹)과 설치 가이드에 서비스별로 안내합니다(비밀 값은 싣지 않음).

### 🔧 개선

- 웹 설치 화면: 진행 로그의 글자색을 어두운 배경에서도 잘 보이게 바꿨습니다(성공 초록 · 경고 주황 · 실패 빨강).
- 설치 가이드에 스크린샷을 넣고 형식(줄바꿈 · 표 · 아이콘)을 정리했습니다.
- 서드파티 구성요소 표에 출처 링크를 모두 달았습니다.

### 🐛 수정

- SSH 로 회원 컨테이너에 자동 입장하는 구성(로그인 훅·sudoers·sshd 드롭인)이 킷에 없던 것을 추가했습니다. 안내의 SSH 포트는 `SSH_PORT`(기본 22)를 따릅니다.
- Files(SFTPGo) 비밀번호 동기화(PAM)를 배포·적용합니다.
- 정적 공개용 샌드박스 Caddy 설정과 앱 공개 헬퍼(`app-sync-member` · `site-sync-member`)·타이머(단계 85)가 빠져 있던 것을 추가했습니다.
- Uptime Kuma 외부 접근 블록(관리자 대역 전용)을 추가했습니다. apt 잠금 충돌로 Cockpit 설치가 실패하던 것을 막았습니다.
- 관리형 MCP SDK 를 1.32.2 로 올렸습니다.

- `devmaru-help` 가 회원 추가 명령을 `member-add <username>` 으로만 안내하던 것을 `--email <address>` 를 포함하도록 고쳤습니다.

### ⬆️ 1.0.0 에서 올릴 때 알아 둘 것

0. ⚠️ **1.0.0 에 설치된 `update` 는 1.1.0 릴리스를 읽지 못하고 «현재 버전… 받을 릴리스» 한 줄만 보이고 멈춥니다**(tar 가 `*/VERSION` 을 두 곳에서 찾아 `head -1` 뒤 종료). 먼저 한 번만 `sudo sed -i "s#--wildcards '\*/VERSION'#--wildcards --no-wildcards-match-slash '*/VERSION'#" /usr/local/sbin/<접두어>-update` 를 실행한 뒤 아래 1번을 하세요. 1.1.0 이후는 고쳐져 있습니다.
1. `sudo <접두어>-update` 를 실행하면 변경 내역을 확인한 뒤 적용합니다. 설정·비밀은 그대로 유지됩니다.
2. **새 Golden 이미지**가 빌드됩니다(수 분~수십 분). 이어서 `sudo <접두어>-member-update-all --check` 후 `sudo <접두어>-member-update-all` 로 회원 컨테이너를 갱신해야 접근 정책의 새 동작이 적용됩니다.
3. 새 설정 키(`WORKSPACE_OTHERS` · `SHARED_DEFAULT`)의 기본값은 **기존 동작과 같습니다.** 설정을 바꾸지 않으면 달라지는 것이 없습니다.

---

## 1.0.0 — 2026-11-04

첫 공개 릴리스입니다.

- 설치기(터미널 · 웹 화면), 템플릿 트리, 접두어·서비스 이름·도메인을 설치할 때 정하는 구조
- 회원별 개발환경(Golden) · Paseo 원격 접속 · 웹 공개 · PostgreSQL · n8n · SFTPGo · Kordoc · MarkItDown · Crawl4AI
- `doctor` · `update` · restic 백업 · Cockpit(선택) · 외부 MCP 후보(`mcp-remote`)
