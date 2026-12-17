import 'package:flutter/material.dart';

import 'app.dart';

class CarteArticle extends StatelessWidget {
  const CarteArticle({
    super.key,
    required this.child,
    this.onTap,
    this.color,
    this.margin = const EdgeInsets.only(bottom: 10),
  });

  final Widget child;
  final VoidCallback? onTap;
  final Color? color;
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) => Padding(
    padding: margin,
    child: Material(
      color: color ?? Theme.of(context).cardColor,
      borderRadius: BorderRadius.circular(16),
      elevation: 1,
      shadowColor: Colors.black26,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(padding: const EdgeInsets.all(16), child: child),
      ),
    ),
  );
}

class BadgeStockArticle extends StatelessWidget {
  const BadgeStockArticle({super.key, required this.stock});

  final int stock;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: const Color(0xFFEAF0F8),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(
      'Stock : $stock',
      style: const TextStyle(
        color: bleuNuit,
        fontSize: 12,
        fontWeight: FontWeight.w700,
      ),
    ),
  );
}

class BadgePrixVenteArticle extends StatelessWidget {
  const BadgePrixVenteArticle({super.key, required this.prix});

  final int? prix;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    decoration: BoxDecoration(
      color: doreClair,
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: dore),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text(
          'PRIX DE VENTE',
          style: TextStyle(
            color: bleuNuit,
            fontSize: 10,
            fontWeight: FontWeight.w600,
          ),
        ),
        Text(
          prix == null ? 'Prix indisponible' : '$prix FCFA',
          style: const TextStyle(fontWeight: FontWeight.w900, color: bleuNuit),
        ),
      ],
    ),
  );
}
