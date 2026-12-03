#!/usr/bin/env bash
set -u
REPO="${GITHUB_REPOSITORY:-rainbowcrr-sys/github-console}"
A=(-H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github.raw")
BASE="https://api.github.com/repos/$REPO/contents"
LOG=/tmp/gw_sync.log
: > "$LOG"
echo "=== GW SYNC $(date -u +%FT%TZ) ===" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/community/bil_gateway.php?ref=main&t=$(date +%s)" \
     -o /tmp/gw.php >> "$LOG" 2>&1
echo "DL_RC=$?" >> "$LOG" 2>&1
sudo -n cp /tmp/gw.php /var/www/html/community/bil_gateway.php >> "$LOG" 2>&1
sudo -n chown www-data:www-data /var/www/html/community/bil_gateway.php >> "$LOG" 2>&1
echo "LINT=$(sudo -n php -l /var/www/html/community/bil_gateway.php 2>&1 | head -1)" >> "$LOG" 2>&1
echo "NO_PREFIX_RULE=$(grep -c "se.'/asset?u='" /var/www/html/community/bil_gateway.php 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "HAS_ASSET_PROXY=$(grep -c 'str_starts_with($p, .\/asset.)' /var/www/html/community/bil_gateway.php 2>/dev/null | head -1)" >> "$LOG" 2>&1
# 实测一次页面里链接是否变成规范形式
curl -sS --compressed -o /tmp/gw.html --max-time 30 \
     "https://bil.rainbowcrrsys.de5.net/?v=$(date +%s)" >> "$LOG" 2>&1
echo "PUB_NEW_ASSET=$(grep -o 'https://bil.rainbowcrrsys.de5.net/asset?u=' /tmp/gw.html 2>/dev/null | wc -l | tr -d ' ')" >> "$LOG" 2>&1
echo "PUB_OLD_ASSET=$(grep -o 'https://bil.rainbowcrrsys.de5.net/__bil__/asset?u=' /tmp/gw.html 2>/dev/null | wc -l | tr -d ' ')" >> "$LOG" 2>&1
echo "PUB_BYTES=$(wc -c < /tmp/gw.html 2>/dev/null || echo 0)" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/scripts/autosave.py?ref=main" -o /tmp/autosave.py >> "$LOG" 2>&1
sudo -n python3 /tmp/autosave.py --once >> "$LOG" 2>&1
echo "SYNC_RC=$?" >> "$LOG" 2>&1
echo "=== GW_SYNC_DONE ===" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/scripts/persist.py?ref=main" -o /tmp/persist.py >> "$LOG" 2>&1
GH_TOKEN="$GH_TOKEN" GITHUB_REPOSITORY="$REPO" BRANCH=main \
  python3 /tmp/persist.py "$LOG" state/gw_sync.log >> "$LOG" 2>&1
