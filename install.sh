#!/usr/bin/env bash
# Install molarchy from the latest GitHub Release into PREFIX (default: ~/.local).
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/guzhane/molarchy/main/install.sh | bash
#   PREFIX=/usr/local curl -fsSL ... | sudo -E bash

set -euo pipefail

REPO="guzhane/molarchy"
PREFIX="${PREFIX:-$HOME/.local}"

die() {
  printf 'molarchy install: %s\n' "$*" >&2
  exit 1
}

need() {
  command -v "$1" >/dev/null 2>&1 || die "missing required tool: $1"
}

need curl
need tar
need sha256sum
need install

case "$(uname -s)" in
  Linux) ;;
  *) die "molarchy only supports Linux (Arch / Omarchy)" ;;
esac

case "$(uname -m)" in
  x86_64) ARCH=amd64 ;;
  aarch64 | arm64) ARCH=arm64 ;;
  *) die "unsupported architecture: $(uname -m)" ;;
esac

if [[ -n ${MOLARCHY_VERSION:-} ]]; then
  TAG="${MOLARCHY_VERSION#v}"
  TAG="v${TAG}"
else
  # Follow /releases/latest redirect instead of calling the rate-limited API.
  LATEST_URL=$(curl -fsSL -o /dev/null -w '%{url_effective}' "https://github.com/${REPO}/releases/latest")
  TAG="${LATEST_URL##*/}"
  [[ $TAG == v* ]] || die "could not determine latest release tag"
fi

ARCHIVE="molarchy-${TAG}-linux-${ARCH}.tar.gz"
BASE_URL="https://github.com/${REPO}/releases/download/${TAG}"

TMPDIR=$(mktemp -d)
trap 'rm -rf "$TMPDIR"' EXIT

printf 'Downloading %s (%s)...\n' "$ARCHIVE" "$TAG"
curl -fsSL "${BASE_URL}/${ARCHIVE}" -o "${TMPDIR}/${ARCHIVE}"
curl -fsSL "${BASE_URL}/SHA256SUMS" -o "${TMPDIR}/SHA256SUMS"

printf 'Verifying SHA-256 checksum...\n'
(
  cd "$TMPDIR"
  grep -F "  ${ARCHIVE}" SHA256SUMS | sha256sum -c - >/dev/null
) || die "checksum verification failed for ${ARCHIVE}"

tar -xzf "${TMPDIR}/${ARCHIVE}" -C "$TMPDIR"
STAGE="${TMPDIR}/molarchy-${TAG}-linux-${ARCH}"

mkdir -p "${PREFIX}/bin" "${PREFIX}/lib" "${PREFIX}/share"
install -Dm755 "${STAGE}/bin/molarchy" "${PREFIX}/bin/molarchy"
rm -rf "${PREFIX}/lib/molarchy"
cp -a "${STAGE}/lib/molarchy" "${PREFIX}/lib/molarchy"

install -Dm644 "${STAGE}/share/bash-completion/completions/molarchy" \
  "${PREFIX}/share/bash-completion/completions/molarchy"
install -Dm644 "${STAGE}/share/zsh/site-functions/_molarchy" \
  "${PREFIX}/share/zsh/site-functions/_molarchy"
install -Dm644 "${STAGE}/share/fish/vendor_completions.d/molarchy.fish" \
  "${PREFIX}/share/fish/vendor_completions.d/molarchy.fish"
install -Dm644 "${STAGE}/share/licenses/molarchy/LICENSE" \
  "${PREFIX}/share/licenses/molarchy/LICENSE"

printf 'Installed molarchy %s to %s/bin/molarchy\n' "$TAG" "$PREFIX"

case ":${PATH}:" in
  *":${PREFIX}/bin:"*) ;;
  *) printf 'Note: add %s/bin to your PATH to run molarchy directly.\n' "$PREFIX" ;;
esac

printf 'Try: %s/bin/molarchy clean --dry-run\n' "$PREFIX"
