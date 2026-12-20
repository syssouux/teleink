<?php
// page.php — gabarit commun des petites pages web (invitation, téléchargement).

function tk_h($s): string
{
    return htmlspecialchars((string)$s, ENT_QUOTES, 'UTF-8');
}

function tk_page_head(string $title): void
{
    header('Content-Type: text/html; charset=utf-8');
    header('X-Content-Type-Options: nosniff');
    ?><!doctype html>
<html lang="fr">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex">
<title><?= tk_h($title) ?></title>
<style>
  :root { --ink:#1d1b19; --paper:#f6f2ea; --red:#b8322a; --blue:#2952a3; --muted:#6c655c; --card:#fffdf8; --line:#e6dfd3; }
  @media (prefers-color-scheme: dark) { :root { --ink:#f1ece4; --paper:#1b1917; --card:#26231f; --muted:#b3aa9d; --blue:#8fb0ff; --red:#ff8a7a; --line:#3a352f; } }
  * { box-sizing: border-box; }
  body { margin:0; font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif; background:var(--paper); color:var(--ink); }
  main { max-width: 440px; margin: 0 auto; padding: 40px 16px 56px; }
  .brand { display:flex; align-items:center; gap:10px; font-weight:800; font-size:28px; letter-spacing:-.5px; }
  .brand span { color:#c0392b; }
  .bar { display:flex; height:6px; width:120px; margin:14px 0 28px; border-radius:3px; overflow:hidden; }
  .bar i { flex:1; } .bar i:nth-child(1){background:#c0392b} .bar i:nth-child(2){background:#e5c100} .bar i:nth-child(3){background:#2e7d4f} .bar i:nth-child(4){background:#2952a3}
  .card { background:var(--card); border-radius:20px; padding:24px; box-shadow: 0 1px 0 rgba(0,0,0,.04), 0 10px 30px rgba(0,0,0,.06); }
  h1 { font-size:22px; margin:0 0 6px; line-height:1.3; }
  p { line-height:1.5; color:var(--muted); margin: 8px 0; }
  .btn { display:block; text-align:center; text-decoration:none; background:var(--ink); color:var(--paper); padding:16px; border-radius:14px; font-weight:700; margin-top:20px; }
  .btn.alt { background:transparent; color:var(--ink); border:1.5px solid var(--line); }
  .small { font-size:14px; }
  .code { font: 600 15px/1.4 ui-monospace, "SF Mono", Menlo, monospace; letter-spacing:1px; color:var(--ink); }
  .err { color: var(--red); }
  a { color: var(--blue); }
</style>
</head>
<body>
<main>
  <div class="brand"><span aria-hidden="true">❤</span> TeleInk</div>
  <div class="bar"><i></i><i></i><i></i><i></i></div>
  <div class="card">
<?php
}

function tk_page_foot(): void
{
    ?>
  </div>
</main>
</body>
</html>
<?php
}

/** Liens de téléchargement de l'appli : ['android' => url|null, 'ios' => url|null]. */
function tk_app_links(): array
{
    $cfg = tk_config();
    $android = trim((string)($cfg['app_android_url'] ?? ''));
    if ($android === '' && is_file(__DIR__ . '/../app/teleink.apk')) {
        $android = tk_base_url() . '/app/teleink.apk';
    }
    $ios = trim((string)($cfg['app_ios_url'] ?? ''));
    return ['android' => $android !== '' ? $android : null, 'ios' => $ios !== '' ? $ios : null];
}

function tk_ua_platform(): string
{
    $ua = $_SERVER['HTTP_USER_AGENT'] ?? '';
    if (stripos($ua, 'android') !== false) {
        return 'android';
    }
    if (preg_match('/iphone|ipad|ipod/i', $ua)) {
        return 'ios';
    }
    return 'other';
}
