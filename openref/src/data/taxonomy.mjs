import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';

const HERE = dirname(fileURLToPath(import.meta.url));
const tree = JSON.parse(readFileSync(join(HERE, 'taxonomy.json'), 'utf8'));

export const categories = tree.categories;
export const catById = Object.fromEntries(categories.map(c => [c.id, c]));
export const subById = {};
for (const c of categories) for (const s of c.subcategories || []) subById[`${c.id}/${s.id}`] = s;

export function catName(id) { return catById[id]?.name || id; }
export function subName(cat, sub) { return subById[`${cat}/${sub}`]?.name || sub; }

// 中文标签进 RSS 路径走内置拼音表，生僻字用 unicode 码位兜底，保证路径全 ASCII
const PY = {
  '开发':'kaifa','运维':'yunwei','教程':'jiaocheng','配置':'peizhi','部署':'bushu',
  '持久化':'chi jiuhua'.replace(' ',''),'接力':'jieli','静态':'jingtai','构建':'goujian',
  '反向代理':'fanxiangdaili','缓存':'huancun','加密':'jiami','账号':'zhanghao',
  '文章':'wenzhang','讨论':'taolun','官方':'guanfang','社区':'shequ','安全':'anquan',
  '网络':'wangluo','服务':'fuwu','脚本':'jiaoben','版本':'banben'
};
export function asciiSlug(s) {
  let out = '';
  for (const ch of String(s)) {
    const code = ch.codePointAt(0);
    if (/[a-zA-Z0-9]/.test(ch)) out += ch.toLowerCase();
    else if (PY[ch]) out += '-' + PY[ch] + '-';
    else if (code > 127) out += '-u' + code.toString(16) + '-';
    else if (/[-_\s]/.test(ch)) out += '-';
  }
  return out.replace(/-+/g, '-').replace(/^-|-$/g, '') || 'item';
}
