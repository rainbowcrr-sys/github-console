/* Rainbowcrr Md Editor —— 原生 JS，零 CDN，零依赖。
   外观对标桌面文档编辑器：顶部产品栏 + ribbon 工具栏 + 左侧大纲 + A4 纸张 + 底部状态栏。
   手机端自动折叠大纲、工具栏横向滚动、编辑/预览切换。 */
(function () {
  'use strict';
  var root = document.getElementById('rme-root');
  if (!root) return;
  var form    = document.getElementById('rme-form');
  var titleEl = document.getElementById('rme-title');
  var bodyEl  = document.getElementById('rme-body');
  var prevEl  = document.getElementById('rme-preview');
  var docName = document.getElementById('rme-docname');
  var outline = document.getElementById('rme-outline');
  var saveEl  = document.getElementById('rme-save');
  var wEl = document.getElementById('rme-words');
  var lEl = document.getElementById('rme-lines');
  var cEl = document.getElementById('rme-chars');
  var paper = document.getElementById('rme-paper');
  var KEY = 'rme_draft_' + (form ? form.getAttribute('action') : 'default') +
            '_' + (root.getAttribute('data-doc') || 'new');

  /* ---------- 行内转义：用户输入一律当文本 ---------- */
  function esc(s) {
    return String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;')
      .replace(/>/g, '&gt;').replace(/"/g, '&quot;').replace(/'/g, '&#39;');
  }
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
    s = s.replace(/@([a-z0-9_-]{1,32})/gi,
      '<a class="md-link" href="/u/$1">@$1</a>');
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
          var cells = lines[i].trim().replace(/^\||\|$/g, '').split('|');
          rows.push(cells); i++;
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

  /* ---------- 统计 / 大纲 / 草稿 ---------- */
  function stats() {
    var v = bodyEl.value;
    var words = v.trim() ? v.trim().split(/\s+/).length : 0;
    if (wEl) wEl.textContent = words;
    if (lEl) lEl.textContent = v.split('\n').length;
    if (cEl) cEl.textContent = v.length;
    if (docName) docName.textContent = titleEl.value || root.getAttribute('data-untitled');
    if (prevEl) prevEl.innerHTML = render(v);
    if (outline) {
      var hs = [], ls = v.split('\n');
      ls.forEach(function (L, idx) {
        var m = /^(#{1,3})\s+(.*)$/.exec(L);
        if (m) hs.push('<a class="lv' + m[1].length + '" href="#h-' + idx + '">' +
                       esc(m[2]) + '</a>');
      });
      outline.innerHTML = '<h4>' + esc(root.getAttribute('data-outline')) + '</h4>' +
        (hs.length ? hs.join('') : '<div class="empty">' +
         esc(root.getAttribute('data-outline-empty')) + '</div>');
    }
  }
  var saveTimer = null;
  function save() {
    try {
      localStorage.setItem(KEY, JSON.stringify({ t: titleEl.value, b: bodyEl.value,
                                                 at: Date.now() }));
      if (saveEl) saveEl.textContent = root.getAttribute('data-saved');
    } catch (e) { /* 隐私模式下忽略 */ }
  }
  function scheduleSave() {
    if (saveEl) saveEl.textContent = '…';
    clearTimeout(saveTimer); saveTimer = setTimeout(save, 500);
    stats();
  }
  try {
    var d = JSON.parse(localStorage.getItem(KEY) || 'null');
    if (d && d.t && !titleEl.value) titleEl.value = d.t;
    if (d && d.b && !bodyEl.value) bodyEl.value = d.b;
  } catch (e) {}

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
    var s = bodyEl.selectionStart, lineStart = bodyEl.value.lastIndexOf('\n', s - 1) + 1;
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
  root.addEventListener('click', function (ev) {
    var b = ev.target.closest('[data-md]');
    if (!b) return;
    var a = b.getAttribute('data-md');
    if (a === 'publish') return;           /* 交给原生 submit，不能 preventDefault */
    ev.preventDefault();
    if (a === 'undo') { document.execCommand && document.execCommand('undo'); scheduleSave(); return; }
    if (a === 'redo') { document.execCommand && document.execCommand('redo'); scheduleSave(); return; }
    if (a === 'preview') { setMode('preview'); return; }
    if (a === 'edit') { setMode('edit'); return; }
    if (MAP[a]) {
      if (a === 'quote' || a === 'ul' || a === 'ol' || a === 'task') prefix(MAP[a][0]);
      else wrap(MAP[a][0], MAP[a][1], '');
    }
  });
  function setMode(m) {
    var edit = document.getElementById('rme-editpane');
    if (!edit) return;
    if (m === 'preview') {
      edit.classList.add('md-hidden'); prevEl.classList.remove('md-hidden');
      prevEl.innerHTML = render(bodyEl.value);
    } else {
      prevEl.classList.add('md-hidden'); edit.classList.remove('md-hidden');
    }
    var btns = root.querySelectorAll('[data-mode]');
    Array.prototype.forEach.call(btns, function (x) {
      x.classList.toggle('on', x.getAttribute('data-mode') === m);
    });
  }
  var mobBtns = root.querySelectorAll('[data-md="edit"],[data-md="preview"]');
  Array.prototype.forEach.call(mobBtns, function (x) {
    if (x.getAttribute('data-mode')) return;
  });

  titleEl.addEventListener('input', scheduleSave);
  bodyEl.addEventListener('input', scheduleSave);
  bodyEl.addEventListener('scroll', function () {});
  if (form) form.addEventListener('submit', function () {
    try { localStorage.removeItem(KEY); } catch (e) {}
  });
  /* 手机端编辑/预览 tab */
  var tabs = document.getElementById('rme-mobile-tabs');
  if (tabs) tabs.addEventListener('click', function (ev) {
    var b = ev.target.closest('[data-mode]'); if (!b) return;
    setMode(b.getAttribute('data-mode'));
  });
  stats();
  if (paper) paper.setAttribute('data-ready', '1');
})();
