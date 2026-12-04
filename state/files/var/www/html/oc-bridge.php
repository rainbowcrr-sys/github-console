<?php
declare(strict_types=1);
// OpenClaw 兼容界面桥：旧 WebView 跑不了官方 ESM/importmap/popover UI，
// 用这一层极简 ES5 界面照样聊天。历史写进 OpenClaw 状态目录（已进加密保险箱）。
// php-fpm 默认 max_execution_time=30，CPU 上跑 8B 模型会超时，这里放开。
@set_time_limit(900);
@ini_set('max_execution_time', '900');
header('Content-Type: application/json; charset=utf-8');
header('Cache-Control: no-store');
$HIS = '/var/www/community-data/oc_compat_history.jsonl';
// 这个目录属主 www-data、且在加密保险箱 dirs 里：可写 + 换 VM 原样解回
$MODEL = 'qwen3:8b';
$act = $_GET['act'] ?? 'history';

function out($d){ echo json_encode($d, JSON_UNESCAPED_UNICODE|JSON_UNESCAPED_SLASHES); exit; }

if ($act === 'history') {
    $n = isset($_GET['n']) ? max(1, min(200, (int)$_GET['n'])) : 60;
    if (!is_file($HIS)) out(['ok'=>true,'messages'=>[]]);
    $lines = @file($HIS, FILE_IGNORE_NEW_LINES|FILE_SKIP_EMPTY_LINES) ?: [];
    $lines = array_slice($lines, -$n); $m = [];
    foreach ($lines as $l) { $d = json_decode($l, true); if (is_array($d)) $m[] = $d; }
    out(['ok'=>true,'messages'=>$m]);
}
if ($act === 'clear') {
    @file_put_contents($HIS, '', LOCK_EX); out(['ok'=>true]);
}
if ($act === 'chat') {
    $raw = file_get_contents('php://input');
    $in = json_decode($raw ?: '{}', true);
    $text = trim((string)($in['message'] ?? ''));
    if ($text === '' || strlen($text) > 200000) out(['ok'=>false,'error'=>'空内容']);
    $ctx = (int)($in['ctx'] ?? 8192);
    $ctx = max(2048, min(32768, $ctx));
    $hist = [];
    if (is_file($HIS)) {
        $lines = @file($HIS, FILE_IGNORE_NEW_LINES|FILE_SKIP_EMPTY_LINES) ?: [];
        foreach (array_slice($lines, -40) as $l) {
            $d = json_decode($l, true);
            if (is_array($d) && isset($d['role'],$d['content']))
                $hist[] = ['role'=>$d['role'],'content'=>$d['content']];
        }
    }
    $msgs = array_merge($hist, [['role'=>'user','content'=>$text]]);
    $body = json_encode(['model'=>$MODEL,'messages'=>$msgs,'stream'=>false,
                        'options'=>['num_ctx'=>$ctx]], JSON_UNESCAPED_UNICODE);
    $ch = curl_init('http://127.0.0.1:11434/v1/chat/completions');
    curl_setopt_array($ch, [CURLOPT_POST=>true, CURLOPT_HTTPHEADER=>['Content-Type: application/json'],
        CURLOPT_POSTFIELDS=>$body, CURLOPT_RETURNTRANSFER=>true, CURLOPT_TIMEOUT=>860,
        CURLOPT_CONNECTTIMEOUT=>10]);
    $res = curl_exec($ch); $code = curl_getinfo($ch, CURLINFO_HTTP_CODE); $err = curl_error($ch);
    curl_close($ch);
    if (!$res || $code < 200 || $code >= 300) out(['ok'=>false,'error'=>'模型未就绪','http'=>$code,'detail'=>$err]);
    $d = json_decode($res, true);
    $reply = $d['choices'][0]['message']['content'] ?? null;
    if ($reply === null) out(['ok'=>false,'error'=>'模型返回异常']);
    @file_put_contents($HIS, json_encode(['role'=>'user','content'=>$text,'at'=>gmdate('c')], JSON_UNESCAPED_UNICODE)."\n", FILE_APPEND|LOCK_EX);
    @file_put_contents($HIS, json_encode(['role'=>'assistant','content'=>$reply,'at'=>gmdate('c')], JSON_UNESCAPED_UNICODE)."\n", FILE_APPEND|LOCK_EX);
    out(['ok'=>true,'reply'=>$reply,'model'=>$MODEL,'ctx'=>$ctx]);
}
out(['ok'=>false,'error'=>'未知操作']);
