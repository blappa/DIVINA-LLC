import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

import 'app.dart';
import 'apercu_document_immobilier.dart';
import 'heure_cameroun.dart';
import 'filtres_dates.dart';
import 'immobilier_situation.dart';
import 'immobilier_paiements.dart';
import 'immobilier_loyers_statistiques.dart';
import 'immobilier_retards.dart';
import 'immobilier_periodes_statistiques.dart';
import 'immobilier_vacance.dart';
import 'choix_payeur_facture.dart';
import 'carte_facture_locataire.dart';
import 'messages_erreur.dart';
import 'supabase_service.dart';
import 'xlsx_export.dart';

const sectionsNavigationImmobilier = <(String, IconData)>[
  ('Tableau de bord immobilier', Icons.dashboard_outlined),
  ('Immeubles et logements', Icons.apartment_outlined),
  ('Locataires', Icons.people_alt_outlined),
  ('Dépenses immobilières', Icons.money_off_csred_outlined),
  ('Statistiques immobilières', Icons.query_stats_outlined),
];

List<(String, IconData)> sectionsNavigationImmobilierPourRole(String role) {
  if (role == 'ADMINISTRATEUR') return sectionsNavigationImmobilier;
  return sectionsNavigationImmobilier
      .where(
        (section) =>
            section.$1 != 'Immeubles et logements' &&
            (role != 'GESTIONNAIRE' ||
                section.$1 != 'Statistiques immobilières'),
      )
      .toList(growable: false);
}

const _emplacementsDepense = <String, String>{
  'zone:escalier': 'Cage d’escalier',
  'zone:parking': 'Parking',
  'zone:exterieur': 'Extérieur',
};

bool _profilLocataireEtenduSession = false;

@visibleForTesting
String statutSaisieFactureImmobiliere(int attendu, int recu) => recu <= 0
    ? 'Ouvert'
    : recu < attendu
    ? 'Insuffisant'
    : 'Payé';

@visibleForTesting
bool historiqueLocataireDefilable(
  int notifications,
  int contrats,
  int paiements, [
  int recus = 0,
]) =>
    notifications > 5 ||
    contrats > 5 ||
    paiements > 5 ||
    recus > 5 ||
    notifications + contrats + paiements + recus > 7;

@visibleForTesting
bool contratEnAttentePourLocataire(
  String? locataireId,
  List<Map<String, dynamic>> actions,
  List<Map<String, dynamic>> contrats,
) {
  if (locataireId == null) return false;
  return actions.any((action) {
    if (!(action['type_action']?.toString() ?? '').startsWith('CONTRAT_') ||
        action['statut'] != 'EN_ATTENTE_PROPRIETAIRE')
      return false;
    final donnees = action['donnees'] is Map
        ? action['donnees'] as Map
        : const <Object?, Object?>{};
    if (donnees['locataire_id']?.toString() == locataireId) return true;
    final contratId =
        donnees['contrat_id']?.toString() ??
        donnees['contrat_precedent_id']?.toString();
    return contratId != null &&
        contrats.any(
          (contrat) =>
              contrat['id']?.toString() == contratId &&
              contrat['locataire_id']?.toString() == locataireId,
        );
  });
}

@visibleForTesting
DateTime dateAncreeMois(DateTime ancre, int year, int month) {
  final dernierJourDuMois = DateTime(year, month + 1, 0).day;
  return DateTime(
    year,
    month,
    ancre.day <= dernierJourDuMois ? ancre.day : dernierJourDuMois,
  );
}

@visibleForTesting
DateTime ajouterMoisJourAncre(DateTime ancre, int mois) {
  final indexMois = ancre.year * 12 + ancre.month - 1 + mois;
  return dateAncreeMois(ancre, indexMois ~/ 12, indexMois % 12 + 1);
}

@visibleForTesting
int moisDureeContratAncree(DateTime debut, DateTime fin) =>
    (((fin.year - debut.year) * 12) + fin.month - debut.month)
        .clamp(1, 1200)
        .toInt();

DateTime? _dateContrat(Object? valeur) {
  if (valeur is DateTime) {
    return DateTime(valeur.year, valeur.month, valeur.day);
  }
  final texte = valeur?.toString();
  return texte == null ? null : DateTime.tryParse(texte);
}

bool _contratAUnSuccesseur(
  Map<String, dynamic> contrat,
  List<Map<String, dynamic>> contrats,
) {
  final id = contrat['id']?.toString();
  if (id == null) return false;
  final fin = _dateContrat(contrat['date_fin']);
  return contrats.any((suivant) {
    if (suivant['id']?.toString() == id ||
        suivant['locataire_id']?.toString() !=
            contrat['locataire_id']?.toString()) {
      return false;
    }
    if (suivant['contrat_precedent_id']?.toString() == id) return true;
    final debutSuivant = _dateContrat(suivant['date_debut']);
    return fin != null &&
        debutSuivant != null &&
        debutSuivant.year == fin.year &&
        debutSuivant.month == fin.month &&
        debutSuivant.day == fin.day;
  });
}

@visibleForTesting
Map<String, dynamic>? dernierContratClotureLocataire(
  String? locataireId,
  List<Map<String, dynamic>> contrats,
) {
  if (locataireId == null) return null;
  final clotures =
      contrats.where((contrat) {
        return contrat['locataire_id']?.toString() == locataireId &&
            contrat['archive'] != true &&
            contrat['statut']?.toString() != 'RENOUVELE' &&
            !_contratAUnSuccesseur(contrat, contrats) &&
            (const {
                  'TERMINE',
                  'RESILIE',
                  'RUPTURE',
                }.contains(contrat['statut']?.toString()) ||
                contrat['date_cloture'] != null);
      }).toList()..sort((a, b) {
        final dateA = (a['date_cloture'] ?? a['date_fin'] ?? '').toString();
        final dateB = (b['date_cloture'] ?? b['date_fin'] ?? '').toString();
        final dateOrder = dateB.compareTo(dateA);
        return dateOrder != 0
            ? dateOrder
            : (b['created_at'] ?? '').toString().compareTo(
                (a['created_at'] ?? '').toString(),
              );
      });
  return clotures.firstOrNull;
}

@visibleForTesting
bool recuCautionValidePourContrat(
  String? contratId,
  List<Map<String, dynamic>> recus,
) =>
    contratId != null &&
    recus.any(
      (recu) =>
          recu['contrat_id']?.toString() == contratId &&
          recu['type'] == 'REMBOURSEMENT_CAUTION' &&
          recu['statut'] == 'VALIDEE',
    );

@visibleForTesting
bool contratImmobilierVerrouilleParFinOuCloture({
  required String? statut,
  required bool confirmeParProprietaire,
  required DateTime? dateFin,
  required DateTime aujourdHui,
}) {
  if (!confirmeParProprietaire) return false;
  final today = DateTime(aujourdHui.year, aujourdHui.month, aujourdHui.day);
  final fin = dateFin == null
      ? null
      : DateTime(dateFin.year, dateFin.month, dateFin.day);
  return const {'TERMINE', 'RESILIE', 'RUPTURE'}.contains(statut) ||
      (fin != null && fin.isBefore(today));
}

@visibleForTesting
Map<String, dynamic>? derniereActionProfilLocataire(
  String? locataireId,
  List<Map<String, dynamic>> actions,
) => actions.where((action) {
  final donnees = action['donnees'];
  return locataireId != null &&
      (action['type_action']?.toString() ?? '').startsWith('LOCATAIRE_') &&
      donnees is Map &&
      donnees['locataire_id']?.toString() == locataireId;
}).firstOrNull;

class ImmobilierPage extends StatefulWidget {
  const ImmobilierPage({
    super.key,
    required this.role,
    this.section = 'Tableau de bord immobilier',
    this.locataireInitialId,
    this.notificationInitialeId,
    this.actionInitialeId,
    this.recuInitialId,
    this.proprietaireInitialId,
    this.annonceInitialeId,
    this.categorieAnnonceInitiale,
  });

  final String role;
  final String section;
  final String? locataireInitialId;
  final String? notificationInitialeId;
  final String? actionInitialeId;
  final String? recuInitialId;
  final String? proprietaireInitialId;
  final String? annonceInitialeId;
  final String? categorieAnnonceInitiale;

  @override
  State<ImmobilierPage> createState() => _ImmobilierPageState();
}

class _ImmobilierPageState extends State<ImmobilierPage>
    with WidgetsBindingObserver {
  late String _section;
  bool _chargement = true;
  bool _enregistrement = false;
  String? _erreur;
  String? _proprietaireId;
  List<Map<String, dynamic>> _proprietaires = [];
  List<Map<String, dynamic>> _immeubles = [];
  List<Map<String, dynamic>> _logements = [];
  List<Map<String, dynamic>> _locataires = [];
  List<Map<String, dynamic>> _contrats = [];
  List<Map<String, dynamic>> _echeances = [];
  List<Map<String, dynamic>> _factures = [];
  List<Map<String, dynamic>> _paiements = [];
  List<Map<String, dynamic>> _recus = [];
  List<Map<String, dynamic>> _depenses = [];
  List<Map<String, dynamic>> _annonces = [];
  List<Map<String, dynamic>> _alertesRetardEcheance = [];
  String? _annonceSelectionneeId;
  final GlobalKey _annonceApercuMobileKey = GlobalKey();
  String? _depenseSelectionneeId;
  final GlobalKey _depenseApercuMobileKey = GlobalKey();
  final GlobalKey _depensesListeMobileKey = GlobalKey();
  String _categorieAnnonce = 'ANNONCE';
  Timer? _annoncesTimer;
  bool _actualisationAnnonces = false;
  List<Map<String, dynamic>> _resumeGestionnaire = [];
  List<Map<String, dynamic>> _actionsEnAttente = [];
  List<Map<String, dynamic>> _actionsImmobilier = [];
  String? _actionSelectionneeId;
  String? _actionDocumentOuvertPath;
  String? _actionDecisionEnCoursId;
  String? _actionErreur;
  final TextEditingController _actionMotifRefusController =
      TextEditingController();
  String? _locataireSelectionneId;
  bool _notificationProfilInitialeTraitee = false;
  bool _actionInitialeTraitee = false;
  bool _recuInitialeTraitee = false;
  bool _profilLocataireEtendu = false;
  bool _afficherClotureLocataire = false;
  String _typeClotureLocataire = 'RESILIE';
  String? _erreurClotureLocataire;
  List<Map<String, dynamic>> _documentsProfilLocataire = [];
  List<Map<String, dynamic>> _notificationsProfilLocataire = [];
  int _versionChargementNotificationsProfil = 0;
  bool _chargementDocumentsProfil = false;
  String _ongletProfilLocataire = 'Documents';
  String? _contratProfilOuvertId;
  final Map<String, GlobalKey> _profilLocataireLigneKeys = {};
  final ScrollController _profilLocataireTabScrollController =
      ScrollController();
  final ScrollController _immobilierScrollController = ScrollController();
  final ScrollController _situationLocatairesScrollController =
      ScrollController();
  String _periodeStats = 'Ce mois';
  final _echeanceOuverte = ValueNotifier<String?>(null);
  int? _anneeStats;
  int _decalagePeriodeStats = 0;
  Timer? _minuitStatsTimer;
  String? _filtreImmeuble;
  String? _filtreLogement;
  String? _filtreLocataire;
  String? _filtreNature;
  String? _filtreTypeLogement;
  String _filtreStatutLogement = 'ACTIFS';
  DateTimeRange? _periodePersonnalisee;

  bool get _gestionnaire => widget.role == 'GESTIONNAIRE';
  bool get _administrateur => widget.role == 'ADMINISTRATEUR';
  bool get _proprietaire => widget.role == 'PROPRIETAIRE';
  bool get _peutVoirEcheancesLocataires =>
      _proprietaire || _administrateur || _gestionnaire;
  bool get _financeVisible => _administrateur || _proprietaire;
  bool get _peutGerer => _administrateur || _proprietaire;
  bool get _peutModifierDossiers =>
      _administrateur || _proprietaire || _gestionnaire;
  bool get _peutCreerDossierLocatif =>
      _administrateur || _proprietaire || _gestionnaire;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _programmerActualisationPeriodeStats();
    if (widget.section == 'Locataires') {
      _profilLocataireEtenduSession = false;
    }
    _profilLocataireEtendu = _profilLocataireEtenduSession;
    final sections = sectionsNavigationImmobilierPourRole(widget.role);
    _section = sections.any((item) => item.$1 == widget.section)
        ? widget.section
        : sections.first.$1;
    if (widget.locataireInitialId != null) {
      _section = 'Locataires';
      _ongletProfilLocataire = 'Historique';
    }
    if (widget.annonceInitialeId != null) {
      _section = 'Annonce et Notification';
      _annonceSelectionneeId = widget.annonceInitialeId;
      if (const {
        'ANNONCE',
        'NOTIFICATION',
        'AUTRE',
      }.contains(widget.categorieAnnonceInitiale)) {
        _categorieAnnonce = widget.categorieAnnonceInitiale!;
      }
    }
    unawaited(_charger());
    _annoncesTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => unawaited(_actualiserAnnonces()),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _minuitStatsTimer?.cancel();
    _echeanceOuverte.dispose();
    _annoncesTimer?.cancel();
    _profilLocataireTabScrollController.dispose();
    _immobilierScrollController.dispose();
    _situationLocatairesScrollController.dispose();
    _actionMotifRefusController.dispose();
    super.dispose();
  }

  void _programmerActualisationPeriodeStats() {
    _minuitStatsTimer?.cancel();
    final instant = DateTime.now();
    final delai = prochainMinuitStatistiquesCameroun(
      instant,
    ).difference(instant.toUtc());
    _minuitStatsTimer = Timer(delai, () {
      if (!mounted) return;
      if (_section == 'Statistiques immobilières') setState(() {});
      _programmerActualisationPeriodeStats();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      if (_section == 'Statistiques immobilières') setState(() {});
      _programmerActualisationPeriodeStats();
    }
  }

  Future<void> _actualiserAnnonces() async {
    if (_actualisationAnnonces || _proprietaires.isEmpty) return;
    _actualisationAnnonces = true;
    try {
      final annonces = await _chargerPourProprietaires(
        Supa.getAnnoncesImmobilier,
      );
      if (mounted) setState(() => _annonces = annonces);
    } catch (error) {
      debugPrint('Actualisation des annonces impossible : $error');
    } finally {
      _actualisationAnnonces = false;
    }
    await _actualiserAlertesRetardEcheance();
  }

  Future<void> _actualiserAlertesRetardEcheance() async {
    if (!_proprietaire && !_administrateur) return;
    try {
      final alertes = await Supa.getAlertesRetardsImmobilier();
      if (mounted) setState(() => _alertesRetardEcheance = alertes);
    } catch (error) {
      debugPrint('Actualisation des alertes de loyer impossible : $error');
    }
  }

  Future<List<Map<String, dynamic>>> _chargerPourProprietaires(
    Future<List<Map<String, dynamic>>> Function(String) charger,
  ) async {
    final ids = _proprietaires
        .map((p) => p['proprietaire_id'].toString())
        .toSet();
    final resultats = await Future.wait(ids.map(charger));
    return resultats.expand((lignes) => lignes).toList();
  }

  Future<void> _charger({bool afficherChargement = true}) async {
    if (afficherChargement && mounted) {
      setState(() {
        _chargement = true;
        _erreur = null;
      });
    }
    try {
      final accessibles = await Supa.getImmobilierProprietairesAccessibles();
      if (accessibles.isEmpty && _administrateur) {
        if (mounted)
          setState(() {
            _chargement = false;
            _proprietaires = [];
            _proprietaireId = null;
          });
        return;
      }
      if (accessibles.isEmpty) {
        throw StateError(
          'Le module Immobilier n’est pas activé pour ce profil.',
        );
      }
      var selection = _proprietaireId;
      if (!accessibles.any(
        (p) => p['proprietaire_id']?.toString() == selection,
      )) {
        final proprietaireInitial = widget.proprietaireInitialId;
        selection =
            accessibles
                .where(
                  (p) =>
                      p['proprietaire_id']?.toString() == proprietaireInitial,
                )
                .firstOrNull?['proprietaire_id']
                ?.toString() ??
            accessibles.first['proprietaire_id']?.toString();
      }
      if (selection == null || selection.isEmpty) {
        throw StateError('Aucun propriétaire immobilier accessible.');
      }
      _proprietaireId = selection;
      _proprietaires = accessibles;
      for (final p in accessibles) {
        final id = p['proprietaire_id'].toString();
        if (!_gestionnaire) {
          await Supa.genererEcheancesImmobilier(id);
          await Supa.genererFacturesRecurrentesImmobilier(id);
          await Supa.genererFacturesLoyerImmobilier(id);
          await Supa.traiterRetardsImmobilier(id);
        }
        await Supa.actualiserNotificationsImmobilier(id);
      }
      final resultats = await Future.wait([
        _chargerPourProprietaires(Supa.getImmobilierImmeubles),
        _chargerPourProprietaires(Supa.getImmobilierLogements),
        _chargerPourProprietaires(Supa.getImmobilierLocataires),
        _chargerPourProprietaires(Supa.getImmobilierFactures),
        _chargerPourProprietaires(
          _gestionnaire
              ? Supa.getImmobilierContratsGestionnaire
              : Supa.getImmobilierContrats,
        ),
        _chargerPourProprietaires(Supa.getImmobilierEcheances),
        _chargerPourProprietaires(Supa.getImmobilierPaiements),
        _chargerPourProprietaires(Supa.getImmobilierRecus),
        _chargerPourProprietaires(Supa.getImmobilierDepenses),
        _chargerPourProprietaires(Supa.getAnnoncesImmobilier),
        if (_gestionnaire) Supa.getResumeImmobilierGestionnaire(),
        Supa.getActionsImmobilierHistorique(),
      ]);
      if (!mounted) return;
      var index = 5;
      setState(() {
        _proprietaires = accessibles;
        _immeubles = resultats[0];
        _logements = resultats[1];
        _locataires = resultats[2];
        _factures = resultats[3];
        _contrats = resultats[4];
        _echeances = resultats[index++];
        _paiements = resultats[index++];
        _recus = resultats[index++];
        _depenses = resultats[index++];
        _annonces = resultats[index++];
        if (_gestionnaire) _resumeGestionnaire = resultats[index++];
        _actionsImmobilier = List<Map<String, dynamic>>.from(
          resultats[index++],
        );
        _actionsEnAttente = _actionsImmobilier
            .where((action) => action['statut'] == 'EN_ATTENTE_PROPRIETAIRE')
            .toList();
        _erreur = null;
        _chargement = false;
      });
      final locataireSelectionneId = _locataireSelectionneId;
      unawaited(_actualiserAlertesRetardEcheance());
      if (locataireSelectionneId != null) {
        unawaited(_chargerNotificationsProfilLocataire(locataireSelectionneId));
      }
      if (!_actionInitialeTraitee && widget.actionInitialeId != null) {
        final action = _actionsImmobilier
            .where((row) => row['id']?.toString() == widget.actionInitialeId)
            .firstOrNull;
        _actionInitialeTraitee = true;
        if (action != null) unawaited(_ouvrirActionImmobilier(action));
      }
      if (!_recuInitialeTraitee && widget.recuInitialId != null) {
        final recu = _recus
            .where((row) => row['id']?.toString() == widget.recuInitialId)
            .firstOrNull;
        _recuInitialeTraitee = true;
        if (recu != null) unawaited(_ouvrirRecuEnAttente(recu));
      }
      if (!_notificationProfilInitialeTraitee &&
          widget.locataireInitialId != null) {
        final locataire = _chercher(
          _locataires,
          (row) => row['id']?.toString() == widget.locataireInitialId,
        );
        _notificationProfilInitialeTraitee = true;
        if (locataire != null) {
          _profilLocataireEtendu = true;
          _profilLocataireEtenduSession = true;
          _ongletProfilLocataire = 'Historique';
          unawaited(_selectionnerLocataire(locataire));
        }
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _erreur = texteErreur(error);
        _chargement = false;
      });
    }
  }

  DateTime? _date(Object? valeur) {
    if (valeur is DateTime) {
      if (valeur.hour == 0 &&
          valeur.minute == 0 &&
          valeur.second == 0 &&
          valeur.millisecond == 0 &&
          valeur.microsecond == 0) {
        return DateTime.utc(valeur.year, valeur.month, valeur.day);
      }
      return heureCameroun(valeur);
    }
    return lireHeureCameroun(valeur);
  }

  DateTime? _expirationCarteIdentite(Object? dateDelivrance) {
    final date = _date(dateDelivrance);
    if (date == null) return null;
    const validiteAnnees = 10;
    final anneeExpiration = date.year + validiteAnnees;
    final dernierJourDuMois = DateTime(anneeExpiration, date.month + 1, 0).day;
    return DateTime(
      anneeExpiration,
      date.month,
      date.day > dernierJourDuMois ? dernierJourDuMois : date.day,
    );
  }

  bool _carteIdentiteExpiree(DateTime dateExpiration) {
    final maintenant = heureCameroun(DateTime.now());
    final aujourdHui = DateTime(
      maintenant.year,
      maintenant.month,
      maintenant.day,
    );
    return aujourdHui.isAfter(dateExpiration);
  }

  String _statutCarteIdentite(DateTime dateExpiration) =>
      _carteIdentiteExpiree(dateExpiration)
      ? 'Expirée le ${_jour(dateExpiration)}'
      : 'Valide jusqu’au ${_jour(dateExpiration)}';

  int _nombre(Object? valeur) => valeur is num ? valeur.toInt() : 0;

  int _joursRetardPaiement(Map<String, dynamic> paiement) {
    final facture = _chercher(
      _factures,
      (row) => row['id'] != null && row['id'] == paiement['facture_id'],
    );
    final echeance = _chercher(
      _echeances,
      (row) => row['id'] != null && row['id'] == paiement['echeance_id'],
    );
    return joursRetardPaiementImmobilier(
      paiement,
      dateLimite: facture?['date_limite'] ?? echeance?['date_limite'],
    );
  }

  String _resumeRenouvellementContrat(Map contrat) {
    if (contrat['renouvellement_effectue_le'] == null) return '';
    return '\nRenouvelé le ${_jour(contrat['renouvellement_effectue_le'])}';
  }

  Widget _badgeRetardRenouvellement(Map contrat) => _badge(
    'Renouvelé en retard · ${_nombre(contrat['jours_retard_renouvellement'])} j',
    const Color(0xFFB42318),
  );

  List<Map<String, dynamic>> _historiquePaiementsAvecRemboursements({
    required List<Map<String, dynamic>> paiements,
    required List<Map<String, dynamic>> recus,
    String? locataireId,
  }) {
    final rows = <Map<String, dynamic>>[
      for (final paiement in paiements)
        if (locataireId == null ||
            paiement['locataire_id']?.toString() == locataireId)
          Map<String, dynamic>.from(paiement),
    ];

    for (final recu in recus) {
      final tenantId = recu['locataire_id']?.toString();
      if ((locataireId != null && tenantId != locataireId) ||
          recu['type'] != 'REMBOURSEMENT_CAUTION' ||
          recu['statut'] != 'VALIDEE') {
        continue;
      }
      final montant = _nombre(recu['montant_remboursement']);
      if (montant == 0) continue;

      final reference = recu['reference']?.toString();
      final recuId = recu['id']?.toString();
      final sens = montant > 0 ? 'SORTIE' : 'ENTREE';
      final dejaRepresente = rows.any((row) {
        if (recuId != null && row['recu_id']?.toString() == recuId) {
          return true;
        }
        return row['sens'] == sens &&
            const {
              'REMBOURSEMENT',
              'REMBOURSEMENT_CAUTION',
            }.contains(row['nature']) &&
            row['reference_transaction']?.toString() == reference &&
            _nombre(row['montant']) == montant.abs();
      });
      if (dejaRepresente) continue;

      rows.add({
        'id': 'recu-caution:${recuId ?? reference ?? rows.length}',
        'recu_id': recuId,
        'locataire_id': tenantId,
        'proprietaire_id': recu['proprietaire_id'],
        'nature': 'REMBOURSEMENT_CAUTION',
        'sens': sens,
        'montant': montant.abs(),
        'date_paiement':
            recu['date_paiement'] ?? recu['valide_le'] ?? recu['created_at'],
        'mode_paiement': recu['compte_tresorerie'] ?? 'ESPECE',
        'reference_transaction': reference,
        'description': recu['description'],
        'statut': recu['statut'],
      });
    }

    final historique = inclureFacturesContratDansPaiements(
      rows,
      _factures,
      locataireId: locataireId,
    );
    historique.sort(
      (a, b) => '${b['date_paiement'] ?? b['created_at']}'.compareTo(
        '${a['date_paiement'] ?? a['created_at']}',
      ),
    );
    return historique;
  }

  int _totalNetHistoriquePaiements(List<Map<String, dynamic>> paiements) =>
      paiements.fold<int>(0, (total, paiement) {
        final montant = _nombre(paiement['montant']);
        return total +
            (paiement['sens'] == 'ENTREE'
                ? montant
                : paiement['sens'] == 'SORTIE'
                ? -montant
                : 0);
      });

  String _montant(Object? valeur) => _nombre(
    valeur,
  ).toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ' ');

  String _jour(Object? valeur) {
    final date = _date(valeur);
    if (date == null) return '—';
    return '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';
  }

  String _referencePaiementLogement(
    String? tenantId,
    DateTime date, {
    String? logementId,
  }) {
    if (tenantId == null || tenantId.isEmpty) return '';
    final tenantCode = tenantId.replaceAll('-', '').toUpperCase();
    final annee = (date.year % 100).toString().padLeft(2, '0');
    final mois = date.month.toString().padLeft(2, '0');
    final jour = date.day.toString().padLeft(2, '0');
    return 'P-$annee$mois$jour-${tenantCode.substring(0, 6)}';
  }

  String _dateHeureCameroun(Object? valeur) {
    final date = _date(valeur);
    if (date == null) return '—';
    return '${_jour(date)} à ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
  }

  String _responsable(Map<String, dynamic>? dossier) {
    final id = dossier?['proprietaire_id']?.toString();
    if (id == null) throw StateError('Le dossier immobilier est introuvable.');
    return id;
  }

  String _titreProprietaire(String? id) {
    if (_administrateur) return 'Tous les groupes';
    if (_proprietaires.length > 1) return 'Immobilier du groupe';
    for (final row in _proprietaires) {
      if (row['proprietaire_id']?.toString() == id) {
        return row['nom']?.toString() ?? 'Propriétaire';
      }
    }
    return 'Propriétaire';
  }

  List<Map<String, dynamic>> get _locatairesActifs =>
      _locataires.where((e) => e['archive'] != true).toList();

  List<Map<String, dynamic>> get _locatairesNavigation =>
      _locatairesActifs..sort((a, b) {
        final ordreNom = '${a['nom'] ?? ''}'.compareTo('${b['nom'] ?? ''}');
        if (ordreNom != 0) return ordreNom;
        final ordrePrenom = '${a['prenom'] ?? ''}'.compareTo(
          '${b['prenom'] ?? ''}',
        );
        return ordrePrenom != 0
            ? ordrePrenom
            : '${a['id'] ?? ''}'.compareTo('${b['id'] ?? ''}');
      });

  Widget _navigationProfilsLocataires({
    required String? locataireId,
    required ValueChanged<Map<String, dynamic>> onSelection,
  }) {
    final locataires = _locatairesNavigation;
    final index = locataires.indexWhere(
      (row) => row['id']?.toString() == locataireId,
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: 'Locataire précédent',
          visualDensity: VisualDensity.compact,
          color: const Color(0xFF9F2034),
          onPressed: index > 0
              ? () => onSelection(locataires[index - 1])
              : null,
          icon: const Icon(Icons.chevron_left, size: 23),
        ),
        IconButton(
          tooltip: 'Locataire suivant',
          visualDensity: VisualDensity.compact,
          color: const Color(0xFF9F2034),
          onPressed: index >= 0 && index + 1 < locataires.length
              ? () => onSelection(locataires[index + 1])
              : null,
          icon: const Icon(Icons.chevron_right, size: 23),
        ),
      ],
    );
  }

  void _naviguerProfilLocataire(Map<String, dynamic> locataire) {
    if (_profilLocataireTabScrollController.hasClients) {
      _profilLocataireTabScrollController.jumpTo(0);
    }
    unawaited(_selectionnerLocataire(locataire, conserverAffichage: true));
  }

  List<Map<String, dynamic>> get _logementsActifs =>
      _logements.where((e) => e['archive'] != true).toList();

  List<Map<String, dynamic>> get _logementsDisponibles => _logementsActifs
      .where((e) => _statutLogementAffiche(e) == 'DISPONIBLE')
      .toList();

  bool _locataireOccupeToujours(Map<String, dynamic> locataire) {
    return locataire['archive'] != true && locataire['date_sortie'] == null;
  }

  String _statutLogementAffiche(Map<String, dynamic> logement) {
    final statut = logement['statut']?.toString() ?? '';
    if (statut != 'DISPONIBLE') return statut;
    final logementId = logement['id']?.toString();
    if (logementId == null) return statut;
    final locataireNonLibere = _locatairesActifs.any(
      (locataire) =>
          locataire['logement_id']?.toString() == logementId &&
          _locataireOccupeToujours(locataire),
    );
    return locataireNonLibere ? 'OCCUPE' : statut;
  }

  List<Map<String, dynamic>> get _logementsDesactives =>
      _logements.where((e) => e['archive'] == true).toList();

  Set<String> get _idsLogementsActifs => _logementsActifs
      .map((e) => e['id']?.toString())
      .whereType<String>()
      .toSet();

  List<Map<String, dynamic>> get _echeancesActives => _echeances.where((e) {
    if (!_idsLogementsActifs.contains(e['logement_id']?.toString())) {
      return false;
    }
    final dueDate = _date(e['date_limite']);
    final today = heureCameroun(DateTime.now());
    final todayDate = DateTime(today.year, today.month, today.day);
    return e['contrat_supprime'] != true ||
        dueDate == null ||
        !dueDate.isAfter(todayDate);
  }).toList();

  List<Map<String, dynamic>> get _locatairesDashboard => _locatairesActifs
      .where(
        (e) =>
            e['date_sortie'] == null &&
            _idsLogementsActifs.contains(e['logement_id']?.toString()),
      )
      .toList();

  List<Map<String, dynamic>> get _facturesActives => _factures
      .where((e) => _idsLogementsActifs.contains(e['logement_id']?.toString()))
      .toList();

  List<Map<String, dynamic>> get _echeancesEnRetard => _echeancesActives
      .where(
        (e) => _nombre(e['montant_restant']) > 0 && _echeanceEstEnRetard(e),
      )
      .toList();

  bool _echeanceEstEnRetard(Map<String, dynamic> row) =>
      row['statut'] == 'RETARD' ||
      row['statut'] == 'ECHEC' ||
      _nombre(row['jours_retard']) > 0;

  List<Map<String, dynamic>> get _paiementsValides =>
      _paiements.where((e) => e['sens'] == 'ENTREE').toList();

  int get _totalEncaisse => _paiementsValides
      .where((p) => p['nature'] != 'CAUTION')
      .fold(0, (s, p) => s + _nombre(p['montant']));

  int get _totalDepenses =>
      _depensesValidees.fold(0, (s, row) => s + _nombre(row['montant']));

  List<Map<String, dynamic>> get _depensesValidees => _depenses
      .where(
        (row) =>
            row['statut_validation'] != 'EN_ATTENTE_PROPRIETAIRE' &&
            row['statut_validation'] != 'REFUSEE',
      )
      .toList();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF5F6F8),
      body: SafeArea(
        child: _chargement
            ? const Center(child: CircularProgressIndicator())
            : _erreur != null
            ? _ecranErreur()
            : Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1440),
                  child: Column(
                    children: [
                      _entete(),
                      Expanded(
                        child: RefreshIndicator(
                          onRefresh: () => _charger(afficherChargement: false),
                          child: ListView(
                            controller: _immobilierScrollController,
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
                            children: [_contenuSection()],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }

  Widget _ecranErreur() => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.apartment, size: 44, color: rougeC),
          const SizedBox(height: 10),
          Text(_erreur!, textAlign: TextAlign.center),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _charger,
            icon: const Icon(Icons.refresh),
            label: const Text('RÉESSAYER'),
          ),
        ],
      ),
    ),
  );

  Widget _entete() => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
    child: Column(
      children: [
        Row(
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: rougeC.withValues(alpha: .09),
                borderRadius: BorderRadius.circular(13),
              ),
              child: const Icon(Icons.apartment, color: rougeC, size: 26),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Immobilier',
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900),
                  ),
                  Text(
                    _titreProprietaire(_proprietaireId),
                    style: const TextStyle(color: Color(0xFF6B7280)),
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    ),
  );

  Widget _contenuSection() {
    final section = _administrateur && _proprietaireId == null
        ? const Center(child: Text('Aucun propriétaire enregistré.'))
        : switch (_section) {
            'Tableau de bord immobilier' => _dashboard(),
            'Immeubles et logements' => _sectionImmeubles(),
            'Locataires' => _sectionLocataires(),
            'Dépenses immobilières' => _sectionDepenses(),
            'Annonce et Notification' => _sectionAnnonces(),
            _ => _sectionStatistiques(),
          };
    if (_actionSelectionneeId == null) return section;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _panneauActionImmobilierSelectionnee(),
        const SizedBox(height: 12),
        section,
      ],
    );
  }

  String _libelleCategorieAnnonce(String categorie) => switch (categorie) {
    'NOTIFICATION' => 'Notification',
    'AUTRE' => 'Autre',
    _ => 'Annonce',
  };

  Map<String, dynamic> _ligneAnnonceAlerteEcheance(
    Map<String, dynamic> alerte,
  ) => {
    'id': 'alerte-echeance:${alerte['id']}',
    'alerte_echeance_systeme': true,
    'alerte_id': alerte['id'],
    'locataire_id': alerte['locataire_id'],
    'locataire_nom': alerte['locataire_nom'],
    'categorie': 'NOTIFICATION',
    'libelle': alerte['titre'],
    'description': alerte['message'],
    'date_cible': alerte['date_cible'],
    'created_at': alerte['created_at'],
    'lue': alerte['lue_le'] != null,
    'peut_marquer': true,
  };

  Widget _sectionAnnonces() {
    final lignes = _annonces
        .where((item) => item['categorie'] == _categorieAnnonce)
        .toList();
    if (_categorieAnnonce == 'NOTIFICATION') {
      lignes.addAll(_alertesRetardEcheance.map(_ligneAnnonceAlerteEcheance));
    }
    lignes.sort(
      (a, b) => (b['created_at']?.toString() ?? '').compareTo(
        a['created_at']?.toString() ?? '',
      ),
    );
    final annonceSelectionnee = lignes
        .where((item) => item['id']?.toString() == _annonceSelectionneeId)
        .firstOrNull;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _titreSection(
          'Annonces et notifications',
          'Informations immobilières partagées',
          action: FilledButton.icon(
            onPressed: _creerAnnonce,
            icon: const Icon(Icons.add),
            label: Text(
              'Créer ${_libelleCategorieAnnonce(_categorieAnnonce).toLowerCase()}',
            ),
          ),
        ),
        const SizedBox(height: 12),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final (categorie, label) in const [
                ('ANNONCE', 'Annonces'),
                ('NOTIFICATION', 'Notifications'),
                ('AUTRE', 'Autre'),
              ])
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(label),
                    selected: _categorieAnnonce == categorie,
                    onSelected: (_) => setState(() {
                      _categorieAnnonce = categorie;
                      _annonceSelectionneeId = null;
                    }),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) {
            final petiteLargeur = constraints.maxWidth < 760;
            final hauteurListe = petiteLargeur ? 300.0 : 620.0;
            final hauteurApercu = petiteLargeur ? 560.0 : 620.0;
            final liste = _panneauListeAnnonces(lignes, annonceSelectionnee);
            final details = _panneauDetailAnnonce(annonceSelectionnee);
            if (petiteLargeur) {
              if (annonceSelectionnee == null) {
                return SizedBox(height: hauteurListe, child: liste);
              }
              return Column(
                children: [
                  SizedBox(
                    height: hauteurApercu,
                    child: _panneauDetailAnnonce(
                      annonceSelectionnee,
                      afficherFermer: true,
                      key: _annonceApercuMobileKey,
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(height: hauteurListe, child: liste),
                ],
              );
            }
            return SizedBox(
              height: hauteurListe,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(width: 360, child: liste),
                  const SizedBox(width: 12),
                  Expanded(child: details),
                ],
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _panneauListeAnnonces(
    List<Map<String, dynamic>> lignes,
    Map<String, dynamic>? annonceSelectionnee,
  ) => Card(
    clipBehavior: Clip.antiAlias,
    child: lignes.isEmpty
        ? Center(child: _messageVide('Aucun élément enregistré.'))
        : ListView.separated(
            padding: const EdgeInsets.all(8),
            itemCount: lignes.length,
            separatorBuilder: (_, _) => const SizedBox(height: 4),
            itemBuilder: (context, index) {
              final item = lignes[index];
              final alerteSysteme = item['alerte_echeance_systeme'] == true;
              final selectionnee =
                  item['id']?.toString() ==
                  annonceSelectionnee?['id']?.toString();
              return Card(
                margin: EdgeInsets.zero,
                color: selectionnee
                    ? Theme.of(context).colorScheme.primaryContainer
                    : null,
                child: ListTile(
                  selected: selectionnee,
                  leading: Icon(
                    _categorieAnnonce == 'NOTIFICATION'
                        ? Icons.notifications_outlined
                        : _categorieAnnonce == 'AUTRE'
                        ? Icons.description_outlined
                        : Icons.campaign_outlined,
                    color: alerteSysteme && item['lue'] != true
                        ? const Color(0xFFB45309)
                        : null,
                  ),
                  title: Text(
                    item['libelle']?.toString() ?? '—',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: Text(
                    alerteSysteme
                        ? '${item['locataire_nom'] ?? 'Locataire'} · Échéance du ${_jour(item['date_cible'])}\n${_dateHeureCameroun(item['created_at'])}'
                        : _dateHeureCameroun(item['created_at']),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11),
                  ),
                  trailing: alerteSysteme
                      ? _badge(
                          item['lue'] == true ? 'Vue' : 'À lire',
                          item['lue'] == true
                              ? const Color(0xFF6B7280)
                              : const Color(0xFFD97706),
                        )
                      : (item['document_path']?.toString() ?? '').isEmpty
                      ? null
                      : const Icon(Icons.attach_file),
                  onTap: () => unawaited(_selectionnerAnnonce(item)),
                ),
              );
            },
          ),
  );

  Widget _panneauDetailAnnonce(
    Map<String, dynamic>? item, {
    bool afficherFermer = false,
    Key? key,
  }) => Card(
    key: key,
    clipBehavior: Clip.antiAlias,
    child: item == null
        ? Center(
            child: Container(
              margin: const EdgeInsets.all(20),
              padding: const EdgeInsets.all(22),
              decoration: BoxDecoration(
                color: const Color(0xFFF8F9FB),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFFE1E5EC)),
              ),
              child: const Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircleAvatar(
                    radius: 26,
                    backgroundColor: Color(0xFFF0EAF8),
                    child: Icon(
                      Icons.campaign_outlined,
                      color: Color(0xFF6546A0),
                    ),
                  ),
                  SizedBox(height: 10),
                  Text(
                    'Sélectionnez un élément',
                    style: TextStyle(
                      color: Color(0xFF202637),
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  SizedBox(height: 4),
                  Text(
                    'Son contenu apparaîtra ici.',
                    style: TextStyle(color: Color(0xFF697386)),
                  ),
                ],
              ),
            ),
          )
        : Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      radius: 21,
                      backgroundColor: const Color(0xFFF0EAF8),
                      child: Icon(
                        item['categorie'] == 'NOTIFICATION'
                            ? Icons.notifications_outlined
                            : Icons.campaign_outlined,
                        color: const Color(0xFF6546A0),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        item['libelle']?.toString() ?? '—',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xFF202637),
                          fontSize: 17,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                    if ((item['document_path']?.toString() ?? '').isNotEmpty)
                      IconButton.filledTonal(
                        tooltip: 'Télécharger le document',
                        onPressed: () => _telechargerDocumentAnnonce(
                          item['document_path'].toString(),
                        ),
                        icon: const Icon(Icons.download_outlined),
                      ),
                    if (afficherFermer)
                      IconButton(
                        tooltip: 'Fermer l’aperçu',
                        onPressed: () =>
                            setState(() => _annonceSelectionneeId = null),
                        icon: const Icon(Icons.close),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8F6FB),
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(color: const Color(0xFFE9E2F2)),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.schedule_outlined,
                        size: 17,
                        color: Color(0xFF6546A0),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _dateHeureCameroun(item['created_at']),
                          style: const TextStyle(
                            color: Color(0xFF465166),
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      _badge(
                        _libelleCategorieAnnonce(
                          item['categorie']?.toString() ?? '',
                        ),
                        const Color(0xFF6546A0),
                      ),
                      if (item['alerte_echeance_systeme'] == true) ...[
                        const SizedBox(width: 6),
                        _badge('Automatique', const Color(0xFFB45309)),
                      ],
                    ],
                  ),
                ),
                if (item['lue'] != true) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 9,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFF7E8),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFF4DFB3)),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.hourglass_top_rounded,
                          size: 17,
                          color: Color(0xFFB7791F),
                        ),
                        SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            item['alerte_echeance_systeme'] == true
                                ? 'Nouvelle alerte de paiement à consulter'
                                : 'En attente de lecture par le propriétaire',
                            style: TextStyle(
                              color: Color(0xFF8A5A13),
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                if ((item['description']?.toString() ?? '').isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Container(
                    constraints: const BoxConstraints(maxHeight: 250),
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [Color(0xFFF9F6FC), Color(0xFFF3F6FA)],
                      ),
                      borderRadius: BorderRadius.circular(13),
                      border: Border.all(color: const Color(0xFFE5E7EB)),
                    ),
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Row(
                            children: [
                              Icon(
                                Icons.notes_outlined,
                                size: 18,
                                color: Color(0xFF6546A0),
                              ),
                              SizedBox(width: 7),
                              Text(
                                'Contenu',
                                style: TextStyle(
                                  color: Color(0xFF202637),
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Text(
                            item['description'].toString(),
                            style: const TextStyle(
                              color: Color(0xFF465166),
                              height: 1.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                Expanded(
                  child: (item['document_path']?.toString() ?? '').isEmpty
                      ? Container(
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: const Color(0xFFF8F9FB),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: const Color(0xFFE5E7EB)),
                          ),
                          child: const Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.description_outlined,
                                size: 30,
                                color: Color(0xFF9AA3B2),
                              ),
                              SizedBox(height: 7),
                              Text(
                                'Aucun document joint',
                                style: TextStyle(
                                  color: Color(0xFF697386),
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        )
                      : ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: _apercuDocumentImmobilier(
                            item['document_path'].toString(),
                          ),
                        ),
                ),
              ],
            ),
          ),
  );

  Future<void> _selectionnerAnnonce(Map<String, dynamic> item) async {
    final id = item['id']?.toString();
    if (id == null) return;
    if (_annonceSelectionneeId != id && mounted) {
      setState(() => _annonceSelectionneeId = id);
    }
    _defilerVersApercuAnnonceMobile();
    if (item['alerte_echeance_systeme'] == true) {
      if (item['lue'] == true) return;
      try {
        final alerteId = item['alerte_id']?.toString();
        if (alerteId == null || alerteId.isEmpty) return;
        await Supa.marquerActionImmobilierNotifiee(alerteId);
        if (!mounted) return;
        setState(() {
          item['lue'] = true;
          for (final alerte in _alertesRetardEcheance) {
            if (alerte['id']?.toString() == alerteId) {
              alerte['lue_le'] = DateTime.now().toIso8601String();
            }
          }
        });
      } catch (error) {
        if (mounted) {
          _message('Lecture non enregistrée : ${texteErreur(error)}');
        }
      }
      return;
    }
    if (item['lue'] != true && item['peut_marquer'] == true) {
      try {
        await Supa.lireAnnonceImmobilier(id);
        if (!mounted) return;
        setState(() {
          item['lue'] = true;
          for (final annonce in _annonces) {
            if (annonce['id'] == item['id']) annonce['lue'] = true;
          }
        });
      } catch (error) {
        if (mounted) {
          _message('Lecture non enregistrée : ${texteErreur(error)}');
        }
      }
    }
  }

  void _defilerVersApercuAnnonceMobile() {
    if (MediaQuery.sizeOf(context).width >= 760) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final cible = _annonceApercuMobileKey.currentContext;
      if (!mounted || cible == null) return;
      unawaited(
        Scrollable.ensureVisible(
          cible,
          alignment: 0,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
        ),
      );
    });
  }

  Future<void> _telechargerDocumentAnnonce(String chemin) async {
    try {
      final url = await Supa.urlDocumentImmobilier(chemin, telecharger: true);
      if (!await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      )) {
        throw StateError('Téléchargement impossible.');
      }
    } catch (error) {
      if (mounted) {
        _message('Téléchargement impossible : ${texteErreur(error)}');
      }
    }
  }

  Future<void> _creerAnnonce() async {
    if (_proprietaireId == null) return;
    final libelle = TextEditingController();
    final description = TextEditingController();
    final categorie = _categorieAnnonce;
    String ownerId = _proprietaireId!;
    String typeNotification = 'LOCATAIRE';
    String? immeubleNotificationId;
    final locatairesNotificationIds = <String>{};
    var chargementDestinataires = false;
    var immeublesCibles = <Map<String, dynamic>>[];
    var logementsCibles = <Map<String, dynamic>>[];
    var locatairesCibles = <Map<String, dynamic>>[];
    if (categorie == 'NOTIFICATION') {
      try {
        immeublesCibles = await Supa.getImmobilierImmeubles(ownerId);
        logementsCibles = await Supa.getImmobilierLogements(ownerId);
        locatairesCibles = await Supa.getImmobilierLocataires(ownerId);
      } catch (error) {
        _message('Destinataires indisponibles : ${texteErreur(error)}');
        libelle.dispose();
        description.dispose();
        return;
      }
    }
    PlatformFile? fichier;
    Uint8List? contenu;
    String? chemin;
    String? ownerTeleversement;
    String? erreur;
    bool saving = false;
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refresh) => AlertDialog(
          title: Text(
            'Créer ${_libelleCategorieAnnonce(categorie).toLowerCase()}',
          ),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (erreur != null) ...[
                    Text(erreur!, style: const TextStyle(color: Colors.red)),
                    const SizedBox(height: 8),
                  ],
                  if (_proprietaires.length > 1) ...[
                    DropdownButtonFormField<String>(
                      initialValue: ownerId,
                      decoration: const InputDecoration(
                        labelText: 'Propriétaire',
                      ),
                      items: [
                        for (final owner in _proprietaires)
                          DropdownMenuItem(
                            value: owner['proprietaire_id'].toString(),
                            child: Text(
                              owner['nom']?.toString() ?? 'Propriétaire',
                            ),
                          ),
                      ],
                      onChanged: saving
                          ? null
                          : (value) async {
                              if (value == null || value == ownerId) return;
                              if (categorie != 'NOTIFICATION') {
                                refresh(() => ownerId = value);
                                return;
                              }
                              refresh(() {
                                ownerId = value;
                                immeubleNotificationId = null;
                                locatairesNotificationIds.clear();
                                chargementDestinataires = true;
                                immeublesCibles = [];
                                logementsCibles = [];
                                locatairesCibles = [];
                              });
                              try {
                                final immeubles =
                                    await Supa.getImmobilierImmeubles(value);
                                final logements =
                                    await Supa.getImmobilierLogements(value);
                                final locataires =
                                    await Supa.getImmobilierLocataires(value);
                                if (!dialogContext.mounted) return;
                                refresh(() {
                                  immeublesCibles = immeubles;
                                  logementsCibles = logements;
                                  locatairesCibles = locataires;
                                  chargementDestinataires = false;
                                });
                              } catch (error) {
                                if (!dialogContext.mounted) return;
                                refresh(() {
                                  chargementDestinataires = false;
                                  erreur =
                                      'Destinataires indisponibles : ${texteErreur(error)}';
                                });
                              }
                            },
                    ),
                    const SizedBox(height: 10),
                  ],
                  TextField(
                    controller: libelle,
                    maxLength: 200,
                    decoration: const InputDecoration(
                      labelText: 'Libellé *',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: description,
                    maxLines: 4,
                    decoration: const InputDecoration(
                      labelText: 'Description',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (categorie == 'NOTIFICATION') ...[
                    DropdownButtonFormField<String>(
                      initialValue: typeNotification,
                      decoration: const InputDecoration(
                        labelText: 'Type de notification',
                        border: OutlineInputBorder(),
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'LOCATAIRE',
                          child: Text('Locataire(s) sélectionné(s)'),
                        ),
                        DropdownMenuItem(
                          value: 'GLOBALE',
                          child: Text('Globale · immeuble entier'),
                        ),
                      ],
                      onChanged: saving || chargementDestinataires
                          ? null
                          : (value) => refresh(() {
                              typeNotification = value ?? 'LOCATAIRE';
                              immeubleNotificationId = null;
                              locatairesNotificationIds.clear();
                            }),
                    ),
                    const SizedBox(height: 10),
                    if (chargementDestinataires)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 12),
                        child: CircularProgressIndicator(),
                      )
                    else if (typeNotification == 'GLOBALE') ...[
                      DropdownButtonFormField<String>(
                        initialValue:
                            immeublesCibles.any(
                              (row) =>
                                  row['id']?.toString() ==
                                      immeubleNotificationId &&
                                  row['archive'] != true,
                            )
                            ? immeubleNotificationId
                            : null,
                        decoration: const InputDecoration(
                          labelText: 'Immeuble *',
                          border: OutlineInputBorder(),
                        ),
                        items: [
                          for (final immeuble in immeublesCibles.where(
                            (row) => row['archive'] != true,
                          ))
                            DropdownMenuItem(
                              value: immeuble['id'].toString(),
                              child: Text(
                                immeuble['nom']?.toString() ?? 'Immeuble',
                              ),
                            ),
                        ],
                        onChanged: saving
                            ? null
                            : (value) =>
                                  refresh(() => immeubleNotificationId = value),
                      ),
                      if (immeubleNotificationId != null)
                        Builder(
                          builder: (context) {
                            final logementsIds = logementsCibles
                                .where(
                                  (row) =>
                                      row['immeuble_id']?.toString() ==
                                          immeubleNotificationId &&
                                      row['archive'] != true,
                                )
                                .map((row) => row['id']?.toString())
                                .whereType<String>()
                                .toSet();
                            final nombre = locatairesCibles
                                .where(
                                  (row) =>
                                      row['archive'] != true &&
                                      row['date_sortie'] == null &&
                                      logementsIds.contains(
                                        row['logement_id']?.toString(),
                                      ),
                                )
                                .length;
                            return Align(
                              alignment: Alignment.centerLeft,
                              child: Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: Text(
                                  '$nombre locataire(s) actif(s) recevront cette notification.',
                                  style: const TextStyle(
                                    color: Color(0xFF64748B),
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      if (immeublesCibles
                          .where((row) => row['archive'] != true)
                          .isEmpty)
                        const Padding(
                          padding: EdgeInsets.only(top: 8),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              'Aucun immeuble actif pour ce propriétaire.',
                            ),
                          ),
                        ),
                    ] else ...[
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'Locataires destinataires * (${locatairesNotificationIds.length} sélectionné(s))',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      const SizedBox(height: 4),
                      if (locatairesCibles
                          .where((row) => row['archive'] != true)
                          .isEmpty)
                        const Align(
                          alignment: Alignment.centerLeft,
                          child: Text('Aucun locataire actif disponible.'),
                        )
                      else
                        Container(
                          height: 176,
                          decoration: BoxDecoration(
                            border: Border.all(color: const Color(0xFFD1D5DB)),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: ListView(
                            children: [
                              for (final locataire in locatairesCibles.where(
                                (row) => row['archive'] != true,
                              ))
                                CheckboxListTile(
                                  dense: true,
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                  ),
                                  value: locatairesNotificationIds.contains(
                                    locataire['id']?.toString(),
                                  ),
                                  title: Text(
                                    '${locataire['prenom'] ?? ''} ${locataire['nom'] ?? ''}'
                                        .trim(),
                                    softWrap: true,
                                  ),
                                  onChanged: saving
                                      ? null
                                      : (selected) => refresh(() {
                                          final id = locataire['id']
                                              ?.toString();
                                          if (id == null) return;
                                          if (selected == true) {
                                            locatairesNotificationIds.add(id);
                                          } else {
                                            locatairesNotificationIds.remove(
                                              id,
                                            );
                                          }
                                        }),
                                ),
                            ],
                          ),
                        ),
                    ],
                    const SizedBox(height: 10),
                  ],
                  TextButton.icon(
                    onPressed: saving
                        ? null
                        : () async {
                            final selection = await FilePicker.pickFiles(
                              type: FileType.custom,
                              allowedExtensions: const [
                                'pdf',
                                'jpg',
                                'jpeg',
                                'png',
                                'webp',
                              ],
                            );
                            if (selection.isEmpty) return;
                            final choisi = selection.first;
                            final bytes = await choisi.readAsBytes();
                            if (!dialogContext.mounted) return;
                            refresh(() {
                              fichier = choisi;
                              contenu = bytes;
                              chemin = null;
                              ownerTeleversement = null;
                            });
                          },
                    icon: const Icon(Icons.attach_file),
                    label: Text(
                      fichier?.name ?? 'Importer un document (facultatif)',
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving
                  ? null
                  : () => Navigator.pop(dialogContext, false),
              child: const Text('ANNULER'),
            ),
            FilledButton(
              onPressed: saving
                  ? null
                  : () async {
                      if (libelle.text.trim().isEmpty) {
                        refresh(() => erreur = 'Le libellé est obligatoire.');
                        return;
                      }
                      if (categorie == 'NOTIFICATION') {
                        if (chargementDestinataires) {
                          refresh(
                            () => erreur =
                                'Attendez le chargement des destinataires.',
                          );
                          return;
                        }
                        if (typeNotification == 'LOCATAIRE' &&
                            locatairesNotificationIds.isEmpty) {
                          refresh(
                            () =>
                                erreur = 'Sélectionnez au moins un locataire.',
                          );
                          return;
                        }
                        if (typeNotification == 'GLOBALE') {
                          final logementsIds = logementsCibles
                              .where(
                                (row) =>
                                    row['immeuble_id']?.toString() ==
                                        immeubleNotificationId &&
                                    row['archive'] != true,
                              )
                              .map((row) => row['id']?.toString())
                              .whereType<String>()
                              .toSet();
                          final destinataires = locatairesCibles.where(
                            (row) =>
                                row['archive'] != true &&
                                row['date_sortie'] == null &&
                                logementsIds.contains(
                                  row['logement_id']?.toString(),
                                ),
                          );
                          if (immeubleNotificationId == null ||
                              destinataires.isEmpty) {
                            refresh(
                              () => erreur =
                                  'Choisissez un immeuble qui contient au moins un locataire actif.',
                            );
                            return;
                          }
                        }
                      }
                      await _soumettreFormulaireDialogue(
                        dialogContext: dialogContext,
                        refresh: refresh,
                        setSaving: (value) => saving = value,
                        setError: (value) => erreur = value,
                        action: () async {
                          if (fichier != null &&
                              contenu != null &&
                              (chemin == null ||
                                  ownerTeleversement != ownerId)) {
                            final extension =
                                fichier!.extension?.toLowerCase() ?? 'pdf';
                            chemin = await Supa.televerserDocumentImmobilier(
                              proprietaireId: ownerId,
                              nomFichier: fichier!.name,
                              contenu: contenu!,
                              typeContenu: switch (extension) {
                                'png' => 'image/png',
                                'webp' => 'image/webp',
                                'jpg' || 'jpeg' => 'image/jpeg',
                                _ => 'application/pdf',
                              },
                            );
                            ownerTeleversement = ownerId;
                          }
                          await Supa.creerAnnonceImmobilier(
                            proprietaireId: ownerId,
                            categorie: categorie,
                            libelle: libelle.text,
                            description: description.text,
                            documentPath: chemin,
                            typeNotification: categorie == 'NOTIFICATION'
                                ? typeNotification
                                : null,
                            immeubleNotificationId:
                                typeNotification == 'GLOBALE'
                                ? immeubleNotificationId
                                : null,
                            locatairesNotificationIds:
                                typeNotification == 'LOCATAIRE'
                                ? locatairesNotificationIds.toList()
                                : const [],
                          );
                        },
                      );
                    },
              child: saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('ENREGISTRER'),
            ),
          ],
        ),
      ),
    );
    if (ok == true && mounted) {
      await _charger(afficherChargement: false);
      if (mounted && !_gestionnaire) _message('Élément enregistré.');
    }
    libelle.dispose();
    description.dispose();
  }

  Widget _titreSection(
    String titre,
    String sousTitre, {
    Widget? action,
  }) => LayoutBuilder(
    builder: (context, constraints) {
      final titreEtSousTitre = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            titre,
            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 3),
          Text(sousTitre, style: const TextStyle(color: Color(0xFF6B7280))),
        ],
      );

      if (constraints.maxWidth < 680) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            titreEtSousTitre,
            if (action != null) ...[
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: constraints.maxWidth),
                  child: action,
                ),
              ),
            ],
          ],
        );
      }

      return Row(
        children: [
          Expanded(child: titreEtSousTitre),
          if (action != null) action,
        ],
      );
    },
  );

  Widget _carteStat({
    required String titre,
    required String valeur,
    required IconData icone,
    Color couleur = rougeC,
    String? detail,
    VoidCallback? onTap,
  }) => Card(
    elevation: 0,
    color: Colors.white,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
      side: const BorderSide(color: Color(0xFFE5E7EB)),
    ),
    child: InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icone, color: couleur),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    titre,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              valeur,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900),
            ),
            if (detail != null) ...[
              const SizedBox(height: 3),
              Text(
                detail,
                style: const TextStyle(fontSize: 12, color: Color(0xFF6B7280)),
              ),
            ],
          ],
        ),
      ),
    ),
  );

  Widget _grilleCartes(List<Widget> cartes) => LayoutBuilder(
    builder: (context, constraints) {
      final colonnes = constraints.maxWidth >= 1000
          ? 4
          : constraints.maxWidth >= 600
          ? 2
          : 1;
      final largeur = (constraints.maxWidth - (colonnes - 1) * 10) / colonnes;
      // Conserver les proportions habituelles, mais laisser grandir les cartes
      // dont le titre ou le montant tient sur plusieurs lignes.
      return Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          for (final carte in cartes)
            ConstrainedBox(
              constraints: BoxConstraints(
                minWidth: largeur,
                maxWidth: largeur,
                minHeight: largeur / (colonnes == 1 ? 3.1 : 2.2),
              ),
              child: carte,
            ),
        ],
      );
    },
  );

  Widget _dashboard() {
    final occupes = _logementsActifs
        .where((e) => _statutLogementAffiche(e) == 'OCCUPE')
        .length;
    final disponibles = _logementsActifs
        .where((e) => _statutLogementAffiche(e) == 'DISPONIBLE')
        .length;
    final enMaintenance = _logementsActifs
        .where((e) => e['statut'] == 'MAINTENANCE')
        .length;
    final locatairesDashboard = _locatairesDashboard;
    final idsLocataires = locatairesDashboard
        .map((e) => e['id']?.toString())
        .whereType<String>()
        .toSet();
    final resumeGestionnaireBrut = _resumeGestionnaire
        .where((e) => idsLocataires.contains(e['locataire_id']?.toString()))
        .toList();
    final resumeGestionnaire = resumeGestionnaireBrut.map((row) {
      final statutContrat = _statutContratLocataire(
        row['locataire_id']?.toString(),
      );
      return statutContrat == 'CONTRAT_ACTIF'
          ? row
          : {...row, 'statut': statutContrat};
    }).toList();
    final echeancesEnRetard = _echeancesEnRetard
        .where((e) => idsLocataires.contains(e['locataire_id']?.toString()))
        .toList();
    final retards = _gestionnaire
        ? resumeGestionnaireBrut.where((e) => e['statut'] == 'RETARD').length
        : echeancesEnRetard.map((e) => e['locataire_id']).toSet().length;
    final echeancesDashboard = _echeancesActives;
    final regle = _gestionnaire
        ? resumeGestionnaire.where((e) => e['statut'] == 'EN_REGLE').length
        : locatairesDashboard.where((locataire) {
            final id = locataire['id']?.toString();
            return _statutContratLocataire(id) == 'CONTRAT_ACTIF' &&
                !echeancesEnRetard.any(
                  (e) => e['locataire_id']?.toString() == id,
                );
          }).length;
    final prochainesBrutes = _gestionnaire
        ? resumeGestionnaire
        : construireSituationLocataires(locatairesDashboard, echeancesEnRetard);
    final prochaines = prochainesBrutes.map((row) {
      final statutContrat = _statutContratLocataire(
        row['locataire_id']?.toString() ?? row['id']?.toString(),
      );
      return statutContrat == 'CONTRAT_ACTIF'
          ? row
          : {...row, 'statut': statutContrat};
    }).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _titreSection(
          'Tableau de bord immobilier',
          _gestionnaire
              ? 'Occupation et situation des locataires'
              : 'Gestion locative, paiements et suivi des contrats',
          action: Wrap(
            spacing: 8,
            children: [
              if (_peutCreerDossierLocatif)
                OutlinedButton.icon(
                  onPressed: _nouveauLocataire,
                  icon: const Icon(Icons.person_add_alt_1),
                  label: const Text('NOUVEAU LOCATAIRE'),
                ),
              if (_peutCreerDossierLocatif)
                FilledButton.icon(
                  onPressed: _enregistrerPaiement,
                  icon: const Icon(Icons.payments_outlined),
                  label: const Text('ENREGISTRER UN PAIEMENT'),
                ),
              if (_gestionnaire)
                OutlinedButton.icon(
                  onPressed: _nouvelleDepense,
                  icon: const Icon(Icons.build_outlined),
                  label: const Text('NOUVELLE DÉPENSE'),
                ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if ((_proprietaire || _administrateur) &&
            (_actionsEnAttente.isNotEmpty || _recusEnAttente.isNotEmpty)) ...[
          _panneauActionsEnAttente(),
          const SizedBox(height: 12),
        ],
        if (_gestionnaire)
          _grilleCartes([
            _carteStat(
              titre: 'Logements',
              valeur: '${_logementsActifs.length}',
              icone: Icons.apartment,
              couleur: bleuNuit,
              onTap: () => setState(() => _section = 'Immeubles et logements'),
            ),
            _carteStat(
              titre: 'Occupés',
              valeur: '$occupes',
              icone: Icons.key,
              couleur: const Color(0xFF2563EB),
              onTap: () => setState(() => _section = 'Immeubles et logements'),
            ),
            _carteStat(
              titre: 'En règle',
              valeur: '$regle',
              icone: Icons.check_circle,
              couleur: const Color(0xFF16A34A),
              onTap: () => setState(() => _section = 'Locataires'),
            ),
            _carteStat(
              titre: 'En retard',
              valeur: '$retards',
              icone: Icons.warning_amber,
              couleur: const Color(0xFFDC2626),
              onTap: () => setState(() => _section = 'Locataires'),
            ),
            _carteStat(
              titre: 'Logements désactivés',
              valeur: '${_logementsDesactives.length}',
              icone: Icons.pause_circle_outline,
              couleur: const Color(0xFF6B7280),
              onTap: () => setState(() {
                _section = 'Immeubles et logements';
                _filtreStatutLogement = 'DESACTIVES';
              }),
            ),
          ])
        else ...[
          _grilleCartes([
            _carteStat(
              titre: 'Logements',
              valeur: '${_logementsActifs.length}',
              icone: Icons.apartment,
              couleur: bleuNuit,
              detail:
                  '$disponibles disponibles · $enMaintenance en maintenance',
            ),
            _carteStat(
              titre: 'Occupés',
              valeur: '$occupes',
              icone: Icons.key,
              couleur: const Color(0xFF2563EB),
              detail:
                  '${_pourcentage(occupes, _logementsActifs.length)} % d’occupation',
            ),
            _carteStat(
              titre: 'En règle',
              valeur: '$regle',
              icone: Icons.check_circle,
              couleur: const Color(0xFF16A34A),
            ),
            _carteStat(
              titre: 'En retard',
              valeur: '$retards',
              icone: Icons.warning_amber,
              couleur: const Color(0xFFDC2626),
            ),
            _carteStat(
              titre: 'Logements désactivés',
              valeur: '${_logementsDesactives.length}',
              icone: Icons.pause_circle_outline,
              couleur: const Color(0xFF6B7280),
              onTap: () => setState(() {
                _section = 'Immeubles et logements';
                _filtreStatutLogement = 'DESACTIVES';
              }),
            ),
          ]),
          const SizedBox(height: 10),
          _grilleCartes([
            _carteStat(
              titre: 'Loyers attendus',
              valeur:
                  '${_montant(echeancesDashboard.fold<int>(0, (s, e) => s + _nombre(e['montant_attendu'])))} FCFA',
              icone: Icons.request_quote,
              couleur: const Color(0xFF2563EB),
            ),
            _carteStat(
              titre: 'Encaissements nets',
              valeur:
                  '${_montant(_totalEncaisse - _paiements.where((p) => p['nature'] == 'REMBOURSEMENT').fold<int>(0, (s, p) => s + _nombre(p['montant'])))} FCFA',
              icone: Icons.savings,
              couleur: const Color(0xFF16A34A),
            ),
            _carteStat(
              titre: 'Factures impayées',
              valeur:
                  '${_montant(_facturesActives.fold<int>(0, (s, f) => s + _nombre(f['montant_restant'])))} FCFA',
              icone: Icons.receipt_long,
              couleur: const Color(0xFFD97706),
            ),
            _carteStat(
              titre: 'Dépenses',
              valeur: '${_montant(_totalDepenses)} FCFA',
              icone: Icons.money_off,
              couleur: const Color(0xFFDC2626),
            ),
          ]),
        ],
        const SizedBox(height: 18),
        if (_peutGerer) ...[_resumeFinancier(), const SizedBox(height: 14)],
        _situationLocataires(prochaines),
      ],
    );
  }

  double _pourcentage(int valeur, int total) =>
      total == 0 ? 0 : valeur / total * 100;

  Widget _resumeFinancier() {
    final loyersAttendus = _echeancesActives.fold<int>(
      0,
      (s, e) => s + _nombre(e['montant_attendu']),
    );
    final loyersEncaisses = _paiements
        .where((p) => p['nature'] == 'LOYER' && p['sens'] == 'ENTREE')
        .fold<int>(0, (s, p) => s + _nombre(p['montant']));
    final loyersRestants = _echeancesActives.fold<int>(
      0,
      (s, e) => s + _nombre(e['montant_restant']),
    );
    final loyersRetard = _echeancesEnRetard.fold<int>(
      0,
      (s, e) => s + _nombre(e['montant_restant']),
    );
    final brut = _paiements
        .where((p) => p['sens'] == 'ENTREE' && p['nature'] != 'CAUTION')
        .fold<int>(0, (s, p) => s + _nombre(p['montant']));
    final remboursements = _paiements
        .where((p) => p['nature'] == 'REMBOURSEMENT')
        .fold<int>(0, (s, p) => s + _nombre(p['montant']));
    final net = brut - remboursements - _totalDepenses;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Situation financière',
            style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 18,
            runSpacing: 8,
            children: [
              _texteResume(
                'Loyers encaissés',
                '${_montant(loyersEncaisses)} FCFA',
              ),
              _texteResume(
                'Loyers restant',
                '${_montant(loyersRestants)} FCFA',
              ),
              _texteResume(
                'Loyers en retard',
                '${_montant(loyersRetard)} FCFA',
              ),
              _texteResume('Revenus bruts', '${_montant(brut)} FCFA'),
              _texteResume(
                'Remboursements',
                '${_montant(remboursements)} FCFA',
              ),
              _texteResume('Bénéfice net', '${_montant(net)} FCFA'),
            ],
          ),
          const SizedBox(height: 12),
          _barreComparaison(
            'Loyers attendus / encaissés',
            loyersEncaisses,
            loyersAttendus,
            const Color(0xFF16A34A),
          ),
          _barreComparaison(
            'Loyers restant dû',
            loyersRestants,
            loyersAttendus,
            const Color(0xFFD97706),
          ),
        ],
      ),
    );
  }

  Widget _texteResume(String titre, String valeur) => SizedBox(
    width: 180,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          titre,
          style: const TextStyle(color: Color(0xFF6B7280), fontSize: 12),
        ),
        Text(valeur, style: const TextStyle(fontWeight: FontWeight.w800)),
      ],
    ),
  );

  Widget _barreComparaison(String titre, int valeur, int total, Color couleur) {
    final ratio = total <= 0 ? 0.0 : (valeur / total).clamp(0.0, 1.0);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: LayoutBuilder(
        builder: (context, constraints) => Row(
          children: [
            SizedBox(
              width: (constraints.maxWidth * .48).clamp(0.0, 200.0),
              child: Text(titre, style: const TextStyle(fontSize: 12)),
            ),
            Expanded(
              child: LinearProgressIndicator(
                value: ratio,
                minHeight: 8,
                color: couleur,
                backgroundColor: couleur.withValues(alpha: .12),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '${(ratio * 100).toStringAsFixed(1)} %',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ],
        ),
      ),
    );
  }

  Widget _situationLocataires(List<Map<String, dynamic>> lignes) {
    final visibles = lignes.take(12).toList();
    final liste = Column(
      children: [for (final row in visibles) _ligneSituation(row)],
    );
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Situation des locataires',
                  style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
                ),
              ),
              TextButton(
                onPressed: () => setState(() => _section = 'Locataires'),
                child: const Text('Voir tout'),
              ),
            ],
          ),
          if (visibles.isEmpty)
            const Padding(
              padding: EdgeInsets.all(18),
              child: Text(
                'Aucun locataire enregistré.',
                textAlign: TextAlign.center,
              ),
            )
          else if (visibles.length > 6)
            SizedBox(
              height: 360,
              child: Scrollbar(
                controller: _situationLocatairesScrollController,
                thumbVisibility: true,
                interactive: true,
                child: SingleChildScrollView(
                  controller: _situationLocatairesScrollController,
                  child: liste,
                ),
              ),
            )
          else
            liste,
        ],
      ),
    );
  }

  Widget _panneauActionsEnAttente() {
    final rows = Column(
      children: [
        for (final action in _actionsEnAttente)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(
              Icons.pending_actions,
              color: Color(0xFFB45309),
            ),
            title: Text(action['titre']?.toString() ?? 'Action immobilière'),
            subtitle: Text(
              '${action['details'] ?? ''}'
              '${_resumeDestinatairesNotificationAction(action).isEmpty ? '' : ' · ${_resumeDestinatairesNotificationAction(action)}'}'
              ' · ${_dateHeureCameroun(action['soumise_le'])}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (_peutSupprimerDemandeImmobiliere(action))
                  IconButton(
                    tooltip: 'Supprimer la demande',
                    icon: const Icon(Icons.delete_outline, size: 18),
                    onPressed: () => _supprimerDemandeImmobiliere(action),
                  ),
                TextButton(
                  onPressed: () => _ouvrirActionImmobilier(action),
                  child: const Text('Ouvrir'),
                ),
              ],
            ),
          ),
        for (final recu in _recusEnAttente)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(
              Icons.receipt_long_outlined,
              color: Color(0xFFB45309),
            ),
            title: Text('Reçu ${recu['reference'] ?? ''} · à valider'),
            subtitle: Text(
              '${_nomLocataireRecu(recu)} · ${recu['description'] ?? ''}',
              softWrap: true,
            ),
            trailing: TextButton(
              onPressed: () => _ouvrirRecuEnAttente(recu),
              child: const Text('Ouvrir'),
            ),
          ),
      ],
    );
    final total = _actionsEnAttente.length + _recusEnAttente.length;
    return _panneau(
      titre: 'Actions du gestionnaire à valider',
      sousTitre: '$total demande(s) en attente',
      contenu: total > 4
          ? SizedBox(
              height: 320,
              child: Scrollbar(
                thumbVisibility: true,
                interactive: true,
                child: SingleChildScrollView(child: rows),
              ),
            )
          : rows,
    );
  }

  String _nomLocataireRecu(Map<String, dynamic> recu) {
    final locataire = _chercher(
      _locataires,
      (row) => row['id']?.toString() == recu['locataire_id']?.toString(),
    );
    return '${locataire?['prenom'] ?? ''} ${locataire?['nom'] ?? ''}'.trim();
  }

  String _resumeDestinatairesNotificationAction(Map<String, dynamic> action) {
    if (action['type_action'] != 'ANNONCE_CREER' || action['donnees'] is! Map) {
      return '';
    }
    final donnees = Map<String, dynamic>.from(action['donnees'] as Map);
    if (donnees['categorie'] != 'NOTIFICATION') return '';
    if (donnees['type_notification'] == 'GLOBALE') {
      final immeubleId = donnees['immeuble_id']?.toString();
      final immeuble = _chercher(
        _immeubles,
        (row) => row['id']?.toString() == immeubleId,
      );
      final logementsIds = _logements
          .where(
            (row) =>
                row['immeuble_id']?.toString() == immeubleId &&
                row['archive'] != true,
          )
          .map((row) => row['id']?.toString())
          .whereType<String>()
          .toSet();
      final nombre = _locataires
          .where(
            (row) =>
                row['archive'] != true &&
                row['date_sortie'] == null &&
                logementsIds.contains(row['logement_id']?.toString()),
          )
          .length;
      return 'Globale · ${immeuble?['nom'] ?? 'Immeuble'} · $nombre locataire(s)';
    }
    final ids = donnees['locataire_ids'];
    final nombre = ids is List ? ids.length : 0;
    return 'Locataire(s) sélectionné(s) · $nombre profil(s)';
  }

  Future<void> _ouvrirRecuEnAttente(Map<String, dynamic> recu) async {
    final locataire = _chercher(
      _locataires,
      (row) => row['id']?.toString() == recu['locataire_id']?.toString(),
    );
    if (locataire == null) {
      _message('Le profil locataire du reçu est introuvable.');
      return;
    }
    setState(() {
      _section = 'Locataires';
      _profilLocataireEtendu = true;
      _profilLocataireEtenduSession = true;
    });
    await _selectionnerLocataire(locataire);
    if (!mounted) return;
    setState(() {
      _profilLocataireEtendu = true;
      _profilLocataireEtenduSession = true;
      _ongletProfilLocataire = 'Reçus';
      _contratProfilOuvertId = 'recu:${recu['id']}';
    });
    if (_immobilierScrollController.hasClients) {
      await _immobilierScrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOutCubic,
      );
    }
  }

  Future<void> _ouvrirActionImmobilier(Map<String, dynamic> action) async {
    if (!_proprietaire && !_administrateur && !_gestionnaire) return;
    final type = action['type_action']?.toString() ?? '';
    final donnees = action['donnees'] is Map
        ? Map<String, dynamic>.from(action['donnees'] as Map)
        : <String, dynamic>{};
    var locataireId = donnees['locataire_id']?.toString();
    final contratId = donnees['contrat_id']?.toString();
    if ((locataireId == null || locataireId.isEmpty) && contratId != null) {
      locataireId = _chercher(
        _contrats,
        (contrat) => contrat['id']?.toString() == contratId,
      )?['locataire_id']?.toString();
    }
    final locataire = _chercher(
      _locataires,
      (row) => row['id']?.toString() == locataireId,
    );
    setState(() {
      _actionSelectionneeId = action['id']?.toString();
      _actionDocumentOuvertPath = null;
      _actionErreur = null;
      _actionMotifRefusController.clear();
      _section = type.startsWith('IMMEUBLE_') || type.startsWith('LOGEMENT_')
          ? 'Immeubles et logements'
          : type.startsWith('LOCATAIRE_') ||
                type.startsWith('CONTRAT_') ||
                type.startsWith('FACTURE_')
          ? 'Locataires'
          : 'Tableau de bord immobilier';
      if (locataire == null) {
        _locataireSelectionneId = null;
        _profilLocataireEtendu = false;
        _profilLocataireEtenduSession = false;
      }
    });
    if (locataire != null) {
      await _selectionnerLocataire(locataire);
      if (mounted) {
        setState(() {
          _profilLocataireEtendu = true;
          _profilLocataireEtenduSession = true;
          _ongletProfilLocataire = type.startsWith('CONTRAT_')
              ? 'Contrats'
              : type.startsWith('FACTURE_')
              ? 'Factures et charges'
              : 'Historique';
        });
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _immobilierScrollController.hasClients) {
        unawaited(
          _immobilierScrollController.animateTo(
            0,
            duration: const Duration(milliseconds: 350),
            curve: Curves.easeOutCubic,
          ),
        );
      }
    });
  }

  Future<void> _deciderActionImmobilier(
    Map<String, dynamic> action, {
    required bool accepter,
  }) async {
    final actionId = action['id']?.toString();
    if (actionId == null || _actionDecisionEnCoursId != null) return;
    final estCloture = action['type_action'] == 'LOCATAIRE_CLOTURER';
    final montant = estCloture ? 0 : null;
    setState(() {
      _actionDecisionEnCoursId = actionId;
      _actionErreur = null;
    });
    try {
      await Supa.traiterActionImmobilierGestionnaire(
        actionId: actionId,
        accepter: accepter,
        motif: _actionMotifRefusController.text.trim(),
        montantRemboursementCaution: montant,
        modificationLocataire: action['type_action'] == 'LOCATAIRE_MODIFIER',
      );
      await _charger(afficherChargement: false);
      if (mounted) {
        if (accepter) setState(() => _actionSelectionneeId = null);
        _message('Décision enregistrée.');
      }
    } catch (error) {
      if (mounted) setState(() => _actionErreur = texteErreur(error));
    } finally {
      if (mounted) setState(() => _actionDecisionEnCoursId = null);
    }
  }

  Widget _commandesDecisionAction(
    Map<String, dynamic> action, {
    required bool enAttente,
  }) {
    if (!enAttente || !(_proprietaire || _administrateur)) {
      return const SizedBox.shrink();
    }
    final actionId = action['id']?.toString();
    final enCoursDecision = _actionDecisionEnCoursId == actionId;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _actionMotifRefusController,
          maxLines: 2,
          scrollPadding: const EdgeInsets.only(top: 24, bottom: 180),
          decoration: const InputDecoration(
            labelText: 'Motif si rejet (facultatif)',
            border: OutlineInputBorder(),
          ),
        ),
        if (_actionErreur != null) ...[
          const SizedBox(height: 6),
          Text(
            _actionErreur!,
            style: const TextStyle(color: Color(0xFFB42318)),
          ),
        ],
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: enCoursDecision
                  ? null
                  : () => _deciderActionImmobilier(action, accepter: false),
              icon: const Icon(Icons.close),
              label: const Text('Rejeter'),
            ),
            FilledButton.icon(
              onPressed: enCoursDecision
                  ? null
                  : () => _deciderActionImmobilier(action, accepter: true),
              icon: enCoursDecision
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.check),
              label: const Text('Valider'),
            ),
          ],
        ),
      ],
    );
  }

  bool _peutCorrigerActionRejetee(Map<String, dynamic> action) {
    if (action['statut'] != 'REFUSEE' || !_peutModifierDossiers) return false;
    return const {
      'LOCATAIRE_CREER',
      'CONTRAT_CREER',
      'CONTRAT_INITIAL',
      'CONTRAT_PROLONGER',
      'CONTRAT_MODIFIER',
      'FACTURE_CREER',
      'FACTURE_RECURRENTE_CREER',
    }.contains(action['type_action']);
  }

  Future<void> _corrigerActionRejetee(Map<String, dynamic> action) async {
    if (!_peutCorrigerActionRejetee(action)) return;
    final type = action['type_action']?.toString() ?? '';
    final donnees = action['donnees'] is Map
        ? Map<String, dynamic>.from(action['donnees'] as Map)
        : <String, dynamic>{};
    final tenantId = donnees['locataire_id']?.toString();
    final tenant = _chercher(
      _locataires,
      (row) => row['id']?.toString() == tenantId,
    );
    switch (type) {
      case 'LOCATAIRE_CREER':
        await _nouveauLocataire(actionExistante: action);
      case 'CONTRAT_INITIAL':
        if (tenant == null) {
          _message('Le locataire de cette demande est introuvable.');
          return;
        }
        await _nouveauContrat(tenant, actionExistante: action);
      case 'CONTRAT_CREER':
        await _modifierDemandeContratAncien(action);
      case 'CONTRAT_PROLONGER':
        final precedent = _chercher(
          _contrats,
          (row) =>
              row['id']?.toString() ==
              donnees['contrat_precedent_id']?.toString(),
        );
        if (precedent == null) {
          _message('Le contrat précédent de cette demande est introuvable.');
          return;
        }
        await _prolongerContratImmobilier(precedent, actionExistante: action);
      case 'CONTRAT_MODIFIER':
        final contrat = _chercher(
          _contrats,
          (row) => row['id']?.toString() == donnees['contrat_id']?.toString(),
        );
        if (contrat == null) {
          _message('Le contrat à corriger est introuvable.');
          return;
        }
        await _modifierContrat(contrat, actionExistante: action);
      case 'FACTURE_CREER':
      case 'FACTURE_RECURRENTE_CREER':
        if (tenant == null) {
          _message('Le locataire de cette facture est introuvable.');
          return;
        }
        await _nouvelleFacture(
          locataireInitial: tenant,
          actionExistante: action,
        );
      default:
        return;
    }

    if (!_proprietaire && !_administrateur) return;
    final actionId = action['id']?.toString();
    if (actionId == null) return;
    await _charger(afficherChargement: false);
    final actionSoumise = _chercher(
      _actionsImmobilier,
      (row) =>
          row['id']?.toString() == actionId &&
          row['statut'] == 'EN_ATTENTE_PROPRIETAIRE',
    );
    if (actionSoumise != null && mounted) {
      await _deciderActionImmobilier(actionSoumise, accepter: true);
    }
  }

  Widget _comparaisonDonneesRejetees(
    Map<String, dynamic> action,
    Map<String, dynamic> donneesActuelles, {
    required bool afficher,
  }) {
    final anciennesBrutes = action['donnees_rejetees'];
    if (!afficher || anciennesBrutes is! Map) {
      return const SizedBox.shrink();
    }
    final anciennes = Map<String, dynamic>.from(anciennesBrutes);
    const libelles = <String, String>{
      'date_debut': 'Date de début',
      'date_fin': 'Date de fin',
      'premiere_echeance': 'Première échéance',
      'loyer_mensuel': 'Loyer mensuel',
      'montant_caution': 'Montant de la caution',
      'montant_verse': 'Montant versé',
      'frequence': 'Fréquence',
      'mode_paiement': 'Mode de paiement',
      'date_versement': 'Date de versement',
      'reference_versement': 'Référence de versement',
      'versement_confirme': 'Versement confirmé',
      'index_eau': 'Index eau',
      'index_electricite': 'Index électricité',
      'document_path': 'Document',
      'justificatif_path': 'Justificatif',
    };
    final champs = libelles.keys
        .where(
          (cle) =>
              anciennes[cle]?.toString() != donneesActuelles[cle]?.toString(),
        )
        .toList();
    if (champs.isEmpty) return const SizedBox.shrink();

    String valeur(String cle, dynamic brut) {
      if (brut == null || brut.toString().trim().isEmpty) return '—';
      if (cle == 'versement_confirme') return brut == true ? 'Oui' : 'Non';
      if (cle.startsWith('date_') || cle == 'premiere_echeance') {
        return _jour(brut);
      }
      if (const {
        'loyer_mensuel',
        'montant_caution',
        'montant_verse',
      }.contains(cle)) {
        return '${_montant(brut)} FCFA';
      }
      if (cle.endsWith('_path')) return brut.toString().split('/').last;
      return brut.toString();
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF7ED),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFFDBA74)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Modifications depuis le rejet',
            style: TextStyle(
              color: Color(0xFF9A3412),
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 8),
          for (final cle in champs) ...[
            Padding(
              padding: const EdgeInsets.only(top: 6, bottom: 4),
              child: Text(
                libelles[cle]!,
                style: const TextStyle(
                  color: Color(0xFF475569),
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _carteComparaisonAction(
                    titre: 'Valeur rejetée',
                    valeur: valeur(cle, anciennes[cle]),
                    couleur: const Color(0xFFB42318),
                    fond: const Color(0xFFFEF2F2),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _carteComparaisonAction(
                    titre: 'Nouvelle valeur',
                    valeur: valeur(cle, donneesActuelles[cle]),
                    couleur: const Color(0xFF15803D),
                    fond: const Color(0xFFF0FDF4),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _carteComparaisonAction({
    required String titre,
    required String valeur,
    required Color couleur,
    required Color fond,
  }) => Container(
    padding: const EdgeInsets.all(8),
    decoration: BoxDecoration(
      color: fond,
      borderRadius: BorderRadius.circular(8),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          titre,
          style: TextStyle(
            color: couleur,
            fontSize: 10,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 3),
        Text(valeur, style: const TextStyle(fontSize: 12)),
      ],
    ),
  );

  Widget _panneauActionImmobilierSelectionnee() {
    const muted = Color(0xFF64748B);
    final action = _actionsImmobilier
        .where((row) => row['id']?.toString() == _actionSelectionneeId)
        .firstOrNull;
    if (action == null || !_peutModifierDossiers) {
      return const SizedBox.shrink();
    }
    final type = action['type_action']?.toString() ?? '';
    final donnees = action['donnees'] is Map
        ? Map<String, dynamic>.from(action['donnees'] as Map)
        : <String, dynamic>{};
    final statut = action['statut']?.toString();
    final enAttente = statut == 'EN_ATTENTE_PROPRIETAIRE';
    final documents = donnees.entries
        .where(
          (entry) =>
              entry.key.toLowerCase().contains('path') &&
              entry.value?.toString().trim().isNotEmpty == true,
        )
        .toList();
    final champs = donnees.entries
        .where(
          (entry) =>
              entry.value != null &&
              entry.value.toString().trim().isNotEmpty &&
              !entry.key.toLowerCase().contains('path') &&
              !entry.key.toLowerCase().endsWith('_id'),
        )
        .toList();
    const libellesChamps = <String, String>{
      'nom': 'Nom',
      'prenom': 'Prénom',
      'telephone': 'Téléphone',
      'whatsapp': 'WhatsApp',
      'email': 'Courriel',
      'date_entree': 'Date d’entrée',
      'date_delivrance_carte': 'Date de délivrance',
      'lieu_delivrance_carte': 'Lieu de délivrance',
      'numero_carte_identite': 'Numéro de carte d’identité',
      'lieu_travail': 'Lieu de travail',
      'fonction': 'Fonction',
    };
    String libelleChamp(String cle) {
      final connu = libellesChamps[cle];
      if (connu != null) return connu;
      final brut = cle.replaceAll('_', ' ');
      return brut.isEmpty
          ? cle
          : '${brut[0].toUpperCase()}${brut.substring(1)}';
    }

    String valeurChamp(MapEntry<String, dynamic> champ) {
      final valeur = champ.value;
      if (valeur is bool) return valeur ? 'Oui' : 'Non';
      if (champ.key.startsWith('date_')) return _jour(valeur);
      return valeur.toString();
    }

    String resumeAction() {
      var resume = action['details']?.toString().trim() ?? '';
      for (final logement in _logements) {
        final id = logement['id']?.toString();
        if (id == null || id.isEmpty || !resume.contains(id)) continue;
        final reference = logement['reference']?.toString().trim();
        final nom = logement['nom']?.toString().trim();
        final libelle = nom != null && nom.isNotEmpty
            ? nom
            : reference != null && reference.isNotEmpty
            ? reference
            : 'Logement';
        resume = resume.replaceAll(id, libelle);
      }
      return resume;
    }

    if (type == 'CONTRAT_INITIAL') {
      return _panneauContratInitial(
        action: action,
        donnees: donnees,
        documents: documents,
        statut: statut,
        enAttente: enAttente,
      );
    }
    return _panneau(
      titre: action['titre']?.toString() ?? 'Demande immobilière',
      sousTitre: resumeAction(),
      action: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_peutCorrigerActionRejetee(action))
            IconButton(
              tooltip: 'Corriger cette demande',
              onPressed: () => _corrigerActionRejetee(action),
              icon: const Icon(Icons.edit_outlined),
            ),
          IconButton(
            tooltip: 'Fermer la demande',
            onPressed: () => setState(() {
              _actionSelectionneeId = null;
              _actionDocumentOuvertPath = null;
              _actionErreur = null;
            }),
            icon: const Icon(Icons.close),
          ),
        ],
      ),
      contenu: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              _badgeStatutActionImmobilier(statut),
              const SizedBox(width: 10),
              const Icon(Icons.schedule_outlined, size: 15, color: muted),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  'Soumise le ${_dateHeureCameroun(action['soumise_le'])}',
                  style: const TextStyle(color: muted, fontSize: 12),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          _commandesDecisionAction(action, enAttente: enAttente),
          if (enAttente && (_proprietaire || _administrateur))
            const SizedBox(height: 12),
          if (champs.isNotEmpty)
            Container(
              padding: const EdgeInsets.all(13),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.badge_outlined,
                        color: Color(0xFF5B4BA1),
                        size: 18,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        type.startsWith('LOCATAIRE_')
                            ? 'Informations du locataire'
                            : type.startsWith('FACTURE_')
                            ? 'Informations de la facture'
                            : 'Détails de la demande',
                        style: const TextStyle(
                          color: Color(0xFF0F172A),
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  LayoutBuilder(
                    builder: (context, contraintes) {
                      final colonnes = contraintes.maxWidth >= 680
                          ? 3
                          : contraintes.maxWidth >= 420
                          ? 2
                          : 1;
                      final largeur =
                          (contraintes.maxWidth - 10 * (colonnes - 1)) /
                          colonnes;
                      return Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          for (final champ in champs)
                            SizedBox(
                              width: largeur,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 11,
                                  vertical: 9,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(9),
                                  border: Border.all(
                                    color: const Color(0xFFE2E8F0),
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      libelleChamp(champ.key),
                                      style: const TextStyle(
                                        color: Color(0xFF64748B),
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      valeurChamp(champ),
                                      maxLines: 3,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Color(0xFF0F172A),
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
          if (type.startsWith('CONTRAT_'))
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: _comparaisonDonneesRejetees(
                action,
                donnees,
                afficher: enAttente || statut == 'REFUSEE',
              ),
            ),
          for (final document in documents) ...[
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: () => setState(() {
                  final path = document.value.toString();
                  _actionDocumentOuvertPath = _actionDocumentOuvertPath == path
                      ? null
                      : path;
                }),
                icon: const Icon(Icons.menu_book_outlined),
                label: Text(
                  '${_actionDocumentOuvertPath == document.value.toString() ? 'Fermer' : 'Lire'} ${document.key.replaceAll('_path', '').replaceAll('_', ' ')}',
                ),
              ),
            ),
            if (_actionDocumentOuvertPath == document.value.toString()) ...[
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                  height: 360,
                  child: _apercuDocumentImmobilier(document.value.toString()),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _panneauContratInitial({
    required Map<String, dynamic> action,
    required Map<String, dynamic> donnees,
    required List<MapEntry<String, dynamic>> documents,
    required String? statut,
    required bool enAttente,
  }) {
    const ink = Color(0xFF0F172A);
    const muted = Color(0xFF64748B);
    const violet = Color(0xFF5B4BA1);
    const border = Color(0xFFE2E8F0);
    final actionId = action['id']?.toString() ?? '';
    final code = actionId.length > 8
        ? actionId.substring(0, 8).toUpperCase()
        : actionId.toUpperCase();
    final frequence = switch (donnees['frequence']?.toString()) {
      'MENSUELLE' => 'Mensuelle',
      'BIMENSUELLE' => 'Tous les 2 mois',
      'TRIMESTRIELLE' => 'Trimestrielle',
      'SEMESTRIELLE' => 'Semestrielle',
      'ANNUELLE' => 'Annuelle',
      'TOTALITE' => 'Totalité',
      final valeur? => valeur,
      _ => '—',
    };
    final modePaiement = switch (donnees['mode_paiement']?.toString()) {
      'ESPECE' => 'Espèces',
      'MOMO' => 'Mobile Money',
      'VIREMENT' => 'Virement',
      'CHEQUE' => 'Chèque',
      final valeur? => valeur,
      _ => '—',
    };
    final versementConfirme = donnees['versement_confirme'] == true;
    Widget champ(String titre, String valeur) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(titre, style: const TextStyle(color: muted, fontSize: 12)),
        const SizedBox(height: 3),
        Text(
          valeur,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: ink,
            fontSize: 14,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );

    Widget grille(List<(String, String)> elements) => LayoutBuilder(
      builder: (context, constraints) {
        final deuxColonnes = constraints.maxWidth >= 420;
        final largeur = deuxColonnes
            ? (constraints.maxWidth - 16) / 2
            : constraints.maxWidth;
        return Wrap(
          spacing: 16,
          runSpacing: 14,
          children: [
            for (final element in elements)
              SizedBox(width: largeur, child: champ(element.$1, element.$2)),
          ],
        );
      },
    );

    Widget carte({
      required String titre,
      required IconData icone,
      required Widget contenu,
    }) => Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icone, color: const Color(0xFF64748B), size: 18),
              const SizedBox(width: 8),
              Text(
                titre,
                style: const TextStyle(
                  color: ink,
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          contenu,
        ],
      ),
    );

    String montant(String cle) =>
        donnees[cle] == null ? '—' : '${_montant(donnees[cle])} FCFA';
    final referenceVersement =
        donnees['reference_versement']?.toString().trim() ?? '';

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      action['titre']?.toString() ??
                          'Créer un contrat de location',
                      style: const TextStyle(
                        color: ink,
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Réf : #$code · Contrat initial du locataire',
                      style: const TextStyle(color: muted, fontSize: 13),
                    ),
                  ],
                ),
              ),
              if (_peutCorrigerActionRejetee(action))
                IconButton(
                  tooltip: 'Corriger cette demande',
                  onPressed: () => _corrigerActionRejetee(action),
                  icon: const Icon(Icons.edit_outlined, color: muted),
                ),
              IconButton(
                tooltip: 'Fermer la demande',
                onPressed: () => setState(() {
                  _actionSelectionneeId = null;
                  _actionDocumentOuvertPath = null;
                  _actionErreur = null;
                }),
                icon: const Icon(Icons.close, color: muted),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 10,
            runSpacing: 6,
            children: [
              InkWell(
                borderRadius: BorderRadius.circular(18),
                onTap: documents.isEmpty
                    ? null
                    : () => setState(() {
                        final path = documents.first.value.toString();
                        _actionDocumentOuvertPath =
                            _actionDocumentOuvertPath == path ? null : path;
                      }),
                child: _badgeStatutActionImmobilier(statut),
              ),
              Text(
                'Soumise le ${_dateHeureCameroun(action['soumise_le'])}',
                style: const TextStyle(color: muted, fontSize: 12),
              ),
            ],
          ),
          const SizedBox(height: 16),
          _commandesDecisionAction(action, enAttente: enAttente),
          if (enAttente && (_proprietaire || _administrateur))
            const SizedBox(height: 12),
          _comparaisonDonneesRejetees(
            action,
            donnees,
            afficher: enAttente || statut == 'REFUSEE',
          ),
          carte(
            titre: 'Finances & Paiement',
            icone: Icons.account_balance_wallet_outlined,
            contenu: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                grille([
                  ('Loyer mensuel', montant('loyer_mensuel')),
                  ('Montant caution', montant('montant_caution')),
                  ('Montant versé', montant('montant_verse')),
                  ('Fréquence', frequence),
                  ('Mode de paiement', modePaiement),
                  ('Date de versement', _jour(donnees['date_versement'])),
                ]),
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Divider(height: 1, color: Color(0xFFF1F5F9)),
                ),
                champ(
                  'Référence versement',
                  referenceVersement.isEmpty ? '—' : referenceVersement,
                ),
                const SizedBox(height: 12),
                Text(
                  'Versement confirmé',
                  style: const TextStyle(color: muted, fontSize: 12),
                ),
                const SizedBox(height: 5),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: versementConfirme
                          ? const Color(0xFFDCFCE7)
                          : const Color(0xFFFEF3C7),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Text(
                      versementConfirme ? 'Confirmé' : 'Non confirmé',
                      style: TextStyle(
                        color: versementConfirme
                            ? const Color(0xFF15803D)
                            : const Color(0xFFB45309),
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          carte(
            titre: 'Période & Compteurs',
            icone: Icons.calendar_month_outlined,
            contenu: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                grille([
                  ('Date début', _jour(donnees['date_debut'])),
                  ('Date fin', _jour(donnees['date_fin'])),
                  ('Première échéance', _jour(donnees['premiere_echeance'])),
                ]),
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Divider(height: 1, color: Color(0xFFF1F5F9)),
                ),
                grille([
                  ('Index eau', donnees['index_eau']?.toString() ?? '—'),
                  (
                    'Index électricité',
                    donnees['index_electricite']?.toString() ?? '—',
                  ),
                ]),
              ],
            ),
          ),
          for (final document in documents) ...[
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: violet,
                  backgroundColor: Colors.white,
                  side: const BorderSide(color: Color(0xFFCBD5E1)),
                  shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                ),
                onPressed: () => setState(() {
                  final path = document.value.toString();
                  _actionDocumentOuvertPath = _actionDocumentOuvertPath == path
                      ? null
                      : path;
                }),
                icon: const Icon(Icons.menu_book_outlined),
                label: Text(
                  '${_actionDocumentOuvertPath == document.value.toString() ? 'Fermer' : 'Lire'} ${document.key == 'document_path' ? 'document' : document.key.replaceAll('_path', '').replaceAll('_', ' ')}',
                ),
              ),
            ),
            if (_actionDocumentOuvertPath == document.value.toString()) ...[
              const SizedBox(height: 8),
              SizedBox(
                height: 360,
                child: _apercuDocumentImmobilier(document.value.toString()),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _ligneSituation(
    Map<String, dynamic> row, {
    bool selectionDansListe = false,
  }) {
    final managerRow = _gestionnaire && row.containsKey('statut');
    final locataireId =
        row['locataire_id']?.toString() ?? row['id']?.toString();
    final nom =
        row['locataire']?.toString() ??
        '${row['prenom'] ?? ''} ${row['nom'] ?? ''}'.trim();
    final situation = _situationLocataire(locataireId);
    final status = situation.statut;
    final couleur = situation.couleur;
    final libelleStatut = situation.libelle;
    final detail = managerRow
        ? '${row['immeuble'] ?? 'Immeuble'} · ${row['logement'] ?? 'Logement'} · $libelleStatut'
        : '${_nomImmeublePourLocataire(locataireId)} · ${_referenceLogementPourLocataire(locataireId)}';
    final selectionne =
        selectionDansListe && _locataireSelectionneId == locataireId;
    final badgeStatut = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: couleur.withValues(alpha: .12),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            libelleStatut,
            maxLines: 1,
            softWrap: false,
            style: TextStyle(
              color: couleur,
              fontWeight: FontWeight.w700,
              fontSize: 12,
            ),
          ),
          const SizedBox(width: 2),
          const Icon(Icons.chevron_right, size: 17),
        ],
      ),
    );
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () {
        final tenant = _chercher(
          _locataires,
          (e) => e['id']?.toString() == locataireId,
        );
        if (tenant == null) return;
        final compact = MediaQuery.sizeOf(context).width < 720;
        if (selectionDansListe || compact) {
          if (compact && !selectionDansListe) {
            setState(() => _section = 'Locataires');
          }
          unawaited(_selectionnerLocataire(tenant));
        } else {
          unawaited(_ouvrirProfilLocataire(tenant));
        }
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        decoration: BoxDecoration(
          color: selectionne ? const Color(0xFFF7E9EC) : null,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: selectionne ? const Color(0xFF9F2034) : Colors.transparent,
            width: selectionne ? 1.2 : 0,
          ),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxWidth < 520;
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 40,
                  height: 40,
                  child: CircleAvatar(
                    backgroundColor:
                        (selectionne ? const Color(0xFF9F2034) : couleur)
                            .withValues(alpha: .12),
                    child: Icon(
                      selectionne
                          ? Icons.person_pin_circle_outlined
                          : status == 'RETARD'
                          ? Icons.priority_high
                          : status == 'CLOTURE'
                          ? Icons.task_alt
                          : status == 'CONTRAT_ACTIF' || status == 'EN_REGLE'
                          ? Icons.check
                          : Icons.description_outlined,
                      color: selectionne ? const Color(0xFF9F2034) : couleur,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        nom.isEmpty ? 'Locataire' : nom,
                        softWrap: true,
                        style: TextStyle(
                          color: selectionne ? const Color(0xFF9F2034) : null,
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        detail,
                        softWrap: true,
                        style: const TextStyle(
                          color: Color(0xFF6B7280),
                          fontSize: 12,
                        ),
                      ),
                      if (compact)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: badgeStatut,
                        ),
                    ],
                  ),
                ),
                if (!compact) ...[const SizedBox(width: 8), badgeStatut],
                if (_peutModifierDossiers)
                  PopupMenuButton<String>(
                    tooltip: 'Actions du locataire',
                    onSelected: (action) {
                      if (action == 'MODIFIER') {
                        _modifierLocataire(row);
                      } else {
                        _archiverLocataire(row);
                      }
                    },
                    itemBuilder: (context) => [
                      PopupMenuItem(
                        value: 'MODIFIER',
                        enabled: _locataireModifiable(row),
                        child: const Text('Modifier le locataire'),
                      ),
                      PopupMenuItem(
                        value: 'SUPPRIMER',
                        enabled: _locataireArchivageAutorise(row),
                        child: const Text('Archiver le locataire'),
                      ),
                      if (!_locataireArchivageAutorise(row))
                        const PopupMenuItem<String>(
                          enabled: false,
                          child: Text('Verrouillé par un contrat confirmé'),
                        ),
                    ],
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Future<void> _selectionnerLocataire(
    Map<String, dynamic> locataire, {
    bool conserverAffichage = false,
  }) async {
    final tenantId = locataire['id']?.toString();
    if (tenantId == null || tenantId.isEmpty) return;
    final changementLocataire = _locataireSelectionneId != tenantId;
    setState(() {
      if (changementLocataire) {
        if (!conserverAffichage) {
          _profilLocataireEtendu =
              MediaQuery.sizeOf(context).width < 720 ||
              widget.locataireInitialId == tenantId;
          _profilLocataireEtenduSession = _profilLocataireEtendu;
        }
        _afficherClotureLocataire = false;
        _typeClotureLocataire = 'RESILIE';
        _erreurClotureLocataire = null;
      }
      _locataireSelectionneId = tenantId;
      _documentsProfilLocataire = [];
      _notificationsProfilLocataire = [];
      _contratProfilOuvertId = null;
      if (changementLocataire && !conserverAffichage) {
        _ongletProfilLocataire = 'Historique';
      }
      _chargementDocumentsProfil = _peutModifierDossiers;
    });
    if (!_peutModifierDossiers) return;
    final ownerId = locataire['proprietaire_id']?.toString() ?? _proprietaireId;
    if (ownerId == null) {
      if (mounted && _locataireSelectionneId == tenantId) {
        setState(() => _chargementDocumentsProfil = false);
      }
      return;
    }
    final chargementNotifications = _chargerNotificationsProfilLocataire(
      tenantId,
    );
    try {
      final documents = await Supa.getImmobilierDocumentsLocataire(
        proprietaireId: ownerId,
        locataireId: tenantId,
      );
      if (!mounted || _locataireSelectionneId != tenantId) return;
      setState(() {
        _documentsProfilLocataire = documents;
        _chargementDocumentsProfil = false;
      });
    } catch (error) {
      if (!mounted || _locataireSelectionneId != tenantId) return;
      setState(() => _chargementDocumentsProfil = false);
      _message('Documents indisponibles : ${texteErreur(error)}');
    }
    await chargementNotifications;
  }

  Future<void> _chargerNotificationsProfilLocataire(String tenantId) async {
    final version = ++_versionChargementNotificationsProfil;
    try {
      final notifications = await Supa.getNotificationsImmobilierLocataire(
        tenantId,
      );
      if (!mounted ||
          _locataireSelectionneId != tenantId ||
          version != _versionChargementNotificationsProfil)
        return;
      notifications.sort(
        (a, b) => (_date(b['created_at'] ?? b['date_cible']) ?? DateTime(1900))
            .compareTo(
              _date(a['created_at'] ?? a['date_cible']) ?? DateTime(1900),
            ),
      );
      setState(() => _notificationsProfilLocataire = notifications);
    } catch (error) {
      if (!mounted ||
          _locataireSelectionneId != tenantId ||
          version != _versionChargementNotificationsProfil)
        return;
      _message('Notifications indisponibles : ${texteErreur(error)}');
    }
  }

  Future<void> _imprimerRecuLocataire(
    Map<String, dynamic> recu,
    Map<String, dynamic> locataire,
  ) async {
    try {
      final estFacture = recu['type'] == 'PAIEMENT_FACTURE';
      final factureId = recu['facture_id']?.toString();
      final facture = factureId == null
          ? null
          : _chercher(_factures, (row) => row['id']?.toString() == factureId);
      final tenantName =
          '${locataire['prenom'] ?? ''} ${locataire['nom'] ?? ''}'.trim();
      final unit = _chercher(
        _logements,
        (row) => row['id']?.toString() == locataire['logement_id']?.toString(),
      );
      final building = _chercher(
        _immeubles,
        (row) => row['id']?.toString() == unit?['immeuble_id']?.toString(),
      );
      final montantRecu = estFacture
          ? _nombre(recu['montant_paye'])
          : _nombre(recu['montant_remboursement']);
      final retard = _nombre(recu['jours_retard']);
      final font = pw.Font.ttf(
        await DefaultAssetBundle.of(
          context,
        ).load('assets/fonts/Roboto-Regular.ttf'),
      );
      final pdf = pw.Document(
        theme: pw.ThemeData.withFont(base: font, bold: font),
      );
      final lignes = <(String, String)>[
        ('Référence du reçu', recu['reference']?.toString() ?? '—'),
        (
          'Type',
          estFacture
              ? 'Paiement de facture'
              : recu['type'] == 'REMBOURSEMENT_CAUTION'
              ? 'Remboursement de caution'
              : 'Autres frais',
        ),
        if (estFacture)
          (
            'Facture',
            facture?['reference']?.toString() ??
                facture?['libelle']?.toString() ??
                recu['description']?.toString() ??
                '—',
          ),
        if (estFacture)
          ('Montant de la facture', '${_montant(facture?['montant'])} FCFA'),
        (
          'Montant reçu',
          estFacture
              ? '${_montant(montantRecu)} FCFA'
              : montantRecu < 0
              ? '−${_montant(-montantRecu)} FCFA'
              : '${_montant(montantRecu)} FCFA',
        ),
        if (estFacture && _nombre(recu['montant_impute']) > 0)
          ('Caution imputée', '${_montant(recu['montant_impute'])} FCFA'),
        (
          estFacture ? 'Date du paiement' : 'Date du reçu',
          _jour(recu['date_paiement'] ?? recu['created_at']),
        ),
        if (estFacture)
          ('Échéance de la facture', _jour(facture?['date_limite'])),
        if (estFacture && retard > 0)
          ('État du paiement', 'Payé avec retard · $retard jour(s)'),
        if (estFacture && retard == 0)
          ('État du paiement', 'Payé dans les délais'),
        if ((recu['mode_paiement']?.toString() ?? '').isNotEmpty)
          ('Mode de paiement', recu['mode_paiement'].toString()),
        if ((recu['reference_transaction']?.toString() ?? '').isNotEmpty)
          (
            'Référence de transaction',
            recu['reference_transaction'].toString(),
          ),
        if (!estFacture && recu['type'] == 'REMBOURSEMENT_CAUTION')
          ('Caution du contrat', '${_montant(recu['montant_caution'])} FCFA'),
        ('Description', recu['description']?.toString() ?? '—'),
      ];
      pdf.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(36),
          build: (_) => pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [
              pw.Container(
                padding: const pw.EdgeInsets.all(18),
                decoration: const pw.BoxDecoration(color: PdfColors.red900),
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      'DIVINA LLC',
                      style: pw.TextStyle(
                        color: PdfColors.white,
                        fontSize: 13,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                    pw.SizedBox(height: 10),
                    pw.Text(
                      estFacture ? 'REÇU DE PAIEMENT' : 'REÇU IMMOBILIER',
                      style: pw.TextStyle(
                        color: PdfColors.white,
                        fontSize: 22,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
              pw.SizedBox(height: 22),
              pw.Text(
                tenantName.isEmpty ? 'Locataire' : tenantName,
                style: pw.TextStyle(
                  fontSize: 17,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
              pw.SizedBox(height: 4),
              pw.Text(
                'Immeuble : ${building?['nom'] ?? '—'} · Logement : ${unit?['nom'] ?? unit?['reference'] ?? '—'}',
                style: const pw.TextStyle(
                  fontSize: 10,
                  color: PdfColors.grey700,
                ),
              ),
              pw.SizedBox(height: 18),
              pw.TableHelper.fromTextArray(
                data: lignes.map((ligne) => [ligne.$1, ligne.$2]).toList(),
                border: pw.TableBorder.all(color: PdfColors.grey300, width: .6),
                cellPadding: const pw.EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 9,
                ),
                columnWidths: const {
                  0: pw.FixedColumnWidth(165),
                  1: pw.FlexColumnWidth(),
                },
                cellStyle: const pw.TextStyle(fontSize: 10),
                cellAlignments: {
                  0: pw.Alignment.centerLeft,
                  1: pw.Alignment.centerLeft,
                },
                oddRowDecoration: const pw.BoxDecoration(
                  color: PdfColors.grey100,
                ),
              ),
              pw.Spacer(),
              pw.Divider(color: PdfColors.grey400),
              pw.Align(
                alignment: pw.Alignment.centerRight,
                child: pw.Text(
                  'Émis le ${_jour(DateTime.now())}',
                  style: const pw.TextStyle(
                    fontSize: 9,
                    color: PdfColors.grey700,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
      final reference =
          recu['reference']?.toString().replaceAll('-', '') ?? 'recu';
      await Printing.layoutPdf(
        onLayout: (_) async => pdf.save(),
        name: 'recu-${reference.toLowerCase()}.pdf',
      );
    } catch (error) {
      if (mounted) _message('Impression impossible : ${texteErreur(error)}');
    }
  }

  Future<void> _imprimerDocumentTexteLocataire(
    Map<String, dynamic> document,
    Map<String, dynamic> locataire,
  ) async {
    try {
      final font = pw.Font.ttf(
        await DefaultAssetBundle.of(
          context,
        ).load('assets/fonts/Roboto-Regular.ttf'),
      );
      final pdf = pw.Document(
        theme: pw.ThemeData.withFont(base: font, bold: font),
      );
      final nom = '${locataire['prenom'] ?? ''} ${locataire['nom'] ?? ''}'
          .trim();
      pdf.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(40),
          header: (_) => pw.Padding(
            padding: const pw.EdgeInsets.only(bottom: 18),
            child: pw.Text(
              'DIVINA LLC · DOSSIER LOCATAIRE',
              style: pw.TextStyle(
                color: PdfColors.red900,
                fontSize: 12,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
          ),
          footer: (page) => pw.Align(
            alignment: pw.Alignment.centerRight,
            child: pw.Text(
              'Page ${page.pageNumber} · ${_jour(DateTime.now())}',
              style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700),
            ),
          ),
          build: (_) => [
            pw.Text(
              document['titre']?.toString() ?? 'Document locataire',
              style: pw.TextStyle(fontSize: 19, fontWeight: pw.FontWeight.bold),
            ),
            pw.SizedBox(height: 8),
            pw.Text('Locataire : ${nom.isEmpty ? '—' : nom}'),
            pw.Text('Date : ${_jour(document['date'])}'),
            pw.SizedBox(height: 22),
            pw.Text(
              document['contenu']?.toString() ?? '',
              style: const pw.TextStyle(fontSize: 11, lineSpacing: 4),
            ),
          ],
        ),
      );
      final nomFichier = (document['titre']?.toString() ?? 'document')
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9]+'), '-');
      await Printing.layoutPdf(
        onLayout: (_) async => pdf.save(),
        name: '${nomFichier.isEmpty ? 'document-locataire' : nomFichier}.pdf',
      );
    } catch (error) {
      if (mounted) _message('Impression impossible : ${texteErreur(error)}');
    }
  }

  Future<void> _creerRecuLocataire(Map<String, dynamic> locataire) async {
    final tenantId = locataire['id']?.toString();
    if (tenantId == null || !_peutCreerDossierLocatif) return;
    final contratCloture = dernierContratClotureLocataire(tenantId, _contrats);
    final idRecu = Uuid().v4().replaceAll('-', '').toUpperCase();
    final reference = '${idRecu.substring(0, 2)}-${idRecu.substring(2, 4)}';
    final description = TextEditingController();
    final montant = TextEditingController(text: '0');
    var type = contratCloture == null ? 'AUTRE' : 'REMBOURSEMENT_CAUTION';
    var compte = 'ESPECE';
    var erreur = '';
    try {
      final valeurs =
          await showDialog<
            ({String type, int montant, String compte, String description})
          >(
            context: context,
            builder: (dialogContext) => StatefulBuilder(
              builder: (dialogContext, actualiser) => AlertDialog(
                title: const Text('Créer un reçu locataire'),
                content: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      InputDecorator(
                        decoration: const InputDecoration(
                          labelText: 'Référence',
                          border: OutlineInputBorder(),
                        ),
                        child: Text(reference),
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        initialValue: type,
                        decoration: const InputDecoration(
                          labelText: 'Type',
                          border: OutlineInputBorder(),
                        ),
                        items: [
                          if (contratCloture != null)
                            const DropdownMenuItem(
                              value: 'REMBOURSEMENT_CAUTION',
                              child: Text('Remboursement caution'),
                            ),
                          const DropdownMenuItem(
                            value: 'AUTRE',
                            child: Text('Autres'),
                          ),
                        ],
                        onChanged: (value) => actualiser(() {
                          type = value ?? 'AUTRE';
                          erreur = '';
                        }),
                      ),
                      if (type == 'REMBOURSEMENT_CAUTION') ...[
                        const SizedBox(height: 12),
                        InputDecorator(
                          decoration: const InputDecoration(
                            labelText: 'Caution du contrat précédent',
                            border: OutlineInputBorder(),
                          ),
                          child: Text(
                            '${_montant(contratCloture?['montant_caution'])} FCFA',
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      TextField(
                        controller: montant,
                        keyboardType: type == 'AUTRE'
                            ? TextInputType.number
                            : const TextInputType.numberWithOptions(
                                signed: true,
                              ),
                        decoration: InputDecoration(
                          labelText: type == 'REMBOURSEMENT_CAUTION'
                              ? 'Montant remboursé (FCFA)'
                              : 'Montant du crédit (FCFA)',
                          helperText: type == 'REMBOURSEMENT_CAUTION'
                              ? 'Un montant positif débite la trésorerie; un montant négatif la crédite.'
                              : 'Ce montant sera ajouté à la trésorerie.',
                          border: const OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        initialValue: compte,
                        decoration: const InputDecoration(
                          labelText: 'Compte de trésorerie',
                          border: OutlineInputBorder(),
                        ),
                        items: const [
                          DropdownMenuItem(
                            value: 'ESPECE',
                            child: Text('Espèce'),
                          ),
                          DropdownMenuItem(value: 'MOMO', child: Text('MoMo')),
                        ],
                        onChanged: (value) =>
                            actualiser(() => compte = value ?? 'ESPECE'),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: description,
                        maxLines: 3,
                        decoration: const InputDecoration(
                          labelText: 'Description',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      if (erreur.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(
                          erreur,
                          style: const TextStyle(color: Color(0xFFB42318)),
                        ),
                      ],
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(dialogContext),
                    child: const Text('Annuler'),
                  ),
                  FilledButton.icon(
                    onPressed: () {
                      final descriptionSaisie = description.text.trim();
                      final montantSaisi = int.tryParse(
                        montant.text.replaceAll(RegExp(r'\s+'), ''),
                      );
                      if (descriptionSaisie.isEmpty ||
                          montantSaisi == null ||
                          (type == 'AUTRE' && montantSaisi < 0)) {
                        actualiser(
                          () => erreur = descriptionSaisie.isEmpty
                              ? 'La description est obligatoire.'
                              : type == 'AUTRE' && montantSaisi != null
                              ? 'Le montant du crédit doit être positif ou nul.'
                              : 'Saisissez un montant entier valide.',
                        );
                        return;
                      }
                      Navigator.pop(dialogContext, (
                        type: type,
                        montant: montantSaisi,
                        compte: compte,
                        description: descriptionSaisie,
                      ));
                    },
                    icon: const Icon(Icons.save_outlined),
                    label: const Text('Créer le reçu'),
                  ),
                ],
              ),
            ),
          );
      if (valeurs == null || !mounted) return;
      await Supa.creerRecuImmobilier(
        locataireId: tenantId,
        reference: reference,
        type: valeurs.type,
        montantRemboursement: valeurs.montant,
        compte: valeurs.compte,
        description: valeurs.description,
      );
      await _charger(afficherChargement: false);
      if (mounted) {
        setState(() => _ongletProfilLocataire = 'Reçus');
        _message(
          _gestionnaire
              ? 'Reçu soumis au propriétaire pour validation.'
              : 'Reçu créé.',
        );
      }
    } catch (error) {
      if (mounted)
        _message('Création du reçu impossible : ${texteErreur(error)}');
    } finally {
      description.dispose();
      montant.dispose();
    }
  }

  Future<void> _deciderRecuLocataire(
    Map<String, dynamic> recu, {
    required bool accepter,
  }) async {
    if (!_peutGerer) return;
    final id = recu['id']?.toString();
    if (id == null) return;
    String? motif;
    if (!accepter) {
      final controller = TextEditingController();
      try {
        motif = await showDialog<String?>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Rejeter le reçu'),
            content: TextField(
              controller: controller,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Motif (facultatif)',
                border: OutlineInputBorder(),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Annuler'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, controller.text),
                child: const Text('Rejeter'),
              ),
            ],
          ),
        );
      } finally {
        controller.dispose();
      }
      if (motif == null || !mounted) return;
    }
    try {
      await Supa.deciderRecuImmobilier(
        recuId: id,
        accepter: accepter,
        motif: motif,
      );
      await _charger(afficherChargement: false);
      if (mounted) _message(accepter ? 'Reçu validé.' : 'Reçu rejeté.');
    } catch (error) {
      if (mounted) _message('Décision impossible : ${texteErreur(error)}');
    }
  }

  Future<void> _marquerNotificationVue(
    Map<String, dynamic> notification,
  ) async {
    if (notification['lue_le'] != null) return;
    try {
      await Supa.marquerNotificationImmobilierLue(
        notification['id'].toString(),
      );
      if (!mounted) return;
      setState(() {
        notification['lue_le'] = DateTime.now().toIso8601String();
      });
    } catch (error) {
      if (mounted)
        _message('Notification indisponible : ${texteErreur(error)}');
    }
  }

  Future<void> _ouvrirWhatsAppNotification(
    Map<String, dynamic> notification,
  ) async {
    if (!_proprietaire) return;
    final contact =
        (notification['whatsapp']?.toString().trim().isNotEmpty == true)
        ? notification['whatsapp'].toString()
        : notification['telephone']?.toString() ?? '';
    var digits = contact.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length == 9) digits = '237$digits';
    if (digits.isEmpty) {
      _message('Le numéro WhatsApp du locataire n’est pas renseigné.');
      return;
    }
    final message = notification['message']?.toString().trim() ?? '';
    final uri = Uri.parse(
      'https://wa.me/$digits',
    ).replace(queryParameters: {'text': message});
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      if (mounted) _message('Impossible d’ouvrir WhatsApp.');
      return;
    }
    await _marquerNotificationVue(notification);
  }

  bool _locataireModifiable(Map<String, dynamic> row) => true;

  bool _contratEnAttenteValidationLocataire(String? tenantId) =>
      contratEnAttentePourLocataire(tenantId, _actionsImmobilier, _contrats);

  bool _locataireArchivageAutorise(Map<String, dynamic> row) {
    final id = (row['id'] ?? row['locataire_id'])?.toString();
    if (id == null) return false;
    final contrats = _contrats.where(
      (contract) => contract['locataire_id']?.toString() == id,
    );
    if (contrats.isNotEmpty) return false;
    return _proprietaire || _administrateur;
  }

  Future<void> _modifierLocataire(Map<String, dynamic> ligneInitiale) async {
    if (!_peutModifierDossiers || !_locataireModifiable(ligneInitiale)) {
      _message(
        'Un contrat confirmé par le propriétaire verrouille ce locataire pour le gestionnaire.',
      );
      return;
    }
    final tenantId = (ligneInitiale['locataire_id'] ?? ligneInitiale['id'])
        ?.toString();
    if (tenantId == null || tenantId.isEmpty) return;
    var row =
        _chercher(
          _locataires,
          (locataire) => locataire['id']?.toString() == tenantId,
        ) ??
        ligneInitiale;
    final proprietaireId =
        row['proprietaire_id']?.toString() ??
        ligneInitiale['proprietaire_id']?.toString() ??
        _proprietaireId;
    if (proprietaireId != null) {
      try {
        final locataires = await Supa.getImmobilierLocataires(proprietaireId);
        row =
            locataires
                .where((locataire) => locataire['id']?.toString() == tenantId)
                .firstOrNull ??
            row;
      } catch (error) {
        if (!row.containsKey('prenom') ||
            !row.containsKey('nom') ||
            !row.containsKey('logement_id')) {
          if (mounted) {
            _message(
              'Informations du locataire indisponibles : ${texteErreur(error)}',
            );
          }
          return;
        }
      }
    }
    if (!row.containsKey('prenom') ||
        !row.containsKey('nom') ||
        !row.containsKey('logement_id') ||
        row['id']?.toString() != tenantId) {
      _message('Impossible de charger les informations du locataire.');
      return;
    }
    final firstName = TextEditingController(
      text: row['prenom']?.toString() ?? '',
    );
    final lastName = TextEditingController(text: row['nom']?.toString() ?? '');
    final phone = TextEditingController(
      text: row['telephone']?.toString() ?? '',
    );
    final whatsapp = TextEditingController(
      text: row['whatsapp']?.toString() ?? '',
    );
    final email = TextEditingController(text: row['email']?.toString() ?? '');
    final carte = TextEditingController(
      text: row['numero_carte_identite']?.toString() ?? '',
    );
    final lieuCarte = TextEditingController(
      text: row['lieu_delivrance_carte']?.toString() ?? '',
    );
    final travail = TextEditingController(
      text: row['lieu_travail']?.toString() ?? '',
    );
    final fonction = TextEditingController(
      text: row['fonction']?.toString() ?? '',
    );
    DateTime? dateCarte = _date(row['date_delivrance_carte']);
    var logementId = row['logement_id']?.toString();
    final logementsChoix = _logements
        .where(
          (unit) =>
              unit['id']?.toString() == logementId ||
              (_responsable(unit) == _responsable(row) &&
                  _logementsDisponibles.any(
                    (disponible) => disponible['id'] == unit['id'],
                  )),
        )
        .toList();
    final deposit = TextEditingController(
      text: '${row['montant_caution'] ?? 0}',
    );
    String? formError;
    bool saving = false;
    DateTime entryDate =
        _date(row['date_entree']) ?? heureCameroun(DateTime.now());
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refresh) => AlertDialog(
          title: const Text('Modifier le locataire'),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (formError != null) ...[
                    Text(formError!, style: const TextStyle(color: Colors.red)),
                    const SizedBox(height: 8),
                  ],
                  DropdownButtonFormField<String>(
                    initialValue:
                        logementsChoix.any(
                          (unit) => unit['id']?.toString() == logementId,
                        )
                        ? logementId
                        : null,
                    decoration: const InputDecoration(labelText: 'Logement *'),
                    items: [
                      for (final unit in logementsChoix)
                        DropdownMenuItem(
                          value: unit['id'].toString(),
                          child: Text(
                            '${_nomImmeublePourUnit(unit)} · ${unit['reference']}',
                          ),
                        ),
                    ],
                    onChanged: saving
                        ? null
                        : (value) => refresh(() => logementId = value),
                  ),
                  const SizedBox(height: 10),
                  _champ(firstName, 'Prénom'),
                  const SizedBox(height: 10),
                  _champ(lastName, 'Nom'),
                  const SizedBox(height: 10),
                  _champ(phone, 'Téléphone'),
                  const SizedBox(height: 10),
                  _champ(whatsapp, 'WhatsApp'),
                  const SizedBox(height: 10),
                  _champ(email, 'E-mail'),
                  const SizedBox(height: 10),
                  _champ(carte, 'Numéro de carte d’identité *'),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: saving
                        ? null
                        : () async {
                            final today = heureCameroun(DateTime.now());
                            final date = await showDatePicker(
                              context: dialogContext,
                              initialDate: dateCarte ?? today,
                              firstDate: DateTime(1900),
                              lastDate: today,
                            );
                            if (date != null) refresh(() => dateCarte = date);
                          },
                    icon: const Icon(Icons.event_outlined),
                    label: Text(
                      dateCarte == null
                          ? 'Date de délivrance de la carte *'
                          : 'Délivrée le : ${_jour(dateCarte)}',
                    ),
                  ),
                  const SizedBox(height: 10),
                  _champ(lieuCarte, 'Lieu de délivrance *'),
                  const SizedBox(height: 10),
                  _champ(travail, 'Lieu de travail (facultatif)'),
                  const SizedBox(height: 10),
                  _champ(fonction, 'Fonction (facultatif)'),
                  if (!_gestionnaire) ...[
                    const SizedBox(height: 10),
                    _champ(deposit, 'Caution prévue (FCFA)', nombre: true),
                  ],
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final selected = await showDatePicker(
                        context: dialogContext,
                        initialDate: entryDate,
                        firstDate: DateTime(2000),
                        lastDate: DateTime(DateTime.now().year + 20),
                      );
                      if (selected != null) refresh(() => entryDate = selected);
                    },
                    icon: const Icon(Icons.event_outlined),
                    label: Text('Entrée : ${_jour(entryDate)}'),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('ANNULER'),
            ),
            FilledButton(
              onPressed: saving
                  ? null
                  : () async {
                      if (firstName.text.trim().isEmpty ||
                          lastName.text.trim().isEmpty ||
                          logementId == null ||
                          carte.text.trim().isEmpty ||
                          dateCarte == null ||
                          lieuCarte.text.trim().isEmpty) {
                        refresh(
                          () => formError =
                              'Renseignez le logement, le nom et les informations obligatoires de la carte d’identité.',
                        );
                        return;
                      }
                      await _soumettreFormulaireDialogue(
                        dialogContext: dialogContext,
                        refresh: refresh,
                        setSaving: (value) => saving = value,
                        setError: (value) => formError = value,
                        operation: 'Modification impossible',
                        action: () async {
                          await Supa.modifierLocataireImmobilier(
                            locataireId: row['id'].toString(),
                            prenom: firstName.text,
                            nom: lastName.text,
                            telephone: phone.text,
                            whatsapp: whatsapp.text,
                            email: email.text,
                            logementId: logementId!,
                            numeroCarteIdentite: carte.text,
                            dateDelivranceCarte: dateCarte!,
                            lieuDelivranceCarte: lieuCarte.text,
                            lieuTravail: travail.text,
                            fonction: fonction.text,
                            montantCaution: _gestionnaire
                                ? null
                                : int.tryParse(
                                        deposit.text.replaceAll(
                                          RegExp(r'[^0-9]'),
                                          '',
                                        ),
                                      ) ??
                                      0,
                            dateEntree: entryDate,
                          );
                        },
                      );
                    },
              child: saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('ENREGISTRER'),
            ),
          ],
        ),
      ),
    );
    if (ok == true && mounted) {
      await _charger(afficherChargement: false);
      if (_locataireSelectionneId == row['id']?.toString()) {
        final updated = _chercher(
          _locataires,
          (tenant) => tenant['id']?.toString() == row['id']?.toString(),
        );
        if (updated != null) await _selectionnerLocataire(updated);
      }
      _messageResultatAction('Profil du locataire modifié.');
    }
    for (final controller in [
      firstName,
      lastName,
      phone,
      whatsapp,
      email,
      carte,
      lieuCarte,
      travail,
      fonction,
      deposit,
    ]) {
      controller.dispose();
    }
  }

  Future<void> _archiverLocataire(Map<String, dynamic> row) async {
    if (!_peutModifierDossiers || !_locataireArchivageAutorise(row)) {
      _message('Le locataire doit être libéré avant son archivage.');
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Archiver le locataire'),
        content: const Text(
          'Le profil sera archivé. Les contrats, paiements et documents resteront conservés.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('ANNULER'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('ARCHIVER'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await _executerAction(
        () => Supa.archiverLocataireImmobilier(row['id'].toString()),
        'Profil du locataire archivé, historique conservé.',
      );
      if (mounted && _locataireSelectionneId == row['id']?.toString()) {
        setState(() {
          _locataireSelectionneId = null;
          _documentsProfilLocataire = [];
          _notificationsProfilLocataire = [];
          _chargementDocumentsProfil = false;
        });
      }
    }
  }

  String _nomImmeublePourLocataire(String? id) {
    final tenant = _chercher(_locataires, (e) => e['id']?.toString() == id);
    final unit = _chercher(
      _logements,
      (e) => e['id']?.toString() == tenant?['logement_id']?.toString(),
    );
    final building = _chercher(
      _immeubles,
      (e) => e['id']?.toString() == unit?['immeuble_id']?.toString(),
    );
    return building?['nom']?.toString() ?? 'Immeuble';
  }

  String _referenceLogementPourLocataire(String? id) {
    final tenant = _chercher(_locataires, (e) => e['id']?.toString() == id);
    final unit = _chercher(
      _logements,
      (e) => e['id']?.toString() == tenant?['logement_id']?.toString(),
    );
    return unit?['reference']?.toString() ?? 'Logement';
  }

  Map<String, dynamic>? _chercher(
    List<Map<String, dynamic>> lignes,
    bool Function(Map<String, dynamic>) inclure,
  ) {
    for (final ligne in lignes) {
      if (inclure(ligne)) return ligne;
    }
    return null;
  }

  Widget _sectionImmeubles() {
    final actions = <Widget>[
      if (_administrateur)
        OutlinedButton.icon(
          onPressed: _nouvelImmeuble,
          icon: const Icon(Icons.add_business),
          label: const Text('NOUVEL IMMEUBLE'),
        ),
      if (_administrateur)
        FilledButton.icon(
          onPressed: _nouveauLogement,
          icon: const Icon(Icons.add_home_work_outlined),
          label: const Text('NOUVEAU LOGEMENT'),
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _titreSection(
          'Immeubles et logements',
          'Parc immobilier et occupation',
          action: Wrap(spacing: 8, children: actions),
        ),
        const SizedBox(height: 14),
        _grilleCartes([
          _carteStat(
            titre: 'Immeubles',
            valeur: '${_immeubles.where((e) => e['archive'] != true).length}',
            icone: Icons.apartment,
            couleur: rougeC,
          ),
          _carteStat(
            titre: 'Logements',
            valeur: '${_logementsActifs.length}',
            icone: Icons.home_work_outlined,
            couleur: bleuNuit,
          ),
          _carteStat(
            titre: 'Occupés',
            valeur:
                '${_logementsActifs.where((e) => _statutLogementAffiche(e) == 'OCCUPE').length}',
            icone: Icons.key,
            couleur: const Color(0xFF16A34A),
          ),
          _carteStat(
            titre: 'Disponibles',
            valeur:
                '${_logementsActifs.where((e) => _statutLogementAffiche(e) == 'DISPONIBLE').length}',
            icone: Icons.meeting_room_outlined,
            couleur: const Color(0xFFD97706),
          ),
          _carteStat(
            titre: 'Désactivés',
            valeur: '${_logementsDesactives.length}',
            icone: Icons.pause_circle_outline,
            couleur: const Color(0xFF6B7280),
            onTap: () => setState(() => _filtreStatutLogement = 'DESACTIVES'),
          ),
        ]),
        const SizedBox(height: 12),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final filter in const [
                ('TOUS', 'Tous les logements'),
                ('ACTIFS', 'Logements actifs'),
                ('OCCUPES', 'Logements occupés'),
                ('DISPONIBLES', 'Logements disponibles'),
                ('DESACTIVES', 'Logements désactivés'),
              ]) ...[
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(filter.$2),
                    selected: _filtreStatutLogement == filter.$1,
                    onSelected: (_) =>
                        setState(() => _filtreStatutLogement = filter.$1),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 18),
        for (final immeuble in _immeubles.where(
          (e) => e['archive'] != true,
        )) ...[
          _panneau(
            titre: immeuble['nom']?.toString() ?? 'Immeuble',
            sousTitre:
                '${immeuble['adresse'] ?? ''} ${immeuble['localisation'] ?? ''}'
                    .trim(),
            action: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'Détails',
                  onPressed: () => _ouvrirDetails(immeuble, 'Immeuble'),
                  icon: const Icon(Icons.more_horiz),
                ),
                if (_administrateur)
                  PopupMenuButton<String>(
                    tooltip: 'Gérer l’immeuble',
                    onSelected: (action) {
                      if (action == 'MODIFIER') {
                        _modifierImmeuble(immeuble);
                      } else {
                        _supprimerImmeuble(immeuble);
                      }
                    },
                    itemBuilder: (context) => const [
                      PopupMenuItem(
                        value: 'MODIFIER',
                        child: Text('Modifier l’immeuble'),
                      ),
                      PopupMenuItem(
                        value: 'SUPPRIMER',
                        child: Text('Supprimer l’immeuble'),
                      ),
                    ],
                  ),
              ],
            ),
            contenu: _listeLogementsImmeuble(immeuble),
          ),
          const SizedBox(height: 12),
        ],
        if (_immeubles.isEmpty) _messageVide('Aucun immeuble enregistré.'),
      ],
    );
  }

  Widget _listeLogementsImmeuble(Map<String, dynamic> immeuble) {
    final logements = _logements.where((e) {
      if (e['immeuble_id']?.toString() != immeuble['id']?.toString()) {
        return false;
      }
      final disabled = e['archive'] == true;
      return switch (_filtreStatutLogement) {
        'TOUS' => true,
        'OCCUPES' => !disabled && _statutLogementAffiche(e) == 'OCCUPE',
        'DISPONIBLES' => !disabled && _statutLogementAffiche(e) == 'DISPONIBLE',
        'DESACTIVES' => disabled,
        _ => !disabled,
      };
    }).toList();
    if (logements.isEmpty)
      return _messageVide('Aucun logement dans cet immeuble.');
    return Column(
      children: [
        for (final logement in logements)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: CircleAvatar(
              backgroundColor: const Color(0xFFF3F4F6),
              child: Icon(
                Icons.home_outlined,
                color: _statutLogementAffiche(logement) == 'OCCUPE'
                    ? const Color(0xFF16A34A)
                    : const Color(0xFF6B7280),
              ),
            ),
            title: Text(
              '${(logement['nom']?.toString().trim().isNotEmpty ?? false) ? logement['nom'] : logement['reference'] ?? 'Logement'} · ${_libelleType(logement['type_logement'])}',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: Text(
              'Étage ${logement['etage'] ?? '—'}${_financeVisible ? ' · ${_montant(logement['loyer_mensuel'])} FCFA/mois' : ''}',
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _badge(
                  logement['archive'] == true
                      ? 'Désactivé'
                      : _libelleStatutLogement(
                          _statutLogementAffiche(logement),
                        ),
                  logement['archive'] == true
                      ? const Color(0xFF6B7280)
                      : _statutLogementAffiche(logement) == 'OCCUPE'
                      ? const Color(0xFF16A34A)
                      : logement['statut'] == 'MAINTENANCE'
                      ? const Color(0xFFD97706)
                      : const Color(0xFF2563EB),
                ),
                if (_peutGerer)
                  PopupMenuButton<String>(
                    tooltip: 'Actions du logement',
                    onSelected: (value) {
                      if (value == 'MODIFIER') {
                        _modifierLogement(logement);
                      } else if (value == 'SUPPRIMER') {
                        _supprimerLogement(logement);
                      } else {
                        _changerStatutLogement(logement);
                      }
                    },
                    itemBuilder: (context) => [
                      if (_administrateur && logement['supprime_le'] == null)
                        const PopupMenuItem(
                          value: 'MODIFIER',
                          child: Text('Modifier le logement'),
                        ),
                      if (_administrateur && logement['supprime_le'] == null)
                        const PopupMenuItem(
                          value: 'SUPPRIMER',
                          child: Text('Supprimer le logement'),
                        ),
                      if (logement['supprime_le'] == null)
                        PopupMenuItem(
                          value: logement['archive'] == true
                              ? 'REACTIVER'
                              : 'DESACTIVER',
                          child: Text(
                            logement['archive'] == true
                                ? 'Réactiver le logement'
                                : 'Désactiver le logement',
                          ),
                        ),
                    ],
                  ),
              ],
            ),
            onTap: () => _ouvrirDetails(logement, 'Logement'),
          ),
      ],
    );
  }

  Future<void> _modifierLogement(Map<String, dynamic> logement) async {
    if (!_administrateur || _proprietaireId == null) return;
    final nom = TextEditingController(text: logement['nom']?.toString() ?? '');
    final reference = TextEditingController(
      text: logement['reference']?.toString() ?? '',
    );
    String? formError;
    bool saving = false;
    var desactive = logement['archive'] == true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refresh) => AlertDialog(
          title: const Text('Modifier le logement'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (formError != null) ...[
                  Text(formError!, style: const TextStyle(color: Colors.red)),
                  const SizedBox(height: 8),
                ],
                _champ(nom, 'Nom du logement (facultatif)'),
                const SizedBox(height: 12),
                _champ(reference, 'Référence du logement'),
                _interrupteurLogementDesactive(
                  desactive,
                  (value) => refresh(() => desactive = value),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving
                  ? null
                  : () => Navigator.pop(dialogContext, false),
              child: const Text('ANNULER'),
            ),
            FilledButton(
              onPressed: saving
                  ? null
                  : () async {
                      if (reference.text.trim().isEmpty) {
                        refresh(
                          () => formError = 'La référence est obligatoire.',
                        );
                        return;
                      }
                      await _soumettreFormulaireDialogue(
                        dialogContext: dialogContext,
                        refresh: refresh,
                        setSaving: (value) => saving = value,
                        setError: (value) => formError = value,
                        operation: 'Modification impossible',
                        action: () async {
                          await Supa.modifierLogementImmobilier(
                            logementId: logement['id'].toString(),
                            nom: nom.text,
                            reference: reference.text,
                          );
                        },
                      );
                    },
              child: saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('ENREGISTRER'),
            ),
          ],
        ),
      ),
    );
    if (ok == true && mounted) {
      await _charger(afficherChargement: false);
      if (desactive == (logement['archive'] == true)) {
        _messageResultatAction('Logement modifié.');
      } else if (mounted) {
        await _changerStatutLogement(logement);
      }
    }
    nom.dispose();
    reference.dispose();
  }

  Widget _interrupteurLogementDesactive(
    bool valeur,
    ValueChanged<bool> onChanged,
  ) => SwitchListTile(
    contentPadding: EdgeInsets.zero,
    title: const Text('Logement désactivé'),
    subtitle: const Text('Non loué : ni loyers attendus, ni pertes locatives.'),
    value: valeur,
    onChanged: onChanged,
  );

  Future<void> _supprimerLogement(Map<String, dynamic> logement) async {
    if (!_administrateur) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Supprimer le logement'),
        content: const Text(
          'Le logement sera archivé. Les locataires, contrats, échéances et paiements seront conservés.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('ANNULER'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('SUPPRIMER'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await _executerAction(
        () => Supa.supprimerLogementImmobilier(logement['id'].toString()),
        'Logement archivé. Les historiques sont conservés.',
      );
    }
  }

  Future<void> _changerStatutLogement(Map<String, dynamic> logement) async {
    if (!_peutGerer || logement['supprime_le'] != null) return;
    final desactive = logement['archive'] == true;
    String? motif;
    DateTime? prochaineEcheance;
    if (!desactive) {
      final detailMotif = TextEditingController();
      var choixMotif = 'RENOVATION';
      final resultat = await showDialog<String>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogContext, refresh) => AlertDialog(
            title: const Text('Désactiver le logement'),
            content: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Les loyers et nouvelles échéances seront suspendus. '
                    'Le locataire, le contrat et les paiements déjà enregistrés seront conservés.',
                  ),
                  const SizedBox(height: 14),
                  DropdownButtonFormField<String>(
                    initialValue: choixMotif,
                    decoration: const InputDecoration(labelText: 'Motif'),
                    items: const [
                      DropdownMenuItem(
                        value: 'RENOVATION',
                        child: Text('Rénovation'),
                      ),
                      DropdownMenuItem(value: 'VENTE', child: Text('Vente')),
                      DropdownMenuItem(
                        value: 'OCCUPATION_PERSONNELLE',
                        child: Text('Occupation personnelle'),
                      ),
                      DropdownMenuItem(
                        value: 'INDISPONIBILITE_TEMPORAIRE',
                        child: Text('Indisponibilité temporaire'),
                      ),
                      DropdownMenuItem(value: 'AUTRE', child: Text('Autre')),
                    ],
                    onChanged: (value) =>
                        refresh(() => choixMotif = value ?? choixMotif),
                  ),
                  if (choixMotif == 'AUTRE') ...[
                    const SizedBox(height: 10),
                    TextField(
                      controller: detailMotif,
                      decoration: const InputDecoration(
                        labelText: 'Préciser le motif',
                      ),
                      onChanged: (_) => refresh(() {}),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('ANNULER'),
              ),
              FilledButton(
                onPressed:
                    choixMotif == 'AUTRE' && detailMotif.text.trim().isEmpty
                    ? null
                    : () => Navigator.pop(
                        dialogContext,
                        choixMotif == 'AUTRE'
                            ? detailMotif.text.trim()
                            : choixMotif,
                      ),
                child: const Text('DÉSACTIVER'),
              ),
            ],
          ),
        ),
      );
      detailMotif.dispose();
      if (resultat == null) return;
      motif = resultat;
    } else {
      final today = heureCameroun(DateTime.now());
      final todayDate = DateTime(today.year, today.month, today.day);
      final activeContracts = _contrats.where((contract) {
        final start = _date(contract['date_debut']);
        final end = _date(contract['date_fin']);
        return contract['logement_id']?.toString() ==
                logement['id']?.toString() &&
            contract['statut'] == 'ACTIF' &&
            contract['archive'] != true &&
            start != null &&
            end != null &&
            !start.isAfter(todayDate) &&
            !end.isBefore(todayDate);
      }).toList();
      if (activeContracts.isNotEmpty) {
        prochaineEcheance = DateTime(today.year, today.month, today.day);
        final result = await showDialog<DateTime>(
          context: context,
          builder: (dialogContext) => StatefulBuilder(
            builder: (dialogContext, refresh) => AlertDialog(
              title: const Text('Réactiver le logement'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Un contrat est toujours actif. Confirmez ou choisissez la prochaine date de paiement. Aucun loyer ne sera créé pour la période suspendue.',
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final selected = await showDatePicker(
                        context: dialogContext,
                        initialDate: prochaineEcheance!,
                        firstDate: DateTime(today.year, today.month, today.day),
                        lastDate: DateTime(today.year + 20),
                      );
                      if (selected != null) {
                        refresh(() => prochaineEcheance = selected);
                      }
                    },
                    icon: const Icon(Icons.calendar_month_outlined),
                    label: Text(
                      'Prochaine échéance : ${_jour(prochaineEcheance)}',
                    ),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('ANNULER'),
                ),
                FilledButton(
                  onPressed: () =>
                      Navigator.pop(dialogContext, prochaineEcheance),
                  child: const Text('RÉACTIVER'),
                ),
              ],
            ),
          ),
        );
        if (result == null) return;
        prochaineEcheance = result;
      } else {
        final ok = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Réactiver le logement'),
            content: const Text(
              'Le logement redeviendra disponible. Les informations et l’historique conservés seront réaffichés.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('ANNULER'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('RÉACTIVER'),
              ),
            ],
          ),
        );
        if (ok != true) return;
      }
    }
    await _executerAction(
      () => Supa.changerStatutLogementImmobilier(
        logementId: logement['id'].toString(),
        action: desactive ? 'REACTIVER' : 'DESACTIVER',
        motif: motif,
        prochaineEcheance: prochaineEcheance,
      ),
      desactive ? 'Logement réactivé.' : 'Logement désactivé.',
    );
  }

  Future<void> _ouvrirContactLocataire(
    String? numero, {
    required bool whatsapp,
  }) async {
    if (numero == null || numero.trim().isEmpty) return;
    var digits = numero.replaceAll(RegExp(r'[^0-9]'), '');
    if (whatsapp && digits.length == 9) digits = '237$digits';
    final uri = whatsapp
        ? Uri.parse('https://wa.me/$digits')
        : Uri(scheme: 'sms', path: numero.trim());
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication) &&
        mounted) {
      _message('Impossible d’ouvrir l’application de messagerie.');
    }
  }

  Future<void> _ouvrirDocumentLocataire(String chemin) async {
    try {
      await ApercuDocumentImmobilier.ouvrir(
        context,
        chemin: chemin,
        charger: () => Supa.telechargerDocumentImmobilier(chemin),
      );
    } catch (error) {
      if (mounted) _message('Ouverture impossible : ${texteErreur(error)}');
    }
  }

  Widget _apercuDocumentImmobilier(String chemin) => ApercuDocumentImmobilier(
    key: ValueKey(chemin),
    chemin: chemin,
    charger: () => Supa.telechargerDocumentImmobilier(chemin),
  );

  Widget _actionsDocumentImmobilier(
    Map<String, dynamic> doc, {
    bool dansApercu = false,
  }) {
    final path = doc['chemin']?.toString();
    final contractId = doc['contrat_id']?.toString();
    final documentId = doc['id']?.toString();
    final peutGerer = _proprietaire || _administrateur;
    final peutSupprimer = contractId != null ? peutGerer : _proprietaire;
    if (path == null || path.isEmpty || !peutGerer) {
      return const SizedBox.shrink();
    }
    return Wrap(
      spacing: 4,
      children: [
        IconButton(
          tooltip: 'Télécharger le document',
          onPressed: () async {
            try {
              final url = await Supa.urlDocumentImmobilier(
                path,
                telecharger: true,
              );
              if (!await launchUrl(
                Uri.parse(url),
                mode: LaunchMode.externalApplication,
              )) {
                throw StateError('Téléchargement impossible.');
              }
            } catch (error) {
              if (mounted) {
                _message('Téléchargement impossible : ${texteErreur(error)}');
              }
            }
          },
          icon: const Icon(Icons.download_outlined, size: 18),
        ),
        if ((contractId != null || documentId != null) && peutSupprimer)
          IconButton(
            tooltip: 'Supprimer le document',
            onPressed: () => _supprimerDocumentProfilLocataire(
              doc,
              fermerApercu: dansApercu,
            ),
            icon: const Icon(Icons.delete_outline, size: 18),
          ),
      ],
    );
  }

  Future<void> _visualiserDocumentLocataire(Map<String, dynamic> doc) async {
    final chemin = doc['chemin']?.toString();
    if (chemin == null || chemin.isEmpty) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(doc['titre']?.toString() ?? 'Document'),
        content: SizedBox(
          width: 900,
          height: MediaQuery.sizeOf(dialogContext).height * 0.72,
          child: _apercuDocumentImmobilier(chemin),
        ),
        actions: [
          _actionsDocumentImmobilier(doc, dansApercu: true),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('FERMER'),
          ),
        ],
      ),
    );
  }

  Future<void> _supprimerDocumentProfilLocataire(
    Map<String, dynamic> doc, {
    bool fermerApercu = false,
  }) async {
    if (!_proprietaire && !_administrateur) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Supprimer ce document ?'),
        content: const Text(
          'Le document ne sera plus disponible dans le profil du locataire.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('ANNULER'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('SUPPRIMER'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      final contractId = doc['contrat_id']?.toString();
      final documentId = doc['id']?.toString();
      if (contractId != null) {
        await Supa.retirerDocumentContratImmobilier(contractId);
      } else if (documentId != null) {
        await Supa.supprimerDocumentProfilLocataireImmobilier(documentId);
      } else {
        return;
      }
      if (!mounted) return;
      if (fermerApercu) Navigator.of(context).pop();
      final selected = _chercher(
        _locataires,
        (row) => row['id']?.toString() == _locataireSelectionneId,
      );
      if (selected != null) await _selectionnerLocataire(selected);
      _messageResultatAction('Document supprimé du profil.');
    } catch (error) {
      if (mounted) _message('Suppression impossible : ${texteErreur(error)}');
    }
  }

  Future<void> _ouvrirProfilLocataire(Map<String, dynamic> locataire) async {
    final tenantId = locataire['id']?.toString();
    final ownerId = locataire['proprietaire_id']?.toString() ?? _proprietaireId;
    if (tenantId == null || ownerId == null) return;
    List<Map<String, dynamic>> customDocs = [];
    if (_peutGerer) {
      try {
        customDocs = await Supa.getImmobilierDocumentsLocataire(
          proprietaireId: ownerId,
          locataireId: tenantId,
        );
      } catch (error) {
        if (mounted)
          _message('Documents indisponibles : ${texteErreur(error)}');
      }
    }
    _afficherClotureLocataire = false;
    _typeClotureLocataire = 'RESILIE';
    _erreurClotureLocataire = null;
    var locataireAffiche = locataire;
    var versionChargementProfil = 0;
    var ongletProfil = 'Documents';
    String? contratProfilModalOuvertId;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refreshProfil) {
          final locataire = locataireAffiche;
          final tenantId = locataire['id']?.toString();

          void naviguerLocataire(Map<String, dynamic> suivant) {
            final suivantId = suivant['id']?.toString();
            final suivantOwnerId =
                suivant['proprietaire_id']?.toString() ?? _proprietaireId;
            if (suivantId == null || suivantOwnerId == null) return;
            final version = ++versionChargementProfil;
            refreshProfil(() {
              locataireAffiche = suivant;
              customDocs = [];
              contratProfilModalOuvertId = null;
              _afficherClotureLocataire = false;
              _typeClotureLocataire = 'RESILIE';
              _erreurClotureLocataire = null;
            });
            if (!_peutGerer) return;
            unawaited(() async {
              try {
                final documents = await Supa.getImmobilierDocumentsLocataire(
                  proprietaireId: suivantOwnerId,
                  locataireId: suivantId,
                );
                if (!mounted ||
                    !dialogContext.mounted ||
                    version != versionChargementProfil)
                  return;
                refreshProfil(() => customDocs = documents);
              } catch (error) {
                if (!mounted ||
                    !dialogContext.mounted ||
                    version != versionChargementProfil)
                  return;
                _message('Documents indisponibles : ${texteErreur(error)}');
              }
            }());
          }

          final unit = _chercher(
            _logements,
            (e) => e['id']?.toString() == locataire['logement_id']?.toString(),
          );
          final unitName = unit?['nom']?.toString().trim() ?? '';
          final unitLabel = unitName.isNotEmpty
              ? unitName
              : unit?['reference']?.toString() ?? '—';
          final tenantContracts =
              _contrats
                  .where((e) => e['locataire_id']?.toString() == tenantId)
                  .toList()
                ..sort(
                  (a, b) => (_date(b['date_debut']) ?? DateTime(1900))
                      .compareTo(_date(a['date_debut']) ?? DateTime(1900)),
                );
          final tenantPayments = _historiquePaiementsAvecRemboursements(
            paiements: _paiements,
            recus: _recus,
            locataireId: tenantId,
          );
          final docs =
              <Map<String, dynamic>>[
                ...customDocs.map(
                  (doc) => {
                    ...doc,
                    'date': doc['date_document'],
                    'chemin': doc['document_path'],
                  },
                ),
                for (final contract in tenantContracts)
                  if (contract['document_path']?.toString().isNotEmpty == true)
                    {
                      'titre': 'Contrat de location',
                      'categorie': 'CONTRAT',
                      'id': contract['id'],
                      'contrat_id': contract['id'],
                      'contrat_actif': contract['statut'] == 'ACTIF',
                      'date': contract['date_debut'] ?? contract['created_at'],
                      'chemin': contract['document_path'],
                    },
                for (final payment in tenantPayments)
                  if (payment['justificatif_path']?.toString().isNotEmpty ==
                      true)
                    {
                      'titre':
                          'Reçu de paiement · ${payment['nature'] ?? 'Paiement'}',
                      'categorie': 'RECU',
                      'date': payment['date_paiement'] ?? payment['created_at'],
                      'chemin': payment['justificatif_path'],
                    },
                for (final invoice in _factures)
                  if (invoice['locataire_id']?.toString() == tenantId &&
                      invoice['document_path']?.toString().isNotEmpty == true)
                    {
                      'titre': invoice['libelle'] ?? 'Facture',
                      'categorie': 'FACTURE',
                      'date': invoice['date_limite'] ?? invoice['created_at'],
                      'chemin': invoice['document_path'],
                    },
              ]..sort(
                (a, b) => (_date(b['date']) ?? DateTime(1900)).compareTo(
                  _date(a['date']) ?? DateTime(1900),
                ),
              );
          final phone = locataire['telephone']?.toString() ?? '';
          final whatsapp =
              (locataire['whatsapp']?.toString().trim().isNotEmpty ?? false)
              ? locataire['whatsapp']?.toString()
              : phone;
          final releaseDate =
              locataire['date_sortie'] ??
              (tenantContracts.isEmpty
                  ? null
                  : tenantContracts.first['date_fin']);

          final screen = MediaQuery.sizeOf(dialogContext);
          final compact = screen.width < 760;
          final displayName =
              '${locataire['prenom'] ?? ''} ${locataire['nom'] ?? ''}'.trim();
          final building = _chercher(
            _immeubles,
            (item) =>
                item['id']?.toString() == unit?['immeuble_id']?.toString(),
          );
          final buildingName = building?['nom']?.toString() ?? '—';
          const ink = Color(0xFF202637);
          const muted = Color(0xFF697386);
          const red = Color(0xFF9F2034);
          const border = Color(0xFFE1E5EC);

          Widget info(IconData icon, String label, String value) => Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 18, color: red),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: const TextStyle(color: muted, fontSize: 11),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      value,
                      style: const TextStyle(
                        color: ink,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          );

          Widget documentRows() => docs.isEmpty
              ? _messageVide('Aucun document enregistré.')
              : Column(
                  children: [
                    for (final doc in docs)
                      InkWell(
                        onTap: () =>
                            _ouvrirDocumentLocataire(doc['chemin'].toString()),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.picture_as_pdf_outlined,
                                color: red,
                                size: 18,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  doc['titre']?.toString() ?? 'Document',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: ink,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const SizedBox(width: 8),
                              _badge(
                                (doc['categorie'] ?? 'DOCUMENT')
                                    .toString()
                                    .replaceAll('_', ' '),
                                red,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                _jour(doc['date']),
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: muted,
                                ),
                              ),
                              const SizedBox(width: 4),
                              const Icon(
                                Icons.open_in_new,
                                size: 15,
                                color: muted,
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                );

          Widget paymentRows() {
            if (!_financeVisible) return _accesFinanceGestionnaire();
            if (tenantPayments.isEmpty)
              return _messageVide('Aucun paiement enregistré.');
            return Column(
              children: [
                for (final payment in tenantPayments)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 7),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.payments_outlined,
                          color: red,
                          size: 17,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                payment['nature'] == 'REMBOURSEMENT_CAUTION'
                                    ? 'Remboursement de caution'
                                    : payment['nature']?.toString() ??
                                          'Paiement',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: ink,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${_jour(payment['date_paiement'])} · ${payment['mode_paiement'] ?? '—'}'
                                '${payment['reference_transaction']?.toString().trim().isNotEmpty == true ? ' · ${payment['reference_transaction']}' : ''}',
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: muted,
                                ),
                              ),
                              if (_joursRetardPaiement(payment) > 0)
                                Padding(
                                  padding: const EdgeInsets.only(top: 5),
                                  child: _badge(
                                    'Payé avec ${_joursRetardPaiement(payment)} j de retard',
                                    const Color(0xFFB42318),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        Text(
                          '${payment['sens'] == 'SORTIE' ? '−' : '+'}${_montant(payment['montant'])} FCFA',
                          style: TextStyle(
                            fontSize: 11,
                            color: payment['sens'] == 'SORTIE'
                                ? const Color(0xFFDC2626)
                                : ink,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (payment['justificatif_path']
                                ?.toString()
                                .isNotEmpty ==
                            true)
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            tooltip: 'Ouvrir le reçu',
                            onPressed: () => _ouvrirDocumentLocataire(
                              payment['justificatif_path'].toString(),
                            ),
                            icon: const Icon(
                              Icons.receipt_long_outlined,
                              size: 17,
                              color: red,
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            );
          }

          Widget contractRows() => tenantContracts.isEmpty
              ? _messageVide('Aucun contrat enregistré.')
              : Column(
                  children: [
                    for (final contract in tenantContracts)
                      Builder(
                        builder: (context) {
                          final contractId = contract['id']?.toString() ?? '';
                          final cle = 'contract:$contractId';
                          final ouvert = contratProfilModalOuvertId == cle;
                          return Column(
                            children: [
                              ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                leading: const Icon(
                                  Icons.description_outlined,
                                  color: red,
                                  size: 19,
                                ),
                                title: Text(
                                  '${_jour(contract['date_debut'])} → ${_jour(contract['date_fin'])}',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: ink,
                                  ),
                                ),
                                subtitle: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _financeVisible
                                          ? 'Total ${_montant(contract['montant_total_attendu'])} FCFA · versé ${_montant(contract['montant_verse'])} FCFA · reste ${_montant(contract['montant_restant'])} FCFA${_resumeVersementInitial(contract)}'
                                          : 'Contrat ${contract['confirme_par_proprietaire'] == true ? 'confirmé par le propriétaire' : 'à confirmer'}',
                                      style: const TextStyle(
                                        fontSize: 11,
                                        color: muted,
                                      ),
                                    ),
                                    if (contract['renouvellement_effectue_le'] !=
                                        null)
                                      Text(
                                        _resumeRenouvellementContrat(
                                          contract,
                                        ).trim(),
                                        style: const TextStyle(
                                          fontSize: 11,
                                          color: muted,
                                        ),
                                      ),
                                    if (_nombre(
                                          contract['jours_retard_renouvellement'],
                                        ) >
                                        0)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 5),
                                        child: _badgeRetardRenouvellement(
                                          contract,
                                        ),
                                      ),
                                  ],
                                ),
                                trailing: _badge(
                                  _libelleStatutContrat(
                                    contract['statut']?.toString(),
                                  ),
                                  _couleurStatutContrat(
                                    contract['statut']?.toString(),
                                  ),
                                ),
                                onTap: () => refreshProfil(() {
                                  contratProfilModalOuvertId = ouvert
                                      ? null
                                      : cle;
                                }),
                              ),
                              if (ouvert)
                                Container(
                                  width: double.infinity,
                                  margin: const EdgeInsets.fromLTRB(
                                    28,
                                    0,
                                    0,
                                    10,
                                  ),
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF8FAFC),
                                    border: Border.all(color: border),
                                    borderRadius: BorderRadius.circular(9),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Text(
                                        'Début ${_jour(contract['date_debut'])} · Fin ${_jour(contract['date_fin'])}',
                                        style: const TextStyle(
                                          color: ink,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      const SizedBox(height: 5),
                                      Text(
                                        'Loyer ${_montant(contract['loyer_mensuel'])} FCFA · Caution ${_montant(contract['montant_caution'])} FCFA',
                                        style: const TextStyle(
                                          color: muted,
                                          fontSize: 11,
                                        ),
                                      ),
                                      const SizedBox(height: 10),
                                      if (contract['document_path']
                                              ?.toString()
                                              .isNotEmpty ==
                                          true)
                                        SizedBox(
                                          height: 360,
                                          child: ClipRRect(
                                            borderRadius: BorderRadius.circular(
                                              7,
                                            ),
                                            child: _apercuDocumentImmobilier(
                                              contract['document_path']
                                                  .toString(),
                                            ),
                                          ),
                                        )
                                      else
                                        const Text(
                                          'Aucun document n’est joint à ce contrat.',
                                          style: TextStyle(
                                            color: muted,
                                            fontSize: 11,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                            ],
                          );
                        },
                      ),
                  ],
                );

          Widget panel(String title, Widget content, {Widget? action}) =>
              Container(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                decoration: BoxDecoration(
                  color: Colors.white,
                  border: Border.all(color: border),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            title,
                            style: const TextStyle(
                              color: ink,
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        if (action != null) action,
                      ],
                    ),
                    const Divider(height: 14),
                    Material(type: MaterialType.transparency, child: content),
                  ],
                ),
              );

          final Widget leftPanel = switch (ongletProfil) {
            'Contrats' => panel('Contrats', contractRows()),
            'Paiements' => panel('Historique des paiements', paymentRows()),
            'Historique' => panel(
              'Historique du locataire',
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_proprietaire || _administrateur)
                    _panneauClotureLocataire(
                      locataire,
                      refreshProfil: refreshProfil,
                      dialogContext: dialogContext,
                    ),
                  contractRows(),
                  if (!_gestionnaire) ...[
                    const Divider(height: 12),
                    paymentRows(),
                  ],
                ],
              ),
              action:
                  tenantContracts.isEmpty &&
                      (_gestionnaire || tenantPayments.isEmpty)
                  ? null
                  : IconButton(
                      tooltip: 'Imprimer l’historique en PDF',
                      onPressed: () => _imprimerHistoriqueProfilLocataire(
                        locataire,
                        contracts: tenantContracts,
                        payments: tenantPayments,
                        dues: _echeances
                            .where(
                              (row) =>
                                  row['locataire_id']?.toString() == tenantId,
                            )
                            .toList(),
                        bills: _factures
                            .where(
                              (row) =>
                                  row['locataire_id']?.toString() == tenantId,
                            )
                            .toList(),
                        documents: docs,
                      ),
                      icon: const Icon(Icons.print_outlined, size: 19),
                    ),
            ),
            _ => panel(
              'Documents',
              documentRows(),
              action: _peutCreerDossierLocatif
                  ? FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: red,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                      ),
                      onPressed: () async {
                        Navigator.pop(dialogContext);
                        await _ajouterDocumentLocataire(locataire);
                        if (mounted) await _ouvrirProfilLocataire(locataire);
                      },
                      icon: const Icon(Icons.add, size: 16),
                      label: const Text(
                        'Ajouter un document',
                        style: TextStyle(fontSize: 11),
                      ),
                    )
                  : null,
            ),
          };
          final Widget rightPanel = _gestionnaire
              ? panel('Documents', documentRows())
              : switch (ongletProfil) {
                  'Documents' => panel(
                    'Historique des paiements',
                    paymentRows(),
                  ),
                  'Contrats' => panel(
                    'Historique des paiements',
                    paymentRows(),
                  ),
                  'Paiements' => panel('Contrats', contractRows()),
                  _ => panel('Documents', documentRows()),
                };

          return Dialog(
            insetPadding: EdgeInsets.symmetric(
              horizontal: compact ? 8 : 24,
              vertical: 12,
            ),
            backgroundColor: const Color(0xFFF8F9FB),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            child: SizedBox(
              width: (screen.width - (compact ? 16 : 48))
                  .clamp(300.0, 1080.0)
                  .toDouble(),
              height: (screen.height - 24).clamp(320.0, 900.0).toDouble(),
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 10, 8),
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: 'Fermer le profil',
                          visualDensity: VisualDensity.compact,
                          onPressed: () => Navigator.pop(dialogContext),
                          icon: const Icon(Icons.chevron_left, color: muted),
                        ),
                        const SizedBox(width: 4),
                        const Expanded(
                          child: Text(
                            'Profil locataire',
                            style: TextStyle(
                              color: ink,
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        if (_peutModifierDossiers)
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: red,
                              side: const BorderSide(color: Color(0xFFB85261)),
                              visualDensity: VisualDensity.compact,
                            ),
                            onPressed: _locataireModifiable(locataire)
                                ? () async {
                                    Navigator.pop(dialogContext);
                                    await _modifierLocataire(locataire);
                                    if (mounted) {
                                      final updated =
                                          _chercher(
                                            _locataires,
                                            (e) =>
                                                e['id']?.toString() == tenantId,
                                          ) ??
                                          locataire;
                                      await _ouvrirProfilLocataire(updated);
                                    }
                                  }
                                : null,
                            icon: const Icon(Icons.edit_outlined, size: 15),
                            label: const Text(
                              'Modifier le profil',
                              style: TextStyle(fontSize: 11),
                            ),
                          ),
                        _navigationProfilsLocataires(
                          locataireId: tenantId,
                          onSelection: naviguerLocataire,
                        ),
                        IconButton(
                          onPressed: () => Navigator.pop(dialogContext),
                          icon: const Icon(Icons.close, size: 19),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        border: Border.all(color: border),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: compact
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  children: [
                                    CircleAvatar(
                                      radius: 23,
                                      backgroundColor: const Color(0xFFE8EAF0),
                                      child: Text(
                                        displayName.isEmpty
                                            ? '?'
                                            : displayName
                                                  .substring(0, 1)
                                                  .toUpperCase(),
                                        style: const TextStyle(
                                          color: ink,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            displayName,
                                            softWrap: true,
                                            style: const TextStyle(
                                              color: ink,
                                              fontWeight: FontWeight.w800,
                                            ),
                                          ),
                                          const SizedBox(height: 3),
                                          Text(
                                            phone.isEmpty
                                                ? 'Téléphone non renseigné'
                                                : phone,
                                            style: const TextStyle(
                                              color: muted,
                                              fontSize: 12,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 6,
                                  children: [
                                    OutlinedButton.icon(
                                      onPressed: whatsapp?.isNotEmpty == true
                                          ? () => _ouvrirContactLocataire(
                                              whatsapp,
                                              whatsapp: true,
                                            )
                                          : null,
                                      icon: const Icon(
                                        Icons.chat_outlined,
                                        size: 15,
                                      ),
                                      label: const Text('WhatsApp'),
                                    ),
                                    OutlinedButton.icon(
                                      onPressed: phone.isNotEmpty
                                          ? () => _ouvrirContactLocataire(
                                              phone,
                                              whatsapp: false,
                                            )
                                          : null,
                                      icon: const Icon(
                                        Icons.sms_outlined,
                                        size: 15,
                                      ),
                                      label: const Text('Message'),
                                    ),
                                  ],
                                ),
                                const Divider(height: 18),
                                Wrap(
                                  spacing: 12,
                                  runSpacing: 12,
                                  children: [
                                    SizedBox(
                                      width: (screen.width - 80) / 2,
                                      child: info(
                                        Icons.apartment_outlined,
                                        'Immeuble',
                                        buildingName,
                                      ),
                                    ),
                                    SizedBox(
                                      width: (screen.width - 80) / 2,
                                      child: info(
                                        Icons.home_outlined,
                                        'Unité',
                                        unitLabel,
                                      ),
                                    ),
                                    SizedBox(
                                      width: (screen.width - 80) / 2,
                                      child: info(
                                        Icons.event_outlined,
                                        'Date d’entrée',
                                        _jour(locataire['date_entree']),
                                      ),
                                    ),
                                    SizedBox(
                                      width: (screen.width - 80) / 2,
                                      child: info(
                                        Icons.event_busy_outlined,
                                        'Date de libération',
                                        _jour(releaseDate),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            )
                          : Row(
                              children: [
                                CircleAvatar(
                                  radius: 28,
                                  backgroundColor: const Color(0xFFE8EAF0),
                                  child: Text(
                                    displayName.isEmpty
                                        ? '?'
                                        : displayName
                                              .substring(0, 1)
                                              .toUpperCase(),
                                    style: const TextStyle(
                                      color: ink,
                                      fontSize: 18,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                SizedBox(
                                  width: 200,
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        displayName,
                                        softWrap: true,
                                        style: const TextStyle(
                                          color: ink,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        phone.isEmpty
                                            ? 'Téléphone non renseigné'
                                            : phone,
                                        style: const TextStyle(
                                          color: muted,
                                          fontSize: 12,
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      Wrap(
                                        spacing: 5,
                                        children: [
                                          OutlinedButton.icon(
                                            onPressed:
                                                whatsapp?.isNotEmpty == true
                                                ? () => _ouvrirContactLocataire(
                                                    whatsapp,
                                                    whatsapp: true,
                                                  )
                                                : null,
                                            icon: const Icon(
                                              Icons.chat_outlined,
                                              size: 13,
                                            ),
                                            label: const Text(
                                              'WhatsApp',
                                              style: TextStyle(fontSize: 10),
                                            ),
                                          ),
                                          OutlinedButton.icon(
                                            onPressed: phone.isNotEmpty
                                                ? () => _ouvrirContactLocataire(
                                                    phone,
                                                    whatsapp: false,
                                                  )
                                                : null,
                                            icon: const Icon(
                                              Icons.sms_outlined,
                                              size: 13,
                                            ),
                                            label: const Text(
                                              'Message',
                                              style: TextStyle(fontSize: 10),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                                const VerticalDivider(width: 20),
                                Expanded(
                                  child: info(
                                    Icons.apartment_outlined,
                                    'Immeuble',
                                    buildingName,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: info(
                                    Icons.home_outlined,
                                    'Unité',
                                    unitLabel,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: info(
                                    Icons.event_outlined,
                                    'Date d’entrée',
                                    _jour(locataire['date_entree']),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: info(
                                    Icons.event_busy_outlined,
                                    'Date de libération',
                                    _jour(releaseDate),
                                  ),
                                ),
                              ],
                            ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Row(
                      children: [
                        for (final tab in [
                          ('Historique', Icons.schedule),
                          ('Contrats', Icons.description_outlined),
                          if (!_gestionnaire)
                            ('Paiements', Icons.payments_outlined),
                          ('Documents', Icons.folder_outlined),
                        ])
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 3),
                            child: TextButton.icon(
                              onPressed: () =>
                                  refreshProfil(() => ongletProfil = tab.$1),
                              icon: Icon(tab.$2, size: 16),
                              label: Text(tab.$1),
                              style: TextButton.styleFrom(
                                foregroundColor: ongletProfil == tab.$1
                                    ? red
                                    : muted,
                                backgroundColor: ongletProfil == tab.$1
                                    ? const Color(0xFFF7E9EC)
                                    : Colors.transparent,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(7),
                                ),
                                textStyle: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const Divider(height: 1, color: border),
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(12),
                      child: compact
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                leftPanel,
                                const SizedBox(height: 10),
                                rightPanel,
                              ],
                            )
                          : Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(child: leftPanel),
                                const SizedBox(width: 12),
                                Expanded(child: rightPanel),
                              ],
                            ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _ajouterDocumentLocataire(Map<String, dynamic> locataire) async {
    if (!_peutModifierDossiers || _proprietaireId == null) return;
    final title = TextEditingController();
    var category = 'CONTRAT';
    var documentDate = DateTime.now();
    PlatformFile? selectedFile;
    Uint8List? selectedBytes;
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refresh) => AlertDialog(
          title: const Text('Ajouter un document au profil'),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: category,
                  decoration: const InputDecoration(labelText: 'Catégorie'),
                  items: const [
                    DropdownMenuItem(value: 'CONTRAT', child: Text('Contrat')),
                    DropdownMenuItem(
                      value: 'INTERPELLATION',
                      child: Text('Interpellation'),
                    ),
                    DropdownMenuItem(
                      value: 'MISE_EN_DEMEURE',
                      child: Text('Lettre de mise en demeure'),
                    ),
                    DropdownMenuItem(
                      value: 'AVERTISSEMENT',
                      child: Text('Avertissement'),
                    ),
                    DropdownMenuItem(value: 'RECU', child: Text('Reçu')),
                    DropdownMenuItem(value: 'TAXE', child: Text('Taxe')),
                    DropdownMenuItem(value: 'IMPORT', child: Text('Import')),
                    DropdownMenuItem(
                      value: 'DROIT_ENREGISTREMENT',
                      child: Text('Droit d’enregistrement'),
                    ),
                    DropdownMenuItem(value: 'FACTURE', child: Text('Facture')),
                    DropdownMenuItem(value: 'AUTRE', child: Text('Autre')),
                  ],
                  onChanged: (value) =>
                      refresh(() => category = value ?? category),
                ),
                const SizedBox(height: 10),
                _champ(title, 'Titre du document'),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () async {
                    final date = await showDatePicker(
                      context: dialogContext,
                      initialDate: documentDate,
                      firstDate: DateTime(1900),
                      lastDate: DateTime.now().add(const Duration(days: 3650)),
                    );
                    if (date != null) refresh(() => documentDate = date);
                  },
                  icon: const Icon(Icons.event_outlined),
                  label: Text('Date : ${_jour(documentDate)}'),
                ),
                OutlinedButton.icon(
                  onPressed: () async {
                    final files = await FilePicker.pickFiles(
                      type: FileType.custom,
                      allowedExtensions: const [
                        'pdf',
                        'jpg',
                        'jpeg',
                        'png',
                        'webp',
                      ],
                    );
                    if (files.isNotEmpty) {
                      final file = files.first;
                      final bytes = await file.readAsBytes();
                      refresh(() {
                        selectedFile = file;
                        selectedBytes = bytes;
                      });
                    }
                  },
                  icon: const Icon(Icons.attach_file),
                  label: Text(
                    selectedFile?.name ?? 'Choisir un PDF ou une image',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('ANNULER'),
            ),
            FilledButton(
              onPressed: selectedFile == null || title.text.trim().isEmpty
                  ? null
                  : () => Navigator.pop(dialogContext, true),
              child: const Text('ENREGISTRER'),
            ),
          ],
        ),
      ),
    );
    if (result == true && selectedFile != null && selectedBytes != null) {
      await _executerAction(() async {
        final file = selectedFile!;
        final extension = file.extension?.toLowerCase() ?? 'pdf';
        final contentType = extension == 'pdf'
            ? 'application/pdf'
            : extension == 'png'
            ? 'image/png'
            : extension == 'webp'
            ? 'image/webp'
            : 'image/jpeg';
        final path = await Supa.televerserDocumentImmobilier(
          proprietaireId: _responsable(locataire),
          nomFichier: file.name,
          contenu: selectedBytes!,
          typeContenu: contentType,
        );
        await Supa.ajouterDocumentImmobilierLocataire(
          proprietaireId: _responsable(locataire),
          locataireId: locataire['id'].toString(),
          categorie: category,
          titre: title.text,
          dateDocument: documentDate,
          documentPath: path,
        );
      }, 'Document ajouté au profil.');
    }
    title.dispose();
  }

  Widget _sectionLocataires() {
    final rows = _locatairesNavigation;
    final liste = _panneau(
      titre: 'Locataires enregistrés',
      sousTitre: '${rows.length} profil(s)',
      contenu: rows.isEmpty
          ? _messageVide('Aucun locataire enregistré.')
          : Column(
              children: [
                for (final row in rows)
                  _ligneSituation(row, selectionDansListe: true),
              ],
            ),
    );
    final profil = _panneauProfilLocataire();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _titreSection(
          'Locataires',
          _gestionnaire
              ? 'Nom, logement et statut de paiement'
              : 'Profils locataires et historique',
          action: _peutCreerDossierLocatif
              ? FilledButton.icon(
                  onPressed: _nouveauLocataire,
                  icon: const Icon(Icons.person_add_alt_1),
                  label: const Text('NOUVEAU LOCATAIRE'),
                )
              : null,
        ),
        const SizedBox(height: 12),
        if (_actionsDossiersLocataires.isNotEmpty) ...[
          _panneauSuiviActionsDossiers(),
          const SizedBox(height: 12),
        ],
        LayoutBuilder(
          builder: (context, constraints) {
            final profileExpanded =
                _profilLocataireEtendu && _locataireSelectionneId != null;
            if (profileExpanded) return profil;
            if (constraints.maxWidth < 720) {
              if (_locataireSelectionneId != null) return profil;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [liste],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 5, child: liste),
                const SizedBox(width: 12),
                Expanded(flex: 7, child: profil),
              ],
            );
          },
        ),
      ],
    );
  }

  List<Map<String, dynamic>> get _actionsDossiersLocataires =>
      _actionsImmobilier.where((action) {
        final type = action['type_action']?.toString() ?? '';
        return (type.startsWith('LOCATAIRE_') || type.startsWith('CONTRAT_')) &&
            (action['statut'] == 'EN_ATTENTE_PROPRIETAIRE' ||
                action['statut'] == 'REFUSEE' ||
                (type == 'LOCATAIRE_CREER' && action['statut'] == 'BROUILLON'));
      }).toList();

  List<Map<String, dynamic>> get _recusEnAttente => _recus
      .where((recu) => recu['statut'] == 'EN_ATTENTE_PROPRIETAIRE')
      .toList();

  Widget _panneauSuiviActionsDossiers() => _panneau(
    titre: 'Suivi des demandes locataires et contrats',
    sousTitre: '${_actionsDossiersLocataires.length} demande(s)',
    contenu: Column(
      children: [
        for (final action in _actionsDossiersLocataires)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.assignment_outlined),
            title: Text(action['titre']?.toString() ?? 'Demande immobilière'),
            subtitle: Text(
              '${action['details'] ?? ''} · ${_dateHeureCameroun(action['soumise_le'])}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _badgeStatutActionImmobilier(action['statut']?.toString()),
                if (_peutSupprimerDemandeImmobiliere(action))
                  IconButton(
                    tooltip: 'Supprimer la demande',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.delete_outline, size: 18),
                    onPressed: () => _supprimerDemandeImmobiliere(action),
                  ),
              ],
            ),
            onTap: () => _ouvrirActionHistoriqueDansProfil(action),
          ),
      ],
    ),
  );

  String? _libelleStatutActionImmobilier(String? statut) => switch (statut) {
    'EN_ATTENTE_PROPRIETAIRE' => 'En attente',
    'VALIDEE' => null,
    'REFUSEE' => 'Rejeté',
    'BROUILLON' => 'Brouillon',
    _ => null,
  };

  Widget _badgeStatutActionImmobilier(String? statut) {
    final libelle = _libelleStatutActionImmobilier(statut);
    if (libelle == null) return const SizedBox.shrink();
    return _badge(libelle, _couleurStatutActionImmobilier(statut));
  }

  Color _couleurStatutActionImmobilier(String? statut) => switch (statut) {
    'EN_ATTENTE_PROPRIETAIRE' => const Color(0xFFD97706),
    'VALIDEE' => const Color(0xFF16A34A),
    'REFUSEE' => const Color(0xFFDC2626),
    'BROUILLON' => const Color(0xFF64748B),
    _ => const Color(0xFF64748B),
  };

  Future<void> _ouvrirActionHistoriqueDansProfil(Map<String, dynamic> action) {
    if (action['type_action'] == 'LOCATAIRE_CREER' &&
        action['statut'] == 'BROUILLON') {
      return _nouveauLocataire(actionExistante: action);
    }
    return _ouvrirActionImmobilier(action);
  }

  bool _peutSupprimerDemandeImmobiliere(Map<String, dynamic> action) {
    final statut = action['statut']?.toString();
    final type = action['type_action']?.toString() ?? '';
    if (_proprietaire || _administrateur) {
      return const {
        'BROUILLON',
        'EN_ATTENTE_PROPRIETAIRE',
        'REFUSEE',
      }.contains(statut);
    }
    if (!_gestionnaire) return false;
    if (type == 'LOCATAIRE_CREER') return statut == 'BROUILLON';
    return (type.startsWith('CONTRAT_') || type.startsWith('FACTURE_')) &&
        const {'BROUILLON', 'REFUSEE'}.contains(statut);
  }

  Future<void> _supprimerDemandeImmobiliere(Map<String, dynamic> action) async {
    if (!_peutSupprimerDemandeImmobiliere(action)) return;
    final id = action['id']?.toString();
    if (id == null) return;
    final confirme = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Supprimer cette demande ?'),
        content: const Text('La demande sera définitivement supprimée.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('ANNULER'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('SUPPRIMER'),
          ),
        ],
      ),
    );
    if (confirme != true || !mounted) return;
    try {
      await Supa.supprimerDemandeImmobiliere(id);
      if (!mounted) return;
      if (_actionSelectionneeId == id) _actionSelectionneeId = null;
      await _charger(afficherChargement: false);
      if (mounted) _message('Demande supprimée.');
    } catch (error) {
      if (mounted) _message('Suppression impossible : ${texteErreur(error)}');
    }
  }

  Future<void> _modifierDemandeContratAncien(
    Map<String, dynamic> action,
  ) async {
    final donnees = action['donnees'] is Map
        ? Map<String, dynamic>.from(action['donnees'] as Map)
        : <String, dynamic>{};
    final champs = <String, String>{
      'date_debut': 'Date de début (AAAA-MM-JJ)',
      'date_fin': 'Date de fin (AAAA-MM-JJ)',
      'premiere_echeance': 'Première échéance (AAAA-MM-JJ)',
      'loyer_mensuel': 'Loyer mensuel (FCFA)',
      'montant_caution': 'Caution (FCFA)',
      'index_eau': 'Index eau',
      'index_electricite': 'Index électricité',
    };
    final controllers = {
      for (final cle in champs.keys)
        cle: TextEditingController(text: donnees[cle]?.toString() ?? ''),
    };
    var frequence = donnees['frequence']?.toString() ?? 'MENSUELLE';
    final frequences = <String>{
      'MENSUELLE',
      'BIMENSUELLE',
      'TRIMESTRIELLE',
      'SEMESTRIELLE',
      'ANNUELLE',
      'TOTALITE',
      frequence,
    };
    final choix = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refresh) => AlertDialog(
          title: const Text('Modifier la demande de contrat'),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final champ in champs.entries) ...[
                    TextField(
                      controller: controllers[champ.key],
                      decoration: InputDecoration(labelText: champ.value),
                    ),
                    const SizedBox(height: 8),
                  ],
                  DropdownButtonFormField<String>(
                    initialValue: frequence,
                    decoration: const InputDecoration(labelText: 'Fréquence'),
                    items: [
                      for (final valeur in frequences)
                        DropdownMenuItem(value: valeur, child: Text(valeur)),
                    ],
                    onChanged: (value) =>
                        refresh(() => frequence = value ?? frequence),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('ANNULER'),
            ),
            OutlinedButton(
              onPressed: () => Navigator.pop(dialogContext, 'brouillon'),
              child: const Text('BROUILLON'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, 'soumettre'),
              child: const Text('SOUMETTRE'),
            ),
          ],
        ),
      ),
    );
    if (choix != null) {
      final debut = DateTime.tryParse(controllers['date_debut']!.text.trim());
      final fin = DateTime.tryParse(controllers['date_fin']!.text.trim());
      final echeance = DateTime.tryParse(
        controllers['premiere_echeance']!.text.trim(),
      );
      final loyer = int.tryParse(controllers['loyer_mensuel']!.text.trim());
      final caution = int.tryParse(controllers['montant_caution']!.text.trim());
      if (debut == null ||
          fin == null ||
          echeance == null ||
          fin.isBefore(debut) ||
          echeance.isBefore(debut) ||
          echeance.isAfter(fin) ||
          loyer == null ||
          loyer <= 0 ||
          caution == null ||
          caution < 0) {
        if (mounted) _message('Vérifiez les dates, le loyer et la caution.');
      } else {
        donnees.addAll({
          'date_debut': debut.toIso8601String().split('T').first,
          'date_fin': fin.toIso8601String().split('T').first,
          'premiere_echeance': echeance.toIso8601String().split('T').first,
          'loyer_mensuel': loyer,
          'montant_caution': caution,
          'index_eau':
              double.tryParse(controllers['index_eau']!.text.trim()) ?? 0,
          'index_electricite':
              double.tryParse(controllers['index_electricite']!.text.trim()) ??
              0,
          'frequence': frequence,
        });
        try {
          final id = await Supa.enregistrerBrouillonContratImmobilier(
            actionId: action['id'].toString(),
            proprietaireId: action['proprietaire_id'].toString(),
            typeAction: 'CONTRAT_CREER',
            titre: action['titre']?.toString() ?? 'Contrat',
            details: action['details']?.toString() ?? '',
            donnees: donnees,
          );
          if (choix == 'soumettre')
            await Supa.soumettreBrouillonContratImmobilier(id);
          if (mounted) {
            await _charger(afficherChargement: false);
            if (mounted)
              _message(
                choix == 'brouillon'
                    ? 'Contrat enregistré en brouillon.'
                    : 'Demande soumise au propriétaire.',
              );
          }
        } catch (error) {
          if (mounted)
            _message('Enregistrement impossible : ${texteErreur(error)}');
        }
      }
    }
    for (final controller in controllers.values) {
      controller.dispose();
    }
  }

  Widget _panneauProfilLocataire() {
    final compact = MediaQuery.sizeOf(context).width < 720;
    final locataire = _chercher(
      _locataires,
      (row) => row['id']?.toString() == _locataireSelectionneId,
    );
    const ink = Color(0xFF202637);
    const muted = Color(0xFF697386);
    const red = Color(0xFF9F2034);
    const border = Color(0xFFE1E5EC);

    if (locataire == null) {
      return Container(
        constraints: const BoxConstraints(minHeight: 280),
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: border),
          borderRadius: BorderRadius.circular(14),
        ),
        child: const Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircleAvatar(
                radius: 28,
                backgroundColor: Color(0xFFF2EDF4),
                child: Icon(Icons.person_outline, color: Color(0xFF7A6681)),
              ),
              SizedBox(height: 12),
              Text(
                'Aucun locataire sélectionné',
                style: TextStyle(color: ink, fontWeight: FontWeight.w800),
              ),
              SizedBox(height: 5),
              Text(
                'Sélectionnez un locataire dans la liste pour afficher son profil.',
                textAlign: TextAlign.center,
                style: TextStyle(color: muted, fontSize: 12),
              ),
            ],
          ),
        ),
      );
    }

    final tenantId = locataire['id']?.toString();
    final derniereActionLocataire = derniereActionProfilLocataire(
      tenantId,
      _actionsImmobilier,
    );
    final contratEnAttenteValidation = _contratEnAttenteValidationLocataire(
      tenantId,
    );
    final contracts =
        _contrats
            .where((row) => row['locataire_id']?.toString() == tenantId)
            .toList()
          ..sort(
            (a, b) => (_date(b['date_debut']) ?? DateTime(1900)).compareTo(
              _date(a['date_debut']) ?? DateTime(1900),
            ),
          );
    Map<String, dynamic>? contratAProlonger;
    for (final contract in contracts) {
      final contractId = contract['id']?.toString();
      if (contractId != null && !_contratAUnSuccesseur(contract, contracts)) {
        contratAProlonger = contract;
        break;
      }
    }
    final finContratAProlonger = _date(contratAProlonger?['date_fin']);
    final maintenantCameroun = heureCameroun(DateTime.now());
    final aujourdHui = DateTime(
      maintenantCameroun.year,
      maintenantCameroun.month,
      maintenantCameroun.day,
    );
    final renouvellementAutorise =
        finContratAProlonger != null &&
        !aujourdHui.isBefore(
          DateTime(
            finContratAProlonger.year,
            finContratAProlonger.month,
            finContratAProlonger.day,
          ).subtract(const Duration(days: 7)),
        );
    final payments = _historiquePaiementsAvecRemboursements(
      paiements: _paiements,
      recus: _recus,
      locataireId: tenantId,
    );
    final tenantRecus =
        _recus
            .where((row) => row['locataire_id']?.toString() == tenantId)
            .toList()
          ..sort(
            (a, b) =>
                (_date(b['date_paiement'] ?? b['created_at']) ?? DateTime(1900))
                    .compareTo(
                      _date(a['date_paiement'] ?? a['created_at']) ??
                          DateTime(1900),
                    ),
          );
    final dernierContratCloture = dernierContratClotureLocataire(
      tenantId,
      contracts,
    );
    final recuCautionManquant =
        dernierContratCloture != null &&
        !recuCautionValidePourContrat(
          dernierContratCloture['id']?.toString(),
          tenantRecus,
        );
    final tenantDues =
        _echeances
            .where((row) => row['locataire_id']?.toString() == tenantId)
            .toList()
          ..sort(
            (a, b) => '${b['date_limite']}'.compareTo('${a['date_limite']}'),
          );
    final situation = _situationLocataire(tenantId);
    final joursRetardMaximum = situation.joursRetard;
    final libelleStatutProfilActuel = situation.libelle;
    final couleurStatutProfilActuel = situation.couleur;
    final tenantBills =
        _factures
            .where((row) => row['locataire_id']?.toString() == tenantId)
            .toList()
          ..sort(
            (a, b) => '${b['date_limite']}'.compareTo('${a['date_limite']}'),
          );
    final openBills = _facturesOuvertesLocataire(tenantId);
    final recuCautionEnAttente = tenantRecus.any(
      (recu) =>
          recu['contrat_id']?.toString() ==
              dernierContratCloture?['id']?.toString() &&
          recu['type'] == 'REMBOURSEMENT_CAUTION' &&
          recu['statut'] == 'EN_ATTENTE_PROPRIETAIRE',
    );
    final unit = _chercher(
      _logements,
      (row) => row['id']?.toString() == locataire['logement_id']?.toString(),
    );
    final building = _chercher(
      _immeubles,
      (row) => row['id']?.toString() == unit?['immeuble_id']?.toString(),
    );
    final unitName = unit?['nom']?.toString().trim() ?? '';
    final unitLabel = unitName.isNotEmpty
        ? unitName
        : unit?['reference']?.toString() ?? '—';
    final displayName = '${locataire['prenom'] ?? ''} ${locataire['nom'] ?? ''}'
        .trim();
    final phone = locataire['telephone']?.toString() ?? '';
    final whatsapp =
        (locataire['whatsapp']?.toString().trim().isNotEmpty ?? false)
        ? locataire['whatsapp']?.toString()
        : phone;
    final releaseDate =
        locataire['date_sortie'] ??
        (contracts.isEmpty ? null : contracts.first['date_fin']);
    final documents =
        <Map<String, dynamic>>[
          ..._documentsProfilLocataire.map(
            (doc) => {
              ...doc,
              'date': doc['date_document'],
              'chemin': doc['document_path'],
              'contenu': doc['contenu'],
            },
          ),
          for (final contract in contracts)
            if (contract['document_path']?.toString().isNotEmpty == true)
              {
                'titre': 'Contrat de location',
                'categorie': 'CONTRAT',
                'date': contract['date_debut'] ?? contract['created_at'],
                'chemin': contract['document_path'],
              },
          for (final payment in payments)
            if (payment['justificatif_path']?.toString().isNotEmpty == true)
              {
                'titre':
                    'Reçu de paiement · ${payment['nature'] ?? 'Paiement'}',
                'categorie': 'RECU',
                'date': payment['date_paiement'] ?? payment['created_at'],
                'chemin': payment['justificatif_path'],
              },
          for (final invoice in _factures)
            if (invoice['locataire_id']?.toString() == tenantId &&
                invoice['document_path']?.toString().isNotEmpty == true)
              {
                'titre': invoice['libelle'] ?? 'Facture',
                'categorie': 'FACTURE',
                'date': invoice['date_limite'] ?? invoice['created_at'],
                'chemin': invoice['document_path'],
              },
        ]..sort(
          (a, b) => (_date(b['date']) ?? DateTime(1900)).compareTo(
            _date(a['date']) ?? DateTime(1900),
          ),
        );

    Widget documentsPanel() => _chargementDocumentsProfil
        ? const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: CircularProgressIndicator(),
            ),
          )
        : documents.isEmpty
        ? _messageVide('Aucun document enregistré.')
        : Column(
            children: [
              for (final doc in documents)
                Builder(
                  builder: (context) {
                    final id =
                        'document:${doc['id'] ?? doc['chemin'] ?? '${doc['titre']}:${doc['date']}'}';
                    final ouvert = _contratProfilOuvertId == id;
                    final chemin = doc['chemin']?.toString() ?? '';
                    final contenu = doc['contenu']?.toString() ?? '';
                    return Column(
                      children: [
                        ListTile(
                          dense: true,
                          selected: ouvert,
                          selectedTileColor: const Color(0xFFF1F5F9),
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(
                            Icons.picture_as_pdf_outlined,
                            color: red,
                            size: 18,
                          ),
                          title: Text(
                            doc['titre']?.toString() ?? 'Document',
                            style: const TextStyle(fontSize: 12),
                          ),
                          subtitle: Text(
                            '${(doc['categorie'] ?? 'DOCUMENT').toString().replaceAll('_', ' ')} · ${_jour(doc['date'])}',
                            style: const TextStyle(fontSize: 11),
                          ),
                          trailing: Icon(
                            ouvert
                                ? Icons.keyboard_arrow_up
                                : Icons.keyboard_arrow_down,
                            size: 20,
                          ),
                          onTap: () => _basculerDetailProfilLocataire(id),
                        ),
                        _tableauDetailProfilLocataire(
                          id,
                          [
                            (
                              'Document',
                              doc['titre']?.toString() ?? 'Document',
                            ),
                            (
                              'Catégorie',
                              (doc['categorie'] ?? 'DOCUMENT')
                                  .toString()
                                  .replaceAll('_', ' '),
                            ),
                            ('Date', _jour(doc['date'])),
                          ],
                          contenuSupplementaire: chemin.isEmpty
                              ? contenu.isEmpty
                                    ? const Padding(
                                        padding: EdgeInsets.all(12),
                                        child: Text(
                                          'Aucun fichier disponible.',
                                        ),
                                      )
                                    : Container(
                                        width: double.infinity,
                                        margin: const EdgeInsets.all(8),
                                        padding: const EdgeInsets.all(13),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFFFFBF2),
                                          borderRadius: BorderRadius.circular(
                                            10,
                                          ),
                                          border: Border.all(
                                            color: const Color(0xFFF0D7A5),
                                          ),
                                        ),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children: [
                                            SelectableText(contenu),
                                            Align(
                                              alignment: Alignment.centerRight,
                                              child: IconButton(
                                                tooltip: 'Imprimer ce document',
                                                onPressed: () =>
                                                    _imprimerDocumentTexteLocataire(
                                                      doc,
                                                      locataire,
                                                    ),
                                                icon: const Icon(
                                                  Icons.print_outlined,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      )
                              : Column(
                                  children: [
                                    SizedBox(
                                      height: 360,
                                      child: _apercuDocumentImmobilier(chemin),
                                    ),
                                    Align(
                                      alignment: Alignment.centerRight,
                                      child: _actionsDocumentImmobilier(doc),
                                    ),
                                  ],
                                ),
                        ),
                      ],
                    );
                  },
                ),
            ],
          );

    Widget contractsPanel() {
      final facturesContrat =
          tenantBills
              .where(
                (facture) =>
                    facture['type_contrat'] == true ||
                    facture['contrat_facture_id'] != null ||
                    facture['frequence_recurrence'] == 'CONTRAT',
              )
              .toList()
            ..sort(
              (a, b) => (_date(b['periode_debut']) ?? DateTime(1900)).compareTo(
                _date(a['periode_debut']) ?? DateTime(1900),
              ),
            );
      final chronologieContrats =
          <Map<String, dynamic>>[
            for (final contract in contracts)
              {
                'type': 'contrat',
                'date':
                    _date(contract['date_debut']) ??
                    _date(contract['created_at']) ??
                    DateTime(1900),
                'donnees': contract,
              },
            for (final facture in facturesContrat)
              {
                'type': 'facture',
                'date':
                    _date(facture['periode_debut']) ??
                    _date(facture['date_limite']) ??
                    DateTime(1900),
                'donnees': facture,
              },
          ]..sort((a, b) {
            final ordreDate = (b['date'] as DateTime).compareTo(
              a['date'] as DateTime,
            );
            if (ordreDate != 0) return ordreDate;
            if (a['type'] == b['type']) return 0;
            return a['type'] == 'contrat' ? -1 : 1;
          });
      final demandesContrat = _actionsImmobilier.where((action) {
        final type = action['type_action']?.toString() ?? '';
        if (!type.startsWith('CONTRAT_')) return false;
        final donnees = action['donnees'] is Map
            ? action['donnees'] as Map
            : const <Object?, Object?>{};
        final locataireActionId =
            donnees['locataire_id']?.toString() ??
            _chercher(
              _contrats,
              (contract) =>
                  contract['id']?.toString() ==
                  donnees['contrat_id']?.toString(),
            )?['locataire_id']?.toString() ??
            _chercher(
              _contrats,
              (contract) =>
                  contract['id']?.toString() ==
                  donnees['contrat_precedent_id']?.toString(),
            )?['locataire_id']?.toString();
        return locataireActionId == tenantId;
      }).toList();

      Widget detailsContrat(
        Map donnees,
        String? documentPath, {
        Map<String, dynamic>? action,
      }) {
        String valeur(String cle) {
          final value = donnees[cle];
          if (value == null || value.toString().trim().isEmpty) return '—';
          if (const {
            'loyer_mensuel',
            'montant_caution',
            'montant_verse',
            'montant_versement_initial',
            'montant_total_attendu',
          }.contains(cle)) {
            return '${_montant(value)} FCFA';
          }
          if (const {
            'date_debut',
            'date_fin',
            'premiere_echeance',
            'date_versement',
          }.contains(cle)) {
            return _jour(value);
          }
          return value.toString();
        }

        Widget champ(String titre, String contenu) => SizedBox(
          width: 155,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(titre, style: const TextStyle(color: muted, fontSize: 11)),
              const SizedBox(height: 3),
              Text(
                contenu,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: ink,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        );

        return Container(
          width: double.infinity,
          margin: const EdgeInsets.fromLTRB(38, 0, 0, 10),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            border: Border.all(color: border),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (action != null) ...[
                Text(
                  'Soumis le ${_dateHeureCameroun(action['soumise_le'])}',
                  style: const TextStyle(color: muted, fontSize: 11),
                ),
                if ((action['motif_refus']?.toString().trim() ?? '').isNotEmpty)
                  Text(
                    'Motif du rejet : ${action['motif_refus']}',
                    style: const TextStyle(
                      color: Color(0xFFB42318),
                      fontSize: 12,
                    ),
                  ),
                const SizedBox(height: 10),
              ],
              Wrap(
                spacing: 12,
                runSpacing: 10,
                children: [
                  champ('Date debut', valeur('date_debut')),
                  champ('Date fin', valeur('date_fin')),
                  champ('Premiere echeance', valeur('premiere_echeance')),
                  champ('Loyer mensuel', valeur('loyer_mensuel')),
                  champ('Montant caution', valeur('montant_caution')),
                  champ(
                    'Versement initial',
                    valeur('montant_versement_initial') == '—'
                        ? valeur('montant_verse')
                        : valeur('montant_versement_initial'),
                  ),
                  champ('Frequence', valeur('frequence')),
                  champ('Statut', valeur('statut')),
                  if (donnees['renouvellement_effectue_le'] != null) ...[
                    champ(
                      'Renouvellement effectué',
                      _jour(donnees['renouvellement_effectue_le']),
                    ),
                    champ(
                      'Fin du contrat précédent',
                      _jour(donnees['renouvellement_fin_precedente']),
                    ),
                    champ(
                      'Retard de renouvellement',
                      '${_nombre(donnees['jours_retard_renouvellement'])} jour(s)',
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 12),
              if (documentPath != null && documentPath.trim().isNotEmpty) ...[
                const Text(
                  'Document du contrat',
                  style: TextStyle(
                    color: ink,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 7),
                SizedBox(
                  height: 380,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: _apercuDocumentImmobilier(documentPath),
                  ),
                ),
              ] else
                const Text(
                  'Aucun document n est joint a ce contrat.',
                  style: TextStyle(color: muted, fontSize: 12),
                ),
              if (action != null &&
                  action['statut'] == 'EN_ATTENTE_PROPRIETAIRE' &&
                  (_proprietaire || _administrateur)) ...[
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    onPressed: () => _ouvrirActionImmobilier(action),
                    icon: const Icon(Icons.fact_check_outlined, size: 17),
                    label: const Text('Ouvrir pour valider ou rejeter'),
                  ),
                ),
              ],
            ],
          ),
        );
      }

      Widget ligneChronologiqueContrat(Map<String, dynamic> element) {
        final estFacture = element['type'] == 'facture';
        final donnees = element['donnees'] as Map<String, dynamic>;
        final id = donnees['id']?.toString() ?? '';
        final cle = estFacture ? 'facture-contrat:' + id : 'contrat:' + id;
        final ouverte = _contratProfilOuvertId == cle;
        final statutFacture = donnees['statut']?.toString();
        final statut = estFacture
            ? statutFacture == 'PAYEE'
                  ? 'Payée'
                  : statutFacture == 'ECHEC'
                  ? 'Échec · ${_nombre(donnees['jours_retard'])} j'
                  : statutFacture == 'RETARD'
                  ? 'En retard · ${_nombre(donnees['jours_retard'])} j'
                  : statutFacture == 'EN_COURS' || statutFacture == 'EN_ATTENTE'
                  ? 'En cours'
                  : 'En attente'
            : _libelleStatutContrat(donnees['statut']?.toString());
        final couleurStatut = estFacture
            ? statutFacture == 'PAYEE'
                  ? const Color(0xFF16A34A)
                  : statutFacture == 'RETARD' || statutFacture == 'ECHEC'
                  ? const Color(0xFFDC2626)
                  : const Color(0xFFD97706)
            : _couleurStatutContrat(donnees['statut']?.toString());
        final titre = estFacture
            ? 'Facture type contrat · ' +
                  (donnees['reference']?.toString() ?? 'Facture')
            : 'Contrat du ' +
                  _jour(donnees['date_debut']) +
                  ' → ' +
                  _jour(donnees['date_fin']);
        final sousTitre = estFacture
            ? 'Période ' +
                  _jour(donnees['periode_debut']) +
                  ' → ' +
                  _jour(donnees['periode_fin']) +
                  ' · ' +
                  _montant(donnees['montant']) +
                  ' FCFA'
            : _financeVisible
            ? 'Total ' +
                  _montant(donnees['montant_total_attendu']) +
                  ' FCFA · versé ' +
                  _montant(donnees['montant_verse']) +
                  ' FCFA · reste ' +
                  _montant(donnees['montant_restant']) +
                  ' FCFA' +
                  _resumeVersementInitial(donnees)
            : 'Contrat ' +
                  (donnees['confirme_par_proprietaire'] == true
                      ? 'confirmé par le propriétaire'
                      : 'à confirmer');
        String? documentPath;
        if (!estFacture) {
          final document = documents
              .where(
                (doc) =>
                    doc['contrat_id']?.toString() == id &&
                    doc['chemin']?.toString().isNotEmpty == true,
              )
              .firstOrNull;
          documentPath =
              donnees['document_path']?.toString() ??
              document?['chemin']?.toString();
        }
        return Column(
          children: [
            ListTile(
              dense: true,
              selected: ouverte,
              selectedTileColor: const Color(0xFFF1F5F9),
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                estFacture
                    ? Icons.request_quote_outlined
                    : Icons.description_outlined,
                color: red,
                size: 18,
              ),
              title: Text(
                titre,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$sousTitre${estFacture ? '' : _resumeRenouvellementContrat(donnees)}',
                    style: const TextStyle(fontSize: 11),
                  ),
                  if (!estFacture &&
                      _nombre(donnees['jours_retard_renouvellement']) > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 5),
                      child: _badgeRetardRenouvellement(donnees),
                    ),
                ],
              ),
              trailing: _badge(statut ?? '—', couleurStatut),
              onTap: () {
                if (estFacture) {
                  _basculerDetailProfilLocataire(cle);
                } else {
                  setState(() {
                    _contratProfilOuvertId = ouverte ? null : cle;
                  });
                }
              },
            ),
            if (ouverte && estFacture)
              _tableauDetailProfilLocataire(cle, [
                ('Type', 'Facture type contrat'),
                ('Paiement par', libellePayeurFacture(donnees['payeur'])),
                ('Référence', donnees['reference']?.toString() ?? '—'),
                ('Début de période', _jour(donnees['periode_debut'])),
                ('Fin de période', _jour(donnees['periode_fin'])),
                ('Date limite', _jour(donnees['date_limite'])),
                ('Montant', _montant(donnees['montant']) + ' FCFA'),
                ('Montant payé', _montant(donnees['montant_paye']) + ' FCFA'),
                ('Reste', _montant(donnees['montant_restant']) + ' FCFA'),
                ('Statut', statutFacture ?? '—'),
              ]),
            if (ouverte && !estFacture) detailsContrat(donnees, documentPath),
          ],
        );
      }

      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (openBills.isNotEmpty) ...[
            _alerteFacturesOuvertes(openBills),
            const SizedBox(height: 10),
          ],
          if (demandesContrat.isNotEmpty) ...[
            for (final action in demandesContrat)
              Builder(
                builder: (context) {
                  final donnees = action['donnees'] is Map
                      ? action['donnees'] as Map
                      : const <Object?, Object?>{};
                  final path = donnees['document_path']?.toString();
                  final contratPrecedent = _chercher(
                    _contrats,
                    (contrat) =>
                        contrat['id']?.toString() ==
                        donnees['contrat_precedent_id']?.toString(),
                  );
                  final contratModifie = _chercher(
                    _contrats,
                    (contrat) =>
                        contrat['id']?.toString() ==
                        donnees['contrat_id']?.toString(),
                  );
                  final id = action['id']?.toString() ?? '';
                  final cle = 'action:$id';
                  final ouvert = _contratProfilOuvertId == cle;
                  return Column(
                    children: [
                      ListTile(
                        dense: true,
                        selected:
                            ouvert ||
                            action['id']?.toString() == _actionSelectionneeId,
                        selectedTileColor: const Color(0xFFFFF7E6),
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(
                          Icons.description_outlined,
                          color: Color(0xFFD97706),
                          size: 18,
                        ),
                        title: Text(
                          'Contrat du ${_jour(donnees['date_debut'])} au ${_jour(donnees['date_fin'])}',
                          style: const TextStyle(fontSize: 12),
                        ),
                        subtitle: Text(
                          action['details']?.toString() ??
                              'Contrat soumis à validation',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11),
                        ),
                        trailing: Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            _badgeStatutActionImmobilier(
                              action['statut']?.toString(),
                            ),
                            if ((_gestionnaire ||
                                    _proprietaire ||
                                    _administrateur) &&
                                (action['type_action'] == 'CONTRAT_INITIAL' ||
                                    action['type_action'] == 'CONTRAT_CREER' ||
                                    (action['type_action'] ==
                                            'CONTRAT_PROLONGER' &&
                                        contratPrecedent != null) ||
                                    (action['type_action'] ==
                                            'CONTRAT_MODIFIER' &&
                                        contratModifie != null)) &&
                                (action['statut'] == 'REFUSEE' ||
                                    action['statut'] == 'BROUILLON'))
                              IconButton(
                                tooltip: 'Modifier le contrat',
                                icon: const Icon(Icons.edit_outlined, size: 18),
                                onPressed: () {
                                  if (action['statut'] == 'REFUSEE' &&
                                      (_proprietaire || _administrateur)) {
                                    _corrigerActionRejetee(action);
                                    return;
                                  }
                                  switch (action['type_action']) {
                                    case 'CONTRAT_INITIAL':
                                      _nouveauContrat(
                                        locataire,
                                        actionExistante: action,
                                      );
                                      break;
                                    case 'CONTRAT_PROLONGER':
                                      _prolongerContratImmobilier(
                                        contratPrecedent!,
                                        actionExistante: action,
                                      );
                                      break;
                                    case 'CONTRAT_CREER':
                                      _modifierDemandeContratAncien(action);
                                      break;
                                    default:
                                      _modifierContrat(
                                        contratModifie!,
                                        actionExistante: action,
                                      );
                                      break;
                                  }
                                },
                              ),
                            if (_peutSupprimerDemandeImmobiliere(action))
                              IconButton(
                                tooltip: 'Supprimer la demande',
                                icon: const Icon(
                                  Icons.delete_outline,
                                  size: 18,
                                ),
                                onPressed: () =>
                                    _supprimerDemandeImmobiliere(action),
                              ),
                          ],
                        ),
                        onTap: () => setState(() {
                          _contratProfilOuvertId = ouvert ? null : cle;
                        }),
                      ),
                      if (ouvert) detailsContrat(donnees, path, action: action),
                    ],
                  );
                },
              ),
          ],
          if (contracts.isEmpty &&
              demandesContrat.isEmpty &&
              facturesContrat.isEmpty)
            _messageVide('Aucun contrat enregistré.')
          else ...[
            for (final element in chronologieContrats)
              ligneChronologiqueContrat(element),
          ],
        ],
      );
    }

    Widget duePanel() => tenantDues.isEmpty
        ? _messageVide('Aucune échéance enregistrée.')
        : Material(
            type: MaterialType.transparency,
            child: Column(
              children: [
                for (final due in tenantDues)
                  Builder(
                    builder: (context) {
                      final id = 'echeance:${due['id'] ?? due['date_limite']}';
                      final ouverte = _contratProfilOuvertId == id;
                      final statut = due['statut'] == 'PAYEE'
                          ? 'Payée'
                          : due['statut'] == 'ECHEC'
                          ? 'Échec · ${_nombre(due['jours_retard'])} j'
                          : due['statut'] == 'RETARD'
                          ? 'En retard · ${_nombre(due['jours_retard'])} j'
                          : due['statut'] == 'A_ECHEANCE'
                          ? 'À échéance'
                          : 'À venir';
                      final contrat = _chercher(
                        contracts,
                        (row) =>
                            row['id']?.toString() ==
                            due['contrat_id']?.toString(),
                      );
                      return Column(
                        children: [
                          ListTile(
                            dense: true,
                            selected: ouverte,
                            selectedTileColor: const Color(0xFFF1F5F9),
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(
                              Icons.event_outlined,
                              color: red,
                            ),
                            title: Text(
                              'Échéance du ${_jour(due['date_limite'])}',
                              style: const TextStyle(fontSize: 12),
                            ),
                            subtitle: Text(
                              _financeVisible
                                  ? '${_montant(due['montant_paye'])} / ${_montant(due['montant_attendu'])} FCFA payés'
                                  : 'Période du ${_jour(due['periode_debut'])} au ${_jour(due['periode_fin'])}',
                              style: const TextStyle(fontSize: 11),
                            ),
                            trailing: Wrap(
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                _badge(
                                  statut,
                                  due['statut'] == 'PAYEE'
                                      ? const Color(0xFF16A34A)
                                      : due['statut'] == 'RETARD' ||
                                            due['statut'] == 'ECHEC'
                                      ? const Color(0xFFDC2626)
                                      : const Color(0xFFD97706),
                                ),
                                Icon(
                                  ouverte
                                      ? Icons.keyboard_arrow_up
                                      : Icons.keyboard_arrow_down,
                                  size: 20,
                                ),
                              ],
                            ),
                            onTap: () => _basculerDetailProfilLocataire(id),
                          ),
                          _tableauDetailProfilLocataire(id, [
                            ('Date limite', _jour(due['date_limite'])),
                            if (_financeVisible) ...[
                              (
                                'Montant attendu',
                                '${_montant(due['montant_attendu'])} FCFA',
                              ),
                              (
                                'Montant payé',
                                '${_montant(due['montant_paye'])} FCFA',
                              ),
                              (
                                'Reste',
                                '${_montant(due['montant_restant'])} FCFA',
                              ),
                            ],
                            ('Statut', statut),
                            if (contrat != null)
                              (
                                'Contrat',
                                '${_jour(contrat['date_debut'])} au ${_jour(contrat['date_fin'])}',
                              ),
                          ]),
                        ],
                      );
                    },
                  ),
              ],
            ),
          );

    Widget invoicesPanel() {
      final demandesFactures = _actionsImmobilier.where((action) {
        final type = action['type_action']?.toString() ?? '';
        if (!type.startsWith('FACTURE_')) return false;
        final donnees = action['donnees'] is Map
            ? action['donnees'] as Map
            : const <Object?, Object?>{};
        return donnees['locataire_id']?.toString() == tenantId &&
            action['statut'] != 'VALIDEE';
      }).toList();
      if (tenantBills.isEmpty && demandesFactures.isEmpty) {
        return _messageVide('Aucune facture ni charge enregistrée.');
      }
      return Column(
        children: [
          for (final action in demandesFactures)
            Builder(
              builder: (context) {
                final donnees = action['donnees'] is Map
                    ? action['donnees'] as Map
                    : const <Object?, Object?>{};
                final id = 'facture-action:${action['id']}';
                final ouverte = _contratProfilOuvertId == id;
                final lignes = <(String, String)>[
                  (
                    'Type de demande',
                    action['type_action']?.toString() ?? 'Facture',
                  ),
                  ('Nature', donnees['nature']?.toString() ?? '—'),
                  ('Paiement par', libellePayeurFacture(donnees['payeur'])),
                  ('Libellé', donnees['libelle']?.toString() ?? '—'),
                  if (donnees['montant'] != null)
                    ('Montant', '${_montant(donnees['montant'])} FCFA'),
                  if (donnees['date_limite'] != null)
                    ('Échéance', _jour(donnees['date_limite'])),
                  if (donnees['periode_debut'] != null)
                    ('Début de période', _jour(donnees['periode_debut'])),
                  if (donnees['periode_fin'] != null)
                    ('Fin de période', _jour(donnees['periode_fin'])),
                  if (donnees['type_contrat'] == true)
                    ('Type', 'Facture de contrat'),
                  (
                    'Statut',
                    _libelleStatutActionImmobilier(
                          action['statut']?.toString(),
                        ) ??
                        '—',
                  ),
                ];
                return Column(
                  children: [
                    ListTile(
                      dense: true,
                      selected:
                          ouverte ||
                          action['id']?.toString() == _actionSelectionneeId,
                      selectedTileColor: const Color(0xFFFFF7E6),
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(
                        Icons.receipt_long_outlined,
                        color: Color(0xFFD97706),
                      ),
                      title: Text(
                        donnees['libelle']?.toString() ?? 'Facture soumise',
                        style: const TextStyle(fontSize: 12),
                      ),
                      subtitle: Text(
                        action['details']?.toString() ?? 'Facture à valider',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11),
                      ),
                      trailing: Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          _badgeStatutActionImmobilier(
                            action['statut']?.toString(),
                          ),
                          if (action['statut'] == 'BROUILLON' ||
                              (action['statut'] == 'REFUSEE' &&
                                  (_gestionnaire ||
                                      _proprietaire ||
                                      _administrateur)))
                            IconButton(
                              tooltip: 'Modifier la facture',
                              icon: const Icon(Icons.edit_outlined, size: 18),
                              onPressed: () {
                                if (action['statut'] == 'REFUSEE' &&
                                    (_proprietaire || _administrateur)) {
                                  _corrigerActionRejetee(action);
                                } else {
                                  _nouvelleFacture(
                                    locataireInitial: locataire,
                                    actionExistante: action,
                                  );
                                }
                              },
                            ),
                          if (_peutSupprimerDemandeImmobiliere(action))
                            IconButton(
                              tooltip: 'Supprimer la demande',
                              icon: const Icon(Icons.delete_outline, size: 18),
                              onPressed: () =>
                                  _supprimerDemandeImmobiliere(action),
                            ),
                          Icon(
                            ouverte
                                ? Icons.keyboard_arrow_up
                                : Icons.keyboard_arrow_down,
                            size: 20,
                          ),
                        ],
                      ),
                      onTap: () => _basculerDetailProfilLocataire(id),
                    ),
                    _tableauDetailProfilLocataire(
                      id,
                      lignes,
                      contenuSupplementaire:
                          (_proprietaire || _administrateur) &&
                              action['statut'] == 'EN_ATTENTE_PROPRIETAIRE'
                          ? Padding(
                              padding: const EdgeInsets.all(10),
                              child: Align(
                                alignment: Alignment.centerRight,
                                child: OutlinedButton.icon(
                                  onPressed: () => _ouvrirActionImmobilier(
                                    Map<String, dynamic>.from(action),
                                  ),
                                  icon: const Icon(Icons.fact_check_outlined),
                                  label: const Text('Ouvrir la validation'),
                                ),
                              ),
                            )
                          : null,
                    ),
                  ],
                );
              },
            ),
          for (final bill in tenantBills)
            Builder(
              builder: (context) {
                final id = 'facture:${bill['id']}';
                final ouverte = _contratProfilOuvertId == id;
                final lignes = <(String, String)>[
                  ('Référence', bill['reference']?.toString() ?? '—'),
                  ('Nature', _natureFacture(bill)),
                  ('Paiement par', libellePayeurFacture(bill['payeur'])),
                  ('Date limite', _jour(bill['date_limite'])),
                  if (bill['date_paiement'] != null)
                    ('Date de paiement', _jour(bill['date_paiement'])),
                  ('Montant', '${_montant(bill['montant'])} FCFA'),
                  ('Montant payé', '${_montant(bill['montant_paye'])} FCFA'),
                  ('Reste', '${_montant(bill['montant_restant'])} FCFA'),
                  ('Statut', bill['statut']?.toString() ?? '—'),
                  (
                    'Type de facture',
                    bill['type_contrat'] == true ||
                            bill['frequence_recurrence'] == 'CONTRAT'
                        ? 'Facture de contrat'
                        : 'Facture standard',
                  ),
                  if (bill['periode_debut'] != null)
                    ('Début de période', _jour(bill['periode_debut'])),
                  if (bill['periode_fin'] != null)
                    ('Fin de période', _jour(bill['periode_fin'])),
                  if (bill['facture_precedente_id'] != null)
                    ('Facture précédente', _referenceFactureLiee(bill)),
                ];
                return Column(
                  children: [
                    CarteFactureLocataire(
                      expanded: ouverte,
                      icon: Icon(
                        bill['nature'] == 'LOYER'
                            ? Icons.payments_outlined
                            : bill['nature'] == 'EAU'
                            ? Icons.water_drop_outlined
                            : bill['nature'] == 'ELECTRICITE'
                            ? Icons.bolt_outlined
                            : Icons.receipt_long_outlined,
                        color: red,
                      ),
                      title:
                          bill['libelle']?.toString() ?? _natureFacture(bill),
                      payer:
                          'Paiement par ${libellePayeurFacture(bill['payeur'])}',
                      category: _natureFacture(bill),
                      metadata:
                          '${bill['type_contrat'] == true || bill['frequence_recurrence'] == 'CONTRAT' ? 'Facture de contrat • ' : ''}'
                          'Réf. ${bill['reference'] ?? '—'} • Échéance : ${_jour(bill['date_limite'])}'
                          '${bill['facture_precedente_id'] == null ? '' : ' · Suite de ${_referenceFactureLiee(bill)}'}'
                          ' · ${_resumeMontantsFacture(bill)}',
                      balance:
                          'Reste : ${_montant(bill['montant_restant'])} FCFA',
                      statusLabel: _libelleStatutFacture(bill),
                      statusColor: _couleurStatutFacture(bill),
                      actions: [
                        if (_peutCreerDossierLocatif &&
                            _nombre(bill['montant_restant']) > 0)
                          IconButton(
                            tooltip: 'Régler la facture',
                            style: IconButton.styleFrom(
                              backgroundColor: const Color(0xFFECFDF5),
                              foregroundColor: const Color(0xFF059669),
                              shape: const CircleBorder(),
                            ),
                            onPressed: () =>
                                _enregistrerPaiement(factureInitiale: bill),
                            icon: const Icon(
                              Icons.payments_outlined,
                              size: 17,
                              color: Color(0xFF16834A),
                            ),
                          ),
                        if ((_proprietaire || _administrateur) &&
                            bill['type_contrat'] != true &&
                            bill['echeance_id'] == null &&
                            _nombre(bill['montant_restant']) > 0 &&
                            _nombre(bill['montant_paye']) == 0)
                          IconButton(
                            tooltip: 'Modifier la facture',
                            onPressed: () => _modifierFactureImmobiliere(bill),
                            icon: const Icon(Icons.edit_outlined, size: 17),
                          ),
                        if (bill['document_path']?.toString().isNotEmpty ==
                            true)
                          IconButton(
                            tooltip: 'Ouvrir la facture',
                            onPressed: () => _ouvrirDocumentLocataire(
                              bill['document_path'].toString(),
                            ),
                            icon: const Icon(Icons.open_in_new, size: 16),
                          ),
                        Icon(
                          ouverte
                              ? Icons.keyboard_arrow_up
                              : Icons.keyboard_arrow_down,
                          size: 20,
                        ),
                      ],
                      onTap: () => _basculerDetailProfilLocataire(id),
                    ),
                    _tableauDetailProfilLocataire(id, lignes),
                    if (ouverte) _sectionSousFactures(bill, compact: true),
                  ],
                );
              },
            ),
        ],
      );
    }

    Widget paymentsPanel() {
      final totalPaiements = _totalNetHistoriquePaiements(payments);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFFEAF7EF),
                border: Border.all(color: const Color(0xFFB7E4C7)),
                borderRadius: BorderRadius.circular(12),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x140F7A3B),
                    blurRadius: 8,
                    offset: Offset(0, 2),
                  ),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.account_balance_wallet_outlined,
                    size: 16,
                    color: Color(0xFF16834A),
                  ),
                  const SizedBox(width: 7),
                  Text(
                    'Total paiement : ${_montant(totalPaiements)} FCFA',
                    style: const TextStyle(
                      color: Color(0xFF146C3A),
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (payments.isEmpty)
            _messageVide('Aucun paiement enregistré.')
          else
            for (final payment in payments)
              Builder(
                builder: (context) {
                  final id =
                      'paiement:${payment['id'] ?? '${payment['date_paiement']}:${payment['montant']}'}';
                  final ouvert = _contratProfilOuvertId == id;
                  final path = payment['justificatif_path']?.toString();
                  final remboursementCaution =
                      payment['nature'] == 'REMBOURSEMENT_CAUTION';
                  final factureTypeContrat =
                      payment['facture_type_contrat'] == true;
                  final libellePaiement = factureTypeContrat
                      ? 'Facture type contrat · ${payment['facture_reference'] ?? ''}'
                      : remboursementCaution
                      ? 'Remboursement de caution'
                      : payment['nature'] ?? 'Paiement';
                  final sensTexte = payment['sens'] == 'SORTIE' ? '−' : '+';
                  final factureLiee = payment['facture_id'] == null
                      ? null
                      : _chercher(
                          tenantBills,
                          (bill) =>
                              bill['id']?.toString() ==
                              payment['facture_id']?.toString(),
                        );
                  final echeanceLiee = payment['echeance_id'] == null
                      ? null
                      : _chercher(
                          tenantDues,
                          (due) =>
                              due['id']?.toString() ==
                              payment['echeance_id']?.toString(),
                        );
                  final joursRetardPaiement = joursRetardPaiementImmobilier(
                    payment,
                    dateLimite:
                        factureLiee?['date_limite'] ??
                        echeanceLiee?['date_limite'],
                  );
                  return Column(
                    children: [
                      ListTile(
                        dense: true,
                        selected: ouvert,
                        selectedTileColor: const Color(0xFFF1F5F9),
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(
                          Icons.payments_outlined,
                          color: red,
                          size: 18,
                        ),
                        title: Text(
                          payment['sens'] == 'NEUTRE'
                              ? libellePaiement
                              : '$libellePaiement · $sensTexte${_montant(payment['montant'])} FCFA',
                          style: const TextStyle(fontSize: 12),
                        ),
                        subtitle: Text(
                          '${_jour(payment['date_paiement'])} · ${payment['mode_paiement'] ?? '—'}'
                          '${payment['reference_transaction']?.toString().trim().isNotEmpty == true ? ' · ${payment['reference_transaction']}' : ''}',
                          style: const TextStyle(fontSize: 11),
                        ),
                        trailing: Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (factureTypeContrat &&
                                payment['sens'] == 'NEUTRE')
                              _badge(
                                payment['statut'] == 'PAYEE'
                                    ? 'Réglée'
                                    : 'Non réglée',
                                payment['statut'] == 'PAYEE'
                                    ? const Color(0xFF16A34A)
                                    : const Color(0xFFD97706),
                              ),
                            if (remboursementCaution &&
                                payment['sens'] == 'SORTIE')
                              _badge('Remboursé', const Color(0xFFDC2626))
                            else if (payment['sens'] == 'ENTREE')
                              _badge('Payé', const Color(0xFF16A34A)),
                            if (joursRetardPaiement > 0)
                              _badge(
                                'Retard · $joursRetardPaiement j',
                                const Color(0xFFDC2626),
                              ),
                            if (path?.isNotEmpty == true)
                              IconButton(
                                tooltip: 'Ouvrir le reçu',
                                onPressed: () =>
                                    _ouvrirDocumentLocataire(path!),
                                icon: const Icon(
                                  Icons.receipt_long_outlined,
                                  size: 17,
                                ),
                              ),
                            Icon(
                              ouvert
                                  ? Icons.keyboard_arrow_up
                                  : Icons.keyboard_arrow_down,
                              size: 20,
                            ),
                          ],
                        ),
                        onTap: () => _basculerDetailProfilLocataire(id),
                      ),
                      _tableauDetailProfilLocataire(
                        id,
                        [
                          (
                            'Nature',
                            remboursementCaution
                                ? 'Remboursement de caution'
                                : payment['nature']?.toString() ?? 'Paiement',
                          ),
                          ('Date', _jour(payment['date_paiement'])),
                          if (_nombre(payment['jours_retard_renouvellement']) >
                              0)
                            (
                              'Renouvellement en retard',
                              '${_nombre(payment['jours_retard_renouvellement'])} jour(s)',
                            ),
                          (
                            'Montant',
                            '$sensTexte${_montant(payment['montant'])} FCFA',
                          ),
                          ('Sens', payment['sens']?.toString() ?? '—'),
                          (
                            'Mode de paiement',
                            payment['mode_paiement']?.toString() ?? '—',
                          ),
                          (
                            'Référence',
                            payment['reference_transaction']?.toString() ?? '—',
                          ),
                        ],
                        contenuSupplementaire: path?.isNotEmpty == true
                            ? Padding(
                                padding: const EdgeInsets.all(10),
                                child: SizedBox(
                                  height: 320,
                                  child: _apercuDocumentImmobilier(path!),
                                ),
                              )
                            : null,
                      ),
                    ],
                  );
                },
              ),
        ],
      );
    }

    Widget notificationsPanel() => _notificationsProfilLocataire.isEmpty
        ? _messageVide('Aucune notification pour ce locataire.')
        : Column(
            children: [
              for (final notification in _notificationsProfilLocataire)
                Builder(
                  builder: (context) {
                    final id =
                        'notification:${notification['id'] ?? '${notification['titre']}:${notification['date_cible']}'}';
                    final ouverte = _contratProfilOuvertId == id;
                    return Column(
                      children: [
                        ListTile(
                          dense: true,
                          selected:
                              ouverte ||
                              notification['id']?.toString() ==
                                  widget.notificationInitialeId,
                          selectedTileColor: const Color(0xFFFFF7E6),
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(
                            notification['lue_le'] == null
                                ? Icons.notifications_active_outlined
                                : Icons.notifications_none_outlined,
                            color: notification['lue_le'] == null
                                ? const Color(0xFFD97706)
                                : muted,
                            size: 19,
                          ),
                          title: Text(
                            notification['titre']?.toString() ??
                                'Rappel locataire',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          subtitle: Text(
                            '${notification['message'] ?? ''}\\n${_jour(notification['date_cible'])}',
                            style: const TextStyle(fontSize: 11),
                          ),
                          isThreeLine: true,
                          trailing: Wrap(
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              _badge(
                                notification['lue_le'] == null
                                    ? 'Nouvelle'
                                    : 'Vue',
                                notification['lue_le'] == null
                                    ? const Color(0xFFD97706)
                                    : const Color(0xFF6B7280),
                              ),
                              if (_proprietaire)
                                IconButton(
                                  tooltip: 'Envoyer le message sur WhatsApp',
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () =>
                                      _ouvrirWhatsAppNotification(notification),
                                  icon: const Icon(
                                    Icons.chat_outlined,
                                    size: 17,
                                  ),
                                ),
                              Icon(
                                ouverte
                                    ? Icons.keyboard_arrow_up
                                    : Icons.keyboard_arrow_down,
                                size: 20,
                              ),
                            ],
                          ),
                          onTap: () {
                            _basculerDetailProfilLocataire(id);
                            _marquerNotificationVue(notification);
                          },
                        ),
                        _tableauDetailProfilLocataire(id, [
                          (
                            'Titre',
                            notification['titre']?.toString() ??
                                'Rappel locataire',
                          ),
                          (
                            'Message',
                            notification['message']?.toString() ?? '—',
                          ),
                          ('Date cible', _jour(notification['date_cible'])),
                          (
                            'État',
                            notification['lue_le'] == null ? 'Nouvelle' : 'Vue',
                          ),
                        ]),
                      ],
                    );
                  },
                ),
            ],
          );

    Widget recusPanel() => tenantRecus.isEmpty
        ? _messageVide('Aucun reçu enregistré pour ce locataire.')
        : Column(
            children: [
              for (final recu in tenantRecus)
                Builder(
                  builder: (context) {
                    final id = 'recu:${recu['id']}';
                    final ouverte = _contratProfilOuvertId == id;
                    final estCaution = recu['type'] == 'REMBOURSEMENT_CAUTION';
                    final estFacture = recu['type'] == 'PAIEMENT_FACTURE';
                    final montantRecu = estFacture
                        ? _nombre(recu['montant_paye'])
                        : _nombre(recu['montant_remboursement']);
                    final caution = _nombre(recu['montant_caution']);
                    final montantTexte = montantRecu < 0
                        ? '−${_montant(-montantRecu)} FCFA'
                        : '${_montant(montantRecu)} FCFA';
                    final joursRetard = _nombre(recu['jours_retard']);
                    final typeTexte = estFacture
                        ? 'Paiement facture'
                        : estCaution
                        ? 'Remboursement caution'
                        : 'Autres frais';
                    final statut = recu['statut']?.toString();
                    final couleur = switch (statut) {
                      'VALIDEE' => const Color(0xFF16A34A),
                      'REJETEE' => const Color(0xFFDC2626),
                      _ => const Color(0xFFD97706),
                    };
                    return Column(
                      children: [
                        ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          selected: ouverte,
                          leading: const Icon(
                            Icons.receipt_long_outlined,
                            color: red,
                            size: 18,
                          ),
                          title: Text(
                            '${recu['reference'] ?? 'Reçu'} · $typeTexte',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          subtitle: Text(
                            '${_jour(recu['date_paiement'] ?? recu['created_at'])} · ${recu['description'] ?? ''}'
                            '${estFacture && joursRetard > 0 ? ' · Payé avec $joursRetard j de retard' : ''}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11),
                          ),
                          trailing: Wrap(
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              IconButton(
                                tooltip: 'Imprimer ce reçu',
                                visualDensity: VisualDensity.compact,
                                onPressed: () =>
                                    _imprimerRecuLocataire(recu, locataire),
                                icon: const Icon(
                                  Icons.print_outlined,
                                  size: 18,
                                ),
                              ),
                              _badge(
                                statut == 'VALIDEE'
                                    ? 'Validé'
                                    : statut == 'REJETEE'
                                    ? 'Rejeté'
                                    : 'En attente',
                                couleur,
                              ),
                              if (_peutGerer &&
                                  statut == 'EN_ATTENTE_PROPRIETAIRE') ...[
                                IconButton(
                                  tooltip: 'Rejeter le reçu',
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () => _deciderRecuLocataire(
                                    recu,
                                    accepter: false,
                                  ),
                                  icon: const Icon(Icons.close, size: 18),
                                ),
                                IconButton(
                                  tooltip: 'Valider le reçu',
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () => _deciderRecuLocataire(
                                    recu,
                                    accepter: true,
                                  ),
                                  icon: const Icon(Icons.check, size: 18),
                                ),
                              ],
                              Icon(
                                ouverte
                                    ? Icons.keyboard_arrow_up
                                    : Icons.keyboard_arrow_down,
                                size: 20,
                              ),
                            ],
                          ),
                          onTap: () => _basculerDetailProfilLocataire(id),
                        ),
                        _tableauDetailProfilLocataire(id, [
                          ('Référence', recu['reference']?.toString() ?? '—'),
                          (
                            'Type',
                            estFacture
                                ? 'Paiement de facture'
                                : estCaution
                                ? 'Remboursement de caution'
                                : 'Autres',
                          ),
                          if (estFacture)
                            (
                              'Facture',
                              _chercher(
                                    _factures,
                                    (row) =>
                                        row['id']?.toString() ==
                                        recu['facture_id']?.toString(),
                                  )?['reference']?.toString() ??
                                  recu['description']?.toString() ??
                                  '—',
                            ),
                          if (estFacture) ('Montant reçu', montantTexte),
                          if (estFacture && _nombre(recu['montant_impute']) > 0)
                            (
                              'Caution imputée',
                              '${_montant(recu['montant_impute'])} FCFA',
                            ),
                          if (estFacture)
                            ('Date du paiement', _jour(recu['date_paiement'])),
                          if (estFacture)
                            (
                              'Retard au paiement',
                              joursRetard > 0
                                  ? '$joursRetard jour(s) · Retard'
                                  : 'Payé dans les délais',
                            ),
                          if (estFacture &&
                              (recu['mode_paiement']?.toString() ?? '')
                                  .isNotEmpty)
                            (
                              'Mode de paiement',
                              recu['mode_paiement'].toString(),
                            ),
                          if (estCaution)
                            ('Caution du contrat', '${_montant(caution)} FCFA'),
                          if (estCaution) ('Montant remboursé', montantTexte),
                          if (!estFacture && !estCaution)
                            ('Montant', montantTexte),
                          if (estCaution)
                            (
                              'État de la caution',
                              montantRecu < caution
                                  ? 'Remboursement partiel · caution clôturée'
                                  : 'Remboursement satisfait et comptant',
                            ),
                          (
                            'Description',
                            recu['description']?.toString() ?? '—',
                          ),
                          ('Date', _dateHeureCameroun(recu['created_at'])),
                          (
                            'Statut',
                            statut == 'VALIDEE'
                                ? 'Validé'
                                : statut == 'REJETEE'
                                ? 'Rejeté'
                                : 'En attente du propriétaire',
                          ),
                          if ((recu['motif_rejet']?.toString() ?? '')
                              .isNotEmpty)
                            ('Motif du rejet', recu['motif_rejet'].toString()),
                        ]),
                      ],
                    );
                  },
                ),
            ],
          );

    final Widget contenuOnglet = switch (_ongletProfilLocataire) {
      'Historique' => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          contractsPanel(),
          const Divider(height: 20),
          recusPanel(),
          if (!_gestionnaire) paymentsPanel(),
          const Divider(height: 20),
          notificationsPanel(),
        ],
      ),
      'Contrats' => contractsPanel(),
      'Échéances' when _peutVoirEcheancesLocataires => duePanel(),
      'Paiements' => paymentsPanel(),
      'Reçus' => recusPanel(),
      'Factures et charges' => invoicesPanel(),
      'Documents' => documentsPanel(),
      _ => documentsPanel(),
    };
    final nombreEntreesOnglet = switch (_ongletProfilLocataire) {
      'Historique' =>
        _notificationsProfilLocataire.length +
            contracts.length +
            (_gestionnaire ? 0 : payments.length),
      'Contrats' =>
        contracts.length +
            tenantBills
                .where(
                  (facture) =>
                      facture['type_contrat'] == true ||
                      facture['contrat_facture_id'] != null ||
                      facture['frequence_recurrence'] == 'CONTRAT',
                )
                .length,
      'Paiements' => payments.length,
      'Reçus' => tenantRecus.length,
      'Factures et charges' => tenantBills.length,
      'Documents' => documents.length,
      _ => tenantDues.length,
    };
    final historiqueLong = historiqueLocataireDefilable(
      _notificationsProfilLocataire.length,
      contracts.length,
      _gestionnaire ? 0 : payments.length,
      tenantRecus.length,
    );
    final Widget contenuOngletAvecDefilement =
        (_ongletProfilLocataire == 'Historique'
            ? historiqueLong
            : nombreEntreesOnglet > 6)
        ? SizedBox(
            height: compact ? 360 : 430,
            child: Scrollbar(
              controller: _profilLocataireTabScrollController,
              thumbVisibility: true,
              interactive: true,
              child: SingleChildScrollView(
                controller: _profilLocataireTabScrollController,
                child: contenuOnglet,
              ),
            ),
          )
        : contenuOnglet;
    final Widget boutonModifierProfil = OutlinedButton.icon(
      onPressed: _locataireModifiable(locataire)
          ? () => _modifierLocataire(locataire)
          : null,
      icon: const Icon(Icons.edit_outlined, size: 15),
      label: const Text('Modifier le profil', maxLines: 1),
    );
    final Widget boutonFermerProfil = IconButton(
      tooltip: 'Fermer le profil',
      onPressed: () => setState(() {
        _locataireSelectionneId = null;
        _profilLocataireEtendu = false;
        _profilLocataireEtenduSession = false;
        _documentsProfilLocataire = [];
        _notificationsProfilLocataire = [];
        _chargementDocumentsProfil = false;
      }),
      icon: const Icon(Icons.close, size: 18),
    );

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFF8F9FB),
        border: Border.all(color: border),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (compact)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Icon(Icons.person_outline, color: red, size: 19),
                    const SizedBox(width: 7),
                    const Expanded(
                      child: Text(
                        'Profil locataire',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: ink,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    if (derniereActionLocataire != null)
                      _badgeStatutActionImmobilier(
                        derniereActionLocataire['statut']?.toString(),
                      ),
                    _navigationProfilsLocataires(
                      locataireId: tenantId,
                      onSelection: _naviguerProfilLocataire,
                    ),
                    boutonFermerProfil,
                  ],
                ),
                if (_peutModifierDossiers)
                  SizedBox(width: double.infinity, child: boutonModifierProfil),
              ],
            )
          else
            Row(
              children: [
                const Icon(Icons.person_outline, color: red, size: 19),
                const SizedBox(width: 7),
                const Expanded(
                  child: Text(
                    'Profil locataire',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: ink, fontWeight: FontWeight.w800),
                  ),
                ),
                if (derniereActionLocataire != null)
                  _badgeStatutActionImmobilier(
                    derniereActionLocataire['statut']?.toString(),
                  ),
                if (_locataireSelectionneId != null)
                  IconButton(
                    tooltip: _profilLocataireEtendu
                        ? 'Afficher la liste des locataires'
                        : 'Agrandir le profil',
                    onPressed: () => setState(() {
                      _profilLocataireEtendu = !_profilLocataireEtendu;
                      _profilLocataireEtenduSession = _profilLocataireEtendu;
                    }),
                    icon: Icon(
                      _profilLocataireEtendu
                          ? Icons.close_fullscreen
                          : Icons.open_in_full,
                      size: 18,
                    ),
                  ),
                if (_peutModifierDossiers) boutonModifierProfil,
                _navigationProfilsLocataires(
                  locataireId: tenantId,
                  onSelection: _naviguerProfilLocataire,
                ),
                boutonFermerProfil,
              ],
            ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.white,
              border: Border.all(color: border),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 12,
              children: [
                SizedBox(
                  width: compact ? double.infinity : 300,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      CircleAvatar(
                        radius: 25,
                        backgroundColor: const Color(0xFFE8EAF0),
                        child: Text(
                          displayName.isEmpty
                              ? '?'
                              : displayName.substring(0, 1).toUpperCase(),
                          style: const TextStyle(
                            color: ink,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  displayName,
                                  softWrap: true,
                                  style: const TextStyle(
                                    color: ink,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                _badge(
                                  libelleStatutProfilActuel,
                                  couleurStatutProfilActuel,
                                ),
                              ],
                            ),
                            Text(
                              phone.isEmpty ? 'Téléphone non renseigné' : phone,
                              style: const TextStyle(
                                color: muted,
                                fontSize: 11,
                              ),
                            ),
                            if (joursRetardMaximum >= 14 &&
                                locataire['statut_profil'] != 'CLOTURE') ...[
                              const SizedBox(height: 5),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFFFF1D6),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: const Color(0xFFF2D098),
                                  ),
                                ),
                                child: Text(
                                  'Avertissement · $joursRetardMaximum j de retard',
                                  style: const TextStyle(
                                    color: Color(0xFF9A5A00),
                                    fontSize: 10,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ],
                            Wrap(
                              spacing: 4,
                              children: [
                                TextButton.icon(
                                  onPressed: whatsapp?.isNotEmpty == true
                                      ? () => _ouvrirContactLocataire(
                                          whatsapp,
                                          whatsapp: true,
                                        )
                                      : null,
                                  icon: const Icon(
                                    Icons.chat_outlined,
                                    size: 14,
                                  ),
                                  label: const Text('WhatsApp'),
                                ),
                                TextButton.icon(
                                  onPressed: phone.isNotEmpty
                                      ? () => _ouvrirContactLocataire(
                                          phone,
                                          whatsapp: false,
                                        )
                                      : null,
                                  icon: const Icon(
                                    Icons.sms_outlined,
                                    size: 14,
                                  ),
                                  label: const Text('Message'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                _infoProfilLocataire(
                  Icons.apartment_outlined,
                  'Immeuble',
                  building?['nom']?.toString() ?? '—',
                ),
                _infoProfilLocataire(Icons.home_outlined, 'Unité', unitLabel),
                _infoProfilLocataire(
                  Icons.event_outlined,
                  'Date d’entrée',
                  _jour(locataire['date_entree']),
                ),
                _infoProfilLocataire(
                  Icons.event_busy_outlined,
                  'Date de libération',
                  _jour(releaseDate),
                ),
                if ((locataire['numero_carte_identite']?.toString() ?? '')
                    .isNotEmpty)
                  _infoProfilLocataire(
                    Icons.badge_outlined,
                    'Carte d’identité',
                    locataire['numero_carte_identite'].toString(),
                  ),
                if (locataire['date_delivrance_carte'] != null)
                  _infoProfilLocataire(
                    Icons.event_outlined,
                    'Date de délivrance',
                    _jour(locataire['date_delivrance_carte']),
                  ),
                if (_expirationCarteIdentite(locataire['date_delivrance_carte'])
                    case final dateExpiration?)
                  _infoProfilLocataire(
                    Icons.verified_user_outlined,
                    'Validité carte',
                    _statutCarteIdentite(dateExpiration),
                    couleur: _carteIdentiteExpiree(dateExpiration)
                        ? const Color(0xFFB42318)
                        : const Color(0xFF15803D),
                  ),
                if ((locataire['lieu_delivrance_carte']?.toString() ?? '')
                    .isNotEmpty)
                  _infoProfilLocataire(
                    Icons.place_outlined,
                    'Lieu de délivrance',
                    locataire['lieu_delivrance_carte'].toString(),
                  ),
                if ((locataire['lieu_travail']?.toString() ?? '').isNotEmpty)
                  _infoProfilLocataire(
                    Icons.business_outlined,
                    'Lieu de travail',
                    locataire['lieu_travail'].toString(),
                  ),
                if ((locataire['fonction']?.toString() ?? '').isNotEmpty)
                  _infoProfilLocataire(
                    Icons.work_outline,
                    'Fonction',
                    locataire['fonction'].toString(),
                  ),
              ],
            ),
          ),
          if (_proprietaire || _administrateur)
            _panneauClotureLocataire(locataire),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final tab in [
                  ('Historique', Icons.schedule),
                  ('Contrats', Icons.description_outlined),
                  if (_peutVoirEcheancesLocataires)
                    ('Échéances', Icons.event_outlined),
                  if (!_gestionnaire) ('Paiements', Icons.payments_outlined),
                  ('Factures et charges', Icons.request_quote_outlined),
                  ('Reçus', Icons.receipt_long_outlined),
                  ('Documents', Icons.folder_outlined),
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: TextButton.icon(
                      onPressed: () {
                        if (_profilLocataireTabScrollController.hasClients) {
                          _profilLocataireTabScrollController.jumpTo(0);
                        }
                        setState(() => _ongletProfilLocataire = tab.$1);
                      },
                      icon: Icon(tab.$2, size: 15),
                      label: Text(tab.$1),
                      style: TextButton.styleFrom(
                        foregroundColor: _ongletProfilLocataire == tab.$1
                            ? red
                            : muted,
                        backgroundColor: _ongletProfilLocataire == tab.$1
                            ? const Color(0xFFF7E9EC)
                            : Colors.transparent,
                        textStyle: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const Divider(height: 1),
          const SizedBox(height: 8),
          _panneau(
            titre: _ongletProfilLocataire == 'Documents'
                ? 'Documents'
                : _ongletProfilLocataire == 'Paiements'
                ? 'Historique des paiements'
                : _ongletProfilLocataire == 'Échéances'
                ? 'Échéances du locataire'
                : _ongletProfilLocataire == 'Factures et charges'
                ? 'Factures et charges du locataire'
                : _ongletProfilLocataire == 'Reçus'
                ? 'Reçus du locataire'
                : _ongletProfilLocataire == 'Contrats'
                ? 'Contrats'
                : 'Historique du locataire',
            sousTitre: '',
            action:
                const {
                      'Historique',
                      'Paiements',
                      'Échéances',
                    }.contains(_ongletProfilLocataire) &&
                    nombreEntreesOnglet > 0
                ? IconButton(
                    tooltip: 'Imprimer en PDF',
                    onPressed: () => _imprimerHistoriqueProfilLocataire(
                      locataire,
                      contracts: contracts,
                      payments: payments,
                      dues: tenantDues,
                      bills: tenantBills,
                      documents: documents,
                      onglet: _ongletProfilLocataire,
                    ),
                    icon: const Icon(Icons.print_outlined, size: 20),
                  )
                : _ongletProfilLocataire == 'Documents' && _peutModifierDossiers
                ? FilledButton.icon(
                    onPressed: () async {
                      await _ajouterDocumentLocataire(locataire);
                      if (_locataireSelectionneId == tenantId) {
                        await _selectionnerLocataire(locataire);
                      }
                    },
                    icon: const Icon(Icons.add, size: 15),
                    label: const Text('Ajouter un document'),
                  )
                : _ongletProfilLocataire == 'Factures et charges' &&
                      _peutCreerDossierLocatif &&
                      _locatairesActifs.any(
                        (row) => row['id']?.toString() == tenantId,
                      )
                ? FilledButton.icon(
                    onPressed: () =>
                        _nouvelleFacture(locataireInitial: locataire),
                    icon: const Icon(Icons.add, size: 15),
                    label: const Text('Créer une facture'),
                  )
                : _ongletProfilLocataire == 'Reçus' && _peutCreerDossierLocatif
                ? FilledButton.icon(
                    onPressed: () => _creerRecuLocataire(locataire),
                    icon: const Icon(Icons.add, size: 15),
                    label: const Text('Créer un reçu'),
                  )
                : _ongletProfilLocataire == 'Contrats' &&
                      _peutCreerDossierLocatif &&
                      recuCautionManquant &&
                      !_afficherClotureLocataire
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      FilledButton.icon(
                        onPressed: null,
                        icon: const Icon(Icons.lock_outline, size: 15),
                        label: const Text('Créer le contrat'),
                      ),
                      const SizedBox(height: 5),
                      SizedBox(
                        width: compact ? 220 : 300,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFF1F0),
                            border: Border.all(color: const Color(0xFFF4C7C3)),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Icon(
                                Icons.info_outline,
                                color: Color(0xFFB42318),
                                size: 16,
                              ),
                              const SizedBox(width: 7),
                              Expanded(
                                child: Text(
                                  recuCautionEnAttente
                                      ? 'Remboursement en attente de validation du propriétaire.'
                                      : 'Créez un reçu de remboursement de la caution du contrat précédent.',
                                  style: const TextStyle(
                                    color: Color(0xFF9F2020),
                                    fontSize: 11,
                                    height: 1.35,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  )
                : _ongletProfilLocataire == 'Contrats' &&
                      _peutCreerDossierLocatif &&
                      !contratEnAttenteValidation &&
                      openBills.isEmpty &&
                      !_afficherClotureLocataire &&
                      (contracts.isEmpty || locataire['date_sortie'] != null)
                ? FilledButton.icon(
                    onPressed: () => _nouveauContrat(locataire),
                    icon: const Icon(Icons.add, size: 15),
                    label: const Text('Créer le contrat'),
                  )
                : _ongletProfilLocataire == 'Contrats' &&
                      _peutCreerDossierLocatif &&
                      !contratEnAttenteValidation &&
                      !_afficherClotureLocataire &&
                      contracts.isNotEmpty &&
                      locataire['date_sortie'] == null &&
                      contratAProlonger != null
                ? FilledButton.icon(
                    onPressed: renouvellementAutorise
                        ? () => _prolongerContratImmobilier(contratAProlonger!)
                        : null,
                    icon: const Icon(Icons.autorenew, size: 15),
                    label: const Text('Renouveler le contrat'),
                  )
                : null,
            contenu: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: _contratProfilOuvertId == null
                  ? null
                  : () => setState(() => _contratProfilOuvertId = null),
              child: contenuOngletAvecDefilement,
            ),
          ),
        ],
      ),
    );
  }

  void _basculerDetailProfilLocataire(String id) {
    setState(() {
      _contratProfilOuvertId = _contratProfilOuvertId == id ? null : id;
    });
  }

  GlobalKey _cleLigneProfilLocataire(String id) =>
      _profilLocataireLigneKeys.putIfAbsent(id, GlobalKey.new);

  void _ouvrirLigneProfilLocataire(String onglet, String id) {
    if (onglet == 'Échéances' && !_peutVoirEcheancesLocataires) {
      return;
    }
    setState(() {
      _ongletProfilLocataire = onglet;
      _contratProfilOuvertId = id;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final rowContext = _cleLigneProfilLocataire(id).currentContext;
      if (rowContext != null) {
        Scrollable.ensureVisible(
          rowContext,
          alignment: 0.2,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Widget _tableauDetailProfilLocataire(
    String id,
    List<(String, String)> lignes, {
    Widget? contenuSupplementaire,
  }) {
    if (_contratProfilOuvertId != id) return const SizedBox.shrink();
    return _tableauDetails(
      lignes,
      contenuSupplementaire: contenuSupplementaire,
      retrait: 34,
    );
  }

  Widget _tableauDetails(
    List<(String, String)> lignes, {
    Widget? contenuSupplementaire,
    double retrait = 0,
    Color? accentTotal,
  }) {
    return Container(
      width: double.infinity,
      margin: EdgeInsets.fromLTRB(retrait, 0, 0, 10),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        border: Border.all(color: const Color(0xFFE5E7EB)),
        borderRadius: BorderRadius.circular(10),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Table(
            columnWidths: const {0: FlexColumnWidth(2), 1: FlexColumnWidth(3)},
            border: TableBorder.symmetric(
              inside: const BorderSide(color: Color(0xFFE5E7EB)),
            ),
            children: [
              for (final ligne in lignes)
                TableRow(
                  decoration: accentTotal != null && ligne == lignes.last
                      ? BoxDecoration(color: accentTotal.withValues(alpha: .09))
                      : null,
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(10),
                      child: Text(
                        ligne.$1,
                        style: const TextStyle(
                          color: Color(0xFF6B7280),
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(10),
                      child: Text(
                        ligne.$2,
                        style: TextStyle(
                          color: ligne == lignes.last && accentTotal != null
                              ? accentTotal
                              : const Color(0xFF111827),
                          fontWeight:
                              accentTotal != null && ligne == lignes.last
                              ? FontWeight.w800
                              : null,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          ),
          if (contenuSupplementaire != null) contenuSupplementaire,
        ],
      ),
    );
  }

  Widget _infoProfilLocataire(
    IconData icon,
    String label,
    String value, {
    Color? couleur,
  }) => SizedBox(
    width: 125,
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 17, color: const Color(0xFF9F2034)),
        const SizedBox(width: 6),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: const TextStyle(color: Color(0xFF697386), fontSize: 10),
              ),
              Text(
                value,
                style: TextStyle(
                  color: couleur ?? const Color(0xFF202637),
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
                softWrap: true,
              ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _sectionContrats() {
    final rows = _contrats.toList()
      ..sort((a, b) => '${a['date_fin']}'.compareTo('${b['date_fin']}'));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _titreSection(
          'Contrats de location',
          _gestionnaire
              ? 'Durée, renouvellement et confirmation du propriétaire'
              : 'Durée, renouvellement et échéancier',
        ),
        const SizedBox(height: 12),
        _panneau(
          titre: 'Contrats',
          sousTitre: '${rows.length} contrat(s)',
          contenu: rows.isEmpty
              ? _messageVide('Aucun contrat enregistré.')
              : Column(children: [for (final row in rows) _ligneContrat(row)]),
        ),
      ],
    );
  }

  Widget _ligneContrat(Map<String, dynamic> row) {
    final locataire = _chercher(
      _locataires,
      (e) => e['id']?.toString() == row['locataire_id']?.toString(),
    );
    final logement = _chercher(
      _logements,
      (e) => e['id']?.toString() == row['logement_id']?.toString(),
    );
    final unitName = logement?['nom']?.toString().trim() ?? '';
    final unitLabel = unitName.isNotEmpty
        ? unitName
        : logement?['reference']?.toString() ?? 'Logement';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const CircleAvatar(child: Icon(Icons.description_outlined)),
      title: Text(
        '${locataire?['prenom'] ?? ''} ${locataire?['nom'] ?? ''}'.trim(),
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
      subtitle: Text(
        _gestionnaire
            ? '$unitLabel · ${_jour(row['date_debut'])} au ${_jour(row['date_fin'])} · ${row['frequence'] ?? 'MENSUELLE'}'
            : '$unitLabel · ${_jour(row['date_debut'])} au ${_jour(row['date_fin'])} · ${row['frequence'] ?? 'MENSUELLE'}\n'
                  'Total ${_montant(row['montant_total_attendu'])} FCFA · versé ${_montant(row['montant_verse'])} FCFA · reste ${_montant(row['montant_restant'])} FCFA'
                  '${_resumeVersementInitial(row)}',
        maxLines: 4,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (!_gestionnaire)
                Text(
                  '${_montant(row['loyer_mensuel'])} FCFA',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              _badge(
                row['archive'] == true
                    ? 'Supprimé'
                    : row['confirme_par_proprietaire'] == true
                    ? 'Confirmé'
                    : _libelleStatutContrat(row['statut']?.toString()),
                row['archive'] == true
                    ? const Color(0xFF6B7280)
                    : const Color(0xFF16A34A),
              ),
            ],
          ),
          if (_peutModifierDossiers && row['archive'] != true)
            PopupMenuButton<String>(
              tooltip: 'Actions du contrat',
              onSelected: (action) {
                if (action == 'CONFIRMER') {
                  _confirmerContrat(row);
                } else if (action == 'REOUVRIR') {
                  _invaliderConfirmationContrat(row);
                } else if (action == 'MODIFIER') {
                  _modifierContrat(row);
                } else {
                  _supprimerContrat(row);
                }
              },
              itemBuilder: (context) => [
                if (_proprietaire && row['confirme_par_proprietaire'] != true)
                  const PopupMenuItem(
                    value: 'CONFIRMER',
                    child: Text('Confirmer le contrat'),
                  ),
                if ((_proprietaire || _administrateur) &&
                    _contratReouvrable(row))
                  const PopupMenuItem(
                    value: 'REOUVRIR',
                    child: Text('Invalider la confirmation et rouvrir'),
                  ),
                PopupMenuItem(
                  value: 'MODIFIER',
                  enabled: _contratModifiable(row),
                  child: const Text('Modifier le contrat'),
                ),
                PopupMenuItem(
                  value: 'SUPPRIMER',
                  enabled: _contratModifiable(row),
                  child: const Text('Supprimer le contrat'),
                ),
                if (!_contratModifiable(row))
                  const PopupMenuItem<String>(
                    enabled: false,
                    child: Text('Verrouillé par la confirmation ou le délai'),
                  ),
              ],
            ),
        ],
      ),
      onTap: _gestionnaire ? null : () => _ouvrirDetails(row, 'Contrat'),
    );
  }

  String _resumeVersementInitial(Map<String, dynamic> row) {
    final amount = _nombre(row['versement_initial_annonce']);
    if (amount <= 0) return '';
    final date = _jour(row['date_versement_initial']);
    return row['versement_initial_confirme'] == true
        ? '\nVersement initial confirmé : ${_montant(amount)} FCFA le $date'
        : '\nVersement annoncé, non comptabilisé : ${_montant(amount)} FCFA le $date';
  }

  bool _contratModifiable(Map<String, dynamic> row) {
    if (contratImmobilierVerrouilleParFinOuCloture(
      statut: row['statut']?.toString(),
      confirmeParProprietaire: row['confirme_par_proprietaire'] == true,
      dateFin: _date(row['date_fin']),
      aujourdHui: heureCameroun(DateTime.now()),
    )) {
      return false;
    }
    if (_administrateur || _proprietaire) return true;
    if (_gestionnaire) {
      if (row['confirme_par_proprietaire'] != true) return true;
      final contratId = row['id']?.toString();
      return _actionsImmobilier.any((action) {
        if (action['type_action'] != 'CONTRAT_MODIFIER' ||
            !const {'REFUSEE', 'BROUILLON'}.contains(action['statut'])) {
          return false;
        }
        final donnees = action['donnees'] is Map
            ? action['donnees'] as Map
            : const <Object?, Object?>{};
        return donnees['contrat_id']?.toString() == contratId;
      });
    }
    return false;
  }

  bool _contratReouvrable(Map<String, dynamic> row) {
    if (row['confirme_par_proprietaire'] != true) return false;
    final statut = row['statut']?.toString();
    final dateFin = _date(row['date_fin']);
    final todayNow = heureCameroun(DateTime.now());
    final today = DateTime(todayNow.year, todayNow.month, todayNow.day);
    return statut != 'TERMINE' &&
        statut != 'RESILIE' &&
        statut != 'RUPTURE' &&
        (dateFin == null || !dateFin.isBefore(today));
  }

  Future<void> _modifierContrat(
    Map<String, dynamic> row, {
    Map<String, dynamic>? actionExistante,
  }) async {
    if (!_peutModifierDossiers || !_contratModifiable(row)) {
      _message(
        'Le contrat est verrouillé selon la confirmation du propriétaire et le délai de 24 heures.',
      );
      return;
    }
    final donnees = actionExistante?['donnees'] is Map
        ? Map<String, dynamic>.from(actionExistante!['donnees'] as Map)
        : <String, dynamic>{};
    final initial = {...row, ...donnees};
    final now = heureCameroun(DateTime.now());
    DateTime start = _date(initial['date_debut']) ?? now;
    final finExistante = _date(initial['date_fin']);
    DateTime end = finExistante == null
        ? ajouterMoisJourAncre(start, 12)
        : dateAncreeMois(start, finExistante.year, finExistante.month);
    final premiereExistante = _date(initial['premiere_echeance']);
    DateTime firstDue = premiereExistante == null
        ? start
        : dateAncreeMois(
            start,
            premiereExistante.year,
            premiereExistante.month,
          );
    final rent = TextEditingController(
      text: '${initial['loyer_mensuel'] ?? ''}',
    );
    final deposit = TextEditingController(
      text: '${initial['montant_caution'] ?? 0}',
    );
    final waterIndex = TextEditingController(
      text: '${initial['index_eau'] ?? 0}',
    );
    final electricityIndex = TextEditingController(
      text: '${initial['index_electricite'] ?? 0}',
    );
    var frequency = initial['frequence']?.toString() ?? 'MENSUELLE';
    Future<void> pick(
      StateSetter refresh,
      DateTime initial,
      ValueChanged<DateTime> set,
    ) async {
      final selected = await showDatePicker(
        context: context,
        initialDate: initial,
        firstDate: DateTime(2000),
        lastDate: DateTime(now.year + 20),
      );
      if (selected != null) refresh(() => set(selected));
    }

    final choix = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refresh) => AlertDialog(
          title: const Text('Modifier le contrat'),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _champ(rent, 'Loyer mensuel (FCFA)', nombre: true),
                  const SizedBox(height: 10),
                  _champ(deposit, 'Caution (FCFA)', nombre: true),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: frequency,
                    decoration: const InputDecoration(labelText: 'Fréquence'),
                    items: const [
                      DropdownMenuItem(
                        value: 'MENSUELLE',
                        child: Text('Mensuelle'),
                      ),
                      DropdownMenuItem(
                        value: 'BIMENSUELLE',
                        child: Text('Tous les 2 mois'),
                      ),
                      DropdownMenuItem(
                        value: 'TRIMESTRIELLE',
                        child: Text('Trimestrielle'),
                      ),
                      DropdownMenuItem(
                        value: 'SEMESTRIELLE',
                        child: Text('Semestrielle'),
                      ),
                      DropdownMenuItem(
                        value: 'ANNUELLE',
                        child: Text('Annuelle'),
                      ),
                      DropdownMenuItem(
                        value: 'TOTALITE',
                        child: Text('Totalité du contrat'),
                      ),
                    ],
                    onChanged: (value) => refresh(() {
                      frequency = value ?? frequency;
                      if (frequency == 'TOTALITE') firstDue = end;
                    }),
                  ),
                  const SizedBox(height: 10),
                  _champ(
                    waterIndex,
                    'Index initial du compteur d’eau',
                    nombre: true,
                  ),
                  const SizedBox(height: 10),
                  _champ(
                    electricityIndex,
                    'Index initial du compteur électrique',
                    nombre: true,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 4,
                    children: [
                      TextButton(
                        onPressed: () => pick(refresh, start, (value) {
                          start = value;
                          end = dateAncreeMois(start, end.year, end.month);
                          if (end.isBefore(start)) {
                            end = ajouterMoisJourAncre(start, 12);
                          }
                          firstDue = dateAncreeMois(
                            start,
                            firstDue.year,
                            firstDue.month,
                          );
                          if (firstDue.isBefore(start) ||
                              firstDue.isAfter(end)) {
                            firstDue = start;
                          }
                          if (frequency == 'TOTALITE') firstDue = end;
                        }),
                        child: Text('Début ${_jour(start)}'),
                      ),
                      TextButton(
                        onPressed: () => pick(refresh, end, (value) {
                          end = dateAncreeMois(start, value.year, value.month);
                          if (frequency == 'TOTALITE') firstDue = end;
                          if (firstDue.isAfter(end)) firstDue = start;
                        }),
                        child: Text('Fin ${_jour(end)}'),
                      ),
                      TextButton(
                        onPressed: () => pick(refresh, firstDue, (value) {
                          firstDue = dateAncreeMois(
                            start,
                            value.year,
                            value.month,
                          );
                        }),
                        child: Text('1re échéance ${_jour(firstDue)}'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          actions: [
            OutlinedButton.icon(
              onPressed: () => Navigator.pop(dialogContext, 'brouillon'),
              icon: const Icon(Icons.save_outlined),
              label: const Text('BROUILLON'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('ANNULER'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, 'soumettre'),
              child: const Text('ENREGISTRER'),
            ),
          ],
        ),
      ),
    );
    final amount = int.tryParse(rent.text.replaceAll(RegExp(r'[^0-9]'), ''));
    if (choix != null &&
        (choix == 'brouillon' ||
            (amount != null &&
                amount > 0 &&
                end.isAfter(start.subtract(const Duration(days: 1))) &&
                !firstDue.isBefore(start) &&
                !firstDue.isAfter(end)))) {
      try {
        final brouillon = choix == 'brouillon' || actionExistante != null;
        final id = await Supa.modifierContratImmobilier(
          contratId: row['id'].toString(),
          brouillon: brouillon,
          actionId: actionExistante?['id']?.toString(),
          valeurs: {
            'date_debut': start.toIso8601String().split('T').first,
            'date_fin': end.toIso8601String().split('T').first,
            'premiere_echeance': firstDue.toIso8601String().split('T').first,
            'loyer_mensuel': amount ?? 0,
            'montant_caution':
                int.tryParse(deposit.text.replaceAll(RegExp(r'[^0-9]'), '')) ??
                0,
            'frequence': frequency,
            'index_eau': double.tryParse(waterIndex.text.trim()) ?? 0,
            'index_electricite':
                double.tryParse(electricityIndex.text.trim()) ?? 0,
          },
        );
        if (actionExistante != null && choix == 'soumettre') {
          await Supa.soumettreBrouillonContratImmobilier(id!);
        }
        if (mounted) {
          await _charger(afficherChargement: false);
          if (mounted)
            _message(
              choix == 'brouillon'
                  ? 'Modification enregistrée en brouillon.'
                  : _gestionnaire
                  ? 'Demande soumise au propriétaire.'
                  : 'Contrat modifié.',
            );
        }
      } catch (error) {
        if (mounted)
          _message('Enregistrement impossible : ${texteErreur(error)}');
      }
    } else if (choix != null) {
      _message('Vérifiez les dates et les montants du contrat.');
    }
    rent.dispose();
    deposit.dispose();
    waterIndex.dispose();
    electricityIndex.dispose();
  }

  Future<void> _supprimerContrat(Map<String, dynamic> row) async {
    if (!_peutModifierDossiers || !_contratModifiable(row)) {
      _message(
        'Le contrat est verrouillé selon la confirmation du propriétaire et le délai de 24 heures.',
      );
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Supprimer le contrat'),
        content: const Text(
          'Le contrat sera masqué, mais son historique et ses paiements seront conservés.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('ANNULER'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('SUPPRIMER'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await _executerAction(
        () => Supa.supprimerContratImmobilier(row['id'].toString()),
        'Contrat supprimé. Les paiements et documents sont conservés.',
      );
    }
  }

  Future<void> _confirmerContrat(Map<String, dynamic> row) async {
    if (!_proprietaire || row['confirme_par_proprietaire'] == true) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Confirmer le contrat'),
        content: const Text(
          'Après confirmation, le gestionnaire ne pourra plus modifier ni supprimer ce contrat.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('ANNULER'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('CONFIRMER'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await _executerAction(
        () => Supa.confirmerContratImmobilier(row['id'].toString()),
        'Contrat confirmé par le propriétaire.',
      );
    }
  }

  Future<void> _invaliderConfirmationContrat(Map<String, dynamic> row) async {
    if ((!_proprietaire && !_administrateur) ||
        row['confirme_par_proprietaire'] != true ||
        !_contratReouvrable(row)) {
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Rouvrir les modifications'),
        content: const Text(
          'Le gestionnaire pourra de nouveau modifier ou supprimer ce contrat, puis le soumettre au propriétaire.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('ANNULER'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('ROUVRIR'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await _executerAction(
        () => Supa.invaliderConfirmationContratImmobilier(row['id'].toString()),
        'Confirmation invalidée. Le gestionnaire peut modifier et resoumettre le contrat.',
      );
    }
  }

  Widget _sectionEcheances() {
    if (!_financeVisible) return _accesFinanceGestionnaire();
    final rows = _echeances.toList()
      ..sort((a, b) => '${a['date_limite']}'.compareTo('${b['date_limite']}'));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _titreSection(
          'Échéances de paiement',
          'Suivi des loyers attendus, partiels et en retard',
          action: IconButton(
            tooltip: 'Actualiser les échéances',
            onPressed: _charger,
            icon: const Icon(Icons.refresh),
          ),
        ),
        const SizedBox(height: 12),
        _panneau(
          titre: 'Échéances',
          sousTitre: '${rows.length} échéance(s)',
          contenu: rows.isEmpty
              ? _messageVide('Aucune échéance générée.')
              : Column(children: [for (final row in rows) _ligneEcheance(row)]),
        ),
      ],
    );
  }

  Widget _ligneEcheance(Map<String, dynamic> row) {
    final locataire = _chercher(
      _locataires,
      (e) => e['id']?.toString() == row['locataire_id']?.toString(),
    );
    final logement = _chercher(
      _logements,
      (e) => e['id']?.toString() == row['logement_id']?.toString(),
    );
    final retard = _nombre(row['jours_retard']);
    final couleur = row['statut'] == 'SUSPENDUE'
        ? const Color(0xFF6B7280)
        : row['statut'] == 'PAYEE'
        ? const Color(0xFF16A34A)
        : row['statut'] == 'ECHEC'
        ? const Color(0xFFDC2626)
        : row['statut'] == 'RETARD'
        ? retard >= 7
              ? const Color(0xFFDC2626)
              : const Color(0xFFD97706)
        : row['statut'] == 'A_ECHEANCE'
        ? const Color(0xFFD97706)
        : retard >= 7
        ? const Color(0xFFDC2626)
        : retard > 0
        ? const Color(0xFFD97706)
        : const Color(0xFF2563EB);
    final id = row['id'].toString();
    final nom = '${locataire?['prenom'] ?? ''} ${locataire?['nom'] ?? ''}'
        .trim();
    final reference = logement?['reference'] ?? 'Logement';
    final statut = _libelleStatutEcheance(row);
    final reste = '${_montant(row['montant_restant'])} FCFA';
    final resume = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(nom, style: const TextStyle(fontWeight: FontWeight.w700)),
        Text('$reference · Échéance du ${_jour(row['date_limite'])}'),
        Text(
          'Payé ${_montant(row['montant_paye'])} / ${_montant(row['montant_attendu'])} FCFA',
          style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
        ),
      ],
    );
    final solde = Wrap(
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 4,
      children: [
        Text(
          reste,
          style: TextStyle(color: couleur, fontWeight: FontWeight.w900),
        ),
        _badge(statut, couleur),
      ],
    );
    final relance = _peutGerer && row['montant_restant'] != 0
        ? IconButton(
            tooltip: 'Envoyer un message personnalisé',
            onPressed: () => _envoyerMessageRelance(row),
            icon: const Icon(Icons.mark_chat_unread_outlined),
          )
        : null;
    return ValueListenableBuilder<String?>(
      key: ValueKey('impaye-$id'),
      valueListenable: _echeanceOuverte,
      builder: (context, selection, _) {
        final ouverte = selection == id;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              expanded: ouverte,
              child: InkWell(
                onTap: () => _echeanceOuverte.value = ouverte ? null : id,
                borderRadius: BorderRadius.circular(10),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: LayoutBuilder(
                    builder: (context, contraintes) {
                      final compact =
                          contraintes.maxWidth <
                          580 * MediaQuery.textScalerOf(context).scale(14) / 14;
                      return Column(
                        children: [
                          Row(
                            children: [
                              const CircleAvatar(
                                radius: 18,
                                child: Icon(
                                  Icons.event_available_outlined,
                                  size: 20,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(child: resume),
                              if (!compact) ...[
                                const SizedBox(width: 12),
                                Expanded(child: solde),
                                if (relance != null) relance,
                              ],
                              AnimatedRotation(
                                turns: ouverte ? .5 : 0,
                                duration: const Duration(milliseconds: 180),
                                child: const Icon(Icons.keyboard_arrow_down),
                              ),
                            ],
                          ),
                          if (compact)
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Flexible(child: solde),
                                if (relance != null) relance,
                              ],
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
            AnimatedSize(
              alignment: Alignment.topCenter,
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOut,
              onEnd: () {
                if (_echeanceOuverte.value == id) {
                  Scrollable.ensureVisible(
                    context,
                    alignmentPolicy:
                        ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
                    duration: const Duration(milliseconds: 180),
                  );
                }
              },
              child: ouverte
                  ? _detailEcheance(row, statut, reste, couleur)
                  : const SizedBox.shrink(),
            ),
          ],
        );
      },
    );
  }

  Widget _detailEcheance(
    Map<String, dynamic> row,
    String statut,
    String reste,
    Color couleur,
  ) {
    final contrat = _chercher(_contrats, (c) => c['id'] == row['contrat_id']);
    return _tableauDetails([
      if (contrat != null)
        (
          'Contrat',
          '${_jour(contrat['date_debut'])} – ${_jour(contrat['date_fin'])}',
        ),
      (
        'Période couverte',
        '${_jour(row['periode_debut'])} – ${_jour(row['periode_fin'])}',
      ),
      ('Date limite', _jour(row['date_limite'])),
      ('Statut', statut),
      ('Montant attendu', '${_montant(row['montant_attendu'])} FCFA'),
      ('Montant payé', '${_montant(row['montant_paye'])} FCFA'),
      ('Reste à payer', reste),
    ], accentTotal: couleur);
  }

  Future<void> _envoyerMessageRelance(Map<String, dynamic> echeance) async {
    final tenant = _chercher(
      _locataires,
      (e) => e['id']?.toString() == echeance['locataire_id']?.toString(),
    );
    final whatsappPhone = tenant?['whatsapp']?.toString() ?? '';
    final phone = whatsappPhone.trim().isNotEmpty
        ? whatsappPhone
        : tenant?['telephone']?.toString() ?? '';
    if (phone.trim().isEmpty) {
      _message('Aucun numéro de contact enregistré pour ce locataire.');
      return;
    }
    final name = '${tenant?['prenom'] ?? ''} ${tenant?['nom'] ?? ''}'.trim();
    final message = TextEditingController(
      text:
          'Bonjour ${name.isEmpty ? 'cher locataire' : name}, votre échéance de loyer de ${_montant(echeance['montant_restant'])} FCFA est prévue le ${_jour(echeance['date_limite'])}. Merci de nous confirmer la prise en compte de ce paiement.',
    );
    final send = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Message au locataire'),
        content: SizedBox(
          width: 440,
          child: TextField(
            controller: message,
            minLines: 3,
            maxLines: 6,
            decoration: const InputDecoration(
              labelText: 'Modifier votre message',
              border: OutlineInputBorder(),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('ANNULER'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(dialogContext, true),
            icon: const Icon(Icons.chat_outlined),
            label: const Text('OUVRIR WHATSAPP'),
          ),
        ],
      ),
    );
    if (send == true && message.text.trim().isNotEmpty) {
      var digits = phone.replaceAll(RegExp(r'[^0-9]'), '');
      if (digits.length == 9) digits = '237$digits';
      final uri = Uri.parse(
        'https://wa.me/$digits',
      ).replace(queryParameters: {'text': message.text.trim()});
      if (!await launchUrl(uri, mode: LaunchMode.externalApplication) &&
          mounted) {
        _message('Impossible d’ouvrir WhatsApp.');
      }
    }
    message.dispose();
  }

  Widget _sectionPaiements() {
    final rows = _historiquePaiementsAvecRemboursements(
      paiements: _paiements,
      recus: _recus,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _titreSection(
          'Paiements',
          'Encaissements, remboursements et reçus',
          action: _peutCreerDossierLocatif
              ? FilledButton.icon(
                  onPressed: _enregistrerPaiement,
                  icon: const Icon(Icons.add),
                  label: const Text('ENREGISTRER UN PAIEMENT'),
                )
              : null,
        ),
        const SizedBox(height: 12),
        _panneau(
          titre: 'Historique des paiements',
          sousTitre: '${rows.length} mouvement(s)',
          contenu: rows.isEmpty
              ? _messageVide('Aucun paiement enregistré.')
              : Column(children: [for (final row in rows) _lignePaiement(row)]),
        ),
      ],
    );
  }

  Widget _lignePaiement(Map<String, dynamic> row) {
    final locataire = _chercher(
      _locataires,
      (e) => e['id']?.toString() == row['locataire_id']?.toString(),
    );
    final positif = row['sens'] == 'ENTREE';
    final reference = row['reference_transaction']?.toString().trim();
    final remboursementCaution = row['nature'] == 'REMBOURSEMENT_CAUTION';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(
        backgroundColor:
            (positif ? const Color(0xFF16A34A) : const Color(0xFFDC2626))
                .withValues(alpha: .1),
        child: Icon(
          positif ? Icons.call_received : Icons.call_made,
          color: positif ? const Color(0xFF16A34A) : const Color(0xFFDC2626),
        ),
      ),
      title: Text(
        '${locataire?['prenom'] ?? ''} ${locataire?['nom'] ?? ''}'.trim(),
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
      subtitle: Text(
        '${remboursementCaution ? 'Remboursement de caution' : row['nature'] ?? 'Paiement'} · ${_jour(row['date_paiement'])} · ${row['mode_paiement'] ?? ''}'
        '${reference == null || reference.isEmpty ? '' : ' · $reference'}'
        '${_joursRetardPaiement(row) > 0 ? '\nPayé avec ${_joursRetardPaiement(row)} j de retard' : ''}',
      ),
      trailing: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (remboursementCaution && !positif)
            _badge('Remboursé', const Color(0xFFDC2626))
          else if (positif)
            _badge('Payé', const Color(0xFF16A34A)),
          Text(
            '${positif ? '+' : '−'}${_montant(row['montant'])} FCFA',
            style: TextStyle(
              color: positif
                  ? const Color(0xFF16A34A)
                  : const Color(0xFFDC2626),
              fontWeight: FontWeight.w900,
            ),
          ),
        ],
      ),
      onTap: () => _ouvrirDetails(row, 'Paiement'),
    );
  }

  Widget _sectionFactures() {
    final rows = _factures.toList()
      ..sort((a, b) => '${a['date_limite']}'.compareTo('${b['date_limite']}'));
    final tenantsForSettlement = rows
        .where(
          (row) =>
              _nombre(row['montant_restant']) > 0 &&
              _locataireSorti(row['locataire_id']?.toString()),
        )
        .map((row) => row['locataire_id']?.toString())
        .whereType<String>()
        .toSet()
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _titreSection(
          'Factures et charges',
          'Eau, électricité et autres charges',
        ),
        const SizedBox(height: 12),
        _panneau(
          titre: 'Factures',
          sousTitre: '${rows.length} facture(s)',
          contenu: rows.isEmpty
              ? _messageVide('Aucune facture enregistrée.')
              : Column(children: [for (final row in rows) _ligneFacture(row)]),
        ),
        if (_proprietaire)
          for (final tenantId in tenantsForSettlement)
            Builder(
              builder: (context) {
                final tenant = _chercher(
                  _locataires,
                  (row) => row['id']?.toString() == tenantId,
                );
                final unpaidCount = rows
                    .where(
                      (row) =>
                          row['locataire_id']?.toString() == tenantId &&
                          _nombre(row['montant_restant']) > 0,
                    )
                    .length;
                return Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: _panneau(
                    titre:
                        'Solde de sortie · ${tenant?['prenom'] ?? ''} ${tenant?['nom'] ?? ''}',
                    sousTitre:
                        '$unpaidCount facture(s) restante(s) après le départ',
                    action: OutlinedButton.icon(
                      onPressed: () => _imputerCautionFactures(tenantId),
                      icon: const Icon(Icons.verified_outlined),
                      label: const Text('IMPUTER LA CAUTION'),
                    ),
                    contenu: const Text(
                      'Après inspection des lieux, sélectionnez les factures que la caution doit couvrir.',
                      style: TextStyle(color: Color(0xFF6B7280), fontSize: 12),
                    ),
                  ),
                );
              },
            ),
      ],
    );
  }

  bool _locataireSorti(String? tenantId) {
    if (tenantId == null) return false;
    final tenant = _chercher(
      _locataires,
      (row) => row['id']?.toString() == tenantId,
    );
    if (tenant?['date_sortie'] != null || tenant?['archive'] == true)
      return true;
    final today = heureCameroun(DateTime.now());
    final todayDate = DateTime(today.year, today.month, today.day);
    final contracts = _contrats.where(
      (row) =>
          row['locataire_id']?.toString() == tenantId && row['archive'] != true,
    );
    if (contracts.isEmpty) return false;
    return contracts.every((row) {
      final end = _date(row['date_fin']);
      return end != null &&
          DateTime(end.year, end.month, end.day).isBefore(todayDate);
    });
  }

  Future<void> _imputerCautionFactures(String tenantId) async {
    if (!_proprietaire || !_locataireSorti(tenantId)) return;
    final invoices =
        _factures
            .where(
              (row) =>
                  row['locataire_id']?.toString() == tenantId &&
                  _nombre(row['montant_restant']) > 0 &&
                  row['archive'] != true,
            )
            .toList()
          ..sort(
            (a, b) => '${a['date_limite']}'.compareTo('${b['date_limite']}'),
          );
    if (invoices.isEmpty) return;
    final ids = invoices.map((row) => row['id'].toString()).toList();
    final selected = <String>{};
    bool inspectionFaite = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refresh) => AlertDialog(
          title: const Text('Imputer la caution sur les factures'),
          content: SizedBox(
            width: 500,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'L’imputation utilise uniquement la caution déjà encaissée. Elle marque les factures réglées sans créer un nouvel encaissement dans la trésorerie.',
                  ),
                  const SizedBox(height: 10),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      'Sélectionner toutes les factures restantes',
                    ),
                    value: selected.length == ids.length,
                    onChanged: (value) => refresh(() {
                      selected
                        ..clear()
                        ..addAll(value == true ? ids : const <String>[]);
                    }),
                  ),
                  const Divider(),
                  for (final invoice in invoices)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: selected.contains(invoice['id'].toString()),
                      title: Text(invoice['libelle']?.toString() ?? 'Facture'),
                      subtitle: Text(
                        '${_jour(invoice['date_limite'])} · reste ${_montant(invoice['montant_restant'])} FCFA',
                      ),
                      onChanged: (value) => refresh(() {
                        final id = invoice['id'].toString();
                        if (value == true) {
                          selected.add(id);
                        } else {
                          selected.remove(id);
                        }
                      }),
                    ),
                  const Divider(),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: inspectionFaite,
                    title: const Text('Inspection des lieux effectuée'),
                    onChanged: (value) =>
                        refresh(() => inspectionFaite = value == true),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('ANNULER'),
            ),
            FilledButton(
              onPressed: selected.isNotEmpty && inspectionFaite
                  ? () => Navigator.pop(dialogContext, true)
                  : null,
              child: const Text('MARQUER COMME PAYÉES'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      await _executerAction(
        () => Supa.imputerCautionSurFactures(
          locataireId: tenantId,
          factureIds: selected.toList(),
        ),
        'Factures réglées par imputation de la caution.',
      );
    }
  }

  List<Map<String, dynamic>> _sousFacturesPourFacture(
    Map<String, dynamic> facture,
  ) {
    final factureId = facture['id']?.toString();
    if (factureId == null) return const [];
    final paiements = _paiements
        .where(
          (paiement) =>
              paiement['facture_id']?.toString() == factureId &&
              paiement['sens'] == 'ENTREE',
        )
        .toList();
    paiements.sort((a, b) {
      final dateOrder = (_date(a['date_paiement']) ?? DateTime(1900)).compareTo(
        _date(b['date_paiement']) ?? DateTime(1900),
      );
      return dateOrder != 0
          ? dateOrder
          : '${a['created_at']}'.compareTo('${b['created_at']}');
    });
    return paiements;
  }

  Widget _sectionSousFactures(
    Map<String, dynamic> facture, {
    bool compact = false,
  }) {
    final paiements = _sousFacturesPourFacture(facture);
    if (paiements.isEmpty) return const SizedBox.shrink();
    return ExpansionTile(
      dense: true,
      tilePadding: EdgeInsets.symmetric(horizontal: compact ? 2 : 12),
      childrenPadding: EdgeInsets.only(left: compact ? 18 : 28, right: 8),
      leading: const Icon(Icons.receipt_long_outlined, size: 18),
      title: Text('Sous-factures (${paiements.length})'),
      children: [
        for (var index = 0; index < paiements.length; index++)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(
              'Sous-facture ${index + 1} · ${_montant(paiements[index]['montant'])} FCFA',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
            subtitle: Text(
              '${_jour(paiements[index]['date_paiement'])} · ${paiements[index]['mode_paiement'] ?? '—'}',
              style: const TextStyle(fontSize: 11),
            ),
            trailing: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 2,
              children: [
                _badge('Payé', const Color(0xFF16A34A)),
                if (paiements[index]['justificatif_path']
                        ?.toString()
                        .isNotEmpty ==
                    true)
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: 'Ouvrir le reçu de cette sous-facture',
                    onPressed: () => _ouvrirDocumentLocataire(
                      paiements[index]['justificatif_path'].toString(),
                    ),
                    icon: const Icon(Icons.receipt_long_outlined, size: 17),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _ligneFacture(Map<String, dynamic> row) {
    final locataire = _chercher(
      _locataires,
      (e) => e['id']?.toString() == row['locataire_id']?.toString(),
    );
    final logement = _chercher(
      _logements,
      (e) => e['id']?.toString() == row['logement_id']?.toString(),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: CircleAvatar(
            child: Icon(
              row['nature'] == 'LOYER'
                  ? Icons.payments_outlined
                  : row['nature'] == 'EAU'
                  ? Icons.water_drop_outlined
                  : row['nature'] == 'ELECTRICITE'
                  ? Icons.bolt
                  : Icons.receipt_long_outlined,
            ),
          ),
          title: Text(
            row['libelle']?.toString() ??
                row['nature']?.toString() ??
                'Facture',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          subtitle: Text(
            '${locataire?['prenom'] ?? ''} ${locataire?['nom'] ?? ''} · ${logement?['reference'] ?? 'Logement'}'
            ' · Réf. ${row['reference'] ?? '—'}'
            '${row['type_contrat'] == true || row['frequence_recurrence'] == 'CONTRAT' ? ' · Facture de contrat' : ''}'
            '${row['facture_precedente_id'] == null ? '' : ' · Suite de ${_referenceFactureLiee(row)}'}'
            ' · Paiement par ${libellePayeurFacture(row['payeur'])}'
            ' · ${_resumeMontantsFacture(row)}',
          ),
          trailing: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 4,
            children: [
              _badge(_libelleStatutFacture(row), _couleurStatutFacture(row)),
              IconButton(
                tooltip: 'Imprimer la facture',
                onPressed: () => _imprimerFacture(row),
                icon: const Icon(Icons.print_outlined),
              ),
            ],
          ),
          onTap: () => _ouvrirDetails(row, 'Facture'),
        ),
        _sectionSousFactures(row),
      ],
    );
  }

  String _natureFacture(Map<String, dynamic> row) => switch (row['nature']) {
    'LOYER' => 'Règlement d’échéance',
    'EAU' => 'Eau',
    'ELECTRICITE' => 'Électricité',
    'AUTRE_CHARGE' => 'Autres frais',
    _ => row['nature']?.toString() ?? 'Facture',
  };

  String _libelleStatutFacture(Map<String, dynamic> row) {
    final statut = row['statut']?.toString();
    final jours = _nombre(row['jours_retard']);
    if (statut == 'PAYEE') return 'Payée';
    if (statut == 'ECHEC') return 'Échec · $jours j';
    if (statut == 'RETARD') return 'En retard · $jours j';
    if (statut == 'EN_COURS' || statut == 'EN_ATTENTE') return 'En cours';
    if (_factureInsuffisante(row)) return 'Insuffisant';
    if (_factureOuverte(row)) return 'Ouverte';
    return 'À venir';
  }

  Color _couleurStatutFacture(Map<String, dynamic> row) {
    final statut = row['statut']?.toString();
    if (statut == 'PAYEE') return const Color(0xFF16A34A);
    if (statut == 'ECHEC' || statut == 'RETARD' || _factureInsuffisante(row)) {
      return const Color(0xFFDC2626);
    }
    return const Color(0xFFD97706);
  }

  bool _factureInsuffisante(Map<String, dynamic> row) =>
      row['statut'] != 'RETARD' &&
      row['statut'] != 'ECHEC' &&
      _nombre(row['montant_paye']) > 0 &&
      _nombre(row['montant_restant']) > 0;

  bool _factureOuverte(Map<String, dynamic> row) =>
      _nombre(row['montant_paye']) <= 0 &&
      _nombre(row['montant_restant']) > 0 &&
      row['statut'] != 'RETARD' &&
      row['statut'] != 'ECHEC';

  List<Map<String, dynamic>> _facturesOuvertesLocataire(String? tenantId) {
    if (tenantId == null) return const [];
    final rows = _factures
        .where(
          (row) =>
              row['locataire_id']?.toString() == tenantId &&
              row['archive'] != true &&
              _nombre(row['montant_restant']) > 0,
        )
        .toList();
    rows.sort((a, b) {
      final dateOrder = '${a['date_limite']}'.compareTo('${b['date_limite']}');
      return dateOrder != 0
          ? dateOrder
          : '${a['created_at']}'.compareTo('${b['created_at']}');
    });
    return rows;
  }

  String _referenceFactureLiee(Map<String, dynamic> row) {
    final previousId = row['facture_precedente_id']?.toString();
    if (previousId == null) return '—';
    final previous = _chercher(
      _factures,
      (candidate) => candidate['id']?.toString() == previousId,
    );
    return previous?['reference']?.toString() ?? 'Facture précédente';
  }

  Widget _alerteFacturesOuvertes(List<Map<String, dynamic>> rows) {
    final total = rows.fold<int>(
      0,
      (sum, row) => sum + _nombre(row['montant_restant']),
    );
    final first = rows.first;
    final reference = first['reference']?.toString() ?? 'Facture';
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF1F2),
        border: Border.all(color: const Color(0xFFFECACA)),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.lock_outline, color: Color(0xFFDC2626), size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Contrat bloqué : ${rows.length} facture(s) reste(nt) ouverte(s). '
              'Réf. $reference · montant dû ${_montant(total)} FCFA. '
              'Réglez toutes les factures avant de créer ou renouveler le contrat.',
              style: const TextStyle(
                color: Color(0xFFB42318),
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _resumeMontantsFacture(Map<String, dynamic> row) =>
      row['nature'] == 'LOYER'
      ? 'attendu ${_montant(_nombre(row['montant']))} FCFA · reçu ${_montant(_nombre(row['montant_paye']))} FCFA · reste ${_montant(_nombre(row['montant_restant']))} FCFA'
      : 'échéance ${_jour(row['date_limite'])} · reste ${_montant(_nombre(row['montant_restant']))} FCFA';

  List<Map<String, dynamic>> _contratsEnCours(String? tenantId) {
    final today = DateTime.now();
    return _contrats.where((row) {
      final end = _date(row['date_fin']);
      return row['archive'] != true &&
          row['locataire_id']?.toString() == tenantId &&
          row['statut'] == 'ACTIF' &&
          end != null &&
          !DateTime(
            end.year,
            end.month,
            end.day,
          ).isBefore(DateTime(today.year, today.month, today.day));
    }).toList();
  }

  String _libelleStatutContrat(String? statut) => switch (statut) {
    'RESILIE' => 'Résilié',
    'RUPTURE' => 'Rupture anticipée',
    'RENOUVELE' => 'Renouvelé',
    'TERMINE' => 'Terminé',
    _ => statut ?? 'ACTIF',
  };

  Color _couleurStatutContrat(String? statut) => switch (statut) {
    'ACTIF' => const Color(0xFF16A34A),
    'RENOUVELE' => const Color(0xFF2563EB),
    'TERMINE' => const Color(0xFF64748B),
    'RESILIE' || 'RUPTURE' => const Color(0xFFDC2626),
    _ => const Color(0xFF64748B),
  };

  ({String statut, String libelle, Color couleur, int joursRetard})
  _situationLocataire(String? tenantId) {
    final jours = joursRetardLocataire(tenantId, _echeancesEnRetard);
    final statutContrat = _statutContratLocataire(tenantId);
    final aUneEcheanceEnRetard = _echeancesEnRetard.any(
      (e) => e['locataire_id']?.toString() == tenantId,
    );
    final statut = statutContrat == 'CONTRAT_ACTIF'
        ? (aUneEcheanceEnRetard ? 'RETARD' : 'EN_REGLE')
        : statutContrat;
    final libelle = switch (statut) {
      'RETARD' => '$jours j de retard',
      'CLOTURE' => 'Clôturé',
      'CONTRAT_EXPIRE' || 'SANS_CONTRAT' => 'Sans contrat',
      'CONTRAT_A_VENIR' => 'Contrat à venir',
      _ => 'En règle',
    };
    final couleur = switch (statut) {
      'RETARD' =>
        jours >= 7 ? const Color(0xFFDC2626) : const Color(0xFFD97706),
      'CLOTURE' ||
      'SANS_CONTRAT' ||
      'CONTRAT_A_VENIR' => const Color(0xFF64748B),
      'CONTRAT_EXPIRE' => const Color(0xFFDC2626),
      _ => const Color(0xFF16A34A),
    };
    return (
      statut: statut,
      libelle: libelle,
      couleur: couleur,
      joursRetard: jours,
    );
  }

  String _statutContratLocataire(String? tenantId) {
    if (tenantId == null || tenantId.isEmpty) return 'SANS_CONTRAT';
    final locataire = _chercher(
      _locataires,
      (row) => row['id']?.toString() == tenantId,
    );
    if (locataire?['statut_profil'] == 'CLOTURE' ||
        locataire?['date_sortie'] != null) {
      return 'CLOTURE';
    }
    final now = heureCameroun(DateTime.now());
    final today = DateTime(now.year, now.month, now.day);
    var contratExpire = false;
    var contratAVenir = false;
    for (final contrat in _contrats) {
      if (contrat['locataire_id']?.toString() != tenantId ||
          contrat['archive'] == true) {
        continue;
      }
      final debut = _date(contrat['date_debut']);
      final fin = _date(contrat['date_fin']);
      if (debut == null || fin == null) continue;
      final debutJour = DateTime(debut.year, debut.month, debut.day);
      final finJour = DateTime(fin.year, fin.month, fin.day);
      if (contrat['statut'] == 'ACTIF' &&
          !debutJour.isAfter(today) &&
          !finJour.isBefore(today)) {
        return 'CONTRAT_ACTIF';
      }
      if (finJour.isBefore(today)) contratExpire = true;
      if (contrat['statut'] == 'ACTIF' && debutJour.isAfter(today)) {
        contratAVenir = true;
      }
    }
    if (contratExpire) return 'CONTRAT_EXPIRE';
    if (contratAVenir) return 'CONTRAT_A_VENIR';
    return 'SANS_CONTRAT';
  }

  Widget _panneauClotureLocataire(
    Map<String, dynamic> locataire, {
    StateSetter? refreshProfil,
    BuildContext? dialogContext,
  }) {
    void rafraichir(VoidCallback action) {
      if (refreshProfil != null && dialogContext?.mounted == true) {
        refreshProfil(action);
      } else if (mounted) {
        setState(action);
      }
    }

    final tenantId = locataire['id']?.toString();
    if (tenantId == null ||
        (!_proprietaire && !_gestionnaire && !_administrateur)) {
      return const SizedBox.shrink();
    }
    final estCloture =
        locataire['statut_profil'] == 'CLOTURE' ||
        locataire['date_sortie'] != null;
    if (estCloture) {
      return Container(
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: const Color(0xFFF1F5F9),
          border: Border.all(color: const Color(0xFFCBD5E1)),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            const Icon(Icons.task_alt, color: Color(0xFF475569)),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Profil clôturé · sortie le ${_jour(locataire['date_sortie'])}',
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
      );
    }
    if (!_proprietaire && !_administrateur) return const SizedBox.shrink();
    final aContratActif = _contrats.any(
      (row) =>
          row['locataire_id']?.toString() == tenantId &&
          row['archive'] != true &&
          row['statut'] == 'ACTIF' &&
          row['date_cloture'] == null,
    );
    if (!aContratActif) return const SizedBox.shrink();

    final factureOuverte = _facturesOuvertesLocataire(
      tenantId,
    ).fold<int>(0, (total, row) => total + _nombre(row['montant_restant']));
    final contratEnCours = _contrats
        .where(
          (row) =>
              row['locataire_id']?.toString() == tenantId &&
              row['statut'] == 'ACTIF' &&
              row['archive'] != true,
        )
        .firstOrNull;
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: const Color(0xFFE1E5EC)),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Material(
            type: MaterialType.transparency,
            child: CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: _afficherClotureLocataire,
              onChanged: _enregistrement
                  ? null
                  : (value) => rafraichir(() {
                      _afficherClotureLocataire = value ?? false;
                      _erreurClotureLocataire = null;
                    }),
              title: const Text(
                'Résiliation ou rupture anticipée',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
              subtitle: const Text(
                'Conserver le contrat dans l’historique et clôturer le profil.',
              ),
            ),
          ),
          if (_afficherClotureLocataire) ...[
            DropdownButtonFormField<String>(
              initialValue: _typeClotureLocataire,
              decoration: const InputDecoration(labelText: 'Motif de clôture'),
              items: const [
                DropdownMenuItem(value: 'RESILIE', child: Text('Résilié')),
                DropdownMenuItem(
                  value: 'RUPTURE',
                  child: Text('Rupture anticipée'),
                ),
              ],
              onChanged: _enregistrement
                  ? null
                  : (value) => rafraichir(
                      () => _typeClotureLocataire = value ?? 'RESILIE',
                    ),
            ),
            const SizedBox(height: 8),
            Text(
              'Caution du contrat : ${_montant(contratEnCours?['montant_caution'])} FCFA · factures ouvertes ${_montant(factureOuverte)} FCFA',
              style: const TextStyle(fontSize: 11, color: Color(0xFF697386)),
            ),
            Text(
              'Après la clôture, créez le reçu de remboursement dans l’onglet « Reçus ». Sa validation enregistrera le mouvement de trésorerie.',
              style: const TextStyle(color: Color(0xFF697386), fontSize: 11),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.icon(
                onPressed: _enregistrement
                    ? null
                    : () => _confirmerClotureLocataire(
                        locataire,
                        refreshProfil: refreshProfil,
                        dialogContext: dialogContext,
                      ),
                icon: _enregistrement
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.check_circle_outline),
                label: const Text('Clôturer le profil'),
              ),
            ),
            if (_erreurClotureLocataire != null) ...[
              const SizedBox(height: 4),
              Text(
                _erreurClotureLocataire!,
                style: const TextStyle(color: Color(0xFFB42318), fontSize: 12),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Future<void> _confirmerClotureLocataire(
    Map<String, dynamic> locataire, {
    StateSetter? refreshProfil,
    BuildContext? dialogContext,
  }) async {
    if (!_proprietaire && !_administrateur) return;
    void rafraichir(VoidCallback action) {
      if (refreshProfil != null && dialogContext?.mounted == true) {
        refreshProfil(action);
      } else if (mounted) {
        setState(action);
      }
    }

    rafraichir(() {
      _enregistrement = true;
      _erreurClotureLocataire = null;
    });
    try {
      final demande = await Supa.cloturerLocataireImmobilier(
        locataireId: locataire['id'].toString(),
        typeCloture: _typeClotureLocataire,
        montantRemboursement: 0,
      );
      if (!mounted) return;
      if (demande != null) {
        rafraichir(() {
          _enregistrement = false;
          _afficherClotureLocataire = false;
        });
        _messageResultatAction('Clôture enregistrée.');
        return;
      }
      rafraichir(() => _enregistrement = false);
      if (dialogContext?.mounted == true) {
        Navigator.of(dialogContext!).pop();
      }
      await _charger(afficherChargement: false);
      _message('Profil clôturé; contrat et historique conservés.');
    } catch (error) {
      if (!mounted) return;
      rafraichir(() {
        _enregistrement = false;
        _erreurClotureLocataire = 'Clôture impossible : ${texteErreur(error)}';
      });
    }
  }

  String _nomLocataireFacture(Map<String, dynamic> row) {
    final tenant = _chercher(
      _locataires,
      (e) => e['id']?.toString() == row['locataire_id']?.toString(),
    );
    return '${tenant?['prenom'] ?? ''} ${tenant?['nom'] ?? ''}'.trim();
  }

  Future<void> _imprimerFacture(Map<String, dynamic> row) async {
    final unit = _chercher(
      _logements,
      (e) => e['id']?.toString() == row['logement_id']?.toString(),
    );
    await _imprimerDocumentImmobilier(
      titre: 'FACTURE DESTINÉE AU LOCATAIRE',
      fichier: 'facture-immobiliere-${row['id']}.pdf',
      champs: [
        ('Locataire', _nomLocataireFacture(row)),
        ('Immeuble', _nomImmeublePourUnit(unit ?? const {})),
        ('Logement', unit?['reference']?.toString() ?? '—'),
        ('Référence', row['reference']?.toString() ?? '—'),
        if (row['facture_precedente_id'] != null)
          ('Facture précédente', _referenceFactureLiee(row)),
        ('Nature', _natureFacture(row)),
        ('Paiement par', libellePayeurFacture(row['payeur'])),
        ('Libellé', row['libelle']?.toString() ?? ''),
        ('Montant', '${_montant(row['montant'])} FCFA'),
        ('Montant payé', '${_montant(row['montant_paye'])} FCFA'),
        ('Reste à payer', '${_montant(row['montant_restant'])} FCFA'),
        ('Date limite', _jour(row['date_limite'])),
        if (row['date_paiement'] != null)
          ('Date de paiement', _jour(row['date_paiement'])),
        ('Statut', row['statut']?.toString() ?? 'À venir'),
      ],
    );
  }

  String _emplacementDepense(Map<String, dynamic> row) {
    final observation = row['observations']?.toString() ?? '';
    for (final nom in _emplacementsDepense.values) {
      if (observation == 'Emplacement : $nom') return nom;
    }
    return 'Tous les logements';
  }

  Future<void> _imprimerDepense(Map<String, dynamic> row) async {
    final unit = _chercher(
      _logements,
      (e) => e['id']?.toString() == row['logement_id']?.toString(),
    );
    final building = _chercher(
      _immeubles,
      (e) => e['id']?.toString() == row['immeuble_id']?.toString(),
    );
    await _imprimerDocumentImmobilier(
      titre: 'DÉPENSE IMMOBILIÈRE',
      fichier: 'depense-immobiliere-${row['id']}.pdf',
      champs: [
        ('Catégorie', row['categorie']?.toString() ?? 'Autre'),
        ('Description', row['description']?.toString() ?? ''),
        ('Immeuble', building?['nom']?.toString() ?? 'Tous les immeubles'),
        (
          'Emplacement',
          unit?['reference']?.toString() ?? _emplacementDepense(row),
        ),
        ('Montant', '${_montant(row['montant'])} FCFA'),
        ('Date', _jour(row['date_depense'])),
        ('Mode de paiement', row['mode_paiement']?.toString() ?? ''),
        ('Référence', row['reference_transaction']?.toString() ?? '—'),
        (
          'Statut',
          row['statut_validation'] == 'EN_ATTENTE_PROPRIETAIRE'
              ? 'En attente du propriétaire'
              : row['statut_validation'] == 'REFUSEE'
              ? 'Refusée'
              : 'Validée et comptabilisée',
        ),
        if ((row['motif_refus']?.toString() ?? '').trim().isNotEmpty)
          ('Motif du refus', row['motif_refus'].toString()),
      ],
    );
  }

  Future<void> _imprimerHistoriqueProfilLocataire(
    Map<String, dynamic> locataire, {
    required List<Map<String, dynamic>> contracts,
    required List<Map<String, dynamic>> payments,
    required List<Map<String, dynamic>> dues,
    required List<Map<String, dynamic>> bills,
    required List<Map<String, dynamic>> documents,
    String onglet = 'Historique',
  }) async {
    if (onglet == 'Échéances' && !_peutVoirEcheancesLocataires) return;
    final events =
        <({DateTime? date, String type, String details, String amount})>[];

    void addEvent({
      required Object? date,
      required String type,
      required String details,
      String amount = '',
    }) {
      events.add((
        date: _date(date),
        type: type,
        details: details,
        amount: amount,
      ));
    }

    for (final contract
        in onglet == 'Historique' ? contracts : <Map<String, dynamic>>[]) {
      addEvent(
        date: contract['date_debut'] ?? contract['created_at'],
        type: 'Contrat',
        details:
            '${_jour(contract['date_debut'])} au ${_jour(contract['date_fin'])} · statut ${contract['statut'] ?? '—'}',
        amount: !_financeVisible
            ? ''
            : 'Attendu ${_montant(contract['montant_total_attendu'])} FCFA\n'
                  'Versé ${_montant(contract['montant_verse'])} FCFA · reste ${_montant(contract['montant_restant'])} FCFA',
      );
      if (contract['renouvellement_effectue_le'] != null) {
        final retard = _nombre(contract['jours_retard_renouvellement']);
        addEvent(
          date: contract['renouvellement_effectue_le'],
          type: 'Renouvellement',
          details:
              'Fin du contrat précédent : ${_jour(contract['renouvellement_fin_precedente'])}'
              '${retard > 0 ? ' · Renouvelé en retard : $retard jour(s)' : ' · Sans retard'}',
        );
      }
      if (contract['date_cloture'] != null) {
        addEvent(
          date: contract['date_cloture'],
          type: 'Clôture',
          details: _libelleStatutContrat(contract['statut']?.toString()),
        );
      }
    }
    for (final payment
        in !_gestionnaire && (onglet == 'Historique' || onglet == 'Paiements')
            ? payments
            : <Map<String, dynamic>>[]) {
      final reference = payment['reference_transaction']?.toString().trim();
      final remboursementCaution = payment['nature'] == 'REMBOURSEMENT_CAUTION';
      addEvent(
        date: payment['date_paiement'] ?? payment['created_at'],
        type: 'Paiement',
        details:
            '${remboursementCaution ? 'Remboursement de caution' : payment['nature'] ?? 'Paiement'} · ${payment['mode_paiement'] ?? 'Mode non renseigné'}'
            '${reference?.isNotEmpty == true ? ' · Réf. $reference' : ''}'
            '${_joursRetardPaiement(payment) > 0 ? ' · Payé avec ${_joursRetardPaiement(payment)} j de retard' : ''}',
        amount:
            '${payment['sens'] == 'SORTIE' ? '−' : '+'}${_montant(payment['montant'])} FCFA',
      );
    }
    for (final due
        in _peutVoirEcheancesLocataires && onglet == 'Échéances'
            ? dues
            : <Map<String, dynamic>>[]) {
      addEvent(
        date: due['date_limite'] ?? due['created_at'],
        type: 'Échéance',
        details:
            '${due['libelle'] ?? 'Loyer'} · statut ${due['statut'] ?? '—'}',
        amount: !_financeVisible
            ? ''
            : 'Payé ${_montant(due['montant_paye'])} / ${_montant(due['montant_attendu'])} FCFA · reste ${_montant(due['montant_restant'])} FCFA',
      );
    }
    for (final notification
        in (onglet == 'Historique'
                ? _notificationsProfilLocataire
                : <Map<String, dynamic>>[])
            .where(
              (row) =>
                  row['locataire_id']?.toString() ==
                  locataire['id']?.toString(),
            )) {
      addEvent(
        date: notification['date_cible'] ?? notification['created_at'],
        type: 'Rappel',
        details:
            '${notification['titre'] ?? 'Rappel locataire'} · ${notification['message'] ?? ''}',
      );
    }
    events.sort(
      (a, b) => (b.date ?? DateTime(1900)).compareTo(a.date ?? DateTime(1900)),
    );

    try {
      final font = pw.Font.ttf(
        await DefaultAssetBundle.of(
          context,
        ).load('assets/fonts/Roboto-Regular.ttf'),
      );
      final pdf = pw.Document(
        theme: pw.ThemeData.withFont(base: font, bold: font),
      );
      final tenantName =
          '${locataire['prenom'] ?? ''} ${locataire['nom'] ?? ''}'.trim();
      final unit = _chercher(
        _logements,
        (row) => row['id']?.toString() == locataire['logement_id']?.toString(),
      );
      final building = _chercher(
        _immeubles,
        (row) => row['id']?.toString() == unit?['immeuble_id']?.toString(),
      );
      pdf.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(32),
          header: (page) => page.pageNumber == 1
              ? pw.Padding(
                  padding: const pw.EdgeInsets.only(bottom: 14),
                  child: pw.Text(
                    'DIVINA LLC · ${onglet.toUpperCase()} DU LOCATAIRE',
                    style: pw.TextStyle(
                      fontSize: 15,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColors.red900,
                    ),
                  ),
                )
              : pw.SizedBox(),
          footer: (page) => pw.Align(
            alignment: pw.Alignment.centerRight,
            child: pw.Text(
              'Page ${page.pageNumber} · Émis le ${_jour(DateTime.now())}',
              style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700),
            ),
          ),
          build: (_) => [
            pw.Text(
              tenantName.isEmpty ? 'Locataire' : tenantName,
              style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold),
            ),
            pw.SizedBox(height: 5),
            pw.Text(
              'Immeuble : ${building?['nom'] ?? '—'} · Logement : ${unit?['nom'] ?? unit?['reference'] ?? '—'}',
              style: const pw.TextStyle(fontSize: 10),
            ),
            pw.Text(
              'Entrée : ${_jour(locataire['date_entree'])} · Sortie : ${_jour(locataire['date_sortie'])}',
              style: const pw.TextStyle(fontSize: 10),
            ),
            pw.SizedBox(height: 14),
            if (events.isEmpty)
              pw.Text('Aucun élément historique enregistré.')
            else
              pw.TableHelper.fromTextArray(
                headers: const ['Date', 'Type', 'Détail', 'Montant / état'],
                data: events
                    .map(
                      (event) => [
                        _jour(event.date),
                        event.type,
                        event.details,
                        event.amount,
                      ],
                    )
                    .toList(),
                columnWidths: const {
                  0: pw.FixedColumnWidth(58),
                  1: pw.FixedColumnWidth(52),
                  2: pw.FlexColumnWidth(2),
                  3: pw.FlexColumnWidth(1.5),
                },
                headerStyle: pw.TextStyle(
                  fontSize: 8,
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColors.white,
                ),
                headerDecoration: const pw.BoxDecoration(
                  color: PdfColors.red900,
                ),
                cellStyle: const pw.TextStyle(fontSize: 8),
                cellAlignment: pw.Alignment.centerLeft,
                cellPadding: const pw.EdgeInsets.all(5),
                oddRowDecoration: const pw.BoxDecoration(
                  color: PdfColors.grey100,
                ),
              ),
          ],
        ),
      );
      final safeName = tenantName.toLowerCase().replaceAll(
        RegExp(r'[^a-z0-9]+'),
        '-',
      );
      await Printing.layoutPdf(
        onLayout: (_) async => pdf.save(),
        name:
            'historique-locataire-${safeName.isEmpty ? 'profil' : safeName}.pdf',
      );
    } catch (error) {
      if (mounted) {
        _message('Impression impossible : ${texteErreur(error)}');
      }
    }
  }

  Future<void> _imprimerDocumentImmobilier({
    required String titre,
    required String fichier,
    required List<(String, String)> champs,
  }) async {
    try {
      final font = pw.Font.ttf(
        await DefaultAssetBundle.of(
          context,
        ).load('assets/fonts/Roboto-Regular.ttf'),
      );
      final pdf = pw.Document(
        theme: pw.ThemeData.withFont(base: font, bold: font),
      );
      pdf.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          build: (_) => pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text(
                'DIVINA LLC',
                style: pw.TextStyle(
                  fontSize: 20,
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColors.red900,
                ),
              ),
              pw.SizedBox(height: 10),
              pw.Text(
                titre,
                style: pw.TextStyle(
                  fontSize: 15,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
              pw.SizedBox(height: 6),
              pw.Text('Émis le ${_jour(DateTime.now())}'),
              pw.SizedBox(height: 18),
              pw.TableHelper.fromTextArray(
                headers: const ['Information', 'Détail'],
                data: champs.map((champ) => [champ.$1, champ.$2]).toList(),
                headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold),
                cellAlignment: pw.Alignment.centerLeft,
                cellPadding: const pw.EdgeInsets.all(8),
              ),
            ],
          ),
        ),
      );
      await Printing.layoutPdf(onLayout: (_) async => pdf.save());
    } catch (error) {
      if (mounted) _message('Impression impossible : ${texteErreur(error)}');
    }
  }

  Future<void> _deciderDepense(Map<String, dynamic> row, bool accepter) async {
    if (!_proprietaire ||
        row['statut_validation'] != 'EN_ATTENTE_PROPRIETAIRE') {
      return;
    }
    final motif = TextEditingController();
    final confirme = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(accepter ? 'Valider la dépense' : 'Refuser la dépense'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              accepter
                  ? 'La validation créera le mouvement de sortie dans la trésorerie et l’historique.'
                  : 'Le gestionnaire verra le refus dans la liste des dépenses.',
            ),
            if (!accepter) ...[
              const SizedBox(height: 12),
              TextField(
                controller: motif,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Motif du refus (facultatif)',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('ANNULER'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(accepter ? 'VALIDER' : 'REFUSER'),
          ),
        ],
      ),
    );
    if (confirme == true) {
      await _executerAction(
        () => Supa.deciderDepenseImmobiliere(
          depenseId: row['id'].toString(),
          accepter: accepter,
          motif: motif.text.trim(),
        ),
        accepter
            ? 'Dépense validée et ajoutée à la trésorerie.'
            : 'Dépense refusée.',
      );
    }
    motif.dispose();
  }

  Widget _sectionDepenses() {
    final rows = _depenses.toList()
      ..sort(
        (a, b) => '${b['date_depense']}'.compareTo('${a['date_depense']}'),
      );
    final selectionExplicite = rows
        .where((row) => row['id']?.toString() == _depenseSelectionneeId)
        .firstOrNull;
    final depenseSelectionnee = selectionExplicite ?? rows.firstOrNull;
    final indexSelectionne = selectionExplicite == null
        ? -1
        : rows.indexOf(selectionExplicite);

    void selectionner(String? id) {
      setState(() => _depenseSelectionneeId = id);
      _defilerVersDepensesMobile(
        id == null ? _depensesListeMobileKey : _depenseApercuMobileKey,
      );
    }

    String libelleStatut(Map<String, dynamic> row) =>
        switch (row['statut_validation']) {
          'EN_ATTENTE_PROPRIETAIRE' => 'À valider',
          'REFUSEE' => 'Refusée',
          _ => 'Validée',
        };

    Color couleurStatut(Map<String, dynamic> row) =>
        switch (row['statut_validation']) {
          'EN_ATTENTE_PROPRIETAIRE' => const Color(0xFFD97706),
          'REFUSEE' => const Color(0xFFDC2626),
          _ => const Color(0xFF16A34A),
        };

    Widget listeDepenses(double hauteur, {bool compact = false}) => SizedBox(
      key: _depensesListeMobileKey,
      height: hauteur,
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: rows.isEmpty
            ? Center(child: _messageVide('Aucune dépense enregistrée.'))
            : Column(
                children: [
                  Container(
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
                    decoration: const BoxDecoration(
                      color: Color(0xFFFFF6F4),
                      border: Border(
                        bottom: BorderSide(color: Color(0xFFF1D9D5)),
                      ),
                    ),
                    child: Row(
                      children: [
                        const CircleAvatar(
                          radius: 17,
                          backgroundColor: Color(0xFFFBE4E2),
                          child: Icon(
                            Icons.receipt_long_outlined,
                            color: Color(0xFFB42318),
                            size: 18,
                          ),
                        ),
                        const SizedBox(width: 9),
                        Expanded(
                          child: Text(
                            'Dépenses enregistrées',
                            style: const TextStyle(
                              color: Color(0xFF202637),
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        _badge('${rows.length}', const Color(0xFF9F2034)),
                      ],
                    ),
                  ),
                  Expanded(
                    child: ListView.separated(
                      padding: const EdgeInsets.all(9),
                      itemCount: rows.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 6),
                      itemBuilder: (context, index) {
                        final row = rows[index];
                        final id = row['id']?.toString();
                        final selected =
                            id ==
                            (compact
                                    ? selectionExplicite
                                    : depenseSelectionnee)?['id']
                                ?.toString();
                        return Card(
                          margin: EdgeInsets.zero,
                          color: selected
                              ? const Color(0xFFFFE9E6)
                              : Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(11),
                            side: BorderSide(
                              color: selected
                                  ? const Color(0xFFEAB4AD)
                                  : const Color(0xFFE7E9EF),
                            ),
                          ),
                          child: ListTile(
                            key: ValueKey('depense-liste-$id'),
                            dense: true,
                            selected: selected,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 3,
                            ),
                            leading: CircleAvatar(
                              radius: 18,
                              backgroundColor: const Color(0xFFFBE4E2),
                              child: const Icon(
                                Icons.build_outlined,
                                color: Color(0xFFB42318),
                                size: 18,
                              ),
                            ),
                            title: Text(
                              row['description']?.toString() ?? 'Dépense',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Color(0xFF202637),
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            subtitle: Padding(
                              padding: const EdgeInsets.only(top: 5),
                              child: Text(
                                '${row['categorie'] ?? 'Autre'} · ${_jour(row['date_depense'])}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Color(0xFF697386),
                                  fontSize: 11,
                                ),
                              ),
                            ),
                            trailing: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.end,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  '−${_montant(row['montant'])} FCFA',
                                  style: const TextStyle(
                                    color: Color(0xFFB42318),
                                    fontSize: 11,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                _badge(libelleStatut(row), couleurStatut(row)),
                              ],
                            ),
                            onTap: () => selectionner(id),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
      ),
    );

    Widget detailDepense(
      double hauteur, {
      bool afficherNavigation = false,
      Key? key,
    }) => SizedBox(
      key: key,
      height: hauteur,
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: depenseSelectionnee == null
            ? Center(
                child: Container(
                  margin: const EdgeInsets.all(20),
                  padding: const EdgeInsets.all(22),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8F9FB),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0xFFE1E5EC)),
                  ),
                  child: const Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircleAvatar(
                        radius: 26,
                        backgroundColor: Color(0xFFFBE4E2),
                        child: Icon(
                          Icons.receipt_long_outlined,
                          color: Color(0xFFB42318),
                        ),
                      ),
                      SizedBox(height: 10),
                      Text(
                        'Sélectionnez une dépense',
                        style: TextStyle(
                          color: Color(0xFF202637),
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      SizedBox(height: 4),
                      Text(
                        'Ses informations apparaîtront ici.',
                        style: TextStyle(color: Color(0xFF697386)),
                      ),
                    ],
                  ),
                ),
              )
            : SingleChildScrollView(
                key: ValueKey('depense-detail-${depenseSelectionnee['id']}'),
                padding: const EdgeInsets.all(16),
                child: Builder(
                  builder: (context) {
                    final row = depenseSelectionnee;
                    final statut = libelleStatut(row);
                    final categorie = row['categorie']?.toString() ?? 'Autre';
                    final immeuble = _chercher(
                      _immeubles,
                      (item) =>
                          item['id']?.toString() ==
                          row['immeuble_id']?.toString(),
                    );
                    final logement = _chercher(
                      _logements,
                      (item) =>
                          item['id']?.toString() ==
                          row['logement_id']?.toString(),
                    );
                    final emplacement =
                        logement?['reference']?.toString() ??
                        _emplacementDepense(row);
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (afficherNavigation) ...[
                          Row(
                            children: [
                              IconButton(
                                tooltip: 'Dépense précédente',
                                onPressed: indexSelectionne > 0
                                    ? () => selectionner(
                                        rows[indexSelectionne - 1]['id']
                                            ?.toString(),
                                      )
                                    : null,
                                icon: const Icon(Icons.chevron_left),
                              ),
                              Text(
                                '${indexSelectionne + 1} / ${rows.length}',
                                style: const TextStyle(
                                  color: Color(0xFF697386),
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              IconButton(
                                tooltip: 'Dépense suivante',
                                onPressed: indexSelectionne < rows.length - 1
                                    ? () => selectionner(
                                        rows[indexSelectionne + 1]['id']
                                            ?.toString(),
                                      )
                                    : null,
                                icon: const Icon(Icons.chevron_right),
                              ),
                              const Spacer(),
                              IconButton(
                                tooltip: 'Fermer l’aperçu de la dépense',
                                onPressed: () => selectionner(null),
                                icon: const Icon(Icons.close),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                        ],
                        Row(
                          children: [
                            const CircleAvatar(
                              radius: 22,
                              backgroundColor: Color(0xFFFBE4E2),
                              child: Icon(
                                Icons.build_outlined,
                                color: Color(0xFFB42318),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'DÉPENSE IMMOBILIÈRE',
                                    style: TextStyle(
                                      color: Color(0xFF697386),
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: .5,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    row['description']?.toString() ?? 'Dépense',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Color(0xFF202637),
                                      fontSize: 16,
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            _badge(statut, couleurStatut(row)),
                          ],
                        ),
                        const SizedBox(height: 14),
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              colors: [Color(0xFFFFF3F1), Color(0xFFFFE7E3)],
                            ),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: const Color(0xFFF1C8C2)),
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.trending_down,
                                color: Color(0xFFB42318),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      'Sortie de trésorerie',
                                      style: TextStyle(
                                        color: Color(0xFF8F2B24),
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    Text(
                                      '−${_montant(row['montant'])} FCFA',
                                      style: const TextStyle(
                                        color: Color(0xFF9F2034),
                                        fontSize: 22,
                                        fontWeight: FontWeight.w900,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final info in [
                              (Icons.category_outlined, 'Catégorie', categorie),
                              (
                                Icons.calendar_month_outlined,
                                'Date',
                                _jour(row['date_depense']),
                              ),
                              (
                                Icons.apartment_outlined,
                                'Immeuble',
                                immeuble?['nom']?.toString() ??
                                    'Tous les immeubles',
                              ),
                              (Icons.home_outlined, 'Emplacement', emplacement),
                            ])
                              Container(
                                constraints: const BoxConstraints(
                                  minWidth: 145,
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 9,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF8F9FB),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: const Color(0xFFE1E5EC),
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      info.$1,
                                      size: 16,
                                      color: const Color(0xFF7A6681),
                                    ),
                                    const SizedBox(width: 7),
                                    Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          info.$2,
                                          style: const TextStyle(
                                            color: Color(0xFF697386),
                                            fontSize: 10,
                                          ),
                                        ),
                                        Text(
                                          info.$3,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: Color(0xFF202637),
                                            fontSize: 11,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(13),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF9FAFC),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: const Color(0xFFE5E7EB)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Row(
                                children: [
                                  Icon(
                                    Icons.notes_outlined,
                                    size: 17,
                                    color: Color(0xFF7A6681),
                                  ),
                                  SizedBox(width: 7),
                                  Text(
                                    'Description',
                                    style: TextStyle(
                                      color: Color(0xFF202637),
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Text(
                                row['description']?.toString() ??
                                    'Aucune description.',
                                style: const TextStyle(
                                  color: Color(0xFF465166),
                                  height: 1.45,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            OutlinedButton.icon(
                              onPressed: () => _imprimerDepense(row),
                              icon: const Icon(Icons.print_outlined, size: 17),
                              label: const Text('Imprimer'),
                            ),
                            if (_proprietaire &&
                                row['statut_validation'] ==
                                    'EN_ATTENTE_PROPRIETAIRE') ...[
                              FilledButton.icon(
                                onPressed: () => _deciderDepense(row, true),
                                icon: const Icon(Icons.check, size: 17),
                                label: const Text('Valider'),
                              ),
                              OutlinedButton.icon(
                                onPressed: () => _deciderDepense(row, false),
                                icon: const Icon(Icons.close, size: 17),
                                label: const Text('Refuser'),
                              ),
                            ],
                          ],
                        ),
                      ],
                    );
                  },
                ),
              ),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _titreSection(
          'Dépenses immobilières',
          'Plomberie, électricité, peinture, carrelage, étanchéité et autres',
          action: _peutCreerDossierLocatif
              ? FilledButton.icon(
                  onPressed: _nouvelleDepense,
                  icon: const Icon(Icons.add),
                  label: const Text('NOUVELLE DÉPENSE'),
                )
              : null,
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxWidth < 760;
            if (compact) {
              return Column(
                children: [
                  if (selectionExplicite != null) ...[
                    detailDepense(
                      500,
                      afficherNavigation: true,
                      key: _depenseApercuMobileKey,
                    ),
                    const SizedBox(height: 10),
                  ],
                  listeDepenses(300, compact: true),
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 370, child: listeDepenses(600)),
                const SizedBox(width: 12),
                Expanded(child: detailDepense(600)),
              ],
            );
          },
        ),
      ],
    );
  }

  void _defilerVersDepensesMobile(GlobalKey cible) {
    if (MediaQuery.sizeOf(context).width >= 760) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final contexteCible = cible.currentContext;
      if (!mounted || contexteCible == null) return;
      unawaited(
        Scrollable.ensureVisible(
          contexteCible,
          alignment: 0,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
        ),
      );
    });
  }

  Widget _accesFinanceGestionnaire() => Container(
    padding: const EdgeInsets.all(22),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
    ),
    child: const Column(
      children: [
        Icon(Icons.lock_outline, size: 34, color: Color(0xFF6B7280)),
        SizedBox(height: 8),
        Text(
          'Cette section financière est réservée au propriétaire et à l’administrateur.',
          textAlign: TextAlign.center,
        ),
      ],
    ),
  );

  Widget _panneau({
    required String titre,
    required String sousTitre,
    required Widget contenu,
    Widget? action,
  }) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: const Color(0xFFE5E7EB)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    titre,
                    style: const TextStyle(fontWeight: FontWeight.w900),
                  ),
                  Text(
                    sousTitre,
                    style: const TextStyle(
                      color: Color(0xFF6B7280),
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            if (action != null) action,
          ],
        ),
        const SizedBox(height: 8),
        Material(type: MaterialType.transparency, child: contenu),
      ],
    ),
  );

  Widget _messageVide(String texte) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 22),
    child: Text(
      texte,
      textAlign: TextAlign.center,
      style: const TextStyle(color: Color(0xFF6B7280)),
    ),
  );

  Widget _badge(String texte, Color couleur) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
    decoration: BoxDecoration(
      color: couleur.withValues(alpha: .12),
      borderRadius: BorderRadius.circular(18),
    ),
    child: Text(
      texte,
      style: TextStyle(
        color: couleur,
        fontWeight: FontWeight.w700,
        fontSize: 11,
      ),
    ),
  );

  String _libelleType(Object? valeur) => switch (valeur?.toString()) {
    'APPARTEMENT' => 'Appartement',
    'STUDIO' => 'Studio',
    'MAISON' => 'Maison',
    'LOCAL_COMMERCIAL' => 'Local commercial',
    _ => 'Autre',
  };

  String _libelleStatutLogement(String valeur) => switch (valeur) {
    'OCCUPE' => 'Occupé',
    'MAINTENANCE' => 'Maintenance',
    _ => 'Disponible',
  };

  String _libelleMotifDesactivation(Object? valeur) =>
      switch (valeur?.toString()) {
        'RENOVATION' => 'Rénovation',
        'VENTE' => 'Vente',
        'OCCUPATION_PERSONNELLE' => 'Occupation personnelle',
        'INDISPONIBILITE_TEMPORAIRE' => 'Indisponibilité temporaire',
        null || '' => '—',
        _ => valeur.toString(),
      };

  String _libelleStatutEcheance(Map<String, dynamic> row) {
    if (row['statut'] == 'SUSPENDUE') return 'Suspendue';
    final restant = _nombre(row['montant_restant']);
    if (restant <= 0) return 'Payée';
    final retard = _nombre(row['jours_retard']);
    if (row['statut'] == 'ECHEC') return 'Échec · $retard j';
    if (row['statut'] == 'RETARD' || retard > 0) {
      return 'En retard · $retard j';
    }
    if (row['statut'] == 'A_ECHEANCE') {
      final dueDate = _date(row['date_limite']);
      if (dueDate != null) {
        final today = heureCameroun(DateTime.now());
        final days = DateTime(
          dueDate.year,
          dueDate.month,
          dueDate.day,
        ).difference(DateTime(today.year, today.month, today.day)).inDays;
        return days <= 0 ? 'Échéance aujourd’hui' : 'Échéance dans $days j';
      }
      return 'Échéance cette semaine';
    }
    if (_nombre(row['montant_paye']) > 0) return 'Partielle';
    return 'À venir';
  }

  Future<void> _ouvrirDetails(Map<String, dynamic> row, String titre) async {
    List<Map<String, dynamic>> historique = [];
    if (titre == 'Logement' && row['id'] != null && _peutGerer) {
      try {
        historique = await Supa.getHistoriqueDesactivationLogement(
          row['id'].toString(),
        );
      } catch (error) {
        if (mounted)
          _message('Historique indisponible : ${texteErreur(error)}');
      }
    }
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(titre),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (titre == 'Logement' && row['archive'] == true)
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF3F4F6),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFD1D5DB)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Logement désactivé',
                          style: TextStyle(fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'Les loyers, échéances et notifications sont suspendus jusqu’à sa réactivation.',
                        ),
                        Text(
                          'Date : ${_dateHeureCameroun(row['desactive_le'])} (heure du Cameroun)',
                        ),
                        Text(
                          'Motif : ${_libelleMotifDesactivation(row['motif_desactivation'])}',
                        ),
                        if (_peutGerer)
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton.icon(
                              onPressed: () => _changerStatutLogement(row),
                              icon: const Icon(Icons.play_arrow),
                              label: const Text('RÉACTIVER'),
                            ),
                          ),
                      ],
                    ),
                  ),
                for (final item in row.entries.where(
                  (e) => !e.key.endsWith('_path') && e.value != null,
                ))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Text(
                      '${item.key.replaceAll('_', ' ')} : ${item.value}',
                    ),
                  ),
                if (historique.isNotEmpty) ...[
                  const Divider(height: 22),
                  const Text(
                    'Historique des désactivations',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                  for (final period in historique)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        'Désactivé le ${_dateHeureCameroun(period['desactive_le'])} · ${_libelleMotifDesactivation(period['motif'])}\n'
                        '${period['reactive_le'] == null ? 'Toujours désactivé' : 'Réactivé le ${_dateHeureCameroun(period['reactive_le'])}'}',
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('FERMER'),
          ),
        ],
      ),
    );
  }

  DateTimeRange _bornesStats() => bornesStatistiquesImmobilier(
    periode: _periodeStats,
    instant: DateTime.now(),
    annee: _anneeStats,
    personnalisee: _periodePersonnalisee,
    decalage: _decalagePeriodeStats,
  );

  void _decalerPeriodeStats(int direction) {
    final periode = _bornesStats();
    if (direction < 0 && !peutReculerStatistiquesImmobilier(periode)) return;
    setState(() {
      if (const {
        'Cette année',
        'Année précédente',
        'Année sélectionnée',
      }.contains(_periodeStats)) {
        _anneeStats = periode.start.year + direction;
        _periodeStats = 'Année sélectionnée';
        _decalagePeriodeStats = 0;
      } else {
        _decalagePeriodeStats += direction;
      }
    });
  }

  int _perteVacanceLogement(
    Map<String, dynamic> logement,
    DateTimeRange periode,
  ) => perteVacanceImmobilier(
    loyerMensuel: _nombre(logement['loyer_mensuel']),
    contrats: _contrats.where(
      (contrat) =>
          contrat['logement_id']?.toString() == logement['id']?.toString(),
    ),
    periode: periode,
  );

  bool _dansPeriode(Object? value, DateTimeRange range) {
    final date = _date(value);
    if (date == null) return false;
    return dateDansPeriodeStatistiquesImmobilier(date, range);
  }

  bool _respecteFiltres(Map<String, dynamic> row) {
    final unitId = row['logement_id']?.toString();
    final tenantId = row['locataire_id']?.toString();
    final unit = unitId == null
        ? null
        : _chercher(_logements, (e) => e['id']?.toString() == unitId);
    final buildingId = unit?['immeuble_id']?.toString();
    return (_filtreImmeuble == null || buildingId == _filtreImmeuble) &&
        (_filtreLogement == null || unitId == _filtreLogement) &&
        (_filtreLocataire == null || tenantId == _filtreLocataire) &&
        (_filtreTypeLogement == null ||
            unit?['type_logement'] == _filtreTypeLogement) &&
        (_filtreNature == null || row['nature'] == _filtreNature);
  }

  List<Map<String, dynamic>> _statsEcheances(DateTimeRange range) => _echeances
      .where(
        (e) => _dansPeriode(e['date_limite'], range) && _respecteFiltres(e),
      )
      .toList();

  List<Map<String, dynamic>> _statsPaiements(DateTimeRange range) => _paiements
      .where(
        (p) => _dansPeriode(p['date_paiement'], range) && _respecteFiltres(p),
      )
      .toList();

  List<Map<String, dynamic>> _statsLoyersAttendus(DateTimeRange range) =>
      mensualitesLoyersStatistiques(
            contrats: _contrats,
            factures: _factures,
            logements: _logements,
          )
          .where(
            (mois) =>
                _dansPeriode(mois['periode_fin'], range) &&
                _respecteFiltres(mois),
          )
          .toList();

  int _loyersEncaissesStats(List<Map<String, dynamic>> paiements) => _somme(
    paiements
        .where((p) => p['nature'] == 'LOYER' && p['sens'] == 'ENTREE')
        .toList(),
    'montant',
  );

  List<Map<String, dynamic>> _statsFactures(DateTimeRange range) => _factures
      .where(
        (f) => _dansPeriode(f['date_limite'], range) && _respecteFiltres(f),
      )
      .toList();

  List<Map<String, dynamic>> _statsDepenses(DateTimeRange range) =>
      _depensesValidees
          .where(
            (d) =>
                _dansPeriode(d['date_depense'], range) && _respecteFiltres(d),
          )
          .toList();

  int _somme(List<Map<String, dynamic>> rows, String field) =>
      rows.fold(0, (total, row) => total + _nombre(row[field]));

  Future<void> _choisirPeriodeStats() async {
    final now = heureCameroun(DateTime.now());
    final periode = _bornesStats();
    final value = await showDateRangePicker(
      context: context,
      firstDate: DateTime(premiereAnneeStatistiquesImmobilier),
      lastDate: DateTime(
        periode.end.year > now.year + 5 ? periode.end.year : now.year + 5,
        12,
        31,
      ),
      currentDate: DateTime(now.year, now.month, now.day),
      initialDateRange: periode,
      helpText: 'Période des statistiques immobilières',
      saveText: 'APPLIQUER',
    );
    if (value != null && mounted) {
      setState(() {
        _periodePersonnalisee = value;
        _periodeStats = 'Personnalisée';
        _anneeStats = null;
        _decalagePeriodeStats = 0;
      });
    }
  }

  Widget _sectionStatistiques() {
    if (!_financeVisible) return _accesFinanceGestionnaire();
    final period = _bornesStats();
    final dues = _statsEcheances(period);
    final receipts = _statsPaiements(period);
    final bills = _statsFactures(period);
    final costs = _statsDepenses(period);
    final loyersAttendus = _statsLoyersAttendus(period);
    final expectedRent = _somme(loyersAttendus, 'montant_attendu');
    final rentPaidByDue = _somme(dues, 'montant_paye');
    final rentCollected = _loyersEncaissesStats(receipts);
    final rentOutstanding = _somme(dues, 'montant_restant');
    final rentLate = _somme(
      dues
          .where(
            (e) => _nombre(e['montant_restant']) > 0 && _echeanceEstEnRetard(e),
          )
          .toList(),
      'montant_restant',
    );
    final water = _somme(
      receipts
          .where((p) => p['nature'] == 'EAU' && p['sens'] == 'ENTREE')
          .toList(),
      'montant',
    );
    final electricity = _somme(
      receipts
          .where((p) => p['nature'] == 'ELECTRICITE' && p['sens'] == 'ENTREE')
          .toList(),
      'montant',
    );
    final charges = _somme(
      receipts
          .where(
            (p) =>
                const {'AUTRE_CHARGE'}.contains(p['nature']) &&
                p['sens'] == 'ENTREE',
          )
          .toList(),
      'montant',
    );
    final gross = _somme(
      receipts
          .where((p) => p['sens'] == 'ENTREE' && p['nature'] != 'CAUTION')
          .toList(),
      'montant',
    );
    final refunds = _somme(
      receipts.where((p) => p['nature'] == 'REMBOURSEMENT').toList(),
      'montant',
    );
    final expenses = _somme(costs, 'montant');
    final net = gross - refunds - expenses;
    final margin = gross == 0 ? 0.0 : net / gross * 100;
    final billsOwed = _somme(bills, 'montant_restant');
    final cautionReceived = _somme(
      receipts
          .where((p) => p['nature'] == 'CAUTION' && p['sens'] == 'ENTREE')
          .toList(),
      'montant',
    );
    final cautionReturned = _somme(
      receipts.where((p) => p['nature'] == 'REMBOURSEMENT').toList(),
      'montant',
    );
    final activeUnits = _logementsActifs
        .where(
          (u) =>
              _filtreImmeuble == null ||
              u['immeuble_id']?.toString() == _filtreImmeuble,
        )
        .where(
          (u) =>
              _filtreLogement == null || u['id']?.toString() == _filtreLogement,
        )
        .where(
          (u) =>
              _filtreTypeLogement == null ||
              u['type_logement'] == _filtreTypeLogement,
        )
        .toList();
    final occupied = activeUnits
        .where((u) => _statutLogementAffiche(u) == 'OCCUPE')
        .length;
    final available = activeUnits
        .where((u) => _statutLogementAffiche(u) == 'DISPONIBLE')
        .length;
    final maintenance = activeUnits
        .where((u) => u['statut'] == 'MAINTENANCE')
        .length;
    final tenants = _locatairesActifs
        .where(
          (t) =>
              _filtreLocataire == null ||
              t['id']?.toString() == _filtreLocataire,
        )
        .toList();
    final lateTenantIds = dues
        .where(
          (e) => _nombre(e['montant_restant']) > 0 && _echeanceEstEnRetard(e),
        )
        .map((e) => e['locataire_id']?.toString())
        .toSet();
    final safeTenants = tenants.where((tenant) {
      final id = tenant['id']?.toString();
      return _statutContratLocataire(id) == 'CONTRAT_ACTIF' &&
          !lateTenantIds.contains(id);
    }).length;
    final late1to6 = dues
        .where(
          (e) =>
              _nombre(e['montant_restant']) > 0 &&
              _echeanceEstEnRetard(e) &&
              _nombre(e['jours_retard']) >= 1 &&
              _nombre(e['jours_retard']) <= 6,
        )
        .map((e) => e['locataire_id']?.toString())
        .toSet()
        .length;
    final late7 = dues
        .where(
          (e) =>
              _nombre(e['montant_restant']) > 0 &&
              _echeanceEstEnRetard(e) &&
              _nombre(e['jours_retard']) >= 7,
        )
        .map((e) => e['locataire_id']?.toString())
        .toSet()
        .length;
    final today = DateTime.now();
    final expired = _contrats
        .where(
          (c) =>
              c['statut'] == 'ACTIF' &&
              (_date(
                    c['date_fin'],
                  )?.isBefore(DateTime(today.year, today.month, today.day)) ??
                  false),
        )
        .length;
    final renewal = _contrats.where((c) {
      final end = _date(c['date_fin']);
      return c['statut'] == 'ACTIF' &&
          end != null &&
          end.isAfter(today) &&
          end.difference(today).inDays <= 30;
    }).length;
    final vacancyLoss = activeUnits.fold<int>(
      0,
      (total, unit) => total + _perteVacanceLogement(unit, period),
    );
    final unpaidRent = loyersNonPayesImmobilier(dues, _contrats);
    final estimatedRentLoss = vacancyLoss + unpaidRent;
    final expectedByDue = _somme(dues, 'montant_attendu');
    final recovery = expectedByDue == 0
        ? 0.0
        : rentPaidByDue / expectedByDue * 100;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _titreSection(
          'Statistiques immobilières',
          'Analyse des revenus, dépenses et performances locatives',
        ),
        const SizedBox(height: 12),
        _filtresStatistiques(),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            NavigationPeriodeStatistiques(
              periode: period,
              onPrecedente: peutReculerStatistiquesImmobilier(period)
                  ? () => _decalerPeriodeStats(-1)
                  : null,
              onSuivante: () => _decalerPeriodeStats(1),
            ),
            OutlinedButton.icon(
              onPressed: _exporterPdfStats,
              icon: const Icon(Icons.picture_as_pdf_outlined),
              label: const Text('PDF'),
            ),
            OutlinedButton.icon(
              onPressed: _exporterExcelStats,
              icon: const Icon(Icons.table_view_outlined),
              label: const Text('EXCEL'),
            ),
            OutlinedButton.icon(
              onPressed: _imprimerStats,
              icon: const Icon(Icons.print_outlined),
              label: const Text('IMPRIMER'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _grilleCartes([
          _carteStat(
            titre: 'Loyers attendus',
            valeur: '${_montant(expectedRent)} FCFA',
            icone: Icons.request_quote_outlined,
            couleur: const Color(0xFF2563EB),
            onTap: () => setState(() => _section = 'Locataires'),
          ),
          _carteStat(
            titre: 'Loyers encaissés',
            valeur: '${_montant(rentCollected)} FCFA',
            icone: Icons.check_circle_outline,
            couleur: const Color(0xFF16A34A),
            onTap: () => setState(() => _section = 'Locataires'),
          ),
          _carteStat(
            titre: 'Loyers restant à payer',
            valeur: '${_montant(rentOutstanding)} FCFA',
            icone: Icons.hourglass_bottom,
            couleur: const Color(0xFFD97706),
            onTap: () => setState(() => _section = 'Locataires'),
          ),
          _carteStat(
            titre: 'Loyers en retard',
            valeur: '${_montant(rentLate)} FCFA',
            icone: Icons.warning_amber,
            couleur: const Color(0xFFDC2626),
            onTap: () => setState(() => _section = 'Locataires'),
          ),
          _carteStat(
            titre: 'Factures d’eau encaissées',
            valeur: '${_montant(water)} FCFA',
            icone: Icons.water_drop_outlined,
            couleur: const Color(0xFF2563EB),
          ),
          _carteStat(
            titre: 'Électricité encaissée',
            valeur: '${_montant(electricity)} FCFA',
            icone: Icons.bolt_outlined,
            couleur: const Color(0xFFD97706),
          ),
          _carteStat(
            titre: 'Autres charges encaissées',
            valeur: '${_montant(charges)} FCFA',
            icone: Icons.receipt_long_outlined,
            couleur: const Color(0xFF9333EA),
          ),
          _carteStat(
            titre: 'Factures et charges impayées',
            valeur: '${_montant(billsOwed)} FCFA',
            icone: Icons.receipt_long,
            couleur: const Color(0xFFDC2626),
          ),
          _carteStat(
            titre: 'Revenus immobiliers bruts',
            valeur: '${_montant(gross)} FCFA',
            icone: Icons.savings_outlined,
            couleur: const Color(0xFF16A34A),
          ),
          _carteStat(
            titre: 'Dépenses immobilières',
            valeur: '${_montant(expenses)} FCFA',
            icone: Icons.money_off,
            couleur: const Color(0xFFDC2626),
          ),
          _carteStat(
            titre: 'Bénéfice immobilier net',
            valeur: '${_montant(net)} FCFA',
            icone: Icons.trending_up,
            couleur: net >= 0
                ? const Color(0xFF16A34A)
                : const Color(0xFFDC2626),
          ),
          _carteStat(
            titre: 'Marge bénéficiaire',
            valeur: '${margin.toStringAsFixed(1)} %',
            icone: Icons.percent,
            couleur: const Color(0xFF9333EA),
          ),
          _carteStat(
            titre: 'Cautions reçues',
            valeur: '${_montant(cautionReceived)} FCFA',
            icone: Icons.lock_outline,
            couleur: const Color(0xFF2563EB),
          ),
          _carteStat(
            titre: 'Cautions remboursées',
            valeur: '${_montant(cautionReturned)} FCFA',
            icone: Icons.undo,
            couleur: const Color(0xFFD97706),
          ),
          _carteStat(
            titre: 'Solde des cautions',
            valeur: '${_montant(cautionReceived - cautionReturned)} FCFA',
            icone: Icons.account_balance,
            couleur: const Color(0xFF2563EB),
          ),
          _carteStat(
            titre: 'Pertes locatives estimées',
            valeur: '${_montant(estimatedRentLoss)} FCFA',
            icone: Icons.home_work_outlined,
            couleur: const Color(0xFFDC2626),
            detail:
                'Vacance : ${_montant(vacancyLoss)} FCFA · loyers non encore payés : ${_montant(unpaidRent)} FCFA',
          ),
        ]),
        const SizedBox(height: 18),
        _grilleCartes([
          _carteStat(
            titre: 'Immeubles',
            valeur: '${_immeubles.length}',
            icone: Icons.apartment,
          ),
          _carteStat(
            titre: 'Logements',
            valeur: '${activeUnits.length}',
            icone: Icons.home_work_outlined,
          ),
          _carteStat(
            titre: 'Logements occupés',
            valeur: '$occupied',
            icone: Icons.key,
            couleur: const Color(0xFF16A34A),
          ),
          _carteStat(
            titre: 'Disponibles',
            valeur: '$available',
            icone: Icons.meeting_room_outlined,
            couleur: const Color(0xFF2563EB),
          ),
          _carteStat(
            titre: 'En maintenance',
            valeur: '$maintenance',
            icone: Icons.handyman_outlined,
            couleur: const Color(0xFFD97706),
          ),
          _carteStat(
            titre: 'Locataires actifs',
            valeur: '${tenants.length}',
            icone: Icons.people_alt_outlined,
          ),
          _carteStat(
            titre: 'En règle',
            valeur: '$safeTenants',
            icone: Icons.check_circle_outline,
            couleur: const Color(0xFF16A34A),
          ),
          _carteStat(
            titre: 'Retard 1 à 6 jours',
            valeur: '$late1to6',
            icone: Icons.schedule,
            couleur: const Color(0xFFD97706),
          ),
          _carteStat(
            titre: 'Retard 7 jours ou plus',
            valeur: '$late7',
            icone: Icons.error_outline,
            couleur: const Color(0xFFDC2626),
          ),
          _carteStat(
            titre: 'Contrats expirés',
            valeur: '$expired',
            icone: Icons.event_busy,
            couleur: const Color(0xFFDC2626),
          ),
          _carteStat(
            titre: 'À renouveler (30 j)',
            valeur: '$renewal',
            icone: Icons.event_repeat,
            couleur: const Color(0xFFD97706),
          ),
          _carteStat(
            titre: 'Taux d’occupation',
            valeur:
                '${_pourcentage(occupied, activeUnits.length).toStringAsFixed(1)} %',
            icone: Icons.pie_chart_outline,
            couleur: const Color(0xFF2563EB),
          ),
          _carteStat(
            titre: 'Taux de recouvrement',
            valeur: '${recovery.toStringAsFixed(1)} %',
            icone: Icons.task_alt,
            couleur: const Color(0xFF16A34A),
          ),
        ]),
        const SizedBox(height: 18),
        _panneau(
          titre: 'Évolution financière',
          sousTitre: 'Revenus encaissés, dépenses et bénéfice par mois',
          contenu: _graphiqueFinancier(period),
        ),
        const SizedBox(height: 12),
        _panneau(
          titre: 'Répartition des revenus',
          sousTitre: 'Encaissements hors cautions remboursables',
          contenu: _graphiqueCategories(
            receipts
                .where((p) => p['sens'] == 'ENTREE' && p['nature'] != 'CAUTION')
                .toList(),
            const {
              'LOYER': 'Loyers',
              'EAU': 'Eau',
              'ELECTRICITE': 'Électricité',
              'AUTRE_CHARGE': 'Autres charges',
            },
            const Color(0xFF16A34A),
          ),
        ),
        const SizedBox(height: 12),
        _panneau(
          titre: 'Répartition des dépenses',
          sousTitre: 'Montants payés par catégorie',
          contenu: _graphiqueCategories(
            costs,
            const {},
            const Color(0xFFDC2626),
          ),
        ),
        const SizedBox(height: 12),
        _comparaisonPeriode(period),
        const SizedBox(height: 12),
        _tableauImmeubles(period, loyersAttendus),
        const SizedBox(height: 12),
        _tableauLogements(period, loyersAttendus),
        const SizedBox(height: 12),
        _classements(period),
        const SizedBox(height: 12),
        _tableauImpayes(dues),
      ],
    );
  }

  Widget _filtresStatistiques() => ExpansionTile(
    initiallyExpanded: MediaQuery.sizeOf(context).width >= 800,
    tilePadding: EdgeInsets.zero,
    childrenPadding: const EdgeInsets.fromLTRB(0, 14, 0, 12),
    title: const Text(
      'Filtres des statistiques',
      style: TextStyle(fontWeight: FontWeight.w800),
    ),
    leading: const Icon(Icons.tune, color: rougeC),
    children: [
      Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          _menuFiltre<String>(
            label: 'Période',
            value: _periodeStats,
            width: 220,
            items: [
              'Aujourd’hui',
              'Cette semaine',
              'Ce mois',
              'Mois précédent',
              'Ce trimestre',
              'Cette année',
              if (heureCameroun(DateTime.now()).year >
                  premiereAnneeStatistiquesImmobilier)
                'Année précédente',
              'Année sélectionnée',
              'Personnalisée',
            ],
            onChanged: (value) {
              if (value == 'Personnalisée') {
                unawaited(_choisirPeriodeStats());
              } else if (value != null) {
                setState(() {
                  _periodeStats = value;
                  _periodePersonnalisee = null;
                  _anneeStats = value == 'Année sélectionnée'
                      ? heureCameroun(DateTime.now()).year
                      : null;
                  _decalagePeriodeStats = 0;
                });
              }
            },
          ),
          _menuFiltre<int?>(
            label: 'Année',
            value: _periodeStats == 'Année sélectionnée' ? _anneeStats : null,
            width: 170,
            items: <int?>[
              null,
              ...anneesDisponiblesDansFiltres(
                derniereAnnee:
                    _bornesStats().end.year > heureCameroun(DateTime.now()).year
                    ? _bornesStats().end.year
                    : heureCameroun(DateTime.now()).year,
              ),
            ],
            onChanged: (value) {
              if (value == null) return;
              setState(() {
                _anneeStats = value;
                _periodeStats = 'Année sélectionnée';
                _periodePersonnalisee = null;
                _decalagePeriodeStats = 0;
              });
            },
          ),
          _menuFiltre<String?>(
            label: 'Immeuble',
            value: _filtreImmeuble,
            width: 220,
            items: [null, ..._immeubles.map((e) => e['id']?.toString())],
            labels: {
              for (final e in _immeubles)
                e['id']?.toString() ?? '': e['nom']?.toString() ?? 'Immeuble',
            },
            onChanged: (value) => setState(() => _filtreImmeuble = value),
          ),
          _menuFiltre<String?>(
            label: 'Logement',
            value: _filtreLogement,
            width: 220,
            items: [null, ..._logements.map((e) => e['id']?.toString())],
            labels: {
              for (final e in _logements)
                e['id']?.toString() ?? '':
                    e['reference']?.toString() ?? 'Logement',
            },
            onChanged: (value) => setState(() => _filtreLogement = value),
          ),
          _menuFiltre<String?>(
            label: 'Type logement',
            value: _filtreTypeLogement,
            width: 200,
            items: const [
              null,
              'APPARTEMENT',
              'STUDIO',
              'MAISON',
              'LOCAL_COMMERCIAL',
              'AUTRE',
            ],
            labels: const {
              'APPARTEMENT': 'Appartement',
              'STUDIO': 'Studio',
              'MAISON': 'Maison',
              'LOCAL_COMMERCIAL': 'Local commercial',
              'AUTRE': 'Autre',
            },
            onChanged: (value) => setState(() => _filtreTypeLogement = value),
          ),
          _menuFiltre<String?>(
            label: 'Locataire',
            value: _filtreLocataire,
            width: 220,
            items: [null, ..._locatairesActifs.map((e) => e['id']?.toString())],
            labels: {
              for (final e in _locatairesActifs)
                e['id']?.toString() ?? '':
                    '${e['prenom'] ?? ''} ${e['nom'] ?? ''}'.trim(),
            },
            onChanged: (value) => setState(() => _filtreLocataire = value),
          ),
          _menuFiltre<String?>(
            label: 'Nature du paiement',
            value: _filtreNature,
            width: 220,
            items: const [
              null,
              'LOYER',
              'EAU',
              'ELECTRICITE',
              'CAUTION',
              'AUTRE_CHARGE',
            ],
            labels: const {
              'LOYER': 'Loyer',
              'EAU': 'Eau',
              'ELECTRICITE': 'Électricité',
              'CAUTION': 'Caution',
              'AUTRE_CHARGE': 'Autres charges',
            },
            onChanged: (value) => setState(() => _filtreNature = value),
          ),
          OutlinedButton.icon(
            onPressed: () => setState(() {
              _periodeStats = 'Ce mois';
              _periodePersonnalisee = null;
              _anneeStats = null;
              _decalagePeriodeStats = 0;
              _filtreImmeuble = null;
              _filtreLogement = null;
              _filtreLocataire = null;
              _filtreNature = null;
              _filtreTypeLogement = null;
            }),
            icon: const Icon(Icons.restart_alt),
            label: const Text('RÉINITIALISER'),
          ),
        ],
      ),
    ],
  );

  Widget _menuFiltre<T>({
    required String label,
    required T value,
    required double width,
    required List<T> items,
    required ValueChanged<T?> onChanged,
    Map<String, String> labels = const {},
  }) {
    final nomComplet = label == 'Locataire';
    String title(T? item) {
      if (item == null)
        return label == 'Immeuble'
            ? 'Tous les immeubles'
            : label == 'Logement'
            ? 'Tous les logements'
            : label == 'Locataire'
            ? 'Tous les locataires'
            : label == 'Nature du paiement'
            ? 'Toutes les natures'
            : label == 'Année'
            ? 'Choisir une année'
            : 'Tous';
      final key = item.toString();
      return labels[key] ?? key;
    }

    return SizedBox(
      width: width.clamp(
        0,
        (MediaQuery.sizeOf(context).width - 48).clamp(0, double.infinity),
      ),
      child: DropdownButtonFormField<T>(
        initialValue: value,
        isExpanded: true,
        isDense: !nomComplet,
        itemHeight: nomComplet ? null : kMinInteractiveDimension,
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
          isDense: true,
        ),
        items: [
          for (final item in items)
            DropdownMenuItem<T>(
              value: item,
              child: Text(
                title(item),
                softWrap: nomComplet,
                overflow: nomComplet
                    ? TextOverflow.visible
                    : TextOverflow.ellipsis,
              ),
            ),
        ],
        onChanged: onChanged,
      ),
    );
  }

  Widget _graphiqueFinancier(DateTimeRange period) {
    final payments = _statsPaiements(
      period,
    ).where((p) => p['sens'] == 'ENTREE' && p['nature'] != 'CAUTION').toList();
    final expenses = _statsDepenses(period);
    final months = <DateTime>[];
    var cursor = DateTime(period.start.year, period.start.month);
    final end = DateTime(period.end.year, period.end.month);
    while (!cursor.isAfter(end) && months.length < 12) {
      months.add(cursor);
      cursor = DateTime(cursor.year, cursor.month + 1);
    }
    final data = [
      for (final month in months)
        (
          label: '${month.month.toString().padLeft(2, '0')}/${month.year}',
          income: payments
              .where((p) {
                final d = _date(p['date_paiement']);
                return d != null &&
                    d.year == month.year &&
                    d.month == month.month;
              })
              .fold(0, (s, p) => s + _nombre(p['montant'])),
          expense: expenses
              .where((p) {
                final d = _date(p['date_depense']);
                return d != null &&
                    d.year == month.year &&
                    d.month == month.month;
              })
              .fold(0, (s, p) => s + _nombre(p['montant'])),
        ),
    ];
    if (data.isEmpty) return _messageVide('Aucune donnée pour cette période.');
    final maxValue = data.fold<int>(
      1,
      (max, row) =>
          [max, row.income, row.expense].reduce((a, b) => a > b ? a : b),
    );
    return Column(
      children: [
        for (final row in data)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  row.label,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                  ),
                ),
                _barreComparaison(
                  'Revenus ${_montant(row.income)} FCFA',
                  row.income,
                  maxValue,
                  const Color(0xFF16A34A),
                ),
                _barreComparaison(
                  'Dépenses ${_montant(row.expense)} FCFA',
                  row.expense,
                  maxValue,
                  const Color(0xFFDC2626),
                ),
                _barreComparaison(
                  'Bénéfice ${_montant(row.income - row.expense)} FCFA',
                  (row.income - row.expense).abs(),
                  maxValue,
                  row.income >= row.expense
                      ? const Color(0xFF2563EB)
                      : const Color(0xFFDC2626),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _graphiqueCategories(
    List<Map<String, dynamic>> rows,
    Map<String, String> labels,
    Color color,
  ) {
    final totals = <String, int>{};
    for (final row in rows) {
      final category =
          row['nature']?.toString() ?? row['categorie']?.toString() ?? 'AUTRE';
      totals[labels[category] ?? category.replaceAll('_', ' ')] =
          (totals[labels[category] ?? category.replaceAll('_', ' ')] ?? 0) +
          _nombre(row['montant']);
    }
    if (totals.isEmpty)
      return _messageVide('Aucune donnée pour cette période.');
    final max = totals.values.fold<int>(1, (a, b) => a > b ? a : b);
    return Column(
      children: [
        for (final item
            in totals.entries.toList()
              ..sort((a, b) => b.value.compareTo(a.value)))
          _barreComparaison(
            '${item.key} · ${_montant(item.value)} FCFA',
            item.value,
            max,
            color,
          ),
      ],
    );
  }

  Widget _comparaisonPeriode(DateTimeRange period) {
    final jours = period.end.difference(period.start).inDays + 1;
    final previous = DateTimeRange(
      start: period.start.subtract(Duration(days: jours)),
      end: period.start.subtract(const Duration(days: 1)),
    );
    int revenus(DateTimeRange range) => _statsPaiements(range)
        .where((p) => p['sens'] == 'ENTREE' && p['nature'] != 'CAUTION')
        .fold(0, (s, p) => s + _nombre(p['montant']));
    int couts(DateTimeRange range) => _somme(_statsDepenses(range), 'montant');
    final currentRevenue = revenus(period);
    final previousRevenue = revenus(previous);
    final currentExpense = couts(period);
    final previousExpense = couts(previous);
    final currentProfit = currentRevenue - currentExpense;
    final previousProfit = previousRevenue - previousExpense;
    String variation(int current, int old) {
      if (old == 0) return current == 0 ? '0 %' : 'Nouveau';
      final value = ((current - old) / old * 100);
      return '${value >= 0 ? '+' : ''}${value.toStringAsFixed(1)} %';
    }

    return _panneau(
      titre: 'Comparaison avec la période précédente',
      sousTitre: '${_jour(previous.start)} – ${_jour(previous.end)}',
      contenu: Wrap(
        spacing: 14,
        runSpacing: 10,
        children: [
          _texteResume(
            'Revenus',
            '${_montant(currentRevenue)} FCFA · ${variation(currentRevenue, previousRevenue)}',
          ),
          _texteResume(
            'Dépenses',
            '${_montant(currentExpense)} FCFA · ${variation(currentExpense, previousExpense)}',
          ),
          _texteResume(
            'Bénéfice',
            '${_montant(currentProfit)} FCFA · ${variation(currentProfit, previousProfit)}',
          ),
        ],
      ),
    );
  }

  Widget _tableauImmeubles(
    DateTimeRange period,
    List<Map<String, dynamic>> loyersAttendus,
  ) {
    final payments = _statsPaiements(period);
    final costs = _statsDepenses(period);
    final lines = <Map<String, Object?>>[];
    for (final building in _immeubles.where((e) {
      if (_filtreImmeuble != null && e['id']?.toString() != _filtreImmeuble) {
        return false;
      }
      if (_filtreLogement != null) {
        final selectedUnit = _chercher(
          _logements,
          (unit) => unit['id']?.toString() == _filtreLogement,
        );
        return selectedUnit?['immeuble_id']?.toString() == e['id']?.toString();
      }
      if (_filtreLocataire != null) {
        final selectedTenant = _chercher(
          _locatairesActifs,
          (tenant) => tenant['id']?.toString() == _filtreLocataire,
        );
        return selectedTenant?['logement_id'] != null &&
            _chercher(
                  _logements,
                  (unit) =>
                      unit['id']?.toString() ==
                      selectedTenant?['logement_id']?.toString(),
                )?['immeuble_id']?.toString() ==
                e['id']?.toString();
      }
      return true;
    })) {
      final units = _logementsActifs
          .where(
            (u) => u['immeuble_id']?.toString() == building['id']?.toString(),
          )
          .where(
            (u) =>
                _filtreLogement == null ||
                u['id']?.toString() == _filtreLogement,
          )
          .where(
            (u) =>
                _filtreLocataire == null ||
                _locatairesActifs.any(
                  (tenant) =>
                      tenant['id']?.toString() == _filtreLocataire &&
                      tenant['logement_id']?.toString() == u['id']?.toString(),
                ),
          )
          .toList();
      final unitIds = units.map((u) => u['id']?.toString()).toSet();
      final dueRows = _statsEcheances(
        period,
      ).where((e) => unitIds.contains(e['logement_id']?.toString())).toList();
      final paid = payments
          .where(
            (p) =>
                unitIds.contains(p['logement_id']?.toString()) &&
                p['nature'] != 'CAUTION' &&
                p['sens'] == 'ENTREE',
          )
          .fold<int>(0, (s, p) => s + _nombre(p['montant']));
      final expense = costs
          .where(
            (d) =>
                unitIds.contains(d['logement_id']?.toString()) ||
                d['immeuble_id']?.toString() == building['id']?.toString(),
          )
          .fold<int>(0, (s, d) => s + _nombre(d['montant']));
      final expected = _somme(
        loyersAttendus
            .where((m) => unitIds.contains(m['logement_id']?.toString()))
            .toList(),
        'montant_attendu',
      );
      final remaining = _somme(dueRows, 'montant_restant');
      final lateRent = _somme(
        dueRows
            .where(
              (e) =>
                  _nombre(e['montant_restant']) > 0 && _echeanceEstEnRetard(e),
            )
            .toList(),
        'montant_restant',
      );
      final vacancy = units.fold<int>(
        0,
        (total, unit) => total + _perteVacanceLogement(unit, period),
      );
      final losses = vacancy + loyersNonPayesImmobilier(dueRows, _contrats);
      final occupied = units
          .where((u) => _statutLogementAffiche(u) == 'OCCUPE')
          .length;
      final net = paid - expense;
      lines.add({
        'name': building['nom']?.toString() ?? 'Immeuble',
        'units': units.length,
        'occupied': occupied,
        'occupancy': _pourcentage(occupied, units.length),
        'expected': expected,
        'paid': paid,
        'unpaid': remaining,
        'lateRent': lateRent,
        'vacancy': vacancy,
        'losses': losses,
        'charges': _somme(
          payments
              .where(
                (p) =>
                    unitIds.contains(p['logement_id']?.toString()) &&
                    const {
                      'EAU',
                      'ELECTRICITE',
                      'AUTRE_CHARGE',
                    }.contains(p['nature']) &&
                    p['sens'] == 'ENTREE',
              )
              .toList(),
          'montant',
        ),
        'revenue': paid,
        'expense': expense,
        'net': net,
        'margin': paid == 0 ? 0.0 : net / paid * 100,
        'recovery': _somme(dueRows, 'montant_attendu') == 0
            ? 0.0
            : _somme(dueRows, 'montant_paye') /
                  _somme(dueRows, 'montant_attendu') *
                  100,
      });
    }
    final total = <String, Object?>{
      'name': 'TOTAL GLOBAL',
      'units': lines.fold<int>(0, (s, e) => s + (e['units'] as int)),
      'occupied': lines.fold<int>(0, (s, e) => s + (e['occupied'] as int)),
      'expected': lines.fold<int>(0, (s, e) => s + (e['expected'] as int)),
      'paid': lines.fold<int>(0, (s, e) => s + (e['paid'] as int)),
      'unpaid': lines.fold<int>(0, (s, e) => s + (e['unpaid'] as int)),
      'lateRent': lines.fold<int>(0, (s, e) => s + (e['lateRent'] as int)),
      'vacancy': lines.fold<int>(0, (s, e) => s + (e['vacancy'] as int)),
      'losses': lines.fold<int>(0, (s, e) => s + (e['losses'] as int)),
      'charges': lines.fold<int>(0, (s, e) => s + (e['charges'] as int)),
      'revenue': lines.fold<int>(0, (s, e) => s + (e['revenue'] as int)),
      'expense': lines.fold<int>(0, (s, e) => s + (e['expense'] as int)),
      'net': lines.fold<int>(0, (s, e) => s + (e['net'] as int)),
      'occupancy': 0.0,
      'margin': 0.0,
      'recovery': 0.0,
    };
    final ordered = [...lines, total];
    return _panneau(
      titre: 'Récapitulatif par immeuble',
      sousTitre: 'Totaux de la période sélectionnée',
      contenu: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          columns: const [
            DataColumn(label: Text('Immeuble')),
            DataColumn(label: Text('Logements')),
            DataColumn(label: Text('Occupés')),
            DataColumn(label: Text('Occupation')),
            DataColumn(label: Text('Attendus')),
            DataColumn(label: Text('Encaissés')),
            DataColumn(label: Text('Impayés')),
            DataColumn(label: Text('Retards')),
            DataColumn(label: Text('Vacance')),
            DataColumn(label: Text('Pertes')),
            DataColumn(label: Text('Charges')),
            DataColumn(label: Text('Dépenses')),
            DataColumn(label: Text('Bénéfice')),
            DataColumn(label: Text('Recouvrement')),
          ],
          rows: [
            for (final row in ordered)
              DataRow(
                cells: [
                  DataCell(
                    Text(
                      row['name'].toString(),
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                  DataCell(Text('${row['units']}')),
                  DataCell(Text('${row['occupied']}')),
                  DataCell(
                    Text('${(row['occupancy'] as num).toStringAsFixed(1)} %'),
                  ),
                  DataCell(Text(_montant(row['expected']))),
                  DataCell(Text(_montant(row['paid']))),
                  DataCell(Text(_montant(row['unpaid']))),
                  DataCell(Text(_montant(row['lateRent']))),
                  DataCell(Text(_montant(row['vacancy']))),
                  DataCell(Text(_montant(row['losses']))),
                  DataCell(Text(_montant(row['charges']))),
                  DataCell(Text(_montant(row['expense']))),
                  DataCell(Text(_montant(row['net']))),
                  DataCell(
                    Text('${(row['recovery'] as num).toStringAsFixed(1)} %'),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _tableauLogements(
    DateTimeRange period,
    List<Map<String, dynamic>> loyersAttendus,
  ) {
    final payments = _statsPaiements(period);
    final costs = _statsDepenses(period);
    final dueRows = _statsEcheances(period);
    final units = _logementsActifs
        .where(
          (unit) =>
              _filtreImmeuble == null ||
              unit['immeuble_id']?.toString() == _filtreImmeuble,
        )
        .where(
          (unit) =>
              _filtreLogement == null ||
              unit['id']?.toString() == _filtreLogement,
        )
        .where(
          (unit) =>
              _filtreLocataire == null ||
              _locatairesActifs.any(
                (tenant) =>
                    tenant['id']?.toString() == _filtreLocataire &&
                    tenant['logement_id']?.toString() == unit['id']?.toString(),
              ),
        )
        .where(
          (unit) =>
              _filtreTypeLogement == null ||
              unit['type_logement'] == _filtreTypeLogement,
        )
        .toList();
    final lines = <Map<String, Object?>>[];
    for (final unit in units) {
      final id = unit['id']?.toString();
      if (id == null) continue;
      final unitDueRows = dueRows
          .where((row) => row['logement_id']?.toString() == id)
          .toList();
      final unitPayments = payments.where(
        (row) =>
            row['logement_id']?.toString() == id &&
            row['sens'] == 'ENTREE' &&
            row['nature'] != 'CAUTION',
      );
      final paid = unitPayments.fold<int>(
        0,
        (total, row) => total + _nombre(row['montant']),
      );
      final expense = costs
          .where((row) => row['logement_id']?.toString() == id)
          .fold<int>(0, (total, row) => total + _nombre(row['montant']));
      final expected = _somme(
        loyersAttendus
            .where((m) => m['logement_id']?.toString() == id)
            .toList(),
        'montant_attendu',
      );
      final unpaid = _somme(unitDueRows, 'montant_restant');
      final lateRent = _somme(
        unitDueRows
            .where(
              (row) =>
                  _nombre(row['montant_restant']) > 0 &&
                  _echeanceEstEnRetard(row),
            )
            .toList(),
        'montant_restant',
      );
      final vacancy = _perteVacanceLogement(unit, period);
      final building = _chercher(
        _immeubles,
        (row) => row['id']?.toString() == unit['immeuble_id']?.toString(),
      );
      lines.add({
        'unit':
            unit['nom']?.toString() ??
            unit['reference']?.toString() ??
            'Logement',
        'building': building?['nom']?.toString() ?? 'Immeuble',
        'status': _libelleStatutLogement(_statutLogementAffiche(unit)),
        'occupied': _statutLogementAffiche(unit) == 'OCCUPE' ? 1 : 0,
        'expected': expected,
        'paid': paid,
        'unpaid': unpaid,
        'lateRent': lateRent,
        'vacancy': vacancy,
        'losses': vacancy + loyersNonPayesImmobilier(unitDueRows, _contrats),
        'expense': expense,
        'net': paid - expense,
      });
    }
    if (lines.isEmpty) {
      return _panneau(
        titre: 'Récapitulatif par logement',
        sousTitre: 'Totaux de la période sélectionnée',
        contenu: _messageVide('Aucun logement pour ces filtres.'),
      );
    }
    final total = <String, Object?>{
      'unit': 'TOTAL GLOBAL',
      'building': '',
      'status': '',
      'occupied': lines.fold<int>(
        0,
        (sum, row) => sum + (row['occupied'] as int),
      ),
      'expected': lines.fold<int>(
        0,
        (sum, row) => sum + (row['expected'] as int),
      ),
      'paid': lines.fold<int>(0, (sum, row) => sum + (row['paid'] as int)),
      'unpaid': lines.fold<int>(0, (sum, row) => sum + (row['unpaid'] as int)),
      'lateRent': lines.fold<int>(
        0,
        (sum, row) => sum + (row['lateRent'] as int),
      ),
      'vacancy': lines.fold<int>(
        0,
        (sum, row) => sum + (row['vacancy'] as int),
      ),
      'losses': lines.fold<int>(0, (sum, row) => sum + (row['losses'] as int)),
      'expense': lines.fold<int>(
        0,
        (sum, row) => sum + (row['expense'] as int),
      ),
      'net': lines.fold<int>(0, (sum, row) => sum + (row['net'] as int)),
    };
    return _panneau(
      titre: 'Récapitulatif par logement',
      sousTitre: 'Totaux de la période sélectionnée, logement par logement',
      contenu: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          columns: const [
            DataColumn(label: Text('Logement')),
            DataColumn(label: Text('Immeuble')),
            DataColumn(label: Text('État')),
            DataColumn(label: Text('Attendus')),
            DataColumn(label: Text('Encaissés')),
            DataColumn(label: Text('Impayés')),
            DataColumn(label: Text('Retards')),
            DataColumn(label: Text('Vacance')),
            DataColumn(label: Text('Pertes')),
            DataColumn(label: Text('Dépenses')),
            DataColumn(label: Text('Bénéfice')),
          ],
          rows: [
            for (final row in [...lines, total])
              DataRow(
                cells: [
                  DataCell(
                    Text(
                      row['unit'].toString(),
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                  DataCell(Text(row['building'].toString())),
                  DataCell(Text(row['status'].toString())),
                  DataCell(Text(_montant(row['expected']))),
                  DataCell(Text(_montant(row['paid']))),
                  DataCell(Text(_montant(row['unpaid']))),
                  DataCell(Text(_montant(row['lateRent']))),
                  DataCell(Text(_montant(row['vacancy']))),
                  DataCell(Text(_montant(row['losses']))),
                  DataCell(Text(_montant(row['expense']))),
                  DataCell(Text(_montant(row['net']))),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _classements(DateTimeRange period) {
    final payments = _statsPaiements(
      period,
    ).where((p) => p['sens'] == 'ENTREE' && p['nature'] != 'CAUTION').toList();
    final byBuilding = <String, int>{};
    final byUnit = <String, int>{};
    final byTenantUnpaid = <String, int>{};
    final byTenantDelay = <String, int>{};
    final expenseCategories = <String, int>{};
    for (final payment in payments) {
      final unit = _chercher(
        _logements,
        (e) => e['id']?.toString() == payment['logement_id']?.toString(),
      );
      final building = _chercher(
        _immeubles,
        (e) => e['id']?.toString() == unit?['immeuble_id']?.toString(),
      );
      final key = building?['nom']?.toString() ?? 'Immeuble';
      byBuilding[key] = (byBuilding[key] ?? 0) + _nombre(payment['montant']);
      final unitLabel =
          '${building?['nom'] ?? ''} · ${unit?['reference'] ?? ''}';
      byUnit[unitLabel] =
          (byUnit[unitLabel] ?? 0) + _nombre(payment['montant']);
    }
    for (final due in _statsEcheances(period)) {
      final id = due['locataire_id']?.toString() ?? '';
      byTenantUnpaid[id] =
          (byTenantUnpaid[id] ?? 0) + _nombre(due['montant_restant']);
      byTenantDelay[id] = [
        byTenantDelay[id] ?? 0,
        _nombre(due['jours_retard']),
      ].reduce((a, b) => a > b ? a : b);
    }
    for (final expense in _statsDepenses(period)) {
      final category = expense['categorie']?.toString() ?? 'AUTRE';
      expenseCategories[category] =
          (expenseCategories[category] ?? 0) + _nombre(expense['montant']);
    }
    List<MapEntry<String, int>> top(Map<String, int> values) =>
        values.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    Widget rank(
      String title,
      List<MapEntry<String, int>> values, {
      MapEntry<String, int> Function(MapEntry<String, int>)? transform,
    }) => _panneau(
      titre: title,
      sousTitre: '5 premières lignes',
      contenu: values.isEmpty
          ? _messageVide('Aucune donnée.')
          : Column(
              children: [
                for (final item in values.take(5))
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text(
                      transform?.call(item).key ?? item.key,
                      softWrap: true,
                    ),
                    trailing: Text(
                      '${_montant(item.value)} FCFA',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    onTap: () => _ouvrirDetails({
                      'élément': item.key,
                      'montant': item.value,
                    }, title),
                  ),
              ],
            ),
    );
    final tenantsByUnpaid = top(
      byTenantUnpaid,
    ).map((entry) => MapEntry(_nomTenant(entry.key), entry.value)).toList();
    final tenantsByDelay = top(
      byTenantDelay,
    ).map((entry) => MapEntry(_nomTenant(entry.key), entry.value)).toList();
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth >= 900
            ? (constraints.maxWidth - 12) / 2
            : constraints.maxWidth;
        return Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            SizedBox(
              width: width,
              child: rank('Top 5 immeubles par revenus', top(byBuilding)),
            ),
            SizedBox(
              width: width,
              child: rank('Top 5 logements par revenus', top(byUnit)),
            ),
            SizedBox(
              width: width,
              child: rank('Top 5 impayés par locataire', tenantsByUnpaid),
            ),
            SizedBox(
              width: width,
              child: rank(
                'Top 5 retards les plus longs',
                tenantsByDelay,
                transform: (entry) =>
                    MapEntry('${entry.key} · ${entry.value} j', entry.value),
              ),
            ),
            SizedBox(
              width: width,
              child: rank(
                'Top 5 catégories de dépenses',
                top(expenseCategories),
              ),
            ),
          ],
        );
      },
    );
  }

  String _nomTenant(String id) {
    final row = _chercher(_locataires, (e) => e['id']?.toString() == id);
    return '${row?['prenom'] ?? ''} ${row?['nom'] ?? ''}'.trim().isEmpty
        ? 'Locataire'
        : '${row?['prenom'] ?? ''} ${row?['nom'] ?? ''}'.trim();
  }

  Widget _tableauImpayes(List<Map<String, dynamic>> dues) {
    final rows = dues.where((e) => _nombre(e['montant_restant']) > 0).toList()
      ..sort(
        (a, b) =>
            _nombre(b['jours_retard']).compareTo(_nombre(a['jours_retard'])),
      );
    return _panneau(
      titre: 'Impayés par locataire',
      sousTitre: '${rows.length} échéance(s) à régler',
      contenu: rows.isEmpty
          ? _messageVide('Aucun impayé pour la période.')
          : Column(children: [for (final row in rows) _ligneEcheance(row)]),
    );
  }

  Future<Uint8List> _pdfStatistiques() async {
    final period = _bornesStats();
    final dues = _statsEcheances(period);
    final payments = _statsPaiements(period);
    final costs = _statsDepenses(period);
    final gross = payments
        .where((p) => p['sens'] == 'ENTREE' && p['nature'] != 'CAUTION')
        .fold<int>(0, (s, p) => s + _nombre(p['montant']));
    final expense = _somme(costs, 'montant');
    final font = pw.Font.ttf(
      await DefaultAssetBundle.of(
        context,
      ).load('assets/fonts/Roboto-Regular.ttf'),
    );
    final pdf = pw.Document(
      theme: pw.ThemeData.withFont(base: font, bold: font),
    );
    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        build: (_) => [
          pw.Text(
            'DIVINA LLC',
            style: pw.TextStyle(
              fontSize: 18,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.red900,
            ),
          ),
          pw.Text(
            'Statistiques immobilières · ${_titreProprietaire(_proprietaireId)}',
          ),
          pw.Text(
            'Période : ${_jour(period.start)} – ${_jour(period.end)} · Généré le ${_jour(DateTime.now())}',
          ),
          pw.SizedBox(height: 12),
          pw.TableHelper.fromTextArray(
            headers: const ['Indicateur', 'Montant / valeur'],
            data: [
              [
                'Loyers attendus',
                '${_montant(_somme(_statsLoyersAttendus(period), 'montant_attendu'))} FCFA',
              ],
              [
                'Loyers encaissés',
                '${_montant(_loyersEncaissesStats(payments))} FCFA',
              ],
              [
                'Loyers impayés',
                '${_montant(_somme(dues, 'montant_restant'))} FCFA',
              ],
              ['Revenus bruts', '${_montant(gross)} FCFA'],
              ['Dépenses immobilières', '${_montant(expense)} FCFA'],
              ['Bénéfice net', '${_montant(gross - expense)} FCFA'],
            ],
          ),
          pw.SizedBox(height: 14),
          pw.Text(
            'Synthèse graphique : revenus ${_montant(gross)} FCFA · dépenses ${_montant(expense)} FCFA',
          ),
          pw.SizedBox(height: 8),
          pw.Row(
            children: [
              pw.Expanded(
                flex: gross.clamp(1, 1000000000),
                child: pw.Container(height: 18, color: PdfColors.green600),
              ),
              pw.SizedBox(width: 4),
              pw.Expanded(
                flex: expense.clamp(1, 1000000000),
                child: pw.Container(height: 18, color: PdfColors.red600),
              ),
            ],
          ),
          pw.SizedBox(height: 12),
          pw.TableHelper.fromTextArray(
            headers: const [
              'Locataire',
              'Échéance',
              'Attendu',
              'Payé',
              'Restant',
              'Retard',
            ],
            data: dues
                .where((e) => _nombre(e['montant_restant']) > 0)
                .map(
                  (e) => [
                    _nomTenant(e['locataire_id']?.toString() ?? ''),
                    _jour(e['date_limite']),
                    '${_montant(e['montant_attendu'])} FCFA',
                    '${_montant(e['montant_paye'])} FCFA',
                    '${_montant(e['montant_restant'])} FCFA',
                    '${_nombre(e['jours_retard'])} j',
                  ],
                )
                .toList(),
          ),
        ],
      ),
    );
    return pdf.save();
  }

  Future<void> _exporterPdfStats() async {
    try {
      final bytes = await _pdfStatistiques();
      await Printing.sharePdf(
        bytes: bytes,
        filename: 'statistiques-immobilier.pdf',
      );
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Export PDF impossible : ${texteErreur(error)}'),
          ),
        );
    }
  }

  Future<void> _imprimerStats() async {
    try {
      final bytes = await _pdfStatistiques();
      await Printing.layoutPdf(onLayout: (_) async => bytes);
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Impression impossible : ${texteErreur(error)}'),
          ),
        );
    }
  }

  Future<void> _exporterExcelStats() async {
    try {
      final period = _bornesStats();
      final dues = _statsEcheances(period);
      final payments = _statsPaiements(period);
      final costs = _statsDepenses(period);
      final rows = <List<Object?>>[
        ['Période', '${_jour(period.start)} - ${_jour(period.end)}'],
        ['Propriétaire', _titreProprietaire(_proprietaireId)],
        [
          'Loyers attendus',
          _somme(_statsLoyersAttendus(period), 'montant_attendu'),
        ],
        ['Loyers encaissés', _loyersEncaissesStats(payments)],
        ['Loyers restant à payer', _somme(dues, 'montant_restant')],
        [
          'Revenus immobiliers',
          payments
              .where((p) => p['sens'] == 'ENTREE' && p['nature'] != 'CAUTION')
              .fold<int>(0, (s, p) => s + _nombre(p['montant'])),
        ],
        ['Dépenses immobilières', _somme(costs, 'montant')],
        [
          'Bénéfice net',
          payments
                  .where(
                    (p) => p['sens'] == 'ENTREE' && p['nature'] != 'CAUTION',
                  )
                  .fold<int>(0, (s, p) => s + _nombre(p['montant'])) -
              _somme(costs, 'montant'),
        ],
      ];
      final excel = creerClasseurExcel(
        headers: const ['Indicateur', 'Valeur'],
        rows: rows,
        nomFeuille: 'Statistiques immobilier',
      );
      const name = 'statistiques-immobilier.xlsx';
      await SharePlus.instance.share(
        ShareParams(
          title: 'Statistiques immobilières',
          files: [
            XFile.fromData(
              excel,
              name: name,
              mimeType:
                  'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
            ),
          ],
          fileNameOverrides: const [name],
        ),
      );
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Export Excel impossible : ${texteErreur(error)}'),
          ),
        );
    }
  }

  Widget _champ(
    TextEditingController controller,
    String label, {
    bool nombre = false,
    int lignes = 1,
    int? longueurMax,
    bool lectureSeule = false,
  }) => TextField(
    controller: controller,
    maxLines: lignes,
    maxLength: longueurMax,
    readOnly: lectureSeule,
    keyboardType: nombre ? TextInputType.number : TextInputType.text,
    decoration: InputDecoration(
      labelText: label,
      border: const OutlineInputBorder(),
      isDense: true,
    ),
  );

  Future<void> _nouvelImmeuble() async {
    if (!_administrateur || _proprietaireId == null) {
      _message('Seul l’administrateur peut créer un immeuble.');
      return;
    }
    List<Map<String, dynamic>> groupes;
    try {
      final disponibles = await Supa.getGroupes();
      final employe = _administrateur ? null : await Supa.getEmployeConnecte();
      groupes = disponibles
          .where(
            (groupe) =>
                groupe['actif'] == true &&
                (_administrateur ||
                    groupe['id']?.toString() == employe?.groupeId),
          )
          .toList();
    } catch (error) {
      if (mounted)
        _message('Impossible de charger les groupes : ${texteErreur(error)}');
      return;
    }
    if (!mounted) return;
    if (groupes.isEmpty) {
      _message('Aucun groupe actif disponible pour cet immeuble.');
      return;
    }
    final name = TextEditingController();
    final address = TextEditingController();
    final location = TextEditingController();
    String? groupeId = !_administrateur && groupes.length == 1
        ? groupes.first['id']?.toString()
        : null;
    String? erreur;
    bool saving = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refresh) => AlertDialog(
          title: const Text('Nouvel immeuble'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (erreur != null) ...[
                    Text(erreur!, style: const TextStyle(color: Colors.red)),
                    const SizedBox(height: 10),
                  ],
                  DropdownButtonFormField<String>(
                    initialValue: groupeId,
                    decoration: const InputDecoration(
                      labelText: 'Groupe *',
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      for (final groupe in groupes)
                        DropdownMenuItem(
                          value: groupe['id'].toString(),
                          child: Text(groupe['label'].toString()),
                        ),
                    ],
                    onChanged: (value) => refresh(() => groupeId = value),
                  ),
                  const SizedBox(height: 10),
                  _champ(name, 'Nom de l’immeuble'),
                  const SizedBox(height: 10),
                  _champ(address, 'Adresse'),
                  const SizedBox(height: 10),
                  _champ(location, 'Ville / localisation'),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('ANNULER'),
            ),
            FilledButton(
              onPressed: saving
                  ? null
                  : () async {
                      if (groupeId == null || name.text.trim().isEmpty) {
                        refresh(
                          () => erreur =
                              'Renseignez le nom et choisissez un groupe.',
                        );
                        return;
                      }
                      await _soumettreFormulaireDialogue(
                        dialogContext: dialogContext,
                        refresh: refresh,
                        setSaving: (value) => saving = value,
                        setError: (value) => erreur = value,
                        operation: 'Création impossible',
                        action: () async {
                          await Supa.creerImmeubleImmobilier({
                            'proprietaire_id':
                                _proprietaires
                                    .where((p) => p['groupe_id'] == groupeId)
                                    .firstOrNull?['proprietaire_id'] ??
                                _proprietaireId,
                            'groupe_id': groupeId,
                            'nom': name.text.trim(),
                            'adresse': address.text.trim(),
                            'localisation': location.text.trim(),
                          });
                        },
                      );
                    },
              child: saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('ENREGISTRER'),
            ),
          ],
        ),
      ),
    );
    if (ok == true && mounted) {
      await _charger(afficherChargement: false);
      _messageResultatAction('Immeuble enregistré.');
    }
    name.dispose();
    address.dispose();
    location.dispose();
  }

  Future<void> _modifierImmeuble(Map<String, dynamic> immeuble) async {
    if (!_administrateur) return;
    final name = TextEditingController(text: immeuble['nom']?.toString() ?? '');
    final address = TextEditingController(
      text: immeuble['adresse']?.toString() ?? '',
    );
    final location = TextEditingController(
      text: immeuble['localisation']?.toString() ?? '',
    );
    String? formError;
    bool saving = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refresh) => AlertDialog(
          title: const Text('Modifier l’immeuble'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (formError != null) ...[
                  Text(formError!, style: const TextStyle(color: Colors.red)),
                  const SizedBox(height: 8),
                ],
                _champ(name, 'Nom de l’immeuble'),
                const SizedBox(height: 10),
                _champ(address, 'Adresse'),
                const SizedBox(height: 10),
                _champ(location, 'Ville / localisation'),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving
                  ? null
                  : () => Navigator.pop(dialogContext, false),
              child: const Text('ANNULER'),
            ),
            FilledButton(
              onPressed: saving
                  ? null
                  : () async {
                      if (name.text.trim().isEmpty) {
                        refresh(
                          () => formError =
                              'Le nom de l’immeuble est obligatoire.',
                        );
                        return;
                      }
                      await _soumettreFormulaireDialogue(
                        dialogContext: dialogContext,
                        refresh: refresh,
                        setSaving: (value) => saving = value,
                        setError: (value) => formError = value,
                        operation: 'Modification impossible',
                        action: () async {
                          await Supa.modifierImmeubleImmobilier(
                            immeubleId: immeuble['id'].toString(),
                            nom: name.text,
                            adresse: address.text,
                            localisation: location.text,
                          );
                        },
                      );
                    },
              child: saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('ENREGISTRER'),
            ),
          ],
        ),
      ),
    );
    if (ok == true && mounted) {
      await _charger(afficherChargement: false);
      _messageResultatAction('Immeuble modifié.');
    }
    name.dispose();
    address.dispose();
    location.dispose();
  }

  Future<void> _supprimerImmeuble(Map<String, dynamic> immeuble) async {
    if (!_administrateur) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Supprimer l’immeuble'),
        content: const Text(
          'L’immeuble et ses logements seront archivés. Les contrats, paiements et documents resteront conservés.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('ANNULER'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('SUPPRIMER'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await _executerAction(
        () => Supa.supprimerImmeubleImmobilier(immeuble['id'].toString()),
        'Immeuble archivé. Les historiques sont conservés.',
      );
    }
  }

  Future<void> _nouveauLogement() async {
    if (!_administrateur) {
      _message('Seul l’administrateur peut créer un logement.');
      return;
    }
    if (_immeubles.isEmpty || _proprietaireId == null) {
      _message('Créez d’abord un immeuble.');
      return;
    }
    final reference = TextEditingController();
    final floor = TextEditingController();
    final rent = TextEditingController();
    String? buildingId = _immeubles.first['id']?.toString();
    String kind = 'APPARTEMENT';
    String? formError;
    bool saving = false;
    var desactive = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refresh) => AlertDialog(
          title: const Text('Nouveau logement'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (formError != null) ...[
                    Text(formError!, style: const TextStyle(color: Colors.red)),
                    const SizedBox(height: 8),
                  ],
                  DropdownButtonFormField<String>(
                    initialValue: buildingId,
                    decoration: const InputDecoration(labelText: 'Immeuble'),
                    items: [
                      for (final building in _immeubles)
                        DropdownMenuItem(
                          value: building['id'].toString(),
                          child: Text(building['nom'].toString()),
                        ),
                    ],
                    onChanged: (value) => refresh(() => buildingId = value),
                  ),
                  const SizedBox(height: 10),
                  _champ(reference, 'Référence du logement'),
                  const SizedBox(height: 10),
                  _champ(floor, 'Étage'),
                  const SizedBox(height: 10),
                  _champ(rent, 'Loyer mensuel (FCFA)', nombre: true),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: kind,
                    decoration: const InputDecoration(
                      labelText: 'Type de logement',
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: 'APPARTEMENT',
                        child: Text('Appartement'),
                      ),
                      DropdownMenuItem(value: 'STUDIO', child: Text('Studio')),
                      DropdownMenuItem(value: 'MAISON', child: Text('Maison')),
                      DropdownMenuItem(
                        value: 'LOCAL_COMMERCIAL',
                        child: Text('Local commercial'),
                      ),
                      DropdownMenuItem(value: 'AUTRE', child: Text('Autre')),
                    ],
                    onChanged: (value) => refresh(() => kind = value ?? kind),
                  ),
                  _interrupteurLogementDesactive(
                    desactive,
                    (value) => refresh(() => desactive = value),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving
                  ? null
                  : () => Navigator.pop(dialogContext, false),
              child: const Text('ANNULER'),
            ),
            FilledButton(
              onPressed: saving
                  ? null
                  : () async {
                      final amount = int.tryParse(
                        rent.text.replaceAll(RegExp(r'[^0-9]'), ''),
                      );
                      if (buildingId == null ||
                          reference.text.trim().isEmpty ||
                          amount == null ||
                          amount <= 0) {
                        refresh(
                          () => formError =
                              'Renseignez l’immeuble, la référence et un loyer valide.',
                        );
                        return;
                      }
                      await _soumettreFormulaireDialogue(
                        dialogContext: dialogContext,
                        refresh: refresh,
                        setSaving: (value) => saving = value,
                        setError: (value) => formError = value,
                        operation: 'Création impossible',
                        action: () async {
                          await Supa.creerLogementImmobilier({
                            'proprietaire_id': _responsable(
                              _immeubles
                                  .where((item) => item['id'] == buildingId)
                                  .firstOrNull,
                            ),
                            'immeuble_id': buildingId,
                            'reference': reference.text.trim(),
                            'etage': floor.text.trim(),
                            'type_logement': kind,
                            'loyer_mensuel': amount,
                          });
                        },
                      );
                    },
              child: saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('ENREGISTRER'),
            ),
          ],
        ),
      ),
    );
    if (ok == true && mounted) {
      await _charger(afficherChargement: false);
      _messageResultatAction('Logement enregistré.');
      final cree = _chercher(
        _logements,
        (l) =>
            l['immeuble_id']?.toString() == buildingId &&
            l['reference'] == reference.text.trim(),
      );
      if (desactive && cree != null && mounted) {
        await _changerStatutLogement(cree);
      }
    }
    reference.dispose();
    floor.dispose();
    rent.dispose();
  }

  Future<void> _nouveauLocataire({
    Map<String, dynamic>? actionExistante,
  }) async {
    const muted = Color(0xFF697386);
    if (!_peutCreerDossierLocatif ||
        _logementsDisponibles.isEmpty ||
        _proprietaireId == null) {
      _message('Créez d’abord un logement disponible.');
      return;
    }
    final donneesExistantes = actionExistante?['donnees'] is Map
        ? Map<String, dynamic>.from(actionExistante!['donnees'] as Map)
        : <String, dynamic>{};
    final prenom = TextEditingController(
      text: donneesExistantes['prenom']?.toString() ?? '',
    );
    final nom = TextEditingController(
      text: donneesExistantes['nom']?.toString() ?? '',
    );
    final phone = TextEditingController(
      text: donneesExistantes['telephone']?.toString() ?? '',
    );
    final whatsapp = TextEditingController(
      text: donneesExistantes['whatsapp']?.toString() ?? '',
    );
    final email = TextEditingController(
      text: donneesExistantes['email']?.toString() ?? '',
    );
    final carteIdentite = TextEditingController(
      text: donneesExistantes['numero_carte_identite']?.toString() ?? '',
    );
    final lieuDelivrance = TextEditingController(
      text: donneesExistantes['lieu_delivrance_carte']?.toString() ?? '',
    );
    final lieuTravail = TextEditingController(
      text: donneesExistantes['lieu_travail']?.toString() ?? '',
    );
    final fonction = TextEditingController(
      text: donneesExistantes['fonction']?.toString() ?? '',
    );
    final uniteExistante = donneesExistantes['logement_id']?.toString();
    String? unit =
        _logementsDisponibles.any(
          (row) => row['id']?.toString() == uniteExistante,
        )
        ? uniteExistante
        : _logementsDisponibles.first['id']?.toString();
    final today = heureCameroun(DateTime.now());
    DateTime? dateDelivrance = _date(
      donneesExistantes['date_delivrance_carte'],
    );
    bool saving = false;
    bool locataireEnBrouillon = false;
    String? formError;

    final tenantId = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refresh) {
          return AlertDialog(
            title: Text(
              actionExistante == null
                  ? 'Nouveau locataire'
                  : 'Modifier le brouillon du locataire',
            ),
            content: SizedBox(
              width: 540,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (formError != null) ...[
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          formError!,
                          style: const TextStyle(color: Colors.red),
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                    DropdownButtonFormField<String>(
                      initialValue: unit,
                      decoration: const InputDecoration(labelText: 'Logement'),
                      items: [
                        for (final row in _logementsDisponibles)
                          DropdownMenuItem(
                            value: row['id'].toString(),
                            child: Text(
                              _nomImmeublePourUnit(row) +
                                  ' · ' +
                                  row['reference'].toString(),
                            ),
                          ),
                      ],
                      onChanged: (value) => refresh(() => unit = value),
                    ),
                    const SizedBox(height: 10),
                    _champ(prenom, 'Prénom *'),
                    const SizedBox(height: 10),
                    _champ(nom, 'Nom *'),
                    const SizedBox(height: 10),
                    _champ(phone, 'Téléphone'),
                    const SizedBox(height: 10),
                    _champ(whatsapp, 'WhatsApp'),
                    const SizedBox(height: 10),
                    _champ(email, 'E-mail'),
                    const SizedBox(height: 10),
                    _champ(carteIdentite, 'Numéro de carte d’identité *'),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: () async {
                        final date = await showDatePicker(
                          context: dialogContext,
                          initialDate: dateDelivrance ?? today,
                          firstDate: DateTime(1900),
                          lastDate: today,
                        );
                        if (date != null) {
                          refresh(() => dateDelivrance = date);
                        }
                      },
                      icon: const Icon(Icons.event_outlined),
                      label: Text(
                        dateDelivrance == null
                            ? 'Date de délivrance de la carte *'
                            : 'Délivrée le : ' + _jour(dateDelivrance!),
                      ),
                    ),
                    if (dateDelivrance case final issued?) ...[
                      const SizedBox(height: 6),
                      Builder(
                        builder: (_) {
                          final expiration = _expirationCarteIdentite(issued);
                          if (expiration == null)
                            return const SizedBox.shrink();
                          final expired = _carteIdentiteExpiree(expiration);
                          final color = expired
                              ? const Color(0xFFB42318)
                              : const Color(0xFF15803D);
                          return Align(
                            alignment: Alignment.centerLeft,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 7,
                              ),
                              decoration: BoxDecoration(
                                color: color.withValues(alpha: .08),
                                borderRadius: BorderRadius.circular(9),
                              ),
                              child: Text(
                                expired
                                    ? 'Carte d’identité expirée le ' +
                                          _jour(expiration)
                                    : 'Carte d’identité valide jusqu’au ' +
                                          _jour(expiration),
                                style: TextStyle(
                                  color: color,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                    const SizedBox(height: 10),
                    _champ(lieuDelivrance, 'Lieu de délivrance *'),
                    const SizedBox(height: 10),
                    _champ(lieuTravail, 'Lieu de travail (facultatif)'),
                    const SizedBox(height: 10),
                    _champ(fonction, 'Fonction (facultatif)'),
                    const SizedBox(height: 12),
                    const Text(
                      'Le contrat, la caution, le loyer, le versement et sa séquence seront enregistrés depuis le profil du locataire.',
                      style: TextStyle(fontSize: 12, color: muted),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: saving ? null : () => Navigator.pop(dialogContext),
                child: const Text('ANNULER'),
              ),
              OutlinedButton.icon(
                onPressed: saving
                    ? null
                    : () async {
                        if (unit == null) {
                          refresh(() => formError = 'Choisissez un logement.');
                          return;
                        }
                        refresh(() {
                          saving = true;
                          formError = null;
                        });
                        try {
                          final unitRow = _chercher(
                            _logementsDisponibles,
                            (row) => row['id']?.toString() == unit,
                          );
                          final actionId =
                              await Supa.enregistrerBrouillonActionImmobiliere(
                                actionId: actionExistante?['id']?.toString(),
                                proprietaireId: _responsable(unitRow),
                                typeAction: 'LOCATAIRE_CREER',
                                titre: 'Créer un profil locataire',
                                details:
                                    '${prenom.text.trim()} ${nom.text.trim()} · logement $unit',
                                donnees: {
                                  'logement_id': unit,
                                  'prenom': prenom.text.trim(),
                                  'nom': nom.text.trim(),
                                  'telephone': phone.text.trim(),
                                  'whatsapp': whatsapp.text.trim(),
                                  'email': email.text.trim(),
                                  'numero_carte_identite': carteIdentite.text
                                      .trim(),
                                  'date_delivrance_carte': dateDelivrance
                                      ?.toIso8601String()
                                      .split('T')
                                      .first,
                                  'lieu_delivrance_carte': lieuDelivrance.text
                                      .trim(),
                                  'lieu_travail': lieuTravail.text.trim(),
                                  'fonction': fonction.text.trim(),
                                  'date_entree': today
                                      .toIso8601String()
                                      .split('T')
                                      .first,
                                },
                              );
                          locataireEnBrouillon = true;
                          if (dialogContext.mounted) {
                            Navigator.pop(dialogContext, 'BROUILLON:$actionId');
                          }
                        } catch (error) {
                          refresh(() {
                            saving = false;
                            formError =
                                'Enregistrement du brouillon impossible : ${texteErreur(error)}';
                          });
                        }
                      },
                icon: const Icon(Icons.save_outlined),
                label: const Text('BROUILLON'),
              ),
              FilledButton(
                onPressed: saving
                    ? null
                    : () async {
                        if (unit == null ||
                            prenom.text.trim().isEmpty ||
                            nom.text.trim().isEmpty ||
                            carteIdentite.text.trim().isEmpty ||
                            dateDelivrance == null ||
                            lieuDelivrance.text.trim().isEmpty) {
                          refresh(
                            () => formError =
                                'Renseignez le logement, le nom et toutes les informations obligatoires de la carte d’identité.',
                          );
                          return;
                        }
                        refresh(() {
                          saving = true;
                          formError = null;
                        });
                        try {
                          final unitRow = _chercher(
                            _logementsDisponibles,
                            (row) => row['id']?.toString() == unit,
                          );
                          final ownerId = _responsable(unitRow);
                          final String createdId;
                          if (actionExistante != null) {
                            final actionId = actionExistante['id'].toString();
                            await Supa.enregistrerBrouillonActionImmobiliere(
                              actionId: actionId,
                              proprietaireId: ownerId,
                              typeAction: 'LOCATAIRE_CREER',
                              titre: 'Créer un profil locataire',
                              details:
                                  '${prenom.text.trim()} ${nom.text.trim()} · logement $unit',
                              donnees: {
                                'logement_id': unit,
                                'prenom': prenom.text.trim(),
                                'nom': nom.text.trim(),
                                'telephone': phone.text.trim(),
                                'whatsapp': whatsapp.text.trim(),
                                'email': email.text.trim(),
                                'numero_carte_identite': carteIdentite.text
                                    .trim(),
                                'date_delivrance_carte': dateDelivrance!
                                    .toIso8601String()
                                    .split('T')
                                    .first,
                                'lieu_delivrance_carte': lieuDelivrance.text
                                    .trim(),
                                'lieu_travail': lieuTravail.text.trim(),
                                'fonction': fonction.text.trim(),
                                'date_entree': today
                                    .toIso8601String()
                                    .split('T')
                                    .first,
                              },
                            );
                            await Supa.soumettreBrouillonActionImmobiliere(
                              actionId,
                            );
                            createdId = 'EN_ATTENTE_PROPRIETAIRE:$actionId';
                          } else {
                            createdId = await Supa.creerLocataireImmobilier(
                              proprietaireId: ownerId,
                              logementId: unit!,
                              prenom: prenom.text,
                              nom: nom.text,
                              telephone: phone.text,
                              whatsapp: whatsapp.text,
                              email: email.text,
                              numeroCarteIdentite: carteIdentite.text,
                              dateDelivranceCarte: dateDelivrance!,
                              lieuDelivranceCarte: lieuDelivrance.text,
                              lieuTravail: lieuTravail.text,
                              fonction: fonction.text,
                              dateEntree: today,
                            );
                          }
                          if (dialogContext.mounted) {
                            Navigator.pop(dialogContext, createdId);
                          }
                        } catch (error) {
                          refresh(() {
                            saving = false;
                            formError =
                                'Enregistrement impossible : ' +
                                texteErreur(error);
                          });
                        }
                      },
                child: saving
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('CRÉER LE PROFIL'),
              ),
            ],
          );
        },
      ),
    );
    if (locataireEnBrouillon) {
      await _charger(afficherChargement: false);
      _message('Brouillon de locataire enregistré.');
    } else if (tenantId?.startsWith('EN_ATTENTE_PROPRIETAIRE:') == true) {
      await _charger(afficherChargement: false);
      _message('Profil soumis au propriétaire, en attente de validation.');
    } else if (tenantId != null) {
      await _charger(afficherChargement: false);
      final tenant = _chercher(
        _locataires,
        (row) => row['id']?.toString() == tenantId,
      );
      if (tenant != null) {
        await _selectionnerLocataire(tenant);
        if (mounted) setState(() => _ongletProfilLocataire = 'Contrats');
      }
      _message('Profil locataire créé. Ajoutez son contrat depuis son profil.');
    }
    for (final controller in [
      prenom,
      nom,
      phone,
      whatsapp,
      email,
      carteIdentite,
      lieuDelivrance,
      lieuTravail,
      fonction,
    ]) {
      controller.dispose();
    }
  }

  String _nomImmeublePourUnit(Map<String, dynamic> unit) =>
      _chercher(
        _immeubles,
        (e) => e['id']?.toString() == unit['immeuble_id']?.toString(),
      )?['nom']?.toString() ??
      'Immeuble';

  Future<void> _prolongerContratImmobilier(
    Map<String, dynamic> contratPrecedent, {
    Map<String, dynamic>? actionExistante,
  }) async {
    if (!_peutCreerDossierLocatif || _proprietaireId == null) return;
    final contractId = contratPrecedent['id']?.toString();
    final oldEnd = _date(contratPrecedent['date_fin']);
    final tenantId = contratPrecedent['locataire_id']?.toString();
    if (contractId == null || oldEnd == null || tenantId == null) {
      _message('Les informations du contrat précédent sont incomplètes.');
      return;
    }
    if (_contratEnAttenteValidationLocataire(tenantId)) {
      _message('Un contrat de ce locataire attend déjà une validation.');
      return;
    }
    final facturesOuvertes = _facturesOuvertesLocataire(tenantId);
    if (facturesOuvertes.isNotEmpty) {
      final total = facturesOuvertes.fold<int>(
        0,
        (sum, row) => sum + _nombre(row['montant_restant']),
      );
      _message(
        'Renouvellement bloqué : ${facturesOuvertes.length} facture(s) ouverte(s), '
        'reste ${_montant(total)} FCFA. Réglez-les en totalité avant de renouveler.',
      );
      return;
    }
    final donneesExistantes = actionExistante?['donnees'] is Map
        ? Map<String, dynamic>.from(actionExistante!['donnees'] as Map)
        : <String, dynamic>{};
    final rent = TextEditingController(
      text:
          '${_nombre(donneesExistantes['loyer_mensuel'] ?? contratPrecedent['loyer_mensuel'])}',
    );
    final payment = TextEditingController(
      text: donneesExistantes['montant_verse']?.toString() ?? '',
    );
    final reference = TextEditingController();
    final waterIndex = TextEditingController(
      text:
          '${donneesExistantes['index_eau'] ?? contratPrecedent['index_eau'] ?? 0}',
    );
    final electricityIndex = TextEditingController(
      text:
          '${donneesExistantes['index_electricite'] ?? contratPrecedent['index_electricite'] ?? 0}',
    );
    var finCouverture = oldEnd;
    DateTime? finFactureContrat;
    for (final facture in _factures) {
      if (facture['type_contrat'] == true &&
          facture['archive'] != true &&
          facture['contrat_facture_id']?.toString() == contractId) {
        finFactureContrat = _date(facture['periode_fin']);
      }
      if (facture['nature'] != 'LOYER' ||
          facture['archive'] == true ||
          facture['locataire_id']?.toString() != tenantId) {
        continue;
      }
      final finFacture = _date(facture['periode_fin']);
      if (finFacture != null && finFacture.isAfter(finCouverture)) {
        finCouverture = finFacture;
      }
    }
    final start =
        finFactureContrat ??
        DateTime(
          finCouverture.year,
          finCouverture.month,
          finCouverture.day + 1,
        );
    final today = DateTime.now();
    final finExistante = _date(donneesExistantes['date_fin']);
    DateTime end = finExistante == null
        ? ajouterMoisJourAncre(start, 12)
        : dateAncreeMois(start, finExistante.year, finExistante.month);
    final premiereExistante = _date(donneesExistantes['premiere_echeance']);
    DateTime firstDue = premiereExistante == null
        ? start
        : dateAncreeMois(
            start,
            premiereExistante.year,
            premiereExistante.month,
          );
    DateTime paymentDate = _date(donneesExistantes['date_versement']) ?? today;
    String? frequency =
        (donneesExistantes['frequence'] ?? contratPrecedent['frequence'])
            ?.toString();
    if (!const {
      'MENSUELLE',
      'BIMENSUELLE',
      'TRIMESTRIELLE',
      'SEMESTRIELLE',
      'ANNUELLE',
      'TOTALITE',
    }.contains(frequency)) {
      frequency = null;
    }
    if (frequency == 'TOTALITE') firstDue = end;
    String paymentMode =
        donneesExistantes['mode_paiement']?.toString() ?? 'ESPECE';
    PlatformFile? selectedFile;
    Uint8List? selectedBytes;
    PlatformFile? paymentReceiptFile;
    Uint8List? paymentReceiptBytes;
    final ancienDocumentPath = donneesExistantes['document_path']?.toString();
    final ancienReceiptPath = donneesExistantes['justificatif_path']
        ?.toString();
    String? uploadedDocumentPath = ancienDocumentPath;
    String? uploadedReceiptPath = ancienReceiptPath;
    bool documentsEnregistres = false;
    bool contratEnBrouillon = false;
    String? formError;
    bool saving = false;

    Future<void> chooseDate(
      BuildContext dialogContext,
      StateSetter refresh,
      DateTime initial,
      ValueChanged<DateTime> update,
    ) async {
      final picked = await showDatePicker(
        context: dialogContext,
        initialDate: initial,
        firstDate: DateTime(2000),
        lastDate: DateTime(today.year + 20),
      );
      if (picked != null) refresh(() => update(picked));
    }

    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refresh) {
          reference.text = _referencePaiementLogement(tenantId, paymentDate);
          final amount =
              int.tryParse(rent.text.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
          final months = moisDureeContratAncree(start, end);
          final interval = switch (frequency) {
            'BIMENSUELLE' => 2,
            'TRIMESTRIELLE' => 3,
            'SEMESTRIELLE' => 6,
            'ANNUELLE' => 12,
            'TOTALITE' => months,
            _ => 1,
          };
          return AlertDialog(
            title: const Text('Renouveler le contrat'),
            content: SizedBox(
              width: 520,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'La caution de ${_montant(_nombre(contratPrecedent['montant_caution']))} FCFA sera reconduite. Joignez le nouveau contrat signé et confirmez le versement pour l’inscrire dans la trésorerie.',
                    ),
                    if (formError != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        formError!,
                        style: const TextStyle(color: Colors.red),
                      ),
                    ],
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 5,
                      children: [
                        TextButton(
                          onPressed: null,
                          child: Text('Début : ${_jour(start)}'),
                        ),
                        TextButton(
                          onPressed: () =>
                              chooseDate(dialogContext, refresh, end, (value) {
                                end = dateAncreeMois(
                                  start,
                                  value.year,
                                  value.month,
                                );
                                if (frequency == 'TOTALITE') firstDue = end;
                              }),
                          child: Text('Fin : ${_jour(end)}'),
                        ),
                        if (frequency != 'TOTALITE')
                          TextButton(
                            onPressed: () => chooseDate(
                              dialogContext,
                              refresh,
                              firstDue,
                              (value) => firstDue = dateAncreeMois(
                                start,
                                value.year,
                                value.month,
                              ),
                            ),
                            child: Text('1re échéance : ${_jour(firstDue)}'),
                          )
                        else
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text('Échéance : ${_jour(end)}'),
                          ),
                        TextButton(
                          onPressed: () => chooseDate(
                            dialogContext,
                            refresh,
                            paymentDate,
                            (value) => paymentDate = value,
                          ),
                          child: Text('Versement : ${_jour(paymentDate)}'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    _champ(rent, 'Loyer mensuel (FCFA)', nombre: true),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      initialValue: frequency,
                      decoration: const InputDecoration(
                        labelText: 'Séquence du nouveau contrat *',
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'MENSUELLE',
                          child: Text('Mensuelle'),
                        ),
                        DropdownMenuItem(
                          value: 'BIMENSUELLE',
                          child: Text('Tous les 2 mois'),
                        ),
                        DropdownMenuItem(
                          value: 'TRIMESTRIELLE',
                          child: Text('Trimestrielle'),
                        ),
                        DropdownMenuItem(
                          value: 'SEMESTRIELLE',
                          child: Text('Semestrielle'),
                        ),
                        DropdownMenuItem(
                          value: 'ANNUELLE',
                          child: Text('Annuelle'),
                        ),
                        DropdownMenuItem(
                          value: 'TOTALITE',
                          child: Text('Totalité du contrat'),
                        ),
                      ],
                      onChanged: (value) => refresh(() {
                        frequency = value;
                        if (value == 'TOTALITE') firstDue = end;
                        if (value != 'TOTALITE' && firstDue.isAfter(end)) {
                          firstDue = start;
                        }
                      }),
                    ),
                    const SizedBox(height: 8),
                    _champ(payment, 'Versement reçu (FCFA)', nombre: true),
                    Text(
                      'Minimum pour cette séquence : ${_montant(amount * interval)} FCFA. Le versement est réparti sur les échéances et ajouté à la trésorerie.',
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF697386),
                      ),
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      initialValue: paymentMode,
                      decoration: const InputDecoration(
                        labelText: 'Mode de paiement',
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'ESPECE',
                          child: Text('Espèces'),
                        ),
                        DropdownMenuItem(
                          value: 'MOMO',
                          child: Text('Mobile Money'),
                        ),
                      ],
                      onChanged: (value) =>
                          refresh(() => paymentMode = value ?? paymentMode),
                    ),
                    const SizedBox(height: 8),
                    _champ(
                      reference,
                      'Référence du versement',
                      lectureSeule: true,
                    ),
                    const SizedBox(height: 8),
                    _champ(waterIndex, 'Index initial eau', nombre: true),
                    const SizedBox(height: 8),
                    _champ(
                      electricityIndex,
                      'Index initial électricité',
                      nombre: true,
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: saving
                          ? null
                          : () async {
                              final files = await FilePicker.pickFiles(
                                type: FileType.custom,
                                allowedExtensions: const [
                                  'pdf',
                                  'jpg',
                                  'jpeg',
                                  'png',
                                  'webp',
                                ],
                              );
                              if (files.isEmpty) return;
                              final file = files.first;
                              final bytes = await file.readAsBytes();
                              refresh(() {
                                selectedFile = file;
                                selectedBytes = bytes;
                                uploadedDocumentPath = null;
                              });
                            },
                      icon: const Icon(Icons.upload_file_outlined),
                      label: Text(
                        selectedFile?.name ??
                            'Joindre le nouveau contrat signé *',
                      ),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: saving
                          ? null
                          : () async {
                              final files = await FilePicker.pickFiles(
                                type: FileType.custom,
                                allowedExtensions: const [
                                  'pdf',
                                  'jpg',
                                  'jpeg',
                                  'png',
                                  'webp',
                                ],
                              );
                              if (files.isEmpty) return;
                              final file = files.first;
                              final bytes = await file.readAsBytes();
                              refresh(() {
                                paymentReceiptFile = file;
                                paymentReceiptBytes = bytes;
                                uploadedReceiptPath = null;
                              });
                            },
                      icon: const Icon(Icons.receipt_long_outlined),
                      label: Text(
                        paymentReceiptFile?.name ??
                            'Joindre la preuve du versement (facultatif)',
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              OutlinedButton.icon(
                onPressed: saving
                    ? null
                    : () async {
                        refresh(() {
                          saving = true;
                          formError = null;
                        });
                        try {
                          if (selectedFile != null && selectedBytes != null) {
                            uploadedDocumentPath ??=
                                await Supa.televerserDocumentImmobilier(
                                  proprietaireId: _responsable(
                                    contratPrecedent,
                                  ),
                                  nomFichier: selectedFile!.name,
                                  contenu: selectedBytes!,
                                  typeContenu: switch (selectedFile!.extension
                                      ?.toLowerCase()) {
                                    'png' => 'image/png',
                                    'webp' => 'image/webp',
                                    'jpg' || 'jpeg' => 'image/jpeg',
                                    _ => 'application/pdf',
                                  },
                                );
                          }
                          if (paymentReceiptFile != null &&
                              paymentReceiptBytes != null) {
                            uploadedReceiptPath ??=
                                await Supa.televerserDocumentImmobilier(
                                  proprietaireId: _responsable(
                                    contratPrecedent,
                                  ),
                                  nomFichier: paymentReceiptFile!.name,
                                  contenu: paymentReceiptBytes!,
                                  typeContenu: switch (paymentReceiptFile!
                                      .extension
                                      ?.toLowerCase()) {
                                    'png' => 'image/png',
                                    'webp' => 'image/webp',
                                    'jpg' || 'jpeg' => 'image/jpeg',
                                    _ => 'application/pdf',
                                  },
                                );
                          }
                          await Supa.prolongerContratImmobilier(
                            contratPrecedentId: contractId,
                            dateFin: end,
                            premiereEcheance: firstDue,
                            loyerMensuel:
                                int.tryParse(
                                  rent.text.replaceAll(RegExp(r'[^0-9]'), ''),
                                ) ??
                                0,
                            frequence: frequency ?? 'MENSUELLE',
                            montantVerse:
                                int.tryParse(
                                  payment.text.replaceAll(
                                    RegExp(r'[^0-9]'),
                                    '',
                                  ),
                                ) ??
                                0,
                            dateVersement: paymentDate,
                            modePaiement: paymentMode,
                            referenceVersement: reference.text.trim(),
                            documentPath: uploadedDocumentPath,
                            justificatifPath: uploadedReceiptPath,
                            indexEau:
                                double.tryParse(waterIndex.text.trim()) ?? 0,
                            indexElectricite:
                                double.tryParse(electricityIndex.text.trim()) ??
                                0,
                            brouillon: true,
                            actionId: actionExistante?['id']?.toString(),
                          );
                          documentsEnregistres = true;
                          contratEnBrouillon = true;
                          if (dialogContext.mounted)
                            Navigator.pop(dialogContext, true);
                        } catch (error) {
                          refresh(() {
                            saving = false;
                            formError =
                                'Enregistrement impossible : ${texteErreur(error)}';
                          });
                        }
                      },
                icon: const Icon(Icons.save_outlined),
                label: const Text('BROUILLON'),
              ),
              TextButton(
                onPressed: saving
                    ? null
                    : () => Navigator.pop(dialogContext, false),
                child: const Text('ANNULER'),
              ),
              FilledButton(
                onPressed: saving
                    ? null
                    : () async {
                        final rentAmount = int.tryParse(
                          rent.text.replaceAll(RegExp(r'[^0-9]'), ''),
                        );
                        final paymentAmount = int.tryParse(
                          payment.text.replaceAll(RegExp(r'[^0-9]'), ''),
                        );
                        final sequenceMonths = switch (frequency) {
                          'BIMENSUELLE' => 2,
                          'TRIMESTRIELLE' => 3,
                          'SEMESTRIELLE' => 6,
                          'ANNUELLE' => 12,
                          'TOTALITE' => months,
                          _ => 1,
                        };
                        if (frequency == null ||
                            rentAmount == null ||
                            rentAmount <= 0 ||
                            months > 12 ||
                            paymentAmount == null ||
                            (frequency != 'TOTALITE' &&
                                sequenceMonths > months) ||
                            paymentAmount < rentAmount * sequenceMonths ||
                            end.isBefore(start) ||
                            (frequency == 'TOTALITE'
                                ? firstDue != end
                                : firstDue.isBefore(start) ||
                                      firstDue.isAfter(end)) ||
                            (uploadedDocumentPath == null &&
                                (selectedFile == null ||
                                    selectedBytes == null))) {
                          refresh(() {
                            formError =
                                'Vérifiez les dates, choisissez une séquence, joignez le contrat signé et saisissez un versement au moins égal à la séquence.';
                          });
                          return;
                        }
                        refresh(() {
                          saving = true;
                          formError = null;
                        });
                        try {
                          uploadedDocumentPath ??=
                              await Supa.televerserDocumentImmobilier(
                                proprietaireId: _responsable(contratPrecedent),
                                nomFichier: selectedFile!.name,
                                contenu: selectedBytes!,
                                typeContenu: switch (selectedFile!.extension
                                    ?.toLowerCase()) {
                                  'png' => 'image/png',
                                  'webp' => 'image/webp',
                                  'jpg' || 'jpeg' => 'image/jpeg',
                                  _ => 'application/pdf',
                                },
                              );
                          if (paymentReceiptFile != null &&
                              paymentReceiptBytes != null) {
                            uploadedReceiptPath ??=
                                await Supa.televerserDocumentImmobilier(
                                  proprietaireId: _responsable(
                                    contratPrecedent,
                                  ),
                                  nomFichier: paymentReceiptFile!.name,
                                  contenu: paymentReceiptBytes!,
                                  typeContenu: switch (paymentReceiptFile!
                                      .extension
                                      ?.toLowerCase()) {
                                    'png' => 'image/png',
                                    'webp' => 'image/webp',
                                    'jpg' || 'jpeg' => 'image/jpeg',
                                    _ => 'application/pdf',
                                  },
                                );
                          }
                          final resultatContrat =
                              await Supa.prolongerContratImmobilier(
                                justificatifPath: uploadedReceiptPath,
                                contratPrecedentId: contractId,
                                dateFin: end,
                                premiereEcheance: frequency == 'TOTALITE'
                                    ? end
                                    : firstDue,
                                loyerMensuel: rentAmount,
                                frequence: frequency!,
                                montantVerse: paymentAmount,
                                dateVersement: paymentDate,
                                modePaiement: paymentMode,
                                referenceVersement: reference.text.trim(),
                                documentPath: uploadedDocumentPath!,
                                indexEau:
                                    double.tryParse(waterIndex.text.trim()) ??
                                    0,
                                indexElectricite:
                                    double.tryParse(
                                      electricityIndex.text.trim(),
                                    ) ??
                                    0,
                                brouillon: actionExistante != null,
                                actionId: actionExistante?['id']?.toString(),
                              );
                          documentsEnregistres = true;
                          if (actionExistante != null) {
                            await Supa.soumettreBrouillonContratImmobilier(
                              resultatContrat.substring('BROUILLON:'.length),
                            );
                          }
                          if (dialogContext.mounted) {
                            Navigator.pop(dialogContext, true);
                          }
                        } catch (error) {
                          refresh(() {
                            saving = false;
                            formError =
                                'Renouvellement impossible : ${texteErreur(error)}';
                          });
                        }
                      },
                child: saving
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('CONFIRMER LE RENOUVELLEMENT'),
              ),
            ],
          );
        },
      ),
    );
    if (result == true) {
      await _charger(afficherChargement: false);
      final refreshedTenant = _chercher(
        _locataires,
        (row) => row['id']?.toString() == tenantId,
      );
      if (refreshedTenant != null)
        await _selectionnerLocataire(refreshedTenant);
      if (contratEnBrouillon) {
        _message('Renouvellement enregistré en brouillon.');
      } else {
        _messageResultatAction(
          'Contrat renouvelé, versement réparti et enregistré.',
        );
      }
    } else {
      if (!documentsEnregistres &&
          uploadedDocumentPath != null &&
          uploadedDocumentPath != ancienDocumentPath) {
        try {
          await Supa.supprimerDocumentImmobilier(uploadedDocumentPath!);
        } catch (_) {}
      }
      if (!documentsEnregistres &&
          uploadedReceiptPath != null &&
          uploadedReceiptPath != ancienReceiptPath) {
        try {
          await Supa.supprimerDocumentImmobilier(uploadedReceiptPath!);
        } catch (_) {}
      }
    }
    rent.dispose();
    payment.dispose();
    reference.dispose();
    waterIndex.dispose();
    electricityIndex.dispose();
  }

  Future<void> _nouveauContrat(
    Map<String, dynamic> locataire, {
    Map<String, dynamic>? actionExistante,
  }) async {
    if (!_peutCreerDossierLocatif || _proprietaireId == null) return;
    final tenantId = locataire['id']?.toString();
    final ownerId = _responsable(locataire);
    if (tenantId == null || tenantId.isEmpty) return;
    final contratCloture = dernierContratClotureLocataire(tenantId, _contrats);
    if (contratCloture != null &&
        !recuCautionValidePourContrat(
          contratCloture['id']?.toString(),
          _recus,
        )) {
      _message(
        'Créez un reçu de remboursement de la caution du contrat précédent, puis faites-le valider par le propriétaire.',
      );
      return;
    }
    if (_contratEnAttenteValidationLocataire(tenantId)) {
      _message('Le contrat est déjà en attente de validation du propriétaire.');
      return;
    }
    final facturesOuvertes = _facturesOuvertesLocataire(tenantId);
    if (facturesOuvertes.isNotEmpty) {
      final total = facturesOuvertes.fold<int>(
        0,
        (sum, row) => sum + _nombre(row['montant_restant']),
      );
      _message(
        'Création bloquée : ${facturesOuvertes.length} facture(s) ouverte(s), '
        'reste ${_montant(total)} FCFA. Réglez-les en totalité avant de créer le contrat.',
      );
      return;
    }
    final reprise = locataire['date_sortie'] != null;
    final logementsReprise = _logementsDisponibles
        .where((row) => _responsable(row) == ownerId)
        .toList();
    String? logementReprise = logementsReprise.firstOrNull?['id']?.toString();
    if (reprise && logementsReprise.isEmpty) {
      _message('Aucun logement disponible pour ce nouveau contrat.');
      return;
    }
    final donneesExistantes = actionExistante?['donnees'] is Map
        ? Map<String, dynamic>.from(actionExistante!['donnees'] as Map)
        : <String, dynamic>{};
    final logementSauvegarde = donneesExistantes['logement_reprise']
        ?.toString();
    if (logementSauvegarde != null &&
        logementsReprise.any(
          (logement) => logement['id']?.toString() == logementSauvegarde,
        )) {
      logementReprise = logementSauvegarde;
    }
    final rent = TextEditingController(
      text: donneesExistantes['loyer_mensuel']?.toString() ?? '',
    );
    final deposit = TextEditingController(
      text: donneesExistantes['montant_caution']?.toString() ?? '',
    );
    final payment = TextEditingController(
      text: donneesExistantes['montant_verse']?.toString() ?? '',
    );
    final reference = TextEditingController();
    final waterIndex = TextEditingController(
      text: donneesExistantes['index_eau']?.toString() ?? '0',
    );
    final electricityIndex = TextEditingController(
      text: donneesExistantes['index_electricite']?.toString() ?? '0',
    );
    final today = heureCameroun(DateTime.now());
    final sortiePrecedente = _date(locataire['date_sortie']);
    final apresSortie = sortiePrecedente == null
        ? today
        : DateTime(
            sortiePrecedente.year,
            sortiePrecedente.month,
            sortiePrecedente.day + 1,
          );
    final factureTypeContratRecente =
        _factures
            .where(
              (facture) =>
                  facture['locataire_id']?.toString() == tenantId &&
                  facture['type_contrat'] == true &&
                  facture['archive'] != true,
            )
            .toList()
          ..sort(
            (a, b) => '${b['periode_fin'] ?? ''}'.compareTo(
              '${a['periode_fin'] ?? ''}',
            ),
          );
    final debutApresFacture = _date(
      factureTypeContratRecente.firstOrNull?['periode_fin'],
    );
    final dateDebutPrecedente =
        debutApresFacture ?? _date(contratCloture?['date_fin']);
    DateTime start =
        _date(donneesExistantes['date_debut']) ??
        dateDebutPrecedente ??
        (apresSortie.isAfter(today) ? apresSortie : today);
    DateTime finMaxContrat(DateTime debut) => ajouterMoisJourAncre(debut, 12);
    int moisDansContrat(DateTime debut, DateTime fin) =>
        moisDureeContratAncree(debut, fin);
    int moisDansSequence(String? sequence, int duree) => switch (sequence) {
      'BIMENSUELLE' => 2,
      'TRIMESTRIELLE' => 3,
      'SEMESTRIELLE' => 6,
      'ANNUELLE' => 12,
      'TOTALITE' => duree,
      'MENSUELLE' => 1,
      _ => 0,
    };
    final finExistante = _date(donneesExistantes['date_fin']);
    DateTime end = finExistante == null
        ? finMaxContrat(start)
        : dateAncreeMois(start, finExistante.year, finExistante.month);
    final premiereExistante = _date(donneesExistantes['premiere_echeance']);
    DateTime firstDue = premiereExistante == null
        ? start
        : dateAncreeMois(
            start,
            premiereExistante.year,
            premiereExistante.month,
          );
    DateTime paymentDate = _date(donneesExistantes['date_versement']) ?? today;
    String? frequency = donneesExistantes['frequence']?.toString();
    String paymentMode =
        donneesExistantes['mode_paiement']?.toString() ?? 'ESPECE';
    bool paymentConfirmed = donneesExistantes['versement_confirme'] == true;
    bool versementSaisiManuellement = actionExistante != null;
    PlatformFile? contractFile;
    Uint8List? contractBytes;
    PlatformFile? paymentReceiptFile;
    Uint8List? paymentReceiptBytes;
    String? formError;
    final ancienPath = donneesExistantes['document_path']?.toString();
    final ancienReceiptPath = donneesExistantes['justificatif_path']
        ?.toString();
    String? uploadedPath = ancienPath;
    String? uploadedReceiptPath = ancienReceiptPath;
    bool saving = false;
    var contratEnBrouillon = false;
    var documentsEnregistres = false;

    void ajusterMinimumVersement() {
      if (versementSaisiManuellement || frequency == null) return;
      final montantMensuel =
          int.tryParse(rent.text.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
      final montantCaution =
          int.tryParse(deposit.text.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
      if (montantMensuel <= 0) {
        payment.clear();
        return;
      }
      final duree = moisDansContrat(start, end);
      final sequenceMois = moisDansSequence(frequency, duree);
      if (sequenceMois <= 0 || sequenceMois > duree) {
        payment.clear();
        return;
      }
      payment.text = (montantCaution + montantMensuel * sequenceMois)
          .toString();
    }

    Future<void> pickDate(
      BuildContext dialogContext,
      StateSetter refresh,
      DateTime current,
      ValueChanged<DateTime> setDate, {
      DateTime? firstDate,
      DateTime? lastDate,
    }) async {
      final picked = await showDatePicker(
        context: dialogContext,
        initialDate: current,
        firstDate: firstDate ?? DateTime(1900),
        lastDate: lastDate ?? DateTime(today.year + 20),
      );
      if (picked != null) refresh(() => setDate(picked));
    }

    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refresh) {
          reference.text = _referencePaiementLogement(
            tenantId,
            paymentDate,
            logementId: reprise ? logementReprise : null,
          );
          final montantMensuel =
              int.tryParse(rent.text.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
          final montantCaution =
              int.tryParse(deposit.text.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
          final versementInitial =
              int.tryParse(payment.text.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
          final dureeMois = moisDansContrat(start, end);
          final sequenceMois = moisDansSequence(frequency, dureeMois);
          final minimumLoyer = montantMensuel * sequenceMois;
          final minimumVersement = frequency == null
              ? 0
              : montantCaution + minimumLoyer;
          final loyerCouvert = versementInitial > montantCaution
              ? versementInitial - montantCaution
              : 0;
          final sequences = <(String, String, int)>[
            ('MENSUELLE', 'Mensuelle', 1),
            ('BIMENSUELLE', 'Tous les 2 mois', 2),
            ('TRIMESTRIELLE', 'Trimestrielle', 3),
            ('SEMESTRIELLE', 'Semestrielle', 6),
            ('ANNUELLE', 'Annuelle', 12),
            ('TOTALITE', 'Totalité du contrat', dureeMois),
          ].where((sequence) => sequence.$3 <= dureeMois).toList();
          return AlertDialog(
            title: const Text('Créer le contrat du locataire'),
            content: SizedBox(
              width: 520,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Locataire : ' +
                          (locataire['prenom'] ?? '').toString() +
                          ' ' +
                          (locataire['nom'] ?? '').toString(),
                    ),
                    if (reprise) ...[
                      const SizedBox(height: 10),
                      DropdownButtonFormField<String>(
                        initialValue: logementReprise,
                        decoration: const InputDecoration(
                          labelText: 'Logement disponible *',
                        ),
                        items: [
                          for (final unit in logementsReprise)
                            DropdownMenuItem(
                              value: unit['id'].toString(),
                              child: Text(
                                '${_nomImmeublePourUnit(unit)} · ${unit['reference']}',
                              ),
                            ),
                        ],
                        onChanged: saving
                            ? null
                            : (value) => refresh(() => logementReprise = value),
                      ),
                    ],
                    if (formError != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        formError!,
                        style: const TextStyle(color: Colors.red),
                      ),
                    ],
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: () async {
                        final files = await FilePicker.pickFiles(
                          type: FileType.custom,
                          allowedExtensions: const [
                            'pdf',
                            'jpg',
                            'jpeg',
                            'png',
                            'webp',
                          ],
                        );
                        if (files.isEmpty) return;
                        final file = files.first;
                        final bytes = await file.readAsBytes();
                        refresh(() {
                          contractFile = file;
                          contractBytes = bytes;
                          uploadedPath = null;
                          formError = null;
                        });
                      },
                      icon: const Icon(Icons.attach_file),
                      label: Text(
                        contractFile?.name ?? 'Joindre le contrat signé *',
                      ),
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: () async {
                        final files = await FilePicker.pickFiles(
                          type: FileType.custom,
                          allowedExtensions: const [
                            'pdf',
                            'jpg',
                            'jpeg',
                            'png',
                            'webp',
                          ],
                        );
                        if (files.isEmpty) return;
                        final file = files.first;
                        final bytes = await file.readAsBytes();
                        refresh(() {
                          paymentReceiptFile = file;
                          paymentReceiptBytes = bytes;
                          uploadedReceiptPath = null;
                        });
                      },
                      icon: const Icon(Icons.receipt_long_outlined),
                      label: Text(
                        paymentReceiptFile?.name ??
                            'Joindre la preuve du versement initial (facultatif)',
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      children: [
                        TextButton(
                          onPressed: () => pickDate(
                            dialogContext,
                            refresh,
                            start,
                            (value) {
                              start = value;
                              end = dateAncreeMois(start, end.year, end.month);
                              if (end.isBefore(start) ||
                                  end.isAfter(finMaxContrat(start))) {
                                end = finMaxContrat(start);
                              }
                              firstDue = dateAncreeMois(
                                start,
                                firstDue.year,
                                firstDue.month,
                              );
                              if (firstDue.isBefore(value)) firstDue = value;
                              final duree = moisDansContrat(start, end);
                              if (frequency != null &&
                                  frequency != 'TOTALITE' &&
                                  moisDansSequence(frequency, duree) > duree) {
                                frequency = null;
                              }
                              if (frequency == 'TOTALITE') firstDue = end;
                              ajusterMinimumVersement();
                            },
                          ),
                          child: Text('Début : ' + _jour(start)),
                        ),
                        TextButton(
                          onPressed: () => pickDate(
                            dialogContext,
                            refresh,
                            end,
                            (value) {
                              end = dateAncreeMois(
                                start,
                                value.year,
                                value.month,
                              );
                              if (frequency == 'TOTALITE') firstDue = end;
                              final duree = moisDansContrat(start, end);
                              if (frequency != null &&
                                  frequency != 'TOTALITE' &&
                                  moisDansSequence(frequency, duree) > duree) {
                                frequency = null;
                              }
                              ajusterMinimumVersement();
                            },
                            firstDate: start,
                            lastDate: finMaxContrat(start),
                          ),
                          child: Text('Fin : ' + _jour(end)),
                        ),
                        if (frequency == 'TOTALITE')
                          Text('Échéance : ' + _jour(end))
                        else
                          TextButton(
                            onPressed: () => pickDate(
                              dialogContext,
                              refresh,
                              firstDue,
                              (value) => firstDue = dateAncreeMois(
                                start,
                                value.year,
                                value.month,
                              ),
                            ),
                            child: Text('1re échéance : ' + _jour(firstDue)),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: rent,
                      keyboardType: TextInputType.number,
                      onChanged: (_) => refresh(() {
                        formError = null;
                        ajusterMinimumVersement();
                      }),
                      decoration: const InputDecoration(
                        labelText: 'Loyer mensuel (FCFA)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: deposit,
                      keyboardType: TextInputType.number,
                      onChanged: (_) => refresh(() {
                        formError = null;
                        ajusterMinimumVersement();
                      }),
                      decoration: const InputDecoration(
                        labelText: 'Caution remboursable (FCFA)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      initialValue: frequency,
                      decoration: const InputDecoration(
                        labelText: 'Séquence du contrat *',
                      ),
                      items: [
                        for (final sequence in sequences)
                          DropdownMenuItem(
                            value: sequence.$1,
                            child: Text(sequence.$2),
                          ),
                      ],
                      onChanged: (value) => refresh(() {
                        frequency = value;
                        formError = null;
                        if (value == 'TOTALITE') firstDue = end;
                        if (value != 'TOTALITE' && firstDue.isAfter(end)) {
                          firstDue = start;
                        }
                        versementSaisiManuellement = false;
                        ajusterMinimumVersement();
                      }),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: payment,
                      keyboardType: TextInputType.number,
                      onChanged: (_) => refresh(() {
                        versementSaisiManuellement = true;
                        formError = null;
                      }),
                      decoration: InputDecoration(
                        labelText: 'Versement initial total (FCFA)',
                        helperText: frequency == null
                            ? 'Choisissez une séquence pour calculer le minimum.'
                            : 'Minimum calculé : ${_montant(minimumVersement)} FCFA (caution + loyer de $sequenceMois mois).',
                        border: const OutlineInputBorder(),
                      ),
                    ),
                    if (frequency == 'TOTALITE' && montantMensuel > 0) ...[
                      const SizedBox(height: 8),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF7F8FA),
                          border: Border.all(color: const Color(0xFFE1E5EC)),
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Totalité des loyers sur $dureeMois mois : ${_montant(montantMensuel * dureeMois)} FCFA',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            Text(
                              'Hors caution de ${_montant(montantCaution)} FCFA · part du versement après caution : ${_montant(loyerCouvert)} FCFA',
                              style: const TextStyle(
                                fontSize: 11,
                                color: Color(0xFF697386),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ] else
                      const Padding(
                        padding: EdgeInsets.only(top: 4, bottom: 8),
                        child: Text(
                          'Le versement couvre la caution séparément, puis une ou plusieurs séquences de loyer.',
                          style: TextStyle(
                            fontSize: 12,
                            color: Color(0xFF697386),
                          ),
                        ),
                      ),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: paymentConfirmed,
                      title: const Text(
                        'Versement reçu et confirmé comme payé',
                      ),
                      subtitle: const Text(
                        'Seul un versement confirmé est inscrit dans la trésorerie.',
                      ),
                      onChanged: (value) =>
                          refresh(() => paymentConfirmed = value ?? false),
                    ),
                    DropdownButtonFormField<String>(
                      initialValue: paymentMode,
                      decoration: const InputDecoration(
                        labelText: 'Mode de versement',
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'ESPECE',
                          child: Text('Espèces'),
                        ),
                        DropdownMenuItem(
                          value: 'MOMO',
                          child: Text('Mobile Money'),
                        ),
                      ],
                      onChanged: (value) =>
                          refresh(() => paymentMode = value ?? paymentMode),
                    ),
                    const SizedBox(height: 8),
                    TextButton.icon(
                      onPressed: () => pickDate(
                        dialogContext,
                        refresh,
                        paymentDate,
                        (value) => paymentDate = value,
                      ),
                      icon: const Icon(Icons.event_outlined),
                      label: Text('Date du versement : ' + _jour(paymentDate)),
                    ),
                    _champ(
                      reference,
                      'Référence du versement',
                      lectureSeule: true,
                    ),
                    const SizedBox(height: 8),
                    _champ(
                      waterIndex,
                      'Index initial du compteur d’eau',
                      nombre: true,
                    ),
                    const SizedBox(height: 8),
                    _champ(
                      electricityIndex,
                      'Index initial du compteur électrique',
                      nombre: true,
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              OutlinedButton.icon(
                onPressed: saving
                    ? null
                    : () async {
                        refresh(() {
                          saving = true;
                          formError = null;
                        });
                        try {
                          final rentAmount =
                              int.tryParse(
                                rent.text.replaceAll(RegExp(r'[^0-9]'), ''),
                              ) ??
                              0;
                          final cautionAmount =
                              int.tryParse(
                                deposit.text.replaceAll(RegExp(r'[^0-9]'), ''),
                              ) ??
                              0;
                          final paidAmount =
                              int.tryParse(
                                payment.text.replaceAll(RegExp(r'[^0-9]'), ''),
                              ) ??
                              0;
                          if (contractFile != null && contractBytes != null) {
                            uploadedPath ??=
                                await Supa.televerserDocumentImmobilier(
                                  proprietaireId: ownerId,
                                  nomFichier: contractFile!.name,
                                  contenu: contractBytes!,
                                  typeContenu: switch (contractFile!.extension
                                      ?.toLowerCase()) {
                                    'png' => 'image/png',
                                    'webp' => 'image/webp',
                                    'jpg' || 'jpeg' => 'image/jpeg',
                                    _ => 'application/pdf',
                                  },
                                );
                          }
                          if (paymentReceiptFile != null &&
                              paymentReceiptBytes != null) {
                            uploadedReceiptPath ??=
                                await Supa.televerserDocumentImmobilier(
                                  proprietaireId: ownerId,
                                  nomFichier: paymentReceiptFile!.name,
                                  contenu: paymentReceiptBytes!,
                                  typeContenu: switch (paymentReceiptFile!
                                      .extension
                                      ?.toLowerCase()) {
                                    'png' => 'image/png',
                                    'webp' => 'image/webp',
                                    'jpg' || 'jpeg' => 'image/jpeg',
                                    _ => 'application/pdf',
                                  },
                                );
                          }
                          await Supa.creerContratInitialImmobilier(
                            proprietaireId: ownerId,
                            locataireId: tenantId,
                            dateDebut: start,
                            dateFin: end,
                            premiereEcheance: frequency == 'TOTALITE'
                                ? end
                                : firstDue,
                            loyerMensuel: rentAmount,
                            montantCaution: cautionAmount,
                            frequence: frequency ?? 'MENSUELLE',
                            montantVerse: paidAmount,
                            versementConfirme: paymentConfirmed,
                            dateVersement: paymentDate,
                            modePaiement: paymentMode,
                            referenceVersement: reference.text.trim(),
                            indexEau:
                                double.tryParse(waterIndex.text.trim()) ?? 0,
                            indexElectricite:
                                double.tryParse(electricityIndex.text.trim()) ??
                                0,
                            documentPath: uploadedPath,
                            justificatifPath: uploadedReceiptPath,
                            logementReprise: reprise ? logementReprise : null,
                            brouillon: true,
                            actionId: actionExistante?['id']?.toString(),
                          );
                          documentsEnregistres = true;
                          contratEnBrouillon = true;
                          if (dialogContext.mounted) {
                            Navigator.pop(dialogContext, true);
                          }
                        } catch (error) {
                          refresh(() {
                            saving = false;
                            formError =
                                'Enregistrement du brouillon impossible : ${texteErreur(error)}';
                          });
                        }
                      },
                icon: const Icon(Icons.save_outlined),
                label: const Text('BROUILLON'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('ANNULER'),
              ),
              FilledButton(
                onPressed: saving
                    ? null
                    : () async {
                        final rentAmount = int.tryParse(
                          rent.text.replaceAll(RegExp(r'[^0-9]'), ''),
                        );
                        final cautionAmount =
                            int.tryParse(
                              deposit.text.replaceAll(RegExp(r'[^0-9]'), ''),
                            ) ??
                            0;
                        final paidAmount =
                            int.tryParse(
                              payment.text.replaceAll(RegExp(r'[^0-9]'), ''),
                            ) ??
                            0;
                        final months = moisDureeContratAncree(start, end);
                        final interval = switch (frequency) {
                          'BIMENSUELLE' => 2,
                          'TRIMESTRIELLE' => 3,
                          'SEMESTRIELLE' => 6,
                          'ANNUELLE' => 12,
                          'TOTALITE' => months,
                          _ => 1,
                        };
                        if (frequency == null ||
                            rentAmount == null ||
                            rentAmount <= 0 ||
                            cautionAmount < 0 ||
                            end.isBefore(start) ||
                            (frequency == 'TOTALITE'
                                ? firstDue != end
                                : firstDue.isBefore(start) ||
                                      firstDue.isAfter(end)) ||
                            (frequency != 'TOTALITE' && interval > months) ||
                            months > 12 ||
                            (uploadedPath == null &&
                                (contractFile == null ||
                                    contractBytes == null))) {
                          refresh(
                            () => formError =
                                'Vérifiez les dates, la séquence, le loyer et joignez le contrat signé.',
                          );
                          return;
                        }
                        final minimum = cautionAmount + rentAmount * interval;
                        if (paidAmount < minimum) {
                          refresh(
                            () => formError =
                                'Le versement doit couvrir la caution et au moins une séquence : ' +
                                _montant(minimum) +
                                ' FCFA.',
                          );
                          return;
                        }
                        refresh(() {
                          saving = true;
                          formError = null;
                        });
                        try {
                          uploadedPath ??=
                              await Supa.televerserDocumentImmobilier(
                                proprietaireId: ownerId,
                                nomFichier: contractFile!.name,
                                contenu: contractBytes!,
                                typeContenu: switch (contractFile!.extension
                                    ?.toLowerCase()) {
                                  'png' => 'image/png',
                                  'webp' => 'image/webp',
                                  'jpg' || 'jpeg' => 'image/jpeg',
                                  _ => 'application/pdf',
                                },
                              );
                          if (paymentConfirmed &&
                              paymentReceiptFile != null &&
                              paymentReceiptBytes != null) {
                            uploadedReceiptPath ??=
                                await Supa.televerserDocumentImmobilier(
                                  proprietaireId: ownerId,
                                  nomFichier: paymentReceiptFile!.name,
                                  contenu: paymentReceiptBytes!,
                                  typeContenu: switch (paymentReceiptFile!
                                      .extension
                                      ?.toLowerCase()) {
                                    'png' => 'image/png',
                                    'webp' => 'image/webp',
                                    'jpg' || 'jpeg' => 'image/jpeg',
                                    _ => 'application/pdf',
                                  },
                                );
                          }
                          final resultatContrat =
                              await Supa.creerContratInitialImmobilier(
                                proprietaireId: ownerId,
                                locataireId: tenantId,
                                dateDebut: start,
                                dateFin: end,
                                premiereEcheance: frequency == 'TOTALITE'
                                    ? end
                                    : firstDue,
                                loyerMensuel: rentAmount,
                                montantCaution: cautionAmount,
                                frequence: frequency!,
                                montantVerse: paidAmount,
                                versementConfirme: paymentConfirmed,
                                dateVersement: paymentDate,
                                modePaiement: paymentMode,
                                referenceVersement: reference.text.trim(),
                                indexEau:
                                    double.tryParse(waterIndex.text.trim()) ??
                                    0,
                                indexElectricite:
                                    double.tryParse(
                                      electricityIndex.text.trim(),
                                    ) ??
                                    0,
                                documentPath: uploadedPath!,
                                justificatifPath: uploadedReceiptPath,
                                logementReprise: reprise
                                    ? logementReprise
                                    : null,
                                brouillon: actionExistante != null,
                                actionId: actionExistante?['id']?.toString(),
                              );
                          documentsEnregistres = true;
                          if (actionExistante != null) {
                            await Supa.soumettreBrouillonContratImmobilier(
                              resultatContrat.substring('BROUILLON:'.length),
                            );
                          }
                          if (dialogContext.mounted) {
                            Navigator.pop(dialogContext, true);
                          }
                        } catch (error) {
                          refresh(() {
                            saving = false;
                            formError =
                                'Création impossible : ${texteErreur(error)}';
                          });
                        }
                      },
                child: saving
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('ENREGISTRER LE CONTRAT'),
              ),
            ],
          );
        },
      ),
    );

    if (result == true && mounted) {
      await _charger(afficherChargement: false);
      final refreshed = _chercher(
        _locataires,
        (row) => row['id']?.toString() == tenantId,
      );
      if (refreshed != null) await _selectionnerLocataire(refreshed);
      if (contratEnBrouillon) {
        _message(
          'Contrat enregistré en brouillon. Vous pourrez le soumettre depuis le profil du locataire.',
        );
      } else {
        _messageResultatAction(
          'Contrat créé; les échéances et le versement sont enregistrés.',
        );
      }
    } else {
      if (!documentsEnregistres &&
          uploadedPath != null &&
          uploadedPath != ancienPath) {
        try {
          await Supa.supprimerDocumentImmobilier(uploadedPath!);
        } catch (_) {}
      }
      if (!documentsEnregistres &&
          uploadedReceiptPath != null &&
          uploadedReceiptPath != ancienReceiptPath) {
        try {
          await Supa.supprimerDocumentImmobilier(uploadedReceiptPath!);
        } catch (_) {}
      }
    }
    rent.dispose();
    deposit.dispose();
    payment.dispose();
    reference.dispose();
    waterIndex.dispose();
    electricityIndex.dispose();
  }

  Future<void> _modifierFactureImmobiliere(Map<String, dynamic> facture) async {
    if ((!_proprietaire && !_administrateur) ||
        facture['type_contrat'] == true ||
        facture['echeance_id'] != null ||
        _nombre(facture['montant_restant']) <= 0 ||
        _nombre(facture['montant_paye']) > 0) {
      return;
    }
    final factureId = facture['id']?.toString();
    if (factureId == null) return;
    final libelle = TextEditingController(
      text: facture['libelle']?.toString() ?? '',
    );
    final montant = TextEditingController(
      text: '${_nombre(facture['montant'])}',
    );
    var dateLimite = _date(facture['date_limite']) ?? DateTime.now();
    DateTime? periodeDebut = _date(facture['periode_debut']);
    DateTime? periodeFin = _date(facture['periode_fin']);
    final modifier = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refresh) => AlertDialog(
          title: const Text('Modifier la facture'),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _champ(libelle, 'Libellé'),
                  const SizedBox(height: 10),
                  _champ(montant, 'Montant (FCFA)', nombre: true),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () async {
                        final picked = await showDatePicker(
                          context: dialogContext,
                          initialDate: dateLimite,
                          firstDate: DateTime(2000),
                          lastDate: DateTime(DateTime.now().year + 20),
                        );
                        if (picked != null) {
                          refresh(() => dateLimite = picked);
                        }
                      },
                      icon: const Icon(Icons.event_outlined),
                      label: Text('Échéance : ${_jour(dateLimite)}'),
                    ),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: TextButton.icon(
                          onPressed: () async {
                            final picked = await showDatePicker(
                              context: dialogContext,
                              initialDate: periodeDebut ?? dateLimite,
                              firstDate: DateTime(2000),
                              lastDate: DateTime(DateTime.now().year + 20),
                            );
                            if (picked != null) {
                              refresh(() => periodeDebut = picked);
                            }
                          },
                          icon: const Icon(Icons.calendar_today_outlined),
                          label: Text(
                            periodeDebut == null
                                ? 'Début de période'
                                : 'Début : ${_jour(periodeDebut)}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Effacer les périodes',
                        onPressed: () => refresh(() {
                          periodeDebut = null;
                          periodeFin = null;
                        }),
                        icon: const Icon(Icons.clear),
                      ),
                    ],
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () async {
                        final picked = await showDatePicker(
                          context: dialogContext,
                          initialDate: periodeFin ?? periodeDebut ?? dateLimite,
                          firstDate: DateTime(2000),
                          lastDate: DateTime(DateTime.now().year + 20),
                        );
                        if (picked != null) {
                          refresh(() => periodeFin = picked);
                        }
                      },
                      icon: const Icon(Icons.event_available_outlined),
                      label: Text(
                        periodeFin == null
                            ? 'Fin de période'
                            : 'Fin : ${_jour(periodeFin)}',
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('ANNULER'),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.pop(dialogContext, true),
              icon: const Icon(Icons.save_outlined),
              label: const Text('ENREGISTRER'),
            ),
          ],
        ),
      ),
    );
    final montantValue = int.tryParse(
      montant.text.replaceAll(RegExp(r'[^0-9]'), ''),
    );
    if (modifier == true) {
      if (libelle.text.trim().isEmpty ||
          montantValue == null ||
          montantValue <= 0 ||
          (periodeDebut == null) != (periodeFin == null) ||
          (periodeDebut != null &&
              periodeFin != null &&
              periodeFin!.isBefore(periodeDebut!))) {
        _message('Vérifiez le libellé, le montant et les dates de la facture.');
      } else {
        await _executerAction(
          () => Supa.modifierFactureImmobiliere(
            factureId: factureId,
            libelle: libelle.text.trim(),
            montant: montantValue,
            dateLimite: dateLimite,
            periodeDebut: periodeDebut,
            periodeFin: periodeFin,
          ),
          'Facture modifiée.',
        );
      }
    }
    libelle.dispose();
    montant.dispose();
  }

  Future<int> _repartirPaiementSurEcheances({
    required Map<String, dynamic> locataire,
    required String echeanceInitialeId,
    required int montant,
    required DateTime datePaiement,
    required String modePaiement,
    String? justificatifPath,
    String? observations,
    String? documentPath,
    String? libelleInitial,
    String? payeur,
  }) async {
    final locataireId = locataire['id']?.toString();
    if (locataireId == null || montant <= 0) {
      throw StateError('Locataire ou montant de paiement invalide.');
    }
    final echeances =
        _echeances
            .where(
              (echeance) =>
                  echeance['locataire_id']?.toString() == locataireId &&
                  _nombre(echeance['montant_restant']) > 0 &&
                  echeance['statut'] != 'ECHEC',
            )
            .toList()
          ..sort((a, b) {
            final byDate = '${a['date_limite']}'.compareTo(
              '${b['date_limite']}',
            );
            return byDate != 0 ? byDate : '${a['id']}'.compareTo('${b['id']}');
          });
    final index = echeances.indexWhere(
      (echeance) => echeance['id']?.toString() == echeanceInitialeId,
    );
    if (index < 0) {
      throw StateError('Échéance introuvable ou déjà entièrement réglée.');
    }

    final allocations = <(Map<String, dynamic>, Map<String, dynamic>?, int)>[];
    var restant = montant;
    var capaciteTotale = 0;
    for (final echeance in echeances.skip(index)) {
      final facture = _factures
          .where(
            (row) =>
                row['echeance_id']?.toString() == echeance['id']?.toString(),
          )
          .firstOrNull;
      final restantEcheance = _nombre(echeance['montant_restant']);
      final restantFacture = facture == null
          ? restantEcheance
          : _nombre(facture['montant_restant']);
      final disponible = restantEcheance < restantFacture
          ? restantEcheance
          : restantFacture;
      if (disponible <= 0) continue;
      capaciteTotale += disponible;
      final part = restant < disponible ? restant : disponible;
      if (part > 0) allocations.add((echeance, facture, part));
      restant -= part;
      if (restant == 0) break;
    }
    if (restant > 0) {
      throw StateError(
        'Le paiement dépasse le solde cumulé des échéances disponibles '
        '(${_montant(capaciteTotale)} FCFA).',
      );
    }

    for (var i = 0; i < allocations.length; i++) {
      final (echeance, facture, part) = allocations[i];
      final dateLimite = _date(echeance['date_limite']);
      final periodeDebut = _date(echeance['periode_debut']);
      final periodeFin = _date(echeance['periode_fin']);
      final libelle = i == 0 && (libelleInitial?.trim().isNotEmpty ?? false)
          ? libelleInitial!.trim()
          : 'Paiement de l’échéance du ${_jour(echeance['date_limite'])}';
      final observation = allocations.length > 1
          ? '${observations?.trim().isNotEmpty == true ? '${observations!.trim()} · ' : ''}'
                'Paiement réparti sur plusieurs échéances.'
          : observations;

      if (facture != null && payeur == null) {
        await Supa.enregistrerPaiementImmobilier(
          cleOperation: const Uuid().v4(),
          proprietaireId: _responsable(locataire),
          locataireId: locataireId,
          logementId: locataire['logement_id'].toString(),
          factureId: facture['id'].toString(),
          nature: 'LOYER',
          sens: 'ENTREE',
          montant: part,
          datePaiement: datePaiement,
          periodeDebut: periodeDebut,
          periodeFin: periodeFin,
          modePaiement: modePaiement,
          justificatifPath: justificatifPath,
          observations:
              observation ??
              'Règlement de l’échéance du ${_jour(echeance['date_limite'])}',
        );
      } else {
        if (dateLimite == null || periodeDebut == null || periodeFin == null) {
          throw StateError('Les dates de l’échéance sont incomplètes.');
        }
        await Supa.creerFactureImmobiliere(
          {
            'proprietaire_id': _responsable(locataire),
            'locataire_id': locataireId,
            'logement_id': locataire['logement_id'],
            'nature': 'LOYER',
            'payeur': payeur ?? facture?['payeur'] ?? 'LOCATAIRE',
            'echeance_id': echeance['id'],
            'libelle': libelle,
            'periode_debut': periodeDebut.toIso8601String().split('T').first,
            'periode_fin': periodeFin.toIso8601String().split('T').first,
            'date_limite': dateLimite.toIso8601String().split('T').first,
            'montant': _nombre(echeance['montant_attendu']),
            if (i == 0) 'document_path': documentPath,
          },
          justificatifPath: justificatifPath,
          montantRecu: part,
          datePaiement: datePaiement,
          modePaiement: modePaiement,
          observations:
              observation ??
              'Règlement de l’échéance du ${_jour(echeance['date_limite'])}',
        );
      }
    }
    return allocations.length;
  }

  Future<void> _enregistrerPaiement({
    Map<String, dynamic>? factureInitiale,
  }) async {
    if (!_peutCreerDossierLocatif ||
        _proprietaireId == null ||
        _locatairesActifs.isEmpty) {
      _message('Aucun locataire actif à encaisser.');
      return;
    }
    final montantInitial = factureInitiale == null
        ? 0
        : _nombre(factureInitiale['montant_restant']);
    final amount = TextEditingController(
      text: montantInitial > 0 ? '$montantInitial' : '',
    );
    final reference = TextEditingController();
    final note = TextEditingController();
    final paiementInitial = factureInitiale != null;
    String? tenantId =
        factureInitiale?['locataire_id']?.toString() ??
        _locatairesActifs.first['id']?.toString();
    String nature = factureInitiale?['nature']?.toString() ?? 'LOYER';
    String mode = 'ESPECE';
    String? dueId;
    String? billId = factureInitiale?['id']?.toString();
    String? originalPaymentId;
    PlatformFile? proofFile;
    Uint8List? proofBytes;
    String? uploadedProofPath;
    DateTime date = DateTime.now();
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refresh) {
          reference.text = _referencePaiementLogement(tenantId, date);
          final tenantDues = _echeances
              .where(
                (e) =>
                    e['locataire_id']?.toString() == tenantId &&
                    _nombre(e['montant_restant']) > 0,
              )
              .toList();
          final tenantBills = _factures
              .where(
                (e) =>
                    e['locataire_id']?.toString() == tenantId &&
                    _nombre(e['montant_restant']) > 0 &&
                    e['nature'] == nature,
              )
              .toList();
          final originals = _paiements
              .where(
                (e) =>
                    e['locataire_id']?.toString() == tenantId &&
                    e['sens'] == 'ENTREE' &&
                    e['nature'] != 'REMBOURSEMENT',
              )
              .toList();
          return AlertDialog(
            title: const Text('Enregistrer un paiement immobilier'),
            content: SizedBox(
              width: 460,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField<String>(
                      initialValue: tenantId,
                      isExpanded: true,
                      isDense: false,
                      itemHeight: null,
                      decoration: InputDecoration(
                        labelText: 'Locataire',
                        enabled: !paiementInitial,
                      ),
                      items: [
                        for (final e in _locatairesActifs)
                          DropdownMenuItem(
                            value: e['id'].toString(),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Text(
                                '${e['prenom']} ${e['nom']}',
                                softWrap: true,
                              ),
                            ),
                          ),
                      ],
                      onChanged: (v) => refresh(() {
                        tenantId = v;
                        dueId = null;
                        billId = null;
                        originalPaymentId = null;
                      }),
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      initialValue: nature,
                      decoration: InputDecoration(
                        labelText: 'Nature',
                        enabled: !paiementInitial,
                      ),
                      items: const [
                        DropdownMenuItem(value: 'LOYER', child: Text('Loyer')),
                        DropdownMenuItem(
                          value: 'CAUTION',
                          child: Text('Caution'),
                        ),
                        DropdownMenuItem(value: 'EAU', child: Text('Eau')),
                        DropdownMenuItem(
                          value: 'ELECTRICITE',
                          child: Text('Électricité'),
                        ),
                        DropdownMenuItem(
                          value: 'AUTRE_CHARGE',
                          child: Text('Autres charges'),
                        ),
                        DropdownMenuItem(
                          value: 'REMBOURSEMENT',
                          child: Text('Remboursement'),
                        ),
                      ],
                      onChanged: (v) => refresh(() {
                        nature = v ?? nature;
                        dueId = null;
                        billId = null;
                        originalPaymentId = null;
                      }),
                    ),
                    if (nature == 'LOYER') ...[
                      const SizedBox(height: 10),
                      DropdownButtonFormField<String?>(
                        initialValue: dueId,
                        decoration: InputDecoration(
                          enabled: !paiementInitial,
                          labelText: 'Échéance à régler',
                        ),
                        items: [
                          const DropdownMenuItem<String?>(
                            value: null,
                            child: Text('Paiement anticipé / non affecté'),
                          ),
                          for (final e in tenantDues)
                            DropdownMenuItem<String?>(
                              value: e['id'].toString(),
                              child: Text(
                                '${_jour(e['date_limite'])} · reste ${_montant(e['montant_restant'])} FCFA',
                              ),
                            ),
                        ],
                        onChanged: (v) {
                          refresh(() {
                            dueId = v;
                          });
                          if (v != null) {
                            final due = _chercher(
                              tenantDues,
                              (e) => e['id'].toString() == v,
                            );
                            if (due != null && amount.text.isEmpty)
                              amount.text = _nombre(
                                due['montant_restant'],
                              ).toString();
                          }
                        },
                      ),
                    ],
                    if (const {
                          'EAU',
                          'ELECTRICITE',
                          'AUTRE_CHARGE',
                        }.contains(nature) &&
                        tenantBills.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      DropdownButtonFormField<String?>(
                        initialValue: billId,
                        decoration: InputDecoration(
                          enabled: !paiementInitial,
                          labelText: 'Facture à régler',
                        ),
                        items: [
                          const DropdownMenuItem<String?>(
                            value: null,
                            child: Text('Paiement non affecté'),
                          ),
                          for (final e in tenantBills)
                            DropdownMenuItem<String?>(
                              value: e['id'].toString(),
                              child: Text(
                                '${e['libelle']} · ${_montant(e['montant_restant'])} FCFA',
                              ),
                            ),
                        ],
                        onChanged: (v) {
                          refresh(() => billId = v);
                          if (v != null) {
                            final bill = _chercher(
                              tenantBills,
                              (e) => e['id'].toString() == v,
                            );
                            if (bill != null && amount.text.isEmpty)
                              amount.text = _nombre(
                                bill['montant_restant'],
                              ).toString();
                          }
                        },
                      ),
                    ],
                    if (nature == 'REMBOURSEMENT') ...[
                      const SizedBox(height: 10),
                      DropdownButtonFormField<String?>(
                        initialValue: originalPaymentId,
                        decoration: const InputDecoration(
                          labelText: 'Paiement d’origine',
                        ),
                        items: [
                          for (final e in originals)
                            DropdownMenuItem<String?>(
                              value: e['id'].toString(),
                              child: Text(
                                '${e['nature']} · ${_jour(e['date_paiement'])} · ${_montant(e['montant'])} FCFA',
                              ),
                            ),
                        ],
                        onChanged: (v) => refresh(() {
                          originalPaymentId = v;
                        }),
                      ),
                    ],
                    const SizedBox(height: 10),
                    _champ(amount, 'Montant (FCFA)', nombre: true),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      initialValue: mode,
                      decoration: const InputDecoration(
                        labelText: 'Mode de paiement',
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'ESPECE',
                          child: Text('Espèces'),
                        ),
                        DropdownMenuItem(
                          value: 'MOMO',
                          child: Text('Mobile Money'),
                        ),
                      ],
                      onChanged: (v) => refresh(() => mode = v ?? mode),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: () async {
                        final picked = await FilePicker.pickFiles(
                          type: FileType.custom,
                          allowedExtensions: const [
                            'pdf',
                            'png',
                            'jpg',
                            'jpeg',
                            'webp',
                          ],
                        );
                        final file = picked.singleOrNull;
                        if (file != null) {
                          final bytes = await file.readAsBytes();
                          refresh(() {
                            proofFile = file;
                            proofBytes = bytes;
                          });
                        }
                      },
                      icon: Icon(
                        proofFile == null
                            ? Icons.attach_file
                            : Icons.check_circle_outline,
                      ),
                      label: Text(
                        proofFile?.name ??
                            'Ajouter une preuve de paiement (facultatif)',
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextButton.icon(
                      onPressed: () async {
                        final picked = await showDatePicker(
                          context: dialogContext,
                          initialDate: date,
                          firstDate: DateTime(2000),
                          lastDate: DateTime(DateTime.now().year + 2),
                        );
                        if (picked != null) refresh(() => date = picked);
                      },
                      icon: const Icon(Icons.calendar_month),
                      label: Text('Date : ${_jour(date)}'),
                    ),
                    const SizedBox(height: 8),
                    _champ(reference, 'Référence générée', lectureSeule: true),
                    const SizedBox(height: 8),
                    _champ(note, 'Observation', lignes: 2),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('ANNULER'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('ENREGISTRER'),
              ),
            ],
          );
        },
      ),
    );
    final value = int.tryParse(amount.text.replaceAll(RegExp(r'[^0-9]'), ''));
    if (ok == true &&
        tenantId != null &&
        value != null &&
        value > 0 &&
        (nature != 'REMBOURSEMENT' || originalPaymentId != null)) {
      final tenant = _chercher(
        _locatairesActifs,
        (e) => e['id']?.toString() == tenantId,
      );
      if (tenant != null) {
        if (proofFile != null && proofBytes != null) {
          uploadedProofPath = await Supa.televerserDocumentImmobilier(
            proprietaireId: _responsable(tenant),
            nomFichier: proofFile!.name,
            contenu: proofBytes!,
            typeContenu: switch (proofFile!.extension?.toLowerCase()) {
              'png' => 'image/png',
              'webp' => 'image/webp',
              'jpg' || 'jpeg' => 'image/jpeg',
              _ => 'application/pdf',
            },
          );
        }
        final factureSelectionnee = billId == null
            ? null
            : _chercher(_factures, (row) => row['id']?.toString() == billId);
        final echeanceLieeId =
            dueId ?? factureSelectionnee?['echeance_id']?.toString();
        if (nature == 'LOYER' && echeanceLieeId != null) {
          await _executerAction(
            () => _repartirPaiementSurEcheances(
              locataire: tenant,
              echeanceInitialeId: echeanceLieeId,
              montant: value,
              datePaiement: date,
              modePaiement: mode,
              justificatifPath: uploadedProofPath,
              observations: note.text.trim(),
            ),
            'Paiement enregistré dans la trésorerie.',
          );
        } else {
          await _executerAction(
            () => Supa.enregistrerPaiementImmobilier(
              cleOperation: const Uuid().v4(),
              proprietaireId: _responsable(tenant),
              locataireId: tenantId!,
              logementId: tenant['logement_id'].toString(),
              echeanceId: dueId,
              factureId: billId,
              nature: nature,
              sens: nature == 'REMBOURSEMENT' ? 'SORTIE' : 'ENTREE',
              montant: value,
              datePaiement: date,
              modePaiement: mode,
              referenceTransaction: reference.text.trim(),
              justificatifPath: uploadedProofPath,
              observations: note.text.trim(),
              remboursementDe: originalPaymentId,
            ),
            'Paiement enregistré dans la trésorerie.',
          );
        }
      }
    } else if (ok == true) {
      _message('Vérifiez le locataire, le montant et le paiement d’origine.');
    }
    amount.dispose();
    reference.dispose();
    note.dispose();
  }

  Future<void> _nouvelleFacture({
    Map<String, dynamic>? locataireInitial,
    Map<String, dynamic>? actionExistante,
  }) async {
    final idInitial = locataireInitial?['id']?.toString();
    final locatairePreselectionne = idInitial == null
        ? (_locatairesActifs.isEmpty ? null : _locatairesActifs.first)
        : _chercher(
            _locatairesActifs,
            (row) => row['id']?.toString() == idInitial,
          );
    if (_proprietaireId == null || locatairePreselectionne == null) {
      _message(
        locataireInitial == null
            ? 'Aucun locataire actif pour cette facture.'
            : 'La création de facture est disponible pour les locataires actifs.',
      );
      return;
    }
    final donneesExistantes = actionExistante?['donnees'] is Map
        ? Map<String, dynamic>.from(actionExistante!['donnees'] as Map)
        : <String, dynamic>{};
    final label = TextEditingController(
      text: donneesExistantes['libelle']?.toString() ?? '',
    );
    final amount = TextEditingController(
      text: donneesExistantes['montant']?.toString() ?? '',
    );
    final amountReceived = TextEditingController(
      text: donneesExistantes['montant_recu']?.toString() ?? '',
    );
    String nature = donneesExistantes['nature']?.toString() ?? 'EAU';
    String payeur = donneesExistantes['payeur']?.toString() ?? 'LOCATAIRE';
    String? tenantId = locatairePreselectionne['id']?.toString();
    String recurrence =
        actionExistante?['type_action'] == 'FACTURE_RECURRENTE_CREER'
        ? donneesExistantes['frequence']?.toString() ?? 'MENSUELLE'
        : 'UNE_FOIS';
    bool factureTypeContrat = donneesExistantes['type_contrat'] == true;
    bool facturePourEcheance =
        actionExistante?['statut'] != 'REFUSEE' &&
        donneesExistantes['echeance_id'] != null;
    String? echeanceId = donneesExistantes['echeance_id']?.toString();
    Map<String, dynamic>? factureLieeEcheance(String? id) => id == null
        ? null
        : _factures
              .where((f) => f['echeance_id']?.toString() == id)
              .firstOrNull;
    List<Map<String, dynamic>> echeancesFacturables(String? idLocataire) {
      final facturesOuvertes = idLocataire == null
          ? <Map<String, dynamic>>[]
          : _facturesOuvertesLocataire(idLocataire);
      return _echeances.where((e) {
        final factureLiee = factureLieeEcheance(e['id']?.toString());
        return e['locataire_id']?.toString() == idLocataire &&
            _nombre(e['montant_restant']) > 0 &&
            const {
              'A_ECHEANCE',
              'RETARD',
              'PARTIELLE',
            }.contains(e['statut']?.toString()) &&
            (factureLiee != null || facturesOuvertes.isEmpty);
      }).toList();
    }

    if (facturePourEcheance &&
        !echeancesFacturables(
          tenantId,
        ).any((e) => e['id']?.toString() == echeanceId)) {
      facturePourEcheance = false;
      echeanceId = null;
    }
    final factureOuverteInitiale = _facturesOuvertesLocataire(tenantId);
    if (actionExistante == null && factureOuverteInitiale.isNotEmpty) {
      final facture = factureOuverteInitiale.first;
      payeur = facture['payeur']?.toString() ?? 'LOCATAIRE';
      final natureFacture = facture['nature']?.toString();
      if (const {
        'LOYER',
        'EAU',
        'ELECTRICITE',
        'AUTRE_CHARGE',
      }.contains(natureFacture)) {
        nature = natureFacture!;
      }
      amount.text = _nombre(facture['montant_restant']).toString();
      label.text =
          'Sous-facture de ${facture['reference'] ?? 'la facture mère'}';
    }
    final contratsInitiaux = _contratsEnCours(tenantId);
    String? contratId =
        donneesExistantes['contrat_id']?.toString() ??
        (contratsInitiaux.isEmpty
            ? null
            : contratsInitiaux.first['id']?.toString());
    DateTime due =
        _date(
          donneesExistantes['date_limite'] ??
              donneesExistantes['premiere_occurrence'],
        ) ??
        DateTime.now().add(const Duration(days: 7));
    DateTime periodeDebut =
        _date(donneesExistantes['periode_debut']) ?? DateTime.now();
    DateTime periodeFin =
        _date(donneesExistantes['periode_fin']) ??
        periodeDebut.add(const Duration(days: 30));
    DateTime receivedDate =
        _date(donneesExistantes['date_paiement']) ?? DateTime.now();
    String receivedMode =
        donneesExistantes['mode_paiement']?.toString() ?? 'ESPECE';
    final echeanceInitiale = echeanceId == null
        ? null
        : _chercher(_echeances, (e) => e['id']?.toString() == echeanceId);
    if (facturePourEcheance && echeanceInitiale != null) {
      nature = 'LOYER';
      recurrence = 'UNE_FOIS';
      factureTypeContrat = false;
      amount.text = _nombre(echeanceInitiale['montant_attendu']).toString();
      due = _date(echeanceInitiale['date_limite']) ?? due;
      periodeDebut = _date(echeanceInitiale['periode_debut']) ?? periodeDebut;
      periodeFin = _date(echeanceInitiale['periode_fin']) ?? periodeFin;
      label.text =
          'Loyer du ${_jour(echeanceInitiale['periode_debut'])} au ${_jour(echeanceInitiale['periode_fin'])}';
      final factureLiee = factureLieeEcheance(echeanceId);
      if (factureLiee != null) {
        amountReceived.text = _nombre(
          factureLiee['montant_restant'],
        ).toString();
      }
    }
    String? formError;
    int lireMontant(TextEditingController controller) =>
        int.tryParse(controller.text.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
    PlatformFile? file;
    Uint8List? fileBytes;
    PlatformFile? receiptFile;
    Uint8List? receiptBytes;
    bool saving = false;
    bool factureEnBrouillon = false;
    Future<void> enregistrerFacture() async {
      final value = lireMontant(amount);
      final receivedValue = recurrence == 'UNE_FOIS'
          ? lireMontant(amountReceived)
          : 0;
      final factureOuverte = tenantId == null
          ? null
          : _facturesOuvertesLocataire(tenantId).firstOrNull;
      final tenant = tenantId == null
          ? null
          : _chercher(
              _locatairesActifs,
              (e) => e['id']?.toString() == tenantId,
            );
      if (tenant == null || value <= 0 || label.text.trim().isEmpty) {
        throw StateError(
          'Renseignez le locataire, le libellé et un montant valide.',
        );
      }
      if (facturePourEcheance &&
          (echeanceId == null ||
              _chercher(_echeances, (e) => e['id']?.toString() == echeanceId) ==
                  null)) {
        throw StateError('Choisissez une échéance encore ouverte.');
      }
      if (factureTypeContrat) {
        final contratsLocataire =
            _contrats
                .where(
                  (c) =>
                      c['locataire_id']?.toString() == tenantId &&
                      c['archive'] != true,
                )
                .toList()
              ..sort(
                (a, b) => (_date(b['date_fin']) ?? DateTime(1900)).compareTo(
                  _date(a['date_fin']) ?? DateTime(1900),
                ),
              );
        final precedent = contratsLocataire.firstOrNull;
        final finPrecedent = _date(precedent?['date_fin']);
        final aujourdHui = heureCameroun(DateTime.now());
        final dateJour = DateTime(
          aujourdHui.year,
          aujourdHui.month,
          aujourdHui.day,
        );
        if (precedent == null ||
            finPrecedent == null ||
            !finPrecedent.isBefore(dateJour) ||
            const {
              'RENOUVELE',
              'RESILIE',
              'RUPTURE',
            }.contains(precedent['statut']) ||
            !periodeFin.isAfter(finPrecedent) ||
            periodeFin.isBefore(periodeDebut)) {
          throw StateError(
            'Le contrat doit être terminé et la fin de la facture doit suivre sa date de fin.',
          );
        }
        if (_factures.any(
          (f) =>
              f['type_contrat'] == true &&
              f['archive'] != true &&
              f['contrat_facture_id']?.toString() ==
                  precedent['id']?.toString(),
        )) {
          throw StateError(
            'Une facture de contrat existe déjà pour ce contrat.',
          );
        }
      }
      String? path = donneesExistantes['document_path']?.toString();
      String? receiptPath = donneesExistantes['justificatif_path']?.toString();
      if (file != null && fileBytes != null && fileBytes!.isNotEmpty) {
        final extension = file!.extension?.toLowerCase() ?? 'pdf';
        final mime = extension == 'pdf'
            ? 'application/pdf'
            : extension == 'png'
            ? 'image/png'
            : extension == 'webp'
            ? 'image/webp'
            : 'image/jpeg';
        path = await Supa.televerserDocumentImmobilier(
          proprietaireId: _responsable(tenant),
          nomFichier: file!.name,
          contenu: fileBytes!,
          typeContenu: mime,
        );
      }
      if (receivedValue > 0 &&
          receiptFile != null &&
          receiptBytes != null &&
          receiptBytes!.isNotEmpty) {
        final extension = receiptFile!.extension?.toLowerCase() ?? 'pdf';
        final mime = extension == 'pdf'
            ? 'application/pdf'
            : extension == 'png'
            ? 'image/png'
            : extension == 'webp'
            ? 'image/webp'
            : 'image/jpeg';
        receiptPath = await Supa.televerserDocumentImmobilier(
          proprietaireId: _responsable(tenant),
          nomFichier: receiptFile!.name,
          contenu: receiptBytes!,
          typeContenu: mime,
        );
      }
      if (facturePourEcheance &&
          echeanceId != null &&
          actionExistante == null &&
          receivedValue > 0) {
        await _repartirPaiementSurEcheances(
          locataire: tenant,
          echeanceInitialeId: echeanceId!,
          montant: receivedValue,
          datePaiement: receivedDate,
          modePaiement: receivedMode,
          justificatifPath: receiptPath,
          documentPath: path,
          libelleInitial: label.text.trim(),
          payeur: payeur,
          observations: 'Règlement de l’échéance du ${_jour(due)}',
        );
        return;
      }
      if (facturePourEcheance &&
          echeanceId != null &&
          actionExistante == null &&
          factureLieeEcheance(echeanceId) != null &&
          receivedValue <= 0) {
        throw StateError(
          'La facture de cette échéance existe déjà. Saisissez le montant reçu pour la régler.',
        );
      }
      if (actionExistante?['statut'] == 'BROUILLON') {
        final actionId = actionExistante!['id'].toString();
        await Supa.enregistrerBrouillonActionImmobiliere(
          actionId: actionId,
          proprietaireId: _responsable(tenant),
          typeAction: recurrence == 'UNE_FOIS'
              ? 'FACTURE_CREER'
              : 'FACTURE_RECURRENTE_CREER',
          titre: 'Créer une facture immobilière',
          details: '${label.text.trim()} · $value FCFA',
          donnees: {
            'proprietaire_id': _responsable(tenant),
            'locataire_id': tenantId,
            'logement_id': tenant['logement_id'],
            'nature': nature,
            'payeur': payeur,
            'type_contrat': factureTypeContrat,
            if (facturePourEcheance && echeanceId != null)
              'echeance_id': echeanceId,
            'libelle': label.text.trim(),
            'montant': value,
            'date_limite': due.toIso8601String().split('T').first,
            'periode_debut': nature == 'LOYER' || factureTypeContrat
                ? periodeDebut.toIso8601String().split('T').first
                : null,
            'periode_fin': nature == 'LOYER' || factureTypeContrat
                ? periodeFin.toIso8601String().split('T').first
                : null,
            'document_path': path,
            'justificatif_path': receiptPath,
            'montant_recu': receivedValue,
            'date_paiement': receivedValue > 0
                ? receivedDate.toIso8601String().split('T').first
                : null,
            'mode_paiement': receivedMode,
            if (recurrence != 'UNE_FOIS') ...{
              'premiere_occurrence': due.toIso8601String().split('T').first,
              'frequence': recurrence,
              'contrat_id': contratId,
            },
          },
        );
        await Supa.soumettreBrouillonActionImmobiliere(actionId);
      } else if (actionExistante != null &&
          actionExistante['statut'] == 'REFUSEE' &&
          (_proprietaire || _administrateur)) {
        final typeAction = recurrence == 'UNE_FOIS'
            ? 'FACTURE_CREER'
            : 'FACTURE_RECURRENTE_CREER';
        await Supa.enregistrerBrouillonActionImmobiliere(
          actionId: actionExistante['id'].toString(),
          proprietaireId: _responsable(tenant),
          typeAction: typeAction,
          titre: 'Créer une facture immobilière',
          details: '${label.text.trim()} · $value FCFA',
          donnees: {
            'proprietaire_id': _responsable(tenant),
            'locataire_id': tenantId,
            'logement_id': tenant['logement_id'],
            'nature': nature,
            'payeur': payeur,
            'type_contrat': factureTypeContrat,
            if (facturePourEcheance && echeanceId != null)
              'echeance_id': echeanceId,
            'libelle': label.text.trim(),
            'montant': value,
            'date_limite': due.toIso8601String().split('T').first,
            'periode_debut': nature == 'LOYER' || factureTypeContrat
                ? periodeDebut.toIso8601String().split('T').first
                : null,
            'periode_fin': nature == 'LOYER' || factureTypeContrat
                ? periodeFin.toIso8601String().split('T').first
                : null,
            'document_path': path,
            'justificatif_path': receiptPath,
            'montant_recu': receivedValue,
            'date_paiement': receivedValue > 0
                ? receivedDate.toIso8601String().split('T').first
                : null,
            'mode_paiement': receivedMode,
            if (recurrence != 'UNE_FOIS') ...{
              'premiere_occurrence': due.toIso8601String().split('T').first,
              'frequence': recurrence,
              'contrat_id': contratId,
            },
          },
        );
        await Supa.soumettreBrouillonActionImmobiliere(
          actionExistante['id'].toString(),
        );
      } else if (actionExistante != null) {
        await Supa.resoumettreFactureImmobiliere(
          actionExistante['id'].toString(),
          {
            'nature': nature,
            'payeur': payeur,
            'libelle': label.text.trim(),
            'montant': value,
            'document_path': path,
            if (recurrence == 'UNE_FOIS') 'type_contrat': factureTypeContrat,
            if (facturePourEcheance && echeanceId != null)
              'echeance_id': echeanceId,
            if (recurrence == 'UNE_FOIS') ...{
              'date_limite': due.toIso8601String().split('T').first,
              'periode_debut': nature == 'LOYER' || factureTypeContrat
                  ? periodeDebut.toIso8601String().split('T').first
                  : null,
              'periode_fin': nature == 'LOYER' || factureTypeContrat
                  ? periodeFin.toIso8601String().split('T').first
                  : null,
              'justificatif_path': receiptPath,
              'montant_recu': receivedValue,
              'date_paiement': receivedValue > 0
                  ? receivedDate.toIso8601String().split('T').first
                  : null,
              'mode_paiement': receivedMode,
            } else ...{
              'premiere_occurrence': due.toIso8601String().split('T').first,
              'frequence': recurrence,
            },
          },
        );
      } else if (recurrence == 'UNE_FOIS') {
        await Supa.creerFactureImmobiliere(
          {
            'proprietaire_id': _responsable(tenant),
            'locataire_id': tenantId,
            'logement_id': tenant['logement_id'],
            'nature': nature,
            'payeur': payeur,
            'type_contrat': factureTypeContrat,
            if (facturePourEcheance && echeanceId != null)
              'echeance_id': echeanceId,
            'libelle': label.text.trim(),
            'periode_debut': nature == 'LOYER' || factureTypeContrat
                ? periodeDebut.toIso8601String().split('T').first
                : null,
            'periode_fin': nature == 'LOYER' || factureTypeContrat
                ? periodeFin.toIso8601String().split('T').first
                : null,
            'date_limite': due.toIso8601String().split('T').first,
            'montant': value,
            'document_path': path,
          },
          justificatifPath: receiptPath,
          montantRecu: receivedValue,
          datePaiement: receivedValue > 0 ? receivedDate : null,
          modePaiement: receivedMode,
          observations: receivedValue > 0
              ? factureOuverte != null
                    ? 'Versement reçu dans une sous-facture'
                    : 'Versement reçu dans la sous-facture 1'
              : null,
        );
      } else {
        if (contratId == null) {
          throw StateError(
            'Associez cette facture récurrente à un contrat en cours.',
          );
        }
        await Supa.creerFactureRecurrenteImmobiliere(
          proprietaireId: _responsable(tenant),
          locataireId: tenantId!,
          logementId: tenant['logement_id'].toString(),
          contratId: contratId!,
          nature: nature,
          libelle: label.text.trim(),
          premiereOccurrence: due,
          montant: value,
          frequence: recurrence,
          documentPath: path,
          payeur: payeur,
        );
      }
    }

    Future<void> enregistrerFactureBrouillon() async {
      final tenant = tenantId == null
          ? null
          : _chercher(
              _locatairesActifs,
              (row) => row['id']?.toString() == tenantId,
            );
      if (tenant == null) {
        throw StateError('Choisissez un locataire actif.');
      }
      String? path = donneesExistantes['document_path']?.toString();
      String? receiptPath = donneesExistantes['justificatif_path']?.toString();
      if (file != null && fileBytes != null && fileBytes!.isNotEmpty) {
        final extension = file!.extension?.toLowerCase() ?? 'pdf';
        path = await Supa.televerserDocumentImmobilier(
          proprietaireId: _responsable(tenant),
          nomFichier: file!.name,
          contenu: fileBytes!,
          typeContenu: switch (extension) {
            'png' => 'image/png',
            'webp' => 'image/webp',
            'jpg' || 'jpeg' => 'image/jpeg',
            _ => 'application/pdf',
          },
        );
      }
      if (receiptFile != null &&
          receiptBytes != null &&
          receiptBytes!.isNotEmpty) {
        final extension = receiptFile!.extension?.toLowerCase() ?? 'pdf';
        receiptPath = await Supa.televerserDocumentImmobilier(
          proprietaireId: _responsable(tenant),
          nomFichier: receiptFile!.name,
          contenu: receiptBytes!,
          typeContenu: switch (extension) {
            'png' => 'image/png',
            'webp' => 'image/webp',
            'jpg' || 'jpeg' => 'image/jpeg',
            _ => 'application/pdf',
          },
        );
      }
      final value = lireMontant(amount);
      final receivedValue = lireMontant(amountReceived);
      final valeurs = <String, dynamic>{
        'proprietaire_id': _responsable(tenant),
        'locataire_id': tenantId,
        'logement_id': tenant['logement_id'],
        'nature': nature,
        'payeur': payeur,
        'type_contrat': factureTypeContrat,
        if (facturePourEcheance && echeanceId != null)
          'echeance_id': echeanceId,
        'libelle': label.text.trim(),
        'date_limite': due.toIso8601String().split('T').first,
        'montant': value,
        'periode_debut': nature == 'LOYER' || factureTypeContrat
            ? periodeDebut.toIso8601String().split('T').first
            : null,
        'periode_fin': nature == 'LOYER' || factureTypeContrat
            ? periodeFin.toIso8601String().split('T').first
            : null,
        'document_path': path,
        'justificatif_path': receiptPath,
        'montant_recu': receivedValue,
        'date_paiement': receivedValue > 0
            ? receivedDate.toIso8601String().split('T').first
            : null,
        'mode_paiement': receivedMode,
        'observations': receivedValue > 0
            ? 'Versement reçu dans une facture en brouillon'
            : null,
        if (recurrence != 'UNE_FOIS') ...{
          'premiere_occurrence': due.toIso8601String().split('T').first,
          'frequence': recurrence,
          'contrat_id': contratId,
        },
      };
      await Supa.enregistrerBrouillonActionImmobiliere(
        actionId: actionExistante?['id']?.toString(),
        proprietaireId: _responsable(tenant),
        typeAction: recurrence == 'UNE_FOIS'
            ? 'FACTURE_CREER'
            : 'FACTURE_RECURRENTE_CREER',
        titre: 'Créer une facture immobilière',
        details: '${label.text.trim()} · $value FCFA',
        donnees: valeurs,
      );
      factureEnBrouillon = true;
    }

    final ok = await showDialog<bool>(
      barrierDismissible: false,
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refresh) {
          final attendu = lireMontant(amount);
          final recu = lireMontant(amountReceived);
          final facturesLieesOuvertes = tenantId == null
              ? <Map<String, dynamic>>[]
              : _facturesOuvertesLocataire(tenantId);
          final echeancesLocataire = echeancesFacturables(tenantId);
          final factureLieeSelectionnee = facturePourEcheance
              ? factureLieeEcheance(echeanceId)
              : null;
          final factureOuverte = facturePourEcheance
              ? factureLieeSelectionnee != null &&
                        _nombre(factureLieeSelectionnee['montant_restant']) > 0
                    ? factureLieeSelectionnee
                    : null
              : facturesLieesOuvertes.firstOrNull;
          final statutFacture = statutSaisieFactureImmobiliere(attendu, recu);
          final couleurStatut = statutFacture == 'Payé'
              ? const Color(0xFF16A34A)
              : statutFacture == 'Insuffisant'
              ? const Color(0xFFDC2626)
              : const Color(0xFFD97706);
          return AlertDialog(
            title: const Text('Facture destinée à un locataire'),
            content: SizedBox(
              width: 460,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (formError != null) ...[
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          formError!,
                          style: const TextStyle(color: Color(0xFFB42318)),
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                    if (locataireInitial == null)
                      DropdownButtonFormField<String>(
                        initialValue: tenantId,
                        isExpanded: true,
                        isDense: false,
                        itemHeight: null,
                        decoration: const InputDecoration(
                          labelText: 'Locataire',
                        ),
                        items: [
                          for (final e in _locatairesActifs)
                            DropdownMenuItem(
                              value: e['id'].toString(),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 8,
                                ),
                                child: Text(
                                  '${e['prenom']} ${e['nom']}',
                                  softWrap: true,
                                ),
                              ),
                            ),
                        ],
                        onChanged: (v) => refresh(() {
                          tenantId = v;
                          facturePourEcheance = false;
                          echeanceId = null;
                          file = null;
                          fileBytes = null;
                          receiptFile = null;
                          receiptBytes = null;
                          final contrats = _contratsEnCours(v);
                          contratId = contrats.isEmpty
                              ? null
                              : contrats.first['id']?.toString();
                          amountReceived.clear();
                          final ouvertes = _facturesOuvertesLocataire(v);
                          if (ouvertes.isEmpty) {
                            payeur = 'LOCATAIRE';
                            amount.clear();
                            label.clear();
                            nature = 'EAU';
                          } else {
                            final facture = ouvertes.first;
                            payeur =
                                facture['payeur']?.toString() ?? 'LOCATAIRE';
                            final natureFacture = facture['nature']?.toString();
                            if (const {
                              'LOYER',
                              'EAU',
                              'ELECTRICITE',
                              'AUTRE_CHARGE',
                            }.contains(natureFacture)) {
                              nature = natureFacture!;
                            }
                            amount.text = _nombre(
                              facture['montant_restant'],
                            ).toString();
                            label.text =
                                'Sous-facture de ${facture['reference'] ?? 'la facture mère'}';
                            recurrence = 'UNE_FOIS';
                          }
                        }),
                      )
                    else
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Text(
                            'Locataire : ${locatairePreselectionne['prenom'] ?? ''} ${locatairePreselectionne['nom'] ?? ''}'
                                .trim(),
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                    const SizedBox(height: 10),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Facture de contrat'),
                      subtitle: const Text(
                        'Pour un contrat terminé ; sa date de fin servira au renouvellement.',
                      ),
                      value: factureTypeContrat,
                      onChanged:
                          factureOuverte != null ||
                              actionExistante?['type_action'] ==
                                  'FACTURE_RECURRENTE_CREER'
                          ? null
                          : (value) => refresh(() {
                              factureTypeContrat = value == true;
                              if (factureTypeContrat) recurrence = 'UNE_FOIS';
                              formError = null;
                            }),
                    ),
                    DropdownButtonFormField<String>(
                      key: ValueKey(
                        'recurrence:$factureTypeContrat:$nature:${factureOuverte != null}',
                      ),
                      initialValue: recurrence,
                      decoration: const InputDecoration(
                        labelText: 'Récurrence de la facture',
                      ),
                      items:
                          factureTypeContrat ||
                              nature == 'LOYER' ||
                              (factureOuverte != null &&
                                  recurrence == 'UNE_FOIS')
                          ? const [
                              DropdownMenuItem(
                                value: 'UNE_FOIS',
                                child: Text('Une seule fois'),
                              ),
                            ]
                          : const [
                              DropdownMenuItem(
                                value: 'UNE_FOIS',
                                child: Text('Une seule fois'),
                              ),
                              DropdownMenuItem(
                                value: 'MENSUELLE',
                                child: Text('Chaque mois'),
                              ),
                              DropdownMenuItem(
                                value: 'TRIMESTRIELLE',
                                child: Text('Chaque trimestre'),
                              ),
                              DropdownMenuItem(
                                value: 'SEMESTRIELLE',
                                child: Text('Chaque semestre'),
                              ),
                              DropdownMenuItem(
                                value: 'CONTRAT',
                                child: Text('Selon la séquence du contrat'),
                              ),
                            ],
                      onChanged:
                          factureTypeContrat ||
                              actionExistante != null ||
                              nature == 'LOYER' ||
                              factureOuverte != null
                          ? null
                          : (v) => refresh(() => recurrence = v ?? recurrence),
                    ),
                    if (recurrence != 'UNE_FOIS') ...[
                      const SizedBox(height: 10),
                      DropdownButtonFormField<String?>(
                        initialValue: contratId,
                        decoration: const InputDecoration(
                          labelText: 'Contrat de référence',
                        ),
                        items: [
                          for (final c in _contratsEnCours(tenantId))
                            DropdownMenuItem<String?>(
                              value: c['id']?.toString(),
                              child: Text(
                                '${_jour(c['date_debut'])} – ${_jour(c['date_fin'])} · ${c['frequence'] ?? 'Mensuelle'}',
                              ),
                            ),
                        ],
                        onChanged: (v) => refresh(() => contratId = v),
                      ),
                      const SizedBox(height: 5),
                      const Text(
                        'La facture sera créée à chaque occurrence et apparaîtra « En attente » à son échéance. Les occurrences s’arrêtent à la fin du contrat ou au départ du locataire.',
                        style: TextStyle(
                          fontSize: 12,
                          color: Color(0xFF6B7280),
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    ChoixPayeurFacture(
                      valeur: payeur,
                      onChanged: saving
                          ? null
                          : (value) => refresh(() => payeur = value),
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      initialValue: nature,
                      decoration: const InputDecoration(labelText: 'Nature'),
                      items: const [
                        DropdownMenuItem(
                          value: 'LOYER',
                          child: Text('Paiement partiel du loyer'),
                        ),
                        DropdownMenuItem(value: 'EAU', child: Text('Eau')),
                        DropdownMenuItem(
                          value: 'ELECTRICITE',
                          child: Text('Électricité'),
                        ),
                        DropdownMenuItem(
                          value: 'AUTRE_CHARGE',
                          child: Text('Autres frais'),
                        ),
                      ],
                      onChanged: factureOuverte != null
                          ? null
                          : (v) => refresh(() {
                              nature = v ?? nature;
                              if (nature == 'LOYER') recurrence = 'UNE_FOIS';
                            }),
                    ),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Paiement d’une échéance'),
                      subtitle: Text(
                        echeancesLocataire.isEmpty
                            ? 'Aucune échéance en cours ou en retard à associer.'
                            : 'Associer cette facture à une échéance de loyer existante.',
                      ),
                      value: facturePourEcheance,
                      onChanged:
                          echeancesLocataire.isEmpty ||
                              recurrence != 'UNE_FOIS' ||
                              factureTypeContrat
                          ? null
                          : (value) => refresh(() {
                              facturePourEcheance = value == true;
                              echeanceId = value == true
                                  ? echeancesLocataire.first['id']?.toString()
                                  : null;
                              if (value == true) {
                                final echeance = echeancesLocataire.first;
                                final factureLiee = factureLieeEcheance(
                                  echeanceId,
                                );
                                nature = 'LOYER';
                                recurrence = 'UNE_FOIS';
                                amount.text = _nombre(
                                  echeance['montant_attendu'],
                                ).toString();
                                amountReceived.text = factureLiee == null
                                    ? ''
                                    : _nombre(
                                        factureLiee['montant_restant'],
                                      ).toString();
                                due = _date(echeance['date_limite']) ?? due;
                                periodeDebut =
                                    _date(echeance['periode_debut']) ??
                                    periodeDebut;
                                periodeFin =
                                    _date(echeance['periode_fin']) ??
                                    periodeFin;
                                label.text =
                                    'Loyer du ${_jour(echeance['periode_debut'])} au ${_jour(echeance['periode_fin'])}';
                              }
                              formError = null;
                            }),
                    ),
                    if (facturePourEcheance &&
                        echeancesLocataire.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      DropdownButtonFormField<String>(
                        key: ValueKey('echeance-facture:$tenantId:$echeanceId'),
                        initialValue: echeanceId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Échéance à facturer ou régler',
                        ),
                        items: [
                          for (final echeance in echeancesLocataire)
                            DropdownMenuItem(
                              value: echeance['id']?.toString(),
                              child: Text(
                                '${_jour(echeance['date_limite'])} · ${_montant(echeance['montant_attendu'])} FCFA · ${echeance['statut'] == 'ECHEC'
                                    ? 'Échec'
                                    : echeance['statut'] == 'RETARD'
                                    ? 'En retard (${_nombre(echeance['jours_retard'])} j)'
                                    : echeance['statut'] == 'PARTIELLE'
                                    ? 'Partielle'
                                    : 'En cours'}',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (value) => refresh(() {
                          echeanceId = value;
                          final echeance = _chercher(
                            echeancesLocataire,
                            (e) => e['id']?.toString() == value,
                          );
                          if (echeance == null) return;
                          final factureLiee = factureLieeEcheance(value);
                          amount.text = _nombre(
                            echeance['montant_attendu'],
                          ).toString();
                          amountReceived.text = factureLiee == null
                              ? ''
                              : _nombre(
                                  factureLiee['montant_restant'],
                                ).toString();
                          due = _date(echeance['date_limite']) ?? due;
                          periodeDebut =
                              _date(echeance['periode_debut']) ?? periodeDebut;
                          periodeFin =
                              _date(echeance['periode_fin']) ?? periodeFin;
                          label.text =
                              'Loyer du ${_jour(echeance['periode_debut'])} au ${_jour(echeance['periode_fin'])}';
                        }),
                      ),
                      if (_chercher(
                            echeancesLocataire,
                            (e) => e['id']?.toString() == echeanceId,
                          )
                          case final echeanceSelectionnee?)
                        Container(
                          width: double.infinity,
                          margin: const EdgeInsets.only(top: 8),
                          padding: const EdgeInsets.all(11),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF0FDF4),
                            border: Border.all(color: const Color(0xFFBBF7D0)),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Échéance du ${_jour(echeanceSelectionnee['date_limite'])}',
                                style: const TextStyle(
                                  color: Color(0xFF166534),
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                'Montant attendu : ${_montant(echeanceSelectionnee['montant_attendu'])} FCFA · reste ${_montant(echeanceSelectionnee['montant_restant'])} FCFA',
                              ),
                              Text(
                                'Statut : ${echeanceSelectionnee['statut'] == 'ECHEC'
                                    ? 'Échec · ${_nombre(echeanceSelectionnee['jours_retard'])} j'
                                    : echeanceSelectionnee['statut'] == 'RETARD'
                                    ? 'En retard (${_nombre(echeanceSelectionnee['jours_retard'])} j)'
                                    : echeanceSelectionnee['statut'] == 'PARTIELLE'
                                    ? 'Partielle'
                                    : 'En cours'}',
                              ),
                              if (factureLieeEcheance(echeanceId) != null)
                                const Text(
                                  'La facture existe déjà : le montant reçu sera enregistré sur celle-ci.',
                                  style: TextStyle(fontSize: 12),
                                ),
                            ],
                          ),
                        ),
                    ],
                    if (factureOuverte != null) ...[
                      const SizedBox(height: 10),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(11),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFF1F2),
                          border: Border.all(color: const Color(0xFFFECACA)),
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Facture ouverte à régler : ${factureOuverte['reference'] ?? 'Référence indisponible'}',
                              style: const TextStyle(
                                color: Color(0xFFB42318),
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              'Solde ouvert : ${_montant(factureOuverte['montant_restant'])} FCFA',
                              style: const TextStyle(
                                color: Color(0xFFDC2626),
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                            const SizedBox(height: 3),
                            const Text(
                              'Chaque versement crée une sous-facture payée liée à la facture mère. Le solde de la mère reste ouvert jusqu’au règlement total.',
                              style: TextStyle(
                                color: Color(0xFF7F1D1D),
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    if ((nature == 'LOYER' || factureTypeContrat) &&
                        factureOuverte == null &&
                        !facturePourEcheance) ...[
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          factureTypeContrat
                              ? 'Période de la facture de contrat'
                              : 'Période couverte par le paiement partiel',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      Wrap(
                        spacing: 4,
                        children: [
                          TextButton.icon(
                            onPressed: () async {
                              final chosen = await showDatePicker(
                                context: dialogContext,
                                initialDate: periodeDebut,
                                firstDate: DateTime(2000),
                                lastDate: periodeFin,
                              );
                              if (chosen != null) {
                                refresh(() => periodeDebut = chosen);
                              }
                            },
                            icon: const Icon(Icons.event, size: 16),
                            label: Text('Début : ${_jour(periodeDebut)}'),
                          ),
                          TextButton.icon(
                            onPressed: () async {
                              final chosen = await showDatePicker(
                                context: dialogContext,
                                initialDate: periodeFin,
                                firstDate: periodeDebut,
                                lastDate: DateTime(DateTime.now().year + 20),
                              );
                              if (chosen != null) {
                                refresh(() => periodeFin = chosen);
                              }
                            },
                            icon: const Icon(Icons.event, size: 16),
                            label: Text('Fin : ${_jour(periodeFin)}'),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 10),
                    _champ(label, 'Libellé de la facture'),
                    const SizedBox(height: 10),
                    if (recurrence == 'UNE_FOIS')
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: amount,
                              readOnly:
                                  factureOuverte != null || facturePourEcheance,
                              keyboardType: TextInputType.number,
                              onChanged: (_) => refresh(() => formError = null),
                              decoration: const InputDecoration(
                                labelText: 'Montant attendu (FCFA)',
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          _badge(statutFacture, couleurStatut),
                        ],
                      )
                    else
                      _champ(amount, 'Montant (FCFA)', nombre: true),
                    if (recurrence == 'UNE_FOIS') ...[
                      const SizedBox(height: 10),
                      TextField(
                        controller: amountReceived,
                        keyboardType: TextInputType.number,
                        onChanged: (_) => refresh(() => formError = null),
                        decoration: InputDecoration(
                          labelText: 'Montant reçu (FCFA)',
                          helperText: factureOuverte == null
                              ? 'Facultatif. Laissez vide si aucun paiement n’a été reçu.'
                              : 'Versement requis pour la facture ouverte.',
                          border: const OutlineInputBorder(),
                        ),
                      ),
                      if (factureOuverte != null && recu > attendu)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            'Surplus : ${_montant(recu - attendu)} FCFA. Une facture Autre frais payée sera créée.',
                            style: const TextStyle(
                              color: Color(0xFF697386),
                              fontSize: 12,
                            ),
                          ),
                        ),
                      if (recu > 0) ...[
                        const SizedBox(height: 8),
                        DropdownButtonFormField<String>(
                          initialValue: receivedMode,
                          decoration: const InputDecoration(
                            labelText: 'Mode de paiement reçu',
                            border: OutlineInputBorder(),
                          ),
                          items: const [
                            DropdownMenuItem(
                              value: 'ESPECE',
                              child: Text('Espèces'),
                            ),
                            DropdownMenuItem(
                              value: 'MOMO',
                              child: Text('MoMo'),
                            ),
                          ],
                          onChanged: (value) => refresh(
                            () => receivedMode = value ?? receivedMode,
                          ),
                        ),
                        TextButton.icon(
                          onPressed: () async {
                            final chosen = await showDatePicker(
                              context: dialogContext,
                              initialDate: receivedDate,
                              firstDate: DateTime(2000),
                              lastDate: DateTime(DateTime.now().year + 5),
                            );
                            if (chosen != null) {
                              refresh(() => receivedDate = chosen);
                            }
                          },
                          icon: const Icon(Icons.payments_outlined, size: 16),
                          label: Text('Reçu le : ${_jour(receivedDate)}'),
                        ),
                        TextButton.icon(
                          onPressed: () async {
                            final selection = await FilePicker.pickFiles(
                              type: FileType.custom,
                              allowedExtensions: const [
                                'pdf',
                                'jpg',
                                'jpeg',
                                'png',
                                'webp',
                              ],
                            );
                            if (selection.isNotEmpty) {
                              final selectedFile = selection.first;
                              final bytes = await selectedFile.readAsBytes();
                              refresh(() {
                                receiptFile = selectedFile;
                                receiptBytes = bytes;
                              });
                            }
                          },
                          icon: const Icon(Icons.receipt_long_outlined),
                          label: Text(
                            receiptFile?.name ?? 'Joindre le reçu (facultatif)',
                          ),
                        ),
                      ],
                    ],
                    if (factureOuverte == null) ...[
                      const SizedBox(height: 8),
                      TextButton.icon(
                        onPressed: () async {
                          final selection = await FilePicker.pickFiles(
                            type: FileType.custom,
                            allowedExtensions: const [
                              'pdf',
                              'jpg',
                              'jpeg',
                              'png',
                              'webp',
                            ],
                          );
                          if (selection.isNotEmpty) {
                            final selectedFile = selection.first;
                            final bytes = await selectedFile.readAsBytes();
                            refresh(() {
                              file = selectedFile;
                              fileBytes = bytes;
                            });
                          }
                        },
                        icon: const Icon(Icons.attach_file),
                        label: Text(
                          file?.name ?? 'Joindre le document de facture',
                        ),
                      ),
                      if (!facturePourEcheance)
                        TextButton.icon(
                          onPressed: () async {
                            final chosen = await showDatePicker(
                              context: dialogContext,
                              initialDate: due,
                              firstDate: DateTime(2000),
                              lastDate: DateTime(DateTime.now().year + 5),
                            );
                            if (chosen != null) refresh(() => due = chosen);
                          },
                          icon: const Icon(Icons.event),
                          label: Text('Date d’échéance : ${_jour(due)}'),
                        ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: saving
                    ? null
                    : () => Navigator.pop(dialogContext, false),
                child: const Text('ANNULER'),
              ),
              OutlinedButton.icon(
                onPressed: saving
                    ? null
                    : () => _soumettreFormulaireDialogue(
                        dialogContext: dialogContext,
                        refresh: refresh,
                        setSaving: (value) => saving = value,
                        setError: (value) => formError = value,
                        operation: 'Enregistrement du brouillon impossible',
                        action: enregistrerFactureBrouillon,
                      ),
                icon: const Icon(Icons.save_outlined),
                label: const Text('BROUILLON'),
              ),
              FilledButton(
                onPressed: saving
                    ? null
                    : () async {
                        if (label.text.trim().isEmpty || attendu <= 0) {
                          refresh(
                            () => formError =
                                'Renseignez le libellé et un montant attendu supérieur à zéro.',
                          );
                          return;
                        }
                        if (factureOuverte == null && recu > attendu) {
                          refresh(
                            () => formError =
                                'Le montant reçu ne peut pas dépasser le montant attendu.',
                          );
                          return;
                        }
                        if (facturePourEcheance &&
                            factureOuverte != null &&
                            recu > _nombre(factureOuverte['montant_restant'])) {
                          refresh(
                            () => formError =
                                'Le montant reçu dépasse le solde de cette échéance.',
                          );
                          return;
                        }
                        if (factureOuverte != null && recu <= 0) {
                          refresh(
                            () => formError = facturePourEcheance
                                ? 'Saisissez le montant reçu pour régler la facture de cette échéance.'
                                : 'Saisissez un versement pour créer la sous-facture.',
                          );
                          return;
                        }
                        await _soumettreFormulaireDialogue(
                          dialogContext: dialogContext,
                          refresh: refresh,
                          setSaving: (value) => saving = value,
                          setError: (value) => formError = value,
                          operation: 'Enregistrement impossible',
                          action: enregistrerFacture,
                        );
                      },
                child: Text(
                  facturePourEcheance && factureOuverte != null
                      ? 'ENREGISTRER LE RÈGLEMENT'
                      : 'ENREGISTRER',
                ),
              ),
            ],
          );
        },
      ),
    );
    if (ok == true && mounted) {
      await _charger(afficherChargement: false);
      if (factureEnBrouillon) {
        _message('Brouillon de facture enregistré.');
      } else if (mounted && !_gestionnaire) {
        _message('Facture et règlement enregistrés.');
      }
    }
    label.dispose();
    amount.dispose();
    amountReceived.dispose();
  }

  Future<void> _nouvelleDepense() async {
    if (!_peutCreerDossierLocatif || _proprietaireId == null) return;
    final description = TextEditingController();
    final amount = TextEditingController();
    final reference = TextEditingController();
    String category = 'PLOMBERIE';
    String mode = 'ESPECE';
    String? buildingId;
    String? emplacement;
    DateTime date = DateTime.now();
    final suffixeReference = Uuid().v4().replaceAll('-', '').substring(0, 6);
    String referencePour(DateTime value) =>
        'D-${(value.year % 100).toString().padLeft(2, '0')}'
        '${value.month.toString().padLeft(2, '0')}'
        '${value.day.toString().padLeft(2, '0')}-${suffixeReference.toUpperCase()}';
    reference.text = referencePour(date);
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refresh) => AlertDialog(
          title: Text(
            _gestionnaire
                ? 'Soumettre une dépense immobilière'
                : 'Nouvelle dépense immobilière',
          ),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _champ(
                    description,
                    'Description',
                    lignes: 4,
                    longueurMax: 200,
                  ),
                  const SizedBox(height: 10),
                  _champ(amount, 'Montant (FCFA)', nombre: true),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: category,
                    decoration: const InputDecoration(labelText: 'Catégorie'),
                    items: const [
                      DropdownMenuItem(
                        value: 'PLOMBERIE',
                        child: Text('Réparation plomberie'),
                      ),
                      DropdownMenuItem(
                        value: 'ELECTRICITE',
                        child: Text('Électricien'),
                      ),
                      DropdownMenuItem(
                        value: 'PEINTURE',
                        child: Text('Peintre'),
                      ),
                      DropdownMenuItem(
                        value: 'CARRELAGE',
                        child: Text('Carreleur'),
                      ),
                      DropdownMenuItem(
                        value: 'ETANCHEITE',
                        child: Text('Étanchéité'),
                      ),
                      DropdownMenuItem(value: 'AUTRE', child: Text('Autre')),
                    ],
                    onChanged: (v) => refresh(() => category = v ?? category),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String?>(
                    initialValue: buildingId,
                    decoration: const InputDecoration(
                      labelText: 'Immeuble (optionnel)',
                    ),
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('Tous les immeubles'),
                      ),
                      for (final e in _immeubles)
                        DropdownMenuItem<String?>(
                          value: e['id'].toString(),
                          child: Text(e['nom'].toString()),
                        ),
                    ],
                    onChanged: (v) => refresh(() {
                      buildingId = v;
                      emplacement = null;
                    }),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String?>(
                    key: ValueKey('depense-logement-${buildingId ?? 'tous'}'),
                    initialValue: emplacement,
                    decoration: const InputDecoration(
                      labelText: 'Logement (optionnel)',
                    ),
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('Tous les logements'),
                      ),
                      for (final zone in _emplacementsDepense.entries)
                        DropdownMenuItem<String?>(
                          value: zone.key,
                          child: Text(zone.value),
                        ),
                      for (final e in _logements.where(
                        (e) =>
                            buildingId == null ||
                            e['immeuble_id']?.toString() == buildingId,
                      ))
                        DropdownMenuItem<String?>(
                          value: e['id'].toString(),
                          child: Text(e['reference'].toString()),
                        ),
                    ],
                    onChanged: (v) => refresh(() => emplacement = v),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: mode,
                    decoration: const InputDecoration(
                      labelText: 'Mode de paiement',
                    ),
                    items: const [
                      DropdownMenuItem(value: 'ESPECE', child: Text('Espèces')),
                      DropdownMenuItem(
                        value: 'MOMO',
                        child: Text('Mobile Money'),
                      ),
                    ],
                    onChanged: (v) => refresh(() => mode = v ?? mode),
                  ),
                  const SizedBox(height: 8),
                  TextButton.icon(
                    onPressed: () async {
                      final value = await showDatePicker(
                        context: dialogContext,
                        initialDate: date,
                        firstDate: DateTime(2000),
                        lastDate: DateTime(DateTime.now().year + 5),
                      );
                      if (value != null) {
                        refresh(() {
                          date = value;
                          reference.text = referencePour(value);
                        });
                      }
                    },
                    icon: const Icon(Icons.calendar_month),
                    label: Text('Date : ${_jour(date)}'),
                  ),
                  _champ(reference, 'Référence générée', lectureSeule: true),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('ANNULER'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('ENREGISTRER'),
            ),
          ],
        ),
      ),
    );
    final value = int.tryParse(amount.text.replaceAll(RegExp(r'[^0-9]'), ''));
    if (ok == true &&
        value != null &&
        value > 0 &&
        description.text.trim().isNotEmpty) {
      final zone = _emplacementsDepense[emplacement];
      final unitId = zone == null ? emplacement : null;
      final observations = zone == null ? null : 'Emplacement : $zone';
      if (_gestionnaire) {
        await _executerAction(
          () => Supa.soumettreDepenseImmobiliere(
            cleOperation: const Uuid().v4(),
            proprietaireId: buildingId == null
                ? _proprietaireId!
                : _responsable(
                    _immeubles.where((i) => i['id'] == buildingId).firstOrNull,
                  ),
            immeubleId: buildingId,
            logementId: unitId,
            categorie: category,
            description: description.text.trim(),
            montant: value,
            dateDepense: date,
            modePaiement: mode,
            referenceTransaction: reference.text.trim(),
            observations: observations,
          ),
          'Dépense soumise au propriétaire pour validation.',
        );
      } else {
        await _executerAction(
          () => Supa.enregistrerDepenseImmobiliere(
            cleOperation: const Uuid().v4(),
            proprietaireId: buildingId == null
                ? _proprietaireId!
                : _responsable(
                    _immeubles.where((i) => i['id'] == buildingId).firstOrNull,
                  ),
            immeubleId: buildingId,
            logementId: unitId,
            categorie: category,
            description: description.text.trim(),
            montant: value,
            dateDepense: date,
            modePaiement: mode,
            referenceTransaction: reference.text.trim(),
            observations: observations,
          ),
          'Dépense enregistrée dans la trésorerie.',
        );
      }
    }
    description.dispose();
    amount.dispose();
    reference.dispose();
  }

  Future<void> _executerAction(
    Future<Object?> Function() action,
    String succes,
  ) async {
    if (_enregistrement) return;
    setState(() => _enregistrement = true);
    try {
      await action();
      if (!mounted) return;
      await _charger(afficherChargement: false);
      if (mounted) {
        _message(
          _gestionnaire
              ? 'Demande soumise au propriétaire, en attente de validation.'
              : succes,
        );
      }
    } catch (error) {
      if (mounted) _message('Opération impossible : ${texteErreur(error)}');
    } finally {
      if (mounted) setState(() => _enregistrement = false);
    }
  }

  Future<void> _soumettreFormulaireDialogue({
    required BuildContext dialogContext,
    required StateSetter refresh,
    required Future<void> Function() action,
    required ValueChanged<bool> setSaving,
    required ValueChanged<String?> setError,
    String operation = 'Enregistrement impossible',
  }) async {
    refresh(() {
      setSaving(true);
      setError(null);
    });
    try {
      await action();
      if (dialogContext.mounted) Navigator.pop(dialogContext, true);
      if (_gestionnaire) {
        _message('Demande soumise au propriétaire, en attente de validation.');
      }
    } catch (error) {
      refresh(() {
        setSaving(false);
        setError('$operation : ${texteErreur(error)}');
      });
    }
  }

  void _message(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  void _messageResultatAction(String succes) {
    _message(
      _gestionnaire
          ? 'Demande soumise au propriétaire, en attente de validation.'
          : succes,
    );
  }
}
