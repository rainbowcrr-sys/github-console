#!/usr/bin/env bash
# 细探针：公网每个路径同时取状态码 + body 片段，区分 Worker 兜底与源站真实响应。
set -u
REPO="${GITHUB_REPOSITORY:-rainbowcrr-sys/github-console}"
A=(-H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github.raw")
LOG=/tmp/edge_probe.log
: > "$LOG"
echo "=== EDGE PROBE $(date -u +%FT%TZ) ===" >> "$LOG" 2>&1

SITE=$(curl -sS --max-time 12 \
  "https://api.github.com/repos/$REPO/contents/state/services.json?ref=main&t=$(date +%s)" \
  "${A[@]}" 2>/dev/null | python3 -c 'import sys,json;print(json.load(sys.stdin).get("site",""))' 2>/dev/null || echo '')
echo "SITE=$SITE" >> "$LOG" 2>&1

echo "--- 直连隧道（跳过 Worker） ---" >> "$LOG" 2>&1
if [ -n "$SITE" ]; then
  echo "TUNNEL_CODE=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 18 "$SITE/" 2>/dev/null || echo 000)" >> "$LOG" 2>&1
  echo "TUNNEL_BODY=$(curl -sS --max-time 18 "$SITE/" 2>/dev/null | head -c 240 | tr '\n' ' ')" >> "$LOG" 2>&1
else
  echo "TUNNEL_CODE=skip" >> "$LOG" 2>&1
fi

echo "--- 镜像仓库 services.json ---" >> "$LOG" 2>&1
echo "MIRROR=$(curl -sS --max-time 12 'https://raw.githubusercontent.com/rainbowcrr-sys/github-console-status/main/services.json?v='"$(date +%s)" 2>/dev/null | head -c 300 | tr '\n' ' ')" >> "$LOG" 2>&1

echo "--- 公网固定域名：code + body 片段 ---" >> "$LOG" 2>&1
for p in / /login /register /u/admin /weekly /api/weekly.json /_sys/control /community/register.php; do
  c=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 16 \
      "https://rainbowcrrsys.de5.net$p" 2>/dev/null || echo 000)
  b=$(curl -sS --max-time 16 "https://rainbowcrrsys.de5.net$p" 2>/dev/null | head -c 120 | tr '\n' ' ')
  echo "EDGE $p -> $c | $b" >> "$LOG" 2>&1
done

echo "--- 带随机参数再抓一次根域 ---" >> "$LOG" 2>&1
R=$RANDOM
echo "FRESH_CODE=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 16 "https://rainbowcrrsys.de5.net/?f=$R" 2>/dev/null || echo 000)" >> "$LOG" 2>&1
echo "FRESH_BODY=$(curl -sS --max-time 16 "https://rainbowcrrsys.de5.net/?f=$R" 2>/dev/null | head -c 240 | tr '\n' ' ')" >> "$LOG" 2>&1

echo "=== EDGE_PROBE_DONE ===" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "https://api.github.com/repos/$REPO/contents/scripts/persist.py?ref=main" -o /tmp/persist.py >> "$LOG" 2>&1
GH_TOKEN="$GH_TOKEN" GITHUB_REPOSITORY="$REPO" BRANCH=main \
  python3 /tmp/persist.py "$LOG" state/edge_probe.log >> "$LOG" 2>&1
echo "=== PERSISTED ===" >> "$LOG" 2>&1
