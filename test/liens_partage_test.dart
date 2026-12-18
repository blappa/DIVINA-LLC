import 'package:divina_shopping/liens_partage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const id = 'a4d142e8-0cca-4265-bc14-d8a3c6bfc800';

  test('le lien permanent contient uniquement l’identifiant de commande', () {
    final lien = lienPartage(TypeLienPartage.commande, id);
    expect(
      lien.toString(),
      'https://beautiful-sundae-68aea7.netlify.app/commande/$id',
    );
    expect(lireLienPartage(lien), (type: TypeLienPartage.commande, id: id));
    expect(lireLienPartage(Uri.parse('/commande/$id')), (
      type: TypeLienPartage.commande,
      id: id,
    ));
    expect(lireLienPartage(lienPartage(TypeLienPartage.depense, id)), (
      type: TypeLienPartage.depense,
      id: id,
    ));
    for (final type in [
      TypeLienPartage.simulation,
      TypeLienPartage.bonFournisseur,
    ]) {
      expect(lireLienPartage(lienPartage(type, id)), (type: type, id: id));
    }
  });

  test('refuse les autres sites et les identifiants invalides', () {
    expect(
      lireLienPartage(Uri.parse('https://example.com/commande/$id')),
      isNull,
    );
    expect(lireLienPartage(Uri.parse('/commande/invalide')), isNull);
    expect(
      () => lienPartage(TypeLienPartage.commande, 'invalide'),
      throwsFormatException,
    );
  });
}
