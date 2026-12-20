#!/usr/bin/env python3
"""Tests de bout en bout de l'API TeleInk.

Lance le serveur intégré de PHP sur un dossier de données temporaire, puis
simule un cadre (enregistrement, synchronisations, accusés), son propriétaire
et un invité (envoi de photos, réglages, pile, carrousel, suppression, partage).

    python3 tests/test_api.py

Prérequis : php (7.4+) dans le PATH, Python 3 avec Pillow (pip install pillow).
"""
import io
import json
import os
import random
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid
import zlib

from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PORT = 18000 + random.randint(0, 999)
BASE = f"http://127.0.0.1:{PORT}"
SID = "7KQ2MXH9WD"
KEY = "0123456789abcdef0123456789abcdef"     # secret du cadre
OWNER = "a1" * 16                            # appli du propriétaire (a configuré le cadre)
GUEST = "b2" * 16                            # appli d'un invité
W, H = 1200, 1600
BIN_SIZE = W * H // 2

failures = 0
TMP = None
CFG_PATH = None


def write_cfg(extra=""):
    with open(CFG_PATH, "w") as f:
        f.write("<?php $c = require '%s/config.php'; $c['data_dir'] = '%s/data'; $c['test_mode'] = true; "
                "$c['register_code'] = ''; $c['admin_token'] = ''; $c['report_email'] = ''; %s return $c;\n"
                % (ROOT, TMP, extra))


def check(cond, msg):
    global failures
    if cond:
        print("  ok  ", msg)
    else:
        failures += 1
        print("  ÉCHEC", msg)


def req(method, path, body=None, headers=None, raw=False, app=None):
    data = None
    hdrs = dict(headers or {})
    if app:
        hdrs["X-TeleInk-App"] = app
    if isinstance(body, (dict, list)):
        data = json.dumps(body).encode()
        hdrs["Content-Type"] = "application/json"
    elif isinstance(body, bytes):
        data = body
    r = urllib.request.Request(BASE + path, data=data, method=method, headers=hdrs)
    try:
        with urllib.request.urlopen(r, timeout=20) as resp:
            content = resp.read()
            status = resp.status
    except urllib.error.HTTPError as e:
        content = e.read()
        status = e.code
    if raw:
        return status, content
    try:
        return status, json.loads(content.decode())
    except Exception:
        return status, {"_raw": content[:200]}


def dev_headers(now=None):
    h = {"X-TeleInk-Id": SID, "X-TeleInk-Key": KEY}
    if now is not None:
        h["X-TeleInk-Test-Now"] = str(int(now))
    return h


def multipart(fields, files):
    boundary = uuid.uuid4().hex
    out = io.BytesIO()
    for k, v in fields.items():
        out.write(f"--{boundary}\r\nContent-Disposition: form-data; name=\"{k}\"\r\n\r\n{v}\r\n".encode())
    for k, (fname, content, ctype) in files.items():
        out.write(
            f"--{boundary}\r\nContent-Disposition: form-data; name=\"{k}\"; filename=\"{fname}\"\r\n"
            f"Content-Type: {ctype}\r\n\r\n".encode())
        out.write(content)
        out.write(b"\r\n")
    out.write(f"--{boundary}--\r\n".encode())
    return out.getvalue(), {"Content-Type": f"multipart/form-data; boundary={boundary}"}


def jpeg(color, size=(120, 160)):
    b = io.BytesIO()
    Image.new("RGB", size, color).save(b, "JPEG", quality=80)
    return b.getvalue()


def deflate(raw):
    c = zlib.compressobj(6, zlib.DEFLATED, -15)
    return c.compress(raw) + c.flush()


def panel(seed):
    rnd = random.Random(seed)
    return bytes(rnd.getrandbits(8) for _ in range(256)) * (BIN_SIZE // 256)


def upload(app=GUEST, sender="Léa", dest="queue", now=None, caption=None):
    raw = panel(random.random())
    zp, zl = deflate(raw), deflate(raw[::-1])
    fields = {"sender": sender, "dest": dest}
    if caption is not None:
        fields["caption"] = caption
    body, hdrs = multipart(
        fields,
        {"p": ("p.z", zp, "application/octet-stream"),
         "l": ("l.z", zl, "application/octet-stream"),
         "thumb": ("t.jpg", jpeg((200, 50, 50)), "image/jpeg")})
    if now:
        hdrs["X-TeleInk-Test-Now"] = str(int(now))
    st, js = req("POST", f"/api.php?a=upload&screen={SID}", body, hdrs, app=app)
    return st, js, (zlib.crc32(zp), zlib.crc32(zl))


def sync(reason, now, shown_key="", fails=0, **extra):
    body = {"reason": reason, "mv": 3900, "pct": 72, "plugged": False, "charging": False,
            "rssi": -55, "fw": "1.0.0", "fw_code": 100, "shown_key": shown_key, "fails": fails}
    body.update(extra)
    return req("POST", "/api.php?a=device_sync", body, dev_headers(now))


def item_ids(js):
    return [i[0] for i in js["carousel"]["items"]]


def ack(image, key, now):
    return req("POST", "/api.php?a=device_ack", {"image": image, "show_key": key}, dev_headers(now))


def screen(app=None):
    return req("GET", f"/api.php?a=screen&screen={SID}", app=app)


def update(changes, app=OWNER):
    return req("POST", f"/api.php?a=screen_update&screen={SID}", changes, app=app)


def main():
    global TMP, CFG_PATH
    TMP = tempfile.mkdtemp(prefix="teleink-test-")
    CFG_PATH = os.path.join(TMP, "config.php")
    write_cfg()
    env = dict(os.environ, TELEINK_CONFIG=CFG_PATH)
    srv = subprocess.Popen(["php", "-S", f"127.0.0.1:{PORT}", "-t", ROOT], env=env,
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        for _ in range(50):
            try:
                urllib.request.urlopen(BASE + "/api.php?a=ping", timeout=1)
                break
            except Exception:
                time.sleep(0.1)
        run()
    finally:
        srv.terminate()
        shutil.rmtree(TMP, ignore_errors=True)
    print("\n%s" % ("TOUS LES TESTS PASSENT" if failures == 0 else f"{failures} ÉCHEC(S)"))
    sys.exit(1 if failures else 0)


def run():
    print("Ping et enregistrement")
    st, js = req("GET", "/api.php?a=ping")
    check(st == 200 and js.get("ok"), "ping")
    st, js = req("POST", "/api.php?a=device_register",
                 {"id": SID, "key": KEY, "model": "e1004", "w": W, "h": H, "fw": "1.0.0", "fw_code": 100,
                  "owner": OWNER})
    check(st == 200 and js.get("ok"), "enregistrement du cadre (configuré par le propriétaire)")
    st, js = req("POST", "/api.php?a=device_register", {"id": SID, "key": KEY})
    check(st == 200, "ré-enregistrement avec la même clé accepté")
    st, js = req("POST", "/api.php?a=device_register", {"id": SID, "key": "f" * 32, "owner": GUEST})
    check(st == 409, "même identifiant avec une autre clé refusé (409)")
    st, js = req("POST", "/api.php?a=device_sync", {"reason": "timer"},
                 {"X-TeleInk-Id": SID, "X-TeleInk-Key": "e" * 32})
    check(st == 403, "synchronisation avec une mauvaise clé refusée")
    st, js = req("POST", "/api.php?a=device_sync", {"reason": "timer"},
                 {"X-TeleInk-Id": "ZZZZZZZZZZ", "X-TeleInk-Key": KEY})
    check(st == 401, "cadre inconnu : 401 (le cadre se réenregistre)")

    print("Propriétaire et invités")
    st, js = req("GET", f"/api.php?a=screen&screen={SID[:5].lower()}-{SID[5:].lower()}", app=OWNER)
    check(st == 200 and js["screen"]["id"] == SID, "code saisi en minuscules avec tiret accepté")
    check(js["screen"]["is_owner"] is True, "le téléphone qui a configuré le cadre en est propriétaire")
    st, js = screen(GUEST)
    check(js["screen"]["is_owner"] is False and js["screen"]["has_owner"] is True, "un invité n'est pas propriétaire")
    check("owners" not in json.dumps(js), "les empreintes des propriétaires ne sont pas exposées")
    st, js = update({"name": "Pirate"}, app=GUEST)
    check(st == 403 and js.get("code") == "not_owner", "un invité ne peut pas changer les réglages")
    st, js = update({"name": "Salon de Mamie", "carousel_every": 1440})
    check(st == 200 and js["screen"]["settings"]["name"] == "Salon de Mamie", "le propriétaire règle le cadre")
    st, js = update({"carousel_every": 60})
    check(js["screen"]["settings"]["carousel_every"] == 1440, "carrousel toutes les heures refusé (6 h au moins)")
    st, js = update({"carousel_every": 360})
    check(js["screen"]["settings"]["carousel_every"] == 360, "carrousel toutes les 6 h accepté")
    update({"carousel_every": 1440})
    st, _ = req("GET", "/api.php?a=screen&screen=AAAAAAAAAA")
    check(st == 404, "code inconnu : 404")

    # Lundi 3 novembre 2025, 10:00 à Paris (UTC+1)
    t0 = 1762160400
    next_7h = 1762236000  # mardi 4 novembre 2025 07:00 Paris
    print("Premier réveil : écran d'accueil")
    st, js = sync("boot", t0)
    check(st == 200 and js["show"]["type"] == "welcome", "aucune photo -> écran d'accueil")
    check(abs(js["next_daily_s"] - (next_7h - t0)) <= 1, "prochain créneau = demain 07:00 heure de Paris")
    check(js["carousel"]["items"] == [] and js["variant"] == "p", "carrousel vide, version portrait")
    wkey = js["show"]["key"]
    ack("welcome", wkey, t0 + 50)

    print("Envoi de 3 photos par un invité (pile)")
    ids, crcs = [], []
    for i in range(3):
        st, js, crc = upload(now=t0 + 100 + i)
        check(st == 200 and js["queue_position"] == i, f"photo {i + 1} en position {i} de la pile")
        ids.append(js["image"])
        crcs.append(crc)
    st, js = screen(GUEST)
    check(js["screen"]["queue"] == ids, "ordre de la pile = ordre d'envoi")
    check(all(i["mine"] for i in js["screen"]["images"]), "l'invité voit ses propres photos comme siennes")
    st, js, _ = upload(dest="carousel", now=t0 + 150)
    check(st == 403, "un invité ne peut pas envoyer directement dans le carrousel")
    body, hdrs = multipart({"dest": "queue"}, {"p": ("p.z", deflate(b"x" * 1000), "application/octet-stream"),
                                               "l": ("l.z", deflate(b"x" * 1000), "application/octet-stream"),
                                               "thumb": ("t.jpg", jpeg((0, 0, 0)), "image/jpeg")})
    st, js = req("POST", f"/api.php?a=upload&screen={SID}", body, hdrs, app=GUEST)
    check(st == 422, "image de mauvaise taille refusée")

    print("Bouton : la première photo de la pile")
    st, js = sync("button", t0 + 200, wkey)
    show = js["show"]
    check(show["type"] == "image" and show["id"] == ids[0], "bouton : première photo de la pile")
    check(show["crc32"] == crcs[0][0] and show["url"].endswith("&v=p"),
          "version portrait annoncée (CRC du fichier compressé)")
    st, content = req("GET", show["url"].replace(BASE, ""), headers=dev_headers(), raw=True)
    check(st == 200 and zlib.crc32(content) == crcs[0][0] and len(zlib.decompress(content, -15)) == BIN_SIZE,
          "téléchargement de l'image compressée (960 000 octets une fois décompressée)")
    st, content = req("GET", show["url"].replace(BASE, "") + f"&id={SID}&k={KEY}", raw=True)
    check(st == 200 and zlib.crc32(content) == crcs[0][0], "téléchargement avec identifiants dans l'URL")
    ack(ids[0], show["key"], t0 + 260)
    st, js = screen(GUEST)
    sc = js["screen"]
    check(sc["current"] == ids[0] and sc["queue"] == ids[1:] and sc["carousel"] == [ids[0]],
          "photo 1 affichée puis ajoutée au carrousel, reste 2 dans la pile")

    print("Réveil intermédiaire : le cadre garde sa photo")
    st, js = sync("timer", t0 + 7200, show["key"])
    check(js["show"]["type"] == "carousel" and js["show"]["advance"] is False, "pas de changement avant l'heure")
    check(item_ids(js) == [ids[0]], "le cadre reçoit la liste de son carrousel")
    it = js["carousel"]["items"][0]
    check(len(it) == 3 and it[2] == crcs[0][0], "liste compacte : [id, taille, crc] (sans message)")
    check(js["carousel"]["every_min"] == 1440 and js["carousel"]["enabled"] is True, "rythme du carrousel transmis")

    print("Créneau quotidien : photo suivante de la pile")
    t1 = next_7h - 30  # réveil 30 s en avance : toléré
    st, js = sync("timer", t1, show["key"])
    check(js["show"]["type"] == "image" and js["show"]["id"] == ids[1], "07:00 : photo 2")
    k2 = js["show"]["key"]
    ack(ids[1], k2, t1 + 45)
    st, js = sync("timer", t1 + 120, k2)
    check(js["show"]["type"] == "carousel", "après l'accusé : la photo 2 reste")
    check(abs(js["next_daily_s"] - (next_7h + 86400 - (t1 + 120))) <= 1, "créneau suivant : après-demain 07:00")

    print("Accusé perdu (coupure WiFi après l'affichage)")
    st, js = sync("button", t1 + 3600, k2)
    k3 = js["show"]["key"]
    check(js["show"]["id"] == ids[2], "bouton : photo 3 (dernière de la pile)")
    st, js = sync("timer", t1 + 7200, k3)  # pas d'accusé, mais le cadre déclare l'avoir affichée
    st, js = screen()
    check(js["screen"]["queue"] == [] and js["screen"]["carousel"] == ids, "la photo déclarée affichée quitte la pile")

    print("Pile vide : carrousel géré par le cadre")
    t2 = next_7h + 86400
    st, js = sync("timer", t2, k3)
    check(js["show"]["type"] == "carousel" and js["show"]["advance"] is False, "créneau sans nouvelle photo : carrousel")
    check(item_ids(js) == ids, "carrousel = les 3 photos déjà vues")
    st, js = sync("timer", t2 + 3 * 3600, f"{ids[0]}:p")  # le cadre est passé à la photo 1 hors ligne
    st, js = screen()
    check(js["screen"]["current"] == ids[0], "le serveur apprend la photo affichée par le cadre")
    st, js = sync("button", t2 + 4 * 3600, f"{ids[0]}:p")
    check(js["show"]["type"] == "carousel" and js["show"]["advance"] is True,
          "bouton sans pile : photo suivante du carrousel")

    print("Envoi direct dans le carrousel (propriétaire)")
    st, js, _ = upload(app=OWNER, sender="Alice", dest="carousel", now=t2 + 5 * 3600)
    cid = js["image"]
    check(st == 200 and js["queue_position"] is None, "photo du propriétaire ajoutée au carrousel sans passer par la pile")
    st, js = sync("timer", t2 + 6 * 3600, f"{ids[0]}:p")
    check(item_ids(js)[-1] == cid, "le cadre la reçoit avec son carrousel")
    st, js = screen(OWNER)
    check(not any(i["mine"] for i in js["screen"]["images"] if i["id"] != cid),
          "les photos de l'invité ne sont pas au propriétaire")

    print("Nouvelle photo pendant le carrousel : elle passe avant")
    st, js, _ = upload(now=t2 + 7 * 3600)
    nid = js["image"]
    st, js = screen()
    img = [i for i in js["screen"]["images"] if i["id"] == nid][0]
    check(img["show_at"] == next_7h + 2 * 86400, "date d'affichage estimée : prochain créneau 07:00")
    st, js = sync("timer", next_7h + 2 * 86400, f"{ids[0]}:p")
    check(js["show"]["type"] == "image" and js["show"]["id"] == nid, "créneau : la pile passe avant le carrousel")
    ack(nid, js["show"]["key"], next_7h + 2 * 86400 + 40)

    print("Orientation paysage")
    update({"rotation": 90})
    st, js = sync("timer", next_7h + 2 * 86400 + 3600, f"{nid}:p")
    first = js["carousel"]["items"][0]
    st, content = req("GET", f"/api.php?a=device_image&img={first[0]}&v=l", headers=dev_headers(), raw=True)
    check(js["variant"] == "l" and st == 200 and zlib.crc32(content) == first[2],
          "paysage : le serveur annonce et fournit la version paysage de chaque photo")
    check(len(zlib.decompress(content, -15)) == BIN_SIZE, "version paysage complète")
    update({"rotation": 0})

    print("Suppression")
    st, js = req("POST", f"/api.php?a=image_delete&screen={SID}&img={cid}", app=GUEST)
    check(st == 403, "un invité ne peut pas retirer la photo d'un autre")
    st, js = req("POST", f"/api.php?a=image_delete&screen={SID}&img={nid}", app=GUEST)
    check(st == 200 and all(i["id"] != nid for i in js["screen"]["images"]), "un invité retire sa propre photo")
    st, js = sync("timer", next_7h + 2 * 86400 + 7200, f"{nid}:p")
    check(js["show"]["type"] == "carousel" and js["show"]["advance"] is True,
          "la photo affichée a disparu : le cadre change aussitôt")
    st, js = req("POST", f"/api.php?a=image_delete&screen={SID}&img={ids[0]}", app=OWNER)
    check(st == 200, "le propriétaire retire n'importe quelle photo")

    print("Capacité du carrousel et de la pile")
    write_cfg("$c['carousel_max'] = 3; $c['max_queue'] = 2;")
    try:
        added = []
        for k in range(3):
            st, js, _ = upload(app=OWNER, dest="carousel", now=next_7h + 3 * 86400 + k)
            added.append(js["image"])
        st, js = screen()
        car = js["screen"]["carousel"]
        check(len(car) == 3 and car[-1] == added[-1], "carrousel plein : les plus anciennes photos sont retirées")
        gone = [i for i in [ids[1], ids[2], cid] if i not in car and i != js["screen"]["current"]]
        st, _ = req("GET", f"/api.php?a=thumb&screen={SID}&img={gone[0]}", raw=True)
        check(st == 404, "et leurs fichiers supprimés")
        upload(now=next_7h + 3 * 86400 + 10)
        upload(now=next_7h + 3 * 86400 + 11)
        st, js, _ = upload(now=next_7h + 3 * 86400 + 12)
        check(st == 409 and js.get("code") == "queue_full", "pile pleine : envoi refusé")
    finally:
        write_cfg()

    print("Messages des photos")
    t5 = next_7h + 5 * 86400
    st, js, crc = upload(caption="Joyeux anniversaire\nPapi ! 🎂", sender="Léa", now=t5)
    mid = js["image"]
    img = [i for i in js["screen"]["images"] if i["id"] == mid][0]
    check(img["caption"] == "Joyeux anniversaire Papi ! 🎂", "message gardé sur une ligne")
    for k in range(5):  # on fait d'abord passer les photos restées dans la pile
        st, js = sync("button", t5 + 60 + k, "")
        if js["show"].get("id") == mid:
            break
        ack(js["show"]["id"], js["show"]["key"], t5 + 60 + k)
    check(js["show"]["id"] == mid and js["show"]["caption"] == "Joyeux anniversaire Papi ! 🎂"
          and js["show"]["sender"] == "Léa", "le cadre reçoit le message et le prénom avec la photo du jour")
    ack(mid, js["show"]["key"], t5 + 100)
    st, js = sync("timer", t5 + 200, f"{mid}:p")
    it = [i for i in js["carousel"]["items"] if i[0] == mid][0]
    check(it[3:] == ["Joyeux anniversaire Papi ! 🎂", "Léa"], "et dans la liste du carrousel")
    st, js, _ = upload(caption="x" * 200, now=t5 + 300)
    img = [i for i in js["screen"]["images"] if i["id"] == js["image"]][0]
    check(len(img["caption"]) == 80, "message limité à 80 caractères")
    st, js, _ = upload(caption="😘" * 79, now=t5 + 301)
    img = [i for i in js["screen"]["images"] if i["id"] == js["image"]][0]
    check(len(img["caption"].encode()) <= 180 and img["caption"] == "😘" * 45,
          "et à 180 octets (mémoire du cadre), sans couper un émoji")
    st, js, _ = upload(caption="Bisous 👨‍👩‍👧 🇫🇷 1️⃣", now=t5 + 302)
    img = [i for i in js["screen"]["images"] if i["id"] == js["image"]][0]
    check(img["caption"] == "Bisous 👨‍👩‍👧 🇫🇷 1️⃣", "émojis composés conservés tels quels")

    print("Bandeau : date et météo")
    st, js = update({"show_date": True, "weather": True}, app=OWNER)
    check(js["screen"]["settings"]["weather"] is False, "météo sans lieu : reste désactivée")
    st, js = update({"weather_lat": 91, "weather_lon": 5.2, "weather": True})
    check(js["screen"]["settings"]["weather_lat"] is None, "latitude impossible refusée")
    st, js = update({"weather_lat": 43.48712, "weather_lon": 5.23101, "weather_place": "Rognac", "weather": True})
    s2 = js["screen"]["settings"]
    check(s2["weather"] is True and s2["weather_lat"] == 43.4871 and s2["weather_place"] == "Rognac",
          "lieu de la météo enregistré")
    st, js = update({"show_caption": False}, app=GUEST)
    check(st == 403, "un invité ne règle pas le bandeau")
    st, js = sync("timer", t5 + 400, f"{mid}:p")
    sc = js["screen"]
    check(sc["show_date"] is True and sc["show_caption"] is True and sc["weather"] == {"lat": 43.4871, "lon": 5.231},
          "le cadre reçoit les réglages du bandeau")
    tz = js["tz"]
    check(tz["offset"] == 3600 and tz["next"] == 1774746000 and tz["next_offset"] == 7200,
          "fuseau : UTC+1, passage à l'heure d'été le 29 mars 2026")
    update({"weather": False, "show_date": False})

    print("Carte SD")
    st, js = screen()
    check(js["screen"]["carousel_max"] == 3 or js["screen"]["carousel_max"] == 80, "capacité de la flash interne")
    st, js = sync("timer", t5 + 500, f"{mid}:p",
                  storage={"medium": "sd", "sd": "ok", "count": 12, "total_mb": 30436, "used_mb": 4})
    st, js = screen()
    stg = js["screen"]["status"]["storage"]
    check(stg["medium"] == "sd" and stg["count"] == 12 and js["screen"]["carousel_max"] == 1000,
          "carte SD déclarée : carrousel jusqu'à 1 000 photos")
    st, js = update({"sd_format": True}, app=GUEST)
    check(st == 403, "un invité ne peut pas formater la carte")
    st, js = update({"sd_format": True})
    check(js["screen"]["status"]["sd_format_pending"] is True, "formatage demandé par le propriétaire")
    st, js = sync("timer", t5 + 600, f"{mid}:p")
    req_ts = js["sd_format"]
    check(req_ts > 0, "demande transmise au cadre")
    st, js = sync("timer", t5 + 700, f"{mid}:p", sd_format_done=req_ts,
                  storage={"medium": "sd", "sd": "ok", "count": 0, "total_mb": 30436, "used_mb": 1})
    check(js["sd_format"] == 0, "formatage effectué : demande close")
    st, js = sync("timer", t5 + 800, f"{mid}:p",
                  storage={"medium": "flash", "sd": "unreadable", "count": 40, "total_mb": 25, "used_mb": 14})
    st, js = screen()
    check(js["screen"]["status"]["storage"]["sd"] == "unreadable" and js["screen"]["carousel_max"] == 80,
          "carte illisible signalée, retour à la flash interne")

    print("Cadre enregistré par une version précédente du serveur")
    path = os.path.join(TMP, "data", "screens", SID, "screen.php")
    with open(path, "rb") as f:
        raw = f.read()
    guard_end = raw.index(b"\n") + 1 if raw.startswith(b"<?php") else 0
    data = json.loads(raw[guard_end:])
    for k in ("show_date", "show_caption", "weather", "weather_lat", "weather_lon", "weather_place"):
        data["settings"].pop(k, None)
    data["settings"]["carousel_every"] = 60
    data["state"].pop("storage", None)
    with open(path, "wb") as f:
        f.write(raw[:guard_end] + json.dumps(data).encode())
    st, js = screen()
    s3 = js["screen"]["settings"]
    check(st == 200 and s3["show_caption"] is True and s3["show_date"] is False and s3["carousel_every"] == 360,
          "réglages complétés, ancien rythme horaire ramené à 6 h")
    st, js = sync("timer", t5 + 900, f"{mid}:p")
    check(st == 200 and js["carousel"]["every_min"] == 360, "le cadre reçoit le rythme corrigé")

    print("Pages web et contrôles")
    st, content = req("GET", f"/api.php?a=thumb&screen={SID}&img={added[-1]}", raw=True)
    check(st == 200 and content[:2] == b"\xff\xd8", "vignette JPEG")
    st, content = req("GET", f"/join.php?id={SID}", raw=True)
    check(st == 200 and "Salon de Mamie" in content.decode(), "page d'invitation")
    st, content = req("GET", f"/join.php?id={SID}", headers={"User-Agent": "Mozilla/5.0 (Linux; Android 14)"}, raw=True)
    check(st == 200 and "intent://join?id=" in content.decode() and "browser_fallback_url" in content.decode(),
          "invitation sur Android : ouverture directe de l'appli, sinon page d'installation")
    st, content = req("GET", "/join.php?id=AAAAAAAAAA", raw=True)
    check(st == 200 and "Lien invalide" in content.decode(), "page d'invitation : code inconnu")
    st, content = req("GET", "/app.php", raw=True)
    check(st == 200 and "Installer l’appli TeleInk" in content.decode(), "page d'installation de l'appli")
    st, content = req("GET", "/index.php", raw=True)
    check(st == 200 and "Serveur TeleInk" in content.decode(), "page de diagnostic")
    st, js = screen()
    check("key_hash" not in json.dumps(js), "le secret du cadre n'est jamais exposé à l'appli")
    check(len(js["screen"]["history"]) > 5, "historique des réveils disponible")

    print("Protection des données")
    st, content = req("GET", f"/data/screens/{SID}/screen.php", raw=True)
    check(b"key_hash" not in content, "l'état du cadre n'est pas lisible par le web")

    print("Tailles maximales des envois")
    st, js = req("GET", "/api.php?a=ping")
    lim = js.get("upload_limits", {})
    check(lim.get("photo") == 700 * 1024 and lim.get("thumb") == 250 * 1024, "limites annoncées par le serveur (ping)")
    st, js = screen(GUEST)
    check(js["screen"]["upload_limits"] == lim, "limites dans la vue du cadre (appli)")

    def raw_upload(p, l, thumb, headers=None):
        body, hdrs = multipart({"sender": "Léa", "dest": "queue"},
                               {"p": ("p.z", p, "application/octet-stream"),
                                "l": ("l.z", l, "application/octet-stream"),
                                "thumb": ("t.jpg", thumb, "image/jpeg")})
        hdrs.update(headers or {})
        return req("POST", f"/api.php?a=upload&screen={SID}", body, hdrs, app=GUEST)

    ok_z = deflate(panel(1))
    big = os.urandom(720 * 1024)
    st, js = raw_upload(big, ok_z, jpeg((1, 2, 3)))
    check(st == 413 and js.get("code") == "too_large" and "700 Ko" in js.get("error", ""),
          "photo de plus de 700 Ko refusée (413)")
    st, js = raw_upload(ok_z, ok_z, b"\xff\xd8\xff" + os.urandom(260 * 1024))
    check(st == 413 and js.get("code") == "too_large", "vignette de plus de 250 Ko refusée (413)")
    st, js = req("POST", f"/api.php?a=upload&screen={SID}", b"x" * (2 * 1024 * 1024),
                 {"Content-Type": "application/octet-stream"}, app=GUEST)
    check(st == 413 and js.get("code") == "too_large", "envoi de 2 Mo refusé d'emblée (413)")
    st, js = screen(GUEST)
    check(not os.listdir(os.path.join(TMP, "data", "screens", SID)) or
          all(not f.endswith(".z") or any(f.startswith(i["id"]) for i in js["screen"]["images"])
              for f in os.listdir(os.path.join(TMP, "data", "screens", SID))),
          "rien n'est resté sur le serveur après un refus")

    print("Limites par connexion (adresse IP)")
    write_cfg("$c['limit_new_frames'] = [2, 86400]; $c['limit_uploads'] = [3, 3600];")
    try:
        t9 = 1900000000
        ipa = {"X-Forwarded-For": "81.64.10.20", "X-TeleInk-Test-Now": str(t9)}
        ipb = {"X-Forwarded-For": "90.12.34.56", "X-TeleInk-Test-Now": str(t9)}
        codes = []
        for n in range(3):
            st, js = req("POST", "/api.php?a=device_register",
                         {"id": "AAAAA0000%d" % n, "key": "c" * 32}, ipa)
            codes.append(st)
        check(codes == [200, 200, 429], "3e nouveau cadre de la même connexion refusé (429)")
        check(js.get("code") == "rate_limited" and "24 h" in js.get("error", "")
              and len(js["error"].encode()) < 96, "message clair, assez court pour le cadre")
        check(not os.path.exists(os.path.join(TMP, "data", "screens", "AAAAA00002")), "aucun dossier créé")
        st, js = req("POST", "/api.php?a=device_register", {"id": "AAAAA00000", "key": "c" * 32}, ipa)
        check(st == 200, "un cadre déjà connu se réenregistre toujours (changement de WiFi)")
        st, js = req("POST", "/api.php?a=device_register", {"id": "AAAAA00002", "key": "c" * 32}, ipb)
        check(st == 200, "une autre connexion n'est pas touchée")
        later = dict(ipa, **{"X-TeleInk-Test-Now": str(t9 + 86401)})
        st, js = req("POST", "/api.php?a=device_register", {"id": "AAAAA00003", "key": "c" * 32}, later)
        check(st == 200, "le lendemain, de nouveau possible")
        v6 = []
        for n, ip in enumerate(["2a01:e0a:1:2::10", "2a01:e0a:1:2::20", "2a01:e0a:1:2:ffff::1", "2a01:e0a:1:3::10"]):
            st, js = req("POST", "/api.php?a=device_register", {"id": "BBBBB0000%d" % n, "key": "c" * 32},
                         {"X-Forwarded-For": ip, "X-TeleInk-Test-Now": str(t9)})
            v6.append(st)
        check(v6 == [200, 200, 429, 200], "IPv6 : un foyer (/64) compte pour une seule connexion")
        ups = [raw_upload(deflate(panel(10 + k)), deflate(panel(20 + k)), jpeg((9, 9, 9)), ipb)[0] for k in range(4)]
        check(ups == [200, 200, 200, 429], "4e photo de l'heure refusée (limite réglée à 3)")
        data = open(os.path.join(TMP, "data", "ratelimit.php"), "rb").read()
        check(b"81.64" not in data and b"2a01" not in data and data.startswith(b"<?php"),
              "aucune adresse IP enregistrée en clair, fichier protégé")
    finally:
        write_cfg()

    print("Serveur familial (code d'inscription)")
    write_cfg("$c['register_code'] = 'K7F3QW9ZP2';")
    try:
        st, js = req("POST", "/api.php?a=device_register", {"id": "CCCCC00001", "key": "d" * 32})
        check(st == 403 and js.get("code") == "register_closed" and len(js["error"].encode()) < 96,
              "cadre sans code (version publique) refusé")
        st, js = req("POST", "/api.php?a=device_register", {"id": "CCCCC00001", "key": "d" * 32, "code": "MAUVAIS"})
        check(st == 403, "mauvais code refusé")
        check(not os.path.exists(os.path.join(TMP, "data", "screens", "CCCCC00001")), "rien n'est créé")
        st, js = req("POST", "/api.php?a=device_register",
                     {"id": "CCCCC00001", "key": "d" * 32, "code": "K7F3QW9ZP2", "owner": OWNER})
        check(st == 200, "cadre de la version famille accepté")
        st, js = req("POST", "/api.php?a=device_register", {"id": SID, "key": KEY})
        check(st == 200, "cadre déjà inscrit : pas de code demandé (changement de WiFi)")
    finally:
        write_cfg()

    print("HTTPS par défaut (pages perso Free)")
    import http.client
    c = http.client.HTTPConnection("127.0.0.1", PORT, timeout=10)
    c.request("GET", f"/join.php?id={SID}", headers={"Host": "monsite.free.fr"})
    r = c.getresponse()
    r.read()
    check(r.status == 301 and r.getheader("Location") == f"https://monsite.pages-perso.free.fr/join.php?id={SID}",
          "ancienne adresse http://monsite.free.fr → page en HTTPS (301)")
    c.request("GET", "/api.php?a=screen&screen=" + SID, headers={"Host": "monsite.free.fr", "X-TeleInk-App": GUEST})
    r = c.getresponse()
    js = json.loads(r.read().decode())
    check(r.status == 200 and js["screen"]["join_url"].startswith("https://monsite.pages-perso.free.fr/"),
          "l'API répond encore sur l'ancienne adresse, mais donne des liens HTTPS")
    c.request("GET", "/api.php?a=ping", headers={"Host": "monsite.pages-perso.free.fr"})
    r = c.getresponse()
    r.read()
    check(r.status == 200, "pas de redirection sur l'adresse HTTPS elle-même")
    c.close()

    print("Signalements, blocage, page d'administration")
    write_cfg("$c['admin_token'] = 'jeton-de-test-1234';")
    try:
        BAD = "c3" * 16      # appli d'un invité indélicat
        OTHER = "d4" * 16    # appli d'un autre invité
        st, js, _ = upload(app=BAD, sender="Inconnu", caption="pub")
        bad1 = js["image"]
        st, js, _ = upload(app=BAD, sender="Inconnu")
        bad2 = js["image"]

        def img_of(js, iid):
            return next(i for i in js["screen"]["images"] if i["id"] == iid)

        def report(iid, app, reason="inappropriate", note=""):
            return req("POST", f"/api.php?a=image_report&screen={SID}&img={iid}",
                       {"reason": reason, "note": note}, app=app)

        st, js = report(bad1, GUEST, note="pas pour Mamie")
        check(st == 200 and img_of(js, bad1)["reported_by_me"], "un invité signale une photo")
        check(img_of(js, bad1)["reports"] == 0 and not img_of(js, bad1)["can_block"],
              "le nombre de signalements et le blocage sont réservés au propriétaire")
        st, js = report(bad1, GUEST)
        check(st == 200 and js.get("already"), "signaler deux fois la même photo ne compte qu'une fois")
        st, js = report(bad1, BAD)
        check(st == 422 and js.get("code") == "own_image", "on ne signale pas sa propre photo")
        st, js = req("POST", f"/api.php?a=image_report&screen={SID}&img={bad1}", {"reason": "other"})
        check(st == 401, "signalement refusé sans clé d'appli")
        st, js = screen(OWNER)
        check(img_of(js, bad1)["reports"] == 1 and img_of(js, bad1)["can_block"],
              "le propriétaire voit la photo signalée et peut bloquer l'expéditeur")
        log = open(os.path.join(TMP, "data", "reports.php"), "rb").read()
        check(log.startswith(b"<?php") and bad1.encode() in log and "pas pour Mamie".encode() in log
              and GUEST.encode() not in log, "signalement noté pour l'administrateur, fichier protégé, sans clé d'appli")

        st, js = req("POST", f"/api.php?a=sender_block&screen={SID}&img={bad1}", {}, app=GUEST)
        check(st == 403 and js.get("code") == "not_owner", "un invité ne peut pas bloquer")
        st, js, _ = upload(app=OWNER, sender="Moi")
        own = js["image"]
        st, js = req("POST", f"/api.php?a=sender_block&screen={SID}&img={own}", {}, app=OWNER)
        check(st == 422 and js.get("code") == "cannot_block", "le propriétaire ne peut pas se bloquer lui-même")
        st, js = req("POST", f"/api.php?a=sender_block&screen={SID}&img={bad1}", {}, app=OWNER)
        ids = [i["id"] for i in js["screen"]["images"]]
        check(st == 200 and js.get("removed") == 2 and bad1 not in ids and bad2 not in ids,
              "le propriétaire bloque l'expéditeur : toutes ses photos sont retirées")
        check(not os.path.exists(os.path.join(TMP, "data", "screens", SID, bad2 + "_p.z")), "fichiers effacés")
        blocked = js["screen"]["blocked"]
        check(len(blocked) == 1 and blocked[0]["name"] == "Inconnu", "liste des expéditeurs bloqués (propriétaire)")
        st, js = screen(BAD)
        check(st == 403 and js.get("code") == "blocked", "l'expéditeur bloqué n'a plus accès au cadre")
        st, js, _ = upload(app=BAD, sender="Inconnu")
        check(st == 403 and js.get("code") == "blocked", "ni pour y envoyer des photos")
        st, js = screen(GUEST)
        check(st == 200 and js["screen"]["blocked"] == [], "les invités ne voient pas qui est bloqué")

        # Page d'administration
        def admin(fields):
            body = urllib.parse.urlencode(fields).encode()
            st, content = req("POST", "/admin.php", body,
                              {"Content-Type": "application/x-www-form-urlencoded"}, raw=True)
            return st, content.decode()
        st, html = req("GET", "/admin.php", raw=True)
        check(st == 200 and b'type="password"' in html, "page d'administration : demande la clé")
        st, html = admin({"token": "mauvaise"})
        check("Clé incorrecte" in html and "Retirer la photo" not in html, "mauvaise clé refusée")
        st, js, _ = upload(app=OTHER, sender="Paul")
        p1 = js["image"]
        st, js, _ = upload(app=OTHER, sender="Paul")
        p2 = js["image"]
        report(p1, GUEST, reason="privacy")
        report(p2, GUEST)
        st, html = admin({"token": "jeton-de-test-1234"})
        check("Atteinte à la vie privée" in html and p1 in html and "n’est plus sur le cadre" in html,
              "la page liste les signalements (photo déjà retirée comprise)")
        st, html = admin({"token": "jeton-de-test-1234", "action": "remove", "screen": SID, "img": p1})
        st, js = screen(OWNER)
        ids = [i["id"] for i in js["screen"]["images"]]
        check("Photo retirée" in html and p1 not in ids and p2 in ids, "l'administrateur retire une photo signalée")
        st, html = admin({"token": "jeton-de-test-1234", "action": "dismiss", "screen": SID, "img": p2})
        st, js = screen(OWNER)
        check("sans suite" in html and p2 in [i["id"] for i in js["screen"]["images"]],
              "signalement ignoré : la photo reste")
        st, html = admin({"token": "jeton-de-test-1234", "action": "dismiss", "screen": SID, "img": bad1})
        check("Aucun signalement en attente" in html, "plus rien à traiter")
        write_cfg()
        st, html = admin({"token": "jeton-de-test-1234"})
        check("Page désactivée" in html, "sans admin_token, la page est désactivée")

        st, js = req("POST", f"/api.php?a=sender_unblock&screen={SID}", {"id": blocked[0]["id"]}, app=OWNER)
        check(st == 200 and js["screen"]["blocked"] == [], "le propriétaire débloque")
        st, js = screen(BAD)
        check(st == 200, "l'expéditeur débloqué retrouve l'accès")
    finally:
        write_cfg()

    print("Firmware 1.3.0 : photo demandée, bouton « rafraîchir », message modifié")
    t5 = next_7h + 3 * 86400 + 9 * 3600
    new = {"fw": "1.3.0", "fw_code": 130}
    st, js, _ = upload(app=OWNER, sender="Alice", dest="carousel", now=t5, caption="Avant")
    c1 = js["image"]
    st, js, _ = upload(app=OWNER, sender="Alice", dest="carousel", now=t5 + 10)
    c2 = js["image"]
    st, js = sync("timer", t5 + 20, "")  # firmware 1.0.0
    st, js = screen(OWNER)
    check(js["screen"]["can_show"] is False, "ancien firmware : pas d'affichage à la demande")
    st, js = req("POST", f"/api.php?a=image_show&screen={SID}&img={c1}", {}, app=OWNER)
    check(st == 409 and js.get("code") == "fw_too_old", "demande refusée tant que le cadre n'est pas en 1.3.0")
    st, js = sync("timer", t5 + 30, "", **new)
    v = js["variant"]
    car = item_ids(js)
    st, js = screen(OWNER)
    sc = js["screen"]
    num = {i["id"]: i["carousel_number"] for i in sc["images"]}
    check(sc["can_show"] is True and num[c1] == car.index(c1) + 1 and num[c2] == car.index(c2) + 1,
          "firmware 1.3.0 : affichage à la demande possible, n° de chaque photo du carrousel")
    st, js = req("POST", f"/api.php?a=image_show&screen={SID}&img={c1}", {}, app=GUEST)
    check(st == 403, "un invité ne peut pas faire afficher la photo d'un autre")
    st, js = req("POST", f"/api.php?a=image_show&screen={SID}&img={c1}", {}, app=OWNER)
    check(st == 200 and js["screen"]["show_request"]["id"] == c1, "le propriétaire demande une photo du carrousel")
    st, js, _ = upload(now=t5 + 40, caption="Coucou")
    q = js["image"]
    st, js = req("POST", f"/api.php?a=image_show&screen={SID}&img={q}", {}, app=OWNER)
    check(st == 409 and js.get("code") == "not_in_carousel", "une photo de la pile ne peut pas être demandée")
    st, js = sync("timer", t5 + 50, f"{c2}:{v}", **new)
    check(js["show"]["type"] == "pick" and js["show"]["id"] == c1 and js["show"]["crc32"] > 0,
          "le cadre reçoit la photo demandée à sa synchronisation")
    st, js = sync("refresh", t5 + 60, f"{c2}:{v}", **new)
    pick = js["show"]
    check(pick["type"] == "pick" and pick["key"] == f"{c1}:{v}" and pick["caption"] == "Avant",
          "bouton « rafraîchir » : la photo demandée passe avant la pile")
    ack(c1, pick["key"], t5 + 90)
    st, js = screen(OWNER)
    check(js["screen"]["show_request"] is None and js["screen"]["current"] == c1,
          "affichée : la demande est close")
    st, js = sync("refresh", t5 + 100, f"{c1}:{v}", **new)
    check(js["show"]["type"] == "image", "« rafraîchir » montre ensuite les photos du jour en attente")
    seen, last = [], f"{c1}:{v}"
    while js["show"]["type"] == "image" and len(seen) < 300:
        seen.append(js["show"]["id"])
        last = js["show"]["key"]
        ack(js["show"]["id"], last, t5 + 101 + len(seen))
        st, js = sync("refresh", t5 + 102 + len(seen), last, **new)
    check(q in seen, "… dont la nouvelle")
    check(js["show"]["type"] == "carousel" and js["show"]["advance"] is False,
          "« rafraîchir » sans nouveauté : le cadre garde sa photo (les flèches font défiler)")
    st, js = sync("button", t5 + 140, last, **new)
    check(js["show"]["advance"] is True, "ancien bouton unique : photo suivante, comme avant")
    req("POST", f"/api.php?a=image_show&screen={SID}&img={c2}", {}, app=OWNER)
    st, js = req("POST", f"/api.php?a=image_show&screen={SID}&img={c2}", {"cancel": True}, app=OWNER)
    check(st == 200 and js["screen"]["show_request"] is None, "demande annulée")
    req("POST", f"/api.php?a=image_show&screen={SID}&img={c2}", {}, app=OWNER)
    st, js = sync("timer", t5 + 150, f"{c2}:{v}", **new)
    st, js2 = screen(OWNER)
    check(js["show"]["type"] != "pick" and js2["screen"]["show_request"] is None,
          "photo déjà à l'écran (flèches) : la demande est close sans réaffichage")
    req("POST", f"/api.php?a=image_show&screen={SID}&img={c1}", {}, app=OWNER)
    req("POST", f"/api.php?a=image_delete&screen={SID}&img={c1}", {}, app=OWNER)
    st, js = screen(OWNER)
    check(js["screen"]["show_request"] is None, "photo retirée : la demande disparaît")

    st, js = req("POST", f"/api.php?a=image_caption&screen={SID}&img={c2}",
                 {"caption": "  Joyeux \n anniversaire 🎂  "}, app=OWNER)
    img = [i for i in js["screen"]["images"] if i["id"] == c2][0]
    check(st == 200 and img["caption"] == "Joyeux anniversaire 🎂", "le propriétaire modifie le message d'une photo")
    st, js = sync("timer", t5 + 200, f"{c2}:{v}", **new)
    it = [i for i in js["carousel"]["items"] if i[0] == c2][0]
    check(len(it) == 5 and it[3] == "Joyeux anniversaire 🎂" and it[4] == "Alice",
          "le cadre reçoit le nouveau message avec le carrousel")
    st, js = req("POST", f"/api.php?a=image_caption&screen={SID}&img={c2}", {"caption": "x"}, app=GUEST)
    check(st == 403, "un invité ne modifie pas le message d'une photo qui n'est pas la sienne")
    st, js = req("POST", f"/api.php?a=image_caption&screen={SID}&img={q}", {"caption": "Bisous"}, app=GUEST)
    check(st == 200 and [i for i in js["screen"]["images"] if i["id"] == q][0]["caption"] == "Bisous",
          "l'auteur modifie le message de sa photo")
    st, js = req("POST", f"/api.php?a=image_caption&screen={SID}&img={q}", {}, app=GUEST)
    check(st == 400, "message manquant refusé")
    st, js = req("POST", f"/api.php?a=image_caption&screen={SID}&img={c2}", {"caption": ""}, app=OWNER)
    st, js = sync("timer", t5 + 300, f"{c2}:{v}", **new)
    it = [i for i in js["carousel"]["items"] if i[0] == c2][0]
    check(len(it) == 3, "message effacé : le cadre l'efface aussi")
    st, js = req("POST", f"/api.php?a=image_caption&screen={SID}&img={c2}", {"caption": "é" * 120}, app=OWNER)
    img = [i for i in js["screen"]["images"] if i["id"] == c2][0]
    check(len(img["caption"]) == 80, "message limité à 80 caractères")

    print("Remise à zéro par le cadre (bouton 10 s)")
    st, js = req("POST", "/api.php?a=device_reset", {}, {"X-TeleInk-Id": SID, "X-TeleInk-Key": "e" * 32})
    check(st == 403, "remise à zéro refusée sans la clé du cadre")
    # (le test OTA ci-dessous a besoin du cadre : on le réenregistre après)
    print("Mise à jour du firmware (OTA)")
    fwdir = os.path.join(ROOT, "firmware")
    manifest = os.path.join(fwdir, "manifest.json")
    fwfile = os.path.join(fwdir, "teleink-test.bin")
    with open(fwfile, "wb") as f:
        f.write(b"\xe9" + b"\0" * 100)
    with open(manifest, "w") as f:
        json.dump({"e1004": {"code": 101, "version": "1.0.1", "file": "teleink-test.bin"}}, f)
    guarded = os.path.join(fwdir, "teleink-test2.bin.php")
    manifest_php = os.path.join(fwdir, "manifest.php")
    try:
        t_ota = next_7h + 4 * 86400
        st, js = sync("timer", t_ota, "")
        url = js["ota"]["url"] if js.get("ota") else ""
        check(js["ota"] and js["ota"]["code"] == 101 and "a=device_firmware" in url and "/firmware/" not in url,
              "mise à jour proposée au cadre, par un lien signé (jamais l'adresse du fichier)")
        path = url[len(BASE):]
        st, raw = req("GET", path, headers={"X-TeleInk-Test-Now": str(t_ota + 60)}, raw=True)
        check(st == 200 and raw == b"\xe9" + b"\0" * 100, "le cadre télécharge le firmware avec ce lien")
        st, _ = req("GET", path.replace("sig=", "sig=0"), headers={"X-TeleInk-Test-Now": str(t_ota + 60)}, raw=True)
        check(st == 403, "lien modifié refusé")
        st, _ = req("GET", path, headers={"X-TeleInk-Test-Now": str(t_ota + 7200)}, raw=True)
        check(st == 403, "lien expiré (1 h) refusé")
        st, _ = req("GET", path.replace("teleink-test.bin", "manifest.json"),
                    headers={"X-TeleInk-Test-Now": str(t_ota + 60)}, raw=True)
        check(st == 403, "un autre fichier avec la même signature est refusé")
        # Variante sans .htaccess : binaire précédé de la ligne de garde, manifeste en PHP
        with open(guarded, "wb") as f:
            f.write(b"<?php http_response_code(404); exit; ?>\n" + b"\xe9FAMILLE")
        with open(manifest_php, "w") as f:
            f.write("<?php return ['e1004' => ['code' => 102, 'version' => '1.0.2', 'file' => 'teleink-test2.bin.php']];\n")
        st, js = sync("timer", t_ota + 100, "")
        check(js["ota"] and js["ota"]["code"] == 102, "manifest.php prioritaire sur manifest.json")
        st, raw = req("GET", js["ota"]["url"][len(BASE):], headers={"X-TeleInk-Test-Now": str(t_ota + 160)}, raw=True)
        check(st == 200 and raw == b"\xe9FAMILLE", "binaire « .bin.php » servi sans sa ligne de garde")
        st, raw = req("GET", "/firmware/teleink-test2.bin.php", raw=True)
        check(b"FAMILLE" not in (raw or b""), "accès direct au binaire protégé : rien ne fuit")
        st, raw = req("GET", "/firmware/manifest.php", raw=True)
        check(b"teleink-test2" not in (raw or b""), "accès direct au manifeste PHP : rien ne fuit")
        update({"ota": False})
        st, js = sync("timer", t_ota + 200, "")
        check(js["ota"] is None, "mise à jour désactivée par le propriétaire")
    finally:
        for fpath in (manifest, fwfile, guarded, manifest_php):
            if os.path.exists(fpath):
                os.remove(fpath)

    st, js = req("POST", "/api.php?a=device_reset", {}, dev_headers())
    check(st == 200 and js.get("ok"), "remise à zéro acceptée avec la clé du cadre")
    st, js = screen(OWNER)
    check(st == 404 and js.get("code") == "unknown_screen", "le cadre a disparu du serveur (l'appli le signale)")
    check(not os.path.exists(os.path.join(TMP, "data", "screens", SID)), "photos et réglages effacés")
    st, js = req("POST", "/api.php?a=device_register", {"id": SID, "key": KEY, "owner": GUEST})
    st, js = screen(GUEST)
    check(st == 200 and js["screen"]["is_owner"] and js["screen"]["images"] == [],
          "réinstallé : nouveau propriétaire, aucune photo")


if __name__ == "__main__":
    main()
