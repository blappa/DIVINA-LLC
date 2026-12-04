import 'package:flutter/material.dart';

class CadreListeVide extends StatelessWidget {
  const CadreListeVide(this.message, {super.key});

  final String message;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: Colors.grey.shade300),
    ),
    child: Text(message, textAlign: TextAlign.center),
  );
}
