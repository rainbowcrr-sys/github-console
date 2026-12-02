<?php
declare(strict_types=1);
/* 前端控制器：所有非静态请求由 nginx try_files 转到这里。 */
require __DIR__ . '/community/lib.php';
require __DIR__ . '/community/ui.php';
require __DIR__ . '/community/md.php';
require __DIR__ . '/community/store.php';
require __DIR__ . '/community/actions.php';
require __DIR__ . '/community/pages.php';

init_store();
$uri = strtok((string)($_SERVER['REQUEST_URI'] ?? '/'), '?') ?: '/';
$uri = '/' . trim($uri, '/');
if ($uri === '') $uri = '/';

/* ---------- 旧 /community/*.php 301 到美化路由 ---------- */
$old = [
 '/community/register.php' => '/register',
 '/community/login.php'    => '/login',
 '/community/logout.php'   => '/logout',
 '/community/index.php'    => '/',
 '/community/post.php'     => '/',
];
if (isset($old[$uri])) { redirect($old[$uri]); }

/* ---------- 周榜只读 API 兜底：Worker 没接管时本机直接算，绝不递归 ---------- */
if ($uri === '/api/weekly.json') {
    header('Content-Type: application/json; charset=utf-8');
    header('Cache-Control: public, max-age=300');
    echo json_encode(weekly_local(), JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
    exit;
}

/* ---------- 全部 POST ---------- */
handle_post();

/* ---------- GET ---------- */
if ($uri === '/') {
    $tab   = (string)($_GET['tab'] ?? 'articles');
    if (!in_array($tab, ['articles','discuss','feed'], true)) $tab = 'articles';
    $sort  = (string)($_GET['sort'] ?? 'latest');
    if (!in_array($sort, ['latest','hot'], true)) $sort = 'latest';
    $page  = max(1, (int)($_GET['page'] ?? 1));
    $cat   = (string)($_GET['cat'] ?? '');
    page_home($tab, $sort, $page, $cat);
    exit;
}
if ($uri === '/login')    { page_login(); exit; }
if ($uri === '/register') { page_register(); exit; }
if ($uri === '/logout')   { redirect('/'); }

/* ---------- 个人页 ---------- */
if (preg_match('#^/u/([a-z0-9_-]{1,32})$#', $uri, $m)) { page_profile($m[1]); exit; }

/* ---------- 文章 ---------- */
if ($uri === '/a/new') {
    need_login();
    if (!can_interact()) { ui_head(t('readonly')); ui_msg(t('readonly')); ui_foot(); exit; }
    ui_head(t('new_article'));
    $root = (string)($_GET['root'] ?? 'users:' . $ME);
    if ($root !== 'official' || !is_admin()) $root = 'users:' . $ME;
    $html = [];
    $html[] = '<label>' . h(t('category')) . '<select name="cat"><option value="">—</option>';
    foreach (cat_children('', $root) as $id => $c) {
        $html[] = '<option value="' . h($id) . '">' . h($c['name']) . '</option>';
    }
    $html[] = '</select></label>';
    if (is_admin()) {
        $html[] = '<label class="gh-check"><input type="checkbox" name="badge" value="1"> ' .
                  h(meta_get('badge_text', t('official'))) . '</label>';
        $html[] = '<p class="gh-hint"><a href="/a/new?root=official">' . h(t('official_root')) . '</a> · ' .
                  '<a href="/a/new">' . h(t('user_root')) . '</a></p>';
    }
    editor('/a/new', t('new_article'), '',
           ['hidden'=>['root'=>$root], 'html'=>$html]);
    ui_foot(); exit;
}
if (preg_match('#^/a/(a_[a-f0-9]+)/history$#', $uri, $m)) {
    need_login();
    $a = art_get($m[1]);
    if (!$a || (($a['by'] ?? '') !== $ME && !is_admin())) { page_404(); exit; }
    ui_head(t('history'));
    echo '<h1>' . h(t('history')) . ' · ' . h($a['title']) . '</h1>';
    $hs = art_history($a['id']);
    if (!$hs) echo '<p class="gh-hint">' . h(t('empty')) . '</p>';
    foreach ($hs as $f) {
        $old2 = (string)file_get_contents($f);
        echo '<article class="gh-card"><div class="gh-meta">' . h(basename($f)) . ' · ' .
             h((string)filesize($f)) . ' B</div><pre class="md-pre"><code>' .
             h(mb_substr($old2, 0, 1200)) . '</code></pre>';
        echo ui_form_open('/act/rollback') . ui_hidden('id', $a['id']) .
             ui_hidden('file', basename($f)) . ui_honeypot() .
             '<button class="gh-btn ghost">' . h(t('rollback')) . '</button></form></article>';
    }
    ui_foot(); exit;
}
if (preg_match('#^/a/(a_[a-f0-9]+)/edit$#', $uri, $m)) {
    need_login();
    $a = art_get($m[1]);
    if (!$a || (($a['by'] ?? '') !== $ME && !is_admin())) { page_404(); exit; }
    ui_head(t('edit'));
    $html = [];
    if (is_admin()) $html[] = '<label class="gh-check"><input type="checkbox" name="badge" value="1"' .
        (($a['badge']??0) ? ' checked' : '') . '> ' . h(meta_get('badge_text', t('official'))) . '</label>';
    $html[] = '<p class="gh-hint"><a href="/a/' . h($a['id']) . '/history">' . h(t('history')) . '</a> · ' .
              '<a href="/cat/new?root=' . rawurlencode((string)$a['root']) . '">' . h(t('new_cat')) . '</a></p>';
    editor('/a/' . $a['id'] . '/edit', t('edit'), art_read($a),
           ['title'=>$a['title'], 'html'=>$html]);
    echo '<div class="gh-two"><section><h2>' . h(t('move')) . '</h2>' .
         ui_form_open('/act/move') . ui_hidden('id', $a['id']) .
         '<label>' . h(t('category')) . '<select name="cat"><option value="">—</option>';
    foreach (cat_children('', (string)$a['root']) as $cid => $c)
        echo '<option value="' . h($cid) . '"' . ($cid === ($a['cat'] ?? '') ? ' selected' : '') .
             '>' . h($c['name']) . '</option>';
    echo '</select></label>' . ui_honeypot() .
         '<button class="gh-btn ghost">' . h(t('move')) . '</button></form></section>';
    echo '<section><h2>' . h(t('delete')) . '</h2>' .
         ui_form_open('/act/soft') . ui_hidden('obj', $a['id']) . ui_hidden('val','1') .
         ui_hidden('back', '/u/' . rawurlencode($ME)) . ui_honeypot() .
         '<button class="gh-btn ghost">' . h(t('delete')) . '</button></form>';
    echo '<p class="gh-hint">' . h(t('soft_deleted')) . '</p></section></div>';
    ui_foot(); exit;
}
if (preg_match('#^/a/(a_[a-f0-9]+)$#', $uri, $m)) {
    $a = art_get($m[1]);
    if (!$a) { page_404(); exit; }
    if ($a['deleted'] ?? false) {
        if ($ME === ($a['by'] ?? '') || is_admin()) { /* 作者/超管可见灰条 */ }
        else { page_deleted(); exit; }
    }
    view_once($a['id'], 'article');
    ui_head($a['title']);
    echo cat_crumbs((string)($a['cat'] ?? ''), (string)($a['root'] ?? 'users:' . $a['by']));
    echo '<article class="gh-article"><h1>' . h($a['title']) . '</h1>';
    echo '<div class="gh-meta">' . ui_user((string)$a['by'], 24) . ' · ' .
         h(gmdate('Y-m-d H:i', (int)$a['at'])) . ' · ' . h(t('views')) . ' ' .
         (int)($a['views'] ?? 0);
    if ($a['badge'] ?? false) echo ' <span class="gh-badge" title="本社区运营方发布，非 Linux / 发行版官方">' .
         h(meta_get('badge_text', t('official'))) . '</span>';
    if ($a['deleted'] ?? false) echo ' <span class="gh-badge grey">' . h(t('soft_deleted')) . '</span>';
    echo '</div>';
    echo md_render(art_read($a));
    echo '</article>';
    interact_bar($a['id'], $a, '/a/' . $a['id']);
    if ($ME === ($a['by'] ?? '') || is_admin()) {
        echo '<p class="gh-hint"><a href="/a/' . h($a['id']) . '/edit">' . h(t('edit')) . '</a> · ' .
             '<a href="/a/' . h($a['id']) . '/history">' . h(t('history')) . '</a></p>';
    }
    reply_block($a['id'], $a);
    ui_foot(); exit;
}

/* ---------- 类目树：无限嵌套、真实目录 cat_<id>、显示名可中文空格 ---------- */
if ($uri === '/cat/new') {
    need_login();
    $root = (string)($_GET['root'] ?? 'users:' . $ME);
    if ($root !== 'official') $root = 'users:' . $ME;
    if (!cat_can_manage($root)) { page_404(); exit; }
    $parent = (string)($_GET['parent'] ?? '');
    ui_head(t('new_cat'));
    echo '<div class="gh-narrow"><h1>' . h(t('new_cat')) . '</h1>';
    echo cat_crumbs($parent, $root);
    $html = ['<label>' . h(t('category')) . '<input name="name" required maxlength="60" placeholder="Linux 入门"></label>',
             '<input type="hidden" name="root" value="' . h($root) . '">',
             '<input type="hidden" name="parent" value="' . h($parent) . '">'];
    echo ui_form_open('/cat/new');
    foreach ($html as $x) echo $x;
    echo '<p class="gh-hint">' . h(t('official_root')) . ' / ' . h(t('user_root')) . '</p>';
    echo ui_honeypot() . '<button class="gh-btn wide">' . h(t('save')) . '</button></form>';
    /* 列出已有子类目，可继续往下建 */
    foreach (cat_children($parent, $root) as $id => $c) {
        echo '<div class="gh-row"><a href="/?cat=' . rawurlencode($id) . '">' . h($c['name']) . '</a>' .
             '<a class="gh-mini" href="/cat/new?root=' . rawurlencode($root) . '&parent=' .
             rawurlencode($id) . '">' . h(t('add_cat')) . '</a></div>';
    }
    echo '</div>';
    ui_foot(); exit;
}

/* ---------- 讨论 ---------- */
if ($uri === '/t/new') {
    need_login();
    if (!can_interact()) { ui_head(t('readonly')); ui_msg(t('readonly')); ui_foot(); exit; }
    ui_head(t('new_thread'));
    $html = ['<label>' . h(t('board')) . '<select name="board">'];
    foreach (boards() as $id => $b) {
        $html[] = '<option value="' . h($id) . '">' . h($L === 'en' ? ($b['en'] ?? $b['name']) : $b['name']) . '</option>';
    }
    $html[] = '</select></label>';
    $html[] = '<label>' . h(t('tags')) . '<input name="tags" maxlength="200" placeholder="linux, nginx"></label>';
    editor('/t/new', t('new_thread'), '', ['html'=>$html]);
    ui_foot(); exit;
}
if (preg_match('#^/t/(t_[a-f0-9]+)/edit$#', $uri, $m)) {
    need_login();
    $x = th_get($m[1]);
    if (!$x || (($x['by'] ?? '') !== $ME && !is_admin())) { page_404(); exit; }
    ui_head(t('edit'));
    editor('/t/' . $x['id'] . '/edit', t('edit'), (string)$x['body'],
           ['title'=>$x['title'],
            'html'=>['<label>' . h(t('tags')) . '<input name="tags" maxlength="200" value="' .
                     h(implode(', ', $x['tags'] ?? [])) . '"></label>',
                     '<p class="gh-hint">' . h(t('board')) . ': ' .
                     h(board_name((string)$x['board'])) . '</p>']]);
    ui_foot(); exit;
}
if (preg_match('#^/t/(t_[a-f0-9]+)$#', $uri, $m)) {
    $x = th_get($m[1]);
    if (!$x) { page_404(); exit; }
    if ($x['deleted'] ?? false) {
        if ($ME !== ($x['by'] ?? '') && !is_admin()) { page_deleted(); exit; }
    }
    view_once($x['id'], 'thread');
    ui_head($x['title']);
    echo '<article class="gh-article"><h1>' . h($x['title']) . '</h1>';
    echo '<div class="gh-meta">' . ui_user((string)$x['by'], 24) . ' · ' .
         h(gmdate('Y-m-d H:i', (int)$x['at'])) . ' · ' . h(board_name((string)$x['board'])) .
         ' · ' . h(t('views')) . ' ' . (int)($x['views'] ?? 0);
    if (($x['state'] ?? 'open') !== 'open')
        echo ' <span class="gh-badge grey">' . h(t($x['state'] === 'solved' ? 'solved' : 'closed')) . '</span>';
    if ($x['pinned'] ?? false) echo ' <span class="gh-badge">' . h(t('pin')) . '</span>';
    if ($x['deleted'] ?? false) echo ' <span class="gh-badge grey">' . h(t('soft_deleted')) . '</span>';
    foreach ($x['tags'] ?? [] as $tg) echo ' <span class="gh-tag">' . h($tg) . '</span>';
    echo '</div>';
    echo md_render((string)$x['body']);
    echo '</article>';
    interact_bar($x['id'], $x, '/t/' . $x['id']);
    if ($ME === ($x['by'] ?? '') || is_admin()) {
        echo '<p class="gh-hint"><a href="/t/' . h($x['id']) . '/edit">' . h(t('edit')) . '</a></p>';
        echo ui_form_open('/act/state') . ui_hidden('obj', $x['id']) .
             '<select name="val"><option value="open">open</option>' .
             '<option value="solved">' . h(t('solved')) . '</option>' .
             '<option value="closed">' . h(t('closed')) . '</option></select>' .
             ui_honeypot() . '<button class="gh-btn ghost">' . h(t('save')) . '</button></form>';
    }
    reply_block($x['id'], $x);
    ui_foot(); exit;
}

/* ---------- 每周推荐 ---------- */
if ($uri === '/weekly') {
    ui_head(t('weekly'), 'weekly');
    echo '<h1>' . h(t('weekly')) . '</h1><p class="gh-hint">' . h(t('weekly_note')) . '</p>';
    $scores = weekly_scores();
    echo '<div class="gh-two">';
    foreach (['article'=>t('articles'), 'thread'=>t('discuss')] as $k => $label) {
        echo '<section><h2>' . h($label) . ' Top10</h2><ol class="gh-rank big">';
        $cards = weekly_cards($scores, $k, 10);
        if (!$cards) echo '<p class="gh-hint">' . h(t('empty')) . '</p>';
        foreach ($cards as $i => $c) {
            echo '<li><span class="gh-rank-n">' . ($i + 1) . '</span>' .
                 '<a href="' . h($c['link']) . '">' . h($c['title']) . '</a>' .
                 '<span class="gh-hint">' . h($c['by']) . '</span>' .
                 ($c['badge'] ? '<span class="gh-badge">' . h($c['badge']) . '</span>' : '') .
                 '<b>' . (int)$c['score'] . '</b></li>';
        }
        echo '</ol></section>';
    }
    echo '</div>';
    ui_foot(); exit;
}

/* ---------- 搜索 ---------- */
if ($uri === '/search') {
    $q = trim((string)($_GET['q'] ?? ''));
    ui_head(t('search'));
    echo '<h1>' . h(t('search')) . '</h1>';
    echo '<form class="gh-search big" action="/search" method="get">' .
         '<input name="q" value="' . h($q) . '" placeholder="' . h(t('search_ph')) . '">' .
         '<button class="gh-btn">' . h(t('search')) . '</button></form>';
    if ($q !== '') {
        $res = search_all($q);
        echo '<p class="gh-hint">' . count($res) . ' ' . h(t('all')) . '</p>';
        foreach (array_slice($res, 0, 60) as $r) {
            ui_card(['title'=>$r['title'], 'link'=>$r['link'], 'by'=>$r['by'],
                     'at'=>gmdate('Y-m-d H:i', $r['at']), 'excerpt'=>$r['excerpt'],
                     'star'=>0,'like'=>0,'views'=>0,'replies'=>0]);
        }
    }
    ui_foot(); exit;
}

/* ---------- 通知 ---------- */
if ($uri === '/notices') {
    need_login();
    ui_head(t('notices'));
    echo '<h1>' . h(t('notices')) . '</h1>';
    $n = D($NOTICES_F); $mine = [];
    foreach ($n as $k => $v) if (($v['to'] ?? '') === $ME) $mine[$k] = $v;
    uasort($mine, fn($a,$b) => (int)($b['at']??0) <=> (int)($a['at']??0));
    if (!$mine) echo '<p class="gh-hint">' . h(t('notice_none')) . '</p>';
    foreach (array_slice($mine, 0, 100, true) as $k => $v) {
        echo '<article class="gh-card' . (($v['read']??0) ? ' dim' : '') . '">' .
             '<a href="' . h((string)($v['link'] ?? '/')) . '">' . h((string)$v['text']) . '</a>' .
             '<div class="gh-meta">' . h(gmdate('Y-m-d H:i', (int)$v['at'])) . '</div></article>';
    }
    echo ui_form_open('/notices/read') . ui_honeypot() .
         '<button class="gh-btn ghost">' . h(t('mark_read')) . '</button></form>';
    ui_foot(); exit;
}

/* ---------- 超管隐藏后台：非超管 404，连存在都不暴露 ---------- */
if ($uri === sys_path()) {
    if (!is_admin()) { page_404(); exit; }
    ui_head(t('sys_title'));
    echo '<h1>' . h(t('sys_title')) . '</h1>';
    echo '<div class="gh-two">';
    echo '<section><h2>' . h(t('reg_limit')) . '</h2>' .
         ui_form_open(sys_path()) . ui_hidden('do','limit') .
         '<input name="val" type="number" min="0" max="100" value="' .
         h(meta_get('reg_limit', (string)$CFG['reg_per_ip_per_hour'])) . '"> ' .
         ui_honeypot() . '<button class="gh-btn">' . h(t('save')) . '</button></form>';
    echo '<h2>' . h(t('reg_switch')) . '</h2>' .
         ui_form_open(sys_path()) . ui_hidden('do','reg_switch') .
         '<select name="val"><option value="1">on</option><option value="0">off</option></select> ' .
         ui_honeypot() . '<button class="gh-btn">' . h(t('save')) . '</button></form>';
    echo '<h2>' . h(t('badge_text')) . '</h2>' .
         ui_form_open(sys_path()) . ui_hidden('do','badge') .
         '<input name="val" maxlength="40" value="' . h(meta_get('badge_text', t('official'))) . '"> ' .
         ui_honeypot() . '<button class="gh-btn">' . h(t('save')) . '</button></form>';
    echo '<h2>' . h(t('admin')) . '</h2>' .
         ui_form_open(sys_path()) . ui_hidden('do','sys_path') .
         '<input name="val" maxlength="40" value="' . h(sys_path()) . '"> ' .
         ui_honeypot() . '<button class="gh-btn">' . h(t('save')) . '</button></form>';
    echo '</section>';
    echo '<section><h2>' . h(t('boards_manage')) . '</h2>';
    foreach (boards(true) as $id => $b) {
        echo '<div class="gh-row">' . h($b['name']) .
             (($b['deleted']??0) ? ' <span class="gh-badge grey">' . h(t('deleted')) . '</span>' : '') .
             ui_form_open(sys_path()) . ui_hidden('do','board_del') . ui_hidden('id',$id) .
             ui_honeypot() . '<button class="gh-mini">' . h(t('delete')) . '</button></form></div>';
    }
    echo ui_form_open(sys_path()) . ui_hidden('do','boards') .
         '<input name="name" placeholder="' . h(t('board')) . '"> ' .
         ui_honeypot() . '<button class="gh-btn">' . h(t('save')) . '</button></form>';
    echo '<h2>' . h(t('ban')) . '</h2>';
    echo ui_form_open(sys_path()) . ui_hidden('do','ban') .
         '<input name="who" placeholder="' . h(t('name')) . '"> ' .
         ui_honeypot() . '<button class="gh-btn">' . h(t('ban')) . '</button></form>';
    echo ui_form_open(sys_path()) . ui_hidden('do','unban') .
         '<input name="who" placeholder="' . h(t('name')) . '"> ' .
         ui_honeypot() . '<button class="gh-btn ghost">' . h(t('unban')) . '</button></form>';
    echo '</section></div>';

    echo '<h2>' . h(t('report')) . '</h2>';
    foreach (D($REPORTS_F) as $key => $e) {
        if (($e['state'] ?? '') !== 'open') continue;
        echo '<article class="gh-card"><a href="' . h(obj_link((string)$e['obj'])) . '">' .
             h((string)$e['obj']) . '</a> <span class="gh-badge grey">' . h((string)$e['cat']) . '</span>' .
             '<div class="gh-meta">' . count($e['by'] ?? []) . ' 人 · ' .
             h(gmdate('Y-m-d H:i', (int)$e['at'])) . '</div>';
        foreach (array_slice($e['reasons'] ?? [], 0, 8) as $r)
            echo '<p class="gh-hint">' . h((string)$r['by']) . ': ' . h((string)$r['text']) . '</p>';
        echo ui_form_open(sys_path()) . ui_hidden('do','report') . ui_hidden('key',$key) .
             '<select name="val"><option value="deleted">' . h(t('delete')) . '</option>' .
             '<option value="warn">warn</option><option value="ignored">ignore</option></select> ' .
             ui_honeypot() . '<button class="gh-btn ghost">' . h(t('report_done')) . '</button></form></article>';
    }
    echo '<h2>' . h(t('audit_log')) . '</h2>';
    $au = D($AUDIT_F);
    uasort($au, fn($a,$b) => (int)($b['at']??0) <=> (int)($a['at']??0));
    foreach (array_slice($au, 0, 80, true) as $a) {
        echo '<div class="gh-row gh-hint">' . h(gmdate('Y-m-d H:i', (int)$a['at'])) . ' · ' .
             h((string)$a['by']) . ' · ' . h((string)$a['act']) . ' · ' .
             h((string)$a['target']) . ' ' . h((string)$a['extra']) . '</div>';
    }
    echo '<h2>' . h(t('pin')) . ' / ' . h(t('featured')) . ' / ' . h(t('delete')) . '</h2>';
    echo ui_form_open('/act/pin') . '<input name="obj" placeholder="a_xxx / t_xxx" required> ' .
         '<select name="val"><option value="1">on</option><option value="0">off</option></select> ' .
         ui_honeypot() . '<button class="gh-btn">' . h(t('pin')) . '</button></form>';
    echo ui_form_open('/act/featured') . '<input name="obj" placeholder="a_xxx / t_xxx" required> ' .
         '<select name="val"><option value="1">on</option><option value="0">off</option></select> ' .
         ui_honeypot() . '<button class="gh-btn ghost">' . h(t('featured')) . '</button></form>';
    echo ui_form_open('/act/soft') . '<input name="obj" placeholder="a_xxx / t_xxx" required> ' .
         '<select name="val"><option value="1">' . h(t('delete')) . '</option><option value="0">' .
         h(t('cancel')) . '</option></select> ' . ui_honeypot() .
         '<button class="gh-btn ghost">' . h(t('delete')) . '</button></form>';
    echo '<h2>' . h(t('profile')) . '</h2>';
    echo ui_form_open(sys_path()) . ui_hidden('do','profile') .
         '<input name="who" placeholder="' . h(t('name')) . '"> ' .
         '<input name="bio" placeholder="' . h(t('bio')) . '"> ' . ui_honeypot() .
         '<button class="gh-btn ghost">' . h(t('save')) . '</button></form>';
    echo '<h2>' . h(t('category')) . '</h2>';
    echo '<p class="gh-hint"><a href="/cat/new?root=official">' . h(t('official_root')) . ' · ' .
         h(t('new_cat')) . '</a></p>';
    echo '<h2>' . h(t('export')) . '</h2>';
    $export = $_GET['export'] ?? '';
    $dfs = glob($C_DATA . '/*.d') ?: [];
    foreach ($dfs as $f) {
        $n = basename($f);
        echo '<a class="gh-mini" href="' . h(sys_path()) . '?export=' . rawurlencode($n) .
             '">' . h($n) . ' (' . (int)filesize($f) . ' B)</a> ';
    }
    if ($export !== '' && preg_match('/^[a-z0-9_]+\.d$/', (string)$export)) {
        $f = $C_DATA . '/' . $export;
        if (is_file($f)) {
            echo '<pre class="md-pre"><code>' . h(base64_encode((string)file_get_contents($f))) .
                 '</code></pre>';
        }
    }
    echo '<p class="gh-hint">/var/www/community-data/*.d · base64 原文</p>';
    ui_foot(); exit;
}

page_404();
