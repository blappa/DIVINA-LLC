import 'package:flutter/material.dart';

String libellePayeurFacture(Object? payeur) =>
    payeur == 'DIVINA_LLC' ? 'Divina LLC' : 'Locataire';

class ChoixPayeurFacture extends StatelessWidget {
  const ChoixPayeurFacture({
    super.key,
    required this.valeur,
    required this.onChanged,
  });

  final String valeur;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      color: const Color(0xFFF7F4FB),
      border: Border.all(color: const Color(0xFFE2D9F1)),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Paiement par',
          style: TextStyle(
            fontWeight: FontWeight.w700,
            color: Color(0xFF513A81),
          ),
        ),
        const SizedBox(height: 5),
        Material(
          type: MaterialType.transparency,
          child: LayoutBuilder(
            builder: (context, constraints) => Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final payeur in ['LOCATAIRE', 'DIVINA_LLC'])
                  SizedBox(
                    width: constraints.maxWidth < 350
                        ? constraints.maxWidth
                        : (constraints.maxWidth - 6) / 2,
                    child: CheckboxListTile(
                      key: ValueKey('payeur:$payeur'),
                      value: valeur == payeur,
                      onChanged: onChanged == null
                          ? null
                          : (checked) {
                              if (checked == true) onChanged!(payeur);
                            },
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: Text(libellePayeurFacture(payeur)),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}
