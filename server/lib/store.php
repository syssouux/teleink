<?php
// store.php — stockage d'un cadre dans des fichiers (pas de base de données).
//
//   data/screens/<ID>/screen.php      état JSON, précédé d'un garde PHP qui
//                                     empêche toute lecture directe par le web
//   data/screens/<ID>/<img>_p.z       image prête pour le panneau en portrait
//   data/screens/<ID>/<img>_l.z       … et en paysage (4 bits/pixel, deflate brut)
//   data/screens/<ID>/<img>_t.jpg     vignette pour l'appli
//
// Chaque modification se fait sous verrou exclusif (flock) : l'appli et le cadre
// peuvent écrire en même temps sans corrompre l'état.

const TK_GUARD = "<?php http_response_code(404); exit; ?>\n";

class TkScreenStore
{
    /** @var resource|null */
    private $lock = null;
    public $id;
    public $dir;

    public function __construct(string $id)
    {
        $this->id = $id;
        $this->dir = tk_config()['data_dir'] . '/screens/' . $id;
    }

    public function exists(): bool
    {
        return is_file($this->dir . '/screen.php');
    }

    public function lock(): void
    {
        if (!is_dir($this->dir)) {
            @mkdir($this->dir, 0700, true);
        }
        $this->lock = fopen($this->dir . '/.lock', 'c');
        if (!$this->lock || !flock($this->lock, LOCK_EX)) {
            tk_error('Verrou indisponible', 503, 'busy');
        }
    }

    public function unlock(): void
    {
        if ($this->lock) {
            flock($this->lock, LOCK_UN);
            fclose($this->lock);
            $this->lock = null;
        }
    }

    public function load(): ?array
    {
        $raw = @file_get_contents($this->dir . '/screen.php');
        if ($raw === false) {
            return null;
        }
        if (strpos($raw, TK_GUARD) === 0) {
            $raw = substr($raw, strlen(TK_GUARD));
        }
        $data = json_decode($raw, true);
        return is_array($data) ? tk_upgrade_screen($data) : null;
    }

    public function save(array $screen): void
    {
        if (!is_dir($this->dir)) {
            @mkdir($this->dir, 0700, true);
        }
        $tmp = $this->dir . '/screen.php.tmp';
        $json = json_encode($screen, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES | JSON_PRETTY_PRINT);
        if (file_put_contents($tmp, TK_GUARD . $json) === false || !rename($tmp, $this->dir . '/screen.php')) {
            tk_error("Écriture impossible dans le dossier de données", 500, 'storage');
        }
    }

    /** Supprime le cadre et tous ses fichiers (remise à zéro). À appeler verrouillé. */
    public function destroy(): void
    {
        foreach (glob($this->dir . '/*') ?: [] as $f) {
            if (is_file($f)) {
                @unlink($f);
            }
        }
        $this->unlock();
        @unlink($this->dir . '/.lock');
        @rmdir($this->dir);
    }

    public function file(string $imageId, string $suffix): string
    {
        return $this->dir . '/' . $imageId . $suffix;
    }

    public function deleteImageFiles(string $imageId): void
    {
        foreach (['_p.z', '_l.z', '_t.jpg'] as $suf) {
            $f = $this->file($imageId, $suf);
            if (is_file($f)) {
                @unlink($f);
            }
        }
    }
}

/** Réglages d'un nouveau cadre (et valeurs par défaut des réglages ajoutés depuis). */
function tk_default_settings(): array
{
    $cfg = tk_config();
    return [
        'name' => 'Mon cadre',
        'rotation' => 0,
        'refresh_time' => $cfg['default_refresh_time'],
        'timezone' => $cfg['default_timezone'],
        'carousel' => true,
        'carousel_order' => 'sequential',
        'carousel_every' => 1440,   // minutes entre deux photos du carrousel (6 h au moins)
        'battery_icon' => 'low',
        'ota' => true,
        // Bandeau blanc en bas de l'écran
        'show_date' => false,
        'show_caption' => true,     // message envoyé avec la photo
        'weather' => false,
        'weather_lat' => null,
        'weather_lon' => null,
        'weather_place' => '',
    ];
}

function tk_default_state(): array
{
    return [
        'current' => null,
        'shown_key' => '',
        'last_change_at' => 0,
        'next_daily_at' => 0,
        'pending' => null,
        'show_req' => null,      // photo du carrousel à afficher (« Afficher sur le cadre ») : {id, t, by}
        'last_sync_at' => 0,
        'next_wake_at' => 0,
        'battery_mv' => null,
        'battery_pct' => null,
        'plugged' => false,
        'charging' => false,
        'rssi' => null,
        'fails' => 0,
        'last_reason' => '',
        // Mémoire des photos du cadre (déclarée à chaque synchronisation)
        'storage' => ['medium' => 'flash', 'sd' => 'none', 'count' => 0, 'total_mb' => 0, 'used_mb' => 0],
        'sd_format_req' => 0,       // formatage de la carte SD demandé (horodatage)
    ];
}

function tk_default_screen(string $id, string $keyHash, array $hw): array
{
    $settings = tk_default_settings();
    if (!empty($hw['name'])) {
        $settings['name'] = $hw['name'];
    }
    return [
        'id' => $id,
        'key_hash' => $keyHash,
        'model' => $hw['model'] ?? 'e1004',
        'w' => (int)($hw['w'] ?? 1200),
        'h' => (int)($hw['h'] ?? 1600),
        'fw' => $hw['fw'] ?? '',
        'fw_code' => (int)($hw['fw_code'] ?? 0),
        'created_at' => tk_now(),
        'settings' => $settings,
        'owners' => [],   // empreintes des téléphones qui ont configuré le cadre
        'blocked' => [],  // expéditeurs bloqués par le propriétaire [{by, name, t}]
        'images' => [],
        'queue' => [],
        'carousel' => [],
        'state' => tk_default_state(),
    ];
}

/** Complète un cadre enregistré par une version précédente du serveur. */
function tk_upgrade_screen(array $screen): array
{
    $screen['settings'] = array_merge(tk_default_settings(), $screen['settings'] ?? []);
    $screen['state'] = array_merge(tk_default_state(), $screen['state'] ?? []);
    $every = (int)$screen['settings']['carousel_every'];
    if (!in_array($every, TK_CAROUSEL_EVERY, true)) {
        // anciens rythmes (1 h, 3 h) : 6 h au moins désormais
        $screen['settings']['carousel_every'] = max(360, min(10080, $every));
        if (!in_array($screen['settings']['carousel_every'], TK_CAROUSEL_EVERY, true)) {
            $screen['settings']['carousel_every'] = 1440;
        }
    }
    foreach (['owners', 'images', 'queue', 'carousel', 'blocked'] as $k) {
        if (!isset($screen[$k]) || !is_array($screen[$k])) {
            $screen[$k] = [];
        }
    }
    return $screen;
}
