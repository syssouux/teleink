<?php
// config.php — réglages du serveur TeleInk. Adaptez-les puis envoyez le dossier
// complet sur votre hébergement (free.fr, OVH, Raspberry Pi…).

return [
    // URL publique du dossier contenant api.php, sans "/" final.
    // Laisser vide pour la détection automatique (fonctionne dans la plupart des cas ;
    // chez Free, l'adresse HTTPS <login>.pages-perso.free.fr est toujours donnée,
    // même si la page a été ouverte par l'ancienne adresse <login>.free.fr).
    // Sinon, ex. 'https://monsite.pages-perso.free.fr/teleink'.
    'base_url' => '',

    // Dossier de stockage. Par défaut "data" à côté de ce fichier (protégé par
    // .htaccess et par des fichiers .php inexécutables). Si votre hébergeur le
    // permet, placez-le hors de la racine web, ex. '/home/moi/teleink-data'.
    'data_dir' => __DIR__ . '/data',

    // Fuseau et heure de rafraîchissement proposés pour un nouveau cadre
    'default_timezone' => 'Europe/Paris',
    'default_refresh_time' => '07:00',

    // Téléchargement de l'appli (page app.php, et petit QR code de l'écran de
    // configuration du cadre). Vide = rien à proposer pour cette plateforme ;
    // pour Android, un fichier app/teleink.apk déposé sur le serveur suffit.
    'app_android_url' => '',          // ex. lien du test interne Google Play (« Copier le lien »)
    'app_ios_url' => '',              // ex. lien App Store ou TestFlight
    // Identifiant de l'appli Android (flutter create --org fr.pictureink) : sert à
    // ouvrir l'appli directement depuis un lien d'invitation.
    'app_android_package' => 'fr.pictureink.teleink',

    // Code d'inscription : si rempli, seuls les cadres flashés avec la version
    // « famille » du firmware (même code dans firmware/sdkconfig.famille)
    // peuvent s'inscrire sur ce serveur ; les cadres déjà inscrits ne sont pas
    // concernés. Vide = serveur ouvert à tout cadre qui connaît son adresse.
    // À garder privé : ne publiez pas ce fichier avec le code.
    'register_code' => '',

    // Photos signalées depuis l'appli : page admin.php, ouverte avec cette clé
    // (vide = page désactivée). À garder privée, comme register_code.
    'admin_token' => '',
    // Adresse prévenue à chaque signalement (vide = pas d'e-mail ; la page
    // admin.php suffit). L'envoi passe par la fonction mail() de l'hébergeur.
    'report_email' => '',

    // Taille maximale des fichiers envoyés par l'appli, en Ko. Une photo tramée
    // pèse 150 à 450 Ko par version (portrait, paysage) et ne dépasse jamais
    // ≈ 630 Ko ; la vignette JPEG, 50 à 120 Ko. Un envoi plus gros est refusé
    // d'emblée (413), avant d'être enregistré.
    'max_photo_kb' => 700,
    'max_thumb_kb' => 250,

    // Limites par connexion (adresse IP), contre les abus si l'adresse du
    // serveur circule : [nombre, période en secondes] ; [0, 0] = pas de limite.
    // Les adresses ne sont pas enregistrées, seulement une empreinte oubliée en
    // fin de période. Attention : en 4G/5G, plusieurs abonnés peuvent partager
    // la même adresse.
    'limit_new_frames' => [5, 86400],    // nouveaux cadres enregistrés par jour
    'limit_uploads' => [500, 86400],     // photos envoyées par jour (tous cadres)
    'limit_admin_fail' => [10, 3600],    // mauvaises clés sur admin.php par heure

    // Nombre maximal de photos en attente (pile) par cadre
    'max_queue' => 100,

    // Nombre maximal de photos dans le carrousel. La flash interne du cadre en
    // garde environ 90 ; avec une carte microSD, des milliers. Au-delà, la plus
    // ancienne laisse sa place. Si tout ne tient pas dans le cadre, il garde
    // de lui-même les plus récentes. Chaque photo occupe ≈ 0,7 Mo sur le serveur.
    'carousel_max' => 80,
    'carousel_max_sd' => 1000,

    // Palette perçue du panneau Spectra 6 (RVB réellement affichés). L'appli
    // l'utilise pour le tramage ; vous pouvez l'affiner en photographiant vos
    // aplats de couleur. Valeurs mesurées par aitjcize/esp32-photoframe (MIT).
    'palette' => [
        'black' => [2, 2, 2],
        'white' => [190, 200, 200],
        'yellow' => [205, 202, 0],
        'red' => [135, 19, 0],
        'blue' => [5, 64, 158],
        'green' => [39, 102, 60],
    ],
];
