<?php
declare(strict_types=1);
/* community/pages.php —— 各页面渲染。 */

function page_404(): void { http_response_code(404); ui_head('404'); ui_msg(t('not_found')); ui_foot(); }
function page_deleted(): void { http_response_code(404); ui_head(t('deleted')); ui_msg(t('deleted')); ui_foot(); }

function article_card(array $a): array {
    return ['title'=>(string)$a['title'], 'link'=>'/a/'.$a['id'], 'by'=>(string)$a['by'],
            'at'=>gmdate('Y-m-d H:i', (int)$a['at']), 'excerpt'=>md_excerpt(art_read($a)),
            'star'=>(int)($a['star']??0), 'like'=>(int)($a['like']??0),
            'views'=>(int)($a['views']??0), 'replies'=>(int)($a['replies']??0),
            'badge'=>($a['badge']??0) ? meta_get('badge_text', t('official')) : '',
            'pinned'=>$a['pinned']??0, 'featured'=>$a['featured']??0,
            'deleted'=>$a['deleted']??0];
}
function thread_card(array $x): array {
    return ['title'=>(string)$x['title'], 'link'=>'/t/'.$x['id'], 'by'=>(string)$x['by'],
            'at'=>gmdate('Y-m-d H:i', (int)$x['at']), 'excerpt'=>md_excerpt((string)$x['body']),
            'star'=>(int)($x['star']??0), 'like'=>(int)($x['like']??0),
            'views'=>(int)($x['views']??0), 'replies'=>(int)($x['replies']??0),
            'board'=>board_name((string)$x['board']), 'tags'=>$x['tags']??[],
            'state'=>($x['state']??'open') !== 'open' ? t($x['state'] === 'solved' ? 'solved' : 'closed') : '',
            'pinned'=>$x['pinned']??0, 'featured'=>$x['featured']??0,
            'deleted'=>$x['deleted']??0];
}

function sort_items(array $items, string $sort): array {
    if ($sort === 'hot') {
        usort($items, fn($a,$b) =>
            ((int)$b['star']*3 + (int)$b['like']*2 + (int)$b['views'])
            <=> ((int)$a['star']*3 + (int)$a['like']*2 + (int)$a['views']));
    } else {
        usort($items, fn($a,$b) => strcmp((string)$b['at'], (string)$a['at']));
    }
    usort($items, fn($a,$b) => (((int)($b['pinned']??0)) <=> ((int)($a['pinned']??0))) ?: 0);
    return $items;
}

function page_home(string $tab, string $sort, int $page, string $cat): void {
    global $CFG, $ME;
    init_store();
    ui_head(t('home'), $tab === 'feed' ? 'feed' : ($tab === 'discuss' ? 'discuss' : 'articles'));
    echo '<div class="gh-layout"><div class="gh-col-main">';
    ui_tabs(['articles'=>'/?tab=articles', 'discuss'=>'/?tab=discuss', 'feed'=>'/?tab=feed'],
            $tab === 'feed' ? 'feed' : ($tab === 'discuss' ? 'discuss' : 'articles'));
    echo '<div class="gh-bar">';
    echo '<div class="gh-actions">';
    if ($ME !== null && can_interact()) {
        echo '<a class="gh-btn" href="/a/new">' . h(t('new_article')) . '</a>';
        echo '<a class="gh-btn ghost" href="/t/new">' . h(t('new_thread')) . '</a>';
    } else {
        echo '<span class="gh-hint">' . h(t('anonymous_tip')) . '</span>';
    }
    echo '</div><div class="gh-sort">';
    $base = '/?tab=' . rawurlencode($tab);
    echo '<a class="gh-tab' . ($sort === 'latest' ? ' on' : '') . '" href="' . h($base . '&sort=latest') . '">' . h(t('latest')) . '</a>';
    echo '<a class="gh-tab' . ($sort === 'hot' ? ' on' : '') . '" href="' . h($base . '&sort=hot') . '">' . h(t('hot')) . '</a>';
    echo '</div></div>';

    $items = []; $total = 0;
    if ($tab === 'feed') {
        if ($ME === null) { echo '<div class="gh-empty">' . h(t('login_required')) . '</div>'; }
        else {
            foreach (feed_items(60) as $f) {
                $items[] = ['title'=>$f['title'], 'link'=>($f['kind']==='article'?'/a/':'/t/').$f['id'],
                            'by'=>$f['by'], 'at'=>gmdate('Y-m-d H:i',$f['at']),
                            'excerpt'=>'', 'star'=>0,'like'=>0,'views'=>0,'replies'=>0];
            }
            $total = count($items);
        }
    } elseif ($tab === 'discuss') {
        foreach (th_index() as $x) {
            if (($x['deleted'] ?? 0) && !(is_admin() || $x['by'] === $ME)) continue;
            if ($cat !== '' && ($x['board'] ?? '') !== $cat) continue;
            $items[] = thread_card($x);
        }
        $total = count($items); $items = sort_items($items, $sort);
    } else {
        foreach (art_index() as $a) {
            if (($a['deleted'] ?? 0) && !(is_admin() || $a['by'] === $ME)) continue;
            if ($cat !== '' && ($a['cat'] ?? '') !== $cat) continue;
            $items[] = article_card($a);
        }
        $total = count($items); $items = sort_items($items, $sort);
    }
    $items = array_slice($items, ($page - 1) * $CFG['page_size'], $CFG['page_size']);
    if (!$items) {
        echo '<div class="gh-empty"><b>' . h(t('empty')) . '</b>' .
             h(t('anonymous_tip'));
        if ($ME !== null && can_interact()) {
            echo '<br><a class="gh-btn ghost" href="' .
                 h($tab === 'discuss' ? '/t/new' : '/a/new') . '">' .
                 h($tab === 'discuss' ? t('new_thread') : t('new_article')) . '</a>';
        }
        echo '</div>';
    }
    foreach ($items as $o) ui_card($o);
    ui_pager($page, $total, $base . '&sort=' . rawurlencode($sort));
    echo '</div><aside class="gh-col-side">';
    $scores = weekly_scores();
    foreach (['article'=>'articles', 'thread'=>'discuss'] as $k => $label) {
        $cards = weekly_cards($scores, $k, 3);
        echo '<section class="gh-side weekly"><h3>' . h(t('last_week')) . ' · ' .
             h(t($label)) . '</h3>';
        if (!$cards) echo '<p class="gh-hint">' . h(t('weekly_note')) . '</p>';
        else { echo '<ol class="gh-rank">'; $i = 1;
            foreach ($cards as $c) {
                echo '<li><span class="gh-rank-n">' . $i . '</span>' .
                     '<a href="' . h($c['link']) . '">' . h($c['title']) . '</a>' .
                     '<span><b>' . (int)$c['score'] . '</b></span></li>'; $i++;
            }
            echo '</ol>';
        }
        echo '<a class="gh-mini" href="/weekly">' . h(t('all_time')) . '</a></section>';
    }
    echo '<section class="gh-side official"><h3>' . h(t('official')) . '</h3>';
    echo '<p class="gh-hint">' . h(meta_get('badge_text', t('official'))) . '</p></section>';
    echo '</aside></div>';
    ui_foot();
}

function page_login(): void {
    global $ME;
    if ($ME !== null) redirect('/');
    ui_head(t('login'));
    echo '<div class="gh-narrow"><h1>' . h(t('login')) . '</h1>';
    if (isset($_GET['ok'])) ui_msg(t('register_ok'), 'ok');
    echo ui_form_open('/login');
    echo '<label>' . h(t('name')) . '<input name="name" required autocomplete="username"></label>';
    echo '<label>' . h(t('pass')) . '<input name="pass" type="password" required autocomplete="current-password"></label>';
    echo ui_honeypot();
    echo '<button class="gh-btn wide">' . h(t('login_btn')) . '</button></form>';
    echo '<p class="gh-hint"><a href="/register">' . h(t('to_reg')) . '</a></p></div>';
    ui_foot();
}
function page_register(): void {
    global $ME;
    if ($ME !== null) redirect('/');
    ui_head(t('reg'));
    echo '<div class="gh-narrow"><h1>' . h(t('reg')) . '</h1>';
    echo ui_form_open('/register');
    echo '<label>' . h(t('name')) . '<input name="name" required pattern="[a-z0-9_-]+" maxlength="32"></label>';
    echo '<p class="gh-hint">a-z 0-9 - _</p>';
    echo '<label>' . h(t('pass')) . '<input name="pass" type="password" required minlength="6" autocomplete="new-password"></label>';
    echo ui_honeypot();
    echo '<button class="gh-btn wide">' . h(t('reg_btn')) . '</button></form>';
    echo '<p class="gh-hint"><a href="/login">' . h(t('to_login')) . '</a></p></div>';
    ui_foot();
}

function page_profile(string $name): void {
    global $ME, $USERS_F, $ADMINS_F;
    $u = D($USERS_F);
    /* /u/旧名 301 到新名，保留 45 天 */
    if (!isset($u[$name])) {
        foreach ($u as $cur => $v) {
            foreach ($v['alias'] ?? [] as $al) {
                if (($al['name'] ?? '') === $name && (int)($al['until'] ?? 0) > time()) {
                    redirect('/u/' . rawurlencode($cur));
                }
            }
        }
        page_404(); return;
    }
    $rec = $u[$name];
    $isAdm = is_admin($name);
    ui_head($name, '');
    $fo = D($GLOBALS['FOLLOWS_F']); $fr = D($GLOBALS['FRIENDS_F']);
    $followers = 0; $following = 0; $friends = 0;
    foreach ($fo as $k => $v) { [$a,$b] = explode('|',$k,2);
        if ($b === $name) $followers++; if ($a === $name) $following++; }
    foreach ($fr as $k => $v) if (str_starts_with($k,'f|')) { [$a,$b] = explode('|',substr($k,2),2);
        if ($a === $name || $b === $name) $friends++; }

    echo '<div class="gh-hero' . ($isAdm ? ' admin' : '') . '">' .
         '<div class="gh-hero-top"></div><div class="gh-hero-in">' .
         ui_avatar($name, 64) . '<div class="gh-hero-txt"><h1>' . h($name);
    if ($isAdm) echo '<span class="gh-admin">ADMIN</span>';
    if ($rec['banned'] ?? false) echo '<span class="gh-badge red">' . h(t('banned')) . '</span>';
    echo '</h1>';
    echo '<p class="gh-hint">' . h((string)($rec['bio'] ?? '')) . '</p>';
    echo '<p class="gh-hint">' . h(t('joined')) . ' ' .
         h(gmdate('Y-m-d', (int)$rec['at'])) . '</p></div>';
    echo '<div class="gh-hero-actions">';
    if ($isAdm && $ME === $name) {
        echo '<a class="gh-btn gh-console-link" href="' . h(sys_path()) . '">' .
             h(t('sys_title')) . '</a>';
        echo '<a class="gh-btn ghost" href="/a/new?root=official">' .
             h(t('new_article')) . '</a>';
    }
    if ($ME !== null && $ME !== $name) {
        $fs = is_following($name) ? 'off' : 'on';
        echo '<form method="post" action="/act/follow">' . ui_hidden('tk', form_token()) .
             ui_hidden('to', $name) . ui_honeypot() .
             '<button class="gh-btn ghost">' . h($fs === 'on' ? t('follow') : t('cancel')) . '</button></form>';
        $st = friend_state($name);
        $fbtn = ['none'=>t('friend_req'), 'sent'=>t('friend_sent'),
                 'pending'=>t('friend_accept'), 'friend'=>t('friends')][$st];
        $fdo = $st === 'pending' ? 'accept' : ($st === 'friend' ? 'remove' : 'add');
        echo '<form method="post" action="/act/friend">' . ui_hidden('tk', form_token()) .
             ui_hidden('to', $name) . ui_hidden('do', $fdo) . ui_honeypot() .
             '<button class="gh-btn ghost">' . h($fbtn) . '</button></form>';
        if (is_mutual($ME, $name)) echo '<span class="gh-badge">' . h(t('mutual')) . '</span>';
    }
    echo '</div></div><div class="gh-stats-row">';
    if ($isAdm) {
        $reports = 0;
        foreach (D($GLOBALS['REPORTS_F']) as $e) if (($e['state'] ?? '') === 'open') $reports++;
        echo '<span>' . h(t('all')) . ' <b>' . count($u) . '</b></span>';
        echo '<span>' . h(t('articles')) . ' <b>' . count(art_index()) . '</b></span>';
        echo '<span>' . h(t('discuss')) . ' <b>' . count(th_index()) . '</b></span>';
        echo '<span>' . h(t('report')) . ' <b>' . $reports . '</b></span>';
    } else {
        echo '<span>' . h(t('followers')) . ' <b>' . $followers . '</b></span>' .
             '<span>' . h(t('following')) . ' <b>' . $following . '</b></span>' .
             '<span>' . h(t('friends')) . ' <b>' . $friends . '</b></span>';
    }
    echo '</div></div>';
    if ($isAdm && $ME === $name) {
        echo '<div class="adm-note">' . h(t('sys_title')) . ' · ' . h(sys_path()) .
             ' · ' . h(t('audit_log')) . '</div>';
    }
    echo '<div class="gh-two"><section><h2>' . h(t('my_articles')) . '</h2>';
    $n = 0;
    foreach (art_index() as $a) if ($a['by'] === $name && (!($a['deleted']??0) || $ME === $name || is_admin())) {
        ui_card(article_card($a)); $n++;
    }
    if (!$n) echo '<p class="gh-hint">' . h(t('empty')) . '</p>';
    echo '</section><section><h2>' . h(t('my_threads')) . '</h2>';
    $n = 0;
    foreach (th_index() as $x) if ($x['by'] === $name && (!($x['deleted']??0) || $ME === $name || is_admin())) {
        ui_card(thread_card($x)); $n++;
    }
    if (!$n) echo '<p class="gh-hint">' . h(t('empty')) . '</p>';
    echo '</section></div>';
    echo '<section><h2>' . h(t('my_star')) . '</h2>';
    $st = D($GLOBALS['STARS_F']); $n = 0;
    foreach ($st as $k => $v) if (str_starts_with($k, $name . '|')) {
        $obj = substr($k, strlen($name) + 1); $rec2 = obj_rec($obj);
        if ($rec2 && !($rec2['deleted']??0)) {
            ui_card(['title'=>(string)($rec2['title'] ?? ('#' . ($rec2['n'] ?? ''))),
                     'link'=>obj_link($obj), 'by'=>(string)($rec2['by']??''),
                     'at'=>gmdate('Y-m-d H:i',(int)($rec2['at']??0)),
                     'excerpt'=>'', 'star'=>(int)($rec2['star']??0),
                     'like'=>(int)($rec2['like']??0), 'views'=>0, 'replies'=>0]); $n++;
        }
    }
    if (!$n) echo '<p class="gh-hint">' . h(t('empty')) . '</p>';
    echo '</section><section><h2>' . h(t('recent_likes')) . '</h2>';
    $liked = [];
    foreach (art_index() as $id => $a) if ($a['by'] === $name && !($a['deleted']??0))
        $liked[] = ['c'=>article_card($a), 'n'=>(int)($a['like']??0)];
    foreach (th_index() as $id => $x) if ($x['by'] === $name && !($x['deleted']??0))
        $liked[] = ['c'=>thread_card($x), 'n'=>(int)($x['like']??0)];
    usort($liked, fn($a,$b) => $b['n'] <=> $a['n']);
    foreach (array_slice($liked, 0, 5) as $l) ui_card($l['c']);
    if (!$liked) echo '<p class="gh-hint">' . h(t('empty')) . '</p>';
    echo '</section>';
    if ($ME === $name) {
        echo '<section class="gh-settings"><h2>' . h(t('settings')) . '</h2>';
        echo ui_form_open('/u/edit') . '<label>' . h(t('bio')) .
             '<textarea name="bio" maxlength="500">' . h((string)($rec['bio']??'')) . '</textarea></label>' .
             ui_honeypot() . '<button class="gh-btn">' . h(t('save')) . '</button></form>';
        echo ui_form_open('/u/rename') . '<label>' . h(t('rename')) .
             '<input name="new" required pattern="[a-z0-9_-]+"></label>' .
             '<p class="gh-hint">' . h(t('rename_once')) . ' · ' . h(t('old_name_keep')) . '</p>' .
             ui_honeypot() . '<button class="gh-btn ghost">' . h(t('rename')) . '</button></form>';
        echo '</section>';
    }
    ui_foot();
}

function interact_bar(string $obj, array $rec, string $back): void {
    global $ME;
    echo '<div class="gh-interact">';
    foreach (['star','like'] as $k) {
        $on = interacted($obj, $k);
        echo '<form method="post" action="/act/' . $k . '">' . ui_hidden('tk', form_token()) .
             ui_hidden('obj', $obj) . ui_hidden('back', $back) . ui_honeypot() .
             '<button class="gh-btn ghost' . ($on ? ' on' : '') . '">' .
             h(t($k)) . ' ' . (int)($rec[$k] ?? 0) . '</button></form>';
    }
    echo '<form method="post" action="/act/report">' . ui_hidden('tk', form_token()) .
         ui_hidden('obj', $obj) . ui_hidden('back', $back) .
         '<select name="cat"><option>spam</option><option>abuse</option><option>other</option></select>' .
         '<input name="reason" placeholder="' . h(t('report')) . '">' . ui_honeypot() .
         '<button class="gh-btn ghost">' . h(t('report')) . '</button></form>';
    echo '</div>';
}

function reply_block(string $obj, array $rec): void {
    global $ME;
    $reps = rep_of($obj);
    echo '<section class="gh-replies"><h2>' . h(t('replies')) . ' ' . count($reps) . '</h2>';
    $i = 0;
    foreach ($reps as $key => $r) {
        $i++;
        echo '<article class="gh-reply" id="r' . (int)$r['n'] . '"><div class="gh-reply-head">' .
             '<span class="gh-floor">#' . (int)$r['n'] . '</span> ' . ui_user((string)$r['by'], 20) .
             ' · ' . h(gmdate('Y-m-d H:i', (int)$r['at'])) . '</div>';
        if (($r['quote'] ?? '') !== '') {
            echo '<blockquote class="md-quote">' . h((string)$r['quote']) . '</blockquote>';
        }
        if ($r['deleted'] ?? false) echo '<p class="gh-hint">' . h(t('deleted')) . '</p>';
        else echo md_render((string)$r['body']);
        echo '<div class="gh-reply-act">';
        if (can_interact()) {
            $q = (string)$r['by'] . ' #' . (int)$r['n'] . ': ' . mb_substr((string)$r['body'], 0, 200);
            echo '<a class="gh-mini" href="' . h(obj_link($obj)) . '?quote=' .
                 rawurlencode($q) . '#reply">' . h(t('quote')) . '</a>';
        }
        interact_bar($key, $r, obj_link($obj) . '#r' . (int)$r['n']);
        echo '</div></article>';
    }
    if (can_interact() && ($rec['state'] ?? 'open') === 'open') {
        $q = (string)($_GET['quote'] ?? '');
        echo '<div class="gh-reply-form" id="reply">' . ui_form_open('/act/reply') .
             ui_hidden('obj', $obj) .
             ($q !== '' ? '<blockquote class="md-quote">' . h($q) . '</blockquote>' : '') .
             '<textarea name="body" required placeholder="' . h(t('reply')) . '"></textarea>' .
             ui_hidden('quote', $q) . ui_honeypot() .
             '<button class="gh-btn">' . h(t('reply')) . '</button></form></div>';
    } elseif ($ME === null) {
        echo '<p class="gh-hint">' . h(t('anonymous_tip')) . '</p>';
    } else {
        echo '<p class="gh-hint">' . h(t('closed')) . '</p>';
    }
    echo '</section>';
}

function editor(string $action, string $title, string $body, array $extra): void {
    echo '<div class="gh-editor"><h1>' . h($title) . '</h1>';
    echo '<div class="gh-editor-bar"><span>Markdown</span><span>**粗体** `代码`</span>' .
         '<span>``` 代码块</span><span>&gt; 引用</span><span>@用户名</span>' .
         '<span>' . h(t('big_note')) . '</span></div>';
    echo ui_form_open($action);
    echo '<label>' . h(t('title')) . '<input name="title" required maxlength="200" value="' .
         h((string)($extra['title'] ?? '')) . '"></label>';
    foreach (($extra['hidden'] ?? []) as $k => $v) echo ui_hidden($k, $v);
    foreach (($extra['html'] ?? []) as $blk) echo $blk;
    echo '<label>' . h(t('body')) . '<textarea name="body" class="gh-md" required>' .
         h($body) . '</textarea></label>';
    echo '<p class="gh-hint">' . h(t('big_note')) . '</p>';
    echo ui_honeypot();
    echo '<button class="gh-btn wide">' . h(t('publish')) . '</button></form></div>';
}
