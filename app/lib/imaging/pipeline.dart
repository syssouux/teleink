// Préparation d'une photo pour un panneau E Ink Spectra 6 (6 couleurs).
//
// Étapes (exécutées dans un isolate pour ne pas figer l'interface), faites deux
// fois : pour le cadre en portrait (1200 x 1600) et en paysage (1600 x 1200).
// Le serveur fournit à chaque cadre la version qui correspond à son orientation.
//  1. la zone choisie (recadrage, zoom) remplit l'écran si son format est
//     proche, sinon elle est affichée entière avec des bandes blanches ;
//     rééchantillonnage en lumière linéaire (moyenne de surface, sans crénelage) ;
//  2. retouche dans l'espace Oklab : niveaux automatiques, netteté, courbe en S,
//     saturation + vibrance (couleurs plus franches, peau et gris préservés) ;
//  3. compression de la plage de luminance vers celle du panneau (son blanc est
//     un gris clair) et adaptation à son point blanc ;
//  4. tramage Floyd-Steinberg en serpentin : erreur diffusée en lumière linéaire,
//     couleur choisie au plus proche en Oklab parmi les couleurs *mesurées* du
//     panneau (méthode décrite par aitjcize/esp32-photoframe, licence MIT),
//     gris rendus en noir et blanc purs (pas de bruit coloré) ;
//  5. rotation vers l'orientation native du panneau, compactage 4 bits/pixel,
//     compression deflate (≈ 150 à 450 Ko au lieu de 960 Ko).

import 'dart:io' show ZLibEncoder;
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import '../models.dart';

// Réglages du rendu (un seul, éclatant, pensé pour les encres Spectra 6)
const _autoLevel = 0.7; // étirement des niveaux
const _contrast = 0.32; // courbe en S
const _gamma = 0.93; // éclaircit un peu les tons moyens
const _saturation = 1.32;
const _vibrance = 0.35; // renforce surtout les couleurs ternes
const _sharpen = 0.45;
const _diffusion = 1.0;
const _maxCropLoss = 0.08; // au-delà, bandes blanches plutôt que de rogner la photo

/// Photo décodée (pixels RGBA, orientation EXIF déjà appliquée).
class SourcePixels {
  SourcePixels(this.rgba, this.width, this.height);

  final Uint8List rgba;
  final int width;
  final int height;
}

/// Zone de la photo choisie par l'utilisateur, en fractions (0..1) de la photo.
class CropRect {
  const CropRect(this.left, this.top, this.width, this.height);

  static const full = CropRect(0, 0, 1, 1);

  final double left;
  final double top;
  final double width;
  final double height;
}

class PreparedPhoto {
  PreparedPhoto({
    required this.portrait,
    required this.landscape,
    required this.thumb,
    required this.thumbWidth,
    required this.thumbHeight,
  });

  /// Images natives du panneau compressées (deflate brut) : cadre en portrait (0°)…
  final Uint8List portrait;

  /// … et en paysage (90°). Les rotations de 180° sont faites par le cadre.
  final Uint8List landscape;

  /// Vignette couleur (RGBA) de la zone choisie, pour l'appli.
  final Uint8List thumb;
  final int thumbWidth;
  final int thumbHeight;
}

Future<PreparedPhoto> preparePhoto(
  SourcePixels src,
  CropRect crop, {
  int nativeWidth = 1200,
  int nativeHeight = 1600,
  PanelPalette palette = PanelPalette.spectra6,
}) {
  return Isolate.run(() => preparePhotoSync(src, crop,
      nativeWidth: nativeWidth, nativeHeight: nativeHeight, palette: palette));
}

PreparedPhoto preparePhotoSync(
  SourcePixels src,
  CropRect crop, {
  int nativeWidth = 1200,
  int nativeHeight = 1600,
  PanelPalette palette = PanelPalette.spectra6,
}) {
  final lut = Float32List(256);
  for (var i = 0; i < 256; i++) {
    lut[i] = _srgbToLinear(i / 255.0);
  }
  final nw = nativeWidth, nh = nativeHeight;
  final encoder = ZLibEncoder(raw: true, level: 9);
  final p = packNative(_ditherView(src, lut, crop, nw, nh, palette), nw, nh, nw, nh, 0);
  final zp = Uint8List.fromList(encoder.convert(p));
  final l = packNative(_ditherView(src, lut, crop, nh, nw, palette), nh, nw, nw, nh, 90);
  final zl = Uint8List.fromList(encoder.convert(l));

  // Vignette : la zone choisie, en couleurs d'origine (≤ 640 px)
  final cw = crop.width * src.width, ch = crop.height * src.height;
  final ts = math.min(1.0, 640 / math.max(cw, ch));
  final thw = math.max(1, (cw * ts).round()), thh = math.max(1, (ch * ts).round());
  final lin = _resample(src, lut, crop.left * src.width, crop.top * src.height, cw, ch, thw, thh);
  final thumb = Uint8List(thw * thh * 4);
  for (var i = 0; i < thw * thh; i++) {
    thumb[i * 4] = (_linearToSrgb(lin[i * 3]) * 255).round();
    thumb[i * 4 + 1] = (_linearToSrgb(lin[i * 3 + 1]) * 255).round();
    thumb[i * 4 + 2] = (_linearToSrgb(lin[i * 3 + 2]) * 255).round();
    thumb[i * 4 + 3] = 255;
  }
  return PreparedPhoto(portrait: zp, landscape: zl, thumb: thumb, thumbWidth: thw, thumbHeight: thh);
}

// ---------------------------------------------------------------------------
// Conversions de couleur
// ---------------------------------------------------------------------------

double _srgbToLinear(double c) =>
    c <= 0.04045 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();

double _linearToSrgb(double l) {
  if (l <= 0) return 0;
  if (l >= 1) return 1;
  return l <= 0.0031308 ? l * 12.92 : 1.055 * math.pow(l, 1 / 2.4).toDouble() - 0.055;
}

double _cbrt(double x) => x <= 0 ? 0 : math.pow(x, 1 / 3).toDouble();

/// Oklab (Björn Ottosson) depuis RVB linéaire. Écrit L, a, b dans out[o..o+2].
void _toOklab(double r, double g, double b, List<double> out, int o) {
  final l = _cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b);
  final m = _cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b);
  final s = _cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b);
  out[o] = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s;
  out[o + 1] = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s;
  out[o + 2] = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s;
}

void _fromOklab(double lL, double a, double b, List<double> out, int o) {
  final l_ = lL + 0.3963377774 * a + 0.2158037573 * b;
  final m_ = lL - 0.1055613458 * a - 0.0638541728 * b;
  final s_ = lL - 0.0894841775 * a - 1.2914855480 * b;
  final l = l_ * l_ * l_;
  final m = m_ * m_ * m_;
  final s = s_ * s_ * s_;
  out[o] = (4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s).clamp(0.0, 1.0);
  out[o + 1] = (-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s).clamp(0.0, 1.0);
  out[o + 2] = (-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s).clamp(0.0, 1.0);
}

// ---------------------------------------------------------------------------
// Rééchantillonnage séparable (moyenne de surface en réduction, bilinéaire sinon)
// ---------------------------------------------------------------------------

class _Axis {
  _Axis(this.start, this.count, this.weights, this.stride);

  final Int32List start;
  final Int32List count;
  final Float32List weights;
  final int stride;
}

_Axis _axisWeights(int srcLen, double offset, double span, int outLen) {
  final scale = span / outLen; // pixels source par pixel de sortie
  final stride = scale > 1 ? scale.ceil() + 2 : 2;
  final start = Int32List(outLen);
  final count = Int32List(outLen);
  final w = Float32List(outLen * stride);
  for (var o = 0; o < outLen; o++) {
    if (scale > 1) {
      final a = offset + o * scale;
      final b = a + scale;
      var i0 = a.floor();
      var i1 = b.ceil() - 1;
      if (i0 < 0) i0 = 0;
      if (i1 > srcLen - 1) i1 = srcLen - 1;
      if (i1 < i0) i1 = i0;
      var n = i1 - i0 + 1;
      if (n > stride) n = stride;
      var sum = 0.0;
      for (var k = 0; k < n; k++) {
        final i = i0 + k;
        final cover = math.min(b, i + 1.0) - math.max(a, i.toDouble());
        final v = cover > 0 ? cover : 0.0;
        w[o * stride + k] = v;
        sum += v;
      }
      if (sum <= 0) {
        w[o * stride] = 1;
        sum = 1;
        n = 1;
      }
      for (var k = 0; k < n; k++) {
        w[o * stride + k] /= sum;
      }
      start[o] = i0;
      count[o] = n;
    } else {
      final c = offset + (o + 0.5) * scale - 0.5;
      var i0 = c.floor();
      final t = c - i0;
      if (i0 < 0) {
        start[o] = 0;
        count[o] = 1;
        w[o * stride] = 1;
      } else if (i0 >= srcLen - 1) {
        start[o] = srcLen - 1;
        count[o] = 1;
        w[o * stride] = 1;
      } else {
        start[o] = i0;
        count[o] = 2;
        w[o * stride] = 1 - t;
        w[o * stride + 1] = t;
      }
    }
  }
  return _Axis(start, count, w, stride);
}

/// Rééchantillonne la zone (x0, y0, cw, ch) de la source vers outW x outH,
/// en lumière linéaire. Retourne un tableau RVB flottant (3 valeurs par pixel).
Float32List _resample(SourcePixels src, Float32List lut, double x0, double y0, double cw, double ch,
    int outW, int outH) {
  final ax = _axisWeights(src.width, x0, cw, outW);
  final ay = _axisWeights(src.height, y0, ch, outH);
  var rowMin = src.height;
  var rowMax = 0;
  for (var o = 0; o < outH; o++) {
    rowMin = math.min(rowMin, ay.start[o]);
    rowMax = math.max(rowMax, ay.start[o] + ay.count[o] - 1);
  }
  final rows = rowMax - rowMin + 1;
  final tmp = Float32List(rows * outW * 3);
  final px = src.rgba;
  final sw = src.width;
  // Passe horizontale (uniquement sur les lignes utiles)
  for (var r = 0; r < rows; r++) {
    final sy = rowMin + r;
    final rowOff = sy * sw * 4;
    final tOff = r * outW * 3;
    for (var o = 0; o < outW; o++) {
      final s0 = ax.start[o];
      final n = ax.count[o];
      final wo = o * ax.stride;
      var rr = 0.0, gg = 0.0, bb = 0.0;
      for (var k = 0; k < n; k++) {
        final p = rowOff + (s0 + k) * 4;
        final wk = ax.weights[wo + k];
        rr += lut[px[p]] * wk;
        gg += lut[px[p + 1]] * wk;
        bb += lut[px[p + 2]] * wk;
      }
      tmp[tOff + o * 3] = rr;
      tmp[tOff + o * 3 + 1] = gg;
      tmp[tOff + o * 3 + 2] = bb;
    }
  }
  // Passe verticale
  final out = Float32List(outW * outH * 3);
  for (var o = 0; o < outH; o++) {
    final s0 = ay.start[o] - rowMin;
    final n = ay.count[o];
    final wo = o * ay.stride;
    final dOff = o * outW * 3;
    for (var x = 0; x < outW * 3; x++) {
      var acc = 0.0;
      for (var k = 0; k < n; k++) {
        acc += tmp[(s0 + k) * outW * 3 + x] * ay.weights[wo + k];
      }
      out[dOff + x] = acc;
    }
  }
  return out;
}

/// Recadrage + retouche + tramage pour une vue tw x th (sens de lecture).
/// Retourne l'indice de palette (0..5) de chaque pixel.
Uint8List _ditherView(SourcePixels src, Float32List lut, CropRect crop, int tw, int th, PanelPalette palette) {
  final n = tw * th;

  // Couleurs perçues du panneau, en linéaire et en Oklab
  const allowed = [0, 1, 2, 3, 4, 5];
  final palLin = List<double>.filled(18, 0);
  final palLab = List<double>.filled(18, 0);
  for (var k = 0; k < 6; k++) {
    final c = palette.rgb[k];
    palLin[k * 3] = _srgbToLinear(c[0] / 255.0);
    palLin[k * 3 + 1] = _srgbToLinear(c[1] / 255.0);
    palLin[k * 3 + 2] = _srgbToLinear(c[2] / 255.0);
    _toOklab(palLin[k * 3], palLin[k * 3 + 1], palLin[k * 3 + 2], palLab, k * 3);
  }

  // 1. Géométrie : la zone choisie remplit l'écran si son format est proche,
  //    sinon elle est affichée entière avec des bandes blanches.
  var cx = crop.left * src.width;
  var cy = crop.top * src.height;
  var cw = crop.width * src.width;
  var ch = crop.height * src.height;
  final img = Float32List(n * 3);
  var rx = 0, ry = 0, rw = tw, rh = th; // zone occupée par la photo
  final ratio = (cw / ch) / (tw / th);
  final lost = 1 - math.min(ratio, 1 / ratio); // part perdue si on remplissait l'écran
  if (lost <= _maxCropLoss) {
    if (ratio > 1) {
      final w2 = ch * tw / th;
      cx += (cw - w2) / 2;
      cw = w2;
    } else {
      final h2 = cw * th / tw;
      cy += (ch - h2) / 2;
      ch = h2;
    }
    img.setAll(0, _resample(src, lut, cx, cy, cw, ch, tw, th));
  } else {
    final scale = math.min(tw / cw, th / ch);
    rw = math.max(1, (cw * scale).round());
    rh = math.max(1, (ch * scale).round());
    rx = (tw - rw) ~/ 2;
    ry = (th - rh) ~/ 2;
    final part = _resample(src, lut, cx, cy, cw, ch, rw, rh);
    img.fillRange(0, img.length, 1.0);
    for (var y = 0; y < rh; y++) {
      final d = ((ry + y) * tw + rx) * 3;
      img.setRange(d, d + rw * 3, part, y * rw * 3);
    }
  }
  bool inPhoto(int i) {
    final x = i % tw;
    final y = i ~/ tw;
    return x >= rx && x < rx + rw && y >= ry && y < ry + rh;
  }

  // 2. Passage en Oklab
  final lab = Float32List(n * 3);
  final tmp3 = List<double>.filled(3, 0);
  for (var i = 0; i < n; i++) {
    _toOklab(img[i * 3], img[i * 3 + 1], img[i * 3 + 2], tmp3, 0);
    lab[i * 3] = tmp3[0];
    lab[i * 3 + 1] = tmp3[1];
    lab[i * 3 + 2] = tmp3[2];
  }

  // Niveaux automatiques (sur la photo seulement)
  {
    final hist = Int32List(1024);
    var count = 0;
    for (var i = 0; i < n; i++) {
      if (!inPhoto(i)) continue;
      final b = (lab[i * 3] * 1023).round().clamp(0, 1023);
      hist[b]++;
      count++;
    }
    if (count > 0) {
      int pct(double q) {
        final target = (count * q).round();
        var acc = 0;
        for (var b = 0; b < 1024; b++) {
          acc += hist[b];
          if (acc >= target) return b;
        }
        return 1023;
      }

      final lo = pct(0.005) / 1023.0;
      final hi = pct(0.995) / 1023.0;
      if (hi - lo > 0.15) {
        for (var i = 0; i < n; i++) {
          if (!inPhoto(i)) continue;
          final l = lab[i * 3];
          final stretched = ((l - lo) / (hi - lo)).clamp(0.0, 1.0);
          lab[i * 3] = l + (stretched - l) * _autoLevel;
        }
      }
    }
  }

  // Netteté (masque flou sur la luminance)
  {
    final lum = Float32List(n);
    for (var i = 0; i < n; i++) {
      lum[i] = lab[i * 3];
    }
    final blur = _boxBlur(_boxBlur(lum, tw, th, 1), tw, th, 1);
    for (var i = 0; i < n; i++) {
      lab[i * 3] = (lum[i] + (lum[i] - blur[i]) * _sharpen).clamp(0.0, 1.0);
    }
  }

  // Courbe en S, gamma, saturation/vibrance, compression vers la plage du panneau
  final blackL = palLab[0];
  final whiteL = palLab[3];
  // Neutralité de chaque pixel (1 = gris) : guide le tramage vers le noir et le
  // blanc dans les gris, pour éviter le « bruit » rouge/vert/bleu.
  final neutral = Float32List(n);
  for (var i = 0; i < n; i++) {
    var l = lab[i * 3].clamp(0.0, 1.0);
    final s = l * l * (3 - 2 * l);
    l = l + (s - l) * _contrast;
    if (l > 0) l = math.pow(l, _gamma).toDouble();
    var a = lab[i * 3 + 1];
    var b = lab[i * 3 + 2];
    final c = math.sqrt(a * a + b * b);
    final boost = _saturation * (1 + _vibrance * (1 - math.min(c / 0.2, 1.0)));
    // les gris restent gris : pas d'amplification des dominantes ni du bruit
    final protect = math.min(c / 0.04, 1.0);
    final f = 1 + (boost - 1) * protect;
    a *= f;
    b *= f;
    final r = math.min(c * f / _neutralChroma, 1.0);
    neutral[i] = 1 - r * r;
    lab[i * 3] = blackL + l * (whiteL - blackL);
    lab[i * 3 + 1] = a;
    lab[i * 3 + 2] = b;
  }
  // Adaptation au blanc du panneau (légèrement bleuté) : un gris de la photo
  // tombe exactement sur l'axe noir-blanc des encres.
  final wY = whiteL * whiteL * whiteL;
  final adR = palLin[3] / wY, adG = palLin[4] / wY, adB = palLin[5] / wY;
  for (var i = 0; i < n; i++) {
    _fromOklab(lab[i * 3], lab[i * 3 + 1], lab[i * 3 + 2], tmp3, 0);
    if (inPhoto(i)) {
      img[i * 3] = (tmp3[0] * adR).clamp(0.0, 1.0);
      img[i * 3 + 1] = (tmp3[1] * adG).clamp(0.0, 1.0);
      img[i * 3 + 2] = (tmp3[2] * adB).clamp(0.0, 1.0);
    } else {
      neutral[i] = 1;
      // marges : blanc exact du panneau, aucune erreur à diffuser
      img[i * 3] = palLin[3];
      img[i * 3 + 1] = palLin[4];
      img[i * 3 + 2] = palLin[5];
    }
  }

  // 4. Tramage
  return _dither(img, neutral, tw, th, palLin, palLab, allowed, _diffusion);
}

Float32List _boxBlur(Float32List v, int w, int h, int r) {
  final tmp = Float32List(v.length);
  final out = Float32List(v.length);
  final win = 2 * r + 1;
  for (var y = 0; y < h; y++) {
    final o = y * w;
    var acc = 0.0;
    for (var k = -r; k <= r; k++) {
      acc += v[o + k.clamp(0, w - 1)];
    }
    for (var x = 0; x < w; x++) {
      tmp[o + x] = acc / win;
      acc += v[o + math.min(x + r + 1, w - 1)] - v[o + math.max(x - r, 0)];
    }
  }
  for (var x = 0; x < w; x++) {
    var acc = 0.0;
    for (var k = -r; k <= r; k++) {
      acc += tmp[k.clamp(0, h - 1) * w + x];
    }
    for (var y = 0; y < h; y++) {
      out[y * w + x] = acc / win;
      acc += tmp[math.min(y + r + 1, h - 1) * w + x] - tmp[math.max(y - r, 0) * w + x];
    }
  }
  return out;
}

// Réglages du tramage
const _lightnessWeight = 1.4; // la luminance compte un peu plus que la teinte
const _neutralChroma = 0.045; // en dessous (chroma Oklab), un pixel est considéré gris
const _neutralPenalty = 4.0; // force du « noir et blanc seulement » dans les gris

/// Floyd-Steinberg en serpentin. Retourne l'indice de palette (0..5) de chaque pixel.
///
/// Pour chaque pixel (couleur + erreur accumulée), on choisit l'encre la plus
/// proche en Oklab. Dans les zones neutres de la photo ([neutral] proche de 1),
/// les encres colorées sont pénalisées : les gris sont rendus en noir et blanc
/// purs au lieu d'un mélange bruité rouge/vert/bleu.
Uint8List _dither(Float32List img, Float32List neutral, int w, int h, List<double> palLin, List<double> palLab,
    List<int> allowed, double diffusion) {
  // Table : couleur sRGB quantifiée sur 64 niveaux par canal -> Oklab
  const q = 64;
  final labLut = Float32List(q * q * q * 3);
  final lab = List<double>.filled(3, 0);
  final levels = Float32List(q);
  for (var i = 0; i < q; i++) {
    levels[i] = _srgbToLinear((i + 0.5) / q);
  }
  var o = 0;
  for (var r = 0; r < q; r++) {
    for (var g = 0; g < q; g++) {
      for (var b = 0; b < q; b++) {
        _toOklab(levels[r], levels[g], levels[b], lab, 0);
        labLut[o++] = lab[0];
        labLut[o++] = lab[1];
        labLut[o++] = lab[2];
      }
    }
  }
  // Linéaire -> indice sRGB 0..63
  final toIdx = Uint8List(4096);
  for (var i = 0; i < 4096; i++) {
    toIdx[i] = math.min(q - 1, (_linearToSrgb(i / 4095.0) * q).floor());
  }
  final nAllowed = allowed.length;
  final pk = Int32List.fromList(allowed);
  final pL = Float32List(nAllowed), pA = Float32List(nAllowed), pB = Float32List(nAllowed), pC = Float32List(nAllowed);
  for (var j = 0; j < nAllowed; j++) {
    final k = allowed[j];
    pL[j] = palLab[k * 3];
    pA[j] = palLab[k * 3 + 1];
    pB[j] = palLab[k * 3 + 2];
    // le noir et le blanc sont les encres « neutres » : jamais pénalisées
    pC[j] = k <= 1 ? 0 : math.sqrt(pA[j] * pA[j] + pB[j] * pB[j]);
  }

  final out = Uint8List(w * h);
  var cur = Float32List(w * 3);
  var next = Float32List(w * 3);
  for (var y = 0; y < h; y++) {
    final ltr = y.isEven;
    for (var step = 0; step < w; step++) {
      final x = ltr ? step : w - 1 - step;
      final i = y * w + x;
      final p = i * 3;
      final e = x * 3;
      final vr = (img[p] + cur[e]).clamp(0.0, 1.0);
      final vg = (img[p + 1] + cur[e + 1]).clamp(0.0, 1.0);
      final vb = (img[p + 2] + cur[e + 2]).clamp(0.0, 1.0);
      final li = ((toIdx[(vr * 4095).round()] * q + toIdx[(vg * 4095).round()]) * q + toIdx[(vb * 4095).round()]) * 3;
      final cl = labLut[li], ca = labLut[li + 1], cb = labLut[li + 2];
      final pen = _neutralPenalty * neutral[i];
      var best = 0;
      var bestD = double.infinity;
      for (var j = 0; j < nAllowed; j++) {
        final dl = cl - pL[j];
        final da = ca - pA[j];
        final db = cb - pB[j];
        final d = _lightnessWeight * dl * dl + da * da + db * db + pen * pC[j];
        if (d < bestD) {
          bestD = d;
          best = j;
        }
      }
      final k = pk[best];
      out[i] = k;
      final er = (vr - palLin[k * 3]) * diffusion;
      final eg = (vg - palLin[k * 3 + 1]) * diffusion;
      final eb = (vb - palLin[k * 3 + 2]) * diffusion;
      final fwd = ltr ? x + 1 : x - 1;
      final back = ltr ? x - 1 : x + 1;
      if (fwd >= 0 && fwd < w) {
        cur[fwd * 3] += er * 7 / 16;
        cur[fwd * 3 + 1] += eg * 7 / 16;
        cur[fwd * 3 + 2] += eb * 7 / 16;
        next[fwd * 3] += er / 16;
        next[fwd * 3 + 1] += eg / 16;
        next[fwd * 3 + 2] += eb / 16;
      }
      if (back >= 0 && back < w) {
        next[back * 3] += er * 3 / 16;
        next[back * 3 + 1] += eg * 3 / 16;
        next[back * 3 + 2] += eb * 3 / 16;
      }
      next[e] += er * 5 / 16;
      next[e + 1] += eg * 5 / 16;
      next[e + 2] += eb * 5 / 16;
    }
    final t = cur;
    cur = next;
    next = t;
    next.fillRange(0, next.length, 0);
  }
  return out;
}

/// Convertit les indices (sens de lecture, tw x th) en image native compactée.
/// Même convention que le firmware (gfx.h) : rotation = angle horaire du cadre.
Uint8List packNative(Uint8List idx, int tw, int th, int nw, int nh, int rotation) {
  const codes = PanelPalette.codes;
  final out = Uint8List(nw * nh ~/ 2);
  int at(int nx, int ny) {
    int lx, ly;
    switch (rotation) {
      case 90:
        lx = nh - 1 - ny;
        ly = nx;
        break;
      case 180:
        lx = nw - 1 - nx;
        ly = nh - 1 - ny;
        break;
      case 270:
        lx = ny;
        ly = nw - 1 - nx;
        break;
      default:
        lx = nx;
        ly = ny;
    }
    return codes[idx[ly * tw + lx]];
  }

  var o = 0;
  for (var ny = 0; ny < nh; ny++) {
    for (var nx = 0; nx < nw; nx += 2) {
      out[o++] = (at(nx, ny) << 4) | at(nx + 1, ny);
    }
  }
  return out;
}
