#!/usr/bin/env bash
set -euo pipefail

if [[ "${EUID}" -ne 0 ]]; then
  echo "لطفاً با دسترسی root اجرا کنید: sudo bash install.sh ..."
  exit 1
fi

DOMAIN="${DOMAIN:-}"
EMAIL="${EMAIL:-}"
REPO_URL="${REPO_URL:-https://github.com/TA1204/Gym.ir.git}"
BRANCH="${BRANCH:-main}"
ADMIN_USER="${ADMIN_USER:-}"
ADMIN_PASS="${ADMIN_PASS:-}"
BACKUP_FILE="${BACKUP_FILE:-}"
BACKUP_URL="${BACKUP_URL:-}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --domain) DOMAIN="$2"; shift 2 ;;
    --email) EMAIL="$2"; shift 2 ;;
    --repo) REPO_URL="$2"; shift 2 ;;
    --branch) BRANCH="$2"; shift 2 ;;
    --admin-user) ADMIN_USER="$2"; shift 2 ;;
    --admin-pass) ADMIN_PASS="$2"; shift 2 ;;
    --backup) BACKUP_FILE="$2"; shift 2 ;;
    --backup-url) BACKUP_URL="$2"; shift 2 ;;
    *) echo "آرگومان ناشناخته: $1"; exit 1 ;;
  esac
done

[[ -z "$DOMAIN" ]] && read -rp "دامنه (مثال: gymii.ir): " DOMAIN
[[ -z "$EMAIL" ]] && read -rp "ایمیل برای SSL: " EMAIL

if [[ -z "$DOMAIN" || -z "$EMAIL" ]]; then
  echo "دامنه و ایمیل الزامی هستند."
  exit 1
fi

WEB_ROOT="/var/www/gymii"
SRC_DIR="/opt/gymii-src"
NGINX_CONF="/etc/nginx/sites-available/gymii"

export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get install -y nginx certbot python3-certbot-nginx git curl ca-certificates jq

mkdir -p "$WEB_ROOT" "$(dirname "$SRC_DIR")"
if [[ -d "$SRC_DIR/.git" ]]; then
  git -C "$SRC_DIR" fetch origin "$BRANCH"
  git -C "$SRC_DIR" checkout "$BRANCH"
  git -C "$SRC_DIR" reset --hard "origin/$BRANCH"
else
  rm -rf "$SRC_DIR"
  git clone --depth 1 -b "$BRANCH" "$REPO_URL" "$SRC_DIR"
fi

# پشتیبانی از نام‌های Index.html یا index.html در مخزن
SRC_HTML=""
for candidate in "$SRC_DIR/index.html" "$SRC_DIR/Index.html" "$SRC_DIR/Index (22).html"; do
  if [[ -f "$candidate" ]]; then SRC_HTML="$candidate"; break; fi
done
if [[ -z "$SRC_HTML" ]]; then
  echo "خطا: فایل index.html در مخزن پیدا نشد."
  exit 1
fi

cp -f "$SRC_HTML" "$WEB_ROOT/index.html"

# آماده‌سازی بکاپ اولیه برای بازیابی خودکار در اولین ورود
SEED_PATH="$WEB_ROOT/seed-backup.json"
rm -f "$SEED_PATH"
if [[ -n "$BACKUP_URL" ]]; then
  curl -fsSL "$BACKUP_URL" -o "$SEED_PATH"
elif [[ -n "$BACKUP_FILE" && -f "$BACKUP_FILE" ]]; then
  cp -f "$BACKUP_FILE" "$SEED_PATH"
elif [[ -f "$SRC_DIR/backup.json" ]]; then
  cp -f "$SRC_DIR/backup.json" "$SEED_PATH"
fi

# اگر بکاپ وجود دارد و یوزر/پسورد جدید داده شده، داخل seed-backup اعمال کن
if [[ -f "$SEED_PATH" && ( -n "$ADMIN_USER" || -n "$ADMIN_PASS" ) ]]; then
  tmp_json="$(mktemp)"
  jq --arg u "$ADMIN_USER" --arg p "$ADMIN_PASS" '
    .data = (.data // .) |
    .data.admin = (.data.admin // {}) |
    (if $u != "" then .data.admin.username = $u else . end) |
    (if $p != "" then .data.admin.password = $p else . end) |
    .data.admin.isFreshInstall = false
  ' "$SEED_PATH" > "$tmp_json" && mv "$tmp_json" "$SEED_PATH"
fi

# اگر بکاپ نیست ولی یوزر/پسورد داده شده، یک seed-auth.json سبک بساز
if [[ ! -f "$SEED_PATH" && ( -n "$ADMIN_USER" || -n "$ADMIN_PASS" ) ]]; then
  jq -n --arg u "${ADMIN_USER:-admin}" --arg p "${ADMIN_PASS:-}" '{
    adminAuth: { username: $u, password: $p, isFreshInstall: false }
  }' > "$WEB_ROOT/seed-auth.json"
fi

chown -R www-data:www-data "$WEB_ROOT"
chmod -R 755 "$WEB_ROOT"

cat > "$NGINX_CONF" <<EOF
server {
    listen 80;
    listen [::]:80;
    server_name ${DOMAIN};

    root ${WEB_ROOT};
    index index.html;

    location / {
        try_files \$uri \$uri/ /index.html;
    }

    location ~* \.(?:html|json)$ {
        add_header Cache-Control "no-store";
    }
}
EOF

ln -sf "$NGINX_CONF" /etc/nginx/sites-enabled/gymii
rm -f /etc/nginx/sites-enabled/default

nginx -t
systemctl reload nginx

if certbot --nginx -d "$DOMAIN" --non-interactive --agree-tos -m "$EMAIL" --redirect; then
  systemctl reload nginx
  echo "نصب و SSL با موفقیت انجام شد: https://${DOMAIN}"
else
  echo "سایت روی HTTP بالا آمد؛ رکورد A دامنه ${DOMAIN} را به IP سرور (DNS only در Cloudflare) بزنید و certbot را اجرا کنید."
fi
