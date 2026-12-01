#!/usr/bin/env bash
set -euo pipefail

# Fetches the ABI-pinned official precompiled macOS llama.framework from ggml-org/llama.cpp.
# IMPORTANT: CLlamaBridge.c matches the exact C struct layout and symbols of b9310
# (llama_model_params = 72B, llama_context_params = 144B, llama_batch = 56B).
# Only bump LLAMA_CPP_TAG together with verifying CLlamaBridge.c ABI sizes and symbols.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TARGET_FRAMEWORK="$ROOT_DIR/Frameworks/llama.framework"
LLAMA_CPP_TAG="${LLAMA_CPP_TAG:-b9310}"

if [[ -d "$TARGET_FRAMEWORK" && -f "$TARGET_FRAMEWORK/llama" ]]; then
  echo "==> llama.framework already present at $TARGET_FRAMEWORK"
  exit 0
fi

ARCHIVE_NAME="llama-${LLAMA_CPP_TAG}-xcframework.zip"
DOWNLOAD_URL="https://github.com/ggml-org/llama.cpp/releases/download/${LLAMA_CPP_TAG}/${ARCHIVE_NAME}"
TMP_DIR="$(mktemp -d /tmp/sentencecoach-llama-XXXXXX)"
trap 'rm -rf "$TMP_DIR"' EXIT

echo "==> Downloading ${DOWNLOAD_URL}..."
curl -fL --retry 3 --retry-delay 2 -o "$TMP_DIR/$ARCHIVE_NAME" "$DOWNLOAD_URL"

echo "==> Extracting macOS llama.framework..."
ditto -x -k "$TMP_DIR/$ARCHIVE_NAME" "$TMP_DIR/extracted"

MACOS_FRAMEWORK="$(find "$TMP_DIR/extracted" -path '*macos*' -name 'llama.framework' -type d | head -n 1)"
if [[ -z "$MACOS_FRAMEWORK" ]]; then
  echo "Error: macOS llama.framework not found inside $ARCHIVE_NAME" >&2
  exit 1
fi

mkdir -p "$ROOT_DIR/Frameworks"
rm -rf "$TARGET_FRAMEWORK"
ditto "$MACOS_FRAMEWORK" "$TARGET_FRAMEWORK"

# Sanity-check required CLlamaBridge symbols without triggering SIGPIPE under pipefail.
nm -gU "$TARGET_FRAMEWORK/llama" > "$TMP_DIR/llama-symbols.txt"
if ! grep -q "_llama_free_model" "$TMP_DIR/llama-symbols.txt"; then
  echo "Error: extracted llama.framework is missing required symbol _llama_free_model (expected ABI tag b9310)" >&2
  exit 1
fi

echo "==> Installed llama.framework (${LLAMA_CPP_TAG}) at $TARGET_FRAMEWORK"
