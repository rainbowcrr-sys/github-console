#!/usr/bin/env bash
# 远端探针：超管后台登录态 + 强制同步 + 公网状态码。
# 脚本体在仓库里，PTY 只回显一行 bash /tmp/vp.sh，标记不会出现在命令回显中。
set -u
REPO="${GITHUB_REPOSITORY:-rainbowcrr-sys/github-console}"
A=(-H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github.raw")

echo "== PROBE 1/3 超管后台登录态 =="
sudo -n -u www-data php -r 'require "/var/www/html/community/lib.php"; $s=d_read($SESSIONS_F); $sid=bin2hex(random_bytes(24)); $s[$sid]=["user"=>"admin","at"=>time()]; d_write($SESSIONS_F,$s); file_put_contents("/tmp/vf_sid",$sid);'
SID=$(cat /tmp/vf_sid 2>/dev/null || echo '')
C=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 12 \
    -H "Cookie: cmty_sid=$SID" http://127.0.0.1/_sys/control 2>/dev/null || echo 000)
echo "ADMIN_PANEL -> $C"
C2=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 12 \
     http://127.0.0.1/_sys/control 2>/dev/null || echo 000)
echo "ANON_PANEL -> $C2"
sudo -n -u www-data php -r 'require "/var/www/html/community/lib.php"; $sid=trim((string)@file_get_contents("/tmp/vf_sid")); $s=d_read($SESSIONS_F); unset($s[$sid]); d_write($SESSIONS_F,$s); echo "SESSIONS_LEFT=".count(d_read($SESSIONS_F))."\n";'
rm -f /tmp/vf_sid

echo "== PROBE 2/3 强制同步（让周榜源进仓库） =="
curl -fsS "${A[@]}" "https://api.github.com/repos/$REPO/contents/scripts/autosave.py?ref=main" -o /tmp/autosave.py
curl -fsS "${A[@]}" "https://api.github.com/repos/$REPO/contents/scripts/data_vault.py?ref=main" -o /tmp/data_vault.py
sudo -n python3 /tmp/autosave.py --once 2>&1 | tail -n 4
echo "SYNC_DONE"

echo "== PROBE 3/3 公网状态码 =="
for p in / /login /register /u/admin /weekly /search /assets/style.css \
         /api/weekly.json /_sys/control /community/register.php; do
  c=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 12 \
      "https://rainbowcrrsys.de5.net$p" 2>/dev/null || echo 000)
  echo "FINALPUB $p -> $c"
done
echo "PROBE_DONE_2"
