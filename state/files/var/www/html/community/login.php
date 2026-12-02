<?php
declare(strict_types=1);
require __DIR__ . '/lib.php';

/* 登录不限：不限次数、不限 IP、不挂 token / 蜜罐，只验用户名+口令 */
$err = null;
if ($_SERVER['REQUEST_METHOD'] === 'POST') {
    $name = (string)($_POST['name'] ?? '');
    $pass = (string)($_POST['pass'] ?? '');
    $users = d_read($USERS_F);
    if ($name === '' || $pass === '' || !isset($users[$name])
        || !password_verify($pass, (string)$users[$name]['hash'])) {
        $err = 'err_badcred';
    } else {
        set_sid($name);
        header('Location: index.php', true, 302);
        exit;
    }
}

head(t('login'));
if (!empty($_GET['reg'])) echo '<p class="ok">' . h(t('reg_ok')) . '</p>';
if ($err !== null) echo '<p class="err">' . h(t($err)) . '</p>';
echo '<h1>' . h(t('login')) . '</h1>';
echo '<form method="post" autocomplete="off">';
echo '<label>' . h(t('name')) . '<input name="name" required></label>';
echo '<label>' . h(t('pass')) . '<input type="password" name="pass" required></label>';
echo '<button>' . h(t('login_btn')) . '</button></form>';
echo '<p><a href="register.php">' . h(t('to_reg')) . '</a></p>';
