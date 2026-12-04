// Read-only HTTP recorder for actual NextGen user-embed parity probes.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);
// IHDR says 30000 x 30000 (900 MP); a few bytes long.
final completedHugePng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAdTAAAHUwCAIAAADpRW/tAAAAC0lEQVR4nGNgQAUAABAAATm9j2UAAAAASUVORK5CYII=',
);

class CompletedEmbedNet extends HttpOverrides {
  final requests = <Uri>[];
  final log = <String>[];
  final headerWrites = <String>[];
  final clientSettings = <String>{};
  final redirects = <String, String>{};
  final bodies = <String, List<int>>{};
  final streamed = <String>{};

  ({int status, List<int> body, String? location, int? length}) serve(Uri uri) {
    final key = '$uri';
    if (redirects[key] case final to?) {
      return (status: 302, body: const [], location: to, length: 0);
    }
    if (bodies[key] case final body?) {
      return (
        status: 200,
        body: body,
        location: null,
        length: streamed.contains(key) ? -1 : body.length,
      );
    }
    if (uri.path.endsWith('/oembed') || uri.path.endsWith('oembed.json')) {
      final body = utf8.encode(
        jsonEncode({
          'title': 'Fixture title ${uri.host}',
          'author_name': 'Fixture author',
          'html':
              '<blockquote><p>Fixture post words</p></blockquote><script src="x"></script>',
          'thumbnail_url': uri.host == 'www.tiktok.com'
              ? 'https://p16.tiktokcdn.com/t.jpg'
              : uri.host == 'open.spotify.com'
              ? 'https://i.scdn.co/image/s.jpg'
              : 'https://tracker.example/thumb.jpg',
        }),
      );
      return (status: 200, body: body, location: null, length: body.length);
    }
    if (uri.path.endsWith('.png') || uri.path.endsWith('.jpg')) {
      return (status: 200, body: _png, location: null, length: _png.length);
    }
    return (status: 404, body: const [], location: null, length: 0);
  }

  Set<String> get hosts => {for (final u in requests) u.host};

  @override
  HttpClient createHttpClient(SecurityContext? context) => _Client(this);
}

class _Client implements HttpClient {
  _Client(this.net);
  final CompletedEmbedNet net;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    net.requests.add(url);
    return _Req(net, net.serve(url));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.isSetter) {
      net.clientSettings.add('${invocation.memberName}');
      return null;
    }
    if (invocation.isGetter) return null;
    if (invocation.memberName == #close) return null;
    net.log.add(
      'UNEXPECTED ${invocation.memberName} '
      '${invocation.positionalArguments}',
    );
    net.requests.add(Uri.parse('unexpected://${invocation.memberName}'));
    throw const SocketException('probe: unexpected request kind');
  }
}

class _Headers implements HttpHeaders {
  _Headers(this.net, [this.location]);
  final CompletedEmbedNet? net;
  final String? location;
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) =>
      net?.headerWrites.add('set $name=$value');
  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) =>
      net?.headerWrites.add('add $name=$value');
  @override
  String? value(String name) =>
      name == HttpHeaders.locationHeader ? location : null;
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.isSetter) {
      net?.headerWrites.add('setter ${invocation.memberName}');
    }
    return null;
  }
}

class _Req implements HttpClientRequest {
  _Req(this.net, this.answer);
  final CompletedEmbedNet net;
  final ({int status, List<int> body, String? location, int? length}) answer;
  late final _headers = _Headers(net);
  @override
  HttpHeaders get headers => _headers;
  @override
  List<Cookie> get cookies {
    net.headerWrites.add('cookies accessed');
    return [];
  }

  @override
  Future<HttpClientResponse> close() async => _Resp(answer);
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.isSetter) {
      net.headerWrites.add('req.${invocation.memberName}');
    }
    return null;
  }
}

class _Resp extends Stream<List<int>> implements HttpClientResponse {
  _Resp(this.answer);
  final ({int status, List<int> body, String? location, int? length}) answer;
  @override
  int get statusCode => answer.status;
  @override
  int get contentLength => answer.length ?? answer.body.length;
  @override
  HttpHeaders get headers => _Headers(null, answer.location);
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    // Chunk the body so a byte cap is enforced while streaming.
    const size = 64 * 1024;
    final chunks = <List<int>>[
      for (var i = 0; i < answer.body.length; i += size)
        answer.body.sublist(
          i,
          i + size > answer.body.length ? answer.body.length : i + size,
        ),
    ];
    return Stream<List<int>>.fromIterable(chunks).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
