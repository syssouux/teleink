# TeleInk — a family colour e-ink photo frame

*[Version française](README.fr.md)*

A **Seeed reTerminal E1004** frame (13.3", Spectra 6, 1200 × 1600) at the
grandparents' house; the whole family sends photos to it from their phones.
The frame connects **once a day** and runs for months on its battery.

```
 Phone (TeleInk app)                  PHP server (HTTPS)                     E1004 frame (ESP32-S3)
 ───────────────────                  ──────────────────                     ──────────────────────
 Gallery → Share → TeleInk     ──►    "photo of the day" queue per frame ◄── WiFi once a day (or button)
 crop, short message (optional)       carousel (list), settings              photo of the day + carousel
 6-colour dithering, both             gives each frame the orientation       in flash (~90) or on SD
 orientations                         that fits it                           → cycles offline (≥ 6 h)
 owner / guests
 Bluetooth pairing (WiFi)     ──────────────────────────────────────────►   footer: message, date, weather
                                                     Open-Meteo  ◄────────  today's forecast (HTTPS)
```

The app, the frame's screens and the docs in subfolders are in French.

![Frame screens](docs/ecrans_cadre.png)

![Footer: message, date, weather](docs/bandeau.png)

![Weather icons and emoji on the 6 inks](docs/meteo_emojis.png)

## What it does

| Feature | Where |
|---|---|
| One ID per frame, never displayed: the app reads it over Bluetooth | firmware (`store.c`) + app |
| **Owner** = the phone that set the frame up: only it changes the frame's settings (name, orientation, time, carousel, battery icon, updates) and manages the carousel | server (`owners`) + app |
| **Guests** (invited by link): send photos, remove their own | server + app |
| One connection a day; frame buttons: ← / → previous / next photo **without WiFi**, "refresh" = sync now | server (`logic.php`) + firmware |
| **Show on frame** a chosen carousel photo (each photo is numbered in the app); **edit the message** of a photo already sent | app + server + firmware 1.3 |
| Several frames per app, several people per frame | app (local list) + server |
| Invitations via WhatsApp / SMS / e-mail: a link that opens the app and adds the frame (or the app's install page) | app → `join.php` → app |
| Low-battery icon, charging bolt, "battery empty" banner | firmware (`ui.c`) |
| **WiFi lost**: small crossed-out WiFi icon, the frame keeps going (carousel included); new WiFi = 5 s long press | firmware |
| **Factory reset**: hold a button for 10 s → everything is erased, on the frame and on the server | firmware + server + app |
| Clean frame screens: a pure-colour illustration and one sentence, no codes | firmware (`ui.c`, `tools/gen_artwork.py`) |
| Setup without codes: the phone connects to the nearest frame, which beeps | firmware (`ble_prov.c`) + app |
| Several photos sent = a **queue**: one new photo of the day, in order | server |
| **Carousel stored in the frame**: ~90 photos in internal flash (LittleFS), thousands with a **microSD card** (it takes over); cycles at the chosen pace (6 h minimum, 24 h by default), in order or at random, without WiFi; a photo of the day goes first, then joins it | firmware (`photos.c`, `main.c`) + server |
| Optional **short message** with each photo, **emoji included**, shown on the frame with the sender's first name | app + server + firmware (`emoji.c`) |
| **White footer** (frame options): the photo's message, today's date, today's weather (place by name or phone location) | firmware (`ui.c`, `weather.c`) + app |
| Encrypted links (HTTPS; old plain-HTTP addresses of the free.fr host are upgraded automatically) and **signed firmware updates** (RSA-3072), downloaded through a signed, time-limited link | firmware + server + app |
| **Closed family server**: no server preset in the app; the "family" firmware build gives the server address to the app over Bluetooth and carries a registration code, the public build has neither | firmware + server + app |
| **Moderation**: terms of use accepted before the first upload, "Report" on every photo, the owner can block a sender, the admin reviews reports on `admin.php` | app + server |
| Server safeguards: maximum upload size (700 KB per photo, 250 KB per thumbnail), per-connection limits (5 new frames and 500 photos a day), IP addresses never stored | server |
| Gallery → Share → TeleInk → pick frames → sent | app (Android directly, iOS through a share extension) |
| One photo for portrait **and** landscape frames: the phone prepares both, the server gives each frame the right one (white bars if the aspect ratio doesn't match) | app + server |
| Floyd–Steinberg on the phone, "vibrant" rendering tuned for Spectra 6, no settings | app (`imaging/pipeline.dart`) |

![Rendering](docs/apercu_rendu.jpg)

Image processing (on the phone, automatic): crop with a finger (portrait 3:4
or landscape 4:3, zoom), resampling in linear light, adjustments in the Oklab
space (auto levels, sharpening, S-curve, saturation + vibrance that spares
skin tones and greys), compression to the panel's real gamut and adaptation
to its white point, then serpentine Floyd–Steinberg on the **measured colours**
of the 6 inks. Grey areas are dithered with black and white only (no red/green
"noise" in the greys). The result is produced twice — portrait and landscape
frame — and compressed (≈ 150 to 450 KB each).

## Getting started (in this order)

1. **Server** — copy `server/` to any PHP host: see [server/README.md](server/README.md).
2. **Firmware** — flash the frame from the browser or with esptool, using the
   binaries on the repository's *Releases* page (public build: the app gives
   the server address during setup), see
   [firmware/prebuilt/](firmware/prebuilt/README.md); or build with ESP-IDF,
   including a "family" build with your server and registration code baked
   in: [firmware/README.md](firmware/README.md).
3. **App** — generate the Android/iOS projects and install: see
   [app/README.md](app/README.md); publishing on Google Play (internal testing
   for the family): [docs/store/GOOGLE_PLAY.md](docs/store/GOOGLE_PLAY.md).
4. Switch the frame on → it shows "Bonjour !" (and a small QR code to get the
   app) → in the app, next to the frame: "Ajouter un cadre" → "Configurer un
   cadre" → the frame beeps → choose the WiFi, the name, portrait or
   landscape → the frame shows its home screen. This phone becomes the
   frame's **owner**. The app has no preset server: with the family build it
   reads the address from the frame; with the public build it asks for it
   (advanced options).
5. "Inviter un proche" on the frame's page → WhatsApp, SMS… The relative taps
   the link: the app opens and the frame is added (as a guest). The link
   carries the server address: the relative's app keeps it, nothing to type.

Bluetooth is only on during setup (first boot, or a button held for 5 s) and
turns off after 15 minutes: left on, it would drain the battery in a few days.

## Everyday use

- **Send**: in the gallery, select one or more photos → Share → TeleInk →
  crop if needed (pinch to zoom, drag) → the usual frames are already ticked
  → Send. The owner also chooses "Photo du jour" (photo of the day) or
  "Carrousel".
- **Photo of the day**: shown at the daily slot (time adjustable), one a day
  in the order sent, then it joins the carousel.
- **Short message**: an optional line under each photo ("Happy birthday
  Grandpa! 🎂"), emoji included. The frame shows it in its footer in italics,
  with the sender's first name; emoji are drawn in colour (Twemoji adapted to
  the 6 inks).
- **Carousel** (owner): about 90 photos kept in the frame (thousands with a
  microSD card), changed every 6 h, 12 h, daily (default), every 2 days or
  weekly, in order or at random. The oldest make room for new ones.
- **Footer** (frame settings): photo messages, today's date, today's weather
  (icon, min / max) for a town or the phone's location. No clock: the colour
  screen takes about twenty seconds to redraw and the frame sleeps between
  photos — a clock would drain the battery in a few weeks.
- **microSD card** (optional): inserted in the frame, it takes over from the
  internal memory (FAT32; otherwise "Formater la carte SD" in the app).
- **On the frame** (firmware 1.3): **→** next photo, **←** previous carousel
  photo, without WiFi (≈ 25 s to redraw the screen; in random mode, ← really
  goes back to the earlier photos). **Refresh**: sync now — waiting photo of
  the day, photo requested from the app, new settings and messages; otherwise
  the screen doesn't change.
- **In the app**: tap a carousel photo → "Afficher sur le cadre" (show on
  frame: it appears at the next sync; press "refresh" on the frame to see it
  right away), "Modifier le message" (edit message). Each carousel photo
  shows its number (the order used by the "in order" mode).
- **WiFi lost** (new router, changed password): the frame shows a small
  crossed-out WiFi icon and keeps showing its photos. To give it the new WiFi:
  hold a button for 5 s until the double beep, then "Configurer un cadre" in
  the app. It keeps its ID, settings and photos.
- **Start over** (frame given away, sold, or a fresh start): hold a button for
  **10 s** — double beep at 5 s, keep pressing — until the three descending
  beeps. The frame tells the server (which erases its photos, owner and
  guests), erases its photos (flash, and the `teleink/` folder of the SD card —
  the rest of the card is untouched), its WiFi and settings, then restarts on
  "Bonjour !" with a **new ID**. In the apps that followed it, it shows as
  reset (to be removed). Releasing between 5 and 10 s = WiFi change only.
- **Orientation**: frame settings → Portrait / Landscape (+ upside down).
  Photos already sent follow: the frame downloads the other version.
- **Battery**: discreet icon at the top right below 15 %, a bolt when plugged
  in; below 3.35 V, a "battery empty" banner then a clean shutdown.

## Repository layout

```
firmware/   ESP-IDF 6.0 (C) — builds with no warnings, signed binary ≈ 2.1 MB
server/     PHP 7.4 → 8.5, no database (JSON files) + tests
app/        Flutter 3.38+ (Android and iOS): Dart code, platform setup script, icon
docs/       PROTOCOLE.md (API + Bluetooth), images, store listing
LICENSES.md third-party licences
```

## Verification status

- Firmware: built with ESP-IDF 6.0.3 for the ESP32-S3, **zero warnings**,
  signed binary; screens and footer rendered and checked on a PC (images
  above); photo storage tested on a PC (add, order, fallback index, orphan
  files, flash → SD copy, 1,500 photos). Version 1.2 runs on a real E1004
  (flashing, Bluetooth setup, sync, display); the 1.3 buttons and "show on
  frame" have not been tried on the device yet — see the checklist in
  `firmware/README.md`.
- Server: end-to-end test suite (`server/tests/test_api.py`) — queue,
  carousel, owner / guests, buttons, photo requests, message edits,
  orientation, footer, time zone, SD card, old data, signed OTA links, factory
  reset, size limits, per-connection limits, HTTPS: all passing.
- App: `flutter analyze` with no errors or warnings, `flutter test` passing,
  release bundle built with Flutter 3.50.3.
- Dithering: algorithm validated on real photos with an exact replica (images
  above).

## Licences and credits

TeleInk code: MIT licence (see `LICENSE`). Full third-party licence texts:
[LICENSES.md](LICENSES.md). Dependencies: display driver and dithering
approach inspired by [aitjcize/esp32-photoframe](https://github.com/aitjcize/esp32-photoframe) (MIT),
pinout from Seeed (MIT), Nunito and Lora fonts (SIL OFL 1.1), Twemoji emoji
(CC BY 4.0), cJSON (MIT), Nayuki's QR Code generator (MIT), esp_littlefs (MIT)
and littlefs (BSD-3), universal_ble (BSD-3), geolocator (MIT), Flutter packages
(BSD/MIT/Apache). Weather: [Open-Meteo.com](https://open-meteo.com) (data
CC BY 4.0). TeleInk is an independent project, not affiliated with Seeed Studio.

**Private files**, never to be published (`.gitignore` already excludes them):
your signing key (`firmware/keys/*.pem`), your family build
(`firmware/sdkconfig.famille`, template: `sdkconfig.famille.example`), and in
your deployed `server/config.php`: `register_code` and `admin_token`. For the
app: `app/android/key.properties` and the upload key `*.jks`.

**Firmware signing key**: generate your own (see `firmware/keys/README.md`).
The *Releases* binaries are signed with the author's key: a frame flashed with
them only accepts remote updates published here; with your own key, build and
flash your own firmware.
