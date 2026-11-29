#!/usr/bin/env bash
# Pass/fail check on the traffic split, for CI.
#
# Deliberately does NOT assert exactly 90/10. The weight is a per-request
# probability, not a quota, so an equality check would be a flaky test that
# fails for no reason every few runs. We assert the SHAPE of the result:
#   - both versions are reachable at all
#   - v1 receives clearly more than v2
# Those hold for any sane weighting and break loudly if the VirtualService is
# missing, misweighted, or bypassed.
set -euo pipefail

NAMESPACE="${NAMESPACE:-app}"
SERVICE="${SERVICE:-app}"
PORT="${PORT:-8080}"
# 300 rather than 100: a bigger sample makes the v1 > v2 margin comfortable, so
# the test cannot fail on an unlucky run.
REQUESTS="${REQUESTS:-300}"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/lib.sh
. "${REPO_ROOT}/scripts/lib.sh"

ensure_curl_pod

echo ">> sending ${REQUESTS} requests from pod ${CURL_POD}"
output="$(send_requests "${REQUESTS}" "${SERVICE}" "${PORT}")"

# grep -c counts matching lines. `|| true` because grep exits 1 on zero matches,
# which set -e would treat as a fatal error rather than the "0" we want.
v1="$(echo "${output}" | grep -c '^v1$' || true)"
v2="$(echo "${output}" | grep -c '^v2$' || true)"
total=$((v1 + v2))

echo
echo "count  version"
printf '%5d  v1\n%5d  v2\n' "${v1}" "${v2}"
echo

fail() { echo "FAIL: $*" >&2; exit 1; }

[ "${total}" -eq "${REQUESTS}" ] || fail "only ${total}/${REQUESTS} responses were v1 or v2; the rest errored"
[ "${v1}" -gt 0 ] || fail "v1 received no traffic -- app-v1 may be down or the subset is wrong"
[ "${v2}" -gt 0 ] || fail "v2 received no traffic -- app-v2 may be down or the subset is wrong"
[ "${v1}" -gt "${v2}" ] || fail "v1 (${v1}) did not receive more traffic than v2 (${v2}); the 90/10 weighting is not being applied"

# Report the observed percentage for the log. Informational only -- not asserted.
pct=$(( v1 * 100 / total ))
echo "PASS: both versions reachable, v1 > v2 (v1 at ${pct}% of ${total}, nominal 90%)"
