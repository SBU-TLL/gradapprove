<?php
// Debug helper: dumps $_SERVER. Restricted to local DDEV — must never be exposed in
// production, where it would leak server paths and environment variables (incl. secrets).
if (!getenv('IS_DDEV_PROJECT')) {
    http_response_code(403);
    exit('Disabled outside local development.');
}
header('Content-Type: text/plain');
print_r($_SERVER);
