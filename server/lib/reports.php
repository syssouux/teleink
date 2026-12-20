<?php
// reports.php — journal des photos signalées depuis l'appli, traité par
// l'administrateur du serveur (admin.php).
//
//   data/reports.php   [{id, t, screen, img, reason, note, sender, caption, status, done_at}]
//   status : open (à traiter), removed (photo retirée), dismissed (rien à faire)

const TK_REPORT_REASONS = ['inappropriate', 'privacy', 'other'];
const TK_REPORT_LABELS = [
    'inappropriate' => 'Contenu choquant ou inapproprié',
    'privacy' => 'Atteinte à la vie privée',
    'other' => 'Autre raison',
];

function tk_report_path(): string
{
    return tk_config()['data_dir'] . '/reports.php';
}

/** Ouvre le journal sous verrou ; appeler ensuite tk_report_close(). */
function tk_report_open()
{
    $lock = @fopen(tk_config()['data_dir'] . '/reports.lock', 'c');
    if ($lock) {
        flock($lock, LOCK_EX);
    }
    return $lock;
}

function tk_report_close($lock): void
{
    if ($lock) {
        flock($lock, LOCK_UN);
        fclose($lock);
    }
}

function tk_report_read(): array
{
    $raw = @file_get_contents(tk_report_path());
    if (!is_string($raw)) {
        return [];
    }
    if (strpos($raw, TK_GUARD) === 0) {
        $raw = substr($raw, strlen(TK_GUARD));
    }
    $all = json_decode($raw, true);
    return is_array($all) ? $all : [];
}

function tk_report_write(array $all): void
{
    $tmp = tk_report_path() . '.tmp';
    if (@file_put_contents($tmp, TK_GUARD . json_encode(array_values($all), JSON_UNESCAPED_UNICODE)) !== false) {
        @rename($tmp, tk_report_path());
    }
}

/** Ajoute un signalement (les plus récents en tête, 500 au plus) et prévient l'administrateur. */
function tk_report_log_add(array $entry): void
{
    $lock = tk_report_open();
    $all = tk_report_read();
    array_unshift($all, $entry);
    tk_report_write(array_slice($all, 0, 500));
    tk_report_close($lock);

    $to = trim((string)(tk_config()['report_email'] ?? ''));
    if ($to !== '' && function_exists('mail')) {
        $body = "Une photo a été signalée sur le cadre {$entry['screen']}.\n\n"
            . 'Raison : ' . (TK_REPORT_LABELS[$entry['reason']] ?? $entry['reason']) . "\n"
            . ($entry['note'] !== '' ? "Précision : {$entry['note']}\n" : '')
            . "\nPour la traiter : " . tk_base_url() . "/admin.php\n";
        @mail($to, 'TeleInk : photo signalée', $body,
            "Content-Type: text/plain; charset=utf-8\r\nContent-Transfer-Encoding: 8bit");
    }
}

/** Change l'état d'un signalement (et de ceux qui visent la même photo). */
function tk_report_set_status(string $screen, string $img, string $status): void
{
    $lock = tk_report_open();
    $all = tk_report_read();
    foreach ($all as &$r) {
        if (($r['screen'] ?? '') === $screen && ($r['img'] ?? '') === $img && ($r['status'] ?? '') === 'open') {
            $r['status'] = $status;
            $r['done_at'] = tk_now();
        }
    }
    unset($r);
    tk_report_write($all);
    tk_report_close($lock);
}
