<?php
declare(strict_types=1);
/* 私有转发网关 v2。
   1) libcurl 与直连 curl 同 TLS 栈，避开 B 站对反代指纹的 412；
   2) CURLOPT_ENCODING 自动解压，页面不再是乱码；
   3) 服务端 Cookie 罐：浏览器只存一个随机 sid，真实 B 站 Cookie（SESSDATA 等）
      存在 /var/www/community-data/bil_cookies/，随快照加密同步，换 VM 也在；
   4) 支持任意 *.bilibili.com 子域（/h/<host>/<path>），登录/API 走同一入口；
   5) POST 与请求体透传，登录提交不会被吞。 */

$SELF = 'https://bil.rainbowcrrsys.de5.net';
$UA   = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      . '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
$JAR  = '/var/www/community-data/bil_cookies';
if (!is_dir($JAR)) @mkdir($JAR, 0700, true);

/* ---------- 会话 id：浏览器只拿这个 ---------- */
$sid = (string)($_COOKIE['rb_bil_sid'] ?? '');
if (!preg_match('/^[a-f0-9]{32}$/', $sid)) {
    $sid = bin2hex(random_bytes(16));
    $new = true;
} else {
    $new = false;
}
$jarFile = $JAR . '/' . $sid . '.txt';
$cookies = [];
if (is_file($jarFile)) {
    foreach (explode("\n", (string)file_get_contents($jarFile)) as $line) {
        $line = trim($line);
        if ($line !== '' && strpos($line, '=') !== false) {
            [$k, $v] = explode('=', $line, 2);
            $cookies[trim($k)] = trim($v);
        }
    }
}

/* ---------- 目标 URL：默认 www，/h/<host>/ 支持其它 B 站子域 ---------- */
$uri  = (string)($_SERVER['REQUEST_URI'] ?? '/');
$p    = preg_replace('#^/__bil__#', '', $uri);
$host = 'www.bilibili.com';
if (preg_match('#^/h/([a-z0-9.-]+\.bilibili\.com)(/.*)?$#i', $p, $m)) {
    $host = strtolower($m[1]);
    $p    = $m[2] ?? '/';
    if ($p === '') $p = '/';
} elseif ($p === '' || $p === '/') {
    $p = '/zh-Hans';           // B 站对数据中心出口直出 200 的真实首页
}
$url  = 'https://' . $host . $p;
$method = strtoupper((string)($_SERVER['REQUEST_METHOD'] ?? 'GET'));
$body   = ($method === 'GET' || $method === 'HEAD') ? '' : (string)file_get_contents('php://input');
$reqCt  = (string)($_SERVER['CONTENT_TYPE'] ?? $_SERVER['HTTP_CONTENT_TYPE'] ?? '');

/* ---------- 请求 ---------- */
$heads = [
    'Accept: text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
    'Accept-Language: zh-CN,zh;q=0.9',
    'Referer: https://www.bilibili.com/',
    'Expect:',
];
if ($cookies) {
    $pairs = [];
    foreach ($cookies as $k => $v) $pairs[] = $k . '=' . $v;
    $heads[] = 'Cookie: ' . implode('; ', $pairs);
}
if ($body !== '' && $reqCt !== '') $heads[] = 'Content-Type: ' . $reqCt;

$ch = curl_init($url);
$opt = [
    CURLOPT_RETURNTRANSFER => true,
    CURLOPT_HEADER         => true,
    CURLOPT_FOLLOWLOCATION => false,
    CURLOPT_USERAGENT      => $UA,
    CURLOPT_HTTPHEADER     => $heads,
    CURLOPT_ENCODING       => '',          // 自动协商并解压 gzip/br，页面不再是乱码
    CURLOPT_TIMEOUT        => 25,
    CURLOPT_CONNECTTIMEOUT => 10,
    CURLOPT_SSL_VERIFYPEER => true,
    CURLOPT_SSL_VERIFYHOST => 2,
];
if ($body !== '' || !in_array($method, ['GET', 'HEAD'], true)) {
    $opt[CURLOPT_CUSTOMREQUEST] = $method;
    $opt[CURLOPT_POSTFIELDS]    = $body;
}
curl_setopt_array($ch, $opt);
$raw  = curl_exec($ch);
$code = (int)curl_getinfo($ch, CURLINFO_HTTP_CODE);
$hs   = (int)curl_getinfo($ch, CURLINFO_HEADER_SIZE);
$ct   = (string)curl_getinfo($ch, CURLINFO_CONTENT_TYPE);
curl_close($ch);

if ($raw === false || $code === 0) {
    http_response_code(502);
    header('Content-Type: text/plain; charset=utf-8');
    echo "上游暂时不可用，请稍后刷新\n";
    exit;
}
$hdr  = substr($raw, 0, $hs);
$body = substr($raw, $hs);

/* ---------- 把上游 Set-Cookie 收进服务端罐子（登录态落盘） ---------- */
if (preg_match_all('#^Set-Cookie:\s*([^=;\s]+)=([^;\r\n]*)#mi', $hdr, $mm, PREG_SET_ORDER)) {
    foreach ($mm as $x) {
        $k = trim($x[1]); $v = trim($x[2]);
        if ($k === '' || preg_match('/^(Expires|Path|Domain|Max-Age|SameSite)$/i', $k)) continue;
        if ($v === '' || strcasecmp($v, 'deleted') === 0 || strncmp($v, '0', 1) === 0 && strlen($v) < 3) {
            unset($cookies[$k]);
        } else {
            $cookies[$k] = $v;
        }
    }
    $lines = [];
    foreach ($cookies as $k => $v) $lines[] = $k . '=' . $v;
    @file_put_contents($jarFile, implode("\n", $lines) . "\n", LOCK_EX);
    @chmod($jarFile, 0600);
}

http_response_code($code);
header('Cache-Control: no-store');
// 浏览器只拿 sid；真实会话 Cookie 不出服务端
header('Set-Cookie: rb_bil_sid=' . $sid . '; Path=/; Secure; HttpOnly; SameSite=Lax; Max-Age=2592000', false);

/* ---------- 链接回写：所有 B 站子域都走同一私有入口 ---------- */
function rw_url(string $u): string {
    global $SELF;
    if (preg_match('#(?:https?:)?//([a-z0-9.-]+\.bilibili\.com)(/[^\s"\'<>]*)?#i', $u, $m)) {
        $h = strtolower($m[1]);
        $path = $m[2] ?? '/';
        if ($h === 'www.bilibili.com' && $path === '/') $path = '/zh-Hans';
        return $SELF . '/h/' . $h . $path;
    }
    return $u;
}

/* ---------- 重定向 ---------- */
if ($code >= 300 && $code < 400 && preg_match('#^Location:\s*(.*)$#mi', $hdr, $m)) {
    $loc = trim($m[1]);
    if (str_starts_with($loc, '/')) {
        $loc = $SELF . ($loc === '/' ? '/' : $loc);
    } elseif (preg_match('#bilibili\.com#i', $loc)) {
        $loc = rw_url($loc);
    } else {
        $loc = $SELF . '/';
    }
    header('Location: ' . $loc, true, $code);
    header('Content-Type: text/plain; charset=utf-8');
    exit;
}

$isHtml = (stripos($ct, 'text/html') !== false)
       || preg_match('#^\s*(<!DOCTYPE|<html)#i', $body) === 1;
if ($isHtml) {
    $body = preg_replace_callback(
        '#(?:https?:)?//([a-z0-9.-]+\.bilibili\.com)(/[^\s"\'<>]*)?#i',
        function ($m) {
            $h = strtolower($m[1]);
            $path = $m[2] ?? '/';
            if ($h === 'www.bilibili.com' && $path === '/') $path = '/zh-Hans';
            return 'https://bil.rainbowcrrsys.de5.net/h/' . $h . $path;
        }, $body);
    header('Content-Type: text/html; charset=utf-8');
    /* 双保险：边缘层若吞掉 Set-Cookie，页面内这一小段仍会把 sid 种进浏览器。
       sid 是 32 位 hex，不含任何用户输入，直接拼接安全。 */
    $body .= "\n<script>(function(){var d=new Date();d.setTime(d.getTime()+2592000000);"
           . "document.cookie='rb_bil_sid=" . $sid
           . "; Path=/; Secure; SameSite=Lax; Expires='+d.toUTCString();})();</script>";
} else {
    header('Content-Type: ' . ($ct ?: 'application/octet-stream'));
}
echo $body;
