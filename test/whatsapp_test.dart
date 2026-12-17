import 'package:divina_shopping/whatsapp.dart';
import 'package:divina_shopping/liens_partage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('partage un lien lisible pour une commande ou une dépense', () {
    const id = 'a4d142e8-0cca-4265-bc14-d8a3c6bfc800';
    for (final type in TypeLienPartage.values) {
      final lien = lienWhatsAppPartage(type, id);
      expect(lien.host, 'wa.me');
      expect(lien.queryParameters['text'], contains('Consulter la'));
      expect(
        lien.queryParameters['text'],
        contains(lienPartage(type, id).toString()),
      );
    }
  });

  test('le lien WhatsApp normalise le numéro', () {
    expect(
      lienWhatsApp('6 55 12 34 56')!.toString(),
      'https://wa.me/237655123456',
    );
    expect(lienWhatsApp('+33 6 12 34 56 78')!.path, '/33612345678');
    expect(lienWhatsApp('0033612345678')!.path, '/33612345678');
    expect(
      lienWhatsApp('655123456', message: 'Bonjour')!.queryParameters['text'],
      'Bonjour',
    );
  });

  test('aucun lien sans numéro valide', () {
    expect(lienWhatsApp(null), isNull);
    expect(lienWhatsApp(''), isNull);
    expect(lienWhatsApp('abc'), isNull);
  });
}
