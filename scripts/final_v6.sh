#!/usr/bin/env bash
# v6 收口：GitHub 式主界面 / OpenRef 文章页 / 文字分明 / bil 图片代理。
set -u
REPO="${GITHUB_REPOSITORY:-rainbowcrr-sys/github-console}"
A=(-H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github.raw")
BASE="https://api.github.com/repos/$REPO/contents"
LOG=/tmp/final_v6.log
: > "$LOG"
echo "=== FINAL V6 $(date -u +%FT%TZ) ===" >> "$LOG" 2>&1
PUB='https://bil.rainbowcrrsys.de5.net'
SITE='https://rainbowcrrsys.de5.net'
SID_T='a1b2c3d4e5f60718293a4b5c6d7e8f90'

echo "--- [1/7] 落文件 ---" >> "$LOG" 2>&1
declare -A F=(
 [assets/site.css]="/var/www/html/assets/site.css"
 [community/ui.php]="/var/www/html/community/ui.php"
 [community/pages.php]="/var/www/html/community/pages.php"
 [community/lib.php]="/var/www/html/community/lib.php"
 [community/store.php]="/var/www/html/community/store.php"
 [community/front.php]="/var/www/html/index.php"
 [community/bil_gateway.php]="/var/www/html/community/bil_gateway.php"
)
for src in "${!F[@]}"; do
  dst="${F[$src]}"
  if curl -fsS "${A[@]}" "$BASE/$src?ref=main&t=$(date +%s)" -o /tmp/f6 2>>"$LOG"; then
    sudo -n cp /tmp/f6 "$dst" >> "$LOG" 2>&1
    echo "  OK $src ($(wc -c < /tmp/f6) B)" >> "$LOG" 2>&1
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
echo "SITE_CSS_BYTES=$(wc -c < /var/www/html/assets/site.css 2>/dev/null || echo 0)" >> "$LOG" 2>&1
echo "CSS_LINK=$(grep -c '/assets/site.css' /var/www/html/community/ui.php 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "CSS_IMPORTANT=$(grep -c '!important' /var/www/html/assets/site.css 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "CSS_MORE_BLOCK=$(grep -c 'gh-more-box a{display:block !important' /var/www/html/assets/site.css 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "CSS_FONT_STACK=$(grep -c 'BlinkMacSystemFont' /var/www/html/assets/site.css 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "CSS_NO_GRADIENT=$(grep -c 'linear-gradient' /var/www/html/assets/site.css 2>/dev/null | head -1)" >> "$LOG" 2>&1

echo "--- [3/7] bil 首页 + 图片代理实测 ---" >> "$LOG" 2>&1
curl -sS --compressed -o /tmp/f6_bil.html -D /tmp/f6_bh -w 'BIL_CODE=%{http_code}\n' \
  --max-time 30 "$PUB/?v=$(date +%s)" >> "$LOG" 2>&1
echo "BIL_BYTES=$(wc -c < /tmp/f6_bil.html 2>/dev/null || echo 0)" >> "$LOG" 2>&1
echo "BIL_TITLE=$(grep -o '<title>[^<]*</title>' /tmp/f6_bil.html 2>/dev/null | head -1 | tr '\n' ' ')" >> "$LOG" 2>&1
echo "BIL_WAF=$(grep -ci '出错啦\|precondition failed\|风控' /tmp/f6_bil.html 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "BIL_ASSET_URLS=$(grep -o 'asset?u=[A-Za-z0-9_-]*' /tmp/f6_bil.html 2>/dev/null | wc -l | tr -d ' ')" >> "$LOG" 2>&1
echo "BIL_RAW_HDSLB=$(grep -o '//[a-z0-9.-]*\.hdslb\.com' /tmp/f6_bil.html 2>/dev/null | wc -l | tr -d ' ')" >> "$LOG" 2>&1
# 取前 3 个真实图片资源，逐个 curl 验证
i=0
grep -o 'https://bil.rainbowcrrsys.de5.net/__bil__/asset?u=[A-Za-z0-9_-]*' /tmp/f6_bil.html 2>/dev/null \
  | sort -u | head -3 > /tmp/f6_assets
while IFS= read -r AU; do
  i=$((i+1))
  [ -z "$AU" ] && continue
  C=$(curl -sS -o /tmp/f6_img -D /tmp/f6_ih -w '%{http_code}' --max-time 25 \
      "$AU" 2>/dev/null || echo 000)
  CT=$(grep -i '^content-type:' /tmp/f6_ih 2>/dev/null | head -1 | tr -d '\r')
  echo "IMG$i CODE=$C BYTES=$(wc -c < /tmp/f6_img 2>/dev/null || echo 0) CT=$CT" >> "$LOG" 2>&1
done < /tmp/f6_assets
echo "IMG_IS_IMAGE=$(grep -ci 'content-type: image/' /tmp/f6_ih 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "BIL_SETCOOKIE=$(grep -i '^set-cookie:' /tmp/f6_bh 2>/dev/null | head -1 | tr '\n' ' ')" >> "$LOG" 2>&1
echo "BIL_SID_SCRIPT=$(grep -c 'rb_bil_sid=' /tmp/f6_bil.html 2>/dev/null | head -1)" >> "$LOG" 2>&1

echo "--- [4/7] 登录态罐子仍随加密包 ---" >> "$LOG" 2>&1
curl -sS --compressed -o /dev/null -w 'SID_REQ=%{http_code}\n' --max-time 30 \
  -b "rb_bil_sid=$SID_T" "$PUB/?v=s$(date +%s)" >> "$LOG" 2>&1
echo "JAR_EXISTS=$(sudo -n test -f /var/www/community-data/bil_cookies/$SID_T.txt && echo yes || echo no)" >> "$LOG" 2>&1
echo "JAR_BYTES=$(sudo -n wc -c < /var/www/community-data/bil_cookies/$SID_T.txt 2>/dev/null || echo 0)" >> "$LOG" 2>&1
echo "JAR_OWNER=$(sudo -n stat -c '%U:%G %a' /var/www/community-data/bil_cookies/$SID_T.txt 2>/dev/null || echo '-')" >> "$LOG" 2>&1

echo "--- [5/7] 主站：GitHub 首页 / OpenRef 文章页 / 零废话 ---" >> "$LOG" 2>&1
HOME_HTML=$(curl -sS --max-time 16 "$SITE/" 2>/dev/null || echo '')
ART_HTML=$(curl -sS --max-time 16 "$SITE/?tab=official" 2>/dev/null || echo '')
DISC_HTML=$(curl -sS --max-time 16 "$SITE/?tab=discuss" 2>/dev/null || echo '')
ALL=$(printf '%s%s%s' "$HOME_HTML" "$ART_HTML" "$DISC_HTML")
echo "HOME_HAS_LINUX=$(printf '%s' "$HOME_HTML" | grep -c 'Linux社区' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "HOME_HAS_BOX=$(printf '%s' "$HOME_HTML" | grep -c 'class="Box' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "HOME_HAS_BOX_ROW=$(printf '%s' "$HOME_HTML" | grep -c 'Box-row' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "HOME_NO_CLOGO=$(printf '%s' "$HOME_HTML" | grep -c 'gh-logo' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "ART_HAS_REF_HEAD=$(printf '%s' "$ART_HTML" | grep -c 'class="ref-head"' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "ART_HAS_REF_TABS=$(printf '%s' "$ART_HTML" | grep -c 'class="ref-tabs"' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "ALL_NO_SUB=$(printf '%s' "$ALL" | grep -c 'ref-sub\|以 Markdown 写作' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "ALL_NO_COPYRIGHT=$(printf '%s' "$ALL" | grep -c '© 2026\|文件自动持久化\|每次接力自动还原\|class="copy"' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "ALL_NO_FOOTER_DESC=$(printf '%s' "$ALL" | grep -c 'Nginx · PHP · Markdown\|一个用 Markdown 写作、讨论' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "ALL_NO_ADMIN_TAG=$(printf '%s' "$ALL" | grep -c 'gh-admin\|站点控制台\|/_sys/control\|操作日志' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "ALL_NO_WELCOME=$(printf '%s' "$ALL" | grep -c 'gh-welcome\|gh-kpis' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "ALL_NO_BIG_PUBLISH=$(printf '%s' "$ALL" | grep -c '发讨论\|发布讨论' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "ART_NO_LONG_SENTENCE=$(printf '%s' "$ART_HTML" | grep -c '按发布时间排列\|官方类目与教程会从这里开始' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "MAIN_LINK_TOTAL=$(printf '%s' "$ALL" | grep -c 'bil.rainbowcrrsys.de5.net' 2>/dev/null | head -1)" >> "$LOG" 2>&1

echo "--- [6/7] 个人页穿模修好 + 全路径 ---" >> "$LOG" 2>&1
sudo -n cp /var/www/community-data/sessions.d /tmp/f6_sessions.bak >> "$LOG" 2>&1
sudo -n -u www-data php -r 'require "/var/www/html/community/lib.php"; $s=d_read($SESSIONS_F); $sid=bin2hex(random_bytes(24)); $s[$sid]=["user"=>"admin","at"=>time()]; d_write($SESSIONS_F,$s); file_put_contents("/tmp/f6_sid",$sid);' >> "$LOG" 2>&1
SID=$(cat /tmp/f6_sid 2>/dev/null || echo '')
U_HTML=$(curl -sS --max-time 16 -H "Cookie: cmty_sid=$SID" "$SITE/u/admin" 2>/dev/null || echo '')
echo "U_NO_BADGES=$(printf '%s' "$U_HTML" | grep -c 'gh-badges\|gh-admin' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "U_NO_SYS_TEXT=$(printf '%s' "$U_HTML" | grep -c '站点控制台\|/_sys/control\|操作日志' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "U_HAS_HERO=$(printf '%s' "$U_HTML" | grep -c 'gh-hero-in' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "U_COPYRIGHT=$(printf '%s' "$U_HTML" | grep -c '© 2026\|文件自动持久化' 2>/dev/null | head -1)" >> "$LOG" 2>&1
for p in / /?tab=official /?tab=members /?tab=feed /?tab=discuss \
         /login /register /u/admin /a/new /weekly /search \
         /assets/site.css /assets/style.css /assets/md-editor.js /api/weekly.json \
         /_sys/control /community/register.php; do
  c=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 16 "$SITE$p" 2>/dev/null || echo 000)
  echo "PUB $p -> $c" >> "$LOG" 2>&1
done
echo "ADMIN_PANEL=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 14 \
      -H "Cookie: cmty_sid=$SID" "$SITE/_sys/control" 2>/dev/null || echo 000)" >> "$LOG" 2>&1
echo "ANON_PANEL=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 14 \
      "$SITE/_sys/control" 2>/dev/null || echo 000)" >> "$LOG" 2>&1
if [ -f /tmp/f6_sessions.bak ]; then
  sudo -n cp /tmp/f6_sessions.bak /var/www/community-data/sessions.d
  sudo -n chown www-data:www-data /var/www/community-data/sessions.d
  sudo -n chmod 600 /var/www/community-data/sessions.d
fi
sudo -n -u www-data php -r 'require "/var/www/html/community/lib.php"; $u=d_read($USERS_F); echo "CHK users=".count($u)." articles=".count(d_read($ARTICLES_F))." threads=".count(d_read($THREADS_F))." boards=".count(d_read($BOARDS_F))." sessions=".count(d_read($SESSIONS_F))." admin_role=".($u["admin"]["role"]??"-")." hash_kept=".(isset($u["admin"]["hash"])?"yes":"no")."\n";' >> "$LOG" 2>&1

echo "--- [7/7] 强制同步 ---" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/scripts/autosave.py?ref=main" -o /tmp/autosave.py >> "$LOG" 2>&1
sudo -n python3 /tmp/autosave.py --once >> "$LOG" 2>&1
echo "SYNC_RC=$?" >> "$LOG" 2>&1
rm -f /tmp/f6 /tmp/f6_sid /tmp/f6_sessions.bak /tmp/f6_assets /tmp/f6_img
echo "=== FINAL_V6_DONE ===" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/scripts/persist.py?ref=main" -o /tmp/persist.py >> "$LOG" 2>&1
GH_TOKEN="$GH_TOKEN" GITHUB_REPOSITORY="$REPO" BRANCH=main \
  python3 /tmp/persist.py "$LOG" state/final_v6.log >> "$LOG" 2>&1
