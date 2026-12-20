Mises à jour à distance du firmware (OTA)

1. Compilez le firmware (augmentez TK_FW_CODE dans firmware/main/version.h).
   Le build signe automatiquement build/teleink.bin avec la clé
   firmware/keys/teleink_signing_key.pem : un cadre refuse toute mise à jour
   qui n'est pas signée avec la même clé que son firmware actuel.
2. Copiez build/teleink.bin ici sous un nom explicite, ex. teleink-e1004-1.1.1.bin
3. Renommez manifest.example.json en manifest.json et indiquez le code et le fichier.

Chaque cadre dont l'option « Mises à jour automatiques » est active installera la
nouvelle version lors de son prochain réveil. En cas de problème, il revient
automatiquement à la version précédente.

Attention : une mise à jour à distance ne change jamais la table de partitions.
Le passage de la version 1.0 à la 1.1 (photos en LittleFS) se fait par USB.
