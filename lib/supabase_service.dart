import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:divina_shopping/app.dart';

class Supa {
  static final client = Supabase.instance.client;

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
    await client.auth.signInWithPassword(
      email: email.trim(),
      password: motDePasse,
    );
  }

  static Future<void> demanderLienReinitialisation(String email) =>
      client.auth.resetPasswordForEmail(email.trim().toLowerCase());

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

  static Future<void> deconnecter() => client.auth.signOut();

  static Future<Map<String, dynamic>> getFormatEtiquettes() async {
    try {
      final results = await client.from('format_etiquettes').select().eq('id', true);
      if (results.isEmpty) {
        throw StateError('Format étiquettes non trouvé');
      }
      return results.first as Map<String, dynamic>;
    } catch (e) {
      throw StateError('Erreur lors de la récupération du format: $e');
    }
  }

  static Future<void> enregistrerFormatEtiquettes({
    required double? largeurMm,
    required double? hauteurMm,
  }) async {
    try {
      final results = await client
          .from('format_etiquettes')
          .update({'largeur_mm': largeurMm, 'hauteur_mm': hauteurMm})
          .eq('id', true)
          .select();
      if (results.isEmpty) {
        throw StateError('Impossible de mettre à jour le format étiquettes');
      }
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
  static Future<List<Produit>> getArticles() async {
    final res = await client.rpc('get_articles_localisation');
    return (res as List)
        .map(
          (e) => Produit(
            e['code'].toString(),
            e['nom'].toString(),
            (e['prix_vente'] as num).toInt(),
            (e['quantite'] as num).toInt(),
            (e['categorie'] ?? '').toString(),
            ((e['prix_achat'] as num?)?.toInt() ?? 0),
            imageUrl: e['image_url']?.toString(),
            prixAchatUsd: (e['prix_achat_usd'] as num?)?.toDouble(),
            localisationFournisseur: e['fournisseur_localisation']?.toString(),
            fournisseur: e['fournisseur_nom']?.toString(),
          ),
        )
        .toList();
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

  static Future<void> supprimerImage(String chemin) async {
    await client.storage.from('divina-images').remove([chemin]);
  }

  static Future<String> urlImage(String? chemin) async {
    if (chemin == null || chemin.isEmpty) return '';
    if (Uri.tryParse(chemin)?.hasScheme == true) return chemin;
    return client.storage.from('divina-images').createSignedUrl(chemin, 3600);
  }

  static Future<Uint8List> telechargerImage(String chemin) async {
    if (chemin.isEmpty || Uri.tryParse(chemin)?.hasScheme == true) {
      throw ArgumentError('Le chemin de stockage de l’image est invalide.');
    }
    return client.storage.from('divina-images').download(chemin);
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
  static Future<List<Employe>> getEmployes() async {
    final res = await client
        .from('employes')
        .select('id, prenom, nom, email, role, actif, date_entree')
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
          ),
        )
        .toList();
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
        .select('id, prenom, nom, email, role, actif, date_entree')
        .eq('auth_user_id', userId)
        .maybeSingle();
    if (row == null) return null;
    return Employe(
      id: row['id'].toString(),
      prenom: row['prenom'],
      nom: row['nom'],
      email: row['email']?.toString() ?? '',
      role: row['role'],
      actif: row['actif'] ?? true,
      dateEntree: row['date_entree'] ?? '',
    );
  }

  static Future<Employe> inviterEmploye(Employe e) async {
    final FunctionResponse response;
    try {
      response = await client.functions.invoke(
        'create-employee',
        body: {
          'employe_id': e.id.isEmpty ? null : e.id,
          'prenom': e.prenom,
          'nom': e.nom,
          'email': e.email,
          'role': e.role,
          'date_entree': e.dateEntree,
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
    final employee = Map<String, dynamic>.from(body['employee'] as Map);
    return Employe(
      id: employee['id'].toString(),
      prenom: employee['prenom'],
      nom: employee['nom'],
      email: employee['email'],
      role: employee['role'],
      actif: employee['actif'] ?? true,
      dateEntree: employee['date_entree'] ?? '',
    );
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

  static Future<List<Map<String, dynamic>>> getPromotions() async {
    final result = await client
        .from('promotions')
        .select(
          'id, article_id, titre, description, remise_pourcentage, debut, fin, actif, created_at, article:articles(nom)',
        )
        .order('created_at', ascending: false);
    return List<Map<String, dynamic>>.from(result);
  }

  static Future<List<Map<String, dynamic>>> getArticlesPourPromotion() async {
    final result = await client
        .from('articles')
        .select('id, nom, actif')
        .order('nom');
    return List<Map<String, dynamic>>.from(result);
  }

  static Future<void> enregistrerPromotion({
    String? id,
    required String? articleId,
    required String titre,
    required String? description,
    required double remisePourcentage,
    required DateTime? debut,
    required DateTime? fin,
    required bool actif,
  }) async {
    final valeurs = {
      'article_id': articleId,
      'titre': titre,
      'description': description,
      'remise_pourcentage': remisePourcentage,
      'debut': debut?.toUtc().toIso8601String(),
      'fin': fin?.toUtc().toIso8601String(),
      'actif': actif,
    };
    if (id == null) {
      final employe = await getEmployeConnecte();
      if (employe == null || !employe.actif || employe.role != 'PROPRIETAIRE') {
        throw StateError('Seul le propriétaire peut créer une promotion.');
      }
      await client.from('promotions').insert({
        ...valeurs,
        'cree_par': employe.id,
      });
      return;
    }

    final result = await client
        .from('promotions')
        .update(valeurs)
        .eq('id', id)
        .select('id');
    if ((result as List).isEmpty) {
      throw StateError('La promotion n’existe plus ou n’est pas modifiable.');
    }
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
  static Future<List<Map<String, dynamic>>> getVentes() async {
    final res = await client
        .from('ventes')
        .select()
        .isFilter('annulee_le', null)
        .order('created_at', ascending: false);
    final ventes = List<Map<String, dynamic>>.from(res);
    for (final vente in ventes) {
      vente['qte'] = (vente['qte'] as num?)?.toInt() ?? 0;
      vente['total'] = (vente['total'] as num?)?.toInt() ?? 0;
      vente['cout'] = (vente['cout'] as num?)?.toInt() ?? 0;
    }
    final employe = await getEmployeConnecte();
    if (employe == null) return ventes;
    final commandes = await client
        .from('commandes_vente')
        .select('id, reference, client, frais_livraison, livreur_id, livree_le')
        .eq('statut', 'LIVREE');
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

  static Future<List<Map<String, dynamic>>> getMesVentesDuJour() async {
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

    final now = DateTime.now();
    final debut = DateTime(now.year, now.month, now.day);
    final fin = debut.add(const Duration(days: 1));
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
    final res = await client
        .from('depenses')
        .select()
        .order('created_at', ascending: false);
    return List<Map<String, dynamic>>.from(res);
  }

  static Future<bool> ajouterDepense(
    String libelle,
    int montant,
    String modeRetrait, // ESPECE ou MOMO
  ) async {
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
      'description': libelle,
    };
    
    if (employe.role == 'PROPRIETAIRE') {
      depense['validee_par_proprietaire'] = employe.id;
      depense['validee_le_proprietaire'] = maintenant;
    }
    
    final result = await client
        .from('depenses')
        .insert(depense)
        .select('id')
        .single();
    
    // Si la dépense est validée (propriétaire), enregistrer le mouvement de trésorerie
    if (statut == 'VALIDEE') {
      try {
        await client.rpc(
          'enregistrer_depense_mouvement',
          params: {
            'p_montant': montant,
            'p_mode_retrait': modeRetrait,
            'p_description': 'Dépense: $libelle',
          },
        );
      } catch (e) {
        debugPrint('Erreur enregistrement mouvement dépense: $e');
      }
    }
    
    return statut != 'VALIDEE';
  }

  static Future<void> validerDepense(String depenseId) async {
    final employe = await getEmployeConnecte();
    if (employe == null) {
      throw StateError('Aucun employé connecté pour valider la dépense.');
    }

    final maintenant = DateTime.now().toUtc().toIso8601String();
    final Map<String, dynamic> changements;
    if (employe.role == 'GESTIONNAIRE') {
      changements = {
        'statut_validation': 'EN_ATTENTE_PROPRIETAIRE',
        'validee_par_gestionnaire': employe.id,
        'validee_le_gestionnaire': maintenant,
      };
    } else if (employe.role == 'PROPRIETAIRE') {
      changements = {
        'statut_validation': 'VALIDEE',
        'validee_par_proprietaire': employe.id,
        'validee_le_proprietaire': maintenant,
      };
    } else {
      throw StateError('Seul le gestionnaire ou le propriétaire peut valider.');
    }

    final result = employe.role == 'GESTIONNAIRE'
        ? await client
              .from('depenses')
              .update(changements)
              .eq('id', depenseId)
              .eq('statut_validation', 'EN_ATTENTE_GESTIONNAIRE')
              .select('id')
        : await client
              .from('depenses')
              .update(changements)
              .eq('id', depenseId)
              .select('id');
    if ((result as List).isEmpty) {
      throw StateError('La dépense est déjà traitée ou inaccessible.');
    }
  }

  static Future<void> refuserDepense(String depenseId, String motif) async {
    final employe = await getEmployeConnecte();
    if (employe == null ||
        !{'GESTIONNAIRE', 'PROPRIETAIRE'}.contains(employe.role)) {
      throw StateError('Seul le gestionnaire ou le propriétaire peut refuser.');
    }
    if (motif.trim().isEmpty) {
      throw ArgumentError.value(motif, 'motif', 'Le motif est obligatoire.');
    }

    final maintenant = DateTime.now().toUtc().toIso8601String();
    final changements = <String, dynamic>{
      'statut_validation': 'REFUSEE',
      'refusee_par': employe.id,
      'refusee_le': maintenant,
      'motif_refus': motif.trim(),
    };
    if (employe.role == 'GESTIONNAIRE') {
      changements['validee_par_gestionnaire'] = employe.id;
      changements['validee_le_gestionnaire'] = maintenant;
    }

    final result = employe.role == 'GESTIONNAIRE'
        ? await client
              .from('depenses')
              .update(changements)
              .eq('id', depenseId)
              .eq('statut_validation', 'EN_ATTENTE_GESTIONNAIRE')
              .select('id')
        : await client
              .from('depenses')
              .update(changements)
              .eq('id', depenseId)
              .select('id');
    if ((result as List).isEmpty) {
      throw StateError('La dépense est déjà traitée ou inaccessible.');
    }
  }

  static Future<List<Map<String, dynamic>>> getNotificationsDepenses() async {
    final employe = await getEmployeConnecte();
    if (employe == null) return [];
    final result = await client
        .from('notifications_depenses')
        .select('id, type, message, created_at, notifie_le')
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

  static Future<List<Map<String, dynamic>>>
  getDemandesApprovisionnement() async {
    final result = await client.rpc('get_demandes_approvisionnement');
    return List<Map<String, dynamic>>.from(result as List);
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

  static Future<List<Map<String, dynamic>>> getCommandesFournisseurs() async {
    final res = await client.rpc('get_bons_fournisseurs_devise');
    return List<Map<String, dynamic>>.from(res as List);
  }

  static Future<Map<String, dynamic>> creerCommandeFournisseur({
    required String fournisseurId,
    required DateTime datePrevue,
    required List<Map<String, dynamic>> lignes,
    required String? tauxAttendu,
    String? simulationId,
    DateTime? nouveauDebutSimulation,
  }) async {
    if (nouveauDebutSimulation != null && simulationId == null) {
      throw ArgumentError(
        'Une simulation est nécessaire pour changer sa date.',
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
    String commandeId,
  ) async {
    final result = await client.rpc(
      'get_lignes_bon_fournisseur_devise',
      params: {'p_commande_id': commandeId},
    );
    return List<Map<String, dynamic>>.from(result as List);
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

  static Future<Map<String, dynamic>> receptionnerLigneCommande(
    String commandeId,
    String code,
  ) async {
    final result = await client.rpc(
      'receptionner_ligne_commande',
      params: {'p_commande_id': commandeId, 'p_code': code},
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
    return result.toString();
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
    final result = await client
        .from('commandes_vente')
        .select(
          'id, reference, cree_par, client, client_telephone, adresse_livraison, statut, paiement, total, montant_marchandise, frais_livraison, motif_retour, cree_le, prise_en_charge_le, livree_le, annulee_le, livreur_id',
        )
        .order('cree_le', ascending: false);
    return List<Map<String, dynamic>>.from(result);
  }

  static Future<List<Map<String, dynamic>>> getBrouillonsVente() {
    return _lirePages((debut, fin) async {
      final result = await client
          .from('brouillons_vente')
          .select()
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
          .select()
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
  }) async {
    final result = await client.rpc(
      photos.isEmpty
          ? 'soumettre_brouillon_vente'
          : 'soumettre_brouillon_avec_photos',
      params: {
        'p_id': id,
        'p_version': version,
        if (photos.isNotEmpty) 'p_photos': photos,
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
    final result = await client.rpc('get_suivi_commandes_vente');
    return List<Map<String, dynamic>>.from(result as List);
  }

  static Future<List<Map<String, dynamic>>> getLignesCommandeVente(
    String commandeId, {
    bool inclurePhotosBrouillon = false,
  }) async {
    final colonnes =
        'id, article_id, code, produit, quantite, quantite_confirmee, prix_unitaire, total, image_produit_url, photo_retour_url'
        '${inclurePhotosBrouillon ? ', photo_proposition_url, photo_selection_client_url' : ''}';
    final result = await client
        .from('commandes_vente_lignes')
        .select(colonnes)
        .eq('commande_id', commandeId)
        .order('produit');
    return List<Map<String, dynamic>>.from(result);
  }

  static Future<Map<String, dynamic>> creerCommandeVente({
    required String nomClient,
    required String telephone,
    required String adresse,
    required int fraisLivraison,
    required List<Map<String, dynamic>> lignes,
    required List<String> assignees,
    List<Map<String, String>> photos = const [],
  }) async {
    final result = await client.rpc(
      photos.isEmpty
          ? 'creer_commande_vente'
          : 'creer_commande_vente_avec_photos',
      params: {
        'p_client': nomClient,
        'p_client_telephone': telephone,
        'p_adresse_livraison': adresse,
        'p_frais_livraison': fraisLivraison,
        'p_lignes': lignes,
        'p_assignees': assignees,
        if (photos.isNotEmpty) 'p_photos': photos,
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
      params: {
        'p_commande_id': commandeId,
        'p_motif_rejet': motifRejet,
      },
    );
  }

  static Future<void> modifierLignesCommandeAValider({
    required String commandeId,
    required List<Map<String, dynamic>> lignes,
  }) async {
    await client.rpc(
      'modifier_lignes_commande_a_valider',
      params: {
        'p_commande_id': commandeId,
        'p_lignes': lignes,
      },
    );
  }

  static Future<Map<String, dynamic>> validerCommandeVente({
    required String commandeId,
    required int fraisLivraison,
    required List<Map<String, dynamic>> lignes,
    required List<String> assignees,
  }) async {
    final result = await client.rpc(
      'valider_commande_vente',
      params: {
        'p_commande_id': commandeId,
        'p_frais_livraison': fraisLivraison,
        'p_lignes': lignes,
        'p_assignees': assignees,
      },
    );
    return Map<String, dynamic>.from(result as Map);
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
    String code,
  ) async {
    await client.rpc(
      'scanner_retrait_livraison',
      params: {'p_commande_id': commandeId, 'p_code': code},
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

  static Future<List<Map<String, dynamic>>> getPublicites() async {
    final res = await client
        .from('publicites')
        .select(
          'id, nom, nom_client, created_at, derniere_exportation, cree_par, assigned_to, publicite_articles(article_code, selection_order), employes!cree_par(prenom, nom)',
        )
        .order('created_at', ascending: false);
    
    // Transform response to include nom_createur
    return (res as List)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .map((map) {
          final employe = map['employes'] as Map?;
          if (employe != null) {
            final prenom = employe['prenom']?.toString() ?? '';
            final nom = employe['nom']?.toString() ?? '';
            map['nom_createur'] = '$prenom $nom'.trim();
          }
          return map;
        })
        .toList();
  }

  static Future<String> enregistrerPublicite({
    String? id,
    required String nom,
    required List<String> codes,
    bool exportee = false,
    String? nomClient,
  }) async {
    final res = await client.rpc(
      'enregistrer_publicite',
      params: {
        'p_id': id,
        'p_nom': nom,
        'p_codes': codes,
        'p_exportee': exportee,
        'p_nom_client': nomClient,
      },
    );
    return res.toString();
  }

  static Future<void> marquerPubliciteExportee(String id) async {
    await client.rpc('marquer_publicite_exportee', params: {'p_id': id});
  }

  static Future<void> supprimerPublicite(String id) async {
    await client.from('publicites').delete().eq('id', id);
  }

  static Future<void> assignerPublicite(String publiciteId, String gestionnaireId) async {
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

  static Future<void> annulerCommandeVenteNonLivree(String commandeId) async {
    await client.rpc(
      'annuler_commande_vente_non_livree',
      params: {'p_commande_id': commandeId},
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
    return List<Map<String, dynamic>>.from(result);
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

  static Future<String> enregistrerSimulationObjectif({
    required String? objectifId,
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
      criteres == null
          ? 'enregistrer_simulation_objectif'
          : 'enregistrer_simulation_avec_criteres',
      params: {
        'p_objectif_id': objectifId,
        'p_montant_cible': montant,
        'p_debut': debut.toIso8601String().substring(0, 10),
        'p_fin': fin.toIso8601String().substring(0, 10),
        'p_cout_achat_total': coutAchatTotal,
        'p_revenu_prevu_total': revenuPrevuTotal,
        'p_quantite_totale': quantiteTotale,
        'p_lignes': lignes,
        if (criteres != null) 'p_criteres': criteres,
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
    required String type, // VERSEMENT, RETRAIT, TRANSFERT
    required int montant,
    String? compteSourceType, // ESPECE ou MOMO
    String? compteDestType, // ESPECE ou MOMO
    required String description,
  }) async {
    try {
      final result = await client.rpc(
        'enregistrer_mouvement_tresorerie',
        params: {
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
    int limite = 50,
  }) async {
    try {
      final result = await client.rpc(
        'obtenir_historique_mouvements',
        params: {'p_limite': limite},
      );
      return List<Map<String, dynamic>>.from(result as List);
    } catch (e) {
      rethrow;
    }
  }

  // ===== CONFIGURATION ET COEFFICIENT =====
  static Future<String?> getCoefficientVente() async {
    try {
      final result = await client.rpc('get_coefficient_vente');
      return result?.toString();
    } catch (_) {
      return null;
    }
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
