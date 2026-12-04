<?php
declare(strict_types=1);
/* OpenClaw 兼容界面桥：旧 WebView 跑不了官方 ESM UI，走极简 ES5 页 */
if (preg_match('#^/oc/(history|chat|clear)(?:[?#]|$)#', $_SERVER['REQUEST_URI'] ?? '', $__ocm)) {
    $_GET['act'] = $__ocm[1];
    require __DIR__ . '/oc-bridge.php';
    exit;
}

/* 前端控制器：所有非静态请求由 nginx try_files 转到这里。 */
require __DIR__ . '/community/lib.php';
require __DIR__ . '/community/ui.php';
require __DIR__ . '/community/md.php';
require __DIR__ . '/community/store.php';
require __DIR__ . '/community/actions.php';
require __DIR__ . '/community/pages.php';
require __DIR__ . '/community/api.php';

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

/* ---------- JSON API（给纯静态官方文档页用，先于表单校验） ---------- */
if ($uri === '/api/whoami') { api_whoami(); }
if ($uri === '/api/fav')    { api_fav(); }

/* ---------- 全部 POST ---------- */
handle_post();

/* ---------- GET ---------- */
if ($uri === '/' && count($_GET) === 0) { redirect('/docs/'); }
if ($uri === '/') {
    $tab   = (string)($_GET['tab'] ?? 'github');
    if (!in_array($tab, ['github','official','members','discuss','feed'], true)) $tab = 'github';
    $sort  = (string)($_GET['sort'] ?? 'latest');
    if (!in_array($sort, ['latest','hot'], true)) $sort = 'latest';
    $page  = max(1, (int)($_GET['page'] ?? 1));
    $cat   = (string)($_GET['cat'] ?? '');
    page_home($tab, $sort, $page, $cat);
    exit;
}
/* ---------- 独立页面：社区文章 / 讨论（官方文档只在 /docs/） ---------- */
if ($uri === '/articles') {
    $sort = (string)($_GET['sort'] ?? 'latest');
    if (!in_array($sort, ['latest','hot'], true)) $sort = 'latest';
    page_articles($sort, max(1, (int)($_GET['page'] ?? 1))); exit;
}
if ($uri === '/discuss') {
    $sort = (string)($_GET['sort'] ?? 'latest');
    if (!in_array($sort, ['latest','hot'], true)) $sort = 'latest';
    page_discuss($sort, max(1, (int)($_GET['page'] ?? 1)), (string)($_GET['board'] ?? '')); exit;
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
    /* 发布 / 编辑时已把 Markdown 预渲染成 .html，这里直接输出生成好的页面正文 */
    echo art_html($a);
    echo '</article>';
    if (($a['root'] ?? '') === 'official') {
        /* 官方文档只读：只给收藏，不开放评论 / 点赞 / Star */
        $fav = D($GLOBALS['FAV_F']); $on = $ME !== null && isset($fav[$ME . '|' . $a['id']]);
        echo '<div class="doc-actions"><a class="gh-btn' . ($on ? ' ghost' : '') .
             '" href="/docs/">官方文档站</a>' .
             '<span class="gh-hint">只读参考 · 可收藏、可引用，不开放评论 / 点赞 / Star</span></div>';
    } else {
        interact_bar($a['id'], $a, '/a/' . $a['id']);
    }
    if ($ME === ($a['by'] ?? '') || is_admin()) {
        echo '<p class="gh-hint"><a href="/a/' . h($a['id']) . '/edit">' . h(t('edit')) . '</a> · ' .
             '<a href="/a/' . h($a['id']) . '/history">' . h(t('history')) . '</a></p>';
    }
    if (($a['root'] ?? '') !== 'official') reply_block($a['id'], $a);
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

/* ---------- 超管控制台：非超管 404，连存在都不暴露 ---------- */
if ($uri === sys_path()) {
    if (!is_admin()) { page_404(); exit; }
    adm_head(t('sys_title'));

    $uAll    = D($USERS_F);
    $artAll  = art_index();
    $thAll   = th_index();
    $repAll  = rep_all();
    $repOpen = 0;
    foreach (D($REPORTS_F) as $e) if (($e['state'] ?? '') === 'open') $repOpen++;
    $bannedN = 0;
    foreach ($uAll as $x) if ($x['banned'] ?? false) $bannedN++;
    $sessN   = count(D($SESSIONS_F));

    adm_shell_open('overview');
    adm_kpis([
        [t('all') . ' · ' . t('name'), count($uAll), ''],
        [t('articles') . ' / ' . t('discuss'), count($artAll) + count($thAll), ''],
        [t('replies'), count($repAll), ''],
        [t('report') . ' · open', $repOpen, $repOpen > 0 ? 'warn' : 'ok'],
    ]);
    echo '<div class="adm-note">' . h(t('hi')) . ' ' . h($ME) .
         ' · ' . h(t('sys_title')) . ' ' . h(sys_path()) .
         ' · ' . h(t('sessions')) . ' ' . $sessN . ' · ' . h(t('banned')) . ' ' . $bannedN .
         '</div>';

    /* 站点设置 */
    adm_panel('site', t('settings'), t('reg_limit') . ' / ' . t('reg_switch') . ' / ' .
              t('badge_text') . ' / ' . t('admin'));
    echo '<div class="adm-grid">';
    $siteForms = [
        ['limit',      t('reg_limit'),
         '<input name="val" type="number" min="0" max="100" value="' .
         h(meta_get('reg_limit', (string)$CFG['reg_per_ip_per_hour'])) . '">'],
        ['reg_switch', t('reg_switch'),
         '<select name="val"><option value="1">on</option><option value="0">off</option></select>'],
        ['badge',      t('badge_text'),
         '<input name="val" maxlength="40" value="' . h(meta_get('badge_text', t('official'))) . '">'],
        ['sys_path',   t('admin'),
         '<input name="val" maxlength="40" value="' . h(sys_path()) . '">'],
    ];
    foreach ($siteForms as $f) {
        echo '<div class="adm-form">' . ui_form_open(sys_path()) . ui_hidden('do', $f[0]) .
             '<label>' . h($f[1]) . '</label>' . $f[2] . ui_honeypot() .
             '<button class="gh-btn ghost">' . h(t('save')) . '</button></form></div>';
    }
    echo '</div><p class="gh-hint"><a href="/cat/new?root=official">' .
         h(t('official_root')) . ' · ' . h(t('new_cat')) . '</a> · ' .
         '<a href="/a/new?root=official">' . h(t('new_article')) . '</a></p>';
    adm_panel_end();

    /* 板块 */
    adm_panel('boards', t('boards_manage'));
    echo '<div class="adm-list">';
    foreach (boards(true) as $id => $b) {
        echo '<div class="adm-row"><span class="grow">' . h($b['name']) .
             (($b['deleted'] ?? 0) ? ' <span class="gh-badge grey">' . h(t('deleted')) . '</span>' : '') .
             '</span>' . ui_form_open(sys_path()) . ui_hidden('do','board_del') .
             ui_hidden('id',$id) . ui_honeypot() .
             '<button class="gh-mini">' . h(t('delete')) . '</button></form></div>';
    }
    echo '</div><div class="adm-form">' . ui_form_open(sys_path()) . ui_hidden('do','boards') .
         '<input name="name" placeholder="' . h(t('board')) . '"> ' . ui_honeypot() .
         '<button class="gh-btn">' . h(t('save')) . '</button></form></div>';
    adm_panel_end();

    /* 用户 */
    adm_panel('users', t('ban') . ' / ' . t('profile'));
    echo '<table class="adm-table"><thead><tr><th>' . h(t('name')) . '</th><th>role</th>' .
         '<th>' . h(t('joined')) . '</th><th>' . h(t('banned')) . '</th></tr></thead><tbody>';
    foreach ($uAll as $un => $ur) {
        echo '<tr><td><a href="/u/' . rawurlencode((string)$un) . '">' . h((string)$un) . '</a>' .
             (is_admin((string)$un) ? '<span class="gh-admin">ADMIN</span>' : '') . '</td>' .
             '<td>' . h((string)($ur['role'] ?? 'user')) . '</td>' .
             '<td>' . h(gmdate('Y-m-d', (int)($ur['at'] ?? 0))) . '</td>' .
             '<td>' . (($ur['banned'] ?? false) ? '<span class="gh-badge red">' .
             h(t('banned')) . '</span>' : '<span class="gh-badge green">ok</span>') . '</td></tr>';
    }
    echo '</tbody></table>';
    foreach (['ban' => t('ban'), 'unban' => t('unban')] as $do => $label) {
        echo '<div class="adm-form">' . ui_form_open(sys_path()) . ui_hidden('do', $do) .
             '<label>' . h($label) . '</label><input name="who" placeholder="' . h(t('name')) .
             '"> ' . ui_honeypot() .
             '<button class="gh-btn ' . ($do === 'ban' ? 'danger' : 'ghost') . '">' .
             h($label) . '</button></form></div>';
    }
    echo '<div class="adm-form">' . ui_form_open(sys_path()) . ui_hidden('do','profile') .
         '<label>' . h(t('profile')) . '</label><input name="who" placeholder="' . h(t('name')) .
         '"><input name="bio" placeholder="' . h(t('bio')) . '"> ' . ui_honeypot() .
         '<button class="gh-btn ghost">' . h(t('save')) . '</button></form></div>';
    adm_panel_end();

    /* 内容管理 */
    adm_panel('content', t('pin') . ' / ' . t('featured') . ' / ' . t('delete'));
    foreach ([['pin', t('pin'), '/act/pin'], ['featured', t('featured'), '/act/featured'],
             ['soft', t('delete'), '/act/soft']] as $x) {
        echo '<div class="adm-form">' . ui_form_open($x[2]) . '<label>' . h($x[1]) .
             '</label><input name="obj" placeholder="a_xxx / t_xxx" required> ' .
             '<select name="val"><option value="1">on</option><option value="0">off</option></select> ' .
             ui_hidden('back', sys_path()) . ui_honeypot() .
             '<button class="gh-btn ghost">' . h($x[1]) . '</button></form></div>';
    }
    adm_panel_end();

    /* 举报队列 */
    adm_panel('reports', t('report'), t('report_done'));
    $any = false;
    foreach (D($REPORTS_F) as $key => $e) {
        if (($e['state'] ?? '') !== 'open') continue;
        $any = true;
        echo '<div class="adm-list" style="margin-bottom:12px">';
        echo '<div class="adm-row"><span class="grow"><a href="' .
             h(obj_link((string)$e['obj'])) . '">' . h((string)$e['obj']) . '</a> ' .
             '<span class="gh-badge grey">' . h((string)$e['cat']) . '</span></span>' .
             '<span class="gh-hint">' . count($e['by'] ?? []) . ' · ' .
             h(gmdate('Y-m-d H:i', (int)$e['at'])) . '</span></div>';
        foreach (array_slice($e['reasons'] ?? [], 0, 6) as $r) {
            echo '<div class="adm-row gh-hint">' . h((string)$r['by']) . ': ' .
                 h((string)$r['text']) . '</div>';
        }
        echo '<div class="adm-row">' . ui_form_open(sys_path()) . ui_hidden('do','report') .
             ui_hidden('key', (string)$key) .
             '<select name="val"><option value="deleted">' . h(t('delete')) .
             '</option><option value="warn">warn</option><option value="ignored">ignore</option></select> ' .
             ui_honeypot() . '<button class="gh-btn ghost">' . h(t('report_done')) .
             '</button></form></div></div>';
    }
    if (!$any) echo '<p class="gh-hint">' . h(t('empty')) . '</p>';
    adm_panel_end();

    /* 审计 */
    adm_panel('audit', t('audit_log'));
    $au = D($AUDIT_F);
    uasort($au, fn($a,$b) => (int)($b['at'] ?? 0) <=> (int)($a['at'] ?? 0));
    echo '<table class="adm-table"><thead><tr><th>' . h(t('at')) . '</th><th>' .
         h(t('by')) . '</th><th>action</th><th>target</th></tr></thead><tbody>';
    foreach (array_slice($au, 0, 60, true) as $a) {
        echo '<tr><td>' . h(gmdate('Y-m-d H:i', (int)$a['at'])) . '</td><td>' .
             h((string)$a['by']) . '</td><td>' . h((string)$a['act']) . '</td><td>' .
             h((string)$a['target'] . ' ' . (string)$a['extra']) . '</td></tr>';
    }
    if (!$au) echo '<tr><td colspan="4">' . h(t('empty')) . '</td></tr>';
    echo '</tbody></table>';
    adm_panel_end();

    /* 导出 */
    adm_panel('export', t('export'));
    $export = (string)($_GET['export'] ?? '');
    echo '<div class="adm-export">';
    foreach (glob($C_DATA . '/*.d') ?: [] as $f) {
        $n = basename($f);
        echo '<a href="' . h(sys_path()) . '?export=' . rawurlencode($n) . '">' .
             h($n) . ' · ' . (int)filesize($f) . ' B</a>';
    }
    echo '</div>';
    if ($export !== '' && preg_match('/^[a-z0-9_]+\.d$/', $export)) {
        $f = $C_DATA . '/' . $export;
        if (is_file($f)) {
            echo '<pre class="md-pre"><code>' .
                 h(base64_encode((string)file_get_contents($f))) . '</code></pre>';
        }
    }
    echo '<p class="gh-hint">/var/www/community-data/*.d · base64 原文</p>';
    adm_panel_end();

    adm_shell_close();
    ui_foot(); exit;
}

page_404();
