#!/usr/bin/env bash
# Pull the newest code from GitHub into one or all Rojey web copies.
#   bash update-site.sh          (all sites)
#   bash update-site.sh arua     (one site)
# Uploaded pictures and the db.php login are kept.
set -euo pipefail
BASE=/var/www/rojeyweb
SITES="${1:-$(ls "$BASE")}"
# under sudo, use the GitHub key and ssh alias of the user who ran sudo
if [[ -n "${SUDO_USER:-}" && -z "${GIT_SSH_COMMAND:-}" ]]; then
  UH=$(getent passwd "$SUDO_USER" | cut -d: -f6)
  [[ -f "$UH/.ssh/config" ]] && export GIT_SSH_COMMAND="ssh -F $UH/.ssh/config -i $UH/.ssh/rojeywebapp -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=$UH/.ssh/known_hosts"
fi
for NAME in $SITES; do
  APP=$BASE/$NAME/app
  [[ -d "$APP/.git" ]] || continue
  echo "== $NAME =="
  # drop quick fixes made by hand on the server (the same fixes come from git)
  git -C "$APP" checkout -- application system deploy index.php
  git -C "$APP" pull --ff-only
  bash "$APP/deploy/fix-permissions.sh" "$NAME"
done
sudo systemctl reload php*-fpm 2>/dev/null || true
echo "UPDATE_DONE"
