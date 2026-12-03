#!/usr/bin/env bash
# 收口：乱码修复 + 登录态持久化实测。
set -u
REPO="${GITHUB_REPOSITORY:-rainbowcrr-sys/github-console}"
A=(-H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github.raw")
BASE="https://api.github.com/repos/$REPO/contents"
LOG=/tmp/bil_login.log
: > "$LOG"
echo "=== BIL LOGIN $(date -u +%FT%TZ) ===" >> "$LOG" 2>&1
PUB='https://bil.rainbowcrrsys.de5.net'
HID='bil.rainbowcrrsys.de5.net'

echo "--- [1/5] 落 PHP 网关 v2（解压 + Cookie 罐 + POST 透传） ---" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/community/bil_gateway.php?ref=main&t=$(date +%s)" \
     -o /tmp/bil_gateway.php >> "$LOG" 2>&1
sudo -n cp /tmp/bil_gateway.php /var/www/html/community/bil_gateway.php >> "$LOG" 2>&1
sudo -n chown www-data:www-data /var/www/html/community/bil_gateway.php >> "$LOG" 2>&1
sudo -n mkdir -p /var/www/community-data/bil_cookies >> "$LOG" 2>&1
sudo -n chown -R www-data:www-data /var/www/community-data/bil_cookies >> "$LOG" 2>&1
sudo -n chmod 700 /var/www/community-data/bil_cookies >> "$LOG" 2>&1
echo "PHP_LINT=$(sudo -n php -l /var/www/html/community/bil_gateway.php 2>&1 | head -1)" >> "$LOG" 2>&1

echo "--- [2/5] nginx 补 HTTP_COOKIE 透传 ---" >> "$LOG" 2>&1
sudo -n rm -f /etc/nginx/sites-enabled/*.bak.bil >> "$LOG" 2>&1
sudo -n cp /etc/nginx/sites-enabled/default \
     /etc/nginx/sites-available/default.bak.bil >> "$LOG" 2>&1
sudo -n python3 - <<'PY' >> "$LOG" 2>&1
p = '/etc/nginx/sites-enabled/default'
s = open(p).read()
i = s.find('location ^~ /__bil__/')
if i < 0:
    print('COOKIE_INSERT=block_missing')
else:
    j = s.find('{', i); depth = 0; end = None
    for k in range(j, len(s)):
        if s[k] == '{': depth += 1
        elif s[k] == '}':
            depth -= 1
            if depth == 0: end = k + 1; break
    seg = s[i:end]
    if 'HTTP_COOKIE' in seg:
        print('COOKIE_INSERT=already')
    elif end:
        seg2 = seg.replace('    fastcgi_pass ',
            '    fastcgi_param HTTP_COOKIE $http_cookie;\n    fastcgi_pass ')
        open(p, 'w').write(s[:i] + seg2 + s[end:])
        print('COOKIE_INSERT=ok')
PY
sudo -n nginx -t >> "$LOG" 2>&1
T=$?
echo "NGINX_T_RC=$T" >> "$LOG" 2>&1
if [ "$T" != "0" ]; then
  sudo -n cp /etc/nginx/sites-available/default.bak.bil \
       /etc/nginx/sites-enabled/default >> "$LOG" 2>&1
  echo "ROLLBACK=yes" >> "$LOG" 2>&1
else
  echo "ROLLBACK=no" >> "$LOG" 2>&1
fi
sudo -n nginx -s reload >> "$LOG" 2>&1
echo "NGINX_RELOAD_RC=$?" >> "$LOG" 2>&1
echo "HTTP_COOKIE_PRESENT=$(grep -c 'HTTP_COOKIE' /etc/nginx/sites-enabled/default 2>/dev/null | head -1)" >> "$LOG" 2>&1

echo "--- [3/5] 公网：真实页面 + 不再乱码 ---" >> "$LOG" 2>&1
PC=$(curl -sS --compressed -o /tmp/bl_pub.html -D /tmp/bl_head -w '%{http_code}' \
     --max-time 30 "$PUB/?v=$(date +%s)" 2>/dev/null || echo 000)
echo "PUB_CODE=$PC" >> "$LOG" 2>&1
echo "PUB_BYTES=$(wc -c < /tmp/bl_pub.html 2>/dev/null || echo 0)" >> "$LOG" 2>&1
echo "PUB_HEAD=$(head -c 160 /tmp/bl_pub.html 2>/dev/null | tr '\n' ' ')" >> "$LOG" 2>&1
echo "PUB_TITLE=$(grep -o '<title>[^<]*</title>' /tmp/bl_pub.html 2>/dev/null | head -1 | tr '\n' ' ')" >> "$LOG" 2>&1
echo "PUB_BILI=$(grep -ci 'bilibili' /tmp/bl_pub.html 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "PUB_STATE=$(grep -ci '__INITIAL_STATE__\|bili-header\|bili-feed-card\|干杯\|bili-layout\|bili-video' /tmp/bl_pub.html 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "PUB_WAF=$(grep -ci '出错啦\|precondition failed\|风控' /tmp/bl_pub.html 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "PUB_GARBAGE=$(head -c 4 /tmp/bl_pub.html 2>/dev/null | grep -cP '[\x00-\x08]' || echo 0)" >> "$LOG" 2>&1
echo "PUB_SETCOOKIE=$(grep -i '^set-cookie:' /tmp/bl_head 2>/dev/null | head -1 | tr '\n' ' ')" >> "$LOG" 2>&1

echo "--- [4/5] 登录态保持：两次请求复用同一 sid ---" >> "$LOG" 2>&1
rm -f /tmp/bl_jar
C1=$(curl -sS --compressed -c /tmp/bl_jar -o /dev/null -w '%{http_code}' \
     --max-time 30 "$PUB/?v=a$(date +%s)" 2>/dev/null || echo 000)
SID1=$(grep -o 'rb_bil_sid[[:space:]]*[a-f0-9]\{32\}' /tmp/bl_jar 2>/dev/null | grep -o '[a-f0-9]\{32\}' | head -1)
C2=$(curl -sS --compressed -b /tmp/bl_jar -c /tmp/bl_jar2 -o /dev/null -w '%{http_code}' \
     --max-time 30 "$PUB/?v=b$(date +%s)" 2>/dev/null || echo 000)
SID2=$(grep -o 'rb_bil_sid[[:space:]]*[a-f0-9]\{32\}' /tmp/bl_jar2 2>/dev/null | grep -o '[a-f0-9]\{32\}' | head -1)
echo "LOGIN_REQ1=$C1 LOGIN_REQ2=$C2" >> "$LOG" 2>&1
echo "SID1=$SID1" >> "$LOG" 2>&1
echo "SID2=$SID2" >> "$LOG" 2>&1
if [ -n "$SID1" ] && [ "$SID1" = "$SID2" ]; then
  echo "SID_REUSE=yes" >> "$LOG" 2>&1
else
  echo "SID_REUSE=no" >> "$LOG" 2>&1
fi
echo "JAR_FILES=$(sudo -n ls /var/www/community-data/bil_cookies/ 2>/dev/null | wc -l)" >> "$LOG" 2>&1
echo "JAR_EXISTS=$(sudo -n test -f /var/www/community-data/bil_cookies/$SID1.txt && echo yes || echo no)" >> "$LOG" 2>&1
echo "JAR_BYTES=$(sudo -n wc -c < /var/www/community-data/bil_cookies/$SID1.txt 2>/dev/null || echo 0)" >> "$LOG" 2>&1

echo "--- [5/5] 主站零引用 + 全绿 + 同步 ---" >> "$LOG" 2>&1
TOTAL=0
for p in / /login /register /u/admin /weekly /search; do
  B=$(curl -sS --max-time 16 "https://rainbowcrrsys.de5.net$p" 2>/dev/null || echo '')
  N=$(printf '%s' "$B" | grep -c -- "$HID" 2>/dev/null | head -1)
  echo "MAIN_NO_LINK $p -> $N" >> "$LOG" 2>&1
  TOTAL=$((TOTAL + ${N:-0}))
done
echo "MAIN_LINK_TOTAL=$TOTAL" >> "$LOG" 2>&1
echo "MAIN_BIL_PREFIX=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 14 \
      https://rainbowcrrsys.de5.net/__bil__/ 2>/dev/null || echo 000)" >> "$LOG" 2>&1
for p in / /login /register /u/admin /weekly /search /assets/style.css /api/weekly.json; do
  c=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 16 \
      "https://rainbowcrrsys.de5.net$p" 2>/dev/null || echo 000)
  echo "MAIN $p -> $c" >> "$LOG" 2>&1
done
curl -fsS "${A[@]}" "$BASE/scripts/autosave.py?ref=main" -o /tmp/autosave.py >> "$LOG" 2>&1
sudo -n python3 /tmp/autosave.py --once >> "$LOG" 2>&1
echo "SYNC_RC=$?" >> "$LOG" 2>&1

echo "=== BIL_LOGIN_DONE ===" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/scripts/persist.py?ref=main" -o /tmp/persist.py >> "$LOG" 2>&1
GH_TOKEN="$GH_TOKEN" GITHUB_REPOSITORY="$REPO" BRANCH=main \
  python3 /tmp/persist.py "$LOG" state/bil_login.log >> "$LOG" 2>&1
