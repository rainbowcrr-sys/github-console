#!/usr/bin/env bash
# 收口：清掉 sites-enabled 里的残留备份 → 插入 /__bil__/ → reload → 三层实测。
# 用全新日志文件名，避免命中旧日志。
set -u
REPO="${GITHUB_REPOSITORY:-rainbowcrr-sys/github-console}"
A=(-H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github.raw")
BASE="https://api.github.com/repos/$REPO/contents"
LOG=/tmp/bil_fix.log
: > "$LOG"
echo "=== BIL FIX $(date -u +%FT%TZ) ===" >> "$LOG" 2>&1

echo "--- [1/6] 清残留 + 备份到安全目录 ---" >> "$LOG" 2>&1
# 上一轮把备份放在 sites-enabled/，nginx include * 会把它当第二份配置加载
sudo -n rm -f /etc/nginx/sites-enabled/default.bak.bil \
     /etc/nginx/sites-enabled/*.bak.bil >> "$LOG" 2>&1
echo "SITES_ENABLED_NOW=$(ls /etc/nginx/sites-enabled/ 2>/dev/null | tr '\n' ' ')" >> "$LOG" 2>&1
sudo -n cp /etc/nginx/sites-enabled/default \
     /etc/nginx/sites-available/default.bak.bil >> "$LOG" 2>&1

echo "--- [2/6] 插入 /__bil__/ location（幂等） ---" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/community/bil-80-location.conf?ref=main&t=$(date +%s)" \
     -o /tmp/bil-loc.conf >> "$LOG" 2>&1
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
        open(p, 'w').write(s[:i] + loc + '\n\n' + s[i:])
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
echo "LOC_PRESENT=$(grep -c '__bil__' /etc/nginx/sites-enabled/default 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "PORT8089=$(ss -lntp 2>/dev/null | grep ':8089 ' | head -1 | tr '\n' ' ')" >> "$LOG" 2>&1

echo "--- [3/6] 本地 80 前缀 + 隧道前缀 ---" >> "$LOG" 2>&1
LC=$(curl -sS -o /tmp/bf_loc.html -w '%{http_code}' --max-time 25 \
     http://127.0.0.1/__bil__/ 2>/dev/null || echo 000)
echo "LOCAL_CODE=$LC" >> "$LOG" 2>&1
echo "LOCAL_BYTES=$(wc -c < /tmp/bf_loc.html 2>/dev/null || echo 0)" >> "$LOG" 2>&1
echo "LOCAL_HEAD=$(head -c 180 /tmp/bf_loc.html 2>/dev/null | tr '\n' ' ')" >> "$LOG" 2>&1
echo "LOCAL_IS_BILI=$(grep -ci 'bilibili\|Site Redirect\|nantianmen' /tmp/bf_loc.html 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "LOCAL_IS_COMMUNITY=$(grep -ci 'gh-head\|社区' /tmp/bf_loc.html 2>/dev/null | head -1)" >> "$LOG" 2>&1
SITE=$(curl -sS --max-time 12 "${A[@]}" \
  "$BASE/state/services.json?ref=main&t=$(date +%s)" 2>/dev/null | \
  python3 -c 'import sys,json;print(json.load(sys.stdin).get("site",""))' 2>/dev/null || echo '')
echo "TUNNEL=$SITE" >> "$LOG" 2>&1
if [ -n "$SITE" ]; then
  TC=$(curl -sS -o /tmp/bf_tun.html -w '%{http_code}' --max-time 25 \
       "$SITE/__bil__/" 2>/dev/null || echo 000)
  echo "TUNNEL_CODE=$TC" >> "$LOG" 2>&1
  echo "TUNNEL_BYTES=$(wc -c < /tmp/bf_tun.html 2>/dev/null || echo 0)" >> "$LOG" 2>&1
  echo "TUNNEL_HEAD=$(head -c 180 /tmp/bf_tun.html 2>/dev/null | tr '\n' ' ')" >> "$LOG" 2>&1
  echo "TUNNEL_IS_BILI=$(grep -ci 'bilibili\|Site Redirect\|nantianmen' /tmp/bf_tun.html 2>/dev/null | head -1)" >> "$LOG" 2>&1
fi

echo "--- [4/6] 公网私有子域（VM 出口 curl，走真实 Worker 链路） ---" >> "$LOG" 2>&1
for i in 1 2 3; do
  PC=$(curl -sS -o /tmp/bf_pub.html -w '%{http_code}' --max-time 30 \
       "https://bil.rainbowcrrsys.de5.net/?v=$(date +%s)$i" 2>/dev/null || echo 000)
  echo "PUB_TRY$i=$PC" >> "$LOG" 2>&1
  if [ "$PC" = "200" ]; then break; fi
  sleep 5
done
echo "PUB_BYTES=$(wc -c < /tmp/bf_pub.html 2>/dev/null || echo 0)" >> "$LOG" 2>&1
echo "PUB_TITLE=$(grep -o '<title>[^<]*</title>' /tmp/bf_pub.html 2>/dev/null | head -1 | tr '\n' ' ')" >> "$LOG" 2>&1
echo "PUB_BILI=$(grep -ci 'bilibili' /tmp/bf_pub.html 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "PUB_STATE=$(grep -ci '__INITIAL_STATE__\|bili-header\|bili-feed-card\|干杯\|bili-layout' /tmp/bf_pub.html 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "PUB_WAF=$(grep -ci 'precondition failed\|出错啦\|风控' /tmp/bf_pub.html 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "PUB_HEAD=$(head -c 220 /tmp/bf_pub.html 2>/dev/null | tr '\n' ' ')" >> "$LOG" 2>&1

echo "--- [5/6] 主站零引用 + 主站全绿 ---" >> "$LOG" 2>&1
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

echo "--- [6/6] 强制同步 ---" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/scripts/autosave.py?ref=main" -o /tmp/autosave.py >> "$LOG" 2>&1
sudo -n python3 /tmp/autosave.py --once >> "$LOG" 2>&1
echo "SYNC_RC=$?" >> "$LOG" 2>&1

echo "=== BIL_FIX_DONE ===" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/scripts/persist.py?ref=main" -o /tmp/persist.py >> "$LOG" 2>&1
GH_TOKEN="$GH_TOKEN" GITHUB_REPOSITORY="$REPO" BRANCH=main \
  python3 /tmp/persist.py "$LOG" state/bil_fix.log >> "$LOG" 2>&1
