import 'package:flutter/material.dart';

import 'montants.dart';
import 'selection_fournisseur.dart';

class ImportFournisseurDialog extends StatefulWidget {
  const ImportFournisseurDialog({
    super.key,
    required this.fournisseurs,
    required this.nombreArticles,
    required this.nombreImages,
    this.tauxInitial,
  });

  final List<Map<String, dynamic>> fournisseurs;
  final int nombreArticles;
  final int nombreImages;
  final String? tauxInitial;

  @override
  State<ImportFournisseurDialog> createState() =>
      _ImportFournisseurDialogState();
}

class _ImportFournisseurDialogState extends State<ImportFournisseurDialog> {
  String? fournisseurId;
  final _form = GlobalKey<FormState>();
  late final _taux = TextEditingController(text: widget.tauxInitial ?? '');

  @override
  void initState() {
    super.initState();
    fournisseurId = fournisseurParDefaut(
      widget.fournisseurs,
    )?['id']?.toString();
  }

  @override
  void dispose() {
    _taux.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Fournisseur de la fiche'),
      content: SingleChildScrollView(
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Le fournisseur choisi sera associé aux ${widget.nombreArticles} article(s) de la fiche.',
              ),
              Text(
                '${widget.nombreImages} image(s) détectée(s) sur ${widget.nombreArticles} article(s).',
                style: widget.nombreImages < widget.nombreArticles
                    ? TextStyle(color: Theme.of(context).colorScheme.error)
                    : null,
              ),
              DropdownButtonFormField<String>(
                initialValue: fournisseurId,
                decoration: const InputDecoration(labelText: 'Fournisseur'),
                items: widget.fournisseurs
                    .map(
                      (fournisseur) => DropdownMenuItem<String>(
                        value: fournisseur['id'].toString(),
                        child: Text(fournisseur['nom'].toString()),
                      ),
                    )
                    .toList(),
                onChanged: (value) => setState(() => fournisseurId = value),
              ),
              if (fournisseurId != null)
                Text(switch (widget.fournisseurs.firstWhere(
                  (f) => f['id'].toString() == fournisseurId,
                )['localisation']) {
                  'ETRANGER' => 'Prix de la fiche en USD.',
                  'CAMEROUN' => 'Prix de la fiche en FCFA.',
                  _ => 'Localisation inconnue : prix de la fiche en FCFA.',
                }),
              TextFormField(
                controller: _taux,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Taux global : 1 USD en FCFA',
                  helperText:
                      'Actualisez le taux global depuis les bons fournisseurs.',
                ),
                readOnly: true,
                validator: (value) {
                  final montant = normaliserDecimal(value ?? '', positif: true);
                  return montant == null || double.parse(montant) > 1000000000
                      ? 'Entrez un taux positif (6 décimales maximum).'
                      : null;
                },
              ),
              const Text(
                'La devise dépend du fournisseur ; vente = achat × 3.',
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('ANNULER'),
        ),
        FilledButton(
          onPressed: fournisseurId == null
              ? null
              : () {
                  if (!_form.currentState!.validate()) return;
                  Navigator.pop(context, (
                    fournisseurId: fournisseurId!,
                    taux: normaliserDecimal(_taux.text, positif: true)!,
                  ));
                },
          child: const Text('IMPORTER'),
        ),
      ],
    );
  }
}
