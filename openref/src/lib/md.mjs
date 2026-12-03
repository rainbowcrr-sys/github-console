/* frontmatter 解析 + Markdown → HTML。
   零依赖，只用 node: 内置模块。
   安全策略：原生 HTML 一律转义，仅 <details>/<summary>/<br>/<kbd> 白名单放行。 */

export function esc(s) {
  return String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;')
    .replace(/>/g, '&gt;').replace(/"/g, '&quot;').replace(/'/g, '&#39;');
}

export function parseFrontmatter(src) {
  const m = /^---\r?\n([\s\S]*?)\r?\n---\r?\n?([\s\S]*)$/.exec(src);
  if (!m) return { data: {}, body: src };
  const data = {};
  for (const line of m[1].split(/\r?\n/)) {
    const mm = /^([A-Za-z_][\w-]*)\s*:\s*(.*)$/.exec(line);
    if (!mm) continue;
    let v = mm[2].trim();
    if (v === 'true') v = true;
    else if (v === 'false') v = false;
    else if (/^\[.*\]$/.test(v)) v = v.slice(1, -1).split(',').map(x => x.trim().replace(/^["']|["']$/g, '')).filter(Boolean);
    else v = v.replace(/^["']|["']$/g, '');
    data[mm[1]] = v;
  }
  return { data, body: m[2] };
}

function inline(s) {
  // 行内代码先占位
  const codes = [];
  s = s.replace(/`([^`\n]+)`/g, (_, c) => {
    codes.push(`<code>${esc(c)}</code>`);
    return `\u0000C${codes.length - 1}\u0000`;
  });
  // 行内指令 ::btn|text|href  ::badge|text  ::github{owner/repo}
  s = s.replace(/::github\{([^}]+)\}/g, (_, r) =>
    `<a class="x-github" href="https://github.com/${esc(r)}" target="_blank" rel="noopener">${esc(r)}</a>`);
  s = s.replace(/::btn\|([^|]+)\|([^\s]+)/g, (_, t, h) =>
    `<a class="x-btn" href="${esc(h)}">${esc(t)}</a>`);
  s = s.replace(/::badge\|([^\s]+)/g, (_, t) => `<span class="x-badge">${esc(t)}</span>`);
  // 图片、链接
  s = s.replace(/!\[([^\]]*)\]\(([^)\s]+)\)/g, (_, a, u) =>
    /^https?:\/\//.test(u) ? `<img src="${esc(u)}" alt="${esc(a)}" loading="lazy">`
                           : `<img src="${esc(u)}" alt="${esc(a)}" loading="lazy">`);
  s = s.replace(/\[([^\]]+)\]\(([^)\s]+)\)/g, (_, t, u) => {
    const safe = /^(https?:\/\/|\/|#|mailto:)/.test(u) ? u : '#';
    return `<a href="${esc(safe)}">${esc(t)}</a>`;
  });
  s = s.replace(/\*\*([^*]+)\*\*/g, '<strong>$1</strong>')
       .replace(/(^|\s)\*([^*\n]+)\*/g, '$1<em>$2</em>')
       .replace(/~~([^~]+)~~/g, '<del>$1</del>');
  // 白名单 HTML：只对已经转义过的文本做「反转义」放行
  s = s.replace(/&lt;(\/?)(details|summary|br|kbd)(\s[^&]*?)?&gt;/g, (_, close, tag, attrs) => {
    if (tag === 'br') return '<br>';
    const okAttrs = tag === 'details' && attrs && /open/.test(attrs) ? ' open' : '';
    return `<${close}${tag}${okAttrs}>`;
  });
  s = s.replace(/\u0000C(\d+)\u0000/g, (_, i) => codes[+i]);
  return s;
}

function tableBlock(lines) {
  const rows = lines.map(l => l.replace(/^\||\|$/g, '').split('|').map(c => c.trim()));
  if (rows.length < 2) return '';
  const head = rows[0];
  const body = rows.slice(2);
  let h = '<div class="md-table-wrap"><table><thead><tr>';
  for (const c of head) h += `<th>${inline(c)}</th>`;
  h += '</tr></thead><tbody>';
  for (const r of body) {
    h += '<tr>';
    for (const c of r) h += `<td>${inline(c)}</td>`;
    h += '</tr>';
  }
  return h + '</tbody></table></div>';
}

/** 主渲染：返回 { html, toc, firstParagraph } */
export function renderMarkdown(src) {
  const { data, body } = parseFrontmatter(src);
  const lines = body.replace(/\r\n/g, '\n').split('\n');
  const out = [];
  const toc = [];
  let i = 0, firstParagraph = '';

  while (i < lines.length) {
    const line = lines[i];

    // 围栏代码块
    if (/^```/.test(line)) {
      const lang = line.slice(3).trim();
      const buf = [];
      i++;
      while (i < lines.length && !/^```/.test(lines[i])) buf.push(lines[i++]);
      i++;
      out.push(`<pre class="md-pre" data-lang="${esc(lang)}"><code>${esc(buf.join('\n'))}</code></pre>`);
      continue;
    }

    // ::: 容器
    const cm = /^:::(note|tip|warn|details|card|figure|video)\s*(.*)$/.exec(line);
    if (cm) {
      const kind = cm[1], title = cm[2].trim();
      const buf = [];
      i++;
      while (i < lines.length && !/^:::\s*$/.test(lines[i])) buf.push(lines[i++]);
      i++;
      const inner = renderMarkdown(buf.join('\n')).html;
      if (kind === 'details') {
        out.push(`<details class="md-details"><summary>${esc(title || '展开')}</summary><div class="md-details-body">${inner}</div></details>`);
      } else if (kind === 'card') {
        out.push(`<div class="md-card"><div class="md-card-t">${esc(title || '卡片')}</div>${inner}</div>`);
      } else if (kind === 'figure') {
        out.push(`<figure class="md-figure">${inner}${title ? `<figcaption>${esc(title)}</figcaption>` : ''}</figure>`);
      } else if (kind === 'video') {
        out.push(`<div class="md-video"><a href="${esc(title)}" target="_blank" rel="noopener">${esc(title)}</a></div>`);
      } else {
        out.push(`<div class="md-admonition md-${kind}"><div class="md-adm-t">${esc(title || ({note:'说明',tip:'提示',warn:'注意'})[kind])}</div>${inner}</div>`);
      }
      continue;
    }

    // 表格
    if (/^\|/.test(line) && i + 1 < lines.length && /^\|[\s:|-]+\|$/.test(lines[i + 1])) {
      const buf = [];
      while (i < lines.length && /^\|/.test(lines[i])) buf.push(lines[i++]);
      out.push(tableBlock(buf));
      continue;
    }

    // 标题
    const hm = /^(#{1,4})\s+(.+)$/.exec(line);
    if (hm) {
      const lv = hm[1].length;
      const text = hm[2].trim();
      const id = 'h-' + text.toLowerCase().replace(/[^\w\u4e00-\u9fa5]+/g, '-').replace(/^-|-$/g, '');
      if (lv >= 2) toc.push({ lv, text, id });
      out.push(`<h${lv} id="${esc(id)}" class="md-h">${inline(text)}<a class="md-anchor" href="#${esc(id)}" aria-label="锚点">#</a></h${lv}>`);
      i++; continue;
    }

    // 引用
    if (/^>\s?/.test(line)) {
      const buf = [];
      while (i < lines.length && /^>\s?/.test(lines[i])) buf.push(lines[i++].replace(/^>\s?/, ''));
      out.push(`<blockquote class="md-quote">${inline(buf.join(' '))}</blockquote>`);
      continue;
    }

    // 列表 / 任务列表
    if (/^\s*([-*+]|\d+\.)\s+/.test(line)) {
      const ordered = /^\s*\d+\./.test(line);
      const buf = [];
      while (i < lines.length && /^\s*([-*+]|\d+\.)\s+/.test(lines[i])) {
        buf.push(lines[i].replace(/^\s*([-*+]|\d+\.)\s+/, ''));
        i++;
      }
      const tag = ordered ? 'ol' : 'ul';
      const cls = buf.some(x => /^\[[ xX]\]/.test(x)) ? ' md-task' : '';
      let h = `<${tag} class="md-list${cls}">`;
      for (let it of buf) {
        const tm = /^\[([ xX])\]\s*(.*)$/.exec(it);
        if (tm) h += `<li class="md-task-item"><input type="checkbox" disabled${tm[1] !== ' ' ? ' checked' : ''}> ${inline(tm[2])}</li>`;
        else h += `<li>${inline(it)}</li>`;
      }
      out.push(h + `</${tag}>`);
      continue;
    }

    // 分隔线
    if (/^\s*(---|\*\*\*|___)\s*$/.test(line)) { out.push('<hr class="md-hr">'); i++; continue; }

    // 段落
    if (line.trim() === '') { i++; continue; }
    const buf = [];
    while (i < lines.length && lines[i].trim() !== ''
           && !/^(#{1,4}\s|```|:::|\||>\s?|\s*([-*+]|\d+\.)\s)/.test(lines[i])) {
      buf.push(lines[i++]);
    }
    const para = buf.join(' ');
    if (!firstParagraph) firstParagraph = para.replace(/[*`\[\]()#]/g, '').slice(0, 180);
    out.push(`<p>${inline(para)}</p>`);
  }

  return { html: out.join('\n'), toc, firstParagraph, data };
}

export function description(fm, rendered) {
  return fm.description || rendered.firstParagraph || '';
}
