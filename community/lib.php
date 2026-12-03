<?php
declare(strict_types=1);
/* community/lib.php —— 数据层。
   .d 仍是原来的自定义 CMTY 二进制容器（无密钥、cat/grep 打不开），
   格式与旧版逐字节兼容：users.d / sessions.d / reg.d 原样能读。
   落盘到仓库时由 scripts/data_vault.py 整体 AES 加密，本文件不碰密钥。 */

$C_DATA = '/var/www/community-data';
if (!is_dir($C_DATA)) { @mkdir($C_DATA, 0700, true); }

$CFG = [
    'reg_per_ip_per_hour' => 2,
    'min_form_seconds'    => 2,
    'token_ttl'           => 900,
    'session_ttl'         => 2592000,
    'pass_min_len'        => 6,
    'name_max_len'        => 32,
    'page_size'           => 20,
    'sys_path'            => '/_sys/control',
];

$USERS_F    = $C_DATA . '/users.d';
$REG_F      = $C_DATA . '/reg.d';
$SESSIONS_F = $C_DATA . '/sessions.d';
$OPEN_F     = $C_DATA . '/reg_open';
$ADMINS_F   = $C_DATA . '/admins.d';
$BOARDS_F   = $C_DATA . '/boards.d';
$CATS_F     = $C_DATA . '/cats.d';
$THREADS_F  = $C_DATA . '/threads.d';
$REPLIES_F  = $C_DATA . '/replies.d';
$ARTICLES_F = $C_DATA . '/articles.d';
$FAV_F      = $C_DATA . '/favorites.d';
$STARS_F    = $C_DATA . '/stars.d';
$LIKES_F    = $C_DATA . '/likes.d';
$VIEWS_F    = $C_DATA . '/views.d';
$FOLLOWS_F  = $C_DATA . '/follows.d';
$FRIENDS_F  = $C_DATA . '/friends.d';
$NOTICES_F  = $C_DATA . '/notices.d';
$REPORTS_F  = $C_DATA . '/reports.d';
$AUDIT_F    = $C_DATA . '/audit.d';
$META_F     = $C_DATA . '/meta.d';
$WEEKLY_F   = $C_DATA . '/weekly-source.json';
$ART_DIR    = $C_DATA . '/articles';
$HIST_DIR   = $ART_DIR . '/.history';

foreach ([$ART_DIR, $HIST_DIR, $ART_DIR . '/official', $ART_DIR . '/users'] as $d) {
    if (!is_dir($d)) { @mkdir($d, 0700, true); }
}

/* ---------- CMTY 二进制容器（与旧版完全兼容） ---------- */
function d_encode(string $s): string {
    $o = ''; $n = strlen($s);
    for ($i = 0; $i < $n; $i++) { $o .= chr((ord($s[$i]) + 0x37 + $i) & 0xFF); }
    return $o;
}
function d_decode(string $s): string {
    $o = ''; $n = strlen($s);
    for ($i = 0; $i < $n; $i++) { $o .= chr((ord($s[$i]) - 0x37 - $i) & 0xFF); }
    return $o;
}
function d_read(string $f): array {
    if (!file_exists($f)) return [];
    $bin = (string)file_get_contents($f);
    if (strlen($bin) < 14 || substr($bin, 0, 4) !== 'CMTY') return [];
    if (ord($bin[4]) !== 1) return [];
    $count  = unpack('N', substr($bin, 6, 4))[1];
    $footer = unpack('N', substr($bin, -4))[1];
    $enc    = substr($bin, 10, -4);
    if ((crc32(substr($bin, 0, -4)) & 0xFFFFFFFF) !== $footer) return [];
    $body = d_decode($enc);
    $out = []; $p = 0; $len = strlen($body);
    for ($k = 0; $k < $count; $k++) {
        if ($p + 6 > $len) return [];
        $kl = unpack('n', substr($body, $p, 2))[1]; $p += 2;
        if ($p + $kl + 4 > $len) return [];
        $key = substr($body, $p, $kl); $p += $kl;
        $vl = unpack('N', substr($body, $p, 4))[1]; $p += 4;
        if ($p + $vl > $len) return [];
        $val = json_decode(substr($body, $p, $vl), true); $p += $vl;
        $out[$key] = $val;
    }
    return $out;
}
function d_write(string $f, array $data): void {
    $body = '';
    foreach ($data as $k => $v) {
        $key = (string)$k;
        $val = json_encode($v, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
        $body .= pack('n', strlen($key)) . $key . pack('N', strlen($val)) . $val;
    }
    $hdr = 'CMTY' . chr(1) . chr(0) . pack('N', count($data));
    $enc = d_encode($body);
    $bin = $hdr . $enc . pack('N', crc32($hdr . $enc) & 0xFFFFFFFF);
    $fp = @fopen($f, 'c+b');
    if ($fp === false) return;
    flock($fp, LOCK_EX);
    ftruncate($fp, 0); rewind($fp);
    fwrite($fp, $bin); fflush($fp);
    flock($fp, LOCK_UN); fclose($fp);
    @chmod($f, 0600);
}
function D(string $f): array { return d_read($f); }
function W(string $f, array $v): void { d_write($f, $v); }
function now(): string { return gmdate('Y-m-d H:i:s'); }
function rid(int $n = 8): string { return bin2hex(random_bytes($n)); }
function h(string $s): string { return htmlspecialchars($s, ENT_QUOTES | ENT_SUBSTITUTE, 'UTF-8'); }

/* ---------- 语言：一次切换全站有效 ---------- */
$T = [
 'zh' => [
  'home'=>'Linux社区','reg'=>'注册','login'=>'登录','logout'=>'退出','name'=>'用户名',
  'pass'=>'密码','reg_btn'=>'注册','login_btn'=>'登录','to_login'=>'已有账号？去登录',
  'to_reg'=>'没账号？去注册','hi'=>'你好','hp'=>'这一栏请留空',
  'err_name'=>'用户名只允许 a-z 0-9 - _','err_name_len'=>'用户名过长',
  'err_dup'=>'用户名已存在','err_pass'=>'密码太短','err_empty'=>'请填全',
  'err_bot'=>'提交被拒绝','err_fast'=>'提交太快，请稍后再试',
  'err_limit'=>'本 IP 每小时最多注册 2 个账号','err_closed'=>'注册已关闭',
  'err_badcred'=>'用户名或密码错误','empty'=>'这里还没有内容','lang_other'=>'English',
  'articles'=>'文章','discuss'=>'讨论','feed'=>'动态','weekly'=>'每周推荐',
  'new_article'=>'写文章','new_thread'=>'发讨论','search'=>'搜索','notices'=>'通知',
  'profile'=>'个人页','star'=>'Star','like'=>'赞','follow'=>'关注','friend'=>'加好友',
  'reply'=>'回复','quote'=>'引用','publish'=>'发布','title'=>'标题','body'=>'正文',
  'latest'=>'最新','hot'=>'最热','official'=>'官方','my_star'=>'我的 Star',
  'settings'=>'设置','theme_dark'=>'暗色','theme_light'=>'亮色','save'=>'保存',
  'bio'=>'简介','joined'=>'注册于','followers'=>'关注者','following'=>'关注中',
  'friends'=>'好友','mutual'=>'互相关注','banned'=>'已封禁','readonly'=>'只读',
  'deleted'=>'内容已删除','solved'=>'已解决','closed'=>'已关闭','pin'=>'置顶',
  'featured'=>'加精','report'=>'举报','audit'=>'审计日志','admin'=>'后台',
  'login_required'=>'请登录后操作','not_found'=>'不存在','no_perm'=>'没有权限',
  'board'=>'板块','tags'=>'标签','views'=>'浏览','replies'=>'回复',
  'last_week'=>'上周 Top','all_time'=>'完整榜单','big_note'=>'文章较大，保存与轮换可能变慢',
  'rename'=>'改用户名','old_name_keep'=>'旧名保留 45 天','cool_down'=>'45 天内不可再改',
  'rename_once'=>'注册后可改一次用户名','category'=>'类目','new_cat'=>'新建类目',
  'history'=>'历史版本','rollback'=>'回退','soft_deleted'=>'已删除（仅自己可见）',
  'register_ok'=>'注册成功，请登录','logout_ok'=>'已退出','saved'=>'已保存',
  'starred'=>'已 Star','liked'=>'已赞','unstarred'=>'已取消 Star',
  'friend_req'=>'好友申请','friend_sent'=>'申请已发送','friend_accept'=>'同意',
  'friend_ok'=>'已成为好友','notice_none'=>'没有新通知','mark_read'=>'标为已读',
  'report_sent'=>'举报已提交','report_done'=>'已处理','search_ph'=>'搜索标题、正文、用户名',
  'weekly_note'=>'按 Star×3 + 赞×2 + 浏览×1 统计本周新增',
  'sys_title'=>'站点控制台','reg_limit'=>'每小时注册上限','reg_switch'=>'注册开关',
  'boards_manage'=>'板块管理','badge_text'=>'徽章文案','export'=>'导出 .d 原始数据',
  'audit_log'=>'操作日志','ban'=>'封禁','unban'=>'解封','all'=>'全部',
  'my_articles'=>'我发布的文章','my_threads'=>'我的讨论','recent_likes'=>'最近获赞',
  'by'=>'作者','at'=>'发布于','to'=>'至','back'=>'返回','cancel'=>'取消',
  'confirm'=>'确认','edit'=>'编辑','delete'=>'删除','move'=>'移动类目',
  'add_cat'=>'添加子目录','official_root'=>'官方','user_root'=>'用户文章',
  'anonymous_tip'=>'登录后即可参与互动','dark_css'=>'外观','sessions'=>'会话',
  'more'=>'更多','browse'=>'浏览','me_cap'=>'我的','footer_desc'=>'一个用 Markdown 写作、讨论与分享的社区。','footer_note'=>'文件自动持久化 · 固定域名 · 每次接力自动还原',
  'md_product'=>'Rainbowcrr  Md Editor','md_outline'=>'大纲','md_words'=>'字数','md_lines'=>'行数',
  'md_chars'=>'字符','md_saved'=>'已保存草稿','md_edit'=>'编辑','md_preview'=>'预览',
  'md_publish'=>'发布','md_untitled'=>'无标题文档','md_title_ph'=>'请输入标题',
  'md_body_ph'=>'从这里开始写作… 支持 Markdown：# 标题、**粗体**、`代码`、> 引用、- 列表、``` 代码块、| 表格 |、- [ ] 任务',
  'md_group_text'=>'文本','md_group_block'=>'段落','md_group_insert'=>'插入',
  'md_h1'=>'H1','md_h2'=>'H2','md_h3'=>'H3','md_bold'=>'加粗','md_italic'=>'斜体',
  'md_strike'=>'删除线','md_code'=>'行内代码','md_pre'=>'代码块','md_quote'=>'引用',
  'md_ul'=>'列表','md_ol'=>'有序','md_task'=>'任务','md_link'=>'链接','md_img'=>'图片',
  'md_table'=>'表格','md_hr'=>'分隔线','md_at'=>'提及','md_undo'=>'撤销','md_redo'=>'重做',
  'md_zoom'=>'100%','md_lang'=>'简体中文','md_read'=>'约','md_min'=>'分钟',
  'stats_members'=>'成员','stats_today'=>'今日新增','hot_tags'=>'热门标签',
  'active_users'=>'活跃作者','quick'=>'快捷入口','pinned_area'=>'置顶',
  'state'=>'状态','open'=>'开放中',
  'ref_sub'=>'以 Markdown 写作、按类目编排的技术参考与教程。',
  'ref_items'=>'条目','ref_groups'=>'大类','ref_subgroups'=>'子类','ref_tags'=>'标签',
  'ref_words'=>'字','ref_updated'=>'最后更新',
  'ref_official'=>'官方文章','ref_members'=>'成员文章','ref_contribute'=>'投稿',
  'ref_latest'=>'最新条目','ref_total_fmt'=>'%d 篇',
  'ref_empty_official'=>'官方类目与教程会从这里开始。',
  'ref_empty_members'=>'成员还没有发布文章。','ref_categories'=>'分类目录',
 ],
 'en' => [
  'home'=>'Linux Community','reg'=>'Register','login'=>'Log in','logout'=>'Log out',
  'name'=>'Username','pass'=>'Password','reg_btn'=>'Register','login_btn'=>'Log in',
  'to_login'=>'Have an account? Log in','to_reg'=>'No account? Register','hi'=>'Hi',
  'hp'=>'Leave this blank','err_name'=>'Only a-z 0-9 - _ are allowed',
  'err_name_len'=>'Username too long','err_dup'=>'Username taken',
  'err_pass'=>'Password too short','err_empty'=>'Fill in all fields',
  'err_bot'=>'Submission rejected','err_fast'=>'Too fast, try again in a moment',
  'err_limit'=>'Max 2 registrations per IP per hour','err_closed'=>'Registration closed',
  'err_badcred'=>'Wrong username or password','empty'=>'Nothing here yet','lang_other'=>'中文',
  'articles'=>'Articles','discuss'=>'Discussions','feed'=>'Feed','weekly'=>'Weekly',
  'new_article'=>'Write article','new_thread'=>'New discussion','search'=>'Search',
  'notices'=>'Notifications','profile'=>'Profile','star'=>'Star','like'=>'Like',
  'follow'=>'Follow','friend'=>'Add friend','reply'=>'Reply','quote'=>'Quote',
  'publish'=>'Publish','title'=>'Title','body'=>'Body','latest'=>'Latest','hot'=>'Hot',
  'official'=>'Official','my_star'=>'My Stars','settings'=>'Settings',
  'theme_dark'=>'Dark','theme_light'=>'Light','save'=>'Save','bio'=>'Bio',
  'joined'=>'Joined','followers'=>'Followers','following'=>'Following','friends'=>'Friends',
  'mutual'=>'Mutual','banned'=>'Banned','readonly'=>'Read only','deleted'=>'Content deleted',
  'solved'=>'Solved','closed'=>'Closed','pin'=>'Pin','featured'=>'Featured',
  'report'=>'Report','audit'=>'Audit log','admin'=>'Control','login_required'=>'Please log in',
  'not_found'=>'Not found','no_perm'=>'No permission','board'=>'Board','tags'=>'Tags',
  'views'=>'Views','replies'=>'Replies','last_week'=>'Last week Top','all_time'=>'Full ranking',
  'big_note'=>'Large article: saving and rotation may be slower','rename'=>'Rename',
  'old_name_keep'=>'Old name kept for 45 days','cool_down'=>'Cannot rename again for 45 days',
  'rename_once'=>'One free rename after registration','category'=>'Category',
  'new_cat'=>'New category','history'=>'History','rollback'=>'Rollback',
  'soft_deleted'=>'Deleted (visible to you only)','register_ok'=>'Registered. Please log in.',
  'logout_ok'=>'Logged out','saved'=>'Saved','starred'=>'Starred','liked'=>'Liked',
  'unstarred'=>'Star removed','friend_req'=>'Friend request','friend_sent'=>'Request sent',
  'friend_accept'=>'Accept','friend_ok'=>'You are now friends','notice_none'=>'No new notices',
  'mark_read'=>'Mark read','report_sent'=>'Report submitted','report_done'=>'Resolved',
  'search_ph'=>'Search titles, body, usernames',
  'weekly_note'=>'Star x3 + Like x2 + View x1, this week only',
  'sys_title'=>'Site control','reg_limit'=>'Registrations per hour','reg_switch'=>'Registration',
  'boards_manage'=>'Boards','badge_text'=>'Badge text','export'=>'Export raw .d',
  'audit_log'=>'Audit log','ban'=>'Ban','unban'=>'Unban','all'=>'All',
  'my_articles'=>'My articles','my_threads'=>'My discussions','recent_likes'=>'Recent likes',
  'by'=>'by','at'=>'at','to'=>'to','back'=>'Back','cancel'=>'Cancel','confirm'=>'Confirm',
  'edit'=>'Edit','delete'=>'Delete','move'=>'Move','add_cat'=>'Add subcategory',
  'official_root'=>'Official','user_root'=>'User articles','anonymous_tip'=>'Log in to interact',
  'dark_css'=>'Appearance','sessions'=>'Sessions',
  'more'=>'More','browse'=>'Browse','me_cap'=>'My stuff',
  'footer_desc'=>'A community for writing, discussing and sharing in Markdown.',
  'footer_note'=>'Files persist automatically · Fixed domain · Restored on every rotation',
  'md_product'=>'Rainbowcrr  Md Editor','md_outline'=>'Outline','md_words'=>'Words',
  'md_lines'=>'Lines','md_chars'=>'Chars','md_saved'=>'Draft saved','md_edit'=>'Edit',
  'md_preview'=>'Preview','md_publish'=>'Publish','md_untitled'=>'Untitled',
  'md_title_ph'=>'Enter a title',
  'md_body_ph'=>'Start writing… Markdown: # heading, **bold**, `code`, > quote, - list, ``` fenced code, | table |, - [ ] task',
  'md_group_text'=>'Text','md_group_block'=>'Block','md_group_insert'=>'Insert',
  'md_h1'=>'H1','md_h2'=>'H2','md_h3'=>'H3','md_bold'=>'Bold','md_italic'=>'Italic',
  'md_strike'=>'Strike','md_code'=>'Code','md_pre'=>'Code block','md_quote'=>'Quote',
  'md_ul'=>'List','md_ol'=>'Numbered','md_task'=>'Task','md_link'=>'Link','md_img'=>'Image',
  'md_table'=>'Table','md_hr'=>'Divider','md_at'=>'Mention','md_undo'=>'Undo','md_redo'=>'Redo',
  'md_zoom'=>'100%','md_lang'=>'English','md_read'=>'About','md_min'=>'min',
  'stats_members'=>'Members','stats_today'=>'New today','hot_tags'=>'Hot tags',
  'active_users'=>'Active authors','quick'=>'Shortcuts','pinned_area'=>'Pinned',
  'state'=>'State','open'=>'Open',
  'ref_sub'=>'A technical reference written in Markdown and organized by category.',
  'ref_items'=>'entries','ref_groups'=>'categories','ref_subgroups'=>'subcategories',
  'ref_tags'=>'tags','ref_words'=>'chars','ref_updated'=>'Last updated',
  'ref_official'=>'Official','ref_members'=>'Members','ref_contribute'=>'Write',
  'ref_latest'=>'Latest entries','ref_total_fmt'=>'%d entries',
  'ref_empty_official'=>'Official categories and guides will appear here.',
  'ref_empty_members'=>'No member articles yet.','ref_categories'=>'Categories',
 ],
];
$L = 'zh';
if (isset($_GET['lang']) && in_array($_GET['lang'], ['zh','en'], true)) {
    $L = $_GET['lang'];
    setcookie('cmty_lang', $L, cookie_opts(time() + 31536000));
    $_COOKIE['cmty_lang'] = $L;
} elseif (isset($_COOKIE['cmty_lang']) && in_array($_COOKIE['cmty_lang'], ['zh','en'], true)) {
    $L = $_COOKIE['cmty_lang'];
}
function t(string $k): string { global $T, $L; return $T[$L][$k] ?? $k; }
function cookie_opts(int $exp): array {
    $secure = (($_SERVER['HTTP_X_FORWARDED_PROTO'] ?? '') === 'https')
           || (($_SERVER['HTTPS'] ?? '') === 'on');
    return ['expires'=>$exp, 'path'=>'/', 'secure'=>$secure,
            'httponly'=>true, 'samesite'=>'Lax'];
}
function lang_url(string $to): string {
    $uri = strtok((string)($_SERVER['REQUEST_URI'] ?? '/'), '?') ?: '/';
    $qs = $_GET; unset($qs['lang']); $qs['lang'] = $to;
    return $uri . '?' . http_build_query($qs);
}
$THEME = (isset($_COOKIE['cmty_theme']) && $_COOKIE['cmty_theme'] === 'dark') ? 'dark' : 'light';
if (isset($_GET['theme']) && in_array($_GET['theme'], ['dark','light'], true)) {
    $THEME = $_GET['theme'];
    setcookie('cmty_theme', $THEME, cookie_opts(time() + 31536000));
    $_COOKIE['cmty_theme'] = $THEME;
}

/* ---------- 真实 IP / 当前用户 / 权限 ---------- */
function client_ip(): string {
    foreach (['HTTP_CF_CONNECTING_IP','HTTP_X_REAL_IP','HTTP_X_FORWARDED_FOR'] as $k) {
        if (!empty($_SERVER[$k])) {
            $v = trim(explode(',', (string)$_SERVER[$k])[0]);
            if ($v !== '') return $v;
        }
    }
    return (string)($_SERVER['REMOTE_ADDR'] ?? '0.0.0.0');
}
function ip_hash(): string { return substr(hash('sha256', client_ip()), 0, 16); }
function cur_user(): ?string {
    if (empty($_COOKIE['cmty_sid'])) return null;
    $sid = (string)$_COOKIE['cmty_sid'];
    if (!preg_match('/^[a-f0-9]{48}$/', $sid)) return null;
    global $SESSIONS_F, $CFG;
    $s = D($SESSIONS_F);
    if (!isset($s[$sid])) return null;
    if ((int)($s[$sid]['at'] ?? 0) + (int)$CFG['session_ttl'] < time()) return null;
    return (string)$s[$sid]['user'];
}
$ME = cur_user();
function is_admin(?string $u = null): bool {
    global $ME, $USERS_F, $ADMINS_F;
    static $cache = [];
    $u = $u ?? $ME;
    if ($u === null) return false;
    if (array_key_exists($u, $cache)) return $cache[$u];
    $users = D($USERS_F);
    $adm   = D($ADMINS_F);
    /* 两处都对上才算超管 */
    $cache[$u] = (($users[$u]['role'] ?? '') === 'superadmin')
              && (($adm[$u] ?? 0) === 1);
    return $cache[$u];
}
function is_banned(?string $u = null): bool {
    global $ME, $USERS_F;
    $u = $u ?? $ME;
    if ($u === null) return false;
    $users = D($USERS_F);
    return (bool)($users[$u]['banned'] ?? false);
}
function can_interact(): bool {
    global $ME;
    return $ME !== null && !is_banned();
}
function need_login(): void {
    global $ME;
    if ($ME === null) { header('Location: /login?next=' . rawurlencode((string)($_SERVER['REQUEST_URI'] ?? '/')), true, 302); exit; }
}
function avatar(string $name): string {
    $c = ['#0969da','#8250df','#1a7f37','#bf8700','#cf222e','#0550ae','#6e7781','#3d2b56'];
    return $c[hexdec(substr(md5($name), 0, 2)) % count($c)];
}

/* ---------- 表单防护：蜜罐 + 服务端 token 表 ---------- */
function form_token(): string {
    global $REG_F, $CFG;
    $r = D($REG_F);
    $tk = rid(16);
    $r['_tk'][$tk] = time();
    /* 顺手清过期 token */
    foreach (($r['_tk'] ?? []) as $k => $v) {
        if ((int)$v + (int)$CFG['token_ttl'] < time()) unset($r['_tk'][$k]);
    }
    W($REG_F, $r);
    return $tk;
}
function form_check(string $tk, bool $consume = true): bool {
    global $REG_F, $CFG;
    if ($tk === '') return false;
    $r = D($REG_F);
    if (!isset($r['_tk'][$tk])) return false;
    if ((int)$r['_tk'][$tk] + (int)$CFG['token_ttl'] < time()) return false;
    if ((int)$r['_tk'][$tk] > time() - (int)$CFG['min_form_seconds']) return false;
    if ($consume) { unset($r['_tk'][$tk]); W($REG_F, $r); }
    return true;
}
function honeypot_ok(): bool {
    return !isset($_POST['website']) || trim((string)$_POST['website']) === '';
}

/* ---------- 审计 / 通知 / 周榜增量 ---------- */
function audit(string $act, string $target = '', string $extra = ''): void {
    global $AUDIT_F, $ME;
    $a = D($AUDIT_F);
    $a[rid(8)] = ['act'=>$act, 'by'=>$ME ?? 'anon', 'target'=>$target,
                  'extra'=>$extra, 'at'=>time(), 'ip'=>ip_hash()];
    if (count($a) > 5000) { $a = array_slice($a, -5000, null, true); }
    W($AUDIT_F, $a);
}
function notify(string $to, string $kind, string $text, string $link = ''): void {
    global $NOTICES_F;
    if ($to === '' || $to === ($GLOBALS['ME'] ?? null)) return;
    $n = D($NOTICES_F);
    $n[rid(8)] = ['to'=>$to, 'kind'=>$kind, 'text'=>$text,
                  'link'=>$link, 'at'=>time(), 'read'=>0];
    if (count($n) > 4000) { $n = array_slice($n, -4000, null, true); }
    W($NOTICES_F, $n);
}
function weekly_add(string $id, string $kind, string $field, int $delta = 1): void {
    global $WEEKLY_F;
    $w = [];
    if (file_exists($WEEKLY_F)) {
        $j = json_decode((string)file_get_contents($WEEKLY_F), true);
        if (is_array($j)) $w = $j;
    }
    $w['items'][$id][$field] = (int)($w['items'][$id][$field] ?? 0) + $delta;
    $w['items'][$id]['kind'] = $kind;
    $w['updated'] = time();
    @file_put_contents($WEEKLY_F, json_encode($w, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES),
                       LOCK_EX);
}
function view_once(string $id, string $kind): void {
    global $VIEWS_F, $ME;
    $key = $ME !== null ? 'u:' . $ME : 'i:' . ip_hash();
    $v = D($VIEWS_F);
    $k = $id . '|' . $key;
    if (isset($v[$k]) && (int)$v[$k] + 86400 > time()) return;
    $v[$k] = time();
    if (count($v) > 20000) { $v = array_slice($v, -20000, null, true); }
    W($VIEWS_F, $v);
    weekly_add($id, $kind, 'view', 1);
}
function meta_get(string $k, string $default = ''): string {
    global $META_F;
    $m = D($META_F);
    return (string)($m[$k] ?? $default);
}
function meta_set(string $k, string $v): void {
    global $META_F;
    $m = D($META_F);
    $m[$k] = $v;
    W($META_F, $m);
}
function sys_path(): string {
    global $CFG;
    $p = meta_get('sys_path', $CFG['sys_path']);
    return $p !== '' ? $p : $CFG['sys_path'];
}
function at_mentions(string $body, string $link): void {
    if (preg_match_all('/@([a-z0-9_-]{1,32})/i', $body, $m)) {
        global $USERS_F;
        $u = D($USERS_F);
        foreach (array_unique($m[1]) as $name) {
            if (isset($u[$name])) notify($name, 'mention', '有人在内容里 @ 了你', $link);
        }
    }
}
