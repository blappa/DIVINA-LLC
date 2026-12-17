import 'package:divina_shopping/heure_cameroun.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('convertit un instant au passage du jour au Cameroun', () {
    final avant = heureCameroun(DateTime.utc(2026, 12, 10, 22, 59));
    final apres = heureCameroun(DateTime.utc(2026, 12, 10, 23));
    expect(
      [avant.year, avant.month, avant.day, avant.hour, avant.minute],
      [2026, 12, 10, 23, 59],
    );
    expect(
      [apres.year, apres.month, apres.day, apres.hour, apres.minute],
      [2026, 12, 11, 0, 0],
    );
  });

  test('calcule les bornes UTC du jour camerounais', () {
    expect(
      debutJourCameroun(DateTime.utc(2026, 12, 10, 23, 30)),
      DateTime.utc(2026, 12, 10, 23),
    );
    expect(
      debutDateCameroun(DateTime(2026, 12, 11)),
      DateTime.utc(2026, 12, 10, 23),
    );
  });

  test('conserve les dates civiles sans les convertir en instants', () {
    final date = lireHeureCameroun('2026-12-11')!;
    expect([date.year, date.month, date.day], [2026, 12, 11]);
  });
}
