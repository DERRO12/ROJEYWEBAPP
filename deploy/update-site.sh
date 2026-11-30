#!/usr/bin/env bash
# Pull the newest code from GitHub into one or all Rojey web copies.
#   bash update-site.sh          (all sites)
#   bash update-site.sh arua     (one site)
# Uploaded pictures and the db.php login are kept.
set -euo pipefail
BASE=/var/www/rojeyweb
SITES="${1:-$(ls "$BASE")}"
for NAME in $SITES; do
  APP=$BASE/$NAME/app
  [[ -d "$APP/.git" ]] || continue
  echo "== $NAME =="
  git -C "$APP" pull --ff-only
  bash "$APP/deploy/fix-permissions.sh" "$NAME"
done
sudo systemctl reload php*-fpm 2>/dev/null || true
echo "UPDATE_DONE"
