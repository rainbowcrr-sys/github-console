#!/usr/bin/env bash
set -u
REPO="${GITHUB_REPOSITORY:-rainbowcrr-sys/github-console}"
A=(-H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github.raw")
BASE="https://api.github.com/repos/$REPO/contents"
LOG=/tmp/v3_last.log
: > "$LOG"
echo "=== V3 LAST $(date -u +%FT%TZ) ===" >> "$LOG" 2>&1

curl -fsS "${A[@]}" "$BASE/community/pages.php?ref=main&t=$(date +%s)" -o /tmp/pages.php >> "$LOG" 2>&1
sudo -n cp /tmp/pages.php /var/www/html/community/pages.php >> "$LOG" 2>&1
sudo -n chown www-data:www-data /var/www/html/community/pages.php >> "$LOG" 2>&1
echo "LINT=$(sudo -n php -l /var/www/html/community/pages.php 2>&1 | head -1)" >> "$LOG" 2>&1

echo "--- 校准 admin 注册日期 ---" >> "$LOG" 2>&1
sudo -n -u www-data php -r '
require "/var/www/html/community/lib.php";
$u=d_read($USERS_F);
$r=d_read($REG_F); $min=0;
foreach($r as $e){ $t=(int)($e["at"]??0); if($t>946684800 && ($min===0||$t<$min)) $min=$t; }
$ts = $min>0 ? $min : time();
$u["admin"]["at"]=$ts; d_write($USERS_F,$u);
echo "REG_MIN_AT=".($min>0?gmdate("Y-m-d H:i",$min):"none")."\n";
echo "ADMIN_AT=".gmdate("Y-m-d",$ts)." (raw=".$ts.")\n";
' >> "$LOG" 2>&1

sudo -n -u www-data php -r 'require "/var/www/html/community/lib.php"; d_write($SESSIONS_F,[]);' >> "$LOG" 2>&1
sudo -n -u www-data php -r 'require "/var/www/html/community/lib.php"; $s=d_read($SESSIONS_F); $sid=bin2hex(random_bytes(24)); $s[$sid]=["user"=>"admin","at"=>time()]; d_write($SESSIONS_F,$s); file_put_contents("/tmp/v3l_sid",$sid);' >> "$LOG" 2>&1
SID=$(cat /tmp/v3l_sid 2>/dev/null || echo '')
U=$(curl -sS --max-time 16 -H "Cookie: cmty_sid=$SID" "https://rainbowcrrsys.de5.net/u/admin" 2>/dev/null || echo '')
E=$(curl -sS --max-time 16 -H "Cookie: cmty_sid=$SID" "https://rainbowcrrsys.de5.net/a/new" 2>/dev/null || echo '')
echo "VIS_DATE=$(printf '%s' "$U" | grep -o '注册于 [0-9-]*' | head -1)" >> "$LOG" 2>&1
echo "VIS_NO_1970=$(printf '%s%s' "$U" "$E" | grep -c -- '1970-01-01' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "VIS_EDIT_BTN=$(printf '%s' "$E" | grep -c -- 'data-md="edit"' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "VIS_PREVIEW_BTN=$(printf '%s' "$E" | grep -c -- 'data-md="preview"' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "VIS_PRODUCT=$(printf '%s' "$E" | grep -c -- 'Rainbowcrr  Md Editor' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "VIS_MOBILE_TABS=$(printf '%s' "$E" | grep -c -- 'md-mobile-tabs' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "PUB_U=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 14 -H "Cookie: cmty_sid=$SID" https://rainbowcrrsys.de5.net/u/admin 2>/dev/null || echo 000)" >> "$LOG" 2>&1
echo "PUB_E=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 14 -H "Cookie: cmty_sid=$SID" https://rainbowcrrsys.de5.net/a/new 2>/dev/null || echo 000)" >> "$LOG" 2>&1

sudo -n -u www-data php -r 'require "/var/www/html/community/lib.php"; d_write($SESSIONS_F,[]);' >> "$LOG" 2>&1
echo "SESSIONS_LEFT=$(sudo -n -u www-data php -r 'require "/var/www/html/community/lib.php"; echo count(d_read($SESSIONS_F));' 2>/dev/null || echo '?')" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/scripts/autosave.py?ref=main" -o /tmp/autosave.py >> "$LOG" 2>&1
sudo -n python3 /tmp/autosave.py --once >> "$LOG" 2>&1
echo "SYNC_RC=$?" >> "$LOG" 2>&1
sudo -n -u www-data php -r 'require "/var/www/html/community/lib.php"; $u=d_read($USERS_F); echo "CHK admin_at=".gmdate("Y-m-d",(int)($u["admin"]["at"]??0))." users=".count($u)." sessions=".count(d_read($SESSIONS_F))."\n";' >> "$LOG" 2>&1
rm -f /tmp/v3l_sid /tmp/pages.php
echo "=== V3_LAST_DONE ===" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/scripts/persist.py?ref=main" -o /tmp/persist.py >> "$LOG" 2>&1
GH_TOKEN="$GH_TOKEN" GITHUB_REPOSITORY="$REPO" BRANCH=main \
  python3 /tmp/persist.py "$LOG" state/v3_last.log >> "$LOG" 2>&1
