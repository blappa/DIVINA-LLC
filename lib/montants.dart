String? normaliserDecimal(String valeur, {required bool positif}) {
  final texte = valeur.trim().replaceAll(',', '.');
  if (!RegExp(r'^\d+(?:\.\d+)?$').hasMatch(texte)) return null;
  final parties = texte.split('.');
  final entier = parties.first.replaceFirst(RegExp(r'^0+(?=\d)'), '');
  final fraction = parties.length == 1
      ? ''
      : parties.last.replaceFirst(RegExp(r'0+$'), '');
  if (entier.length > 12 || fraction.length > 6) return null;
  if (positif && entier == '0' && fraction.isEmpty) return null;
  return fraction.isEmpty ? entier : '$entier.$fraction';
}

String formaterUsd(double valeur) {
  final texte = valeur.toStringAsFixed(6);
  final sansZeros = texte.replaceFirst(RegExp(r'0+$'), '');
  final decimals = sansZeros.split('.').last.length;
  if (decimals < 2) return valeur.toStringAsFixed(2);
  return sansZeros;
}

BigInt decimalEnMicros(String valeur) {
  final normalise = normaliserDecimal(valeur, positif: false);
  if (normalise == null) throw FormatException('Montant décimal invalide');
  final parties = normalise.split('.');
  final fraction = parties.length == 1 ? '' : parties.last;
  return BigInt.parse(parties.first) * BigInt.from(1000000) +
      BigInt.parse(fraction.padRight(6, '0'));
}

String formaterMicros(BigInt valeur) {
  final texte = valeur.toString().padLeft(7, '0');
  final entier = texte.substring(0, texte.length - 6);
  final fraction = texte
      .substring(texte.length - 6)
      .replaceFirst(RegExp(r'0+$'), '');
  return fraction.isEmpty ? entier : '$entier.$fraction';
}

BigInt convertirUsdEnFcfa(BigInt prixMicros, BigInt tauxMicros) {
  final diviseur = BigInt.from(1000000) * BigInt.from(1000000);
  return (prixMicros * tauxMicros + diviseur ~/ BigInt.two) ~/ diviseur;
}
