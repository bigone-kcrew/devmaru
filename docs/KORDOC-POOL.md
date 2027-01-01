# 🗂️ Kordoc 풀 (선택 모듈 `kordoc-pool`)

> 문서 변환(Kordoc)을 **로드밸런서(LB) 뒤의 컨테이너 여러 개**로 돌리고, 요청이 몰리면 컨테이너를 **자동으로 켜고 끄는** 선택 모듈입니다. 선택: **GPU 로 OCR** 가속.
>
> **기본 꺼짐.** 켜지 않으면 지금처럼 `kordoc` 컨테이너 하나가 처리합니다. 코어 8개·메모리 16GB 이상 서버를 권장합니다(작은 서버·Mac 서버는 단일 `kordoc` 이 낫습니다).

## 1. 구성

```
회원 MCP · (선택) 외부 호출
        │  X-Kordoc-Ocr · X-Kordoc-Source: member 헤더
        ▼
kordoc-lb (HAProxy, 회원 망 고정 IP 172.18.255.6:3400 · 호스트 127.0.0.1:3440)
   ├─ 일반 풀  kordoc-g1~g3 (문서·텍스트, CPU, 컨테이너당 동시 3)   ← 보통 1~2대 가동
   └─ 무거운 풀 kordoc-h1~h3 (OCR·큰 스캔, 컨테이너당 동시 1)         ← 보통 1~3대 가동(GPU 선택)
   (합산 /health 는 LB 가 직접 답한다 — health.lua 가 컨트롤러의 health.json 을 읽는다)
<접두어>-kordoc-pool (호스트 systemd) — 컨트롤러: 대기열이 쌓이면 켜고, 한가하면 끄고, 합산 /health 를 만든다
```

- **라우팅**: `X-Kordoc-Ocr` 헤더(true·force → 무거운 풀, false → 일반 풀) → 헤더 없으면 쿼리 `?ocr=` → 둘 다 없으면 본문 5MB 초과는 무거운 풀. 회원(`X-Kordoc-Source: member`)은 대기열에서 앞서고, 그 밖의 요청은 최대 30초 뒤처질 뿐 굶지 않습니다.
- **OCR 이 일반 문서를 막지 않습니다**: 큰 OCR 스캔은 같은 프로세스의 다른 요청을 수십 초 막기 때문에 풀을 나눴습니다.
- **단일 `kordoc` 컨테이너는 그대로 남습니다.** 풀을 걷어내면(`off`) 관리형 MCP 가 다시 그쪽을 봅니다.
- 관리형 MCP(`managed-mcp/kordoc`)는 풀을 켜면 기본 호출처가 `kordoc-lb` 가 되고, OCR 요청마다 헤더를 붙이며 한 회원 프로세스의 동시 OCR 을 1건(`KORDOC_OCR_CONCURRENCY`)으로 제한합니다. **다른 경로(`kordoc-api` CLI·스킬 예시의 `http://kordoc:3400`)는 단일 컨테이너를 그대로 부릅니다**(풀을 거치지 않음).

## 2. 켜기

1. 설치 설정의 `MODULES` 에 `kordoc-pool` 을 추가하고 설치기를 다시 실행합니다(`kordoc` 은 같이 켜집니다). 웹 설치 화면에서는 «설치할 서비스» 에서 고릅니다.
2. **GPU 확인**: NVIDIA GPU 가 감지되면 설치기가 «OCR 에 GPU 를 쓸까요?» 를 묻습니다(웹 화면은 GPU 카드). 결과는 `site.env` 의 `KORDOC_POOL_GPU`(1 = 사용 · 0 = 안 씀)에 저장됩니다. 묻지 못하는 설치(설정 파일에 값이 없음)는 **0** 입니다. GPU 를 쓰려면 설치 전에 `nvidia-container-toolkit` 과 CDI 스펙(`/etc/cdi/nvidia.yaml`)이 준비돼 있어야 합니다. 없으면 경고하고 CPU 로 만듭니다.
3. 설치 단계 66 이 풀 컨테이너를 만들고(처음에는 `g1`·`h1` 만 켜짐), 컨트롤러를 켜고, 회원 망 허용 목록(`/etc/<접두어>/netiso.list` 의 `kordoc-lb`)을 더하고, 관리형 MCP 호출처를 바꿉니다.

끄기: `MODULES` 에서 `kordoc-pool` 을 빼고 설치기를 다시 실행하면 풀을 걷어내고 MCP 를 단일 `kordoc` 으로 되돌립니다(이미지·모델 볼륨·설정은 남김).

## 3. 운영

| 명령 | 용도 |
|---|---|
| `sudo <접두어>-kordoc-pool-setup status` | 컨테이너·판 일치·컨트롤러·LB 서버 상태(읽기 전용) |
| `sudo <접두어>-kordoc-pool-setup upgrade` | 단일 `kordoc` 판이 바뀐 뒤 풀 이미지를 새 판으로 교체(설치기·`update` 도 같은 일을 한다) |
| `sudo <접두어>-kordoc-pool status` | 컨트롤러의 판단(가드·대기열) |
| `sudo <접두어>-doctor` | 컨트롤러·LB·판 일치·GPU 점검(모두 «경고») |

- **판이 다르면 확장이 멈춥니다**: `kordoc` 서비스 업데이트 뒤 풀 판이 다르면 컨트롤러가 새로 켜지 않습니다(판이 섞이지 않게). `upgrade` 로 맞추세요.
- **설정**: `/etc/<접두어>/kordoc-pool.json`(설치 때 서버 코어·메모리로 만든 값. 직접 고친 뒤 `systemctl restart <접두어>-kordoc-pool`). 주요 값: `load_max`(호스트 load 가 넘으면 켜지 않음) · `mem_min_mb`(가용 메모리 최소) · `total_max` · 풀별 `min`/`max` · `quiet_minutes`(켜기·끄기를 쉬는 «분», 기본 없음) · `embed_windows`(임베딩이 몰리는 시각, 기본 없음) · `heavy_cap_when_embedding`.
- **임베딩 보호**: Ollama 모듈이 있으면 최근 3분의 `/api/embed` 호출률이 `embed_calls_per_min`(기본 60)을 넘거나 `embed_windows` 안이면 무거운 풀을 1대로 제한합니다. 이 장치는 **실부하로 검증하지 않았습니다**(값은 임의).
- **얼리기**: `touch /run/<접두어>-kordoc-pool.freeze` 하면 새로 켜지 않습니다. 정비 락(`<접두어>-maintenance`)이 잡혀 있어도 멈춥니다.

## 3-1. 1.23.0 — PDF 의 OCR 필요한 쪽을 자동으로 처리(래퍼 API 1.18.1)

- **OCR 을 안 준 PDF**는 먼저 OCR 없이 변환하고(빠름), 결과에 `NEEDS_OCR`·`SKIPPED_IMAGE` 경고가 있거나 **그림 블록(`image`)이 남아 있으면** 무거운 풀로 `ocr=true` 재요청해 그 결과를 돌려줍니다(응답에 `"ocrAuto": true`). 엔진이 OCR 을 끈 변환에서는 쪽 넓이 5% 미만 그림을 **경고 없이** 건너뛰기 때문에 경고만 보면 작은 표·산식 그림이 빠집니다. 글자만 있는 PDF 는 재요청이 없고, HWP·DOCX·XLSX 등 다른 형식은 그대로입니다.
- 이전에는 래퍼가 `ocr` 를 안 받으면 «끔» 으로 넘겨 일부 쪽이 조용히 빠졌습니다. 이제 `ocr=false` 를 **명시한** 요청만 OCR 없이 돌고, 쪽이 빠졌으면 응답에 `notice`(한국어·영어)가 붙습니다. `?ocr=` 도 읽고, 폼 값과 다르면 400 입니다.
- **글자층이 멀쩡한데 «특수문자 비율 높음» 으로만 NEEDS_OCR 가 된 PDF(1.23.1)**: 자동 OCR 이 멀쩡한 글자층을 오독으로 덮어쓰지 않게, 그 까닭(`high_control`·`high_pua`)뿐이고 그림 신호가 없으면 OCR 결과와 **한글 낱말을 견줘** 글자층을 믿을지 정합니다(공백·기호는 무시하고 견줌). ① 문서 전체 양방향 일치율(작은 값) `KORDOC_TEXTLAYER_KEEP`(기본 0.8) 미만 ② 첫 글 한글 낱말이 `KORDOC_TEXTLAYER_MINWORDS`(10) 미만인데 OCR 글은 그 이상인 쪽이 앞뒤 1쪽 창에도 없으면(쪽 경계 이동은 제외) «기호뿐» ③ 낱말 `KORDOC_TEXTLAYER_PAGEMIN`(30) 이상인 쪽의 낱말이 OCR 글 앞뒤 1쪽 창에 `KORDOC_TEXTLAYER_PAGEKEEP`(0.5) 미만 — 하나라도 걸리면 «깨진 글꼴» 로 보고 **OCR 결과 + `notice`(ocr=force 로 다시 요청하세요)**, 모두 통과하면 **첫 글(응답 `ocrCheck:"textlayer-kept"`)**. 첫 글·OCR 글 모두 한글 낱말이 10개 미만이면(영문 등) OCR 결과 + 주의 `notice`. 로그에 `verdict`·`ratio`·`judged`·`pageBroken`·`worstWin`·`boundary`·`ocrShort` 수치만 남습니다. 한계: OCR 이 «까닭이 잡힌 쪽» 만 읽으므로, 까닭이 안 잡힌 깨진 쪽은 두 글이 똑같이 기호라 판정에서 빠집니다.
- **관리형 MCP 도 같습니다(1.23.1)**: `parse_document`·`parse_pages` 에 `ocr` 를 안 주면 같은 판정을 적용하고 안내문은 응답 `content` 맨 앞 항목(`[안내 / Notice] …`)으로 넣습니다. `ocr` 인자가 없는 `parse_chunks`·`parse_table`·`parse_form` 은 공식 기본 동작 그대로입니다.
- 재요청이 실패(시간 초과 150초 `KORDOC_RETRY_TIMEOUT_MS`·동시 상한 4 `KORDOC_RETRY_MAX`·`OCR_FAILED`)하면 첫 결과에 `notice` 를 붙여 돌려줍니다(오류로 끝나지 않음). `OCR_FAILED` 는 한 번 더 시도합니다. 무거운 풀 컨테이너(`KORDOC_POOL=heavy`)는 재요청 없이 그 자리에서 다시 변환합니다.
- 컨테이너 로그에 한 줄 JSON(`"ev":"ocr_auto"` — `outcome`·`reason`·`firstMs`·`retryMs`)이 남습니다. 파일 이름·내용은 남지 않습니다. 재요청 비율·시간을 보고 한도를 조정하세요.
- **풀이 없는 단일 `kordoc`** 도 같은 동작입니다(재요청 주소 기본값 `http://kordoc:3400` 이 자기 자신).
- 회원 CLI `kordoc-api` 는 `--ocr` 를 안 주면 값을 보내지 않도록 바뀌어야 이 동작이 보입니다(이전 Golden 의 CLI 는 `ocr=false` 를 명시해 보냅니다 — Golden 갱신 뒤 적용).

## 3-2. LB 변경(1.23.0)

- **`/health` 는 LB 가 직접 답합니다(`health.lua`)**: 컨트롤러가 1초마다 쓰는 `health.json` 을 읽고, 파일이 없거나 `ts`(쓴 시각)가 없거나 30초 넘게 오래됐거나 `ok:true` 가 아니면 503 입니다 — 컨트롤러가 멈추면 `/health` 도 503. 옛 `kordoc-health`(nginx) 컨테이너는 없어지고 `setup apply` 가 남은 것을 걷어냅니다.
- **우선순위는 등급**: 회원 표식(`X-Kordoc-Source: member`)은 «등급 0», 그 밖의 요청은 «등급 1» 이라 대기열에서 회원이 항상 먼저입니다(옛 +30초 방식은 오래 기다린 일괄 요청이 새 회원 요청을 앞지를 수 있었습니다).
- 로그에 `{Host|출처}` 가 찍혀 호출 주소별 요청 수를 셀 수 있고(`docker logs kordoc-lb | grep -o '{[^}]*}' | sort | uniq -c`), `/health`·stats 호출은 로그에서 빠집니다.

## 4. 한계 — 솔직히

- **GPU 결과 동일성은 설치마다 검증하지 않습니다.** 개발 서버(RTX 3050 6GB)에서 `NVIDIA_TF32_OVERRIDE=0` 일 때 CPU 와 GPU 결과가 같음(28/28)을 확인했고 이 값이 기본입니다. 다른 GPU 에서는 확인하지 못했습니다. GPU 이미지는 CUDA 13 계열 라이브러리를 **고정 버전**으로 받아 얹습니다(빌드에 수 분~십수 분, 이미지 약 +2GB — 그 라이브러리의 라이선스는 NVIDIA 조건을 따릅니다).
- **VM 시험을 하지 않았습니다.** 단위(컨트롤러 판단)·렌더·설치기 질문·LB 라우팅(실제 `haproxy.cfg`)은 시험했지만, 풀 컨테이너 기동·GPU OCR·판 교체는 실제 서버에서 확인해야 합니다. 그 서버가 한 곳(개발 서버)뿐입니다.
- **풀 컨테이너가 최대 5대**라 메모리를 많이 쓸 수 있습니다(컨테이너당 6GB 한도). 가드(`mem_min_mb`)는 «새로 켜기» 만 막고 이미 켜진 컨테이너를 끄지는 않습니다.
- Linux 전용입니다(컨트롤러가 `/proc` 의 load·압력을 읽음). Mac 서버는 지원하지 않습니다.
- OCR 모델은 단일 `kordoc` 이 이미 받은 것을 복사하고, 없으면 풀이 **처음 OCR 할 때 내려받습니다**(인터넷 필요, 모든 풀 컨테이너가 같은 볼륨 `kordoc-pool-models` 를 공유).
