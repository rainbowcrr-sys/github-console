<?php
declare(strict_types=1);
require __DIR__ . '/lib.php';

$err = null;
if ($_SERVER['REQUEST_METHOD'] === 'POST') {
    if (file_exists($OPEN_F) && trim((string)file_get_contents($OPEN_F)) === '0') {
        $err = 'err_closed';
    } elseif (!empty($_POST['website'])) {          // 蜜罐：人看不见，脚本会填
        $err = 'err_bot';
    } else {
        $te = token_check($_POST['tk'] ?? null);
        if ($te !== null) {
            $err = $te;
        } else {
            $name = (string)($_POST['name'] ?? '');
            $pass = (string)($_POST['pass'] ?? '');
            $users = d_read($USERS_F);              // 读取即解密，明文只在内存
            if ($name === '' || $pass === '') {
                $err = 'err_empty';
            } elseif (!preg_match('/^[a-z0-9_-]+$/', $name)) {
                $err = 'err_name';
            } elseif (strlen($name) > $CFG['name_max_len']) {
                $err = 'err_name_len';
            } elseif (strlen($pass) < $CFG['pass_min_len']) {
                $err = 'err_pass';
            } elseif (isset($users[$name])) {
                $err = 'err_dup';
            } elseif (ip_reg_count(client_ip()) >= $CFG['reg_per_ip_per_hour']) {
                $err = 'err_limit';
            } else {
                $users[$name] = [
                    'hash' => password_hash($pass, PASSWORD_DEFAULT),  // 不存明文
                    'at'   => gmdate('c'),
                    'ip'   => client_ip(),
                ];
                d_write($USERS_F, $users);          // 检查/写完即加密落盘
                ip_reg_hit(client_ip());            // 只有成功才计一次
                token_consume((string)$_POST['tk']);
                header('Location: login.php?reg=1', true, 302);
                exit;
            }
        }
    }
}

head(t('reg'));
if ($err !== null) echo '<p class="err">' . h(t($err)) . '</p>';
$tk = form_token();
echo '<h1>' . h(t('reg')) . '</h1>';
echo '<form method="post" autocomplete="off">';
echo '<label>' . h(t('name')) . '<input name="name" required pattern="[a-z0-9_-]+" maxlength="' . (int)$CFG['name_max_len'] . '"></label>';
echo '<label>' . h(t('pass')) . '<input type="password" name="pass" required></label>';
echo '<div class="hp"><label>' . h(t('hp')) . '<input name="website" tabindex="-1" autocomplete="off"></label></div>';
echo '<input type="hidden" name="tk" value="' . h($tk) . '">';
echo '<button>' . h(t('reg_btn')) . '</button></form>';
echo '<p><a href="login.php">' . h(t('to_login')) . '</a></p>';
