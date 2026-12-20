import 'package:flutter/material.dart';

import '../models.dart';
import '../theme.dart';
import '../util/format.dart';

/// Petit bandeau des quatre encres de couleur (signature visuelle de l'appli).
class SpectraBar extends StatelessWidget {
  const SpectraBar({super.key, this.width = 96, this.height = 5});

  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(height),
      child: SizedBox(
        width: width,
        height: height,
        child: const Row(children: [
          Expanded(child: ColoredBox(color: TkColors.red)),
          Expanded(child: ColoredBox(color: TkColors.yellow)),
          Expanded(child: ColoredBox(color: TkColors.green)),
          Expanded(child: ColoredBox(color: TkColors.blue)),
        ]),
      ),
    );
  }
}

class BatteryBadge extends StatelessWidget {
  const BatteryBadge({super.key, required this.status});

  final FrameStatus status;

  @override
  Widget build(BuildContext context) {
    final pct = status.batteryPct;
    final scheme = Theme.of(context).colorScheme;
    IconData icon;
    Color color = scheme.onSurfaceVariant;
    if (status.charging) {
      icon = Icons.battery_charging_full_rounded;
      color = TkColors.green;
    } else if (pct == null) {
      icon = Icons.battery_unknown_rounded;
    } else if (pct <= 15) {
      icon = Icons.battery_alert_rounded;
      color = TkColors.red;
    } else if (pct <= 40) {
      icon = Icons.battery_3_bar_rounded;
    } else if (pct <= 75) {
      icon = Icons.battery_5_bar_rounded;
    } else {
      icon = Icons.battery_full_rounded;
    }
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(icon, size: 18, color: color),
      const SizedBox(width: 2),
      Text(
        status.charging ? 'En charge' : (pct == null ? '—' : '$pct %'),
        style: TextStyle(fontSize: 13, color: color, fontWeight: FontWeight.w600),
      ),
    ]);
  }
}

/// "Vu il y a 2 h · nouvelle photo demain à 07:00"
String statusLine(FrameInfo f) {
  final s = f.status;
  if (s.neverSeen) return 'En attente de la première connexion du cadre';
  final parts = <String>['Vu ${agoFr(s.lastSyncAt)}'];
  final next = f.queuedImages.isEmpty ? null : (f.queuedImages.first.showAt ?? s.nextDailyAt);
  if (next != null && next > 0) parts.add('nouvelle photo ${whenFr(next)}');
  return parts.join(' · ');
}

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, required this.message, this.action});

  final IconData icon;
  final String title;
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 64, color: Theme.of(context).colorScheme.primary),
          const SizedBox(height: 16),
          Text(title, style: t.titleLarge?.copyWith(fontWeight: FontWeight.w700), textAlign: TextAlign.center),
          const SizedBox(height: 8),
          Text(message, style: t.bodyMedium, textAlign: TextAlign.center),
          if (action != null) ...[const SizedBox(height: 24), action!],
        ]),
      ),
    );
  }
}

/// Vignette réseau avec coins arrondis et repli si l'image manque.
class NetThumb extends StatelessWidget {
  const NetThumb({super.key, required this.url, this.radius = 14, this.fit = BoxFit.cover});

  final String? url;
  final double radius;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final placeholder = ColoredBox(
      color: scheme.surfaceContainerHighest,
      child: Center(child: Icon(Icons.photo_outlined, color: scheme.onSurfaceVariant)),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: url == null || url!.isEmpty
          ? placeholder
          : Image.network(
              url!,
              fit: fit,
              gaplessPlayback: true,
              errorBuilder: (context, error, stack) => placeholder,
              loadingBuilder: (context, child, progress) => progress == null ? child : placeholder,
            ),
    );
  }
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 24, 12, 8),
      child: Row(children: [
        Expanded(
          child: Text(text,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
        ),
        if (trailing != null) trailing!,
      ]),
    );
  }
}

void showMessage(BuildContext context, String message, {bool error = false}) {
  final scheme = Theme.of(context).colorScheme;
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Text(message),
    backgroundColor: error ? scheme.error : null,
  ));
}

/// Libellé d'une orientation (angle horaire dont le cadre est tourné).
String rotationLabel(int r) {
  switch (r) {
    case 90:
      return 'Paysage';
    case 180:
      return 'Portrait (à l’envers)';
    case 270:
      return 'Paysage (à l’envers)';
    default:
      return 'Portrait';
  }
}

/// Choix du sens du cadre : portrait ou paysage, plus « à l'envers » si l'image
/// apparaît la tête en bas (rotation 0, 90, 180 ou 270).
class OrientationPicker extends StatelessWidget {
  const OrientationPicker({super.key, required this.value, required this.onChanged, this.showFlip = true});

  final int value;
  final ValueChanged<int> onChanged;
  final bool showFlip;

  bool get _landscape => value == 90 || value == 270;
  bool get _flipped => value == 180 || value == 270;
  static int _make(bool landscape, bool flipped) => (landscape ? 90 : 0) + (flipped ? 180 : 0);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget tile(bool landscape) {
      final selected = landscape == _landscape;
      return Expanded(
        child: GestureDetector(
          onTap: () => onChanged(_make(landscape, _flipped)),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            margin: const EdgeInsets.symmetric(horizontal: 5),
            padding: const EdgeInsets.symmetric(vertical: 16),
            decoration: BoxDecoration(
              color: selected ? scheme.primaryContainer : scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: selected ? scheme.primary : Colors.transparent, width: 2),
            ),
            child: Column(children: [
              SizedBox(
                height: 64,
                child: Center(
                  child: Container(
                    width: landscape ? 62 : 46,
                    height: landscape ? 46 : 62,
                    decoration: BoxDecoration(
                      color: const Color(0xFF2B2622),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    padding: const EdgeInsets.all(4),
                    child: const ColoredBox(
                      color: Color(0xFF2952A3),
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: FractionallySizedBox(
                          heightFactor: 0.35,
                          widthFactor: 1,
                          child: ColoredBox(color: Color(0xFF2E7D4F)),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(landscape ? 'Paysage' : 'Portrait',
                  style: TextStyle(fontWeight: selected ? FontWeight.w800 : FontWeight.w500)),
            ]),
          ),
        ),
      );
    }

    return Column(mainAxisSize: MainAxisSize.min, children: [
      Row(children: [tile(false), tile(true)]),
      if (showFlip)
        SwitchListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 6),
          title: const Text('À l’envers'),
          subtitle: const Text('Si l’image apparaît la tête en bas sur le cadre'),
          value: _flipped,
          onChanged: (v) => onChanged(_make(_landscape, v)),
        ),
    ]);
  }
}
