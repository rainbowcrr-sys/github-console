#!/usr/bin/env bash
# 最终验证：框架已含 3.3；模拟 root 属主复现 404；执行修复后全路径复测。
set -u
REPO="${GITHUB_REPOSITORY:-rainbowcrr-sys/github-console}"
A=(-H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github.raw")
LOG=/tmp/verify_perms.log
: > "$LOG"
echo "=== PERMS VERIFY $(date -u +%FT%TZ) ===" >> "$LOG" 2>&1

echo "--- 框架层：restore.sh 是否含 3.3 ---" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "https://api.github.com/repos/$REPO/contents/state/restore.sh?ref=main" -o /tmp/restore_new.sh >> "$LOG" 2>&1
echo "FRAMEWORK_33=$(grep -c '3.3 交还数据目录属主' /tmp/restore_new.sh 2>/dev/null || echo 0)" >> "$LOG" 2>&1
echo "FRAMEWORK_CHOWN=$(grep -c 'chown -R www-data:www-data /var/www/community-data' /tmp/restore_new.sh 2>/dev/null || echo 0)" >> "$LOG" 2>&1

echo "--- 模拟保险箱还原后的错误属主（root:root / 700） ---" >> "$LOG" 2>&1
sudo -n chown -R root:root /var/www/community-data >> "$LOG" 2>&1
sudo -n chmod 700 /var/www/community-data >> "$LOG" 2>&1
echo "SIM_OWNER=$(stat -c '%U:%G %a' /var/www/community-data)" >> "$LOG" 2>&1
echo "SIM_USERS=$(sudo -n -u www-data php -r 'require "/var/www/html/community/lib.php"; echo implode(",",array_keys(d_read($USERS_F)));' 2>/dev/null || echo ERR)" >> "$LOG" 2>&1
echo "SIM_U_CODE=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 10 http://127.0.0.1/u/admin 2>/dev/null || echo 000)" >> "$LOG" 2>&1

echo "--- 执行 3.3 修复 ---" >> "$LOG" 2>&1
sudo -n chown -R www-data:www-data /var/www/community-data >> "$LOG" 2>&1
sudo -n chmod 700 /var/www/community-data >> "$LOG" 2>&1
sudo -n chmod 600 /var/www/community-data/*.d >> "$LOG" 2>&1
sudo -n chmod 644 /var/www/community-data/reg_open /var/www/community-data/weekly-source.json 2>/dev/null >> "$LOG" 2>&1
echo "FIX_OWNER=$(stat -c '%U:%G %a' /var/www/community-data)" >> "$LOG" 2>&1
echo "FIX_USERS=$(sudo -n -u www-data php -r 'require "/var/www/html/community/lib.php"; echo implode(",",array_keys(d_read($USERS_F)));' 2>/dev/null || echo ERR)" >> "$LOG" 2>&1
echo "FIX_U_CODE=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 10 http://127.0.0.1/u/admin 2>/dev/null || echo 000)" >> "$LOG" 2>&1

echo "--- 最终全路径复测（公网） ---" >> "$LOG" 2>&1
for p in / /login /register /u/admin /weekly /search /assets/style.css \
         /api/weekly.json /_sys/control /community/register.php; do
  c=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 16 \
      "https://rainbowcrrsys.de5.net$p" 2>/dev/null || echo 000)
  b=$(curl -sS --max-time 16 "https://rainbowcrrsys.de5.net$p" 2>/dev/null | head -c 90 | tr '\n' ' ')
  echo "FINAL $p -> $c | $b" >> "$LOG" 2>&1
done

echo "--- Apache 与端口 ---" >> "$LOG" 2>&1
echo "APACHE_DPKG=$(dpkg -l apache2 2>/dev/null | tail -1 | tr '\n' ' ')" >> "$LOG" 2>&1
echo "APACHE_DIR=$(test -d /etc/apache2 && echo yes || echo no)" >> "$LOG" 2>&1
echo "INDEX_HTML=$(head -c 100 /var/www/html/index.html 2>/dev/null | tr '\n' ' ')" >> "$LOG" 2>&1
echo "PORT80=$(ss -lntp 2>/dev/null | grep ':80 ' | head -1 | tr '\n' ' ')" >> "$LOG" 2>&1

echo "=== VERIFY_DONE ===" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "https://api.github.com/repos/$REPO/contents/scripts/persist.py?ref=main" -o /tmp/persist.py >> "$LOG" 2>&1
GH_TOKEN="$GH_TOKEN" GITHUB_REPOSITORY="$REPO" BRANCH=main \
  python3 /tmp/persist.py "$LOG" state/perms_verify.log >> "$LOG" 2>&1
echo "=== PERSISTED ===" >> "$LOG" 2>&1
