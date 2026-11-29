# Pinned minor version. "slim" is the Debian-based image without the build
# toolchain and docs -- about 10x smaller than the full python image, and all
# three of our dependencies ship prebuilt wheels so nothing needs compiling.
FROM python:3.12-slim

# PYTHONDONTWRITEBYTECODE: skip .pyc files; the layer is read-only anyway.
# PYTHONUNBUFFERED: send stdout/stderr straight out, so `kubectl logs` shows
#   log lines as they happen instead of when the buffer fills.
ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

WORKDIR /app

# Copy requirements before the source. Docker caches each layer, so editing
# app.py reuses the cached pip layer instead of reinstalling every build.
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY app.py .

# Run as a non-root user. If the container is ever compromised, the attacker
# lands as uid 10001 with no write access to anything that matters.
RUN useradd --uid 10001 --no-create-home --shell /usr/sbin/nologin appuser
USER 10001

# Documentation only -- it publishes nothing by itself. The Service and the
# container port in the Helm chart are what actually route traffic here.
EXPOSE 8080

# gunicorn, not `flask run`: the Flask dev server is single-threaded and
# explicitly not for production.
#   --workers 1  : prometheus_client keeps counters in process memory. With
#                  more than one worker each would hold its own counts and
#                  /metrics would return whichever worker answered the scrape.
#                  One worker keeps the numbers honest. (The real fix for
#                  multi-worker is prometheus_client's multiprocess mode.)
#   --threads 4  : concurrency within that single worker, enough for probes
#                  plus the 100-request traffic script.
#   app:app      : module `app`, Flask object `app`.
CMD ["gunicorn", "--bind", "0.0.0.0:8080", "--workers", "1", "--threads", "4", \
     "--access-logfile", "-", "app:app"]
