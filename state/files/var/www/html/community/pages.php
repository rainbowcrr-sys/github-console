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


function page_github_home(): void {
    global $ME, $CATS_F;
    init_store();
    ui_head(t('home'), 'home');
    $arts = art_index(); $cats = D($CATS_F);
    $official = [];
    foreach ($arts as $a) {
        if (($a['deleted'] ?? 0) && !(is_admin() || ($a['by'] ?? '') === $ME)) continue;
        if (($a['root'] ?? '') !== 'official') continue;
        $official[] = $a;
    }
    usort($official, fn($a, $b) => ((int)($b['at'] ?? 0)) <=> ((int)($a['at'] ?? 0)));
    $official = array_slice($official, 0, 20);

    echo '<div class="gh-layout"><div class="gh-col-main">';
    echo '<div class="Box"><div class="Box-header"><h2>' . h(t('ref_official')) .
         '</h2><a class="Box-more" href="/?tab=official">' . h(t('all')) . '</a></div>';
    if (!$official) {
        echo '<div class="Box-empty">' . h(t('empty')) . '</div>';
    } else {
        echo '<ul class="Box-list">';
        foreach ($official as $a) {
            $path = cat_path_ids((string)($a['cat'] ?? ''));
            $cn = $path ? (string)($cats[end($path)]['name'] ?? '') : '';
            echo '<li class="Box-row"><a class="row-title" href="/a/' . h($a['id']) . '">' .
                 h((string)$a['title']) . '</a>';
            if ($a['badge'] ?? 0) echo '<span class="Label">OFFICIAL</span>';
            if ($cn !== '') echo '<span class="row-meta">' . h($cn) . '</span>';
            echo '<span class="row-meta">' . h(fmt_date($a['at'] ?? 0)) . '</span></li>';
        }
        echo '</ul>';
    }
    echo '</div></div><aside class="gh-col-side">';

    echo '<div class="Box"><div class="Box-header"><h2>' . h(t('ref_categories')) .
         '</h2></div><div class="Box-body">';
    foreach ($cats as $cid => $c) {
        if (($c['root'] ?? '') === 'official' && !($c['deleted'] ?? 0)
            && ($c['parent'] ?? '') === '')
            echo '<a href="/?tab=official&amp;cat=' . rawurlencode($cid) . '">' .
                 h((string)$c['name']) . '</a>';
    }
    echo '<a href="/?tab=official">' . h(t('all')) . '</a></div></div>';

    $scores = weekly_scores();
    foreach (['article'=>'articles', 'thread'=>'discuss'] as $k => $label) {
        $cards = weekly_cards($scores, $k, 3);
        echo '<div class="Box"><div class="Box-header"><h2>' . h(t('last_week')) .
             ' · ' . h(t($label)) . '</h2><a class="Box-more" href="/weekly">' .
             h(t('all')) . '</a></div><div class="Box-body">';
        if (!$cards) echo '<span class="row-meta">' . h(t('empty')) . '</span>';
        else {
            echo '<ol class="gh-rank">'; $i = 1;
            foreach ($cards as $c) {
                echo '<li><span class="gh-rank-n">' . $i . '</span>' .
                     '<a href="' . h($c['link']) . '">' . h($c['title']) . '</a>' .
                     '<span class="row-meta">' . (int)$c['score'] . '</span></li>';
                $i++;
            }
            echo '</ol>';
        }
        echo '</div></div>';
    }
    echo '</aside></div>';
    ui_foot();
}

function page_home(string $tab, string $sort, int $page, string $cat): void {
    global $CFG, $ME, $USERS_F, $CATS_F;
    init_store();
    if ($tab === 'github') { page_github_home(); return; }
    ui_head(t('home'), $tab === 'feed' ? 'feed' : ($tab === 'discuss' ? 'discuss' : 'articles'));

    $arts = art_index(); $ths = th_index(); $cats = D($CATS_F);
    /* 软删内容只对作者/超管自己可见 */
    $vis = [];
    foreach ($arts as $id => $a) {
        if (($a['deleted'] ?? 0) && !(is_admin() || ($a['by'] ?? '') === $ME)) continue;
        $vis[$id] = $a;
    }
    $official = array_filter($vis, fn($a) => ($a['root'] ?? '') === 'official');
    $members  = array_filter($vis, fn($a) => ($a['root'] ?? '') !== 'official');
    $liveCats = array_filter($cats, fn($c) => !($c['deleted'] ?? 0)
                             && ($c['root'] ?? '') === 'official');
    $topCats  = array_filter($liveCats, fn($c) => ($c['parent'] ?? '') === '');
    $subCats  = array_filter($liveCats, fn($c) => ($c['parent'] ?? '') !== '');

    /* 统计：条目 / 大类 / 子类 / 标签 / 总字数 / 最后更新 */
    $words = 0; $last = 0; $tagSet = [];
    foreach ($vis as $a) {
        $raw = art_read($a);
        $words += mb_strlen(preg_replace('/\s+/u', '', strip_tags($raw)));
        $last = max($last, (int)($a['at'] ?? 0));
        foreach (($a['tags'] ?? []) as $tg) $tagSet[(string)$tg] = true;
        foreach (cat_path_ids((string)($a['cat'] ?? '')) as $cid)
            $tagSet[(string)($cats[$cid]['name'] ?? '')] = true;
    }
    $tagSet = array_filter(array_keys($tagSet), fn($x) => $x !== '');

    /* ── 站头：标题 + 一句副标题 + 一行小统计（参考 OpenRef） ── */
    echo '<section class="ref-head"><h1>' . h(t('home')) . '</h1>' .
         '<div class="ref-stats">';
    foreach ([
        [count($vis), t('ref_items')], [count($topCats), t('ref_groups')],
        [count($subCats), t('ref_subgroups')], [count($tagSet), t('ref_tags')],
        [number_format($words), t('ref_words')],
    ] as $s) echo '<span><b>' . h((string)$s[0]) . '</b> ' . h($s[1]) . '</span>';
    echo '<span>' . h(t('ref_updated')) . ' <b>' .
         ($last > 0 ? h(fmt_date($last)) : '—') . '</b></span>';
    echo '</div></section>';

    echo '<div class="gh-layout ref-layout"><div class="gh-col-main ref-col-main">';

    /* ── Tab：默认官方文章；其余按需切换，首页不再摆发布大按钮 ── */
    $tabs = [
        'official' => ['/?tab=official', t('ref_official')],
        'members'  => ['/?tab=members',  t('ref_members')],
        'feed'     => ['/?tab=feed',     t('feed')],
        'discuss'  => ['/?tab=discuss',  t('discuss')],
    ];
    echo '<nav class="ref-tabs">';
    foreach ($tabs as $k => $x) {
        echo '<a class="ref-tab' . ($tab === $k ? ' on' : '') . '" href="' .
             h($x[0]) . '">' . h($x[1]) . '</a>';
    }
    if ($ME !== null && can_interact()) {
        echo '<a class="ref-contribute" href="/a/new">' . h(t('ref_contribute')) . '</a>';
    } else {
        echo '<a class="ref-contribute" href="/login">' . h(t('login')) . '</a>';
    }
    echo '</nav>';

    $base = '/?tab=' . rawurlencode($tab);
    $qs   = $base . '&sort=' . rawurlencode($sort);
    if ($cat !== '') $qs .= '&cat=' . rawurlencode($cat);

    if ($tab === 'feed' || $tab === 'discuss') {
        /* 讨论 / 动态：轻量列表，不占首页主视觉 */
        $items = []; $total = 0;
        if ($tab === 'feed') {
            if ($ME === null) echo '<div class="gh-empty">' . h(t('login_required')) . '</div>';
            else foreach (feed_items(60) as $f) {
                $items[] = ['title'=>$f['title'],
                            'link'=>($f['kind']==='article'?'/a/':'/t/').$f['id'],
                            'by'=>$f['by'], 'at'=>fmt_time($f['at']), 'excerpt'=>'',
                            'star'=>0,'like'=>0,'views'=>0,'replies'=>0];
                $total = count($items);
            }
        } else {
            foreach ($ths as $x) {
                if (($x['deleted'] ?? 0) && !(is_admin() || ($x['by'] ?? '') === $ME)) continue;
                if ($cat !== '' && ($x['board'] ?? '') !== $cat) continue;
                $items[] = thread_card($x);
            }
            $total = count($items); $items = sort_items($items, $sort);
        }
        echo '<div class="ref-section-head"><h2>' . h(t($tab)) . '</h2>' .
             '<span class="ref-count">' . (int)$total . ' ' . h(t('ref_items')) . '</span>' .
             ref_sort_links($qs, $sort) . '</div>';
        $items = array_slice($items, ($page - 1) * $CFG['page_size'], $CFG['page_size']);
        if (!$items) echo '<div class="gh-empty"><b>' . h(t('empty')) . '</b></div>';
        foreach ($items as $o) ui_card($o);
        ui_pager($page, $total, $qs);
    } else {
        /* ── 文章流：默认官方，切到 members 才看成员文章 ── */
        $pool = $tab === 'official' ? $official : $members;
        if ($cat !== '') $pool = array_filter($pool, function ($a) use ($cat) {
            return in_array($cat, cat_path_ids((string)($a['cat'] ?? '')), true);
        });
        $list = array_values($pool);
        usort($list, function ($a, $b) use ($sort) {
            if ($sort === 'hot') {
                return ((int)($b['star']??0)*3 + (int)($b['like']??0)*2 + (int)($b['views']??0))
                    <=> ((int)($a['star']??0)*3 + (int)($a['like']??0)*2 + (int)($a['views']??0));
            }
            return ((int)($b['at']??0)) <=> ((int)($a['at']??0));
        });
        $total = count($list);
        echo '<div class="ref-section-head"><h2>' . h(t('ref_latest')) . '</h2>' .
             '<span class="ref-count">' . h(sprintf(t('ref_total_fmt'), $total)) . '</span>' .
             ref_sort_links($qs, $sort) . '</div>';

        $slice = array_slice($list, ($page - 1) * $CFG['page_size'], $CFG['page_size']);
        if (!$slice) {
            echo '<div class="gh-empty"><b>' . h(t('empty')) . '</b></div>';
        }
        foreach ($slice as $a) ref_item($a, $cats);
        ui_pager($page, $total, $qs);

        /* ── 按类目分组索引（只在官方文章页出现） ── */
        if ($tab === 'official' && $topCats) {
            echo '<section class="ref-groups"><h2>' . h(t('ref_categories')) . '</h2>';
            foreach ($topCats as $cid => $c) {
                $kids = array_filter($liveCats, fn($x) => ($x['parent'] ?? '') === $cid);
                $in = array_filter($official, function ($a) use ($cid) {
                    return in_array($cid, cat_path_ids((string)($a['cat'] ?? '')), true);
                });
                if (!$in) continue;
                echo '<div class="ref-group"><h3>' . h((string)$c['name']) . '</h3>';
                if ($kids) {
                    echo '<p class="ref-group-sub">';
                    $nn = [];
                    foreach ($kids as $kid => $kc) $nn[] = h((string)$kc['name']);
                    echo implode(' · ', $nn) . '</p>';
                }
                echo '<ul class="ref-group-list">';
                foreach ($in as $a) {
                    echo '<li><a href="/a/' . h($a['id']) . '">' . h((string)$a['title']) . '</a>' .
                         '<span>' . h(fmt_date($a['at'] ?? 0)) . '</span></li>';
                }
                echo '</ul></div>';
            }
            echo '</section>';
        }
    }

    echo '</div><aside class="gh-col-side ref-side">';
    /* 官方公告位 */
    echo '<section class="gh-side official"><h3>' . h(t('official')) . '</h3></section>';
    /* 周榜双榜 Top3 */
    $scores = weekly_scores();
    foreach (['article'=>'articles', 'thread'=>'discuss'] as $k => $label) {
        $cards = weekly_cards($scores, $k, 3);
        echo '<section class="gh-side weekly"><h3>' . h(t('last_week')) . ' · ' .
             h(t($label)) . '<a class="side-more" href="/weekly">' . h(t('all_time')) . '</a></h3>';
        if (!$cards) echo '<span class="row-meta">' . h(t('empty')) . '</span>';
        else { echo '<ol class="gh-rank">'; $i = 1;
            foreach ($cards as $c) {
                echo '<li><span class="gh-rank-n">' . $i . '</span>' .
                     '<a href="' . h($c['link']) . '">' . h($c['title']) . '</a>' .
                     '<span><b>' . (int)$c['score'] . '</b></span></li>'; $i++;
            }
            echo '</ol>';
        }
        echo '</section>';
    }
    /* 快捷文字入口，不是大按钮 */
    echo '<section class="gh-side"><h3>' . h(t('quick')) . '</h3><div class="ref-links">';
    foreach ([['/weekly','weekly'],['/search','search'],
             ['/?tab=members','ref_members'],['/?tab=discuss','discuss']] as $q) {
        echo '<a href="' . h($q[0]) . '">' . h(t($q[1])) . '</a>';
    }
    echo '</div></section>';
    echo '</aside></div>';
    ui_foot();
}

/** 最新 / 最热 两个小文字切换 */
function ref_sort_links(string $qs, string $sort): string {
    $s = '<span class="ref-sort">';
    foreach (['latest'=>t('latest'), 'hot'=>t('hot')] as $k => $label) {
        $s .= '<a class="' . ($sort === $k ? 'on' : '') . '" href="' .
              h(preg_replace('/&sort=[a-z]+/', '&sort=' . $k, $qs)) . '">' .
              h($label) . '</a>';
    }
    return $s . '</span>';
}

/** OpenRef 式条目：类目路径 → 标题 + OFFICIAL → 摘要 → 日期与标签 */
function ref_item(array $a, array $cats): void {
    $path = cat_path_ids((string)($a['cat'] ?? ''));
    echo '<article class="ref-item"><div class="ref-item-cat">';
    echo '<a href="/?tab=' . h(($a['root'] ?? '') === 'official' ? 'official' : 'members') .
         '">' . h(($a['root'] ?? '') === 'official' ? t('official_root') : t('user_root')) . '</a>';
    foreach ($path as $cid) {
        echo '<span class="ref-sep">/</span><a href="/?cat=' . rawurlencode($cid) . '">' .
             h((string)($cats[$cid]['name'] ?? '?')) . '</a>';
    }
    echo '</div><h3><a href="/a/' . h($a['id']) . '">' . h((string)$a['title']) . '</a>';
    if ($a['badge'] ?? 0) echo ' <span class="ref-official">OFFICIAL</span>';
    echo '</h3>';
    $sum = md_excerpt(art_read($a), 190);
    if ($sum !== '') echo '<p class="ref-item-sum">' . h($sum) . '</p>';
    echo '<div class="ref-item-meta"><time>' . h(fmt_date($a['at'] ?? 0)) . '</time>';
    $tags = [];
    foreach ($path as $cid) $tags[] = (string)($cats[$cid]['name'] ?? '');
    foreach (($a['tags'] ?? []) as $tg) $tags[] = (string)$tg;
    foreach (array_slice(array_unique(array_filter($tags)), 0, 4) as $tg)
        echo '<span class="ref-tag">#' . h($tg) . '</span>';
    echo '</div></article>';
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
    global $ME, $USERS_F;
    $u = D($USERS_F);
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
    ui_head($name, '');
    $fo = D($GLOBALS['FOLLOWS_F']); $fr = D($GLOBALS['FRIENDS_F']);
    $followers = 0; $following = 0; $friends = 0;
    foreach ($fo as $k => $v) { [$x,$y] = explode('|',$k,2);
        if ($y === $name) $followers++; if ($x === $name) $following++; }
    foreach ($fr as $k => $v) if (str_starts_with($k,'f|')) {
        [$x,$y] = explode('|',substr($k,2),2);
        if ($x === $name || $y === $name) $friends++;
    }

    /* 明确两栏：左头像卡，右内容。不依赖任何隐式 float / grid 自动排布。 */
    echo '<div class="profile"><aside class="profile-side">';
    echo '<div class="profile-card"><div class="profile-ava">' . ui_avatar($name, 72) . '</div>';
    echo '<h1 class="profile-name">' . h($name) . '</h1>';
    if ($rec['banned'] ?? false) echo '<span class="label">已封禁</span>';
    if ($rec['bio'] ?? '') echo '<p class="profile-bio">' . h((string)$rec['bio']) . '</p>';
    echo '<p class="profile-joined">' . h(t('joined')) . ' ' . h(fmt_date($rec['at'] ?? 0)) . '</p>';
    echo '<div class="profile-nums">';
    foreach ([[t('followers'),$followers],[t('following'),$following],
              [t('friends'),$friends]] as $q)
        echo '<a href="#"><b>' . (int)$q[1] . '</b> ' . h($q[0]) . '</a>';
    echo '</div>';
    if ($ME !== null && $ME !== $name) {
        echo '<div class="profile-actions">';
        $fs = is_following($name) ? 'off' : 'on';
        echo '<form method="post" action="/act/follow">' . ui_hidden('tk', form_token()) .
             ui_hidden('to', $name) . ui_honeypot() .
             '<button class="gh-btn">' . h($fs === 'on' ? t('follow') : t('cancel')) . '</button></form>';
        $st = friend_state($name);
        $fbtn = ['none'=>t('friend_req'), 'sent'=>t('friend_sent'),
                 'pending'=>t('friend_accept'), 'friend'=>t('friends')][$st];
        $fdo = $st === 'pending' ? 'accept' : ($st === 'friend' ? 'remove' : 'add');
        echo '<form method="post" action="/act/friend">' . ui_hidden('tk', form_token()) .
             ui_hidden('to', $name) . ui_hidden('do', $fdo) . ui_honeypot() .
             '<button class="gh-btn ghost">' . h($fbtn) . '</button></form>';
        echo '</div>';
    }
    echo '</div></aside><div class="profile-main">';

    echo '<nav class="profile-tabs">';
    foreach (['#overview'=>t('profile'),'#myarticles'=>t('my_articles'),
              '#mythreads'=>t('my_threads'),'#mystar'=>t('my_star'),
              '#settings'=>t('settings')] as $href=>$label)
        echo '<a href="' . $href . '"' . ($href==='#overview'?' class="on"':'') . '>' . h($label) . '</a>';
    echo '</nav>';

    $acts = [];
    foreach (array_merge(art_index(), th_index()) as $x)
        if (($x['by'] ?? '') === $name) $acts[(int)($x['at'] ?? 0)] = true;
    echo '<div class="box" id="overview"><div class="box-head"><h2>' . h(t('profile')) . '</h2></div>' .
         '<div class="box-body"><div class="gh-contrib">';
    for ($i = 0; $i < 126; $i++) {
        $lv = ''; $day = time() - (125 - $i) * 86400; $k = gmdate('Y-m-d', $day);
        foreach (array_keys($acts) as $ts)
            if ($ts > 0 && gmdate('Y-m-d', $ts) === $k) { $lv = ' l' . (1 + ($i % 4)); break; }
        echo '<i class="' . $lv . '" title="' . h($k) . '"></i>';
    }
    echo '</div></div></div>';

    function pf_box(string $id, string $title): void { echo '<div class="box" id="' . $id .
        '"><div class="box-head"><h2>' . h($title) . '</h2></div><div class="box-body">'; }
    function pf_end(): void { echo '</div></div>'; }

    pf_box('myarticles', t('my_articles')); $n = 0;
    foreach (art_index() as $a) if ($a['by'] === $name && (!($a['deleted']??0) || $ME === $name || is_admin())) {
        echo '<div class="pf-row"><a href="/a/' . h($a['id']) . '">' . h((string)$a['title']) . '</a>' .
             '<span>' . h(fmt_date($a['at'] ?? 0)) . '</span></div>'; $n++;
    }
    if (!$n) echo '<p class="gh-hint">' . h(t('empty')) . '</p>'; pf_end();

    pf_box('mythreads', t('my_threads')); $n = 0;
    foreach (th_index() as $x) if ($x['by'] === $name && (!($x['deleted']??0) || $ME === $name || is_admin())) {
        echo '<div class="pf-row"><a href="/t/' . h($x['id']) . '">' . h((string)$x['title']) . '</a>' .
             '<span>' . h(fmt_date($x['at'] ?? 0)) . '</span></div>'; $n++;
    }
    if (!$n) echo '<p class="gh-hint">' . h(t('empty')) . '</p>'; pf_end();

    pf_box('mystar', t('my_star')); $n = 0;
    foreach (D($GLOBALS['STARS_F']) as $k => $v) if (str_starts_with($k, $name . '|')) {
        $obj = substr($k, strlen($name) + 1); $rec2 = obj_rec($obj);
        if ($rec2 && !($rec2['deleted']??0)) {
            echo '<div class="pf-row"><a href="' . h(obj_link($obj)) . '">' .
                 h((string)($rec2['title'] ?? '#')) . '</a></div>'; $n++;
        }
    }
    if (!$n) echo '<p class="gh-hint">' . h(t('empty')) . '</p>'; pf_end();

    if ($ME === $name) {
        pf_box('settings', t('settings'));
        echo '<div class="pf-form">' . ui_form_open('/u/edit') . '<label>' . h(t('bio')) .
             '<textarea name="bio" maxlength="500" rows="3">' . h((string)($rec['bio']??'')) . '</textarea></label>' .
             ui_honeypot() . '<button class="gh-btn">' . h(t('save')) . '</button></form></div>';
        echo '<div class="pf-form">' . ui_form_open('/u/rename') . '<label>' . h(t('rename')) .
             '<input name="new" required pattern="[a-z0-9_-]+"></label>' .
             '<p class="gh-hint">' . h(t('rename_once')) . ' · ' . h(t('old_name_keep')) . '</p>' .
             ui_honeypot() . '<button class="gh-btn ghost">' . h(t('rename')) . '</button></form></div>';
        pf_end();
    }
    echo '</div></div>';
    ui_foot();
}

/** 社区文章：独立页面，只有成员文章，官方文档不在这里。 */
function page_articles(string $sort, int $page): void {
    global $ME, $CFG;
    init_store();
    ui_head(t('articles'), 'articles');
    $list = [];
    foreach (art_index() as $a) {
        if (($a['root'] ?? '') === 'official') continue;   // 官方文章只在 /docs/
        if (($a['deleted'] ?? 0) && !(is_admin() || ($a['by'] ?? '') === $ME)) continue;
        $list[] = $a;
    }
    usort($list, fn($x,$y) => $sort === 'hot'
        ? (((int)($y['star']??0)*3 + (int)($y['like']??0)*2 + (int)($y['views']??0))
         <=> ((int)($x['star']??0)*3 + (int)($x['like']??0)*2 + (int)($x['views']??0)))
        : (((int)($y['at']??0)) <=> ((int)($x['at']??0))));
    $total = count($list);
    echo '<div class="page-head"><h1>' . h(t('articles')) . '</h1></div>';
    echo '<div class="gh-layout"><div class="gh-col-main">';
    echo '<div class="box"><div class="box-head"><h2>' . h(t('articles')) . '</h2>' .
         '<a class="more" href="/a/new">' . h(t('new_article')) . '</a></div>';
    $slice = array_slice($list, ($page-1)*$CFG['page_size'], $CFG['page_size']);
    if (!$slice) echo '<div class="box-empty">' . h(t('empty')) . '</div>';
    else foreach ($slice as $a) {
        echo '<div class="box-row"><a class="t" href="/a/' . h($a['id']) . '">' . h((string)$a['title']) . '</a>' .
             '<span class="label">' . h((string)$a['by']) . '</span>' .
             '<span class="m">' . h(fmt_date($a['at'] ?? 0)) . '</span></div>';
    }
    echo '</div>';
    ui_pager($page, $total, '/articles?sort=' . rawurlencode($sort));
    echo '</div><aside class="gh-col-side">';
    echo '<div class="box"><div class="box-head"><h2>' . h(t('official')) . '</h2></div><div class="box-body">' .
         '<a href="/docs/">' . h(t('official_root')) . '</a>' .
         '<a href="/docs/latest/">最新</a><a href="/docs/categories/">分类</a>' .
         '<a href="/docs/tags/">标签</a></div></div>';
    echo '<div class="box"><div class="box-head"><h2>' . h(t('discuss')) . '</h2></div><div class="box-body">' .
         '<a href="/discuss">' . h(t('discuss')) . '</a><a href="/weekly">' . h(t('weekly')) . '</a></div></div>';
    echo '</aside></div>';
    ui_foot();
}

/** 讨论区：独立页面，只在社区里。 */
function page_discuss(string $sort, int $page, string $board): void {
    global $ME, $CFG, $BOARDS_F;
    init_store();
    ui_head(t('discuss'), 'discuss');
    $list = [];
    foreach (th_index() as $x) {
        if (($x['deleted'] ?? 0) && !(is_admin() || ($x['by'] ?? '') === $ME)) continue;
        if ($board !== '' && ($x['board'] ?? '') !== $board) continue;
        $list[] = $x;
    }
    usort($list, fn($x,$y) => $sort === 'hot'
        ? (((int)($y['star']??0)*3 + (int)($y['like']??0)*2 + (int)($y['views']??0))
         <=> ((int)($x['star']??0)*3 + (int)($x['like']??0)*2 + (int)($x['views']??0)))
        : (((int)($y['at']??0)) <=> ((int)($x['at']??0))));
    $total = count($list);
    echo '<div class="page-head"><h1>' . h(t('discuss')) . '</h1></div>';
    echo '<div class="gh-layout"><div class="gh-col-main">';
    echo '<div class="box"><div class="box-head"><h2>' . h(t('discuss')) . '</h2>' .
         '<a class="more" href="/t/new">' . h(t('new_thread')) . '</a></div>';
    $slice = array_slice($list, ($page-1)*$CFG['page_size'], $CFG['page_size']);
    if (!$slice) echo '<div class="box-empty">' . h(t('empty')) . '</div>';
    else foreach ($slice as $x) {
        echo '<div class="box-row"><a class="t" href="/t/' . h($x['id']) . '">' . h((string)$x['title']) . '</a>' .
             '<span class="label">' . h(board_name((string)$x['board'])) . '</span>' .
             '<span class="m">' . (int)($x['replies']??0) . ' 回复</span></div>';
    }
    echo '</div>';
    ui_pager($page, $total, '/discuss?sort=' . rawurlencode($sort) . '&board=' . rawurlencode($board));
    echo '</div><aside class="gh-col-side">';
    echo '<div class="box"><div class="box-head"><h2>' . h(t('boards_manage')) . '</h2></div><div class="box-body">';
    foreach (boards() as $id => $b) echo '<a href="/discuss?board=' . rawurlencode($id) . '">' . h((string)$b['name']) . '</a>';
    echo '<a href="/discuss">' . h(t('all')) . '</a></div></div></aside></div>';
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
    /* Linux社区 · Markdown 编辑器 v2
       桌面三栏（大纲 / 纸张 / 工具栏），手机单栏；草稿自动落盘、崩溃可恢复、离开询问。 */
    $zh = ($GLOBALS['L'] ?? 'zh') === 'zh';
    $I = $zh ? [
        'back' => '返回', 'saveDraft' => '存草稿', 'fresh' => '重新写',
        'restored' => '已恢复上次没发布的内容',
        'recoverFailed' => '上次提交没完成，内容已帮你找回',
        'restoredHint' => '不想用了就点「重新写一个」',
        'saved' => '草稿已保存', 'saving' => '正在保存…',
        'draftOn' => '草稿保护已开启', 'draftOff' => '尚未输入内容',
        'discard' => '重新写一个', 'dismiss' => '知道了', 'at' => '保存于',
        'untitled' => '无标题文档', 'outline' => '大纲', 'empty' => '暂无内容',
        'leaveTitle' => '要保留这份草稿吗？',
        'leaveDesc' => '还有内容没发布。保留后，下次打开编辑器会自动恢复；不保留就直接丢弃。',
        'leaveKeep' => '保留草稿并离开',
        'leaveDrop' => '不保留，直接离开',
        'leaveStay' => '继续编辑',
    ] : [
        'back' => 'Back', 'saveDraft' => 'Save draft', 'fresh' => 'Start over',
        'restored' => 'Restored your unpublished draft',
        'recoverFailed' => 'Last submit did not finish — content recovered',
        'restoredHint' => 'Use "Start over" if you no longer want it',
        'saved' => 'Draft saved', 'saving' => 'Saving…',
        'draftOn' => 'Draft protection on', 'draftOff' => 'Nothing typed yet',
        'discard' => 'Start over', 'dismiss' => 'Got it', 'at' => 'Saved at',
        'untitled' => 'Untitled', 'outline' => 'Outline', 'empty' => 'Empty',
        'leaveTitle' => 'Keep this draft?',
        'leaveDesc' => 'You have unpublished content. Keep it and it will be restored next time; or discard it.',
        'leaveKeep' => 'Keep draft & leave',
        'leaveDrop' => 'Discard & leave',
        'leaveStay' => 'Keep editing',
    ];
    $docId = (string)($extra['doc'] ?? 'new');
    $back  = ($action === '/t/new' || strpos($action, '/t/') === 0) ? '/discuss' : '/articles';
    $ij = json_encode($I, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);

    echo '<div class="md-wrap" id="rme-root" data-doc="' . h($docId) . '"' .
         ' data-back="' . h($back) . '"' .
         ' data-untitled="' . h(t('md_untitled')) . '"' .
         ' data-outline="' . h(t('md_outline')) . '"' .
         ' data-outline-empty="' . h(t('empty')) . '"' .
         ' data-i18n="' . h((string)$ij) . '">';
    echo '<form method="post" action="' . h($action) . '" id="rme-form">' .
         ui_hidden('tk', form_token());

    /* ---------- 顶栏 ---------- */
    echo '<div class="md-topbar">';
    echo '<a class="md-back" href="' . h($back) . '" aria-label="' . h($I['back']) .
         '">← <span>' . h($I['back']) . '</span></a>';
    echo '<span class="md-product"><i>R</i>' . h(t('md_product')) .
         '<em>Markdown</em></span>';
    echo '<span class="md-topname" id="rme-docname">' .
         h((string)($extra['title'] ?? t('md_untitled'))) . '</span>';
    echo '<span class="md-save" id="rme-save">' . h($I['draftOff']) . '</span>';
    echo '<span class="md-topactions">';
    echo '<button type="button" class="md-btn ghost" data-md="save-draft" title="Ctrl/⌘ + S">' .
         h($I['saveDraft']) . '</button>';
    echo '<button type="button" class="md-btn ghost" data-md="fresh">' .
         h($I['fresh']) . '</button>';
    echo '<button type="button" class="md-btn ghost" data-md="preview">' .
         h(t('md_preview')) . '</button>';
    echo '<button type="submit" class="md-btn" data-md="publish">' .
         h(t('md_publish')) . '</button></span></div>';

    /* ---------- 恢复提示条（JS 检测到草稿时显示） ---------- */
    echo '<div class="draft-bar" id="rme-recover" hidden>' .
         '<span class="draft-bar-ico">↺</span>' .
         '<div class="draft-bar-txt"><b id="rme-recover-title"></b>' .
         '<small id="rme-recover-at"></small></div>' .
         '<button type="button" class="md-btn ghost" data-md="fresh">' .
         h($I['discard']) . '</button>' .
         '<button type="button" class="md-btn ghost" data-md="dismiss">' .
         h($I['dismiss']) . '</button></div>';

    /* ---------- ribbon：三组，桌面并排 / 手机横向滚动 ---------- */
    echo '<div class="md-ribbon">';
    $groups = [
        ['md_group_text', [
            ['md_edit','edit','ABC'],
            ['md_bold','md_bold','<b>B</b>'], ['md_italic','md_italic','<i>I</i>'],
            ['md_strike','md_strike','<s>S</s>'], ['md_code','md_code','&lt;/&gt;'],
            ['md_h1','md_h1','H1'], ['md_h2','md_h2','H2'], ['md_h3','md_h3','H3'],
        ]],
        ['md_group_block', [
            ['md_quote','md_quote','&ldquo;'], ['md_ul','md_ul','&bull;'],
            ['md_ol','md_ol','1.'], ['md_task','md_task','[ ]'],
            ['md_pre','md_pre','{ }'], ['md_hr','md_hr','&mdash;'],
        ]],
        ['md_group_insert', [
            ['md_link','md_link','&lt;a&gt;'], ['md_img','md_img','IMG'],
            ['md_table','md_table','TBL'], ['md_at','md_at','@'],
            ['md_undo','md_undo','&larr;'], ['md_redo','md_redo','&rarr;'],
        ]],
    ];
    foreach ($groups as $g) {
        echo '<div class="md-group"><span class="cap">' . h(t($g[0])) . '</span>';
        foreach ($g[1] as $b) {
            echo '<button type="button" class="md-tool" data-md="' . h($b[1]) .
                 '" title="' . h(t($b[0])) . '" aria-label="' . h(t($b[0])) . '">' .
                 $b[2] . '</button>';
        }
        echo '</div>';
    }
    echo '</div>';

    /* ---------- 手机端 编辑 / 预览 tab ---------- */
    echo '<div class="md-mobile-tabs" id="rme-mobile-tabs">' .
         '<button type="button" data-mode="edit" class="on">' . h(t('md_edit')) . '</button>' .
         '<button type="button" data-mode="preview">' . h(t('md_preview')) . '</button></div>';

    /* ---------- 文档属性 ---------- */
    echo '<div class="md-props">';
    foreach (($extra['hidden'] ?? []) as $k => $v) echo ui_hidden($k, $v);
    foreach (($extra['html'] ?? []) as $blk) echo $blk;
    echo ui_honeypot();
    echo '<span class="md-props-hint">' . h(t('big_note')) . '</span></div>';

    /* ---------- 编辑区 ---------- */
    echo '<div class="md-body"><aside class="md-outline" id="rme-outline"></aside>';
    echo '<div class="md-stage"><div class="md-paper" id="rme-paper">';
    echo '<input class="md-title" name="title" id="rme-title" maxlength="200" required' .
         ' placeholder="' . h(t('md_title_ph')) . '" value="' .
         h((string)($extra['title'] ?? '')) . '">';
    echo '<div id="rme-editpane"><textarea class="md-input" name="body" id="rme-body" required' .
         ' placeholder="' . h(t('md_body_ph')) . '">' . h($body) . '</textarea></div>';
    echo '<div class="md-preview md-body-render md-hidden" id="rme-preview"></div>';
    echo '</div></div></div>';

    /* ---------- 状态栏 ---------- */
    echo '<div class="md-status"><span>' . h(t('md_words')) .
         ' <b id="rme-words">0</b></span>' .
         '<span>' . h(t('md_lines')) . ' <b id="rme-lines">0</b></span>' .
         '<span>' . h(t('md_chars')) . ' <b id="rme-chars">0</b></span>' .
         '<span class="md-status-draft" id="rme-draft-state">' . h($I['draftOff']) . '</span>' .
         '<span class="right"><span>Markdown</span><span>' . h(t('md_lang')) .
         '</span><span>' . h(t('md_zoom')) . '</span></span></div>';
    echo '</form>';

    /* ---------- 正常退出询问弹层（放在 form 外，避免嵌套提交） ---------- */
    echo '<div class="draft-modal" id="rme-leave" hidden>' .
         '<div class="draft-modal-mask" data-md="leave-stay"></div>' .
         '<div class="draft-modal-card" role="dialog" aria-modal="true" aria-labelledby="rme-leave-t">' .
         '<h3 id="rme-leave-t">' . h($I['leaveTitle']) . '</h3>' .
         '<p>' . h($I['leaveDesc']) . '</p>' .
         '<div class="draft-modal-actions">' .
         '<button type="button" class="md-btn" data-md="leave-keep">' .
         h($I['leaveKeep']) . '</button>' .
         '<button type="button" class="md-btn ghost" data-md="leave-drop">' .
         h($I['leaveDrop']) . '</button>' .
         '<button type="button" class="md-btn ghost" data-md="leave-stay">' .
         h($I['leaveStay']) . '</button>' .
         '</div></div></div>';

    echo '<script src="/assets/md-editor.js?v=2"></script></div>';
}
