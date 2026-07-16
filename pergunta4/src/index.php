<?php
// index.php de teste: confirma que Nginx -> PHP-FPM -> MariaDB estao ligados.

$dbHost = getenv('DB_HOST') ?: 'mariadb';
$dbName = getenv('DB_NAME') ?: 'appdb';
$dbUser = getenv('DB_USER') ?: 'appuser';
$dbPass = getenv('DB_PASSWORD') ?: 'apppassword';

echo "<h1>Ambiente de desenvolvimento OK</h1>";

try {
    $pdo = new PDO("mysql:host={$dbHost};dbname={$dbName};charset=utf8mb4", $dbUser, $dbPass);
    echo "<p>Conexao com MariaDB ({$dbHost}): <strong>OK</strong></p>";
} catch (PDOException $e) {
    echo "<p>Conexao com MariaDB: <strong>FALHOU</strong> - " . htmlspecialchars($e->getMessage()) . "</p>";
}

echo "<hr>";
phpinfo();
