import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

import 'pages/add_frame.dart';
import 'pages/frame_page.dart';
import 'pages/home_page.dart';
import 'pages/send_page.dart';
import 'pages/setup_wizard.dart';
import 'services/api.dart';
import 'services/app_state.dart';
import 'theme.dart';
import 'util/format.dart';
import 'widgets/common.dart';

final navigatorKey = GlobalKey<NavigatorState>();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await app.load();
  runApp(const TeleInkApp());
}

class TeleInkApp extends StatefulWidget {
  const TeleInkApp({super.key});

  @override
  State<TeleInkApp> createState() => _TeleInkAppState();
}

class _TeleInkAppState extends State<TeleInkApp> {
  StreamSubscription<List<SharedMediaFile>>? _shareSub;
  StreamSubscription<Uri>? _linkSub;

  @override
  void initState() {
    super.initState();
    // Photos partagées depuis la galerie (appli déjà ouverte)
    _shareSub = ReceiveSharingIntent.instance.getMediaStream().listen(_onShared, onError: (_) {});
    // Photos partagées alors que l'appli était fermée
    ReceiveSharingIntent.instance.getInitialMedia().then((files) {
      _onShared(files);
      ReceiveSharingIntent.instance.reset();
    }).catchError((_) {});
    // Liens teleink:// (invitation reçue par WhatsApp, SMS, mail…)
    _linkSub = AppLinks().uriLinkStream.listen(_onLink, onError: (_) {});
  }

  @override
  void dispose() {
    _shareSub?.cancel();
    _linkSub?.cancel();
    super.dispose();
  }

  /// Exécute [action] dès que le navigateur est prêt (au démarrage, il ne l'est pas encore).
  void _whenReady(void Function(BuildContext context) action) {
    void run() {
      final ctx = navigatorKey.currentContext;
      if (ctx == null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => run());
        return;
      }
      action(ctx);
    }

    WidgetsBinding.instance.addPostFrameCallback((_) => run());
  }

  void _onShared(List<SharedMediaFile> files) {
    final paths = [
      for (final f in files)
        if (f.type == SharedMediaType.image ||
            (f.type == SharedMediaType.file && RegExp(r'\.(jpe?g|png|heic|heif|webp)$', caseSensitive: false).hasMatch(f.path)))
          f.path,
    ];
    if (paths.isEmpty) return;
    _whenReady((ctx) {
      if (app.frames.isEmpty) {
        showMessage(ctx, 'Ajoutez d’abord un cadre, puis partagez à nouveau vos photos.');
        showAddFrameSheet(ctx);
        return;
      }
      navigatorKey.currentState?.push(MaterialPageRoute<void>(builder: (_) => SendPage(paths: paths)));
    });
  }

  void _onLink(Uri uri) {
    if (uri.scheme != 'teleink') return; // ex. ShareMedia-… utilisé par l'extension de partage iOS
    final q = uri.queryParameters;
    switch (uri.host) {
      case 'join':
        final id = normalizeFrameId(q['id'] ?? '');
        if (!isValidFrameId(id)) return;
        _whenReady((ctx) => _join(id, q['server']));
      case 'setup':
        final ble = q['ble'];
        _whenReady((ctx) {
          navigatorKey.currentState?.push(
            MaterialPageRoute<void>(builder: (_) => SetupWizardPage(bleName: ble)),
          );
        });
    }
  }

  /// Lien d'invitation : le cadre est ajouté directement, sans rien saisir.
  Future<void> _join(String id, String? server) async {
    final nav = navigatorKey.currentState;
    if (nav == null) return;
    if (app.frame(id) == null) {
      if ((server ?? app.defaultServer).isEmpty) {
        // Lien sans adresse de serveur, et l'appli n'en connaît aucune
        final ctx = navigatorKey.currentContext;
        if (ctx != null && ctx.mounted) await showJoinDialog(ctx, initialId: id);
        return;
      }
      try {
        final info = await app.addFrame(id, server ?? app.defaultServer);
        final ctx = navigatorKey.currentContext;
        if (ctx != null && ctx.mounted) showMessage(ctx, 'Cadre « ${info.settings.name} » ajouté');
      } on ApiException catch (e) {
        final ctx = navigatorKey.currentContext;
        if (ctx != null && ctx.mounted) {
          showMessage(ctx, e.message, error: true);
          await showJoinDialog(ctx, initialId: id, initialServer: server);
        }
        return;
      }
    }
    nav.push(MaterialPageRoute<void>(builder: (_) => FramePage(frameId: id)));
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: navigatorKey,
      title: 'TeleInk',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      locale: const Locale('fr'),
      supportedLocales: const [Locale('fr'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: const HomePage(),
    );
  }
}
