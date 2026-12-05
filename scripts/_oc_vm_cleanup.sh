#!/usr/bin/env bash
set -u
cd /tmp
A=(-H "Authorization: Bearer ${GH_TOKEN:-}" -H "Accept: application/vnd.github.raw")
B="https://api.github.com/repos/${GITHUB_REPOSITORY:-rainbowcrr-sys/github-console}/contents"
echo "[vmclean2] 下载新版持久化 / 加密模块"
for i in 1 2 3 4 5; do curl -fsS "${A[@]}" "$B/scripts/autosave.py?ref=main&t=$(date +%s)" -o /tmp/autosave.py 2>/dev/null && break; sleep 3; done
for i in 1 2 3 4 5; do curl -fsS "${A[@]}" "$B/scripts/data_vault.py?ref=main&t=$(date +%s)" -o /tmp/data_vault.py 2>/dev/null && break; sleep 3; done
echo "[vmclean2] 清理站内教程页 / 主站桥"
sudo -n python3 - <<'PYEOF' 2>/dev/null || true
import re, os
files = ['/var/www/html/guide/index.html', '/var/www/openref/dist/guide/index.html',
         '/var/www/openref/src/content/pages/使用教程/index.md', '/var/www/html/index.php']
for p in files:
    try:
        if not os.path.isfile(p): continue
        s = open(p, encoding='utf-8').read()
        if p.endswith('.html'):
            s = re.sub(r'<hr class="md-hr">\s*<h2[^>]*id="h-13-openclaw[\s\S]*?(?=<h2|\Z)', '', s)
            s = re.sub(r'<li[^>]*>[\s\S]*?h-13-openclaw[\s\S]*?</li>', '', s)
            s = s.replace('OpenClaw 本地大模型与换机不丢数据的原因', '换机不丢数据的原因')
            s = s.replace('、OpenClaw 本地大模型', '')
        elif p.endswith('.md'):
            s = re.sub(r'\n## 13\. OpenClaw[\s\S]*?(?=\n## 12\.|\Z)', '\n', s)
            s = s.replace('、OpenClaw 本地大模型与换机不丢数据的原因', '与换机不丢数据的原因')
        elif p.endswith('.php'):
            s = re.sub(r'/\* OpenClaw 兼容界面桥[\s\S]*?\}\s*\n', '', s)
        open(p, 'w', encoding='utf-8').write(s)
        print('cleaned', p)
    except Exception as e:
        print('err', p, str(e)[:80])
PYEOF
echo "[vmclean2] 强制全量同步（干净快照 + 干净加密包）"
if [ -s /tmp/autosave.py ] && [ -s /tmp/data_vault.py ]; then
  set -a; . /tmp/autosave.env 2>/dev/null || true; set +a
  sudo -n -E python3 /tmp/autosave.py --once 2>&1 | tail -n 6 || true
fi
echo "[vmclean2] DONE"
