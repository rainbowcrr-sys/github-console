#!/usr/bin/env bash
# 编辑器 v2 上线：落 5 个文件 → PHP/JS 语法 → 结构探针 → 本机 HTTP 验证 → 更新快照
set -u
REPO="${GITHUB_REPOSITORY:-rainbowcrr-sys/github-console}"
A=(-H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github.raw")
BASE="https://api.github.com/repos/$REPO/contents"
LOG=/tmp/editor_v2.log
: > "$LOG"
echo "=== EDITOR V2 $(date -u +%FT%TZ) ===" >> "$LOG" 2>&1

echo "--- [1/6] 落文件 ---" >> "$LOG" 2>&1
declare -A F=(
 [community/pages.php]="/var/www/html/community/pages.php"
 [community/ui.php]="/var/www/html/community/ui.php"
 [community/actions.php]="/var/www/html/community/actions.php"
 [assets/md-editor.js]="/var/www/html/assets/md-editor.js"
 [assets/app.css]="/var/www/html/assets/app.css"
)
for src in "${!F[@]}"; do
  dst="${F[$src]}"
  if curl -fsS "${A[@]}" "$BASE/$src?ref=main&t=$(date +%s)" -o /tmp/ev2 2>>"$LOG"; then
    sudo -n cp /tmp/ev2 "$dst" >> "$LOG" 2>&1
    echo "  OK $src -> $(wc -c < /tmp/ev2) B" >> "$LOG" 2>&1
  else echo "  FAIL $src" >> "$LOG" 2>&1; fi
done
sudo -n chown -R www-data:www-data /var/www/html >> "$LOG" 2>&1

echo "--- [2/6] 语法检查 ---" >> "$LOG" 2>&1
BAD=0
for f in /var/www/html/index.php /var/www/html/community/*.php; do
  sudo -n php -l "$f" >> "$LOG" 2>&1 || BAD=1
done
echo "PHP_LINT_BAD=$BAD" >> "$LOG" 2>&1
node --check /var/www/html/assets/md-editor.js >> "$LOG" 2>&1
echo "JS_CHECK_RC=$?" >> "$LOG" 2>&1

echo "--- [3/6] 静态结构检查 ---" >> "$LOG" 2>&1
JS=/var/www/html/assets/md-editor.js
CSS=/var/www/html/assets/app.css
PHP=/var/www/html/community/pages.php
UI=/var/www/html/community/ui.php
ACT=/var/www/html/community/actions.php
for k in 'lc-draft-v2:' 'beforeunload' 'pagehide' 'visibilitychange' 'popstate' \
         'localStorage.setItem' 'status: status ||' "'submitting'" 'rme-recover' \
         'leave-keep' 'leave-drop' 'data-md="fresh"' ; do
  echo "JS_HAS[$k]=$(grep -F -c "$k" "$JS" 2>/dev/null || echo 0)" >> "$LOG" 2>&1
done
for k in 'md-wrap' 'draft-bar' 'draft-modal' '@media(max-width:860px)' \
         'min-width:40px' 'font-size:16px' 'md-mobile-tabs'; do
  echo "CSS_HAS[$k]=$(grep -F -c "$k" "$CSS" 2>/dev/null || echo 0)" >> "$LOG" 2>&1
done
echo "UI_HAS_CSSV2=$(grep -F -c 'app.css?v=2' "$UI" 2>/dev/null || echo 0)" >> "$LOG" 2>&1
echo "UI_HAS_FLUSH=$(grep -F -c 'lc_draft_flush' "$UI" 2>/dev/null || echo 0)" >> "$LOG" 2>&1
echo "ACT_HAS_COOKIE=$(grep -F -c 'lc_draft_flush' "$ACT" 2>/dev/null || echo 0)" >> "$LOG" 2>&1
echo "PHP_HAS_I18N=$(grep -F -c 'data-i18n' "$PHP" 2>/dev/null || echo 0)" >> "$LOG" 2>&1

echo "--- [4/6] PHP CLI 渲染编辑器探针 ---" >> "$LOG" 2>&1
sudo -n -u www-data php -r '
require "/var/www/html/community/lib.php";
require "/var/www/html/community/ui.php";
require "/var/www/html/community/pages.php";
ob_start(); editor("/a/new","probe","",["html"=>[]]); $h=ob_get_clean();
$keys=["rme-root","rme-recover","rme-leave","data-i18n","data-md=\"fresh\"",
       "data-md=\"save-draft\"","draft-modal","md-editor.js?v=2","md-mobile-tabs"];
foreach($keys as $k) echo "EDITOR_HAS[$k]=".substr_count($h,$k)." ";
echo "EDITOR_LEN=".strlen($h)."\n";
' >> "$LOG" 2>&1
echo "PROBE_RC=$?" >> "$LOG" 2>&1

echo "--- [5/6] 本机 HTTP 验证 ---" >> "$LOG" 2>&1
for p in / /docs/ /guide/ /articles /discuss /login /register /u/admin \
         /assets/app.css /assets/md-editor.js '/assets/md-editor.js?v=2' /api/whoami; do
  c=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 14 \
      -H 'Host: rainbowcrrsys.de5.net' "http://127.0.0.1$p" 2>/dev/null || echo 000)
  echo "LOCAL $p -> $c" >> "$LOG" 2>&1
done
LOGIN=$(curl -sS --max-time 14 -H 'Host: rainbowcrrsys.de5.net' http://127.0.0.1/login 2>/dev/null || echo '')
echo "LOGIN_CSSV2=$(printf '%s' "$LOGIN" | grep -c 'app.css?v=2' | head -1)" >> "$LOG" 2>&1
echo "LOGIN_FLUSH_SCRIPT=$(printf '%s' "$LOGIN" | grep -c 'lc_draft_flush' | head -1)" >> "$LOG" 2>&1
echo "LOGIN_NO_SITECSS=$(printf '%s' "$LOGIN" | grep -c 'site.css' | head -1)" >> "$LOG" 2>&1

echo "--- [6/6] 数据完整性 + 更新快照 ---" >> "$LOG" 2>&1
sudo -n -u www-data php -r 'require "/var/www/html/community/lib.php"; $u=d_read($USERS_F); echo "CHK users=".count($u)." articles=".count(d_read($ARTICLES_F))." threads=".count(d_read($THREADS_F))." sessions=".count(d_read($SESSIONS_F))." admin_role=".($u["admin"]["role"]??"-")."\n";' >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/scripts/autosave.py?ref=main" -o /tmp/autosave.py >> "$LOG" 2>&1
sudo -n python3 /tmp/autosave.py --once >> "$LOG" 2>&1
echo "SYNC_RC=$?" >> "$LOG" 2>&1
echo "=== EDITOR_V2_DONE ===" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/scripts/persist.py?ref=main" -o /tmp/persist.py >> "$LOG" 2>&1
GH_TOKEN="$GH_TOKEN" GITHUB_REPOSITORY="$REPO" BRANCH=main \
  python3 /tmp/persist.py "$LOG" state/editor_v2.log >> "$LOG" 2>&1
