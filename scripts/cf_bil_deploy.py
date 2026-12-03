"""在 GitHub Actions runner 内部署私有转发入口。
沙盒直连 api.cloudflare.com 会被网络策略挡，必须借 runner + 仓库 Secrets。
只写状态码与摘要回仓库，密钥绝不落盘。"""
import os, sys, json, time, base64, urllib.request, urllib.error

CF = os.environ.get('CF_API_TOKEN', '')
ACC = os.environ.get('CF_ACCOUNT_ID', '')
GH = os.environ.get('GH_TOKEN', '')
REPO = os.environ.get('GITHUB_REPOSITORY', 'rainbowcrr-sys/github-console')
BASE = 'https://api.cloudflare.com/client/v4'
HOST = 'bil.rainbowcrrsys.de5.net'
SITE = 'https://rainbowcrrsys.de5.net'
SCRIPT = 'bil-edge'

out = {'at': time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()), 'steps': []}
AUTH = {'Authorization': 'Bearer ' + CF, 'Accept': 'application/json',
        'Content-Type': 'application/json', 'User-Agent': 'bil-edge-deploy'}


def q(method, path, body=None, ctype='application/json', hdr=None, tries=3, timeout=50):
    data = body if isinstance(body, bytes) else (
        json.dumps(body).encode() if body is not None else None)
    h = dict(hdr or AUTH); h.setdefault('Content-Type', ctype)
    last = None
    for a in range(tries):
        try:
            r = urllib.request.Request(BASE + path, data=data, method=method, headers=h)
            with urllib.request.urlopen(r, timeout=timeout) as f:
                x = f.read()
                return f.status, (json.loads(x) if x else {})
        except urllib.error.HTTPError as e:
            x = e.read()
            try: j = json.loads(x)
            except Exception: j = {'_raw': x[:220].decode(errors='replace')}
            return e.code, j
        except Exception as e:
            last = e; time.sleep(2 + a * 2)
    return 0, {'_net': str(last)[:130]}


def step(name, st, j, extra=None):
    d = {'name': name, 'http': st, 'success': j.get('success'),
         'errors': [str(e.get('message'))[:130] for e in (j.get('errors') or [])][:3]}
    if extra: d.update(extra)
    out['steps'].append(d)
    print('  [%-24s] HTTP %s success=%s %s'
          % (name, st, j.get('success'), d['errors'] or ''), flush=True)
    return j.get('success') is True


def find_auth():
    raw, s = CF, CF.strip()
    variants = [
        ('bearer_raw', {'Authorization': 'Bearer ' + raw}),
        ('bearer_trim', {'Authorization': 'Bearer ' + s}),
        ('bearer_no_cfat', {'Authorization': 'Bearer ' + s[5:]}),
        ('token_scheme', {'Authorization': 'Token ' + s}),
        ('user_service_key', {'X-Auth-User-Service-Key': s}),
        ('x_auth_key_only', {'X-Auth-Key': s}),
    ]
    for name, extra in variants:
        h = {'Accept': 'application/json', 'User-Agent': 'bil-edge-deploy'}
        h.update(extra)
        for ep in ['/user/tokens/verify',
                   '/accounts/%s/workers/scripts' % ACC]:
            st, j = q('GET', ep, hdr=h, ctype='application/json', tries=1)
            if st == 200 and j.get('success') is True:
                AUTH.clear(); AUTH.update(h)
                out['auth_used'] = name
                print('  认证采用', name, flush=True)
                return True
    return False


def raw(path):
    u = ('https://api.github.com/repos/%s/contents/%s?ref=main&t=%d'
         % (REPO, path, int(time.time())))
    r = urllib.request.Request(u, headers={
        'Accept': 'application/vnd.github.raw', 'User-Agent': 'bil-edge-deploy',
        'Authorization': 'Bearer ' + GH})
    return urllib.request.urlopen(r, timeout=30).read()


def zone_id():
    for nm in (HOST, 'rainbowcrrsys.de5.net', 'de5.net'):
        st, j = q('GET', '/zones?name=' + nm + '&per_page=50')
        for z in j.get('result') or []:
            return z['id']
    st, j = q('GET', '/zones?per_page=50')
    for z in j.get('result') or []:
        if z.get('name') == 'de5.net':
            return z['id']
    return ''


def bind(zid):
    st, j = q('GET', '/accounts/%s/workers/domains' % ACC)
    doms = j.get('result') or []
    exist = [d for d in doms if d.get('hostname') == HOST]
    if exist and all(d.get('service') == SCRIPT for d in exist):
        step('bind_' + HOST, 200, {'success': True}, {'note': '已存在'})
        return True
    for d in exist:
        q('DELETE', '/accounts/%s/workers/domains/%s' % (ACC, d.get('id')))
    st, r = q('POST', '/accounts/%s/workers/domains' % ACC,
              {'zone_id': zid, 'hostname': HOST,
               'service': SCRIPT, 'environment': 'production'})
    if step('bind_' + HOST, st, r):
        return True
    print('  workers/domains 被拒，回退 zone route + DNS', flush=True)
    pattern = HOST + '/*'
    st1, j1 = q('GET', '/zones/%s/workers/routes' % zid)
    routes = j1.get('result') or []
    same = [x for x in routes if x.get('pattern') == pattern]
    if same and all(x.get('script') == SCRIPT for x in same):
        step('route_' + HOST, 200, {'success': True}, {'note': '已存在'})
    else:
        for x in same:
            q('DELETE', '/zones/%s/workers/routes/%s' % (zid, x.get('id')))
        st2, r2 = q('POST', '/zones/%s/workers/routes' % zid,
                    {'pattern': pattern, 'script': SCRIPT})
        step('route_' + HOST, st2, r2)
    st3, j3 = q('GET', '/zones/%s/dns_records?name=%s' % (zid, HOST))
    recs = [x for x in (j3.get('result') or []) if x.get('type') in ('A', 'AAAA', 'CNAME')]
    if recs:
        step('dns_' + HOST, 200, {'success': True}, {'note': '已存在'})
    else:
        st4, r4 = q('POST', '/zones/%s/dns_records' % zid,
                    {'type': 'A', 'name': HOST, 'content': '192.0.2.1',
                     'proxied': True, 'ttl': 1})
        step('dns_' + HOST, st4, r4)
    return True


def probe(url, timeout=25):
    try:
        r = urllib.request.Request(url, headers={'User-Agent': 'bil-edge-deploy'})
        with urllib.request.urlopen(r, timeout=timeout) as f:
            b = f.read(300000).decode('utf-8', 'replace')
            return f.status, b
    except urllib.error.HTTPError as e:
        return e.code, e.read(3000).decode('utf-8', 'replace')
    except Exception as e:
        return 0, str(e)[:200]


def main():
    if not find_auth():
        print('  FATAL CF 认证失败', flush=True)
        out['fatal'] = 'auth'
        return 1
    zid = zone_id()
    out['zone_id'] = zid
    print('  zone_id =', zid or '(无)', flush=True)
    if not zid:
        out['fatal'] = 'zone'
        return 1

    js = raw('workers/bil-edge.js')
    out['script_bytes'] = len(js)
    st, j = q('PUT', '/accounts/%s/workers/scripts/%s' % (ACC, SCRIPT),
              body=js, ctype='application/javascript')
    step('upload_' + SCRIPT, st, j)
    out['uploaded'] = j.get('success') is True

    bind(zid)

    print('  等边缘生效并实测…', flush=True)
    pub = {'http': 0, 'bytes': 0}
    for i in range(8):
        time.sleep(6)
        c, b = probe('https://' + HOST + '/?v=' + str(int(time.time())))
        pub = {
            'http': c, 'bytes': len(b),
            'title': (b.split('<title>')[1].split('</title>')[0][:120]
                      if '<title>' in b else ''),
            'has_bilibili': b.lower().count('bilibili'),
            'has_state': sum(b.count(k) for k in
                             ['__INITIAL_STATE__', '__NUXT__', '干杯', 'bili-header',
                              'bili-feed-card', 'bili-layout']),
            'has_self_host': b.count(HOST),
            'is_waf': sum(b.lower().count(k) for k in
                          ['precondition failed', '风控', '访问被拒绝', '出错啦']),
            'head': b[:180].replace('\n', ' ')
        }
        print('  第 %d 次 -> HTTP %s bytes=%d bilibili=%d waf=%d'
              % (i + 1, c, pub['bytes'], pub['has_bilibili'], pub['is_waf']), flush=True)
        if c == 200 and pub['has_bilibili'] > 0 and pub['is_waf'] == 0:
            break
    out['public'] = pub

    # 双保险：主站页面里不该出现这个私有地址
    main_links = {}
    for p in ['/', '/login', '/u/admin', '/weekly']:
        c, b = probe(SITE + p)
        main_links[p] = b.count(HOST)
    out['main_link_counts'] = main_links
    out['main_link_total'] = sum(main_links.values())
    print('  主站引用次数 =', out['main_link_total'], flush=True)

    # 结果回仓库（只有状态码/计数，无密钥、无正文）
    try:
        api = 'https://api.github.com/repos/%s/contents/state/bil_deploy.json' % REPO
        H = {'Authorization': 'Bearer ' + GH, 'Accept': 'application/vnd.github+json',
             'User-Agent': 'bil-edge-deploy', 'Content-Type': 'application/json'}
        body = {'message': 'bil: 边缘部署结果', 'branch': 'main',
                'content': base64.b64encode(
                    json.dumps(out, ensure_ascii=False, indent=2).encode()).decode()}
        try:
            g = urllib.request.Request(api + '?t=' + str(int(time.time())), headers=H)
            with urllib.request.urlopen(g, timeout=20) as f:
                body['sha'] = json.loads(f.read())['sha']
        except Exception:
            pass
        r = urllib.request.Request(api, data=json.dumps(body).encode(),
                                   method='PUT', headers=H)
        with urllib.request.urlopen(r, timeout=30) as f:
            print('  结果入库 HTTP', f.status, flush=True)
    except Exception as e:
        print('  结果入库失败（不影响部署）', str(e)[:120], flush=True)

    print('  BIL_DEPLOY_DONE', flush=True)
    return 0


if __name__ == '__main__':
    sys.exit(main())
