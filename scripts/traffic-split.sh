#!/usr/bin/env bash
# Send N requests from a pod inside the mesh and print the count per version.
set -euo pipefail

NAMESPACE="${NAMESPACE:-app}"
SERVICE="${SERVICE:-app}"
PORT="${PORT:-8080}"
# Default 100, as the exercise asks. Override: REQUESTS=1000 make split
REQUESTS="${REQUESTS:-100}"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/lib.sh
. "${REPO_ROOT}/scripts/lib.sh"

ensure_curl_pod

echo ">> sending ${REQUESTS} requests to http://${SERVICE}:${PORT}/ from pod ${CURL_POD}"

output="$(send_requests "${REQUESTS}" "${SERVICE}" "${PORT}")"

echo
echo "count  version"
# sort groups identical lines together, which is what uniq -c needs (uniq only
# collapses ADJACENT duplicates). -rn then puts the biggest count first.
echo "${output}" | sort | uniq -c | sort -rn

echo
echo "expected roughly 90 v1 / 10 v2 -- it is a weighted random split, not a quota,"
echo "so some run-to-run variance is normal."
