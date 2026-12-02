<?php
declare(strict_types=1);
require __DIR__ . '/lib.php';
clear_sid();
header('Location: index.php', true, 302);
exit;
