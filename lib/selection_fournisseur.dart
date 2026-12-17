import 'dart:math';

Map<String, dynamic>? fournisseurParDefaut(
  List<Map<String, dynamic>> fournisseurs,
) {
  if (fournisseurs.isEmpty) return null;
  final etrangers = fournisseurs
      .where((fournisseur) => fournisseur['localisation'] == 'ETRANGER')
      .toList();
  return etrangers.isEmpty
      ? fournisseurs.first
      : etrangers[Random().nextInt(etrangers.length)];
}
