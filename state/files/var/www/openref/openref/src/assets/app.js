/* app.js —— 原生 IIFE，零依赖。主题 / 账号状态 / 收藏 / 引用 / 版本时间线。 */
(function () {
  'use strict';
  var THEME_KEY = 'lc-theme';

  function theme() {
    try { return localStorage.getItem(THEME_KEY) || 'light'; } catch (e) { return 'light'; }
  }
  function setTheme(v) {
    document.documentElement.setAttribute('data-theme', v);
    try { localStorage.setItem(THEME_KEY, v); } catch (e) {}
  }
  setTheme(theme());
  var icon = document.querySelector('.site-icon[title="外观"]');
  if (icon) icon.addEventListener('click', function (e) {
    e.preventDefault();
    setTheme(theme() === 'dark' ? 'light' : 'dark');
  });

  /* 账号状态：静态页不掺 PHP，靠只读接口补顶栏 */
  var acc = document.getElementById('site-account');
  if (acc) {
    fetch('/api/whoami', { credentials: 'same-origin' })
      .then(function (r) { return r.ok ? r.json() : null; })
      .then(function (d) {
        if (!d || !d.user) return;
        var n = String(d.user);
        acc.innerHTML = '<a class="me-chip" href="/u/' + encodeURIComponent(n) + '">' +
          '<span class="ava" style="background:' + (d.color || '#6e40c9') + '">' +
          n.charAt(0).toUpperCase() + '</span>' + n + '</a>';
      })
      .catch(function () {});
  }

  /* 收藏：官方文档唯一允许的互动；服务端 .d 存储，随加密包换 VM 保留 */
  var bar = document.querySelector('.doc-actions');
  if (bar) {
    var id = bar.getAttribute('data-doc-id');
    var btn = document.getElementById('fav-btn');
    var txt = document.getElementById('fav-text');
    var esc = function (s) { return String(s).replace(/[&<>"]/g, function (c) {
      return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]; }); };

    function paint(on) {
      btn.setAttribute('aria-pressed', on ? 'true' : 'false');
      txt.textContent = on ? '已收藏' : '收藏';
    }
    fetch('/api/fav?obj=' + encodeURIComponent(id), { credentials: 'same-origin' })
      .then(function (r) { return r.ok ? r.json() : null; })
      .then(function (d) { if (d && d.ok) paint(!!d.on); })
      .catch(function () {});

    btn.addEventListener('click', function () {
      var on = btn.getAttribute('aria-pressed') === 'true';
      var fd = new FormData();
      fd.append('obj', id);
      fd.append('do', on ? 'off' : 'on');
      fetch('/api/fav', { method: 'POST', body: fd, credentials: 'same-origin' })
        .then(function (r) { return r.ok ? r.json() : null; })
        .then(function (d) {
          if (!d || !d.ok) { txt.textContent = '登录后收藏'; return; }
          paint(!!d.on);
        })
        .catch(function () { txt.textContent = '稍后重试'; });
    });

    /* 引用：把标题 + URL + 选中文本做成引用块，不落评论 */
    var qbox = document.getElementById('quote-box');
    var qtext = document.getElementById('quote-text');
    document.getElementById('quote-btn').addEventListener('click', function () {
      var sel = (window.getSelection ? String(window.getSelection()) : '').trim();
      var t = bar.getAttribute('data-doc-title');
      var u = location.origin + bar.getAttribute('data-doc-url');
      qtext.value = '> 引用自官方文档 [' + t + '](' + u + ')' +
        (sel ? '\n> ' + sel.replace(/\n/g, '\n> ') : '');
      qbox.hidden = false;
      qbox.scrollIntoView({ behavior: 'smooth', block: 'nearest' });
    });
    document.getElementById('quote-copy').addEventListener('click', function () {
      qtext.select();
      try { document.execCommand('copy'); this.textContent = '已复制'; } catch (e) {}
      var self = this;
      setTimeout(function () { self.textContent = '复制'; }, 1500);
    });
    document.getElementById('quote-close').addEventListener('click', function () {
      qbox.hidden = true;
    });
  }

  /* 版本组：点时间线只换正文，地址栏不变 */
  var vbtns = document.querySelectorAll('.version-list button');
  Array.prototype.forEach.call(vbtns, function (b) {
    b.addEventListener('click', function () {
      Array.prototype.forEach.call(vbtns, function (x) { x.classList.remove('on'); });
      b.classList.add('on');
      var panes = document.querySelectorAll('.version-pane');
      Array.prototype.forEach.call(panes, function (p) { p.classList.remove('on'); });
      var target = document.getElementById('vp-' + b.getAttribute('data-v'));
      if (target) target.classList.add('on');
    });
  });
})();
