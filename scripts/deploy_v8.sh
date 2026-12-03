#!/usr/bin/env bash
# v8：OpenRef 规格官方文档站上线 + 主站拆分 + 干净视觉。
set -u
REPO="${GITHUB_REPOSITORY:-rainbowcrr-sys/github-console}"
A=(-H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github.raw")
AR=(-H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github+json")
BASE="https://api.github.com/repos/$REPO/contents"
LOG=/tmp/deploy_v8.log
: > "$LOG"
echo "=== DEPLOY V8 $(date -u +%FT%TZ) ===" >> "$LOG" 2>&1
SITE='https://rainbowcrrsys.de5.net'

echo "--- [1/8] 下载整包 ---" >> "$LOG" 2>&1
curl -fsS "${AR[@]}" "$BASE/openref/full.tar.gz?ref=main&t=$(date +%s)" \
     -o /tmp/v8_meta.json >> "$LOG" 2>&1
echo "META_RC=$?" >> "$LOG" 2>&1
python3 - <<'PY' >> "$LOG" 2>&1
import json,base64
j=json.load(open('/tmp/v8_meta.json'))
open('/tmp/v8_full.tgz','wb').write(base64.b64decode(j['content']))
print('BUNDLE_BYTES',len(j['content']))
PY
echo "TGZ_BYTES=$(wc -c < /tmp/v8_full.tgz 2>/dev/null || echo 0)" >> "$LOG" 2>&1
sudo -n rm -rf /tmp/v8_src /var/www/openref >> "$LOG" 2>&1
sudo -n mkdir -p /tmp/v8_src >> "$LOG" 2>&1
sudo -n tar xzf /tmp/v8_full.tgz -C /tmp/v8_src >> "$LOG" 2>&1
echo "UNTAR_RC=$?" >> "$LOG" 2>&1
echo "SRC_BUILD=$(sudo -n test -f /tmp/v8_src/openref/build.mjs && echo yes || echo no)" >> "$LOG" 2>&1
echo "SRC_DIST_FILES=$(sudo -n find /tmp/v8_src/openref/dist -type f 2>/dev/null | wc -l)" >> "$LOG" 2>&1
sudo -n cp -r /tmp/v8_src/openref /var/www/openref >> "$LOG" 2>&1
echo "SRC_INSTALLED=$(sudo -n test -f /var/www/openref/build.mjs && echo yes || echo no)" >> "$LOG" 2>&1

echo "--- [2/8] VM 上真跑 node build.mjs（验证零依赖构建器） ---" >> "$LOG" 2>&1
NODE_VER=$(node -v 2>/dev/null || echo none)
echo "NODE_VER=$NODE_VER" >> "$LOG" 2>&1
(cd /var/www/openref && sudo -n node build.mjs) >> "$LOG" 2>&1
echo "BUILD_RC=$?" >> "$LOG" 2>&1
echo "BUILD_DIST_FILES=$(sudo -n find /var/www/openref/dist -type f 2>/dev/null | wc -l)" >> "$LOG" 2>&1

echo "--- [3/8] 静态产物落到 nginx root ---" >> "$LOG" 2>&1
sudo -n rm -rf /var/www/html/docs /var/www/html/privacy >> "$LOG" 2>&1
sudo -n cp -r /var/www/openref/dist/docs /var/www/html/docs >> "$LOG" 2>&1
sudo -n cp -r /var/www/openref/dist/privacy /var/www/html/privacy >> "$LOG" 2>&1
sudo -n cp /var/www/openref/dist/sw.js /var/www/html/sw.js >> "$LOG" 2>&1
sudo -n cp /var/www/openref/dist/.nojekyll /var/www/html/.nojekyll >> "$LOG" 2>&1
echo "DOCS_INDEX=$(sudo -n test -f /var/www/html/docs/index.html && echo yes || echo no)" >> "$LOG" 2>&1
echo "DOCS_CSS=$(sudo -n test -f /var/www/html/docs/assets/global.css && echo yes || echo no)" >> "$LOG" 2>&1
echo "DOCS_FILES=$(sudo -n find /var/www/html/docs -type f 2>/dev/null | wc -l)" >> "$LOG" 2>&1
echo "PRIVACY=$(sudo -n test -f /var/www/html/privacy/index.html && echo yes || echo no)" >> "$LOG" 2>&1
echo "SW_ROOT=$(sudo -n test -f /var/www/html/sw.js && echo yes || echo no)" >> "$LOG" 2>&1

echo "--- [4/8] 落 PHP / CSS ---" >> "$LOG" 2>&1
declare -A F=(
 [community/front.php]="/var/www/html/index.php"
 [community/ui.php]="/var/www/html/community/ui.php"
 [community/pages.php]="/var/www/html/community/pages.php"
 [community/lib.php]="/var/www/html/community/lib.php"
 [community/store.php]="/var/www/html/community/store.php"
 [community/actions.php]="/var/www/html/community/actions.php"
 [community/api.php]="/var/www/html/community/api.php"
 [community/md.php]="/var/www/html/community/md.php"
 [community/smoke.php]="/var/www/html/community/smoke.php"
 [community/bil_gateway.php]="/var/www/html/community/bil_gateway.php"
 [assets/app.css]="/var/www/html/assets/app.css"
 [assets/site.css]="/var/www/html/assets/site.css"
 [assets/md-editor.js]="/var/www/html/assets/md-editor.js"
)
for src in "${!F[@]}"; do
  dst="${F[$src]}"
  if curl -fsS "${A[@]}" "$BASE/$src?ref=main&t=$(date +%s)" -o /tmp/v8f 2>>"$LOG"; then
    sudo -n cp /tmp/v8f "$dst" >> "$LOG" 2>&1
    echo "  OK $src" >> "$LOG" 2>&1
  else echo "  FAIL $src" >> "$LOG" 2>&1; fi
done
sudo -n chown -R www-data:www-data /var/www/html >> "$LOG" 2>&1
sudo -n chown -R www-data:www-data /var/www/community-data >> "$LOG" 2>&1
echo "PHP_INDEX_KEPT=$(sudo -n test -f /var/www/html/index.php && echo yes || echo no)" >> "$LOG" 2>&1
BAD=0
for f in /var/www/html/index.php /var/www/html/community/*.php; do
  sudo -n php -l "$f" >> "$LOG" 2>&1 || BAD=1
done
echo "PHP_LINT_BAD=$BAD" >> "$LOG" 2>&1
echo "CSS_LINK=$(grep -c '/assets/app.css' /var/www/html/community/ui.php 2>/dev/null | head -1)" >> "$LOG" 2>&1

echo "--- [5/8] nginx 静态托管 /docs/ + /sw.js ---" >> "$LOG" 2>&1
sudo -n cp /etc/nginx/sites-enabled/default /etc/nginx/sites-available/default.bak.v8 >> "$LOG" 2>&1
sudo -n python3 - <<'PY' >> "$LOG" 2>&1
p='/etc/nginx/sites-enabled/default'
s=open(p).read()
if 'location ^~ /docs/' in s:
    print('NGINX_DOCS=already')
else:
    block = '''    # v8 官方文档：零依赖 Node 构建器产出的纯静态 dist/
    location ^~ /docs/ {
        root /var/www/html;
        try_files $uri $uri/index.html /docs/404.html;
        location ~* \\.(css|js|png|svg|ico|woff2|avif|webp)$ { expires 7d; }
    }
    location = /sw.js {
        root /var/www/html;
        add_header Cache-Control "no-cache";
    }
'''
    i=s.find('    location / {')
    if i<0:
        print('NGINX_DOCS=anchor_missing')
    else:
        open(p,'w').write(s[:i]+block+s[i:])
        print('NGINX_DOCS=inserted')
PY
sudo -n nginx -t >> "$LOG" 2>&1
T=$?
echo "NGINX_T_RC=$T" >> "$LOG" 2>&1
if [ "$T" != "0" ]; then
  sudo -n cp /etc/nginx/sites-available/default.bak.v8 /etc/nginx/sites-enabled/default >> "$LOG" 2>&1
  echo "ROLLBACK=yes" >> "$LOG" 2>&1
else echo "ROLLBACK=no" >> "$LOG" 2>&1; fi
sudo -n nginx -s reload >> "$LOG" 2>&1
echo "NGINX_RELOAD_RC=$?" >> "$LOG" 2>&1

echo "--- [6/8] 状态码实测 ---" >> "$LOG" 2>&1
for p in / /docs/ /docs/latest/ /docs/categories/ /docs/tags/ /docs/search/ \
         /docs/dev/nginx/reverse-proxy/ /docs/dev/node/node-require-esm/ \
         /docs/ops/github-actions/persistent-runner/ /docs/c/dev/ /docs/c/dev/nginx/ \
         /docs/t/nginx/ /docs/404.html /docs/assets/global.css /docs/assets/app.js \
         /docs/search-index.json /docs/sitemap.xml /docs/robots.txt /docs/llms.txt \
         /docs/llms-full.txt /docs/rss.xml /docs/opml.xml /docs/rss.xsl /docs/rss/ \
         /docs/favicon.svg /privacy/ /sw.js \
         /articles /discuss /weekly /login /register /u/admin /a/new /search \
         /assets/app.css /assets/md-editor.js /api/weekly.json /api/whoami \
         '/api/fav?obj=doc_dev-nginx-reverse-proxy' /_sys/control /community/register.php; do
  c=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 18 "$SITE$p" 2>/dev/null || echo 000)
  echo "PUB $p -> $c" >> "$LOG" 2>&1
done
echo "ROOT_LOCATION=$(curl -sS -o /dev/null -w '%{redirect_url}' --max-time 18 "$SITE/" 2>/dev/null || echo '-')" >> "$LOG" 2>&1

echo "--- [7/8] 内容核验 ---" >> "$LOG" 2>&1
HOME_HTML=$(curl -sS --max-time 18 "$SITE/docs/" 2>/dev/null || echo '')
ART_HTML=$(curl -sS --max-time 18 "$SITE/articles" 2>/dev/null || echo '')
DISC_HTML=$(curl -sS --max-time 18 "$SITE/discuss" 2>/dev/null || echo '')
U_HTML=$(curl -sS --max-time 18 "$SITE/u/admin" 2>/dev/null || echo '')
ALL=$(printf '%s%s%s%s' "$HOME_HTML" "$ART_HTML" "$DISC_HTML" "$U_HTML")
echo "DOCS_HAS_LINUX=$(printf '%s' "$HOME_HTML" | grep -c 'Linux社区' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "DOCS_HAS_BOX=$(printf '%s' "$HOME_HTML" | grep -c 'class="box"' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "DOCS_HAS_STATS=$(printf '%s' "$HOME_HTML" | grep -c 'page-stats' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "DOCS_NO_EMOJI=$(printf '%s' "$HOME_HTML" | grep -cP '[\x{1F300}-\x{1FAFF}]' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "ART_OFFICIAL_ZERO=$(printf '%s' "$ART_HTML" | grep -c '/docs/dev\|官方文档站' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "ART_HAS_BOX=$(printf '%s' "$ART_HTML" | grep -c 'class="box"' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "DISC_HAS_BOX=$(printf '%s' "$DISC_HTML" | grep -c 'class="box"' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "U_HAS_PROFILE_GRID=$(printf '%s' "$U_HTML" | grep -c 'class="profile"' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "U_NO_OLD_HERO=$(printf '%s' "$U_HTML" | grep -c 'gh-hero-in' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "ALL_NO_COPYRIGHT=$(printf '%s' "$ALL" | grep -c '© 2026\|文件自动持久化\|每次接力自动还原\|class="copy"' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "ALL_NO_FOOTER_DESC=$(printf '%s' "$ALL" | grep -c 'Nginx · PHP · Markdown\|一个用 Markdown 写作' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "ALL_NO_ADMIN_TAG=$(printf '%s' "$ALL" | grep -c 'gh-admin\|站点控制台\|/_sys/control\|操作日志' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "ALL_NO_WELCOME=$(printf '%s' "$ALL" | grep -c 'gh-welcome\|gh-kpis' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "DOC_ACTIONS_READONLY=$(curl -sS --max-time 18 "$SITE/docs/dev/nginx/reverse-proxy/" 2>/dev/null | grep -c '不开放评论、点赞与 Star' || echo 0)" >> "$LOG" 2>&1
echo "DOC_HAS_FAV=$(curl -sS --max-time 18 "$SITE/docs/dev/nginx/reverse-proxy/" 2>/dev/null | grep -c 'id="fav-btn"' || echo 0)" >> "$LOG" 2>&1
echo "DOC_NO_REPLY=$(curl -sS --max-time 18 "$SITE/docs/dev/nginx/reverse-proxy/" 2>/dev/null | grep -c 'reply_block\|interact_bar' || echo 0)" >> "$LOG" 2>&1
echo "API_WHOAMI=$(curl -sS --max-time 18 "$SITE/api/whoami" 2>/dev/null | head -c 120)" >> "$LOG" 2>&1
echo "API_FAV=$(curl -sS --max-time 18 "$SITE/api/fav?obj=doc_dev-nginx-reverse-proxy" 2>/dev/null | head -c 120)" >> "$LOG" 2>&1

echo "--- [8/8] 零残留 + 强制同步 ---" >> "$LOG" 2>&1
sudo -n -u www-data php -r 'require "/var/www/html/community/lib.php"; $u=d_read($USERS_F); echo "CHK users=".count($u)." articles=".count(d_read($ARTICLES_F))." threads=".count(d_read($THREADS_F))." boards=".count(d_read($BOARDS_F))." sessions=".count(d_read($SESSIONS_F))." admin_role=".($u["admin"]["role"]??"-")." hash_kept=".(isset($u["admin"]["hash"])?"yes":"no")."\n";' >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/scripts/autosave.py?ref=main" -o /tmp/autosave.py >> "$LOG" 2>&1
sudo -n python3 /tmp/autosave.py --once >> "$LOG" 2>&1
echo "SYNC_RC=$?" >> "$LOG" 2>&1
echo "VAULT_DIRS=$(curl -fsS "${A[@]}" "$BASE/scripts/data_vault.py?ref=main&t=$(date +%s)" 2>/dev/null | grep -c community-data || echo 0)" >> "$LOG" 2>&1
sudo -n rm -f /tmp/v8f /tmp/v8_meta.json >> "$LOG" 2>&1
echo "=== DEPLOY_V8_DONE ===" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/scripts/persist.py?ref=main" -o /tmp/persist.py >> "$LOG" 2>&1
GH_TOKEN="$GH_TOKEN" GITHUB_REPOSITORY="$REPO" BRANCH=main \
  python3 /tmp/persist.py "$LOG" state/deploy_v8.log >> "$LOG" 2>&1
