"""本轮影子机异常结束时的兜底：只有在「确实没有任何机器就绪」时才补派发。

之前的 bug：多台 standby 并发时，每台结束都无条件标 switching + 恢复
relay.off + 再派发一台 standby，形成雪崩，services.json 被互相覆盖，
Worker 永远停在「服务切换中」。现在改成保守判定。

env: GITHUB_REPOSITORY / GH_TOKEN / GITHUB_RUN_ID / BRANCH
"""
import os, json, base64, time, urllib.request, urllib.error

REPO = os.environ['GITHUB_REPOSITORY']
TOKEN = os.environ['GH_TOKEN']
SID = str(os.environ.get('GITHUB_RUN_ID', ''))
BRANCH = os.environ.get('BRANCH', 'main')
H = {'Authorization': 'Bearer ' + TOKEN,
     'Accept': 'application/vnd.github+json',
     'X-GitHub-Api-Version': '2022-11-28',
     'User-Agent': 'github-console-standby-guard',
     'Content-Type': 'application/json'}
BASE = 'https://api.github.com/repos/' + REPO


def req(m, path, body=None):
    r = urllib.request.Request(BASE + path,
        data=json.dumps(body).encode() if body is not None else None,
        method=m, headers=H)
    try:
        with urllib.request.urlopen(r, timeout=40) as f:
            raw = f.read(); return f.status, (json.loads(raw) if raw else {})
    except urllib.error.HTTPError as e:
        try: j = json.loads(e.read() or b'{}')
        except Exception: j = {}
        return e.code, j
    except Exception as e:
        return 0, {'_neterr': str(e)[:100]}


def content_json(path):
    st, j = req('GET', '/contents/' + path + '?t=' + str(time.time()))
    if st != 200 or 'content' not in j:
        return None
    try:
        return json.loads(base64.b64decode(j['content']))
    except Exception:
        return None


def active_runs(wf):
    st, j = req('GET', '/actions/workflows/%s/runs?per_page=10' % wf)
    if st != 200:
        return []
    return [x for x in j.get('workflow_runs', [])
            if x.get('status') in ('in_progress', 'queued', 'pending')]


def mark_switching():
    try:
        import subprocess
        subprocess.run(['python3', 'scripts/svc_update.py',
                        '{"status":"switching"}'], timeout=60)
    except Exception as e:
        print('标 switching 失败', e, flush=True)


def restore_relay():
    st, j = req('GET', '/contents/state/relay.off')
    if st == 200 and j.get('sha'):
        st3, _ = req('DELETE', '/contents/state/relay.off',
                     {'message': 'standby: 预热未绿，恢复旧接力兜底',
                      'sha': j['sha'], 'branch': BRANCH})
        print('恢复旧接力 HTTP', st3, flush=True)


def main():
    svc = content_json('state/services.json') or {}
    if svc.get('status') == 'ready':
        print('已有机器 ready（%s），本轮不干预' % svc.get('version'), flush=True)
        return 0

    # 已经有人在跑/预热，就别再补一台
    sess = active_runs('session.yml')
    stand = active_runs('standby.yml')
    if sess or stand:
        print('已有活跃会话 %d / 影子机 %d，跳过补派发' %
              (len(sess), len(stand)), flush=True)
        return 0

    # 确实没人 ready、也没有机器在跑：标切换页 + 恢复接力兜底
    mark_switching()
    restore_relay()

    # 派发前再查一次 dispatch 标记，避免重复
    st, j = req('GET', '/contents/state/standby_dispatch.json')
    by = ''
    if st == 200 and 'content' in j:
        try: by = str(json.loads(base64.b64decode(j['content'])).get('by', ''))
        except Exception: pass
    if by == SID:
        print('本轮已派发过（by=%s），无需兜底' % SID, flush=True)
        return 0
    st2, _ = req('POST', '/actions/workflows/standby.yml/dispatches',
                 {'ref': BRANCH, 'inputs': {'prev_run_id': SID}})
    print('兜底 dispatch HTTP %s' % st2, flush=True)
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
