import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:divina_shopping/app.dart';

class Supa {
  static final client = Supabase.instance.client;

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
    final res = await client.rpc('get_articles');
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
          ),
        )
        .toList();
  }

  static Future<Produit> creerArticle({
    required String code,
    required String description,
    required int prixAchat,
    required String fournisseur,
  }) async {
    final result = await client.rpc(
      'creer_article',
      params: {
        'p_code': code,
        'p_description': description,
        'p_prix_achat': prixAchat,
        'p_fournisseur': fournisseur,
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

  static Future<int> importerArticles(
    List<Map<String, dynamic>> articles,
  ) async {
    final result = await client.rpc(
      'importer_articles',
      params: {'p_articles': articles},
    );
    if (result is! num) {
      throw StateError('Le nombre d’articles importés est invalide.');
    }
    return result.toInt();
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
    final response = await client.functions.invoke(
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

  static Future<void> modifierEmploye(Employe e, {String? ancienNom}) async {
    await client
        .from('employes')
        .update({
          'prenom': e.prenom,
          'nom': e.nom,
          'role': e.role,
          'actif': e.actif,
          'date_entree': e.dateEntree,
        })
        .eq('nom', ancienNom ?? e.nom);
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
    if (employe == null || employe.role != 'VENDEUR' || !employe.actif) {
      throw StateError('Aucun compte vendeur actif associé à la session.');
    }

    final now = DateTime.now();
    final debut = DateTime(now.year, now.month, now.day);
    final fin = debut.add(const Duration(days: 1));
    final res = await client
        .from('ventes')
        .select('id, vendeuse_id, produit, qte, total, client, created_at')
        .eq('vendeuse_id', employe.id)
        .isFilter('annulee_le', null)
        .gte('created_at', debut.toUtc().toIso8601String())
        .lt('created_at', fin.toUtc().toIso8601String())
        .order('created_at', ascending: false);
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

  static Future<bool> ajouterDepense(String libelle, int montant) async {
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
    };
    if (employe.role == 'PROPRIETAIRE') {
      depense['validee_par_proprietaire'] = employe.id;
      depense['validee_le_proprietaire'] = maintenant;
    }
    await client.from('depenses').insert(depense);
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
        .select('id, nom, contact')
        .eq('actif', true)
        .order('nom');
    return List<Map<String, dynamic>>.from(res);
  }

  static Future<void> ajouterFournisseur({
    required String nom,
    required String contact,
  }) async {
    await client.from('fournisseurs').insert({
      'nom': nom.trim(),
      'contact': contact.trim(),
      'actif': true,
    });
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
    final res = await client.rpc('get_commandes_fournisseurs');
    return List<Map<String, dynamic>>.from(res as List);
  }

  static Future<Map<String, dynamic>> creerCommandeFournisseur({
    required String fournisseurId,
    required DateTime datePrevue,
    required List<Map<String, dynamic>> lignes,
  }) async {
    final result = await client.rpc(
      'creer_commande_fournisseur',
      params: {
        'p_fournisseur_id': fournisseurId,
        'p_date_prevue': datePrevue.toIso8601String().substring(0, 10),
        'p_lignes': lignes,
      },
    );
    return Map<String, dynamic>.from(result as Map);
  }

  static Future<List<Map<String, dynamic>>> getLignesCommandeFournisseur(
    String commandeId,
  ) async {
    final result = await client.rpc(
      'get_lignes_commande_fournisseur',
      params: {'p_commande_id': commandeId},
    );
    return List<Map<String, dynamic>>.from(result as List);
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

  static Future<List<Map<String, dynamic>>> getSuiviCommandesVente() async {
    final result = await client.rpc('get_suivi_commandes_vente');
    return List<Map<String, dynamic>>.from(result as List);
  }

  static Future<List<Map<String, dynamic>>> getLignesCommandeVente(
    String commandeId,
  ) async {
    final result = await client
        .from('commandes_vente_lignes')
        .select(
          'id, article_id, code, produit, quantite, quantite_confirmee, prix_unitaire, total, image_produit_url, photo_retour_url',
        )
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
  }) async {
    final result = await client.rpc(
      'creer_commande_vente',
      params: {
        'p_client': nomClient,
        'p_client_telephone': telephone,
        'p_adresse_livraison': adresse,
        'p_frais_livraison': fraisLivraison,
        'p_lignes': lignes,
        'p_assignees': assignees,
      },
    );
    return Map<String, dynamic>.from(result as Map);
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

  static Future<List<Map<String, dynamic>>> getMesLivraisons() async {
    final result = await client.rpc('get_mes_livraisons');
    return List<Map<String, dynamic>>.from(result as List);
  }

  static Future<List<Map<String, dynamic>>> getHistoriqueLivraisons() async {
    final result = await client.rpc('get_historique_livraisons');
    return List<Map<String, dynamic>>.from(result as List);
  }

  static Future<void> supprimerHistoriqueLivraison(
    String commandeId,
  ) async {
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

  static Future<void> accepterLivraisonCommandeVente(String commandeId) async {
    await client.rpc(
      'accepter_livraison_commande_vente',
      params: {'p_commande_id': commandeId},
    );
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

  static Future<Map<String, dynamic>?> getObjectifActif() async {
    final result = await client
        .from('objectifs_ca')
        .select(
          'id, montant_cible, debut, fin, frequence_notification, suivre, statut',
        )
        .eq('statut', 'ACTIF')
        .order('created_at', ascending: false)
        .limit(1)
        .maybeSingle();
    return result == null ? null : Map<String, dynamic>.from(result);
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
    final result = await client
        .from('simulations_objectif')
        .select(
          'id, objectif_id, montant_cible, debut, fin, cout_achat_total, revenu_prevu_total, quantite_totale, bon_commande_cree, created_at',
        )
        .order('created_at', ascending: false);
    return List<Map<String, dynamic>>.from(result);
  }

  static Future<List<Map<String, dynamic>>> getLignesSimulationObjectif(
    String simulationId,
  ) async {
    final result = await client
        .from('simulations_objectif_lignes')
        .select(
          'article_id, code, produit, image_url, prix_achat, prix_vente, stock, part_cible, quantite, par_semaine, a_commander, cout_total, revenu_prevu',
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
  }) async {
    final result = await client.rpc(
      'enregistrer_simulation_objectif',
      params: {
        'p_objectif_id': objectifId,
        'p_montant_cible': montant,
        'p_debut': debut.toIso8601String().substring(0, 10),
        'p_fin': fin.toIso8601String().substring(0, 10),
        'p_cout_achat_total': coutAchatTotal,
        'p_revenu_prevu_total': revenuPrevuTotal,
        'p_quantite_totale': quantiteTotale,
        'p_lignes': lignes,
      },
    );
    return result.toString();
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

  static Future<void> terminerDemandeReimpression(String id) async {
    await client.rpc(
      'terminer_demande_reimpression',
      params: {'p_demande_id': id},
    );
  }
}
