import 'package:flutter_cache_manager/flutter_cache_manager.dart';

final cachePhotosProduits = CacheManager(
  Config(
    'photos-produits',
    stalePeriod: const Duration(days: 365),
    maxNrOfCacheObjects: 400,
  ),
);

String cleCachePhotoProduit(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null || !uri.hasQuery) return url;
  final debutFragment = url.indexOf('#');
  final urlSansFragment = debutFragment < 0
      ? url
      : url.substring(0, debutFragment);
  final fragment = debutFragment < 0 ? '' : url.substring(debutFragment);
  final debutRequete = urlSansFragment.indexOf('?');
  if (debutRequete < 0) return url;
  final base = urlSansFragment.substring(0, debutRequete);
  final parametres = urlSansFragment.substring(debutRequete + 1).split('&');
  final parametresStables = parametres.where((parametre) {
    final separateur = parametre.indexOf('=');
    final nom = separateur < 0 ? parametre : parametre.substring(0, separateur);
    return Uri.decodeQueryComponent(nom) != 'token';
  }).toList();
  final requete = parametresStables.isEmpty
      ? ''
      : '?${parametresStables.join('&')}';
  return '$base$requete$fragment';
}
