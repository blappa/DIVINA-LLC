import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'proprietaire.dart';
import 'gestionnaire.dart';
import 'vendeuse.dart';
import 'supabase_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Supabase.initialize(
    url: 'https://lhivrbedpirukmzxyorx.supabase.co',
    anonKey: 'sb_publishable_bMD9_tpExz4PkpxMdIvHDg_rvStSnwF',
  );
  try {
    Donnees.produits = await Supa.getArticles();
    Donnees.ventesJour = await Supa.getVentes();
    Donnees.depenses = await Supa.getDepenses();
    Donnees.approvisionnements = await Supa.getApprovisionnements();
    final employesBDD = await Supa.getEmployes();
    if (employesBDD.isNotEmpty) {
      GestionEmployes.liste = employesBDD;
    }
  } catch (e) {
    print('Hors ligne, données locales : $e');
  }
  runApp(const GraceIndiaApp());
}

const bleuNuit = Color(0xFF0A1F44);
const dore = Color(0xFFC9A227);
const doreClair = Color(0xFFF5EFE6);
const fond = Color(0xFFF6F7FB);
const vertC = Color(0xFF2E7D32);
const rougeC = Color(0xFFC62828);
const bleuC = Color(0xFF1565C0);

class GraceIndiaApp extends StatelessWidget {
  const GraceIndiaApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(fontFamily: 'Roboto', scaffoldBackgroundColor: fond, useMaterial3: true),
      home: const BienvenuePage(),
    );
  }
}

class Produit {
  final String code;
  final String nom;
  int prixVente;
  int stock;
  final String categorie;
  int prixAchat;
  Produit(this.code, this.nom, this.prixVente, this.stock, this.categorie, this.prixAchat);
}

class Employe {
  String prenom, identifiant, code, role, dateEntree;
  bool actif;
  // ICI : code = MOT DE PASSE. Le propriétaire le crée dans NOUVEL EMPLOYÉ
  Employe({required this.prenom, required this.identifiant, required this.code, required this.role, required this.actif, required this.dateEntree});
}

class GestionEmployes {
  static List<Employe> liste = [
    Employe(prenom: 'Grace', identifiant: 'Grace', code: '1234', role: 'PROPRIETAIRE', actif: true, dateEntree: '01/01/2025'),
    Employe(prenom: 'Mbarga', identifiant: 'Mbarga', code: '1567', role: 'GESTIONNAIRE', actif: true, dateEntree: '10/02/2025'),
    Employe(prenom: 'Amina', identifiant: 'Amina', code: '4821', role: 'VENDEUSE', actif: true, dateEntree: '15/03/2025'),
    Employe(prenom: 'Fatou', identifiant: 'Fatou', code: '7390', role: 'VENDEUSE', actif: true, dateEntree: '20/03/2025'),
  ];
}

class Donnees {
  static List<Produit> produits = [
    Produit('001', 'Soutien-gorge Dentelle Noire', 8500, 12, 'LINGERIE', 5000),
    Produit('002', 'Ensemble Rouge Satin', 15000, 5, 'ENSEMBLE', 9000),
    Produit('003', 'Culotte Coton Blanc x3', 6000, 20, 'CULOTTE', 3500),
    Produit('004', 'Body Noir Sexy', 12000, 8, 'BODY', 7000),
    Produit('005', 'Nuisette Rose', 9500, 2, 'NUIT', 5500),
    Produit('006', 'String Dentelle Beige', 4500, 35, 'CULOTTE', 2500),
  ];
  static List<Map<String, dynamic>> ventesJour = [
    {'vendeuse': 'Amina', 'produit': 'Soutien-gorge Dentelle Noire', 'qte': 2, 'total': 17000, 'client': 'Maman Sylvie', 'cout': 10000},
    {'vendeuse': 'Amina', 'produit': 'Ensemble Rouge Satin', 'qte': 1, 'total': 15000, 'client': 'Aicha', 'cout': 9000},
    {'vendeuse': 'Fatou', 'produit': 'Culotte Coton Blanc x3', 'qte': 3, 'total': 18000, 'client': 'Maman Sylvie', 'cout': 10500},
    {'vendeuse': 'Fatou', 'produit': 'Body Noir Sexy', 'qte': 1, 'total': 12000, 'client': 'Nadia', 'cout': 7000},
  ];
  static List<Map<String, dynamic>> depenses = [
    {'libelle': 'Transport marchandise', 'montant': 5000},
    {'libelle': 'Emballages / Sacs', 'montant': 3500},
  ];
  static List<Map<String, dynamic>> caMois = [
    {'mois': 'Juin', 'ca': 420000},
    {'mois': 'Juil', 'ca': 510000},
    {'mois': 'Aout', 'ca': 480000},
    {'mois': 'Sept', 'ca': 620000},
    {'mois': 'Oct', 'ca': 580000},
    {'mois': 'Nov', 'ca': 720000},
  ];
  static List<Map<String, dynamic>> approvisionnements = [];
}

// ===== PAGE BIENVENUE + CONNEXION PAR MOT DE PASSE =====
class BienvenuePage extends StatefulWidget {
  const BienvenuePage({super.key});
  @override
  State<BienvenuePage> createState() => _BienvenuePageState();
}

class _BienvenuePageState extends State<BienvenuePage> {
  void demanderConnexion(String roleAttendu, Widget page, Color couleur) {
    final identifiantCtrl = TextEditingController();
    final mdpCtrl = TextEditingController();
    bool voirMdp = false;
    String erreur = ''; // message affiché juste sous mot de passe

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setStateDialog) {
            return AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
              title: Text('Connexion - $roleAttendu', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 17, color: bleuNuit)),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.lock_rounded, size: 40, color: dore),
                    const SizedBox(height: 10),
                    TextField(
                      controller: identifiantCtrl,
                      decoration: InputDecoration(
                        labelText: 'Identifiant',
                        hintText: 'Ex: Amina',
                        prefixIcon: const Icon(Icons.person_rounded),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      onChanged: (_) => setStateDialog(() => erreur = ''),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: mdpCtrl,
                      obscureText: !voirMdp,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: 'Mot de passe',
                        hintText: 'Code créé par le propriétaire',
                        prefixIcon: const Icon(Icons.lock_outline_rounded),
                        suffixIcon: IconButton(
                          icon: Icon(voirMdp ? Icons.visibility_off : Icons.visibility),
                          onPressed: () => setStateDialog(() => voirMdp = !voirMdp),
                        ),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                        // Bordure rouge si erreur
                        errorBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Colors.red, width: 1.5)),
                      ),
                      onChanged: (_) => setStateDialog(() => erreur = ''),
                    ),
                    // ===== MESSAGE JUSTE EN BAS DU MOT DE PASSE =====
                    if (erreur.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
                        decoration: BoxDecoration(color: Colors.red.shade50, borderRadius: BorderRadius.circular(10)),
                        child: Text(erreur, textAlign: TextAlign.center, style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold, fontSize: 12)),
                      ),
                    ],
                    const SizedBox(height: 8),
                    const Text('Demande ton identifiant et mot de passe au propriétaire.', textAlign: TextAlign.center, style: TextStyle(fontSize: 11, color: Colors.grey)),
                  ],
                ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(context), child: const Text('ANNULER')),
                ElevatedButton(
                  onPressed: () {
                    final id = identifiantCtrl.text.trim();
                    final mdp = mdpCtrl.text.trim();
                    if (id.isEmpty || mdp.isEmpty) {
                      setStateDialog(() => erreur = '❌ Remplis identifiant + mot de passe');
                      return;
                    }
                    Employe? trouve;
                    for (var e in GestionEmployes.liste) {
                      if (e.identifiant.trim().toLowerCase() == id.toLowerCase() && e.code.trim() == mdp && e.role.trim().toUpperCase() == roleAttendu && e.actif) {
                        trouve = e;
                      }
                    }
                    if (trouve == null) {
                      // Plus de SnackBar rouge en bas, message sous mot de passe
                      setStateDialog(() => erreur = '❌ Identifiant ou mot de passe incorrect');
                      return;
                    }
                    Navigator.pop(context);
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Bienvenue ${trouve.prenom} ✅'), backgroundColor: Colors.green));
                    Navigator.push(context, MaterialPageRoute(builder: (context) => page));
                  },
                  style: ElevatedButton.styleFrom(backgroundColor: couleur, foregroundColor: Colors.white),
                  child: const Text('SE CONNECTER'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: fond,
      body: SingleChildScrollView(
        child: Column(
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 20),
              decoration: const BoxDecoration(
                gradient: LinearGradient(colors: [Color(0xFF071632), bleuNuit, Color(0xFF1E4A9A)]),
                borderRadius: BorderRadius.only(bottomLeft: Radius.circular(18), bottomRight: Radius.circular(18)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.all(2),
                    decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: dore, width: 2)),
                    child: Container(
                      width: 46, height: 46, color: doreClair, alignment: Alignment.center,
                      child: const Text('GD', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: Color(0xFF8B6F3A))),
                    ),
                  ),
                  const SizedBox(width: 10),
                  const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('BOUTIQUE', style: TextStyle(color: Colors.white70, fontSize: 10, letterSpacing: 4)),
                      Text('GRACE INDIA', style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w900)),
                      Text('LINGERIE - ELEGANCE - QUALITE', style: TextStyle(color: Color(0xFFFFE9A8), fontSize: 8, fontWeight: FontWeight.bold)),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Column(children: [
                    const Text('Bienvenue', style: TextStyle(fontSize: 23, fontWeight: FontWeight.w900, color: bleuNuit)),
                    const SizedBox(height: 1),
                    const Text('Choisis ton rôle et connecte-toi', style: TextStyle(fontSize: 13, color: Colors.grey)),
                    const SizedBox(height: 10),
                    carte(context, rougeC, const Color(0xFF8E0000), Icons.shield_rounded, 'PROPRIETAIRE', 'Profit - Marge - CA du mois', 'ADMIN', 'PROPRIETAIRE', const ProprietairePage()),
                    const SizedBox(height: 8),
                    carte(context, vertC, const Color(0xFF1B5E20), Icons.store_rounded, 'GESTIONNAIRE', 'Stock - Ventes - Equipe', 'MANAGER', 'GESTIONNAIRE', const GestionnairePage()),
                    const SizedBox(height: 8),
                    carte(context, bleuC, const Color(0xFF0D47A1), Icons.point_of_sale_rounded, 'VENDEUSE', 'Caisse rapide - Scanner', 'VENTE', 'VENDEUSE', const VendeusePage()),
                  ]),
                ),
              ),
            ),
            const SizedBox(height: 10),
          ],
        ),
      ),
    );
  }

  Widget carte(BuildContext context, Color c, Color cf, IconData ic, String t, String s, String b, String role, Widget page) {
    return InkWell(
      onTap: () => demanderConnexion(role, page, c),
      borderRadius: BorderRadius.circular(18),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(gradient: LinearGradient(colors: [c, cf]), borderRadius: BorderRadius.circular(18)),
        child: Row(children: [
          Container(width: 50, height: 50, decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.22), borderRadius: BorderRadius.circular(13)), child: Icon(ic, color: Colors.white, size: 25)),
          const SizedBox(width: 11),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Text(t, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: Colors.white)),
              const SizedBox(width: 8),
              Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20)), child: Text(b, style: TextStyle(color: c, fontSize: 9, fontWeight: FontWeight.w900))),
            ]),
            const SizedBox(height: 2),
            Text(s, style: const TextStyle(color: Colors.white70, fontSize: 12)),
          ])),
          const Icon(Icons.lock_rounded, color: Colors.white, size: 18),
        ]),
      ),
    );
  }
}