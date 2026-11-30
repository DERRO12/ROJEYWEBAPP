#!/usr/bin/env bash
# Set up (or re-check) one Rojey web copy on the VPS.
#
#   bash setup-site.sh NAME DOMAIN DATABASE PORT
#   e.g. bash setup-site.sh arua arua2.gokatale.tech arua 8090
#        bash setup-site.sh pos  pos2.gokatale.tech  rojey_backup 8091
#
# Run it as the normal VPS user (administrator), NOT with sudo in front;
# it asks for sudo itself. Safe to run again: it never deletes data and
# keeps an existing DB password.
#
# What it does (and nothing else):
#  - uses the code folder  /var/www/rojeyweb/NAME/app  (a git clone)
#  - creates a MySQL user  rojeyweb_NAME  that can only use DATABASE
#  - writes the login to   /var/www/rojeyweb/NAME/db.php (outside git, not web-readable)
#  - adds nginx site       /etc/nginx/sites-available/rojeyweb-NAME on 127.0.0.1:PORT
# It does not touch socialhub, other databases, other users or nginx sites.
set -euo pipefail

NAME="${1:-}"; DOMAIN="${2:-}"; DB="${3:-}"; PORT="${4:-}"
if [[ -z "$NAME" || -z "$DOMAIN" || -z "$DB" || -z "$PORT" ]]; then
  sed -n '2,8p' "$0"; exit 1
fi
[[ "$NAME" =~ ^[a-z0-9_]+$ ]] || { echo "STOP: NAME must be lowercase letters/digits/_"; exit 1; }
[[ "$DB" =~ ^[A-Za-z0-9_]+$ ]] || { echo "STOP: bad database name"; exit 1; }
[[ "$PORT" =~ ^[0-9]+$ ]] || { echo "STOP: bad port"; exit 1; }
[[ "$DOMAIN" =~ ^[A-Za-z0-9.-]+$ ]] || { echo "STOP: bad domain"; exit 1; }

BASE=/var/www/rojeyweb
ROOT="$BASE/$NAME"
APP="$ROOT/app"
DBUSER="rojeyweb_$NAME"
SITE=/etc/nginx/sites-available/rojeyweb-$NAME
HERE="$(cd "$(dirname "$0")" && pwd)"

echo "== Checking the VPS =="
command -v nginx >/dev/null || { echo "STOP: nginx not found"; exit 1; }
SOCK=$(ls /run/php/php8.3-fpm.sock 2>/dev/null || ls /run/php/php*-fpm.sock 2>/dev/null | head -1 || true)
[[ -n "$SOCK" ]] || { echo "STOP: no PHP-FPM socket in /run/php"; exit 1; }
PHPV=$(basename "$SOCK" | sed -E 's/php([0-9.]+)-fpm.sock/\1/')
echo "PHP-FPM socket: $SOCK"
MISSING=""
MODS="$(php -m 2>/dev/null | tr 'A-Z' 'a-z')"
for m in mysqli mbstring gd curl zip xml json; do
  grep -qx "$m" <<<"$MODS" || MISSING="$MISSING php$PHPV-$m"
done
MISSING="${MISSING/php$PHPV-mysqli/php$PHPV-mysql}"
MISSING="${MISSING/php$PHPV-json/}"
if [[ -n "${MISSING// /}" ]]; then
  echo "PHP extensions missing:$MISSING"
  echo "Install them with:  sudo apt-get install -y$MISSING"
  echo "(if apt complains about the ondrej PPA 'Label' change, run first: sudo apt-get update --allow-releaseinfo-change)"
  exit 1
fi
if sudo ss -ltn "( sport = :$PORT )" | grep -q LISTEN && [[ ! -f "$SITE" ]]; then
  echo "STOP: port $PORT is already used by something else. Pick another port."; exit 1
fi
[[ -d "$APP/.git" ]] || { echo "STOP: code not found in $APP (clone it first, see deploy/README.md)"; exit 1; }
sudo mysql -e "SELECT 1" >/dev/null || { echo "STOP: cannot reach MySQL as root"; exit 1; }
sudo mysql -N -e "SHOW DATABASES LIKE '$DB'" | grep -qx "$DB" || { echo "STOP: database $DB does not exist"; exit 1; }
sudo mysql -N -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='$DB' AND table_name IN ('tbl_users','tbl_sessions','tbl_sales')" | grep -qx 3 \
  || { echo "STOP: $DB does not look like the POS database (tbl_users/tbl_sessions/tbl_sales missing)"; exit 1; }

echo "== Database login =="
if sudo test -f "$ROOT/db.php"; then
  PASS=$(sudo php -r "include '$ROOT/db.php'; echo \$site_db['password'];")
  echo "Keeping the existing password in $ROOT/db.php"
else
  PASS=$(openssl rand -hex 20)
fi
sudo mysql <<SQL
CREATE USER IF NOT EXISTS '$DBUSER'@'localhost' IDENTIFIED BY '$PASS';
ALTER USER '$DBUSER'@'localhost' IDENTIFIED BY '$PASS';
GRANT SELECT, INSERT, UPDATE, DELETE, CREATE, ALTER, INDEX, DROP, CREATE TEMPORARY TABLES, LOCK TABLES, EXECUTE, CREATE ROUTINE, ALTER ROUTINE, CREATE VIEW, SHOW VIEW, TRIGGER ON \`$DB\`.* TO '$DBUSER'@'localhost';
FLUSH PRIVILEGES;
SQL
sudo tee "$ROOT/db.php" >/dev/null <<PHP
<?php
// Rojey web copy "$NAME" ($DOMAIN). Written by deploy/setup-site.sh. Keep private.
\$site_db = array(
    'hostname' => 'localhost',
    'username' => '$DBUSER',
    'password' => '$PASS',
    'database' => '$DB',
);
PHP
sudo chown root:www-data "$ROOT/db.php"; sudo chmod 640 "$ROOT/db.php"
unset PASS
echo "MySQL user $DBUSER can use only database $DB."

echo "== File permissions =="
bash "$HERE/fix-permissions.sh" "$NAME"

echo "== nginx site on 127.0.0.1:$PORT =="
sed -e "s#__NAME__#$NAME#g" -e "s#__DOMAIN__#$DOMAIN#g" -e "s#__PORT__#$PORT#g" \
    -e "s#__ROOT__#$ROOT#g" -e "s#__SOCK__#$SOCK#g" "$HERE/nginx-site.conf.template" | sudo tee "$SITE" >/dev/null
sudo ln -sf "$SITE" /etc/nginx/sites-enabled/rojeyweb-$NAME
if ! sudo nginx -t; then
  echo "STOP: nginx config test failed; removing the new site so nothing else is affected"
  sudo rm -f /etc/nginx/sites-enabled/rojeyweb-$NAME; exit 1
fi
sudo systemctl reload nginx

echo "== Test =="
CODE=$(curl -s -o /dev/null -w '%{http_code}' -H "Host: $DOMAIN" -H "X-Forwarded-Proto: https" "http://127.0.0.1:$PORT/" || true)
echo "Home page answered HTTP $CODE (200 or 302 is good)"
echo
echo "Done. Open https://$DOMAIN in a browser. If Cloudflare shows a 404/502 page, in Zero Trust > Networks > Tunnels > your tunnel > Public hostnames"
echo "add:  $DOMAIN  ->  Service  HTTP  localhost:$PORT"
echo "SETUP_SITE_DONE $NAME"
