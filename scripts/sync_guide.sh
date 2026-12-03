#!/usr/bin/env bash
set -u
REPO="${GITHUB_REPOSITORY:-rainbowcrr-sys/github-console}"
A=(-H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github.raw")
AR=(-H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github+json")
BASE="https://api.github.com/repos/$REPO/contents"
LOG=/tmp/sync_guide.log
: > "$LOG"
echo "=== SYNC GUIDE $(date -u +%FT%TZ) ===" >> "$LOG" 2>&1
curl -fsS "${AR[@]}" "$BASE/openref/full.tar.gz?ref=main&t=$(date +%s)" -o /tmp/g_meta.json >> "$LOG" 2>&1
python3 - <<'PY' >> "$LOG" 2>&1
import json,base64
j=json.load(open('/tmp/g_meta.json'));open('/tmp/g.tgz','wb').write(base64.b64decode(j['content']))
print('BUNDLE_BYTES',len(open('/tmp/g.tgz','rb').read()))
PY
sudo -n rm -rf /tmp/g_src && sudo -n mkdir -p /tmp/g_src
sudo -n tar xzf /tmp/g.tgz -C /tmp/g_src >> "$LOG" 2>&1
echo "UNTAR_RC=$?" >> "$LOG" 2>&1
sudo -n rm -rf /var/www/html/docs /var/www/html/guide /var/www/html/privacy >> "$LOG" 2>&1
sudo -n cp -r /tmp/g_src/openref/dist/docs /var/www/html/docs >> "$LOG" 2>&1
sudo -n cp -r /tmp/g_src/openref/dist/guide /var/www/html/guide >> "$LOG" 2>&1
sudo -n cp -r /tmp/g_src/openref/dist/privacy /var/www/html/privacy >> "$LOG" 2>&1
sudo -n cp /tmp/g_src/openref/dist/sw.js /var/www/html/sw.js >> "$LOG" 2>&1
sudo -n cp -r /tmp/g_src/openref /var/www/openref >> "$LOG" 2>&1
sudo -n chown -R www-data:www-data /var/www/html >> "$LOG" 2>&1
echo "GUIDE_INDEX=$(sudo -n test -f /var/www/html/guide/index.html && echo yes || echo no)" >> "$LOG" 2>&1
echo "DOCS_FILES=$(sudo -n find /var/www/html/docs -type f | wc -l)" >> "$LOG" 2>&1
echo "BUILD_SRC=$(sudo -n test -f /var/www/openref/build.mjs && echo yes || echo no)" >> "$LOG" 2>&1

echo "--- bil 残留定位 ---" >> "$LOG" 2>&1
sudo -n find /var/www/html /etc/nginx /var/www/community-data -iname '*bil*' 2>/dev/null >> "$LOG" 2>&1
sudo -n find /var/www/html /etc/nginx /var/www/community-data -iname '*bil*' -exec rm -f {} + 2>/dev/null >> "$LOG" 2>&1 || true
echo "BIL_LEFT=$(sudo -n find /var/www/html /etc/nginx /var/www/community-data -iname '*bil*' 2>/dev/null | wc -l)" >> "$LOG" 2>&1
echo "NGINX_BIL_REFS=$(grep -ci '__bil__\|bil_gateway' /etc/nginx/sites-enabled/default 2>/dev/null || echo 0)" >> "$LOG" 2>&1

echo "--- 本机复测 ---" >> "$LOG" 2>&1
for p in / /docs/ /docs/dev/nginx/reverse-proxy/ /guide/ /articles /discuss /u/admin /api/whoami /privacy/ /sw.js; do
  c=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 14 -H 'Host: rainbowcrrsys.de5.net' "http://127.0.0.1$p" 2>/dev/null || echo 000)
  echo "LOCAL $p -> $c" >> "$LOG" 2>&1
done
echo "GUIDE_TITLE=$(curl -sS --max-time 14 -H 'Host: rainbowcrrsys.de5.net' http://127.0.0.1/guide/ 2>/dev/null | grep -o '<title>[^<]*</title>' | head -1)" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/scripts/autosave.py?ref=main" -o /tmp/autosave.py >> "$LOG" 2>&1
sudo -n python3 /tmp/autosave.py --once >> "$LOG" 2>&1
echo "SYNC_RC=$?" >> "$LOG" 2>&1
echo "=== SYNC_GUIDE_DONE ===" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/scripts/persist.py?ref=main" -o /tmp/persist.py >> "$LOG" 2>&1
GH_TOKEN="$GH_TOKEN" GITHUB_REPOSITORY="$REPO" BRANCH=main python3 /tmp/persist.py "$LOG" state/sync_guide.log >> "$LOG" 2>&1
