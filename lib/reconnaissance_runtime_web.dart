import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

@JS('globalThis')
external JSObject get _global;

Future<void>? _chargement;

Future<void> preparerRuntimeReconnaissance() async {
  final enCours = _chargement;
  if (enCours != null) return enCours;
  final chargement = _chargerRuntime();
  _chargement = chargement;
  try {
    await chargement;
  } finally {
    _chargement = null;
  }
}

Future<void> _chargerRuntime() async {
  final document = _global.getProperty('document'.toJS) as JSObject;
  final base = (document.getProperty('baseURI'.toJS) as JSString).toDart;
  final dossier = Uri.parse(base).resolve('onnxruntime/').toString();

  if (!_global.has('ort') || _global.getProperty('ort'.toJS) == null) {
    final script =
        document.callMethod('createElement'.toJS, 'script'.toJS) as JSObject;
    final termine = Completer<void>();
    script.setProperty('src'.toJS, '${dossier}ort.wasm.min.js'.toJS);
    script.setProperty(
      'onload'.toJS,
      (() {
        if (!termine.isCompleted) termine.complete();
      }).toJS,
    );
    script.setProperty(
      'onerror'.toJS,
      ((JSAny? _) {
        if (!termine.isCompleted) {
          termine.completeError(
            StateError('Impossible de charger le moteur de reconnaissance.'),
          );
        }
      }).toJS,
    );
    final head = document.getProperty('head'.toJS) as JSObject;
    head.callMethod('appendChild'.toJS, script);
    try {
      await termine.future.timeout(const Duration(seconds: 30));
    } finally {
      script.callMethod('remove'.toJS);
    }
  }

  final ort = _global.getProperty('ort'.toJS);
  if (ort == null || !ort.isA<JSObject>()) {
    throw StateError('Le moteur de reconnaissance est indisponible.');
  }
  final runtime = ort as JSObject;
  if (runtime.getProperty('InferenceSession'.toJS) == null) {
    throw StateError('Le moteur de reconnaissance est indisponible.');
  }
  final env = runtime.getProperty('env'.toJS) as JSObject;
  final wasm = env.getProperty('wasm'.toJS) as JSObject;
  wasm.setProperty('numThreads'.toJS, 1.toJS);
  wasm.setProperty('wasmPaths'.toJS, dossier.toJS);
}
