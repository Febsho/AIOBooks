FROM debian:bookworm-slim AS speech
RUN apt-get update && apt-get install -y --no-install-recommends cmake g++ make git curl ca-certificates
WORKDIR /src
RUN curl -fsSL --retry 3 https://codeload.github.com/ggml-org/whisper.cpp/tar.gz/refs/tags/v1.7.6 | tar xz --strip-components=1 && cmake -B build -DBUILD_SHARED_LIBS=OFF -DWHISPER_BUILD_TESTS=OFF -DGGML_NATIVE=OFF -DCMAKE_BUILD_TYPE=Release && cmake --build build --target whisper-cli -j2
FROM debian:trixie-slim AS aidoku
ARG TARGETARCH
RUN apt-get update && apt-get install -y --no-install-recommends curl ca-certificates
RUN set -eu; case "$TARGETARCH" in \
    arm64) arch=aarch64; sha=fb17fea6cb2b946307467b668da9fa27a7f444309e856c3834c507d8152fe662 ;; \
    amd64) arch=x86_64; sha=d5212a34de4b00f9972c43dc15d390da4ff8b071616b4e1e0fec391cd6d6bb66 ;; \
    *) exit 1 ;; esac; \
    curl -fsSL --retry 3 "https://github.com/Sumidoku/Sumidoku/releases/download/v1.24.0/sumidoku_1.24.0_${arch}-unknown-linux-gnu.tar.gz" -o runner.tar.gz; \
    echo "$sha  runner.tar.gz" | sha256sum -c -; \
    tar -xzf runner.tar.gz --strip-components=1 --wildcards '*/sumidoku-server'
FROM python:3.13-slim-trixie
COPY --from=aidoku --chmod=755 /sumidoku-server /usr/local/bin/sumidoku-server
COPY LICENSE.sumidoku /usr/share/doc/sumidoku/LICENSE
RUN pip install --no-cache-dir flask requests gunicorn langdetect PyMuPDF regex ctranslate2 sentencepiece
RUN apt-get update && apt-get install -y --no-install-recommends ffmpeg par2 unar libgomp1 tesseract-ocr tesseract-ocr-eng tesseract-ocr-deu tesseract-ocr-jpn tesseract-ocr-fra tesseract-ocr-spa tesseract-ocr-ita && rm -r /var/lib/apt/lists/*
COPY --from=speech /src/build/bin/whisper-cli /usr/local/bin/whisper-cli
WORKDIR /app
COPY static/ ./static/
COPY *.py comic-shelves.json index.html portal.html ./
ENV HOME=/tmp
USER 1001:1001
# Sessions and state locks are process-local.
CMD ["gunicorn","--workers","1","--threads","32","--timeout","120","--bind","0.0.0.0:8000","app:app"]
