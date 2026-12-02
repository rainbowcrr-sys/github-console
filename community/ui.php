<?php
declare(strict_types=1);
/* community/ui.php —— GitHub 式皮。纯 CSS，零 JS 零 CDN，站内不出现 emoji。 */

function ui_head(string $title, string $active = ''): void {
    global $ME, $THEME, $L, $CFG, $NOTICES_F;
    $unread = 0;
    if ($ME !== null) {
        foreach (D($NOTICES_F) as $n) {
            if (($n['to'] ?? '') === $ME && !($n['read'] ?? 0)) $unread++;
        }
    }
    echo '<!doctype html><html lang="' . ($L === 'zh' ? 'zh-CN' : 'en') .
         '" data-theme="' . h($THEME) . '"><head><meta charset="utf-8">' .
         '<meta name="viewport" content="width=device-width,initial-scale=1">' .
         '<title>' . h($title) . ' · ' . h(t('home')) . '</title>' .
         '<link rel="stylesheet" href="/assets/style.css"></head><body>';
    echo '<header class="gh-head"><div class="gh-wrap">';
    echo '<a class="gh-brand" href="/">' . h(t('home')) . '</a>';
    echo '<nav class="gh-nav">';
    foreach ([['/', 'articles'], ['/?tab=discuss', 'discuss'], ['/?tab=feed', 'feed'], ['/weekly', 'weekly']] as $x) {
        $on = ($active === $x[1]) ? ' on' : '';
        echo '<a class="gh-navlink' . $on . '" href="' . h($x[0]) . '">' . h(t($x[1])) . '</a>';
    }
    echo '</nav>';
    echo '<form class="gh-search" action="/search" method="get"><input name="q" placeholder="' .
         h(t('search_ph')) . '" value="' . h((string)($_GET['q'] ?? '')) . '"></form>';
    echo '<div class="gh-right">';
    echo '<a class="gh-mini" href="' . h(lang_url($L === 'zh' ? 'en' : 'zh')) . '">' . h(t('lang_other')) . '</a>';
    echo '<a class="gh-mini" href="' . h(theme_url()) . '">' .
         h($THEME === 'dark' ? t('theme_light') : t('theme_dark')) . '</a>';
    if ($ME !== null) {
        echo '<a class="gh-mini gh-bell" href="/notices">' . h(t('notices')) .
             ($unread > 0 ? '<span class="gh-dot">' . $unread . '</span>' : '') . '</a>';
        echo '<a class="gh-mini" href="/u/' . rawurlencode($ME) . '">' . h($ME) . '</a>';
        echo '<a class="gh-mini" href="/logout">' . h(t('logout')) . '</a>';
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
    echo '</main><footer class="gh-wrap gh-foot">' . h(t('home')) .
         ' · <a href="/weekly">' . h(t('weekly')) . '</a> · ' .
         '<a href="/search">' . h(t('search')) . '</a></footer></body></html>';
}

function ui_avatar(string $name, int $size = 32): string {
    return '<span class="gh-ava" style="background:' . h(avatar($name)) . ';width:' . $size .
           'px;height:' . $size . 'px;line-height:' . $size . 'px;font-size:' .
           max(11, (int)($size * 0.45)) . 'px">' . h(strtoupper(substr($name, 0, 1))) . '</span>';
}

function ui_user(string $name, int $size = 20): string {
    global $USERS_F;
    $u = D($USERS_F);
    $tag = '';
    if (($u[$name]['role'] ?? '') === 'superadmin' && (D($GLOBALS['ADMINS_F'])[$name] ?? 0) === 1) {
        $m = meta_get('badge_text', t('official'));
        $tag = '<span class="gh-badge" title="本社区运营方发布，非 Linux / 发行版官方">' . h($m) . '</span>';
    }
    if ($u[$name]['banned'] ?? false) {
        $tag .= '<span class="gh-badge grey">' . h(t('banned')) . '</span>';
    }
    return '<a class="gh-user" href="/u/' . rawurlencode($name) . '">' .
           ui_avatar($name, $size) . ' ' . h($name) . '</a>' . $tag;
}

function ui_tabs(array $tabs, string $cur): void {
    echo '<div class="gh-tabs">';
    foreach ($tabs as $k => $v) {
        echo '<a class="gh-tab' . ($cur === $k ? ' on' : '') . '" href="' . h($v) . '">' .
             h(t($k)) . '</a>';
    }
    echo '</div>';
}

function ui_card(array $o): void {
    /* $o: title, link, by, at, kind, excerpt, star, like, views, replies, badge, pinned, featured, deleted */
    echo '<article class="gh-card' . (!empty($o['deleted']) ? ' dim' : '') . '">';
    echo '<div class="gh-card-main">';
    echo '<a class="gh-card-title" href="' . h($o['link']) . '">' . h($o['title']) . '</a>';
    if (!empty($o['pinned']))  echo '<span class="gh-badge">' . h(t('pin')) . '</span>';
    if (!empty($o['featured'])) echo '<span class="gh-badge">' . h(t('featured')) . '</span>';
    if (!empty($o['badge']))   echo '<span class="gh-badge">' . h($o['badge']) . '</span>';
    if (!empty($o['state']))   echo '<span class="gh-badge grey">' . h($o['state']) . '</span>';
    if (!empty($o['deleted'])) echo '<span class="gh-badge grey">' . h(t('soft_deleted')) . '</span>';
    if (!empty($o['excerpt'])) echo '<p class="gh-excerpt">' . h($o['excerpt']) . '</p>';
    echo '<div class="gh-meta">' . ui_user((string)$o['by'], 18) . ' · ' . h((string)$o['at']);
    if (!empty($o['board'])) echo ' · ' . h((string)$o['board']);
    if (!empty($o['tags'])) {
        foreach ($o['tags'] as $tg) echo ' <span class="gh-tag">' . h($tg) . '</span>';
    }
    echo '</div></div><div class="gh-stats">';
    echo '<span>' . h(t('star')) . ' ' . (int)($o['star'] ?? 0) . '</span>';
    echo '<span>' . h(t('like')) . ' ' . (int)($o['like'] ?? 0) . '</span>';
    echo '<span>' . h(t('views')) . ' ' . (int)($o['views'] ?? 0) . '</span>';
    echo '<span>' . h(t('replies')) . ' ' . (int)($o['replies'] ?? 0) . '</span>';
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
