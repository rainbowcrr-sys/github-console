#!/usr/bin/env bash
# 最终收口：清旧段与旧注释 → 插入一跳反代（正则锚点）→ 三层实测。
set -u
REPO="${GITHUB_REPOSITORY:-rainbowcrr-sys/github-console}"
A=(-H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github.raw")
BASE="https://api.github.com/repos/$REPO/contents"
LOG=/tmp/bil_final.log
: > "$LOG"
echo "=== BIL FINAL $(date -u +%FT%TZ) ===" >> "$LOG" 2>&1
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'

echo "--- [1/6] 清残留备份 + 备份到安全目录 ---" >> "$LOG" 2>&1
sudo -n rm -f /etc/nginx/sites-enabled/*.bak.bil >> "$LOG" 2>&1
echo "SITES_ENABLED=$(ls /etc/nginx/sites-enabled/ 2>/dev/null | tr '\n' ' ')" >> "$LOG" 2>&1
sudo -n cp /etc/nginx/sites-enabled/default \
     /etc/nginx/sites-available/default.bak.bil >> "$LOG" 2>&1

echo "--- [2/6] 换一跳反代（正则锚点，先删旧段与旧注释） ---" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/community/bil-80-location.conf?ref=main&t=$(date +%s)" \
     -o /tmp/bil-loc.conf >> "$LOG" 2>&1
sudo -n python3 - <<'PY' >> "$LOG" 2>&1
import re
p = '/etc/nginx/sites-enabled/default'
loc = open('/tmp/bil-loc.conf').read().strip()
s = open(p).read()
# 清掉历次插入留下的说明注释，避免裸中文落在配置里
keep = []
for l in s.split('\n'):
    z = l.strip()
    if z.startswith('#') and any(k in z for k in
        ['插入到', 'Insert this block', 'Do not modify',
         'The edge Worker', 'Headers mimic', 'only adds one']):
        continue
    keep.append(l)
s = '\n'.join(keep)
# 删旧的 /__bil__/ 段（配对大括号）
i = s.find('location ^~ /__bil__/')
if i >= 0:
    j = s.find('{', i); depth = 0; end = None
    for k in range(j, len(s)):
        if s[k] == '{': depth += 1
        elif s[k] == '}':
            depth -= 1
            if depth == 0: end = k + 1; break
    if end: s = s[:i] + s[end:]
# 用行首正则找真正的 location，绝不命中注释里的字符串
m = re.search(r'^\s*location\s+/\s*\{', s, re.M)
if not m:
    print('INSERT=anchor_missing')
else:
    k = m.start()
    open(p, 'w').write(s[:k] + loc + '\n\n' + s[k:])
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
echo "LOC_PRESENT=$(grep -c '__bil__' /etc/nginx/sites-enabled/default 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "LOC_ONESHOP=$(grep -c 'proxy_pass https://www.bilibili.com' /etc/nginx/sites-enabled/default 2>/dev/null | head -1)" >> "$LOG" 2>&1

echo "--- [3/6] VM 出口直连 B 站对照 ---" >> "$LOG" 2>&1
for u in 'https://www.bilibili.com/' 'https://www.bilibili.com/zh-Hans'; do
  C=$(curl -sS -o /tmp/bf_direct.html -w '%{http_code}' --max-time 25 \
      -A "$UA" -H 'Accept-Language: zh-CN,zh;q=0.9' \
      -H 'Referer: https://www.bilibili.com/' "$u" 2>/dev/null || echo 000)
  echo "DIRECT $u -> $C bytes=$(wc -c < /tmp/bf_direct.html 2>/dev/null || echo 0) waf=$(grep -ci '出错啦\|precondition failed' /tmp/bf_direct.html 2>/dev/null | head -1)" >> "$LOG" 2>&1
done

echo "--- [4/6] 隧道前缀（/ 与 /zh-Hans 两个都测） ---" >> "$LOG" 2>&1
SITE=$(curl -sS --max-time 12 "${A[@]}" \
  "$BASE/state/services.json?ref=main&t=$(date +%s)" 2>/dev/null | \
  python3 -c 'import sys,json;print(json.load(sys.stdin).get("site",""))' 2>/dev/null || echo '')
echo "TUNNEL=$SITE" >> "$LOG" 2>&1
if [ -n "$SITE" ]; then
  for q in '/' '/zh-Hans'; do
    TC=$(curl -sS -o /tmp/bf_tun.html -w '%{http_code}' --max-time 25 \
         "$SITE/__bil__$q" 2>/dev/null || echo 000)
    echo "TUNNEL $q -> $TC bytes=$(wc -c < /tmp/bf_tun.html 2>/dev/null || echo 0) waf=$(grep -ci '出错啦\|precondition failed' /tmp/bf_tun.html 2>/dev/null | head -1) bili=$(grep -ci 'bilibili' /tmp/bf_tun.html 2>/dev/null | head -1)" >> "$LOG" 2>&1
  done
fi

echo "--- [5/6] 公网私有子域 ---" >> "$LOG" 2>&1
for i in 1 2 3; do
  PC=$(curl -sS -o /tmp/bf_pub.html -w '%{http_code}' --max-time 30 \
       "https://bil.rainbowcrrsys.de5.net/?v=$(date +%s)$i" 2>/dev/null || echo 000)
  echo "PUB_TRY$i=$PC" >> "$LOG" 2>&1
  [ "$PC" = "200" ] && break
  sleep 6
done
echo "PUB_BYTES=$(wc -c < /tmp/bf_pub.html 2>/dev/null || echo 0)" >> "$LOG" 2>&1
echo "PUB_TITLE=$(grep -o '<title>[^<]*</title>' /tmp/bf_pub.html 2>/dev/null | head -1 | tr '\n' ' ')" >> "$LOG" 2>&1
echo "PUB_BILI=$(grep -ci 'bilibili' /tmp/bf_pub.html 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "PUB_STATE=$(grep -ci '__INITIAL_STATE__\|bili-header\|bili-feed-card\|干杯\|bili-layout\|bili-video' /tmp/bf_pub.html 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "PUB_WAF=$(grep -ci '出错啦\|precondition failed\|风控' /tmp/bf_pub.html 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "PUB_HEAD=$(head -c 240 /tmp/bf_pub.html 2>/dev/null | tr '\n' ' ')" >> "$LOG" 2>&1

echo "--- [6/6] 主站零引用 + 全绿 + 同步 ---" >> "$LOG" 2>&1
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
curl -fsS "${A[@]}" "$BASE/scripts/autosave.py?ref=main" -o /tmp/autosave.py >> "$LOG" 2>&1
sudo -n python3 /tmp/autosave.py --once >> "$LOG" 2>&1
echo "SYNC_RC=$?" >> "$LOG" 2>&1

echo "=== BIL_FINAL_DONE ===" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/scripts/persist.py?ref=main" -o /tmp/persist.py >> "$LOG" 2>&1
GH_TOKEN="$GH_TOKEN" GITHUB_REPOSITORY="$REPO" BRANCH=main \
  python3 /tmp/persist.py "$LOG" state/bil_final.log >> "$LOG" 2>&1
