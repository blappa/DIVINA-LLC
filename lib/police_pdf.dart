import 'package:flutter/services.dart';
import 'package:pdf/widgets.dart' as pw;

Future<pw.Font> chargerPolicePdf() async =>
    pw.Font.ttf(await rootBundle.load('assets/fonts/Roboto-Regular.ttf'));
