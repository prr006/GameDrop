import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

// ignore: unnecessary_import
import 'package:flutter/painting.dart';
// ignore: unnecessary_import
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Deterministic HTTP layer so Image.network renders real cover art in
/// screenshot tests without network access.
class FakeImageHttpOverrides extends HttpOverrides {
  FakeImageHttpOverrides(this.images);

  final Map<String, Uint8List> images;

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      _FakeHttpClient(images);
}

class _FakeHttpClient implements HttpClient {
  _FakeHttpClient(this.images);

  final Map<String, Uint8List> images;

  @override
  bool autoUncompress = false;

  @override
  Duration idleTimeout = const Duration(seconds: 15);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async =>
      _FakeRequest(images[url.toString()] ?? Uint8List(0));

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _FakeRequest(images[url.toString()] ?? Uint8List(0));
}

class _FakeHeaders implements HttpHeaders {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;

  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {}
}

class _FakeRequest implements HttpClientRequest {
  _FakeRequest(this.body);

  final Uint8List body;

  @override
  final HttpHeaders headers = _FakeHeaders();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;

  @override
  Future<HttpClientResponse> close() async => _FakeResponse(body);
}

class _FakeResponse extends Stream<List<int>> implements HttpClientResponse {
  _FakeResponse(this.bytes);

  final Uint8List bytes;

  @override
  int get statusCode => HttpStatus.ok;

  @override
  int get contentLength => bytes.length;

  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return Stream<List<int>>.fromIterable(<List<int>>[bytes]).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }
}

/// Loads cover images into the image cache so goldens render instantly.
Future<void> precacheCovers(WidgetTester tester) async {
  const urls = [
    'https://covers.gamedrop.test/celestia.png',
    'https://covers.gamedrop.test/echoes.png',
    'https://covers.gamedrop.test/driftland.png',
    'https://covers.gamedrop.test/starfall.png',
  ];
  await tester.runAsync(() async {
    for (final url in urls) {
      final provider = NetworkImage(url);
      final completer = Completer<void>();
      final stream = provider.resolve(const ImageConfiguration());
      final listener = ImageStreamListener(
        (ImageInfo info, bool synchronousCall) {
          if (!completer.isCompleted) completer.complete();
        },
        onError: (Object error, StackTrace? stackTrace) {
          if (!completer.isCompleted) completer.complete();
        },
      );
      stream.addListener(listener);
      await completer.future;
      stream.removeListener(listener);
    }
  });
}

/// Loads the DejaVu fonts (subset, see test/fonts) as the app's Roboto
/// family so goldens show real typography instead of Ahem blocks.
Future<void> loadTestFonts() async {
  Future<ByteData> fontBytes(String path) async {
    final data = await File(path).readAsBytes();
    return ByteData.view(data.buffer, data.offsetInBytes, data.lengthInBytes);
  }

  final loader = FontLoader('Roboto')
    ..addFont(fontBytes('test/fonts/DejaVuSans.ttf'))
    ..addFont(fontBytes('test/fonts/DejaVuSans-Bold.ttf'));
  await loader.load();
}
