import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:divina_shopping/app.dart';
import 'justificatif_paiement.dart';
import 'push_service.dart';
import 'heure_cameroun.dart';

class ArticleStockInfo {
  const ArticleStockInfo({
    required this.produit,
    required this.fournisseurId,
    required this.dateCreation,
    required this.nombrePhotos,
  });

  final Produit produit;
  final String? fournisseurId;
  final DateTime? dateCreation;
  final int nombrePhotos;
}

class ArticleScanVente {
  const ArticleScanVente({required this.produit, required this.archive});

  final Produit produit;
  final bool archive;
}

class Supa {
  static final client = Supabase.instance.client;
  static int _numeroSuiviReception = 0;
  static final Map<String, ({String url, DateTime expireLe})>
  _urlsImagesSignees = {};
  static final Map<String, Future<String>> _urlImageEnCours = {};

  static void _viderCacheUrlImage() {
    _urlsImagesSignees.clear();
    _urlImageEnCours.clear();
  }

  /// Wrapper pour les RPC calls avec error handling uniforme
  static Future<dynamic> _rpcSafe(
    String functionName, {
    Map<String, dynamic>? params,
  }) async {
    try {
      return await client.rpc(functionName, params: params);
    } catch (e) {
      throw StateError('Erreur RPC $functionName: $e');
    }
  }

  static Future<void> connecter(String email, String motDePasse) async {
    _viderCacheUrlImage();
    await client.auth.signInWithPassword(
      email: email.trim(),
      password: motDePasse,
    );
    _viderCacheUrlImage();
  }

  static Future<void> demanderLienReinitialisation(String email) =>
      client.auth.resetPasswordForEmail(email.trim().toLowerCase());

  static Future<String> _codeLienPublic(String type, String cible) async {
    final result = await client.rpc(
      'creer_lien_public_court',
      params: {'p_type_lien': type, 'p_cible': cible},
    );
    if (result is! String || !RegExp(r'^[A-Za-z0-9]{8}$').hasMatch(result)) {
      throw const FormatException('Code de lien public invalide.');
    }
    return result;
  }

  static Future<String> lienPartageCourt(String type, String cible) =>
      _codeLienPublic(type, cible);

  static Future<String> resoudreLienPartageCourt(
    String type,
    String code,
  ) async {
    if (RegExp(
      r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
    ).hasMatch(code)) {
      return code;
    }
    final result = await client.rpc(
      'resoudre_lien_partage_court',
      params: {'p_type_lien': type, 'p_code': code},
    );
    if (result is! String ||
        !RegExp(
          r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
        ).hasMatch(result)) {
      throw const FormatException('Identifiant de partage invalide.');
    }
    return result;
  }

  static Future<dynamic> _raccourcirLiensAffiliation(dynamic value) async {
    if (value is List) {
      final resultat = <dynamic>[];
      for (final item in value) {
        resultat.add(await _raccourcirLiensAffiliation(item));
      }
      return resultat;
    }
    if (value is! Map) return value;
    final resultat = Map<String, dynamic>.from(value);
    final jetonAcces = resultat['jeton_acces'];
    if (jetonAcces is String &&
        RegExp(r'^[0-9a-f]{64}$').hasMatch(jetonAcces)) {
      resultat['jeton_acces'] = await _codeLienPublic('commission', jetonAcces);
    }
    final jetonPublic = resultat['jeton_public'];
    if (jetonPublic is String &&
        RegExp(r'^[0-9a-f]{64}$').hasMatch(jetonPublic)) {
      resultat['jeton_public'] = await _codeLienPublic('recu', jetonPublic);
    }
    for (final entry in resultat.entries.toList()) {
      if (entry.value is Map || entry.value is List) {
        resultat[entry.key] = await _raccourcirLiensAffiliation(entry.value);
      }
    }
    return resultat;
  }

  static Future<Map<String, dynamic>> preparerRecuPublic(
    String commandeId,
  ) async {
    final result = await client.rpc(
      'preparer_recu_public',
      params: {'p_commande_id': commandeId},
    );
    if (result is! Map ||
        result['jeton'] is! String ||
        result['telephone'] is! String) {
      throw const FormatException('Données du reçu public invalides.');
    }
    final donnees = Map<String, dynamic>.from(result);
    donnees['jeton'] = await _codeLienPublic(
      'recu',
      donnees['jeton'] as String,
    );
    return donnees;
  }

  static Future<Set<String>> commandesAvecRecuDisponible() async {
    final lignes = await _lirePages((debut, fin) async {
      final result = await client
          .rpc('commandes_avec_recu_disponible')
          .range(debut, fin);
      return List<Map<String, dynamic>>.from(result);
    });
    return lignes.map((ligne) {
      final id = ligne['commande_id'];
      if (id is! String || id.isEmpty) {
        throw const FormatException('Commande de reçu invalide.');
      }
      return id;
    }).toSet();
  }

  static Future<void> revoquerRecuPublic(String publiciteId) async {
    await client.rpc(
      'revoquer_recu_public',
      params: {'p_publicite_id': publiciteId},
    );
  }

  static Future<Map<String, dynamic>?> getLienPubliciteRecu(
    String publiciteId,
  ) async {
    final result = await client.rpc(
      'get_lien_publicite_recu',
      params: {'p_publicite_id': publiciteId},
    );
    if (result == null) return null;
    final donnees = Map<String, dynamic>.from(result as Map);
    final jeton = donnees['jeton'];
    if (jeton is String)
      donnees['jeton'] = await _codeLienPublic('recu', jeton);
    return donnees;
  }

  static Future<Map<String, dynamic>> preparerPubliciteManuelle(
    String publiciteId,
  ) async {
    final result = await client.rpc(
      'preparer_publicite_manuelle',
      params: {'p_publicite_id': publiciteId},
    );
    final donnees = Map<String, dynamic>.from(result as Map);
    final jeton = donnees['jeton'];
    if (jeton is String)
      donnees['jeton'] = await _codeLienPublic('recu', jeton);
    return donnees;
  }

  static Future<Map<String, dynamic>> requeteRecuPublic(
    Map<String, dynamic> body,
  ) async {
    try {
      final response = await client.functions.invoke('recu-public', body: body);
      if (response.data is! Map) {
        throw const FormatException('Réponse du reçu public invalide.');
      }
      return Map<String, dynamic>.from(response.data as Map);
    } on FunctionException catch (error) {
      final details = error.details;
      if (details is Map && details['error'] is String) {
        throw StateError(details['error'] as String);
      }
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> requeteAffiliationPublic(
    Map<String, dynamic> body,
  ) async {
    try {
      final response = await client.functions.invoke(
        'affiliation-public',
        body: body,
      );
      if (response.data is! Map) {
        throw const FormatException('Réponse d’affiliation invalide.');
      }
      return Map<String, dynamic>.from(response.data as Map);
    } on FunctionException catch (error) {
      final details = error.details;
      if (details is Map && details['error'] is String) {
        throw StateError(details['error'] as String);
      }
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> getConfigurationAffiliation() async {
    final result = await client.rpc('get_configuration_affiliation');
    if (result is! Map) {
      throw const FormatException('Configuration d’affiliation invalide.');
    }
    return Map<String, dynamic>.from(result);
  }

  static Future<void> definirConfigurationAffiliation({
    required bool actif,
    required double taux,
  }) async {
    await client.rpc(
      'definir_configuration_affiliation',
      params: {'p_actif': actif, 'p_taux': taux},
    );
  }

  static Future<String> creerInvitationAffiliationPublicite(
    String publiciteId,
  ) async {
    final result = await client.rpc(
      'creer_invitation_affiliation_publicite',
      params: {'p_publicite_id': publiciteId},
    );
    if (result is! Map || result['jeton'] is! String) {
      throw const FormatException('Invitation d’affiliation invalide.');
    }
    return _codeLienPublic('affiliation', result['jeton'] as String);
  }

  static Future<List<Map<String, dynamic>>> getAffiliationsPublicite(
    String publiciteId,
  ) async {
    final result = await client.rpc(
      'lister_affiliations_publicite',
      params: {'p_publicite_id': publiciteId},
    );
    if (result is! List) {
      throw const FormatException('Liste des affiliés invalide.');
    }
    return [
      for (final item in result)
        (await _raccourcirLiensAffiliation(item)) as Map<String, dynamic>,
    ];
  }

  static Future<Map<String, Map<String, dynamic>>>
  getCommissionsCommandesPublicite(String publiciteId) async {
    final result = await client.rpc(
      'lister_commissions_commandes_publicite',
      params: {'p_publicite_id': publiciteId},
    );
    if (result is! List) {
      throw const FormatException('Commissions des commandes invalides.');
    }
    final resultat = <String, Map<String, dynamic>>{};
    for (final item in result) {
      if (item is Map && item['commande_id'] is String) {
        resultat[item['commande_id'] as String] =
            (await _raccourcirLiensAffiliation(item)) as Map<String, dynamic>;
      }
    }
    return resultat;
  }

  static Future<Map<String, Map<String, dynamic>>>
  getCommissionsCommandesVente() async {
    final result = await client.rpc('lister_commissions_commandes_vente');
    if (result is! List) {
      throw const FormatException('Commissions des commandes invalides.');
    }
    final resultat = <String, Map<String, dynamic>>{};
    for (final item in result) {
      if (item is Map && item['commande_id'] is String) {
        resultat[item['commande_id'] as String] =
            (await _raccourcirLiensAffiliation(item)) as Map<String, dynamic>;
      }
    }
    return resultat;
  }

  static Future<Map<String, dynamic>> payerCommissionAffiliation({
    required String affiliationId,
    required String modeRetrait,
    required int montant,
  }) async {
    final result = await client.rpc(
      'payer_commission_affiliation',
      params: {
        'p_affiliation_id': affiliationId,
        'p_mode_retrait': modeRetrait,
        'p_montant': montant,
      },
    );
    if (result is! Map) {
      throw const FormatException('Règlement de commission invalide.');
    }
    return Map<String, dynamic>.from(result);
  }

  static Future<({String partageId, String code})>
  creerLienCataloguePublic() async {
    final result = await requeteCataloguePublic({'action': 'creer_lien'});
    final partageId = result['partage_id'];
    final code = result['code'];
    if (partageId is! String || code is! String) {
      throw const FormatException('Lien de catalogue incomplet.');
    }
    return (partageId: partageId, code: code);
  }

  static Future<Map<String, dynamic>> requeteCataloguePublic(
    Map<String, dynamic> body,
  ) async {
    try {
      final response = await client.functions.invoke(
        'catalogue-public-editor',
        body: body,
      );
      if (response.data is! Map) {
        throw const FormatException('Réponse du catalogue invalide.');
      }
      return Map<String, dynamic>.from(response.data as Map);
    } on FunctionException catch (error) {
      final details = error.details;
      if (details is Map && details['error'] is String) {
        throw StateError(details['error'] as String);
      }
      rethrow;
    }
  }

  static Future<String> creerLienReinitialisationEmploye(
    String employeId,
  ) async {
    final response = await client.functions.invoke(
      'generate-employee-reset-link',
      body: {'employe_id': employeId},
    );
    final body = Map<String, dynamic>.from(response.data as Map);
    final lien = body['action_link'];
    if (lien is! String || lien.isEmpty) {
      throw StateError('Le lien de réinitialisation est invalide.');
    }

    return lien;
  }

  static Future<void> envoyerLienReinitialisationEmploye(
    String employeId,
  ) async {
    final response = await client.functions.invoke(
      'generate-employee-reset-link',
      body: {'employe_id': employeId, 'mode': 'email'},
    );
    if (response.data is! Map || response.data['sent'] != true) {
      throw StateError('La confirmation d’envoi est invalide.');
    }
  }

  static Future<void> deconnecter() async {
    _viderCacheUrlImage();
    await PushService.desactiver();
    await client.auth.signOut();
  }

  static Future<Map<String, dynamic>> getFormatEtiquettes({
    String? groupeId,
  }) async {
    try {
      final result = await client.rpc(
        'get_format_etiquettes_groupe',
        params: {'p_groupe_id': groupeId},
      );
      return Map<String, dynamic>.from(result as Map);
    } catch (e) {
      throw StateError('Erreur lors de la récupération du format: $e');
    }
  }

  static Future<void> enregistrerFormatEtiquettes({
    required double? largeurMm,
    required double? hauteurMm,
    String? groupeId,
  }) async {
    try {
      await client.rpc(
        'enregistrer_format_etiquettes_groupe',
        params: {
          'p_largeur_mm': largeurMm,
          'p_hauteur_mm': hauteurMm,
          'p_groupe_id': groupeId,
        },
      );
    } catch (e) {
      throw StateError('Erreur lors de l\'enregistrement du format: $e');
    }
  }

  static bool get motDePasseInitialAConfigurer =>
      client.auth.currentUser?.userMetadata?['password_set'] != true;

  static Future<void> configurerMotDePasse(String motDePasse) async {
    final user = client.auth.currentUser;
    if (user == null) {
      throw StateError('Aucune session Supabase active.');
    }
    final metadata = Map<String, dynamic>.from(user.userMetadata ?? {});
    metadata['password_set'] = true;
    await client.auth.updateUser(
      UserAttributes(password: motDePasse, data: metadata),
    );
  }

  // ===== ARTICLES = PRODUITS =====
  static Future<List<ArticleStockInfo>> getArticlesStock({
    required bool archives,
  }) async {
    final lignes = await _lirePages((debut, fin) async {
      final result = await client
          .rpc('get_articles_stock', params: {'p_archives': archives})
          .order('created_at', ascending: false)
          .order('code', ascending: true)
          .range(debut, fin);
      return List<Map<String, dynamic>>.from(result);
    });
    return lignes.map((ligne) {
      final date = ligne['created_at']?.toString();
      return ArticleStockInfo(
        produit: Produit(
          ligne['code'].toString(),
          ligne['nom'].toString(),
          (ligne['prix_vente'] as num).toInt(),
          (ligne['quantite'] as num).toInt(),
          (ligne['categorie'] ?? '').toString(),
          (ligne['prix_achat'] as num?)?.toInt() ?? 0,
          imageUrl: ligne['image_url']?.toString(),
          prixAchatUsd: (ligne['prix_achat_usd'] as num?)?.toDouble(),
          localisationFournisseur: ligne['fournisseur_localisation']
              ?.toString(),
          fournisseur: ligne['fournisseur_nom']?.toString(),
        ),
        fournisseurId: ligne['fournisseur_id']?.toString(),
        dateCreation: date == null ? null : DateTime.parse(date).toLocal(),
        nombrePhotos: (ligne['nombre_photos'] as num).toInt(),
      );
    }).toList();
  }

  static Future<void> restaurerArticle(String code) async {
    await client.rpc('restaurer_article', params: {'p_code': code});
  }

  static Future<void> supprimerArticleDefinitivement(String code) async {
    await client.rpc(
      'supprimer_article_definitivement',
      params: {'p_code': code},
    );
  }

  static Future<List<Produit>> getArticles() async {
    final res = await client
        .rpc('get_articles_localisation')
        .order('created_at', ascending: false)
        .order('code', ascending: true);
    return (res as List)
        .map((e) => _produitCatalogue(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  static Produit _produitCatalogue(Map<String, dynamic> ligne) => Produit(
    ligne['code'].toString(),
    ligne['nom'].toString(),
    (ligne['prix_vente'] as num).toInt(),
    (ligne['quantite'] as num).toInt(),
    (ligne['categorie'] ?? '').toString(),
    ((ligne['prix_achat'] as num?)?.toInt() ?? 0),
    imageUrl: ligne['image_url']?.toString(),
    prixAchatUsd: (ligne['prix_achat_usd'] as num?)?.toDouble(),
    localisationFournisseur: ligne['fournisseur_localisation']?.toString(),
    fournisseur: ligne['fournisseur_nom']?.toString(),
  );

  static Future<Produit?> rechercherArticleParCode(String code) async {
    final lignes = await client
        .rpc('get_articles_localisation')
        .eq('code', code.trim());
    if (lignes is! List || lignes.length > 1) {
      throw const FormatException('Réponse de recherche article invalide.');
    }
    if (lignes.isEmpty) return null;
    final ligne = lignes.single;
    if (ligne is! Map || ligne['code'] != code.trim()) {
      throw const FormatException('Données de l’article recherché invalides.');
    }
    return _produitCatalogue(Map<String, dynamic>.from(ligne));
  }

  static Future<void> definirPrixAchatUsd(String code, double? prix) async {
    await client.rpc(
      'definir_prix_achat_usd',
      params: {'p_code': code, 'p_prix': prix},
    );
  }

  static Future<Produit> creerArticle({
    required String code,
    required String description,
    required String montant,
    required String fournisseurId,
    required String? localisation,
    required String taux,
  }) async {
    final result = await client.rpc(
      'creer_article_devise',
      params: {
        'p_code': code,
        'p_description': description,
        'p_montant': montant,
        'p_fournisseur_id': fournisseurId,
        'p_localisation_attendue': localisation,
        'p_taux_attendu': taux,
      },
    );
    final article = Map<String, dynamic>.from(result as Map);
    return Produit(
      article['code'].toString(),
      article['nom'].toString(),
      (article['prix_vente'] as num).toInt(),
      (article['quantite'] as num).toInt(),
      article['categorie'].toString(),
      (article['prix_achat'] as num).toInt(),
      imageUrl: article['image_url']?.toString(),
      prixAchatUsd: (article['prix_achat_usd'] as num?)?.toDouble(),
      localisationFournisseur: article['fournisseur_localisation']?.toString(),
      fournisseur: article['fournisseur_nom']?.toString(),
    );
  }

  static Future<int> importerArticles(
    List<Map<String, dynamic>> articles, {
    required String fournisseurId,
    required String taux,
    required String? localisation,
  }) async {
    final result = await client.rpc(
      'importer_articles_devise',
      params: {
        'p_articles': articles,
        'p_fournisseur_id': fournisseurId,
        'p_taux_attendu': taux,
        'p_localisation_attendue': localisation,
      },
    );
    if (result is! num) {
      throw StateError('Le nombre d’articles importés est invalide.');
    }
    return result.toInt();
  }

  static Future<
    ({
      int crees,
      int modifies,
      int enAttente,
      String importId,
      List<String> photosASupprimer,
    })
  >
  importerArticlesParCode(
    List<Map<String, dynamic>> articles, {
    String? taux,
  }) async {
    final result = await client.rpc(
      'importer_articles_par_code',
      params: {'p_articles': articles, 'p_taux_attendu': taux},
    );
    if (result is! Map ||
        result['crees'] is! num ||
        result['modifies'] is! num ||
        result['en_attente'] is! num ||
        result['import_id'] is! String ||
        result['photos_a_supprimer'] is! List ||
        (result['photos_a_supprimer'] as List).any(
          (chemin) => chemin is! String,
        )) {
      throw StateError('Le résultat de l’import est invalide.');
    }
    return (
      crees: (result['crees'] as num).toInt(),
      modifies: (result['modifies'] as num).toInt(),
      enAttente: (result['en_attente'] as num).toInt(),
      importId: result['import_id'] as String,
      photosASupprimer: List<String>.from(result['photos_a_supprimer'] as List),
    );
  }

  static Future<List<Map<String, dynamic>>> getImportsArticles({
    String? importId,
  }) => _lirePages((debut, fin) async {
    final requete = client
        .from('import_articles_lignes')
        .select(
          'id, import_id, numero, donnees, raison, detail, statut, code_resultat, imports_articles(created_at)',
        );
    final filtres = importId == null
        ? requete.eq('statut', 'EN_ATTENTE')
        : requete.eq('import_id', importId);
    final lignes = await filtres
        .order('import_id')
        .order('numero')
        .range(debut, fin);
    return List<Map<String, dynamic>>.from(lignes);
  });

  static Future<String?> traiterLigneImportArticle({
    required String id,
    required String action,
    String? code,
    Map<String, Object?> modifications = const {},
    String? taux,
  }) async {
    final result = await client.rpc(
      'traiter_ligne_import_article',
      params: {
        'p_ligne_id': id,
        'p_action': action,
        'p_code': code,
        'p_modifications': modifications,
        'p_taux_attendu': taux,
      },
    );
    if (result is! Map ||
        (result['photo_a_supprimer'] != null &&
            result['photo_a_supprimer'] is! String)) {
      throw StateError('Le résultat du traitement est invalide.');
    }
    return result['photo_a_supprimer'] as String?;
  }

  static Future<Map<String, dynamic>> actualiserPrixArticles(
    String taux,
    String coefficient,
  ) async {
    final result = await client.rpc(
      'actualiser_prix_articles_coefficient',
      params: {'p_taux': taux, 'p_coefficient': coefficient},
    );
    return Map<String, dynamic>.from(result as Map);
  }

  static Future<List<({String chemin, bool principale})>> getPhotosArticle(
    String code,
  ) async {
    final result = await client.rpc(
      'get_photos_article',
      params: {'p_code': code},
    );
    return (result as List)
        .map(
          (photo) => (
            chemin: photo['chemin'].toString(),
            principale: photo['principale'] == true,
          ),
        )
        .toList();
  }

  static Future<List<String>> getCheminsPhotosCatalogue() async {
    final lignes = await _lirePages((debut, fin) async {
      final result = await client
          .from('photos_articles')
          .select('chemin')
          .order('chemin')
          .order('id')
          .range(debut, fin);
      return List<Map<String, dynamic>>.from(result);
    });
    return lignes
        .map((ligne) {
          final chemin = ligne['chemin'];
          if (chemin is! String || chemin.trim().isEmpty) {
            throw const FormatException('Chemin de photo de galerie invalide.');
          }
          return chemin;
        })
        .toSet()
        .toList();
  }

  static Future<Map<String, int>> getNombresPhotosArticles() async {
    final articles = await _lirePages((debut, fin) async {
      final result = await client
          .from('articles')
          .select('code, photos_articles(count)')
          .eq('actif', true)
          .order('code')
          .range(debut, fin);
      return List<Map<String, dynamic>>.from(result);
    });
    return {
      for (final article in articles)
        article['code'].toString():
            ((article['photos_articles'] as List).single['count'] as num)
                .toInt(),
    };
  }

  static Future<String?> gererPhotoArticle({
    required String code,
    required String chemin,
    required String action,
  }) async {
    final result = await client.rpc(
      'gerer_photo_article',
      params: {'p_code': code, 'p_chemin': chemin, 'p_action': action},
    );
    return result?.toString();
  }

  static Future<int> reordonnerPhotosArticle({
    required String code,
    required List<String> photoPaths,
  }) async {
    final result = await client.rpc(
      'reordonner_photos_article',
      params: {'p_code': code, 'p_chemins': photoPaths},
    );
    return (result as num).toInt();
  }

  static Future<Produit> modifierDetailsArticle({
    required String code,
    required String nom,
    required String montant,
    required int prixVente,
    required String? localisation,
    required String taux,
  }) async {
    final result = await client.rpc(
      'modifier_details_article_devise',
      params: {
        'p_code': code,
        'p_nom': nom,
        'p_montant': montant,
        'p_prix_vente': prixVente,
        'p_localisation_attendue': localisation,
        'p_taux_attendu': taux,
      },
    );
    final article = Map<String, dynamic>.from(result as Map);
    return Produit(
      article['code'].toString(),
      article['nom'].toString(),
      (article['prix_vente'] as num).toInt(),
      (article['quantite'] as num).toInt(),
      article['categorie'].toString(),
      (article['prix_achat'] as num).toInt(),
      imageUrl: article['image_url']?.toString(),
      prixAchatUsd: (article['prix_achat_usd'] as num?)?.toDouble(),
      localisationFournisseur: article['fournisseur_localisation']?.toString(),
      fournisseur: article['fournisseur_nom']?.toString(),
    );
  }

  static Future<Produit> modifierArticleFournisseur({
    required String code,
    required String nom,
    required String montant,
    required int prixVente,
    required String? fournisseurId,
    required String? fournisseurIdAttendu,
    required String? localisation,
    required String taux,
  }) async {
    final result = await client.rpc(
      'modifier_article_fournisseur',
      params: {
        'p_code': code,
        'p_nom': nom,
        'p_montant': montant,
        'p_prix_vente': prixVente,
        'p_fournisseur_id': fournisseurId,
        'p_fournisseur_id_attendu': fournisseurIdAttendu,
        'p_localisation_attendue': localisation,
        'p_taux_attendu': taux,
      },
    );
    final article = Map<String, dynamic>.from(result as Map);
    return Produit(
      article['code'].toString(),
      article['nom'].toString(),
      (article['prix_vente'] as num).toInt(),
      (article['quantite'] as num).toInt(),
      article['categorie'].toString(),
      (article['prix_achat'] as num).toInt(),
      imageUrl: article['image_url']?.toString(),
      prixAchatUsd: (article['prix_achat_usd'] as num?)?.toDouble(),
      localisationFournisseur: article['fournisseur_localisation']?.toString(),
      fournisseur: article['fournisseur_nom']?.toString(),
    );
  }

  static Future<Produit> modifierArticleAvecGroupe({
    required String code,
    required String nom,
    required String montant,
    required int prixVente,
    required String? fournisseurId,
    required String? fournisseurIdAttendu,
    required String? localisation,
    required String taux,
    required String? groupeId,
    required String? imageUrl,
  }) async {
    final result = await client.rpc(
      'modifier_article_avec_groupe',
      params: {
        'p_code': code,
        'p_nom': nom,
        'p_montant': montant,
        'p_prix_vente': prixVente,
        'p_fournisseur_id': fournisseurId,
        'p_fournisseur_id_attendu': fournisseurIdAttendu,
        'p_taux_attendu': taux,
        'p_localisation_attendue': localisation,
        'p_groupe_id': groupeId,
        'p_image_url': imageUrl,
      },
    );
    return _produitCatalogue(Map<String, dynamic>.from(result as Map));
  }

  static Future<void> archiverArticle(String code) async {
    await client.rpc('archiver_article', params: {'p_code': code});
  }

  static Future<Produit> modifierArticle({
    required String code,
    required String nom,
    required int prixAchat,
    required int prixVente,
    required String? imageUrl,
  }) async {
    final result = await client.rpc(
      'modifier_article',
      params: {
        'p_code': code,
        'p_nom': nom,
        'p_prix_achat': prixAchat,
        'p_prix_vente': prixVente,
        'p_image_url': imageUrl,
      },
    );
    final article = Map<String, dynamic>.from(result as Map);
    return Produit(
      article['code'].toString(),
      article['nom'].toString(),
      (article['prix_vente'] as num).toInt(),
      (article['quantite'] as num).toInt(),
      article['categorie'].toString(),
      (article['prix_achat'] as num).toInt(),
      imageUrl: article['image_url']?.toString(),
    );
  }

  static Future<String> televerserImage({
    required String chemin,
    required Uint8List contenu,
    required String typeContenu,
  }) {
    return client.storage
        .from('divina-images')
        .uploadBinary(
          chemin,
          contenu,
          fileOptions: FileOptions(contentType: typeContenu, upsert: false),
        );
  }

  static Future<String> televerserImageCatalogue({
    required String chemin,
    required Uint8List contenu,
  }) {
    return client.storage
        .from('divina-images')
        .uploadBinary(
          chemin,
          contenu,
          fileOptions: const FileOptions(
            contentType: 'image/jpeg',
            cacheControl: '31536000',
            upsert: false,
          ),
        );
  }

  static Future<void> supprimerImage(String chemin) async {
    await client.storage.from('divina-images').remove([chemin]);
  }

  static Future<String> urlImage(String? chemin) async {
    if (chemin == null || chemin.isEmpty) return '';
    if (Uri.tryParse(chemin)?.hasScheme == true) return chemin;
    final cache = _urlsImagesSignees[chemin];
    if (cache != null &&
        cache.expireLe.isAfter(
          DateTime.now().add(const Duration(minutes: 5)),
        )) {
      return cache.url;
    }
    return _urlImageEnCours.putIfAbsent(chemin, () async {
      try {
        final url = await client.storage
            .from('divina-images')
            .createSignedUrl(chemin, 3600);
        _urlsImagesSignees[chemin] = (
          url: url,
          expireLe: DateTime.now().add(const Duration(minutes: 50)),
        );
        return url;
      } finally {
        _urlImageEnCours.remove(chemin);
      }
    });
  }

  static Future<Uint8List> telechargerImage(String chemin) async {
    if (chemin.isEmpty || Uri.tryParse(chemin)?.hasScheme == true) {
      throw ArgumentError('Le chemin de stockage de l’image est invalide.');
    }
    return client.storage.from('divina-images').download(chemin);
  }

  static Future<String> televerserRecuFournisseur({
    required String commandeId,
    required String extension,
    required String typeContenu,
    required Uint8List contenu,
  }) async {
    final chemin =
        '$commandeId/recu-${DateTime.now().toUtc().microsecondsSinceEpoch}.$extension';
    await client.storage
        .from('recus-bons-fournisseurs')
        .uploadBinary(
          chemin,
          contenu,
          fileOptions: FileOptions(contentType: typeContenu, upsert: false),
        );
    return chemin;
  }

  static Future<List<String>> getRecusFournisseur(String commandeId) async {
    final fichiers = await client.storage
        .from('recus-bons-fournisseurs')
        .list(path: commandeId);
    return fichiers
        .where((fichier) => fichier.name.startsWith('recu-'))
        .map((fichier) => '$commandeId/${fichier.name}')
        .toList();
  }

  static Future<String> urlRecuFournisseur(String chemin) {
    return client.storage
        .from('recus-bons-fournisseurs')
        .createSignedUrl(chemin, 300);
  }

  static Future<String> urlRecuFournisseurPourExport(String chemin) {
    return client.storage
        .from('recus-bons-fournisseurs')
        .createSignedUrl(chemin, 604800);
  }

  static Future<Uint8List> telechargerRecuFournisseur(String chemin) {
    return client.storage.from('recus-bons-fournisseurs').download(chemin);
  }

  static Future<void> supprimerRecuFournisseur(String chemin) async {
    final fichiers = await client.storage
        .from('recus-bons-fournisseurs')
        .remove([chemin]);
    if (fichiers.length != 1) {
      throw StateError('Le justificatif n’a pas pu être supprimé.');
    }
  }

  static Future<Set<String>> commandesAvecDocument() async {
    final lignes = await _lirePages((debut, fin) async {
      final result = await client
          .rpc('commandes_avec_preuve_paiement')
          .order('commande_id')
          .range(debut, fin);
      return List<Map<String, dynamic>>.from(result);
    });
    return lignes.map((ligne) => ligne['commande_id'] as String).toSet();
  }

  static Future<void> televerserPreuvePaiement({
    required String commandeId,
    required Uint8List contenu,
    required String typeContenu,
    required bool remplacer,
  }) async {
    await client.storage
        .from('preuves-paiement-commandes')
        .uploadBinary(
          '$commandeId/preuve',
          contenu,
          fileOptions: FileOptions(contentType: typeContenu, upsert: remplacer),
        );
  }

  static Future<List<DocumentCommande>> documentsCommande(
    String commandeId,
  ) async {
    final lignes = await client.rpc(
      'document_associe_commande',
      params: {'p_commande_id': commandeId},
    );
    if (lignes is! List || lignes.length > 1) {
      throw const FormatException('Documents de commande invalides.');
    }
    if (lignes.isEmpty) return [];
    final ligne = lignes.single;
    if (ligne is! Map || ligne['type_document'] is! String) {
      throw const FormatException('Type du document indisponible.');
    }
    final types = TypeDocumentCommande.values.where(
      (type) => type.code == ligne['type_document'],
    );
    if (types.isEmpty) {
      throw FormatException(
        'Type de document inconnu : ${ligne['type_document']}',
      );
    }
    return [(chemin: '$commandeId/preuve', type: types.first)];
  }

  static Future<void> ajouterDocumentCommande({
    required String commandeId,
    required TypeDocumentCommande type,
    required Uint8List contenu,
    required String typeContenu,
  }) async {
    await client.storage
        .from('preuves-paiement-commandes')
        .uploadBinary(
          '$commandeId/preuve',
          contenu,
          fileOptions: FileOptions(
            contentType: typeContenu,
            metadata: {'type_document': type.code},
          ),
        );
  }

  static Future<Uint8List> telechargerDocumentCommande(String chemin) =>
      client.storage.from('preuves-paiement-commandes').download(chemin);

  static Future<String> urlDocumentCommande(String chemin) => client.storage
      .from('preuves-paiement-commandes')
      .createSignedUrl(chemin, 300);

  static Future<void> supprimerDocumentCommande(String chemin) async {
    final fichiers = await client.storage
        .from('preuves-paiement-commandes')
        .remove([chemin]);
    if (fichiers.length != 1) {
      throw StateError(
        'Le document est introuvable ou ne peut pas être supprimé.',
      );
    }
  }

  static Future<String> televerserPhotoBrouillon({
    required String chemin,
    required Uint8List contenu,
  }) {
    return client.storage
        .from('brouillons-vente')
        .uploadBinary(
          chemin,
          contenu,
          fileOptions: const FileOptions(
            contentType: 'image/jpeg',
            upsert: false,
          ),
        );
  }

  static Future<Uint8List> telechargerPhotoBrouillon(String chemin) {
    return client.storage.from('brouillons-vente').download(chemin);
  }

  static Future<String> televerserPhotoImportPublicite({
    required String chemin,
    required Uint8List contenu,
  }) {
    return client.storage
        .from('photos-publicites-import')
        .uploadBinary(
          chemin,
          contenu,
          fileOptions: const FileOptions(
            contentType: 'image/jpeg',
            upsert: false,
          ),
        );
  }

  static Future<Uint8List> telechargerPhotoImportPublicite(String chemin) {
    return client.storage.from('photos-publicites-import').download(chemin);
  }

  static Future<void> updateStock(String code, int nouveauStock) async {
    await client.rpc(
      'ajuster_stock',
      params: {'p_code': code, 'p_nouveau_stock': nouveauStock},
    );
  }

  static Future<Map<String, dynamic>> enregistrerApprovisionnement(
    String code,
    int quantite,
    String fournisseur,
    String date, {
    int? prixAchat,
    int? prixVente,
  }) async {
    final result = await client.rpc(
      'enregistrer_approvisionnement',
      params: {
        'p_code': code,
        'p_quantite': quantite,
        'p_fournisseur': fournisseur,
        'p_date': date,
        'p_prix_achat': prixAchat,
        'p_prix_vente': prixVente,
      },
    );
    return Map<String, dynamic>.from(result as Map);
  }

  static Future<Map<String, dynamic>> enregistrerApprovisionnementDevise({
    required String code,
    required int quantite,
    required String fournisseurId,
    required String date,
    required String montant,
    required String taux,
    required String? localisation,
  }) async {
    final result = await client.rpc(
      'enregistrer_approvisionnement_devise',
      params: {
        'p_code': code,
        'p_quantite': quantite,
        'p_fournisseur_id': fournisseurId,
        'p_date': date,
        'p_montant': montant,
        'p_taux_attendu': taux,
        'p_localisation_attendue': localisation,
      },
    );
    return Map<String, dynamic>.from(result as Map);
  }

  // ===== EMPLOYES =====
  static Future<Uint8List?> chargerAvatarProfil(String employeId) async {
    if (employeId.isEmpty) throw ArgumentError('Identifiant employé manquant.');
    try {
      return await client.storage
          .from('avatars-profils')
          .download(
            '$employeId/avatar.jpg',
            cacheNonce: DateTime.now().microsecondsSinceEpoch.toString(),
          );
    } on StorageException catch (error) {
      final message = error.message.toLowerCase();
      if ((error.statusCode == '404' || error.statusCode == '400') &&
          (message.contains('object not found') ||
              message.contains('nosuchkey'))) {
        return null;
      }
      rethrow;
    }
  }

  static Future<void> enregistrerAvatarProfil({
    required String employeId,
    required Uint8List contenu,
  }) async {
    if (employeId.isEmpty) throw ArgumentError('Identifiant employé manquant.');
    await client.storage
        .from('avatars-profils')
        .uploadBinary(
          '$employeId/avatar.jpg',
          contenu,
          fileOptions: const FileOptions(
            contentType: 'image/jpeg',
            upsert: true,
          ),
        );
  }

  static Future<List<Employe>> getEmployes() async {
    final res = await client
        .from('employes')
        .select(
          'id, prenom, nom, email, role, actif, date_entree, auth_user_id, groupe_id, lecture_seule',
        )
        .order('prenom');
    return (res as List)
        .map(
          (e) => Employe(
            id: e['id'].toString(),
            prenom: e['prenom'],
            nom: e['nom'],
            email: e['email']?.toString() ?? '',
            role: e['role'],
            actif: e['actif'] ?? true,
            dateEntree: e['date_entree'] ?? '',
            authentifie: e.containsKey('auth_user_id')
                ? e['auth_user_id'] != null
                : true,
            groupeId: e['groupe_id']?.toString(),
            lectureSeule: e['lecture_seule'] == true,
          ),
        )
        .toList();
  }

  // ===== JOURNAL =====
  static Future<List<Map<String, dynamic>>> getJournalAuditGlobal({
    int limite = 50,
    DateTime? avantDate,
    int? avantId,
  }) async {
    if (limite < 1 ||
        limite > 100 ||
        ((avantDate == null) != (avantId == null))) {
      throw ArgumentError('Pagination du journal invalide.');
    }
    final result = await client.rpc(
      'get_journal_audit_global',
      params: {
        'p_limite': limite,
        'p_avant_date': avantDate?.toUtc().toIso8601String(),
        'p_avant_id': avantId,
      },
    );
    return List<Map<String, dynamic>>.from(result);
  }

  // ===== GROUPES =====
  static Future<List<Map<String, dynamic>>> getGroupes() async {
    final rows = await client
        .from('groupes')
        .select('id, label, description, actif')
        .order('label');
    return List<Map<String, dynamic>>.from(rows);
  }

  static Future<List<Map<String, dynamic>>> getArticlesGroupes() async {
    final result = await client.rpc('get_articles_groupes');
    return List<Map<String, dynamic>>.from(result as List);
  }

  static Future<void> creerGroupe(String label, String description) async {
    await client.rpc(
      'creer_groupe',
      params: {
        'p_label': label,
        'p_description': description.trim().isEmpty ? null : description.trim(),
      },
    );
  }

  static Future<void> modifierGroupe(
    String id,
    String label,
    String description,
  ) async {
    await client.rpc(
      'modifier_groupe',
      params: {
        'p_id': id,
        'p_label': label,
        'p_description': description.trim().isEmpty ? null : description.trim(),
      },
    );
  }

  static Future<void> definirGroupeActif(String id, bool actif) async {
    await client.rpc(
      'definir_groupe_actif',
      params: {'p_id': id, 'p_actif': actif},
    );
  }

  static Future<void> definirGroupeEmploye(
    String employeId,
    String? groupeId,
  ) async {
    await client.rpc(
      'definir_groupe_employe',
      params: {'p_employe_id': employeId, 'p_groupe_id': groupeId},
    );
  }

  static Future<Map<String, dynamic>> definirGroupeSimulation(
    String simulationId,
    String? groupeId, {
    required String version,
    required String? bonId,
    required String? versionBon,
  }) async {
    final result = await client.rpc(
      'definir_groupe_simulation_versionne',
      params: {
        'p_simulation_id': simulationId,
        'p_groupe_id': groupeId,
        'p_version': version,
        'p_bon_id': bonId,
        'p_bon_version': versionBon,
      },
    );
    if (result is! Map || result['version'] is! String) {
      throw StateError('Version de la simulation indisponible.');
    }
    return Map<String, dynamic>.from(result);
  }

  static Future<void> definirGroupeCommandeFournisseur(
    String commandeId,
    String? groupeId,
  ) async {
    await client.rpc(
      'definir_groupe_commande_fournisseur',
      params: {'p_commande_id': commandeId, 'p_groupe_id': groupeId},
    );
  }

  /// Groupe de chaque bon fournisseur (id du bon -> id du groupe).
  static Future<Map<String, String>> getGroupesBonsFournisseurs() {
    return getGroupesEntites('commandes_fournisseurs');
  }

  /// Groupe de chaque entité (id -> id du groupe). Vide hors profil
  /// propriétaire : le serveur ne renvoie jamais de groupe aux autres profils.
  static Future<Map<String, String>> getGroupesEntites(
    String entite, {
    List<String>? ids,
  }) async {
    final lignes = await _lirePages((debut, fin) async {
      final rows = await client
          .rpc(
            'obtenir_groupes_entites',
            params: {'p_entite': entite, 'p_ids': ids},
          )
          .order('id')
          .range(debut, fin);
      return List<Map<String, dynamic>>.from(rows);
    });
    return {
      for (final r in lignes)
        if (r['groupe_id'] != null)
          r['id'].toString(): r['groupe_id'].toString(),
    };
  }

  static Future<List<Employe>> getGestionnairesPourCommande() async {
    final result = await client.rpc('get_gestionnaires_pour_commande');
    return (result as List).map((row) {
      final employe = Map<String, dynamic>.from(row as Map);
      return Employe(
        id: employe['id'].toString(),
        prenom: employe['prenom'] as String,
        nom: employe['nom'] as String,
        email: '',
        role: 'GESTIONNAIRE',
        actif: true,
        dateEntree: '',
      );
    }).toList();
  }

  static Future<bool> getVentesDirectesAutorisees() async {
    try {
      final rows = await client
          .from('parametres_ventes_directes')
          .select('autorisees')
          .eq('id', true);
      if (rows.isEmpty) {
        throw StateError('Paramètres ventes directes non trouvés');
      }
      return rows.first['autorisees'] as bool;
    } catch (e) {
      throw StateError('Erreur lors de la récupération des paramètres: $e');
    }
  }

  static Future<Set<String>> getExclusionsVentesDirectes() async {
    final rows = await client
        .from('ventes_directes_exclusions')
        .select('employe_id');
    return rows.map((row) => row['employe_id'] as String).toSet();
  }

  static Future<void> reglerVentesDirectes(bool autorisees) async {
    try {
      final results = await client
          .from('parametres_ventes_directes')
          .update({'autorisees': autorisees})
          .eq('id', true)
          .select('id');
      if (results.isEmpty) {
        throw StateError('Impossible de mettre à jour les paramètres');
      }
    } catch (e) {
      throw StateError('Erreur lors de la mise à jour: $e');
    }
  }

  static Future<void> reglerExclusionVentesDirectes(
    String employeId,
    bool exclu,
  ) async {
    if (exclu) {
      await client.from('ventes_directes_exclusions').insert({
        'employe_id': employeId,
      });
    } else {
      await client
          .from('ventes_directes_exclusions')
          .delete()
          .eq('employe_id', employeId)
          .select('employe_id')
          .single();
    }
  }

  static Future<Employe?> getEmployeConnecte() async {
    final userId = client.auth.currentUser?.id;
    if (userId == null) return null;
    final row = await client
        .from('employes')
        .select(
          'id, prenom, nom, email, role, actif, date_entree, groupe_id, lecture_seule',
        )
        .eq('auth_user_id', userId)
        .maybeSingle();
    if (row == null) return null;
    final role = row['role']?.toString().toUpperCase() ?? '';
    var commerce = true;
    if (const {'PROPRIETAIRE', 'GESTIONNAIRE'}.contains(role)) {
      final droits = await droitsModules();
      commerce =
          droits
              .where((droit) => droit['id']?.toString() == row['id'].toString())
              .firstOrNull?['commerce'] ==
          true;
    }
    return Employe(
      commerce: commerce,
      id: row['id'].toString(),
      prenom: row['prenom'],
      nom: row['nom'],
      email: row['email']?.toString() ?? '',
      role: row['role'],
      actif: row['actif'] ?? true,
      dateEntree: row['date_entree'] ?? '',
      groupeId: row['groupe_id']?.toString(),
      lectureSeule: row['lecture_seule'] == true,
    );
  }

  static Future<({Employe employe, String? lien, String? erreur})>
  inviterEmploye(Employe e) async {
    final FunctionResponse response;
    try {
      response = await client.functions.invoke(
        'create-employee',
        body: {
          'invitation_mode': 'manual',
          'employe_id': e.id.isEmpty ? null : e.id,
          'prenom': e.prenom,
          'nom': e.nom,
          'email': e.email,
          'role': e.role,
          'date_entree': e.dateEntree,
          'groupe_id': e.groupeId,
        },
      );
    } on FunctionException catch (error) {
      final details = error.details;
      if (details is Map && details['error'] is String) {
        final message = details['error'] as String;
        if (message ==
            'A user with this email address has already been registered') {
          throw StateError(
            'Cette adresse e-mail est déjà associée à un compte. Utilisez une autre adresse ou récupérez l’accès au compte existant.',
          );
        }
        throw StateError(message);
      }
      rethrow;
    }
    final body = Map<String, dynamic>.from(response.data as Map);
    final lien = body['action_link'];
    final employee = Map<String, dynamic>.from(body['employee'] as Map);
    final employe = Employe(
      id: employee['id'].toString(),
      prenom: employee['prenom'],
      nom: employee['nom'],
      email: employee['email'],
      role: employee['role'],
      actif: employee['actif'] ?? true,
      dateEntree: employee['date_entree'] ?? '',
      authentifie: lien is String && lien.isNotEmpty,
      groupeId: employee['groupe_id']?.toString(),
      lectureSeule: employee['lecture_seule'] == true,
    );
    if (lien == null) {
      return (
        employe: employe,
        lien: null,
        erreur:
            body['invitation_error']?.toString() ??
            'Employé créé sans authentification. L’invitation est indisponible.',
      );
    }
    final uri = lien is String ? Uri.tryParse(lien) : null;
    if (lien is! String ||
        uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.queryParameters['type'] != 'invite' ||
        (uri.queryParameters['token'] ?? '').isEmpty) {
      throw StateError('Lien d’invitation manquant ou invalide.');
    }
    return (employe: employe, lien: lien, erreur: null);
  }

  static Future<void> modifierEmploye(Employe e) async {
    if (e.id.isEmpty) {
      throw StateError('Identifiant du profil manquant.');
    }
    final result = await client
        .from('employes')
        .update({
          'prenom': e.prenom,
          'nom': e.nom,
          'role': e.role,
          'actif': e.actif,
          'date_entree': e.dateEntree,
        })
        .eq('id', e.id)
        .select('id');
    if (result.isEmpty) {
      throw StateError('Profil introuvable ou modification non autorisée.');
    }
  }

  static Future<void> modifierEmployeEtGroupe(
    Employe e,
    String? groupeId,
  ) async {
    if (e.id.isEmpty) {
      throw StateError('Identifiant du profil manquant.');
    }
    await client.rpc(
      'modifier_employe_et_groupe',
      params: {
        'p_employe_id': e.id,
        'p_prenom': e.prenom,
        'p_nom': e.nom,
        'p_role': e.role,
        'p_actif': e.actif,
        'p_date_entree': e.dateEntree,
        'p_groupe_id': groupeId,
      },
    );
  }

  static Future<List<Map<String, dynamic>>> getPromotions() async {
    final result = await client
        .from('promotions')
        .select(
          'id, article_id, titre, description, remise_pourcentage, debut, fin, actif, created_at, article:articles!promotions_article_id_fkey(nom), promotion_articles(article_id, article:articles(nom))',
        )
        .order('created_at', ascending: false);
    return List<Map<String, dynamic>>.from(result);
  }

  static Future<List<Map<String, dynamic>>> getArticlesPourPromotion() async {
    final result = await client
        .from('articles')
        .select('id, code, nom, actif')
        .order('created_at', ascending: false)
        .order('code', ascending: true);
    return List<Map<String, dynamic>>.from(result);
  }

  static Future<void> enregistrerPromotion({
    String? id,
    required List<String> articleIds,
    required String titre,
    required String? description,
    required double remisePourcentage,
    required DateTime? debut,
    required DateTime? fin,
    required bool actif,
  }) async {
    await client.rpc(
      'enregistrer_promotion_articles',
      params: {
        'p_id': id,
        'p_article_ids': articleIds,
        'p_titre': titre,
        'p_description': description,
        'p_remise': remisePourcentage,
        'p_debut': debut?.toUtc().toIso8601String(),
        'p_fin': fin?.toUtc().toIso8601String(),
        'p_actif': actif,
      },
    );
  }

  static Future<Map<String, double>> getRemisesArticles() async {
    final result = await _lirePages((debut, fin) async {
      final page = await client
          .rpc('get_remises_articles')
          .order('code')
          .range(debut, fin);
      return List<Map<String, dynamic>>.from(page);
    });
    return {
      for (final element in result)
        element['code'].toString(): (element['remise'] as num).toDouble(),
    };
  }

  static Future<void> supprimerPromotion(String id) async {
    final result = await client
        .from('promotions')
        .delete()
        .eq('id', id)
        .select('id');
    if ((result as List).isEmpty) {
      throw StateError(
        'La promotion n’existe plus ou ne peut pas être supprimée.',
      );
    }
  }

  static Future<void> definirPromotionActive(String id, bool actif) async {
    final result = await client
        .from('promotions')
        .update({'actif': actif})
        .eq('id', id)
        .select('id');
    if ((result as List).isEmpty) {
      throw StateError('La promotion n’existe plus ou n’est pas modifiable.');
    }
  }

  // ===== VENTES =====
  static Future<
    ({List<Map<String, dynamic>> ventes, List<Map<String, dynamic>> depenses})
  >
  getDashboardGestionnaireGroupe() async {
    final result = await client.rpc('dashboard_gestionnaire_groupe');
    if (result is! Map ||
        result['ventes'] is! List ||
        result['depenses'] is! List) {
      throw const FormatException('Indicateurs du groupe invalides.');
    }
    final ventes = List<Map<String, dynamic>>.from(result['ventes'] as List);
    final depenses = List<Map<String, dynamic>>.from(
      result['depenses'] as List,
    );
    if (ventes.any((v) => v['vendeuse'] is! String || v['total'] is! num) ||
        depenses.any((d) => d['montant'] is! num)) {
      throw const FormatException('Montants du groupe invalides.');
    }
    return (ventes: ventes, depenses: depenses);
  }

  static Future<Map<String, int>> getDashboardAdministrateurGroupe(
    String groupeId,
  ) async {
    final result = await client.rpc(
      'dashboard_administrateur_groupe',
      params: {'p_groupe_id': groupeId},
    );
    const champs = [
      'ventes_jour',
      'cout_jour',
      'depenses_jour',
      'recompenses_jour',
      'ventes_mois',
      'cout_mois',
      'depenses_mois',
      'operations_sans_groupe',
    ];
    if (result is! Map ||
        champs.any(
          (champ) =>
              result[champ] is! num ||
              !(result[champ] as num).isFinite ||
              (result[champ] as num) < 0 ||
              (result[champ] as num) !=
                  (result[champ] as num).truncateToDouble(),
        )) {
      throw const FormatException('Indicateurs du groupe invalides.');
    }
    return {for (final champ in champs) champ: (result[champ] as num).toInt()};
  }

  static Future<
    ({
      int total,
      int precedent,
      int? beneficeNet,
      Map<DateTime, int> jours,
      Map<DateTime, int> commandes,
      Map<DateTime, int> quantites,
    })
  >
  getCaAdministrateurGroupe(
    String groupeId,
    DateTime mois, {
    required String periode,
    required DateTime debutPeriode,
  }) async {
    final debut = DateTime(mois.year, mois.month);
    final result = await client.rpc(
      'dashboard_ca_detail_administrateur_groupe',
      params: {
        'p_groupe_id': groupeId,
        'p_mois': _jourIso(debut),
        'p_periode': periode,
        'p_date': _jourIso(debutPeriode),
      },
    );
    bool entier(Object? valeur) =>
        valeur is num && valeur.isFinite && valeur == valeur.truncateToDouble();
    if (result is! Map ||
        !entier(result['ca_periode']) ||
        !entier(result['ca_precedent']) ||
        !result.containsKey('benefice_net') ||
        (result['benefice_net'] != null && !entier(result['benefice_net'])) ||
        result['jours'] is! List) {
      throw const FormatException('Chiffre d’affaires du groupe invalide.');
    }
    final jours = <DateTime, int>{};
    final commandes = <DateTime, int>{};
    final quantites = <DateTime, int>{};
    for (final ligne in result['jours'] as List) {
      if (ligne is! Map ||
          ligne['date'] is! String ||
          !entier(ligne['total']) ||
          !entier(ligne['commandes'] ?? 0) ||
          !entier(ligne['quantite'] ?? 0)) {
        throw const FormatException('Calendrier du groupe invalide.');
      }
      final jour = DateTime.tryParse(ligne['date'] as String);
      if (jour == null ||
          jour.year != debut.year ||
          jour.month != debut.month ||
          jours.containsKey(jour)) {
        throw const FormatException('Date du calendrier invalide.');
      }
      jours[jour] = (ligne['total'] as num).toInt();
      commandes[jour] = (ligne['commandes'] as num? ?? 0).toInt();
      quantites[jour] = (ligne['quantite'] as num? ?? 0).toInt();
    }
    return (
      total: (result['ca_periode'] as num).toInt(),
      precedent: (result['ca_precedent'] as num).toInt(),
      beneficeNet: (result['benefice_net'] as num?)?.toInt(),
      jours: jours,
      commandes: commandes,
      quantites: quantites,
    );
  }

  static String _jourIso(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  static Future<List<Map<String, dynamic>>>
  consulterVentesCalendrierAdministrateur(
    String groupeId,
    DateTime jour, {
    String? commandeId,
  }) async {
    final result = await client.rpc(
      'consulter_ventes_calendrier_administrateur',
      params: {
        'p_groupe_id': groupeId,
        'p_jour': _jourIso(jour),
        if (commandeId != null) 'p_commande_id': commandeId,
      },
    );
    return List<Map<String, dynamic>>.from(result as List);
  }

  static Future<
    ({
      Map<String, int> soldes,
      List<Map<String, dynamic>> mouvements,
      List<Map<String, dynamic>> retraits,
      List<Map<String, dynamic>> depenses,
      List<Map<String, dynamic>> recompenses,
    })
  >
  getTresorerieAdministrateurGroupe(String groupeId) async {
    final result = await client.rpc(
      'tresorerie_administrateur_groupe',
      params: {'p_groupe_id': groupeId},
    );
    final soldes = result is Map ? result['soldes'] : null;
    if (result is! Map ||
        soldes is! Map ||
        soldes['ESPECE'] is! num ||
        soldes['MOMO'] is! num ||
        const [
          'mouvements',
          'retraits',
          'depenses',
          'recompenses',
        ].any((champ) => result[champ] is! List)) {
      throw const FormatException('Trésorerie du groupe invalide.');
    }
    List<Map<String, dynamic>> lignes(String champ) => [
      for (final ligne in result[champ] as List)
        Map<String, dynamic>.from(ligne as Map),
    ];
    return (
      soldes: {
        'ESPECE': (soldes['ESPECE'] as num).toInt(),
        'MOMO': (soldes['MOMO'] as num).toInt(),
      },
      mouvements: lignes('mouvements'),
      retraits: lignes('retraits'),
      depenses: lignes('depenses'),
      recompenses: lignes('recompenses'),
    );
  }

  static Future<void> enregistrerMouvementAdministrateurGroupe({
    required String groupeId,
    required String cleOperation,
    required String type,
    required int montant,
    String? compteSourceType,
    String? compteDestType,
    required String description,
  }) async {
    await client.rpc(
      'enregistrer_mouvement_administrateur_groupe',
      params: {
        'p_groupe_id': groupeId,
        'p_cle_operation': cleOperation,
        'p_type': type,
        'p_montant': montant,
        'p_compte_source_type': compteSourceType,
        'p_compte_dest_type': compteDestType,
        'p_description': description,
      },
    );
  }

  static Future<List<Map<String, dynamic>>> getMouvementsCa() async {
    return _lirePages((debut, fin) async {
      final result = await client
          .rpc('obtenir_mouvements_ca')
          .order('created_at')
          .order('id')
          .range(debut, fin);
      return List<Map<String, dynamic>>.from(result);
    });
  }

  static Future<List<Map<String, dynamic>>> getVentesComptables() async {
    return _lirePages((debut, fin) async {
      final result = await client
          .rpc('obtenir_ventes_comptables')
          .order('date_comptable')
          .order('id')
          .range(debut, fin);
      return List<Map<String, dynamic>>.from(result);
    });
  }

  static Future<List<Map<String, dynamic>>> getDepensesEmployes() async {
    final result = await client.rpc('obtenir_depenses_employes');
    return List<Map<String, dynamic>>.from(result as List);
  }

  static Future<List<Map<String, dynamic>>> getDepensesRecompensees() async {
    return _lirePages((debut, fin) async {
      final result = await client
          .rpc('obtenir_depenses_recompensees')
          .order('date_depense', ascending: false)
          .order('depense_id')
          .range(debut, fin);
      return List<Map<String, dynamic>>.from(result);
    });
  }

  static Future<List<Map<String, dynamic>>> getRetraitsCommandes() async {
    return _lirePages((debut, fin) async {
      final result = await client
          .rpc('obtenir_retraits_commandes_employes')
          .order('date_retrait', ascending: false)
          .order('mouvement_id', ascending: false)
          .range(debut, fin);
      return List<Map<String, dynamic>>.from(result);
    });
  }

  static Future<List<Map<String, dynamic>>> getVentes() async {
    final ventes = await _lirePages((debut, fin) async {
      final result = await client
          .from('ventes')
          .select(
            'id, vendeuse_id, vendeuse, produit, qte, total, client, cout, '
            'commande_vente_id, article_code, image_produit_url, operation_id, created_at',
          )
          .isFilter('annulee_le', null)
          .order('created_at', ascending: false)
          .order('id', ascending: false)
          .range(debut, fin);
      return List<Map<String, dynamic>>.from(result);
    });
    for (final vente in ventes) {
      vente['qte'] = (vente['qte'] as num?)?.toInt() ?? 0;
      vente['total'] = (vente['total'] as num?)?.toInt();
      vente['cout'] = (vente['cout'] as num?)?.toInt();
    }
    final employe = await getEmployeConnecte();
    if (employe == null) return ventes;
    if (employe.role == 'PROPRIETAIRE') {
      final comptables = await getVentesComptables();
      final dates = {
        for (final vente in comptables)
          vente['id'].toString(): vente['date_comptable'],
      };
      for (final vente in ventes) {
        final id = vente['id'].toString();
        if (!dates.containsKey(id) || dates[id] == null) {
          throw StateError('Date comptable indisponible pour la vente $id.');
        }
        vente['date_comptable'] = dates[id];
      }
    }
    final commandes = await _lirePages((debut, fin) async {
      final result = await client
          .from('commandes_vente')
          .select(
            'id, reference, client, frais_livraison, livreur_id, livree_le',
          )
          .eq('statut', 'LIVREE')
          .order('id')
          .range(debut, fin);
      return List<Map<String, dynamic>>.from(result);
    });
    for (final commande in commandes) {
      if (employe.role != 'PROPRIETAIRE' &&
          commande['livreur_id']?.toString() != employe.id) {
        continue;
      }
      final frais = (commande['frais_livraison'] as num?)?.toInt() ?? 0;
      if (frais == 0) continue;
      ventes.add({
        'id': 'livraison-${commande['id']}',
        'commande_vente_id': commande['id'],
        'produit': 'Livraison ${commande['reference']}',
        'qte': 0,
        'total': frais,
        'cout': 0,
        'client': commande['client'],
        'vendeuse_id': commande['livreur_id'],
        'created_at': commande['livree_le'],
        'is_delivery_fee': true,
      });
    }
    return ventes;
  }

  static Future<List<Map<String, dynamic>>> getMesVentesDuJour({
    DateTime? debutJour,
    DateTime? finJour,
  }) async {
    final employe = await getEmployeConnecte();
    final voitTout =
        employe != null &&
        employe.actif &&
        (employe.role == 'GESTIONNAIRE' || employe.role == 'PROPRIETAIRE');
    if (employe == null ||
        !employe.actif ||
        (!voitTout && employe.role != 'VENDEUR')) {
      throw StateError('Aucun compte vendeur actif associé à la session.');
    }

    if ((debutJour == null) != (finJour == null)) {
      throw ArgumentError('Les deux bornes de la journée sont requises.');
    }
    final debut = debutJour ?? debutJourCameroun(DateTime.now());
    final fin = finJour ?? debut.add(const Duration(days: 1));
    if (!fin.isAfter(debut)) {
      throw ArgumentError('La période des ventes doit être valide.');
    }
    var requete = client
        .from('ventes')
        .select(
          'id, vendeuse_id, produit, qte, total, client, created_at, commande_vente_id, article_code, image_produit_url',
        )
        .isFilter('annulee_le', null)
        .gte('created_at', debut.toUtc().toIso8601String())
        .lt('created_at', fin.toUtc().toIso8601String());
    if (!voitTout) requete = requete.eq('vendeuse_id', employe.id);
    final res = await requete.order('created_at', ascending: false);
    return List<Map<String, dynamic>>.from(res);
  }

  static Future<int> getFraisLivraisonVentesJour(
    DateTime debut,
    DateTime fin,
  ) async {
    final result = await client.rpc(
      'get_frais_livraison_ventes_jour',
      params: {
        'p_debut': debut.toUtc().toIso8601String(),
        'p_fin': fin.toUtc().toIso8601String(),
      },
    );
    if (result is num) return result.toInt();
    throw const FormatException(
      'Le total des frais de livraison retourné par le serveur est invalide.',
    );
  }

  static Future<Map<String, dynamic>> enregistrerVente(
    String code,
    int quantite, {
    String clientName = 'Client',
  }) async {
    final result = await client.rpc(
      'enregistrer_vente',
      params: {'p_code': code, 'p_qte': quantite, 'p_client': clientName},
    );
    return Map<String, dynamic>.from(result as Map);
  }

  // ===== DEPENSES =====
  static Future<List<Map<String, dynamic>>> getDepenses() async {
    final employe = await getEmployeConnecte();
    if (employe == null ||
        !employe.actif ||
        !{'PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR'}.contains(employe.role)) {
      throw StateError('Aucun employé autorisé à consulter les dépenses.');
    }
    final depenses = await _lirePages((debut, fin) async {
      var requete = client
          .from('depenses')
          .select('*, auteur:employes!cree_par(prenom, nom)');
      if (employe.role != 'PROPRIETAIRE') {
        requete = requete.eq('cree_par', employe.id);
      }
      final result = await requete
          .order('created_at', ascending: false)
          .order('id', ascending: false)
          .range(debut, fin);
      return List<Map<String, dynamic>>.from(result);
    });
    if (depenses.any((d) => d['recompensee'] == true)) {
      final recompenses = employe.role == 'PROPRIETAIRE'
          ? await getDepensesRecompensees()
          : await _lirePages((debut, fin) async {
              final result = await client
                  .rpc('obtenir_recompenses_depenses_personnelles')
                  .order('depense_id')
                  .range(debut, fin);
              return List<Map<String, dynamic>>.from(result);
            });
      final montants = {
        for (final r in recompenses)
          r['depense_id'].toString(): r['montant_recompense'],
      };
      for (final depense in depenses) {
        if (depense['recompensee'] != true) continue;
        final montant = montants[depense['id'].toString()];
        if (montant is! num) {
          throw StateError('Récompense de dépense indisponible.');
        }
        depense['montant_recompense'] = montant;
      }
    }
    return depenses;
  }

  static Future<List<Map<String, dynamic>>>
  getDepensesAValiderGestionnaire() async {
    final employe = await getEmployeConnecte();
    if (employe == null || !employe.actif || employe.role != 'GESTIONNAIRE') {
      throw StateError('Seul le gestionnaire peut consulter ces demandes.');
    }
    final demandes = await _lirePages((debut, fin) async {
      final result = await client
          .from('depenses')
          .select('*, auteur:employes!cree_par(prenom, nom)')
          .eq('statut_validation', 'EN_ATTENTE_GESTIONNAIRE')
          .neq('cree_par', employe.id)
          .order('created_at', ascending: false)
          .order('id', ascending: false)
          .range(debut, fin);
      return List<Map<String, dynamic>>.from(result);
    });
    if (demandes.isEmpty) return demandes;
    final auteurs = await _lirePages((debut, fin) async {
      final result = await client
          .rpc('obtenir_auteurs_demandes_depenses')
          .order('employe_id')
          .range(debut, fin);
      return List<Map<String, dynamic>>.from(result);
    });
    final auteursParId = {
      for (final auteur in auteurs) auteur['employe_id'].toString(): auteur,
    };
    for (final demande in demandes) {
      final auteur = auteursParId[demande['cree_par']?.toString()];
      if (auteur != null) demande['auteur'] = auteur;
    }
    return demandes;
  }

  static Future<bool> ajouterDepense(
    String libelle,
    int montant,
    String modeRetrait, { // ESPECE ou MOMO
    String description = '',
    bool recompensee = false,
  }) async {
    final employe = await getEmployeConnecte();
    if (employe == null) {
      throw StateError('Aucun employé connecté pour enregistrer la dépense.');
    }

    final maintenant = DateTime.now().toUtc().toIso8601String();
    final statut = switch (employe.role) {
      'PROPRIETAIRE' => 'VALIDEE',
      'GESTIONNAIRE' => 'EN_ATTENTE_PROPRIETAIRE',
      'VENDEUR' => 'EN_ATTENTE_GESTIONNAIRE',
      _ => throw StateError(
        'Le rôle ${employe.role} ne peut pas créer de dépense.',
      ),
    };

    final depense = <String, dynamic>{
      'libelle': libelle,
      'montant': montant,
      'cree_par': employe.id,
      'statut_validation': statut,
      'mode_retrait': modeRetrait,
      'description': description.trim().isEmpty ? libelle : description.trim(),
    };

    if (employe.role == 'PROPRIETAIRE') {
      depense['validee_par_proprietaire'] = employe.id;
      depense['validee_le_proprietaire'] = maintenant;
    }
    if (recompensee) {
      if (employe.role != 'PROPRIETAIRE') {
        throw StateError('Seul le propriétaire peut récompenser une dépense.');
      }
      depense['recompensee'] = true;
    }

    await client.from('depenses').insert(depense).select('id').single();
    return statut != 'VALIDEE';
  }

  static Future<void> validerDepense(
    String depenseId, {
    bool recompensee = false,
  }) async {
    final employe = await getEmployeConnecte();
    if (employe == null) {
      throw StateError('Aucun employé connecté pour valider la dépense.');
    }
    if (recompensee && employe.role != 'PROPRIETAIRE') {
      throw StateError('Seul le propriétaire peut récompenser une dépense.');
    }
    if (employe.role == 'GESTIONNAIRE') {
      await client.rpc(
        'traiter_depense_gestionnaire',
        params: {
          'p_depense_id': depenseId,
          'p_approuver': true,
          'p_motif': null,
        },
      );
      return;
    }

    final maintenant = DateTime.now().toUtc().toIso8601String();
    if (employe.role != 'PROPRIETAIRE') {
      throw StateError('Seul le gestionnaire ou le propriétaire peut valider.');
    }
    if (recompensee) {
      await client.rpc(
        'valider_depense_avec_recompense',
        params: {'p_depense_id': depenseId},
      );
      return;
    }
    final result = await client
        .from('depenses')
        .update({
          'statut_validation': 'VALIDEE',
          'validee_par_proprietaire': employe.id,
          'validee_le_proprietaire': maintenant,
        })
        .eq('id', depenseId)
        .select('id');
    if (result.isEmpty) {
      throw StateError('La dépense est déjà traitée ou inaccessible.');
    }
  }

  static Future<void> refuserDepense(String depenseId, String? motif) async {
    final employe = await getEmployeConnecte();
    if (employe == null ||
        !{'GESTIONNAIRE', 'PROPRIETAIRE'}.contains(employe.role)) {
      throw StateError('Seul le gestionnaire ou le propriétaire peut refuser.');
    }
    final motifSaisi = motif?.trim();
    final motifFacultatif = motifSaisi == null || motifSaisi.isEmpty
        ? null
        : motifSaisi;
    if (employe.role == 'GESTIONNAIRE') {
      await client.rpc(
        'traiter_depense_gestionnaire',
        params: {
          'p_depense_id': depenseId,
          'p_approuver': false,
          'p_motif': motifFacultatif,
        },
      );
      return;
    }

    final maintenant = DateTime.now().toUtc().toIso8601String();
    final changements = <String, dynamic>{
      'statut_validation': 'REFUSEE',
      'refusee_par': employe.id,
      'refusee_le': maintenant,
      'motif_refus': motifFacultatif,
    };
    final result = await client
        .from('depenses')
        .update(changements)
        .eq('id', depenseId)
        .select('id');
    if (result.isEmpty) {
      throw StateError('La dépense est déjà traitée ou inaccessible.');
    }
  }

  static Future<List<Map<String, dynamic>>> getNotificationsDepenses() async {
    final employe = await getEmployeConnecte();
    if (employe == null) return [];
    final result = await client
        .from('notifications_depenses')
        .select('id, depense_id, type, message, created_at, notifie_le')
        .eq('employe_id', employe.id)
        .isFilter('notifie_le', null)
        .order('created_at');
    return List<Map<String, dynamic>>.from(result);
  }

  static Future<void> marquerNotificationDepense(String notificationId) async {
    await client
        .from('notifications_depenses')
        .update({'notifie_le': DateTime.now().toUtc().toIso8601String()})
        .eq('id', notificationId);
  }

  // ===== APPROVISIONNEMENTS =====
  static Future<List<Map<String, dynamic>>> getApprovisionnements() async {
    final res = await client.rpc('get_approvisionnements');
    return List<Map<String, dynamic>>.from(res);
  }

  static Future<List<Map<String, dynamic>>> getDemandesApprovisionnement({
    bool archivees = false,
  }) async {
    final result = await client.rpc(
      archivees
          ? 'get_demandes_approvisionnement_archivees'
          : 'get_demandes_approvisionnement',
    );
    return List<Map<String, dynamic>>.from(result as List);
  }

  static Future<void> archiverDemandeApprovisionnement(String demandeId) async {
    await client.rpc(
      'archiver_demande_approvisionnement',
      params: {'p_demande_id': demandeId},
    );
  }

  static Future<void> supprimerDemandeApprovisionnementArchivee(
    String demandeId,
  ) async {
    await client.rpc(
      'supprimer_demande_approvisionnement_archivee',
      params: {'p_demande_id': demandeId},
    );
  }

  static Future<Map<String, dynamic>> demanderApprovisionnement({
    required String code,
    required int quantite,
  }) async {
    final result = await client.rpc(
      'demander_approvisionnement',
      params: {'p_code': code, 'p_quantite': quantite},
    );
    return Map<String, dynamic>.from(result as Map);
  }

  static Future<Map<String, dynamic>> deciderDemandeApprovisionnement({
    required String demandeId,
    required bool approuver,
    String? fournisseur,
    String? motif,
  }) async {
    final result = await client.rpc(
      'decider_demande_approvisionnement',
      params: {
        'p_demande_id': demandeId,
        'p_approuver': approuver,
        'p_fournisseur': fournisseur,
        'p_motif': motif,
      },
    );
    return Map<String, dynamic>.from(result as Map);
  }

  static Future<List<Map<String, dynamic>>>
  getNotificationsApprovisionnement() async {
    final result = await client.rpc('get_notifications_approvisionnement');
    return List<Map<String, dynamic>>.from(result as List);
  }

  static Future<void> marquerNotificationApprovisionnement(String id) async {
    await client.rpc(
      'marquer_notification_approvisionnement',
      params: {'p_notification_id': id},
    );
  }

  // ===== FOURNISSEURS =====
  static Future<List<String>> getFournisseurs() async {
    final res = await client
        .from('fournisseurs')
        .select('nom')
        .eq('actif', true)
        .order('nom');
    return (res as List).map((e) => e['nom'].toString()).toList();
  }

  static Future<List<Map<String, dynamic>>> getFournisseursDetails() async {
    final res = await client
        .from('fournisseurs')
        .select('id, nom, contact, localisation')
        .eq('actif', true)
        .order('nom');
    return List<Map<String, dynamic>>.from(res);
  }

  static Future<void> ajouterFournisseur({
    required String nom,
    required String contact,
    required String localisation,
  }) async {
    await client.from('fournisseurs').insert({
      'nom': nom.trim(),
      'contact': contact.trim(),
      'localisation': localisation,
      'actif': true,
    });
  }

  static Future<void> modifierLocalisationFournisseur(
    String id,
    String localisation,
  ) async {
    await client
        .from('fournisseurs')
        .update({'localisation': localisation})
        .eq('id', id);
  }

  static Future<String?> getTauxChangeUsd() async {
    final result = await client.rpc('get_taux_change_usd');
    return result?.toString();
  }

  static Future<void> definirTauxChangeUsd(String taux) async {
    await client.rpc('definir_taux_change_usd', params: {'p_taux': taux});
  }

  static Future<Produit> creerArticlePhotoBon({
    required String fournisseurId,
    required String nom,
    required String montant,
    required int prixVente,
    required String taux,
    required String localisation,
    required String photo,
  }) async {
    final result = await client.rpc(
      'creer_article_photo_bon_devise',
      params: {
        'p_fournisseur_id': fournisseurId,
        'p_nom': nom,
        'p_montant': montant,
        'p_prix_vente': prixVente,
        'p_taux_attendu': taux,
        'p_localisation_attendue': localisation,
        'p_photo': photo,
      },
    );
    final article = Map<String, dynamic>.from(result as Map);
    return Produit(
      article['code'].toString(),
      article['nom'].toString(),
      (article['prix_vente'] as num).toInt(),
      (article['quantite'] as num).toInt(),
      article['categorie'].toString(),
      (article['prix_achat'] as num).toInt(),
      imageUrl: article['image_url']?.toString(),
      prixAchatUsd: (article['prix_achat_usd'] as num).toDouble(),
      localisationFournisseur: article['fournisseur_localisation']?.toString(),
      fournisseur: article['fournisseur_nom']?.toString(),
    );
  }

  static Future<void> supprimerFournisseur(String id) async {
    await client
        .from('fournisseurs')
        .update({
          'actif': false,
          'archived_at': DateTime.now().toUtc().toIso8601String(),
        })
        .eq('id', id);
  }

  static Future<List<Map<String, dynamic>>> getCommandesFournisseurs({
    bool administrateur = false,
  }) async {
    final res = await client.rpc(
      administrateur
          ? 'consulter_bons_fournisseurs_administrateur'
          : 'get_bons_fournisseurs_devise',
    );
    return List<Map<String, dynamic>>.from(res as List);
  }

  static Future<void> marquerBonFournisseurLivre(String bonId) async {
    await client.rpc(
      'marquer_bon_fournisseur_livre',
      params: {'p_bon_id': bonId},
    );
  }

  static Future<void> confirmerLivraisonFournisseurReportee(
    String bonId,
  ) async {
    await client.rpc(
      'confirmer_livraison_fournisseur_reportee',
      params: {'p_bon_id': bonId},
    );
  }

  static Future<void> marquerLigneFournisseurLivree(String ligneId) async {
    await client.rpc(
      'marquer_ligne_fournisseur_livree',
      params: {'p_ligne_id': ligneId},
    );
  }

  static Future<Map<String, dynamic>> creerPanierPartage() async =>
      Map<String, dynamic>.from(
        await client.rpc('creer_panier_partage') as Map,
      );

  static Future<String?> rejoindrePanierPartage(String invitation) async {
    final resultat = await client.rpc(
      'rejoindre_panier_partage',
      params: {'p_invitation': invitation.trim()},
    );
    if (resultat == null) return null;
    if (resultat is! String) {
      throw const FormatException('Réponse de code d’invitation invalide.');
    }
    return resultat;
  }

  static Future<Map<String, dynamic>> lirePanierPartage(
    String panierId,
  ) async => Map<String, dynamic>.from(
    await client.rpc('lire_panier_partage', params: {'p_panier': panierId})
        as Map,
  );

  static Future<Map<String, dynamic>> modifierPanierPartage({
    required String panierId,
    required String operationId,
    required String code,
    required String action,
    required bool archiveConfirme,
  }) async => Map<String, dynamic>.from(
    await client.rpc(
          'modifier_panier_partage',
          params: {
            'p_panier': panierId,
            'p_operation': operationId,
            'p_code': code,
            'p_action': action,
            'p_archive_confirme': archiveConfirme,
          },
        )
        as Map,
  );

  static Future<Map<String, dynamic>> fermerPanierPartage(
    String panierId,
    String cle,
  ) async => Map<String, dynamic>.from(
    await client.rpc(
          'fermer_panier_partage',
          params: {'p_panier': panierId, 'p_cle': cle},
        )
        as Map,
  );

  static Stream<void> suivrePanierPartage(String panierId) {
    late final StreamController<void> controleur;
    RealtimeChannel? canal;
    controleur = StreamController<void>(
      onListen: () {
        canal = client.channel('panier-partage-$panierId')
          ..onPostgresChanges(
            event: PostgresChangeEvent.update,
            schema: 'public',
            table: 'evenements_panier_partage',
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'panier_id',
              value: panierId,
            ),
            callback: (_) => controleur.add(null),
          )
          ..subscribe((statut, erreur) {
            if (statut == RealtimeSubscribeStatus.subscribed) {
              controleur.add(null);
            } else if (statut == RealtimeSubscribeStatus.channelError ||
                statut == RealtimeSubscribeStatus.timedOut) {
              controleur.addError(
                StateError('Synchronisation du panier interrompue : $erreur'),
              );
            }
          });
      },
      onCancel: () async {
        final actif = canal;
        if (actif != null) await client.removeChannel(actif);
      },
    );
    return controleur.stream;
  }

  static Future<Map<String, dynamic>> getCommandeFournisseurPourReception(
    String commandeId,
  ) async {
    final commandes = await getCommandesFournisseurs();
    for (final commande in commandes) {
      if (commande['id']?.toString() == commandeId) return commande;
    }
    throw StateError('Bon de commande inaccessible ou introuvable.');
  }

  /// Ajoute groupe_id (et son libellé si demandé) aux lignes d'un RPC.
  /// Sans effet hors profil propriétaire : aucun groupe n'est renvoyé.
  static Future<List<Map<String, dynamic>>> _ajouterGroupeId(
    List<Map<String, dynamic>> lignes,
    String entite, {
    bool avecLibelle = false,
  }) async {
    final groupes = await getGroupesEntites(entite);
    if (groupes.isEmpty) return lignes;
    Map<String, String> libelles = {};
    if (avecLibelle) {
      try {
        libelles = {
          for (final g in await getGroupes())
            g['id'].toString(): g['label'].toString(),
        };
      } catch (_) {}
    }
    return [
      for (final l in lignes)
        {
          ...l,
          'groupe_id': l['groupe_id'] ?? groupes[l['id']?.toString()],
          if (avecLibelle && libelles[groupes[l['id']?.toString()]] != null)
            'groupe': {'label': libelles[groupes[l['id']?.toString()]]},
        },
    ];
  }

  static Future<void> archiverBonFournisseur(String id) async {
    await client.rpc('archiver_bon_fournisseur', params: {'p_commande_id': id});
  }

  static Future<void> supprimerBonFournisseurArchive(String id) async {
    await client.rpc(
      'supprimer_bon_fournisseur_archive',
      params: {'p_commande_id': id},
    );
  }

  static Future<void> restaurerBonFournisseur(String id) async {
    await client.rpc(
      'restaurer_bon_fournisseur',
      params: {'p_commande_id': id},
    );
  }

  static Future<ArticleScanVente?> rechercherArticleScanVente(
    String code,
  ) async {
    final result = await client.rpc(
      'rechercher_article_scan_vente',
      params: {'p_code': code.trim()},
    );
    if (result is! List || result.length > 1) {
      throw const FormatException('Réponse de recherche article invalide.');
    }
    if (result.isEmpty) return null;
    final ligne = Map<String, dynamic>.from(result.single as Map);
    if (ligne['code'] is! String ||
        ligne['nom'] is! String ||
        ligne['prix_vente'] is! int ||
        ligne['quantite'] is! int ||
        ligne['actif'] is! bool ||
        ligne['supprime_definitivement'] is! bool) {
      throw const FormatException('Données de l’article scanné invalides.');
    }
    return ArticleScanVente(
      produit: Produit(
        ligne['code'] as String,
        ligne['nom'] as String,
        ligne['prix_vente'] as int,
        ligne['quantite'] as int,
        ligne['categorie']?.toString() ?? '',
        0,
        imageUrl: ligne['image_url']?.toString(),
      ),
      archive:
          ligne['actif'] == false || ligne['supprime_definitivement'] == true,
    );
  }

  static Future<List<Map<String, dynamic>>> getStatutsArticlesCommandeVente(
    String commandeId,
  ) async {
    final result = await client.rpc(
      'get_statuts_articles_commande_vente',
      params: {'p_commande_id': commandeId},
    );
    return List<Map<String, dynamic>>.from(result as List);
  }

  static Future<void> definirAccesReceptionFournisseur(
    String commandeId,
    bool autorise,
  ) async {
    await client.rpc(
      'definir_acces_reception_fournisseur',
      params: {'p_commande_id': commandeId, 'p_autorise': autorise},
    );
  }

  static Future<bool> verifierAccesReceptionFournisseur(
    String commandeId,
  ) async {
    final result = await client.rpc(
      'verifier_acces_reception_fournisseur',
      params: {'p_commande_id': commandeId},
    );
    return result as bool;
  }

  static Future<Map<String, dynamic>> creerCommandeFournisseur({
    required String fournisseurId,
    required DateTime datePrevue,
    required List<Map<String, dynamic>> lignes,
    required String? tauxAttendu,
    String? simulationId,
    String? groupeId,
    DateTime? nouveauDebutSimulation,
  }) async {
    if (nouveauDebutSimulation != null && simulationId == null) {
      throw ArgumentError(
        'Une simulation est nécessaire pour changer sa date.',
      );
    }
    if (simulationId == null && groupeId == null) {
      throw ArgumentError(
        'Veuillez sélectionner un groupe pour cette commande.',
      );
    }
    final result = await client.rpc(
      simulationId == null
          ? 'creer_bon_fournisseur_devise'
          : nouveauDebutSimulation != null
          ? 'creer_bon_simulation_petite_quantite'
          : 'creer_bon_fournisseur_simulation',
      params: {
        'p_fournisseur_id': fournisseurId,
        'p_date_prevue': datePrevue.toIso8601String().substring(0, 10),
        'p_lignes': lignes,
        'p_taux_attendu': tauxAttendu,
        if (simulationId != null) 'p_simulation_id': simulationId,
        if (simulationId == null) 'p_groupe_id': groupeId,
        if (nouveauDebutSimulation != null)
          'p_nouveau_debut': nouveauDebutSimulation.toIso8601String().substring(
            0,
            10,
          ),
      },
    );
    return Map<String, dynamic>.from(result as Map);
  }

  static Future<List<Map<String, dynamic>>> getLignesCommandeFournisseur(
    String commandeId, {
    bool administrateur = false,
  }) async {
    final result = await client.rpc(
      administrateur
          ? 'consulter_lignes_bon_fournisseur_administrateur'
          : 'get_lignes_bon_fournisseur_devise',
      params: {'p_commande_id': commandeId},
    );
    return List<Map<String, dynamic>>.from(result as List);
  }

  static Future<void> creerSousBonFournisseur({
    required String bonId,
    required String cleOperation,
    required List<Map<String, dynamic>> lignes,
  }) async {
    await client.rpc(
      'creer_sous_bon_fournisseur',
      params: {
        'p_bon_id': bonId,
        'p_cle_operation': cleOperation,
        'p_lignes': lignes,
      },
    );
  }

  static Future<String> modifierPhotosBonFournisseur({
    required String bonId,
    required String version,
    required List<Map<String, String>> photos,
  }) async {
    final result = await client.rpc(
      'modifier_photos_bon_fournisseur',
      params: {'p_bon_id': bonId, 'p_version': version, 'p_photos': photos},
    );
    if (result is! String || DateTime.tryParse(result) == null) {
      throw const FormatException('Version du bon fournisseur indisponible.');
    }
    return result;
  }

  static Future<void> enregistrerReglementFournisseur({
    required String bonId,
    required String cleOperation,
    required String type,
    required String montant,
    required String origine,
    required String? compte,
    required String mode,
    String? remboursementDeId,
    required List<Map<String, dynamic>> lignes,
  }) async {
    if (remboursementDeId != null) {
      await client.rpc(
        'rembourser_reglement_fournisseur',
        params: {
          'p_paiement_initial_id': remboursementDeId,
          'p_cle_operation': cleOperation,
          'p_montant': montant,
          'p_origine': origine,
          'p_compte': compte,
          'p_mode': mode,
          'p_lignes': lignes,
        },
      );
      return;
    }
    await client.rpc(
      'enregistrer_reglement_fournisseur',
      params: {
        'p_bon_id': bonId,
        'p_cle_operation': cleOperation,
        'p_type': type,
        'p_montant': montant,
        'p_origine': origine,
        'p_compte': compte,
        'p_mode': mode,
        'p_lignes': lignes,
      },
    );
  }

  static Future<List<Map<String, dynamic>>> getReglementsFournisseur(
    String bonId,
  ) async {
    final result = await client.rpc(
      'get_reglements_fournisseur',
      params: {'p_bon_id': bonId},
    );
    return List<Map<String, dynamic>>.from(result as List);
  }

  static Future<void> retournerReglementFournisseur(
    String paiementInitialId,
    String cleOperation,
  ) async {
    await client.rpc(
      'retourner_reglement_fournisseur',
      params: {
        'p_paiement_initial_id': paiementInitialId,
        'p_cle_operation': cleOperation,
      },
    );
  }

  static Future<void> marquerBonFournisseurPaye(String commandeId) async {
    await client.rpc(
      'marquer_bon_fournisseur_paye',
      params: {'p_commande_id': commandeId},
    );
  }

  static Future<void> modifierBonFournisseur({
    required String commandeId,
    required String version,
    required List<Map<String, dynamic>> lignes,
    DateTime? nouveauDebutSimulation,
  }) async {
    await client.rpc(
      nouveauDebutSimulation == null
          ? 'modifier_bon_fournisseur'
          : 'modifier_bon_petite_quantite',
      params: {
        'p_commande_id': commandeId,
        'p_version': version,
        'p_lignes': lignes,
        if (nouveauDebutSimulation != null)
          'p_nouveau_debut': nouveauDebutSimulation.toIso8601String().substring(
            0,
            10,
          ),
      },
    );
  }

  static Future<void> modifierSousBonFournisseur({
    required String sousBonId,
    required String version,
    required List<Map<String, dynamic>> lignes,
  }) async {
    await client.rpc(
      'modifier_sous_bon_fournisseur',
      params: {
        'p_sous_bon_id': sousBonId,
        'p_version': version,
        'p_lignes': lignes,
      },
    );
  }

  static Stream<void> suivreReceptionFournisseur(String commandeId) {
    late final StreamController<void> controleur;
    RealtimeChannel? canal;
    controleur = StreamController<void>(
      onListen: () {
        final numero = _numeroSuiviReception++;
        canal = client.channel('reception-fournisseur-$commandeId-$numero')
          ..onPostgresChanges(
            event: PostgresChangeEvent.insert,
            schema: 'public',
            table: 'evenements_reception_fournisseur',
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'commande_id',
              value: commandeId,
            ),
            callback: (_) => controleur.add(null),
          )
          ..onPostgresChanges(
            event: PostgresChangeEvent.update,
            schema: 'public',
            table: 'evenements_reception_fournisseur',
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'commande_id',
              value: commandeId,
            ),
            callback: (_) => controleur.add(null),
          )
          ..subscribe((statut, erreur) {
            if (statut == RealtimeSubscribeStatus.subscribed) {
              controleur.add(null);
            } else if (statut == RealtimeSubscribeStatus.channelError ||
                statut == RealtimeSubscribeStatus.timedOut) {
              controleur.addError(
                StateError(
                  'Synchronisation de la réception interrompue : $erreur',
                ),
              );
            }
          });
      },
      onCancel: () async {
        final actif = canal;
        if (actif != null) await client.removeChannel(actif);
      },
    );
    return controleur.stream;
  }

  static Future<Map<String, dynamic>> receptionnerLigneCommande(
    String commandeId,
    String code, {
    String? ligneId,
  }) async {
    final result = await client.rpc(
      ligneId == null
          ? 'receptionner_ligne_commande'
          : 'receptionner_commande_fournisseur_ligne',
      params: {
        'p_commande_id': commandeId,
        'p_code': code,
        if (ligneId != null) 'p_ligne_id': ligneId,
      },
    );
    return Map<String, dynamic>.from(result as Map);
  }

  static Future<Map<String, dynamic>> annulerReceptionLigneFournisseur(
    String commandeId,
    String ligneId,
  ) async {
    final result = await client.rpc(
      'annuler_reception_ligne_fournisseur',
      params: {'p_commande_id': commandeId, 'p_ligne_id': ligneId},
    );
    return Map<String, dynamic>.from(result as Map);
  }

  static Future<void> terminerReceptionCommande(
    String commandeId, {
    required bool accepterEcart,
  }) async {
    await client.rpc(
      'terminer_reception_commande',
      params: {'p_commande_id': commandeId, 'p_accepter_ecart': accepterEcart},
    );
  }

  static Future<String> regenererCodeBarresArticle(String codeActuel) async {
    final result = await client.rpc(
      'regenerer_code_barres_article',
      params: {'p_code_actuel': codeActuel},
    );
    return result as String;
  }

  static Future<List<Map<String, dynamic>>>
  getDemandesCodeBarresArticles() async {
    final result = await client.rpc('get_etat_demandes_code_barres');
    return List<Map<String, dynamic>>.from(result as List);
  }

  static Future<void> demanderNouveauCodeBarres(String code) async {
    await client.rpc('demander_nouveau_code_barres', params: {'p_code': code});
  }

  static Future<String> validerDemandeCodeBarres(String demandeId) async {
    final result = await client.rpc(
      'valider_demande_code_barres',
      params: {'p_demande_id': demandeId},
    );
    return result as String;
  }

  static Future<void> refuserDemandeCodeBarres(String demandeId) async {
    await client.rpc(
      'refuser_demande_code_barres',
      params: {'p_demande_id': demandeId},
    );
  }

  static Future<void> confirmerDecisionCodeBarres(String demandeId) async {
    await client.rpc(
      'confirmer_decision_code_barres',
      params: {'p_demande_id': demandeId},
    );
  }

  static Future<List<Map<String, dynamic>>> getNotificationsDemandesCodeBarres({
    bool nonLues = false,
  }) async {
    final notifications = await _lirePages((debut, fin) async {
      var requete = client.rpc('get_notifications_demandes_code_barres');
      if (nonLues) requete = requete.isFilter('lue_le', null);
      final result = await requete
          .order('cree_le', ascending: false)
          .order('id', ascending: false)
          .range(debut, fin);
      return List<Map<String, dynamic>>.from(result);
    });
    if (notifications.any(
      (n) =>
          n['id'] is! String ||
          n['demande_id'] is! String ||
          n['produit'] is! String ||
          n['article_code'] is! String ||
          n['demandeur_nom'] is! String ||
          n['statut'] is! String,
    )) {
      throw const FormatException('Notification de code-barres invalide.');
    }
    return notifications;
  }

  static Future<void> marquerNotificationDemandeCodeBarres(
    String notificationId, {
    required bool lue,
  }) async {
    await client.rpc(
      'marquer_notification_demande_code_barres',
      params: {'p_id': notificationId, 'p_lue': lue},
    );
  }

  static Future<List<Map<String, dynamic>>> getNotificationsEmploye() async {
    final result = await client.rpc('get_notifications_employe');
    return List<Map<String, dynamic>>.from(result as List);
  }

  static Future<void> marquerNotificationEmploye(
    String notificationId, {
    required bool lue,
  }) async {
    await client.rpc(
      'marquer_notification_employe',
      params: {'p_notification_id': notificationId, 'p_lue': lue},
    );
  }

  static Future<void> supprimerNotificationEmploye(
    String notificationId,
  ) async {
    await client.rpc(
      'supprimer_notification_employe',
      params: {'p_notification_id': notificationId},
    );
  }

  static Future<List<Map<String, dynamic>>> getCommandesVente() async {
    Future<List<Map<String, dynamic>>> lire({
      required bool avecArchive,
    }) => _lirePages((debut, fin) async {
      final colonnes = avecArchive
          ? 'id, reference, cree_par, client, contact_gestionnaire_autorise, adresse_livraison, statut, paiement, total, montant_marchandise, frais_livraison, motif_retour, cree_le, archive_le, archive_restauree_le, prise_en_charge_le, livree_le, annulee_le, livreur_id, updated_at, commentaire'
          : 'id, reference, cree_par, client, contact_gestionnaire_autorise, adresse_livraison, statut, paiement, total, montant_marchandise, frais_livraison, motif_retour, cree_le, prise_en_charge_le, livree_le, annulee_le, livreur_id, updated_at, commentaire';
      final result = await client
          .from('commandes_vente')
          .select(colonnes)
          .order('cree_le', ascending: false)
          .order('id', ascending: false)
          .range(debut, fin);
      return List<Map<String, dynamic>>.from(result);
    });
    late final List<Map<String, dynamic>> lignes;
    try {
      lignes = await lire(avecArchive: true);
    } on PostgrestException catch (error) {
      final colonneArchiveAbsente =
          (error.code == '42703' || error.code == 'PGRST204') &&
          error.message.contains('archive_le');
      if (!colonneArchiveAbsente) rethrow;
      lignes = await lire(avecArchive: false);
      for (final commande in lignes) {
        commande['archive_le'] = null;
      }
    }
    return _ajouterGroupeId(lignes, 'commandes_vente', avecLibelle: true);
  }

  static Future<void> archiverCommandeVente(String commandeId) async {
    await client.rpc(
      'archiver_commande_vente',
      params: {'p_commande_id': commandeId},
    );
  }

  static Future<void> restaurerCommandeVente(String commandeId) async {
    await client.rpc(
      'restaurer_commande_vente',
      params: {'p_commande_id': commandeId},
    );
  }

  static Future<void> modifierCommandeVenteEnAttente({
    required String id,
    required String version,
    required String client,
    required String telephone,
    required String adresse,
    required int frais,
    required List<Map<String, dynamic>> lignes,
  }) async {
    await Supa.client.rpc(
      'modifier_commande_vente_en_attente',
      params: {
        'p_commande_id': id,
        'p_version': version,
        'p_client': client,
        'p_telephone': telephone,
        'p_adresse': adresse,
        'p_frais': frais,
        'p_lignes': lignes,
      },
    );
  }

  static Future<void> modifierContactCommandeVente(
    String id,
    String telephone,
  ) async {
    await client.rpc(
      'modifier_contact_commande_vente',
      params: {'p_commande_id': id, 'p_telephone': telephone},
    );
  }

  static Future<void> autoriserContactCommandeVente(
    String id,
    bool autorise,
  ) async {
    await client.rpc(
      'autoriser_contact_commande_vente',
      params: {'p_commande_id': id, 'p_autorise': autorise},
    );
  }

  static Future<Map<String, dynamic>> getDemandeContactCommandeVente(
    String id,
  ) async {
    final result = await client.rpc(
      'get_demande_contact_commande_vente',
      params: {'p_commande_id': id},
    );
    if (result is! Map || result['en_attente'] is! bool) {
      throw const FormatException('Demande de contact invalide.');
    }
    return Map<String, dynamic>.from(result);
  }

  static Future<void> traiterDemandeContactCommandeVente(
    String id,
    bool accepter,
  ) async {
    await client.rpc(
      'traiter_demande_contact_commande_vente',
      params: {'p_commande_id': id, 'p_accepter': accepter},
    );
  }

  static Future<Map<String, dynamic>> getCommandeVente(String id) async {
    final result = await client
        .from('commandes_vente')
        .select(
          'id, reference, cree_par, client, contact_gestionnaire_autorise, adresse_livraison, statut, paiement, total, montant_marchandise, frais_livraison, motif_retour, cree_le, archive_le, archive_restauree_le, prise_en_charge_le, livree_le, annulee_le, livreur_id, updated_at, commentaire',
        )
        .eq('id', id)
        .maybeSingle();
    if (result == null) {
      throw StateError('Commande introuvable ou inaccessible.');
    }
    final ligne = Map<String, dynamic>.from(result);
    return (await _ajouterGroupeId(
      [ligne],
      'commandes_vente',
      avecLibelle: true,
    )).first;
  }

  static Future<Map<String, dynamic>> getCommandeVenteParReference(
    String reference,
  ) async {
    final result = await client
        .from('commandes_vente')
        .select(
          'id, reference, cree_par, client, contact_gestionnaire_autorise, adresse_livraison, statut, paiement, total, montant_marchandise, frais_livraison, motif_retour, cree_le, archive_le, archive_restauree_le, prise_en_charge_le, livree_le, annulee_le, livreur_id, updated_at, commentaire',
        )
        .eq('reference', reference)
        .maybeSingle();
    if (result == null) {
      throw StateError('Commande introuvable ou inaccessible.');
    }
    return Map<String, dynamic>.from(result);
  }

  static Future<List<Map<String, dynamic>>> getBrouillonsVente() {
    return _lirePages((debut, fin) async {
      final result = await client
          .from('brouillons_vente')
          .select(
            'id, reference, version, modifie_le, suppression_en_cours, client:donnees->>client',
          )
          .isFilter('commande_id', null)
          .order('modifie_le', ascending: false)
          .order('id', ascending: false)
          .range(debut, fin);
      return List<Map<String, dynamic>>.from(result);
    });
  }

  static Future<int> compterBrouillonsVente() {
    return client
        .from('brouillons_vente')
        .count()
        .isFilter('commande_id', null);
  }

  static Future<void> supprimerBrouillonVente({
    required String id,
    required int version,
  }) async {
    Future<void> etape(bool finaliser) async {
      await client.rpc(
        'supprimer_brouillon_vente',
        params: {'p_id': id, 'p_version': version, 'p_finaliser': finaliser},
      );
    }

    await etape(false);
    final stockage = client.storage.from('brouillons-vente');
    while (true) {
      final fichiers = await stockage.list(
        path: id,
        searchOptions: const SearchOptions(limit: 100),
      );
      if (fichiers.isEmpty) break;
      if (fichiers.any(
        (fichier) =>
            fichier.id == null ||
            fichier.name.isEmpty ||
            fichier.name.contains('/'),
      )) {
        throw const FormatException(
          'Contenu du dossier de brouillon invalide.',
        );
      }
      final supprimes = await stockage.remove([
        for (final fichier in fichiers) '$id/${fichier.name}',
      ]);
      if (supprimes.length != fichiers.length) {
        throw StateError('La suppression des photos est incomplète.');
      }
    }
    await etape(true);
  }

  static Future<Map<String, dynamic>> getBrouillonVente(String id) async {
    try {
      final results = await client
          .from('brouillons_vente')
          .select('id, reference, role_creation, donnees, version')
          .eq('id', id)
          .isFilter('commande_id', null);
      if (results.isEmpty) {
        throw StateError('Brouillon vente non trouvé');
      }
      return Map<String, dynamic>.from(results.first);
    } catch (e) {
      throw StateError('Erreur lors de la récupération du brouillon: $e');
    }
  }

  static Future<Map<String, dynamic>> sauverBrouillonVente({
    required String? id,
    required int? version,
    required Map<String, dynamic> donnees,
  }) async {
    final result = await client.rpc(
      'sauver_brouillon_vente',
      params: {'p_id': id, 'p_version': version, 'p_donnees': donnees},
    );
    return Map<String, dynamic>.from(result as Map);
  }

  static Future<Map<String, dynamic>> soumettreBrouillonVente({
    required String id,
    required int version,
    List<Map<String, String>> photos = const [],
    String? paiement,
    String? publiciteId,
    bool retraitALaLivraison = false,
  }) async {
    final result = await client.rpc(
      retraitALaLivraison
          ? 'soumettre_brouillon_avec_retrait'
          : 'soumettre_brouillon_avec_paiement',
      params: {
        'p_id': id,
        'p_version': version,
        'p_photos': photos,
        'p_paiement': paiement,
        'p_publicite_id': publiciteId,
      },
    );
    return Map<String, dynamic>.from(result as Map);
  }

  static Future<List<Map<String, dynamic>>> getCommandesVentesJour(
    DateTime debutJour,
    DateTime finJour,
  ) async {
    return _lirePages((debut, fin) async {
      final result = await client
          .rpc(
            'get_commandes_ventes_jour',
            params: {
              'p_debut': debutJour.toUtc().toIso8601String(),
              'p_fin': finJour.toUtc().toIso8601String(),
            },
          )
          .order('cree_le', ascending: false)
          .order('id', ascending: false)
          .range(debut, fin);
      return List<Map<String, dynamic>>.from(result);
    });
  }

  static Future<List<Map<String, dynamic>>> _lirePages(
    Future<List<Map<String, dynamic>>> Function(int debut, int fin) lire,
  ) async {
    const taillePage = 500;
    final lignes = <Map<String, dynamic>>[];
    for (var debut = 0; ; debut += taillePage) {
      final page = await lire(debut, debut + taillePage - 1);
      lignes.addAll(page);
      if (page.length < taillePage) return lignes;
    }
  }

  static Future<List<Map<String, dynamic>>> getSuiviCommandesVente() async {
    return _lirePages((debut, fin) async {
      final result = await client
          .rpc('get_suivi_commandes_vente')
          .order('commande_id')
          .range(debut, fin);
      return List<Map<String, dynamic>>.from(result);
    });
  }

  static Future<List<Map<String, dynamic>>> getLignesCommandeVente(
    String commandeId, {
    bool inclurePhotosBrouillon = false,
  }) async {
    final colonnes =
        'id, article_id, code, produit, quantite, quantite_confirmee, prix_unitaire, prix_recu_client, prix_propose, prix_a_valider, prix_valide, total, image_produit_url, photo_retour_url'
        '${inclurePhotosBrouillon ? ', photo_proposition_url, photo_selection_client_url' : ''}';
    final result = await client
        .from('commandes_vente_lignes')
        .select(colonnes)
        .eq('commande_id', commandeId)
        .order('produit');
    return List<Map<String, dynamic>>.from(result);
  }

  static Future<void> definirCommentaireCommandeVente(
    String commandeId,
    String commentaire,
  ) async {
    await client.rpc(
      'definir_commentaire_commande_vente',
      params: {'p_commande_id': commandeId, 'p_commentaire': commentaire},
    );
  }

  static Future<void> memoriserPrixVenteArticles(
    Map<String, int> prixParCode,
  ) async {
    if (prixParCode.isEmpty) return;
    await client.rpc(
      'memoriser_prix_vente_articles',
      params: {
        'p_prix': [
          for (final entry in prixParCode.entries)
            {'code': entry.key, 'prix': entry.value},
        ],
      },
    );
  }

  static Future<Map<String, dynamic>> getFactureCommandeVente(String id) async {
    final result = await client.rpc(
      'get_facture_commande_vente',
      params: {'p_commande_id': id},
    );
    return Map<String, dynamic>.from(result as Map);
  }

  static Future<Map<String, dynamic>> creerCommandeVente({
    required String nomClient,
    required String telephone,
    required String adresse,
    required int fraisLivraison,
    required List<Map<String, dynamic>> lignes,
    required List<String> assignees,
    List<Map<String, String>> photos = const [],
    String? paiement,
    String? publiciteId,
    bool retraitALaLivraison = false,
  }) async {
    final result = await client.rpc(
      retraitALaLivraison
          ? 'creer_commande_avec_retrait'
          : 'creer_commande_avec_paiement',
      params: {
        'p_client': nomClient,
        'p_client_telephone': telephone,
        'p_adresse_livraison': adresse,
        'p_frais_livraison': fraisLivraison,
        'p_lignes': lignes,
        'p_assignees': assignees,
        'p_photos': photos,
        'p_paiement': paiement,
        'p_publicite_id': publiciteId,
      },
    );
    return Map<String, dynamic>.from(result as Map);
  }

  static Future<void> rejeterCommandeVenteAValider({
    required String commandeId,
    required String motifRejet,
  }) async {
    await client.rpc(
      'rejeter_commande_vente_a_valider',
      params: {'p_commande_id': commandeId, 'p_motif_rejet': motifRejet},
    );
  }

  /// Enregistre l'acceptation ou le rejet du prix d'une ligne et renvoie la
  /// nouvelle version de la commande.
  static Future<String> deciderPrixLigneVente({
    required String ligneId,
    required bool accepte,
    int? prix,
  }) async {
    final version = await client.rpc(
      'decider_prix_ligne_vente',
      params: {'p_ligne_id': ligneId, 'p_accepte': accepte, 'p_prix': prix},
    );
    return version as String;
  }

  static Future<Map<String, dynamic>> validerCommandeVente({
    required String commandeId,
    required int fraisLivraison,
    required List<Map<String, dynamic>> lignes,
    required List<String> assignees,
    required String paiement,
    bool retraitALaLivraison = false,
  }) async {
    final result = await client.rpc(
      retraitALaLivraison
          ? 'valider_commande_avec_retrait'
          : 'valider_commande_avec_paiement',
      params: {
        'p_commande_id': commandeId,
        'p_frais_livraison': fraisLivraison,
        'p_lignes': lignes,
        'p_assignees': assignees,
        'p_paiement': paiement,
      },
    );
    return Map<String, dynamic>.from(result as Map);
  }

  static Future<List<Map<String, dynamic>>> getModificationsCommandeVente(
    String commandeId,
  ) async {
    final result = await client
        .from('commandes_vente_modifications')
        .select('acteur_nom, avant, apres, action, motif, created_at')
        .eq('commande_id', commandeId)
        .order('created_at', ascending: false)
        .order('id', ascending: false);
    return List<Map<String, dynamic>>.from(result);
  }

  static Future<void> demanderRetourCommandeVente({
    required String commandeId,
    required String motif,
    required List<Map<String, String>> photos,
  }) async {
    await client.rpc(
      'demander_retour_commande_vente',
      params: {
        'p_commande_id': commandeId,
        'p_motif': motif,
        'p_photos': photos,
      },
    );
  }

  static Future<Map<String, dynamic>> deciderRetourCommandeVente({
    required String commandeId,
    required bool confirmer,
    String? motifRefus,
  }) async {
    final result = await client.rpc(
      'decider_retour_commande_vente',
      params: {
        'p_commande_id': commandeId,
        'p_confirmer': confirmer,
        'p_motif_refus': motifRefus,
      },
    );
    return Map<String, dynamic>.from(result as Map);
  }

  static Future<Map<String, dynamic>> terminerImpressionRetourCommandeVente(
    String commandeId,
  ) async {
    final result = await client.rpc(
      'terminer_impression_retour_commande_vente',
      params: {'p_commande_id': commandeId},
    );
    return Map<String, dynamic>.from(result as Map);
  }

  static Future<List<Map<String, dynamic>>>
  getNotificationsCommandesVenteNonNotifiees() async {
    final result = await client
        .from('notifications_commandes_vente')
        .select('id, type, message, commande_vente_id')
        .isFilter('notifie_le', null)
        .order('created_at');
    return List<Map<String, dynamic>>.from(result);
  }

  static Future<void> marquerNotificationCommandeVente(String id) async {
    await client.rpc(
      'marquer_notification_commande_vente',
      params: {'p_notification_id': id},
    );
  }

  static Future<List<Map<String, dynamic>>> listerDemandesPublicite(
    String publiciteId,
  ) async {
    final result = await client.rpc(
      'lister_demandes_publicite',
      params: {'p_publicite_id': publiciteId},
    );
    return List<Map<String, dynamic>>.from(result);
  }

  static Future<Map<String, dynamic>> getDemandePublicitaire(String id) async {
    final result = await client.rpc(
      'get_demande_publicitaire',
      params: {'p_demande_id': id},
    );
    return Map<String, dynamic>.from(result as Map);
  }

  static Future<void> modifierStatutDemandePublicitaire(
    String id,
    String statut,
  ) async {
    await client.rpc(
      'modifier_statut_demande_publicitaire',
      params: {'p_demande_id': id, 'p_statut': statut},
    );
  }

  static Future<List<Map<String, dynamic>>>
  getNotificationsDemandesPublicitaires({bool nonLues = false}) async {
    var requete = client
        .from('notifications_demandes_publicitaires')
        .select('id, demande_id, message, cree_le, lue_le');
    if (nonLues) requete = requete.isFilter('lue_le', null);
    final result = await requete.order('cree_le', ascending: false);
    return List<Map<String, dynamic>>.from(result);
  }

  static Future<void> lireNotificationDemandePublicitaire(String id) async {
    await client.rpc(
      'lire_notification_demande_publicitaire',
      params: {'p_notification_id': id},
    );
  }

  static Future<List<Map<String, dynamic>>>
  listerNotificationsDemandesPublicitaires() async {
    final result = await client.rpc(
      'lister_notifications_demandes_publicitaires',
    );
    return List<Map<String, dynamic>>.from(result);
  }

  static Future<Map<String, Map<String, dynamic>>>
  resumeDemandesPublicites() async {
    final result = await client.rpc('resume_demandes_publicites');
    return {
      for (final ligne in result as List)
        (ligne as Map)['publicite_id'].toString(): Map<String, dynamic>.from(
          ligne,
        ),
    };
  }

  static Future<void> modifierDemandePublicitaire({
    required String demandeId,
    String? nomClient,
    String? telephone,
    required List<Map<String, Object?>> lignes,
  }) async {
    await client.rpc(
      'modifier_demande_publicitaire',
      params: {
        'p_demande_id': demandeId,
        'p_client': nomClient,
        'p_telephone': telephone,
        'p_lignes': lignes,
      },
    );
  }

  static Future<List<Map<String, dynamic>>> listerEmployesAssignablesPublicite(
    String publiciteId,
  ) async {
    final result = await client.rpc(
      'lister_employes_assignables_publicite',
      params: {'p_publicite_id': publiciteId},
    );
    return List<Map<String, dynamic>>.from(result);
  }

  static Future<void> assignerDemandePublicitaire(
    String demandeId,
    String? employeId,
  ) async {
    await client.rpc(
      'assigner_demande_publicitaire',
      params: {'p_demande_id': demandeId, 'p_employe_id': employeId},
    );
  }

  static Future<Map<String, dynamic>> convertirDemandePublicitaire({
    required String demandeId,
    required String adresse,
    required int frais,
    required List<Map<String, dynamic>> lignes,
  }) async {
    final result = await client.rpc(
      'convertir_demande_publicitaire',
      params: {
        'p_demande_id': demandeId,
        'p_adresse': adresse,
        'p_frais': frais,
        'p_lignes': lignes,
      },
    );
    return Map<String, dynamic>.from(result as Map);
  }

  static Future<Map<String, dynamic>> scannerCommandeVente(
    String commandeId,
    String code,
  ) async {
    final result = await client.rpc(
      'scanner_commande_vente',
      params: {'p_commande_id': commandeId, 'p_code': code},
    );
    return Map<String, dynamic>.from(result as Map);
  }

  static Future<Map<String, dynamic>> confirmerLivraisonCommandeVente(
    String commandeId,
    String paiement,
  ) async {
    final result = await client.rpc(
      'confirmer_livraison_commande_vente',
      params: {'p_commande_id': commandeId, 'p_paiement': paiement},
    );
    return Map<String, dynamic>.from(result as Map);
  }

  static Future<bool> peutLivrerDirectement(String commandeId) async {
    final result = await client.rpc(
      'peut_livrer_directement',
      params: {'p_commande_id': commandeId},
    );
    return result as bool;
  }

  static Future<void> confirmerLivraisonDirecte(
    String commandeId,
    String paiement,
  ) async {
    await client.rpc(
      'confirmer_livraison_directe',
      params: {'p_commande_id': commandeId, 'p_paiement': paiement},
    );
  }

  static Future<List<Map<String, dynamic>>> getMesLivraisons() async {
    final result = await client.rpc('get_mes_livraisons');
    return List<Map<String, dynamic>>.from(result as List);
  }

  static Future<List<Map<String, dynamic>>> getRetraitsLivraison() async {
    final result = await client.rpc('get_retraits_livraison');
    return List<Map<String, dynamic>>.from(result as List);
  }

  static Future<Map<String, dynamic>> getRetraitLivraison(
    String commandeId,
  ) async {
    final result = await client.rpc(
      'get_retrait_livraison',
      params: {'p_commande_id': commandeId},
    );
    return Map<String, dynamic>.from(result as Map);
  }

  static Future<void> scannerRetraitLivraison(
    String commandeId,
    String code, {
    String? ligneId,
  }) async {
    await client.rpc(
      ligneId == null
          ? 'scanner_retrait_livraison'
          : 'scanner_retrait_livraison_ligne',
      params: {
        'p_commande_id': commandeId,
        'p_code': code,
        if (ligneId != null) 'p_ligne_id': ligneId,
      },
    );
  }

  static Future<void> confirmerRetraitLivraison(String commandeId) async {
    await client.rpc(
      'confirmer_retrait_livraison',
      params: {'p_commande_id': commandeId},
    );
  }

  static Future<void> confirmerRetourLivraison(String commandeId) async {
    await client.rpc(
      'confirmer_retour_livraison',
      params: {'p_commande_id': commandeId},
    );
  }

  static Future<Map<String, dynamic>> getQualificationLivraison(
    String employeId,
  ) async {
    final result = await client.rpc(
      'get_qualification_livraison',
      params: {'p_employe_id': employeId},
    );
    return Map<String, dynamic>.from(result as Map);
  }

  static Future<void> reactiverQualificationLivraison(String employeId) async {
    await client.rpc(
      'reactiver_qualification_livraison',
      params: {'p_employe_id': employeId},
    );
  }

  static Future<void> suspendreQualificationLivraison(String employeId) async {
    await client.rpc(
      'suspendre_qualification_livraison',
      params: {'p_employe_id': employeId},
    );
  }

  static Future<List<Map<String, dynamic>>> getHistoriqueLivraisons() async {
    final result = await client.rpc('get_historique_livraisons');
    return List<Map<String, dynamic>>.from(result as List);
  }

  static Future<void> supprimerHistoriqueLivraison(String commandeId) async {
    await client.rpc(
      'supprimer_historique_livraison',
      params: {'p_commande_id': commandeId},
    );
  }

  static Future<Map<String, dynamic>?> getLivraisonCommandeVente(
    String commandeId,
  ) async {
    final result = await client.rpc(
      'get_livraison_commande_vente',
      params: {'p_commande_id': commandeId},
    );
    return result == null ? null : Map<String, dynamic>.from(result as Map);
  }

  static Future<List<Map<String, dynamic>>> getLivreursActifs() async {
    final res = await client.rpc('get_livreurs_actifs');
    return (res as List)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  static Future<void> assignerLivreurCommandeVente(
    String commandeId,
    String livreurId,
  ) async {
    await client.rpc(
      'assigner_livreur_commande_vente',
      params: {'p_commande_id': commandeId, 'p_livreur_id': livreurId},
    );
  }

  static Future<List<Map<String, dynamic>>> getPublicites({
    bool archives = false,
  }) async {
    final res = await client
        .from('publicites')
        .select(
          'id, nom, nom_client, origine_recu, archive, articles_cibles, created_at, derniere_exportation, cree_par, assigned_to, elements_import_manquants, photos_client_associees, publicite_articles(article_code, selection_order, photo_publicite), employes!cree_par(prenom, nom)',
        )
        .eq('archive', archives)
        .order('created_at', ascending: false);

    final noms = await client.rpc('get_noms_gestionnaires_publicites');
    final responsables = {
      for (final element in noms as List)
        element['publicite_id'].toString(): Map<String, dynamic>.from(
          element as Map,
        ),
    };

    return (res as List).map((e) => Map<String, dynamic>.from(e as Map)).map((
      map,
    ) {
      final employe = map['employes'] as Map?;
      if (employe != null) {
        final prenom = employe['prenom']?.toString() ?? '';
        final nom = employe['nom']?.toString() ?? '';
        map['nom_createur'] = '$prenom $nom'.trim();
      }
      final responsable = responsables[map['id'].toString()];
      if (responsable != null) {
        map['nom_gestionnaire'] =
            '${responsable['nom'] ?? ''} ${responsable['prenom'] ?? ''}'.trim();
        final createur =
            '${responsable['createur_prenom'] ?? ''} ${responsable['createur_nom'] ?? ''}'
                .trim();
        if (createur.isNotEmpty) map['nom_createur'] = createur;
      }
      return map;
    }).toList();
  }

  static Future<String> enregistrerPublicite({
    String? id,
    required String nom,
    required List<String> codes,
    bool exportee = false,
    String? nomClient,
    required List<Map<String, Object>> elementsImportManquants,
    required List<Map<String, String>> photosClientAssociees,
    Map<String, String> photosPublicite = const {},
    bool articlesCibles = false,
  }) async {
    final res = await client.rpc(
      'enregistrer_publicite_avec_cibles',
      params: {
        'p_id': id,
        'p_nom': nom,
        'p_codes': codes,
        'p_exportee': exportee,
        'p_nom_client': nomClient,
        'p_elements_import_manquants': elementsImportManquants,
        'p_photos_client_associees': photosClientAssociees,
        'p_photos_publicite': photosPublicite,
        'p_articles_cibles': articlesCibles,
      },
    );
    return res.toString();
  }

  static Future<void> marquerPubliciteExportee(
    String id,
    List<Map<String, Object>> elementsImportManquants,
  ) async {
    await client.rpc(
      'marquer_publicite_exportee',
      params: {
        'p_id': id,
        'p_elements_import_manquants': elementsImportManquants,
      },
    );
  }

  static Future<void> supprimerPublicite(String id) async {
    await client.rpc(
      'supprimer_publicite_archivee',
      params: {'p_publicite_id': id},
    );
  }

  static Future<bool> publiciteSuppressionAutorisee(String id) async {
    final result = await client.rpc(
      'publicite_suppression_autorisee',
      params: {'p_publicite_id': id},
    );
    if (result is! bool) {
      throw const FormatException('État de suppression de publicité invalide.');
    }
    return result;
  }

  static Future<void> definirArchivePublicite(
    String id, {
    required bool archive,
  }) async {
    final lignes = await client
        .from('publicites')
        .update({'archive': archive})
        .eq('id', id)
        .select('id');
    if (lignes.length != 1) {
      throw StateError('Publicité introuvable ou action non autorisée.');
    }
  }

  static Future<void> assignerPublicite(
    String publiciteId,
    String gestionnaireId,
  ) async {
    await client.rpc(
      'assigner_publicite',
      params: {
        'p_publicite_id': publiciteId,
        'p_gestionnaire_id': gestionnaireId,
      },
    );
  }

  static Future<void> desassignerPublicite(String publiciteId) async {
    await client.rpc(
      'desassigner_publicite',
      params: {'p_publicite_id': publiciteId},
    );
  }

  static Future<void> proposerCommandeATousLivreurs(String commandeId) async {
    await client.rpc(
      'proposer_commande_a_tous_livreurs',
      params: {'p_commande_id': commandeId},
    );
  }

  static Future<void> retirerLivreurCommandeVente(String commandeId) async {
    await client.rpc(
      'retirer_livreur_commande_vente',
      params: {'p_commande_id': commandeId},
    );
  }

  static Future<void> accepterLivraisonCommandeVente(String commandeId) async {
    await client.rpc(
      'accepter_livraison_commande_vente',
      params: {'p_commande_id': commandeId},
    );
  }

  static Future<void> modifierPaiementCommandeVente(
    String commandeId,
    String paiement,
  ) async {
    await client.rpc(
      'modifier_paiement_commande',
      params: {'p_commande_id': commandeId, 'p_paiement': paiement},
    );
  }

  static Future<void> modifierPaiementCommandeAValider(
    String commandeId,
    String paiement,
  ) async {
    await client.rpc(
      'modifier_paiement_commande_a_valider',
      params: {'p_commande_id': commandeId, 'p_paiement': paiement},
    );
  }

  static Future<Map<String, dynamic>> modifierFraisLivraisonCommandeVente(
    String commandeId,
    int frais,
  ) async {
    final result = await client.rpc(
      'modifier_frais_livraison_commande_vente',
      params: {'p_commande_id': commandeId, 'p_frais': frais},
    );
    return Map<String, dynamic>.from(result as Map);
  }

  static Future<Map<String, dynamic>> rejeterLivraisonCommandeVente(
    String commandeId,
  ) async {
    final result = await client.rpc(
      'rejeter_livraison_commande_vente',
      params: {'p_commande_id': commandeId},
    );
    return Map<String, dynamic>.from(result as Map);
  }

  static Future<void> terminerLivraisonCommandeVente({
    required String commandeId,
    required bool livree,
    String? motif,
  }) async {
    await client.rpc(
      'terminer_livraison_commande_vente',
      params: {
        'p_commande_id': commandeId,
        'p_livree': livree,
        'p_motif': motif,
      },
    );
  }

  static Future<void> reactiverLivraisonCommandeVente(String commandeId) async {
    await client.rpc(
      'reactiver_livraison_commande_vente',
      params: {'p_commande_id': commandeId},
    );
  }

  static Future<void> annulerCommandeVenteNonLivree(
    String commandeId,
    String motif,
  ) async {
    await client.rpc(
      'annuler_commande_avec_motif',
      params: {'p_commande_id': commandeId, 'p_motif': motif},
    );
  }

  static Future<void> supprimerDepenseArchivee(String depenseId) async {
    await client.rpc(
      'supprimer_depense_archivee',
      params: {'p_depense_id': depenseId},
    );
  }

  static Future<void> supprimerCommandeVente(String commandeId) async {
    await client.rpc(
      'supprimer_commande_vente',
      params: {'p_commande_id': commandeId},
    );
  }

  static Future<List<Map<String, dynamic>>> getNotificationsLivraisons() async {
    final result = await client.rpc('get_notifications_livraisons');
    return List<Map<String, dynamic>>.from(result as List);
  }

  static Future<void> marquerNotificationLivraison(String id) async {
    await client.rpc(
      'marquer_notification_livraison',
      params: {'p_notification_id': id},
    );
  }

  static Future<List<Map<String, dynamic>>> getObjectifsActifs() async {
    final result = await client
        .from('objectifs_ca')
        .select(
          'id, montant_cible, debut, fin, frequence_notification, suivre, statut',
        )
        .eq('statut', 'ACTIF')
        .order('created_at', ascending: false);
    return List<Map<String, dynamic>>.from(result);
  }

  static Future<Map<String, dynamic>> creerObjectifCa({
    required int montant,
    required DateTime debut,
    required DateTime fin,
    required String frequence,
    required bool suivre,
  }) async {
    final result = await client.rpc(
      'creer_objectif_ca',
      params: {
        'p_montant_cible': montant,
        'p_debut': debut.toIso8601String().substring(0, 10),
        'p_fin': fin.toIso8601String().substring(0, 10),
        'p_frequence': frequence,
        'p_suivre': suivre,
      },
    );
    return Map<String, dynamic>.from(result as Map);
  }

  static Future<bool> enregistrerNotificationObjectif({
    required String objectifId,
    required String type,
    required String message,
    required DateTime periode,
  }) async {
    final result = await client.rpc(
      'enregistrer_notification_objectif',
      params: {
        'p_objectif_id': objectifId,
        'p_type': type,
        'p_message': message,
        'p_periode': periode.toIso8601String().substring(0, 10),
      },
    );
    return result as bool;
  }

  static Future<List<Map<String, dynamic>>> getNotificationsObjectif(
    String objectifId,
  ) async {
    final result = await client
        .from('notifications_objectif')
        .select('id, type, message, envoyee_le, periode')
        .eq('objectif_id', objectifId)
        .order('envoyee_le', ascending: false);
    return List<Map<String, dynamic>>.from(result);
  }

  static Future<List<Map<String, dynamic>>> getSimulationsObjectif() async {
    final result = await client.rpc('get_simulations_objectif_statuts');
    return _ajouterGroupeId(
      List<Map<String, dynamic>>.from(result),
      'simulations_objectif',
    );
  }

  static Future<Map<String, dynamic>> getSimulationEdition(String id) async {
    final result = await client.rpc(
      'get_simulation_edition',
      params: {'p_simulation_id': id},
    );
    return Map<String, dynamic>.from(result as Map);
  }

  static Future<void> modifierFormulaireSimulation({
    required String simulationId,
    required String version,
    required String? bonId,
    required String? bonVersion,
    required int montant,
    required DateTime debut,
    required DateTime fin,
    required String frequence,
    required bool suivre,
    required Map<String, dynamic> criteres,
    required List<Map<String, dynamic>> lignes,
  }) async {
    await client.rpc(
      'modifier_formulaire_simulation',
      params: {
        'p_simulation_id': simulationId,
        'p_version': version,
        'p_bon_id': bonId,
        'p_bon_version': bonVersion,
        'p_montant_cible': montant,
        'p_debut': debut.toIso8601String().substring(0, 10),
        'p_fin': fin.toIso8601String().substring(0, 10),
        'p_frequence': frequence,
        'p_suivre': suivre,
        'p_criteres': criteres,
        'p_lignes': lignes,
      },
    );
  }

  static Future<void> prolongerSimulationObjectif(
    String id,
    DateTime fin,
  ) async {
    await client.rpc(
      'prolonger_simulation_objectif',
      params: {
        'p_simulation_id': id,
        'p_fin': fin.toIso8601String().substring(0, 10),
      },
    );
  }

  static Future<void> annulerBonFournisseur(String commandeId) async {
    await client.rpc(
      'annuler_bon_fournisseur',
      params: {'p_commande_id': commandeId},
    );
  }

  static Future<void> repousserBonFournisseur(
    String commandeId,
    DateTime date,
  ) async {
    await client.rpc(
      'repousser_bon_fournisseur',
      params: {
        'p_commande_id': commandeId,
        'p_date': date.toIso8601String().substring(0, 10),
      },
    );
  }

  static Future<void> resimulerSimulationAnnulee(String id) async {
    await client.rpc(
      'resimuler_simulation_annulee',
      params: {'p_simulation_id': id},
    );
  }

  static Future<List<Map<String, dynamic>>>
  getFournisseursArticlesSimulation() async {
    final result = await client.rpc('fournisseurs_articles_simulation_devise');
    return List<Map<String, dynamic>>.from(result);
  }

  static Future<List<Map<String, dynamic>>> getLignesSimulationObjectif(
    String simulationId,
  ) async {
    final result = await client
        .from('simulations_objectif_lignes')
        .select(
          'article_id, code, produit, image_url, fournisseur_id_snapshot, fournisseur_nom_snapshot, devise_achat_snapshot, prix_achat_usd_snapshot, taux_usd_snapshot, prix_achat, prix_vente, stock, part_cible, quantite, par_semaine, a_commander, cout_total, revenu_prevu',
        )
        .eq('simulation_id', simulationId)
        .order('produit');
    return List<Map<String, dynamic>>.from(result);
  }

  static Future<void> modifierPhotosLignesSimulation({
    required String simulationId,
    required List<Map<String, String>> photos,
  }) async {
    await client.rpc(
      'modifier_photos_lignes_simulation',
      params: {'p_simulation_id': simulationId, 'p_photos': photos},
    );
  }

  static Future<String?> getGroupeSimulation(String simulationId) async {
    final groupes = await getGroupesEntites(
      'simulations_objectif',
      ids: [simulationId],
    );
    return groupes[simulationId];
  }

  static Future<String> enregistrerSimulationObjectif({
    required String? objectifId,
    required String? groupeId,
    required String frequence,
    required bool suivre,
    required int montant,
    required DateTime debut,
    required DateTime fin,
    required int coutAchatTotal,
    required int revenuPrevuTotal,
    required int quantiteTotale,
    required List<Map<String, dynamic>> lignes,
    Map<String, dynamic>? criteres,
  }) async {
    final result = await client.rpc(
      'enregistrer_simulation_avec_groupe',
      params: {
        'p_objectif_id': objectifId,
        'p_montant_cible': montant,
        'p_debut': debut.toIso8601String().substring(0, 10),
        'p_fin': fin.toIso8601String().substring(0, 10),
        'p_cout_achat_total': coutAchatTotal,
        'p_revenu_prevu_total': revenuPrevuTotal,
        'p_quantite_totale': quantiteTotale,
        'p_lignes': lignes,
        'p_criteres': criteres,
        'p_groupe_id': groupeId,
        'p_frequence': frequence,
        'p_suivre': suivre,
      },
    );
    return result.toString();
  }

  static Future<String> enregistrerSimulationObjectifAdministrateur({
    required String? objectifId,
    required String groupeId,
    required String frequence,
    required bool suivre,
    required int montant,
    required DateTime debut,
    required DateTime fin,
    required int coutAchatTotal,
    required int revenuPrevuTotal,
    required int quantiteTotale,
    required List<Map<String, dynamic>> lignes,
    Map<String, dynamic>? criteres,
  }) async {
    final result = await client.rpc(
      'enregistrer_simulation_administrateur',
      params: {
        'p_objectif_id': objectifId,
        'p_montant_cible': montant,
        'p_debut': debut.toIso8601String().substring(0, 10),
        'p_fin': fin.toIso8601String().substring(0, 10),
        'p_cout_achat_total': coutAchatTotal,
        'p_revenu_prevu_total': revenuPrevuTotal,
        'p_quantite_totale': quantiteTotale,
        'p_lignes': lignes,
        'p_criteres': criteres,
        'p_groupe_id': groupeId,
        'p_frequence': frequence,
        'p_suivre': suivre,
      },
    );
    return result.toString();
  }

  static Future<void> remplacerLignesSimulationObjectif({
    required String simulationId,
    required List<Map<String, dynamic>> lignes,
  }) async {
    await client.rpc(
      'remplacer_lignes_simulation_objectif',
      params: {'p_simulation_id': simulationId, 'p_lignes': lignes},
    );
  }

  static Future<Map<String, dynamic>> modifierLigneSimulationObjectif({
    required String simulationId,
    required String code,
    required int prixAchat,
    required int prixVente,
  }) async {
    final result = await client.rpc(
      'modifier_ligne_simulation_objectif',
      params: {
        'p_simulation_id': simulationId,
        'p_code': code,
        'p_prix_achat': prixAchat,
        'p_prix_vente': prixVente,
      },
    );
    return Map<String, dynamic>.from(result as Map);
  }

  static Future<void> mettreAJourSimulationObjectif({
    required String simulationId,
    required List<Map<String, dynamic>> lignes,
  }) async {
    await client.rpc(
      'mettre_a_jour_simulation_objectif',
      params: {'p_simulation_id': simulationId, 'p_lignes': lignes},
    );
  }

  static Future<void> marquerSimulationBonCree(String simulationId) async {
    await client.rpc(
      'marquer_simulation_bon_cree',
      params: {'p_simulation_id': simulationId},
    );
  }

  /// Récupère les commandes ventes associées à une publicité
  static Future<List<Map<String, dynamic>>> getCommandesVenteByPublicite(
    String publiciteId, {
    int limit = 10,
    int offset = 0,
  }) async {
    try {
      final result = await client.rpc(
        'get_commandes_vente_by_publicite',
        params: {
          'p_publicite_id': publiciteId,
          'p_limit': limit,
          'p_offset': offset,
        },
      );
      return List<Map<String, dynamic>>.from(result as List);
    } catch (e) {
      throw StateError('Erreur lors de la récupération des commandes: $e');
    }
  }

  /// Compte le nombre de commandes associées à une publicité
  static Future<int> countCommandesVenteByPublicite(String publiciteId) async {
    try {
      final result = await client.rpc(
        'count_commandes_vente_by_publicite',
        params: {'p_publicite_id': publiciteId},
      );
      return result as int;
    } catch (e) {
      throw StateError('Erreur lors du comptage des commandes: $e');
    }
  }

  static Future<void> supprimerSimulationObjectif(String id) async {
    await client.rpc(
      'supprimer_simulation_objectif',
      params: {'p_simulation_id': id},
    );
  }

  static Future<void> archiverSimulationObjectif(String id) async {
    await client.rpc(
      'archiver_simulation_objectif',
      params: {'p_simulation_id': id},
    );
  }

  static Future<List<Map<String, dynamic>>>
  getDemandesReimpressionEtiquette() async {
    final result = await client.rpc('get_demandes_reimpression_etiquette');
    return List<Map<String, dynamic>>.from(result as List);
  }

  static Future<Map<String, dynamic>> demanderReimpressionEtiquette({
    required String code,
    String? destinataireId,
  }) async {
    final result = await client.rpc(
      'demander_reimpression_etiquette',
      params: {'p_code': code, 'p_destinataire_id': destinataireId},
    );
    return Map<String, dynamic>.from(result as Map);
  }

  static Future<Map<String, dynamic>> demanderLotReimpressionEtiquette({
    required List<String> codes,
    String? destinataireId,
  }) async {
    final result = await client.rpc(
      'demander_lot_reimpression_etiquette',
      params: {'p_codes': codes, 'p_destinataire_id': destinataireId},
    );
    return Map<String, dynamic>.from(result as Map);
  }

  static Future<void> marquerNotificationReimpression(String id) async {
    await client.rpc(
      'marquer_notification_reimpression',
      params: {'p_demande_id': id},
    );
  }

  static Future<void> validerDemandeReimpression(
    String id, {
    String? destinataireId,
  }) async {
    await client.rpc(
      'valider_demande_reimpression',
      params: {'p_demande_id': id, 'p_destinataire_id': destinataireId},
    );
  }

  static Future<void> terminerDemandeReimpression(String id) async {
    await client.rpc(
      'terminer_demande_reimpression',
      params: {'p_demande_id': id},
    );
  }

  static Future<void> terminerLotReimpression(String lotId) async {
    await client.rpc('terminer_lot_reimpression', params: {'p_lot_id': lotId});
  }

  static Future<void> supprimerDemandeReimpression(
    String id,
    String statut,
  ) async {
    await client.rpc(
      'supprimer_demande_reimpression',
      params: {'p_demande_id': id, 'p_statut': statut},
    );
  }

  /// Obtient les soldes actuels des comptes de trésorerie (ESPECE, MOMO)
  static Future<Map<String, int>> getSoldesComptes() async {
    try {
      final result = await client.rpc('obtenir_soldes_comptes');
      final soldes = <String, int>{};
      for (final row in result as List) {
        soldes[row['type'] as String] = row['solde'] as int;
      }
      return soldes;
    } catch (e) {
      rethrow;
    }
  }

  /// Enregistre un mouvement de trésorerie
  static Future<String> enregistrerMouvementTresorerie({
    required String cleOperation,
    required String type, // VERSEMENT, RETRAIT, TRANSFERT
    required int montant,
    String? compteSourceType, // ESPECE ou MOMO
    String? compteDestType, // ESPECE ou MOMO
    required String description,
  }) async {
    try {
      final result = await client.rpc(
        'enregistrer_mouvement_tresorerie_idempotent',
        params: {
          'p_cle_operation': cleOperation,
          'p_type': type,
          'p_montant': montant,
          'p_compte_source_type': compteSourceType,
          'p_compte_dest_type': compteDestType,
          'p_description': description,
        },
      );
      return result as String;
    } catch (e) {
      rethrow;
    }
  }

  /// Obtient l'historique des mouvements de trésorerie
  static Future<List<Map<String, dynamic>>> getHistoriqueMouvements({
    int limite = 5000,
  }) async {
    try {
      final result = await client.rpc(
        'obtenir_historique_tresorerie',
        params: {'p_limite': limite, 'p_source': 'TOUTES'},
      );
      return _ajouterGroupeId(
        List<Map<String, dynamic>>.from(result as List),
        'tresorerie_mouvements',
      );
    } catch (e) {
      rethrow;
    }
  }

  static Future<List<Map<String, dynamic>>>
  getImmobilierProprietairesAccessibles() async {
    final result = await client.rpc('immobilier_proprietaires_accessibles');
    return List<Map<String, dynamic>>.from(result as List);
  }

  static Future<List<Map<String, dynamic>>> getAnnoncesImmobilier(
    String proprietaireId,
  ) async => List<Map<String, dynamic>>.from(
    await client.rpc(
          'lister_annonces_immobilier',
          params: {'p_proprietaire_id': proprietaireId},
        )
        as List,
  );

  static Future<void> lireAnnonceImmobilier(String id) async {
    await client.rpc('lire_annonce_immobilier', params: {'p_annonce_id': id});
  }

  static Future<Map<String, dynamic>> contexteCommunication() async =>
      Map<String, dynamic>.from(
        await client.rpc('contexte_communication') as Map,
      );

  static Future<Map<String, dynamic>> documentNotificationAutomatique(
    String source,
    String id,
  ) async => Map<String, dynamic>.from(
    await client.rpc(
          'document_notification_automatique',
          params: {'p_source': source, 'p_id': id},
        )
        as Map,
  );

  static Future<List<Map<String, dynamic>>> getCommunications({
    required String categorie,
    String? module,
    String? groupeId,
  }) async {
    final rows = await _lirePages((debut, fin) async {
      final result = await client
          .rpc(
            'lister_communications',
            params: {
              'p_categorie': categorie,
              'p_module': module,
              'p_groupe_id': groupeId,
            },
          )
          .range(debut, fin);
      return List<Map<String, dynamic>>.from(result as List);
    });
    return List<Map<String, dynamic>>.from(rows);
  }

  static Future<void> enregistrerCommunication({
    String? id,
    required Map<String, dynamic> donnees,
  }) async {
    await client.rpc(
      'enregistrer_communication',
      params: {'p_id': id, 'p_donnees': donnees},
    );
  }

  static Future<void> supprimerCommunication(String id) async {
    await client.rpc('supprimer_communication', params: {'p_id': id});
  }

  static Future<void> lireCommunication(String id, String source) async {
    await client.rpc(
      'lire_communication',
      params: {'p_id': id, 'p_source': source},
    );
  }

  static Future<String> televerserDocumentCommunication({
    required String groupeId,
    required String module,
    required String nomFichier,
    required Uint8List contenu,
    required String typeContenu,
  }) async {
    final nom = nomFichier.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final chemin =
        '$groupeId/$module/${DateTime.now().toUtc().microsecondsSinceEpoch}-$nom';
    await client.storage
        .from('communications-documents')
        .uploadBinary(
          chemin,
          contenu,
          fileOptions: FileOptions(contentType: typeContenu, upsert: false),
        );
    return chemin;
  }

  static String _bucketCommunication(String bucket) {
    if (!{
      'immobilier-documents',
      'communications-documents',
    }.contains(bucket)) {
      throw ArgumentError('Document de communication invalide.');
    }
    return bucket;
  }

  static Future<Uint8List> telechargerDocumentCommunication(
    String chemin,
    String bucket,
  ) => client.storage.from(_bucketCommunication(bucket)).download(chemin);

  static Future<String> urlDocumentCommunication(
    String chemin,
    String bucket,
  ) => client.storage
      .from(_bucketCommunication(bucket))
      .createSignedUrl(
        chemin,
        900,
        download: DownloadBehavior.withOriginalName,
      );

  static Future<void> creerAnnonceImmobilier({
    required String proprietaireId,
    required String categorie,
    required String libelle,
    required String description,
    String? documentPath,
    String? typeNotification,
    String? immeubleNotificationId,
    List<String> locatairesNotificationIds = const [],
  }) async {
    if (await _soumettreActionImmobilierGestionnaire(
          proprietaireId: proprietaireId,
          type: 'ANNONCE_CREER',
          titre: switch (categorie) {
            'ANNONCE' => 'Créer une annonce',
            'NOTIFICATION' => 'Créer une notification',
            _ => 'Créer un élément',
          },
          details: libelle.trim(),
          donnees: {
            'categorie': categorie,
            'libelle': libelle.trim(),
            'description': description.trim(),
            'document_path': documentPath,
            if (categorie == 'NOTIFICATION') ...{
              'type_notification': typeNotification,
              'immeuble_id': immeubleNotificationId,
              'locataire_ids': locatairesNotificationIds,
            },
          },
        ) !=
        null)
      return;
    if (categorie == 'NOTIFICATION') {
      await client.rpc(
        'creer_notification_locataires_immobilier',
        params: {
          'p_proprietaire_id': proprietaireId,
          'p_libelle': libelle.trim(),
          'p_description': description.trim(),
          'p_document_path': documentPath,
          'p_type_notification': typeNotification,
          'p_immeuble_id': immeubleNotificationId,
          'p_locataire_ids': locatairesNotificationIds,
        },
      );
      return;
    }
    await client.rpc(
      'creer_annonce_immobilier',
      params: {
        'p_proprietaire_id': proprietaireId,
        'p_categorie': categorie,
        'p_libelle': libelle.trim(),
        'p_description': description.trim(),
        'p_document_path': documentPath,
      },
    );
  }

  static Future<List<Map<String, dynamic>>> droitsModules() async =>
      List<Map<String, dynamic>>.from(
        await client.rpc('droits_modules_profils') as List,
      );

  static Future<({bool commerce, bool immobilier})> accesModulesAlertes(
    String role,
  ) async {
    if (role == 'ADMINISTRATEUR') {
      return (commerce: true, immobilier: true);
    }
    if (role != 'PROPRIETAIRE' && role != 'GESTIONNAIRE') {
      return (commerce: true, immobilier: false);
    }
    final profil = (await droitsModules()).firstOrNull;
    if (profil == null || profil['actif'] != true) {
      return (commerce: false, immobilier: false);
    }
    final immobilier = profil['immobilier'] == true;
    return (commerce: profil['commerce'] == true, immobilier: immobilier);
  }

  static Future<void> changerDroitModule(
    String id,
    String module,
    bool actif,
  ) async {
    await client.rpc(
      'configurer_droit_module',
      params: {'p_id': id, 'p_module': module, 'p_actif': actif},
    );
  }

  static Future<void> definirAccesImmobilier({
    required String proprietaireId,
    required bool actif,
  }) async {
    await client.rpc(
      'definir_acces_immobilier',
      params: {'p_proprietaire_id': proprietaireId, 'p_actif': actif},
    );
  }

  static Future<String?> _soumettreActionImmobilierGestionnaire({
    required String proprietaireId,
    required String type,
    required String titre,
    required String details,
    required Map<String, dynamic> donnees,
  }) async {
    final employe = await getEmployeConnecte();
    if (employe?.role != 'GESTIONNAIRE') return null;
    final result = await client.rpc(
      'soumettre_action_immobilier_gestionnaire',
      params: {
        'p_proprietaire_id': proprietaireId,
        'p_type_action': type,
        'p_titre': titre,
        'p_details': details,
        'p_donnees': donnees,
      },
    );
    return 'EN_ATTENTE_PROPRIETAIRE:${result.toString()}';
  }

  static Future<List<Map<String, dynamic>>>
  getActionsImmobilierEnAttente() async {
    final result = await client.rpc('actions_immobilier_en_attente');
    return List<Map<String, dynamic>>.from(result as List);
  }

  static Future<List<Map<String, dynamic>>> getActionsImmobilierGestionnaire(
    String proprietaireId,
  ) async {
    final employe = await getEmployeConnecte();
    if (employe?.role != 'GESTIONNAIRE') return const [];
    final result = await client
        .from('immobilier_actions_gestionnaires')
        .select('id, type_action, titre, details, donnees, statut, soumise_le')
        .eq('proprietaire_id', proprietaireId)
        .eq('gestionnaire_id', employe!.id)
        .eq('statut', 'EN_ATTENTE_PROPRIETAIRE')
        .order('soumise_le', ascending: false);
    return List<Map<String, dynamic>>.from(result);
  }

  static Future<List<Map<String, dynamic>>>
  getActionsImmobilierHistorique() async {
    final result = await client.rpc('actions_immobilier_historique');
    return List<Map<String, dynamic>>.from(result as List);
  }

  static Future<String> enregistrerBrouillonContratImmobilier({
    String? actionId,
    required String proprietaireId,
    required String typeAction,
    required String titre,
    required String details,
    required Map<String, dynamic> donnees,
  }) async {
    final result = await client.rpc(
      'enregistrer_brouillon_contrat_immobilier',
      params: {
        'p_action_id': actionId,
        'p_proprietaire_id': proprietaireId,
        'p_type_action': typeAction,
        'p_titre': titre,
        'p_details': details,
        'p_donnees': donnees,
      },
    );
    return result.toString();
  }

  static Future<String> enregistrerBrouillonActionImmobiliere({
    String? actionId,
    required String proprietaireId,
    required String typeAction,
    required String titre,
    required String details,
    required Map<String, dynamic> donnees,
  }) async {
    final result = await client.rpc(
      'enregistrer_brouillon_action_immobiliere',
      params: {
        'p_action_id': actionId,
        'p_proprietaire_id': proprietaireId,
        'p_type_action': typeAction,
        'p_titre': titre,
        'p_details': details,
        'p_donnees': donnees,
      },
    );
    return result.toString();
  }

  static Future<void> soumettreBrouillonActionImmobiliere(
    String actionId,
  ) async {
    await client.rpc(
      'soumettre_brouillon_action_immobiliere',
      params: {'p_action_id': actionId},
    );
  }

  static Future<void> soumettreBrouillonContratImmobilier(
    String actionId,
  ) async {
    await client.rpc(
      'soumettre_brouillon_contrat_immobilier',
      params: {'p_action_id': actionId},
    );
  }

  static Future<void> supprimerDemandeImmobiliere(String actionId) async {
    await client.rpc(
      'supprimer_demande_immobiliere_rejetee',
      params: {'p_action_id': actionId},
    );
  }

  static Future<void> resoumettreFactureImmobiliere(
    String actionId,
    Map<String, dynamic> modifications,
  ) async {
    await client.rpc(
      'resoumettre_facture_immobiliere_rejetee',
      params: {'p_action_id': actionId, 'p_modifications': modifications},
    );
  }

  static Future<void> traiterActionImmobilierGestionnaire({
    required String actionId,
    required bool accepter,
    String? motif,
    int? montantRemboursementCaution,
    bool modificationLocataire = false,
  }) async {
    if (modificationLocataire) {
      await client.rpc(
        'traiter_modification_locataire_immobilier',
        params: {
          'p_action_id': actionId,
          'p_accepter': accepter,
          'p_motif': motif,
        },
      );
      return;
    }
    await client.rpc(
      'traiter_action_immobilier_gestionnaire',
      params: {
        'p_action_id': actionId,
        'p_accepter': accepter,
        'p_motif': motif,
        'p_montant_remboursement': montantRemboursementCaution,
      },
    );
  }

  static Future<void> validerContratImmobilierModifie({
    required String actionId,
    required Map<String, dynamic> modifications,
  }) async {
    await client.rpc(
      'valider_contrat_immobilier_modifie',
      params: {'p_action_id': actionId, 'p_modifications': modifications},
    );
  }

  static Future<List<Map<String, dynamic>>>
  getNotificationsActionsImmobilier() async {
    final result = await client.rpc('notifications_actions_immobilier');
    return List<Map<String, dynamic>>.from(result as List);
  }

  static Future<void> marquerActionImmobilierNotifiee(String actionId) async {
    await client.rpc(
      'marquer_action_immobilier_notifiee',
      params: {'p_action_id': actionId},
    );
  }

  static Future<List<Map<String, dynamic>>>
  getAlertesRetardsImmobilier() async {
    final result = await client.rpc('lister_alertes_retards_immobilier');
    return List<Map<String, dynamic>>.from(result as List);
  }

  static Future<List<Map<String, dynamic>>>
  getImmobilierGestionnairesAccessibles() async {
    final result = await client.rpc('immobilier_gestionnaires_accessibles');
    return List<Map<String, dynamic>>.from(result as List);
  }

  static Future<void> definirAccesImmobilierGestionnaire({
    required String gestionnaireId,
    required bool actif,
  }) async {
    await client.rpc(
      'definir_acces_immobilier_gestionnaire',
      params: {'p_gestionnaire_id': gestionnaireId, 'p_actif': actif},
    );
  }

  static Future<List<Map<String, dynamic>>>
  getResumeImmobilierGestionnaire() async {
    final result = await client.rpc('immobilier_resume_gestionnaire');
    return List<Map<String, dynamic>>.from(result as List);
  }

  static Future<int> genererEcheancesImmobilier(String proprietaireId) async {
    final result = await client.rpc(
      'generer_echeances_immobilier',
      params: {'p_proprietaire_id': proprietaireId},
    );
    return (result as num?)?.toInt() ?? 0;
  }

  static Future<int> genererFacturesLoyerImmobilier(
    String proprietaireId,
  ) async {
    final result = await client.rpc(
      'generer_factures_loyer_immobilier',
      params: {'p_proprietaire_id': proprietaireId},
    );
    return (result as num?)?.toInt() ?? 0;
  }

  static Future<int> traiterRetardsImmobilier(String proprietaireId) async {
    final result = await client.rpc(
      'traiter_retards_immobilier',
      params: {'p_proprietaire_id': proprietaireId},
    );
    return (result as num?)?.toInt() ?? 0;
  }

  static Future<List<Map<String, dynamic>>> _getImmobilierRows(
    String table,
    String proprietaireId,
  ) async {
    const tables = {
      'immobilier_immeubles',
      'immobilier_logements',
      'immobilier_locataires',
      'immobilier_contrats',
      'immobilier_v_contrats_resume',
      'immobilier_echeances',
      'immobilier_v_echeances',
      'immobilier_factures',
      'immobilier_v_factures',
      'immobilier_paiements',
      'immobilier_recus',
      'immobilier_depenses',
    };
    if (!tables.contains(table))
      throw ArgumentError('Table immobilière inconnue.');
    final result = await client
        .from(table)
        .select()
        .eq('proprietaire_id', proprietaireId);
    return List<Map<String, dynamic>>.from(result as List);
  }

  static Future<List<Map<String, dynamic>>> getImmobilierImmeubles(
    String proprietaireId,
  ) => _getImmobilierRows('immobilier_immeubles', proprietaireId);

  static Future<List<Map<String, dynamic>>> getImmobilierLogements(
    String proprietaireId,
  ) => _getImmobilierRows('immobilier_logements', proprietaireId);

  static Future<List<Map<String, dynamic>>> getImmobilierLocataires(
    String proprietaireId,
  ) => _getImmobilierRows('immobilier_locataires', proprietaireId);

  static Future<List<Map<String, dynamic>>> getImmobilierContrats(
    String proprietaireId,
  ) => _getImmobilierRows('immobilier_v_contrats_resume', proprietaireId);

  static Future<List<Map<String, dynamic>>> getImmobilierContratsGestionnaire(
    String proprietaireId,
  ) => _getImmobilierRows('immobilier_contrats', proprietaireId);

  static Future<List<Map<String, dynamic>>> getImmobilierEcheances(
    String proprietaireId,
  ) => _getImmobilierRows('immobilier_v_echeances', proprietaireId);

  static Future<List<Map<String, dynamic>>> getImmobilierFactures(
    String proprietaireId,
  ) async {
    final factures = await _getImmobilierRows(
      'immobilier_v_factures',
      proprietaireId,
    );
    final ids = factures
        .map((f) => f['facture_recurrente_id']?.toString())
        .whereType<String>()
        .toSet()
        .toList();
    if (ids.isEmpty) return factures;
    final series = await client
        .from('immobilier_factures_recurrentes')
        .select('id, frequence')
        .eq('proprietaire_id', proprietaireId)
        .inFilter('id', ids);
    final frequences = {
      for (final serie in series) serie['id'].toString(): serie['frequence'],
    };
    for (final facture in factures) {
      facture['frequence_recurrence'] =
          frequences[facture['facture_recurrente_id']?.toString()];
    }
    return factures;
  }

  static Future<List<Map<String, dynamic>>> getImmobilierPaiements(
    String proprietaireId,
  ) => _getImmobilierRows('immobilier_paiements', proprietaireId);

  static Future<List<Map<String, dynamic>>> getImmobilierRecus(
    String proprietaireId,
  ) => _getImmobilierRows('immobilier_recus', proprietaireId);

  static Future<String> creerRecuImmobilier({
    required String locataireId,
    required String reference,
    required String type,
    required int montantRemboursement,
    required String compte,
    required String description,
  }) async =>
      await client.rpc(
            'creer_recu_immobilier',
            params: {
              'p_locataire_id': locataireId,
              'p_reference': reference,
              'p_type': type,
              'p_montant_remboursement': montantRemboursement,
              'p_compte': compte,
              'p_description': description,
            },
          )
          as String;

  static Future<void> deciderRecuImmobilier({
    required String recuId,
    required bool accepter,
    String? motif,
  }) async {
    await client.rpc(
      'decider_recu_immobilier',
      params: {'p_recu_id': recuId, 'p_accepter': accepter, 'p_motif': motif},
    );
  }

  static Future<List<Map<String, dynamic>>> getImmobilierDepenses(
    String proprietaireId,
  ) => _getImmobilierRows('immobilier_depenses', proprietaireId);

  static Future<int> actualiserNotificationsImmobilier(
    String proprietaireId,
  ) async {
    final result = await client.rpc(
      'actualiser_notifications_immobilier',
      params: {'p_proprietaire_id': proprietaireId},
    );
    return (result as num?)?.toInt() ?? 0;
  }

  static Future<List<Map<String, dynamic>>> getNotificationsImmobilierLocataire(
    String locataireId,
  ) async {
    final result = await client.rpc(
      'immobilier_notifications_locataire',
      params: {'p_locataire_id': locataireId},
    );
    return List<Map<String, dynamic>>.from(result as List);
  }

  static Future<void> marquerNotificationImmobilierLue(
    String notificationId,
  ) async {
    await client.rpc(
      'marquer_notification_immobilier_lue',
      params: {'p_notification_id': notificationId},
    );
  }

  static Future<String> televerserDocumentImmobilier({
    required String proprietaireId,
    required String nomFichier,
    required Uint8List contenu,
    required String typeContenu,
  }) async {
    final nomNettoye = nomFichier.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final chemin =
        '$proprietaireId/${DateTime.now().toUtc().microsecondsSinceEpoch}-$nomNettoye';
    await client.storage
        .from('immobilier-documents')
        .uploadBinary(
          chemin,
          contenu,
          fileOptions: FileOptions(contentType: typeContenu, upsert: false),
        );
    return chemin;
  }

  static Future<String> urlDocumentImmobilier(
    String chemin, {
    bool telecharger = false,
  }) => client.storage
      .from('immobilier-documents')
      .createSignedUrl(
        chemin,
        900,
        download: telecharger ? DownloadBehavior.withOriginalName : null,
      );

  static Future<Uint8List> telechargerDocumentImmobilier(String chemin) =>
      client.storage.from('immobilier-documents').download(chemin);

  static Future<void> supprimerDocumentImmobilier(String chemin) async {
    if (chemin.trim().isEmpty) return;
    await client.storage.from('immobilier-documents').remove([chemin]);
  }

  static Future<void> supprimerDocumentProfilLocataireImmobilier(
    String documentId,
  ) async {
    final row = await client
        .from('immobilier_documents_locataires')
        .select('proprietaire_id, titre')
        .eq('id', documentId)
        .maybeSingle();
    if (row != null &&
        await _soumettreActionImmobilierGestionnaire(
              proprietaireId: row['proprietaire_id'].toString(),
              type: 'DOCUMENT_SUPPRIMER',
              titre: 'Retirer un document du profil',
              details: row['titre']?.toString() ?? 'Document locataire',
              donnees: {'document_id': documentId},
            ) !=
            null) {
      return;
    }
    final chemin = await client.rpc(
      'supprimer_document_immobilier_locataire',
      params: {'p_document_id': documentId},
    );
    if (chemin is String && chemin.isNotEmpty) {
      await supprimerDocumentImmobilier(chemin);
    }
  }

  static Future<void> retirerDocumentContratImmobilier(String contratId) async {
    final row = await client
        .from('immobilier_contrats')
        .select('proprietaire_id, locataire_id')
        .eq('id', contratId)
        .maybeSingle();
    if (row != null &&
        await _soumettreActionImmobilierGestionnaire(
              proprietaireId: row['proprietaire_id'].toString(),
              type: 'CONTRAT_DOCUMENT_RETIRER',
              titre: 'Retirer le contrat du profil',
              details: 'Contrat du locataire ${row['locataire_id']}',
              donnees: {'contrat_id': contratId},
            ) !=
            null) {
      return;
    }
    final chemin = await client.rpc(
      'retirer_document_contrat_immobilier',
      params: {'p_contrat_id': contratId},
    );
    if (chemin is String && chemin.isNotEmpty) {
      await supprimerDocumentImmobilier(chemin);
    }
  }

  static Future<void> creerImmeubleImmobilier(
    Map<String, dynamic> valeurs,
  ) async {
    final ownerId = valeurs['proprietaire_id']?.toString();
    if (ownerId == null)
      throw StateError('Propriétaire immobilier introuvable.');
    if (await _soumettreActionImmobilierGestionnaire(
          proprietaireId: ownerId,
          type: 'IMMEUBLE_CREER',
          titre: 'Créer un immeuble',
          details:
              '${valeurs['nom'] ?? 'Nouvel immeuble'} · ${valeurs['adresse'] ?? ''}',
          donnees: valeurs,
        ) !=
        null) {
      return;
    }
    await client.from('immobilier_immeubles').insert(valeurs);
  }

  static Future<void> modifierImmeubleImmobilier({
    required String immeubleId,
    required String nom,
    required String adresse,
    required String localisation,
  }) async {
    final row = await client
        .from('immobilier_immeubles')
        .select('proprietaire_id, nom')
        .eq('id', immeubleId)
        .single();
    if (await _soumettreActionImmobilierGestionnaire(
          proprietaireId: row['proprietaire_id'].toString(),
          type: 'IMMEUBLE_MODIFIER',
          titre: 'Modifier un immeuble',
          details: nom.trim(),
          donnees: {
            'immeuble_id': immeubleId,
            'nom': nom.trim(),
            'adresse': adresse.trim(),
            'localisation': localisation.trim(),
          },
        ) !=
        null) {
      return;
    }
    await client.rpc(
      'modifier_immeuble_immobilier_admin',
      params: {
        'p_immeuble_id': immeubleId,
        'p_nom': nom.trim(),
        'p_adresse': adresse.trim(),
        'p_localisation': localisation.trim(),
      },
    );
  }

  static Future<void> supprimerImmeubleImmobilier(String immeubleId) async {
    final row = await client
        .from('immobilier_immeubles')
        .select('proprietaire_id, nom')
        .eq('id', immeubleId)
        .single();
    if (await _soumettreActionImmobilierGestionnaire(
          proprietaireId: row['proprietaire_id'].toString(),
          type: 'IMMEUBLE_ARCHIVER',
          titre: 'Archiver un immeuble',
          details: row['nom']?.toString() ?? 'Immeuble',
          donnees: {'immeuble_id': immeubleId},
        ) !=
        null) {
      return;
    }
    await client.rpc(
      'supprimer_immeuble_immobilier_admin',
      params: {'p_immeuble_id': immeubleId},
    );
  }

  static Future<void> creerLogementImmobilier(
    Map<String, dynamic> valeurs,
  ) async {
    final ownerId = valeurs['proprietaire_id']?.toString();
    if (ownerId == null)
      throw StateError('Propriétaire immobilier introuvable.');
    if (await _soumettreActionImmobilierGestionnaire(
          proprietaireId: ownerId,
          type: 'LOGEMENT_CREER',
          titre: 'Créer un logement',
          details: 'Logement ${valeurs['reference'] ?? ''}',
          donnees: valeurs,
        ) !=
        null) {
      return;
    }
    await client.from('immobilier_logements').insert(valeurs);
  }

  static Future<void> modifierLogementImmobilier({
    required String logementId,
    required String nom,
    required String reference,
  }) async {
    final row = await client
        .from('immobilier_logements')
        .select('proprietaire_id, reference')
        .eq('id', logementId)
        .single();
    if (await _soumettreActionImmobilierGestionnaire(
          proprietaireId: row['proprietaire_id'].toString(),
          type: 'LOGEMENT_MODIFIER',
          titre: 'Modifier un logement',
          details: reference.trim(),
          donnees: {
            'logement_id': logementId,
            'nom': nom.trim(),
            'reference': reference.trim(),
          },
        ) !=
        null) {
      return;
    }
    await client.rpc(
      'modifier_logement_immobilier_admin',
      params: {
        'p_logement_id': logementId,
        'p_nom': nom.trim(),
        'p_reference': reference.trim(),
      },
    );
  }

  static Future<void> supprimerLogementImmobilier(String logementId) async {
    final row = await client
        .from('immobilier_logements')
        .select('proprietaire_id, reference')
        .eq('id', logementId)
        .single();
    if (await _soumettreActionImmobilierGestionnaire(
          proprietaireId: row['proprietaire_id'].toString(),
          type: 'LOGEMENT_ARCHIVER',
          titre: 'Archiver un logement',
          details: 'Logement ${row['reference'] ?? ''}',
          donnees: {'logement_id': logementId},
        ) !=
        null) {
      return;
    }
    await client.rpc(
      'supprimer_logement_immobilier_admin',
      params: {'p_logement_id': logementId},
    );
  }

  static Future<void> changerStatutLogementImmobilier({
    required String logementId,
    required String action,
    String? motif,
    DateTime? prochaineEcheance,
  }) async {
    final row = await client
        .from('immobilier_logements')
        .select('proprietaire_id, reference')
        .eq('id', logementId)
        .single();
    if (await _soumettreActionImmobilierGestionnaire(
          proprietaireId: row['proprietaire_id'].toString(),
          type: 'LOGEMENT_STATUT',
          titre: 'Modifier le statut d’un logement',
          details: 'Logement ${row['reference'] ?? ''} · $action',
          donnees: {
            'logement_id': logementId,
            'action': action,
            'motif': motif,
            'prochaine_echeance': prochaineEcheance
                ?.toIso8601String()
                .split('T')
                .first,
          },
        ) !=
        null) {
      return;
    }
    await client.rpc(
      'changer_statut_logement_immobilier',
      params: {
        'p_logement_id': logementId,
        'p_action': action,
        'p_motif': motif,
        'p_prochaine_echeance': prochaineEcheance == null
            ? null
            : prochaineEcheance.toIso8601String().split('T').first,
      },
    );
  }

  static Future<List<Map<String, dynamic>>> getHistoriqueDesactivationLogement(
    String logementId,
  ) async {
    final result = await client
        .from('immobilier_periodes_desactivation')
        .select(
          'id, motif, desactive_le, reactive_le, prochaine_echeance, desactive_par, reactive_par',
        )
        .eq('logement_id', logementId)
        .order('desactive_le', ascending: false);
    return List<Map<String, dynamic>>.from(result);
  }

  static Future<List<Map<String, dynamic>>> getImmobilierDocumentsLocataire({
    required String proprietaireId,
    required String locataireId,
  }) async {
    final result = await client
        .from('immobilier_documents_locataires')
        .select(
          'id, categorie, titre, date_document, document_path, cree_par, created_at',
        )
        .eq('proprietaire_id', proprietaireId)
        .eq('locataire_id', locataireId)
        .order('date_document', ascending: false)
        .order('created_at', ascending: false);
    return List<Map<String, dynamic>>.from(result);
  }

  static Future<void> ajouterDocumentImmobilierLocataire({
    required String proprietaireId,
    required String locataireId,
    required String categorie,
    required String titre,
    required DateTime dateDocument,
    required String documentPath,
  }) async {
    if (await _soumettreActionImmobilierGestionnaire(
          proprietaireId: proprietaireId,
          type: 'DOCUMENT_AJOUTER',
          titre: 'Ajouter un document au profil',
          details: '$titre · $categorie',
          donnees: {
            'locataire_id': locataireId,
            'categorie': categorie,
            'titre': titre.trim(),
            'date_document': dateDocument.toIso8601String().split('T').first,
            'document_path': documentPath,
          },
        ) !=
        null) {
      return;
    }
    await client.from('immobilier_documents_locataires').insert({
      'proprietaire_id': proprietaireId,
      'locataire_id': locataireId,
      'categorie': categorie,
      'titre': titre.trim(),
      'date_document': dateDocument.toIso8601String().split('T').first,
      'document_path': documentPath,
      'cree_par': (await getEmployeConnecte())?.id,
    });
  }

  static Future<String> creerLocataireImmobilier({
    required String proprietaireId,
    required String logementId,
    required String prenom,
    required String nom,
    required String telephone,
    required String whatsapp,
    required String email,
    required String numeroCarteIdentite,
    required DateTime dateDelivranceCarte,
    required String lieuDelivranceCarte,
    required String lieuTravail,
    required String fonction,
    required DateTime dateEntree,
  }) async {
    if (await _soumettreActionImmobilierGestionnaire(
          proprietaireId: proprietaireId,
          type: 'LOCATAIRE_CREER',
          titre: 'Créer un profil locataire',
          details: '$prenom $nom · logement $logementId',
          donnees: {
            'logement_id': logementId,
            'prenom': prenom.trim(),
            'nom': nom.trim(),
            'telephone': telephone.trim(),
            'whatsapp': whatsapp.trim(),
            'email': email.trim(),
            'numero_carte_identite': numeroCarteIdentite.trim(),
            'date_delivrance_carte': dateDelivranceCarte
                .toIso8601String()
                .split('T')
                .first,
            'lieu_delivrance_carte': lieuDelivranceCarte.trim(),
            'lieu_travail': lieuTravail.trim(),
            'fonction': fonction.trim(),
            'date_entree': dateEntree.toIso8601String().split('T').first,
          },
        )
        case final demande?) {
      return demande;
    }
    final result = await client.rpc(
      'creer_locataire_immobilier',
      params: {
        'p_proprietaire_id': proprietaireId,
        'p_logement_id': logementId,
        'p_prenom': prenom.trim(),
        'p_nom': nom.trim(),
        'p_telephone': telephone.trim(),
        'p_whatsapp': whatsapp.trim(),
        'p_email': email.trim(),
        'p_numero_carte_identite': numeroCarteIdentite.trim(),
        'p_date_delivrance_carte': dateDelivranceCarte
            .toIso8601String()
            .split('T')
            .first,
        'p_lieu_delivrance_carte': lieuDelivranceCarte.trim(),
        'p_lieu_travail': lieuTravail.trim(),
        'p_fonction': fonction.trim(),
        'p_date_entree': dateEntree.toIso8601String().split('T').first,
      },
    );
    return result.toString();
  }

  static Future<String> creerLocataireAvecContratImmobilier({
    required String proprietaireId,
    required String logementId,
    required String prenom,
    required String nom,
    required String telephone,
    required String whatsapp,
    required String email,
    required String numeroCarteIdentite,
    required DateTime dateDelivranceCarte,
    required String lieuDelivranceCarte,
    required String lieuTravail,
    required String fonction,
    required int montantCaution,
    required DateTime dateEntree,
    required DateTime dateFin,
    required DateTime premiereEcheance,
    required int loyerMensuel,
    required String frequence,
    required int montantVerse,
    required bool versementConfirme,
    required DateTime dateVersement,
    required String modePaiement,
    required String referenceVersement,
    required double indexEau,
    required double indexElectricite,
  }) async {
    final result = await client.rpc(
      'creer_locataire_avec_contrat_immobilier',
      params: {
        'p_proprietaire_id': proprietaireId,
        'p_logement_id': logementId,
        'p_prenom': prenom,
        'p_nom': nom,
        'p_telephone': telephone,
        'p_whatsapp': whatsapp,
        'p_email': email,
        'p_numero_carte_identite': numeroCarteIdentite,
        'p_date_delivrance_carte': dateDelivranceCarte
            .toIso8601String()
            .split('T')
            .first,
        'p_lieu_delivrance_carte': lieuDelivranceCarte,
        'p_lieu_travail': lieuTravail,
        'p_fonction': fonction,
        'p_montant_caution': montantCaution,
        'p_date_entree': dateEntree.toIso8601String().split('T').first,
        'p_date_fin': dateFin.toIso8601String().split('T').first,
        'p_premiere_echeance': premiereEcheance
            .toIso8601String()
            .split('T')
            .first,
        'p_loyer_mensuel': loyerMensuel,
        'p_frequence': frequence,
        'p_montant_verse': montantVerse,
        'p_versement_confirme': versementConfirme,
        'p_date_versement': dateVersement.toIso8601String().split('T').first,
        'p_mode_paiement': modePaiement,
        'p_reference_versement': referenceVersement,
        'p_index_eau': indexEau,
        'p_index_electricite': indexElectricite,
      },
    );
    return result.toString();
  }

  static Future<void> modifierLocataireImmobilier({
    required String locataireId,
    required String prenom,
    required String nom,
    required String telephone,
    required String whatsapp,
    required String email,
    required DateTime dateEntree,
    required String logementId,
    required String numeroCarteIdentite,
    required DateTime dateDelivranceCarte,
    required String lieuDelivranceCarte,
    required String lieuTravail,
    required String fonction,
    int? montantCaution,
  }) async {
    final row = await client
        .from('immobilier_locataires')
        .select('proprietaire_id, prenom, nom')
        .eq('id', locataireId)
        .single();
    if (await _soumettreActionImmobilierGestionnaire(
          proprietaireId: row['proprietaire_id'].toString(),
          type: 'LOCATAIRE_MODIFIER',
          titre: 'Modifier le profil locataire',
          details: '$prenom $nom'.trim(),
          donnees: {
            'locataire_id': locataireId,
            'prenom': prenom.trim(),
            'nom': nom.trim(),
            'telephone': telephone.trim(),
            'whatsapp': whatsapp.trim(),
            'email': email.trim(),
            'logement_id': logementId,
            'numero_carte_identite': numeroCarteIdentite.trim(),
            'date_delivrance_carte': dateDelivranceCarte
                .toIso8601String()
                .split('T')
                .first,
            'lieu_delivrance_carte': lieuDelivranceCarte.trim(),
            'lieu_travail': lieuTravail.trim(),
            'fonction': fonction.trim(),
            'montant_caution': montantCaution,
            'date_entree': dateEntree.toIso8601String().split('T').first,
          },
        ) !=
        null) {
      return;
    }
    await client.rpc(
      'modifier_profil_locataire_immobilier',
      params: {
        'p_locataire_id': locataireId,
        'p_prenom': prenom.trim(),
        'p_nom': nom.trim(),
        'p_telephone': telephone.trim(),
        'p_whatsapp': whatsapp.trim(),
        'p_email': email.trim(),
        'p_logement_id': logementId,
        'p_numero_carte_identite': numeroCarteIdentite.trim(),
        'p_date_delivrance_carte': dateDelivranceCarte
            .toIso8601String()
            .split('T')
            .first,
        'p_lieu_delivrance_carte': lieuDelivranceCarte.trim(),
        'p_lieu_travail': lieuTravail.trim(),
        'p_fonction': fonction.trim(),
        'p_montant_caution': montantCaution,
        'p_date_entree': dateEntree.toIso8601String().split('T').first,
      },
    );
  }

  static Future<void> archiverLocataireImmobilier(String locataireId) async {
    final row = await client
        .from('immobilier_locataires')
        .select('proprietaire_id, prenom, nom')
        .eq('id', locataireId)
        .single();
    if (await _soumettreActionImmobilierGestionnaire(
          proprietaireId: row['proprietaire_id'].toString(),
          type: 'LOCATAIRE_ARCHIVER',
          titre: 'Archiver un profil locataire',
          details: '${row['prenom'] ?? ''} ${row['nom'] ?? ''}'.trim(),
          donnees: {'locataire_id': locataireId},
        ) !=
        null) {
      return;
    }
    await client.rpc(
      'supprimer_locataire_immobilier',
      params: {'p_locataire_id': locataireId},
    );
  }

  static Future<String?> cloturerLocataireImmobilier({
    required String locataireId,
    required String typeCloture,
    required int montantRemboursement,
  }) async {
    final row = await client
        .from('immobilier_locataires')
        .select('proprietaire_id, prenom, nom')
        .eq('id', locataireId)
        .single();
    final ownerId = row['proprietaire_id'].toString();
    final demande = await _soumettreActionImmobilierGestionnaire(
      proprietaireId: ownerId,
      type: 'LOCATAIRE_CLOTURER',
      titre: 'Clôturer le profil locataire',
      details:
          '${row['prenom'] ?? ''} ${row['nom'] ?? ''} · $typeCloture · remboursement proposé : $montantRemboursement FCFA',
      donnees: {
        'locataire_id': locataireId,
        'type_cloture': typeCloture,
        'montant_remboursement': montantRemboursement,
      },
    );
    if (demande != null) return demande;
    await client.rpc(
      'cloturer_locataire_immobilier',
      params: {
        'p_locataire_id': locataireId,
        'p_type_cloture': typeCloture,
        'p_montant_remboursement': montantRemboursement,
      },
    );
    return null;
  }

  static Future<void> creerContratImmobilier(
    Map<String, dynamic> valeurs,
  ) async {
    final ownerId = valeurs['proprietaire_id']?.toString();
    if (ownerId == null)
      throw StateError('Propriétaire immobilier introuvable.');
    if (await _soumettreActionImmobilierGestionnaire(
          proprietaireId: ownerId,
          type: 'CONTRAT_CREER',
          titre: 'Créer un contrat de location',
          details: 'Contrat du locataire ${valeurs['locataire_id'] ?? ''}',
          donnees: valeurs,
        ) !=
        null) {
      return;
    }
    await client.from('immobilier_contrats').insert(valeurs);
  }

  static Future<String> creerContratInitialImmobilier({
    required String proprietaireId,
    required String locataireId,
    required DateTime dateDebut,
    required DateTime dateFin,
    required DateTime premiereEcheance,
    required int loyerMensuel,
    required int montantCaution,
    required String frequence,
    required int montantVerse,
    required bool versementConfirme,
    required DateTime dateVersement,
    required String modePaiement,
    required String referenceVersement,
    required double indexEau,
    required double indexElectricite,
    String? documentPath,
    String? justificatifPath,
    String? logementReprise,
    bool brouillon = false,
    String? actionId,
  }) async {
    final donnees = <String, dynamic>{
      'locataire_id': locataireId,
      'date_debut': dateDebut.toIso8601String().split('T').first,
      'date_fin': dateFin.toIso8601String().split('T').first,
      'premiere_echeance': premiereEcheance.toIso8601String().split('T').first,
      'loyer_mensuel': loyerMensuel,
      'montant_caution': montantCaution,
      'frequence': frequence,
      'montant_verse': montantVerse,
      'versement_confirme': versementConfirme,
      'date_versement': dateVersement.toIso8601String().split('T').first,
      'mode_paiement': modePaiement,
      'reference_versement': referenceVersement,
      'index_eau': indexEau,
      'index_electricite': indexElectricite,
      'document_path': documentPath,
      'justificatif_path': justificatifPath,
      'logement_reprise': logementReprise,
    };
    if (brouillon) {
      final id = await enregistrerBrouillonContratImmobilier(
        actionId: actionId,
        proprietaireId: proprietaireId,
        typeAction: 'CONTRAT_INITIAL',
        titre: 'Créer un contrat de location',
        details: 'Contrat initial du locataire $locataireId',
        donnees: donnees,
      );
      return 'BROUILLON:$id';
    }
    if (await _soumettreActionImmobilierGestionnaire(
          proprietaireId: proprietaireId,
          type: 'CONTRAT_INITIAL',
          titre: 'Créer un contrat de location',
          details: 'Contrat initial du locataire $locataireId',
          donnees: donnees,
        )
        case final demande?) {
      return demande;
    }
    final result = await client.rpc(
      logementReprise == null
          ? 'creer_contrat_initial_immobilier'
          : 'creer_nouveau_contrat_immobilier',
      params: {
        'p_proprietaire_id': proprietaireId,
        'p_locataire_id': locataireId,
        'p_date_debut': dateDebut.toIso8601String().split('T').first,
        'p_date_fin': dateFin.toIso8601String().split('T').first,
        'p_premiere_echeance': premiereEcheance
            .toIso8601String()
            .split('T')
            .first,
        'p_loyer_mensuel': loyerMensuel,
        'p_montant_caution': montantCaution,
        'p_frequence': frequence,
        'p_montant_verse': montantVerse,
        'p_versement_confirme': versementConfirme,
        'p_date_versement': dateVersement.toIso8601String().split('T').first,
        'p_mode_paiement': modePaiement,
        'p_reference_versement': referenceVersement,
        'p_index_eau': indexEau,
        'p_index_electricite': indexElectricite,
        'p_document_path': documentPath,
        'p_justificatif_path': justificatifPath,
        if (logementReprise != null) 'p_logement_reprise': logementReprise,
      },
    );
    return result.toString();
  }

  static Future<String> creerContratImmobilierAvecVersement({
    required String proprietaireId,
    required String locataireId,
    required String logementId,
    required DateTime dateDebut,
    required DateTime dateFin,
    required DateTime premiereEcheance,
    required int loyerMensuel,
    required int montantCaution,
    required String frequence,
    required int montantVerse,
    required bool versementConfirme,
    required DateTime dateVersement,
    required String modePaiement,
    String? referenceVersement,
    required double indexEau,
    required double indexElectricite,
  }) async {
    final result = await client.rpc(
      'creer_contrat_immobilier_avec_versement',
      params: {
        'p_proprietaire_id': proprietaireId,
        'p_locataire_id': locataireId,
        'p_logement_id': logementId,
        'p_date_debut': dateDebut.toIso8601String().split('T').first,
        'p_date_fin': dateFin.toIso8601String().split('T').first,
        'p_premiere_echeance': premiereEcheance
            .toIso8601String()
            .split('T')
            .first,
        'p_loyer_mensuel': loyerMensuel,
        'p_montant_caution': montantCaution,
        'p_frequence': frequence,
        'p_montant_verse': montantVerse,
        'p_versement_confirme': versementConfirme,
        'p_date_versement': dateVersement.toIso8601String().split('T').first,
        'p_mode_paiement': modePaiement,
        'p_reference_versement': referenceVersement,
        'p_index_eau': indexEau,
        'p_index_electricite': indexElectricite,
      },
    );
    return result.toString();
  }

  static Future<String> prolongerContratImmobilier({
    required String contratPrecedentId,
    required DateTime dateFin,
    required DateTime premiereEcheance,
    required int loyerMensuel,
    required String frequence,
    required int montantVerse,
    required DateTime dateVersement,
    required String modePaiement,
    required String referenceVersement,
    String? documentPath,
    required double indexEau,
    required double indexElectricite,
    String? justificatifPath,
    bool brouillon = false,
    String? actionId,
  }) async {
    final contrat = await client
        .from('immobilier_contrats')
        .select('proprietaire_id, locataire_id')
        .eq('id', contratPrecedentId)
        .single();
    final donnees = <String, dynamic>{
      'contrat_precedent_id': contratPrecedentId,
      'locataire_id': contrat['locataire_id'],
      'date_fin': dateFin.toIso8601String().split('T').first,
      'premiere_echeance': premiereEcheance.toIso8601String().split('T').first,
      'loyer_mensuel': loyerMensuel,
      'frequence': frequence,
      'montant_verse': montantVerse,
      'date_versement': dateVersement.toIso8601String().split('T').first,
      'mode_paiement': modePaiement,
      'reference_versement': referenceVersement,
      'document_path': documentPath,
      'index_eau': indexEau,
      'index_electricite': indexElectricite,
      'justificatif_path': justificatifPath,
    };
    if (brouillon) {
      final id = await enregistrerBrouillonContratImmobilier(
        actionId: actionId,
        proprietaireId: contrat['proprietaire_id'].toString(),
        typeAction: 'CONTRAT_PROLONGER',
        titre: 'Renouveler un contrat de location',
        details:
            'Renouvellement du contrat du locataire ${contrat['locataire_id']}',
        donnees: donnees,
      );
      return 'BROUILLON:$id';
    }
    if (await _soumettreActionImmobilierGestionnaire(
          proprietaireId: contrat['proprietaire_id'].toString(),
          type: 'CONTRAT_PROLONGER',
          titre: 'Renouveler un contrat de location',
          details:
              'Renouvellement du contrat du locataire ${contrat['locataire_id']}',
          donnees: donnees,
        )
        case final demande?) {
      return demande;
    }
    final result = await client.rpc(
      'prolonger_contrat_immobilier',
      params: {
        'p_contrat_precedent_id': contratPrecedentId,
        'p_date_fin': dateFin.toIso8601String().split('T').first,
        'p_premiere_echeance': premiereEcheance
            .toIso8601String()
            .split('T')
            .first,
        'p_loyer_mensuel': loyerMensuel,
        'p_frequence': frequence,
        'p_montant_verse': montantVerse,
        'p_date_versement': dateVersement.toIso8601String().split('T').first,
        'p_mode_paiement': modePaiement,
        'p_reference_versement': referenceVersement,
        'p_document_path': documentPath,
        'p_justificatif_path': justificatifPath,
        'p_index_eau': indexEau,
        'p_index_electricite': indexElectricite,
      },
    );
    return result.toString();
  }

  static Future<String?> modifierContratImmobilier({
    required String contratId,
    required Map<String, dynamic> valeurs,
    bool brouillon = false,
    String? actionId,
  }) async {
    final row = await client
        .from('immobilier_contrats')
        .select('proprietaire_id, locataire_id')
        .eq('id', contratId)
        .single();
    if (brouillon) {
      return enregistrerBrouillonContratImmobilier(
        actionId: actionId,
        proprietaireId: row['proprietaire_id'].toString(),
        typeAction: 'CONTRAT_MODIFIER',
        titre: 'Modifier un contrat de location',
        details: 'Contrat du locataire ${row['locataire_id']}',
        donnees: {
          'contrat_id': contratId,
          'locataire_id': row['locataire_id'],
          ...valeurs,
        },
      );
    }
    if (await _soumettreActionImmobilierGestionnaire(
          proprietaireId: row['proprietaire_id'].toString(),
          type: 'CONTRAT_MODIFIER',
          titre: 'Modifier un contrat de location',
          details: 'Contrat du locataire ${row['locataire_id']}',
          donnees: {'contrat_id': contratId, ...valeurs},
        ) !=
        null) {
      return null;
    }
    await client.rpc(
      'modifier_contrat_immobilier',
      params: {
        'p_contrat_id': contratId,
        'p_date_debut': valeurs['date_debut'],
        'p_date_fin': valeurs['date_fin'],
        'p_premiere_echeance': valeurs['premiere_echeance'],
        'p_loyer_mensuel': valeurs['loyer_mensuel'],
        'p_montant_caution': valeurs['montant_caution'],
        'p_frequence': valeurs['frequence'],
        'p_index_eau': valeurs['index_eau'],
        'p_index_electricite': valeurs['index_electricite'],
      },
    );
    return null;
  }

  static Future<void> confirmerContratImmobilier(String contratId) async {
    await client.rpc(
      'confirmer_contrat_immobilier',
      params: {'p_contrat_id': contratId},
    );
  }

  static Future<void> invaliderConfirmationContratImmobilier(
    String contratId,
  ) async {
    await client.rpc(
      'invalider_confirmation_contrat_immobilier',
      params: {'p_contrat_id': contratId},
    );
  }

  static Future<void> supprimerContratImmobilier(String contratId) async {
    final row = await client
        .from('immobilier_contrats')
        .select('proprietaire_id, locataire_id')
        .eq('id', contratId)
        .single();
    if (await _soumettreActionImmobilierGestionnaire(
          proprietaireId: row['proprietaire_id'].toString(),
          type: 'CONTRAT_ARCHIVER',
          titre: 'Archiver un contrat de location',
          details: 'Contrat du locataire ${row['locataire_id']}',
          donnees: {'contrat_id': contratId},
        ) !=
        null) {
      return;
    }
    await client.rpc(
      'supprimer_contrat_immobilier',
      params: {'p_contrat_id': contratId},
    );
  }

  static Future<void> creerFactureImmobiliere(
    Map<String, dynamic> valeurs, {
    String? justificatifPath,
    int montantRecu = 0,
    DateTime? datePaiement,
    String modePaiement = 'ESPECE',
    String? observations,
  }) async {
    final ownerId = valeurs['proprietaire_id']?.toString();
    if (ownerId == null)
      throw StateError('Propriétaire immobilier introuvable.');
    if (await _soumettreActionImmobilierGestionnaire(
          proprietaireId: ownerId,
          type: 'FACTURE_CREER',
          titre: 'Créer une facture immobilière',
          details:
              '${valeurs['libelle'] ?? 'Facture'} · ${valeurs['montant'] ?? ''} FCFA',
          donnees: {
            ...valeurs,
            'justificatif_path': justificatifPath,
            'montant_recu': montantRecu,
            'date_paiement': datePaiement?.toIso8601String().split('T').first,
            'mode_paiement': modePaiement,
            'observations': observations,
          },
        ) !=
        null) {
      return;
    }
    final echeanceId = valeurs['echeance_id']?.toString();
    if (echeanceId != null && echeanceId.isNotEmpty) {
      await client.rpc(
        'creer_facture_echeance_immobiliere',
        params: {
          'p_echeance_id': echeanceId,
          'p_libelle': valeurs['libelle'],
          'p_document_path': valeurs['document_path'],
          'p_justificatif_path': justificatifPath,
          'p_montant_recu': montantRecu,
          'p_date_paiement': datePaiement?.toIso8601String().split('T').first,
          'p_mode_paiement': modePaiement,
          'p_observations': observations,
          'p_payeur': valeurs['payeur'] ?? 'LOCATAIRE',
        },
      );
      return;
    }
    await client.rpc(
      valeurs['type_contrat'] == true
          ? 'creer_facture_type_contrat_immobiliere'
          : 'creer_facture_immobiliere_avec_encaissement',
      params: {
        'p_proprietaire_id': valeurs['proprietaire_id'],
        'p_locataire_id': valeurs['locataire_id'],
        'p_logement_id': valeurs['logement_id'],
        'p_nature': valeurs['nature'],
        'p_libelle': valeurs['libelle'],
        'p_date_limite': valeurs['date_limite'],
        'p_montant': valeurs['montant'],
        'p_periode_debut': valeurs['periode_debut'],
        'p_periode_fin': valeurs['periode_fin'],
        'p_document_path': valeurs['document_path'],
        'p_justificatif_path': justificatifPath,
        'p_montant_recu': montantRecu,
        'p_date_paiement': datePaiement?.toIso8601String().split('T').first,
        'p_mode_paiement': modePaiement,
        'p_observations': observations,
        'p_payeur': valeurs['payeur'] ?? 'LOCATAIRE',
      },
    );
  }

  static Future<void> modifierFactureImmobiliere({
    required String factureId,
    required String libelle,
    required int montant,
    required DateTime dateLimite,
    DateTime? periodeDebut,
    DateTime? periodeFin,
  }) async {
    await client.rpc(
      'modifier_facture_immobiliere',
      params: {
        'p_facture_id': factureId,
        'p_libelle': libelle.trim(),
        'p_montant': montant,
        'p_date_limite': dateLimite.toIso8601String().split('T').first,
        'p_periode_debut': periodeDebut?.toIso8601String().split('T').first,
        'p_periode_fin': periodeFin?.toIso8601String().split('T').first,
      },
    );
  }

  static Future<void> creerFactureRecurrenteImmobiliere({
    required String proprietaireId,
    required String locataireId,
    required String logementId,
    required String contratId,
    required String nature,
    required String libelle,
    required DateTime premiereOccurrence,
    required int montant,
    required String frequence,
    String? documentPath,
    String payeur = 'LOCATAIRE',
  }) async {
    if (await _soumettreActionImmobilierGestionnaire(
          proprietaireId: proprietaireId,
          type: 'FACTURE_RECURRENTE_CREER',
          titre: 'Créer une facture récurrente',
          details: '$libelle · $montant FCFA · $frequence',
          donnees: {
            'locataire_id': locataireId,
            'logement_id': logementId,
            'contrat_id': contratId,
            'nature': nature,
            'libelle': libelle,
            'premiere_occurrence': premiereOccurrence
                .toIso8601String()
                .split('T')
                .first,
            'montant': montant,
            'frequence': frequence,
            'document_path': documentPath,
            'payeur': payeur,
          },
        ) !=
        null) {
      return;
    }
    await client.rpc(
      'creer_facture_recurrente_immobiliere',
      params: {
        'p_proprietaire_id': proprietaireId,
        'p_locataire_id': locataireId,
        'p_logement_id': logementId,
        'p_contrat_id': contratId,
        'p_nature': nature,
        'p_libelle': libelle,
        'p_premiere_occurrence': premiereOccurrence
            .toIso8601String()
            .split('T')
            .first,
        'p_montant': montant,
        'p_frequence': frequence,
        'p_document_path': documentPath,
        'p_payeur': payeur,
      },
    );
    await genererFacturesRecurrentesImmobilier(proprietaireId);
  }

  static Future<int> genererFacturesRecurrentesImmobilier(
    String proprietaireId,
  ) async {
    final result = await client.rpc(
      'generer_factures_recurrentes_immobilier',
      params: {'p_proprietaire_id': proprietaireId},
    );
    return (result as num?)?.toInt() ?? 0;
  }

  static Future<void> imputerCautionSurFactures({
    required String locataireId,
    required List<String> factureIds,
  }) async {
    await client.rpc(
      'imputer_caution_sur_factures_immobilier',
      params: {'p_locataire_id': locataireId, 'p_facture_ids': factureIds},
    );
  }

  static Future<String> enregistrerPaiementImmobilier({
    required String cleOperation,
    required String proprietaireId,
    required String locataireId,
    required String logementId,
    String? echeanceId,
    String? factureId,
    required String nature,
    required String sens,
    required int montant,
    required DateTime datePaiement,
    DateTime? periodeDebut,
    DateTime? periodeFin,
    required String modePaiement,
    String? referenceTransaction,
    String? justificatifPath,
    String? observations,
    String? remboursementDe,
  }) async {
    if (await _soumettreActionImmobilierGestionnaire(
          proprietaireId: proprietaireId,
          type: 'PAIEMENT_ENREGISTRER',
          titre: sens == 'SORTIE'
              ? 'Enregistrer un remboursement'
              : 'Enregistrer un paiement',
          details: '$nature · $montant FCFA · $locataireId',
          donnees: {
            'cle_operation': cleOperation,
            'locataire_id': locataireId,
            'logement_id': logementId,
            'echeance_id': echeanceId,
            'facture_id': factureId,
            'nature': nature,
            'sens': sens,
            'montant': montant,
            'date_paiement': datePaiement.toIso8601String().split('T').first,
            'periode_debut': periodeDebut?.toIso8601String().split('T').first,
            'periode_fin': periodeFin?.toIso8601String().split('T').first,
            'mode_paiement': modePaiement,
            'reference_transaction': referenceTransaction,
            'justificatif_path': justificatifPath,
            'observations': observations,
            'remboursement_de': remboursementDe,
          },
        )
        case final demande?) {
      return demande;
    }
    final result = await client.rpc(
      'enregistrer_paiement_immobilier',
      params: {
        'p_cle_operation': cleOperation,
        'p_proprietaire_id': proprietaireId,
        'p_locataire_id': locataireId,
        'p_logement_id': logementId,
        'p_echeance_id': echeanceId,
        'p_facture_id': factureId,
        'p_nature': nature,
        'p_sens': sens,
        'p_montant': montant,
        'p_date_paiement': datePaiement.toIso8601String().split('T').first,
        'p_periode_debut': periodeDebut?.toIso8601String().split('T').first,
        'p_periode_fin': periodeFin?.toIso8601String().split('T').first,
        'p_mode_paiement': modePaiement,
        'p_reference_transaction': referenceTransaction,
        'p_justificatif_path': justificatifPath,
        'p_observations': observations,
        'p_remboursement_de': remboursementDe,
      },
    );
    return result.toString();
  }

  static Future<String> enregistrerDepenseImmobiliere({
    required String cleOperation,
    required String proprietaireId,
    String? immeubleId,
    String? logementId,
    required String categorie,
    required String description,
    required int montant,
    required DateTime dateDepense,
    required String modePaiement,
    String? referenceTransaction,
    String? justificatifPath,
    String? observations,
  }) async {
    final result = await client.rpc(
      'enregistrer_depense_immobiliere',
      params: {
        'p_cle_operation': cleOperation,
        'p_proprietaire_id': proprietaireId,
        'p_immeuble_id': immeubleId,
        'p_logement_id': logementId,
        'p_categorie': categorie,
        'p_description': description,
        'p_montant': montant,
        'p_date_depense': dateDepense.toIso8601String().split('T').first,
        'p_mode_paiement': modePaiement,
        'p_reference_transaction': referenceTransaction,
        'p_justificatif_path': justificatifPath,
        'p_observations': observations,
      },
    );
    return result.toString();
  }

  static Future<String> soumettreDepenseImmobiliere({
    required String cleOperation,
    required String proprietaireId,
    String? immeubleId,
    String? logementId,
    required String categorie,
    required String description,
    required int montant,
    required DateTime dateDepense,
    required String modePaiement,
    String? referenceTransaction,
    String? justificatifPath,
    String? observations,
  }) async {
    final result = await client.rpc(
      'soumettre_depense_immobiliere',
      params: {
        'p_cle_operation': cleOperation,
        'p_proprietaire_id': proprietaireId,
        'p_immeuble_id': immeubleId,
        'p_logement_id': logementId,
        'p_categorie': categorie,
        'p_description': description,
        'p_montant': montant,
        'p_date_depense': dateDepense.toIso8601String().split('T').first,
        'p_mode_paiement': modePaiement,
        'p_reference_transaction': referenceTransaction,
        'p_justificatif_path': justificatifPath,
        'p_observations': observations,
      },
    );
    return result.toString();
  }

  static Future<void> deciderDepenseImmobiliere({
    required String depenseId,
    required bool accepter,
    String? motif,
  }) async {
    await client.rpc(
      'decider_depense_immobiliere',
      params: {
        'p_depense_id': depenseId,
        'p_accepter': accepter,
        'p_motif': motif,
      },
    );
  }

  // ===== CONFIGURATION ET COEFFICIENT =====
  static Future<String?> getCoefficientVente() async {
    final result = await client.rpc('get_coefficient_vente');
    return result?.toString();
  }

  static Future<void> definirCoefficientVente(String coefficient) async {
    await client.rpc(
      'definir_coefficient_vente',
      params: {'p_coefficient': coefficient},
    );
  }

  // ===== STATISTIQUES PAR PÉRIODE =====
  static Future<List<Map<String, dynamic>>> getCAParPeriode(
    String type, {
    DateTime? debut,
    DateTime? fin,
  }) async {
    try {
      final result = await client.rpc(
        'get_ca_par_periode',
        params: {
          'p_type': type,
          'p_debut': debut?.toIso8601String().split('T')[0],
          'p_fin': fin?.toIso8601String().split('T')[0],
        },
      );
      return List<Map<String, dynamic>>.from(result as List);
    } catch (e) {
      rethrow;
    }
  }

  // ===== REINITIALISER STATISTIQUES =====
  static Future<void> reinitialiserStatistiques() async {
    await client.rpc('reinitialiser_statistiques');
  }

  // ===== COMMANDE DE VENTE DE PUBLICITÉ =====
  static Future<Map<String, dynamic>> creerCommandeVenteDePublicite({
    required String publiciteId,
    required List<Map<String, dynamic>> lignes,
    String remarque = '',
  }) async {
    final result = await client.rpc(
      'creer_commande_vente_de_publicite',
      params: {
        'p_publicite_id': publiciteId,
        'p_lignes': lignes,
        'p_remarque': remarque,
      },
    );
    return Map<String, dynamic>.from(result[0] as Map);
  }
}
