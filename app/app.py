"""Tiny demo web service.

Exposes:
  GET /         -> the value of the VERSION env var (used to count the traffic split)
  GET /health   -> liveness probe target
  GET /ready    -> readiness probe target
  GET /metrics  -> Prometheus text format
"""

import os

from flask import Flask, Response, jsonify, request
from prometheus_client import CONTENT_TYPE_LATEST, Counter, Gauge, generate_latest

# Which copy of the app this is. The Helm chart sets this to "v1" or "v2".
# Default "dev" so the image is still runnable with a plain `docker run`.
VERSION = os.environ.get("VERSION", "dev")

app = Flask(__name__)

# Counter = monotonically increasing total. Labels let us slice by endpoint,
# HTTP status and version without creating a separate metric per combination.
REQUESTS = Counter(
    "app_requests_total",
    "Total HTTP requests handled.",
    ["path", "method", "status", "version"],
)

# Gauge = a value that can go up or down. Here it never changes; it exists so
# every scrape carries the version as a label you can join on in PromQL.
INFO = Gauge("app_info", "Static app info; value is always 1.", ["version"])
INFO.labels(version=VERSION).set(1)


@app.after_request
def record_request(response):
    """Runs after every request, including /health and /metrics.

    after_request (not before_request) because only here do we know the
    final status code.
    """
    REQUESTS.labels(
        path=request.path,
        method=request.method,
        status=response.status_code,
        version=VERSION,
    ).inc()
    return response


@app.get("/")
def index():
    """Return just the version string, newline-terminated.

    Plain text on purpose: scripts/traffic-split.sh pipes 100 of these
    straight into `sort | uniq -c`, so any JSON wrapper would have to be
    parsed back out.
    """
    return Response(VERSION + "\n", mimetype="text/plain")


@app.get("/health")
def health():
    """Liveness: is the process alive and able to serve at all?

    Deliberately checks nothing external. If this ever failed on a
    dependency outage, Kubernetes would restart a perfectly healthy pod.
    """
    return jsonify(status="ok", version=VERSION)


@app.get("/ready")
def ready():
    """Readiness: should this pod receive traffic right now?

    This is where a real service would check its database connection or a
    warm cache. There is nothing to check here, so it mirrors /health --
    but it is a separate endpoint so the distinction stays visible.
    """
    return jsonify(status="ready", version=VERSION)


@app.get("/metrics")
def metrics():
    """Prometheus scrape endpoint.

    generate_latest() renders every registered metric in the Prometheus
    text exposition format. CONTENT_TYPE_LATEST is the matching
    Content-Type header, which is what makes a scraper accept the body.
    """
    # content_type= (not mimetype=) because CONTENT_TYPE_LATEST already
    # carries a charset; mimetype= would append a second one.
    return Response(generate_latest(), content_type=CONTENT_TYPE_LATEST)


if __name__ == "__main__":
    # Local development only. In the container, gunicorn imports `app`
    # from this module and serves it instead -- see the Dockerfile CMD.
    app.run(host="0.0.0.0", port=8080)
