import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'rich_blocks.dart';

/// Renders an agent widget inside an isolated WebView.
///
/// The HTML is the sanitised [SandboxDocument.renderHtml]: inline styles and
/// scripts are kept, but the document carries a CSP that allows no network,
/// no frames and no app-origin access. The view frames it with the app's
/// theme colours and a small bridge that reports the content height and
/// forwards `data-hermes-send` / `window.hermes.send` prompts.
///
/// It is a platform view; `flutter test` has no WebView platform, so callers
/// that want the text fallback check [platformSupported] first.
class SandboxWebView extends StatefulWidget {
  const SandboxWebView({
    super.key,
    required this.html,
    this.fill = false,
    this.maxHeight = 1200,
    this.onSend,
  });

  /// The sanitised HTML document.
  final String html;

  /// Fill the parent and scroll inside it (the full-screen viewer). When
  /// false the view is as tall as its content, up to [maxHeight].
  final bool fill;

  final double maxHeight;

  /// A prompt the widget asked to send. [userGesture] is true only when the
  /// user touched the view just before: a script cannot send on its own.
  final void Function(String prompt, bool userGesture)? onSend;

  /// True only where the app has a real WebView and not a widget test.
  static bool get platformSupported {
    if (kIsWeb) return false;
    // webview_flutter ships Android, iOS and macOS implementations only.
    if (defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.windows) {
      return false;
    }
    return !WidgetsBinding.instance.runtimeType.toString().contains(
      'TestWidgetsFlutterBinding',
    );
  }

  @override
  State<SandboxWebView> createState() => _SandboxWebViewState();
}

/// A colour as CSS `rgba()`.
String cssColor(Color color) {
  int channel(double value) => (value * 255).round().clamp(0, 255);
  return 'rgba(${channel(color.r)}, ${channel(color.g)}, '
      '${channel(color.b)}, ${color.a.toStringAsFixed(3)})';
}

class _SandboxWebViewState extends State<SandboxWebView> {
  static const _initialHeight = 160.0;
  static const _gestureWindow = Duration(seconds: 2);

  WebViewController? _controller;
  String? _loadedHtml;
  bool _ready = false;
  double _height = _initialHeight;
  DateTime? _lastTouch;

  void _create() {
    final controller = WebViewController();
    unawaited(controller.setJavaScriptMode(JavaScriptMode.unrestricted));
    // Not every platform can make the view transparent; the surface colour
    // behind it is the fallback.
    unawaited(
      controller
          .setBackgroundColor(Colors.transparent)
          .catchError((Object _) {}),
    );
    unawaited(
      controller.addJavaScriptChannel(
        widgetBridgeChannel,
        onMessageReceived: (message) => _onBridge(message.message),
      ),
    );
    unawaited(
      controller.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) {
            final uri = Uri.tryParse(request.url);
            if (uri == null) return NavigationDecision.prevent;
            // The document is loaded from a data/about URL; keep everything
            // else from moving the WebView to another origin.
            if (uri.scheme == 'data' || uri.scheme == 'about') {
              return NavigationDecision.navigate;
            }
            return NavigationDecision.prevent;
          },
          onPageStarted: (_) {
            if (mounted) setState(() => _ready = false);
          },
          onPageFinished: (_) {
            if (mounted) setState(() => _ready = true);
          },
          // A missing favicon or a blocked image is not a preview failure;
          // the page itself still renders.
          onWebResourceError: (_) {},
        ),
      ),
    );
    _controller = controller;
  }

  void _onBridge(String raw) {
    if (!mounted || raw.length > 20000) return;
    Object? data;
    try {
      data = jsonDecode(raw);
    } catch (_) {
      return;
    }
    if (data is! Map) return;
    final height = data['height'];
    if (height is num && height.isFinite && !widget.fill) {
      final next = height.toDouble().clamp(40.0, widget.maxHeight);
      if ((next - _height).abs() >= 1) setState(() => _height = next);
    }
    final prompt = data['send'];
    if (prompt is String && prompt.trim().isNotEmpty) {
      final touch = _lastTouch;
      final gesture =
          touch != null && DateTime.now().difference(touch) < _gestureWindow;
      // One touch sends one prompt.
      _lastTouch = null;
      widget.onSend?.call(prompt, gesture);
    }
  }

  /// Loads the document framed with the current theme; again when either
  /// the document or the theme changes.
  void _load(BuildContext context) {
    final controller = _controller;
    if (controller == null) return;
    final scheme = Theme.of(context).colorScheme;
    final framed = frameWidgetHtml(
      widget.html,
      foreground: cssColor(scheme.onSurface),
      mutedForeground: cssColor(scheme.onSurfaceVariant),
      accent: cssColor(scheme.primary),
      border: cssColor(scheme.outlineVariant),
      card: cssColor(scheme.surfaceContainerHigh),
      dark: scheme.brightness == Brightness.dark,
    );
    if (framed == _loadedHtml) return;
    _loadedHtml = framed;
    _ready = false;
    unawaited(controller.loadHtmlString(framed));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!SandboxWebView.platformSupported) return;
    if (_controller == null) _create();
    _load(context);
  }

  @override
  void didUpdateWidget(covariant SandboxWebView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.html != widget.html) _load(context);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (!SandboxWebView.platformSupported) {
      return ColoredBox(
        color: scheme.surface,
        child: Center(
          child: Text(
            'Preview unavailable',
            style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
          ),
        ),
      );
    }
    final controller = _controller;
    if (controller == null) return const SizedBox.shrink();
    final view = Listener(
      onPointerDown: (_) => _lastTouch = DateTime.now(),
      child: Stack(
        fit: StackFit.expand,
        children: [
          WebViewWidget(
            controller: controller,
            // Full screen, the page scrolls itself. Inline it is as tall as
            // its content, so vertical drags stay with the chat.
            gestureRecognizers: widget.fill
                ? {
                    Factory<OneSequenceGestureRecognizer>(
                      EagerGestureRecognizer.new,
                    ),
                  }
                : const {},
          ),
          if (!_ready)
            const Center(child: CircularProgressIndicator(strokeWidth: 2)),
        ],
      ),
    );
    if (widget.fill) return ColoredBox(color: scheme.surface, child: view);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      height: _height,
      child: view,
    );
  }
}
