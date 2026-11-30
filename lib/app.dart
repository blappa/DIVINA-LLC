import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:local_auth/local_auth.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'biometric_service.dart';
import 'proprietaire.dart';
import 'gestionnaire.dart';
import 'vendeuse.dart';
import 'supabase_service.dart';

const _supabaseUrl = 'https://ufamochcgwxqwhbzetnz.supabase.co';
const _supabasePublishableKey =
    'sb_publishable_SWmMAtA3YcZ707QTQJK4ww_xtqdCAuZ';

Future<void> initializeDivina() async {
  await Supabase.initialize(
    url: _supabaseUrl,
    publishableKey: _supabasePublishableKey,
    authOptions: FlutterAuthClientOptions(
      // Recovery links may be opened in a different browser from the one
      // that requested them, so web must not depend on a local PKCE verifier.
      authFlowType: kIsWeb ? AuthFlowType.implicit : AuthFlowType.pkce,
    ),
  );
}

String? _messageErreurLienReinitialisation() {
  if (Uri.base.queryParameters['error_code'] != 'otp_expired') return null;
  return 'Ce lien de réinitialisation a expiré ou a déjà été utilisé.';
}

String _messageErreurMiseAJourMotDePasse(
  Object error, {
  required String messageSessionAbsente,
}) {
  if (error is AuthWeakPasswordException) {
    return 'Le mot de passe ne respecte pas les règles de sécurité. '
        'Essaie un mot de passe plus long et plus complexe.';
  }
  if (error is AuthException) {
    if (error.code == 'same_password') {
      return 'Le nouveau mot de passe doit être différent de l’actuel. '
          'Choisis-en un autre.';
    }
    if (error.statusCode == '401' ||
        error.code == 'session_not_found' ||
        error.code == 'invalid_token' ||
        error.code == 'otp_expired') {
      return 'La session a expiré. Reconnecte-toi puis réessaie.';
    }
    return 'Erreur Supabase (${error.code ?? error.statusCode ?? 'auth'}): '
        '${error.message}';
  }
  if (error is StateError) return messageSessionAbsente;
  return 'Erreur inattendue : $error';
}

Future<void> chargerDonneesDivina(String role) async {
  Donnees.produits = await Supa.getArticles();
  Donnees.ventesJour = await Supa.getVentes();
  if (role != 'VENDEUR') {
    Donnees.depenses = await Supa.getDepenses();
    Donnees.approvisionnements = await Supa.getApprovisionnements();
    GestionEmployes.liste = await Supa.getEmployes();
  }
  final Map<String, int> caParMois = {};
  for (final vente in Donnees.ventesJour) {
    final createdAt = DateTime.tryParse(vente['created_at']?.toString() ?? '');
    if (createdAt == null) continue;
    final mois =
        '${createdAt.year}-${createdAt.month.toString().padLeft(2, '0')}';
    caParMois[mois] =
        (caParMois[mois] ?? 0) + ((vente['total'] as num).toInt());
  }
  Donnees.caMois =
      caParMois.entries.map((e) => {'mois': e.key, 'ca': e.value}).toList()
        ..sort((a, b) => (a['mois'] as String).compareTo(b['mois'] as String));
}

Widget pagePourRole(String role) => switch (role) {
  'PROPRIETAIRE' => const ProprietairePage(),
  'GESTIONNAIRE' => const GestionnairePage(),
  _ => const VendeusePage(),
};

Future<void> fermerSession(BuildContext context) async {
  await Supa.deconnecter();
  Donnees.produits = [];
  Donnees.ventesJour = [];
  Donnees.depenses = [];
  Donnees.approvisionnements = [];
  Donnees.caMois = [];
  GestionEmployes.liste = [];
  Donnees.vendeuseActive = '';
  if (!context.mounted) return;
  Navigator.of(context).pushAndRemoveUntil(
    MaterialPageRoute(builder: (_) => const MobileStyleWelcomePage()),
    (_) => false,
  );
}

const bleuNuit = Color(0xFF0A1F44);
const dore = Color(0xFFC9A227);
const doreClair = Color(0xFFF5EFE6);
const fond = Color(0xFFF6F7FB);
const vertC = Color(0xFF2E7D32);
const rougeC = Color(0xFFC62828);
const bleuC = Color(0xFF1565C0);

class DivinaApp extends StatelessWidget {
  const DivinaApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'DIVINA LLC',
      theme: ThemeData(
        fontFamily: 'Roboto',
        scaffoldBackgroundColor: fond,
        useMaterial3: true,
      ),
      home: const DivinaEntryPage(),
    );
  }
}

class DivinaEntryPage extends StatefulWidget {
  const DivinaEntryPage({super.key});

  @override
  State<DivinaEntryPage> createState() => _DivinaEntryPageState();
}

class _DivinaEntryPageState extends State<DivinaEntryPage> {
  Widget? page;
  StreamSubscription<AuthState>? authSubscription;
  bool recuperationEnCours = false;

  @override
  void initState() {
    super.initState();
    authSubscription = Supa.client.auth.onAuthStateChange.listen(
      (state) {
        if (state.event != AuthChangeEvent.passwordRecovery ||
            recuperationEnCours) {
          return;
        }
        recuperationEnCours = true;
        unawaited(_ouvrirReinitialisation());
      },
      onError: (Object error, StackTrace stackTrace) {
        debugPrint('Erreur du flux d’authentification Supabase : $error');
      },
    );
    _restaurerSession();
  }

  @override
  void dispose() {
    authSubscription?.cancel();
    super.dispose();
  }

  Future<void> _restaurerSession() async {
    if (recuperationEnCours) return;
    final messageLienExpire = _messageErreurLienReinitialisation();
    if (messageLienExpire != null) {
      if (mounted) {
        setState(
          () => page = PasswordResetRequestPage(
            messageInitial: messageLienExpire,
          ),
        );
      }
      return;
    }
    final user = Supa.client.auth.currentUser;
    if (user == null) {
      if (mounted) setState(() => page = const MobileStyleWelcomePage());
      return;
    }

    try {
      final employe = await Supa.getEmployeConnecte();
      if (recuperationEnCours) return;
      if (employe == null || !employe.actif) {
        throw StateError('Session sans employé actif associé.');
      }
      if (Supa.motDePasseInitialAConfigurer) {
        if (mounted) {
          setState(() => page = PasswordSetupPage(employe: employe));
        }
        return;
      }
      await chargerDonneesDivina(employe.role);
      if (recuperationEnCours) return;
      if (employe.role == 'VENDEUR') {
        Donnees.vendeuseActive = employe.prenom;
      }
      if (mounted) setState(() => page = pagePourRole(employe.role));
    } catch (error) {
      if (recuperationEnCours) return;
      debugPrint('Échec de restauration de la session Divina : $error');
      try {
        await Supa.deconnecter();
      } catch (signOutError) {
        debugPrint('Échec de fermeture de la session : $signOutError');
      }
      if (mounted) setState(() => page = const MobileStyleWelcomePage());
    }
  }

  Future<void> _ouvrirReinitialisation() async {
    if (!mounted) return;
    setState(
      () => page = const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      ),
    );
    try {
      if (!mounted) return;
      if (Supa.client.auth.currentSession == null) {
        await _refuserLienReinitialisation();
        return;
      }
      setState(() => page = const PasswordRecoveryPage());
    } catch (error) {
      debugPrint('Échec de validation du lien de réinitialisation : $error');
      await _refuserLienReinitialisation();
    }
  }

  Future<void> _refuserLienReinitialisation() async {
    try {
      await Supa.deconnecter();
    } catch (error) {
      debugPrint('Échec de fermeture de la session de récupération : $error');
    }
    if (mounted) {
      setState(
        () => page = const MobileStyleWelcomePage(
          messageInitial: 'Ce lien de réinitialisation est invalide ou expiré.',
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return page ??
        const Scaffold(body: Center(child: CircularProgressIndicator()));
  }
}

class PasswordSetupPage extends StatefulWidget {
  const PasswordSetupPage({required this.employe, super.key});

  final Employe employe;

  @override
  State<PasswordSetupPage> createState() => _PasswordSetupPageState();
}

class PasswordResetRequestPage extends StatefulWidget {
  const PasswordResetRequestPage({required this.messageInitial, super.key});

  final String messageInitial;

  @override
  State<PasswordResetRequestPage> createState() =>
      _PasswordResetRequestPageState();
}

class _PasswordResetRequestPageState extends State<PasswordResetRequestPage> {
  final emailController = TextEditingController();
  String erreur = '';
  String confirmation = '';
  bool enCours = false;

  @override
  void dispose() {
    emailController.dispose();
    super.dispose();
  }

  Future<void> _demanderNouveauLien() async {
    final email = emailController.text.trim().toLowerCase();
    if (email.isEmpty) {
      setState(
        () => erreur = 'Saisis l’adresse e-mail du compte propriétaire.',
      );
      return;
    }

    setState(() {
      enCours = true;
      erreur = '';
      confirmation = '';
    });
    try {
      await Supa.demanderLienReinitialisation(email);
      if (mounted) {
        setState(
          () => confirmation =
              'Si cette adresse correspond au compte propriétaire, un nouveau lien a été envoyé. Ouvre le dernier courriel pour choisir ton nouveau mot de passe.',
        );
      }
    } catch (error) {
      debugPrint('Échec de demande de nouveau lien : $error');
      if (mounted) {
        setState(
          () => erreur =
              'Impossible d’envoyer le lien. Réessaie plus tard ou contacte le support.',
        );
      }
    } finally {
      if (mounted) setState(() => enCours = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: fond,
      appBar: AppBar(
        title: const Text('Lien expiré'),
        backgroundColor: bleuNuit,
        foregroundColor: Colors.white,
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  widget.messageInitial,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: rougeC,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 12),
                const Text(
                  'Pour protéger ton compte, demande un nouveau lien. '
                  'Après l’avoir ouvert, tu pourras choisir un nouveau mot de passe.',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 20),
                TextField(
                  controller: emailController,
                  keyboardType: TextInputType.emailAddress,
                  autocorrect: false,
                  decoration: const InputDecoration(
                    labelText: 'Adresse e-mail du compte propriétaire',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.email),
                  ),
                  onChanged: (_) => setState(() {
                    erreur = '';
                    confirmation = '';
                  }),
                  onSubmitted: (_) => _demanderNouveauLien(),
                ),
                if (erreur.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(
                    erreur,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.red),
                  ),
                ],
                if (confirmation.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(
                    confirmation,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: vertC),
                  ),
                ],
                const SizedBox(height: 18),
                SizedBox(
                  height: 52,
                  child: ElevatedButton(
                    onPressed: enCours ? null : _demanderNouveauLien,
                    child: enCours
                        ? const CircularProgressIndicator()
                        : const Text('RECEVOIR UN NOUVEAU LIEN'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class PasswordRecoveryPage extends StatefulWidget {
  const PasswordRecoveryPage({super.key});

  @override
  State<PasswordRecoveryPage> createState() => _PasswordRecoveryPageState();
}

class _PasswordRecoveryPageState extends State<PasswordRecoveryPage> {
  final motDePasseController = TextEditingController();
  final confirmationController = TextEditingController();
  String erreur = '';
  bool enCours = false;

  @override
  void dispose() {
    motDePasseController.dispose();
    confirmationController.dispose();
    super.dispose();
  }

  Future<void> _enregistrer() async {
    final motDePasse = motDePasseController.text;
    if (motDePasse.length < 8) {
      setState(
        () => erreur = 'Choisis un mot de passe d’au moins 8 caractères.',
      );
      return;
    }
    if (motDePasse != confirmationController.text) {
      setState(() => erreur = 'Les deux mots de passe ne correspondent pas.');
      return;
    }

    setState(() {
      enCours = true;
      erreur = '';
    });
    try {
      await Supa.configurerMotDePasse(motDePasse);
      try {
        await Supa.deconnecter();
      } catch (error) {
        debugPrint('Échec de fermeture après réinitialisation : $error');
      }
      if (mounted) {
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(
            builder: (_) => const MobileStyleWelcomePage(
              messageInitial: 'Mot de passe modifié. Tu peux te connecter.',
            ),
          ),
          (_) => false,
        );
      }
    } catch (error) {
      debugPrint('Échec de réinitialisation du mot de passe : $error');
      if (mounted) {
        setState(
          () => erreur = _messageErreurMiseAJourMotDePasse(
            error,
            messageSessionAbsente:
                'La session de réinitialisation est introuvable. '
                'Demande un nouveau lien.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => enCours = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: fond,
      appBar: AppBar(
        title: const Text('Réinitialiser le mot de passe'),
        backgroundColor: bleuNuit,
        foregroundColor: Colors.white,
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Choisis le nouveau mot de passe de ton compte.'),
                const SizedBox(height: 16),
                TextField(
                  controller: motDePasseController,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Nouveau mot de passe',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: confirmationController,
                  obscureText: true,
                  onSubmitted: (_) => _enregistrer(),
                  decoration: const InputDecoration(
                    labelText: 'Confirmer le mot de passe',
                  ),
                ),
                if (erreur.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(
                    erreur,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.red),
                  ),
                ],
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: enCours ? null : _enregistrer,
                    child: enCours
                        ? const CircularProgressIndicator()
                        : const Text('ENREGISTRER LE NOUVEAU MOT DE PASSE'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PasswordSetupPageState extends State<PasswordSetupPage> {
  final motDePasseController = TextEditingController();
  final confirmationController = TextEditingController();
  String erreur = '';
  bool enCours = false;

  @override
  void dispose() {
    motDePasseController.dispose();
    confirmationController.dispose();
    super.dispose();
  }

  Future<void> _enregistrer() async {
    final motDePasse = motDePasseController.text;
    if (motDePasse.length < 8) {
      setState(
        () => erreur = 'Choisis un mot de passe d’au moins 8 caractères.',
      );
      return;
    }
    if (motDePasse != confirmationController.text) {
      setState(() => erreur = 'Les deux mots de passe ne correspondent pas.');
      return;
    }

    setState(() {
      enCours = true;
      erreur = '';
    });
    try {
      await Supa.configurerMotDePasse(motDePasse);
    } catch (error) {
      debugPrint('Échec de configuration du mot de passe : $error');
      if (mounted) {
        setState(
          () => erreur = _messageErreurMiseAJourMotDePasse(
            error,
            messageSessionAbsente:
                'Aucune session Supabase active. Reconnecte-toi, puis réessaie.',
          ),
        );
      }
      return;
    }
    if (!mounted) return;

    try {
      await _proposerBiometrie(
        context,
        email: widget.employe.email,
        motDePasse: motDePasse,
        role: widget.employe.role,
        service: BiometricLoginService(),
      );
      await chargerDonneesDivina(widget.employe.role);
      if (widget.employe.role == 'VENDEUR') {
        Donnees.vendeuseActive = widget.employe.prenom;
      }
      if (mounted) {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => pagePourRole(widget.employe.role)),
        );
      }
    } catch (error) {
      debugPrint(
        'Mot de passe enregistré, mais échec du chargement du compte : $error',
      );
      if (mounted) {
        setState(
          () => erreur =
              'Le mot de passe a été enregistré, mais le chargement du compte '
              'a échoué. Recharge la page ou reconnecte-toi. Détail : $error',
        );
      }
    } finally {
      if (mounted) setState(() => enCours = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: fond,
      appBar: AppBar(
        title: const Text('Activer le compte'),
        backgroundColor: bleuNuit,
        foregroundColor: Colors.white,
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Bienvenue ${widget.employe.prenom}'),
                const SizedBox(height: 16),
                TextField(
                  controller: motDePasseController,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Nouveau mot de passe',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: confirmationController,
                  obscureText: true,
                  onSubmitted: (_) => _enregistrer(),
                  decoration: const InputDecoration(
                    labelText: 'Confirmer le mot de passe',
                  ),
                ),
                if (erreur.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(
                    erreur,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.red),
                  ),
                ],
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: enCours ? null : _enregistrer,
                    child: enCours
                        ? const CircularProgressIndicator()
                        : const Text('ENREGISTRER LE MOT DE PASSE'),
                  ),
                ),
                TextButton(
                  onPressed: enCours ? null : () => fermerSession(context),
                  child: const Text('Déconnexion'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class MobileStyleWelcomePage extends StatefulWidget {
  const MobileStyleWelcomePage({this.messageInitial, super.key});

  final String? messageInitial;

  @override
  State<MobileStyleWelcomePage> createState() => _MobileStyleWelcomePageState();
}

class _MobileStyleWelcomePageState extends State<MobileStyleWelcomePage> {
  final emailController = TextEditingController();
  final motDePasseController = TextEditingController();
  String? role;
  String erreur = '';
  bool voirMotDePasse = false;
  bool connexionEnCours = false;
  String message = '';
  final biometrie = BiometricLoginService();
  List<BiometricType> typesBiometriques = [];
  BiometricCredentials? identifiantsBiometriques;
  String? erreurBiometrique;

  Color get couleurRole => switch (role) {
    'PROPRIETAIRE' => rougeC,
    'GESTIONNAIRE' => vertC,
    _ => bleuC,
  };

  @override
  void initState() {
    super.initState();
    final messageLienExpire = _messageErreurLienReinitialisation();
    if (messageLienExpire != null) role = 'PROPRIETAIRE';
    message = widget.messageInitial ?? messageLienExpire ?? '';
    _chargerBiometrie();
  }

  Future<void> _chargerBiometrie() async {
    if (!biometrie.isSupportedPlatform) return;
    try {
      final types = await biometrie.availableBiometrics();
      final identifiants = await biometrie.readCredentials();
      if (!mounted) return;
      setState(() {
        typesBiometriques = types;
        identifiantsBiometriques = identifiants;
      });
    } catch (error) {
      debugPrint('Échec de lecture des options biométriques : $error');
      if (mounted) {
        setState(
          () => erreurBiometrique =
              'La connexion biométrique est indisponible sur cet appareil.',
        );
      }
    }
  }

  Future<void> desactiverBiometrie() async {
    final confirmer = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Désactiver la biométrie'),
        content: const Text(
          'Les identifiants enregistrés sur cet appareil seront supprimés.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('ANNULER'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('SUPPRIMER'),
          ),
        ],
      ),
    );
    if (confirmer != true) return;
    try {
      await biometrie.clearCredentials();
      if (mounted) {
        setState(() => identifiantsBiometriques = null);
      }
    } catch (error) {
      debugPrint('Échec de suppression des identifiants biométriques : $error');
      if (mounted) {
        setState(
          () => erreurBiometrique =
              'Impossible de supprimer les identifiants biométriques.',
        );
      }
    }
  }

  @override
  void dispose() {
    emailController.dispose();
    motDePasseController.dispose();
    super.dispose();
  }

  void choisirRole(String valeur) {
    setState(() {
      role = valeur;
      emailController.clear();
      motDePasseController.clear();
      erreur = '';
      message = '';
    });
  }

  Future<void> demanderReinitialisation() async {
    final email = emailController.text.trim().toLowerCase();
    if (email.isEmpty) {
      setState(() => erreur = 'Saisis l’e-mail du compte propriétaire.');
      return;
    }
    setState(() {
      connexionEnCours = true;
      erreur = '';
      message = '';
    });
    try {
      await Supa.demanderLienReinitialisation(email);
      if (mounted) {
        setState(
          () => message =
              'Si cette adresse correspond au compte propriétaire, un lien de réinitialisation sera envoyé.',
        );
      }
    } catch (error) {
      debugPrint('Échec de demande de réinitialisation : $error');
      if (mounted) {
        setState(
          () => erreur =
              'Impossible d’envoyer le lien. Réessaie plus tard ou contacte le support.',
        );
      }
    } finally {
      if (mounted) setState(() => connexionEnCours = false);
    }
  }

  Future<void> seConnecter() async {
    final email = emailController.text.trim().toLowerCase();
    final motDePasse = motDePasseController.text;
    if (email.isEmpty || motDePasse.trim().isEmpty) {
      setState(() => erreur = 'Saisis ton e-mail et ton mot de passe.');
      return;
    }

    setState(() {
      connexionEnCours = true;
      erreur = '';
      message = '';
    });
    try {
      await _validerConnexion(email, motDePasse);
    } finally {
      if (mounted) setState(() => connexionEnCours = false);
    }
  }

  Future<void> seConnecterAvecBiometrie() async {
    if (connexionEnCours || role == null) return;
    setState(() {
      connexionEnCours = true;
      erreur = '';
    });
    try {
      final authentifie = await biometrie.authenticate(
        'Confirme ton identité pour te connecter à DIVINA LLC',
      );
      if (!authentifie) return;
      final identifiants = await biometrie.readCredentials();
      if (identifiants == null) {
        if (mounted) {
          setState(
            () => erreur =
                'Connecte-toi avec ton mot de passe pour activer cette option.',
          );
        }
        return;
      }
      if (identifiants.role != role) {
        if (mounted) {
          setState(
            () => erreur =
                'La biométrie enregistrée ne correspond pas au rôle sélectionné.',
          );
        }
        return;
      }
      await _validerConnexion(identifiants.email, identifiants.password);
    } catch (error) {
      debugPrint('Échec de connexion biométrique Divina : $error');
      if (mounted) {
        setState(
          () => erreur =
              'Connexion biométrique impossible. Utilise ton mot de passe.',
        );
      }
    } finally {
      if (mounted) setState(() => connexionEnCours = false);
    }
  }

  Future<void> _validerConnexion(String email, String motDePasse) async {
    try {
      await Supa.connecter(email, motDePasse);
      final employe = await Supa.getEmployeConnecte();
      if (employe == null || !employe.actif) {
        await Supa.deconnecter();
        if (mounted) {
          setState(
            () => erreur = 'Ce compte n’est pas associé à un employé actif.',
          );
        }
        return;
      }
      if (employe.role.trim().toUpperCase() != role) {
        await Supa.deconnecter();
        if (mounted) {
          setState(
            () => erreur = 'Ce compte ne correspond pas au rôle sélectionné.',
          );
        }
        return;
      }
      if (Supa.motDePasseInitialAConfigurer) {
        if (mounted) {
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(
              builder: (_) => PasswordSetupPage(employe: employe),
            ),
          );
        }
        return;
      }

      if (!mounted) return;
      await _proposerBiometrie(
        context,
        email: email,
        motDePasse: motDePasse,
        role: employe.role,
        service: biometrie,
      );
      await chargerDonneesDivina(employe.role);
      if (employe.role == 'VENDEUR') {
        Donnees.vendeuseActive = employe.prenom;
      }
      if (mounted) {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => pagePourRole(employe.role)),
        );
      }
    } catch (error) {
      try {
        await Supa.deconnecter();
      } catch (signOutError) {
        debugPrint('Échec de fermeture de la session : $signOutError');
      }
      Donnees.produits = [];
      Donnees.ventesJour = [];
      Donnees.depenses = [];
      Donnees.approvisionnements = [];
      Donnees.caMois = [];
      GestionEmployes.liste = [];
      debugPrint('Échec de connexion Divina : $error');
      if (mounted) {
        setState(
          () => erreur =
              'Connexion impossible. Vérifie ton e-mail, ton mot de passe.',
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFE8E8E8),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 600;
          return Center(
            child: SingleChildScrollView(
              padding: EdgeInsets.all(compact ? 0 : 24),
              child: Container(
                width: compact ? double.infinity : 420,
                constraints: BoxConstraints(
                  maxWidth: 420,
                  minHeight: compact ? constraints.maxHeight : 0,
                ),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(compact ? 0 : 30),
                  boxShadow: compact
                      ? null
                      : [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.2),
                            blurRadius: 20,
                          ),
                        ],
                ),
                clipBehavior: Clip.antiAlias,
                child: role == null ? _buildChoixRole() : _buildConnexion(),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildChoixRole() {
    return Container(
      color: const Color(0xFFFFF8E7),
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Text(
            'DIVINA LLC',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 36,
              fontWeight: FontWeight.w900,
              color: bleuNuit,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Qui êtes-vous ?',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 24),
          _boutonRole('PROPRIETAIRE', Icons.person, rougeC),
          const SizedBox(height: 16),
          _boutonRole('GESTIONNAIRE', Icons.assignment, vertC),
          const SizedBox(height: 16),
          _boutonRole(
            'VENDEUR',
            Icons.store,
            bleuC,
            sousTitre: '- Vente seulement',
          ),
        ],
      ),
    );
  }

  Widget _boutonRole(
    String titre,
    IconData icone,
    Color couleur, {
    String? sousTitre,
  }) {
    return InkWell(
      onTap: () => choisirRole(titre),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: couleur, width: 1.2),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            CircleAvatar(
              radius: 31,
              backgroundColor: couleur,
              child: Icon(icone, color: Colors.white, size: 34),
            ),
            const SizedBox(width: 12),
            Container(width: 1, height: 52, color: couleur),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    titre,
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w900,
                      color: couleur,
                    ),
                  ),
                  if (sousTitre != null)
                    Text(
                      sousTitre,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        color: couleur,
                      ),
                    ),
                ],
              ),
            ),
            Icon(Icons.arrow_forward_ios, size: 18, color: couleur),
          ],
        ),
      ),
    );
  }

  Widget _buildConnexion() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
          color: const Color(0xFF0A1A4A),
          child: Column(
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: IconButton(
                  onPressed: () => setState(() {
                    role = null;
                    erreur = '';
                    message = '';
                  }),
                  icon: const Icon(Icons.arrow_back, color: Colors.white),
                ),
              ),
              Container(
                width: 72,
                height: 72,
                decoration: const BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                ),
                child: const Center(
                  child: Text(
                    'D',
                    style: TextStyle(
                      color: Color(0xFF0A1A4A),
                      fontSize: 36,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'DIVINA LLC',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 28,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 2,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'CONNEXION - $role',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: emailController,
                keyboardType: TextInputType.emailAddress,
                autocorrect: false,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: 'Adresse e-mail',
                  prefixIcon: const Icon(Icons.person),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  filled: true,
                  fillColor: Colors.grey.shade50,
                ),
                onChanged: (_) => setState(() {
                  erreur = '';
                  message = '';
                }),
              ),
              const SizedBox(height: 18),
              TextField(
                controller: motDePasseController,
                obscureText: !voirMotDePasse,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => seConnecter(),
                decoration: InputDecoration(
                  labelText: 'Mot de passe',
                  prefixIcon: const Icon(Icons.lock),
                  suffixIcon: IconButton(
                    onPressed: () =>
                        setState(() => voirMotDePasse = !voirMotDePasse),
                    icon: Icon(
                      voirMotDePasse ? Icons.visibility_off : Icons.visibility,
                    ),
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  filled: true,
                  fillColor: Colors.grey.shade50,
                ),
                onChanged: (_) => setState(() {
                  erreur = '';
                  message = '';
                }),
              ),
              if (role == 'PROPRIETAIRE')
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: connexionEnCours
                        ? null
                        : demanderReinitialisation,
                    child: const Text('Mot de passe oublié ?'),
                  ),
                ),
              if (erreur.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  erreur,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.red,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
              if (message.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  message,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.green,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
              const SizedBox(height: 22),
              SizedBox(
                height: 55,
                child: ElevatedButton(
                  onPressed: connexionEnCours ? null : seConnecter,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: couleurRole,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: connexionEnCours
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : Text(
                          'SE CONNECTER - $role',
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                ),
              ),
              if (identifiantsBiometriques?.role == role &&
                  (typesBiometriques.contains(BiometricType.fingerprint) ||
                      typesBiometriques.contains(BiometricType.face))) ...[
                const SizedBox(height: 18),
                const Row(
                  children: [
                    Expanded(child: Divider()),
                    Padding(
                      padding: EdgeInsets.symmetric(horizontal: 10),
                      child: Text(
                        'OU SE CONNECTER AVEC',
                        style: TextStyle(color: Colors.black54, fontSize: 11),
                      ),
                    ),
                    Expanded(child: Divider()),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    if (typesBiometriques.contains(BiometricType.fingerprint))
                      Expanded(
                        child: _boutonBiometrique(
                          'EMPREINTE',
                          Icons.fingerprint,
                        ),
                      ),
                    if (typesBiometriques.contains(BiometricType.fingerprint) &&
                        typesBiometriques.contains(BiometricType.face))
                      const SizedBox(width: 10),
                    if (typesBiometriques.contains(BiometricType.face))
                      Expanded(
                        child: _boutonBiometrique(
                          'VISAGE',
                          Icons.face_retouching_natural,
                        ),
                      ),
                  ],
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: connexionEnCours ? null : desactiverBiometrie,
                    child: const Text('Désactiver'),
                  ),
                ),
              ],
              if (erreurBiometrique != null) ...[
                const SizedBox(height: 8),
                Text(
                  erreurBiometrique!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.deepOrange),
                ),
              ],
              const SizedBox(height: 22),
              const Text(
                'Connecte-toi avec l’adresse e-mail de ton invitation et ton mot de passe.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.black54, fontSize: 12),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _boutonBiometrique(String label, IconData icon) {
    return OutlinedButton(
      onPressed: connexionEnCours ? null : seConnecterAvecBiometrie,
      style: OutlinedButton.styleFrom(
        foregroundColor: couleurRole,
        side: BorderSide(color: couleurRole),
        padding: const EdgeInsets.symmetric(vertical: 10),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      child: Column(
        children: [
          Icon(icon, size: 25),
          const SizedBox(height: 3),
          Text(
            label,
            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
          ),
        ],
      ),
    );
  }
}

Future<void> _proposerBiometrie(
  BuildContext context, {
  required String email,
  required String motDePasse,
  required String role,
  required BiometricLoginService service,
}) async {
  if (!service.isSupportedPlatform) return;
  try {
    final saved = await service.readCredentials();
    if (saved != null && saved.email == email && saved.role == role) {
      await service.saveCredentials(
        BiometricCredentials(email: email, password: motDePasse, role: role),
      );
      return;
    }

    final types = await service.availableBiometrics();
    if (types.isEmpty || !context.mounted) return;
    final activer = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Connexion biométrique'),
        content: const Text(
          'Enregistrer tes identifiants sur cet appareil pour te connecter avec ton empreinte ou ton visage ?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('PLUS TARD'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('ACTIVER'),
          ),
        ],
      ),
    );
    if (activer != true || !context.mounted) return;

    final authentifie = await service.authenticate(
      'Confirme ton identité pour activer la connexion biométrique',
    );
    if (!authentifie) return;
    await service.saveCredentials(
      BiometricCredentials(email: email, password: motDePasse, role: role),
    );
  } catch (error) {
    debugPrint('Échec d’activation de la connexion biométrique : $error');
    if (context.mounted) {
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Connexion biométrique indisponible'),
          content: const Text(
            'Impossible d’enregistrer les identifiants. Tu peux continuer avec ton mot de passe.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('OK'),
            ),
          ],
        ),
      );
    }
  }
}

class Produit {
  final String code;
  final String nom;
  int prixVente;
  int stock;
  final String categorie;
  int prixAchat;
  Produit(
    this.code,
    this.nom,
    this.prixVente,
    this.stock,
    this.categorie,
    this.prixAchat,
  );
}

class Employe {
  final String id;
  String prenom, nom, email, role, dateEntree;
  bool actif;
  Employe({
    required this.id,
    required this.prenom,
    required this.nom,
    required this.email,
    required this.role,
    required this.actif,
    required this.dateEntree,
  });
}

class GestionEmployes {
  static List<Employe> liste = [];
}

class Donnees {
  static List<Produit> produits = [];
  static List<Map<String, dynamic>> ventesJour = [];
  static List<Map<String, dynamic>> depenses = [];
  static List<Map<String, dynamic>> caMois = [];
  static List<Map<String, dynamic>> approvisionnements = [];
  static String vendeuseActive = '';
}
