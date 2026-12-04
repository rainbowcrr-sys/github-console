<?php
// OpenClaw Control — 服务端渲染版
// 零 JavaScript、零外链资源：整个界面在一个 HTML 响应里，主文档拿到就能显示。
// 用于不加载子资源 / 不执行脚本的内嵌 WebView；真·原版 SPA 仍在 /full。
// 聊天走 HTML 表单 POST（不需要 JS），由 PHP 直接调本机 Ollama。
// 历史落在 /var/www/community-data/oc_chat.d，进加密保险箱，换 VM 原样解回。

declare(strict_types=1);
mb_internal_encoding('UTF-8');

$GATE_HEADER = 'rainbowcrr-oc-static-v1';
if (($_SERVER['HTTP_X_OC_GATE'] ?? '') !== $GATE_HEADER) {
    http_response_code(404);
    header('Content-Type: text/plain; charset=utf-8');
    echo "Not Found\n";
    exit;
}

$DATA_DIR = '/var/www/community-data';
$HIST    = $DATA_DIR . '/oc_chat.d';
$MODEL   = 'qwen3:8b';
$CTX     = 8192;
$OLLAMA  = 'http://127.0.0.1:11435';  // 本地代理：强制 think:false
$GW      = 'http://127.0.0.1:18789';

function h(string $s): string {
    return htmlspecialchars($s, ENT_QUOTES | ENT_SUBSTITUTE, 'UTF-8');
}
function load_hist(string $f): array {
    if (!is_file($f)) return [];
    $out = [];
    foreach (file($f, FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES) as $line) {
        $d = json_decode($line, true);
        if (is_array($d) && isset($d['role'], $d['content'])) $out[] = $d;
    }
    return $out;
}
function save_hist(string $f, array $rows): void {
    @mkdir(dirname($f), 0700, true);
    $s = '';
    foreach (array_slice($rows, -200) as $r) {
        $s .= json_encode($r, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES) . "\n";
    }
    @file_put_contents($f, $s, LOCK_EX);
    @chmod($f, 0600);
}
function probe(string $url, int $timeout = 3): bool {
    $c = @stream_context_create(['http' => ['timeout' => $timeout, 'method' => 'GET']]);
    return (bool)@file_get_contents($url, false, $c);
}
function ollama_chat(string $prompt, array $hist, string $ollama, string $model, int $ctx): string {
    $msgs = [];
    foreach (array_slice($hist, -12) as $r) {
        $msgs[] = ['role' => $r['role'], 'content' => $r['content']];
    }
    $msgs[] = ['role' => 'user', 'content' => $prompt];
    $body = json_encode([
        'model'    => $model,
        'messages' => $msgs,
        'stream'   => false,
        'options'  => ['num_ctx' => $ctx, 'temperature' => 0.7],
    ], JSON_UNESCAPED_UNICODE);
    $c = @stream_context_create(['http' => [
        'method'  => 'POST',
        'header'  => "Content-Type: application/json\r\n",
        'content' => $body,
        'timeout' => 300,
        'ignore_errors' => true,
    ]]);
    $raw = @file_get_contents($ollama . '/api/chat', false, $c);
    if ($raw === false) return '生成失败：连不上本地模型，请稍后重试。';
    $d = json_decode($raw, true);
    if (is_array($d) && isset($d['message']['content']) && $d['message']['content'] !== '') {
        return (string)$d['message']['content'];
    }
    if (is_array($d) && isset($d['error'])) return '生成失败：' . (string)$d['error'];
    return '生成失败：模型没有返回内容，请重试。';
}

$hist = load_hist($HIST);
$notice = '';
$BG_PROMPT = '';   // 非空 = 本次请求结束后后台生成
$LOCK = $DATA_DIR . '/oc_chat.lock';

if ($_SERVER['REQUEST_METHOD'] === 'POST') {
    $act = (string)($_POST['act'] ?? 'send');
    if ($act === 'clear') {
        save_hist($HIST, []);
        @unlink($LOCK);
        $hist = [];
        // 不重定向：保持私有链接里的口令参数，后续提交不依赖 Cookie
    } else {
        $msg = trim((string)($_POST['msg'] ?? ''));
        if ($msg !== '' && !is_file($LOCK)) {
            @file_put_contents($LOCK, (string)time(), LOCK_EX);
            $hist[] = ['role' => 'user', 'content' => mb_substr($msg, 0, 8000), 'at' => gmdate('H:i')];
            // 先放一条占位，立刻把页面还给用户；模型回复由后台进程补上。
            $hist[] = ['role' => 'assistant', 'content' => '', 'pending' => 1, 'at' => gmdate('H:i')];
            save_hist($HIST, $hist);
            $BG_PROMPT = $msg;
            $notice = '正在生成';
        }
    }
}

// pending 时让页面自己刷新（HTML meta，不需要 JavaScript）；生成完就不刷了。
$pending = false;
foreach ($hist as $r) { if (!empty($r['pending'])) { $pending = true; break; } }
// 卡死兜底：锁超过 10 分钟就清掉，避免永远卡在「正在生成」
if ($pending && is_file($LOCK) && (time() - (int)@file_get_contents($LOCK)) > 600) {
    @unlink($LOCK);
    foreach ($hist as &$r) { if (!empty($r['pending'])) { $r['content'] = '生成超时，请重新发送。'; unset($r['pending']); } }
    unset($r);
    save_hist($HIST, $hist);
    $pending = false;
}

$gw_ok   = probe($GW . '/readyz', 3);
$model_ok = probe($OLLAMA . '/api/tags', 3);
$cnt = count($hist);
$QS = (string)($_SERVER['QUERY_STRING'] ?? '');
$ACTION = '/k' . ($QS !== '' ? '?' . h($QS) : '');

header('Content-Type: text/html; charset=utf-8');
header('Cache-Control: no-store, no-cache, must-revalidate, max-age=0');
header('X-Content-Type-Options: nosniff');
?>
<!doctype html>
<html lang="zh-CN" data-theme="light" data-theme-mode="light">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="color-scheme" content="light">
<?php if ($pending): ?><meta http-equiv="refresh" content="6"><?php endif; ?>
<title>OpenClaw Control</title>
<style>
:root{
  --bg:#f6f8fa; --card:#ffffff; --border:#d1d9e0; --text:#1f2328;
  --muted:#59636e; --link:#0969da; --accent:#0969da; --accent-fg:#ffffff;
  --user:#ddf4ff; --assistant:#ffffff; --ok:#1a7f37; --warn:#9a6700;
  --shadow:0 1px 0 rgba(31,35,40,.04), 0 8px 24px rgba(31,35,40,.06);
  --font:-apple-system,BlinkMacSystemFont,"Segoe UI","PingFang SC","Microsoft YaHei",Roboto,Helvetica,Arial,sans-serif;
}
html[data-theme="dark"]{
  --bg:#0d1117; --card:#161b22; --border:#30363d; --text:#e6edf3;
  --muted:#8b949e; --link:#58a6ff; --accent:#238636; --accent-fg:#ffffff;
  --user:#122a44; --assistant:#161b22; --ok:#3fb950; --warn:#d29922;
  --shadow:0 1px 0 rgba(1,4,9,.2), 0 8px 24px rgba(1,4,9,.5);
}
*{box-sizing:border-box}
html,body{margin:0;padding:0;background:var(--bg);color:var(--text);font-family:var(--font);font-size:15px;line-height:1.6;-webkit-text-size-adjust:100%}
a{color:var(--link);text-decoration:none}
a:hover{text-decoration:underline}
.wrap{max-width:1180px;margin:0 auto;padding:0 20px}
.top{background:var(--card);border-bottom:1px solid var(--border);position:sticky;top:0;z-index:5}
.top .wrap{display:flex;align-items:center;justify-content:space-between;gap:16px;min-height:60px;flex-wrap:wrap}
.brand{display:flex;align-items:center;gap:12px;font-weight:650;font-size:17px;letter-spacing:-.01em}
.mark{width:28px;height:28px;border-radius:7px;background:var(--accent);color:var(--accent-fg);display:flex;align-items:center;justify-content:center;font-size:15px;font-weight:700;flex:0 0 auto}
.status{display:flex;align-items:center;gap:8px;flex-wrap:wrap}
.pill{display:inline-flex;align-items:center;gap:6px;padding:5px 11px;border:1px solid var(--border);border-radius:999px;background:var(--bg);font-size:12px;color:var(--muted);white-space:nowrap}
.dot{width:7px;height:7px;border-radius:50%;background:var(--ok);display:inline-block}
.dot.off{background:#cf222e}
.layout{display:grid;grid-template-columns:248px minmax(0,1fr);gap:20px;padding:22px 0 28px}
.side{display:flex;flex-direction:column;gap:14px}
.box{background:var(--card);border:1px solid var(--border);border-radius:10px;box-shadow:var(--shadow);overflow:hidden}
.box h2{margin:0;padding:13px 16px;font-size:12px;font-weight:650;letter-spacing:.05em;text-transform:uppercase;color:var(--muted);border-bottom:1px solid var(--border)}
.box .in{padding:14px 16px}
.kv{display:flex;justify-content:space-between;gap:12px;padding:7px 0;border-bottom:1px solid var(--border);font-size:13px}
.kv:last-child{border-bottom:0}
.kv span:first-child{color:var(--muted)}
.kv span:last-child{font-weight:600;text-align:right;word-break:break-all}
.nav{display:flex;flex-direction:column}
.nav a{display:block;padding:10px 16px;border-bottom:1px solid var(--border);font-size:14px;color:var(--text)}
.nav a:last-child{border-bottom:0}
.nav a.on{background:var(--bg);font-weight:650;border-left:3px solid var(--accent);padding-left:13px}
.main{min-width:0;display:flex;flex-direction:column;gap:14px}
.head{display:flex;align-items:baseline;justify-content:space-between;gap:12px;flex-wrap:wrap}
.head h1{margin:0;font-size:21px;font-weight:650;letter-spacing:-.02em}
.head p{margin:0;color:var(--muted);font-size:13px}
.thread{background:var(--card);border:1px solid var(--border);border-radius:10px;box-shadow:var(--shadow);min-height:300px;max-height:56vh;overflow-y:auto;padding:18px}
.empty{padding:44px 16px;text-align:center;color:var(--muted)}
.empty strong{display:block;color:var(--text);font-size:16px;margin-bottom:8px;font-weight:650}
.msg{display:flex;gap:10px;margin-bottom:18px}
.msg:last-child{margin-bottom:0}
.avatar{width:30px;height:30px;border-radius:7px;flex:0 0 auto;display:flex;align-items:center;justify-content:center;font-size:12px;font-weight:700;background:var(--border);color:var(--text)}
.msg.user .avatar{background:var(--accent);color:var(--accent-fg)}
.bubble{max-width:100%;min-width:0;border:1px solid var(--border);border-radius:9px;padding:11px 14px;background:var(--assistant);white-space:pre-wrap;word-break:break-word;font-size:14.5px}
.msg.user .bubble{background:var(--user)}
.meta{font-size:11px;color:var(--muted);margin-bottom:5px;display:flex;gap:9px}
.composer{background:var(--card);border:1px solid var(--border);border-radius:10px;box-shadow:var(--shadow);padding:12px}
.composer textarea{width:100%;min-height:88px;resize:vertical;border:1px solid var(--border);border-radius:7px;background:var(--bg);color:var(--text);font-family:var(--font);font-size:16px;line-height:1.6;padding:11px 12px;outline:none}
.composer textarea:focus{border-color:var(--accent);box-shadow:0 0 0 3px rgba(9,105,218,.15)}
.row{display:flex;align-items:center;justify-content:space-between;gap:12px;margin-top:10px;flex-wrap:wrap}
.hint{color:var(--muted);font-size:12px}
.btn{display:inline-flex;align-items:center;justify-content:center;min-height:42px;padding:0 18px;border:1px solid var(--border);border-radius:7px;background:var(--card);color:var(--text);font-family:var(--font);font-size:14px;font-weight:600;cursor:pointer}
.btn.primary{background:var(--accent);border-color:var(--accent);color:var(--accent-fg)}
.btn.ghost{background:transparent;color:var(--muted)}
.foot{padding:18px 0 32px;color:var(--muted);font-size:12px;text-align:center}
@media (max-width:820px){
  .layout{grid-template-columns:1fr;gap:14px;padding:14px 0 20px}
  .side{order:2}
  .main{order:1}
  .thread{max-height:none;min-height:220px;padding:14px}
  .top .wrap{min-height:54px;padding:0 14px}
  .wrap{padding:0 14px}
  .head h1{font-size:19px}
  .btn{min-height:46px;flex:1}
  .composer textarea{font-size:16px}
}
</style>
</head>
<body>
<div class="top"><div class="wrap">
  <div class="brand"><span class="mark">O</span><span>OpenClaw Control</span></div>
  <div class="status">
    <span class="pill"><i class="dot <?= $gw_ok ? '' : 'off' ?>"></i><?= $gw_ok ? '网关在线' : '网关恢复中' ?></span>
    <span class="pill"><i class="dot <?= $model_ok ? '' : 'off' ?>"></i><?= h($MODEL) ?></span>
    <span class="pill">32K 上下文</span>
  </div>
</div></div>

<div class="wrap">
<div class="layout">
  <aside class="side">
    <div class="box">
      <h2>工作区</h2>
      <nav class="nav">
        <a class="on" href="<?= $ACTION ?>">对话</a>
        <a href="/full<?= $QS !== '' ? '?' . h($QS) : '' ?>">完整界面</a>
        <a href="https://rainbowcrrsys.de5.net/" target="_blank" rel="noopener">社区主站</a>
      </nav>
    </div>
    <div class="box">
      <h2>运行状态</h2>
      <div class="in">
        <div class="kv"><span>模型</span><span><?= h($MODEL) ?></span></div>
        <div class="kv"><span>上下文</span><span>32768</span></div>
        <div class="kv"><span>网关</span><span><?= $gw_ok ? '18789 在线' : '恢复中' ?></span></div>
        <div class="kv"><span>本地推理</span><span><?= $model_ok ? '11434 在线' : '恢复中' ?></span></div>
        <div class="kv"><span>消息数</span><span><?= (int)$cnt ?></span></div>
      </div>
    </div>
  </aside>

  <main class="main">
    <div class="head">
      <h1>对话</h1>
      <p>直接在这里和本地模型对话，内容随服务器持久化。</p>
    </div>

    <div class="thread" id="thread">
<?php if ($cnt === 0): ?>
      <div class="empty">
        <strong>还没有对话</strong>
        在下面输入内容，点「发送」即可开始。首次生成约 30 秒到几分钟，别关页面。
      </div>
<?php else: ?>
<?php foreach ($hist as $r): ?>
      <div class="msg <?= $r['role'] === 'user' ? 'user' : 'assistant' ?>">
        <div class="avatar"><?= $r['role'] === 'user' ? '你' : 'AI' ?></div>
        <div style="min-width:0;flex:1">
          <div class="meta"><span><?= $r['role'] === 'user' ? '你' : 'OpenClaw' ?></span><span><?= h((string)($r['at'] ?? '')) ?></span></div>
          <div class="bubble"><?= !empty($r['pending']) ? '正在生成…页面会自动刷新，别关闭。' : h((string)$r['content']) ?></div>
        </div>
      </div>
<?php endforeach; ?>
<?php endif; ?>
    </div>

        <form class="composer" method="post" action="<?= $ACTION ?>" id="oc-chat-form">
      <textarea name="msg" placeholder="输入消息…" autocomplete="off"></textarea>
      <div class="row">
        <span class="hint">提交后页面会刷新并显示回复 · 不需要 JavaScript</span>
        <div style="display:flex;gap:8px;flex-wrap:wrap">
          <button class="btn ghost" type="submit" name="act" value="clear">清空</button>
          <button class="btn primary" type="submit" name="act" value="send">发送</button>
        </div>
      </div>
    </form>
  </main>
</div>
<div class="foot">OpenClaw Control · 服务端渲染 · 数据随加密保险箱持久化</div>
</div>
</body>
</html>
<?php
// 先把完整响应交给浏览器，再在后台慢慢调本地模型写回历史。
// 这样表单提交永远秒回，不会因为 CPU 推理几分钟被边缘判成超时 503。
if ($BG_PROMPT !== '') {
    @ignore_user_abort(true);
    @set_time_limit(0);
    if (function_exists('fastcgi_finish_request')) {
        @fastcgi_finish_request();
    } else {
        @ob_end_flush(); @flush();
    }
    $rows = load_hist($HIST);
    $ctx = [];
    foreach ($rows as $r) {
        if (!empty($r['pending'])) continue;
        $ctx[] = $r;
    }
    // 最后一条正是本次写入的 user，ollama_chat() 会自己追加，先去掉避免重复
    if ($ctx) array_pop($ctx);
    $reply = ollama_chat($BG_PROMPT, $ctx, $OLLAMA, $MODEL, $CTX);
    $out = [];
    foreach ($rows as $r) {
        if (!empty($r['pending'])) {
            $out[] = ['role' => 'assistant', 'content' => $reply, 'at' => gmdate('H:i')];
        } else {
            $out[] = $r;
        }
    }
    save_hist($HIST, $out);
    @unlink($LOCK);
}
