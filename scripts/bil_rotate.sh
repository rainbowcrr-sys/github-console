#!/usr/bin/env bash
# 换 VM 之后，用同一个 sid 复测：登录态 Cookie 罐是否随加密包还原。
set -u
REPO="${GITHUB_REPOSITORY:-rainbowcrr-sys/github-console}"
A=(-H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github.raw")
BASE="https://api.github.com/repos/$REPO/contents"
SID="${1:-}"
LOG=/tmp/bil_rotate.log
: > "$LOG"
echo "=== BIL ROTATE $(date -u +%FT%TZ) ===" >> "$LOG" 2>&1
echo "SID=$SID" >> "$LOG" 2>&1

echo "--- [1/3] 新 VM 上用旧 sid 请求真实页面 ---" >> "$LOG" 2>&1
RC=$(curl -sS --compressed -o /tmp/brot.html -w '%{http_code}' --max-time 30 \
     -b "rb_bil_sid=$SID" "https://bil.rainbowcrrsys.de5.net/?v=rot$(date +%s)" \
     2>/dev/null || echo 000)
echo "ROTATE_CODE=$RC" >> "$LOG" 2>&1
echo "ROTATE_BYTES=$(wc -c < /tmp/brot.html 2>/dev/null || echo 0)" >> "$LOG" 2>&1
echo "ROTATE_BILI=$(grep -ci 'bilibili\|动态热门\|首页\|番剧' /tmp/brot.html 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "ROTATE_WAF=$(grep -ci '出错啦\|precondition failed\|风控' /tmp/brot.html 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "ROTATE_HEAD=$(head -c 160 /tmp/brot.html 2>/dev/null | tr '\n' ' ')" >> "$LOG" 2>&1

echo "--- [2/3] Cookie 罐是否随加密包还原 ---" >> "$LOG" 2>&1
echo "JAR_EXISTS=$(sudo -n test -f /var/www/community-data/bil_cookies/$SID.txt && echo yes || echo no)" >> "$LOG" 2>&1
echo "JAR_BYTES=$(sudo -n wc -c < /var/www/community-data/bil_cookies/$SID.txt 2>/dev/null || echo 0)" >> "$LOG" 2>&1
echo "JAR_OWNER=$(sudo -n stat -c '%U:%G %a' /var/www/community-data/bil_cookies/$SID.txt 2>/dev/null || echo '-')" >> "$LOG" 2>&1
echo "JAR_DIR_OWNER=$(sudo -n stat -c '%U:%G %a' /var/www/community-data/bil_cookies 2>/dev/null || echo '-')" >> "$LOG" 2>&1
echo "VAULT_DIRS=$(curl -fsS "${A[@]}" "$BASE/scripts/data_vault.py?ref=main&t=$(date +%s)" 2>/dev/null | grep -c 'community-data' || echo 0)" >> "$LOG" 2>&1
echo "RESTORE_CHOWN=$(curl -fsS "${A[@]}" "$BASE/state/restore.sh?ref=main&t=$(date +%s)" 2>/dev/null | grep -c 'chown.*community-data' || echo 0)" >> "$LOG" 2>&1
echo "COMMUNITY_DATA_FILES=$(sudo -n ls /var/www/community-data/ 2>/dev/null | tr '\n' ' ')" >> "$LOG" 2>&1

echo "--- [3/3] 主站仍全绿 ---" >> "$LOG" 2>&1
for p in / /?tab=official /login /u/admin /weekly; do
  c=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 16 \
      "https://rainbowcrrsys.de5.net$p" 2>/dev/null || echo 000)
  echo "MAIN $p -> $c" >> "$LOG" 2>&1
done
echo "=== BIL_ROTATE_DONE ===" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/scripts/persist.py?ref=main" -o /tmp/persist.py >> "$LOG" 2>&1
GH_TOKEN="$GH_TOKEN" GITHUB_REPOSITORY="$REPO" BRANCH=main \
  python3 /tmp/persist.py "$LOG" state/bil_rotate.log >> "$LOG" 2>&1
