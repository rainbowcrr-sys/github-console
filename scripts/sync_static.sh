#!/usr/bin/env bash
# 把仓库里最新 openref 整包解回 VM：docs / guide / privacy / sw.js / 构建源码
set -u
REPO="${GITHUB_REPOSITORY:-rainbowcrr-sys/github-console}"
A=(-H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github.raw")
AR=(-H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github+json")
BASE="https://api.github.com/repos/$REPO/contents"
LOG=/tmp/sync_static.log
: > "$LOG"
echo "=== SYNC STATIC $(date -u +%FT%TZ) ===" >> "$LOG" 2>&1

curl -fsS "${AR[@]}" "$BASE/openref/full.tar.gz?ref=main&t=$(date +%s)" -o /tmp/ss_meta.json >> "$LOG" 2>&1
python3 - <<'PY' >> "$LOG" 2>&1
import json, base64
j = json.load(open('/tmp/ss_meta.json'))
open('/tmp/ss_full.tgz', 'wb').write(base64.b64decode(j['content']))
print('BUNDLE_BYTES', len(open('/tmp/ss_full.tgz', 'rb').read()))
PY
sudo -n rm -rf /tmp/ss_src && sudo -n mkdir -p /tmp/ss_src
sudo -n tar xzf /tmp/ss_full.tgz -C /tmp/ss_src >> "$LOG" 2>&1
echo "UNTAR_RC=$?" >> "$LOG" 2>&1
sudo -n rm -rf /var/www/html/docs /var/www/html/guide /var/www/html/privacy >> "$LOG" 2>&1
sudo -n cp -r /tmp/ss_src/openref/dist/docs /var/www/html/docs >> "$LOG" 2>&1
sudo -n cp -r /tmp/ss_src/openref/dist/guide /var/www/html/guide >> "$LOG" 2>&1
sudo -n cp -r /tmp/ss_src/openref/dist/privacy /var/www/html/privacy >> "$LOG" 2>&1
sudo -n cp /tmp/ss_src/openref/dist/sw.js /var/www/html/sw.js >> "$LOG" 2>&1
sudo -n rm -rf /var/www/openref && sudo -n cp -r /tmp/ss_src/openref /var/www/openref >> "$LOG" 2>&1
sudo -n chown -R www-data:www-data /var/www/html >> "$LOG" 2>&1
echo "DOCS_INDEX=$(sudo -n test -f /var/www/html/docs/index.html && echo yes || echo no)" >> "$LOG" 2>&1
echo "GUIDE_INDEX=$(sudo -n test -f /var/www/html/guide/index.html && echo yes || echo no)" >> "$LOG" 2>&1
echo "GUIDE_81=$(grep -c '8.1 编辑器' /var/www/html/guide/index.html 2>/dev/null || echo 0)" >> "$LOG" 2>&1
echo "BUILD_SRC=$(sudo -n test -f /var/www/openref/build.mjs && echo yes || echo no)" >> "$LOG" 2>&1

echo "--- 本机复测 ---" >> "$LOG" 2>&1
for p in / /docs/ /guide/ /articles /discuss /login /u/admin /api/whoami /privacy/ /sw.js; do
  c=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 14 \
      -H 'Host: rainbowcrrsys.de5.net' "http://127.0.0.1$p" 2>/dev/null || echo 000)
  echo "LOCAL $p -> $c" >> "$LOG" 2>&1
done
LG=$(curl -sS --max-time 14 -H 'Host: rainbowcrrsys.de5.net' http://127.0.0.1/login 2>/dev/null || echo '')
echo "LOGIN_CSSV2=$(printf '%s' "$LG" | grep -c 'app.css?v=2' | head -1)" >> "$LOG" 2>&1
echo "LOGIN_FLUSH=$(printf '%s' "$LG" | grep -c 'lc_draft_flush' | head -1)" >> "$LOG" 2>&1

curl -fsS "${A[@]}" "$BASE/scripts/autosave.py?ref=main" -o /tmp/autosave.py >> "$LOG" 2>&1
sudo -n python3 /tmp/autosave.py --once >> "$LOG" 2>&1
echo "SYNC_RC=$?" >> "$LOG" 2>&1
echo "=== SYNC_STATIC_DONE ===" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/scripts/persist.py?ref=main" -o /tmp/persist.py >> "$LOG" 2>&1
GH_TOKEN="$GH_TOKEN" GITHUB_REPOSITORY="$REPO" BRANCH=main \
  python3 /tmp/persist.py "$LOG" state/sync_static.log >> "$LOG" 2>&1
