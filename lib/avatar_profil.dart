import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:image/image.dart' as image;
import 'package:image_picker/image_picker.dart';

import 'app.dart';
import 'messages_erreur.dart';
import 'supabase_service.dart';

Uint8List _encoderPhotoProfil(Uint8List contenu) {
  final photo = image.decodeImage(contenu);
  if (photo == null) throw const FormatException('Image non reconnue.');
  return Uint8List.fromList(image.encodeJpg(photo, quality: 85));
}

class AvatarEmploye extends StatefulWidget {
  const AvatarEmploye({
    super.key,
    required this.employeId,
    this.prenom,
    this.rayon = 18,
    this.couleur = const Color(0xFF705D5D),
  });

  final String? employeId;
  final String? prenom;
  final double rayon;
  final Color couleur;

  @override
  State<AvatarEmploye> createState() => _AvatarEmployeState();
}

class _AvatarEmployeState extends State<AvatarEmploye> {
  Future<Uint8List?>? _photo;

  @override
  void initState() {
    super.initState();
    _charger();
  }

  @override
  void didUpdateWidget(covariant AvatarEmploye oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.employeId != oldWidget.employeId) _charger();
  }

  void _charger() {
    final id = widget.employeId;
    _photo = id == null || id.isEmpty ? null : Supa.chargerAvatarProfil(id);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List?>(
    future: _photo,
    builder: (context, resultat) {
      final contenu = resultat.data;
      final prenom = widget.prenom;
      final avatar = CircleAvatar(
        radius: widget.rayon,
        backgroundColor: widget.couleur,
        foregroundImage: contenu == null ? null : MemoryImage(contenu),
        child: prenom == null || prenom.isEmpty
            ? Icon(Icons.person, size: widget.rayon * 1.3, color: Colors.white)
            : Text(
                prenom[0].toUpperCase(),
                style: const TextStyle(color: Colors.white),
              ),
      );
      if (!resultat.hasError) return avatar;
      return Tooltip(
        message: 'Photo de profil indisponible',
        child: Stack(
          children: [
            avatar,
            const Positioned(
              right: 0,
              bottom: 0,
              child: Icon(Icons.error, size: 14, color: Colors.red),
            ),
          ],
        ),
      );
    },
  );
}

class AvatarProfil extends StatefulWidget {
  const AvatarProfil({super.key});

  @override
  State<AvatarProfil> createState() => _AvatarProfilState();
}

class _AvatarProfilState extends State<AvatarProfil> {
  late Future<Employe?> _profil;
  final _ancre = GlobalKey();
  int _version = 0;

  @override
  void initState() {
    super.initState();
    _profil = Supa.getEmployeConnecte();
  }

  Future<void> _ouvrirProfil() async {
    final boite = _ancre.currentContext?.findRenderObject() as RenderBox?;
    if (boite == null || !boite.hasSize) return;
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final position = boite.localToGlobal(Offset.zero, ancestor: overlay);
    final largeurEcran = overlay.size.width;
    final largeur = (largeurEcran - 16).clamp(0.0, 360.0);
    final droite = (largeurEcran - position.dx - boite.size.width).clamp(
      8.0,
      largeurEcran - largeur - 8,
    );
    final haut = position.dy + boite.size.height + 16;
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Fermer le profil',
      barrierColor: Colors.transparent,
      transitionDuration: Duration.zero,
      pageBuilder: (context, animation, secondaryAnimation) => Stack(
        children: [
          Positioned(
            top: haut,
            right: droite,
            width: largeur,
            height: (overlay.size.height - haut - 8).clamp(0.0, 440.0),
            child: Material(
              elevation: 12,
              borderRadius: BorderRadius.circular(12),
              clipBehavior: Clip.antiAlias,
              child: const ProfilPage(),
            ),
          ),
        ],
      ),
    );
    if (!mounted) return;
    setState(() {
      _version++;
      _profil = Supa.getEmployeConnecte();
    });
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.only(end: 6),
    child: FutureBuilder<Employe?>(
      future: _profil,
      builder: (context, resultat) => IconButton(
        tooltip: resultat.hasError
            ? 'Profil indisponible'
            : 'Profil utilisateur',
        onPressed: _ouvrirProfil,
        icon: SizedBox(
          key: _ancre,
          width: 32,
          height: 32,
          child: AvatarEmploye(
            key: ValueKey(_version),
            employeId: resultat.data?.id,
            prenom: resultat.data?.prenom,
            rayon: 16,
          ),
        ),
      ),
    ),
  );
}

class ProfilPage extends StatefulWidget {
  const ProfilPage({super.key});

  @override
  State<ProfilPage> createState() => _ProfilPageState();
}

class _ProfilPageState extends State<ProfilPage> {
  late Future<Employe?> _profil;
  final _messages = GlobalKey<ScaffoldMessengerState>();
  bool _enregistrement = false;
  int _versionPhoto = 0;

  @override
  void initState() {
    super.initState();
    _profil = Supa.getEmployeConnecte();
  }

  Future<void> _importerPhoto(Employe employe) async {
    if (_enregistrement) return;
    setState(() => _enregistrement = true);
    try {
      final fichier = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1024,
        maxHeight: 1024,
        imageQuality: 85,
        requestFullMetadata: false,
      );
      if (fichier == null) return;
      final octets = await fichier.readAsBytes();
      if (octets.lengthInBytes > 10 * 1024 * 1024) {
        throw const FormatException('La photo dépasse 10 Mo.');
      }
      final photo = await compute(_encoderPhotoProfil, octets);
      if (photo.lengthInBytes > 6 * 1024 * 1024) {
        throw const FormatException('La photo préparée dépasse 6 Mo.');
      }
      await Supa.enregistrerAvatarProfil(employeId: employe.id, contenu: photo);
      if (!mounted) return;
      setState(() => _versionPhoto++);
      _messages.currentState?.showSnackBar(
        const SnackBar(content: Text('Photo de profil mise à jour.')),
      );
    } catch (error) {
      if (!mounted) return;
      _messages.currentState?.showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de modifier la photo : ${texteErreur(error)}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _enregistrement = false);
    }
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 440,
    child: ScaffoldMessenger(key: _messages, child: _contenu(context)),
  );

  Widget _contenu(BuildContext context) => Scaffold(
    appBar: AppBar(
      automaticallyImplyLeading: false,
      title: const Text('Mon profil'),
    ),
    bottomNavigationBar: Padding(
      padding: const EdgeInsets.all(8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Fermer'),
          ),
        ],
      ),
    ),
    body: FutureBuilder<Employe?>(
      future: _profil,
      builder: (context, resultat) {
        if (resultat.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (resultat.hasError) {
          return Center(
            child: Text(
              'Profil indisponible : ${texteErreur(resultat.error!)}',
            ),
          );
        }
        final employe = resultat.data;
        if (employe == null) {
          return const Center(
            child: Text('Aucun profil associé à la session.'),
          );
        }
        return Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    AvatarEmploye(
                      key: ValueKey(_versionPhoto),
                      employeId: employe.id,
                      prenom: employe.prenom,
                      rayon: 48,
                    ),
                    OutlinedButton.icon(
                      onPressed: _enregistrement
                          ? null
                          : () => _importerPhoto(employe),
                      icon: _enregistrement
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.add_a_photo_outlined),
                      label: const Text('Importer une photo'),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                Text(
                  '${employe.prenom} ${employe.nom}',
                  style: Theme.of(context).textTheme.titleLarge,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 6),
                SelectableText(employe.email),
              ],
            ),
          ),
        );
      },
    ),
  );
}
