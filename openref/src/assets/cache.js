/* cache.js —— 原生 IIFE。仅在 HTTPS 下注册根路径 /sw.js。 */
(function () {
  'use strict';
  if (!('serviceWorker' in navigator)) return;
  if (location.protocol !== 'https:') return;   // HTTP 下缓存按钮失效但不影响浏览
  window.addEventListener('load', function () {
    navigator.serviceWorker.register('/sw.js', { scope: '/' })
      .catch(function () {});
  });
  var btn = document.getElementById('cache-btn');
  if (btn) btn.addEventListener('click', function () {
    if (!navigator.serviceWorker.controller) { btn.textContent = '缓存未就绪'; return; }
    navigator.serviceWorker.controller.postMessage({ type: 'CACHE_DOCS' });
    btn.textContent = '已缓存本站';
  });
})();
