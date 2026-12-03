#!/usr/bin/env bash
set -u
REPO="${GITHUB_REPOSITORY:-rainbowcrr-sys/github-console}"
A=(-H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github.raw")
BASE="https://api.github.com/repos/$REPO/contents"
LOG=/tmp/fix_deny.log
: > "$LOG"
echo "=== FIX DENY $(date -u +%FT%TZ) ===" >> "$LOG" 2>&1
SITE='https://rainbowcrrsys.de5.net'

sudo -n cp /etc/nginx/sites-enabled/default /etc/nginx/sites-available/default.bak.deny >> "$LOG" 2>&1
sudo -n python3 - <<'PY' >> "$LOG" 2>&1
p='/etc/nginx/sites-enabled/default'
s=open(p).read()
old = 'location ~ ^/(community-data|articles|\\.git) { deny all; }'
if old in s:
    new = ('# 只挡真实私有目录；/articles 是社区文章页面路由，不能拦\n'
           '    location ^~ /community-data/ { deny all; }\n'
           '    location ~ ^/\\.git { deny all; }')
    open(p,'w').write(s.replace(old,new,1))
    print('DENY=replaced')
elif 'location ^~ /community-data/' in s:
    print('DENY=already')
else:
    # 正则里可能有别的写法，做一次宽松匹配
    import re
    m = re.search(r'(?m)^.*location\s+~\s+\^/\([^)]*articles[^)]*\).*deny all;.*$', s)
    if m:
        rep = ('# 只挡真实私有目录；/articles 是社区文章页面路由，不能拦\n'
               '    location ^~ /community-data/ { deny all; }\n'
               '    location ~ ^/\\.git { deny all; }')
        open(p,'w').write(s[:m.start()] + rep + s[m.end():])
        print('DENY=regex_replaced')
    else:
        print('DENY=pattern_not_found')
PY
grep -n 'community-data\|articles\|\.git\|deny' /etc/nginx/sites-enabled/default 2>/dev/null | head -12 >> "$LOG" 2>&1
sudo -n nginx -t >> "$LOG" 2>&1
T=$?
echo "NGINX_T_RC=$T" >> "$LOG" 2>&1
if [ "$T" != "0" ]; then
  sudo -n cp /etc/nginx/sites-available/default.bak.deny /etc/nginx/sites-enabled/default >> "$LOG" 2>&1
  echo "ROLLBACK=yes" >> "$LOG" 2>&1
else echo "ROLLBACK=no" >> "$LOG" 2>&1; fi
sudo -n nginx -s reload >> "$LOG" 2>&1
echo "RELOAD_RC=$?" >> "$LOG" 2>&1

echo "--- 复测 ---" >> "$LOG" 2>&1
for p in / /docs/ /articles /discuss /weekly /login /register /u/admin /a/new /search \
         /docs/dev/nginx/reverse-proxy/ /docs/assets/global.css /privacy/ /sw.js \
         /api/whoami '/api/fav?obj=doc_dev-nginx-reverse-proxy' /_sys/control; do
  c=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 18 "$SITE$p" 2>/dev/null || echo 000)
  echo "PUB $p -> $c" >> "$LOG" 2>&1
done
ART_HTML=$(curl -sS --max-time 18 "$SITE/articles" 2>/dev/null || echo '')
echo "ART_HAS_BOX=$(printf '%s' "$ART_HTML" | grep -c 'class="box"' 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "ART_TITLE=$(printf '%s' "$ART_HTML" | grep -o '<title>[^<]*</title>' 2>/dev/null | head -1 | tr '\n' ' ')" >> "$LOG" 2>&1
echo "ROOT_LOCATION=$(curl -sS -o /dev/null -w '%{redirect_url}' --max-time 18 "$SITE/" 2>/dev/null || echo '-')" >> "$LOG" 2>&1
echo "DOCS_PRIVATE_DENY=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 14 "$SITE/community-data/users.d" 2>/dev/null || echo 000)" >> "$LOG" 2>&1

curl -fsS "${A[@]}" "$BASE/scripts/autosave.py?ref=main" -o /tmp/autosave.py >> "$LOG" 2>&1
sudo -n python3 /tmp/autosave.py --once >> "$LOG" 2>&1
echo "SYNC_RC=$?" >> "$LOG" 2>&1
echo "=== FIX_DENY_DONE ===" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/scripts/persist.py?ref=main" -o /tmp/persist.py >> "$LOG" 2>&1
GH_TOKEN="$GH_TOKEN" GITHUB_REPOSITORY="$REPO" BRANCH=main \
  python3 /tmp/persist.py "$LOG" state/fix_deny.log >> "$LOG" 2>&1
