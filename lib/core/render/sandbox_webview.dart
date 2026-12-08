import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// Renders an agent widget inside an isolated WebView.
///
/// The HTML is the sanitised [SandboxDocument.renderHtml]: inline styles and
/// scripts are kept, but the document carries a CSP that allows no network,
/// no frames and no app-origin access. The widget is intentionally a
/// platform view; `flutter test` has no WebView platform, so callers that
/// want the text fallback check [platformSupported] first.
class SandboxWebView extends StatefulWidget {
  const SandboxWebView({super.key, required this.html, this.height});

  /// The sanitised HTML document.
  final String html;

  /// Inline preview height. Null lets the surrounding scaffold fill the
  /// space (used by the full-screen viewer).
  final double? height;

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

class _SandboxWebViewState extends State<SandboxWebView> {
  WebViewController? _controller;
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    if (SandboxWebView.platformSupported) _create();
  }

  void _create() {
    final controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.transparent)
      ..setNavigationDelegate(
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
      )
      ..loadHtmlString(widget.html);
    _controller = controller;
  }

  @override
  void didUpdateWidget(covariant SandboxWebView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.html != widget.html && _controller != null) {
      setState(() {
        _ready = false;
        _controller!.loadHtmlString(widget.html);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!SandboxWebView.platformSupported) {
      final scheme = Theme.of(context).colorScheme;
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
    return ColoredBox(
      color: Theme.of(context).colorScheme.surface,
      child: Stack(
        fit: StackFit.expand,
        children: [
          WebViewWidget(controller: controller),
          if (!_ready)
            const Center(child: CircularProgressIndicator(strokeWidth: 2)),
        ],
      ),
    );
  }
}
