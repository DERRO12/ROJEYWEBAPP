<?php
defined('BASEPATH') OR exit('No direct script access allowed');

/**
 * Setting > Backup Server: the logins the Rojey POS desktop app uses to write every sale
 * into the backup database. Role Admin only, checked against the database on every call.
 *
 *   Backup_setting            the page
 *   Backup_setting/save       save the form
 *   Backup_setting/reveal     the two passwords, for the Show and Copy buttons
 *   Backup_setting/desktop    everything as JSON, for the desktop app (signed in as an admin)
 *   php index.php Backup_setting import < settings.json     from deploy/setup-db-sync-user.sh
 */
class Backup_setting extends Cl_Controller {

    private $admin = null;

    public function __construct() {
        parent::__construct();
        $this->load->model('Common_model');
        $this->load->model('Backup_setting_model');
        if (is_cli()) {
            return;
        }
        $this->Common_model->setDefaultTimezone();
        if (!$this->session->has_userdata('user_id')) {
            redirect('Authentication/index');
        }
        $this->output->set_header('Cache-Control: no-store, private');
        $this->admin = $this->Backup_setting_model->liveAdmin($this->session->userdata('user_id'));
        if (!$this->admin) {
            if (in_array($this->router->fetch_method(), array('desktop', 'reveal'), true)) {
                $this->json(array('status' => false, 'reason' => 'admin', 'message' => 'Only a user with the Admin role can read the backup login.'), 403);
                $this->output->_display();
                exit;
            }
            $this->session->set_flashdata('exception_er', lang('menu_not_permit_access'));
            redirect('Authentication/userProfile');
        }
    }

    private function json($data, $code = 200) {
        $this->output->set_status_header($code)->set_content_type('application/json')->set_output(json_encode($data));
    }

    /** the website has CSRF protection off, so these forms carry their own token */
    private function token() {
        $t = $this->session->userdata('backup_setting_token');
        if (!$t) {
            $t = bin2hex(random_bytes(16));
            $this->session->set_userdata('backup_setting_token', $t);
        }
        return $t;
    }

    private function tokenOk() {
        $t = $this->session->userdata('backup_setting_token');
        return $this->input->method() === 'post' && $t && hash_equals($t, (string) $this->input->post('token'));
    }

    public function index() {
        $this->page($this->Backup_setting_model->current($this->admin->company_id));
    }

    private function page($saved, $typed = null, $problems = array()) {
        $s = $typed ? $typed : ($saved['settings'] ? $saved['settings'] : $this->Backup_setting_model->defaults());
        $view = array('fields' => Backup_setting_model::$fields, 'secret' => Backup_setting_model::$secret, 'has' => array());
        foreach (Backup_setting_model::$secret as $k) {
            $view['has'][$k] = $saved['settings'] && $saved['settings'][$k] !== '';
            unset($s[$k]);          // passwords are never written into the page
        }
        $view['s'] = $s;
        $view['saved'] = $saved;
        $view['problems'] = $problems;
        $view['token'] = $this->token();
        $view['from_server'] = !empty($saved['from_server']);
        $view['server_fields'] = Backup_setting_model::$server_fields;
        $view['own_database'] = $this->Backup_setting_model->ownDatabase();
        $data = array('main_content' => $this->load->view('authentication/backup_setting', $view, TRUE));
        $this->load->view('userHome', $data);
    }

    public function save() {
        if (!$this->tokenOk()) {
            $this->session->set_flashdata('exception_1', 'The page was open too long. Please try again.');
            redirect('Backup_setting');
        }
        $m = $this->Backup_setting_model;
        $saved = $m->current($this->admin->company_id);
        $settings = $m->merge($this->input->post(NULL, FALSE), $this->admin->company_id);
        $problems = $m->problems($settings);
        // on the backup server, a new password is changed there first: the page never shows one the server refused
        $new = array();
        foreach (Backup_setting_model::$secret as $k) {
            $new[$k] = $saved['from_server'] && $saved['settings'] && $settings[$k] !== $saved['settings'][$k] ? $settings[$k] : '';
        }
        $changed = implode('', $new) !== '';
        if (!$problems && $changed) {
            $error = $m->changeServer($new['ssh_password'], $new['db_password']);
            if ($error !== '') {
                $problems = array($error);
            }
        }
        if ($problems) {
            $this->page($m->current($this->admin->company_id), $settings, $problems);
            return;
        }
        if ($m->save($settings, $this->admin->company_id, $this->admin->full_name)) {
            $this->session->set_flashdata('exception', $changed
                ? 'Password changed on the server and saved. Tills already set up need an admin to sign in on them once to get it; until then their sales wait for the backup.'
                : 'Backup server saved. Each till picks it up when an admin is signed in on it.');
        } else {
            $this->session->set_flashdata('exception_1', 'Not saved: the database refused it.');
        }
        redirect('Backup_setting');
    }

    public function reveal() {
        if (!$this->tokenOk()) {
            $this->json(array('status' => false, 'message' => 'Please reload the page.'), 400);
            return;
        }
        $saved = $this->Backup_setting_model->current($this->admin->company_id);
        $out = array('status' => true);
        foreach (Backup_setting_model::$secret as $k) {
            $out[$k] = $saved['settings'] ? $saved['settings'][$k] : '';
        }
        $this->json($out);
    }

    public function desktop() {
        if ($this->input->method() !== 'post') {
            $this->json(array('status' => false, 'message' => 'POST only'), 405);
            return;
        }
        $saved = $this->Backup_setting_model->current($this->admin->company_id);
        $this->json(array('status' => true, 'configured' => (bool) $saved['settings'], 'settings' => $saved['settings']));
    }

    public function import() {
        if (!is_cli()) {
            show_404();
        }
        $input = json_decode(stream_get_contents(STDIN), true);
        $company = $this->db->select_min('id')->get('tbl_companies')->row();
        if (!is_array($input) || !$company) {
            fwrite(STDERR, "nothing to import\n");
            exit(1);
        }
        $m = $this->Backup_setting_model;
        $settings = $m->merge(array_merge($m->defaults(), $input), $company->id);
        $problems = $m->problems($settings);
        if ($problems || !$m->save($settings, $company->id, 'VPS setup script')) {
            fwrite(STDERR, ($problems ? implode(', ', $problems) : 'the database refused it') . "\n");
            exit(1);
        }
        echo "BACKUP_SETTING_SAVED\n";
    }
}
