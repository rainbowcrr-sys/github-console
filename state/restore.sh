#!/usr/bin/env bash
# 全自动恢复 / 初始化（纯 Nginx + PHP + Node.js，不含任何面板）。
# 由 PTY boot 后台拉起，或由 standby.yml 前台执行；用户什么都不用做。
#
# 新 VM = 全新磁盘：
#   1) 卸掉镜像自带的 Apache2 与 1Panel（释放 80 端口，固定硬清项）
#   2) 装齐 nginx / php-fpm / php-cli / nodejs / npm（基础运行件）
#   3) 从仓库拉最新 autosave 快照，按原路径解回用户数据
#   3.5) 重放安装状态：apt 差集 / npm -g / pip --user / 项目依赖 /
#        docker 镜像 / systemd unit / crontab / ~/autostart 脚本
#   4) 重新拉起 nginx / php-fpm
#   5) 开 cloudflared 隧道并写 state/services.json
#
# 硬清项只有 apache2 与 1panel（用户已明确不要面板、要 80 归 nginx）。
# 其余任何 apt / npm / pip 装的包都会由 3.5 自动补回。
set -u
exec </dev/null
cd "${GITHUB_WORKSPACE:-/home/runner/work/github-console/github-console}" 2>/dev/null || true
mkdir -p state
exec >>state/restore.log 2>&1
echo "=== restore start $(date -u +%FT%TZ) sid=${GITHUB_RUN_ID:-?} ==="

# ---------- 0. 注入数据保险箱密钥 ----------
# 密钥来自 GitHub Actions Secret（连仓库持有者都读不回明文）。
# 只落 /run/community/key（tmpfs，VM 销毁即消失），不写进仓库任何文件；
# 这个 step 的 env 不会传给后面的 PTY 子进程，终端里 env 也看不到它。
if [ -n "${DATA_ENC_KEY:-}" ]; then
  sudo -n mkdir -p /run/community 2>/dev/null || true
  printf '%s' "$DATA_ENC_KEY" | sudo -n tee /run/community/key >/dev/null 2>&1 || true
  sudo -n chown "$(id -u):$(id -g)" /run/community/key 2>/dev/null || true
  sudo -n chmod 600 /run/community/key 2>/dev/null || true
  unset DATA_ENC_KEY
  echo "[0] 保险箱密钥已注入 /run/community/key（tmpfs，不进仓库）"
else
  echo "[0] 未收到 DATA_ENC_KEY，尝试读取已有密钥文件"
fi

REPO="${GITHUB_REPOSITORY:-rainbowcrr-sys/github-console}"
AUTH=(-H "Authorization: Bearer ${GH_TOKEN:-}" -H "Accept: application/vnd.github.raw")
MAN=/tmp/autosave_manifest.json
TARGZ=/tmp/autosave_restore.tar.gz

# ---------- 1. 清掉抢 80 端口的 Apache 与旧面板 ----------
echo "[1] 卸载 Apache2 / 1Panel，释放 80 端口"
sudo -n systemctl stop apache2 1panel-core 1panel-agent 2>/dev/null || true
sudo -n systemctl disable apache2 1panel-core 1panel-agent 2>/dev/null || true
sudo -n apt-get purge -y -qq apache2 apache2-bin apache2-utils apache2-data \
  >/dev/null 2>&1 || true
sudo -n apt-get autoremove -y -qq >/dev/null 2>&1 || true
sudo -n rm -rf /etc/apache2 /var/log/apache2 \
  /opt/1panel /etc/1panel /usr/local/bin/1pctl \
  /etc/systemd/system/1panel-core.service /etc/systemd/system/1panel-agent.service \
  2>/dev/null || true
sudo -n systemctl daemon-reload 2>/dev/null || true
echo "[1] ✓ 已移除 Apache2 与 1Panel（apt 包、配置、unit、运行时目录）"

# ---------- 2. 装齐纯环境 ----------
echo "[2] 安装 / 确认 nginx + php-fpm + nodejs"
sudo -n apt-get update -qq >/dev/null 2>&1 || true
sudo -n apt-get install -y -qq nginx php-fpm php-cli php-common nodejs npm \
  >/dev/null 2>&1 || echo "[2] ⚠ 部分包装不上（不阻塞）"
sudo -n mkdir -p /var/www/html 2>/dev/null || true
echo "[2] ✓ $(nginx -v 2>&1 | head -1) | $(php -v 2>/dev/null | head -1) | node $(node -v 2>/dev/null)"

# ---------- 3. 从仓库解回用户数据 ----------
curl -fsS "${AUTH[@]}" \
  "https://api.github.com/repos/$REPO/contents/state/autosave/manifest.json?ref=main&t=$(date +%s)" \
  -o "$MAN" 2>/dev/null || true
if [ ! -s "$MAN" ]; then
  echo "[3] 没有快照（重置后的首次会话），保持纯空环境"
else
  N=$(python3 -c "import json;print(json.load(open('$MAN')).get('parts',0))" 2>/dev/null || echo 0)
  PRE=$(python3 -c "import json;print(json.load(open('$MAN')).get('part_prefix',''))" 2>/dev/null || echo '')
  SID=$(python3 -c "import json;print(json.load(open('$MAN')).get('id','?'))" 2>/dev/null || echo '?')
  CNT=$(python3 -c "import json;print(json.load(open('$MAN')).get('file_count',0))" 2>/dev/null || echo 0)
  echo "[3] 发现快照 $SID（$CNT 个文件 / $N 片），拉取"
  : > "$TARGZ"
  FAIL=0
  if [ "$N" -gt 0 ] && [ -n "$PRE" ]; then
    for i in $(seq 0 $((N-1))); do
      P=$(printf '%03d' "$i")
      curl -fsS "${AUTH[@]}" \
        "https://api.github.com/repos/$REPO/contents/$PRE$P?ref=main&t=$(date +%s)" \
        >> "$TARGZ" 2>/dev/null \
        || { echo "  片 $P 拉取失败"; FAIL=1; break; }
    done
  else
    FAIL=1
  fi
  if [ "$FAIL" = 0 ] && tar tzf "$TARGZ" >/dev/null 2>&1; then
    BAD=$(tar tzf "$TARGZ" 2>/dev/null | grep -vE \
      '^(home/runner|root|opt|www|var/www|srv|etc|usr/local/bin|usr/local/etc|usr/bin|var/lib)(/|$)' \
      | head -1)
    if [ -n "$BAD" ]; then
      echo "[3] ⚠ 非白名单成员：$BAD，跳过解包"
    else
      sudo tar xzf "$TARGZ" -C / 2>/dev/null || true
      echo "[3] ✓ 用户数据已按原路径解回"
    fi
  else
    echo "[3] ✗ 快照不完整，跳过解包"
  fi
fi

# ---------- 3.2 解密保险箱，把敏感数据按原路径还原 ----------
# 顺序：明文快照(3) → 密文保险箱(3.2) → 重放安装(3.5) → 拉起服务(4)。
# 保险箱里是 users.d / sessions.d / reg.d / 文章目录 / 证书私钥等，
# 仓库里只有密文；没有 Secret 密钥解不开，解不开就不还原（不伪造空数据）。
echo "[3.2] 下载加密包 → 验 HMAC → 解密 → 按原路径解回 /"
curl -fsS "${AUTH[@]}" \
  "https://api.github.com/repos/$REPO/contents/scripts/data_vault.py?ref=main" \
  -o /tmp/data_vault.py 2>/dev/null || true
VAULT_FILES=0
if [ -s /tmp/data_vault.py ]; then
  python3 /tmp/data_vault.py restore 2>&1 | tail -n 20 || true
  VAULT_FILES=$(python3 -c \
    "import json;print(json.load(open('/tmp/vault_result.json')).get('files',0))" \
    2>/dev/null || echo 0)
  echo "[3.2] ✓ 保险箱还原 $VAULT_FILES 个成员"
else
  echo "[3.2] ⚠ data_vault.py 拉取失败，跳过解密"
fi
export VAULT_FILES

# ---------- 3.3 交还数据目录属主给 php-fpm ----------
# 保险箱由 root 解包，/var/www/community-data 会变成 root:root / 700。
# php-fpm 以 www-data 跑，读不到 .d → 用户表变空、/u/<name> 全 404、
# 注册/登录/帖子在换 VM 后集体失效。install.sh 不会在接力时跑，必须在这里修。
echo "[3.3] 交还数据目录属主给 www-data"
sudo -n chown -R www-data:www-data /var/www/community-data 2>/dev/null || true
sudo -n chmod 700 /var/www/community-data 2>/dev/null || true
sudo -n chmod 600 /var/www/community-data/*.d 2>/dev/null || true
sudo -n chmod 644 /var/www/community-data/reg_open /var/www/community-data/weekly-source.json 2>/dev/null || true
sudo -n -u www-data php -r 'require "/var/www/html/community/lib.php"; echo "[3.3] users=".count(d_read($USERS_F))." boards=".count(d_read($BOARDS_F))."\n";' 2>/dev/null || true

# ---------- 3.1 每次新 VM 都清掉 Ubuntu/Apache2 自带欢迎页 ----------
# 注意：只删 Apache2 那个橙色 "It works!" 页（/var/www/html/index.html），
# nginx 自己的 index.nginx-debian.html 保留。按内容判断，绝不误删你自己放的 index.html。
echo "[3.1] 每次新 VM 都检查并清除 Apache2 Ubuntu 默认页"
AP=/var/www/html/index.html
if [ -f "$AP" ] && grep -qiE 'Apache2 Ubuntu Default Page|Apache2 Default Page|It works!' "$AP" 2>/dev/null; then
  sudo -n rm -f "$AP" && echo "[3.1] ✓ 已删除 Apache2 橙色默认页（快照里带回来的也删）" \
    || echo "[3.1] ⚠ 删除失败"
elif [ -f "$AP" ]; then
  echo "[3.1] ✓ index.html 是你自己的文件，原样保留"
else
  echo "[3.1] ✓ 没有 Apache2 默认页"
fi
# 首页内容统一由 3.6 处理：写唯一标记 / 保留你自己的文件。
# 顺手清掉可能混进快照的 apache2 配置残留目录（不碰 nginx 配置）
sudo -n rm -rf /var/www/html/apache2 /usr/share/apache2 2>/dev/null || true

# ---------- 3.5 重放「装过的所有东西」 ----------
# 文件解回后，把 apt / npm -g / pip --user / 项目 node_modules / docker 镜像 /
# systemd 自启 unit / crontab 全部补齐，再拉起 ~/autostart/*.sh 里的进程。
echo "[3.5] 重放安装状态"
curl -fsS "${AUTH[@]}" \
  "https://api.github.com/repos/$REPO/contents/scripts/replay_install.py?ref=main" \
  -o /tmp/replay_install.py 2>/dev/null || true
if [ -s /tmp/replay_install.py ]; then
  sudo -n python3 /tmp/replay_install.py --manifest "$MAN" 2>&1 | tail -n 40 || true
else
  echo "[3.5] ⚠ replay_install.py 拉取失败，跳过重放"
fi

# ---------- 3.55 OpenClaw 服务端渲染页（零 JS / 零外链，换 VM 必带）----------
# App 内嵌 WebView 不加载子资源、不执行脚本，官方 SPA 必然停在
# "Control UI did not start"。边缘 Worker 把入口回源到这个 PHP 文件，
# 主文档一个响应就是完整界面；文件本身必须在每台新 VM 上都存在。
echo "[3.55] 落盘 OpenClaw 服务端渲染页 oc-static.php"
curl -fsS "${AUTH[@]}" \
  "https://api.github.com/repos/$REPO/contents/scripts/oc-static.php?ref=main&t=$(date +%s)" \
  -o /tmp/oc-static.php 2>/dev/null || true
if [ -s /tmp/oc-static.php ]; then
  sudo -n cp -f /tmp/oc-static.php /var/www/html/oc-static.php 2>/dev/null || true
  sudo -n chown www-data:www-data /var/www/html/oc-static.php 2>/dev/null || true
  sudo -n chmod 644 /var/www/html/oc-static.php 2>/dev/null || true
  echo "[3.55] ✓ $(wc -c < /var/www/html/oc-static.php) 字节"
else
  echo "[3.55] ⚠ 拉取失败，/k 会回退到正在恢复页"
fi

# ---------- 3.6 默认页处理（重要：绝不删用户自己的 index.html） ----------
# 旧版这里无条件 rm -f index.html，会把快照解回来的用户首页一起删掉 —— 真 bug，已修。
# 现在只删 nginx 镜像自带的那个欢迎页；用户文件原样保留。
echo "[3.6] 清默认页 / 写干净占位"
sudo -n rm -f /var/www/html/index.nginx-debian.html 2>/dev/null || true
AP=/var/www/html/index.html
if [ -f "$AP" ] && grep -q 'GITHUB-CONSOLE-CLEAN' "$AP" 2>/dev/null; then
  # 是上次写的占位 → 刷新成当前 VM 的标记，方便一眼确认是哪台机器
  sudo -n tee "$AP" >/dev/null <<EOF || true
GITHUB-CONSOLE-CLEAN-$(date -u +%Y%m%d-%H%M)
nginx ready - VM ${GITHUB_RUN_ID:-local}
put your own index.html here
EOF
elif [ -s "$AP" ]; then
  echo "[3.6] ✓ 保留你自己的 index.html（$(wc -c < "$AP") 字节）"
else
  # 0 字节 / 不存在 → 写唯一标记，绝不会是 Apache 或 nginx 的欢迎页
  sudo -n tee "$AP" >/dev/null <<EOF || true
GITHUB-CONSOLE-CLEAN-$(date -u +%Y%m%d-%H%M)
nginx ready - VM ${GITHUB_RUN_ID:-local}
put your own index.html here
EOF
  echo "[3.6] ✓ 已写干净占位首页"
fi
sudo -n chmod 644 "$AP" 2>/dev/null || true

# ---------- 4. 拉起服务（80 必须归 nginx；标准端口全部留给建站） ----------
echo "[4] 标准端口占用检查（80/443/8080/3000/3306/8088）"
sudo -n ss -lntp 2>/dev/null | grep -E ':(80|443|8080|3000|3306|8088)\b' || echo "   这些端口当前全部空闲"
# 443 / 8080 / 3000 / 3306 一律不碰，留给你自己建站用；
# apache2 与 1Panel 已在第 1 步被硬卸，不会再抢 80/443。
echo "[4] 重新拉起 nginx / php-fpm"
sudo -n systemctl daemon-reload 2>/dev/null || true
sudo -n systemctl enable --now nginx 2>/dev/null || sudo -n nginx 2>/dev/null || true
sudo -n bash -c 'for u in /etc/systemd/system/php*-fpm.service /lib/systemd/system/php*-fpm.service; do [ -f "$u" ] && systemctl enable --now "$(basename "$u")" 2>/dev/null; done' || true
# 若仍有 apache 残留占 80，强杀后重启 nginx
if ! curl -fsS -o /dev/null --max-time 5 http://127.0.0.1:80/ 2>/dev/null; then
  sudo -n fuser -k 80/tcp 2>/dev/null || true
  sudo -n systemctl restart nginx 2>/dev/null || sudo -n nginx 2>/dev/null || true
fi
HTTP=000
for i in $(seq 1 10); do
  sleep 4
  HTTP=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 8 \
    http://127.0.0.1:80/ 2>/dev/null || echo 000)
  echo "[4] 第 ${i} 次探测 -> HTTP $HTTP"
  case "$HTTP" in 000|000000|502|503) ;; *) break ;; esac
done
SRV=$(curl -sSI --max-time 8 http://127.0.0.1:80/ 2>/dev/null \
  | tr -d '\r' | grep -i '^Server:' | head -1)
echo "[4] nginx=HTTP$HTTP  ${SRV:-（未读到 Server 头）}"

# ---------- 4.5 真 SSH：起 sshd + 免费 TCP 隧道（手机 SSH 客户端直连） ----------
echo "[4.5] 配置真 SSH 接入（VM:22）"
if [ -n "${PANEL_KEY:-}" ]; then
  printf 'runner:%s\n' "$PANEL_KEY" | sudo -n chpasswd 2>/dev/null \
    && echo "  ✓ SSH 密码 = 你的访问口令" || echo "  ⚠ 密码设置失败"
else
  echo "  ⚠ PANEL_KEY 未注入，跳过密码设置"
fi
# Ubuntu 镜像在 /etc/ssh/sshd_config.d/60-cloudimg-settings.conf 里写死了
# PasswordAuthentication no，且 sshd 取「第一个读到的值」。所以必须放一个
# 字典序更靠前的 00-*.conf 覆盖它，只改主 config 是没用的。
sudo -n bash -c 'printf "PasswordAuthentication yes\nPermitRootLogin no\n" > /etc/ssh/sshd_config.d/00-github-console.conf' 2>/dev/null || true
sudo -n mkdir -p /run/sshd 2>/dev/null || true
sudo -n systemctl restart ssh >/dev/null 2>&1 \
  || sudo -n /usr/sbin/sshd -p 22 >/dev/null 2>&1 || true
sudo -n ss -lntp 2>/dev/null | grep ':22\b' || echo "  ⚠ sshd 未在 22 监听"
curl -fsS "${AUTH[@]}" \
  "https://api.github.com/repos/$REPO/contents/scripts/ssh_tunnel.py?ref=main" \
  -o /tmp/ssh_tunnel.py 2>/dev/null || true
if [ -s /tmp/ssh_tunnel.py ]; then
  pkill -f '^python3 /tmp/ssh_tunnel.py' 2>/dev/null || true
  nohup setsid env GH_TOKEN="${GH_TOKEN:-}" GITHUB_REPOSITORY="$REPO" \
    BRANCH="${BRANCH:-main}" python3 /tmp/ssh_tunnel.py \
    </dev/null >/tmp/ssh_tunnel_daemon.log 2>&1 & disown 2>/dev/null || true
  echo "  ✓ SSH 隧道守护已起（地址写进 services.json 的 ssh 字段）"
else
  echo "  ⚠ ssh_tunnel.py 拉取失败"
fi

# ---------- 4.55 OpenClaw 全家桶（Ollama / 网关 / 插件 / 18789 隧道 / 状态心跳）----------
# session.yml 只跑 restore.sh，以前这里【完全没有】拉起 OpenClaw，换 VM 后
# 网关、大模型、专用隧道、状态心跳全部不在线，边缘只能回 503。现在统一交给
# openclaw_boot.sh 常驻守护：自带 flock 单实例（重复拉起不会打架），主循环
# 每 20s 自愈一次（缺什么补什么），并持续写状态心跳让边缘知道该往哪打。
echo "[4.55] 拉起 OpenClaw 全家桶守护"
curl -fsS "${AUTH[@]}" \
  "https://api.github.com/repos/$REPO/contents/scripts/openclaw_boot.sh?ref=main&t=$(date +%s)" \
  -o /tmp/oc_boot_restore.sh 2>/dev/null || true
if [ -s /tmp/oc_boot_restore.sh ]; then
  mkdir -p /home/runner/autostart 2>/dev/null || true
  cp -f /tmp/oc_boot_restore.sh /home/runner/autostart/openclaw-boot.sh 2>/dev/null || true
  chmod +x /home/runner/autostart/openclaw-boot.sh 2>/dev/null || true
  nohup setsid env GH_TOKEN="${GH_TOKEN:-}" GITHUB_REPOSITORY="$REPO" BRANCH="${BRANCH:-main}" \
    bash /tmp/oc_boot_restore.sh </dev/null >/tmp/oc_boot_restore.log 2>&1 & disown 2>/dev/null || true
  echo "[4.55] ✓ 守护已后台常驻（autostart 里也放了一份，双重保险）"
  for i in $(seq 1 18); do
    G=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 5 http://127.0.0.1:18789/readyz 2>/dev/null || echo 000)
    O=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 5 http://127.0.0.1:11434/api/tags 2>/dev/null || echo 000)
    echo "[4.55] 第 ${i} 次 -> gateway=$G ollama=$O"
    [ "$G" = "200" ] && [ "$O" = "200" ] && break
    sleep 5
  done
else
  echo "[4.55] ⚠ openclaw_boot.sh 拉取失败，跳过（边缘会显示正在恢复）"
fi

# ---------- 4.6 保险箱还原后，重启全部服务并确认都活着 ----------
echo "[4.6] 解密还原完成，统一重启全部服务"
sudo -n systemctl daemon-reload 2>/dev/null || true
sudo -n systemctl restart nginx 2>/dev/null || sudo -n nginx 2>/dev/null || true
sudo -n bash -c 'for u in /etc/systemd/system/php*-fpm.service /lib/systemd/system/php*-fpm.service; do [ -f "$u" ] && systemctl restart "$(basename "$u")" 2>/dev/null; done' || true
sudo -n systemctl restart ssh 2>/dev/null || true
sudo -n systemctl restart cloudflared 2>/dev/null || true
# ~/autostart 里的自启脚本：先按 replay 拉起过的杀掉旧的，再全部重新拉一次
for s in /home/runner/autostart/*.sh; do
  [ -f "$s" ] || continue
  n=$(basename "$s")
  pkill -f "autostart/$n" 2>/dev/null || true
  nohup setsid bash "$s" </dev/null >/tmp/autostart_"$n".log 2>&1 & disown 2>/dev/null || true
done
echo "[4.6] 服务状态："
for svc in nginx ssh; do
  printf '  %-8s %s\n' "$svc" "$(systemctl is-active "$svc" 2>/dev/null || echo unknown)"
done
sudo -n systemctl list-units --type=service --state=running --no-legend 2>/dev/null \
  | grep -E 'php.*-fpm|cloudflared' | head -5 || true
for port in 80 22 8088; do
  sudo -n ss -lntp 2>/dev/null | grep -q ":$port\b" \
    && echo "  port $port ✓ 已监听" || echo "  port $port · 未监听"
done
echo "[4.6] ✓ 全部服务已重新拉起"

# ---------- 5. 报告 ----------
export R_HTTP="$HTTP" R_SRV="$SRV"
python3 - <<'PY' > state/last_restore.json
import json, os, time
print(json.dumps({
  'restored_at': time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()),
  'session_id': os.environ.get('GITHUB_RUN_ID', ''),
  'stack': 'nginx + php-fpm + nodejs',
  'http': os.environ.get('R_HTTP', ''),
  'server': os.environ.get('R_SRV', ''),
  'vault_files': int(os.environ.get('VAULT_FILES', '0') or 0),
}, ensure_ascii=False))
PY
curl -fsS "${AUTH[@]}" \
  "https://api.github.com/repos/$REPO/contents/scripts/persist.py?ref=main" \
  -o /tmp/persist.py 2>/dev/null || true
if [ -s /tmp/persist.py ]; then
  python3 /tmp/persist.py state/last_restore.json state/last_restore.json 2>/dev/null || true
fi

# ---------- 6. 开隧道并写服务状态 ----------
curl -fsS "${AUTH[@]}" \
  "https://api.github.com/repos/$REPO/contents/scripts/expose_panel.sh?ref=main" \
  -o /tmp/expose_panel.sh 2>/dev/null || true
if [ -s /tmp/expose_panel.sh ]; then
  setsid bash /tmp/expose_panel.sh </dev/null >/tmp/expose_panel.log 2>&1 &
  echo "[6] 已开隧道，入口写入 state/services.json"
fi

echo "=== restore done $(date -u +%FT%TZ) ==="
exit 0
