import 'package:flutter/material.dart';
import 'login.dart';

void main() {
  runApp(const MyApp());
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  String? roleConnecte;
  String? nomConnecte;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'DIVINA LLC',
      // Si personne n'est connecté -> on montre Login
      // Sinon -> on montre l'Accueil
      home: roleConnecte == null
          ? LoginPage(
              onLogin: (role, nom) {
                setState(() {
                  roleConnecte = role;
                  nomConnecte = nom;
                });
              },
            )
          : HomePage(
              role: roleConnecte!,
              nom: nomConnecte!,
              onLogout: () {
                setState(() {
                  roleConnecte = null;
                  nomConnecte = null;
                });
              },
            ),
    );
  }
}

class HomePage extends StatelessWidget {
  final String role;
  final String nom;
  final VoidCallback onLogout;

  const HomePage(
      {super.key,
      required this.role,
      required this.nom,
      required this.onLogout});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('DIVINA LLC'),
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        actions: [
          IconButton(onPressed: onLogout, icon: const Icon(Icons.logout))
        ],
      ),
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text('Bienvenue $nom',
                style:
                    const TextStyle(fontSize: 28, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Text('Rôle : $role', style: const TextStyle(fontSize: 18)),
            const SizedBox(height: 30),
            const Text('Accueil DIVINA LLC - On continue ici après'),
          ],
        ),
      ),
    );
  }
}