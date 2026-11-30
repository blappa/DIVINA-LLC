import 'package:flutter/material.dart';
import 'package:divina_shopping/app.dart' as app;

export 'package:divina_shopping/app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await app.initializeDivina();
  runApp(const app.DivinaApp());
}
