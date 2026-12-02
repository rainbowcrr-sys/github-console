#!/usr/bin/env bash
# 实测：公网固定域名到底返回什么 body，顺带验 Apache 与 nginx index 优先级。
set -u
REPO="${GITHUB_REPOSITORY:-rainbowcrr-sys/github-console}"
A=(-H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github.raw")
LOG=/tmp/okfix.log
: > "$LOG"
echo "=== OK_TRUE FIX PROBE $(date -u +%FT%TZ) ===" >> "$LOG" 2>&1

# 根域必须落到前端控制器：清 Apache 默认页残留，并让 index.php 优先于 index.html
CFG=/etc/nginx/sites-enabled/default
if [ -f "$CFG" ]; then
  if grep -q '^[[:space:]]*index ' "$CFG"; then
    sudo -n sed -i -E 's/^[[:space:]]*index [^;]+;/    index index.php index.html;/' "$CFG" 2>/dev/null || true
  else
    sudo -n sed -i '0,/server \{/s//server {\n    index index.php index.html;/' "$CFG" 2>/dev/null || true
  fi
  sudo -n nginx -t >> "$LOG" 2>&1 && sudo -n nginx -s reload >> "$LOG" 2>&1
  echo "NGINX_FIX=done" >> "$LOG" 2>&1
fi
# 按内容认出 Apache2 默认页就删，自己的文件不动
if [ -f /var/www/html/index.html ] && grep -qi 'Apache2 Ubuntu Default Page\|It works!' /var/www/html/index.html 2>/dev/null; then
  sudo -n rm -f /var/www/html/index.html
  echo "APACHE_PAGE_REMOVED=yes" >> "$LOG" 2>&1
fi

echo "--- 本地 80 ---" >> "$LOG" 2>&1
echo "LOCAL_CODE=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 10 http://127.0.0.1/ 2>/dev/null || echo 000)" >> "$LOG" 2>&1
LB=$(curl -sS --max-time 10 http://127.0.0.1/ 2>/dev/null | head -c 400 | tr '\n' ' ')
echo "LOCAL_BODY=$LB" >> "$LOG" 2>&1

echo "--- 公网固定域名 ---" >> "$LOG" 2>&1
echo "PUB_CODE=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 18 https://rainbowcrrsys.de5.net/ 2>/dev/null || echo 000)" >> "$LOG" 2>&1
PB=$(curl -sS --max-time 18 https://rainbowcrrsys.de5.net/ 2>/dev/null | head -c 600 | tr '\n' ' ')
echo "PUB_BODY=$PB" >> "$LOG" 2>&1

echo "--- 判定 ---" >> "$LOG" 2>&1
FULL=$(curl -sS --max-time 18 https://rainbowcrrsys.de5.net/ 2>/dev/null | head -c 4000)
if echo "$FULL" | grep -q 'gh-head'; then
  echo "VERDICT=COMMUNITY_HOME" >> "$LOG" 2>&1
elif echo "$FULL" | grep -q '"ok":true'; then
  echo "VERDICT=STILL_OK_TRUE" >> "$LOG" 2>&1
elif echo "$FULL" | grep -qi 'It works!'; then
  echo "VERDICT=APACHE_DEFAULT" >> "$LOG" 2>&1
elif echo "$FULL" | grep -q 'GITHUB-CONSOLE-CLEAN'; then
  echo "VERDICT=PLACEHOLDER" >> "$LOG" 2>&1
elif echo "$FULL" | grep -q '服务正在恢复'; then
  echo "VERDICT=RECOVERING" >> "$LOG" 2>&1
elif echo "$FULL" | grep -q '服务切换中'; then
  echo "VERDICT=SWITCHING" >> "$LOG" 2>&1
else
  echo "VERDICT=OTHER" >> "$LOG" 2>&1
fi
echo "BODY_HAS_ADMIN_UI=$(echo "$FULL" | grep -c 'gh-brand')" >> "$LOG" 2>&1
echo "BODY_HAS_THEME=$(echo "$FULL" | grep -c 'data-theme')" >> "$LOG" 2>&1

echo "--- 文件与包 ---" >> "$LOG" 2>&1
echo "INDEX_HTML=$(head -c 140 /var/www/html/index.html 2>/dev/null | tr '\n' ' ')" >> "$LOG" 2>&1
echo "INDEX_HTML_EXISTS=$(test -f /var/www/html/index.html && echo yes || echo no)" >> "$LOG" 2>&1
echo "INDEX_PHP_EXISTS=$(test -f /var/www/html/index.php && echo yes || echo no)" >> "$LOG" 2>&1
echo "NGINX_INDEX=$(grep -rh '^[[:space:]]*index ' /etc/nginx/sites-enabled/ /etc/nginx/conf.d/ 2>/dev/null | head -3 | tr '\n' ' ')" >> "$LOG" 2>&1
echo "APACHE_DPKG=$(dpkg -l apache2 2>/dev/null | tail -1 | tr '\n' ' ')" >> "$LOG" 2>&1
echo "APACHE_DIR=$(test -d /etc/apache2 && echo yes || echo no)" >> "$LOG" 2>&1
echo "PORT80=$(ss -lntp 2>/dev/null | grep ':80 ' | tr '\n' ' ')" >> "$LOG" 2>&1

echo "--- 其他入口 ---" >> "$LOG" 2>&1
for p in /login /register /u/admin /weekly /api/weekly.json /_sys/control /community/register.php; do
  c=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 14 \
      "https://rainbowcrrsys.de5.net$p" 2>/dev/null || echo 000)
  echo "PUB $p -> $c" >> "$LOG" 2>&1
done

echo "--- 服务清单 ---" >> "$LOG" 2>&1
echo "SERVICES_STATUS=$(curl -sS --max-time 10 'https://api.github.com/repos/rainbowcrr-sys/github-console/contents/state/services.json?ref=main' -H 'Accept: application/vnd.github.raw' 2>/dev/null | python3 -c 'import sys,json;d=json.load(sys.stdin);print(d.get("status"),d.get("site","")[:70])' 2>/dev/null || echo '?')" >> "$LOG" 2>&1

echo "=== PROBE_DONE ===" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "https://api.github.com/repos/$REPO/contents/scripts/persist.py?ref=main" -o /tmp/persist.py >> "$LOG" 2>&1
GH_TOKEN="$GH_TOKEN" GITHUB_REPOSITORY="$REPO" BRANCH=main \
  python3 /tmp/persist.py "$LOG" state/ok_fix_probe.log >> "$LOG" 2>&1
echo "=== PERSISTED ===" >> "$LOG" 2>&1
