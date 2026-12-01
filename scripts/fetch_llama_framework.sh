#!/usr/bin/env bash
set -euo pipefail

# Fetches the official precompiled macOS llama.framework from ggml-org/llama.cpp releases
# so local developers and GitHub Actions runners can assemble a self-contained SentenceCoach.app
# without committing large binaries into git.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TARGET_FRAMEWORK="$ROOT_DIR/Frameworks/llama.framework"
LLAMA_CPP_TAG="${LLAMA_CPP_TAG:-}"

if [[ -d "$TARGET_FRAMEWORK" && -f "$TARGET_FRAMEWORK/llama" ]]; then
  echo "==> llama.framework already present at $TARGET_FRAMEWORK"
  exit 0
fi

if [[ -z "$LLAMA_CPP_TAG" ]]; then
  echo "==> Resolving latest ggml-org/llama.cpp release tag..."
  LLAMA_CPP_TAG="$(curl -fsSL https://api.github.com/repos/ggml-org/llama.cpp/releases/latest \
    | python3 -c 'import json,sys; print(json.load(sys.stdin)["tag_name"])')"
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
echo "==> Installed llama.framework (${LLAMA_CPP_TAG}) at $TARGET_FRAMEWORK"
