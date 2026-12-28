<?php foreach (array('exception' => 'success', 'exception_1' => 'danger') as $flash => $kind): ?>
    <?php if ($this->session->flashdata($flash)): ?>
        <section class="alert-wrapper"><div class="alert alert-<?php echo $kind ?> alert-dismissible fade show">
            <button type="button" class="btn-close" data-bs-dismiss="alert" aria-label="Close"></button>
            <div class="alert-body"><p><?php echo escape_output($this->session->flashdata($flash)); unset($_SESSION[$flash]); ?></p></div>
        </div></section>
    <?php endif; ?>
<?php endforeach; ?>
<?php if ($problems): ?>
    <section class="alert-wrapper"><div class="alert alert-danger"><div class="alert-body"><p>Not saved: <?php echo escape_output(implode(', ', $problems)); ?>.</p></div></div></section>
<?php endif; ?>
<?php if ($saved['unreadable']): ?>
    <section class="alert-wrapper"><div class="alert alert-danger"><div class="alert-body"><p>The saved login can no longer be read, because this website's own database password changed. Type it again, or run the setup script on the server.</p></div></div></section>
<?php endif; ?>

<style>
    #backup_setting .bk-row { display: flex; gap: 6px; }
    #backup_setting .bk-row .form-control { flex: 1 1 auto; width: auto; min-width: 0; }
    #backup_setting .form-control[readonly] { background: #f1f1f4; }
    #backup_setting .bk-btn { flex: 0 0 auto; margin: 0; }
</style>
<section class="main-content-wrapper" id="backup_setting">
    <section class="content-header">
        <h3 class="top-left-header">Backup Server</h3>
    </section>
    <div class="table-box">
        <form action="<?php echo base_url() ?>Backup_setting/save" method="post" autocomplete="off">
            <input type="hidden" name="token" value="<?php echo escape_output($token) ?>">
            <div class="box-body">
                <p>The Rojey POS desktop app uses these logins to write every sale into the backup database. A till signed in to this website takes them from here by itself, once an admin has signed in on it. This website's own database is <b><?php echo escape_output($own_database) ?></b>.</p>
                <p>
                    <label><input type="checkbox" name="enabled" value="1" <?php echo !empty($s['enabled']) ? 'checked' : '' ?>> Send every sale to the backup server</label>
                </p>
                <div class="row">
                    <?php foreach ($fields as $k => $label): $is_secret = in_array($k, $secret, true); ?>
                        <div class="col-md-4 col-sm-6 mb-3">
                            <div class="form-group">
                                <label for="bk_<?php echo $k ?>"><?php echo $label ?></label>
                                <div class="bk-row">
                                    <?php if ($is_secret): ?>
                                        <input type="password" class="form-control" id="bk_<?php echo $k ?>" name="<?php echo $k ?>" maxlength="200" autocomplete="new-password" data-secret="<?php echo $k ?>" placeholder="<?php echo $has[$k] ? '(saved, leave empty to keep)' : 'not set yet' ?>">
                                        <button type="button" class="btn btn-primary bk-btn" data-show="<?php echo $k ?>">Show</button>
                                    <?php else: ?>
                                        <input type="text" class="form-control" id="bk_<?php echo $k ?>" name="<?php echo $k ?>" value="<?php echo escape_output($s[$k]) ?>" maxlength="250" <?php echo $from_server && in_array($k, $server_fields, true) ? 'readonly' : '' ?>>
                                    <?php endif; ?>
                                    <button type="button" class="btn btn-primary bk-btn" data-copy="<?php echo $k ?>">Copy</button>
                                </div>
                            </div>
                        </div>
                    <?php endforeach; ?>
                </div>
                <?php if ($saved['updated_at']): ?>
                    <p class="text-muted">Last saved <?php echo escape_output($saved['updated_at']) ?> by <?php echo escape_output($saved['updated_by']) ?>.</p>
                <?php endif; ?>
                <?php if ($from_server): ?>
                    <p class="text-muted">Read from the server just now. To change a password, type the new one (12 to 64 letters and digits) and press Save: it is changed on the server for every website and till. After that, an admin must sign in once on each till.</p>
                <?php else: ?>
                    <p class="text-muted">This website does not run on the backup server, so it cannot read or change the passwords there. Copy them from the Backup Server page of a website on that server and save them here.</p>
                <?php endif; ?>
            </div>
            <div class="box-footer">
                <button type="submit" class="btn btn-primary">Save</button>
                <button type="button" class="btn btn-primary" id="bk_copy_all" style="margin-left:6px">Copy everything</button>
                <span id="bk_msg" role="status" style="margin-left:10px"></span>
            </div>
        </form>
    </div>
</section>

<script>
(function () {
    var root = document.getElementById('backup_setting');
    var labels = <?php echo json_encode($fields) ?>;
    var url = <?php echo json_encode(base_url() . 'Backup_setting/reveal') ?>;
    var savedSecrets = null;

    function say(text) { document.getElementById('bk_msg').textContent = text; }
    function field(k) { return document.getElementById('bk_' + k); }

    // what is typed in the box, or else the saved password (fetched only when it is needed)
    function value(k) {
        var el = field(k);
        if (!el.dataset.secret || el.value !== '') return Promise.resolve(el.value);
        if (savedSecrets) return Promise.resolve(savedSecrets[k] || '');
        var body = new FormData();
        body.append('token', root.querySelector('[name=token]').value);
        return fetch(url, { method: 'POST', body: body, credentials: 'same-origin' }).then(function (r) { return r.json(); }).then(function (j) {
            if (!j.status) throw new Error(j.message);
            savedSecrets = j;
            return j[k] || '';
        });
    }

    function copy(text) {
        if (navigator.clipboard && window.isSecureContext) return navigator.clipboard.writeText(text);
        var t = document.createElement('textarea');
        t.value = text; t.style.position = 'fixed'; t.style.opacity = '0';
        document.body.appendChild(t); t.select();
        var ok = document.execCommand('copy');
        t.remove();
        return ok ? Promise.resolve() : Promise.reject(new Error('The browser did not allow copying'));
    }
    function failed(e) { say(e && e.message ? e.message : 'Please reload the page and try again.'); }

    root.addEventListener('click', function (e) {
        var show = e.target.closest('[data-show]');
        var one = e.target.closest('[data-copy]');
        if (show) {
            var el = field(show.dataset.show);
            if (el.type === 'text') { el.type = 'password'; show.textContent = 'Show'; return; }
            value(show.dataset.show).then(function (v) { el.value = v; el.type = 'text'; show.textContent = 'Hide'; }).catch(failed);
        } else if (one) {
            value(one.dataset.copy).then(function (v) {
                if (v === '') { say(labels[one.dataset.copy] + ' is not set yet.'); return; }
                return copy(v).then(function () { say(labels[one.dataset.copy] + ' copied.'); });
            }).catch(failed);
        } else if (e.target.id === 'bk_copy_all') {
            var keys = Object.keys(labels);
            Promise.all(keys.map(value)).then(function (vals) {
                return copy(keys.map(function (k, i) { return labels[k] + ': ' + vals[i]; }).join('\n'));
            }).then(function () { say('Everything copied, passwords included.'); }).catch(failed);
        }
    });
})();
</script>
