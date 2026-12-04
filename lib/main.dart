import 'package:flutter/material.dart';
import 'app.dart' as shared_app;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await shared_app.initializeDivina();
  runApp(const shared_app.DivinaApp());
}
