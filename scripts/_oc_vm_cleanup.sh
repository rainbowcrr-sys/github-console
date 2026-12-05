#!/usr/bin/env bash
# 临时：VM 侧彻底下线组件并用新版持久化脚本重打包
set -u
cd /tmp
A=(-H "Authorization: Bearer ${GH_TOKEN:-}" -H "Accept: application/vnd.github.raw")
B="https://api.github.com/repos/${GITHUB_REPOSITORY:-rainbowcrr-sys/github-console}/contents"
echo "[vmclean] 停服务"
for p in '[o]c_boot.sh' '[o]penclaw-boot.sh' '[o]penclaw-gateway' '[o]llama-proxy.mjs' '[o]llama serve' 'cloudflared.*127.0.0.1:18789'; do pkill -f "$p" 2>/dev/null || true; done
pkill -9 -f 'llama-server' 2>/dev/null || true
echo "[vmclean] 删目录与文件"
sudo -n rm -rf /var/lib/openclaw /home/runner/.openclaw-cli /home/runner/.openclaw /home/runner/ollama-models /home/runner/.ollama 2>/dev/null || true
sudo -n rm -f /home/runner/autostart/openclaw-boot.sh /home/runner/oc_boot.sh /home/runner/ollama-proxy.mjs /var/www/html/oc-bridge.php /var/www/html/oc-static.php 2>/dev/null || true
echo "[vmclean] 清主站兼容桥"
sudo -n python3 - <<'PYEOF' 2>/dev/null || true
import re
p='/var/www/html/index.php'
try:
    s=open(p,encoding='utf-8').read()
    n=re.sub(r'/\* OpenClaw 兼容界面桥[\s\S]*?\}\s*\n','',s)
    if n!=s:
        open(p,'w',encoding='utf-8').write(n); print('index.php cleaned')
except Exception as e: print(str(e)[:100])
PYEOF
echo "[vmclean] 下载新版持久化脚本并强制同步"
curl -fsS "${A[@]}" "$B/scripts/autosave.py?ref=main&t=$(date +%s)" -o /tmp/autosave.py 2>/dev/null || true
curl -fsS "${A[@]}" "$B/scripts/data_vault.py?ref=main&t=$(date +%s)" -o /tmp/data_vault.py 2>/dev/null || true
if [ -s /tmp/autosave.py ]; then
  set -a; . /tmp/autosave.env 2>/dev/null || true; set +a
  sudo -n -E python3 /tmp/autosave.py --once 2>&1 | tail -n 10 || true
fi
echo "[vmclean] DONE"
