<?php defined('BASEPATH') OR exit('No direct script access allowed');

/*
| -------------------------------------------------------------------
| DATABASE CONNECTIVITY SETTINGS
| -------------------------------------------------------------------
| No passwords live in this file (it is in git).
|
| On a server, each site reads its login from a file OUTSIDE the code
| folder:  <site folder>/db.php   (next to the "app" folder), e.g.
|   /var/www/rojeyweb/arua/db.php
| deploy/setup-site.sh writes that file. It must set $site_db, like:
|   <?php $site_db = array('hostname'=>'localhost','username'=>'...',
|        'password'=>'...','database'=>'arua');
|
| With no db.php (a local XAMPP copy), the local defaults below are used.
*/

$active_group = 'default';
$query_builder = TRUE;

$site_db = array(
	'hostname' => '127.0.0.1',
	'username' => 'root',
	'password' => '',
	'database' => 'rojey',
);
$site_db_file = dirname(rtrim(FCPATH, '/\\')) . DIRECTORY_SEPARATOR . 'db.php';
if (is_file($site_db_file)) {
	include $site_db_file;
}

$db['default'] = array(
	'dsn'	=> '',
	'hostname' => $site_db['hostname'],
	'username' => $site_db['username'],
	'password' => $site_db['password'],
	'database' => $site_db['database'],
	'dbdriver' => 'mysqli',
	'dbprefix' => '',
	'pconnect' => FALSE,
	'db_debug' => isset($site_db['db_debug']) ? $site_db['db_debug'] : FALSE,
	'cache_on' => FALSE,
	'cachedir' => '',
	'char_set' => 'utf8',
	'dbcollat' => 'utf8_general_ci',
	'swap_pre' => '',
	'encrypt' => FALSE,
	'compress' => FALSE,
	'stricton' => FALSE,
	// The live site runs on MariaDB; the VPS runs MySQL 8, whose default
	// ONLY_FULL_GROUP_BY / NO_ZERO_DATE rules break some iRestora reports.
	// This makes each connection behave like the live server.
	'sql_mode' => isset($site_db['sql_mode']) ? $site_db['sql_mode'] : 'ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION',
	'failover' => array(),
	'save_queries' => FALSE
);
unset($site_db, $site_db_file);
