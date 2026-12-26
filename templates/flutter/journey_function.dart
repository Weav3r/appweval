// Integration-test support only. No Appwrite session or dashboard connection.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

typedef JourneyReply = ({int status, Object? body});

/// A synthetic endpoint for Linux tests. Inject [invoke] instead of a
/// production transport. The test handler owns the response, never the route.
class JourneyFunction {
  static const _deadline = Duration(seconds: 10);
  static const _limit = 64 * 1024;
  static const _run = String.fromEnvironment('APPWEVAL_TRACE_RUN');
  static const _header = 'x-appweval-request';
  static int _sequence = 0;
  final HttpServer _server;
  final Uri endpoint;
  bool _closed = false;

  JourneyFunction._(this._server, this.endpoint);

  static Future<JourneyFunction> start(
    FutureOr<JourneyReply> Function(Object?) handle,
  ) async {
    // The environment marker prevents accidental standalone use. Namespace
    // isolation is provided by the runner, not by this marker.
    if (const bool.fromEnvironment('dart.vm.product') ||
        const bool.fromEnvironment('dart.vm.profile') ||
        !Platform.isLinux ||
        !Platform.environment.containsKey('APPWEVAL_DART')) {
      throw StateError('Expected an appweval Linux debug journey');
    }
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final endpoint = Uri.http('127.0.0.1:${server.port}', '/invoke');
    server.listen((request) async {
      final response = request.response;
      try {
        if (request.method != 'POST' ||
            request.uri.toString() != '/invoke' ||
            request.headers.host != endpoint.host ||
            request.headers.port != endpoint.port) {
          response.statusCode = HttpStatus.notFound;
        } else if (_hasCredentials(request.headers) ||
            request.headers.contentType?.mimeType != 'application/json' ||
            request.contentLength < 0 ||
            request.contentLength > _limit) {
          response.statusCode = HttpStatus.badRequest;
        } else {
          final input = await utf8.decoder
              .bind(request)
              .join()
              .timeout(_deadline);
          final token = request.headers.value(_header);
          if (_run.isNotEmpty &&
              token != null &&
              token.startsWith('$_run.') &&
              RegExp(
                r'^[1-9][0-9]{0,3}$',
              ).hasMatch(token.substring(_run.length + 1))) {
            response.headers.set(_header, token);
          }
          final reply = await Future.sync(
            () => handle(jsonDecode(input)),
          ).timeout(_deadline);
          final output = reply.body == null
              ? <int>[]
              : utf8.encode(jsonEncode(reply.body));
          if (reply.status < 200 ||
              reply.status > 599 ||
              reply.status >= 300 && reply.status < 400 ||
              output.length > _limit) {
            throw StateError('Invalid synthetic reply');
          }
          response.statusCode = reply.status;
          response.headers.contentType = ContentType.json;
          if (output.isNotEmpty) response.add(output);
        }
      } catch (_) {
        response.statusCode = HttpStatus.internalServerError;
        // A handler failure must not look like a deliberate JSON status.
        response.headers.contentType = ContentType.text;
      } finally {
        await response.close();
      }
    });
    return JourneyFunction._(server, endpoint);
  }

  static bool _hasCredentials(HttpHeaders headers) {
    var found = false;
    headers.forEach((name, _) {
      if (name == HttpHeaders.authorizationHeader ||
          name == HttpHeaders.cookieHeader ||
          name.startsWith('x-appwrite-'))
        found = true;
    });
    return found;
  }

  /// No caller-selected origin, path, headers, redirects, proxy or retries.
  Future<JourneyReply> invoke(Object? input) async {
    if (_closed) throw StateError('Synthetic function closed');
    final List<int> bytes;
    try {
      bytes = utf8.encode(jsonEncode(input));
    } catch (_) {
      throw ArgumentError('Expected a JSON invocation');
    }
    if (bytes.length > _limit) throw ArgumentError('Oversized invocation');
    final client = HttpClient()
      ..autoUncompress = false
      ..findProxy = (_) => 'DIRECT';
    final sequence = ++_sequence;
    final trace = _run.isNotEmpty && sequence <= 9999;
    final token = '$_run.$sequence';
    void record(String status) {
      if (trace)
        print('APPWEVAL_TRACE_V1:$_run:request:$sequence:invoke:$status');
    }

    var linked = false;
    Future<JourneyReply> post() async {
      final request = await client.postUrl(endpoint);
      if (trace) request.headers.set(_header, token);
      request.followRedirects = false;
      request.headers.contentType = ContentType.json;
      request.contentLength = bytes.length;
      request.add(bytes);
      final response = await request.close();
      linked = trace && response.headers.value(_header) == token;
      if (response.headers.contentType?.mimeType != 'application/json' ||
          response.statusCode >= 300 && response.statusCode < 400) {
        throw StateError('Invalid invocation response');
      }
      final body = <int>[];
      await for (final chunk in response) {
        if (body.length + chunk.length > _limit)
          throw StateError('Oversized response');
        body.addAll(chunk);
      }
      return (
        status: response.statusCode,
        body: body.isEmpty ? null : jsonDecode(utf8.decode(body)),
      );
    }

    try {
      record('started');
      final result = await post().timeout(_deadline);
      record(linked ? 'http-${result.status}' : 'unlinked');
      return result;
    } catch (_) {
      record(linked ? 'reply-error' : 'unconfirmed');
      throw StateError('Synthetic invocation failed');
    } finally {
      client.close(force: true);
    }
  }

  Future<void> close() async {
    _closed = true;
    await _server.close(force: true);
  }
}
