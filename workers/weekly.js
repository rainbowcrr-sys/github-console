/* 每周推荐 Worker
   数据源：公共仓库 state/weekly-source.json（只有 内容id 与 star/like/view 数字）
   计分：Star×3 + 赞×2 + 浏览×1，只算本周新增
   结算：北京时间周一 00:00 = UTC 周日 16:00（Cron）
   输出：/api/weekly.json 只回 id + 分数，KV 里只留最近两周
   回帖增量在 PHP 侧已汇总进所属主帖，这里按 id 前缀 a_ / t_ 分榜。
*/
const SRC = 'https://api.github.com/repos/rainbowcrr-sys/github-console/contents/state/weekly-source.json?ref=main';
const GH_HEADERS = { 'Accept': 'application/vnd.github.raw', 'User-Agent': 'weekly-rank-worker' };

function isoWeek(d) {
  const x = new Date(Date.UTC(d.getUTCFullYear(), d.getUTCMonth(), d.getUTCDate()));
  const day = x.getUTCDay() || 7;
  x.setUTCDate(x.getUTCDate() + 4 - day);
  const y0 = new Date(Date.UTC(x.getUTCFullYear(), 0, 1));
  const wk = Math.ceil((((x - y0) / 86400000) + 1) / 7);
  return x.getUTCFullYear() + '-W' + String(wk).padStart(2, '0');
}
function groupOf(id) {
  if (id.startsWith('a_')) return 'article';
  if (id.startsWith('t_')) return 'thread';
  return null;
}

async function snapshot(KV, week) {
  /* 读源 → 与上一轮累计值做差 → 只把「新增」计入本周 */
  let src = null;
  try {
    const r = await fetch(SRC, { headers: GH_HEADERS });
    if (r.ok) src = await r.json();
  } catch (e) { /* 源暂不可用：保留已有分数 */ }
  if (!src || !src.items) return 0;
  const acc = JSON.parse(await KV.get('acc:' + week) || '{}');
  const seen = JSON.parse(await KV.get('seen:' + week) || '{}');
  let changed = 0;
  for (const [id, v] of Object.entries(src.items)) {
    const g = groupOf(id);
    if (!g) continue;
    const cur = (Number(v.star) || 0) * 3 + (Number(v.like) || 0) * 2 + (Number(v.view) || 0);
    const prev = Number(seen[id] || 0);
    const delta = cur - prev;
    if (delta !== 0) {
      acc[id] = (Number(acc[id]) || 0) + delta;
      seen[id] = cur;
      changed++;
    }
  }
  await KV.put('acc:' + week, JSON.stringify(acc));
  await KV.put('seen:' + week, JSON.stringify(seen));
  return changed;
}

async function rank(KV, week) {
  const acc = JSON.parse(await KV.get('acc:' + week) || '{}');
  const out = { article: [], thread: [] };
  for (const [id, score] of Object.entries(acc)) {
    const g = groupOf(id);
    if (!g || score <= 0) continue;
    out[g].push({ id, score });
  }
  for (const k of ['article', 'thread']) {
    out[k].sort((a, b) => b.score - a.score);
    out[k] = out[k].slice(0, 10);   /* 官方 + 用户合一，徽章不加分 */
  }
  return out;
}

async function settle(KV) {
  const now = new Date();
  const cur = isoWeek(now);
  const meta = JSON.parse(await KV.get('meta') || '{}');
  const week = meta.week || cur;
  await snapshot(KV, week);
  const result = await rank(KV, week);
  await KV.put('rank:' + week, JSON.stringify(result));
  /* 滚动到新周，只保留最近两周 */
  await KV.put('meta', JSON.stringify({ week: cur, lastWeek: week, settled_at: Date.now() }));
  for (const k of ['acc:', 'seen:', 'rank:']) {
    const list = await KV.list({ prefix: k });
    const keep = new Set([k + cur, k + week]);
    for (const n of list.keys) if (!keep.has(n.name)) await KV.delete(n.name);
  }
  return result;
}

export default {
  async fetch(req, env) {
    const u = new URL(req.url);
    if (u.pathname !== '/api/weekly.json') {
      /* 这条路由只服务周榜 API，其余交回源站 */
      return fetch(req);
    }
    const meta = JSON.parse(await env.WEEKLY_KV.get('meta') || '{}');
    const week = meta.lastWeek || isoWeek(new Date());
    let data = JSON.parse(await env.WEEKLY_KV.get('rank:' + week) || 'null');
    if (!data) {
      await snapshot(env.WEEKLY_KV, week);
      data = await rank(env.WEEKLY_KV, week);
    }
    return new Response(JSON.stringify(data), {
      headers: { 'Content-Type': 'application/json; charset=utf-8',
                 'Cache-Control': 'public, max-age=300',
                 'Access-Control-Allow-Origin': '*' }
    });
  },
  async scheduled(event, env) {
    /* 北京时间周一 00:00 = UTC 周日 16:00。
       若 Cron 绑的是「每日 16:00 UTC」，这里只在周日真正结算，语义等价。 */
    const t = new Date(event.scheduledTime || Date.now());
    if (t.getUTCDay() !== 0) return;
    await settle(env.WEEKLY_KV);
  }
};
