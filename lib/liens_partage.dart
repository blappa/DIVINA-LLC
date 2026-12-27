const _hotePartage = 'beautiful-sundae-68aea7.netlify.app';

final _identifiantUuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  caseSensitive: false,
);

final _jetonRecu = RegExp(r'^[0-9a-f]{64}$');

Uri lienRecuPublic(String jeton) {
  if (!_jetonRecu.hasMatch(jeton)) {
    throw const FormatException('Lien de reçu invalide.');
  }
  return Uri.https(_hotePartage, '/recu/$jeton');
}

Uri lienCatalogueEditeurPublic(String partageId) {
  if (!_identifiantUuid.hasMatch(partageId)) {
    throw const FormatException('Lien de catalogue invalide.');
  }
  return Uri.https(_hotePartage, '/catalogue-edit/$partageId');
}

String? lireIdentifiantCatalogueEditeurPublic(Uri uri) {
  if (uri.hasAuthority && (uri.scheme != 'https' || uri.host != _hotePartage)) {
    return null;
  }
  final segments = uri.pathSegments;
  if (segments.length != 2 || segments.first != 'catalogue-edit') return null;
  return _identifiantUuid.hasMatch(segments.last) ? segments.last : null;
}

String? lireJetonRecuPublic(Uri uri) {
  if (uri.hasAuthority && (uri.scheme != 'https' || uri.host != _hotePartage)) {
    return null;
  }
  final segments = uri.pathSegments;
  if (segments.length != 2 || segments.first != 'recu') return null;
  return _jetonRecu.hasMatch(segments.last) ? segments.last : null;
}

enum TypeLienPartage { commande, depense, simulation, bonFournisseur }

String _cheminPartage(TypeLienPartage type) => switch (type) {
  TypeLienPartage.bonFournisseur => 'bon-fournisseur',
  _ => type.name,
};

Uri lienPartage(TypeLienPartage type, String id) {
  if (!_identifiantUuid.hasMatch(id)) {
    throw const FormatException('Identifiant de partage invalide.');
  }
  return Uri.https(_hotePartage, '/${_cheminPartage(type)}/$id');
}

({TypeLienPartage type, String id})? lireLienPartage(Uri uri) {
  if (uri.hasAuthority && (uri.scheme != 'https' || uri.host != _hotePartage)) {
    return null;
  }
  final segments = uri.pathSegments;
  if (segments.length != 2 || !_identifiantUuid.hasMatch(segments.last)) {
    return null;
  }
  final type = switch (segments.first) {
    'commande' => TypeLienPartage.commande,
    'depense' => TypeLienPartage.depense,
    'simulation' => TypeLienPartage.simulation,
    'bon-fournisseur' => TypeLienPartage.bonFournisseur,
    _ => null,
  };
  return type == null ? null : (type: type, id: segments.last);
}
