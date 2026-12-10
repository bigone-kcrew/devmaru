FROM node:24.21.0-bookworm

WORKDIR /app

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        chromium \
        ca-certificates \
        fonts-noto-cjk \
    && rm -rf /var/lib/apt/lists/*

ENV PUPPETEER_EXECUTABLE_PATH=/usr/bin/chromium
# Linux 에는 한/글 자체 저장 엔진이 없다 — hancomFallback 을 끈다(API 1.12.0)
ENV KORDOC_NO_HANCOM=1

COPY package.json package-lock.json ./

RUN npm ci --omit=dev --no-audit --no-fund \
    && npm cache clean --force

# 선택 의존성이 조용히 빠지지 않았는지 빌드 때 확인(HWP5 저장 @rhwp/core · HEIC 입력 libheif-js)
RUN node -e "import('@rhwp/core').then(()=>import('libheif-js')).then(()=>console.log('optional deps ok'))"

COPY inspect-kordoc.mjs ./
COPY src ./src

USER node

EXPOSE 3400

CMD ["node", "src/server.mjs"]
