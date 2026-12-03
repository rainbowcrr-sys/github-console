<?php
declare(strict_types=1);
/* 私有转发网关：用 libcurl（与 VM 上直连 curl 同一套 TLS 栈）取 B 站真实页面。
   nginx 把 /__bil__/<path> 转到这里；不出现在任何主站页面输出里。 */

$SELF = 'https://bil.rainbowcrrsys.de5.net';
$HOST = 'bil.rainbowcrrsys.de5.net';
$UA   = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      . '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

$uri = (string)($_SERVER['REQUEST_URI'] ?? '/');
$p   = preg_replace('#^/__bil__#', '', $uri);
if ($p === '' || $p === '/') $p = '/zh-Hans';   // B 站对数据中心出口直出 200 的真实首页
$url = 'https://www.bilibili.com' . $p;

$ch = curl_init($url);
curl_setopt_array($ch, [
    CURLOPT_RETURNTRANSFER => true,
    CURLOPT_HEADER         => true,
    CURLOPT_FOLLOWLOCATION => false,
    CURLOPT_USERAGENT      => $UA,
    CURLOPT_HTTPHEADER     => [
        'Accept: text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
        'Accept-Language: zh-CN,zh;q=0.9',
        'Referer: https://www.bilibili.com/',
    ],
    CURLOPT_TIMEOUT        => 25,
    CURLOPT_CONNECTTIMEOUT => 10,
    CURLOPT_SSL_VERIFYPEER => true,
    CURLOPT_SSL_VERIFYHOST => 2,
]);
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

http_response_code($code);
header('Cache-Control: no-store');

// 上游重定向：把站外 Location 收回本域，别把隐藏入口露出去
if ($code >= 300 && $code < 400 && preg_match('#^Location:\s*(.*)$#mi', $hdr, $m)) {
    $loc = trim($m[1]);
    $loc = str_replace(
        ['https://www.bilibili.com', 'http://www.bilibili.com',
         '//www.bilibili.com', 'https://bilibili.com', '//bilibili.com'],
        [$SELF, $SELF, '//' . $HOST, $SELF, '//' . $HOST], $loc);
    header('Location: ' . $loc, true, $code);
    header('Content-Type: text/plain; charset=utf-8');
    exit;
}

$isHtml = (stripos($ct, 'text/html') !== false)
       || preg_match('#^\s*(<!DOCTYPE|<html)#i', $body) === 1;
if ($isHtml) {
    // 只改指回 B 站主域的绝对链接；资源 CDN 保持原样直连
    $body = str_replace(
        ['https://www.bilibili.com', 'http://www.bilibili.com',
         '//www.bilibili.com', 'https://bilibili.com', '//bilibili.com'],
        [$SELF, $SELF, '//' . $HOST, $SELF, '//' . $HOST], $body);
    header('Content-Type: text/html; charset=utf-8');
} else {
    header('Content-Type: ' . ($ct ?: 'application/octet-stream'));
}
echo $body;
