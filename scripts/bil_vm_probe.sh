#!/usr/bin/env bash
# 在 VM 上落地私有转发界面（8089 反代 + 80 的 /__bil__/ 前缀），实测，主站零引用核验。
set -u
REPO="${GITHUB_REPOSITORY:-rainbowcrr-sys/github-console}"
A=(-H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github.raw")
BASE="https://api.github.com/repos/$REPO/contents"
LOG=/tmp/bil_vm.log
: > "$LOG"
echo "=== BIL VM PROBE v2 $(date -u +%FT%TZ) ===" >> "$LOG" 2>&1

echo "--- [1/7] 装 8089 独立反代 ---" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/community/bil-proxy.conf?ref=main&t=$(date +%s)" \
     -o /tmp/bil-proxy.conf >> "$LOG" 2>&1
echo "CONF_DL_RC=$?" >> "$LOG" 2>&1
sudo -n cp /tmp/bil-proxy.conf /etc/nginx/sites-available/bil-proxy.conf >> "$LOG" 2>&1
sudo -n ln -sf /etc/nginx/sites-available/bil-proxy.conf \
     /etc/nginx/sites-enabled/bil-proxy.conf >> "$LOG" 2>&1

echo "--- [2/7] 往 80 的 default 插入 /__bil__/ location（幂等、失败回滚） ---" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/community/bil-80-location.conf?ref=main&t=$(date +%s)" \
     -o /tmp/bil-loc.conf >> "$LOG" 2>&1
# 备份绝不能放在 sites-enabled/ 里：nginx 会 include sites-enabled/*，
# 多出一份含 default_server 的文件就会报 duplicate default server。
sudo -n rm -f /etc/nginx/sites-enabled/default.bak.bil >> "$LOG" 2>&1
sudo -n cp /etc/nginx/sites-enabled/default \
     /etc/nginx/sites-available/default.bak.bil >> "$LOG" 2>&1
sudo -n python3 - <<'PY' >> "$LOG" 2>&1
p = '/etc/nginx/sites-enabled/default'
loc = open('/tmp/bil-loc.conf').read().strip()
s = open(p).read()
if '__bil__' in s:
    print('INSERT=already')
else:
    i = s.find('location / {')
    if i < 0:
        print('INSERT=anchor_missing')
    else:
        s = s[:i] + loc + '\n\n' + s[i:]
        open(p, 'w').write(s)
        print('INSERT=ok')
PY
sudo -n nginx -t >> "$LOG" 2>&1
T=$?
echo "NGINX_T_RC=$T" >> "$LOG" 2>&1
if [ "$T" != "0" ]; then
  sudo -n cp /etc/nginx/sites-available/default.bak.bil \
       /etc/nginx/sites-enabled/default >> "$LOG" 2>&1
  sudo -n nginx -t >> "$LOG" 2>&1
  echo "ROLLBACK=yes" >> "$LOG" 2>&1
else
  echo "ROLLBACK=no" >> "$LOG" 2>&1
fi
sudo -n nginx -s reload >> "$LOG" 2>&1
echo "NGINX_RELOAD_RC=$?" >> "$LOG" 2>&1
echo "PORT8089=$(ss -lntp 2>/dev/null | grep ':8089 ' | head -1 | tr '\n' ' ')" >> "$LOG" 2>&1
echo "LOC_PRESENT=$(grep -c '__bil__' /etc/nginx/sites-enabled/default 2>/dev/null | head -1)" >> "$LOG" 2>&1

echo "--- [3/7] 本地 80 前缀实测 ---" >> "$LOG" 2>&1
LC=$(curl -sS -o /tmp/bil_loc.html -w '%{http_code}' --max-time 25 \
     -H 'X-Bil-Proxy: 1' http://127.0.0.1/__bil__/ 2>/dev/null || echo 000)
echo "LOCAL_CODE=$LC" >> "$LOG" 2>&1
echo "LOCAL_BYTES=$(wc -c < /tmp/bil_loc.html 2>/dev/null || echo 0)" >> "$LOG" 2>&1
echo "LOCAL_HEAD=$(head -c 200 /tmp/bil_loc.html 2>/dev/null | tr '\n' ' ')" >> "$LOG" 2>&1
echo "LOCAL_IS_COMMUNITY=$(grep -ci 'gh-head\|社区' /tmp/bil_loc.html 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "LOCAL_IS_BILI=$(grep -ci 'bilibili\|Site Redirect\|nantianmen' /tmp/bil_loc.html 2>/dev/null | head -1)" >> "$LOG" 2>&1

echo "--- [4/7] 经主站隧道实测（Host 保持隧道域名） ---" >> "$LOG" 2>&1
SITE=$(curl -sS --max-time 12 "${A[@]}" \
  "$BASE/state/services.json?ref=main&t=$(date +%s)" 2>/dev/null | \
  python3 -c 'import sys,json;print(json.load(sys.stdin).get("site",""))' 2>/dev/null || echo '')
echo "TUNNEL=$SITE" >> "$LOG" 2>&1
if [ -n "$SITE" ]; then
  TC=$(curl -sS -o /tmp/bil_tun.html -w '%{http_code}' --max-time 25 \
       "$SITE/__bil__/" 2>/dev/null || echo 000)
  echo "TUNNEL_CODE=$TC" >> "$LOG" 2>&1
  echo "TUNNEL_BYTES=$(wc -c < /tmp/bil_tun.html 2>/dev/null || echo 0)" >> "$LOG" 2>&1
  echo "TUNNEL_HEAD=$(head -c 200 /tmp/bil_tun.html 2>/dev/null | tr '\n' ' ')" >> "$LOG" 2>&1
  echo "TUNNEL_IS_BILI=$(grep -ci 'bilibili\|Site Redirect\|nantianmen' /tmp/bil_tun.html 2>/dev/null | head -1)" >> "$LOG" 2>&1
fi

echo "--- [5/7] 主站页面零引用核验 ---" >> "$LOG" 2>&1
HID='bil.rainbowcrrsys.de5.net'
TOTAL=0
for p in / /login /register /u/admin /weekly /search; do
  B=$(curl -sS --max-time 16 "https://rainbowcrrsys.de5.net$p" 2>/dev/null || echo '')
  N=$(printf '%s' "$B" | grep -c -- "$HID" 2>/dev/null | head -1)
  echo "MAIN_NO_LINK $p -> $N" >> "$LOG" 2>&1
  TOTAL=$((TOTAL + ${N:-0}))
done
echo "MAIN_LINK_TOTAL=$TOTAL" >> "$LOG" 2>&1
echo "ASSETS_NO_LINK=$(cat /var/www/html/assets/style.css /var/www/html/assets/md-editor.js 2>/dev/null | grep -c -- "$HID" 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "PHP_NO_LINK=$(cat /var/www/html/index.php /var/www/html/community/*.php 2>/dev/null | grep -c -- "$HID" 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "NGINX_CONF_NO_LINK=$(grep -c -- "$HID" /etc/nginx/sites-available/bil-proxy.conf /etc/nginx/sites-enabled/default 2>/dev/null | grep -v ':0' | wc -l)" >> "$LOG" 2>&1

echo "--- [6/7] 主站仍全绿 ---" >> "$LOG" 2>&1
for p in / /login /register /u/admin /weekly /search /assets/style.css /api/weekly.json \
         /_sys/control /community/register.php; do
  c=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 16 \
      "https://rainbowcrrsys.de5.net$p" 2>/dev/null || echo 000)
  echo "MAIN $p -> $c" >> "$LOG" 2>&1
done

echo "--- [7/7] 强制同步（nginx 配置随快照走，换 VM 自动回来） ---" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/scripts/autosave.py?ref=main" -o /tmp/autosave.py >> "$LOG" 2>&1
sudo -n python3 /tmp/autosave.py --once >> "$LOG" 2>&1
echo "SYNC_RC=$?" >> "$LOG" 2>&1

echo "=== BIL_VM_DONE ===" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/scripts/persist.py?ref=main" -o /tmp/persist.py >> "$LOG" 2>&1
GH_TOKEN="$GH_TOKEN" GITHUB_REPOSITORY="$REPO" BRANCH=main \
  python3 /tmp/persist.py "$LOG" state/bil_vm.log >> "$LOG" 2>&1
