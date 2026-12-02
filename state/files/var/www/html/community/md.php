<?php
declare(strict_types=1);
/* community/md.php —— GitHub 常用 Markdown 子集。
   关键顺序：先整体 h() 转义（原生 HTML 一律变文本），再在转义后的字符串上做标记解析。
   代码块不加高亮、不加行号，纯 CSS；零 JS、零 CDN、零依赖。 */

function md_render(string $src): string {
    /* 1. 原生 HTML 全部转义，用户写的 <?php / <script> 永远只是文字 */
    $s = h($src);
    $s = str_replace("\r\n", "\n", $s);
    $s = str_replace("\r", "\n", $s);

    /* 2. 围栏代码块先抽出来占位，避免内部标记被解析 */
    $blocks = [];
    $s = preg_replace_callback('/```([a-zA-Z0-9_-]*)\n(.*?)\n?```/s',
        function ($m) use (&$blocks) {
            $i = count($blocks);
            $blocks[] = '<pre class="md-pre"><code>' . $m[2] . '</code></pre>';
            return "\x00BLK$i\x00";
        }, $s) ?? $s;

    /* 3. 行内代码先占位 */
    $codes = [];
    $s = preg_replace_callback('/`([^`\n]+)`/',
        function ($m) use (&$codes) {
            $i = count($codes);
            $codes[] = '<code class="md-code">' . $m[1] . '</code>';
            return "\x00CODE$i\x00";
        }, $s) ?? $s;

    /* 4. 外链图片（只许 https 外链） */
    $s = preg_replace('/!\[([^\]]*)\]\((https:\/\/[^\s\)]+)\)/',
                      '<img class="md-img" alt="$1" src="$2" loading="lazy">', $s) ?? $s;
    /* 5. 链接 */
    $s = preg_replace('/\[([^\]]+)\]\((https?:\/\/[^\s\)]+)\)/',
                      '<a class="md-link" href="$2" rel="nofollow noopener">$1</a>', $s) ?? $s;

    /* 6. 逐行块级解析 */
    $lines = explode("\n", $s);
    $out = [];
    $inUl = false; $inOl = false; $inQuote = false; $inTable = false;
    $closeLists = function () use (&$out, &$inUl, &$inOl) {
        if ($inUl) { $out[] = '</ul>'; $inUl = false; }
        if ($inOl) { $out[] = '</ol>'; $inOl = false; }
    };
    $closeQuote = function () use (&$out, &$inQuote) {
        if ($inQuote) { $out[] = '</blockquote>'; $inQuote = false; }
    };
    $inline = function (string $x): string {
        $x = preg_replace('/\*\*\*([^*]+)\*\*\*/', '<strong><em>$1</em></strong>', $x) ?? $x;
        $x = preg_replace('/\*\*([^*]+)\*\*/', '<strong>$1</strong>', $x) ?? $x;
        $x = preg_replace('/(?<!\*)\*([^*\n]+)\*(?!\*)/', '<em>$1</em>', $x) ?? $x;
        $x = preg_replace('/~~([^~]+)~~/', '<del>$1</del>', $x) ?? $x;
        /* @用户名 高亮，不生成脚本 */
        $x = preg_replace('/(^|[\s(])@([a-z0-9_-]{1,32})/i',
                          '$1<a class="md-link" href="/u/$2">@$2</a>', $x) ?? $x;
        return $x;
    };
    foreach ($lines as $ln) {
        /* 表格：| a | b | 形式，第二行分隔线 */
        if (preg_match('/^\s*\|(.+)\|\s*$/', $ln, $tm)) {
            $cells = array_map('trim', explode('|', trim($tm[1], '|')));
            $isSep = true;
            foreach ($cells as $c) { if (!preg_match('/^:?-{2,}:?$/', $c)) { $isSep = false; break; } }
            if ($isSep) continue;
            if (!$inTable) { $closeLists(); $closeQuote(); $out[] = '<table class="md-table"><tbody>'; $inTable = true; }
            $out[] = '<tr>' . implode('', array_map(
                fn($c) => '<td>' . $inline($c) . '</td>', $cells)) . '</tr>';
            continue;
        } elseif ($inTable) { $out[] = '</tbody></table>'; $inTable = false; }

        if (preg_match('/^&gt;\s?(.*)$/', $ln, $qm)) {
            $closeLists();
            if (!$inQuote) { $out[] = '<blockquote class="md-quote">'; $inQuote = true; }
            $out[] = '<p>' . $inline($qm[1]) . '</p>';
            continue;
        } else { $closeQuote(); }

        if (preg_match('/^\s*[-*+]\s+\[([ xX])\]\s+(.*)$/', $ln, $mm)) {
            $closeLists();
            $ck = strtolower($mm[1]) === 'x' ? ' checked' : '';
            $out[] = '<div class="md-task"><span class="md-box' . $ck . '"></span>' .
                     $inline($mm[2]) . '</div>';
            continue;
        }
        if (preg_match('/^\s*[-*+]\s+(.*)$/', $ln, $mm)) {
            if ($inOl) { $out[] = '</ol>'; $inOl = false; }
            if (!$inUl) { $out[] = '<ul class="md-ul">'; $inUl = true; }
            $out[] = '<li>' . $inline($mm[1]) . '</li>';
            continue;
        }
        if (preg_match('/^\s*\d+[.)]\s+(.*)$/', $ln, $mm)) {
            if ($inUl) { $out[] = '</ul>'; $inUl = false; }
            if (!$inOl) { $out[] = '<ol class="md-ol">'; $inOl = true; }
            $out[] = '<li>' . $inline($mm[1]) . '</li>';
            continue;
        }
        $closeLists();
        if (preg_match('/^\s*(-{3,}|\*{3,}|_{3,})\s*$/', $ln)) { $out[] = '<hr class="md-hr">'; continue; }
        if (preg_match('/^(#{1,6})\s+(.*)$/', $ln, $hm)) {
            $lv = strlen($hm[1]);
            $out[] = '<h' . $lv . ' class="md-h">' . $inline($hm[2]) . '</h' . $lv . '>';
            continue;
        }
        if (trim($ln) === '') { $out[] = ''; continue; }
        $out[] = '<p class="md-p">' . $inline($ln) . '</p>';
    }
    $closeLists(); $closeQuote();
    if ($inTable) $out[] = '</tbody></table>';
    $html = implode("\n", $out);

    /* 7. 还原代码块与行内代码占位 */
    foreach ($codes as $i => $v)  $html = str_replace("\x00CODE$i\x00", $v, $html);
    foreach ($blocks as $i => $v) $html = str_replace("\x00BLK$i\x00", $v, $html);
    return '<div class="md-body">' . $html . '</div>';
}

function md_excerpt(string $src, int $n = 140): string {
    $s = preg_replace('/```.*?```/s', ' ', $src) ?? $src;
    $s = preg_replace('/[#*>`~\[\]()!|_]/', ' ', $s) ?? $s;
    $s = trim(preg_replace('/\s+/u', ' ', $s) ?? $s);
    if (function_exists('mb_substr')) return mb_substr($s, 0, $n) . (mb_strlen($s) > $n ? '…' : '');
    return substr($s, 0, $n);
}
