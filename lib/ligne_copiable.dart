import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class LigneCopiable extends StatelessWidget {
  const LigneCopiable({
    super.key,
    required this.valeur,
    required this.libelle,
    required this.enfant,
  });

  final String? valeur;
  final String libelle;
  final Widget enfant;

  @override
  Widget build(BuildContext context) {
    final texte = valeur;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (texte != null && texte.isNotEmpty)
          IconButton(
            tooltip: 'Copier $libelle',
            constraints: const BoxConstraints.tightFor(width: 30, height: 30),
            padding: EdgeInsets.zero,
            icon: const Icon(Icons.copy, size: 16),
            onPressed: () async {
              final messager = ScaffoldMessenger.of(context);
              try {
                await Clipboard.setData(ClipboardData(text: texte));
                if (!context.mounted) return;
                messager.showSnackBar(
                  const SnackBar(content: Text('Copie effectuée')),
                );
              } catch (erreur, pile) {
                debugPrint('Copie impossible : $erreur\n$pile');
                if (!context.mounted) return;
                messager.showSnackBar(
                  const SnackBar(content: Text('Impossible de copier.')),
                );
              }
            },
          ),
        Flexible(child: enfant),
      ],
    );
  }
}
