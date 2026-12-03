#!/usr/bin/env bash
# 只验证一件事：私有入口里的图片资源代理能不能真的吐出图片。
set -u
REPO="${GITHUB_REPOSITORY:-rainbowcrr-sys/github-console}"
A=(-H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github.raw")
BASE="https://api.github.com/repos/$REPO/contents"
LOG=/tmp/bil_img_check.log
: > "$LOG"
echo "=== BIL IMG CHECK $(date -u +%FT%TZ) ===" >> "$LOG" 2>&1
PUB='https://bil.rainbowcrrsys.de5.net'

curl -sS --compressed -o /tmp/bic.html --max-time 30 "$PUB/?v=$(date +%s)" >> "$LOG" 2>&1
echo "HTML_BYTES=$(wc -c < /tmp/bic.html 2>/dev/null || echo 0)" >> "$LOG" 2>&1
echo "ASSET_TOKENS=$(grep -o 'asset?u=[A-Za-z0-9_-]*' /tmp/bic.html 2>/dev/null | wc -l | tr -d ' ')" >> "$LOG" 2>&1
echo "ASSET_SAMPLE_LINE=$(grep -o '.\{0,60\}asset?u=[A-Za-z0-9_-]\{1,40\}' /tmp/bic.html 2>/dev/null | head -1 | tr '\n' ' ')" >> "$LOG" 2>&1

grep -o 'asset?u=[A-Za-z0-9_-]*' /tmp/bic.html 2>/dev/null \
  | sed 's/^asset?u=//' | awk '!seen[$0]++' | head -20 > /tmp/bic_tokens
echo "TOKENS_TESTED=$(wc -l < /tmp/bic_tokens 2>/dev/null || echo 0)" >> "$LOG" 2>&1

: > /tmp/bic_allct 2>/dev/null || true
i=0; OKIMG=0
while IFS= read -r ENC; do
  [ -z "$ENC" ] && continue
  i=$((i+1))
  ORIG=$(python3 -c "import base64,sys;e=sys.argv[1];print(base64.urlsafe_b64decode(e+'='*((4-len(e)%4)%4)).decode('utf-8','replace'))" "$ENC" 2>/dev/null || echo 'decode_fail')
  URL="$PUB/__bil__/asset?u=$ENC"
  C=$(curl -sS -o /tmp/bic_img -D /tmp/bic_h -w '%{http_code}' --max-time 25 "$URL" 2>/dev/null || echo 000)
  CT=$(grep -i '^content-type:' /tmp/bic_h 2>/dev/null | head -1 | tr -d '\r' | tr '\n' ' ')
  BY=$(wc -c < /tmp/bic_img 2>/dev/null || echo 0)
  printf '%s\n' "$CT" >> /tmp/bic_allct 2>/dev/null
  echo "IMG$i CODE=$C BYTES=$BY CT=$CT" >> "$LOG" 2>&1
  echo "IMG$i ORIG=${ORIG:0:150}" >> "$LOG" 2>&1
  if [ "$C" = "200" ] && printf '%s' "$CT" | grep -qi 'image/'; then OKIMG=$((OKIMG+1)); fi
done < /tmp/bic_tokens
echo "IMG_TOTAL=$i" >> "$LOG" 2>&1
echo "IMG_OK_COUNT=$OKIMG" >> "$LOG" 2>&1
echo "IMG_MAGIC=$(head -c 8 /tmp/bic_img 2>/dev/null | od -An -tx1 | tr '\n' ' ')" >> "$LOG" 2>&1
echo "ANY_IMAGE_CT=$(grep -ci 'content-type: image/' /tmp/bic_allct 2>/dev/null | head -1)" >> "$LOG" 2>&1

echo "HOME_CSS_LINK=$(curl -sS --max-time 16 https://rainbowcrrsys.de5.net/ 2>/dev/null | grep -c '/assets/site.css' || echo 0)" >> "$LOG" 2>&1
echo "HERO_STATIC_RULE=$(grep -c 'gh-hero-in>.gh-ava{position:static' /var/www/html/assets/site.css 2>/dev/null | head -1)" >> "$LOG" 2>&1
echo "=== BIL_IMG_DONE ===" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/scripts/persist.py?ref=main" -o /tmp/persist.py >> "$LOG" 2>&1
GH_TOKEN="$GH_TOKEN" GITHUB_REPOSITORY="$REPO" BRANCH=main \
  python3 /tmp/persist.py "$LOG" state/bil_img_check.log >> "$LOG" 2>&1
