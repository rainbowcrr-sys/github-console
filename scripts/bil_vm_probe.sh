#!/usr/bin/env bash
# 在 VM 上落地私有转发界面（独立 8089），实测，并确认主站页面零引用。
set -u
REPO="${GITHUB_REPOSITORY:-rainbowcrr-sys/github-console}"
A=(-H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github.raw")
BASE="https://api.github.com/repos/$REPO/contents"
LOG=/tmp/bil_vm.log
: > "$LOG"
echo "=== BIL VM PROBE $(date -u +%FT%TZ) ===" >> "$LOG" 2>&1

echo "--- [1/5] 装独立端口反代（不碰主站 80） ---" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/community/bil-proxy.conf?ref=main&t=$(date +%s)" \
     -o /tmp/bil-proxy.conf >> "$LOG" 2>&1
echo "CONF_DL_RC=$?" >> "$LOG" 2>&1
sudo -n mkdir -p /etc/nginx/sites-available /etc/nginx/sites-enabled >> "$LOG" 2>&1
sudo -n cp /tmp/bil-proxy.conf /etc/nginx/sites-available/bil-proxy.conf >> "$LOG" 2>&1
sudo -n ln -sf /etc/nginx/sites-available/bil-proxy.conf \
     /etc/nginx/sites-enabled/bil-proxy.conf >> "$LOG" 2>&1
sudo -n nginx -t >> "$LOG" 2>&1
echo "NGINX_T_RC=$?" >> "$LOG" 2>&1
sudo -n nginx -s reload >> "$LOG" 2>&1
echo "NGINX_RELOAD_RC=$?" >> "$LOG" 2>&1
echo "PORT8089=$(ss -lntp 2>/dev/null | grep ':8089 ' | head -1 | tr '\n' ' ')" >> "$LOG" 2>&1

echo "--- [2/5] 本地 8089 反代实测 ---" >> "$LOG" 2>&1
LCODE=$(curl -sS -o /tmp/bil_local.html -w '%{http_code}' --max-time 25 \
        http://127.0.0.1:8089/ 2>/dev/null || echo 000)
echo "LOCAL_CODE=$LCODE" >> "$LOG" 2>&1
echo "LOCAL_BYTES=$(wc -c < /tmp/bil_local.html 2>/dev/null || echo 0)" >> "$LOG" 2>&1
echo "LOCAL_TITLE=$(grep -o '<title>[^<]*</title>' /tmp/bil_local.html 2>/dev/null | head -1 | tr '\n' ' ')" >> "$LOG" 2>&1
echo "LOCAL_HAS_BILIBILI=$(grep -ci 'bilibili' /tmp/bil_local.html 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "LOCAL_HAS_STATE=$(grep -ci '__INITIAL_STATE__\|__NUXT__\|干杯' /tmp/bil_local.html 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "LOCAL_IS_WAF=$(grep -ci 'precondition failed\|412\|风控\|访问被拒绝' /tmp/bil_local.html 2>/dev/null | head -1)" >> "$LOG" 2>&1

echo "--- [3/5] 主站页面零引用核验 ---" >> "$LOG" 2>&1
HID='bil.rainbowcrrsys.de5.net'
TOTAL=0
for p in / /login /register /u/admin /weekly /search; do
  B=$(curl -sS --max-time 16 "https://rainbowcrrsys.de5.net$p" 2>/dev/null || echo '')
  N=$(printf '%s' "$B" | grep -c -- "$HID" 2>/dev/null | head -1)
  echo "MAIN_NO_LINK $p -> $N" >> "$LOG" 2>&1
  TOTAL=$((TOTAL + ${N:-0}))
done
echo "MAIN_LINK_TOTAL=$TOTAL" >> "$LOG" 2>&1
echo "ASSETS_NO_LINK=$(cat /var/www/html/assets/style.css /var/www/html/assets/md-editor.js 2>/dev/null | grep -c -- "$HID" 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "PHP_NO_LINK=$(cat /var/www/html/index.php /var/www/html/community/*.php 2>/dev/null | grep -c -- "$HID" 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "NGINX_CONF_NO_LINK=$(grep -c -- "$HID" /etc/nginx/sites-available/bil-proxy.conf 2>/dev/null | head -1)" >> "$LOG" 2>&1

echo "--- [4/5] 主站仍全绿 ---" >> "$LOG" 2>&1
for p in / /login /register /u/admin /weekly /search /assets/style.css /api/weekly.json; do
  c=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 16 \
      "https://rainbowcrrsys.de5.net$p" 2>/dev/null || echo 000)
  echo "MAIN $p -> $c" >> "$LOG" 2>&1
done

echo "--- [5/5] 强制同步（让 /etc/nginx 配置随快照走，换 VM 自动回来） ---" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/scripts/autosave.py?ref=main" -o /tmp/autosave.py >> "$LOG" 2>&1
sudo -n python3 /tmp/autosave.py --once >> "$LOG" 2>&1
echo "SYNC_RC=$?" >> "$LOG" 2>&1

echo "=== BIL_VM_DONE ===" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/scripts/persist.py?ref=main" -o /tmp/persist.py >> "$LOG" 2>&1
GH_TOKEN="$GH_TOKEN" GITHUB_REPOSITORY="$REPO" BRANCH=main \
  python3 /tmp/persist.py "$LOG" state/bil_vm.log >> "$LOG" 2>&1
