#!/usr/bin/env bash
# 修 /articles 403 + 补 nginx /docs/ 专用块。
set -u
REPO="${GITHUB_REPOSITORY:-rainbowcrr-sys/github-console}"
A=(-H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github.raw")
BASE="https://api.github.com/repos/$REPO/contents"
LOG=/tmp/fix_v8.log
: > "$LOG"
echo "=== FIX V8 $(date -u +%FT%TZ) ===" >> "$LOG" 2>&1
SITE='https://rainbowcrrsys.de5.net'

echo "--- [1/5] 403 现场 ---" >> "$LOG" 2>&1
curl -sS -D /tmp/f8_h -o /tmp/f8_b --max-time 18 "$SITE/articles?v=$(date +%s)" >> "$LOG" 2>&1
echo "ART_BODY_HEAD=$(head -c 400 /tmp/f8_b 2>/dev/null | tr '\n' ' ')" >> "$LOG" 2>&1
echo "ART_HEAD=$(head -12 /tmp/f8_h 2>/dev/null | tr '\n' ' ')" >> "$LOG" 2>&1
echo "ART_LOCAL=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 12 -H 'Host: rainbowcrrsys.de5.net' http://127.0.0.1/articles 2>/dev/null || echo 000)" >> "$LOG" 2>&1

echo "--- [2/5] nginx 里所有 location ---" >> "$LOG" 2>&1
grep -n 'location\|deny\|return 403\|try_files' /etc/nginx/sites-enabled/default 2>/dev/null | head -50 >> "$LOG" 2>&1
echo "CONF_D:" >> "$LOG" 2>&1
grep -rn 'articles\|deny\|403' /etc/nginx/conf.d/ 2>/dev/null | head -30 >> "$LOG" 2>&1

echo "--- [3/5] 查 PHP 是否收到 /articles ---" >> "$LOG" 2>&1
echo "ROUTE_LINE=$(grep -n \"uri === '/articles'\" /var/www/html/index.php 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "ROUTE_ORDER=$(grep -n \"uri === '/articles'\|uri === '/discuss'\|uri === '/login'\" /var/www/html/index.php 2>/dev/null | head -5 | tr '\n' ' ')" >> "$LOG" 2>&1
# 直接本机跑一次 PHP，看是不是脚本自身 403
echo "PHP_CLI=$(cd /var/www/html && sudo -n -u www-data REQUEST_URI=/articles REQUEST_METHOD=GET php index.php 2>&1 | head -c 300 | tr '\n' ' ')" >> "$LOG" 2>&1

echo "--- [4/5] 补 /docs/ 专用块（用真实锚点） ---" >> "$LOG" 2>&1
sudo -n cp /etc/nginx/sites-enabled/default /etc/nginx/sites-available/default.bak.v8b >> "$LOG" 2>&1
sudo -n python3 - <<'PY' >> "$LOG" 2>&1
import re
p='/etc/nginx/sites-enabled/default'
s=open(p).read()
if 'location ^~ /docs/' in s:
    print('DOCS=already')
else:
    block = '''    # v8 官方文档：零依赖 Node 构建器产出的纯静态 dist/
    location ^~ /docs/ {
        root /var/www/html;
        try_files $uri $uri/index.html /docs/404.html;
    }
    location = /sw.js {
        root /var/www/html;
        add_header Cache-Control "no-cache";
    }
'''
    # 找任意缩进的 location / {
    m = re.search(r'(?m)^(\s*)location\s+/\s*\{', s)
    if not m:
        print('DOCS=anchor_missing')
    else:
        i = m.start()
        open(p,'w').write(s[:i] + block + s[i:])
        print('DOCS=inserted')
PY
sudo -n nginx -t >> "$LOG" 2>&1
T=$?
echo "NGINX_T_RC=$T" >> "$LOG" 2>&1
if [ "$T" != "0" ]; then
  sudo -n cp /etc/nginx/sites-available/default.bak.v8b /etc/nginx/sites-enabled/default >> "$LOG" 2>&1
  echo "ROLLBACK=yes" >> "$LOG" 2>&1
else echo "ROLLBACK=no" >> "$LOG" 2>&1; fi
sudo -n nginx -s reload >> "$LOG" 2>&1
echo "RELOAD_RC=$?" >> "$LOG" 2>&1

echo "--- [5/5] 复测 ---" >> "$LOG" 2>&1
for p in / /docs/ /docs/dev/nginx/reverse-proxy/ /docs/assets/global.css /articles /discuss /u/admin /privacy/ /sw.js; do
  c=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 18 "$SITE$p?v=$(date +%s)" 2>/dev/null || echo 000)
  echo "PUB $p -> $c" >> "$LOG" 2>&1
done
ART_HTML=$(curl -sS --max-time 18 "$SITE/articles" 2>/dev/null || echo '')
echo "ART_HAS_BOX=$(printf '%s' "$ART_HTML" | grep -c 'class="box"' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "ART_HEAD=$(printf '%s' "$ART_HTML" | head -c 160 | tr '\n' ' ')" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/scripts/autosave.py?ref=main" -o /tmp/autosave.py >> "$LOG" 2>&1
sudo -n python3 /tmp/autosave.py --once >> "$LOG" 2>&1
echo "SYNC_RC=$?" >> "$LOG" 2>&1
echo "=== FIX_V8_DONE ===" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/scripts/persist.py?ref=main" -o /tmp/persist.py >> "$LOG" 2>&1
GH_TOKEN="$GH_TOKEN" GITHUB_REPOSITORY="$REPO" BRANCH=main \
  python3 /tmp/persist.py "$LOG" state/fix_v8.log >> "$LOG" 2>&1
