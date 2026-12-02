#!/usr/bin/env bash
# File overview:
# Idempotent Ubuntu 22.04+ server bootstrapper for SentenceCoach static website & DMG hosting.
# Tuned specifically for 1-core / ~1GB RAM VPS instances (Nginx uses ~6-10 MB RAM),
# without touching existing services (e.g. sing-box, sshd, or UFW rules).

set -euo pipefail

REMOTE_DIR="${REMOTE_DIR:-/var/www/sentencecoach}"
DOMAIN="${DOMAIN:-}"
ENABLE_HTTPS="false"
CERTBOT_EMAIL=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dir)
      REMOTE_DIR="$2"
      shift 2
      ;;
    --domain)
      DOMAIN="$2"
      shift 2
      ;;
    --https)
      ENABLE_HTTPS="true"
      shift
      ;;
    --email)
      CERTBOT_EMAIL="$2"
      shift 2
      ;;
    -h|--help)
      cat <<'EOF'
Usage: setup_server.sh [--dir /var/www/sentencecoach] [--domain example.com] [--https --email you@example.com]

Options:
  --dir PATH       Web root parent directory (default: /var/www/sentencecoach)
  --domain DOMAIN  Bind a domain name (default: serve on raw IP :80)
  --https          Provision free Let's Encrypt HTTPS certificate via Certbot (requires --domain)
  --email EMAIL    Email for Let's Encrypt notifications (optional)
EOF
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
done

if [[ "$(id -u)" -ne 0 ]]; then
  echo "Error: setup_server.sh must run as root (or via sudo)." >&2
  exit 1
fi

echo "==> Installing lightweight Nginx & rsync (leaving existing services untouched)..."
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq nginx rsync ca-certificates

echo "==> Preparing directory structure under ${REMOTE_DIR}..."
mkdir -p "${REMOTE_DIR}/site" "${REMOTE_DIR}/releases"
chown -R root:www-data "${REMOTE_DIR}"
chmod -R 755 "${REMOTE_DIR}"

echo "==> Tuning Nginx for 1-core / 1GB RAM footprint..."
# Keep worker_processes pinned to 1 and modest worker_connections to stay under ~10MB RAM.
if grep -qE '^\s*worker_processes\s+' /etc/nginx/nginx.conf; then
  sed -i -E 's/^\s*worker_processes\s+[^;]+;/worker_processes 1;/' /etc/nginx/nginx.conf
fi
if grep -qE '^\s*worker_connections\s+' /etc/nginx/nginx.conf; then
  sed -i -E 's/^\s*worker_connections\s+[0-9]+;/\tworker_connections 512;/' /etc/nginx/nginx.conf
fi

cat > /etc/nginx/conf.d/00-sentencecoach-limits.conf <<'CONF'
# Protect 1-core VPS from download storms while keeping single-user downloads fast.
limit_conn_zone $binary_remote_addr zone=sc_dl:4m;
CONF

SERVER_NAME="_"
LISTEN_EXTRA=" default_server"
if [[ -n "${DOMAIN}" ]]; then
  SERVER_NAME="${DOMAIN}"
  LISTEN_EXTRA=""
fi

echo "==> Writing Nginx site config for server_name '${SERVER_NAME}'..."
cat > /etc/nginx/sites-available/sentencecoach <<CONF
server {
    listen 80${LISTEN_EXTRA};
    listen [::]:80${LISTEN_EXTRA};
    server_name ${SERVER_NAME};

    root ${REMOTE_DIR}/site;
    index index.html;

    # Compression for static HTML/CSS/JS/JSON (DMG is already compressed, excluded automatically)
    gzip on;
    gzip_vary on;
    gzip_comp_level 5;
    gzip_min_length 512;
    gzip_types text/plain text/css application/javascript application/json image/svg+xml;

    # Basic security headers
    add_header X-Content-Type-Options "nosniff" always;
    add_header X-Frame-Options "SAMEORIGIN" always;
    add_header Referrer-Policy "strict-origin-when-cross-origin" always;

    # Keep HTML entry always fresh so --web updates show immediately
    location = /index.html {
        add_header Cache-Control "no-cache, must-revalidate" always;
        add_header X-Content-Type-Options "nosniff" always;
    }

    location / {
        try_files \$uri \$uri/ =404;
    }

    # Static assets (CSS/JS/icons/optional demo mp4)
    location ~* \.(css|js|png|jpg|jpeg|webp|svg|ico|mp4|webm)$ {
        add_header Cache-Control "public, max-age=3600" always;
        add_header X-Content-Type-Options "nosniff" always;
    }

    # Version metadata manifest (always fresh + CORS friendly for future in-app checker)
    location = /releases/latest.json {
        alias ${REMOTE_DIR}/releases/latest.json;
        default_type application/json;
        add_header Cache-Control "no-cache, must-revalidate" always;
        add_header Access-Control-Allow-Origin "*" always;
        add_header X-Content-Type-Options "nosniff" always;
    }

    # Latest symlink downloads (never cache permanently so new releases switch instantly)
    location ^~ /releases/latest/ {
        alias ${REMOTE_DIR}/releases/latest/;
        sendfile on;
        tcp_nopush on;
        limit_conn sc_dl 4;
        limit_rate_after 2m;
        limit_rate 3m;
        add_header Cache-Control "no-cache" always;
        add_header X-Content-Type-Options "nosniff" always;
    }

    # Versioned immutable release archive (/releases/v1.0.1/SentenceCoach.dmg)
    location ^~ /releases/ {
        alias ${REMOTE_DIR}/releases/;
        sendfile on;
        tcp_nopush on;
        limit_conn sc_dl 4;
        limit_rate_after 2m;
        limit_rate 3m;
        add_header Cache-Control "public, max-age=31536000, immutable" always;
        add_header X-Content-Type-Options "nosniff" always;
    }
}
CONF

ln -sf /etc/nginx/sites-available/sentencecoach /etc/nginx/sites-enabled/sentencecoach
rm -f /etc/nginx/sites-enabled/default

echo "==> Validating and reloading Nginx..."
nginx -t
systemctl enable nginx >/dev/null 2>&1 || true
systemctl restart nginx

if [[ "${ENABLE_HTTPS}" == "true" ]]; then
  if [[ -z "${DOMAIN}" ]]; then
    echo "Error: --https requires --domain yourdomain.com" >&2
    exit 1
  fi
  echo "==> Installing Certbot and requesting HTTPS certificate for ${DOMAIN}..."
  apt-get install -y -qq certbot python3-certbot-nginx
  if [[ -n "${CERTBOT_EMAIL}" ]]; then
    certbot --nginx -d "${DOMAIN}" --non-interactive --agree-tos --redirect -m "${CERTBOT_EMAIL}"
  else
    certbot --nginx -d "${DOMAIN}" --non-interactive --agree-tos --redirect --register-unsafely-without-email
  fi
fi

echo "==> Server setup complete!"
systemctl --no-pager --lines=0 status nginx | head -n 5 || true
free -h
