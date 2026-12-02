#!/usr/bin/env bash
# Logins the Rojey POS exe uses to write every sale straight into the backup databases.
#   sudo bash setup-db-sync-user.sh          (create, or show the existing logins)
#   sudo bash setup-db-sync-user.sh --reset  (make new passwords; tills must be updated)
# Creates:
#   - Linux user rojeyapp: SSH tunnel to MySQL only (no shell, no other forwarding)
#   - MySQL user rojey_backup (@127.0.0.1 and @localhost): SELECT/INSERT/UPDATE/DELETE on arua and rojey_backup
# Passwords are kept in /root/rojey-backup-logins.txt (root only), never in git.
set -eu
[ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }
CRED=/root/rojey-backup-logins.txt
DBS="arua rojey_backup"
RESET=0; [ "${1:-}" = "--reset" ] && RESET=1
newpw(){ openssl rand -base64 30 | tr -dc 'A-Za-z0-9' | head -c 24; }

SSH_PW=""; DB_PW=""
if [ -f "$CRED" ] && [ $RESET = 0 ]; then . "$CRED"; fi
NEW=0
[ -n "$SSH_PW" ] || { SSH_PW=$(newpw); NEW=1; }
[ -n "$DB_PW" ] || { DB_PW=$(newpw); NEW=1; }
umask 077
printf 'SSH_PW=%s\nDB_PW=%s\n' "$SSH_PW" "$DB_PW" > "$CRED"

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

SSHPORT=$(sshd -T 2>/dev/null | awk '$1=="port"{print $2; exit}'); SSHPORT=${SSHPORT:-22}
IP=$(curl -s -4 -m 5 https://api.ipify.org || hostname -I | awk '{print $1}')
cat <<OUT

Type these into Rojey POS > Settings > Backup server (do not share them in chat):
  SSH host      $IP
  SSH port      $SSHPORT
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
