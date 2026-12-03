#!/usr/bin/env bash
# 硬证据：当场把加密保险箱解开，列出里面的登录 Cookie 罐文件。
set -u
REPO="${GITHUB_REPOSITORY:-rainbowcrr-sys/github-console}"
A=(-H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github.raw")
BASE="https://api.github.com/repos/$REPO/contents"
LOG=/tmp/vault_list.log
: > "$LOG"
echo "=== VAULT LIST $(date -u +%FT%TZ) ===" >> "$LOG" 2>&1
SID='a1b2c3d4e5f60718293a4b5c6d7e8f90'

curl -fsS "${A[@]}" "$BASE/scripts/data_vault.py?ref=main&t=$(date +%s)" \
     -o /tmp/dv.py >> "$LOG" 2>&1
echo "DV_DL_RC=$?" >> "$LOG" 2>&1
sudo -n python3 /tmp/dv.py build-local /tmp/vl_out >> "$LOG" 2>&1
echo "BUILD_RC=$?" >> "$LOG" 2>&1
echo "BIN_BYTES=$(sudo -n wc -c < /tmp/vl_out/data.bin 2>/dev/null || echo 0)" >> "$LOG" 2>&1

sudo -n cp /run/community/key /tmp/vl_key 2>>"$LOG" || true
sudo -n chmod 600 /tmp/vl_key 2>>"$LOG" || true
if [ -s /tmp/vl_key ]; then
  sudo -n openssl enc -d -aes-256-cbc -md sha256 -pbkdf2 -iter 200000 \
       -in /tmp/vl_out/data.bin -pass file:/tmp/vl_key \
       -out /tmp/vl_out/plain.tgz >> "$LOG" 2>&1
  echo "DECRYPT_RC=$?" >> "$LOG" 2>&1
  echo "TGZ_BYTES=$(wc -c < /tmp/vl_out/plain.tgz 2>/dev/null || echo 0)" >> "$LOG" 2>&1
  sudo -n tar tzf /tmp/vl_out/plain.tgz > /tmp/vl_list 2>>"$LOG"
  echo "TAR_RC=$?" >> "$LOG" 2>&1
  echo "TAR_TOTAL=$(wc -l < /tmp/vl_list 2>/dev/null || echo 0)" >> "$LOG" 2>&1
  echo "TAR_COOKIE_ENTRIES=$(grep -c 'bil_cookies' /tmp/vl_list 2>/dev/null | head -1)" >> "$LOG" 2>&1
  echo "TAR_HAS_SID_JAR=$(grep -c "$SID.txt" /tmp/vl_list 2>/dev/null | head -1)" >> "$LOG" 2>&1
  echo "TAR_COOKIE_SAMPLE=$(grep 'bil_cookies' /tmp/vl_list 2>/dev/null | head -3 | tr '\n' ' ')" >> "$LOG" 2>&1
  echo "TAR_TOP=$(head -8 /tmp/vl_list 2>/dev/null | tr '\n' ' ')" >> "$LOG" 2>&1
else
  echo "NO_KEY=present_but_unreadable" >> "$LOG" 2>&1
fi
sudo -n rm -f /tmp/vl_key /tmp/vl_out/plain.tgz >> "$LOG" 2>&1
echo "=== VAULT_LIST_DONE ===" >> "$LOG" 2>&1
curl -fsS "${A[@]}" "$BASE/scripts/persist.py?ref=main" -o /tmp/persist.py >> "$LOG" 2>&1
GH_TOKEN="$GH_TOKEN" GITHUB_REPOSITORY="$REPO" BRANCH=main \
  python3 /tmp/persist.py "$LOG" state/vault_list.log >> "$LOG" 2>&1
