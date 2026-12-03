#!/usr/bin/env bash
set -u
REPO="${GITHUB_REPOSITORY:-rainbowcrr-sys/github-console}"
A=(-H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github.raw")
BASE="https://api.github.com/repos/$REPO/contents"
LOG=/tmp/bil_diag.log
: > "$LOG"
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
echo "=== BIL DIAG $(date -u +%FT%TZ) ===" >> "$LOG" 2>&1

echo "--- 8089 响应头（不加 -L，避免重定向环） ---" >> "$LOG" 2>&1
sudo -n curl -sS --max-time 20 -D /tmp/bd_head -o /dev/null \
  http://127.0.0.1:8089/ >> "$LOG" 2>&1
echo "8089_LOCATION=$(grep -i '^location:' /tmp/bd_head 2>/dev/null | head -1 | tr '\n' ' ')" >> "$LOG" 2>&1
echo "8089_HEAD=$(head -12 /tmp/bd_head 2>/dev/null | tr '\n' ' ')" >> "$LOG" 2>&1

echo "--- VM 出口直连 B 站（桌面 UA） ---" >> "$LOG" 2>&1
sudo -n curl -sS --max-time 25 -o /tmp/bd_direct.html \
  -w 'DIRECT_CODE=%{http_code}\n' \
  -A "$UA" -H 'Accept-Language: zh-CN,zh;q=0.9' \
  -H 'Accept: text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8' \
  -H 'Referer: https://www.bilibili.com/' \
  https://www.bilibili.com/ >> "$LOG" 2>&1
echo "DIRECT_BYTES=$(wc -c < /tmp/bd_direct.html 2>/dev/null || echo 0)" >> "$LOG" 2>&1
echo "DIRECT_TITLE=$(grep -o '<title>[^<]*</title>' /tmp/bd_direct.html 2>/dev/null | head -1 | tr '\n' ' ')" >> "$LOG" 2>&1
echo "DIRECT_BILI=$(grep -ci 'bilibili' /tmp/bd_direct.html 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "DIRECT_STATE=$(grep -ci '__INITIAL_STATE__\|干杯\|bili-header\|bili-feed-card' /tmp/bd_direct.html 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "DIRECT_WAF=$(grep -ci 'precondition failed\|412\|风控\|出错啦' /tmp/bd_direct.html 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "DIRECT_HEAD=$(head -c 220 /tmp/bd_direct.html 2>/dev/null | tr '\n' ' ')" >> "$LOG" 2>&1

echo "--- 带 buvid3 cookie 再试一次 ---" >> "$LOG" 2>&1
sudo -n curl -sS --max-time 25 -o /tmp/bd_cookie.html \
  -w 'COOKIE_CODE=%{http_code}\n' \
  -A "$UA" -H 'Accept-Language: zh-CN,zh;q=0.9' \
  -H 'Cookie: buvid3=8F3A2C1D-1234-4B56-9ABC-DEF012345678infoc; b_nut=1700000000' \
  https://www.bilibili.com/ >> "$LOG" 2>&1
echo "COOKIE_BYTES=$(wc -c < /tmp/bd_cookie.html 2>/dev/null || echo 0)" >> "$LOG" 2>&1
echo "COOKIE_TITLE=$(grep -o '<title>[^<]*</title>' /tmp/bd_cookie.html 2>/dev/null | head -1 | tr '\n' ' ')" >> "$LOG" 2>&1
echo "COOKIE_STATE=$(grep -ci '__INITIAL_STATE__\|干杯\|bili-header' /tmp/bd_cookie.html 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "COOKIE_WAF=$(grep -ci 'precondition failed\|412\|出错啦' /tmp/bd_cookie.html 2>/dev/null | head -1)" >> "$LOG" 2>&1

echo "--- 当前隧道 host ---" >> "$LOG" 2>&1
SITE=$(curl -sS --max-time 12 "${A[@]}" \
  "$BASE/state/services.json?ref=main&t=$(date +%s)" 2>/dev/null | \
  python3 -c 'import sys,json;print(json.load(sys.stdin).get("site",""))' 2>/dev/null || echo '')
echo "TUNNEL=$SITE" >> "$LOG" 2>&1
if [ -n "$SITE" ]; then
  echo "--- 通过隧道传自定义 Host，看 nginx 是否认 ---" >> "$LOG" 2>&1
  curl -sS --max-time 18 -o /tmp/bd_host.html -w 'HOST_CODE=%{http_code}\n' \
    -H 'Host: bil.rainbowcrrsys.de5.net' "$SITE/" >> "$LOG" 2>&1
  echo "HOST_BYTES=$(wc -c < /tmp/bd_host.html 2>/dev/null || echo 0)" >> "$LOG" 2>&1
  echo "HOST_HEAD=$(head -c 160 /tmp/bd_host.html 2>/dev/null | tr '\n' ' ')" >> "$LOG" 2>&1
fi

echo "=== BIL_DIAG_DONE ===" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/scripts/persist.py?ref=main" -o /tmp/persist.py >> "$LOG" 2>&1
GH_TOKEN="$GH_TOKEN" GITHUB_REPOSITORY="$REPO" BRANCH=main \
  python3 /tmp/persist.py "$LOG" state/bil_diag.log >> "$LOG" 2>&1
