<?php
declare(strict_types=1);
/* community/actions.php —— 全部写操作。返回重定向目标或 null。 */

function redirect(string $to): void {
    /* 文章 / 讨论保存成功：下发一次性标记，让前端清掉「提交中」的草稿。
       只在详情页匹配时下发；失败路径不会走到这里，草稿得以保留。 */
    if (preg_match('#^/(a|t)/[A-Za-z0-9_-]+/?$#', $to)) {
        @setcookie('lc_draft_flush', '1', [
            'expires'  => time() + 120,
            'path'     => '/',
            'secure'   => true,
            'httponly' => false,
            'samesite' => 'Lax',
        ]);
    }
    header('Location: ' . $to, true, 302); exit;
}
function post_str(string $k, int $max = 0): string {
    $v = trim((string)($_POST[$k] ?? ''));
    if ($max > 0 && mb_strlen($v) > $max) $v = mb_substr($v, 0, $max);
    return $v;
}
function guard_post(): bool {
    return honeypot_ok() && form_check((string)($_POST['tk'] ?? ''));
}
function need_post_ok(): void {
    if ($_SERVER['REQUEST_METHOD'] !== 'POST' || !guard_post()) {
        ui_msg_h(t('err_bot')); exit;
    }
}
function ui_msg_h(string $s): void {
    ui_head('Error'); ui_msg($s); ui_foot();
}

function handle_post(): ?string {
    global $ME, $USERS_F, $REG_F, $SESSIONS_F, $OPEN_F, $ADMINS_F, $CFG, $BOARDS_F;

    $uri = strtok((string)($_SERVER['REQUEST_URI'] ?? '/'), '?') ?: '/';
    if ($_SERVER['REQUEST_METHOD'] !== 'POST') return null;

    /* ---------- 注册 ---------- */
    if ($uri === '/register') {
        if (!honeypot_ok()) { ui_msg_h(t('err_bot')); exit; }
        $tk = (string)($_POST['tk'] ?? '');
        if (!form_check($tk)) { ui_msg_h(t('err_fast')); exit; }
        if (!file_exists($OPEN_F) || trim((string)file_get_contents($OPEN_F)) === '0') {
            ui_msg_h(t('err_closed')); exit;
        }
        $name = post_str('name'); $pass = (string)($_POST['pass'] ?? '');
        if ($name === '' || $pass === '') { ui_msg_h(t('err_empty')); exit; }
        if (!preg_match('/^[a-z0-9_-]+$/', $name)) { ui_msg_h(t('err_name')); exit; }
        if (mb_strlen($name) > $CFG['name_max_len']) { ui_msg_h(t('err_name_len')); exit; }
        if (mb_strlen($pass) < $CFG['pass_min_len']) { ui_msg_h(t('err_pass')); exit; }
        $u = D($USERS_F);
        if (isset($u[$name])) { ui_msg_h(t('err_dup')); exit; }   /* 失败不计数 */
        $r = D($REG_F); $ip = ip_hash(); $hour = intdiv(time(), 3600);
        $rk = 'h|' . $ip . '|' . $hour;
        $limit = (int)meta_get('reg_limit', (string)$CFG['reg_per_ip_per_hour']);
        if ((int)($r[$rk] ?? 0) >= $limit) { ui_msg_h(t('err_limit')); exit; }
        /* 到这里才算一次成功，才 +1 */
        $u[$name] = ['hash'=>password_hash($pass, PASSWORD_BCRYPT), 'at'=>time(),
                     'ip'=>$ip, 'role'=>'user', 'banned'=>0, 'bio'=>'',
                     'rename_used'=>0, 'rename_at'=>0, 'alias'=>[]];
        W($USERS_F, $u);
        $r[$rk] = (int)($r[$rk] ?? 0) + 1;
        W($REG_F, $r);
        @mkdir($GLOBALS['ART_DIR'] . '/users/' . $name, 0700, true);
        audit('register', $name);
        redirect('/login?ok=1');
    }

    /* ---------- 登录（不限次、不限 IP、无验证码） ---------- */
    if ($uri === '/login') {
        if (!guard_post()) { ui_msg_h(t('err_bot')); exit; }
        $name = post_str('name'); $pass = (string)($_POST['pass'] ?? '');
        $u = D($USERS_F);
        if (!isset($u[$name]) || !password_verify($pass, (string)$u[$name]['hash'])) {
            ui_msg_h(t('err_badcred')); exit;
        }
        $sid = rid(24);
        $s = D($SESSIONS_F);
        $s[$sid] = ['user'=>$name, 'at'=>time()];
        W($SESSIONS_F, $s);
        setcookie('cmty_sid', $sid, cookie_opts(time() + (int)$CFG['session_ttl']));
        $_COOKIE['cmty_sid'] = $sid;
        $ME = $name;
        $next = (string)($_GET['next'] ?? '/');
        if (!str_starts_with($next, '/') || str_starts_with($next, '//')) $next = '/';
        redirect($next);
    }

    if ($uri === '/logout') {
        $sid = (string)($_COOKIE['cmty_sid'] ?? '');
        if ($sid !== '') { $s = D($SESSIONS_F); unset($s[$sid]); W($SESSIONS_F, $s); }
        setcookie('cmty_sid', '', cookie_opts(time() - 3600));
        redirect('/?bye=1');
    }

    /* ---------- 以下全部要求登录 ---------- */
    if ($ME === null) { need_login(); }
    if (!guard_post()) { ui_msg_h(t('err_bot')); exit; }
    if (!can_interact() && !is_admin()) { ui_msg_h(t('readonly')); exit; }

    /* 类目新建 */
    if ($uri === '/cat/new') {
        $root = post_str('root'); $parent = post_str('parent');
        if ($root !== 'official') $root = 'users:' . $ME;
        if (!cat_can_manage($root)) { ui_msg_h(t('no_perm')); exit; }
        $id = cat_new($parent, $root, post_str('name', 60));
        redirect('/cat/new?root=' . rawurlencode($root) . '&parent=' . rawurlencode($parent));
    }

    /* 文章 */
    if ($uri === '/a/new') {
        $title = post_str('title', 200); $body = (string)($_POST['body'] ?? '');
        $cat = post_str('cat'); $root = post_str('root');
        $badge = (int)($_POST['badge'] ?? 0) === 1;
        if ($title === '' || $body === '') { ui_msg_h(t('err_empty')); exit; }
        if ($root === 'official' && !is_admin()) { ui_msg_h(t('no_perm')); exit; }
        if ($root !== 'official') $root = 'users:' . $ME;
        if ($badge && !is_admin()) $badge = false;
        if ($cat !== '') { $cd = cat_get($cat); if (!$cd || ($cd['root'] ?? '') !== $root) $cat = ''; }
        $id = art_new($title, $body, $cat, $root, $badge, $ME);
        at_mentions($body, '/a/' . $id);
        redirect('/a/' . $id);
    }
    if (preg_match('#^/a/(a_[a-f0-9]+)/edit$#', $uri, $m)) {
        $a = art_get($m[1]);
        if (!$a || (($a['by'] ?? '') !== $ME && !is_admin())) { ui_msg_h(t('no_perm')); exit; }
        art_write($a, (string)($_POST['body'] ?? ''), true);
        $a['title'] = post_str('title', 200);
        $a['badge'] = is_admin() && (int)($_POST['badge'] ?? 0) === 1 ? 1 : (int)($a['badge'] ?? 0);
        $a['edited'] = time(); art_put($a);
        audit('article_edit', $a['id']);
        redirect('/a/' . $a['id']);
    }
    if ($uri === '/act/rollback') {
        $id = post_str('id'); $file = post_str('file');
        $a = art_get($id);
        if (!$a || (($a['by'] ?? '') !== $ME && !is_admin())) { ui_msg_h(t('no_perm')); exit; }
        $hs = art_history($id);
        $hit = null;
        foreach ($hs as $f) if (basename($f) === basename($file)) { $hit = $f; break; }
        if ($hit !== null && is_file($hit)) {
            art_write($a, (string)file_get_contents($hit), true);
            $a['edited'] = time(); art_put($a);
            audit('rollback', $id, basename($hit));
        }
        redirect('/a/' . $id . '/history');
    }

    /* 讨论 */
    if ($uri === '/t/new') {
        $title = post_str('title', 200); $body = (string)($_POST['body'] ?? '');
        $board = post_str('board'); $tags = array_slice(array_filter(
            array_map('trim', explode(',', post_str('tags', 200)))), 0, 8);
        if ($title === '' || $body === '') { ui_msg_h(t('err_empty')); exit; }
        if (!isset(boards()[$board])) $board = array_key_first(boards());
        $id = th_new($title, $body, (string)$board, $tags, $ME);
        at_mentions($body, '/t/' . $id);
        redirect('/t/' . $id);
    }
    if (preg_match('#^/t/(t_[a-f0-9]+)/edit$#', $uri, $m)) {
        $x = th_get($m[1]);
        if (!$x || (($x['by'] ?? '') !== $ME && !is_admin())) { ui_msg_h(t('no_perm')); exit; }
        $x['title'] = post_str('title', 200);
        $x['body'] = (string)($_POST['body'] ?? '');
        $x['tags'] = array_slice(array_filter(array_map('trim',
            explode(',', post_str('tags', 200)))), 0, 8);
        $x['edited'] = time(); th_put($x);   /* 不可改板块 */
        audit('thread_edit', $x['id']);
        redirect('/t/' . $x['id']);
    }

    /* 回帖（文章与讨论共用） */
    if ($uri === '/act/reply') {
        $obj = post_str('obj', 64); $body = (string)($_POST['body'] ?? '');
        $quote = post_str('quote', 3000);
        if ($body === '' || mb_strlen($body) > 6000 || $obj === '') { ui_msg_h(t('err_empty')); exit; }
        $rec = obj_rec($obj);
        if (!$rec || ($rec['deleted'] ?? 0)) { ui_msg_h(t('not_found')); exit; }
        if (($rec['state'] ?? 'open') !== 'open' && !is_admin()) { ui_msg_h(t('closed')); exit; }
        rep_add($obj, $body, $quote, $ME);
        redirect(obj_link($obj));
    }

    /* Star / Like / 关注 / 好友 */
    if ($uri === '/act/star' || $uri === '/act/like') {
        $obj = post_str('obj', 64);
        interact_toggle($obj, $uri === '/act/star' ? 'star' : 'like');
        redirect((string)($_POST['back'] ?? '/'));
    }
    if ($uri === '/act/follow') {
        follow_toggle(post_str('to'));
        redirect('/u/' . rawurlencode(post_str('to')));
    }
    if ($uri === '/act/friend') {
        friend_action(post_str('to'), post_str('do'));
        redirect('/u/' . rawurlencode(post_str('to')));
    }
    if ($uri === '/act/report') {
        report_add(post_str('obj', 64), post_str('cat'), post_str('reason', 500));
        redirect((string)($_POST['back'] ?? '/') . '?reported=1');
    }
    if ($uri === '/act/state') {
        $obj = post_str('obj', 64); $rec = obj_rec($obj);
        if ($rec && (($rec['by'] ?? '') === $ME || is_admin())) {
            $v = post_str('val');
            $rec['state'] = in_array($v, ['solved','closed'], true) ? $v : 'open';
            obj_rec_put($obj, $rec); audit('state', $obj, $v);
        }
        redirect(obj_link($obj));
    }
    if ($uri === '/act/move') {
        $id = post_str('id'); $cat = post_str('cat'); $a = art_get($id);
        if ($a && (($a['by'] ?? '') === $ME || is_admin())) {
            $cd = cat_get($cat);
            if ($cd && ($cd['root'] ?? '') === ($a['root'] ?? '')) {
                $body = art_read_safe($a);
                @unlink(art_file($a));
                $a['cat'] = $cat; art_put($a);
                art_write($a, $body, false);
                cat_mkdir($cat);
                audit('article_move', $id, $cat);
            }
        }
        redirect('/a/' . $id);
    }
    if (in_array($uri, ['/act/pin','/act/featured','/act/soft'], true)) {
        $obj = post_str('obj', 64); $rec = obj_rec($obj);
        $owner = (string)($rec['by'] ?? '');
        if ($uri === '/act/soft') {
            if (!$rec || ($owner !== $ME && !is_admin())) { ui_msg_h(t('no_perm')); exit; }
        } elseif (!is_admin()) {
            ui_msg_h(t('no_perm')); exit;
        }
        if ($rec) {
            $f = ['/act/pin'=>'pinned', '/act/featured'=>'featured', '/act/soft'=>'deleted'][$uri];
            $rec[$f] = (int)($_POST['val'] ?? 0);
            obj_rec_put($obj, $rec); audit($f, $obj, (string)$rec[$f]);
        }
        redirect((string)($_POST['back'] ?? obj_link($obj)));
    }
    if ($uri === '/notices/read') {
        $n = D($GLOBALS['NOTICES_F']);
        foreach ($n as $k => $v) if (($v['to'] ?? '') === $ME) $n[$k]['read'] = 1;
        W($GLOBALS['NOTICES_F'], $n);
        redirect('/notices');
    }

    /* 个人资料 / 改名 */
    if ($uri === '/u/edit') {
        $u = D($USERS_F); $u[$ME]['bio'] = post_str('bio', 500);
        W($USERS_F, $u); redirect('/u/' . rawurlencode($ME));
    }
    if ($uri === '/u/rename') {
        $new = post_str('new');
        if (!preg_match('/^[a-z0-9_-]+$/', $new) || mb_strlen($new) > $CFG['name_max_len']) {
            ui_msg_h(t('err_name')); exit;
        }
        $u = D($USERS_F);
        if (isset($u[$new])) { ui_msg_h(t('err_dup')); exit; }
        if ((int)($u[$ME]['rename_used'] ?? 0) === 0) {
            /* 首次免费改，无期限；改完起 45 天冷却 */
            $ok = rename_user($ME, $new);
            if (!$ok) { ui_msg_h(t('err_bot')); exit; }
            $u = D($USERS_F);
            $u[$new]['rename_used'] = 1; $u[$new]['rename_at'] = time();
            W($USERS_F, $u);
            audit('rename', $ME . '->' . $new);
            redirect('/u/' . rawurlencode($new));
        }
        if (time() - (int)($u[$ME]['rename_at'] ?? 0) < 45 * 86400) {
            ui_msg_h(t('cool_down')); exit;
        }
        $ok = rename_user($ME, $new);
        if (!$ok) { ui_msg_h(t('err_bot')); exit; }
        $u = D($USERS_F); $u[$new]['rename_at'] = time(); W($USERS_F, $u);
        audit('rename', $ME . '->' . $new);
        redirect('/u/' . rawurlencode($new));
    }

    /* ---------- 超管后台（隐藏路径，非超管 404） ---------- */
    if ($uri === sys_path()) {
        if (!is_admin()) { http_response_code(404); ui_head('404'); ui_msg(t('not_found')); ui_foot(); exit; }
        $do = post_str('do');
        if ($do === 'boards') {
            $b = D($BOARDS_F); $name = post_str('name');
            if ($name !== '') { $b['b_' . rid(3)] = ['name'=>$name, 'en'=>$name,
                'sort'=>count($b) + 1, 'deleted'=>0]; W($BOARDS_F, $b); }
            audit('boards');
        } elseif ($do === 'board_del') {
            $b = D($BOARDS_F); $id = post_str('id');
            if (isset($b[$id])) { $b[$id]['deleted'] = 1; W($BOARDS_F, $b); }
            audit('board_del', $id);
        } elseif ($do === 'ban' || $do === 'unban') {
            $u = D($USERS_F); $who = post_str('who');
            if (isset($u[$who]) && $who !== 'admin') {
                $u[$who]['banned'] = $do === 'ban' ? 1 : 0; W($USERS_F, $u);
            }
            audit($do, $who);
        } elseif ($do === 'profile') {
            $u = D($USERS_F); $who = post_str('who');
            if (isset($u[$who])) { $u[$who]['bio'] = post_str('bio', 500); W($USERS_F, $u); }
            audit('profile_edit', $who);
        } elseif ($do === 'limit') {
            meta_set('reg_limit', (string)max(0, min(100, (int)post_str('val'))));
            audit('reg_limit', post_str('val'));
        } elseif ($do === 'reg_switch') {
            @file_put_contents($OPEN_F, post_str('val') === '1' ? '1' : '0', LOCK_EX);
            audit('reg_switch', post_str('val'));
        } elseif ($do === 'badge') {
            meta_set('badge_text', post_str('val', 40));
            audit('badge_text');
        } elseif ($do === 'sys_path') {
            $p = post_str('val', 40);
            if (preg_match('#^/[a-z0-9/_-]{2,40}$#', $p)) { meta_set('sys_path', $p); audit('sys_path', $p); }
        } elseif ($do === 'pin' || $do === 'featured' || $do === 'soft' || $do === 'state') {
            $obj = post_str('obj', 64); $rec = obj_rec($obj);
            if ($rec) {
                if ($do === 'pin')      $rec['pinned']   = (int)($_POST['val'] ?? 0);
                if ($do === 'featured') $rec['featured'] = (int)($_POST['val'] ?? 0);
                if ($do === 'soft')     $rec['deleted']  = (int)($_POST['val'] ?? 0);
                if ($do === 'state')    $rec['state']    = post_str('val') === 'solved' ? 'solved' : (post_str('val') === 'closed' ? 'closed' : 'open');
                obj_rec_put($obj, $rec); audit($do, $obj);
            }
        } elseif ($do === 'report') {
            report_resolve(post_str('key'), post_str('val'));
        }
        redirect(sys_path());
    }
    return null;
}

/* 改名：全量迁移文章树、索引、引用、@、旧名 301 保护 45 天 */
function rename_user(string $old, string $new): bool {
    global $USERS_F, $SESSIONS_F, $ART_DIR;
    $u = D($USERS_F);
    if (!isset($u[$old]) || isset($u[$new])) return false;
    $u[$new] = $u[$old]; unset($u[$old]);
    $u[$new]['alias'][] = ['name'=>$old, 'until'=>time() + 45 * 86400];
    W($USERS_F, $u);
    /* 会话 */
    $s = D($SESSIONS_F);
    foreach ($s as $k => $v) if (($v['user'] ?? '') === $old) $s[$k]['user'] = $new;
    W($SESSIONS_F, $s);
    /* 文章真实树 */
    $src = $ART_DIR . '/users/' . $old; $dst = $ART_DIR . '/users/' . $new;
    if (is_dir($src)) { @mkdir(dirname($dst), 0700, true); @rename($src, $dst); }
    /* 索引署名 + 类目 root */
    $a = art_index();
    foreach ($a as $id => $v) {
        if (($v['by'] ?? '') === $old) $a[$id]['by'] = $new;
        if (($v['root'] ?? '') === 'users:' . $old) $a[$id]['root'] = 'users:' . $new;
    }
    art_save_index($a);
    $c = D($GLOBALS['CATS_F']);
    foreach ($c as $id => $v) {
        if (($v['root'] ?? '') === 'users:' . $old) $c[$id]['root'] = 'users:' . $new;
        if (($v['by'] ?? '') === $old) $c[$id]['by'] = $new;
    }
    W($GLOBALS['CATS_F'], $c);
    $x = th_index();
    foreach ($x as $id => $v) if (($v['by'] ?? '') === $old) $x[$id]['by'] = $new;
    th_save($x);
    $r = rep_all();
    foreach ($r as $k => $v) {
        if (($v['by'] ?? '') === $old) $r[$k]['by'] = $new;
        $r[$k]['quote'] = str_replace('@' . $old, '@' . $new, (string)($v['quote'] ?? ''));
    }
    W($GLOBALS['REPLIES_F'], $r);
    /* 关注 / 好友 / Star / Like / 通知 */
    foreach ([$GLOBALS['FOLLOWS_F'], $GLOBALS['FRIENDS_F'], $GLOBALS['STARS_F'], $GLOBALS['LIKES_F']] as $f) {
        $d = D($f); $nd = [];
        foreach ($d as $k => $v) {
            $k2 = preg_replace('/(^|\|)' . preg_quote($old, '/') . '(\||$)/', '$1' . $new . '$2', $k);
            $nd[$k2] = $v;
        }
        W($f, $nd);
    }
    $n = D($GLOBALS['NOTICES_F']);
    foreach ($n as $k => $v) if (($v['to'] ?? '') === $old) $n[$k]['to'] = $new;
    W($GLOBALS['NOTICES_F'], $n);
    return true;
}
function art_read_safe(array $a): string {
    /* 移动类目时文件已被删，先从历史里找最近一版兜底 */
    $body = art_read($a);
    if ($body !== '') return $body;
    $hs = art_history($a['id']);
    return $hs ? (string)file_get_contents($hs[0]) : '';
}
