import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_image_compress/flutter_image_compress.dart';

import 'pipeline.dart';

/// Photo choisie dans la galerie, prête à être recadrée puis envoyée.
///
/// Pour ménager la mémoire du téléphone (on peut en envoyer plusieurs d'un coup),
/// on ne garde que le JPEG réduit (≈ 1 800 px, orientation EXIF appliquée) et un
/// aperçu d'environ 1 000 px pour le recadrage. Les pixels complets ne sont
/// décodés qu'au moment du traitement.
class PhotoDraft {
  PhotoDraft({required this.path, required this.bytes, required this.width, required this.height, required this.preview});

  final String path;
  final Uint8List bytes;
  final int width;
  final int height;
  final ui.Image preview;

  double get aspect => width / height;

  void dispose() => preview.dispose();
}

/// Lit une photo (JPEG, HEIC, PNG…), applique l'orientation EXIF et la réduit
/// à environ 1 800 px sur le petit côté (largement assez pour 1 600 x 1 200).
Future<PhotoDraft> loadDraft(String path) async {
  Uint8List? jpeg;
  try {
    jpeg = await FlutterImageCompress.compressWithFile(
      path,
      minWidth: 1800,
      minHeight: 1800,
      quality: 90,
      format: CompressFormat.jpeg,
      autoCorrectionAngle: true,
      keepExif: false,
    );
  } catch (_) {
    jpeg = null;
  }
  jpeg ??= await File(path).readAsBytes();
  return draftFromBytes(path, jpeg);
}

Future<PhotoDraft> draftFromBytes(String path, Uint8List bytes) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  final descriptor = await ui.ImageDescriptor.encoded(buffer);
  final w = descriptor.width;
  final h = descriptor.height;
  final scale = 1000 / (w > h ? w : h);
  final codec = await descriptor.instantiateCodec(
    targetWidth: scale < 1 ? (w * scale).round() : null,
    targetHeight: scale < 1 ? (h * scale).round() : null,
  );
  final frame = await codec.getNextFrame();
  codec.dispose();
  descriptor.dispose();
  buffer.dispose();
  return PhotoDraft(path: path, bytes: bytes, width: w, height: h, preview: frame.image);
}

/// Décode entièrement une image (pixels RGBA) pour le traitement.
Future<SourcePixels> decodePixels(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  final frame = await codec.getNextFrame();
  codec.dispose();
  final image = frame.image;
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (data == null) throw StateError('Impossible de lire cette photo');
    return SourcePixels(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes), image.width, image.height);
  } finally {
    image.dispose();
  }
}

/// Pixels RGBA -> ui.Image (pour afficher un aperçu).
Future<ui.Image> imageFromRgba(Uint8List rgba, int width, int height) {
  final c = Completer<ui.Image>();
  ui.decodeImageFromPixels(rgba, width, height, ui.PixelFormat.rgba8888, c.complete);
  return c.future;
}

/// Pixels RGBA -> JPEG (vignette envoyée au serveur).
Future<Uint8List> rgbaToJpeg(Uint8List rgba, int width, int height, {int quality = 82}) async {
  final img = await imageFromRgba(rgba, width, height);
  final png = await img.toByteData(format: ui.ImageByteFormat.png);
  img.dispose();
  if (png == null) throw StateError('Encodage de la vignette impossible');
  return FlutterImageCompress.compressWithList(
    png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
    minWidth: width,
    minHeight: height,
    quality: quality,
    format: CompressFormat.jpeg,
  );
}
