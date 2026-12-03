#!/usr/bin/env bash
# 换成 PHP libcurl 网关（TLS 栈与直连 curl 一致），三层实测。
set -u
REPO="${GITHUB_REPOSITORY:-rainbowcrr-sys/github-console}"
A=(-H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github.raw")
BASE="https://api.github.com/repos/$REPO/contents"
LOG=/tmp/bil_gateway.log
: > "$LOG"
echo "=== BIL GATEWAY $(date -u +%FT%TZ) ===" >> "$LOG" 2>&1

echo "--- [1/6] 落 PHP 网关 ---" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/community/bil_gateway.php?ref=main&t=$(date +%s)" \
     -o /tmp/bil_gateway.php >> "$LOG" 2>&1
sudo -n cp /tmp/bil_gateway.php /var/www/html/community/bil_gateway.php >> "$LOG" 2>&1
sudo -n chown www-data:www-data /var/www/html/community/bil_gateway.php >> "$LOG" 2>&1
echo "PHP_LINT=$(sudo -n php -l /var/www/html/community/bil_gateway.php 2>&1 | head -1)" >> "$LOG" 2>&1
SOCK=$(grep -rhoE 'fastcgi_pass[[:space:]]+[^;]+;' /etc/nginx/sites-enabled/default 2>/dev/null | head -1 | sed -E 's/^fastcgi_pass[[:space:]]+//; s/;$//')
echo "FASTCGI_PASS=$SOCK" >> "$LOG" 2>&1
if [ -z "$SOCK" ]; then
  SOCK='unix:/run/php/php8.3-fpm.sock'
  echo "FASTCGI_FALLBACK=$SOCK" >> "$LOG" 2>&1
fi

echo "--- [2/6] 换 80 前缀为 fastcgi 网关（正则锚点） ---" >> "$LOG" 2>&1
sudo -n rm -f /etc/nginx/sites-enabled/*.bak.bil >> "$LOG" 2>&1
sudo -n cp /etc/nginx/sites-enabled/default \
     /etc/nginx/sites-available/default.bak.bil >> "$LOG" 2>&1
sudo -n env BIL_SOCK="$SOCK" python3 - <<'PY' >> "$LOG" 2>&1
import os, re
p = '/etc/nginx/sites-enabled/default'
sock = os.environ['BIL_SOCK']
loc = """location ^~ /__bil__/ {
    fastcgi_param SCRIPT_FILENAME /var/www/html/community/bil_gateway.php;
    fastcgi_param REQUEST_METHOD $request_method;
    fastcgi_param REQUEST_URI $request_uri;
    fastcgi_param QUERY_STRING $query_string;
    fastcgi_param SERVER_PROTOCOL $server_protocol;
    fastcgi_param GATEWAY_INTERFACE CGI/1.1;
    fastcgi_param SERVER_SOFTWARE nginx;
    fastcgi_param REMOTE_ADDR $remote_addr;
    fastcgi_param SERVER_NAME $server_name;
    fastcgi_param HTTPS on;
    fastcgi_pass %s;
}
""" % sock
s = open(p).read()
keep = []
for l in s.split('\n'):
    z = l.strip()
    if z.startswith('#') and any(k in z for k in
        ['插入到', 'Insert this block', 'Do not modify',
         'The edge Worker', 'Headers mimic', 'only adds one']):
        continue
    keep.append(l)
s = '\n'.join(keep)
i = s.find('location ^~ /__bil__/')
if i >= 0:
    j = s.find('{', i); depth = 0; end = None
    for k in range(j, len(s)):
        if s[k] == '{': depth += 1
        elif s[k] == '}':
            depth -= 1
            if depth == 0: end = k + 1; break
    if end: s = s[:i] + s[end:]
m = re.search(r'^\s*location\s+/\s*\{', s, re.M)
if not m:
    print('INSERT=anchor_missing')
else:
    open(p, 'w').write(s[:m.start()] + loc + '\n' + s[m.start():])
    print('INSERT=ok')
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
echo "LOC_GATEWAY=$(grep -c 'bil_gateway.php' /etc/nginx/sites-enabled/default 2>/dev/null | head -1)" >> "$LOG" 2>&1

echo "--- [3/6] 隧道前缀 ---" >> "$LOG" 2>&1
SITE=$(curl -sS --max-time 12 "${A[@]}" \
  "$BASE/state/services.json?ref=main&t=$(date +%s)" 2>/dev/null | \
  python3 -c 'import sys,json;print(json.load(sys.stdin).get("site",""))' 2>/dev/null || echo '')
echo "TUNNEL=$SITE" >> "$LOG" 2>&1
if [ -n "$SITE" ]; then
  for q in '/' '/zh-Hans'; do
    TC=$(curl -sS -o /tmp/bg_tun.html -w '%{http_code}' --max-time 30 \
         "$SITE/__bil__$q" 2>/dev/null || echo 000)
    echo "TUNNEL $q -> $TC bytes=$(wc -c < /tmp/bg_tun.html 2>/dev/null || echo 0) waf=$(grep -ci '出错啦\|precondition failed' /tmp/bg_tun.html 2>/dev/null | head -1) bili=$(grep -ci 'bilibili' /tmp/bg_tun.html 2>/dev/null | head -1)" >> "$LOG" 2>&1
  done
fi

echo "--- [4/6] 公网私有子域 ---" >> "$LOG" 2>&1
for i in 1 2 3; do
  PC=$(curl -sS -o /tmp/bg_pub.html -w '%{http_code}' --max-time 30 \
       "https://bil.rainbowcrrsys.de5.net/?v=$(date +%s)$i" 2>/dev/null || echo 000)
  echo "PUB_TRY$i=$PC" >> "$LOG" 2>&1
  [ "$PC" = "200" ] && break
  sleep 6
done
echo "PUB_BYTES=$(wc -c < /tmp/bg_pub.html 2>/dev/null || echo 0)" >> "$LOG" 2>&1
echo "PUB_TITLE=$(grep -o '<title>[^<]*</title>' /tmp/bg_pub.html 2>/dev/null | head -1 | tr '\n' ' ')" >> "$LOG" 2>&1
echo "PUB_BILI=$(grep -ci 'bilibili' /tmp/bg_pub.html 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "PUB_STATE=$(grep -ci '__INITIAL_STATE__\|bili-header\|bili-feed-card\|干杯\|bili-layout\|bili-video' /tmp/bg_pub.html 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "PUB_WAF=$(grep -ci '出错啦\|precondition failed\|风控' /tmp/bg_pub.html 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "PUB_HEAD=$(head -c 240 /tmp/bg_pub.html 2>/dev/null | tr '\n' ' ')" >> "$LOG" 2>&1

echo "--- [5/6] 主站零引用 + 全绿 ---" >> "$LOG" 2>&1
HID='bil.rainbowcrrsys.de5.net'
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

echo "--- [6/6] 同步 ---" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/scripts/autosave.py?ref=main" -o /tmp/autosave.py >> "$LOG" 2>&1
sudo -n python3 /tmp/autosave.py --once >> "$LOG" 2>&1
echo "SYNC_RC=$?" >> "$LOG" 2>&1

echo "=== BIL_GATEWAY_DONE ===" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/scripts/persist.py?ref=main" -o /tmp/persist.py >> "$LOG" 2>&1
GH_TOKEN="$GH_TOKEN" GITHUB_REPOSITORY="$REPO" BRANCH=main \
  python3 /tmp/persist.py "$LOG" state/bil_gateway.log >> "$LOG" 2>&1
