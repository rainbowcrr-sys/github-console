"""在 GitHub Actions runner 里部署每周推荐 Worker（KV + Cron + Route）。
CF_API_TOKEN / CF_ACCOUNT_ID 来自仓库 Actions Secrets，绝不写进仓库文件。
"""
import os, json, time, urllib.request, urllib.error

CF = os.environ.get('CF_API_TOKEN', '')
ACC = os.environ.get('CF_ACCOUNT_ID', '')
GH = os.environ.get('GH_TOKEN', '')
REPO = os.environ.get('GITHUB_REPOSITORY', 'rainbowcrr-sys/github-console')
BASE = 'https://api.cloudflare.com/client/v4'
HOST = 'rainbowcrrsys.de5.net'
OUT = '/tmp/weekly_deploy_result.json'

res = {'at': time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()), 'steps': []}
AUTH = {'Authorization': 'Bearer ' + CF, 'Accept': 'application/json',
        'Content-Type': 'application/json', 'User-Agent': 'weekly-deploy'}


def q(method, path, body=None, ctype='application/json', hdr=None, tries=3, timeout=50):
    data = None
    if body is not None:
        data = body if isinstance(body, bytes) else json.dumps(body).encode()
    h = dict(hdr or AUTH)
    h.setdefault('Content-Type', ctype)
    last = None
    for a in range(tries):
        try:
            r = urllib.request.Request(BASE + path, data=data, method=method, headers=h)
            with urllib.request.urlopen(r, timeout=timeout) as f:
                x = f.read()
                return f.status, (json.loads(x) if x else {})
        except urllib.error.HTTPError as e:
            x = e.read()
            try: return e.code, json.loads(x)
            except Exception: return e.code, {'_raw': x[:250].decode(errors='replace')}
        except Exception as e:
            last = e; time.sleep(2 + a * 2)
    return 0, {'_net': str(last)[:120]}


def step(name, st, j, extra=None):
    d = {'name': name, 'http': st, 'success': j.get('success'),
         'errors': [{'code': e.get('code'), 'message': str(e.get('message'))[:160]}
                    for e in (j.get('errors') or [])][:2]}
    if extra: d.update(extra)
    res['steps'].append(d)
    print('  [%-24s] HTTP %s success=%s %s'
          % (name, st, j.get('success'), d['errors'] or ''), flush=True)
    json.dump(res, open(OUT, 'w'), ensure_ascii=False, indent=2)
    return j.get('success') is True


def auth():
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
        h = {'Accept': 'application/json', 'User-Agent': 'weekly-deploy'}
        h.update(extra)
        for ep in ('/user/tokens/verify', '/accounts/%s/workers/scripts' % ACC):
            st, j = q('GET', ep, hdr=h, tries=1)
            if st == 200 and j.get('success') is True:
                AUTH.clear(); AUTH.update(h)
                res['auth_used'] = name
                print('  认证采用', name, flush=True)
                return True
    return False


def raw(path):
    u = ('https://api.github.com/repos/%s/contents/%s?ref=main&t=%d'
         % (REPO, path, int(time.time())))
    r = urllib.request.Request(u, headers={
        'Accept': 'application/vnd.github.raw', 'User-Agent': 'weekly-deploy'})
    return urllib.request.urlopen(r, timeout=30).read()


def zone():
    for nm in (HOST, 'de5.net'):
        st, j = q('GET', '/zones?name=' + nm)
        if j.get('result'):
            return j['result'][0]['id']
    st, j = q('GET', '/zones?per_page=50')
    for z in (j.get('result') or []):
        if (z.get('name') or '').endswith('de5.net'):
            return z['id']
    return None


def main():
    if not auth():
        print('  FATAL: CF 认证全变体均失败', flush=True)
        res['fatal'] = 'auth'
        json.dump(res, open(OUT, 'w'), ensure_ascii=False, indent=2)
        return 1

    zid = zone()
    res['zone'] = zid
    print('  zone =', zid, flush=True)
    if not zid:
        res['fatal'] = 'no_zone'
        json.dump(res, open(OUT, 'w'), ensure_ascii=False, indent=2)
        return 1

    # 1) KV namespace：先查后建，重跑时不产生 400
    st, kl = q('GET', '/accounts/%s/storage/kv/namespaces?per_page=50' % ACC)
    ns = None
    for x in (kl.get('result') or []):
        if x.get('title') == 'community-weekly': ns = x['id']
    if not ns:
        st, j = q('POST', '/accounts/%s/storage/kv/namespaces' % ACC,
                  {'title': 'community-weekly'})
        ns = (j.get('result') or {}).get('id') if st in (200, 201) else None
        step('kv_namespace', st, j, {'namespace_id': ns})
    else:
        step('kv_namespace', 200, {'success': True}, {'namespace_id': ns, 'reused': True})
    res['kv'] = ns
    if not ns:
        json.dump(res, open(OUT, 'w'), ensure_ascii=False, indent=2)
        return 1

    # 2) Worker 脚本
    script = raw('workers/weekly.js')
    meta = json.dumps({
        'main_module': 'weekly.js',
        'compatibility_date': '2024-09-23',
        'bindings': [{'type': 'kv_namespace', 'name': 'WEEKLY_KV',
                      'namespace_id': ns}],
    })
    bd = '----weekly' + str(int(time.time()))
    parts = [
        ('--%s\r\nContent-Disposition: form-data; name="metadata"; '
         'filename="metadata.json"\r\nContent-Type: application/json\r\n\r\n' % bd).encode(),
        meta.encode(),
        ('\r\n--%s\r\nContent-Disposition: form-data; name="weekly.js"; '
         'filename="weekly.js"\r\nContent-Type: application/javascript+module\r\n\r\n' % bd).encode(),
        script,
        ('\r\n--%s--\r\n' % bd).encode(),
    ]
    st, j = q('PUT', '/accounts/%s/workers/scripts/community-weekly' % ACC,
              body=b''.join(parts),
              ctype='multipart/form-data; boundary=' + bd, tries=2, timeout=90)
    step('worker_upload', st, j)
    wok = j.get('success') is True

    # 3) Cron：UTC 周日 16:00 = 北京时间周一 00:00。
    #    CF 对部分星期写法会报 10100，逐个回退；最终若落到「每日 16:00 UTC」，
    #    Worker 的 scheduled() 里有 getUTCDay()===0 判断，仍只在周一结算。
    cron_used = None
    cron_ok = False
    for expr in ('0 16 * * 0', '0 16 * * SUN', '0 16 * * sun',
                 '0 16 * * 7', '0 16 * * *'):
        st, j = q('PUT', '/accounts/%s/workers/scripts/community-weekly/schedules' % ACC,
                  [{'cron': expr}])
        if j.get('success') is True:
            cron_used, cron_ok = expr, True
            break
    step('cron_trigger', st, j, {'expr': cron_used})
    res['cron'] = cron_ok
    res['cron_expr'] = cron_used

    # 4) Route：精确路径优先于已有 /* 通配
    pattern = HOST + '/api/weekly.json'
    st, j = q('POST', '/zones/%s/workers/routes' % zid,
              {'pattern': pattern, 'script': 'community-weekly'})
    if st not in (200, 201):
        st2, rl = q('GET', '/zones/%s/workers/routes' % zid)
        hit = None
        for x in (rl.get('result') or []):
            if x.get('pattern') == pattern: hit = x['id']
        if hit:
            st, j = q('PUT', '/zones/%s/workers/routes/%s' % (zid, hit),
                      {'pattern': pattern, 'script': 'community-weekly'})
    step('route_bind', st, j, {'pattern': pattern})
    res['route'] = j.get('success') is True

    # 5) 立即结算一次，让 KV 里马上有榜单
    try:
        r = urllib.request.Request('https://%s/api/weekly.json?t=%d' % (HOST, int(time.time())),
                                   headers={'User-Agent': 'weekly-deploy'})
        with urllib.request.urlopen(r, timeout=20) as f:
            body = f.read()
            res['api_http'] = f.status
            res['api_body'] = body[:300].decode(errors='replace')
            print('  /api/weekly.json ->', f.status, res['api_body'][:120], flush=True)
    except urllib.error.HTTPError as e:
        res['api_http'] = e.code
        print('  /api/weekly.json ->', e.code, flush=True)
    except Exception as e:
        res['api_http'] = 0
        print('  /api/weekly.json ERR', e, flush=True)

    # 6) 结果写回仓库（只含状态码，不含任何密钥）
    try:
        api = 'https://api.github.com/repos/%s/contents/state/weekly_deploy.json' % REPO
        H = {'Authorization': 'Bearer ' + GH, 'Accept': 'application/vnd.github+json',
             'User-Agent': 'weekly-deploy', 'Content-Type': 'application/json'}
        body = {'message': 'weekly: 部署结果', 'branch': 'main',
                'content': __import__('base64').b64encode(
                    json.dumps(res, ensure_ascii=False, indent=2).encode()).decode()}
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
        print('  结果入库失败（不影响部署）', e, flush=True)

    json.dump(res, open(OUT, 'w'), ensure_ascii=False, indent=2)
    print('  WEEKLY_DEPLOY_DONE', flush=True)
    return 0 if wok else 1


if __name__ == '__main__':
    raise SystemExit(main())
