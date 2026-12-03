<?php
declare(strict_types=1);
/* 只读/收藏接口，供纯静态官方文档页调用。
   收藏表 favorites.d 在 /var/www/community-data，随加密保险箱同步，换 VM 不丢。 */

function api_json($d, int $code = 200): void {
    http_response_code($code);
    header('Content-Type: application/json; charset=utf-8');
    header('Cache-Control: no-store');
    echo json_encode($d, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
    exit;
}

function api_whoami(): void {
    global $ME;
    $d = ['ok' => true, 'user' => $ME];
    if ($ME !== null) $d['color'] = avatar($ME);
    api_json($d);
}

/** 收藏：官方文档唯一允许的互动。GET 查状态，POST 切换。
    匿名一律不写、不报错，前端提示登录后收藏。 */
function api_fav(): void {
    global $ME, $FAV_F;
    $obj = (string)($_GET['obj'] ?? $_POST['obj'] ?? '');
    if ($obj === '' || !preg_match('/^[A-Za-z0-9_\/-]{1,120}$/', $obj)) api_json(['ok'=>false], 400);
    $fav = D($FAV_F);
    if ($_SERVER['REQUEST_METHOD'] === 'POST') {
        if ($ME === null || !can_interact()) api_json(['ok'=>false, 'need_login'=>true], 401);
        $do = (string)($_POST['do'] ?? 'on');
        $key = $ME . '|' . $obj;
        if ($do === 'off') unset($fav[$key]);
        else $fav[$key] = ['at'=>time(), 'obj'=>$obj];
        W($FAV_F, $fav);
        api_json(['ok'=>true, 'on'=>isset($fav[$key])]);
    }
    $on = $ME !== null && isset($fav[$ME . '|' . $obj]);
    api_json(['ok'=>true, 'on'=>$on, 'user'=>$ME]);
}
