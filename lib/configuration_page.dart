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

  @override
  void initState() {
    super.initState();
  }

  Future<void> _enregistrerConfigurations() async {
    setState(() {
      _chargement = true;
      _erreur = null;
    });

    try {
      // Les configurations individuelles sont enregistrées directement
      // via leurs pages respectives (ValidationDesVentes, etc.)
      // Ici on peut ajouter une logique de synchronisation si nécessaire
      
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
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Paramètres - Configurations'),
        backgroundColor: rougeC,
        foregroundColor: Colors.white,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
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
            const SizedBox(height: 20),
            // Bloc 1: Validation des ventes
            _blocConfiguration(
              titre: 'Validation des ventes',
              icone: Icons.verified_user_outlined,
              description: 'Configurez les paramètres de validation des ventes',
              onTap: () => _ouvrirSousConfiguration('Validation des ventes'),
            ),
            const SizedBox(height: 16),
            // Bloc 2: Taux USD et coefficient
            _blocConfiguration(
              titre: 'Taux USD et coefficient de vente',
              icone: Icons.currency_exchange,
              description: 'Configurez les taux de change et coefficients',
              onTap: () =>
                  _ouvrirSousConfiguration('Taux USD et coefficient de vente'),
            ),
            const SizedBox(height: 16),
            // Bloc 3: Dimensions Etiquettes
            _blocConfiguration(
              titre: 'Dimensions Etiquettes',
              icone: Icons.straighten,
              description: 'Configurez les dimensions des étiquettes d\'impression',
              onTap: () => _ouvrirSousConfiguration('Dimensions Etiquettes'),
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
          ],
        ),
      ),
    );
  }

  Widget _blocConfiguration({
    required String titre,
    required IconData icone,
    required String description,
    required VoidCallback onTap,
  }) {
    return Card(
      elevation: 2,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Icon(icone, size: 32, color: rougeC),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      titre,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      description,
                      style: TextStyle(
                        fontSize: 14,
                        color: Colors.grey.shade600,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.arrow_forward,
                color: Colors.grey.shade400,
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _ouvrirSousConfiguration(String type) {
    // Passer à la configuration spécifique via le menu admin
    // Cette fonction sera appelée depuis proprietaire.dart
    Navigator.pop(context);
    Navigator.of(context).pushNamed('/admin', arguments: type);
  }
}
