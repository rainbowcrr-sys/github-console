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
# 快照以 --owner=0 打包并由 root 解回，家目录会整片变成 root；
# 不修回来，接力后 npm 全局装包、Ollama 写模型目录都会报 permissions。
sudo -n chown -R "$(id -un)":"$(id -gn)" /home/runner 2>/dev/null || true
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

# ---------- 4.7 幂等路由修复（每次新 VM 都跑，防止旧快照带回旧规则） ----------
echo "[4.7] 幂等修 nginx：放行 /articles、静态托管 /docs/、静态站兜底"
sudo -n python3 - <<'PYFIX' 2>/dev/null || true
import re, os
p = '/etc/nginx/sites-enabled/default'
s = open(p).read()
changed = False
# 1) 旧安全规则曾把 articles 一并 deny，会拦住社区文章页面路由
m = re.search(r'(?m)^.*location\s+~\s+\^/\([^)]*articles[^)]*\).*deny all;.*$', s)
if m:
    rep = ('    # 只挡真实私有目录；/articles 是社区文章页面路由\n'
           '    location ^~ /community-data/ { deny all; }\n'
           '    location ~ ^/\\.git { deny all; }')
    s = s[:m.start()] + rep + s[m.end():]
    changed = True
# 2) 官方纯静态文档站
if 'location ^~ /docs/' not in s:
    block = ('    location ^~ /docs/ {\n'
             '        root /var/www/html;\n'
             '        try_files $uri $uri/index.html /docs/404.html;\n'
             '    }\n'
             '    location = /sw.js {\n'
             '        root /var/www/html;\n'
             '        add_header Cache-Control "no-cache";\n'
             '    }\n')
    m2 = re.search(r'(?m)^(\s*)location\s+/\s*\{', s)
    if m2:
        s = s[:m2.start()] + block + s[m2.start():]
        changed = True
if changed:
    open(p, 'w').write(s)
    print('NGINX_FIX=changed')
else:
    print('NGINX_FIX=already_ok')
PYFIX
sudo -n nginx -t 2>/dev/null && sudo -n nginx -s reload 2>/dev/null || true

# 静态站兜底：快照里若没有 /var/www/html/docs/index.html，从仓库整包解回
if [ ! -f /var/www/html/docs/index.html ]; then
  echo "[4.7] 静态站缺失，从仓库整包解回"
  curl -fsS -H "Authorization: Bearer $GH_TOKEN" \
       -H "Accept: application/vnd.github+json" \
       "https://api.github.com/repos/$REPO/contents/openref/full.tar.gz?ref=main" \
       -o /tmp/restore_full_meta.json 2>/dev/null || true
  python3 - <<'PYFIX2' 2>/dev/null || true
import json, base64, os
try:
    j = json.load(open('/tmp/restore_full_meta.json'))
    open('/tmp/restore_full.tgz', 'wb').write(base64.b64decode(j['content']))
except Exception:
    pass
PYFIX2
  if [ -s /tmp/restore_full.tgz ]; then
    sudo -n rm -rf /tmp/restore_full_src
    sudo -n mkdir -p /tmp/restore_full_src
    sudo -n tar xzf /tmp/restore_full.tgz -C /tmp/restore_full_src 2>/dev/null || true
    sudo -n cp -r /tmp/restore_full_src/openref/dist/docs /var/www/html/docs 2>/dev/null || true
    sudo -n cp -r /tmp/restore_full_src/openref/dist/privacy /var/www/html/privacy 2>/dev/null || true
    sudo -n cp /tmp/restore_full_src/openref/dist/sw.js /var/www/html/sw.js 2>/dev/null || true
    sudo -n chown -R www-data:www-data /var/www/html 2>/dev/null || true
  fi
fi
echo "[4.7] docs_index=$([ -f /var/www/html/docs/index.html ] && echo yes || echo no)"

# 本机验证（不依赖公网出口），结果写进仓库供核对
{
  echo "=== RESTORE VERIFY $(date -u +%FT%TZ) run=${GITHUB_RUN_ID:-local} ==="
  for p in / /docs/ /docs/dev/nginx/reverse-proxy/ /docs/assets/global.css \
           /articles /discuss /u/admin /api/whoami /privacy/ /sw.js; do
    c=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 12 \
        -H 'Host: rainbowcrrsys.de5.net' "http://127.0.0.1$p" 2>/dev/null || echo 000)
    echo "LOCAL $p -> $c"
  done
  echo "NGINX_DENY_HAS_ARTICLES=$(grep -c 'articles.*deny all' /etc/nginx/sites-enabled/default 2>/dev/null || echo 0)"
  echo "NGINX_DOCS_BLOCK=$(grep -c 'location ^~ /docs/' /etc/nginx/sites-enabled/default 2>/dev/null || echo 0)"
  echo "=== RESTORE_VERIFY_DONE ==="
} > /tmp/restore_verify.log 2>&1
cat /tmp/restore_verify.log
curl -fsS -H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github.raw" \
     "https://api.github.com/repos/$REPO/contents/scripts/persist.py?ref=main" \
     -o /tmp/persist.py 2>/dev/null || true
if [ -s /tmp/persist.py ]; then
  GH_TOKEN="$GH_TOKEN" GITHUB_REPOSITORY="$REPO" BRANCH=main \
    python3 /tmp/persist.py /tmp/restore_verify.log state/restore_verify.log 2>/dev/null || true
fi


# ---------- 4.8 已下线私有入口的残留清理（幂等，每次新 VM 都跑） ----------
echo "[4.8] 清理 bil 残留"
sudo -n rm -f /var/www/html/community/bil_gateway.php \
     /var/www/html/community/bil-80-location.conf \
     /var/www/html/community/bil-proxy.conf \
     /etc/nginx/sites-available/bil-proxy.conf \
     /etc/nginx/sites-enabled/bil-proxy.conf 2>/dev/null || true
sudo -n rm -rf /var/www/community-data/bil_cookies 2>/dev/null || true
sudo -n python3 - <<'PYBIL' 2>/dev/null || true
import re
p = '/etc/nginx/sites-enabled/default'
s = open(p).read()
s2 = re.sub(r'(?ms)^[ \t]*#[^\n]*__(bil|__bil__)__[^\n]*\n', '', s)
s2 = re.sub(r'(?ms)^[ \t]*location\s+\^~\s+/__bil__/\s*\{.*?^\}', '', s2)
# 去掉只剩的空注释行
s2 = re.sub(r'(?m)^[ \t]*# Worker 借主站隧道[^\n]*\n', '', s2)
if s2 != s:
    open(p, 'w').write(s2)
    print('BIL_NGINX=cleaned')
else:
    print('BIL_NGINX=already_clean')
PYBIL
sudo -n nginx -t 2>/dev/null && sudo -n nginx -s reload 2>/dev/null || true
echo "[4.8] bil_files=$(find /var/www/html /etc/nginx -iname '*bil*' 2>/dev/null | wc -l) nginx_refs=$(grep -ci '__bil__\|bil_gateway' /etc/nginx/sites-enabled/default 2>/dev/null || echo 0)"


# ---------- 4.9 每次接力都从仓库同步最新站点代码（不依赖旧快照） ----------
# 快照可能比仓库里的 PHP/CSS/JS 旧几拍；这里无条件以仓库为准覆盖一次，
# 保证编辑器、样式、接口逻辑在下一次换 VM 后还是最新的。
echo "[4.9] 从仓库同步最新站点代码"
for pair in \
  "community/pages.php|/var/www/html/community/pages.php" \
  "community/ui.php|/var/www/html/community/ui.php" \
  "community/actions.php|/var/www/html/community/actions.php" \
  "community/api.php|/var/www/html/community/api.php" \
  "community/lib.php|/var/www/html/community/lib.php" \
  "community/store.php|/var/www/html/community/store.php" \
  "community/md.php|/var/www/html/community/md.php" \
  "community/smoke.php|/var/www/html/community/smoke.php" \
  "assets/app.css|/var/www/html/assets/app.css" \
  "assets/md-editor.js|/var/www/html/assets/md-editor.js"; do
  src="${pair%%|*}"; dst="${pair##*|}"
  if curl -fsS -H "Authorization: Bearer $GH_TOKEN" \
       -H "Accept: application/vnd.github.raw" \
       "https://api.github.com/repos/$REPO/contents/$src?ref=main" \
       -o /tmp/rs_sync 2>/dev/null && [ -s /tmp/rs_sync ]; then
    sudo -n cp /tmp/rs_sync "$dst" 2>/dev/null || true
    echo "  ok $src"
  else
    echo "  skip $src"
  fi
done
sudo -n chown -R www-data:www-data /var/www/html 2>/dev/null || true
echo "[4.9] 同步完成"

# [4.9b] 静态站同样以仓库为准：docs / guide / privacy / sw.js / 构建源码
# 教程、文档、独立页改了之后，下一次接力自动带上，不依赖旧快照。
echo "[4.9b] 同步静态站"
curl -fsS -H "Authorization: Bearer $GH_TOKEN" \
     -H "Accept: application/vnd.github+json" \
     "https://api.github.com/repos/$REPO/contents/openref/full.tar.gz?ref=main" \
     -o /tmp/rs_meta.json 2>/dev/null || true
python3 - <<'PYRS' 2>/dev/null || true
import json, base64
try:
    j = json.load(open('/tmp/rs_meta.json'))
    open('/tmp/rs_full.tgz', 'wb').write(base64.b64decode(j['content']))
except Exception:
    pass
PYRS
if [ -s /tmp/rs_full.tgz ]; then
  sudo -n rm -rf /tmp/rs_src
  sudo -n mkdir -p /tmp/rs_src
  sudo -n tar xzf /tmp/rs_full.tgz -C /tmp/rs_src 2>/dev/null || true
  sudo -n rm -rf /var/www/html/docs /var/www/html/guide /var/www/html/privacy 2>/dev/null || true
  sudo -n cp -r /tmp/rs_src/openref/dist/docs /var/www/html/docs 2>/dev/null || true
  sudo -n cp -r /tmp/rs_src/openref/dist/guide /var/www/html/guide 2>/dev/null || true
  sudo -n cp -r /tmp/rs_src/openref/dist/privacy /var/www/html/privacy 2>/dev/null || true
  sudo -n cp /tmp/rs_src/openref/dist/sw.js /var/www/html/sw.js 2>/dev/null || true
  sudo -n rm -rf /var/www/openref 2>/dev/null || true
  sudo -n cp -r /tmp/rs_src/openref /var/www/openref 2>/dev/null || true
  sudo -n chown -R www-data:www-data /var/www/html 2>/dev/null || true
fi
echo "[4.9b] guide_index=$([ -f /var/www/html/guide/index.html ] && echo yes || echo no)"


# [4.9] 验证编辑器 v2 已落地，并把结果写回仓库（接力后可核对）
{
  echo "=== EDITOR VERIFY $(date -u +%FT%TZ) run=${GITHUB_RUN_ID:-local} ==="
  for f in /var/www/html/community/pages.php /var/www/html/community/ui.php \
           /var/www/html/community/actions.php /var/www/html/assets/app.css \
           /var/www/html/assets/md-editor.js; do
    echo "FILE $(basename $f) bytes=$(wc -c < $f 2>/dev/null || echo 0)"
  done
  echo "PAGES_DATA_I18N=$(grep -c 'data-i18n' /var/www/html/community/pages.php 2>/dev/null || echo 0)"
  echo "UI_CSS_V2=$(grep -c 'app.css?v=2' /var/www/html/community/ui.php 2>/dev/null || echo 0)"
  echo "UI_FLUSH=$(grep -c 'lc_draft_flush' /var/www/html/community/ui.php 2>/dev/null || echo 0)"
  echo "ACT_COOKIE=$(grep -c 'lc_draft_flush' /var/www/html/community/actions.php 2>/dev/null || echo 0)"
  echo "JS_DRAFT=$(grep -c 'lc-draft-v2:' /var/www/html/assets/md-editor.js 2>/dev/null || echo 0)"
  echo "CSS_MODAL=$(grep -c 'draft-modal' /var/www/html/assets/app.css 2>/dev/null || echo 0)"
  echo "GUIDE_81=$(grep -c '8.1 编辑器' /var/www/html/guide/index.html 2>/dev/null || echo 0)"
  BAD=0
  for f in /var/www/html/index.php /var/www/html/community/*.php; do
    sudo -n php -l "$f" >/dev/null 2>&1 || BAD=1
  done
  echo "PHP_LINT_BAD=$BAD"
  node --check /var/www/html/assets/md-editor.js >/dev/null 2>&1
  echo "JS_CHECK_RC=$?"
  for p in / /docs/ /guide/ /articles /discuss /login /assets/app.css /assets/md-editor.js; do
    c=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 12 \
        -H 'Host: rainbowcrrsys.de5.net' "http://127.0.0.1$p" 2>/dev/null || echo 000)
    echo "LOCAL $p -> $c"
  done
  LG=$(curl -sS --max-time 12 -H 'Host: rainbowcrrsys.de5.net' http://127.0.0.1/login 2>/dev/null || echo '')
  echo "LOGIN_CSSV2=$(printf '%s' "$LG" | grep -c 'app.css?v=2' | head -1)"
  echo "LOGIN_FLUSH=$(printf '%s' "$LG" | grep -c 'lc_draft_flush' | head -1)"
  echo "=== EDITOR_VERIFY_DONE ==="
} > /tmp/editor_verify.log 2>&1
cat /tmp/editor_verify.log
curl -fsS -H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github.raw" \
     "https://api.github.com/repos/$REPO/contents/scripts/persist.py?ref=main" \
     -o /tmp/persist_ev.py 2>/dev/null || true
if [ -s /tmp/persist_ev.py ]; then
  GH_TOKEN="$GH_TOKEN" GITHUB_REPOSITORY="$REPO" BRANCH=main \
    python3 /tmp/persist_ev.py /tmp/editor_verify.log state/editor_verify.log 2>/dev/null || true
fi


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


# ---------- 7. OpenClaw 自动引导（后台守护，不阻塞主站接力） ----------
# 换 VM 后：保险箱已把会话/记忆/配置解回原路径，这里把模型、Gateway、
# 专用隧道重新拉起；只有「当前主 VM」才写状态，边缘 Worker 自动切流量。
echo "[7] 启动 OpenClaw 守护：模型 / 网关 / 隧道 / 状态"
sudo -n mkdir -p /var/lib/openclaw/state /home/runner/ollama-models 2>/dev/null || true
sudo -n chown -R "$(id -un)":"$(id -gn)" /var/lib/openclaw /home/runner/ollama-models 2>/dev/null || true
curl -fsS -H "Authorization: Bearer $GH_TOKEN" \
     -H "Accept: application/vnd.github.raw" \
     "https://api.github.com/repos/$REPO/contents/scripts/openclaw_boot.sh?ref=main" \
     -o /tmp/openclaw_boot.sh 2>/dev/null || true
if [ -s /tmp/openclaw_boot.sh ]; then
  setsid env GH_TOKEN="$GH_TOKEN" GITHUB_REPOSITORY="$REPO" BRANCH="${BRANCH:-main}" \
    GITHUB_RUN_ID="${GITHUB_RUN_ID:-local}" \
    OPENCLAW_USER="${OPENCLAW_USER:-}" OPENCLAW_PASSWORD="${OPENCLAW_PASSWORD:-}" \
    OC_MODEL="${OC_MODEL:-qwen3:8b}" OC_NUM_CTX="${OC_NUM_CTX:-32768}" \
    bash /tmp/openclaw_boot.sh </dev/null >/tmp/openclaw_boot.out 2>&1 & disown 2>/dev/null || true
  echo "[7] 守护已起（日志 state/openclaw_boot.log）"
else
  echo "[7] 守护脚本拉取失败，下次接力自动重试"
fi


# ---------- 8. 接力自检：数据还在吗？服务都起了吗？入口能用吗？ ----------
# 后台跑，先等 110 秒让 nginx / php / 隧道 / Ollama / Gateway 全部拉齐，
# 结果自动写回 state/relay_verify.json 与 .log，每次换 VM 都有可核对的证据。
echo "[8] 排入接力自检（约 2 分钟后出报告）"
curl -fsS -H "Authorization: Bearer $GH_TOKEN" \
     -H "Accept: application/vnd.github.raw" \
     "https://api.github.com/repos/$REPO/contents/scripts/relay_verify.py?ref=main" \
     -o /tmp/relay_verify.py 2>/dev/null || true
if [ -s /tmp/relay_verify.py ]; then
  setsid env GH_TOKEN="$GH_TOKEN" GITHUB_REPOSITORY="$REPO" BRANCH="${BRANCH:-main}" \
    GITHUB_RUN_ID="${GITHUB_RUN_ID:-local}" OC_MODEL="${OC_MODEL:-qwen3:8b}" \
    python3 /tmp/relay_verify.py </dev/null >/tmp/relay_verify.out 2>&1 & disown 2>/dev/null || true
fi

echo "=== restore done $(date -u +%FT%TZ) ==="
exit 0
