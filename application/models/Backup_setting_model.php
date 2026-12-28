<?php
defined('BASEPATH') OR exit('No direct script access allowed');

/**
 * Backup server login used by the Rojey POS desktop app (SSH tunnel + database).
 *
 * Every website keeps its own copy in its own database, so the arua site always hands out
 * arua's backup and the pos site hands out pos's backup.
 *
 * The values are stored encrypted. The key is made from this site's own database password,
 * which is not in the database and not in git, so a database export does not reveal them.
 */
class Backup_setting_model extends CI_Model {

    const TABLE = 'tbl_backup_settings';
    const CIPHER = 'aes-256-gcm';

    /** field => label, in the same order as Settings > Backup server in the desktop app */
    public static $fields = array(
        'ssh_host' => 'SSH address (server)',
        'ssh_port' => 'SSH port',
        'ssh_user' => 'Tunnel user',
        'ssh_password' => 'Tunnel password',
        'db_host' => 'Database address (on the server)',
        'db_port' => 'Database port',
        'db_name' => 'Database name',
        'db_user' => 'Database user',
        'db_password' => 'Database password',
    );

    public static $secret = array('ssh_password', 'db_password');

    /** the backup database that belongs to this website, when it can be told from its own database */
    public function ownDatabase() {
        return (string) $this->db->database;
    }

    public function defaults() {
        $own = $this->ownDatabase();
        return array(
            'enabled' => 1,
            'ssh_host' => '93.127.133.65', 'ssh_port' => '10087', 'ssh_user' => 'rojeyapp', 'ssh_password' => '',
            'db_host' => '127.0.0.1', 'db_port' => '3306',
            'db_name' => in_array($own, array('arua', 'rojey_backup'), true) ? $own : '',
            'db_user' => 'rojey_backup', 'db_password' => '',
        );
    }

    private function key() {
        return hash_hmac('sha256', 'rojey-backup-settings', $this->db->password . '|' . $this->db->database, true);
    }

    private function encrypt($text) {
        $iv = random_bytes(12);
        $tag = '';
        $out = openssl_encrypt($text, self::CIPHER, $this->key(), OPENSSL_RAW_DATA, $iv, $tag);
        return $out === false ? false : base64_encode($iv . $tag . $out);
    }

    private function decrypt($payload) {
        $raw = base64_decode((string) $payload, true);
        if ($raw === false || strlen($raw) < 29) {
            return false;
        }
        return openssl_decrypt(substr($raw, 28), self::CIPHER, $this->key(), OPENSSL_RAW_DATA, substr($raw, 0, 12), substr($raw, 12, 16));
    }

    private function ensureTable() {
        return (bool) $this->db->query("CREATE TABLE IF NOT EXISTS `" . self::TABLE . "` (
            `company_id` INT NOT NULL,
            `payload` TEXT NOT NULL,
            `updated_at` DATETIME NOT NULL,
            `updated_by` VARCHAR(100) NOT NULL DEFAULT '',
            PRIMARY KEY (`company_id`)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8");
    }

    /**
     * @return array settings, updated_at, updated_by, unreadable
     *         settings is null when nothing was saved yet (or it cannot be decrypted any more)
     */
    public function load($company_id) {
        $empty = array('settings' => null, 'updated_at' => '', 'updated_by' => '', 'unreadable' => false);
        if (!$this->db->table_exists(self::TABLE)) {
            return $empty;
        }
        $q = $this->db->get_where(self::TABLE, array('company_id' => (int) $company_id));
        $row = $q ? $q->row() : null;
        if (!$row) {
            return $empty;
        }
        $text = $this->decrypt($row->payload);
        $settings = $text === false ? null : json_decode($text, true);
        if (!is_array($settings)) {
            $empty['unreadable'] = true;
            return $empty;
        }
        return array(
            'settings' => array_merge($this->defaults(), $settings),
            'updated_at' => $row->updated_at,
            'updated_by' => $row->updated_by,
            'unreadable' => false,
        );
    }

    /** an empty password keeps the saved one */
    public function merge($input, $company_id) {
        $saved = $this->load($company_id);
        $base = $saved['settings'] ? $saved['settings'] : $this->defaults();
        $out = array('enabled' => empty($input['enabled']) ? 0 : 1);
        foreach (array_keys(self::$fields) as $k) {
            $v = isset($input[$k]) && is_scalar($input[$k]) ? (string) $input[$k] : '';
            if (in_array($k, self::$secret, true)) {
                $out[$k] = $v !== '' ? $v : $base[$k];
            } else {
                $out[$k] = trim($v);
            }
        }
        return $out;
    }

    /** @return string[] what is wrong, in plain words */
    public function problems($s) {
        $bad = array();
        foreach (self::$fields as $k => $label) {
            $v = $s[$k];
            if ($v === '') {
                if (!empty($s['enabled'])) {
                    $bad[] = $label . ' is empty';
                }
                continue;
            }
            if (in_array($k, self::$secret, true)) {
                $ok = strlen($v) <= 200 && !preg_match('/[\x00-\x1f\x7f]/', $v);
            } elseif ($k === 'ssh_port' || $k === 'db_port') {
                $ok = ctype_digit($v) && (int) $v >= 1 && (int) $v <= 65535;
            } elseif ($k === 'ssh_host' || $k === 'db_host') {
                $ok = (bool) preg_match('/^[A-Za-z0-9][A-Za-z0-9.:-]{0,250}$/D', $v);
            } else {
                $ok = (bool) preg_match('/^[A-Za-z0-9_][A-Za-z0-9_.-]{0,63}$/D', $v);
            }
            if (!$ok) {
                $bad[] = $label . ' is not valid';
            }
        }
        return $bad;
    }

    public function save($settings, $company_id, $by) {
        $payload = $this->encrypt(json_encode($settings));
        if ($payload === false || !$this->ensureTable()) {
            return false;
        }
        return (bool) $this->db->replace(self::TABLE, array(
            'company_id' => (int) $company_id,
            'payload' => $payload,
            'updated_at' => date('Y-m-d H:i:s'),
            'updated_by' => mb_substr((string) $by, 0, 100),
        ));
    }

    /** the signed-in person, only if they are an active Admin right now (not when they signed in) */
    public function liveAdmin($user_id) {
        $q = $this->db->select('id, full_name, company_id')->get_where('tbl_users', array(
            'id' => (int) $user_id, 'role' => 'Admin', 'active_status' => 'Active', 'del_status' => 'Live',
        ));
        return $q ? $q->row() : null;
    }
}
