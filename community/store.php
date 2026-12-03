<?php
declare(strict_types=1);
/* community/store.php —— 内容存取。全部落 /var/www/community-data（加密保险箱目录）。 */

function init_store(): void {
    global $BOARDS_F, $ART_DIR;
    $b = D($BOARDS_F);
    if (count($b) === 0) {
        foreach (['综合','求助','教程反馈','灌水'] as $i => $n) {
            $b['b' . ($i + 1)] = ['name'=>$n, 'en'=>['General','Help','Tutorial feedback','Off-topic'][$i],
                                  'sort'=>$i + 1, 'deleted'=>0];
        }
        W($BOARDS_F, $b);
    }
    foreach ([$ART_DIR . '/official', $ART_DIR . '/users'] as $d) {
        if (!is_dir($d)) @mkdir($d, 0700, true);
    }
}

function boards(bool $all = false): array {
    $b = D($GLOBALS['BOARDS_F']);
    $out = [];
    foreach ($b as $id => $v) {
        if (!$all && ($v['deleted'] ?? 0)) continue;
        $out[$id] = $v;
    }
    uasort($out, fn($a, $c) => (int)($a['sort'] ?? 0) <=> (int)($c['sort'] ?? 0));
    return $out;
}
function board_name(string $id): string {
    global $L;
    $b = D($GLOBALS['BOARDS_F']);
    if (!isset($b[$id])) return '?';
    return $L === 'en' ? (string)($b[$id]['en'] ?? $b[$id]['name']) : (string)$b[$id]['name'];
}

/* ---------- 类目树 ---------- */
function cat_get(string $id): array { $c = D($GLOBALS['CATS_F']); return $c[$id] ?? []; }
function cat_children(string $parent, string $root): array {
    $c = D($GLOBALS['CATS_F']);
    $out = [];
    foreach ($c as $id => $v) {
        if (($v['parent'] ?? '') === $parent && ($v['root'] ?? '') === $root
            && !($v['deleted'] ?? 0)) $out[$id] = $v;
    }
    return $out;
}
function cat_can_manage(string $root): bool {
    global $ME;
    if ($ME === null) return false;
    if ($root === 'official') return is_admin();
    return $root === 'users:' . $ME;
}
function cat_new(string $parent, string $root, string $name): string {
    $name = trim($name);
    if ($name === '' || mb_strlen($name) > 60) return '';
    if (!cat_can_manage($root)) return '';
    $c = D($GLOBALS['CATS_F']);
    $id = 'cat_' . rid(4);
    $c[$id] = ['name'=>$name, 'parent'=>$parent, 'root'=>$root,
               'by'=>$GLOBALS['ME'], 'at'=>time(), 'deleted'=>0];
    W($GLOBALS['CATS_F'], $c);
    cat_mkdir($id);
    audit('cat_new', $id, $name);
    return $id;
}
function cat_path_ids(string $id): array {
    $c = D($GLOBALS['CATS_F']);
    $out = []; $guard = 0;
    while ($id !== '' && isset($c[$id]) && $guard++ < 30) {
        array_unshift($out, $id);
        $id = (string)($c[$id]['parent'] ?? '');
    }
    return $out;
}
function cat_rel_path(string $id, string $root): string {
    $ids = cat_path_ids($id);
    $base = $root === 'official' ? 'official' : 'users/' . substr($root, 6);
    return $base . ($ids ? '/' . implode('/', $ids) : '');
}
function cat_mkdir(string $id): void {
    global $ART_DIR;
    $c = D($GLOBALS['CATS_F']);
    if (!isset($c[$id])) return;
    $rel = cat_rel_path($id, (string)$c[$id]['root']);
    $dir = $ART_DIR . '/' . $rel;
    if (!is_dir($dir)) @mkdir($dir, 0700, true);
}
function cat_crumbs(string $id, string $root, string $baseUrl = '/'): string {
    global $L;
    $c = D($GLOBALS['CATS_F']);
    $parts = [];
    $rootName = $root === 'official' ? t('official_root') : t('user_root');
    $parts[] = '<a href="' . h($baseUrl) . '">' . h($rootName) . '</a>';
    foreach (cat_path_ids($id) as $x) {
        $parts[] = '<a href="' . h($baseUrl . '?cat=' . rawurlencode($x)) . '">' .
                   h((string)($c[$x]['name'] ?? '?')) . '</a>';
    }
    return '<div class="gh-crumbs">' . implode(' <span class="gh-sep">/</span> ', $parts) . '</div>';
}

/* ---------- 文章 ---------- */
function art_index(): array { return D($GLOBALS['ARTICLES_F']); }
function art_save_index(array $a): void { W($GLOBALS['ARTICLES_F'], $a); }
function art_rel(array $a): string {
    $root = (string)($a['root'] ?? 'users:' . ($a['by'] ?? ''));
    return cat_rel_path((string)($a['cat'] ?? ''), $root) . '/' . $a['id'] . '.md';
}
function art_file(array $a): string { return $GLOBALS['ART_DIR'] . '/' . art_rel($a); }
function art_read(array $a): string {
    $f = art_file($a);
    return is_file($f) ? (string)file_get_contents($f) : '';
}
function art_write(array $a, string $body, bool $history = true): void {
    global $ART_DIR, $HIST_DIR;
    $rel = art_rel($a);
    $f = $ART_DIR . '/' . $rel;
    $dir = dirname($f);
    if (!is_dir($dir)) @mkdir($dir, 0700, true);
    if ($history && is_file($f)) {
        $old = (string)file_get_contents($f);
        if ($old !== $body) {
            $hdir = $HIST_DIR . '/' . $a['id'];
            if (!is_dir($hdir)) @mkdir($hdir, 0700, true);
            $hs = glob($hdir . '/*.md') ?: [];
            sort($hs);
            @file_put_contents($hdir . '/' . time() . '_' . rid(3) . '.md', $old, LOCK_EX);
            $hs = glob($hdir . '/*.md') ?: [];
            sort($hs);
            while (count($hs) > 10) { @unlink(array_shift($hs)); }
        }
    }
    @file_put_contents($f, $body, LOCK_EX);
    /* 发布即生成 HTML：Markdown 源与渲染结果同目录并存，源是唯一真源。
       前台 /a/<id> 直接读这份 .html，不再每次请求重新解析。 */
    $hf = preg_replace('/\.md$/', '.html', $f);
    @file_put_contents((string)$hf, md_render($body), LOCK_EX);
}
function art_html_file(array $a): string {
    return preg_replace('/\.md$/', '.html', art_file($a)) ?: '';
}
function art_html(array $a): string {
    $f = art_html_file($a);
    if (is_file($f)) return (string)file_get_contents($f);
    /* 旧文章没有 .html（或还原自旧快照）时实时渲染兜底，并顺手补齐 */
    $out = md_render(art_read($a));
    if ($out !== '') @file_put_contents($f, $out, LOCK_EX);
    return $out;
}
function art_history(string $id): array {
    $hdir = $GLOBALS['HIST_DIR'] . '/' . $id;
    $hs = glob($hdir . '/*.md') ?: [];
    rsort($hs);
    return array_slice($hs, 0, 10);
}
function art_new(string $title, string $body, string $cat, string $root, bool $badge, string $by): string {
    $a = art_index();
    $id = 'a_' . rid(6);
    $rec = ['id'=>$id, 'title'=>$title, 'by'=>$by, 'at'=>time(), 'cat'=>$cat,
            'root'=>$root, 'badge'=>$badge ? 1 : 0, 'deleted'=>0,
            'star'=>0, 'like'=>0, 'views'=>0, 'replies'=>0, 'edited'=>0,
            'pinned'=>0, 'featured'=>0];
    $a[$id] = $rec;
    art_save_index($a);
    art_write($rec, $body, false);
    weekly_add($id, 'article', 'view', 0);
    audit('article_new', $id, $title);
    return $id;
}
function art_get(string $id): array { $a = art_index(); return $a[$id] ?? []; }
function art_put(array $rec): void { $a = art_index(); $a[$rec['id']] = $rec; art_save_index($a); }

/* ---------- 讨论 / 回复 ---------- */
function th_index(): array { return D($GLOBALS['THREADS_F']); }
function th_save(array $x): void { W($GLOBALS['THREADS_F'], $x); }
function th_new(string $title, string $body, string $board, array $tags, string $by): string {
    $x = th_index();
    $id = 't_' . rid(6);
    $x[$id] = ['id'=>$id, 'title'=>$title, 'body'=>$body, 'by'=>$by, 'at'=>time(),
               'board'=>$board, 'tags'=>$tags, 'state'=>'open', 'pinned'=>0,
               'featured'=>0, 'deleted'=>0, 'star'=>0, 'like'=>0, 'views'=>0,
               'replies'=>0, 'edited'=>0];
    th_save($x);
    weekly_add($id, 'thread', 'view', 0);
    audit('thread_new', $id, $title);
    return $id;
}
function th_get(string $id): array { $x = th_index(); return $x[$id] ?? []; }
function th_put(array $rec): void { $x = th_index(); $x[$rec['id']] = $rec; th_save($x); }
function rep_all(): array { return D($GLOBALS['REPLIES_F']); }
function rep_of(string $obj): array {
    $r = rep_all(); $out = [];
    foreach ($r as $k => $v) if (($v['obj'] ?? '') === $obj) $out[$k] = $v;
    uasort($out, fn($a, $b) => (int)($a['n'] ?? 0) <=> (int)($b['n'] ?? 0));
    return $out;
}
function rep_add(string $obj, string $body, string $quote, string $by): int {
    $r = rep_all();
    $n = 1;
    foreach ($r as $v) if (($v['obj'] ?? '') === $obj) $n = max($n, (int)($v['n'] ?? 0) + 1);
    $r[$obj . ':' . $n] = ['obj'=>$obj, 'n'=>$n, 'by'=>$by, 'at'=>time(),
                           'body'=>$body, 'quote'=>$quote, 'deleted'=>0,
                           'star'=>0, 'like'=>0];
    W($GLOBALS['REPLIES_F'], $r);
    bump_count($obj, 'replies', 1);
    weekly_add(parent_of($obj), 'mixed', 'like', 0);
    at_mentions($body, obj_link($obj));
    notify(owner_of($obj), 'reply', '有人回复了你的内容', obj_link($obj));
    if ($quote !== '') {
        $qb = (string)($r[$obj . ':' . $n]['quote'] ?? '');
        if (preg_match('/^([a-z0-9_-]+)/i', $qb, $m)) notify($m[1], 'quote', '你的话被引用了', obj_link($obj));
    }
    audit('reply', $obj, (string)$n);
    return $n;
}
function bump_count(string $obj, string $field, int $d): void {
    if (str_starts_with($obj, 'a_')) {
        $a = art_get($obj); if ($a) { $a[$field] = max(0, (int)($a[$field] ?? 0) + $d); art_put($a); }
    } elseif (str_starts_with($obj, 't_')) {
        $x = th_get($obj); if ($x) { $x[$field] = max(0, (int)($x[$field] ?? 0) + $d); th_put($x); }
    }
}
function is_reply_key(string $obj): bool { return str_contains($obj, ':'); }
function obj_rec(string $obj): array {
    if (is_reply_key($obj)) {
        $r = rep_all();
        return $r[$obj] ?? [];
    }
    if (str_starts_with($obj, 'a_')) return art_get($obj);
    if (str_starts_with($obj, 't_')) return th_get($obj);
    return [];
}
function obj_rec_put(string $obj, array $rec): void {
    if (is_reply_key($obj)) {
        $r = rep_all(); $r[$obj] = $rec; W($GLOBALS['REPLIES_F'], $r); return;
    }
    if (str_starts_with($obj, 'a_')) { art_put($rec); return; }
    if (str_starts_with($obj, 't_')) { th_put($rec); return; }
}
function obj_link(string $obj): string {
    if (is_reply_key($obj)) {
        $p = substr($obj, 0, strpos($obj, ':'));
        $n = substr($obj, strpos($obj, ':') + 1);
        return (str_starts_with($p, 'a_') ? '/a/' : '/t/') . $p . '#r' . $n;
    }
    if (str_starts_with($obj, 'a_')) return '/a/' . $obj;
    if (str_starts_with($obj, 't_')) return '/t/' . $obj;
    return '/';
}
function parent_of(string $obj): string {
    if (str_contains($obj, ':')) return substr($obj, 0, strpos($obj, ':'));
    return $obj;
}
function owner_of(string $obj): string {
    $r = obj_rec($obj);
    return (string)($r['by'] ?? '');
}

/* ---------- Star / Like（全对象、可取消、禁自赞） ---------- */
function interact_toggle(string $obj, string $kind): string {
    global $ME, $STARS_F, $LIKES_F;
    if (!can_interact()) return 'login';
    $rec = obj_rec($obj);
    if (!$rec) return 'missing';
    if (($rec['by'] ?? '') === $ME) return 'self';
    $f = $kind === 'star' ? $STARS_F : $LIKES_F;
    $field = $kind === 'star' ? 'star' : 'like';
    $d = D($f); $k = $ME . '|' . $obj;
    if (isset($d[$k])) {
        unset($d[$k]); W($f, $d);
        $rec[$field] = max(0, (int)($rec[$field] ?? 0) - 1);
        obj_rec_put($obj, $rec);
        weekly_add(parent_of($obj), 'mixed', $field, -1);
        return 'off';
    }
    $d[$k] = time(); W($f, $d);
    $rec[$field] = (int)($rec[$field] ?? 0) + 1;
    obj_rec_put($obj, $rec);
    weekly_add(parent_of($obj), 'mixed', $field, 1);
    if ($kind === 'like') notify((string)($rec['by'] ?? ''), 'like', '有人赞了你的内容', obj_link($obj));
    return 'on';
}
function interacted(string $obj, string $kind): bool {
    global $ME, $STARS_F, $LIKES_F;
    if ($ME === null) return false;
    return isset(D($kind === 'star' ? $STARS_F : $LIKES_F)[$ME . '|' . $obj]);
}

/* ---------- 关注 / 好友 ---------- */
function follow_toggle(string $to): string {
    global $ME, $FOLLOWS_F;
    if (!can_interact() || $to === $ME) return 'no';
    $f = D($FOLLOWS_F); $k = $ME . '|' . $to;
    if (isset($f[$k])) { unset($f[$k]); W($FOLLOWS_F, $f); return 'off'; }
    $f[$k] = time(); W($FOLLOWS_F, $f);
    notify($to, 'follow', '有人关注了你', '/u/' . rawurlencode($ME));
    return 'on';
}
function is_following(string $to): bool {
    global $ME, $FOLLOWS_F;
    return $ME !== null && isset(D($FOLLOWS_F)[$ME . '|' . $to]);
}
function is_mutual(string $a, string $b): bool {
    global $FOLLOWS_F;
    $f = D($FOLLOWS_F);
    return isset($f[$a . '|' . $b]) && isset($f[$b . '|' . $a]);
}
function friend_pair(string $a, string $b): string { $x = [$a, $b]; sort($x); return implode('|', $x); }
function friend_state(string $to): string {
    global $ME, $FRIENDS_F;
    if ($ME === null) return 'none';
    $d = D($FRIENDS_F);
    if (isset($d['f|' . friend_pair($ME, $to)])) return 'friend';
    if (isset($d['r|' . $ME . '|' . $to])) return 'sent';
    if (isset($d['r|' . $to . '|' . $ME])) return 'pending';
    return 'none';
}
function friend_action(string $to, string $act): string {
    global $ME, $FRIENDS_F;
    if (!can_interact() || $to === $ME) return 'no';
    $d = D($FRIENDS_F);
    if ($act === 'add') {
        if (isset($d['r|' . $to . '|' . $ME])) {
            unset($d['r|' . $to . '|' . $ME]);
            $d['f|' . friend_pair($ME, $to)] = time();
            W($FRIENDS_F, $d);
            notify($to, 'friend_ok', '好友申请已通过', '/u/' . rawurlencode($ME));
            return 'friend';
        }
        $d['r|' . $ME . '|' . $to] = time();
        W($FRIENDS_F, $d);
        notify($to, 'friend_req', '收到一条好友申请', '/u/' . rawurlencode($ME));
        return 'sent';
    }
    if ($act === 'accept') {
        unset($d['r|' . $to . '|' . $ME]);
        $d['f|' . friend_pair($ME, $to)] = time();
        W($FRIENDS_F, $d);
        notify($to, 'friend_ok', '你们已成为好友', '/u/' . rawurlencode($ME));
        return 'friend';
    }
    if ($act === 'remove') { unset($d['f|' . friend_pair($ME, $to)]); W($FRIENDS_F, $d); return 'none'; }
    return 'no';
}
function feed_items(int $limit = 20): array {
    global $ME, $FOLLOWS_F, $FRIENDS_F;
    if ($ME === null) return [];
    $set = [$ME => 1];
    foreach (D($FOLLOWS_F) as $k => $v) { [$a,$b] = explode('|', $k, 2); if ($a === $ME) $set[$b] = 1; }
    foreach (D($FRIENDS_F) as $k => $v) {
        if (str_starts_with($k, 'f|')) { [$a,$b] = explode('|', substr($k,2), 2);
            if ($a === $ME) $set[$b] = 1; if ($b === $ME) $set[$a] = 1; }
    }
    $out = [];
    foreach (art_index() as $id => $a) {
        if (!($a['deleted'] ?? 0) && isset($set[$a['by'] ?? '']))
            $out[] = ['id'=>$id, 'kind'=>'article', 'at'=>(int)$a['at'], 'by'=>$a['by'], 'title'=>$a['title']];
    }
    foreach (th_index() as $id => $x) {
        if (!($x['deleted'] ?? 0) && isset($set[$x['by'] ?? '']))
            $out[] = ['id'=>$id, 'kind'=>'thread', 'at'=>(int)$x['at'], 'by'=>$x['by'], 'title'=>$x['title']];
    }
    usort($out, fn($a,$b) => $b['at'] <=> $a['at']);
    return array_slice($out, 0, $limit);
}

/* ---------- 举报 ---------- */
function report_add(string $obj, string $cat, string $reason): void {
    global $ME, $REPORTS_F;
    if ($ME === null) return;
    $r = D($REPORTS_F);
    $k = $obj . '|' . $cat;
    $e = $r[$k] ?? ['obj'=>$obj, 'cat'=>$cat, 'at'=>time(), 'state'=>'open', 'by'=>[], 'reasons'=>[]];
    $e['by'][$ME] = time();
    $e['reasons'][] = ['by'=>$ME, 'text'=>$reason, 'at'=>time()];
    $r[$k] = $e;
    W($REPORTS_F, $r);
}
function report_resolve(string $key, string $act): void {
    global $REPORTS_F;
    $r = D($REPORTS_F);
    if (!isset($r[$key])) return;
    $e = $r[$key]; $e['state'] = $act; $e['resolved_at'] = time();
    $r[$key] = $e; W($REPORTS_F, $r);
    foreach (array_keys($e['by'] ?? []) as $u) notify($u, 'report_done', '你的举报已处理', obj_link((string)$e['obj']));
    audit('report_resolve', $key, $act);
}

/* ---------- 搜索：扫索引标题/作者 + 读命中 .md 正文，不建倒排 ---------- */
function search_all(string $q): array {
    $q = trim($q);
    if ($q === '') return [];
    $out = [];
    foreach (art_index() as $id => $a) {
        if ($a['deleted'] ?? 0) continue;
        $hay = (string)$a['title'] . ' ' . (string)$a['by'] . ' ' . art_read($a);
        if (stripos($hay, $q) !== false)
            $out[] = ['id'=>$id, 'kind'=>'article', 'title'=>$a['title'], 'by'=>$a['by'],
                      'at'=>(int)$a['at'], 'link'=>'/a/'.$id,
                      'excerpt'=>md_excerpt(art_read($a))];
    }
    foreach (th_index() as $id => $x) {
        if ($x['deleted'] ?? 0) continue;
        $hay = (string)$x['title'] . ' ' . (string)$x['body'] . ' ' . (string)$x['by'];
        if (stripos($hay, $q) !== false)
            $out[] = ['id'=>$id, 'kind'=>'thread', 'title'=>$x['title'], 'by'=>$x['by'],
                      'at'=>(int)$x['at'], 'link'=>'/t/'.$id,
                      'excerpt'=>md_excerpt((string)$x['body'])];
    }
    usort($out, fn($a,$b) => $b['at'] <=> $a['at']);
    return $out;
}

/* ---------- 周榜：从 Worker 拿 id+分数，本地补标题作者 ---------- */
function weekly_local(): array {
    /* 本地兜底：与 Worker 同口径 Star×3 + 赞×2 + 浏览×1，按 a_/t_ 分榜 Top10。
       Worker 未接管 / CF 侧被挡时，周榜照样出真实数据。 */
    global $WEEKLY_F;
    $raw = is_file($WEEKLY_F) ? (string)file_get_contents($WEEKLY_F) : '';
    $j = $raw !== '' ? json_decode($raw, true) : null;
    $out = ['article'=>[], 'thread'=>[]];
    if (!is_array($j) || !isset($j['items'])) return $out;
    foreach ($j['items'] as $id => $v) {
        if (str_starts_with((string)$id, 'a_')) $g = 'article';
        elseif (str_starts_with((string)$id, 't_')) $g = 'thread';
        else continue;
        $score = (int)($v['star'] ?? 0) * 3 + (int)($v['like'] ?? 0) * 2 + (int)($v['view'] ?? 0);
        if ($score <= 0) continue;
        $out[$g][] = ['id'=>(string)$id, 'score'=>$score];
    }
    foreach (['article','thread'] as $k) {
        usort($out[$k], fn($a,$b) => $b['score'] <=> $a['score']);
        $out[$k] = array_slice($out[$k], 0, 10);
    }
    return $out;
}
function weekly_scores(): array {
    $url = 'https://rainbowcrrsys.de5.net/api/weekly.json';
    $ctx = stream_context_create(['http' => ['timeout' => 2,
        'header' => "Accept: application/json\r\n"]]);
    $raw = @file_get_contents($url, false, $ctx);
    if ($raw !== false) {
        $j = json_decode($raw, true);
        if (is_array($j) && isset($j['article']) && isset($j['thread'])) return $j;
    }
    return weekly_local();
}
function weekly_cards(array $scores, string $kind, int $top = 10): array {
    $out = [];
    foreach (($scores[$kind] ?? []) as $row) {
        $id = (string)($row['id'] ?? '');
        $rec = $id === '' ? [] : obj_rec($id);
        if (!$rec || ($rec['deleted'] ?? 0)) continue;
        $out[] = ['id'=>$id, 'title'=>(string)$rec['title'],
                  'by'=>(string)$rec['by'], 'score'=>(int)($row['score'] ?? 0),
                  'link'=>str_starts_with($id,'a_') ? '/a/'.$id : '/t/'.$id,
                  'badge'=>($rec['badge'] ?? 0) ? meta_get('badge_text', t('official')) : ''];
        if (count($out) >= $top) break;
    }
    return $out;
}
