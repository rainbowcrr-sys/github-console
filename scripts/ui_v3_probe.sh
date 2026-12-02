#!/usr/bin/env bash
# 视觉 v3 + Rainbowcrr Md Editor 一次性部署与实测。
set -u
REPO="${GITHUB_REPOSITORY:-rainbowcrr-sys/github-console}"
A=(-H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github.raw")
BASE="https://api.github.com/repos/$REPO/contents"
LOG=/tmp/ui_v3.log
: > "$LOG"
echo "=== UI V3 PROBE $(date -u +%FT%TZ) ===" >> "$LOG" 2>&1

echo "--- [1/8] 下载新视觉层 ---" >> "$LOG" 2>&1
sudo -n mkdir -p /var/www/html/assets /var/www/html/community >> "$LOG" 2>&1
declare -A F=(
 [assets/style.css]="/var/www/html/assets/style.css"
 [assets/md-editor.js]="/var/www/html/assets/md-editor.js"
 [community/ui.php]="/var/www/html/community/ui.php"
 [community/pages.php]="/var/www/html/community/pages.php"
 [community/lib.php]="/var/www/html/community/lib.php"
 [community/front.php]="/var/www/html/index.php"
)
for src in "${!F[@]}"; do
  dst="${F[$src]}"
  if curl -fsS "${A[@]}" "$BASE/$src?ref=main&t=$(date +%s)" -o /tmp/v3f 2>>"$LOG"; then
    sudo -n cp /tmp/v3f "$dst" >> "$LOG" 2>&1
    echo "  ok $src -> $dst ($(wc -c < /tmp/v3f) B)" >> "$LOG" 2>&1
  else
    echo "  FAIL download $src" >> "$LOG" 2>&1
  fi
done
sudo -n chown -R www-data:www-data /var/www/html >> "$LOG" 2>&1
sudo -n chown -R www-data:www-data /var/www/community-data >> "$LOG" 2>&1
sudo -n chmod 700 /var/www/community-data >> "$LOG" 2>&1
sudo -n chmod 600 /var/www/community-data/*.d >> "$LOG" 2>&1

echo "--- [2/8] PHP 语法自检 ---" >> "$LOG" 2>&1
BAD=0
for f in /var/www/html/index.php /var/www/html/community/*.php; do
  if ! sudo -n php -l "$f" >> "$LOG" 2>&1; then echo "  FAIL lint $f" >> "$LOG" 2>&1; BAD=1; fi
done
echo "PHP_LINT_BAD=$BAD" >> "$LOG" 2>&1
node --check /var/www/html/assets/md-editor.js >> "$LOG" 2>&1
echo "JS_CHECK_RC=$?" >> "$LOG" 2>&1

echo "--- [3/8] 修 admin 注册时间（不再 1970-01-01） ---" >> "$LOG" 2>&1
sudo -n -u www-data php -r '
require "/var/www/html/community/lib.php";
$u=d_read($USERS_F);
if(!isset($u["admin"])){echo "NO_ADMIN_USER\n";exit(1);}
$at=(int)($u["admin"]["at"]??0);
if($at<=0){
  $ts=0; $r=d_read($REG_F);
  foreach($r as $e){if(($e["name"]??"")==="admin"&&(int)($e["at"]??0)>0){$ts=(int)$e["at"];break;}}
  if($ts<=0) $ts=time()-86400;
  $u["admin"]["at"]=$ts; d_write($USERS_F,$u); echo "FIXED_AT=".gmdate("Y-m-d",$ts)."\n";
}else{ echo "AT_OK=".gmdate("Y-m-d",$at)."\n"; }
echo "USERS=".count(d_read($USERS_F))." hash_kept=".(isset($u["admin"]["hash"])?"yes":"no")."\n";
' >> "$LOG" 2>&1

echo "--- [4/8] 临时登录态（测完字节级恢复） ---" >> "$LOG" 2>&1
sudo -n cp /var/www/community-data/sessions.d /tmp/v3_sessions.bak >> "$LOG" 2>&1
sudo -n -u www-data php -r 'require "/var/www/html/community/lib.php"; $s=d_read($SESSIONS_F); $sid=bin2hex(random_bytes(24)); $s[$sid]=["user"=>"admin","at"=>time()]; d_write($SESSIONS_F,$s); file_put_contents("/tmp/v3_sid",$sid);' >> "$LOG" 2>&1
SID=$(cat /tmp/v3_sid 2>/dev/null || echo '')

echo "--- [5/8] 公网状态码 ---" >> "$LOG" 2>&1
for p in / /login /register /u/admin /weekly /search /assets/style.css \
         /assets/md-editor.js /api/weekly.json /_sys/control /community/register.php; do
  c=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 16 \
      "https://rainbowcrrsys.de5.net$p" 2>/dev/null || echo 000)
  echo "PUB $p -> $c" >> "$LOG" 2>&1
done
echo "ADMIN_PANEL=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 14 \
      -H "Cookie: cmty_sid=$SID" https://rainbowcrrsys.de5.net/_sys/control 2>/dev/null || echo 000)" >> "$LOG" 2>&1
echo "ANON_PANEL=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 14 \
      https://rainbowcrrsys.de5.net/_sys/control 2>/dev/null || echo 000)" >> "$LOG" 2>&1
echo "EDITOR_CODE=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 14 \
      -H "Cookie: cmty_sid=$SID" https://rainbowcrrsys.de5.net/a/new 2>/dev/null || echo 000)" >> "$LOG" 2>&1

echo "--- [6/8] 视觉与编辑器元素实测 ---" >> "$LOG" 2>&1
HOME_HTML=$(curl -sS --max-time 16 "https://rainbowcrrsys.de5.net/" 2>/dev/null || echo '')
U_HTML=$(curl -sS --max-time 16 -H "Cookie: cmty_sid=$SID" \
         "https://rainbowcrrsys.de5.net/u/admin" 2>/dev/null || echo '')
E_HTML=$(curl -sS --max-time 16 -H "Cookie: cmty_sid=$SID" \
         "https://rainbowcrrsys.de5.net/a/new" 2>/dev/null || echo '')
ALL=$(printf '%s%s%s' "$HOME_HTML" "$U_HTML" "$E_HTML")
for k in gh-welcome gh-kpis gh-filters gh-quick hot_tags gh-more gh-contrib \
         gh-mini-tabs md-product md-ribbon md-paper md-outline md-status \
         gh-console-link gh-admin data-theme; do
  echo "VIS_$k=$(printf '%s' "$ALL" | grep -c "$k" 2>/dev/null || echo 0)" >> "$LOG" 2>&1
done
echo "VIS_PRODUCT_NAME=$(printf '%s' "$E_HTML" | grep -c 'Rainbowcrr  Md Editor' 2>/dev/null || echo 0)" >> "$LOG" 2>&1
echo "VIS_NO_1970=$(printf '%s' "$ALL" | grep -c '1970-01-01' 2>/dev/null || echo 0)" >> "$LOG" 2>&1
echo "VIS_NO_GRADIENT=$(grep -c 'linear-gradient' /var/www/html/assets/style.css 2>/dev/null || echo 0)" >> "$LOG" 2>&1
echo "VIS_NO_APACHE=$(printf '%s' "$ALL" | grep -ci 'It works!' 2>/dev/null || echo 0)" >> "$LOG" 2>&1
echo "VIS_OK_TRUE=$(printf '%s' "$ALL" | grep -c 'ok&quot;:true\|"ok":true' 2>/dev/null || echo 0)" >> "$LOG" 2>&1
# 穿模：个人页控制台按钮必须是 ghost + console-link（白底紫字），不能是蓝底
echo "VIS_BTN_FIX=$(printf '%s' "$U_HTML" | grep -c 'gh-btn ghost gh-console-link' 2>/dev/null || echo 0)" >> "$LOG" 2>&1
echo "VIS_BTN_BAD=$(printf '%s' "$U_HTML" | grep -c 'class="gh-btn gh-console-link"' 2>/dev/null || echo 0)" >> "$LOG" 2>&1
EMOJI_N=$(printf '%s' "$ALL" | grep -cP '[\x{1F300}-\x{1FAFF}]' 2>/dev/null || true)
echo "VIS_NO_EMOJI=${EMOJI_N:-0}" >> "$LOG" 2>&1

echo "--- [7/8] 恢复会话表 + 强制同步 ---" >> "$LOG" 2>&1
if [ -f /tmp/v3_sessions.bak ]; then
  sudo -n cp /tmp/v3_sessions.bak /var/www/community-data/sessions.d
  sudo -n chown www-data:www-data /var/www/community-data/sessions.d
  sudo -n chmod 600 /var/www/community-data/sessions.d
fi
echo "SESSIONS_LEFT=$(sudo -n -u www-data php -r 'require "/var/www/html/community/lib.php"; echo count(d_read($SESSIONS_F));' 2>/dev/null || echo '?')" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/scripts/autosave.py?ref=main" -o /tmp/autosave.py >> "$LOG" 2>&1
sudo -n python3 /tmp/autosave.py --once >> "$LOG" 2>&1
echo "SYNC_RC=$?" >> "$LOG" 2>&1

echo "--- [8/8] 数据零残留核验 ---" >> "$LOG" 2>&1
sudo -n -u www-data php -r 'require "/var/www/html/community/lib.php"; $u=d_read($USERS_F); $a=d_read($ADMINS_F); echo "CHK users=".count($u)." admin_at=".gmdate("Y-m-d",(int)($u["admin"]["at"]??0))." admin_role=".($u["admin"]["role"]??"-")." admins_d=".($a["admin"]??"-")." hash_kept=".(isset($u["admin"]["hash"])?"yes":"no")." articles=".count(d_read($ARTICLES_F))." threads=".count(d_read($THREADS_F))." boards=".count(d_read($BOARDS_F))." sessions=".count(d_read($SESSIONS_F))."\n";' >> "$LOG" 2>&1
rm -f /tmp/v3_sid /tmp/v3_sessions.bak /tmp/v3f

echo "=== UI_V3_DONE ===" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/scripts/persist.py?ref=main" -o /tmp/persist.py >> "$LOG" 2>&1
GH_TOKEN="$GH_TOKEN" GITHUB_REPOSITORY="$REPO" BRANCH=main \
  python3 /tmp/persist.py "$LOG" state/ui_v3.log >> "$LOG" 2>&1
