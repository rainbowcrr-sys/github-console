#!/usr/bin/env bash
# 诊断 /u/admin 404：确认 users.d 是否有 admin；缺则从加密包重新还原并补提权，最后强制同步。
set -u
REPO="${GITHUB_REPOSITORY:-rainbowcrr-sys/github-console}"
A=(-H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github.raw")
LOG=/tmp/admin_probe.log
: > "$LOG"
echo "=== ADMIN PROBE $(date -u +%FT%TZ) ===" >> "$LOG" 2>&1

curl -fsS "${A[@]}" "https://api.github.com/repos/$REPO/contents/scripts/data_vault.py?ref=main" -o /tmp/data_vault.py >> "$LOG" 2>&1
curl -fsS "${A[@]}" "https://api.github.com/repos/$REPO/contents/scripts/autosave.py?ref=main" -o /tmp/autosave.py >> "$LOG" 2>&1

UK=$(sudo -n -u www-data php -r 'require "/var/www/html/community/lib.php"; echo implode(",", array_keys(d_read($USERS_F)));' 2>/dev/null || echo ERR)
AK=$(sudo -n -u www-data php -r 'require "/var/www/html/community/lib.php"; echo implode(",", array_keys(d_read($ADMINS_F)));' 2>/dev/null || echo ERR)
echo "USERS_KEYS=$UK" >> "$LOG" 2>&1
echo "ADMINS_KEYS=$AK" >> "$LOG" 2>&1
echo "KEY_FILE=$(test -f /run/community/key && echo yes || echo no)" >> "$LOG" 2>&1
echo "DATA_DIR=$(ls -la /var/www/community-data/ 2>/dev/null | tr '\n' ' ')" >> "$LOG" 2>&1
echo "LOCAL_U_BEFORE=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 10 http://127.0.0.1/u/admin 2>/dev/null || echo 000)" >> "$LOG" 2>&1

if ! echo "$UK" | grep -qw admin; then
  echo "ADMIN_MISSING=yes" >> "$LOG" 2>&1
  echo "--- 重新解密还原保险箱 ---" >> "$LOG" 2>&1
  python3 /tmp/data_vault.py restore >> "$LOG" 2>&1
  echo "RESTORE_RC=$?" >> "$LOG" 2>&1
  # 还原后属主可能是 runner，交回 www-data
  sudo -n chown -R www-data:www-data /var/www/community-data >> "$LOG" 2>&1
  sudo -n chmod 600 /var/www/community-data/*.d >> "$LOG" 2>&1
  # 双处提权（不动口令哈希）
  sudo -n -u www-data php -r 'require "/var/www/html/community/lib.php"; $u=d_read($USERS_F); if(!isset($u["admin"])){echo "STILL_NO_ADMIN\n"; exit(1);} $u["admin"]["role"]="superadmin"; d_write($USERS_F,$u); $a=d_read($ADMINS_F); $a["admin"]=1; d_write($ADMINS_F,$a); echo "PROMOTE_OK\n";' >> "$LOG" 2>&1
  echo "PROMOTE_RC=$?" >> "$LOG" 2>&1
else
  echo "ADMIN_MISSING=no" >> "$LOG" 2>&1
fi

UK2=$(sudo -n -u www-data php -r 'require "/var/www/html/community/lib.php"; echo implode(",", array_keys(d_read($USERS_F)));' 2>/dev/null || echo ERR)
echo "USERS_KEYS_AFTER=$UK2" >> "$LOG" 2>&1
echo "LOCAL_U_AFTER=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 10 http://127.0.0.1/u/admin 2>/dev/null || echo 000)" >> "$LOG" 2>&1
echo "PUB_U_AFTER=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 16 https://rainbowcrrsys.de5.net/u/admin 2>/dev/null || echo 000)" >> "$LOG" 2>&1
echo "PUB_U_BODY=$(curl -sS --max-time 16 https://rainbowcrrsys.de5.net/u/admin 2>/dev/null | head -c 200 | tr '\n' ' ')" >> "$LOG" 2>&1

echo "--- 强制同步（把补好的数据重新打包进仓库） ---" >> "$LOG" 2>&1
sudo -n python3 /tmp/autosave.py --once >> "$LOG" 2>&1
echo "SYNC_RC=$?" >> "$LOG" 2>&1

echo "=== ADMIN_PROBE_DONE ===" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "https://api.github.com/repos/$REPO/contents/scripts/persist.py?ref=main" -o /tmp/persist.py >> "$LOG" 2>&1
GH_TOKEN="$GH_TOKEN" GITHUB_REPOSITORY="$REPO" BRANCH=main \
  python3 /tmp/persist.py "$LOG" state/admin_probe.log >> "$LOG" 2>&1
echo "=== PERSISTED ===" >> "$LOG" 2>&1
