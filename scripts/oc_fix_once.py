#!/usr/bin/env python3
"""一次性：给运行中的网关补 trustedProxies 并重启（不含任何口令明文）。"""
import json, os, subprocess, time, base64, urllib.request, urllib.error
P = '/var/lib/openclaw/state/openclaw.json'
OUT = '/tmp/oc_fix_once.log'
lines = []
def log(x):
    lines.append(str(x)); print(x, flush=True)
try:
    d = json.load(open(P, encoding='utf-8'))
    g = d.setdefault('gateway', {})
    g['mode'] = 'local'
    g['trustedProxies'] = ['127.0.0.1', '::1']
    g.setdefault('controlUi', {})['allowedOrigins'] = ['https://openclaw.rainbowcrrsys.de5.net']
    open(P, 'w', encoding='utf-8').write(json.dumps(d, indent=2, ensure_ascii=False))
    log('config: mode=local trustedProxies=loopback allowedOrigins=ok')
    subprocess.run(['pkill', '-f', 'openclaw gateway'], timeout=10)
    time.sleep(2)
    env = dict(os.environ)
    env.update({
        'OPENCLAW_STATE_DIR': '/var/lib/openclaw/state',
        'OPENCLAW_CONFIG_PATH': P,
        'OPENCLAW_GATEWAY_PASSWORD': g['auth']['password'],
        'PATH': '/home/runner/.openclaw-cli/bin:' + env.get('PATH', ''),
    })
    f = open('/tmp/openclaw_gateway.log', 'ab', buffering=0)
    subprocess.Popen(['setsid', '/home/runner/.openclaw-cli/bin/openclaw',
                      'gateway', '--port', '18789'],
                     env=env, stdin=subprocess.DEVNULL, stdout=f, stderr=f,
                     start_new_session=True)
    log('gateway: restarted')
    for i in range(12):
        time.sleep(5)
        try:
            with urllib.request.urlopen('http://127.0.0.1:18789/readyz', timeout=5) as r:
                log('readyz=%s at %ds' % (r.status, (i + 1) * 5))
                if r.status == 200: break
        except Exception as e:
            log('readyz wait %ds %s' % ((i + 1) * 5, str(e)[:60]))
except Exception as e:
    log('ERROR ' + str(e)[:200])
log('=== OC_FIX_ONCE_DONE ===')
open(OUT, 'w', encoding='utf-8').write('\n'.join(lines) + '\n')
try:
    tok = os.environ.get('GH_TOKEN', '')
    repo = os.environ.get('GITHUB_REPOSITORY', 'rainbowcrr-sys/github-console')
    if tok:
        api = 'https://api.github.com/repos/%s/contents/state/oc_fix_once.log' % repo
        H = {'Authorization': 'Bearer ' + tok, 'Accept': 'application/vnd.github+json',
             'User-Agent': 'oc-fix-once', 'Content-Type': 'application/json'}
        body = {'message': 'openclaw: 网关代理归属修复', 'branch': 'main',
                'content': base64.b64encode(open(OUT, 'rb').read()).decode()}
        try:
            with urllib.request.urlopen(urllib.request.Request(api + '?t=' + str(time.time()), headers=H), timeout=20) as r:
                body['sha'] = json.loads(r.read())['sha']
        except Exception: pass
        urllib.request.urlopen(urllib.request.Request(api, data=json.dumps(body).encode(), method='PUT', headers=H), timeout=30)
        print('result pushed', flush=True)
except Exception as e:
    print('push failed', str(e)[:100], flush=True)
