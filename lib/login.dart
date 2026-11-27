import 'package:flutter/material.dart';

class LoginPage extends StatefulWidget {
  final Function(String role, String nom) onLogin;
  const LoginPage({super.key, required this.onLogin});
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  String? role;
  final identifiantController = TextEditingController();
  final mdpController = TextEditingController();
  bool voirMdp = false;

  Color get couleurRole {
    if (role == 'proprietaire') return const Color(0xFFC62828);
    if (role == 'gestionnaire') return const Color(0xFF2E7D32);
    return const Color(0xFF1565C0);
  }

  String get titreRole {
    if (role == 'proprietaire') return 'PROPRIETAIRE';
    if (role == 'gestionnaire') return 'GESTIONNAIRE';
    return 'VENDEUSE';
  }

  void _choisirRole(String r) {
    setState(() {
      role = r;
      if (r == 'proprietaire') identifiantController.text = 'divina';
      if (r == 'gestionnaire') identifiantController.text = 'ngo';
      if (r == 'vendeuse') identifiantController.text = 'nkomo';
      mdpController.clear();
    });
  }

  void _seConnecter() {
    bool ok = false;
    if (role == 'proprietaire' && identifiantController.text == 'divina' && mdpController.text == '9999') ok = true;
    if (role == 'gestionnaire' && identifiantController.text == 'ngo' && mdpController.text == '7890') ok = true;
    if (role == 'vendeuse' && identifiantController.text == 'nkomo' && mdpController.text == '4321') ok = true;
    if (ok) {
      widget.onLogin(role!, identifiantController.text);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Identifiant ou mot de passe incorrect')));
    }
  }

  void _bientot() {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Bientôt disponible')));
  }

  @override
  Widget build(BuildContext context) {
    // ECRAN 1 : CHOIX DU ROLE - CENTRE
    if (role == null) {
      return Scaffold(
        backgroundColor: const Color(0xFFE8E8E8),
        body: Center(
          child: Container(
            width: 420,
            height: 850,
            decoration: BoxDecoration(color: const Color(0xFFFFF8E7), borderRadius: BorderRadius.circular(30), boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.2), blurRadius: 20)]),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(30),
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    const Text('DIVINA LLC', textAlign: TextAlign.center, style: TextStyle(fontSize: 36, fontWeight: FontWeight.w900)),
                    const Text('Qui êtes-vous ?', textAlign: TextAlign.center, style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 20),
                    _buildRoleButton('PROPRIETAIRE', '', _iconProprietaire(), Colors.red, 'proprietaire'),
                    const SizedBox(height: 16),
                    _buildRoleButton('GESTIONNAIRE', '', _iconGestionnaire(), Colors.green, 'gestionnaire'),
                    const SizedBox(height: 16),
                    _buildRoleButton('VENDEUSE', 'Vente seulement', _iconVendeuse(), Colors.blue, 'vendeuse'),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    // ECRAN 2 : CONNEXION PAR ROLE - CENTRE COMME MAQUETTE
    return Scaffold(
      backgroundColor: const Color(0xFFE8E8E8),
      body: Center(
        child: Container(
          width: 420,
          height: 850,
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(30), boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.2), blurRadius: 20)]),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(30),
            child: Column(
              children: [
                // HAUT BLEU NUIT - CENTRE
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.fromLTRB(20, 30, 20, 20),
                  color: const Color(0xFF0A1A4A),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Align(alignment: Alignment.centerLeft, child: IconButton(onPressed: () => setState(() => role = null), icon: const Icon(Icons.arrow_back, color: Colors.white))),
                      // LOGO ROND
                      Container(
                        width: 80, height: 80,
                        decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                        child: const Center(child: Text('DIVINA', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11))),
                      ),
                      const SizedBox(height: 12),
                      const Text('DIVINA', textAlign: TextAlign.center, style: TextStyle(color: Colors.white, fontSize: 32, fontWeight: FontWeight.w900, letterSpacing: 2)),
                      const Text('LLC', textAlign: TextAlign.center, style: TextStyle(color: Colors.white, fontSize: 16, letterSpacing: 8)),
                      const SizedBox(height: 12),
                      Text('CONNEXION - $titreRole', textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w900)),
                    ],
                  ),
                ),
                // BAS - CENTRE
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        const SizedBox(height: 10),
                        const Align(alignment: Alignment.centerLeft, child: Text('Identifiant', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16))),
                        const SizedBox(height: 8),
                        TextField(controller: identifiantController, textAlign: TextAlign.left, decoration: InputDecoration(prefixIcon: const Icon(Icons.person), border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)), filled: true, fillColor: Colors.grey.shade50)),
                        const SizedBox(height: 20),
                        const Align(alignment: Alignment.centerLeft, child: Text('Mot de passe', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16))),
                        const SizedBox(height: 8),
                        TextField(controller: mdpController, obscureText: !voirMdp, decoration: InputDecoration(prefixIcon: const Icon(Icons.lock), suffixIcon: IconButton(onPressed: () => setState(() => voirMdp = !voirMdp), icon: Icon(voirMdp ? Icons.visibility_off : Icons.visibility)), border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)), filled: true, fillColor: Colors.grey.shade50)),
                        const SizedBox(height: 24),
                        SizedBox(
                          width: double.infinity, height: 55,
                          child: ElevatedButton.icon(onPressed: _seConnecter, icon: const Icon(Icons.verified_user, color: Colors.white), label: Text('SE CONNECTER - $titreRole', textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14)), style: ElevatedButton.styleFrom(backgroundColor: couleurRole, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)))),
                        ),
                        const SizedBox(height: 24),
                        Row(children: const [Expanded(child: Divider()), Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Text('ou se connecter avec')), Expanded(child: Divider())]),
                        const SizedBox(height: 16),
                        Row(children: [
                          Expanded(child: OutlinedButton(onPressed: _bientot, style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14), side: BorderSide(color: couleurRole)), child: Column(children: [Icon(Icons.fingerprint, size: 32, color: couleurRole), const SizedBox(height: 4), Text('EMPREINTE', style: TextStyle(color: couleurRole, fontWeight: FontWeight.bold)), const Text('digitale', style: TextStyle(fontSize: 11))]))),
                          const SizedBox(width: 12),
                          Expanded(child: OutlinedButton(onPressed: _bientot, style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14), side: BorderSide(color: couleurRole)), child: Column(children: [Icon(Icons.face, size: 32, color: couleurRole), const SizedBox(height: 4), Text('VISAGE', style: TextStyle(color: couleurRole, fontWeight: FontWeight.bold)), const Text('reconnaissance faciale', style: TextStyle(fontSize: 11))]))),
                        ]),
                      ],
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

  Widget _buildRoleButton(String title, String subtitle, Widget iconWidget, Color color, String r) {
    return InkWell(
      onTap: () => _choisirRole(r),
      child: Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: Colors.white, border: Border.all(color: color, width: 1.2), borderRadius: BorderRadius.circular(12)), child: Row(children: [Container(width: 62, height: 62, decoration: BoxDecoration(color: color, shape: BoxShape.circle), child: Center(child: iconWidget)), const SizedBox(width: 12), Container(width: 1, height: 52, color: color), const SizedBox(width: 12), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(title, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: color)), if (subtitle.isNotEmpty) Text(subtitle, style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: color))]))])),
    );
  }

  Widget _iconProprietaire() => const Stack(clipBehavior: Clip.none, children: [Icon(Icons.person, color: Colors.white, size: 34), Positioned(top: -10, left: 6, child: Text('👑', style: TextStyle(fontSize: 18)))]);
  Widget _iconGestionnaire() => const Stack(clipBehavior: Clip.none, children: [Icon(Icons.assignment, color: Colors.white, size: 34), Positioned(bottom: -2, right: -6, child: CircleAvatar(radius: 10, backgroundColor: Colors.white, child: Icon(Icons.settings, color: Colors.green, size: 14)))]);
  Widget _iconVendeuse() => const Stack(clipBehavior: Clip.none, children: [Icon(Icons.store, color: Colors.white, size: 34), Positioned(bottom: -2, right: -2, child: Text('🛍️', style: TextStyle(fontSize: 16)))]);
}