# Clé de signature du firmware

Les mises à jour à distance (OTA) ne sont acceptées par un cadre que si elles
sont signées avec **la même clé** que le firmware qu'il fait tourner
(RSA-3072, schéma « Secure Boot V2 », sans secure boot matériel : aucun eFuse
n'est brûlé, le cadre reste reflashable par USB).

Le build attend la clé privée ici :

    firmware/keys/teleink_signing_key.pem

Elle n'est **jamais** dans le dépôt (`.gitignore`). Gardez-la secrète et
sauvegardée : sans elle, plus aucune mise à jour à distance n'est possible pour
les cadres déjà installés (il faudra les reflasher par USB).

Pour créer votre clé (un cadre flashé avec les binaires des *Releases* devra
alors être reflashé une fois par USB avec votre propre build) :

    python -m espsecure generate-signing-key --version 2 --scheme rsa3072 keys/teleink_signing_key.pem

Vérifier qu'un binaire est signé :

    python -m espsecure verify-signature --version 2 --keyfile keys/teleink_signing_key.pem build/teleink.bin
