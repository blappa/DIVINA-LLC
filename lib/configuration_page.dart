import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';

import 'app.dart';
import 'etiquettes_pdf.dart';
import 'messages_erreur.dart';
import 'montants.dart';
import 'reimpression_etiquettes.dart';
import 'supabase_service.dart';
import 'ventes_directes.dart';

class ConfigurationPage extends StatefulWidget {
  const ConfigurationPage({super.key});

  @override
  State<ConfigurationPage> createState() => _ConfigurationPageState();
}

class _ConfigurationPageState extends State<ConfigurationPage> {
  bool _chargement = true;
  bool _enregistrement = false;
  String? _erreur;
  PdfPageFormat? _formatEtiquette;
  final _formatKey = GlobalKey<FormulaireFormatEtiquettesState>();
  final _validationKey = GlobalKey<FormulaireValidationVentesState>();

  final _tauxUsdCtrl = TextEditingController();
  final _coefficientVenteCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _chargerConfigurations();
  }

  Future<void> _chargerConfigurations() async {
    String? erreur;
    try {
      final taux = await Supa.getTauxChangeUsd();
      if (mounted && taux != null) _tauxUsdCtrl.text = taux;
    } catch (error) {
      erreur = texteErreur(error);
    }
    try {
      final coeff = await Supa.getCoefficientVente();
      if (mounted && coeff != null) _coefficientVenteCtrl.text = coeff;
    } catch (error) {
      erreur ??= texteErreur(error);
    }
    try {
      final format = await chargerFormatEtiquettes();
      if (mounted) _formatEtiquette = format;
    } catch (error) {
      erreur ??= texteErreur(error);
    }
    if (!mounted) return;
    setState(() {
      _erreur = erreur;
      _chargement = false;
    });
  }

  Future<void> _enregistrerConfigurations() async {
    setState(() {
      _enregistrement = true;
      _erreur = null;
    });
    try {
      final tauxSaisi = _tauxUsdCtrl.text.trim();
      final coefficientSaisi = _coefficientVenteCtrl.text.trim();
      final taux = tauxSaisi.isEmpty
          ? null
          : normaliserDecimal(tauxSaisi, positif: true);
      if (tauxSaisi.isNotEmpty && taux == null) {
        throw StateError('Taux USD invalide.');
      }
      final coefficient = coefficientSaisi.isEmpty
          ? null
          : normaliserDecimal(coefficientSaisi, positif: true);
      if (coefficientSaisi.isNotEmpty && coefficient == null) {
        throw StateError('Coefficient de vente invalide.');
      }
      if (coefficient != null && taux == null) {
        throw StateError('Renseignez le taux USD avec le coefficient.');
      }
      
      // Valider le format des étiquettes
      var formatValide = false;
      PdfPageFormat? format;
      formatValide =
          _formatKey.currentState?.lireFormat((valeur) => format = valeur) ??
          false;
      if (!formatValide) {
        throw StateError('Dimensions des étiquettes invalides.');
      }
      await _validationKey.currentState?.enregistrer();
      
      if (taux != null) {
        if (coefficient != null) {
          await Supa.actualiserPrixArticles(taux, coefficient);
          await Supa.definirCoefficientVente(coefficient);
          Donnees.produits = await Supa.getArticles();
        } else {
          await Supa.definirTauxChangeUsd(taux);
        }
      } else if (coefficient != null) {
        await Supa.definirCoefficientVente(coefficient);
      }
      
      // Enregistrer le format des étiquettes
      final ancien = _formatEtiquette;
      if (format?.width != ancien?.width || format?.height != ancien?.height) {
        await enregistrerFormatEtiquettes(format);
        _formatEtiquette = format;
      }
      
      if (!mounted) return;
      setState(() => _enregistrement = false);
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Succès'),
          content: const Text('Configurations enregistrées avec succès'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      // Recharger les configurations depuis Supabase pour sync
      if (mounted) await _chargerConfigurations();
    } catch (error) {
      if (!mounted) return;
      setState(() => _erreur = texteErreur(error));
    } finally {
      if (mounted) setState(() => _enregistrement = false);
    }
  }

  @override
  void dispose() {
    _tauxUsdCtrl.dispose();
    _coefficientVenteCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Paramètres - Configurations'),
        backgroundColor: rougeC,
        foregroundColor: Colors.white,
      ),
      body: _chargement
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 600),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_erreur != null) ...[
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.red.shade100,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: Colors.red),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.error, color: Colors.red),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _erreur!,
                                  style: const TextStyle(color: Colors.red),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 20),
                      ],
                      _sectionFormulaire(
                        titre: 'Validation des ventes',
                        icone: Icons.verified_user_outlined,
                        enfants: [
                          FormulaireValidationVentes(key: _validationKey),
                        ],
                      ),
                      const SizedBox(height: 24),
                      _sectionFormulaire(
                        titre: 'Actualiser les prix',
                        icone: Icons.currency_exchange,
                        enfants: [
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Colors.grey.shade100,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: Colors.grey.shade300),
                            ),
                            child: const Text(
                              'Pour les fournisseurs étrangers, l\'achat en FCFA est recalculé depuis le prix USD. Pour les autres, le prix FCFA est conservé. La vente est recalculée avec le coefficient. Les articles étrangers sans prix USD sont ignorés.',
                              style: TextStyle(
                                fontSize: 13,
                                color: Colors.black87,
                                height: 1.5,
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),
                          const Text(
                            'Coefficient de vente',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextFormField(
                            controller: _coefficientVenteCtrl,
                            decoration: const InputDecoration(
                              hintText: 'Ex: 3',
                              border: OutlineInputBorder(),
                            ),
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                          ),
                          const SizedBox(height: 16),
                          const Text(
                            'Taux : 1 USD en FCFA',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextFormField(
                            controller: _tauxUsdCtrl,
                            decoration: const InputDecoration(
                              hintText: 'Ex: 655.5',
                              border: OutlineInputBorder(),
                            ),
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 24),
                      _sectionFormulaire(
                        titre: 'Dimensions des étiquettes',
                        icone: Icons.straighten,
                        enfants: [
                          FormulaireFormatEtiquettes(
                            key: _formatKey,
                            avecBoutonEnregistrer: false,
                            formatEnregistre: _formatEtiquette,
                            onEnregistrerFormat: (_) async {},
                          ),
                        ],
                      ),
                      const SizedBox(height: 24),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          onPressed: _enregistrement
                              ? null
                              : _enregistrerConfigurations,
                          icon: _enregistrement
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.save),
                          label: const Text('ENREGISTRER'),
                        ),
                      ),
                      const SizedBox(height: 20),
                    ],
                  ),
                ),
              ),
            ),
    );
  }

  Widget _sectionFormulaire({
    required String titre,
    required IconData icone,
    required List<Widget> enfants,
  }) {
    return Card(
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icone, size: 24, color: rougeC),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    titre,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            ...enfants,
          ],
        ),
      ),
    );
  }
}
