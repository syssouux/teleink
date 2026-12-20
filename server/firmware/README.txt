Mises à jour à distance du firmware (OTA)

Le cadre ne télécharge jamais le fichier directement : le serveur lui donne un
lien api.php signé pour lui et valable une heure. Ce dossier est fermé au web
(.htaccess) — la version famille contient le code d'inscription.

1. Compilez le firmware (augmentez TK_FW_CODE dans firmware/main/version.h).
   Le build signe automatiquement build/teleink.bin avec la clé
   firmware/keys/teleink_signing_key.pem : un cadre refuse toute mise à jour
   qui n'est pas signée avec la même clé que son firmware actuel.
2. Déposez le binaire ici, de préférence sous forme protégée même si
   l'hébergeur ignorait le .htaccess : la ligne
       <?php http_response_code(404); exit; ?>
   suivie d'un retour à la ligne, puis le contenu de teleink.bin, dans un
   fichier « .bin.php » (ex. teleink-e1004-1.3.0.bin.php). Un simple .bin
   marche aussi (protégé par le .htaccess seulement).
3. Décrivez-le dans manifest.php (prioritaire, illisible depuis le web) :
       <?php return ['e1004' => ['code' => 130, 'version' => '1.3.0',
                                 'file' => 'teleink-e1004-1.3.0.bin.php']];
   ou dans manifest.json (modèle : manifest.example.json).

Chaque cadre dont l'option « Mises à jour automatiques » est active installera la
nouvelle version lors de son prochain réveil (bouton « rafraîchir » : tout de
suite). En cas de problème, il revient automatiquement à la version précédente.

Vérification : https://<votre serveur>/firmware/manifest.json, manifest.php et
le fichier du firmware ne doivent rien afficher (erreur 403, 404 ou 500).

Attention : une mise à jour à distance ne change jamais la table de partitions.
Le passage de la version 1.0 à la 1.1 (photos en LittleFS) se fait par USB.
