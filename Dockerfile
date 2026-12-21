FROM debian:bookworm-slim AS speech
RUN apt-get update && apt-get install -y --no-install-recommends cmake g++ make git curl ca-certificates
WORKDIR /src
RUN curl -fsSL --retry 3 https://codeload.github.com/ggml-org/whisper.cpp/tar.gz/refs/tags/v1.7.6 | tar xz --strip-components=1 && cmake -B build -DBUILD_SHARED_LIBS=OFF -DWHISPER_BUILD_TESTS=OFF -DGGML_NATIVE=OFF -DCMAKE_BUILD_TYPE=Release && cmake --build build --target whisper-cli -j2
FROM python:3.13-slim
RUN pip install --no-cache-dir flask requests gunicorn langdetect
RUN apt-get update && apt-get install -y --no-install-recommends ffmpeg libgomp1 && rm -r /var/lib/apt/lists/*
COPY --from=speech /src/build/bin/whisper-cli /usr/local/bin/whisper-cli
WORKDIR /app
COPY *.py comic-shelves.json index.html ./
ENV HOME=/tmp
USER 1001:1001
CMD ["gunicorn","--threads","12","--timeout","120","--bind","0.0.0.0:8000","app:app"]
