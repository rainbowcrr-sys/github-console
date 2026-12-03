/* Linux社区 · Markdown 编辑器 v2
   原生 JS，零依赖、零 CDN。
   - 输入即自动落盘草稿（localStorage）；浏览器崩溃 / 系统蓝屏 / 停电后下次打开自动恢复
   - 正常离开（点链接 / 返回键 / 关标签）会询问是否保留草稿
   - 可一键「重新写一个」丢弃草稿
   - 桌面三栏 / 手机单栏，按钮触控区 >=40px
   安全：预览渲染一律先转义用户输入，再解析 Markdown，绝不注入 HTML。 */
(function () {
  'use strict';

  var root = document.getElementById('rme-root');
  if (!root) return;
  var form     = document.getElementById('rme-form');
  var titleEl  = document.getElementById('rme-title');
  var bodyEl   = document.getElementById('rme-body');
  var prevEl   = document.getElementById('rme-preview');
  var docName  = document.getElementById('rme-docname');
  var outline  = document.getElementById('rme-outline');
  var saveEl   = document.getElementById('rme-save');
  var stateEl  = document.getElementById('rme-draft-state');
  var recover  = document.getElementById('rme-recover');
  var recTitle = document.getElementById('rme-recover-title');
  var recAt    = document.getElementById('rme-recover-at');
  var modal    = document.getElementById('rme-leave');
  var editPane = document.getElementById('rme-editpane');
  var paper    = document.getElementById('rme-paper');
  var wEl = document.getElementById('rme-words');
  var lEl = document.getElementById('rme-lines');
  var cEl = document.getElementById('rme-chars');

  /* ---------- 文案（由 PHP 按中英文注入） ---------- */
  var I;
  try { I = JSON.parse(root.getAttribute('data-i18n') || '{}'); }
  catch (e) { I = {}; }
  function T(k, d) { return I[k] || d || k; }

  /* ---------- 草稿键：按「表单 action + 文档 id」隔离，互不串稿 ---------- */
  var NS = 'lc-draft-v2:';
  var ACTION = form ? (form.getAttribute('action') || '') : 'default';
  var DOC = root.getAttribute('data-doc') || 'new';
  var KEY = NS + ACTION + ':' + DOC;
  var OLDKEY = 'rme_draft_' + ACTION + '_' + DOC;   // 兼容旧版草稿，自动迁移
  var SKIP = { tk: 1, website: 1, title: 1, body: 1 };

  var dirty = false;          // 用户是否写过东西（决定要不要询问）
  var allowLeave = false;     // 已明确选择离开 / 提交，不再拦
  var pendingHref = null;
  var lastSig = '';
  var saveTimer = null;

  /* ---------- 工具 ---------- */
  function esc(s) {
    return String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;')
      .replace(/>/g, '&gt;').replace(/"/g, '&quot;').replace(/'/g, '&#39;');
  }
  function pad(n) { return n < 10 ? '0' + n : '' + n; }
  function humanTime(ts) {
    var d = new Date(Number(ts) || Date.now());
    var today = new Date();
    var same = d.toDateString() === today.toDateString();
    return (same ? '' : (d.getMonth() + 1) + '/' + d.getDate() + ' ') +
           pad(d.getHours()) + ':' + pad(d.getMinutes());
  }
  function hasContent() {
    return !!((titleEl && titleEl.value.trim()) || (bodyEl && bodyEl.value.trim()));
  }
  function collectFields() {
    var o = {};
    if (!form) return o;
    var els = form.querySelectorAll('input[name],textarea[name],select[name]');
    Array.prototype.forEach.call(els, function (el) {
      var n = el.name;
      if (SKIP[n] || el.type === 'hidden' || el.disabled) return;
      if (el.type === 'checkbox' || el.type === 'radio') {
        if (el.checked) o[n] = el.value;
      } else o[n] = el.value;
    });
    return o;
  }
  function applyFields(o) {
    if (!form || !o) return;
    var els = form.querySelectorAll('input[name],textarea[name],select[name]');
    Object.keys(o).forEach(function (n) {
      if (SKIP[n]) return;
      Array.prototype.forEach.call(els, function (el) {
        if (el.name !== n || el.type === 'hidden') return;
        if (el.type === 'checkbox' || el.type === 'radio')
          el.checked = (String(o[n]) === String(el.value));
        else el.value = String(o[n]);
      });
    });
  }
  function readRaw() {
    try {
      var d = JSON.parse(localStorage.getItem(KEY) || 'null');
      if (d && (d.t || d.b)) return d;
      /* 旧版草稿迁移 */
      var o = JSON.parse(localStorage.getItem(OLDKEY) || 'null');
      if (o && (o.t || o.b)) {
        localStorage.removeItem(OLDKEY);
        return { v: 2, t: o.t || '', b: o.b || '', f: {}, at: o.at || Date.now(),
                 status: 'draft' };
      }
    } catch (e) {}
    return null;
  }
  function sig() {
    return JSON.stringify([titleEl ? titleEl.value : '', bodyEl ? bodyEl.value : '',
                           collectFields()]);
  }

  /* ---------- 立即落盘：崩溃 / 蓝屏 / 断电前的最后一道保险 ---------- */
  function flush(status) {
    var s = sig();
    if (!status && s === lastSig) return;
    if (!hasContent()) return;                 // 全空不写垃圾
    var d = {
      v: 2, t: titleEl ? titleEl.value : '', b: bodyEl ? bodyEl.value : '',
      f: collectFields(), at: Date.now(),
      status: status || 'draft', url: location.pathname
    };
    try {
      localStorage.setItem(KEY, JSON.stringify(d));
      lastSig = s;
      paintSaved(d.at);
    } catch (e) { /* 隐私模式 / 配额满：不阻断写作 */ }
  }
  function paintSaved(ts) {
    if (saveEl) saveEl.textContent = T('saved', '草稿已保存') + ' · ' + humanTime(ts);
    if (stateEl) stateEl.textContent = T('draftOn', '草稿保护已开启');
  }
  function scheduleSave() {
    dirty = true;
    if (saveEl) saveEl.textContent = T('saving', '正在保存…');
    clearTimeout(saveTimer);
    saveTimer = setTimeout(function () { flush(); }, 200);
    stats();
  }

  /* ---------- Markdown 预览（先转义，再解析） ---------- */
  function inline(s) {
    s = esc(s);
    s = s.replace(/`([^`]+)`/g, '<code class="md-code">$1</code>');
    s = s.replace(/!\[([^\]]*)\]\((https?:\/\/[^\s)]+)\)/g,
      '<img class="md-img" alt="$1" src="$2">');
    s = s.replace(/\[([^\]]+)\]\((https?:\/\/[^\s)]+)\)/g,
      '<a class="md-link" href="$2" rel="nofollow noopener">$1</a>');
    s = s.replace(/\*\*([^*]+)\*\*/g, '<strong>$1</strong>');
    s = s.replace(/__([^_]+)__/g, '<strong>$1</strong>');
    s = s.replace(/~~([^~]+)~~/g, '<del>$1</del>');
    s = s.replace(/(^|[^*])\*([^*\n]+)\*/g, '$1<em>$2</em>');
    s = s.replace(/@([a-z0-9_-]{1,32})/gi, '<a class="md-link" href="/u/$1">@$1</a>');
    return s;
  }
  function render(md) {
    var lines = String(md).replace(/\r/g, '').split('\n');
    var out = [], i = 0, inCode = false, codeBuf = [], para = [];
    function flushPara() {
      if (para.length) { out.push('<p class="md-p">' + inline(para.join(' ')) + '</p>'); para = []; }
    }
    while (i < lines.length) {
      var L = lines[i];
      if (/^```/.test(L)) {
        flushPara();
        if (!inCode) { inCode = true; codeBuf = []; }
        else { out.push('<pre class="md-pre"><code>' + esc(codeBuf.join('\n')) + '</code></pre>');
               inCode = false; codeBuf = []; }
        i++; continue;
      }
      if (inCode) { codeBuf.push(L); i++; continue; }
      if (/^\s*\|.*\|\s*$/.test(L)) {
        flushPara();
        var rows = [];
        while (i < lines.length && /^\s*\|.*\|\s*$/.test(lines[i])) {
          rows.push(lines[i].trim().replace(/^\||\|$/g, '').split('|')); i++;
        }
        var t = '<table class="md-table">';
        rows.forEach(function (r, ri) {
          if (ri === 1 && /^[\s:-]+$/.test(r.join(''))) return;
          t += '<tr>';
          r.forEach(function (c) {
            t += ri === 0 ? '<th>' + inline(c.trim()) + '</th>'
                          : '<td>' + inline(c.trim()) + '</td>';
          });
          t += '</tr>';
        });
        out.push(t + '</table>'); continue;
      }
      var m = /^(#{1,6})\s+(.*)$/.exec(L);
      if (m) { flushPara();
        var lv = Math.min(m[1].length, 3);
        out.push('<h' + lv + ' class="md-h" id="h-' + i + '">' + inline(m[2]) + '</h' + lv + '>');
        i++; continue; }
      if (/^\s*(---|\*\*\*|___)\s*$/.test(L)) { flushPara(); out.push('<hr class="md-hr">'); i++; continue; }
      if (/^&gt;|^\s*>/.test(L)) {
        flushPara(); var q = [];
        while (i < lines.length && /^&gt;|^\s*>/.test(lines[i])) {
          q.push(lines[i].replace(/^\s*&gt;?\s?|^\s*>\s?/, '')); i++;
        }
        out.push('<blockquote class="md-quote">' + q.map(function (x) {
          return '<p>' + inline(x) + '</p>'; }).join('') + '</blockquote>'); continue;
      }
      if (/^\s*[-*+]\s+\[[ xX]\]\s+/.test(L)) {
        flushPara(); var tasks = [];
        while (i < lines.length && /^\s*[-*+]\s+\[[ xX]\]\s+/.test(lines[i])) {
          var tm = /^\s*[-*+]\s+\[([ xX])\]\s+(.*)$/.exec(lines[i]);
          tasks.push('<div class="md-task"><span class="md-box' +
            (tm[1].toLowerCase() === 'x' ? ' checked' : '') + '"></span><span>' +
            inline(tm[2]) + '</span></div>'); i++;
        }
        out.push(tasks.join('')); continue;
      }
      if (/^\s*[-*+]\s+/.test(L)) {
        flushPara(); var ul = [];
        while (i < lines.length && /^\s*[-*+]\s+/.test(lines[i])) {
          ul.push('<li>' + inline(lines[i].replace(/^\s*[-*+]\s+/, '')) + '</li>'); i++;
        }
        out.push('<ul class="md-ul">' + ul.join('') + '</ul>'); continue;
      }
      if (/^\s*\d+\.\s+/.test(L)) {
        flushPara(); var ol = [];
        while (i < lines.length && /^\s*\d+\.\s+/.test(lines[i])) {
          ol.push('<li>' + inline(lines[i].replace(/^\s*\d+\.\s+/, '')) + '</li>'); i++;
        }
        out.push('<ol class="md-ol">' + ol.join('') + '</ol>'); continue;
      }
      if (L.trim() === '') { flushPara(); i++; continue; }
      para.push(L.trim()); i++;
    }
    flushPara();
    if (inCode) out.push('<pre class="md-pre"><code>' + esc(codeBuf.join('\n')) + '</code></pre>');
    return out.join('\n');
  }

  /* ---------- 统计 / 大纲 / 高度 ---------- */
  function autosize() {
    if (!bodyEl) return;
    bodyEl.style.height = 'auto';
    var min = window.innerWidth < 860 ? 300 : 380;
    bodyEl.style.height = Math.max(min, bodyEl.scrollHeight + 4) + 'px';
  }
  function stats() {
    var v = bodyEl ? bodyEl.value : '';
    if (wEl) wEl.textContent = v.trim() ? v.trim().split(/\s+/).length : 0;
    if (lEl) lEl.textContent = v.split('\n').length;
    if (cEl) cEl.textContent = v.length;
    if (docName) docName.textContent =
      (titleEl && titleEl.value) || root.getAttribute('data-untitled') || T('untitled', '无标题文档');
    if (prevEl && !prevEl.classList.contains('md-hidden')) prevEl.innerHTML = render(v);
    if (outline) {
      var hs = [], ls = v.split('\n');
      ls.forEach(function (L, idx) {
        var m = /^(#{1,3})\s+(.*)$/.exec(L);
        if (m) hs.push('<a class="lv' + m[1].length + '" href="#h-' + idx + '">' +
                       esc(m[2]) + '</a>');
      });
      outline.innerHTML = '<h4>' + esc(root.getAttribute('data-outline') || T('outline', '大纲')) +
        '</h4>' + (hs.length ? hs.join('') : '<div class="empty">' +
        esc(root.getAttribute('data-outline-empty') || T('empty', '暂无内容')) + '</div>');
    }
    autosize();
  }

  /* ---------- 恢复草稿：下次打开自动恢复 ---------- */
  function showRecover(title, at) {
    if (!recover) return;
    if (recTitle) recTitle.textContent = title;
    if (recAt) recAt.textContent = T('at', '保存于') + ' ' + humanTime(at) + ' · ' +
      T('restoredHint', '不想用了就点「重新写一个」');
    recover.hidden = false;
  }
  function boot() {
    var d = readRaw();
    if (!d || !((String(d.t || '').trim()) || (String(d.b || '').trim()))) {
      if (stateEl) stateEl.textContent = T('draftOff', '尚未输入内容');
      stats();
      return;
    }
    /* 自动恢复到表单（包括标题、正文、标签、板块、勾选框） */
    if (titleEl) titleEl.value = String(d.t || '');
    if (bodyEl) bodyEl.value = String(d.b || '');
    applyFields(d.f);
    dirty = true;
    var recent = (Date.now() - (Number(d.at) || 0)) < 10 * 60 * 1000;
    showRecover((d.status === 'submitting' && recent)
      ? T('recoverFailed', '上次提交没完成，内容已帮你找回')
      : T('restored', '已恢复上次没发布的内容'), d.at);
    /* 回到 draft 状态并立刻写回，避免重复提示 / 状态卡死 */
    d.status = 'draft'; d.at = Date.now(); d.url = location.pathname;
    try { localStorage.setItem(KEY, JSON.stringify(d)); paintSaved(d.at); }
    catch (e) {}
    lastSig = sig();
    stats();
  }

  /* ---------- 重新写一个：丢弃草稿，回到服务端原文 ---------- */
  function fresh() {
    try { localStorage.removeItem(KEY); localStorage.removeItem(OLDKEY); } catch (e) {}
    allowLeave = true; dirty = false;
    location.reload();
  }
  function dismiss() { if (recover) recover.hidden = true; }

  /* ---------- 正常退出询问 ---------- */
  function openModal() {
    if (!modal) return;
    modal.hidden = false;
    document.body.style.overflow = 'hidden';
  }
  function closeModal() {
    if (modal) modal.hidden = true;
    document.body.style.overflow = '';
  }
  function doLeave(keep) {
    if (keep) flush('draft');
    else { try { localStorage.removeItem(KEY); } catch (e) {} }
    closeModal();
    allowLeave = true; dirty = false;
    location.href = pendingHref || root.getAttribute('data-back') || '/articles';
  }
  function closestA(node) {
    while (node && node !== document) {
      if (node.nodeType === 1 && node.tagName === 'A') return node;
      node = node.parentNode;
    }
    return null;
  }
  document.addEventListener('click', function (ev) {
    var a = closestA(ev.target);
    if (!a || allowLeave || !dirty) return;
    var href = a.getAttribute('href');
    if (!href || href.charAt(0) === '#' ||
        /^(javascript:|mailto:|tel:|data:)/i.test(href)) return;
    if (a.target === '_blank' || a.hasAttribute('download')) return;
    ev.preventDefault();
    pendingHref = a.href;
    openModal();
  }, false);
  /* 安卓返回键 / 浏览器后退：也走同一套询问 */
  try { history.pushState({ rmeGuard: 1 }, ''); } catch (e) {}
  window.addEventListener('popstate', function () {
    if (allowLeave) return;
    if (dirty) {
      try { history.pushState({ rmeGuard: 1 }, ''); } catch (e) {}
      pendingHref = root.getAttribute('data-back') || '/articles';
      openModal();
    }
  });
  /* 关闭标签页 / 刷新：浏览器原生提示 + 立刻落盘 */
  window.addEventListener('beforeunload', function (e) {
    flush();
    if (dirty && !allowLeave) { e.preventDefault(); e.returnValue = ''; return ''; }
  });
  window.addEventListener('pagehide', function () { flush(); });
  document.addEventListener('visibilitychange', function () {
    if (document.visibilityState === 'hidden') flush();
  });
  window.addEventListener('blur', function () { if (dirty) flush(); });
  /* 定时兜底：即使某个事件没触发，5 秒内也一定落盘 */
  setInterval(function () { if (dirty) flush(); }, 5000);

  /* ---------- ribbon 插入 ---------- */
  function wrap(before, after, placeholder) {
    var s = bodyEl.selectionStart, e = bodyEl.selectionEnd;
    var sel = bodyEl.value.slice(s, e) || placeholder || '';
    bodyEl.value = bodyEl.value.slice(0, s) + before + sel + after + bodyEl.value.slice(e);
    bodyEl.focus();
    bodyEl.selectionStart = s + before.length;
    bodyEl.selectionEnd = s + before.length + sel.length;
    scheduleSave();
  }
  function prefix(p) {
    var s = bodyEl.selectionStart;
    var lineStart = bodyEl.value.lastIndexOf('\n', s - 1) + 1;
    bodyEl.value = bodyEl.value.slice(0, lineStart) + p + bodyEl.value.slice(lineStart);
    bodyEl.focus(); bodyEl.selectionStart = bodyEl.selectionEnd = s + p.length;
    scheduleSave();
  }
  var MAP = {
    'h1': ['# ', ''], 'h2': ['## ', ''], 'h3': ['### ', ''],
    'bold': ['**', '**'], 'italic': ['*', '*'], 'strike': ['~~', '~~'],
    'code': ['`', '`'], 'pre': ['```\n', '\n```'], 'quote': ['> ', ''],
    'ul': ['- ', ''], 'ol': ['1. ', ''], 'task': ['- [ ] ', ''],
    'link': ['[', '](https://)'], 'img': ['![', '](https://)'],
    'table': ['| A | B |\n|---|---|\n| 1 | 2 |', ''],
    'hr': ['\n---\n', ''], 'at': ['@', '']
  };
  function setMode(m) {
    if (!editPane || !prevEl) return;
    if (m === 'preview') {
      editPane.classList.add('md-hidden');
      prevEl.classList.remove('md-hidden');
      prevEl.innerHTML = render(bodyEl.value);
    } else {
      prevEl.classList.add('md-hidden');
      editPane.classList.remove('md-hidden');
      autosize();
    }
    var btns = root.querySelectorAll('[data-mode]');
    Array.prototype.forEach.call(btns, function (x) {
      x.classList.toggle('on', x.getAttribute('data-mode') === m);
    });
  }
  root.addEventListener('click', function (ev) {
    var b = ev.target;
    while (b && b !== root && !(b.getAttribute && b.getAttribute('data-md'))) b = b.parentNode;
    if (!b || b === root) return;
    var a = b.getAttribute('data-md');
    if (a === 'publish') return;                 // 交给原生 submit
    ev.preventDefault();
    if (a === 'undo') { document.execCommand && document.execCommand('undo'); scheduleSave(); return; }
    if (a === 'redo') { document.execCommand && document.execCommand('redo'); scheduleSave(); return; }
    if (a === 'preview') { setMode('preview'); return; }
    if (a === 'edit') { setMode('edit'); return; }
    if (a === 'save-draft') { flush('draft'); return; }
    if (a === 'fresh') { fresh(); return; }
    if (a === 'dismiss') { dismiss(); return; }
    if (a === 'leave-keep') { doLeave(true); return; }
    if (a === 'leave-drop') { doLeave(false); return; }
    if (a === 'leave-stay') { closeModal(); return; }
    if (MAP[a]) {
      if (a === 'quote' || a === 'ul' || a === 'ol' || a === 'task') prefix(MAP[a][0]);
      else wrap(MAP[a][0], MAP[a][1], '');
    }
  });
  var tabs = document.getElementById('rme-mobile-tabs');
  if (tabs) tabs.addEventListener('click', function (ev) {
    var b = ev.target;
    while (b && b !== tabs && !(b.getAttribute && b.getAttribute('data-mode'))) b = b.parentNode;
    if (b && b !== tabs) setMode(b.getAttribute('data-mode'));
  });

  /* ---------- 事件绑定 ---------- */
  if (titleEl) titleEl.addEventListener('input', scheduleSave);
  if (bodyEl)  bodyEl.addEventListener('input', scheduleSave);
  if (form) {
    form.addEventListener('change', scheduleSave);
    form.addEventListener('submit', function () {
      /* 不清草稿，只标记「正在提交」。保存成功由服务端下发清除标记；
         失败 / 断网 / token 过期时内容仍在，下次打开自动找回。 */
      allowLeave = true; dirty = false;
      flush('submitting');
    });
  }
  document.addEventListener('keydown', function (e) {
    if ((e.ctrlKey || e.metaKey) && String(e.key).toLowerCase() === 's') {
      e.preventDefault(); flush('draft');
    }
  });
  window.addEventListener('resize', autosize);

  boot();
  if (paper) paper.setAttribute('data-ready', '1');
})();
