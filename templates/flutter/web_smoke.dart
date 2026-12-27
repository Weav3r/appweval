// Offline browser fixture for test/web_smoke.dart. No backend configuration.
import 'dart:js_interop';
import 'package:flutter/material.dart';

@JS('document.title')
external set _title(JSString value);
@JS('fetch')
external JSPromise<_Reply> _fetch(JSString path);
extension type _Reply(JSObject _) implements JSObject {
  external int get status;
}

bool _failed = false;

void main() {
  FlutterError.onError = (_) {
    _failed = true;
    _title = 'error'.toJS;
  };
  runApp(const MaterialApp(home: _Page()));
}

class _Page extends StatefulWidget {
  const _Page();
  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  String state = 'start';

  Future<void> submit() async {
    if (state != 'start' && state != 'retry') return;
    setState(() => state = 'pending');
    final reply = await _fetch('/check'.toJS).toDart;
    setState(
      () => state = switch (reply.status) {
        503 => 'retry',
        204 => 'done',
        _ => 'error',
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_failed)
        _title = '${size.width.round()}x${size.height.round()}:$state'.toJS;
    });
    return Scaffold(
      body: Center(
        child: FilledButton(onPressed: submit, child: Text(state)),
      ),
    );
  }
}
