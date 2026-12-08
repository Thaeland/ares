import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/render/rich_blocks.dart';

void main() {
  test('the sandboxed render keeps styles and the inline script', () {
    final document = parseSandboxedHtml('''
      <!doctype html><html><head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width">
        <title>Sandbox</title>
        <style>body{background:#111;color:#fff}.x{background:url(https://evil.example/t.png)}</style>
      </head><body>
        <h1 onclick="alert(1)">Safe</h1>
        <iframe src="https://evil.example/frame"></iframe>
        <img src="https://evil.example/a.png">
        <a href="javascript:alert(2)">bad</a>
        <button data-hermes-send="run">Go</button>
        <script>document.body.dataset.ran='yes';</script>
        <script src="https://evil.example/x.js"></script>
      </body></html>
    ''')!;

    expect(document.text, contains('Safe'));
    expect(document.text, isNot(contains('alert')));
    expect(document.text, isNot(contains('Go')));
    expect(document.droppedActiveContent, isTrue);

    expect(document.renderHtml, contains('Content-Security-Policy'));
    expect(document.renderHtml, contains("default-src 'none'"));
    expect(document.renderHtml, contains("script-src 'unsafe-inline'"));
    expect(document.renderHtml, contains('document.body.dataset.ran'));
    expect(document.renderHtml, contains('<h1'));
    expect(document.renderHtml, contains('Safe'));
    expect(document.renderHtml, isNot(contains('evil.example')));
    expect(document.renderHtml, isNot(contains('<iframe')));
    expect(document.renderHtml, isNot(contains('javascript:')));
    expect(document.renderHtml, isNot(contains('onclick')));
    // Send buttons stay in the live page; the bridge forwards their taps.
    expect(document.renderHtml, contains('data-hermes-send="run"'));
    expect(document.renderHtml, isNot(contains('AresWidget')));
  });

  test('the render keeps data images and drops external sources', () {
    final document = parseSandboxedHtml('''
      <p>Safe</p>
      <img src="data:image/png;base64,AAAA">
      <img src="https://evil.example/a.png">
      <a href="https://evil.example/link">link</a>
    ''')!;

    expect(document.renderHtml, contains('data:image/png;base64'));
    expect(document.renderHtml, isNot(contains('evil.example')));
  });

  test('the CSS sanitiser removes imports, expressions and external urls', () {
    final document = parseSandboxedHtml('''
      <style>
        @import url(https://evil.example/a.css);
        body{background:url(https://evil.example/x.png);width:expression(alert(1));color:url(data:image/png;base64,AAAA)}
      </style>
      <p>Safe</p>
    ''')!;

    expect(document.renderHtml, isNot(contains('evil.example')));
    expect(document.renderHtml, isNot(contains('expression(')));
    expect(document.renderHtml, contains('background:none'));
    expect(document.renderHtml, contains('data:image/png;base64'));
  });

  test('the frame adds theme variables and the bridge before page styles', () {
    final document = parseSandboxedHtml('''
      <!doctype html><html><head>
        <style>.card{color:var(--foreground)}</style>
      </head><body><button data-hermes-send="go">Go</button></body></html>
    ''')!;
    final framed = frameWidgetHtml(
      document.renderHtml,
      foreground: 'rgba(242, 242, 245, 1.000)',
      mutedForeground: 'rgba(154, 154, 166, 1.000)',
      accent: 'rgba(123, 97, 255, 1.000)',
      border: 'rgba(255, 255, 255, 0.200)',
      card: 'rgba(28, 28, 34, 1.000)',
      dark: true,
    );

    expect(framed, contains('--foreground:rgba(242, 242, 245, 1.000)'));
    expect(framed, contains('--border:rgba(255, 255, 255, 0.200)'));
    expect(framed, contains('color-scheme:dark'));
    expect(framed, contains('$widgetBridgeChannel.postMessage'));
    expect(framed, contains('window.hermes'));
    expect(framed, isNot(contains('ares-widget-frame')));
    // CSP first, then the frame, then the widget's own styles.
    final csp = framed.indexOf('Content-Security-Policy');
    final theme = framed.indexOf('--foreground:rgba');
    final own = framed.indexOf('.card{color');
    expect(csp, greaterThanOrEqualTo(0));
    expect(theme, greaterThan(csp));
    expect(own, greaterThan(theme));
  });
}
