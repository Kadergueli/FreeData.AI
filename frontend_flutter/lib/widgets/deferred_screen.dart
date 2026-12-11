import 'package:flutter/material.dart';
import '../l10n/app_locale.dart';

/// Charge paresseusement un module Dart (`deferred as`) une seule fois et affiche
/// un indicateur léger pendant le téléchargement du chunk Web (avec bouton Réessayer).
class DeferredScreen extends StatefulWidget {
  final String libraryKey;
  final Future<void> Function() loadLibrary;
  final WidgetBuilder builder;

  const DeferredScreen({
    super.key,
    required this.libraryKey,
    required this.loadLibrary,
    required this.builder,
  });

  /// Précharge silencieusement un module différé en arrière-plan pour une ouverture instantanée.
  static Future<void> preload(
    String key,
    Future<void> Function() loadLibrary,
  ) {
    if (_DeferredScreenState._loaded.contains(key)) {
      return Future<void>.value();
    }
    final fut = _DeferredScreenState._inFlight.putIfAbsent(key, () async {
      try {
        await loadLibrary();
        _DeferredScreenState._loaded.add(key);
      } finally {
        _DeferredScreenState._inFlight.remove(key);
      }
    });
    return fut;
  }

  @override
  State<DeferredScreen> createState() => _DeferredScreenState();
}

class _DeferredScreenState extends State<DeferredScreen> {
  static final Set<String> _loaded = <String>{};
  static final Map<String, Future<void>> _inFlight = <String, Future<void>>{};

  Object? _error;

  @override
  void initState() {
    super.initState();
    if (!_loaded.contains(widget.libraryKey)) {
      _ensureLoaded();
    }
  }

  @override
  void didUpdateWidget(covariant DeferredScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.libraryKey != oldWidget.libraryKey &&
        !_loaded.contains(widget.libraryKey)) {
      _error = null;
      _ensureLoaded();
    }
  }

  Future<void> _load(String key) async {
    try {
      await widget.loadLibrary();
      _loaded.add(key);
    } finally {
      _inFlight.remove(key);
    }
  }

  Future<void> _ensureLoaded() async {
    final key = widget.libraryKey;
    final fut = _inFlight.putIfAbsent(key, () => _load(key));
    try {
      await fut;
      if (!mounted) return;
      if (_error != null) {
        setState(() => _error = null);
      } else {
        setState(() {});
      }
    } catch (err) {
      if (!mounted) return;
      setState(() => _error = err);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loaded.contains(widget.libraryKey)) {
      return widget.builder(context);
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.cloud_off_rounded,
                  size: 40, color: Color(0xFF64748B)),
              const SizedBox(height: 12),
              Text(
                tr('Module indisponible. Vérifiez votre connexion.'),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: () {
                  setState(() => _error = null);
                  _ensureLoaded();
                },
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: Text(tr('Réessayer')),
              ),
            ],
          ),
        ),
      );
    }
    return const Center(child: CircularProgressIndicator());
  }
}
