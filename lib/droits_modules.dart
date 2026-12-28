import 'package:flutter/material.dart';
import 'messages_erreur.dart';
import 'supabase_service.dart';

class DroitsModules extends StatefulWidget {
  const DroitsModules({super.key});
  @override
  State<DroitsModules> createState() => _DroitsModulesState();
}

class _DroitsModulesState extends State<DroitsModules> {
  final scroll = ScrollController();
  List<Map<String, dynamic>> profils = [];
  String? erreur;
  bool occupe = true;
  @override
  void initState() {
    super.initState();
    charger();
  }

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  Future<void> charger({Future<void> Function()? modifier}) async {
    setState(() {
      occupe = true;
      erreur = null;
    });
    try {
      if (modifier != null) await modifier();
      final liste = await Supa.droitsModules();
      if (mounted) setState(() => profils = liste);
    } catch (e) {
      if (mounted) setState(() => erreur = texteErreur(e));
    } finally {
      if (mounted) setState(() => occupe = false);
    }
  }

  Widget caseModule(
    Map<String, dynamic> profil,
    String module,
    String libelle,
  ) => Expanded(
    child: CheckboxListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      controlAffinity: ListTileControlAffinity.leading,
      title: Text(libelle),
      value: profil[module] == true,
      onChanged: occupe
          ? null
          : (value) => charger(
              modifier: () => Supa.changerDroitModule(
                profil['id'].toString(),
                module,
                value!,
              ),
            ),
    ),
  );

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (occupe) const LinearProgressIndicator(),
      if (erreur != null)
        Row(
          children: [
            Expanded(child: Text(erreur!)),
            TextButton(
              onPressed: occupe ? null : () => charger(),
              child: const Text('Réessayer'),
            ),
          ],
        ),
      if (!occupe && erreur == null && profils.isEmpty)
        const Text('Aucun propriétaire ou gestionnaire.'),
      SizedBox(
        height: (profils.length.clamp(0, 5) * 104).toDouble(),
        child: Scrollbar(
          controller: scroll,
          thumbVisibility: profils.length > 5,
          child: ListView.builder(
            primary: false,
            controller: scroll,
            itemCount: profils.length,
            itemExtent: 104,
            itemBuilder: (context, index) {
              final profil = profils[index];
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    profil['nom'].toString(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  Text(
                    "${profil['role']}${profil['actif'] == true ? '' : ' · Profil désactivé'}",
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  Row(
                    children: [
                      caseModule(profil, 'commerce', 'Commerce'),
                      caseModule(profil, 'immobilier', 'Immobilier'),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
      ),
    ],
  );
}
