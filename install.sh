#!/usr/bin/env bash
set -euo pipefail

if [[ "${EUID}" -ne 0 ]]; then
  echo "لطفاً اسکریپت را با دسترسی root اجرا کنید (مثال: sudo bash install.sh)"
  exit 1
fi

read -rp "دامنه (مثال: gymii.ir یا panel.gymii.ir): " DOMAIN
read -rp "ایمیل برای دریافت SSL از Let's Encrypt: " EMAIL
read -rp "آدرس مخزن گیت‌هاب (پیش‌فرض: https://github.com/ta1204/Koohibox.git): " REPO_URL
REPO_URL="${REPO_URL:-https://github.com/ta1204/Koohibox.git}"
read -rp "شاخه مخزن (پیش‌فرض: main): " BRANCH
BRANCH="${BRANCH:-main}"

if [[ -z "$DOMAIN" || -z "$EMAIL" ]]; then
  echo "دامنه و ایمیل الزامی هستند."
  exit 1
fi

WEB_ROOT="/var/www/koohibox"
SRC_DIR="/opt/koohibox-src"
NGINX_CONF="/etc/nginx/sites-available/koohibox"

echo ">>> در حال نصب وابستگی‌ها (Nginx, Certbot, Git, Curl)..."
export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get install -y nginx certbot python3-certbot-nginx git curl ca-certificates

echo ">>> در حال دریافت آخرین نسخه پروژه از گیت‌هاب..."
mkdir -p "$WEB_ROOT" "$(dirname "$SRC_DIR")"
if [[ -d "$SRC_DIR/.git" ]]; then
  git -C "$SRC_DIR" fetch origin "$BRANCH"
  git -C "$SRC_DIR" checkout "$BRANCH"
  git -C "$SRC_DIR" reset --hard "origin/$BRANCH"
else
  rm -rf "$SRC_DIR"
  git clone --depth 1 -b "$BRANCH" "$REPO_URL" "$SRC_DIR"
fi

if [[ ! -f "$SRC_DIR/index.html" ]]; then
  echo "خطا: فایل index.html در مخزن پیدا نشد."
  exit 1
fi

cp -f "$SRC_DIR/index.html" "$WEB_ROOT/index.html"
chown -R www-data:www-data "$WEB_ROOT"
chmod -R 755 "$WEB_ROOT"

echo ">>> در حال تنظیم Nginx برای دامنه ${DOMAIN}..."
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

    location ~* \.(?:html)$ {
        add_header Cache-Control "no-cache";
    }
}
EOF

ln -sf "$NGINX_CONF" /etc/nginx/sites-enabled/koohibox
rm -f /etc/nginx/sites-enabled/default

nginx -t
systemctl reload nginx

echo ">>> در حال دریافت و نصب گواهی SSL رایگان (Let's Encrypt)..."
if certbot --nginx -d "$DOMAIN" --non-interactive --agree-tos -m "$EMAIL" --redirect; then
  systemctl reload nginx
  echo "=========================================================="
  echo "نصب با موفقیت انجام شد!"
  echo "آدرس پنل: https://${DOMAIN}"
  echo "اکنون وارد پنل شوید، با اطلاعات ورود جدید لاگین کنید و از بخش «بکاپ» فایل JSON قبلی را بازیابی کنید."
  echo "=========================================================="
else
  echo "=========================================================="
  echo "سایت روی HTTP بالا آمد، اما دریافت SSL انجام نشد."
  echo "بررسی کنید رکورد A دامنه ${DOMAIN} به IP این سرور اشاره کند (در حالت DNS only در کلودفلر) و پورت ۸۰ باز باشد."
  echo "پس از تنظیم DNS می‌توانید این دستور را بزنید:"
  echo "sudo certbot --nginx -d ${DOMAIN} --agree-tos -m ${EMAIL} --redirect"
  echo "=========================================================="
fi
