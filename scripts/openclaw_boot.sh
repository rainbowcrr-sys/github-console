#!/usr/bin/env bash
# OpenClaw 自动引导 + 常驻守护（每次新 VM 由 restore.sh 拉起，后台运行）
#
# 干的事：装 Ollama / OpenClaw → 拉起本地大模型 → 写网关配置 → 起 Gateway
#        → 开专用隧道 → 只有「当前主 VM」才写状态文件 → 边缘 Worker 自动切流量。
# 换 VM 后：会话/记忆/配置由加密保险箱解回原路径，模型由 Actions 缓存秒级恢复
#          （缓存没命中就自动重新拉），服务全部重新拉起，固定域名不变。
set -u
REPO="${GITHUB_REPOSITORY:-rainbowcrr-sys/github-console}"
BRANCH="${BRANCH:-main}"
RUN_ID="${GITHUB_RUN_ID:-local}"
USER_NAME="$(id -un)"
STATE_DIR=/var/lib/openclaw/state
MODELS_DIR=/home/runner/ollama-models
OC_MODEL="${OC_MODEL:-qwen3:8b}"
OC_NUM_CTX="${OC_NUM_CTX:-8192}"
GW_PORT=18789
SITE_HOST=openclaw.rainbowcrrsys.de5.net
CF_LOG=/tmp/cf_openclaw.log
GW_LOG=/tmp/openclaw_gateway.log
OLLAMA_LOG=/tmp/ollama_serve.log
PULL_LOG=/tmp/openclaw_pull.log
BOOT_LOG=/tmp/openclaw_boot.log
PERSIST=/tmp/persist_oc.py
# 锁按 VM run_id 隔离：换机后 /tmp 里的旧锁或残留 fd 不会再让新守护误判「已有在跑」直接退出
LOCK="/tmp/openclaw_boot_${RUN_ID}.lock"
A=(-H "Authorization: Bearer ${GH_TOKEN:-}" -H "Accept: application/vnd.github.raw")
BASE="https://api.github.com/repos/$REPO/contents"
export OLLAMA_MODELS="$MODELS_DIR"
export OLLAMA_HOST=127.0.0.1:11434
export OLLAMA_KEEP_ALIVE=30m
export OLLAMA_MAX_LOADED_MODELS=1
export OPENCLAW_STATE_DIR="$STATE_DIR"
export OPENCLAW_CONFIG_PATH="$STATE_DIR/openclaw.json"
export OPENCLAW_GATEWAY_PASSWORD="${OPENCLAW_PASSWORD:-}"
export PATH="/home/runner/.openclaw-cli/bin:$PATH"
# 第三方/官方安装脚本用 `command -v openclaw` 检测；自定义 npm prefix 不在默认 PATH，
# 补一个 ~/.local/bin 软链（该目录本来就在 PATH 里），换 VM 后自动重建。
mkdir -p "$HOME/.local/bin" 2>/dev/null || true
ln -sf "$HOME/.openclaw-cli/bin/openclaw" "$HOME/.local/bin/openclaw" 2>/dev/null || true

exec 9>"$LOCK"
flock -n 9 || { echo "已有 openclaw_boot 在跑，退出"; exit 0; }
: > "$BOOT_LOG"
log() { local m="[oc $(date -u +%FT%TZ)] $*"; echo "$m" >> "$BOOT_LOG"; echo "$m" >&2; }
log "boot start run=$RUN_ID model=$OC_MODEL ctx=$OC_NUM_CTX"

http_code() { curl -sS -o /dev/null -w '%{http_code}' --max-time 8 "$1" 2>/dev/null || echo 000; }
alive() { pgrep -f "$1" >/dev/null 2>&1; }

# ---------- 0. 目录与属主（保险箱按 root 解回，必须交还给运行用户） ----------
sudo -n mkdir -p "$STATE_DIR" "$STATE_DIR/workspace" "$MODELS_DIR" 2>/dev/null || true
sudo -n chown -R "$USER_NAME":"$(id -gn)" /var/lib/openclaw "$MODELS_DIR" 2>/dev/null || true
# 明文快照以 --owner=0 打包、由 root 解回，/home/runner 会整片变成 root；
# 不修回来的话 npm 全局装 OpenClaw 会报 permissions，模型目录也写不进。
sudo -n chown -R "$USER_NAME":"$(id -gn)" /home/runner 2>/dev/null || true
chmod 700 "$STATE_DIR" 2>/dev/null || true

# ---------- 1. persist.py 备用（写状态文件用） ----------
if [ ! -s "$PERSIST" ]; then
  curl -fsS "${A[@]}" "$BASE/scripts/persist.py?ref=main" -o "$PERSIST" 2>/dev/null || true
fi
persist() {
  [ -s "$PERSIST" ] || return 0
  GH_TOKEN="${GH_TOKEN:-}" GITHUB_REPOSITORY="$REPO" BRANCH="$BRANCH" \
    python3 "$PERSIST" "$1" "$2" 2>/dev/null || true
}

# ---------- 2. Ollama ----------
install_ollama() {
  if command -v ollama >/dev/null 2>&1; then return 0; fi
  log "安装 Ollama"
  if curl -fsSL https://ollama.com/install.sh -o /tmp/ollama_install.sh 2>/dev/null; then
    sudo -n sh /tmp/ollama_install.sh >/tmp/ollama_install.log 2>&1 || true
  fi
  if ! command -v ollama >/dev/null 2>&1; then
    curl -fsSL https://ollama.com/download/ollama-linux-amd64.tgz -o /tmp/ollama.tgz 2>/dev/null || true
    [ -s /tmp/ollama.tgz ] && sudo -n tar xzf /tmp/ollama.tgz -C /usr/local 2>/dev/null || true
  fi
  command -v ollama >/dev/null 2>&1 && log "Ollama 安装完成" || log "Ollama 安装未完成，下轮重试"
}
ensure_ollama() {
  local v
  v=$(curl -sS --max-time 6 http://127.0.0.1:11434/api/version 2>/dev/null || echo '')
  if [ -n "$v" ]; then return 0; fi
  log "拉起 ollama serve"
  nohup setsid env OLLAMA_MODELS="$MODELS_DIR" OLLAMA_HOST=127.0.0.1:11434 \
    OLLAMA_KEEP_ALIVE=30m ollama serve </dev/null >"$OLLAMA_LOG" 2>&1 & disown 2>/dev/null || true
  sleep 4
}
ensure_model() {
  if ollama list 2>/dev/null | grep -q "$OC_MODEL"; then return 0; fi
  if alive "ollama pull"; then log "模型仍在拉取中"; return 1; fi
  log "拉取模型 $OC_MODEL（缓存未命中时会自动下载）"
  nohup setsid bash -c "ollama pull '$OC_MODEL' >>'$PULL_LOG' 2>&1; echo DONE >>'$PULL_LOG'" \
    </dev/null >/dev/null 2>&1 & disown 2>/dev/null || true
  return 1
}

# ---------- 2.5 qwen3 开关 thinking 的本地代理 ----------
# qwen3:8b 默认把输出全放进 message.thinking，content 为空。OpenClaw 网关
# 看到空回复会反复重试，626 秒后判 stalled_agent_run 并中止，元宝 bot 就会
# 回 "This turn was interrupted because it stopped making progress"。
# 这个零依赖代理对所有 /api/chat、/api/generate 强制注入 think:false，
# 并把网关拼进 system 的 36 个工具描述替换掉、历史裁到最近 6 轮，压成 8K。
PROXY_FILE=/home/runner/ollama-proxy.mjs
PROXY_PORT=11435
ensure_ollama_proxy() {
  local c
  c=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 5 \
      "http://127.0.0.1:$PROXY_PORT/api/tags" 2>/dev/null || echo 000)
  if [ "$c" = "200" ]; then return 0; fi
  if [ ! -s "$PROXY_FILE" ]; then
    curl -fsS "${A[@]}" "$BASE/scripts/ollama-proxy.mjs?ref=$BRANCH&t=$(date +%s)" \
      -o "$PROXY_FILE" 2>/dev/null || true
  fi
  if [ ! -s "$PROXY_FILE" ]; then
    cat > "$PROXY_FILE" <<'JSEOF'
import http from 'node:http';
const TARGET = 'http://127.0.0.1:11434';
http.createServer(async (req, res) => {
  const chunks = []; for await (const c of req) chunks.push(c);
  let body = Buffer.concat(chunks); const url = String(req.url || '/');
  if (req.method === 'POST' && (url.startsWith('/api/chat') || url.startsWith('/api/generate'))) {
    try { const j = JSON.parse(body.toString('utf8')); j.think = false;
      delete j.tools; delete j.tool_choice;
      if (url.startsWith('/api/chat') && Array.isArray(j.messages)) {
        const clean = j.messages.filter(m => m &&
          (m.role === 'user' || m.role === 'assistant') &&
          typeof m.content === 'string' && !m.tool_calls);
        j.messages = [{role:'system',content:'你是 Rainbowcrr 助手。用中文简洁直接地回答，不调用工具，不输出思考过程。'}].concat(clean.slice(-6));
      }
      j.options = j.options || {};
      const approx = JSON.stringify(j.messages || j.prompt || '').length;
      j.options.num_ctx = approx > 12000 ? 16384 : 8192;
      if (j.options.num_predict && j.options.num_predict > 1024)
        j.options.num_predict = 1024;
      if (!j.options.num_predict) j.options.num_predict = 512;
      body = Buffer.from(JSON.stringify(j)); } catch (e) {}
  }
  const u = new URL(TARGET + url);
  const hd = Object.assign({}, req.headers, { host: u.host });
  hd['content-length'] = String(body.length); delete hd['transfer-encoding'];
  const p = http.request(u, { method: req.method, headers: hd }, r => {
    res.writeHead(r.statusCode || 502, r.headers); r.pipe(res); });
  p.on('error', e => { res.writeHead(502); res.end('proxy error: ' + String(e)); });
  p.end(req.method === 'GET' || req.method === 'HEAD' ? undefined : body);
}).listen(11435, '127.0.0.1', () => console.log('ollama-proxy ready on 11435'));
JSEOF
  fi
  pkill -f '[o]llama-proxy.mjs' 2>/dev/null || true
  nohup setsid node "$PROXY_FILE" </dev/null >/tmp/ollama-proxy.log 2>&1 & disown 2>/dev/null || true
  sleep 3
  log "拉起 ollama-proxy :$PROXY_PORT（强制 think:false）"
}

# Ollama 的 llama-server 会卡在 32K 巨型 prefill 上 indefinitely（CPU 199%）。
# 每 12 轮做一次极短生成探活；不通就杀 runner 并重启 Ollama + 代理。
heal_ollama_stall() {
  [ $((ROUND % 12)) -eq 0 ] || return 0
  local c
  c=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 50 \
      -X POST "http://127.0.0.1:$PROXY_PORT/api/chat" \
      -H 'Content-Type: application/json' \
      -d '{"model":"'"$OC_MODEL"'","messages":[{"role":"user","content":"hi"}],"stream":false,"options":{"num_predict":4}}' \
      2>/dev/null || echo 000)
  if [ "$c" = "200" ]; then return 0; fi
  log "Ollama 探活超时（$c），杀掉卡死的 runner 并重启"
  pkill -9 -f 'llama-server' 2>/dev/null || true
  pkill -9 -f '[o]llama serve' 2>/dev/null || true
  sleep 3
  nohup setsid env OLLAMA_MODELS="$MODELS_DIR" OLLAMA_HOST=127.0.0.1:11434 \
    OLLAMA_KEEP_ALIVE=30m OLLAMA_MAX_LOADED_MODELS=1 OLLAMA_NUM_PARALLEL=1 \
    ollama serve </dev/null >"$OLLAMA_LOG" 2>&1 & disown 2>/dev/null || true
  sleep 8
  ensure_ollama_proxy
}

# ---------- 3. OpenClaw CLI（版本必须固定，不能跟 latest） ----------
# 元宝插件 openclaw-plugin-yuanbao 依赖 plugin-sdk 的三个子路径：
#   command-auth / channel-reply-pipeline / config-runtime
# 2026.10.1 起这些路径被移除并改名，2026.12.x 装了也加载不了（缺命名导出）。
# 2026.9.37 是最后一个同时具备三者、且 Node 24.22.x 能跑的稳定版；
# 它的 Control UI 也没有「请更新浏览器」门槛。
# 换 VM 时 ~/.openclaw-cli 不入库、每次重装，正好在这里锁死版本。
OC_VER="${OC_VER:-2026.9.37}"
install_openclaw() {
  local cur=""
  if [ -x /home/runner/.openclaw-cli/bin/openclaw ]; then
    cur=$(/home/runner/.openclaw-cli/bin/openclaw --version 2>/dev/null \
          | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true)
  fi
  if [ "$cur" = "$OC_VER" ]; then return 0; fi
  log "安装/切换 OpenClaw CLI 到 $OC_VER（当前 ${cur:-未安装}，Node $(node -v 2>/dev/null)）"
  npm config set prefix /home/runner/.openclaw-cli >/dev/null 2>&1 || true
  npm i -g "openclaw@$OC_VER" --no-fund --no-audit >/tmp/openclaw_npm.log 2>&1 || \
    log "npm 安装未完成，下轮重试: $(tail -n 2 /tmp/openclaw_npm.log 2>/dev/null | tr '\n' ' ')"
  if [ -x /home/runner/.openclaw-cli/bin/openclaw ]; then
    export PATH="/home/runner/.openclaw-cli/bin:$PATH"; log "OpenClaw CLI $OC_VER 就绪"
  fi
}

# ---------- 3.5 官方 Control UI 的 classic 等价构建 ----------
# 截图实证：App 内嵌 WebView 不执行 <script type="module">，而官方内联的
# mount-recovery 脚本会按 1/2/4/8s 反复 location.reload()，造成「启动失败
# 面板闪一下就没了」、且任何延时加载的兼容包定时器都被反复清零。
# 边缘 Worker 已移除官方内联脚本与 ESM 入口；这里把【同一份官方前端源码】
# 用 OpenClaw 自带 esbuild 重打成 classic IIFE + 合并 CSS，由 guard.js
# 立即加载挂载。不是自造页面、不是替身界面。换 VM 自动重建并分发。
build_legacy_assets() {
  local D=/home/runner/.openclaw-cli/lib/node_modules/openclaw/dist/control-ui/assets
  [ -d "$D" ] || return 0

  # guard.js 极轻，每次都重写，确保换 VM / 升级后一定是最新版（立即加载）
  cat > "$D/openclaw-guard.js" <<'GUARD'
(function(){
  var fb=document.getElementById("openclaw-mount-fallback");
  var sum=document.getElementById("openclaw-mount-fallback-summary");
  function say(m){ if(fb) fb.hidden=false; if(sum) sum.textContent=m; }
  window.addEventListener("error",function(e){
    say("加载出错："+(e.message||"unknown")+" @ "+String(e.filename||"").split("/").pop()+":"+(e.lineno||0));
  });
  document.documentElement.setAttribute("data-theme","light");
  document.documentElement.setAttribute("data-theme-mode","light");
  document.documentElement.setAttribute("data-theme-resolved","light");
  say("正在加载 OpenClaw 控制台（首次约 40MB，请稍候）…");
  var c=document.createElement("link"); c.rel="stylesheet";
  c.href="/assets/openclaw-legacy.css"; document.head.appendChild(c);
  var s=document.createElement("script"); s.src="/assets/openclaw-legacy.js";
  s.onload=function(){
    setTimeout(function(){
      if(window.customElements && customElements.get("openclaw-app")){
        if(fb) fb.hidden=true;
        document.body.classList.remove("openclaw-mount-fallback-active");
      }else{
        say("控制台代码已加载，但界面未挂载（此 WebView 可能缺少 Web Components 支持）");
      }
    },1200);
  };
  s.onerror=function(){ say("控制台代码加载失败，请检查网络后重试"); };
  document.head.appendChild(s);
})();
GUARD

  local NEED_BUILD=0
  if [ ! -s "$D/openclaw-legacy.js" ] || [ "$(stat -c%s "$D/openclaw-legacy.js" 2>/dev/null || echo 0)" -lt 1000000 ]; then NEED_BUILD=1; fi
  if [ ! -s "$D/openclaw-legacy.css" ] || [ "$(stat -c%s "$D/openclaw-legacy.css" 2>/dev/null || echo 0)" -lt 100000 ]; then NEED_BUILD=1; fi

  if [ "$NEED_BUILD" = "1" ]; then
  cat > /tmp/oc_legacy_build.mjs <<'NODE'
import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import { execFileSync } from 'node:child_process';

const D = '/home/runner/.openclaw-cli/lib/node_modules/openclaw/dist/control-ui/assets';
const EB = '/home/runner/.openclaw-cli/lib/node_modules/openclaw/node_modules/esbuild/bin/esbuild';
const SRC = path.join(os.tmpdir(), 'ocsrc');
const TMP = os.tmpdir();
const SITE = 'https://openclaw.rainbowcrrsys.de5.net/assets/';

if (!fs.existsSync(EB)) throw new Error('esbuild not found: ' + EB);
fs.rmSync(SRC, { recursive: true, force: true });
fs.mkdirSync(SRC, { recursive: true });
for (const f of fs.readdirSync(D)) {
  if (!f.endsWith('.js') || f.startsWith('openclaw-legacy')) continue;
  let s = fs.readFileSync(path.join(D, f), 'utf8');
  s = s.replace(/import\.meta/g, '({url:' + JSON.stringify(SITE) + ',env:{BASE_URL:"/",MODE:"production",DEV:false,PROD:true}})');
  s = s.replace(/import\s*["'][^"']*\.css["'];?/g, '');
  fs.writeFileSync(path.join(SRC, f), s);
}
const entry = fs.readdirSync(SRC).find(f => /^index-.*\.js$/.test(f));
if (!entry) throw new Error('no control-ui entry chunk');

const bundle = path.join(TMP, 'oc-bundle.mjs');
execFileSync(EB, [path.join(SRC, entry), '--bundle', '--format=esm',
  '--splitting=false', '--target=esnext', '--platform=browser',
  '--loader:.css=empty', '--loader:.webp=empty', '--loader:.png=empty',
  '--loader:.svg=empty', '--loader:.jpg=empty', '--loader:.woff2=empty',
  '--log-level=error', '--outfile=' + bundle], { stdio: 'inherit' });

let s = fs.readFileSync(bundle, 'utf8');
s = s.replace(/^\s*export\s*\{[^}]*\};?\s*$/gm, '');
s = s.replace(/^\s*export\s+default\s+/gm, '');
const wrapped = path.join(TMP, 'oc-legacy-raw.js');
fs.writeFileSync(wrapped, '(async function(){\n' + s + '\n})().catch(function(e){console.error("[openclaw legacy]",e);});\n');

const outJs = path.join(D, 'openclaw-legacy.js');
execFileSync(EB, [wrapped, '--format=iife', '--target=es2017',
  '--platform=browser', '--minify', '--legal-comments=none',
  '--log-level=error', '--outfile=' + outJs], { stdio: 'inherit' });

function stripLayer(t) {
  let out = '', i = 0;
  while (i < t.length) {
    const m = /^@layer\s+[^{;]*\{/.exec(t.slice(i));
    if (m) {
      let j = i + m[0].length, depth = 1, k = j;
      while (k < t.length && depth > 0) {
        if (t[k] === '{') depth++;
        else if (t[k] === '}') depth--;
        k++;
      }
      out += stripLayer(t.slice(j, k - 1)); i = k; continue;
    }
    const m2 = /^@layer\s+[^;]*;/.exec(t.slice(i));
    if (m2) { i += m2[0].length; continue; }
    out += t[i]; i++;
  }
  return out;
}
// CSS 必须从原始 assets 目录读：SRC 里只放了预处理过的 .js，
// 从 SRC 读 .css 会得到 0 字节（旧版 bug：legacy 界面无样式）。
let css = '';
for (const f of fs.readdirSync(D).filter(x => x.endsWith('.css') && !x.startsWith('openclaw-legacy')).sort()) {
  css += '/* ' + f + ' */\n' + stripLayer(fs.readFileSync(path.join(D, f), 'utf8')) + '\n';
}
// 官方主题变量在 control-ui/themes/*.css，由内联脚本按 localStorage 加载。
// 内联脚本已被移除，这里把主题一并合并，classic 界面才有正确配色。
const themeDir = path.join(path.dirname(D), 'themes');
if (fs.existsSync(themeDir)) {
  for (const f of fs.readdirSync(themeDir).filter(x => x.endsWith('.css')).sort()) {
    css += '/* theme/' + f + ' */\n' + stripLayer(fs.readFileSync(path.join(themeDir, f), 'utf8')) + '\n';
  }
}
fs.writeFileSync(path.join(D, 'openclaw-legacy.css'), css);
console.log('legacy built: js=' + fs.statSync(outJs).size + 'B css=' + css.length + 'B layer_left=' + (css.match(/@layer/g) || []).length);
NODE
    if ! node /tmp/oc_legacy_build.mjs >> "$BOOT_LOG" 2>&1; then
      log "legacy 构建失败，下轮重试：$(tail -n 3 "$BOOT_LOG" | tr '\n' ' ')"
    fi
  fi

  # 分发到网关可能服务的所有静态目录（npm 安装目录 / 保险箱解回的 cache 目录）
  find / -type f -name 'index-*.js' -path '*control-ui*' 2>/dev/null | while read -r F; do
    local DD; DD=$(dirname "$F")
    [ -s "$D/openclaw-legacy.js" ] && cp -f "$D/openclaw-legacy.js" "$DD/openclaw-legacy.js" 2>/dev/null || true
    [ -s "$D/openclaw-legacy.css" ] && cp -f "$D/openclaw-legacy.css" "$DD/openclaw-legacy.css" 2>/dev/null || true
    cp -f "$D/openclaw-guard.js" "$DD/openclaw-guard.js" 2>/dev/null || true
  done
  # Gateway 把 control-ui 静态资源读进内存缓存；只有重启才会重新读磁盘。
  # 每台 VM 刷新一次即可（用标记文件防主循环每 20 秒重复重启）。
  if [ ! -f /tmp/oc_gw_refreshed ]; then
    pkill -f '[o]penclaw[- ]gateway' 2>/dev/null || true
    sleep 1
    nohup setsid openclaw gateway --port "$GW_PORT" </dev/null >"$GW_LOG" 2>&1 & disown 2>/dev/null || true
    : > /tmp/oc_gw_refreshed
    log "静态资源已更新，重启 Gateway 刷新内存缓存"
  fi
  log "官方 UI classic 等价构建就绪（guard 每次刷新，js/css 幂等重建，已分发全部静态目录）"
}

# ---------- 4. 网关配置（只写一次，之后用户在 UI 里改的都保留） ----------
write_config() {
  if [ -s "$STATE_DIR/openclaw.json" ]; then return 0; fi
  python3 - "$STATE_DIR/openclaw.json" "$OC_MODEL" "$OC_NUM_CTX" "$SITE_HOST" <<'PY' 2>>"$BOOT_LOG"
import json, os, sys
p, model, ctx, host = sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4]
pw = os.environ.get('OPENCLAW_PASSWORD', '')
cfg = {
  "gateway": {
    "mode": "local",
    "port": 18789,
    "bind": "loopback",
    "trustedProxies": ["127.0.0.1", "::1"],
    "auth": {
      "mode": "password",
      "password": pw,
      "rateLimit": {"maxAttempts": 10, "windowMs": 60000,
                    "lockoutMs": 300000, "exemptLoopback": True},
    },
    "controlUi": {"allowedOrigins": ["https://" + host]},
  },
  "models": {
    "providers": {
      "ollama": {
        "baseUrl": "http://127.0.0.1:11435",
        "apiKey": "ollama-local",
        "api": "ollama",
        "timeoutSeconds": 600,
        "models": [{
          "id": model, "name": "本地中型模型（大上下文）",
          "input": ["text"], "contextTokens": 8192, "maxTokens": 1024,
          "params": {"num_ctx": 8192},
        }],
      },
    },
  },
  "agents": {
    "defaults": {
      "model": {"primary": "ollama/" + model},
      "workspace": "/var/lib/openclaw/state/workspace",
    },
  },
}
os.makedirs(os.path.dirname(p), exist_ok=True)
open(p, 'w', encoding='utf-8').write(json.dumps(cfg, ensure_ascii=False, indent=2))
os.chmod(p, 0o600)
print('config written')
PY
  log "已写网关配置（密码只在本机，随加密保险箱持久化）"
}

ensure_gateway() {
  local c
  c=$(http_code "http://127.0.0.1:$GW_PORT/readyz")
  if [ "$c" = "200" ]; then return 0; fi
  c=$(http_code "http://127.0.0.1:$GW_PORT/")
  if [ "$c" = "200" ] || [ "$c" = "401" ]; then return 0; fi
  # 进程还在＝正在启动或正在跑一轮生成，只等待，绝不 pkill。
  # CPU 8B 生成要 10~50s，守护每轮一次探测超时就杀，会把在跑的对话
  # 掐成 1012 service restart / stalled / 服务器开小差。
  if alive '[o]penclaw[- ]gateway'; then
    for i in 1 2 3 4 5 6; do
      sleep 5
      c=$(http_code "http://127.0.0.1:$GW_PORT/readyz")
      [ "$c" = "200" ] && return 0
    done
    return 0
  fi
  log "网关进程不存在，拉起（readyz=$c）"
  nohup setsid openclaw gateway --port "$GW_PORT" </dev/null >"$GW_LOG" 2>&1 & disown 2>/dev/null || true
  sleep 25
}

# ---------- 5. 专用隧道 ----------
ensure_tunnel() {
  local url=""
  if ! alive "cloudflared.*127.0.0.1:$GW_PORT"; then
    : > "$CF_LOG"
    nohup setsid cloudflared tunnel --no-autoupdate \
      --url "http://127.0.0.1:$GW_PORT" --metrics 127.0.0.1:39285 \
      </dev/null >"$CF_LOG" 2>&1 & disown 2>/dev/null || true
    log "拉起 OpenClaw 专用隧道"
  fi
  for i in $(seq 1 20); do
    url=$(grep -oE 'https://[a-z0-9-]+\.trycloudflare\.com' "$CF_LOG" 2>/dev/null | head -1)
    [ -n "$url" ] && break
    sleep 2
  done
  # 拿到的 URL 必须真的能回源：cloudflared 进程还在、日志里留着旧域名，
  # 但隧道早已断开时，状态会一直指向死地址 → 边缘 503。直接判死并重建。
  if [ -n "$url" ]; then
    local probe
    probe=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 8 \
            "$url/readyz" 2>/dev/null || echo 000)
    if [ "$probe" != "200" ]; then
      log "隧道 URL 已失活（readyz=$probe），重建：$url"
      url=""
    fi
  fi
  # 进程已存在但本次日志没留 URL（外部拉起、日志被清、隧道重连）：
  # 否则会永远返回空 → 主循环写 switching/url空 → 边缘 503。杀掉重建。
  if [ -z "$url" ]; then
    log "隧道进程在但日志无 URL，重建专用隧道"
    pkill -f "cloudflared.*127.0.0.1:$GW_PORT" 2>/dev/null || true
    sleep 2
    : > "$CF_LOG"
    nohup setsid cloudflared tunnel --no-autoupdate \
      --url "http://127.0.0.1:$GW_PORT" --metrics 127.0.0.1:39285 \
      </dev/null >"$CF_LOG" 2>&1 & disown 2>/dev/null || true
    for i in $(seq 1 20); do
      url=$(grep -oE 'https://[a-z0-9-]+\.trycloudflare\.com' "$CF_LOG" 2>/dev/null | head -1)
      [ -n "$url" ] && break
      sleep 2
    done
  fi
  echo "$url"
}

# ---------- 6. 主 VM 判定：只跟主站当前实际服务的那台机走 ----------
primary() {
  local my cur
  my=$(grep -oE 'https://[a-z0-9-]+\.trycloudflare\.com' /tmp/cf_site.log 2>/dev/null | head -1 || true)
  [ -z "$my" ] && { echo 0; return; }
  # 三源并发读主站状态，取 version 最大的那份；任何一个源里的 site 命中本机隧道就算主。
  # 之前只读 raw.githubusercontent，被边缘策略挡住时会连判 7 分钟「预热机」，
  # 导致 OpenClaw 状态迟迟不切到新 VM。
  cur=$(GH_TOKEN="${GH_TOKEN:-}" REPO="$REPO" python3 - <<'PY' 2>/dev/null || true
import os, json, time, urllib.request
repo = os.environ.get('REPO', 'rainbowcrr-sys/github-console')
tok = os.environ.get('GH_TOKEN', '')
v = int(time.time())
urls = [
 'https://api.github.com/repos/%s/contents/state/services.json?ref=main&t=%d' % (repo, v),
 'https://raw.githubusercontent.com/%s/main/state/services.json?v=%d' % (repo, v),
 'https://raw.githubusercontent.com/%s-status/main/services.json?v=%d' % (repo, v),
]
sites = []
for u in urls:
    try:
        h = {'User-Agent': 'oc-primary', 'Cache-Control': 'no-cache'}
        if 'api.github.com' in u and tok:
            h['Authorization'] = 'Bearer ' + tok
            h['Accept'] = 'application/vnd.github.raw'
        with urllib.request.urlopen(urllib.request.Request(u, headers=h), timeout=12) as f:
            raw = f.read()
        d = json.loads(raw)
        if 'content' in d and isinstance(d.get('content'), str):
            import base64
            d = json.loads(base64.b64decode(d['content']))
        if isinstance(d.get('site'), str) and d['site']:
            sites.append((int(d.get('version') or 0), d['site']))
    except Exception:
        pass
sites.sort(reverse=True)
print(' '.join(s for _, s in sites[:3]))
PY
)
  if [ -n "$cur" ] && printf '%s' "$cur" | grep -qF "$my"; then echo 1; return; fi

  # 兜底：OpenClaw 自身状态超过 6 分钟没更新，说明主已死、隧道失效，
  # 或所有活 VM 都误判成「预热机」互相谦让 —— 本机网关健康就接管。
  # 不修这条，整条链会卡死在「谁都不写状态」→ 边缘一律 503。
  stale=$(python3 - <<'PY' 2>/dev/null || true
import json, time, datetime, urllib.request
u = 'https://raw.githubusercontent.com/rainbowcrr-sys/github-console/main/state/openclaw_services.json?v=%d' % int(time.time())
try:
    with urllib.request.urlopen(urllib.request.Request(
        u, headers={'User-Agent': 'oc-stale', 'Cache-Control': 'no-cache'}), timeout=8) as f:
        d = json.loads(f.read())
    ts = datetime.datetime.strptime(d.get('updated_at', ''), '%Y-%m-%dT%H:%M:%SZ')
    ts = ts.replace(tzinfo=datetime.timezone.utc)
    age = (datetime.datetime.now(datetime.timezone.utc) - ts).total_seconds()
    print('1' if age > 360 else '0')
except Exception:
    print('0')
PY
)
  if [ "$stale" = "1" ] &&
     [ "$(http_code "http://127.0.0.1:$GW_PORT/readyz")" = "200" ]; then
    log "检测到状态陈旧（主已失效），本机接管写状态"
    echo 1; return
  fi

  # 三源全不可达：本机曾经是主就继续接管，避免因为读不到状态而把域名晾着
  if [ -z "$cur" ] && [ -f /tmp/oc_was_primary ]; then echo 1; return; fi
  echo 0
}

# Ollama 安装脚本可能把权重放到系统目录；统一归到 Actions 缓存覆盖的目录，
# 这样换 VM 命中缓存就秒起，没命中才需要重新 pull。
normalize_models_dir() {
  local src
  for src in /usr/share/ollama/.ollama/models /root/.ollama/models /var/lib/ollama/models; do
    [ -d "$src/blobs" ] || continue
    [ "$src" = "$MODELS_DIR" ] && continue
    if [ ! -d "$MODELS_DIR/blobs" ]; then
      sudo -n mkdir -p "$MODELS_DIR" 2>/dev/null || true
      sudo -n cp -al "$src"/. "$MODELS_DIR"/ 2>/dev/null || \
        sudo -n cp -a "$src"/. "$MODELS_DIR"/ 2>/dev/null || true
      sudo -n chown -R "$USER_NAME":"$(id -gn)" "$MODELS_DIR" 2>/dev/null || true
      log "模型权重已归集到 $MODELS_DIR"
    fi
  done
}

write_state() {
  local status="$1" url="$2" model_ok="$3"
  python3 - "$status" "$url" "$RUN_ID" "$OC_MODEL" "$OC_NUM_CTX" "$model_ok" > /tmp/oc_services.json <<'PY'
import json, sys, time
status, url, run, model, ctx, model_ok = sys.argv[1:7]
print(json.dumps({
  "status": status,
  "url": url,
  "vm_id": run,
  "model": model,
  "context_tokens": int(ctx),
  "model_ready": model_ok == "1",
  "version": int(time.time() * 1000),
  "updated_at": time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()),
  "note": "固定域名不变；换 VM 由守护自动重新拉起网关与隧道",
}, ensure_ascii=False, indent=2))
PY
  persist /tmp/oc_services.json state/openclaw_services.json
}

# ---------- 6.5 元宝频道归属：同一个 bot token 只允许一台 VM 连 WS ----------
# 预热机也起网关，若它也连元宝 WS，服务端会以 4014 instanceid conflict 把主踢掉。
# 按 primary() 结果开关 channels.yuanbao.enabled，变化时重启网关让 WS 重连。
LAST_CH_OWNER=''
sync_channel_owner() {
  local want="$1" cur
  [ -f "$STATE_DIR/openclaw.json" ] || return 0
  cur=$(python3 - "$STATE_DIR/openclaw.json" <<'PY' 2>/dev/null || true
import json, sys
d = json.load(open(sys.argv[1]))
print('1' if ((d.get('channels') or {}).get('yuanbao') or {}).get('enabled') else '0')
PY
)
  if [ "$cur" = "$want" ]; then return 0; fi
  python3 - "$STATE_DIR/openclaw.json" "$want" <<'PY' 2>/dev/null || true
import json, sys
p, want = sys.argv[1], sys.argv[2] == '1'
d = json.load(open(p))
ch = d.setdefault('channels', {}).setdefault('yuanbao', {})
ch['enabled'] = want
json.dump(d, open(p, 'w'), ensure_ascii=False, indent=2)
PY
  log "元宝频道归属切换：enabled=$want（只改配置，不杀网关，避免掐断在跑的对话）"
}

# ---------- 主循环 ----------
ROUND=0
LAST_STATE=''
while true; do
  ROUND=$((ROUND + 1))
  install_ollama
  normalize_models_dir
  ensure_ollama
  ensure_ollama_proxy
  heal_ollama_stall
  MODEL_OK=0
  if ensure_model; then MODEL_OK=1; fi
  install_openclaw
  build_legacy_assets
  write_config
  ensure_gateway
  GW_OK=0
  c=$(http_code "http://127.0.0.1:$GW_PORT/readyz")
  [ "$c" = "200" ] && GW_OK=1
  if [ "$GW_OK" != "1" ]; then
    c=$(http_code "http://127.0.0.1:$GW_PORT/")
    [ "$c" = "200" ] || [ "$c" = "401" ] && GW_OK=1
  fi
  # 首次启动慢：ensure_gateway 的 sleep 6 / ollama pull 可能还没完成，
  # 别让保守判定把状态写成 switching（换 VM 后会白等几分钟 503）。
  if [ "$GW_OK" != "1" ]; then
    c=$(http_code "http://127.0.0.1:$GW_PORT/readyz")
    [ "$c" = "200" ] && GW_OK=1
  fi
  if [ "$MODEL_OK" != "1" ] && curl -fsS --max-time 5 \
       http://127.0.0.1:11434/api/tags 2>/dev/null | grep -q "$OC_MODEL"; then
    MODEL_OK=1
  fi
  URL=$(ensure_tunnel)

  P=$(primary)
  # 只有当前主 VM 连元宝 WS；身份变化时同步一次并重启网关。
  # 注意：primary() 只管 WS 归属，不再决定「要不要写状态」。
  # 每轮都按主 VM 身份强制同步一次：换 VM 时保险箱解回的 config 可能把
  # channels.yuanbao.enabled 带回 true，预热机也连 WS 会触发 4014
  # instanceid conflict，把主 VM 的 bot 踢下线。只在变化时同步不够。
  sync_channel_owner "$P"
  LAST_CH_OWNER="$P"

  # 换 VM 自动接管：状态陈旧 / 非 ready / 里面的隧道已死，就由本机直接写
  # 健康状态。以前只认 primary()=1，三源读不到或全员互判「预热机」时谁都
  # 不写，边缘只能 503 —— 这正是「换 VM 后进程没自动拉起」的真根因。
  NEED_TAKE=$(python3 - <<'PY' 2>/dev/null || echo 1
import json, base64, time, datetime, urllib.request, os
repo = os.environ.get('GITHUB_REPOSITORY', 'rainbowcrr-sys/github-console')
tok = os.environ.get('GH_TOKEN', '')
v = int(time.time())
urls = [
 'https://api.github.com/repos/%s/contents/state/openclaw_services.json?ref=main&t=%d' % (repo, v),
 'https://raw.githubusercontent.com/%s/main/state/openclaw_services.json?v=%d' % (repo, v),
 'https://raw.githubusercontent.com/%s-status/main/openclaw_services.json?v=%d' % (repo, v),
]
d = None
for u in urls:
    try:
        h = {'User-Agent': 'oc-take', 'Cache-Control': 'no-cache'}
        if 'api.github.com' in u and tok:
            h['Authorization'] = 'Bearer ' + tok
            h['Accept'] = 'application/vnd.github.raw'
        x = json.loads(urllib.request.urlopen(urllib.request.Request(u, headers=h), timeout=8).read())
        if isinstance(x, dict) and isinstance(x.get('content'), str):
            x = json.loads(base64.b64decode(x['content']))
        if isinstance(x, dict) and 'status' in x:
            d = x; break
    except Exception:
        pass
if not d:
    print('1'); raise SystemExit
age = 999999
try:
    ts = datetime.datetime.strptime(d.get('updated_at', ''), '%Y-%m-%dT%H:%M:%SZ').replace(tzinfo=datetime.timezone.utc)
    age = (datetime.datetime.now(datetime.timezone.utc) - ts).total_seconds()
except Exception:
    pass
ok = False
if d.get('url'):
    try:
        ok = urllib.request.urlopen(d['url'].rstrip('/') + '/readyz', timeout=6).status == 200
    except Exception:
        ok = False
print('1' if (d.get('status') != 'ready' or not ok or age > 360) else '0')
PY
)

  if [ "$P" = "1" ] || [ "$NEED_TAKE" = "1" ]; then
    : > /tmp/oc_was_primary
    if [ -n "$URL" ] && [ "$GW_OK" = "1" ] && [ "$MODEL_OK" = "1" ]; then
      ST=ready
    else
      ST=switching
    fi
    SIG="$ST|$URL|$MODEL_OK|$GW_OK|$NEED_TAKE"
    if [ "$SIG" != "$LAST_STATE" ] || [ $((ROUND % 10)) -eq 0 ] || [ "$NEED_TAKE" = "1" ]; then
      write_state "$ST" "$URL" "$MODEL_OK"
      log "写状态 status=$ST url=${URL:-空} model=$MODEL_OK gw=$GW_OK take=$NEED_TAKE"
      LAST_STATE="$SIG"
    fi
  else
    log "状态健康由其它 VM 服务，本机待命（不抢写）"
  fi

  if [ $((ROUND % 10)) -eq 1 ]; then
    persist "$BOOT_LOG" state/openclaw_boot.log
    [ -s "$GW_LOG" ] && persist "$GW_LOG" state/openclaw_gateway.log
    [ -s "$PULL_LOG" ] && persist "$PULL_LOG" state/openclaw_pull.log
  fi
  sleep 30
done
