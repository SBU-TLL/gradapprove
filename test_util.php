<?php
require_once 'vendor/autoload.php';
require_once 'util.php';

$util = new Util();

$columnName= $util->numberToColumnName(18000);

echo "$columnName";