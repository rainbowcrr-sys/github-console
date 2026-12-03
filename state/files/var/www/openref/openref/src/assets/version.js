/* version.js —— 原生 IIFE。暴露构建版本，供 search.js 做索引 bust。 */
(function () {
  'use strict';
  window.LC_ASSET_V = document.querySelector('link[rel="stylesheet"]')
    ? (new URL(document.querySelector('link[rel="stylesheet"]').href)).searchParams.get('v') || '1'
    : '1';
})();
