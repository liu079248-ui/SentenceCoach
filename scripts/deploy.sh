#!/usr/bin/env bash
# File overview:
# One-click local deployment script for SentenceCoach (macOS -> Ubuntu 1-core server).
#
# Modes:
#   ./scripts/deploy.sh --init-server               Bootstrap Nginx on the remote Ubuntu server
#   ./scripts/deploy.sh --web                       Sync website/ only (fast ~2s update)
#   ./scripts/deploy.sh --release [options]         Build/test/package DMG + upload + update latest.json + sync website
#   ./scripts/deploy.sh --rollback v1.0.1           Switch /releases/latest symlink back to a retained version
#   ./scripts/deploy.sh --status                    Inspect live server health, memory, and deployed versions

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="${DEPLOY_ENV_FILE:-${ROOT_DIR}/.deploy.env}"

usage() {
  cat <<'EOF'
SentenceCoach Server Deploy Tool

Usage:
  ./scripts/deploy.sh --init-server [--domain DOMAIN] [--https] [--email EMAIL]
  ./scripts/deploy.sh --web
  ./scripts/deploy.sh --release [--version X.Y.Z] [--notes "Release notes"] [--skip-build] [--skip-tests]
  ./scripts/deploy.sh --rollback vX.Y.Z
  ./scripts/deploy.sh --status

Configuration:
  Reads connection details from .deploy.env (copy from .deploy.env.example).
EOF
}

if [[ $# -eq 0 ]]; then
  usage
  exit 1
fi

MODE=""
VERSION=""
RELEASE_NOTES=""
SKIP_BUILD="false"
SKIP_TESTS="false"
ROLLBACK_TAG=""
CLI_DOMAIN=""
ENABLE_HTTPS="false"
CERTBOT_EMAIL=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --init-server)
      MODE="init"
      shift
      ;;
    --web)
      MODE="web"
      shift
      ;;
    --release)
      MODE="release"
      shift
      ;;
    --rollback)
      MODE="rollback"
      ROLLBACK_TAG="${2:-}"
      shift 2
      ;;
    --status)
      MODE="status"
      shift
      ;;
    --version)
      VERSION="${2#v}"
      shift 2
      ;;
    --notes)
      RELEASE_NOTES="${2:-}"
      shift 2
      ;;
    --skip-build)
      SKIP_BUILD="true"
      shift
      ;;
    --skip-tests)
      SKIP_TESTS="true"
      shift
      ;;
    --domain)
      CLI_DOMAIN="${2:-}"
      shift 2
      ;;
    --https)
      ENABLE_HTTPS="true"
      shift
      ;;
    --email)
      CERTBOT_EMAIL="${2:-}"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown argument: $1" >&2
      usage
      exit 1
      ;;
  esac
done

if [[ -z "${MODE}" ]]; then
  echo "Error: specify one of --init-server, --web, --release, --rollback, or --status." >&2
  exit 1
fi

if [[ ! -f "${ENV_FILE}" ]]; then
  echo "Error: ${ENV_FILE} not found." >&2
  echo "Copy .deploy.env.example to .deploy.env and fill in DEPLOY_HOST / DEPLOY_USER / DEPLOY_SSH_KEY." >&2
  exit 1
fi

# shellcheck disable=SC1090
source "${ENV_FILE}"

DEPLOY_HOST="${DEPLOY_HOST:?DEPLOY_HOST must be set in .deploy.env}"
DEPLOY_USER="${DEPLOY_USER:-root}"
DEPLOY_PORT="${DEPLOY_PORT:-22}"
DEPLOY_SSH_KEY="${DEPLOY_SSH_KEY:-$HOME/.ssh/id_ed25519}"
DEPLOY_REMOTE_DIR="${DEPLOY_REMOTE_DIR:-/var/www/sentencecoach}"
DEPLOY_KEEP_RELEASES="${DEPLOY_KEEP_RELEASES:-3}"
DEPLOY_DOMAIN="${CLI_DOMAIN:-${DEPLOY_DOMAIN:-}}"
DEPLOY_HTTPS="${DEPLOY_HTTPS:-false}"
if [[ "${ENABLE_HTTPS}" == "true" ]]; then
  DEPLOY_HTTPS="true"
fi

SSH_TARGET="${DEPLOY_USER}@${DEPLOY_HOST}"
SSH_OPTS=(
  -i "${DEPLOY_SSH_KEY}"
  -p "${DEPLOY_PORT}"
  -o BatchMode=yes
  -o ConnectTimeout=10
  -o StrictHostKeyChecking=accept-new
)
RSYNC_SSH="ssh -i ${DEPLOY_SSH_KEY} -p ${DEPLOY_PORT} -o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=accept-new"

remote_exec() {
  ssh "${SSH_OPTS[@]}" "${SSH_TARGET}" "$@"
}

site_url() {
  if [[ -n "${DEPLOY_DOMAIN}" ]]; then
    if [[ "${DEPLOY_HTTPS}" == "true" ]]; then
      echo "https://${DEPLOY_DOMAIN}"
    else
      echo "http://${DEPLOY_DOMAIN}"
    fi
  else
    echo "http://${DEPLOY_HOST}"
  fi
}

sync_website() {
  echo "==> Syncing website/ to ${SSH_TARGET}:${DEPLOY_REMOTE_DIR}/site/ ..."
  remote_exec "mkdir -p '${DEPLOY_REMOTE_DIR}/site'"
  rsync -az --delete \
    --exclude '.DS_Store' \
    --exclude '*.swp' \
    -e "${RSYNC_SSH}" \
    "${ROOT_DIR}/website/" \
    "${SSH_TARGET}:${DEPLOY_REMOTE_DIR}/site/"
  echo "==> Website synced: $(site_url)/"
}

regenerate_remote_manifest() {
  local active_tag="$1"
  local notes_b64="$2"
  remote_exec "python3 - '${DEPLOY_REMOTE_DIR}/releases' '${active_tag}' '${notes_b64}' '${DEPLOY_KEEP_RELEASES}'" < "${ROOT_DIR}/scripts/update_remote_manifest.py"
}

case "${MODE}" in
  init)
    echo "==> Uploading and running setup_server.sh on ${SSH_TARGET}..."
    INIT_ARGS=("--dir" "${DEPLOY_REMOTE_DIR}")
    if [[ -n "${DEPLOY_DOMAIN}" ]]; then
      INIT_ARGS+=("--domain" "${DEPLOY_DOMAIN}")
    fi
    if [[ "${ENABLE_HTTPS}" == "true" ]]; then
      INIT_ARGS+=("--https")
      if [[ -n "${CERTBOT_EMAIL}" ]]; then
        INIT_ARGS+=("--email" "${CERTBOT_EMAIL}")
      fi
    fi
    remote_exec "bash -s -- ${INIT_ARGS[*]}" < "${ROOT_DIR}/scripts/setup_server.sh"
    ;;

  web)
    sync_website
    ;;

  release)
    # Resolve version from --version, latest git tag, or Info.plist
    if [[ -z "${VERSION}" ]]; then
      LATEST_TAG="$(git -C "${ROOT_DIR}" tag --sort=-v:refname | head -n 1 || true)"
      if [[ -n "${LATEST_TAG}" ]]; then
        VERSION="${LATEST_TAG#v}"
      else
        VERSION="1.0.0"
      fi
    fi
    TAG="v${VERSION}"

    if [[ "${SKIP_BUILD}" == "false" ]]; then
      echo "==> Building SentenceCoach ${TAG} locally on macOS..."
      cd "${ROOT_DIR}"
      if [[ ! -d "${ROOT_DIR}/Frameworks/llama.framework" ]]; then
        ./scripts/fetch_llama_framework.sh
      fi
      if [[ "${SKIP_TESTS}" == "false" ]]; then
        echo "==> Running unit tests..."
        swift test --disable-index-store
      fi
      APP_VERSION="${VERSION}" ./scripts/build_app.sh
      python3 scripts/build_release_dmg.py \
        --app dist/SentenceCoach.app \
        --output dist/SentenceCoach.dmg \
        --signing-identity "${SIGNING_IDENTITY:--}"
    else
      echo "==> Skipping local build (--skip-build); using existing dist/SentenceCoach.dmg"
    fi

    DMG_PATH="${ROOT_DIR}/dist/SentenceCoach.dmg"
    SHA_PATH="${ROOT_DIR}/dist/SentenceCoach.dmg.sha256"
    if [[ ! -f "${DMG_PATH}" ]]; then
      echo "Error: ${DMG_PATH} not found. Run without --skip-build to package it." >&2
      exit 1
    fi
    if [[ ! -f "${SHA_PATH}" ]]; then
      (cd "${ROOT_DIR}/dist" && shasum -a 256 SentenceCoach.dmg > SentenceCoach.dmg.sha256)
    fi

    REMOTE_REL_DIR="${DEPLOY_REMOTE_DIR}/releases/${TAG}"
    echo "==> Uploading ${TAG} DMG & SHA-256 to ${SSH_TARGET}:${REMOTE_REL_DIR}/ ..."
    remote_exec "mkdir -p '${REMOTE_REL_DIR}'"
    rsync -az --progress \
      -e "${RSYNC_SSH}" \
      "${DMG_PATH}" \
      "${SHA_PATH}" \
      "${SSH_TARGET}:${REMOTE_REL_DIR}/"

    if [[ -z "${RELEASE_NOTES}" ]]; then
      RELEASE_NOTES="写句子 SentenceCoach ${TAG}：支持本地 GGUF 模型加速下载、?拼音卡词搭桥、中式英语实时纠偏、句末影子跟打、PDF 划词解读与全局悬浮速写框。"
    fi
    NOTES_B64="$(printf '%s' "${RELEASE_NOTES}" | base64 | tr -d '\n')"
    regenerate_remote_manifest "${TAG}" "${NOTES_B64}"
    sync_website
    echo "==> Release ${TAG} is live at $(site_url)/"
    ;;

  rollback)
    if [[ -z "${ROLLBACK_TAG}" ]]; then
      echo "Error: --rollback requires a version tag (e.g. v1.0.0)" >&2
      exit 1
    fi
    if [[ "${ROLLBACK_TAG}" != v* ]]; then
      ROLLBACK_TAG="v${ROLLBACK_TAG}"
    fi
    echo "==> Rolling back live release to ${ROLLBACK_TAG}..."
    regenerate_remote_manifest "${ROLLBACK_TAG}" ""
    echo "==> Rolled back! Check $(site_url)/releases/latest.json"
    ;;

  status)
    echo "==> Checking remote server ${SSH_TARGET}..."
    remote_exec "echo '=== NGINX ==='; systemctl is-active nginx; ps -eo pid,rss,comm | grep -E 'nginx|PID' | head -n 6; echo '=== MEMORY & DISK ==='; free -h; df -h /; echo '=== RELEASES ==='; ls -la '${DEPLOY_REMOTE_DIR}/releases' 2>/dev/null || true; echo '=== LATEST.JSON ==='; cat '${DEPLOY_REMOTE_DIR}/releases/latest.json' 2>/dev/null || echo '(none)'"
    ;;
esac
