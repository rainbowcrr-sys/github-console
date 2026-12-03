#!/usr/bin/env bash
# 终局：修 /articles、确认 /docs/、清掉 bil 残留，全部本机验证后回传。
set -u
REPO="${GITHUB_REPOSITORY:-rainbowcrr-sys/github-console}"
A=(-H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github.raw")
BASE="https://api.github.com/repos/$REPO/contents"
LOG=/tmp/v9_final.log
: > "$LOG"
echo "=== V9 FINAL $(date -u +%FT%TZ) ===" >> "$LOG" 2>&1

echo "--- [1/6] nginx 幂等修复 ---" >> "$LOG" 2>&1
sudo -n cp /etc/nginx/sites-enabled/default /etc/nginx/sites-available/default.bak.v9 >> "$LOG" 2>&1
sudo -n python3 - <<'PY' >> "$LOG" 2>&1
import re
p='/etc/nginx/sites-enabled/default'
s=open(p).read(); orig=s; ch=[]
# 1) 放行 /articles：旧正则把 articles 一起 deny
m=re.search(r'(?m)^.*location\s+~\s+\^/\([^)]*articles[^)]*\).*deny all;.*$',s)
if m:
    rep=('    # 只挡真实私有目录；/articles 是社区文章页面路由\n'
         '    location ^~ /community-data/ { deny all; }\n'
         '    location ~ ^/\\.git { deny all; }')
    s=s[:m.start()]+rep+s[m.end():];ch.append('deny_fixed')
# 2) 删已下线私有入口的 nginx 块
s2=re.sub(r'(?ms)^[ \t]*#[^\n]*__(bil|__bil__)__[^\n]*\n','',s)
s2=re.sub(r'(?ms)^# 只新增这一段[^\n]*\n# Worker 借主站隧道[^\n]*\nlocation\s+\^~\s+/__bil__/\s*\{.*?^\}\n','',s2)
s2=re.sub(r'(?ms)^[ \t]*location\s+\^~\s+/__bil__/\s*\{.*?^\}\n','',s2)
if s2!=s: s=s2;ch.append('bil_block_removed')
# 3) 官方纯静态文档站
if 'location ^~ /docs/' not in s:
    blk=('    location ^~ /docs/ {\n'
         '        root /var/www/html;\n'
         '        try_files $uri $uri/index.html /docs/404.html;\n'
         '    }\n'
         '    location = /sw.js {\n'
         '        root /var/www/html;\n'
         '        add_header Cache-Control "no-cache";\n'
         '    }\n')
    m2=re.search(r'(?m)^(\s*)location\s+/\s*\{',s)
    if m2:s=s[:m2.start()]+blk+s[m2.start():];ch.append('docs_block_added')
if s!=orig:
    open(p,'w').write(s)
    print('NGINX_CHANGES='+','.join(ch) if ch else 'NGINX_CHANGES=none')
else:
    print('NGINX_CHANGES=none')
print('NGINX_BIL_REFS='+str(s.count('__bil__')+s.count('bil_gateway')))
print('NGINX_HAS_ARTICLES_DENY='+str(len(re.findall(r'articles[^)]*deny all',s))))
print('NGINX_HAS_DOCS='+str(s.count('location ^~ /docs/')))
PY
sudo -n nginx -t >> "$LOG" 2>&1
T=$?
echo "NGINX_T_RC=$T" >> "$LOG" 2>&1
if [ "$T" != "0" ]; then
  sudo -n cp /etc/nginx/sites-available/default.bak.v9 /etc/nginx/sites-enabled/default >> "$LOG" 2>&1
  echo "ROLLBACK=yes" >> "$LOG" 2>&1
else echo "ROLLBACK=no" >> "$LOG" 2>&1; fi
sudo -n nginx -s reload >> "$LOG" 2>&1
echo "RELOAD_RC=$?" >> "$LOG" 2>&1

echo "--- [2/6] 删除 VM 上 bil 文件 ---" >> "$LOG" 2>&1
sudo -n rm -f /var/www/html/community/bil_gateway.php \
  /var/www/html/community/bil-80-location.conf /var/www/html/community/bil-proxy.conf \
  /etc/nginx/sites-available/bil-proxy.conf /etc/nginx/sites-enabled/bil-proxy.conf >> "$LOG" 2>&1
sudo -n rm -rf /var/www/community-data/bil_cookies >> "$LOG" 2>&1
echo "BIL_FILES_LEFT=$(sudo -n find /var/www/html /etc/nginx /var/www/community-data -iname '*bil*' 2>/dev/null | wc -l)" >> "$LOG" 2>&1
echo "BIL_COOKIE_DIR=$(sudo -n test -d /var/www/community-data/bil_cookies && echo yes || echo no)" >> "$LOG" 2>&1

echo "--- [3/6] 静态站与 PHP 兜底确认 ---" >> "$LOG" 2>&1
if [ ! -f /var/www/html/docs/index.html ]; then
  echo "DOCS_MISSING=yes，从仓库整包解回" >> "$LOG" 2>&1
  curl -fsS -H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github+json" \
       "$BASE/openref/full.tar.gz?ref=main&t=$(date +%s)" -o /tmp/v9_meta.json >> "$LOG" 2>&1
  python3 - <<'PY' >> "$LOG" 2>&1
import json,base64
try:
    j=json.load(open('/tmp/v9_meta.json'));open('/tmp/v9.tgz','wb').write(base64.b64decode(j['content']))
    print('BUNDLE_OK')
except Exception as e:print('BUNDLE_ERR',str(e)[:80])
PY
  sudo -n rm -rf /tmp/v9_src && sudo -n mkdir -p /tmp/v9_src
  sudo -n tar xzf /tmp/v9.tgz -C /tmp/v9_src >> "$LOG" 2>&1
  sudo -n cp -r /tmp/v9_src/openref/dist/docs /var/www/html/docs >> "$LOG" 2>&1
  sudo -n cp -r /tmp/v9_src/openref/dist/privacy /var/www/html/privacy >> "$LOG" 2>&1
  sudo -n cp /tmp/v9_src/openref/dist/sw.js /var/www/html/sw.js >> "$LOG" 2>&1
else echo "DOCS_MISSING=no" >> "$LOG" 2>&1; fi
sudo -n chown -R www-data:www-data /var/www/html >> "$LOG" 2>&1
echo "DOCS_INDEX=$(sudo -n test -f /var/www/html/docs/index.html && echo yes || echo no)" >> "$LOG" 2>&1
echo "DOCS_FILES=$(sudo -n find /var/www/html/docs -type f 2>/dev/null | wc -l)" >> "$LOG" 2>&1
echo "PRIVACY=$(sudo -n test -f /var/www/html/privacy/index.html && echo yes || echo no)" >> "$LOG" 2>&1

echo "--- [4/6] 本机全路径验证 ---" >> "$LOG" 2>&1
for p in / /docs/ /docs/latest/ /docs/categories/ /docs/tags/ /docs/search/ \
         /docs/dev/nginx/reverse-proxy/ /docs/dev/node/node-require-esm/ \
         /docs/ops/github-actions/persistent-runner/ /docs/c/dev/ /docs/t/nginx/ \
         /docs/404.html /docs/assets/global.css /docs/assets/app.js \
         /docs/search-index.json /docs/sitemap.xml /docs/robots.txt \
         /docs/llms.txt /docs/llms-full.txt /docs/rss.xml /docs/opml.xml \
         /docs/rss.xsl /docs/rss/ /docs/favicon.svg /privacy/ /sw.js \
         /articles /discuss /weekly /login /register /u/admin /a/new /search \
         /assets/app.css /api/weekly.json /api/whoami \
         '/api/fav?obj=doc_dev-nginx-reverse-proxy' /_sys/control; do
  c=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 14 \
      -H 'Host: rainbowcrrsys.de5.net' "http://127.0.0.1$p" 2>/dev/null || echo 000)
  echo "LOCAL $p -> $c" >> "$LOG" 2>&1
done
echo "ROOT_REDIRECT=$(curl -sS -o /dev/null -w '%{redirect_url}' --max-time 14 \
      -H 'Host: rainbowcrrsys.de5.net' http://127.0.0.1/ 2>/dev/null || echo '-')" >> "$LOG" 2>&1

echo "--- [5/6] 内容核验 ---" >> "$LOG" 2>&1
D=$(curl -sS --max-time 14 -H 'Host: rainbowcrrsys.de5.net' http://127.0.0.1/docs/ 2>/dev/null || echo '')
A=$(curl -sS --max-time 14 -H 'Host: rainbowcrrsys.de5.net' http://127.0.0.1/articles 2>/dev/null || echo '')
U=$(curl -sS --max-time 14 -H 'Host: rainbowcrrsys.de5.net' http://127.0.0.1/u/admin 2>/dev/null || echo '')
P=$(curl -sS --max-time 14 -H 'Host: rainbowcrrsys.de5.net' http://127.0.0.1/docs/dev/nginx/reverse-proxy/ 2>/dev/null || echo '')
ALL=$(printf '%s%s%s%s' "$D" "$A" "$U" "$P")
echo "DOCS_TITLE=$(printf '%s' "$D" | grep -o '<title>[^<]*</title>' | head -1 | tr '\n' ' ')" >> "$LOG" 2>&1
echo "DOCS_BOX=$(printf '%s' "$D" | grep -c 'class="box"' | head -1)" >> "$LOG" 2>&1
echo "ART_BOX=$(printf '%s' "$A" | grep -c 'class="box"' | head -1)" >> "$LOG" 2>&1
echo "U_PROFILE=$(printf '%s' "$U" | grep -c 'class="profile"' | head -1)" >> "$LOG" 2>&1
echo "DOC_READONLY=$(printf '%s' "$P" | grep -c '不开放评论、点赞与 Star' | head -1)" >> "$LOG" 2>&1
echo "DOC_FAV=$(printf '%s' "$P" | grep -c 'id="fav-btn"' | head -1)" >> "$LOG" 2>&1
echo "ALL_NO_COPYRIGHT=$(printf '%s' "$ALL" | grep -c '© 2026\|文件自动持久化\|class="copy"' | head -1)" >> "$LOG" 2>&1
echo "ALL_NO_ADMIN_TAG=$(printf '%s' "$ALL" | grep -c 'gh-admin\|站点控制台' | head -1)" >> "$LOG" 2>&1
echo "ALL_NO_BIL=$(printf '%s' "$ALL" | grep -c 'bil.rainbowcrrsys\|__bil__' | head -1)" >> "$LOG" 2>&1
echo "API_WHOAMI=$(curl -sS --max-time 14 -H 'Host: rainbowcrrsys.de5.net' http://127.0.0.1/api/whoami 2>/dev/null | head -c 100)" >> "$LOG" 2>&1
echo "API_FAV=$(curl -sS --max-time 14 -H 'Host: rainbowcrrsys.de5.net' 'http://127.0.0.1/api/fav?obj=doc_dev-nginx-reverse-proxy' 2>/dev/null | head -c 100)" >> "$LOG" 2>&1

echo "--- [6/6] 数据完整性 + 强制同步 ---" >> "$LOG" 2>&1
sudo -n -u www-data php -r 'require "/var/www/html/community/lib.php"; $u=d_read($USERS_F); echo "CHK users=".count($u)." articles=".count(d_read($ARTICLES_F))." threads=".count(d_read($THREADS_F))." boards=".count(d_read($BOARDS_F))." sessions=".count(d_read($SESSIONS_F))." admin_role=".($u["admin"]["role"]??"-")." hash_kept=".(isset($u["admin"]["hash"])?"yes":"no")."\n";' >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/scripts/autosave.py?ref=main" -o /tmp/autosave.py >> "$LOG" 2>&1
sudo -n python3 /tmp/autosave.py --once >> "$LOG" 2>&1
echo "SYNC_RC=$?" >> "$LOG" 2>&1
echo "=== V9_FINAL_DONE ===" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/scripts/persist.py?ref=main" -o /tmp/persist.py >> "$LOG" 2>&1
GH_TOKEN="$GH_TOKEN" GITHUB_REPOSITORY="$REPO" BRANCH=main \
  python3 /tmp/persist.py "$LOG" state/v9_final.log >> "$LOG" 2>&1
