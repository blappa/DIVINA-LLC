import 'navigation_modules.dart';
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:local_auth/local_auth.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'biometric_service.dart';
import 'avatar_profil.dart';
import 'cadre_navigation.dart';
import 'cloche_alertes.dart';
import 'heure_cameroun.dart';
import 'proprietaire.dart';
import 'gestionnaire.dart';
import 'vendeuse.dart';
import 'livreur.dart';
import 'supabase_service.dart';
import 'messages_erreur.dart';
import 'notification_service.dart';
import 'navigation_notifications.dart';
import 'liens_partage.dart';
import 'reception_collaborative.dart';
import 'inactivity_guard.dart';
import 'recu_public.dart';
import 'catalogue_public_editor.dart';
import 'affiliation_public.dart';

const _supabaseUrl = 'https://vwptkubdxljzrvzmqfgf.supabase.co';
const _supabasePublishableKey =
    'sb_publishable_C0geV-KC9CIxebEXeWeDJQ_FxyMSZUm';

Future<void> initializeDivina() async {
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    await Firebase.initializeApp();
  }
  await Supabase.initialize(
    url: _supabaseUrl,
    publishableKey: _supabasePublishableKey,
    authOptions: FlutterAuthClientOptions(
      // Recovery links may be opened in a different browser from the one
      // that requested them, so web must not depend on a local PKCE verifier.
      authFlowType: kIsWeb ? AuthFlowType.implicit : AuthFlowType.pkce,
    ),
  );
  await NotificationService.initialize();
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
  return 'Erreur inattendue : ${texteErreur(error)}';
}

Future<void> chargerDonneesDivina(String role) async {
  if (role == 'ADMINISTRATEUR') {
    Donnees.produits = await Supa.getArticles();
    GestionEmployes.liste = await Supa.getEmployes();
    Donnees.ventesJour = [];
    Donnees.depenses = [];
    Donnees.approvisionnements = [];
    Donnees.caMois = [];
    Donnees.mouvementsCa = [];
    return;
  }
  if (role == 'LIVREUR') {
    Donnees.produits = [];
    Donnees.ventesJour = [];
    Donnees.depenses = [];
    Donnees.approvisionnements = [];
    Donnees.caMois = [];
    Donnees.mouvementsCa = [];
    GestionEmployes.liste = [];
    return;
  }
  Donnees.produits = await Supa.getArticles();
  Donnees.ventesJour = await Supa.getVentes();
  Donnees.depenses = await Supa.getDepenses();
  if (role != 'VENDEUR') {
    Donnees.approvisionnements = await Supa.getApprovisionnements();
    GestionEmployes.liste = await Supa.getEmployes();
  }
  if (role == 'PROPRIETAIRE') {
    await actualiserCaNet();
  } else {
    Donnees.mouvementsCa = [];
    Donnees.caMois = [];
  }
}

Future<void> chargerDonneesLectureSeule() async {
  Donnees.produits = await Supa.getArticles();
  Donnees.ventesJour = [];
  Donnees.depenses = [];
  Donnees.approvisionnements = [];
  Donnees.caMois = [];
  Donnees.mouvementsCa = [];
  GestionEmployes.liste = [];
}

Future<void> actualiserCaNet() async {
  final mouvements = await Supa.getMouvementsCa();
  final caParMois = <String, int>{};
  for (final vente in mouvements) {
    final createdAt = DateTime.tryParse(vente['created_at']?.toString() ?? '');
    if (createdAt == null) continue;
    final dateCameroun = heureCameroun(createdAt);
    final mois =
        '${dateCameroun.year}-${dateCameroun.month.toString().padLeft(2, '0')}';
    caParMois[mois] =
        (caParMois[mois] ?? 0) + ((vente['total'] as num).toInt());
  }
  final now = heureCameroun(DateTime.now());
  for (final date in [
    DateTime(now.year, now.month - 1),
    DateTime(now.year, now.month),
  ]) {
    final mois = '${date.year}-${date.month.toString().padLeft(2, '0')}';
    caParMois.putIfAbsent(mois, () => 0);
  }
  Donnees.mouvementsCa = mouvements;
  Donnees.caMois =
      caParMois.entries.map((e) => {'mois': e.key, 'ca': e.value}).toList()
        ..sort((a, b) => (a['mois'] as String).compareTo(b['mois'] as String));
}

Widget pagePourRole(String role, {Employe? employe}) {
  if (employe?.lectureSeule == true && employe?.commerce != false) {
    return ConsultationSansGroupePage(employe: employe!);
  }
  if (role == 'PROPRIETAIRE' ||
      role == 'GESTIONNAIRE' ||
      role == 'ADMINISTRATEUR') {
    final (couleur, menu) = switch (role) {
      'PROPRIETAIRE' => (rougeC, 'Menu propriétaire'),
      'GESTIONNAIRE' => (vertC, 'Menu gestionnaire'),
      _ => (bleuNuit, 'Menu administrateur'),
    };
    final cadre = Builder(
      builder: (context) => CadreNavigation(
        barre: AppBar(
          backgroundColor: couleur,
          foregroundColor: Colors.white,
          centerTitle: true,
          leading: CadreNavigation.menuFixe(context)
              ? null
              : Builder(
                  builder: (context) => IconButton(
                    icon: const Icon(Icons.menu),
                    tooltip: menu,
                    onPressed: () => Scaffold.of(context).openDrawer(),
                  ),
                ),
          title: BandeauRole(role),
          actions: [
            ClocheAlertes(role: role),
            const AvatarProfil(),
            IconButton(
              icon: const Icon(Icons.logout),
              tooltip: 'Déconnexion',
              onPressed: () => fermerSession(context),
            ),
          ],
        ),
        pageInitiale: (cle) => NavigationNotifications(
          role: role,
          child: switch (role) {
            'PROPRIETAIRE' => ProprietairePage(cleCadre: cle),
            'GESTIONNAIRE' => GestionnairePage(cleCadre: cle),
            _ => ProprietairePage(cleCadre: cle, administrateur: true),
          },
        ),
      ),
    );
    return employe != null && role != 'ADMINISTRATEUR'
        ? NavigationModules(employe: employe, commerce: cadre)
        : cadre;
  }
  return NavigationNotifications(
    role: role,
    child: switch (role) {
      'VENDEUR' => const VendeusePage(),
      'LIVREUR' => const LivreurPage(),
      _ => throw StateError('Aucun profil applicatif pour le rôle $role.'),
    },
  );
}

/// Style des barres de page : blanc, comme « Mes employés ». Les barres de
/// profil gardent leur couleur.
const themeBarrePage = AppBarThemeData(
  backgroundColor: Colors.white,
  foregroundColor: bleuNuit,
  elevation: 0,
  scrolledUnderElevation: 0,
  surfaceTintColor: Colors.transparent,
  shape: Border(bottom: BorderSide(color: Color(0xFFE5E7EB))),
);

/// Titre de bandeau affiché selon le rôle connecté.
class BandeauRole extends StatelessWidget {
  const BandeauRole(this.role, {super.key});

  final String role;

  @override
  Widget build(BuildContext context) =>
      FittedBox(fit: BoxFit.scaleDown, child: Text('$role - DIVINA LLC'));
}

Future<void> fermerSession(
  BuildContext context, {
  String? messageInitial,
}) async {
  try {
    await Supa.deconnecter();
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Déconnexion impossible : ${texteErreur(error)}. '
            'Vérifiez votre connexion et réessayez.',
          ),
        ),
      );
    }
    return;
  }
  Donnees.produits = [];
  Donnees.ventesJour = [];
  Donnees.depenses = [];
  Donnees.approvisionnements = [];
  Donnees.caMois = [];
  Donnees.mouvementsCa = [];
  GestionEmployes.liste = [];
  Donnees.vendeuseActive = '';
  if (!context.mounted) return;
  Navigator.of(context, rootNavigator: true).pushAndRemoveUntil(
    MaterialPageRoute(
      builder: (_) => MobileStyleWelcomePage(messageInitial: messageInitial),
    ),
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

Widget cadreApplication(BuildContext context, Widget? child) {
  return child ?? const SizedBox.shrink();
}

class DivinaApp extends StatefulWidget {
  const DivinaApp({super.key});

  @override
  State<DivinaApp> createState() => _DivinaAppState();
}

class _DivinaAppState extends State<DivinaApp> with WidgetsBindingObserver {
  final _navigatorKey = GlobalKey<NavigatorState>();
  String? _jetonInitial;
  String? _partageCatalogueInitial;
  String? _jetonInvitationAffiliationInitial;
  String? _jetonCommissionAffiliationInitial;
  String? _jetonBoutiqueAffilieInitial;
  String? _codeAffiliationInitial;
  bool _proposerInstallationApk = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final initial = Uri.tryParse(
      WidgetsBinding.instance.platformDispatcher.defaultRouteName,
    );
    _proposerInstallationApk =
        kIsWeb &&
        defaultTargetPlatform == TargetPlatform.android &&
        estLienPublicPartage(Uri.base);
    _jetonInitial =
        (initial == null ? null : lireJetonRecuPublic(initial)) ??
        (kIsWeb ? lireJetonRecuPublic(Uri.base) : null);
    _partageCatalogueInitial =
        (initial == null
            ? null
            : lireIdentifiantCatalogueEditeurPublic(initial)) ??
        (kIsWeb ? lireIdentifiantCatalogueEditeurPublic(Uri.base) : null);
    _jetonInvitationAffiliationInitial =
        (initial == null ? null : lireJetonInvitationAffiliation(initial)) ??
        (kIsWeb ? lireJetonInvitationAffiliation(Uri.base) : null);
    _jetonCommissionAffiliationInitial =
        (initial == null ? null : lireJetonCommissionAffiliation(initial)) ??
        (kIsWeb ? lireJetonCommissionAffiliation(Uri.base) : null);
    _jetonBoutiqueAffilieInitial =
        (initial == null ? null : lireJetonBoutiqueAffilie(initial)) ??
        (kIsWeb ? lireJetonBoutiqueAffilie(Uri.base) : null);
    _codeAffiliationInitial =
        (initial == null ? null : lireCodeAffiliation(initial)) ??
        (kIsWeb ? lireCodeAffiliation(Uri.base) : null);
    final lien =
        (initial == null ? null : lireLienPartage(initial)) ??
        (kIsWeb ? lireLienPartage(Uri.base) : null);
    if (lien != null) _ouvrirLien(lien);
  }

  void _ouvrirLien(({TypeLienPartage type, String id}) lien) {
    NotificationService.ouvrirDepuisNotification(
      jsonEncode({'type': '${lien.type.name}_partagee', 'id': lien.id}),
    );
  }

  @override
  Future<bool> didPushRouteInformation(
    RouteInformation routeInformation,
  ) async {
    final jetonInvitation = lireJetonInvitationAffiliation(
      routeInformation.uri,
    );
    if (jetonInvitation != null) {
      _navigatorKey.currentState?.push<void>(
        MaterialPageRoute(
          builder: (_) => InscriptionAffiliationPage(jeton: jetonInvitation),
        ),
      );
      return true;
    }
    final jetonCommission = lireJetonCommissionAffiliation(
      routeInformation.uri,
    );
    if (jetonCommission != null) {
      _navigatorKey.currentState?.push<void>(
        MaterialPageRoute(
          builder: (_) => CommissionAffiliationPage(jeton: jetonCommission),
        ),
      );
      return true;
    }
    final jetonBoutique = lireJetonBoutiqueAffilie(routeInformation.uri);
    if (jetonBoutique != null) {
      _navigatorKey.currentState?.push<void>(
        MaterialPageRoute(
          builder: (_) => BoutiqueAffiliationPage(jeton: jetonBoutique),
        ),
      );
      return true;
    }
    final partageCatalogue = lireIdentifiantCatalogueEditeurPublic(
      routeInformation.uri,
    );
    if (partageCatalogue != null) {
      _navigatorKey.currentState?.push<void>(
        MaterialPageRoute(
          builder: (_) =>
              CataloguePublicEditorPage(partageId: partageCatalogue),
        ),
      );
      return true;
    }
    final jeton = lireJetonRecuPublic(routeInformation.uri);
    if (jeton != null) {
      _navigatorKey.currentState?.push<void>(
        MaterialPageRoute(
          builder: (_) => RecuPublicPage(
            jeton: jeton,
            codeAffiliation: lireCodeAffiliation(routeInformation.uri),
          ),
        ),
      );
      return true;
    }
    final lien = lireLienPartage(routeInformation.uri);
    if (lien == null) return false;
    _ouvrirLien(lien);
    return true;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _retourConnexionApresInactivite() {
    Donnees.produits = [];
    Donnees.ventesJour = [];
    Donnees.depenses = [];
    Donnees.approvisionnements = [];
    Donnees.caMois = [];
    Donnees.mouvementsCa = [];
    GestionEmployes.liste = [];
    Donnees.vendeuseActive = '';
    _navigatorKey.currentState?.pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const MobileStyleWelcomePage()),
      (_) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: _navigatorKey,
      navigatorObservers: [routeObserverReception],
      debugShowCheckedModeBanner: false,
      title: 'DIVINA LLC',
      theme: ThemeData(
        fontFamily: 'Roboto',
        scaffoldBackgroundColor: fond,
        useMaterial3: true,
        appBarTheme: themeBarrePage,
      ),
      builder: (context, child) {
        final contenucadre = InactivityGuard(
          onTimeout: _retourConnexionApresInactivite,
          child: cadreApplication(context, child),
        );
        final contenu = _RevelerChampSaisi(child: contenucadre);
        if (!_proposerInstallationApk) return contenu;
        return Stack(
          fit: StackFit.expand,
          children: [
            contenu,
            const ModalBarrier(dismissible: false, color: Color(0x990A1F44)),
            Center(
              child: AlertDialog(
                icon: const Icon(Icons.install_mobile, color: rougeC, size: 34),
                title: const Text('Ouvrir avec DIVINA LLC'),
                content: const Text(
                  'Installez l’application Android pour ouvrir ce lien directement '
                  'dans DIVINA LLC. Vous pouvez aussi continuer sur le site dans '
                  'votre navigateur.',
                  textAlign: TextAlign.center,
                ),
                actionsAlignment: MainAxisAlignment.center,
                actions: [
                  TextButton(
                    onPressed: () =>
                        setState(() => _proposerInstallationApk = false),
                    child: const Text('Continuer sur le navigateur'),
                  ),
                  FilledButton.icon(
                    onPressed: () async {
                      await launchUrl(
                        lienTelechargementApplication(),
                        mode: LaunchMode.externalApplication,
                      );
                    },
                    icon: const Icon(Icons.download),
                    label: const Text('Installer l’application'),
                  ),
                ],
              ),
            ),
          ],
        );
      },
      initialRoute: '/',
      routes: {'/': (_) => const DivinaEntryPage()},
      onGenerateInitialRoutes: (_) => [
        MaterialPageRoute<void>(
          builder: (_) => _jetonInvitationAffiliationInitial != null
              ? InscriptionAffiliationPage(
                  jeton: _jetonInvitationAffiliationInitial!,
                )
              : _jetonCommissionAffiliationInitial != null
              ? CommissionAffiliationPage(
                  jeton: _jetonCommissionAffiliationInitial!,
                )
              : _jetonBoutiqueAffilieInitial != null
              ? BoutiqueAffiliationPage(jeton: _jetonBoutiqueAffilieInitial!)
              : _partageCatalogueInitial != null
              ? CataloguePublicEditorPage(partageId: _partageCatalogueInitial!)
              : _jetonInitial == null
              ? const DivinaEntryPage()
              : RecuPublicPage(
                  jeton: _jetonInitial!,
                  codeAffiliation: _codeAffiliationInitial,
                ),
        ),
      ],
    );
  }
}

/// Keeps focused inputs above the keyboard in the app's scrollable forms.
class _RevelerChampSaisi extends StatefulWidget {
  const _RevelerChampSaisi({required this.child});

  final Widget child;

  @override
  State<_RevelerChampSaisi> createState() => _RevelerChampSaisiState();
}

class _RevelerChampSaisiState extends State<_RevelerChampSaisi> {
  Timer? _reveilClavier;
  double _insetPrecedent = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final inset = MediaQuery.viewInsetsOf(context).bottom;
    if (inset == _insetPrecedent) return;
    _insetPrecedent = inset;
    _reveilClavier?.cancel();
    if (inset <= 0) return;
    _reveilClavier = Timer(const Duration(milliseconds: 240), () {
      if (!mounted) return;
      final focus = FocusManager.instance.primaryFocus;
      final champ = focus?.context;
      if (focus?.hasFocus != true || champ == null) return;
      unawaited(
        Scrollable.ensureVisible(
          champ,
          alignment: 0.35,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
        ),
      );
    });
  }

  @override
  void dispose() {
    _reveilClavier?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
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
      final role = employe.role.trim().toUpperCase();
      final pageEmploye = pagePourRole(role, employe: employe);
      if (Supa.motDePasseInitialAConfigurer) {
        if (mounted) {
          setState(() => page = PasswordSetupPage(employe: employe));
        }
        return;
      }
      if (!employe.commerce) {
        Donnees.produits = [];
        GestionEmployes.liste = [];
        Donnees.ventesJour = [];
        Donnees.caMois = [];
        Donnees.mouvementsCa = [];
        Donnees.depenses = [];
        Donnees.approvisionnements = [];
      } else if (employe.lectureSeule) {
        await chargerDonneesLectureSeule();
      } else {
        await chargerDonneesDivina(role);
      }
      if (recuperationEnCours) return;
      Donnees.vendeuseActive = employe.prenom;
      if (mounted) setState(() => page = pageEmploye);
    } catch (error) {
      if (recuperationEnCours) return;
      debugPrint('Échec de restauration de la session Divina : $error');
      final profilBloque = texteErreur(
        error,
      ).toLowerCase().contains('profil désactivé');
      try {
        await Supa.deconnecter();
      } catch (signOutError) {
        debugPrint('Échec de fermeture de la session : $signOutError');
      }
      if (mounted) {
        setState(
          () => page = MobileStyleWelcomePage(
            messageInitial: profilBloque
                ? 'Profil bloqué. Aucun module n’est activé pour ce profil. Contactez un administrateur.'
                : null,
          ),
        );
      }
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
      setState(() => erreur = 'Saisis l’adresse e-mail associée à ton compte.');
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
              'Si cette adresse correspond à un compte actif, un nouveau lien a été envoyé. Ouvre le dernier courriel pour choisir ton nouveau mot de passe.',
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
      appBar: AppBar(title: const Text('Lien expiré')),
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
                    labelText: 'Adresse e-mail du compte',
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
      appBar: AppBar(title: const Text('Réinitialiser le mot de passe')),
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
      if (widget.employe.commerce)
        await chargerDonneesDivina(widget.employe.role);
      Donnees.vendeuseActive = widget.employe.prenom;
      if (mounted) {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (_) =>
                pagePourRole(widget.employe.role, employe: widget.employe),
          ),
        );
      }
    } catch (error) {
      debugPrint(
        'Mot de passe enregistré, mais échec du chargement du compte : ${texteErreur(error)}',
      );
      if (mounted) {
        setState(
          () => erreur =
              'Le mot de passe a été enregistré, mais le chargement du compte '
              'a échoué. Recharge la page ou reconnecte-toi. Détail : ${texteErreur(error)}',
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
      appBar: AppBar(title: const Text('Activer le compte')),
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
  String erreur = '';
  bool voirMotDePasse = false;
  bool connexionEnCours = false;
  String message = '';
  final biometrie = BiometricLoginService();
  List<BiometricType> typesBiometriques = [];
  BiometricCredentials? identifiantsBiometriques;
  String? erreurBiometrique;

  bool get biometrieDisponible => typesBiometriques.any(
    (type) =>
        type == BiometricType.fingerprint ||
        type == BiometricType.face ||
        type == BiometricType.weak ||
        type == BiometricType.strong,
  );

  bool get afficherBiometrieAndroid =>
      defaultTargetPlatform == TargetPlatform.android && biometrieDisponible;

  @override
  void initState() {
    super.initState();
    final messageLienExpire = _messageErreurLienReinitialisation();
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

  @override
  void dispose() {
    emailController.dispose();
    motDePasseController.dispose();
    super.dispose();
  }

  Future<void> demanderReinitialisation() async {
    final email = emailController.text.trim().toLowerCase();
    if (email.isEmpty) {
      setState(() => erreur = 'Saisis l’adresse e-mail associée à ton compte.');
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
              'Si cette adresse correspond à un compte actif, un lien de réinitialisation sera envoyé.',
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
    if (connexionEnCours) return;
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
            () => erreur = employe == null
                ? 'Ce compte n’est pas associé à un employé actif.'
                : 'Profil bloqué. Aucun module n’est activé pour ce profil. Contactez un administrateur.',
          );
        }
        return;
      }
      final roleEmploye = employe.role.trim().toUpperCase();
      if (!const {
        'ADMINISTRATEUR',
        'PROPRIETAIRE',
        'GESTIONNAIRE',
        'VENDEUR',
        'LIVREUR',
      }.contains(roleEmploye)) {
        await Supa.deconnecter();
        if (mounted) {
          setState(
            () => erreur =
                'Aucun profil de connexion n’est disponible pour ce compte.',
          );
        }
        return;
      }
      final pageEmploye = pagePourRole(roleEmploye, employe: employe);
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
        role: roleEmploye,
        service: biometrie,
      );
      if (!employe.commerce) {
        Donnees.produits = [];
        GestionEmployes.liste = [];
        Donnees.ventesJour = [];
        Donnees.caMois = [];
        Donnees.mouvementsCa = [];
        Donnees.depenses = [];
        Donnees.approvisionnements = [];
      } else if (employe.lectureSeule) {
        await chargerDonneesLectureSeule();
      } else {
        await chargerDonneesDivina(roleEmploye);
      }
      Donnees.vendeuseActive = employe.prenom;
      if (mounted) {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => pageEmploye),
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
      Donnees.mouvementsCa = [];
      GestionEmployes.liste = [];
      debugPrint('Échec de connexion Divina : $error');
      if (mounted) {
        final profilBloque = texteErreur(
          error,
        ).toLowerCase().contains('profil désactivé');
        setState(
          () => erreur = profilBloque
              ? 'Profil bloqué. Aucun module n’est activé pour ce profil. Contactez un administrateur.'
              : 'Connexion impossible. Vérifie ton e-mail, ton mot de passe.',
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
                child: _buildConnexion(),
              ),
            ),
          );
        },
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
              const SizedBox(height: 44),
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
              const Text(
                'CONNEXION',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 40),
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
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: connexionEnCours ? null : demanderReinitialisation,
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
                    backgroundColor: vertC,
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
                      : const Text(
                          'SE CONNECTER',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                ),
              ),
              if (identifiantsBiometriques != null && biometrieDisponible) ...[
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
                    if (typesBiometriques.contains(BiometricType.fingerprint) ||
                        afficherBiometrieAndroid)
                      Expanded(
                        child: _boutonBiometrique(
                          'EMPREINTE',
                          'digitale',
                          Icons.fingerprint,
                        ),
                      ),
                    if ((typesBiometriques.contains(
                              BiometricType.fingerprint,
                            ) ||
                            afficherBiometrieAndroid) &&
                        (typesBiometriques.contains(BiometricType.face) ||
                            afficherBiometrieAndroid))
                      const SizedBox(width: 12),
                    if (typesBiometriques.contains(BiometricType.face) ||
                        afficherBiometrieAndroid)
                      Expanded(
                        child: _boutonBiometrique(
                          'VISAGE',
                          'reconnaissance faciale',
                          Icons.face_retouching_natural,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 48),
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

  Widget _boutonBiometrique(String label, String sousTitre, IconData icon) {
    const bleuBiometrique = Color(0xFF1769E0);
    return OutlinedButton(
      onPressed: connexionEnCours ? null : seConnecterAvecBiometrie,
      style: OutlinedButton.styleFrom(
        foregroundColor: bleuBiometrique,
        side: const BorderSide(color: bleuBiometrique, width: 2),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      child: SizedBox(
        height: 96,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 46),
            const SizedBox(height: 2),
            Text(
              label,
              style: const TextStyle(
                color: bleuNuit,
                fontSize: 17,
                fontWeight: FontWeight.w900,
              ),
            ),
            Text(
              sousTitre,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.blueGrey, fontSize: 12),
            ),
          ],
        ),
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
  String code;
  String nom;
  int prixVente;
  int stock;
  final String categorie;
  int prixAchat;
  double? prixAchatUsd;
  String? localisationFournisseur;
  String? imageUrl;
  String? fournisseur;
  Produit(
    this.code,
    this.nom,
    this.prixVente,
    this.stock,
    this.categorie,
    this.prixAchat, {
    this.imageUrl,
    this.prixAchatUsd,
    this.localisationFournisseur,
    this.fournisseur,
  });
}

class Employe {
  final String id;
  String prenom, nom, email, role, dateEntree;
  bool actif;
  bool authentifie;
  String? groupeId;
  bool commerce;
  bool lectureSeule;
  Employe({
    required this.id,
    required this.prenom,
    required this.nom,
    required this.email,
    required this.role,
    required this.actif,
    required this.dateEntree,
    this.authentifie = true,
    this.groupeId,
    this.commerce = true,
    this.lectureSeule = false,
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
  static List<Map<String, dynamic>> mouvementsCa = [];
  static List<Map<String, dynamic>> approvisionnements = [];
  static String vendeuseActive = '';
}

class ConsultationSansGroupePage extends StatelessWidget {
  const ConsultationSansGroupePage({super.key, required this.employe});

  final Employe employe;

  @override
  Widget build(BuildContext context) {
    final articles = Donnees.produits;
    return Scaffold(
      backgroundColor: const Color(0xFFF5F6F8),
      appBar: AppBar(
        backgroundColor: bleuNuit,
        foregroundColor: Colors.white,
        title: const Text('Consultation · DIVINA LLC'),
        actions: [
          IconButton(
            tooltip: 'Déconnexion',
            onPressed: () => fermerSession(context),
            icon: const Icon(Icons.logout),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: ListTile(
              leading: const Icon(Icons.visibility_outlined, color: bleuNuit),
              title: Text('${employe.prenom} ${employe.nom}'),
              subtitle: const Text(
                'Profil sans groupe · Consultation seulement. '
                'Aucune opération ne peut être enregistrée.',
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'Articles et stock (${articles.length})',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          if (articles.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Text('Aucun article disponible.'),
              ),
            )
          else
            for (final article in articles)
              Card(
                child: ListTile(
                  title: Text(article.nom),
                  subtitle: Text('${article.code} · ${article.categorie}'),
                  trailing: Text(
                    '${article.stock}',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ),
        ],
      ),
    );
  }
}

DateTime? _dateLocale(Object? valeur) {
  return lireHeureCameroun(valeur);
}

bool _estDateAujourdhui(DateTime? date) {
  if (date == null) return false;
  final maintenant = heureCameroun(DateTime.now());
  return date.year == maintenant.year &&
      date.month == maintenant.month &&
      date.day == maintenant.day;
}

List<Map<String, dynamic>> ventesProduitsDuJour(
  List<Map<String, dynamic>> ventes,
) => ventes
    .where(
      (vente) =>
          vente['is_delivery_fee'] != true &&
          _estDateAujourdhui(
            _dateLocale(vente['date_comptable'] ?? vente['created_at']),
          ),
    )
    .toList();

List<Map<String, dynamic>> ventesProduitsDernier30Jours(
  List<Map<String, dynamic>> ventes, {
  DateTime? maintenant,
}) {
  final fin = heureCameroun(maintenant ?? DateTime.now());
  final il30JoursAgo = fin.subtract(const Duration(days: 30));
  return ventes.where((vente) {
    if (vente['is_delivery_fee'] == true) return false;
    final date = _dateLocale(vente['date_comptable'] ?? vente['created_at']);
    return date != null && !date.isBefore(il30JoursAgo) && !date.isAfter(fin);
  }).toList();
}

List<Map<String, dynamic>> fraisLivraisonDuJour(
  List<Map<String, dynamic>> ventes,
) => ventes
    .where(
      (vente) =>
          vente['is_delivery_fee'] == true &&
          _estDateAujourdhui(_dateLocale(vente['created_at'])),
    )
    .toList();

List<Map<String, dynamic>> depensesDuJour(
  List<Map<String, dynamic>> depenses,
) => depenses
    .where(
      (depense) => _estDateAujourdhui(
        _dateLocale(depense['date_depense'] ?? depense['created_at']),
      ),
    )
    .toList();

List<Map<String, dynamic>> depensesValideesDuJour(
  List<Map<String, dynamic>> depenses,
) => depensesDuJour(depenses).where((depense) {
  final statut = depense['statut_validation']?.toString();
  return statut == null || statut == 'VALIDEE';
}).toList();

int recompensesValideesDuJour(List<Map<String, dynamic>> depenses) =>
    depensesValideesDuJour(depenses).fold<int>(0, (total, depense) {
      if (depense['recompensee'] != true) return total;
      final montant = depense['montant_recompense'];
      if (montant is! num) {
        throw StateError('Montant de récompense indisponible.');
      }
      return total + montant.toInt();
    });

Map<String, List<Map<String, dynamic>>> depensesGroupeesParDate(
  List<Map<String, dynamic>> depenses,
) {
  final grouped = <String, List<Map<String, dynamic>>>{};
  for (final depense in depenses) {
    final date = _dateLocale(depense['date_depense'] ?? depense['created_at']);
    final key = date != null
        ? '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}'
        : 'Unknown';
    if (!grouped.containsKey(key)) {
      grouped[key] = [];
    }
    grouped[key]!.add(depense);
  }
  return grouped;
}

String libelleStatutDepense(Object? valeur) => switch (valeur?.toString()) {
  'EN_ATTENTE_GESTIONNAIRE' => 'En attente du gestionnaire',
  'EN_ATTENTE_PROPRIETAIRE' => 'En attente du propriétaire',
  'VALIDEE' => 'Validée',
  'REFUSEE' => 'Refusée',
  _ => 'Statut inconnu',
};
