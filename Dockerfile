# syntax=docker/dockerfile:1

FROM python:3.12-slim AS flutter-build
ARG FLUTTER_VERSION=3.47.5
ARG FLUTTER_ARCHIVE_SHA256=2132e990f236f8d22e7c6314b29a191a95b10d7cbcfec9b4e2e303d996652cbb
ENV FLUTTER_HOME=/opt/flutter \
    PATH=/opt/flutter/bin:/opt/flutter/bin/cache/dart-sdk/bin:${PATH}
RUN apt-get update \
    && apt-get install --yes --no-install-recommends ca-certificates curl git libglu1-mesa unzip xz-utils zip \
    && rm -rf /var/lib/apt/lists/* \
    && curl --fail --location --retry 5 --output /tmp/flutter.tar.xz \
        "https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_${FLUTTER_VERSION}-stable.tar.xz" \
    && echo "${FLUTTER_ARCHIVE_SHA256}  /tmp/flutter.tar.xz" | sha256sum --check --status \
    && tar --extract --xz --file /tmp/flutter.tar.xz --directory /opt \
    && rm /tmp/flutter.tar.xz \
    && git config --global --add safe.directory /opt/flutter \
    && flutter config --no-analytics \
    && flutter precache --web
WORKDIR /src/app
COPY app/pubspec.yaml app/pubspec.lock ./
RUN flutter pub get --enforce-lockfile
COPY app/ ./
RUN flutter build web --release --no-wasm-dry-run

FROM python:3.12-slim AS runtime

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PYTHONPATH=/app \
    HOST=0.0.0.0 \
    PORT=8765 \
    APP_MODE=demo \
    DATABASE_PATH=/data/db/qingyan.sqlite3 \
    UPLOAD_DIR=/data/uploads \
    STATIC_DIR=/app/web \
    DEMO_RESET_INTERVAL_SECONDS=0

WORKDIR /app
COPY server/requirements-lock.txt /tmp/requirements-lock.txt
RUN python -m pip install --no-cache-dir --requirement /tmp/requirements-lock.txt \
    && groupadd --system --gid 10001 qingyan \
    && useradd --system --uid 10001 --gid qingyan --create-home --home-dir /home/qingyan --shell /usr/sbin/nologin qingyan \
    && mkdir -p /data/db /data/uploads \
    && chown -R qingyan:qingyan /data

COPY --chown=qingyan:qingyan server/ /app/server/
COPY --from=flutter-build --chown=qingyan:qingyan /src/app/build/web/ /app/web/

USER qingyan
EXPOSE 8765
HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --retries=3 \
    CMD python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8765/health', timeout=3)" || exit 1

CMD ["python", "-m", "uvicorn", "server.main:app", "--host", "0.0.0.0", "--port", "8765"]
