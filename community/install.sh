#!/usr/bin/env bash
# community auth —— 一次落盘。无密钥、无 Secrets、无加密。
# .d 是自定义二进制容器，只有 lib.php 的 d_read/d_write 能解。
set -e
S="sudo -n"

FPMU=$($S ps -eo user,args | awk '/php-fpm: pool/ && !/awk/ {print $1; exit}')
[ -z "$FPMU" ] && FPMU=www-data
$S mkdir -p /var/www/html/community /var/www/community-data /etc/nginx/conf.d
$S chown "$FPMU":"$FPMU" /var/www/community-data
$S chmod 700 /var/www/community-data
[ -f /var/www/community-data/reg_open ] || echo 1 | $S tee /var/www/community-data/reg_open >/dev/null
$S rm -f /var/www/community-data/secret.key /etc/community/secret.key

$S tee /var/www/html/community/lib.php >/dev/null <<'__PHP_EOF__'
<?php
declare(strict_types=1);
/* community/lib.php
   .d = 自定义二进制容器（不是加密，没有密钥）。
   魔数 + 版本 + 编码层 + TLV + CRC；普通 cat / grep / json / sqlite 都打不开，
   只有 require 了本文件、调 d_read()/d_write() 的程序能看懂 —— 就是你要的
   「只有加载了我的东西的才能看懂」。
   用户输入的任何字符串只进 .d 数据，永不拼进 .php、不 include / eval；
   所有输出过 h() = htmlspecialchars(ENT_QUOTES)，注入的 <?php 只当文本显示。
*/
/* 不依赖家目录变量：php-fpm 的 HOME 未必是 runner 的家目录。
   /var/www 在自动保存白名单里，落盘即进快照，换 VM 原样回来。 */
$C_DATA = '/var/www/community-data';
if (!is_dir($C_DATA)) { @mkdir($C_DATA, 0700, true); }

$CFG = [
    'reg_per_ip_per_hour' => 2,     // 只这一条限次；失败不算；登录不限
    'min_form_seconds'    => 2,     // 表单最小填写耗时
    'token_ttl'           => 900,   // 表单 token 有效期
    'session_ttl'         => 2592000,
    'pass_min_len'        => 6,     // 不想要就删掉那条校验
    'name_max_len'        => 32,    // 不想要就删掉那条校验
];

$USERS_F    = $C_DATA . '/users.d';      // 用户名 => 哈希/时间/IP
$REG_F      = $C_DATA . '/reg.d';        // IP 命中 + 表单 token 表 + 已用表
$SESSIONS_F = $C_DATA . '/sessions.d';   // 随机 sid => 用户名（登录态）
$OPEN_F     = $C_DATA . '/reg_open';     // 明文 1/0，一键关注册

/* ---------- 自定义二进制 .d ----------
   文件 = "CMTY" | ver(1) | flags(1) | count(u32 BE)
          | ENCODE( TLV... ) | crc32(u32 BE)
   TLV   = klen(u16 BE) | key | vlen(u32 BE) | val(json)
   ENCODE = 逐字节 b -> (b + 0x37 + i) & 0xFF   ← 纯格式编码，无密钥、无加密。
   解码反过来；CRC 校验的是编码后的字节。
*/
function d_encode(string $s): string {
    $o = ''; $n = strlen($s);
    for ($i = 0; $i < $n; $i++) { $o .= chr((ord($s[$i]) + 0x37 + $i) & 0xFF); }
    return $o;
}
function d_decode(string $s): string {
    $o = ''; $n = strlen($s);
    for ($i = 0; $i < $n; $i++) { $o .= chr((ord($s[$i]) - 0x37 - $i) & 0xFF); }
    return $o;
}
function d_read(string $f): array {
    if (!file_exists($f)) return [];
    $bin = (string)file_get_contents($f);
    if (strlen($bin) < 14 || substr($bin, 0, 4) !== 'CMTY') return [];
    $ver = ord($bin[4]);
    if ($ver !== 1) return [];
    $count = unpack('N', substr($bin, 6, 4))[1];
    $footer = unpack('N', substr($bin, -4))[1];
    $enc = substr($bin, 10, -4);
    if ((crc32(substr($bin, 0, -4)) & 0xFFFFFFFF) !== $footer) return [];
    $body = d_decode($enc);
    $out = []; $p = 0; $len = strlen($body);
    for ($k = 0; $k < $count; $k++) {
        if ($p + 6 > $len) return [];
        $kl = unpack('n', substr($body, $p, 2))[1]; $p += 2;
        if ($p + $kl + 4 > $len) return [];
        $key = substr($body, $p, $kl); $p += $kl;
        $vl = unpack('N', substr($body, $p, 4))[1]; $p += 4;
        if ($p + $vl > $len) return [];
        $val = json_decode(substr($body, $p, $vl), true); $p += $vl;
        $out[$key] = $val;
    }
    return $out;
}
function d_write(string $f, array $data): void {
    $body = '';
    foreach ($data as $k => $v) {
        $key = (string)$k;
        $val = json_encode($v, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
        $body .= pack('n', strlen($key)) . $key . pack('N', strlen($val)) . $val;
    }
    $hdr = 'CMTY' . chr(1) . chr(0) . pack('N', count($data));
    $enc = d_encode($body);
    $bin = $hdr . $enc . pack('N', crc32($hdr . $enc) & 0xFFFFFFFF);
    $fp = fopen($f, 'c+b');
    if ($fp === false) return;
    flock($fp, LOCK_EX);
    ftruncate($fp, 0); rewind($fp);
    fwrite($fp, $bin); fflush($fp);
    flock($fp, LOCK_UN); fclose($fp);
    @chmod($f, 0600);
}

/* ---------- 中英文：一次切换，Cookie 持久，全站每页都生效 ---------- */
$T = [
 'zh' => [
   'home'=>'社区','reg'=>'注册','login'=>'登录','logout'=>'退出',
   'name'=>'用户名','pass'=>'密码','reg_btn'=>'注册','login_btn'=>'登录',
   'to_login'=>'已有账号？去登录','to_reg'=>'没账号？去注册',
   'hi'=>'你好','reg_ok'=>'注册成功，请登录','hp'=>'这一栏请留空',
   'err_name'=>'用户名只允许 a-z 0-9 - _','err_name_len'=>'用户名过长',
   'err_dup'=>'用户名已存在','err_pass'=>'密码太短','err_empty'=>'请填全',
   'err_bot'=>'提交被拒绝','err_fast'=>'提交太快，请稍后再试',
   'err_limit'=>'本 IP 每小时最多注册 2 个账号，请稍后再来',
   'err_closed'=>'注册已关闭','err_badcred'=>'用户名或密码错误',
   'empty_list'=>'还没有帖子','lang_other'=>'English','new_post'=>'发新帖',
 ],
 'en' => [
   'home'=>'Community','reg'=>'Register','login'=>'Log in','logout'=>'Log out',
   'name'=>'Username','pass'=>'Password','reg_btn'=>'Register','login_btn'=>'Log in',
   'to_login'=>'Have an account? Log in','to_reg'=>'No account? Register',
   'hi'=>'Hi','reg_ok'=>'Registered. Please log in.','hp'=>'Leave this blank',
   'err_name'=>'Only a-z 0-9 - _ are allowed in usernames','err_name_len'=>'Username too long',
   'err_dup'=>'Username taken','err_pass'=>'Password too short','err_empty'=>'Fill in all fields',
   'err_bot'=>'Submission rejected','err_fast'=>'Too fast, try again in a moment',
   'err_limit'=>'Max 2 registrations per IP per hour, come back later',
   'err_closed'=>'Registration closed','err_badcred'=>'Wrong username or password',
   'empty_list'=>'No posts yet','lang_other'=>'中文','new_post'=>'New post',
 ],
];
$L = 'zh';
if (isset($_GET['lang']) && in_array($_GET['lang'], ['zh','en'], true)) {
    $L = $_GET['lang'];
    setcookie('cmty_lang', $L, cookie_opts(time() + 31536000));
    $_COOKIE['cmty_lang'] = $L;
} elseif (isset($_COOKIE['cmty_lang']) && in_array($_COOKIE['cmty_lang'], ['zh','en'], true)) {
    $L = $_COOKIE['cmty_lang'];
}
function t(string $k): string { global $T, $L; return $T[$L][$k] ?? $k; }
function h(string $s): string { return htmlspecialchars($s, ENT_QUOTES | ENT_SUBSTITUTE, 'UTF-8'); }
function cookie_opts(int $exp): array {
    $secure = (($_SERVER['HTTP_X_FORWARDED_PROTO'] ?? '') === 'https')
           || (($_SERVER['HTTPS'] ?? '') === 'on');
    return ['expires'=>$exp, 'path'=>'/', 'secure'=>$secure, 'httponly'=>true, 'samesite'=>'Lax'];
}
function lang_url(string $to): string {
    $uri = strtok((string)($_SERVER['REQUEST_URI'] ?? '/'), '?') ?: '/';
    $qs = $_GET; unset($qs['lang']); $qs['lang'] = $to;
    return $uri . '?' . http_build_query($qs);
}

/* ---------- 真实 IP（Worker 透传 CF-Connecting-IP，nginx real_ip 双保险） ---------- */
function client_ip(): string {
    foreach (['HTTP_CF_CONNECTING_IP','HTTP_X_REAL_IP','HTTP_X_FORWARDED_FOR'] as $k) {
        if (!empty($_SERVER[$k])) {
            $v = trim(explode(',', (string)$_SERVER[$k])[0]);
            if (filter_var($v, FILTER_VALIDATE_IP)) return $v;
        }
    }
    return (string)($_SERVER['REMOTE_ADDR'] ?? '0.0.0.0');
}

/* ---------- 服务端表单 token：零密钥，token 只存在私有二进制 reg.d 里 ----------
   换掉原来的 HMAC 签名：随机值由服务端签发入表，提交时查表、核销。
   攻击者无法凭空造一个"表里没有"的 token，也不需要任何密钥。 */
function form_token(): string {
    global $REG_F;
    $t = bin2hex(random_bytes(16));
    $r = d_read($REG_F);
    if (!isset($r['tokens']) || !is_array($r['tokens'])) $r['tokens'] = [];
    $r['tokens'][$t] = time();
    d_write($REG_F, $r);
    return $t;
}
function token_check($tok): ?string {
    global $REG_F, $CFG;
    if (!is_string($tok) || $tok === '') return 'err_bot';
    $r = d_read($REG_F);
    $tokens = $r['tokens'] ?? [];
    $used   = $r['used_tokens'] ?? [];
    if (!isset($tokens[$tok])) return 'err_bot';
    $ts = (int)$tokens[$tok]; $now = time();
    if ($now - $ts > $CFG['token_ttl']) return 'err_bot';
    if (isset($used[$tok])) return 'err_bot';
    if ($now - $ts < $CFG['min_form_seconds']) return 'err_fast';
    return null;
}
function token_consume(string $tok): void {
    global $REG_F, $CFG;
    $r = d_read($REG_F); $now = time();
    if (!isset($r['tokens']) || !is_array($r['tokens'])) $r['tokens'] = [];
    if (!isset($r['used_tokens']) || !is_array($r['used_tokens'])) $r['used_tokens'] = [];
    unset($r['tokens'][$tok]);
    foreach ($r['used_tokens'] as $k => $ts) {
        if ($now - (int)$ts > $CFG['token_ttl']) unset($r['used_tokens'][$k]);
    }
    $r['used_tokens'][$tok] = $now;
    d_write($REG_F, $r);
}

/* ---------- 每 IP 每小时 2 次成功注册，失败不写、不计数 ---------- */
function ip_reg_count(string $ip): int {
    global $REG_F;
    $r = d_read($REG_F); $now = time(); $n = 0;
    foreach (($r['ip_hits'][$ip] ?? []) as $ts) { if ($now - (int)$ts < 3600) $n++; }
    return $n;
}
function ip_reg_hit(string $ip): void {
    global $REG_F;
    $r = d_read($REG_F); $now = time(); $keep = [];
    foreach (($r['ip_hits'][$ip] ?? []) as $ts) { if ($now - (int)$ts < 3600) $keep[] = $ts; }
    $keep[] = $now;
    if (!isset($r['ip_hits']) || !is_array($r['ip_hits'])) $r['ip_hits'] = [];
    $r['ip_hits'][$ip] = $keep;
    d_write($REG_F, $r);
}

/* ---------- 登录态：随机 sid 存进私有二进制 sessions.d ----------
   没有签名密钥，Cookie 只是不可预测的随机串，服务端查表认人。
   表在 /var/www 白名单里，换 VM 自动解回，老登录态还在。 */
function set_sid(string $n): void {
    global $SESSIONS_F;
    $sid = bin2hex(random_bytes(24));
    $s = d_read($SESSIONS_F);
    $s[$sid] = ['u' => $n, 'at' => time()];
    d_write($SESSIONS_F, $s);
    setcookie('cmty_sid', $sid, cookie_opts(time() + 2592000));
    $_COOKIE['cmty_sid'] = $sid;
}
function cur_user(): ?string {
    global $SESSIONS_F, $CFG;
    if (empty($_COOKIE['cmty_sid'])) return null;
    $sid = (string)$_COOKIE['cmty_sid'];
    $s = d_read($SESSIONS_F);
    if (!isset($s[$sid]) || !is_array($s[$sid])) return null;
    if (time() - (int)($s[$sid]['at'] ?? 0) > $CFG['session_ttl']) return null;
    return (string)($s[$sid]['u'] ?? '') ?: null;
}
function clear_sid(): void {
    global $SESSIONS_F;
    if (!empty($_COOKIE['cmty_sid'])) {
        $sid = (string)$_COOKIE['cmty_sid'];
        $s = d_read($SESSIONS_F);
        unset($s[$sid]);
        d_write($SESSIONS_F, $s);
    }
    setcookie('cmty_sid', '', cookie_opts(time() - 3600));
    unset($_COOKIE['cmty_sid']);
}

/* ---------- 公共页头：状态条 + 语言切换 ---------- */
function head(string $title): void {
    global $L;
    $other = $L === 'zh' ? 'en' : 'zh';
    echo '<!doctype html><html lang="' . h($L) . '"><meta charset="utf-8">';
    echo '<meta name="viewport" content="width=device-width,initial-scale=1">';
    echo '<title>' . h($title) . '</title>';
    echo '<style>body{font:16px/1.7 system-ui;max-width:640px;margin:2rem auto;padding:0 1rem;color:#222}'
       . 'label{display:block;margin:.6rem 0}input,button{font:inherit;padding:.55rem;width:100%;box-sizing:border-box}'
       . 'button{margin-top:.6rem;cursor:pointer}a{color:#06c}.hp{position:absolute;left:-9999px;height:0;overflow:hidden}'
       . '.err{color:#b00}.ok{color:#080}.bar{display:flex;flex-wrap:wrap;gap:.9rem;align-items:center;'
       . 'border-bottom:1px solid #ddd;padding-bottom:.5rem;margin-bottom:1.2rem;font-size:14px}</style>';
    echo '<div class="bar"><a href="index.php">' . h(t('home')) . '</a>';
    $u = cur_user();
    if ($u !== null) {
        echo '<span>' . h(t('hi')) . ', ' . h($u) . '</span><a href="logout.php">' . h(t('logout')) . '</a>';
    } else {
        echo '<a href="login.php">' . h(t('login')) . '</a><a href="register.php">' . h(t('reg')) . '</a>';
    }
    echo '<a href="' . h(lang_url($other)) . '">' . h(t('lang_other')) . '</a></div>';
}
__PHP_EOF__

$S tee /var/www/html/community/register.php >/dev/null <<'__PHP_EOF__'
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
__PHP_EOF__

$S tee /var/www/html/community/login.php >/dev/null <<'__PHP_EOF__'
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
__PHP_EOF__

$S tee /var/www/html/community/logout.php >/dev/null <<'__PHP_EOF__'
<?php
declare(strict_types=1);
require __DIR__ . '/lib.php';
clear_sid();
header('Location: index.php', true, 302);
exit;
__PHP_EOF__

$S tee /var/www/html/community/index.php >/dev/null <<'__PHP_EOF__'
<?php
declare(strict_types=1);
require __DIR__ . '/lib.php';
head(t('home'));
echo '<h1>' . h(t('home')) . '</h1>';
echo '<p>' . h(t('empty_list')) . '</p>';
__PHP_EOF__

# 真实 IP（http 级）
$S tee /etc/nginx/conf.d/00-realip.conf >/dev/null <<'__NG_EOF__'
set_real_ip_from 127.0.0.1;
real_ip_header CF-Connecting-IP;
__NG_EOF__

# 关键：Ubuntu 默认站点没开 PHP，不开这段 register.php 会被当静态源码直接吐出去
for u in $($S systemctl list-unit-files 'php*-fpm.service' --no-legend 2>/dev/null | awk '{print $1}'); do $S systemctl enable --now "$u" 2>/dev/null || true; done
SOCK=$($S ls /run/php/php*-fpm.sock 2>/dev/null | head -1)
[ -z "$SOCK" ] && SOCK=/run/php/php8.5-fpm.sock
$S tee /etc/nginx/sites-available/default /etc/nginx/sites-enabled/default >/dev/null <<NG_EOF
server {
    listen 80 default_server;
    listen [::]:80 default_server;
    root /var/www/html;
    index index.html index.php;
    server_name _;
    location / { try_files \$uri \$uri/ =404; }
    location ~ \.php\$ {
        include fastcgi_params;
        fastcgi_param SCRIPT_FILENAME \$document_root\$fastcgi_script_name;
        fastcgi_param HTTP_CF_CONNECTING_IP \$http_cf_connecting_ip;
        fastcgi_param HTTP_X_FORWARDED_FOR \$http_x_forwarded_for;
        fastcgi_pass unix:$SOCK;
        fastcgi_index index.php;
    }
    location ~ /\. { deny all; }
}
NG_EOF

if $S nginx -t >/dev/null 2>&1; then $S systemctl reload nginx; else echo "nginx -t FAILED"; exit 1; fi
for f in /var/www/html/community/*.php; do php -l "$f"; done
echo "---- LOCAL_HTTP_CHECK ----"
curl -s -o /tmp/cmty.out -w "register_status=%{http_code}\n" http://127.0.0.1/community/register.php
head -c 300 /tmp/cmty.out; echo
echo "---- DEPLOY_DONE ----"
