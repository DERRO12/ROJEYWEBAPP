#!/usr/bin/env bash
# Logins the Rojey POS exe uses to write every sale straight into the backup databases.
#   sudo bash setup-db-sync-user.sh          (create, or show the existing logins)
#   sudo bash setup-db-sync-user.sh --reset  (make new passwords)
#   sudo bash setup-db-sync-user.sh --set    (type your own passwords)
# Creates:
#   - Linux user rojeyapp: SSH tunnel to MySQL only (no shell, no other forwarding)
#   - MySQL user rojey_backup (@127.0.0.1 and @localhost): SELECT/INSERT/UPDATE/DELETE on arua and rojey_backup
#   - on each website copy in /var/www/rojeyweb: the same logins in Setting > Backup Server, each site with
#     its own database. From then on that page reads the logins from this server by itself and can change
#     them here (through /usr/local/sbin/rojey-backup-login). Tills take them from there when an admin is signed in on the till.
# Passwords are kept in /root/rojey-backup-logins.txt (root only), never in git.
set -eu
[ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }
CRED=/root/rojey-backup-logins.txt
DBS="arua rojey_backup"
BASE=${ROJEYWEB_BASE:-/var/www/rojeyweb}
MODE="${1:-}"
case "$MODE" in ""|--reset|--set) ;; *) echo "unknown option $MODE"; exit 1;; esac
RESET=0; [ "$MODE" = "--reset" ] && RESET=1
newpw(){ openssl rand -base64 30 | tr -dc 'A-Za-z0-9' | head -c 24; }

SSH_PW=""; DB_PW=""; SSH_HOST=""
# The port tills use from outside. sshd itself can report 22 here, which is closed from the internet, so it is
# not looked up. If the port ever changes, change the SSH_PORT line in $CRED and run this script again.
SSH_PORT=10087
if [ -f "$CRED" ] && [ $RESET = 0 ]; then . "$CRED"; elif [ -f "$CRED" ]; then eval "$(grep -E '^SSH_(HOST|PORT)=[0-9.]+$' "$CRED")"; fi
NEW=0
askpw(){ # askpw "Tunnel password" CURRENT: prints the typed password, or the current one when left empty
  local P=""
  while :; do
    read -r -s -p "$1 (empty keeps the current one): " P </dev/tty; echo >/dev/tty
    [ -n "$P" ] || { printf '%s' "$2"; return; }
    [[ "$P" =~ ^[A-Za-z0-9]{12,64}$ ]] && { printf '%s' "$P"; return; }
    echo "Use 12 to 64 letters and digits, nothing else." >/dev/tty
  done
}
if [ "$MODE" = "--set" ]; then
  SSH_PW=$(askpw "Tunnel password" "$SSH_PW")
  DB_PW=$(askpw "Database password" "$DB_PW")
fi
[ -n "$SSH_PW" ] || { SSH_PW=$(newpw); NEW=1; }
[ -n "$DB_PW" ] || { DB_PW=$(newpw); NEW=1; }
umask 077
printf 'SSH_PW=%s\nDB_PW=%s\nSSH_HOST=%s\nSSH_PORT=%s\n' "$SSH_PW" "$DB_PW" "$SSH_HOST" "$SSH_PORT" > "$CRED"

# 1. Linux tunnel user
id rojeyapp >/dev/null 2>&1 || useradd -m -s /usr/sbin/nologin rojeyapp
usermod -s /usr/sbin/nologin rojeyapp
echo "rojeyapp:$SSH_PW" | chpasswd

# 2. sshd: rojeyapp may only open a tunnel to MySQL
CONF=/etc/ssh/sshd_config
if ! grep -q '^# ROJEYAPP-BEGIN' "$CONF"; then
  cp -a "$CONF" "$CONF.before-rojeyapp"
  cat >> "$CONF" <<'BLK'

# ROJEYAPP-BEGIN (Rojey POS backup tunnel; keep this block last)
Match User rojeyapp
    PasswordAuthentication yes
    AllowTcpForwarding local
    PermitOpen 127.0.0.1:3306
    X11Forwarding no
    AllowAgentForwarding no
    PermitTTY no
    ForceCommand /bin/false
# ROJEYAPP-END
BLK
fi
if ! sshd -t; then
  echo "sshd config test failed, restoring the old config"
  [ -f "$CONF.before-rojeyapp" ] && cp -a "$CONF.before-rojeyapp" "$CONF"
  exit 1
fi
systemctl reload ssh 2>/dev/null || systemctl reload sshd 2>/dev/null || true

# 3. MySQL user
SQL=""
for H in 127.0.0.1 localhost; do
  SQL="$SQL CREATE USER IF NOT EXISTS 'rojey_backup'@'$H' IDENTIFIED BY '$DB_PW';"
  SQL="$SQL ALTER USER 'rojey_backup'@'$H' IDENTIFIED BY '$DB_PW';"
  for D in $DBS; do
    SQL="$SQL GRANT SELECT, INSERT, UPDATE, DELETE ON \`$D\`.* TO 'rojey_backup'@'$H';"
  done
done
mysql -e "$SQL FLUSH PRIVILEGES;"

# 4. Check the login works
for D in $DBS; do
  N=$(mysql -h 127.0.0.1 -u rojey_backup -p"$DB_PW" -N -e "SELECT COUNT(*) FROM \`$D\`.tbl_sales" 2>/dev/null) \
    && echo "DB $D: login OK, $N sales" || echo "DB $D: LOGIN FAILED"
done

IP=$(curl -sf -4 -m 5 https://api.ipify.org || true)
[[ "$IP" =~ ^[0-9.]+$ ]] || IP="$SSH_HOST"
[ -n "$IP" ] || IP=$(hostname -I | awk '{print $1}')
printf 'SSH_PW=%s\nDB_PW=%s\nSSH_HOST=%s\nSSH_PORT=%s\n' "$SSH_PW" "$DB_PW" "$IP" "$SSH_PORT" > "$CRED"

# Let the websites' Backup Server page read and change these two passwords, and do nothing else as root
install -o root -g root -m 755 "$(dirname "$(readlink -f "$0")")/rojey-backup-login" /usr/local/sbin/rojey-backup-login
SUDOERS=/etc/sudoers.d/rojey-backup-login
echo 'www-data ALL=(root) NOPASSWD: /usr/local/sbin/rojey-backup-login get, /usr/local/sbin/rojey-backup-login set' > "$SUDOERS.tmp"
chmod 440 "$SUDOERS.tmp"
if visudo -cqf "$SUDOERS.tmp"; then mv "$SUDOERS.tmp" "$SUDOERS"; else rm -f "$SUDOERS.tmp"; echo "could not give the websites access to the logins (sudoers)"; fi

# 5. Fill in Setting > Backup Server on each website copy, each with its own database
for ROOT in "$BASE"/*/; do
  APP="${ROOT}app"
  [ -f "${ROOT}db.php" ] || continue
  SITE=$(basename "$ROOT")
  [ -f "$APP/application/controllers/Backup_setting.php" ] || { echo "Website $SITE: update its code first (deploy/update-site.sh), then run this again"; continue; }
  D=$(php -r 'include $argv[1]; echo $site_db["database"];' "${ROOT}db.php")
  case " $DBS " in *" $D "*) ;; *) echo "Website $SITE: uses database $D, skipped"; continue;; esac
  # passwords go through stdin, so they never show in the process list
  if printf '{"enabled":1,"ssh_host":"%s","ssh_port":"%s","ssh_user":"rojeyapp","ssh_password":"%s","db_host":"127.0.0.1","db_port":"3306","db_name":"%s","db_user":"rojey_backup","db_password":"%s"}' \
      "$IP" "$SSH_PORT" "$SSH_PW" "$D" "$DB_PW" \
      | (cd "$APP" && runuser -u www-data -- env HTTP_HOST=localhost php index.php Backup_setting import) | grep -q BACKUP_SETTING_SAVED; then
    echo "Website $SITE: Backup Server page filled in (database $D)"
  else
    echo "Website $SITE: COULD NOT fill in the Backup Server page, type the values below there"
  fi
done

cat <<OUT

These are in Setting > Backup Server on each website above, where the tills find them.
For any other website, type them there (do not share them in chat):
  SSH host      $IP
  SSH port      $SSH_PORT
  SSH user      rojeyapp
  SSH password  $SSH_PW
  DB host       127.0.0.1
  DB port       3306
  DB name       rojey_backup   (pos till)   or   arua   (arua till)
  DB user       rojey_backup
  DB password   $DB_PW
$( [ $NEW = 1 ] && echo "(new passwords were made)" )
DB_SYNC_USER_DONE
OUT
