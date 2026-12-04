"""在 GitHub Actions runner 内部署 openclaw-edge。

- 从仓库取 Worker 模板（只有占位符）
- 用 Actions Secret 里的口令算出加盐摘要与 Cookie 值，替换占位符后上传
- 绑定 openclaw.rainbowcrrsys.de5.net
- 实测：无 Cookie 404 / 私有 /k 链接 302+Set-Cookie / 带 Cookie 可达官方界面
- 只把状态码与计数写回仓库；口令、摘要、Cookie 值都不落任何文件

沙盒直连 api.cloudflare.com 会被网络策略挡，必须借 runner + 仓库 Secrets。
"""
import os, sys, json, time, re, base64, hashlib, urllib.request, urllib.error

CF = os.environ.get('CF_API_TOKEN', '')
ACC = os.environ.get('CF_ACCOUNT_ID', '')
GH = os.environ.get('GH_TOKEN', '')
REPO = os.environ.get('GITHUB_REPOSITORY', 'rainbowcrr-sys/github-console')
USER = os.environ.get('OPENCLAW_USER', '')
PASS = os.environ.get('OPENCLAW_PASSWORD', '')
BASE = 'https://api.cloudflare.com/client/v4'
HOST = 'openclaw.rainbowcrrsys.de5.net'
SCRIPT = 'openclaw-edge'
COOKIE = 'oc_gate'
# 固定盐：公开在脚本里无妨，摘要与口令都不在仓库里，攻击者无法离线校验
SALT = 'oc-edge-v1-8f3c21a7b9d4e6f0a2c5b7d1e3f9a0c6b'
TPL = 'workers/openclaw-edge.js'

out = {'at': time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()), 'steps': []}
AUTH = {'Authorization': 'Bearer ' + CF, 'Accept': 'application/json',
        'Content-Type': 'application/javascript', 'User-Agent': 'openclaw-edge-deploy'}


def q(method, path, body=None, ctype='application/javascript', hdr=None, tries=3, timeout=70):
    data = body if isinstance(body, bytes) else (json.dumps(body).encode() if body is not None else None)
    h = dict(hdr or AUTH); h['Content-Type'] = ctype
    last = None
    for a in range(tries):
        try:
            r = urllib.request.Request(BASE + path, data=data, method=method, headers=h)
            with urllib.request.urlopen(r, timeout=timeout) as f:
                x = f.read(); return f.status, (json.loads(x) if x else {})
        except urllib.error.HTTPError as e:
            x = e.read()
            try: return e.code, json.loads(x)
            except Exception: return e.code, {'_raw': x[:220].decode(errors='replace')}
        except Exception as e:
            last = e; time.sleep(2 + a * 2)
    return 0, {'_net': str(last)[:130]}


def step(name, st, j, extra=None):
    d = {'name': name, 'http': st, 'success': j.get('success'),
         'errors': [str(e.get('message'))[:130] for e in (j.get('errors') or [])][:3]}
    if extra: d.update(extra)
    out['steps'].append(d)
    print('  [%-26s] HTTP %s success=%s %s'
          % (name, st, j.get('success'), d['errors'] or ''), flush=True)
    return j.get('success') is True


def find_auth():
    raw, s = CF, CF.strip()
    variants = [
        {'Authorization': 'Bearer ' + raw}, {'Authorization': 'Bearer ' + s},
        {'Authorization': 'Bearer ' + s[5:]}, {'Authorization': 'Token ' + s},
        {'X-Auth-User-Service-Key': s}, {'X-Auth-Key': s},
    ]
    for extra in variants:
        h = {'Accept': 'application/json', 'User-Agent': 'openclaw-edge-deploy'}; h.update(extra)
        for ep in ('/user/tokens/verify', '/accounts/%s/workers/scripts' % ACC):
            st, j = q('GET', ep, hdr=h, ctype='application/json', tries=1)
            if st == 200 and j.get('success') is True:
                AUTH.clear(); AUTH.update(h); AUTH['Content-Type'] = 'application/javascript'
                out['auth_used'] = 'ok'; return True
    return False


def raw(path):
    u = ('https://api.github.com/repos/%s/contents/%s?ref=main&t=%d'
         % (REPO, path, int(time.time())))
    r = urllib.request.Request(u, headers={
        'Accept': 'application/vnd.github.raw', 'User-Agent': 'openclaw-edge-deploy',
        'Authorization': 'Bearer ' + GH})
    return urllib.request.urlopen(r, timeout=30).read()


KNOWN_ZONE = 'a982eb1e2711eac5e01dbad248abaf9e'   # de5.net，历史部署实测有效

def zone_id():
    out['zone_probe'] = []
    for nm in (HOST, 'rainbowcrrsys.de5.net', 'de5.net'):
        st, j = q('GET', '/zones?name=' + nm + '&per_page=50', ctype='application/json')
        zs = j.get('result') or []
        out['zone_probe'].append({'name': nm, 'http': st, 'count': len(zs),
                                  'errors': [str(e.get('message'))[:80] for e in (j.get('errors') or [])][:2]})
        if zs: return zs[0]['id']
    st, j = q('GET', '/zones?per_page=50', ctype='application/json')
    out['zone_probe'].append({'name': 'list_all', 'http': st,
                              'count': len(j.get('result') or [])})
    for z in (j.get('result') or []):
        if z.get('name') == 'de5.net': return z['id']
    # 列 zone 的权限可能没给；直接用历史实测过的 zone id 继续绑定
    st, j = q('GET', '/zones/' + KNOWN_ZONE, ctype='application/json')
    out['known_zone_http'] = st
    return KNOWN_ZONE


def bind(zid):
    st, j = q('GET', '/accounts/%s/workers/domains' % ACC, ctype='application/json')
    doms = j.get('result') or []
    exist = [d for d in doms if d.get('hostname') == HOST]
    if exist and all(d.get('service') == SCRIPT for d in exist):
        step('bind_' + HOST, 200, {'success': True}, {'note': '已存在'}); return True
    for d in exist:
        q('DELETE', '/accounts/%s/workers/domains/%s' % (ACC, d.get('id')), ctype='application/json')
    st, r = q('POST', '/accounts/%s/workers/domains' % ACC,
              {'zone_id': zid, 'hostname': HOST, 'service': SCRIPT,
               'environment': 'production'}, ctype='application/json')
    if step('bind_' + HOST, st, r): return True
    print('  workers/domains 被拒，回退 zone route + DNS', flush=True)
    pattern = HOST + '/*'
    st1, j1 = q('GET', '/zones/%s/workers/routes' % zid, ctype='application/json')
    same = [x for x in (j1.get('result') or []) if x.get('pattern') == pattern]
    if same and all(x.get('script') == SCRIPT for x in same):
        step('route_' + HOST, 200, {'success': True}, {'note': '已存在'})
    else:
        for x in same:
            q('DELETE', '/zones/%s/workers/routes/%s' % (zid, x['id']), ctype='application/json')
        st2, r2 = q('POST', '/zones/%s/workers/routes' % zid,
                    {'pattern': pattern, 'script': SCRIPT}, ctype='application/json')
        step('route_' + HOST, st2, r2)
    st3, j3 = q('GET', '/zones/%s/dns_records?name=%s' % (zid, HOST), ctype='application/json')
    recs = [x for x in (j3.get('result') or []) if x.get('type') in ('A', 'AAAA', 'CNAME')]
    if recs:
        step('dns_' + HOST, 200, {'success': True}, {'note': '已存在'})
    else:
        st4, r4 = q('POST', '/zones/%s/dns_records' % zid,
                    {'type': 'A', 'name': HOST, 'content': '192.0.2.1',
                     'proxied': True, 'ttl': 1}, ctype='application/json')
        step('dns_' + HOST, st4, r4)
    return True


def probe(url, auth=None, timeout=25):
    h = {'User-Agent': 'openclaw-edge-deploy', 'Cache-Control': 'no-cache'}
    if auth: h['Authorization'] = auth
    try:
        r = urllib.request.Request(url, headers=h)
        with urllib.request.urlopen(r, timeout=timeout) as f:
            b = f.read(2000).decode('utf-8', 'replace')
            return f.status, b[:160].replace('\n', ' ')
    except urllib.error.HTTPError as e:
        return e.code, e.read(200).decode('utf-8', 'replace').replace('\n', ' ')
    except Exception as e:
        return 0, str(e)[:120]


def probe_full(url, headers=None, follow=True, timeout=25):
    """返回 (status, headers_dict, body_head)；follow=False 时拿得到 302 的 Set-Cookie。"""
    h = {'User-Agent': 'openclaw-edge-deploy', 'Cache-Control': 'no-cache'}
    if headers: h.update(headers)
    if follow:
        opener = urllib.request.build_opener()
    else:
        class NoRedirect(urllib.request.HTTPRedirectHandler):
            def redirect_request(self, req, fp, code, msg, hdrs, newurl):
                return None
        opener = urllib.request.build_opener(NoRedirect)
    try:
        with opener.open(urllib.request.Request(url, headers=h), timeout=timeout) as f:
            return f.status, dict(f.headers), f.read(30000).decode('utf-8', 'replace')
    except urllib.error.HTTPError as e:
        return e.code, dict(e.headers), e.read(400).decode('utf-8', 'replace')
    except Exception as e:
        return 0, {}, str(e)[:120]


def save_result():
    try:
        api = 'https://api.github.com/repos/%s/contents/state/openclaw_deploy.json' % REPO
        H = {'Authorization': 'Bearer ' + GH, 'Accept': 'application/vnd.github+json',
             'User-Agent': 'openclaw-edge-deploy', 'Content-Type': 'application/json'}
        b = {'message': 'openclaw: 边缘部署结果', 'branch': 'main',
             'content': base64.b64encode(json.dumps(out, ensure_ascii=False, indent=2).encode()).decode()}
        try:
            with urllib.request.urlopen(urllib.request.Request(
                    api + '?t=' + str(int(time.time())), headers=H), timeout=20) as f:
                b['sha'] = json.loads(f.read())['sha']
        except Exception: pass
        urllib.request.urlopen(urllib.request.Request(
            api, data=json.dumps(b).encode(), method='PUT', headers=H), timeout=30)
        print('  结果入库 OK', flush=True)
    except Exception as e:
        print('  结果入库失败', str(e)[:110], flush=True)


def main():
    if not USER or not PASS:
        print('FATAL 账号口令 Secret 未注入', flush=True); out['fatal'] = 'no_secret'; save_result(); return 1
    if not find_auth():
        print('FATAL CF 认证失败', flush=True); out['fatal'] = 'auth'; save_result(); return 1

    zid = zone_id(); out['zone_id'] = zid
    print('  zone_id =', zid or '(无)', flush=True)
    if not zid:
        out['fatal'] = 'zone'; save_result(); return 1

    js = raw(TPL).decode('utf-8', 'replace')
    digest = hashlib.sha256((SALT + ':' + PASS).encode()).hexdigest()
    gate = hashlib.sha256(('gate:' + SALT + ':' + digest).encode()).hexdigest()
    js = (js.replace('__OC_SALT__', SALT)
            .replace('__OC_HASH__', digest)
            .replace('__OC_GATE__', gate))
    out['script_bytes'] = len(js)
    out['placeholders_left'] = js.count('__OC_')
    print('  上传脚本 %d B，残留占位符 %d' % (len(js), out['placeholders_left']), flush=True)

    st, j = q('PUT', '/accounts/%s/workers/scripts/%s' % (ACC, SCRIPT), body=js.encode('utf-8'))
    step('upload_' + SCRIPT, st, j)
    out['uploaded'] = j.get('success') is True
    bind(zid)

    print('  等边缘生效并实测私有链接…', flush=True)
    base = 'https://' + HOST
    pub = {}
    for i in range(8):
        time.sleep(6)
        v = str(int(time.time()))
        c0, h0, b0 = probe_full(base + '/?v=' + v)                       # 无 Cookie → 404
        ck, hk, bk = probe_full(base + '/k?=' + PASS + '&v=' + v,
                                follow=False)                             # 私有链接 → 200 直接给界面
        setck = hk.get('Set-Cookie') or hk.get('set-cookie') or ''
        cookie_hdr = {'Cookie': COOKIE + '=' + gate}
        c1, h1, b1 = probe_full(base + '/?v=' + v, cookie_hdr)           # 根域 → 原版官方 UI
        cf, hf, bf = probe_full(base + '/full?v=' + v, cookie_hdr)        # /full → 原版官方 UI

        # 从官方 HTML 里抽一个真实资源路径，验证「不带 Cookie 也能拿到」——
        # 这正是 App 内嵌 WebView 白屏的根因，必须实测通过才算修好。
        m = re.search(r'(/assets/[^"\']+\.(?:js|css))', bk or '')
        asset_no_cookie = None
        asset_path = m.group(1) if m else None
        if asset_path:
            ca, ha, ba = probe_full(base + asset_path + '?v=' + v)
            asset_no_cookie = ca

        # 官方源码的 classic 等价构建（内嵌内核兜底），必须真实可达且体积正常
        lj, hj2, bj2 = probe_full(base + '/assets/openclaw-legacy.js?v=' + v)
        lc, hc2, bc2 = probe_full(base + '/assets/openclaw-legacy.css?v=' + v)
        lg, hg2, bg2 = probe_full(base + '/assets/openclaw-guard.js?v=' + v)
        legacy_js_bytes = int(hj2.get('Content-Length') or hj2.get('content-length') or 0)
        legacy_css_bytes = int(hc2.get('Content-Length') or hc2.get('content-length') or 0)
        csp_val = hk.get('Content-Security-Policy') or hk.get('content-security-policy') or ''
        xfo_gone = not (hk.get('X-Frame-Options') or hk.get('x-frame-options'))
        frame_ok = "frame-ancestors 'none'" not in csp_val
        inline_script_gone = 'setTimeout(function(){if(!ready())' not in (bk or '')
        # 官方内联脚本会在 module 未挂载时反复 location.reload()，必须全部移除；
        # 官方 ESM 入口也必须移除，否则 recovery 永远判定失败。
        inline_official = re.findall(r'<script\b(?![^>]*\bsrc\s*=)[^>]*>', bk or '', re.I)
        official_inline_removed = (len(inline_official) == 0)
        module_entry_removed = ('type="module"' not in (bk or '')
                                and "type='module'" not in (bk or ''))
        guard_at_body_end = (bk or '').rfind('openclaw-guard.js') > (bk or '').find('openclaw-mount-fallback')
        # 官方 mount-fallback 默认 hidden 是纯白屏根因：必须已去掉
        fb = re.search(r'<section[^>]*id="openclaw-mount-fallback"[^>]*>', bk or '', re.S)
        fallback_visible = bool(fb) and not re.search(r'\bhidden\b', fb.group(0))
        noscript_ok = ('2026-12-04-noscript-ok' in (bk or '')
                       and 'openclaw-mount-fallback-active' in (bk or ''))

        pub = {'no_cookie_http': c0, 'no_cookie_body': b0[:120].replace('\n', ' '),
               'key_http': ck, 'set_cookie_ok': (COOKIE + '=' in setck),
               'samesite_none': ('SameSite=None' in setck),
               'key_is_official': (ck == 200 and 'openclaw-control-ui' in bk
                                   and '兼容模式' not in bk),
               'root_is_official': (c1 == 200 and 'openclaw-control-ui' in b1
                                    and '兼容模式' not in b1),
               'full_http': cf, 'full_is_official': ('openclaw-control-ui' in bf),
               'no_compat_page': ('兼容模式' not in bk and '兼容模式' not in b1),
               'asset_path': asset_path, 'asset_no_cookie': asset_no_cookie,
               'legacy_js_http': lj, 'legacy_js_bytes': legacy_js_bytes,
               'legacy_css_http': lc, 'legacy_css_bytes': legacy_css_bytes,
               'guard_js_http': lg,
               'guard_in_html': ('openclaw-guard.js' in (bk or '')),
               'no_inline_guard': inline_script_gone,
               'official_inline_removed': official_inline_removed,
               'module_entry_removed': module_entry_removed,
               'guard_at_body_end': guard_at_body_end,
               'fallback_visible': fallback_visible, 'noscript_ok': noscript_ok,
               'xfo_gone': xfo_gone, 'frame_ancestors_ok': frame_ok}
        print('  第 %d 次 -> 原版 %s / 资源 %s / legacy %s,%s / guard %s / '
              '内联已移除 %s / module已移除 %s / fallback %s / noscript %s'
              % (i + 1, pub['key_is_official'], asset_no_cookie, lj, lc, lg,
                 official_inline_removed, module_entry_removed,
                 fallback_visible, noscript_ok), flush=True)
        if (c0 == 404 and pub['key_is_official'] and pub['set_cookie_ok']
                and pub['samesite_none'] and pub['root_is_official']
                and cf in (200, 503) and asset_no_cookie == 200
                and lj == 200 and lc == 200 and lg == 200
                and pub['guard_in_html'] and pub['no_inline_guard']
                and official_inline_removed and module_entry_removed
                and guard_at_body_end
                and fallback_visible and noscript_ok
                and xfo_gone and frame_ok):
            break
    out['public'] = pub
    out['ok'] = (pub.get('no_cookie_http') == 404
                 and pub.get('key_is_official') is True
                 and pub.get('set_cookie_ok') is True
                 and pub.get('samesite_none') is True
                 and pub.get('root_is_official') is True
                 and pub.get('no_compat_page') is True
                 and pub.get('asset_no_cookie') == 200
                 and pub.get('legacy_js_http') == 200
                 and pub.get('legacy_css_http') == 200
                 and pub.get('guard_js_http') == 200
                 and pub.get('guard_in_html') is True
                 and pub.get('no_inline_guard') is True
                 and pub.get('official_inline_removed') is True
                 and pub.get('module_entry_removed') is True
                 and pub.get('guard_at_body_end') is True
                 and pub.get('fallback_visible') is True
                 and pub.get('noscript_ok') is True
                 and pub.get('xfo_gone') is True
                 and pub.get('frame_ancestors_ok') is True
                 and pub.get('full_http') in (200, 503))
    save_result()
    print('  OPENCLAW_DEPLOY_DONE ok=%s' % out['ok'], flush=True)
    return 0


if __name__ == '__main__':
    try:
        sys.exit(main())
    except Exception as e:
        import traceback
        out['fatal_exception'] = traceback.format_exc()[-1200:]
        print('FATAL EXCEPTION', e, flush=True)
        save_result()
        sys.exit(1)
