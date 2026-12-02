#!/usr/bin/env bash
# 最终探针：完整输出写进仓库 state/community_final.log，避免终端帧累积污染。
set -u
REPO="${GITHUB_REPOSITORY:-rainbowcrr-sys/github-console}"
A=(-H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github.raw")
LOG=/tmp/community_final.log
: > "$LOG"
BASE="https://api.github.com/repos/$REPO/contents"

echo "=== FINAL PROBE $(date -u +%FT%TZ) ===" >> "$LOG" 2>&1
# 探针会临时造一个 admin 登录态；开始前先备份会话表，结束时字节级原样恢复，
# 无论探针执行几次都不留任何测试会话。
sudo -n cp /var/www/community-data/sessions.d /tmp/vf_sessions.bak 2>/dev/null || true

echo "--- [1/3] 前端控制器安装 + 全量冒烟 ---" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/scripts/community_install.sh?ref=main" -o /tmp/community_install.sh \
  >> "$LOG" 2>&1
sudo -n env GH_TOKEN="$GH_TOKEN" GITHUB_REPOSITORY="$REPO" BRANCH=main \
  bash /tmp/community_install.sh >> "$LOG" 2>&1
echo "INSTALL_RC=$?" >> "$LOG" 2>&1

echo "--- [2/3] 超管后台 / 旧入口 301 / 公网状态码 ---" >> "$LOG" 2>&1
sudo -n -u www-data php -r 'require "/var/www/html/community/lib.php"; $s=d_read($SESSIONS_F); $sid=bin2hex(random_bytes(24)); $s[$sid]=["user"=>"admin","at"=>time()]; d_write($SESSIONS_F,$s); file_put_contents("/tmp/vf_sid",$sid);' >> "$LOG" 2>&1
SID=$(cat /tmp/vf_sid 2>/dev/null || echo '')
C=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 12 \
    -H "Cookie: cmty_sid=$SID" http://127.0.0.1/_sys/control 2>/dev/null || echo 000)
echo "ADMIN_PANEL -> $C" >> "$LOG" 2>&1
C2=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 12 \
     http://127.0.0.1/_sys/control 2>/dev/null || echo 000)
echo "ANON_PANEL -> $C2" >> "$LOG" 2>&1
# 视觉实测：admin 身份徽章 / 控制台入口 / 控制台框架 / 超管 Hero
HOME_HTML=$(curl -sS --max-time 12 -H "Cookie: cmty_sid=$SID" \
            http://127.0.0.1/ 2>/dev/null || echo '')
U_HTML=$(curl -sS --max-time 12 -H "Cookie: cmty_sid=$SID" \
         http://127.0.0.1/u/admin 2>/dev/null || echo '')
P_HTML=$(curl -sS --max-time 12 -H "Cookie: cmty_sid=$SID" \
         http://127.0.0.1/_sys/control 2>/dev/null || echo '')
echo "VIS_HOME_ADMIN_BADGE=$(printf '%s' "$HOME_HTML" | grep -c 'gh-admin')" >> "$LOG" 2>&1
echo "VIS_HOME_CONSOLE_LINK=$(printf '%s' "$HOME_HTML" | grep -c 'gh-console-link')" >> "$LOG" 2>&1
echo "VIS_PROFILE_HERO=$(printf '%s' "$U_HTML" | grep -c 'gh-hero admin')" >> "$LOG" 2>&1
echo "VIS_PROFILE_ADMIN=$(printf '%s' "$U_HTML" | grep -c 'gh-admin')" >> "$LOG" 2>&1
echo "VIS_CONSOLE_SHELL=$(printf '%s' "$P_HTML" | grep -c 'adm-shell')" >> "$LOG" 2>&1
echo "VIS_CONSOLE_KPI=$(printf '%s' "$P_HTML" | grep -c 'adm-kpi')" >> "$LOG" 2>&1
echo "VIS_CONSOLE_TABLE=$(printf '%s' "$P_HTML" | grep -c 'adm-table')" >> "$LOG" 2>&1
EMOJI_N=$(printf '%s%s%s' "$HOME_HTML" "$U_HTML" "$P_HTML" | grep -cP '[\x{1F300}-\x{1FAFF}]' 2>/dev/null || true)
echo "VIS_NO_EMOJI=${EMOJI_N:-0}" >> "$LOG" 2>&1
if [ -f /tmp/vf_sessions.bak ]; then
  sudo -n cp /tmp/vf_sessions.bak /var/www/community-data/sessions.d
  sudo -n chown www-data:www-data /var/www/community-data/sessions.d
  sudo -n chmod 600 /var/www/community-data/sessions.d
else
  sudo -n rm -f /var/www/community-data/sessions.d
fi
LEFT=$(sudo -n -u www-data php -r 'require "/var/www/html/community/lib.php"; echo count(d_read($SESSIONS_F));' 2>/dev/null || echo '?')
echo "SESSIONS_LEFT=$LEFT" >> "$LOG" 2>&1
echo "SESSIONS_RESTORED=$LEFT" >> "$LOG" 2>&1
rm -f /tmp/vf_sid /tmp/vf_sessions.bak
for p in / /login /register /u/admin /weekly /search /assets/style.css \
         /api/weekly.json /_sys/control /community/register.php; do
  c=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 12 \
      "https://rainbowcrrsys.de5.net$p" 2>/dev/null || echo 000)
  echo "FINALPUB $p -> $c" >> "$LOG" 2>&1
done

echo "--- [3/3] 强制同步（周榜源 + 加密包进仓库） ---" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/scripts/autosave.py?ref=main" -o /tmp/autosave.py >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/scripts/data_vault.py?ref=main" -o /tmp/data_vault.py >> "$LOG" 2>&1
sudo -n python3 /tmp/autosave.py --once >> "$LOG" 2>&1
echo "SYNC_RC=$?" >> "$LOG" 2>&1

echo "--- 数据零残留核验 ---" >> "$LOG" 2>&1
sudo -n -u www-data php -r 'require "/var/www/html/community/lib.php"; $u=d_read($USERS_F); $a=d_read($ADMINS_F); echo "CHK users=".count($u)." admin_role=".($u["admin"]["role"]??"-")." admins_d=".($a["admin"]??"-")." hash_kept=".(isset($u["admin"]["hash"])?"yes":"no")." articles=".count(d_read($ARTICLES_F))." threads=".count(d_read($THREADS_F))." boards=".count(d_read($BOARDS_F))." sessions=".count(d_read($SESSIONS_F))."\n";' >> "$LOG" 2>&1

echo "=== PROBE_DONE ===" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/scripts/persist.py?ref=main" -o /tmp/persist.py >> "$LOG" 2>&1
GH_TOKEN="$GH_TOKEN" GITHUB_REPOSITORY="$REPO" BRANCH=main \
  python3 /tmp/persist.py "$LOG" state/community_final.log >> "$LOG" 2>&1
