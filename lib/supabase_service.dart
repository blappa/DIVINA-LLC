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
          ),
        )
        .toList();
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

  // ===== VENTES =====
  static Future<List<Map<String, dynamic>>> getVentes() async {
    final res = await client
        .from('ventes')
        .select()
        .order('created_at', ascending: false);
    return List<Map<String, dynamic>>.from(res);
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
        .gte('created_at', debut.toUtc().toIso8601String())
        .lt('created_at', fin.toUtc().toIso8601String())
        .order('created_at', ascending: false);
    return List<Map<String, dynamic>>.from(res);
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

  static Future<void> ajouterDepense(String libelle, int montant) async {
    await client.from('depenses').insert({
      'libelle': libelle,
      'montant': montant,
    });
  }

  // ===== APPROVISIONNEMENTS =====
  static Future<List<Map<String, dynamic>>> getApprovisionnements() async {
    final res = await client.rpc('get_approvisionnements');
    return List<Map<String, dynamic>>.from(res);
  }

  // ===== FOURNISSEURS =====
  static Future<List<String>> getFournisseurs() async {
    final res = await client.from('fournisseurs').select('nom').order('nom');
    return (res as List).map((e) => e['nom'].toString()).toList();
  }
}
