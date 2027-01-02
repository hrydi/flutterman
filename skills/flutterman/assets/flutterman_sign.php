<?php
/**
 * Signs a Flutterman message after checking it. PHP 5.6 or newer, ext-openssl.
 *
 * Returns the base64 signature, or null when the message must be refused.
 * Pass the raw request body: file_get_contents('php://input').
 *
 * $origin         this web app, e.g. "https://app.example.com" (no trailing slash)
 * $privateKey     PEM text, or "file:///path/outside/the/web/root/private-key.pem"
 * $allowedHashes  optional: lowercase SHA-256 of the documents this user may print
 */
function flutterman_sign(
    $message,
    $origin,
    $privateKey,
    array $allowedCalls = ['printers.list', 'print'],
    $allowedHashes = null
) {
    $parts = is_string($message) ? explode("\n", $message) : [];
    if (count($parts) !== 3 || $parts[0] !== 'FLUTTERMAN-V1') {
        return null;
    }
    $payload = json_decode($parts[2], true);
    if (!is_array($payload)) {
        return null;
    }
    if ($parts[1] === 'AUTH') {
        $allowed = isset($payload['origin']) && $payload['origin'] === $origin;
    } elseif ($parts[1] === 'CALL') {
        $allowed = isset($payload['call']) && in_array($payload['call'], $allowedCalls, true);
        if ($allowed && $allowedHashes !== null) {
            $hashes = isset($payload['attachments']) ? $payload['attachments'] : [];
            $allowed = is_array($hashes);
            foreach ($allowed ? $hashes : [] as $hash) {
                $allowed = $allowed && in_array($hash, $allowedHashes, true);
            }
        }
    } else {
        $allowed = false;
    }
    if (!$allowed || !openssl_sign($message, $signature, $privateKey, OPENSSL_ALGO_SHA256)) {
        return null;
    }
    return base64_encode($signature);
}
