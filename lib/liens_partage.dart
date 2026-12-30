const _hotePartage = 'beautiful-sundae-68aea7.netlify.app';

final _identifiantUuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  caseSensitive: false,
);

final _jetonRecu = RegExp(r'^[0-9a-f]{64}$');
final _codeLienPublic = RegExp(r'^[A-Za-z0-9]{8}$');
bool _identifiantPartageValide(String value) =>
    _identifiantUuid.hasMatch(value) || _codeLienPublic.hasMatch(value);
final _codeAffiliation = RegExp(r'^[A-F0-9]{10}$');
bool _identifiantLienPublicValide(String value) =>
    _jetonRecu.hasMatch(value) || _codeLienPublic.hasMatch(value);

Uri lienTelechargementApplication() =>
    Uri.https(_hotePartage, '/download.html');

bool estLienPublicPartage(Uri uri) =>
    lireJetonRecuPublic(uri) != null ||
    lireIdentifiantCatalogueEditeurPublic(uri) != null ||
    lireJetonInvitationAffiliation(uri) != null ||
    lireJetonCommissionAffiliation(uri) != null ||
    lireJetonBoutiqueAffilie(uri) != null ||
    lireLienPartage(uri) != null;

Uri lienRecuPublic(String jeton, {String? codeAffiliation}) {
  if (!_identifiantLienPublicValide(jeton)) {
    throw const FormatException('Lien de reçu invalide.');
  }
  if (codeAffiliation != null && !_codeAffiliation.hasMatch(codeAffiliation)) {
    throw const FormatException('Code d’affiliation invalide.');
  }
  return Uri.https(
    _hotePartage,
    '/recu/$jeton',
    codeAffiliation == null ? null : {'aff': codeAffiliation},
  );
}

Uri lienInvitationAffiliation(String jeton) {
  if (!_identifiantLienPublicValide(jeton)) {
    throw const FormatException('Invitation d’affiliation invalide.');
  }
  return Uri.https(_hotePartage, '/affiliation/$jeton');
}

Uri lienCommissionAffiliation(String jeton) {
  if (!_identifiantLienPublicValide(jeton)) {
    throw const FormatException('Lien de commission invalide.');
  }
  return Uri.https(_hotePartage, '/commission/$jeton');
}

Uri lienBoutiqueAffilie(String jeton) {
  if (!_identifiantLienPublicValide(jeton)) {
    throw const FormatException('Lien public affilié invalide.');
  }
  return Uri.https(_hotePartage, '/boutique-affilie/$jeton');
}

String? lireJetonBoutiqueAffilie(Uri uri) =>
    _lireJetonAffiliation(uri, 'boutique-affilie');

String? lireJetonInvitationAffiliation(Uri uri) =>
    _lireJetonAffiliation(uri, 'affiliation');

String? lireJetonCommissionAffiliation(Uri uri) =>
    _lireJetonAffiliation(uri, 'commission');

String? _lireJetonAffiliation(Uri uri, String chemin) {
  if (uri.hasAuthority && (uri.scheme != 'https' || uri.host != _hotePartage)) {
    return null;
  }
  final segments = uri.pathSegments;
  if (segments.length != 2 || segments.first != chemin) return null;
  return _identifiantLienPublicValide(segments.last) ? segments.last : null;
}

String? lireCodeAffiliation(Uri uri) {
  final code = uri.queryParameters['aff'];
  return code != null && _codeAffiliation.hasMatch(code) ? code : null;
}

Uri lienCatalogueEditeurPublic(String partageId) {
  if (!_identifiantUuid.hasMatch(partageId) &&
      !_codeLienPublic.hasMatch(partageId)) {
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
  return _identifiantUuid.hasMatch(segments.last) ||
          _codeLienPublic.hasMatch(segments.last)
      ? segments.last
      : null;
}

String? lireJetonRecuPublic(Uri uri) {
  if (uri.hasAuthority && (uri.scheme != 'https' || uri.host != _hotePartage)) {
    return null;
  }
  final segments = uri.pathSegments;
  if (segments.length != 2 || segments.first != 'recu') return null;
  return _identifiantLienPublicValide(segments.last) ? segments.last : null;
}

enum TypeLienPartage { commande, depense, simulation, bonFournisseur }

String _cheminPartage(TypeLienPartage type) => switch (type) {
  TypeLienPartage.bonFournisseur => 'bon-fournisseur',
  _ => type.name,
};

Uri lienPartage(TypeLienPartage type, String id) {
  if (!_identifiantPartageValide(id)) {
    throw const FormatException('Identifiant de partage invalide.');
  }
  return Uri.https(_hotePartage, '/${_cheminPartage(type)}/$id');
}

({TypeLienPartage type, String id})? lireLienPartage(Uri uri) {
  if (uri.hasAuthority && (uri.scheme != 'https' || uri.host != _hotePartage)) {
    return null;
  }
  final segments = uri.pathSegments;
  if (segments.length != 2 || !_identifiantPartageValide(segments.last)) {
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
