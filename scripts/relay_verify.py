#!/usr/bin/env python3
"""换 VM 接力自检：新机器起来后自动核对「数据还在 + 服务都起 + 入口能用」。

由 state/restore.sh 后台拉起，先等服务拉齐，再把结果写回仓库：
  state/relay_verify.json  机器可读的 PASS/FAIL 清单
  state/relay_verify.log   纯文本报告

env: GH_TOKEN / GITHUB_REPOSITORY / GITHUB_RUN_ID / BRANCH
"""
import os, json, time, base64, subprocess, urllib.request, urllib.error

REPO = os.environ.get('GITHUB_REPOSITORY', 'rainbowcrr-sys/github-console')
TOKEN = os.environ.get('GH_TOKEN', '')
BRANCH = os.environ.get('BRANCH', 'main')
RUN = os.environ.get('GITHUB_RUN_ID', 'local')
API = 'https://api.github.com/repos/' + REPO
H = {'Authorization': 'Bearer ' + TOKEN,
     'Accept': 'application/vnd.github+json',
     'X-GitHub-Api-Version': '2022-11-28',
     'User-Agent': 'github-console-relay-verify',
     'Content-Type': 'application/json'}

SITE = 'https://rainbowcrrsys.de5.net'
OC = 'https://openclaw.rainbowcrrsys.de5.net'
STATE = '/var/lib/openclaw/state'
MODEL = os.environ.get('OC_MODEL', 'qwen3:8b')

results = []


def add(name, ok, detail=''):
    results.append({'name': name, 'ok': bool(ok), 'detail': str(detail)[:220]})
    print(('  PASS ' if ok else '  FAIL ') + name + ('  ' + str(detail)[:150] if detail else ''), flush=True)


def sh(cmd, timeout=60):
    try:
        r = subprocess.run(['bash', '-c', cmd], capture_output=True, text=True, timeout=timeout)
        return r.returncode, (r.stdout + r.stderr).strip()
    except Exception as e:
        return -1, str(e)[:200]


def http(url, timeout=20, auth=None):
    h = {'User-Agent': 'relay-verify', 'Cache-Control': 'no-cache'}
    if auth: h['Authorization'] = auth
    try:
        with urllib.request.urlopen(urllib.request.Request(url, headers=h), timeout=timeout) as f:
            return f.status, f.read(200).decode('utf-8', 'replace')
    except urllib.error.HTTPError as e:
        return e.code, e.read(200).decode('utf-8', 'replace')
    except Exception as e:
        return 0, str(e)[:120]


def push(path, text, msg):
    if not TOKEN: return False
    body = {'message': msg, 'branch': BRANCH,
            'content': base64.b64encode(text.encode('utf-8', 'replace')).decode()}
    try:
        with urllib.request.urlopen(urllib.request.Request(
                API + '/contents/' + path + '?t=' + str(time.time()), headers=H), timeout=25) as f:
            body['sha'] = json.loads(f.read())['sha']
    except Exception:
        pass
    for a in range(4):
        try:
            with urllib.request.urlopen(urllib.request.Request(
                    API + '/contents/' + path, data=json.dumps(body).encode(),
                    method='PUT', headers=H), timeout=40) as f:
                return f.status in (200, 201)
        except urllib.error.HTTPError as e:
            if e.code == 409:
                try:
                    with urllib.request.urlopen(urllib.request.Request(
                            API + '/contents/' + path + '?t=' + str(time.time()), headers=H), timeout=25) as f:
                        body['sha'] = json.loads(f.read())['sha']
                except Exception: pass
                time.sleep(1.5 + a); continue
            return False
        except Exception:
            time.sleep(1.5 + a)
    return False


def main():
    print('=== 接力自检 开始 %s run=%s ===' % (
        time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()), RUN), flush=True)
    # 等 nginx / php / 隧道 / Ollama / Gateway / 守护 全部拉齐
    time.sleep(110)

    # ---------- 1. 网站数据 ----------
    rc, out = sh('sudo -n -u www-data php -r '
                 '\'require "/var/www/html/community/lib.php"; '
                 'echo json_encode(["u"=>count(d_read($USERS_F)),'
                 '"a"=>count(d_read($ARTICLES_F)),'
                 '"t"=>count(d_read($THREADS_F)),'
                 '"s"=>count(d_read($SESSIONS_F))]);\' 2>/dev/null')
    try:
        d = json.loads(out.splitlines()[-1])
        add('网站.用户表', d['u'] >= 1, 'users=%d' % d['u'])
        add('网站.文章表', d['a'] >= 0, 'articles=%d' % d['a'])
        add('网站.讨论表', d['t'] >= 0, 'threads=%d' % d['t'])
        add('网站.会话表', d['s'] >= 0, 'sessions=%d' % d['s'])
    except Exception as e:
        add('网站.数据表', False, out[-160:] or str(e))

    rc, out = sh('for f in /var/www/html/index.php /var/www/html/community/lib.php '
                 '/var/www/html/docs/index.html /var/www/html/guide/index.html '
                 '/var/www/html/assets/app.css; do [ -s "$f" ] || echo "MISSING $f"; done')
    add('网站.站点文件', 'MISSING' not in out, out or '全部存在')

    # ---------- 2. OpenClaw 数据 ----------
    rc, n = sh('find %s -type f 2>/dev/null | wc -l' % STATE)
    try: cnt = int(n.splitlines()[-1])
    except Exception: cnt = 0
    add('OpenClaw.状态目录', cnt >= 5, '%d 个文件' % cnt)

    try:
        cfg = json.load(open(STATE + '/openclaw.json', encoding='utf-8'))
        g = cfg.get('gateway', {})
        add('OpenClaw.配置', g.get('mode') == 'local' and
            g.get('auth', {}).get('mode') == 'password' and
            bool(g.get('auth', {}).get('password')),
            'mode=%s auth=%s model=%s' % (g.get('mode'), g.get('auth', {}).get('mode'),
                                          cfg.get('agents', {}).get('defaults', {}).get('model', {})))
    except Exception as e:
        add('OpenClaw.配置', False, str(e)[:160])

    rc, mem = sh('tail -n 3 %s/workspace/MEMORY.md 2>/dev/null' % STATE)
    add('OpenClaw.长期记忆', '换机验证' in mem, mem[-140:] or 'MEMORY.md 不存在')

    rc, sess = sh('find %s -name "*.sqlite" -o -name "*.jsonl" 2>/dev/null | wc -l' % STATE)
    add('OpenClaw.会话记录', int(sess.splitlines()[-1] or 0) >= 1, sess.strip())

    # ---------- 3. 所有服务 ----------
    for name, pat in [('nginx', 'nginx: master'), ('php-fpm', 'php-fpm'),
                      ('ollama', 'ollama serve'), ('OpenClaw 网关', 'openclaw gateway'),
                      ('cloudflared 隧道', 'cloudflared tunnel'),
                      ('OpenClaw 守护', 'openclaw_boot'),
                      ('PTY 终端服务', 'pty_bridge')]:
        # 过滤掉 pgrep / bash -c 自身，避免把自己的命令行当成目标进程
        rc, out = sh("pgrep -af '%s' 2>/dev/null | grep -vE 'pgrep|bash -c|relay_verify' | head -1" % pat)
        add('服务.' + name, bool(out.strip()), out.strip()[:110] or '未运行')

    def port_code(port, path='/'):
        rc, out = sh("curl -sS -o /dev/null -w '%%{http_code}' --max-time 8 "
                     "'http://127.0.0.1:%d%s' 2>/dev/null" % (port, path))
        try: return int(out.splitlines()[-1].strip())
        except Exception: return 0

    for port, label in [(80, '网站'), (11434, 'Ollama'), (18789, 'OpenClaw 网关')]:
        c = port_code(port)
        add('端口.' + label, c in (200, 302, 401, 404), 'HTTP %s' % c)
    c = port_code(8088, '/io/ping')
    add('端口.PTY 终端', c == 200, 'HTTP %s' % c)

    rc, out = sh('export OLLAMA_MODELS=/home/runner/ollama-models; ollama list 2>/dev/null')
    add('大模型.已加载', MODEL in out, out.strip()[-140:] or '无输出')

    # ---------- 4. 入口（从 VM 出口实测，绕开本地回环的自欺） ----------
    for p in ['/guide/', '/articles', '/login']:
        c, _ = http(SITE + p, timeout=22)
        add('入口.网站 ' + p, c == 200, 'HTTP %s' % c)

    # 私有链接闸门：无 Cookie 404 → /k?=口令 种 Cookie → 带 Cookie 落到官方界面
    import re as _re
    c0, _ = http(OC + '/?v=' + str(int(time.time())), timeout=22)
    add('入口.OpenClaw 无 Cookie 应隐藏', c0 == 404, 'HTTP %s' % c0)
    try:
        pw = json.load(open(STATE + '/openclaw.json', encoding='utf-8'))['gateway']['auth']['password']
    except Exception:
        pw = ''
    rc, hdr = sh("curl -sS -o /tmp/oc_k.body -D - --max-time 22 "
                 "'%s/k?=%s' 2>/dev/null | head -25" % (OC, pw))
    is200 = (' 200 ' in hdr)
    kb = sh("cat /tmp/oc_k.body 2>/dev/null | head -c 400")[1]
    m = _re.search(r'Set-Cookie:\s*(oc_gate=[a-f0-9]{64})', hdr, _re.I)
    add('入口.OpenClaw 私有链接直出兼容界面',
        is200 and bool(m) and ('兼容模式' in kb),
        (m.group(1)[:22] + '…') if m else hdr[-90:].replace('\n', ' '))
    if m:
        rc, code = sh("curl -sS -o /dev/null -w '%%{http_code}' --max-time 28 "
                      "-H 'Cookie: %s' '%s/?v=%d' 2>/dev/null"
                      % (m.group(1), OC, int(time.time())))
        try: c1 = int(code.splitlines()[-1].strip())
        except Exception: c1 = 0
        add('入口.OpenClaw 根域兼容界面可用', c1 == 200, 'HTTP %s' % c1)
    else:
        add('入口.OpenClaw 带 Cookie 可用', False, '没拿到 Cookie')

    # ---------- 5. 汇总 ----------
    passed = sum(1 for x in results if x['ok'])
    total = len(results)
    report = {
        'at': time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()),
        'vm_id': RUN, 'pass': passed, 'total': total,
        'ok': passed == total, 'checks': results,
        'note': '每次换 VM 自动跑；数据来自加密保险箱，服务由 restore.sh + 守护拉起',
    }
    lines = ['=== 接力自检报告 %s run=%s ===' % (report['at'], RUN),
             '结果：%d/%d %s' % (passed, total, 'ALL PASS' if report['ok'] else '有失败项'), '']
    for x in results:
        lines.append(('  OK   ' if x['ok'] else '  FAIL ') + x['name'] +
                     ('  ' + x['detail'] if x['detail'] else ''))
    lines += ['', '=== RELAY_VERIFY_DONE ===']
    text = '\n'.join(lines) + '\n'
    print(text, flush=True)
    push('state/relay_verify.json', json.dumps(report, ensure_ascii=False, indent=2),
         'relay: 自检结果')
    push('state/relay_verify.log', text, 'relay: 自检报告')
    print('报告已写回仓库', flush=True)
    return 0 if report['ok'] else 1


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except SystemExit:
        raise
    except Exception as e:
        print('FATAL', str(e)[:300], flush=True)
        raise SystemExit(1)
