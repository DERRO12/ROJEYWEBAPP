# Rojey web copies on the backup VPS

Same iRestora website, hosted twice on the VPS (93.127.133.65), one copy per database:

| Site name | Database       | Local port | Subdomain (Cloudflare)   |
|-----------|----------------|------------|--------------------------|
| `arua`    | `arua`         | 8090       | *(your arua subdomain)*  |
| `pos`     | `rojey_backup` | 8091       | *(your pos subdomain)*   |

Each copy lives in `/var/www/rojeyweb/<name>/app` (a git clone of this repo).
Its database login is in `/var/www/rojeyweb/<name>/db.php`, which is **not** in git.
nginx serves each copy only inside the VPS (127.0.0.1:port); the existing
Cloudflare Tunnel publishes it on the subdomain. `socialhub` is not touched.

## 1. One time: let the VPS read this private repo

```bash
ssh-keygen -t ed25519 -N "" -f ~/.ssh/rojeywebapp -C rojey-vps
cat ~/.ssh/rojeywebapp.pub
```
GitHub → this repo → **Settings → Deploy keys → Add deploy key**, paste the line, leave
"Allow write access" **off**. Then:

```bash
cat >> ~/.ssh/config <<'CFG'
Host github-rojeyweb
  HostName github.com
  User git
  IdentityFile ~/.ssh/rojeywebapp
  IdentitiesOnly yes
CFG
ssh -T github-rojeyweb   # answer "yes"; it says "successfully authenticated"
```

## 2. Get the code (once per site)

```bash
sudo mkdir -p /var/www/rojeyweb/arua /var/www/rojeyweb/pos
sudo chown "$USER":www-data /var/www/rojeyweb/arua /var/www/rojeyweb/pos
git clone github-rojeyweb:DERRO12/ROJEYWEBAPP.git /var/www/rojeyweb/arua/app
git clone github-rojeyweb:DERRO12/ROJEYWEBAPP.git /var/www/rojeyweb/pos/app
```

## 3. Set up each site

```bash
bash /var/www/rojeyweb/arua/app/deploy/setup-site.sh arua <ARUA-SUBDOMAIN> arua 8090
bash /var/www/rojeyweb/pos/app/deploy/setup-site.sh  pos  <POS-SUBDOMAIN>  rojey_backup 8091
```
Each run ends with `SETUP_SITE_DONE`. It stops with `STOP: ...` before changing anything
if something is wrong (missing PHP extension, port in use, database missing).

## 4. Publish the subdomains (Cloudflare)

Cloudflare **Zero Trust → Networks → Tunnels →** your tunnel → **Public hostname → Add**:

- `<ARUA-SUBDOMAIN>` → Type **HTTP**, URL **localhost:8090**
- `<POS-SUBDOMAIN>` → Type **HTTP**, URL **localhost:8091**

## Updating later

Push changes to this repo, then on the VPS:
```bash
bash /var/www/rojeyweb/arua/app/deploy/update-site.sh
```
(updates both copies; uploaded pictures and logins are kept).

## Notes

- Pictures uploaded on the live website (food photos, logos) are not in git. Copy them into
  `images/` / `uploads/` of each copy if you want them to show.
- The VPS runs MySQL 8, the live site MariaDB. `application/config/database.php` sets each
  connection's `sql_mode` to match the live server, so reports behave the same.
- `/install`, `/application`, `/system`, `/deploy` and `.sql` files are blocked in nginx.
- Local XAMPP copies keep working: with no `db.php` next to the folder, the old local
  defaults (root, no password, database `rojey`) are used.

## Speed-up indexes

`deploy/add-indexes.sql` adds the indexes the dashboard and POS screen need, including covering
indexes so totals don't read the large `tbl_sales` rows. It only adds what is missing, so it is
safe to run again (also after re-importing a database):

    sudo mysql --force rojey_backup < /var/www/rojeyweb/pos/app/deploy/add-indexes.sql
    sudo mysql --force arua < /var/www/rojeyweb/arua/app/deploy/add-indexes.sql

## Backup login for the Rojey POS exe (direct database sync)

    sudo bash /var/www/rojeyweb/pos/app/deploy/setup-db-sync-user.sh

Creates SSH user `rojeyapp` (tunnel to MySQL only: no shell, no other ports) and MySQL user
`rojey_backup` (SELECT/INSERT/UPDATE/DELETE on `arua` and `rojey_backup`). It then fills in
**Setting > Backup Server** on each website copy here, each with its own database, and prints the values.
Passwords stay in `/root/rojey-backup-logins.txt`. Running it again keeps the same logins;
`--reset` makes new passwords and `--set` asks you for your own.

After this one run, **Setting > Backup Server** on these websites reads the logins from the server by itself,
and a password changed there is changed on the server too, for every site. For that the script installs
`/usr/local/sbin/rojey-backup-login` and one sudo rule: the web server may run only its `get` and `set`, which
reach only the two backup passwords.

**Setting > Backup Server** (role Admin only) shows, copies and changes these values. The desktop app takes
them from the website it is signed in to, when an admin is signed in on the till. They are stored encrypted
in `tbl_backup_settings` with a key made from that site's own database password, so they must be typed again
(or this script run again) if that password changes.

A website outside this server (the live one) needs the new code too; then type the values into its page once.
