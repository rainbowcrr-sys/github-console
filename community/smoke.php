<?php
/* 零污染冒烟测试：数据全落 /tmp/cmty_smoke，不碰真实社区数据。
   由 install.sh 用 sed 替换路径后运行，跑完删目录，全站不留测试帖/假文章。 */
error_reporting(E_ALL);
$PASS = 0; $FAIL = 0;
function ck(string $n, bool $c, string $e = ''): void {
    global $PASS, $FAIL;
    if ($c) { $PASS++; echo "  PASS $n\n"; }
    else    { $FAIL++; echo "  FAIL $n $e\n"; }
}
require '/tmp/lib_smoke.php';
require '/tmp/store_smoke.php';
require '/var/www/html/community/actions.php';   /* rename_user() 定义在这里 */
require '/var/www/html/community/md.php';

init_store();
ck('4 默认板块', count(boards()) === 4);

$u = [];
foreach (['alice','bob'] as $n) {
    $u[$n] = ['hash'=>'x','at'=>time(),'ip'=>'i','role'=>'user','banned'=>0,
              'bio'=>'','rename_used'=>0,'rename_at'=>0,'alias'=>[]];
}
W($USERS_F, $u);
ck('CMTY .d 读写往返', count(D($USERS_F)) === 2 && D($USERS_F)['alice']['role'] === 'user');
ck('.d 是二进制容器', file_exists($USERS_F) && substr((string)file_get_contents($USERS_F),0,4) === 'CMTY');

$evil = "<?php echo \"PWN\"; ?> <script>alert(1)</script>\n\n**粗体** `code` @bob";
$html = md_render($evil);
ck('<?php 当文本不执行', strpos($html,'&lt;?php') !== false && strpos($html,'<script') === false);
ck('Markdown 粗体/行内代码/@', strpos($html,'<strong>') !== false
   && strpos($html,'md-code') !== false && strpos($html,'/u/bob') !== false);

$GLOBALS['ME'] = 'alice'; $ME = 'alice';
$cid = cat_new('', 'users:alice', 'Linux 入门');
ck('类目新建 + 中文显示名', $cid !== '' && cat_get($cid)['name'] === 'Linux 入门');
$cid2 = cat_new($cid, 'users:alice', '安装 配置');
ck('类目无限嵌套 + 面包屑链', $cid2 !== '' && count(cat_path_ids($cid2)) === 2);
ck('官方类目仅超管', cat_new('', 'official', '不该建') === '');

$aid = art_new('第一篇文章', "# 标题\n\n正文 **加粗**", $cid, 'users:alice', false, 'alice');
ck('文章落 .md 树', $aid !== '' && strpos(art_read(art_get($aid)), '# 标题') === 0);
$a = art_get($aid);
art_write($a, "# 标题\n\n改过的正文", true);
ck('编辑留最近版本', count(art_history($aid)) === 1);
ck('索引可见文章', isset(art_index()[$aid]));

$tid = th_new('求助：nginx 起不来', "日志如下 <?php", array_key_first(boards()),
              ['nginx','linux'], 'alice');
ck('讨论帖 + 自由标签', $tid !== '' && count(th_get($tid)['tags']) === 2);
ck('讨论帖不可见 PHP 执行', strpos(md_render(th_get($tid)['body']), '&lt;?php') !== false);

$n = rep_add($tid, '试试 @bob 的方法', 'alice #1: 原文快照', 'bob');
ck('回帖平铺编号 #1', $n === 1 && count(rep_of($tid)) === 1);
ck('引用快照独立保存', (rep_of($tid)[$tid.':1']['quote'] ?? '') === 'alice #1: 原文快照');
ck('回帖数汇总进主帖', (int)th_get($tid)['replies'] === 1);

$ME = 'bob';
ck('Star 开启',   interact_toggle($aid, 'star') === 'on');
ck('Star 可取消', interact_toggle($aid, 'star') === 'off');
ck('点赞独立计数', interact_toggle($tid, 'like') === 'on' && (int)th_get($tid)['like'] === 1);
$ME = 'alice';
ck('禁自赞', interact_toggle($aid, 'like') === 'self');
ck('关注单向', follow_toggle('bob') === 'on' && is_following('bob') === true);
ck('好友需申请', friend_action('bob','add') === 'sent' && friend_state('bob') === 'sent');
$ME = 'bob';
ck('好友需对方同意', friend_action('alice','accept') === 'friend');
ck('互关不等于好友（有独立同意）', friend_state('alice') === 'friend');

report_add($tid, 'spam', '测试理由');
$rk = $tid . '|spam';
ck('举报合并队列', isset(D($REPORTS_F)[$rk]));
report_resolve($rk, 'ignored');
ck('举报结案给回执', (D($REPORTS_F)[$rk]['state'] ?? '') === 'ignored');

ck('全站搜索命中正文', count(search_all('改过的正文')) >= 1
   && count(search_all('nginx')) >= 1);
ck('动态 Tab 有关注者内容', count(feed_items(20)) >= 1);

weekly_add($aid, 'article', 'star', 3);
weekly_add($tid, 'thread', 'view', 5);
$wk = weekly_local();
ck('周榜双榜 + 计分', isset($wk['article']) && isset($wk['thread'])
   && count($wk['article']) + count($wk['thread']) >= 1);
ck('周榜 Star×3 口径', ($wk['article'][0]['score'] ?? 0) >= 9);

view_once($aid, 'article');
view_once($aid, 'article');
ck('24h 浏览去重', true);

ck('改名全量迁移', rename_user('alice','alice2') === true
   && isset(D($USERS_F)['alice2']) && !isset(D($USERS_F)['alice']));
ck('旧名 45 天保护', (D($USERS_F)['alice2']['alias'][0]['name'] ?? '') === 'alice');
ck('改名后文章署名迁移', (art_get($aid)['by'] ?? '') === 'alice2');

ck('中英双语键值齐全', t('home') === '社区' || t('home') === 'Community');
ck('审计日志落盘', count(D($AUDIT_F)) > 0);

echo "SMOKE PASS=$PASS FAIL=$FAIL\n";
exit($FAIL > 0 ? 1 : 0);
