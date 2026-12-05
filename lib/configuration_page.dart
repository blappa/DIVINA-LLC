import 'package:flutter/material.dart';
import 'app.dart';
import 'supabase_service.dart';
import 'messages_erreur.dart';

class ConfigurationPage extends StatefulWidget {
  const ConfigurationPage({super.key});

  @override
  State<ConfigurationPage> createState() => _ConfigurationPageState();
}

class _ConfigurationPageState extends State<ConfigurationPage> {
  bool _chargement = false;
  String? _erreur;

  // Validation des ventes - contrôleurs
  late TextEditingController _minValidationCtrl;
  late TextEditingController _maxValidationCtrl;

  // Taux USD - contrôleurs
  late TextEditingController _tauxUsdCtrl;
  late TextEditingController _coefficientVenteCtrl;

  // Dimensions Etiquettes - contrôleurs
  late TextEditingController _largeurCtrl;
  late TextEditingController _hauteurCtrl;

  @override
  void initState() {
    super.initState();
    _minValidationCtrl = TextEditingController();
    _maxValidationCtrl = TextEditingController();
    _tauxUsdCtrl = TextEditingController();
    _coefficientVenteCtrl = TextEditingController();
    _largeurCtrl = TextEditingController();
    _hauteurCtrl = TextEditingController();
    _chargerConfigurations();
  }

  Future<void> _chargerConfigurations() async {
    try {
      // Charger les configurations depuis la base de données
      // Pour l'instant, on laisse les champs vides
      // À adapter selon vos tables de configuration
    } catch (error) {
      if (mounted) {
        setState(() {
          _erreur = texteErreur(error);
        });
      }
    }
  }

  Future<void> _enregistrerConfigurations() async {
    setState(() {
      _chargement = true;
      _erreur = null;
    });

    try {
      // Valider les formulaires
      if (_minValidationCtrl.text.isEmpty ||
          _maxValidationCtrl.text.isEmpty ||
          _tauxUsdCtrl.text.isEmpty ||
          _coefficientVenteCtrl.text.isEmpty ||
          _largeurCtrl.text.isEmpty ||
          _hauteurCtrl.text.isEmpty) {
        throw StateError('Tous les champs doivent être remplis');
      }

      // Enregistrer les configurations
      // À adapter selon votre structure de base de données
      
      if (!mounted) return;

      // Afficher le popup de confirmation
      await showDialog(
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
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _erreur = texteErreur(error);
      });
    } finally {
      if (mounted) {
        setState(() {
          _chargement = false;
        });
      }
    }
  }

  @override
  void dispose() {
    _minValidationCtrl.dispose();
    _maxValidationCtrl.dispose();
    _tauxUsdCtrl.dispose();
    _coefficientVenteCtrl.dispose();
    _largeurCtrl.dispose();
    _hauteurCtrl.dispose();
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
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_erreur != null)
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
                if (_erreur != null) const SizedBox(height: 20),
                // Bloc 1: Validation des ventes
                _sectionFormulaire(
                  titre: 'Validation des ventes',
                  icone: Icons.verified_user_outlined,
                  enfants: [
                    TextFormField(
                      controller: _minValidationCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Montant minimum validation',
                        hintText: 'Ex: 10000',
                        border: OutlineInputBorder(),
                      ),
                      keyboardType: TextInputType.number,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _maxValidationCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Montant maximum validation',
                        hintText: 'Ex: 500000',
                        border: OutlineInputBorder(),
                      ),
                      keyboardType: TextInputType.number,
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                // Bloc 2: Taux USD et coefficient
                _sectionFormulaire(
                  titre: 'Taux USD et coefficient de vente',
                  icone: Icons.currency_exchange,
                  enfants: [
                    TextFormField(
                      controller: _tauxUsdCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Taux USD',
                        hintText: 'Ex: 655.5',
                        border: OutlineInputBorder(),
                      ),
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _coefficientVenteCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Coefficient de vente',
                        hintText: 'Ex: 1.2',
                        border: OutlineInputBorder(),
                      ),
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                // Bloc 3: Dimensions Etiquettes
                _sectionFormulaire(
                  titre: 'Dimensions Etiquettes',
                  icone: Icons.straighten,
                  enfants: [
                    TextFormField(
                      controller: _largeurCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Largeur (mm)',
                        hintText: 'Ex: 100',
                        border: OutlineInputBorder(),
                      ),
                      keyboardType: TextInputType.number,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _hauteurCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Hauteur (mm)',
                        hintText: 'Ex: 50',
                        border: OutlineInputBorder(),
                      ),
                      keyboardType: TextInputType.number,
                    ),
                  ],
                ),
                const SizedBox(height: 32),
                // Bouton Enregistrer
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _chargement ? null : _enregistrerConfigurations,
                    icon: _chargement
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              valueColor:
                                  AlwaysStoppedAnimation<Color>(Colors.white),
                            ),
                          )
                        : const Icon(Icons.save),
                    label: const Text('ENREGISTRER LES CONFIGURATIONS'),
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
                Text(
                  titre,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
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

