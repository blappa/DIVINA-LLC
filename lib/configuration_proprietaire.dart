import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';

import 'app.dart';
import 'articles_stock.dart';
import 'etiquettes_pdf.dart';
import 'messages_erreur.dart';
import 'reimpression_etiquettes.dart';
import 'ventes_directes.dart';

class ConfigurationProprietairePage extends StatefulWidget {
  const ConfigurationProprietairePage({
    super.key,
    required this.onSynchroniser,
    required this.onCreerProfil,
    required this.onPrixActualises,
  });

  final Future<void> Function() onSynchroniser;
  final VoidCallback onCreerProfil;
  final VoidCallback onPrixActualises;

  @override
  State<ConfigurationProprietairePage> createState() =>
      _ConfigurationProprietairePageState();
}

class _ConfigurationProprietairePageState
    extends State<ConfigurationProprietairePage> {
  bool _synchronisation = false;
  bool _actualisationPrix = false;

  Future<void> _synchroniser() async {
    if (_synchronisation) return;
    setState(() => _synchronisation = true);
    try {
      await widget.onSynchroniser();
    } finally {
      if (mounted) setState(() => _synchronisation = false);
    }
  }

  Future<void> _actualiserPrix() async {
    if (_actualisationPrix) return;
    setState(() => _actualisationPrix = true);
    try {
      await actualiserPrixArticles(
        context,
        onMiseAJour: widget.onPrixActualises,
      );
    } finally {
      if (mounted) setState(() => _actualisationPrix = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Configuration'),
      backgroundColor: rougeC,
      foregroundColor: Colors.white,
    ),
    body: ListView(
      children: [
        ListTile(
          leading: const Icon(Icons.sync),
          title: const Text('Synchronisation des données'),
          onTap: _synchronisation ? null : _synchroniser,
        ),
        ListTile(
          leading: const Icon(Icons.person_add),
          title: const Text('Créer un profil / Utilisateurs'),
          onTap: widget.onCreerProfil,
        ),
        ListTile(
          leading: const Icon(Icons.verified_user_outlined),
          title: const Text('Validation des ventes'),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute<void>(builder: (_) => const VentesDirectesPage()),
          ),
        ),
        ListTile(
          leading: const Icon(Icons.currency_exchange),
          title: const Text('Taux USD et coefficient de vente'),
          onTap: _actualisationPrix ? null : _actualiserPrix,
        ),
        ListTile(
          leading: const Icon(Icons.straighten),
          title: const Text('Dimensions d’impression des étiquettes'),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (_) => const _DimensionsEtiquettesPage(),
            ),
          ),
        ),
      ],
    ),
  );
}

class _DimensionsEtiquettesPage extends StatefulWidget {
  const _DimensionsEtiquettesPage();

  @override
  State<_DimensionsEtiquettesPage> createState() =>
      _DimensionsEtiquettesPageState();
}

class _DimensionsEtiquettesPageState extends State<_DimensionsEtiquettesPage> {
  late Future<PdfPageFormat?> _format;

  @override
  void initState() {
    super.initState();
    _format = chargerFormatEtiquettes();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Dimensions des étiquettes'),
      backgroundColor: rougeC,
      foregroundColor: Colors.white,
    ),
    body: FutureBuilder<PdfPageFormat?>(
      future: _format,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Impossible de charger le format : ${texteErreur(snapshot.error!)}',
                ),
                TextButton(
                  onPressed: () => setState(() {
                    _format = chargerFormatEtiquettes();
                  }),
                  child: const Text('RÉESSAYER'),
                ),
              ],
            ),
          );
        }
        return SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: FormulaireFormatEtiquettes(
            formatEnregistre: snapshot.data,
            onEnregistrerFormat: enregistrerFormatEtiquettes,
          ),
        );
      },
    ),
  );
}
