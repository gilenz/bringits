#!/usr/bin/env bash
# Verify the tools this project needs, and fetch the two it can install itself.
#
# set -e: stop at the first failing command.
# set -u: treat an unset variable as an error (catches typos in var names).
# set -o pipefail: a pipeline fails if ANY stage fails, not just the last one.
set -euo pipefail

# Directory of this script's parent, i.e. the repo root, regardless of where
# the script was invoked from.
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# Tools we download land here rather than in /usr/local/bin, so this project
# never modifies the system and `rm -rf bin/` fully undoes it. .gitignore'd.
BIN_DIR="${REPO_ROOT}/bin"
mkdir -p "${BIN_DIR}"

# Pinned for reproducibility. Override with: ISTIO_VERSION=1.31.0 make up
ISTIO_VERSION="${ISTIO_VERSION:-1.32.0}"

have() { command -v "$1" >/dev/null 2>&1; }

# --- tools that must already be installed -----------------------------------
missing=()
for tool in docker kubectl helm curl; do
  have "$tool" || missing+=("$tool")
done
if [ ${#missing[@]} -gt 0 ]; then
  echo "ERROR: missing required tools: ${missing[*]}" >&2
  echo "Install them first (all are free):" >&2
  echo "  brew install kubectl helm        # docker: Docker Desktop" >&2
  exit 1
fi

# --- the Docker daemon must actually be running, not just the CLI present ----
if ! docker info >/dev/null 2>&1; then
  echo "ERROR: the Docker daemon is not responding. Start Docker Desktop." >&2
  exit 1
fi

# --- kind --------------------------------------------------------------------
# macOS: Homebrew. Linux (including CI runners, which have no Homebrew):
# download the release binary into ./bin, the same way istioctl is fetched below.
if ! have kind; then
  KIND_VERSION="${KIND_VERSION:-v0.33.0}"
  if have brew; then
    echo "kind not found; installing with Homebrew..."
    # Quiet and deterministic: no auto-update, no hint banners.
    HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_ENV_HINTS=1 brew install kind
  else
    echo "kind not found; downloading ${KIND_VERSION} into ./bin ..."
    kind_os="$(uname -s | tr '[:upper:]' '[:lower:]')"   # darwin | linux
    kind_arch="$(uname -m)"
    case "${kind_arch}" in
      x86_64)  kind_arch="amd64" ;;
      aarch64) kind_arch="arm64" ;;
    esac
    curl -fsSL -o "${BIN_DIR}/kind" \
      "https://github.com/kubernetes-sigs/kind/releases/download/${KIND_VERSION}/kind-${kind_os}-${kind_arch}"
    chmod +x "${BIN_DIR}/kind"
    # The Makefile puts ./bin first on PATH, but this script may also be run
    # directly, so make the new binary visible to the version report below.
    PATH="${BIN_DIR}:${PATH}"
  fi
fi

# --- istioctl ----------------------------------------------------------------
# Downloaded into ./bin rather than installed system-wide. The Makefile puts
# ./bin on PATH, so this copy is the one that gets used.
if [ ! -x "${BIN_DIR}/istioctl" ]; then
  echo "istioctl not found; downloading v${ISTIO_VERSION} into ./bin ..."
  # Map uname output to the names Istio uses in its release filenames.
  # Translate uname output into the names Istio uses in its release assets.
  # tr, not bash 4's ${var,,}: macOS ships bash 3.2 and would syntax-error.
  os="$(uname -s | tr '[:upper:]' '[:lower:]')"   # darwin | linux
  # Istio publishes the macOS build as "osx", not "darwin".
  [ "${os}" = "darwin" ] && os="osx"
  arch="$(uname -m)"                              # arm64 | x86_64
  case "${arch}" in
    x86_64)  arch="amd64" ;;
    aarch64) arch="arm64" ;;
  esac
  url="https://github.com/istio/istio/releases/download/${ISTIO_VERSION}/istioctl-${ISTIO_VERSION}-${os}-${arch}.tar.gz"
  # -f: fail loudly on HTTP 404 instead of saving the error page as a tarball.
  # -L: follow the redirect GitHub issues to its CDN.
  curl -fsSL "${url}" | tar -xz -C "${BIN_DIR}" istioctl
  chmod +x "${BIN_DIR}/istioctl"
fi

echo "preflight OK"
echo "  docker   $(docker version --format '{{.Server.Version}}')"
echo "  kubectl  $(kubectl version --client -o json | sed -n 's/.*"gitVersion": "\([^"]*\)".*/\1/p' | head -1)"
echo "  helm     $(helm version --short)"
echo "  kind     $(kind version)"
echo "  istioctl $("${BIN_DIR}/istioctl" version --remote=false 2>/dev/null | tail -1)"
