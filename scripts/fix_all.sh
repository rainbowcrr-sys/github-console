#!/usr/bin/env bash
# 一次收口：主站 v4 落地 + 网关 v2.1（页面内种 sid）+ 登录态链路实测。
set -u
REPO="${GITHUB_REPOSITORY:-rainbowcrr-sys/github-console}"
A=(-H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github.raw")
BASE="https://api.github.com/repos/$REPO/contents"
LOG=/tmp/fix_all.log
: > "$LOG"
echo "=== FIX ALL $(date -u +%FT%TZ) ===" >> "$LOG" 2>&1
PUB='https://bil.rainbowcrrsys.de5.net'
HID='bil.rainbowcrrsys.de5.net'
SID_T='a1b2c3d4e5f60718293a4b5c6d7e8f90'

echo "--- [1/7] 落主站 v4 ---" >> "$LOG" 2>&1
declare -A F=(
 [assets/style.css]="/var/www/html/assets/style.css"
 [community/ui.php]="/var/www/html/community/ui.php"
 [community/pages.php]="/var/www/html/community/pages.php"
 [community/lib.php]="/var/www/html/community/lib.php"
 [community/store.php]="/var/www/html/community/store.php"
 [community/front.php]="/var/www/html/index.php"
 [community/bil_gateway.php]="/var/www/html/community/bil_gateway.php"
)
for src in "${!F[@]}"; do
  dst="${F[$src]}"
  if curl -fsS "${A[@]}" "$BASE/$src?ref=main&t=$(date +%s)" -o /tmp/f4 2>>"$LOG"; then
    sudo -n cp /tmp/f4 "$dst" >> "$LOG" 2>&1
    echo "  ok $src ($(wc -c < /tmp/f4) B)" >> "$LOG" 2>&1
  else echo "  FAIL $src" >> "$LOG" 2>&1; fi
done
sudo -n chown -R www-data:www-data /var/www/html >> "$LOG" 2>&1
sudo -n mkdir -p /var/www/community-data/bil_cookies >> "$LOG" 2>&1
sudo -n chown -R www-data:www-data /var/www/community-data/bil_cookies >> "$LOG" 2>&1
sudo -n chmod 700 /var/www/community-data/bil_cookies >> "$LOG" 2>&1

echo "--- [2/7] 语法 ---" >> "$LOG" 2>&1
BAD=0
for f in /var/www/html/index.php /var/www/html/community/*.php; do
  sudo -n php -l "$f" >> "$LOG" 2>&1 || BAD=1
done
echo "PHP_LINT_BAD=$BAD" >> "$LOG" 2>&1
echo "GW_LINT=$(sudo -n php -l /var/www/html/community/bil_gateway.php 2>&1 | head -1)" >> "$LOG" 2>&1

echo "--- [3/7] md 发布即生成 html（临时文件，测完删） ---" >> "$LOG" 2>&1
sudo -n -u www-data php -r '
require "/var/www/html/community/lib.php";
require "/var/www/html/community/ui.php";
require "/var/www/html/community/md.php";
require "/var/www/html/community/store.php";
$a=["id"=>"a_v4probe","cat"=>"","root"=>"official","by"=>"admin"];
$md="# 标题\n\n**粗体** 与 `代码`\n\n- 列表项\n";
art_write($a,$md,false);
$hf=art_html_file($a); $mf=art_file($a); $h=art_html($a);
echo "HTML_GENERATED=".(is_file($hf)?"yes":"no")."\n";
echo "HTML_BYTES=".(is_file($hf)?filesize($hf):0)."\n";
echo "HTML_HAS_H1=".(strpos($h,"md-h")!==false?"yes":"no")."\n";
echo "HTML_HAS_STRONG=".(strpos($h,"<strong>")!==false?"yes":"no")."\n";
echo "HTML_HAS_CODE=".(strpos($h,"md-code")!==false?"yes":"no")."\n";
echo "MD_KEPT=".(is_file($mf)?"yes":"no")."\n";
@unlink($hf); @unlink($mf);
echo "PROBE_CLEANED=".(!is_file($hf)&&!is_file($mf)?"yes":"no")."\n";
' >> "$LOG" 2>&1

echo "--- [4/7] 登录态链路：页面内种 sid + 请求带 sid ---" >> "$LOG" 2>&1
curl -sS --compressed -o /tmp/f4_pub.html -D /tmp/f4_head -w 'PUB_CODE=%{http_code}\n' \
  --max-time 30 "$PUB/?v=$(date +%s)" >> "$LOG" 2>&1
echo "PUB_BYTES=$(wc -c < /tmp/f4_pub.html 2>/dev/null || echo 0)" >> "$LOG" 2>&1
echo "PUB_TITLE=$(grep -o '<title>[^<]*</title>' /tmp/f4_pub.html 2>/dev/null | head -1 | tr '\n' ' ')" >> "$LOG" 2>&1
echo "PUB_BILI=$(grep -ci 'bilibili' /tmp/f4_pub.html 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "PUB_WAF=$(grep -ci '出错啦\|precondition failed\|风控' /tmp/f4_pub.html 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "PUB_GARBAGE=$(head -c 4 /tmp/f4_pub.html 2>/dev/null | grep -cP '[\x00-\x08]' || echo 0)" >> "$LOG" 2>&1
echo "PUB_SETCOOKIE=$(grep -i '^set-cookie:' /tmp/f4_head 2>/dev/null | head -1 | tr '\n' ' ')" >> "$LOG" 2>&1
echo "PUB_SID_SCRIPT=$(grep -c 'rb_bil_sid=' /tmp/f4_pub.html 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "PUB_SID_EXAMPLE=$(grep -o 'rb_bil_sid=[a-f0-9]\{32\}' /tmp/f4_pub.html 2>/dev/null | head -1)" >> "$LOG" 2>&1

# 用固定 sid 请求，验证边缘层把 Cookie 透传给网关、网关用它选罐子
curl -sS --compressed -o /dev/null -w 'SID_REQ_CODE=%{http_code}\n' --max-time 30 \
  -b "rb_bil_sid=$SID_T" "$PUB/?v=s$(date +%s)" >> "$LOG" 2>&1
echo "SID_JAR_CREATED=$(sudo -n test -f /var/www/community-data/bil_cookies/$SID_T.txt && echo yes || echo no)" >> "$LOG" 2>&1
echo "SID_JAR_BYTES=$(sudo -n wc -c < /var/www/community-data/bil_cookies/$SID_T.txt 2>/dev/null || echo 0)" >> "$LOG" 2>&1
echo "JAR_FILES=$(sudo -n ls /var/www/community-data/bil_cookies/ 2>/dev/null | wc -l)" >> "$LOG" 2>&1
echo "JAR_DIR_OWNER=$(sudo -n stat -c '%U:%G %a' /var/www/community-data/bil_cookies 2>/dev/null || echo '-')" >> "$LOG" 2>&1

echo "--- [5/7] 主站首页 / 个人页 / 零后台链接 ---" >> "$LOG" 2>&1
sudo -n cp /var/www/community-data/sessions.d /tmp/f4_sessions.bak >> "$LOG" 2>&1
sudo -n -u www-data php -r 'require "/var/www/html/community/lib.php"; $s=d_read($SESSIONS_F); $sid=bin2hex(random_bytes(24)); $s[$sid]=["user"=>"admin","at"=>time()]; d_write($SESSIONS_F,$s); file_put_contents("/tmp/f4_sid",$sid);' >> "$LOG" 2>&1
SID=$(cat /tmp/f4_sid 2>/dev/null || echo '')
HOME_HTML=$(curl -sS --max-time 16 "https://rainbowcrrsys.de5.net/" 2>/dev/null || echo '')
MEM_HTML=$(curl -sS --max-time 16 "https://rainbowcrrsys.de5.net/?tab=members" 2>/dev/null || echo '')
U_HTML=$(curl -sS --max-time 16 -H "Cookie: cmty_sid=$SID" \
         "https://rainbowcrrsys.de5.net/u/admin" 2>/dev/null || echo '')
ALL=$(printf '%s%s%s' "$HOME_HTML" "$MEM_HTML" "$U_HTML")
for k in ref-head ref-sub ref-stats ref-tabs ref-tab ref-contribute ref-section-head; do
  echo "VIS_$k=$(printf '%s' "$HOME_HTML" | grep -c -- "$k" 2>/dev/null | head -1)" >> "$LOG" 2>&1
done
echo "VIS_DEFAULT_OFFICIAL=$(printf '%s' "$HOME_HTML" | grep -c -- '>官方文章</a>' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "VIS_NO_WELCOME=$(printf '%s' "$ALL" | grep -c -- 'gh-welcome\|gh-kpis' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "VIS_NO_BIG_PUBLISH=$(printf '%s' "$HOME_HTML" | grep -c -- '发讨论\|发布讨论\|new_thread' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "VIS_NO_SYS_TEXT=$(printf '%s' "$ALL" | grep -c -- '站点控制台\|/_sys/control\|操作日志\|gh-console-link\|adm-note' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "VIS_NO_SYS_TEXT_U=$(printf '%s' "$U_HTML" | grep -c -- '站点控制台\|/_sys/control\|操作日志\|gh-console-link\|adm-note' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "VIS_MORE_SPACING=$(grep -c 'padding:9px 12px;margin:2px 0' /var/www/html/assets/style.css 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "VIS_MORE_CAP_GAP=$(grep -c 'padding:10px 12px 7px' /var/www/html/assets/style.css 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "VIS_NO_GRADIENT=$(grep -c 'linear-gradient' /var/www/html/assets/style.css 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "MAIN_LINK_TOTAL=$(printf '%s' "$ALL" | grep -c -- "$HID" 2>/dev/null | head -1)" >> "$LOG" 2>&1

echo "--- [6/7] 全路径 + 恢复会话 + 零残留 ---" >> "$LOG" 2>&1
for p in / /?tab=official /?tab=members /?tab=feed /?tab=discuss \
         /login /register /u/admin /a/new /weekly /search \
         /assets/style.css /assets/md-editor.js /api/weekly.json \
         /_sys/control /community/register.php; do
  c=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 16 \
      "https://rainbowcrrsys.de5.net$p" 2>/dev/null || echo 000)
  echo "PUB $p -> $c" >> "$LOG" 2>&1
done
echo "ADMIN_PANEL=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 14 \
      -H "Cookie: cmty_sid=$SID" https://rainbowcrrsys.de5.net/_sys/control 2>/dev/null || echo 000)" >> "$LOG" 2>&1
echo "ANON_PANEL=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 14 \
      https://rainbowcrrsys.de5.net/_sys/control 2>/dev/null || echo 000)" >> "$LOG" 2>&1
if [ -f /tmp/f4_sessions.bak ]; then
  sudo -n cp /tmp/f4_sessions.bak /var/www/community-data/sessions.d
  sudo -n chown www-data:www-data /var/www/community-data/sessions.d
  sudo -n chmod 600 /var/www/community-data/sessions.d
fi
sudo -n -u www-data php -r 'require "/var/www/html/community/lib.php"; $u=d_read($USERS_F); echo "CHK users=".count($u)." articles=".count(d_read($ARTICLES_F))." threads=".count(d_read($THREADS_F))." boards=".count(d_read($BOARDS_F))." sessions=".count(d_read($SESSIONS_F))." admin_role=".($u["admin"]["role"]??"-")." hash_kept=".(isset($u["admin"]["hash"])?"yes":"no")."\n";' >> "$LOG" 2>&1

echo "--- [7/7] 强制同步 ---" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/scripts/autosave.py?ref=main" -o /tmp/autosave.py >> "$LOG" 2>&1
sudo -n python3 /tmp/autosave.py --once >> "$LOG" 2>&1
echo "SYNC_RC=$?" >> "$LOG" 2>&1
echo "VAULT_DIRS=$(curl -fsS "${A[@]}" "$BASE/scripts/data_vault.py?ref=main&t=$(date +%s)" 2>/dev/null | grep -c community-data || echo 0)" >> "$LOG" 2>&1
rm -f /tmp/f4_sid /tmp/f4_sessions.bak /tmp/f4

echo "=== FIX_ALL_DONE ===" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/scripts/persist.py?ref=main" -o /tmp/persist.py >> "$LOG" 2>&1
GH_TOKEN="$GH_TOKEN" GITHUB_REPOSITORY="$REPO" BRANCH=main \
  python3 /tmp/persist.py "$LOG" state/fix_all.log >> "$LOG" 2>&1
