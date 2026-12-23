import 'package:supabase_flutter/supabase_flutter.dart';
import 'main.dart';

class Supa {
  static final client = Supabase.instance.client;

  // ===== ARTICLES = PRODUITS =====
  static Future<List<Produit>> getArticles() async {
    final res = await client.from('articles').select().order('code');
    return (res as List).map((e) => Produit(
      e['code'].toString(),
      e['nom'].toString(),
      (e['prix_vente'] as num).toInt(),
      (e['quantite'] as num).toInt(),
      (e['categorie'] ?? '').toString(),
      (e['prix_achat'] as num).toInt(),
    )).toList();
  }

  static Future<void> updateStock(String code, int nouveauStock) async {
    await client.from('articles').update({'quantite': nouveauStock}).eq('code', code);
  }

  static Future<void> updateArticleApresAppro(String code, int stock, int prixAchat, int prixVente) async {
    await client.from('articles').update({
      'quantite': stock,
      'prix_achat': prixAchat,
      'prix_vente': prixVente,
    }).eq('code', code);
  }

  static Future<void> ajouterArticle(Produit p) async {
    await client.from('articles').insert({
      'code': p.code, 'nom': p.nom, 'categorie': p.categorie,
      'prix_achat': p.prixAchat, 'prix_vente': p.prixVente, 'quantite': p.stock,
    });
  }

  // ===== EMPLOYES =====
  static Future<List<Employe>> getEmployes() async {
    final res = await client.from('employes').select().order('prenom');
    return (res as List).map((e) => Employe(
      id: e['id'].toString(),
      prenom: e['prenom'],
      nom: e['nom'] ?? '',
      email: e['email'] ?? '',
      role: e['role'],
      actif: e['actif'] ?? true,
      dateEntree: e['date_entree'] ?? '',
    )).toList();
  }

  static Future<void> ajouterEmploye(Employe e) async {
    await client.from('employes').insert({
      'id': e.id, 'prenom': e.prenom, 'nom': e.nom, 'email': e.email,
      'role': e.role, 'actif': e.actif, 'date_entree': e.dateEntree,
    });
  }

  // ===== VENTES =====
  static Future<List<Map<String, dynamic>>> getVentes() async {
    final res = await client.from('ventes').select().order('created_at', ascending: false);
    return List<Map<String, dynamic>>.from(res);
  }

  static Future<void> ajouterVente(Map<String, dynamic> v) async {
    await client.from('ventes').insert({
      'vendeuse': v['vendeuse'], 'produit': v['produit'], 'qte': v['qte'],
      'total': v['total'], 'client': v['client'], 'cout': v['cout'],
    });
  }

  // ===== DEPENSES =====
  static Future<List<Map<String, dynamic>>> getDepenses() async {
    final res = await client.from('depenses').select().order('created_at', ascending: false);
    return List<Map<String, dynamic>>.from(res);
  }

  static Future<void> ajouterDepense(String libelle, int montant) async {
    await client.from('depenses').insert({'libelle': libelle, 'montant': montant});
  }

  // ===== APPROVISIONNEMENTS =====
  static Future<List<Map<String, dynamic>>> getApprovisionnements() async {
    final res = await client.from('approvisionnements').select().order('created_at', ascending: false);
    return List<Map<String, dynamic>>.from(res);
  }

  static Future<void> ajouterAppro(Map<String, dynamic> a) async {
    await client.from('approvisionnements').insert({
      'produit': a['produit'], 'code': a['code'], 'qte': a['qte'],
      'prix_achat': a['prixAchat'], 'prix_vente': a['prixVente'],
      'fournisseur': a['fournisseur'], 'date': a['date'], 'par': a['par'], 'synced': true,
    });
  }

  // ===== FOURNISSEURS =====
  static Future<List<String>> getFournisseurs() async {
    final res = await client.from('fournisseurs').select('nom').order('nom');
    return (res as List).map((e) => e['nom'].toString()).toList();
  }
}
