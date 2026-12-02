#!/usr/bin/env bash
# 社区前端控制器落地。由仓库 state/in 命令通道投进当前 VM 的 PTY 执行。
set -u
cd "${GITHUB_WORKSPACE:-/home/runner/work/github-console/github-console}" 2>/dev/null || true
REPO="${GITHUB_REPOSITORY:-rainbowcrr-sys/github-console}"
TOK="${GH_TOKEN:-}"
# sudo -E 在 runner 上会被忽略（-E 不保环境），所以从 boot 写的 env 文件兜底
if [ -z "$TOK" ] && [ -f /tmp/autosave.env ]; then
  . /tmp/autosave.env 2>/dev/null || true
  TOK="${GH_TOKEN:-}"
fi
if [ -z "$TOK" ]; then echo "  FAIL no GH_TOKEN"; exit 1; fi
A=(-H "Authorization: Bearer $TOK" -H "Accept: application/vnd.github.raw")
BASE="https://api.github.com/repos/$REPO/contents"
mkdir -p /var/www/html/community /var/www/html/assets /var/www/community-data

echo "== [1/7] 下载社区源码 =="
PAIRS="community/front.php:index.php
community/lib.php:community/lib.php
community/ui.php:community/ui.php
community/md.php:community/md.php
community/store.php:community/store.php
community/actions.php:community/actions.php
community/pages.php:community/pages.php
assets/style.css:assets/style.css"
while IFS=: read -r remote local; do
  [ -z "$remote" ] && continue
  curl -fsS "${A[@]}" "$BASE/$remote?ref=main" -o "/var/www/html/$local" \
    || { echo "  FAIL $remote"; exit 1; }
  echo "  ok $local ($(wc -c < "/var/www/html/$local") bytes)"
done <<EOF
$PAIRS
EOF

echo "== [2/7] PHP 语法自检 =="
for f in /var/www/html/index.php /var/www/html/community/*.php; do
  php -l "$f" >/dev/null 2>&1 || { echo "  PHP SYNTAX FAIL $f"; php -l "$f"; exit 1; }
done
echo "  all php -l OK"

echo "== [2.5] 正文不设字节上限（php-fpm 侧同步放开） =="
for ini in /etc/php/*/fpm/php.ini; do
  [ -f "$ini" ] || continue
  sudo -n sed -i -E \
    -e 's/^;?post_max_size[[:space:]]*=.*/post_max_size = 256M/' \
    -e 's/^;?memory_limit[[:space:]]*=.*/memory_limit = 512M/' \
    -e 's/^;?max_execution_time[[:space:]]*=.*/max_execution_time = 300/' \
    -e 's/^;?max_input_time[[:space:]]*=.*/max_input_time = 300/' "$ini" 2>/dev/null || true
done
sudo -n bash -c 'for u in /etc/systemd/system/php*-fpm.service /lib/systemd/system/php*-fpm.service; do [ -f "$u" ] && systemctl restart "$(basename "$u")" 2>/dev/null; done' || true
sleep 2
echo "  php-fpm 已重启"

echo "== [3/7] nginx 前端控制器 =="
SOCK=$(ls /run/php/php*-fpm.sock 2>/dev/null | head -1)
if [ -z "$SOCK" ]; then
  sudo -n systemctl restart php*-fpm 2>/dev/null || true
  sleep 2
  SOCK=$(ls /run/php/php*-fpm.sock 2>/dev/null | head -1)
fi
if [ -z "$SOCK" ]; then echo "  FAIL no php-fpm sock"; exit 1; fi
curl -fsS "${A[@]}" "$BASE/community/nginx-default.conf?ref=main" -o /tmp/nginx-default.conf
sudo -n sed "s|PHP_SOCK|$SOCK|g" /tmp/nginx-default.conf \
  | sudo -n tee /etc/nginx/sites-available/default >/dev/null
sudo -n ln -sf /etc/nginx/sites-available/default /etc/nginx/sites-enabled/default 2>/dev/null || true
sudo -n bash -c 'printf "set_real_ip_from 127.0.0.1;\nreal_ip_header CF-Connecting-IP;\n" > /etc/nginx/conf.d/00-realip.conf'
sudo -n rm -f /var/www/html/index.nginx-debian.html /var/www/html/index.html 2>/dev/null || true
if ! sudo -n nginx -t 2>&1 | tail -2; then echo "  FAIL nginx -t"; exit 1; fi
sudo -n systemctl restart nginx 2>/dev/null || sudo -n nginx 2>/dev/null || true
echo "  nginx OK sock=$SOCK"

echo "== [4/7] 权限 =="
sudo -n chown -R www-data:www-data /var/www/community-data /var/www/html/community 2>/dev/null || true
sudo -n chmod 700 /var/www/community-data 2>/dev/null || true
sudo -n chmod 644 /var/www/html/index.php /var/www/html/community/*.php /var/www/html/assets/style.css

echo "== [5/7] admin 双处提权（不动口令哈希、不动其他用户） =="
cat > /tmp/promote.php <<'PHP'
<?php
require '/var/www/html/community/lib.php';
$u = d_read($USERS_F);
if (!isset($u['admin'])) { fwrite(STDERR, "NO_ADMIN_USER\n"); exit(1); }
$u['admin']['role'] = 'superadmin';
d_write($USERS_F, $u);
$a = d_read($ADMINS_F);
$a['admin'] = 1;
d_write($ADMINS_F, $a);
echo "admin role=superadmin + admins.d=1\n";
echo "users=" . count(d_read($USERS_F)) . " sessions=" . count(d_read($SESSIONS_F)) . "\n";
PHP
sudo -n -u www-data php /tmp/promote.php || { echo "  FAIL promote"; exit 1; }
rm -f /tmp/promote.php

echo "== [6/7] 初始化板块 / 官文根 / 注册开关 / meta =="
cat > /tmp/init.php <<'PHP'
<?php
require '/var/www/html/community/lib.php';
require '/var/www/html/community/store.php';
init_store();
if (!file_exists($OPEN_F)) @file_put_contents($OPEN_F, '1', LOCK_EX);
if (meta_get('badge_text') === '') meta_set('badge_text', t('official'));
if (meta_get('sys_path') === '') meta_set('sys_path', '/_sys/control');
if (!file_exists($WEEKLY_F))
    @file_put_contents($WEEKLY_F,
        json_encode(['items'=>[], 'updated'=>time()], JSON_UNESCAPED_SLASHES), LOCK_EX);
foreach ([$ART_DIR.'/official', $ART_DIR.'/users'] as $d) if (!is_dir($d)) @mkdir($d,0700,true);
echo "boards=" . count(boards()) . " official_root=" . (is_dir($ART_DIR.'/official')?'ok':'no') . "\n";
echo "articles=" . count(art_index()) . " threads=" . count(th_index()) . "\n";
PHP
sudo -n -u www-data php /tmp/init.php || { echo "  FAIL init"; exit 1; }
rm -f /tmp/init.php

echo "== [7/7] 状态码 + 301 + 零污染冒烟测试 =="
for p in / /login /register /u/admin /weekly /search /assets/style.css /api/weekly.json; do
  c=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 10 "http://127.0.0.1$p" 2>/dev/null || echo 000)
  echo "  LOCAL $p -> $c"
done
echo "  旧入口 301（不带 -L，期望 301）:"
for p in /community/register.php /community/login.php /community/logout.php /community/index.php; do
  c=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 10 "http://127.0.0.1$p" 2>/dev/null || echo 000)
  echo "  OLD $p -> $c"
done
echo "  零污染冒烟测试（数据全落 /tmp，跑完即删）:"
curl -fsS "${A[@]}" "$BASE/community/smoke.php?ref=main" -o /tmp/community_smoke.php \
  || { echo "  FAIL smoke 下载"; exit 1; }
rm -rf /tmp/cmty_smoke /tmp/lib_smoke.php /tmp/store_smoke.php
sed 's#/var/www/community-data#/tmp/cmty_smoke#g' /var/www/html/community/lib.php   > /tmp/lib_smoke.php
sed 's#/var/www/community-data#/tmp/cmty_smoke#g' /var/www/html/community/store.php > /tmp/store_smoke.php
sudo -n -u www-data php /tmp/community_smoke.php
SM=$?
rm -rf /tmp/cmty_smoke /tmp/lib_smoke.php /tmp/store_smoke.php /tmp/community_smoke.php
echo "  SMOKE_RC=$SM"
echo "== COMMUNITY_INSTALL_DONE =="
