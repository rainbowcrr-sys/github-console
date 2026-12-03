"""一次性：删除 Cloudflare 侧已下线的私有子域 Worker / 域名绑定 / 路由 / DNS。
跑完由调用方删除本脚本与对应 workflow，仓库里不留任何痕迹。"""
import os, sys, json, time, base64, urllib.request, urllib.error

CF = os.environ.get('CF_API_TOKEN', '')
ACC = os.environ.get('CF_ACCOUNT_ID', '')
GH = os.environ.get('GH_TOKEN', '')
REPO = os.environ.get('GITHUB_REPOSITORY', 'rainbowcrr-sys/github-console')
BASE = 'https://api.cloudflare.com/client/v4'
HOST = 'bil.rainbowcrrsys.de5.net'
SCRIPT = 'bil-edge'
AUTH = {'Authorization': 'Bearer ' + CF, 'Accept': 'application/json',
        'Content-Type': 'application/json', 'User-Agent': 'cf-cleanup'}
out = {'at': time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()), 'steps': []}


def q(method, path, body=None, hdr=None, tries=3):
    data = json.dumps(body).encode() if body is not None else None
    h = dict(hdr or AUTH)
    last = None
    for a in range(tries):
        try:
            r = urllib.request.Request(BASE + path, data=data, method=method, headers=h)
            with urllib.request.urlopen(r, timeout=45) as f:
                x = f.read(); return f.status, (json.loads(x) if x else {})
        except urllib.error.HTTPError as e:
            try: return e.code, json.loads(e.read())
            except Exception: return e.code, {}
        except Exception as e:
            last = e; time.sleep(2 + a)
    return 0, {'_net': str(last)[:120]}


def step(n, st, j):
    d = {'name': n, 'http': st, 'success': j.get('success')}
    out['steps'].append(d); print('  [%-26s] HTTP %s' % (n, st), flush=True)
    return j.get('success') is True


def find_auth():
    raw, s = CF, CF.strip()
    variants = [
        {'Authorization': 'Bearer ' + raw}, {'Authorization': 'Bearer ' + s},
        {'Authorization': 'Bearer ' + s[5:]}, {'Authorization': 'Token ' + s},
        {'X-Auth-User-Service-Key': s}, {'X-Auth-Key': s},
    ]
    for extra in variants:
        h = {'Accept': 'application/json', 'User-Agent': 'cf-cleanup'}; h.update(extra)
        for ep in ['/user/tokens/verify', '/accounts/%s/workers/scripts' % ACC]:
            st, j = q('GET', ep, hdr=h, tries=1)
            if st == 200 and j.get('success') is True:
                AUTH.clear(); AUTH.update(h); return True
    return False


def main():
    if not find_auth():
        print('FATAL 认证失败', flush=True); return 1
    zid = ''
    for nm in (HOST, 'rainbowcrrsys.de5.net', 'de5.net'):
        st, j = q('GET', '/zones?name=' + nm + '&per_page=50')
        zs = j.get('result') or []
        if zs: zid = zs[0]['id']; break
    if not zid:
        st, j = q('GET', '/zones?per_page=50')
        for z in j.get('result') or []:
            if z.get('name') == 'de5.net': zid = z['id']; break
    out['zone_id'] = zid
    print('zone_id =', zid or '(无)', flush=True)

    # 1) workers domains（子域绑定）
    st, j = q('GET', '/accounts/%s/workers/domains' % ACC)
    for d in (j.get('result') or []):
        if d.get('hostname') == HOST:
            step('del_domain', *q('DELETE', '/accounts/%s/workers/domains/%s' % (ACC, d['id'])))

    # 2) zone routes
    if zid:
        st, j = q('GET', '/zones/%s/workers/routes' % zid)
        for x in (j.get('result') or []):
            if HOST in (x.get('pattern') or ''):
                step('del_route', *q('DELETE', '/zones/%s/workers/routes/%s' % (zid, x['id'])))
        # 3) DNS 记录
        st, j = q('GET', '/zones/%s/dns_records?name=%s' % (zid, HOST))
        for x in (j.get('result') or []):
            if x.get('name') == HOST:
                step('del_dns', *q('DELETE', '/zones/%s/dns_records/%s' % (zid, x['id'])))

    # 4) Worker 脚本本体
    st, j = q('DELETE', '/accounts/%s/workers/scripts/%s' % (ACC, SCRIPT))
    step('del_script_' + SCRIPT, st, j)

    # 5) 复查
    st, j = q('GET', '/accounts/%s/workers/domains' % ACC)
    out['remaining_domains'] = [d.get('hostname') for d in (j.get('result') or [])
                                if HOST in (d.get('hostname') or '')]
    st, j = q('GET', '/accounts/%s/workers/scripts' % ACC)
    names = [x.get('id') for x in (j.get('result') or [])]
    out['remaining_scripts'] = [n for n in names if SCRIPT in (n or '')]
    out['workers_now'] = names
    print('剩余绑定 =', out['remaining_domains'], '剩余脚本 =', out['remaining_scripts'], flush=True)

    # 结果回仓库
    try:
        api = 'https://api.github.com/repos/%s/contents/state/bil_remove.json' % REPO
        HH = {'Authorization': 'Bearer ' + GH, 'Accept': 'application/vnd.github+json',
              'User-Agent': 'cf-cleanup', 'Content-Type': 'application/json'}
        b = {'message': 'bil: 边缘清理结果', 'branch': 'main',
             'content': base64.b64encode(json.dumps(out, ensure_ascii=False, indent=2).encode()).decode()}
        try:
            g = urllib.request.Request(api + '?t=' + str(int(time.time())), headers=HH)
            with urllib.request.urlopen(g, timeout=20) as f:
                b['sha'] = json.loads(f.read())['sha']
        except Exception: pass
        r = urllib.request.Request(api, data=json.dumps(b).encode(), method='PUT', headers=HH)
        with urllib.request.urlopen(r, timeout=30) as f:
            print('结果入库 HTTP', f.status, flush=True)
    except Exception as e:
        print('结果入库失败', str(e)[:120], flush=True)
    print('BIL_REMOVE_DONE', flush=True)
    return 0


if __name__ == '__main__':
    sys.exit(main())
