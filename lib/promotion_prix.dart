int prixApresPromotion(int prix, double remisePourcentage) {
  final centiemes = (remisePourcentage * 100).round();
  return (prix * (10000 - centiemes) + 5000) ~/ 10000;
}
