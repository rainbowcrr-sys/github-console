/* search.js —— 原生 IIFE，读 search-index.json，纯前端全文检索。 */
(function () {
  'use strict';
  var box = document.getElementById('search-results');
  var input = document.getElementById('search-input');
  if (!box || !input) return;
  var idx = [], timer = null;

  function esc(s) {
    return String(s).replace(/[&<>"]/g, function (c) {
      return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c];
    });
  }
  function render(q) {
    q = q.trim().toLowerCase();
    if (!q) { box.innerHTML = '<div class="box-empty">输入关键词开始检索</div>'; return; }
    var hits = idx.filter(function (d) {
      return (d.title + ' ' + d.description + ' ' + (d.tags || []).join(' ') + ' ' + d.text)
        .toLowerCase().indexOf(q) >= 0;
    }).slice(0, 40);
    if (!hits.length) { box.innerHTML = '<div class="box-empty">没有匹配内容</div>'; return; }
    box.innerHTML = hits.map(function (d) {
      return '<div class="box-row"><a class="t" href="' + esc(d.url) + '">' + esc(d.title) + '</a>' +
        '<span class="label">' + esc(d.category) + '</span>' +
        '<span class="m">' + esc(d.date) + '</span></div>';
    }).join('');
  }
  fetch('/docs/search-index.json?v=' + (window.LC_ASSET_V || '1'))
    .then(function (r) { return r.ok ? r.json() : []; })
    .then(function (d) {
      idx = Array.isArray(d) ? d : (d.docs || []);
      var q = new URLSearchParams(location.search).get('q') || '';
      input.value = q; render(q);
    })
    .catch(function () { box.innerHTML = '<div class="box-empty">索引加载失败</div>'; });
  input.addEventListener('input', function () {
    clearTimeout(timer);
    timer = setTimeout(function () { render(input.value); }, 120);
  });
})();
