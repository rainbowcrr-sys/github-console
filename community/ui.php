<?php
declare(strict_types=1);
/* community/ui.php —— 视觉组件 v3。
   顶栏只留主导航，动态 / 通知 / 举报 / 搜索收进「更多」；纯 CSS 下拉，零 JS 零 CDN。
   站内不出现 emoji；ADMIN 身份只对超管本人可见。 */

/** 日期兜底：时间戳缺失或为 0 时不显示 1970-01-01 */
function fmt_date($ts, string $fmt = 'Y-m-d'): string {
    $t = (int)$ts;
    if ($t <= 0) return '—';
    return gmdate($fmt, $t);
}
function fmt_time($ts): string { return fmt_date($ts, 'Y-m-d H:i'); }

function ui_head(string $title, string $active = ''): void {
    global $ME, $THEME, $L, $NOTICES_F;
    $unread = 0;
    if ($ME !== null) {
        foreach (D($NOTICES_F) as $n) {
            if (($n['to'] ?? '') === $ME && !($n['read'] ?? 0)) $unread++;
        }
    }
    echo '<!doctype html><html lang="' . ($L === 'zh' ? 'zh-CN' : 'en') .
         '" data-theme="' . h($THEME) . '"><head><meta charset="utf-8">' .
         '<meta name="viewport" content="width=device-width,initial-scale=1">' .
         '<meta name="color-scheme" content="light dark">' .
         '<title>' . h($title) . ' · ' . h(t('home')) . '</title>' .
         '<link rel="stylesheet" href="/assets/style.css"></head><body>';
    echo '<header class="gh-head"><div class="gh-wrap">';
    echo '<a class="gh-brand" href="/"><span class="gh-logo">C</span>' . h(t('home')) . '</a>';
    /* 主导航：只留三个高频入口 */
    echo '<nav class="gh-nav">';
    foreach ([['/', 'articles'], ['/?tab=discuss', 'discuss'], ['/weekly', 'weekly']] as $x) {
        echo '<a class="gh-navlink' . ($active === $x[1] ? ' on' : '') .
             '" href="' . h($x[0]) . '">' . h(t($x[1])) . '</a>';
    }
    echo '</nav>';

    /* 更多：动态 / 通知 / 举报 / 搜索 / 外观 / 语言，全部收进来 */
    echo '<details class="gh-more"><summary>' . h(t('more')) . '</summary><div class="gh-more-box">';
    echo '<div class="cap">' . h(t('browse')) . '</div>';
    echo '<a href="/?tab=feed">' . h(t('feed')) . '</a>';
    echo '<a href="/weekly">' . h(t('weekly')) . '</a>';
    echo '<a href="/search">' . h(t('search')) . '</a>';
    echo '<div class="sep"></div><div class="cap">' . h(t('me_cap')) . '</div>';
    if ($ME !== null) {
        echo '<a href="/notices">' . h(t('notices')) .
             ($unread > 0 ? ' <span class="gh-dot">' . $unread . '</span>' : '') . '</a>';
        echo '<a href="/u/' . rawurlencode($ME) . '">' . h(t('profile')) . '</a>';
        echo '<a href="/star">' . h(t('my_star')) . '</a>';
        if (is_admin()) {
            echo '<a href="' . h(sys_path()) . '#reports">' . h(t('report')) . '</a>';
            echo '<a href="' . h(sys_path()) . '">' . h(t('sys_title')) . '</a>';
        } else {
            echo '<a href="/notices?tab=reports">' . h(t('report')) . '</a>';
        }
        echo '<div class="sep"></div>';
        echo '<a href="' . h(lang_url($L === 'zh' ? 'en' : 'zh')) . '">' . h(t('lang_other')) . '</a>';
        echo '<a href="' . h(theme_url()) . '">' .
             h($THEME === 'dark' ? t('theme_light') : t('theme_dark')) . '</a>';
        echo '<a href="/logout">' . h(t('logout')) . '</a>';
    } else {
        echo '<div class="sep"></div>';
        echo '<a href="' . h(lang_url($L === 'zh' ? 'en' : 'zh')) . '">' . h(t('lang_other')) . '</a>';
        echo '<a href="' . h(theme_url()) . '">' .
             h($THEME === 'dark' ? t('theme_light') : t('theme_dark')) . '</a>';
        echo '<a href="/login">' . h(t('login')) . '</a>';
    }
    echo '</div></details>';

    echo '<form class="gh-search" action="/search" method="get"><input name="q" placeholder="' .
         h(t('search_ph')) . '" value="' . h((string)($_GET['q'] ?? '')) . '"></form>';
    echo '<div class="gh-right">';
    if ($ME !== null) {
        /* 通知已收进「更多」，这里不重复直显 */
        if (is_admin()) {
            echo '<a class="gh-btn ghost gh-console-link" href="' . h(sys_path()) . '">' .
                 h(t('sys_title')) . '</a>';
        }
        echo '<a class="gh-me' . (is_admin() ? ' is-admin' : '') . '" href="/u/' .
             rawurlencode($ME) . '">' . ui_avatar($ME, 22) . h($ME) .
             (is_admin() ? '<span class="gh-admin">ADMIN</span>' : '') . '</a>';
    } else {
        echo '<a class="gh-mini" href="/login">' . h(t('login')) . '</a>';
        echo '<a class="gh-btn" href="/register">' . h(t('reg')) . '</a>';
    }
    echo '</div></div></header>';
    if ($ME !== null && is_banned()) {
        echo '<div class="gh-banner">' . h(t('banned')) . ' · ' . h(t('readonly')) . '</div>';
    }
    echo '<main class="gh-wrap gh-main">';
}

function theme_url(): string {
    global $THEME;
    $uri = strtok((string)($_SERVER['REQUEST_URI'] ?? '/'), '?') ?: '/';
    $qs = $_GET; $qs['theme'] = ($THEME === 'dark' ? 'light' : 'dark');
    return $uri . '?' . http_build_query($qs);
}

function ui_foot(): void {
    echo '</main><footer class="gh-foot"><div class="gh-foot-in">';
    echo '<div><div class="brand">' . h(t('home')) . '</div>' .
         '<p class="gh-hint">' . h(t('footer_desc')) . '</p>' .
         '<p class="gh-hint">Nginx · PHP · Markdown</p></div>';
    echo '<div><h4>' . h(t('browse')) . '</h4>' .
         '<a href="/">' . h(t('articles')) . '</a>' .
         '<a href="/?tab=discuss">' . h(t('discuss')) . '</a>' .
         '<a href="/?tab=feed">' . h(t('feed')) . '</a>' .
         '<a href="/weekly">' . h(t('weekly')) . '</a></div>';
    echo '<div><h4>' . h(t('me_cap')) . '</h4>' .
         '<a href="/search">' . h(t('search')) . '</a>' .
         '<a href="/notices">' . h(t('notices')) . '</a>' .
         '<a href="/star">' . h(t('my_star')) . '</a>' .
         '<a href="/a/new">' . h(t('new_article')) . '</a></div>';
    echo '<div><h4>' . h(t('sys_title')) . '</h4>' .
         '<a href="' . h(sys_path()) . '">' . h(t('sys_title')) . '</a>' .
         '<a href="' . h(lang_url($GLOBALS['L'] === 'zh' ? 'en' : 'zh')) . '">' .
         h(t('lang_other')) . '</a>' .
         '<a href="' . h(theme_url()) . '">' . h(t('theme_dark')) . ' / ' .
         h(t('theme_light')) . '</a></div>';
    echo '</div><div class="copy">© ' . gmdate('Y') . ' ' . h(t('home')) .
         ' · ' . h(t('footer_note')) . '</div></footer></body></html>';
}

function ui_avatar(string $name, int $size = 32): string {
    $ring = is_admin($name) ? ' ring' : '';
    return '<span class="gh-ava' . $ring . '" style="background:' . h(avatar($name)) .
           ';width:' . $size . 'px;height:' . $size . 'px;line-height:' . $size .
           'px;font-size:' . max(10, (int)($size * 0.44)) . 'px">' .
           h(strtoupper(substr($name, 0, 1))) . '</span>';
}

function ui_user(string $name, int $size = 20): string {
    global $USERS_F;
    $u = D($USERS_F);
    $tag = '';
    if (is_admin($name)) $tag .= '<span class="gh-admin">ADMIN</span>';
    if ($u[$name]['banned'] ?? false) {
        $tag .= '<span class="gh-badge grey">' . h(t('banned')) . '</span>';
    }
    return '<a class="gh-user" href="/u/' . rawurlencode($name) . '">' .
           ui_avatar($name, $size) . ' ' . h($name) . '</a>' . $tag;
}

function ui_tabs(array $tabs, string $cur): void {
    echo '<div class="gh-tabs">';
    foreach ($tabs as $k => $v) {
        echo '<a class="gh-tab' . ($cur === $k ? ' on' : '') .
             '" href="' . h($v) . '">' . h(t($k)) . '</a>';
    }
    echo '</div>';
}

function ui_card(array $o): void {
    $pinned = !empty($o['pinned']) ? ' pinned' : '';
    echo '<article class="gh-card' . (!empty($o['deleted']) ? ' dim' : '') . $pinned . '">';
    echo '<div class="gh-card-head"><a class="gh-card-title" href="' . h($o['link']) .
         '">' . h($o['title']) . '</a>';
    if (!empty($o['pinned']))  echo '<span class="gh-badge gold">' . h(t('pin')) . '</span>';
    if (!empty($o['featured'])) echo '<span class="gh-badge">' . h(t('featured')) . '</span>';
    if (!empty($o['badge']))   echo '<span class="gh-badge gold">' . h($o['badge']) . '</span>';
    if (!empty($o['state']))   echo '<span class="gh-badge grey">' . h($o['state']) . '</span>';
    if (!empty($o['deleted'])) echo '<span class="gh-badge grey">' . h(t('soft_deleted')) . '</span>';
    echo '</div>';
    if (!empty($o['excerpt'])) echo '<p class="gh-excerpt">' . h($o['excerpt']) . '</p>';
    echo '<div class="gh-meta">' . ui_user((string)$o['by'], 18) . ' · ' . h((string)$o['at']);
    if (!empty($o['board'])) echo ' · <span class="gh-badge grey">' . h((string)$o['board']) . '</span>';
    if (!empty($o['read_min'])) echo ' · <span class="gh-hint" style="margin:0">' .
         (int)$o['read_min'] . ' min</span>';
    if (!empty($o['tags'])) {
        foreach ($o['tags'] as $tg) echo ' <a class="gh-tag" href="/?tag=' .
             rawurlencode((string)$tg) . '">' . h($tg) . '</a>';
    }
    echo '</div>';
    echo '<div class="gh-stats">';
    echo '<span class="st star"><b>' . (int)($o['star'] ?? 0) . '</b> ' . h(t('star')) . '</span>';
    echo '<span class="st like"><b>' . (int)($o['like'] ?? 0) . '</b> ' . h(t('like')) . '</span>';
    echo '<span class="st view"><b>' . (int)($o['views'] ?? 0) . '</b> ' . h(t('views')) . '</span>';
    echo '<span class="st"><b>' . (int)($o['replies'] ?? 0) . '</b> ' . h(t('replies')) . '</span>';
    echo '</div></article>';
}

function ui_pager(int $page, int $total, string $base): void {
    global $CFG;
    $pages = max(1, (int)ceil($total / $CFG['page_size']));
    if ($pages <= 1) return;
    echo '<div class="gh-pager">';
    for ($i = 1; $i <= min($pages, 12); $i++) {
        echo '<a class="gh-page' . ($i === $page ? ' on' : '') . '" href="' .
             h($base . (str_contains($base, '?') ? '&' : '?') . 'page=' . $i) . '">' . $i . '</a>';
    }
    echo '</div>';
}

function ui_msg(string $s, string $kind = 'err'): void {
    echo '<div class="gh-msg ' . h($kind) . '">' . h($s) . '</div>';
}
function ui_hidden(string $name, string $val): string {
    return '<input type="hidden" name="' . h($name) . '" value="' . h($val) . '">';
}
function ui_honeypot(): string {
    return '<div class="gh-hp"><label>' . h(t('hp')) .
           '<input name="website" tabindex="-1" autocomplete="off"></label></div>';
}
function ui_form_open(string $action): string {
    return '<form method="post" action="' . h($action) . '">' .
           ui_hidden('tk', form_token());
}

/* ── ADMIN 控制台框架 ───────────────────── */
function adm_head(string $title): void {
    global $ME;
    ui_head($title);
    echo '<div class="adm-head"><h1>' . h($title) . '</h1>' .
         '<span class="gh-admin">ADMIN</span>' .
         '<span class="gh-hint">' . h(t('hi')) . ' ' . h($ME) . ' · ' .
         h(sys_path()) . '</span></div>';
}
function adm_shell_open(string $cur): void {
    $nav = [
        'overview' => t('all'), 'boards' => t('boards_manage'),
        'users' => t('ban'), 'reports' => t('report'),
        'audit' => t('audit_log'), 'site' => t('settings'), 'export' => t('export'),
    ];
    echo '<div class="adm-shell"><aside class="adm-side">';
    echo '<div class="adm-side-brand"><b>' . h(t('sys_title')) .
         '</b><span>ADMIN CONSOLE</span></div><nav class="adm-nav">';
    foreach ($nav as $k => $label) {
        echo '<a class="' . ($cur === $k ? 'on' : '') . '" href="#' . h($k) . '">' .
             h($label) . '</a>';
    }
    echo '</nav><div class="adm-side-foot">' . h(t('audit_log')) . '<br>' .
         h(sys_path()) . '</div></aside><div class="adm-body">';
}
function adm_shell_close(): void { echo '</div></div>'; }
function adm_kpis(array $k): void {
    echo '<div class="adm-kpis" id="overview">';
    foreach ($k as $x) {
        echo '<div class="adm-kpi ' . h($x[2] ?? '') . '"><span>' . h($x[0]) .
             '</span><b>' . (int)$x[1] . '</b></div>';
    }
    echo '</div>';
}
function adm_panel(string $id, string $title, string $hint = ''): void {
    echo '<section class="adm-panel" id="' . h($id) . '"><h2>' . h($title) . '</h2>';
    if ($hint !== '') echo '<p class="gh-hint">' . h($hint) . '</p>';
}
function adm_panel_end(): void { echo '</section>'; }
