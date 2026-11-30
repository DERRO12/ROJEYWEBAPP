#!/usr/bin/env bash
# Give PHP (www-data) write access only to the folders the POS uploads into.
set -euo pipefail
NAME="${1:?usage: fix-permissions.sh NAME}"
APP=/var/www/rojeyweb/$NAME/app
cd "$APP"
sudo chown -R "$(id -un)":www-data "$APP"
sudo find "$APP" -type d -exec chmod 755 {} +
sudo find "$APP" -type f -exec chmod 644 {} +
for d in images uploads assets/uploads assets_online_order/images qr_code application/cache application/logs; do
  mkdir -p "$d"
  sudo chmod -R g+w "$d"
  sudo find "$d" -type d -exec chmod g+s {} +
done
chmod +x deploy/*.sh
echo "Permissions set for $APP"
