import 'dart:async';

import 'droits_modules.dart';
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
  const ConfigurationPage({
    super.key,
    required this.administrateur,
    this.groupeId,
  });

  final bool administrateur;
  final String? groupeId;

  @override
  State<ConfigurationPage> createState() => _ConfigurationPageState();
}

class _ConfigurationPageState extends State<ConfigurationPage> {
  bool _chargement = true;
  bool _enregistrement = false;
  bool _sauvegardeEnAttente = false;
  bool _configurationEnregistree = false;
  bool _chargementFormat = false;
  bool _formatCharge = false;
  String? _erreur;
  String? _groupeId;
  List<Map<String, dynamic>> _groupes = [];
  List<Map<String, dynamic>> _gestionnairesImmobilier = [];
  String? _gestionnaireImmobilierEnCours;
  bool _moduleCommerceActif = false;
  bool _moduleImmobilierActif = false;
  bool _proprietaireActif = false;
  bool _affiliationActive = false;
  PdfPageFormat? _formatEtiquette;
  var _formatKey = GlobalKey<FormulaireFormatEtiquettesState>();
  final _validationKey = GlobalKey<FormulaireValidationVentesState>();
  Timer? _sauvegardeTimer;

  final _tauxUsdCtrl = TextEditingController();
  final _coefficientVenteCtrl = TextEditingController();
  final _tauxAffiliationCtrl = TextEditingController(text: '0');

  @override
  void initState() {
    super.initState();
    _groupeId = widget.groupeId;
    _chargerConfigurations();
  }

  bool get _formatRequis =>
      widget.administrateur ? _groupeId != null : _moduleCommerceActif;

  Future<void> _chargerConfigurations() async {
    String? erreur;
    if (!widget.administrateur) {
      try {
        final employe = await Supa.getEmployeConnecte();
        if (employe?.role == 'PROPRIETAIRE') {
          _proprietaireActif = true;
          final droits = await Supa.droitsModules();
          final profil = droits
              .where(
                (row) =>
                    row['id']?.toString() == employe?.id &&
                    row['role']?.toString().toUpperCase() == 'PROPRIETAIRE',
              )
              .firstOrNull;
          _moduleCommerceActif = profil?['commerce'] == true;
          _moduleImmobilierActif = profil?['immobilier'] == true;
          final configuration = await Supa.getConfigurationAffiliation();
          _affiliationActive = configuration['actif'] == true;
          _tauxAffiliationCtrl.text = configuration['taux']?.toString() ?? '0';
          if (_moduleImmobilierActif) {
            _gestionnairesImmobilier =
                await Supa.getImmobilierGestionnairesAccessibles();
          }
        }
      } catch (error) {
        erreur ??=
            'Impossible de charger les accès Immobilier : ${texteErreur(error)}';
      }
    }
    if (widget.administrateur) {
      if (widget.groupeId == null) {
        try {
          _groupes = await Supa.getGroupes();
          if (_groupeId != null &&
              !_groupes.any((groupe) => groupe['id'].toString() == _groupeId)) {
            _groupeId = null;
            _formatEtiquette = null;
            _formatCharge = false;
            erreur = 'Le groupe sélectionné n’est plus disponible.';
          }
        } catch (error) {
          erreur = 'Impossible de charger les groupes : ${texteErreur(error)}';
        }
      }
      try {
        final taux = await Supa.getTauxChangeUsd();
        if (mounted && taux != null) _tauxUsdCtrl.text = taux;
      } catch (error) {
        erreur ??= texteErreur(error);
      }
      try {
        final coeff = await Supa.getCoefficientVente();
        if (mounted && coeff != null) _coefficientVenteCtrl.text = coeff;
      } catch (error) {
        erreur ??= texteErreur(error);
      }
    }
    if (_formatRequis) {
      try {
        final format = await chargerFormatEtiquettes(groupeId: _groupeId);
        if (mounted) {
          _formatEtiquette = format;
          _formatCharge = true;
        }
      } catch (error) {
        _formatCharge = false;
        erreur ??= texteErreur(error);
      }
    }
    if (!mounted) return;
    setState(() {
      _erreur = erreur;
      _chargement = false;
      _configurationEnregistree = erreur == null;
    });
  }

  void _programmerEnregistrement() {
    if (!mounted || _chargement || _chargementFormat || _enregistrement) {
      return;
    }
    _sauvegardeTimer?.cancel();
    setState(() {
      _sauvegardeEnAttente = true;
      _configurationEnregistree = false;
      _erreur = null;
    });
    _sauvegardeTimer = Timer(const Duration(milliseconds: 850), () {
      _sauvegardeTimer = null;
      unawaited(_enregistrerConfigurations());
    });
  }

  Future<void> _changerAccesGestionnaireImmobilier(
    Map<String, dynamic> gestionnaire,
    bool actif,
  ) async {
    final id = gestionnaire['gestionnaire_id']?.toString();
    if (id == null || _gestionnaireImmobilierEnCours != null) return;
    setState(() {
      _gestionnaireImmobilierEnCours = id;
      _erreur = null;
    });
    try {
      await Supa.definirAccesImmobilierGestionnaire(
        gestionnaireId: id,
        actif: actif,
      );
      if (!mounted) return;
      setState(() {
        _gestionnairesImmobilier = [
          for (final row in _gestionnairesImmobilier)
            if (row['gestionnaire_id']?.toString() == id)
              {...row, 'actif': actif}
            else
              row,
        ];
      });
    } catch (error) {
      if (mounted) {
        setState(
          () => _erreur =
              'Impossible de modifier cet accès : ${texteErreur(error)}',
        );
      }
    } finally {
      if (mounted) setState(() => _gestionnaireImmobilierEnCours = null);
    }
  }

  Future<void> _choisirGroupe(String? groupeId) async {
    if (groupeId == null || groupeId == _groupeId) return;
    if (_sauvegardeEnAttente || _sauvegardeTimer != null) {
      await _enregistrerConfigurations();
      if (!mounted || _erreur != null) return;
    }
    setState(() {
      _chargementFormat = true;
      _erreur = null;
    });
    try {
      final format = await chargerFormatEtiquettes(groupeId: groupeId);
      if (!mounted) return;
      setState(() {
        _groupeId = groupeId;
        _formatEtiquette = format;
        _formatCharge = true;
        _formatKey = GlobalKey<FormulaireFormatEtiquettesState>();
      });
    } catch (error) {
      if (mounted) {
        setState(
          () => _erreur =
              'Impossible de charger le format : ${texteErreur(error)}',
        );
      }
    } finally {
      if (mounted) setState(() => _chargementFormat = false);
    }
  }

  Future<void> _enregistrerConfigurations() async {
    if (_chargement ||
        _enregistrement ||
        _chargementFormat ||
        (_formatRequis && !_formatCharge)) {
      return;
    }
    _sauvegardeTimer?.cancel();
    _sauvegardeTimer = null;
    setState(() {
      _enregistrement = true;
      _sauvegardeEnAttente = false;
      _erreur = null;
    });
    try {
      final tauxSaisi = widget.administrateur ? _tauxUsdCtrl.text.trim() : '';
      final coefficientSaisi = widget.administrateur
          ? _coefficientVenteCtrl.text.trim()
          : '';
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
      PdfPageFormat? format;
      if (_formatRequis) {
        final formatValide =
            _formatKey.currentState?.lireFormat((valeur) => format = valeur) ??
            false;
        if (!formatValide) {
          throw StateError('Dimensions des étiquettes invalides.');
        }
      }
      await _validationKey.currentState?.enregistrer();

      if (_proprietaireActif) {
        final tauxAffiliation = double.tryParse(
          _tauxAffiliationCtrl.text.trim().replaceAll(',', '.'),
        );
        if (tauxAffiliation == null ||
            tauxAffiliation < 0 ||
            tauxAffiliation > 100) {
          throw StateError('Le taux de commission doit être entre 0 et 100 %.');
        }
        await Supa.definirConfigurationAffiliation(
          actif: _affiliationActive,
          taux: tauxAffiliation,
        );
      }

      if (taux != null) await Supa.definirTauxChangeUsd(taux);
      if (coefficient != null) await Supa.definirCoefficientVente(coefficient);

      // Enregistrer le format des étiquettes
      final ancien = _formatEtiquette;
      if (_formatRequis &&
          (format?.width != ancien?.width ||
              format?.height != ancien?.height)) {
        await enregistrerFormatEtiquettes(format, groupeId: _groupeId);
        _formatEtiquette = format;
      }

      if (!mounted) return;
      setState(() => _configurationEnregistree = true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _erreur = texteErreur(error);
        _configurationEnregistree = false;
      });
    } finally {
      if (mounted) setState(() => _enregistrement = false);
    }
  }

  Future<void> _actualiserPrixEtEnregistrerCoefficient(
    String taux,
    String coefficient,
  ) async {
    await Supa.actualiserPrixArticles(taux, coefficient);
    Donnees.produits = await Supa.getArticles();
  }

  Future<void> _actualiserPrix() async {
    if (!widget.administrateur) return;
    final taux = normaliserDecimal(_tauxUsdCtrl.text, positif: true);
    final coefficient = normaliserDecimal(
      _coefficientVenteCtrl.text,
      positif: true,
    );
    if (taux == null || coefficient == null) {
      setState(() {
        _erreur =
            'Renseignez un taux USD et un coefficient valides pour actualiser les prix.';
      });
      return;
    }

    setState(() {
      _enregistrement = true;
      _erreur = null;
    });
    try {
      await _actualiserPrixEtEnregistrerCoefficient(taux, coefficient);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Prix des articles actualisés.')),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _erreur = texteErreur(error));
    } finally {
      if (mounted) setState(() => _enregistrement = false);
    }
  }

  String _apercuPrix() {
    final taux = normaliserDecimal(_tauxUsdCtrl.text, positif: true);
    final coefficient = normaliserDecimal(
      _coefficientVenteCtrl.text,
      positif: true,
    );
    if (taux == null || coefficient == null) {
      return 'Aperçu : 10 USD × — × — FCFA = — FCFA';
    }
    final montant = (10 * double.parse(coefficient) * double.parse(taux))
        .round();
    final montantFormate = montant.toString().replaceAllMapped(
      RegExp(r'\B(?=(\d{3})+(?!\d))'),
      (_) => ' ',
    );
    return 'Aperçu : 10 USD × $coefficient × $taux FCFA = $montantFormate FCFA';
  }

  Widget _indicateurEnregistrement() {
    final enregistre = _configurationEnregistree && !_sauvegardeEnAttente;
    final couleur = enregistre
        ? const Color(0xFF15803D)
        : const Color(0xFF475569);
    final libelle = _enregistrement
        ? 'Enregistrement des modifications…'
        : _sauvegardeEnAttente
        ? 'Modifications en attente…'
        : enregistre
        ? 'Enregistrement automatique activé · Tout est à jour'
        : 'Enregistrement automatique activé';
    return Row(
      children: [
        Icon(
          _enregistrement || _sauvegardeEnAttente
              ? Icons.sync
              : enregistre
              ? Icons.check_circle_outline
              : Icons.cloud_outlined,
          size: 18,
          color: couleur,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(libelle, style: TextStyle(color: couleur, fontSize: 12)),
        ),
      ],
    );
  }

  @override
  void dispose() {
    _sauvegardeTimer?.cancel();
    _tauxUsdCtrl.dispose();
    _coefficientVenteCtrl.dispose();
    _tauxAffiliationCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      resizeToAvoidBottomInset: true,
      appBar: AppBar(
        title: const Text(
          'Paramètres · Configurations',
          overflow: TextOverflow.ellipsis,
        ),
        backgroundColor: Colors.white,
        foregroundColor: const Color(0xFF1F2937),
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, color: Color(0xFFE5E7EB)),
        ),
        actions: const [],
      ),
      backgroundColor: const Color(0xFFF5F6F8),
      body: _chargement
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 920),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (widget.administrateur) ...[
                        _sectionFormulaire(
                          titre: 'Droits d’accès',
                          icone: Icons.admin_panel_settings_outlined,
                          enfants: const [DroitsModules()],
                        ),
                        const SizedBox(height: 16),
                      ],
                      _indicateurEnregistrement(),
                      const SizedBox(height: 12),
                      if (_erreur != null) ...[
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.red.shade50,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: Colors.red.shade200),
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.error_outline,
                                color: Colors.red,
                              ),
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
                        const SizedBox(height: 16),
                      ],
                      // Réglages propres à un groupe : absents pour l'administrateur.
                      if (!widget.administrateur) ...[
                        if (_proprietaireActif && _moduleCommerceActif) ...[
                          _sectionFormulaire(
                            titre: 'Commissions d’affiliation',
                            icone: Icons.campaign_outlined,
                            enfants: [
                              SwitchListTile.adaptive(
                                contentPadding: EdgeInsets.zero,
                                value: _affiliationActive,
                                title: const Text('Activer les liens affiliés'),
                                subtitle: const Text(
                                  'Les affiliés pourront partager les publicités et consulter leurs commissions.',
                                ),
                                onChanged: _enregistrement
                                    ? null
                                    : (value) {
                                        setState(
                                          () => _affiliationActive = value,
                                        );
                                        _programmerEnregistrement();
                                      },
                              ),
                              const SizedBox(height: 8),
                              TextField(
                                controller: _tauxAffiliationCtrl,
                                enabled: _affiliationActive && !_enregistrement,
                                onChanged: (_) => _programmerEnregistrement(),
                                scrollPadding: const EdgeInsets.only(
                                  top: 24,
                                  bottom: 180,
                                ),
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                      decimal: true,
                                    ),
                                decoration: const InputDecoration(
                                  labelText: 'Pourcentage de commission',
                                  suffixText: '%',
                                  helperText:
                                      'Calculé sur le montant payé, livraison comprise.',
                                  border: OutlineInputBorder(),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                        ],
                        if (_moduleCommerceActif) ...[
                          _sectionFormulaire(
                            titre: 'Validation des ventes & Permissions',
                            icone: Icons.verified_user_outlined,
                            enfants: [
                              FormulaireValidationVentes(
                                key: _validationKey,
                                onModification: _programmerEnregistrement,
                                indisponible: _enregistrement,
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                        ],
                        if (_proprietaireActif && _moduleImmobilierActif) ...[
                          _sectionFormulaire(
                            titre: 'Accès Immobilier pour les gestionnaires',
                            icone: Icons.apartment_outlined,
                            enfants: [
                              const Text(
                                'Cochez les gestionnaires autorisés à ouvrir le menu Immobilier. Ils gardent les droits et restrictions propres à leur profil.',
                                style: TextStyle(
                                  color: Color(0xFF5B6472),
                                  fontSize: 12,
                                  height: 1.4,
                                ),
                              ),
                              const SizedBox(height: 8),
                              if (_gestionnairesImmobilier.isEmpty)
                                const Padding(
                                  padding: EdgeInsets.symmetric(vertical: 10),
                                  child: Text(
                                    'Aucun gestionnaire actif dans votre groupe.',
                                    style: TextStyle(color: Colors.black54),
                                  ),
                                )
                              else
                                for (final gestionnaire
                                    in _gestionnairesImmobilier)
                                  SwitchListTile.adaptive(
                                    contentPadding: EdgeInsets.zero,
                                    value: gestionnaire['actif'] == true,
                                    onChanged:
                                        _gestionnaireImmobilierEnCours != null
                                        ? null
                                        : (actif) =>
                                              _changerAccesGestionnaireImmobilier(
                                                gestionnaire,
                                                actif,
                                              ),
                                    secondary:
                                        _gestionnaireImmobilierEnCours ==
                                            gestionnaire['gestionnaire_id']
                                                ?.toString()
                                        ? const SizedBox(
                                            width: 20,
                                            height: 20,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                          )
                                        : const Icon(Icons.manage_accounts),
                                    title: Text(
                                      '${gestionnaire['prenom'] ?? ''} ${gestionnaire['nom'] ?? ''}'
                                          .trim(),
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    subtitle: Text(
                                      gestionnaire['email']?.toString() ?? '',
                                    ),
                                  ),
                            ],
                          ),
                          const SizedBox(height: 16),
                        ],
                      ],
                      if (widget.administrateur)
                        _sectionFormulaire(
                          titre: 'Actualiser les prix',
                          icone: Icons.currency_exchange,
                          enfants: [
                            Text(
                              'Pour les fournisseurs étrangers, l’achat en FCFA est recalculé depuis le prix USD. Pour les autres, le prix FCFA est conservé. Les articles étrangers sans prix USD sont ignorés.',
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.blueGrey.shade700,
                                height: 1.4,
                              ),
                            ),
                            if (widget.administrateur)
                              const SizedBox(height: 16),
                            LayoutBuilder(
                              builder: (context, contraintes) {
                                final coefficient = _champDecimal(
                                  label: 'Coefficient de vente',
                                  hint: 'Ex: 2',
                                  controller: _coefficientVenteCtrl,
                                );
                                final taux = _champDecimal(
                                  label: 'Taux : 1 USD en FCFA',
                                  hint: 'Ex: 600',
                                  controller: _tauxUsdCtrl,
                                  suffix: 'FCFA',
                                );
                                if (contraintes.maxWidth < 560) {
                                  return Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      coefficient,
                                      const SizedBox(height: 12),
                                      taux,
                                    ],
                                  );
                                }
                                return Row(
                                  children: [
                                    Expanded(child: coefficient),
                                    const SizedBox(width: 16),
                                    Expanded(child: taux),
                                  ],
                                );
                              },
                            ),
                            const SizedBox(height: 12),
                            LayoutBuilder(
                              builder: (context, contraintes) {
                                final bouton = OutlinedButton.icon(
                                  onPressed: _enregistrement
                                      ? null
                                      : _actualiserPrix,
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: const Color(0xFF475569),
                                    visualDensity: VisualDensity.compact,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 10,
                                    ),
                                  ),
                                  icon: const Icon(Icons.sync, size: 16),
                                  label: const Text('ACTUALISER LES PRIX'),
                                );
                                final apercu = Row(
                                  children: [
                                    const Icon(
                                      Icons.lightbulb_outline,
                                      size: 18,
                                      color: Color(0xFF2563EB),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        _apercuPrix(),
                                        style: const TextStyle(
                                          color: Color(0xFF1E3A5F),
                                          fontSize: 13,
                                        ),
                                      ),
                                    ),
                                  ],
                                );
                                return Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFEFF6FF),
                                    borderRadius: BorderRadius.circular(9),
                                    border: Border.all(
                                      color: const Color(0xFFDBEAFE),
                                    ),
                                  ),
                                  child: contraintes.maxWidth < 560
                                      ? Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children: [
                                            apercu,
                                            const SizedBox(height: 8),
                                            Align(
                                              alignment: Alignment.centerRight,
                                              child: bouton,
                                            ),
                                          ],
                                        )
                                      : Row(
                                          children: [
                                            Expanded(child: apercu),
                                            const SizedBox(width: 12),
                                            bouton,
                                          ],
                                        ),
                                );
                              },
                            ),
                          ],
                        ),
                      if (widget.administrateur || _moduleCommerceActif) ...[
                        const SizedBox(height: 16),
                        _sectionFormulaire(
                          titre: 'Dimensions des étiquettes',
                          icone: Icons.straighten,
                          enfants: [
                            if (widget.administrateur &&
                                widget.groupeId == null) ...[
                              DropdownButton<String>(
                                key: const Key('configuration-groupe'),
                                value: _groupeId,
                                isExpanded: true,
                                hint: const Text('Sélectionnez un groupe'),
                                items: [
                                  for (final groupe in _groupes)
                                    DropdownMenuItem(
                                      value: groupe['id'].toString(),
                                      child: Text(groupe['label'].toString()),
                                    ),
                                ],
                                onChanged: _enregistrement || _chargementFormat
                                    ? null
                                    : _choisirGroupe,
                              ),
                              const SizedBox(height: 12),
                            ],
                            if (_chargementFormat)
                              const LinearProgressIndicator(),
                            if (!_formatRequis)
                              const Text(
                                'Sélectionnez un groupe pour configurer ses étiquettes.',
                              )
                            else if (!_formatCharge) ...[
                              const Text(
                                'Le format des étiquettes est indisponible.',
                              ),
                              TextButton(
                                onPressed: () {
                                  setState(() => _chargement = true);
                                  _chargerConfigurations();
                                },
                                child: const Text('RÉESSAYER'),
                              ),
                            ] else
                              LayoutBuilder(
                                builder: (context, contraintes) {
                                  const description = Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Format d’étiquette par défaut',
                                        style: TextStyle(
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                      SizedBox(height: 4),
                                      Text(
                                        'Appliqué aux étiquettes du groupe concerné.',
                                        style: TextStyle(
                                          color: Colors.black54,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ],
                                  );
                                  final selection = FormulaireFormatEtiquettes(
                                    key: _formatKey,
                                    avecBoutonEnregistrer: false,
                                    formatEnregistre: _formatEtiquette,
                                    onEnregistrerFormat: (_) async {},
                                    indisponible:
                                        _chargementFormat || _enregistrement,
                                    compact: true,
                                    onModification: _programmerEnregistrement,
                                  );
                                  if (contraintes.maxWidth < 600) {
                                    return Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        description,
                                        const SizedBox(height: 12),
                                        selection,
                                      ],
                                    );
                                  }
                                  return Row(
                                    children: [
                                      const Expanded(child: description),
                                      const SizedBox(width: 20),
                                      SizedBox(width: 240, child: selection),
                                    ],
                                  );
                                },
                              ),
                          ],
                        ),
                        const SizedBox(height: 20),
                      ],
                    ],
                  ),
                ),
              ),
            ),
    );
  }

  Widget _champDecimal({
    required String label,
    required String hint,
    required TextEditingController controller,
    String? suffix,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
      const SizedBox(height: 6),
      TextFormField(
        controller: controller,
        enabled: !_enregistrement,
        onChanged: (_) {
          setState(() {});
          _programmerEnregistrement();
        },
        decoration: InputDecoration(
          hintText: hint,
          suffixText: suffix,
          border: const OutlineInputBorder(),
          isDense: true,
        ),
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
      ),
    ],
  );

  Widget _sectionFormulaire({
    required String titre,
    required IconData icone,
    required List<Widget> enfants,
  }) {
    return Card(
      color: Colors.white,
      elevation: 1,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: Color(0xFFE1E5EB)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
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
