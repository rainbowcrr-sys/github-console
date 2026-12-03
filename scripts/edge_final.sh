#!/usr/bin/env bash
# 从 VM 侧走公网域名回环，确认边缘 Worker 已指向新 VM 且新内容可见
set -u
REPO="${GITHUB_REPOSITORY:-rainbowcrr-sys/github-console}"
A=(-H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github.raw")
LOG=/tmp/edge_final.log
SITE='https://rainbowcrrsys.de5.net'
{
  echo "=== EDGE FINAL $(date -u +%FT%TZ) ==="
  for p in / /docs/ /guide/ /articles /discuss /login /u/admin /api/whoami /assets/app.css /assets/md-editor.js; do
    printf 'PUBLIC %s -> ' "$p"
    curl -sS -o /dev/null -w '%{http_code}\n' --max-time 20 "$SITE$p" 2>/dev/null || echo 000
  done
  printf 'GUIDE_81_PUBLIC -> '
  curl -sS --max-time 20 "$SITE/guide/" 2>/dev/null | grep -c '8.1 编辑器' || echo 0
  printf 'LOGIN_CSSV2_PUBLIC -> '
  curl -sS --max-time 20 "$SITE/login" 2>/dev/null | grep -c 'app.css?v=2' || echo 0
  printf 'BIL_GONE -> '
  curl -sS -o /dev/null -w '%{http_code}\n' --max-time 15 https://bil.rainbowcrrsys.de5.net/ 2>/dev/null || echo dns_gone
  echo "=== EDGE_FINAL_DONE ==="
} > "$LOG" 2>&1
cat "$LOG"
curl -fsS "${A[@]}" "https://api.github.com/repos/$REPO/contents/scripts/persist.py?ref=main" -o /tmp/persist.py 2>/dev/null || true
GH_TOKEN="$GH_TOKEN" GITHUB_REPOSITORY="$REPO" BRANCH=main \
  python3 /tmp/persist.py "$LOG" state/edge_final.log 2>/dev/null || true
