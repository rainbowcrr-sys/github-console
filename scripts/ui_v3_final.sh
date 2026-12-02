#!/usr/bin/env bash
# 收尾：把 admin 的 at 从 1（1970）修成真实注册日；清会话；复测。
set -u
REPO="${GITHUB_REPOSITORY:-rainbowcrr-sys/github-console}"
A=(-H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github.raw")
BASE="https://api.github.com/repos/$REPO/contents"
LOG=/tmp/ui_v3_final.log
: > "$LOG"
echo "=== UI V3 FINAL $(date -u +%FT%TZ) ===" >> "$LOG" 2>&1

sudo -n chown -R www-data:www-data /var/www/community-data >> "$LOG" 2>&1
sudo -n chmod 600 /var/www/community-data/*.d >> "$LOG" 2>&1

echo "--- [1/6] 修注册时间（at < 2000-01-01 都视为无效） ---" >> "$LOG" 2>&1
sudo -n -u www-data php -r '
require "/var/www/html/community/lib.php";
$u=d_read($USERS_F);
if(!isset($u["admin"])){echo "NO_ADMIN\n";exit(1);}
$at=(int)($u["admin"]["at"]??0);
if($at < 946684800){
  $ts=0; $r=d_read($REG_F);
  foreach($r as $e){if(($e["name"]??"")==="admin"&&(int)($e["at"]??0)>946684800){$ts=(int)$e["at"];break;}}
  if($ts<946684800) $ts=time()-86400;
  $u["admin"]["at"]=$ts; d_write($USERS_F,$u);
  echo "FIXED_AT=".gmdate("Y-m-d",$ts)." was=".$at."\n";
}else{ echo "AT_OK=".gmdate("Y-m-d",$at)."\n"; }
' >> "$LOG" 2>&1

echo "--- [2/6] 清空遗留测试会话 ---" >> "$LOG" 2>&1
sudo -n -u www-data php -r 'require "/var/www/html/community/lib.php"; d_write($SESSIONS_F,[]); echo "SESSIONS=".count(d_read($SESSIONS_F))."\n";' >> "$LOG" 2>&1

echo "--- [3/6] 临时登录态测页面，结束恢复 ---" >> "$LOG" 2>&1
sudo -n -u www-data php -r 'require "/var/www/html/community/lib.php"; $s=d_read($SESSIONS_F); $sid=bin2hex(random_bytes(24)); $s[$sid]=["user"=>"admin","at"=>time()]; d_write($SESSIONS_F,$s); file_put_contents("/tmp/v3f_sid",$sid);' >> "$LOG" 2>&1
SID=$(cat /tmp/v3f_sid 2>/dev/null || echo '')

U_HTML=$(curl -sS --max-time 16 -H "Cookie: cmty_sid=$SID" \
         "https://rainbowcrrsys.de5.net/u/admin" 2>/dev/null || echo '')
H_HTML=$(curl -sS --max-time 16 "https://rainbowcrrsys.de5.net/" 2>/dev/null || echo '')
E_HTML=$(curl -sS --max-time 16 -H "Cookie: cmty_sid=$SID" \
         "https://rainbowcrrsys.de5.net/a/new" 2>/dev/null || echo '')
ALL=$(printf '%s%s%s' "$U_HTML" "$H_HTML" "$E_HTML")
echo "PAGE_U_CODE=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 14 -H "Cookie: cmty_sid=$SID" https://rainbowcrrsys.de5.net/u/admin 2>/dev/null || echo 000)" >> "$LOG" 2>&1
echo "PAGE_E_CODE=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 14 -H "Cookie: cmty_sid=$SID" https://rainbowcrrsys.de5.net/a/new 2>/dev/null || echo 000)" >> "$LOG" 2>&1

echo "--- [4/6] 视觉复测 ---" >> "$LOG" 2>&1
for k in gh-welcome gh-kpis gh-filters gh-quick gh-more gh-contrib gh-mini-tabs \
         md-product md-ribbon md-paper md-outline md-status gh-console-link \
         gh-admin data-theme; do
  echo "VIS_$k=$(printf '%s' "$ALL" | grep -c -- "$k" 2>/dev/null | head -1)" >> "$LOG" 2>&1
done
echo "VIS_PRODUCT=$(printf '%s' "$E_HTML" | grep -c -- 'Rainbowcrr  Md Editor' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "VIS_DATE=$(printf '%s' "$U_HTML" | grep -o '注册于 [0-9-]*\|注册于 —' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "VIS_NO_1970=$(printf '%s' "$ALL" | grep -c -- '1970-01-01' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "VIS_BTN_FIX=$(printf '%s' "$U_HTML" | grep -c -- 'gh-btn ghost gh-console-link' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "VIS_BTN_BAD=$(printf '%s' "$U_HTML" | grep -c -- 'class="gh-btn gh-console-link"' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "VIS_NO_GRADIENT=$(grep -c 'linear-gradient' /var/www/html/assets/style.css 2>/dev/null | head -1)" >> "$LOG" 2>&1
EMOJI_N=$(printf '%s' "$ALL" | grep -cP '[\x{1F300}-\x{1FAFF}]' 2>/dev/null | head -1 || true)
echo "VIS_NO_EMOJI=${EMOJI_N:-0}" >> "$LOG" 2>&1

echo "--- [5/6] 恢复空会话 + 强制同步 ---" >> "$LOG" 2>&1
sudo -n -u www-data php -r 'require "/var/www/html/community/lib.php"; d_write($SESSIONS_F,[]);' >> "$LOG" 2>&1
echo "SESSIONS_LEFT=$(sudo -n -u www-data php -r 'require "/var/www/html/community/lib.php"; echo count(d_read($SESSIONS_F));' 2>/dev/null || echo '?')" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/scripts/autosave.py?ref=main" -o /tmp/autosave.py >> "$LOG" 2>&1
sudo -n python3 /tmp/autosave.py --once >> "$LOG" 2>&1
echo "SYNC_RC=$?" >> "$LOG" 2>&1

echo "--- [6/6] 全路径 + 数据核验 ---" >> "$LOG" 2>&1
for p in / /login /register /u/admin /weekly /search /assets/style.css \
         /assets/md-editor.js /api/weekly.json /_sys/control /community/register.php; do
  c=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 16 \
      "https://rainbowcrrsys.de5.net$p" 2>/dev/null || echo 000)
  echo "PUB $p -> $c" >> "$LOG" 2>&1
done
sudo -n -u www-data php -r 'require "/var/www/html/community/lib.php"; $u=d_read($USERS_F); $a=d_read($ADMINS_F); echo "CHK users=".count($u)." admin_at=".gmdate("Y-m-d",(int)($u["admin"]["at"]??0))." admin_role=".($u["admin"]["role"]??"-")." admins_d=".($a["admin"]??"-")." hash_kept=".(isset($u["admin"]["hash"])?"yes":"no")." articles=".count(d_read($ARTICLES_F))." threads=".count(d_read($THREADS_F))." boards=".count(d_read($BOARDS_F))." sessions=".count(d_read($SESSIONS_F))."\n";' >> "$LOG" 2>&1
rm -f /tmp/v3f_sid

echo "=== V3_FINAL_DONE ===" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/scripts/persist.py?ref=main" -o /tmp/persist.py >> "$LOG" 2>&1
GH_TOKEN="$GH_TOKEN" GITHUB_REPOSITORY="$REPO" BRANCH=main \
  python3 /tmp/persist.py "$LOG" state/ui_v3_final.log >> "$LOG" 2>&1
