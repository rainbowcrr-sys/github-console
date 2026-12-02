<?php
declare(strict_types=1);
require __DIR__ . '/lib.php';
head(t('home'));
echo '<h1>' . h(t('home')) . '</h1>';
echo '<p>' . h(t('empty_list')) . '</p>';
