# Disparition des formulaires à l’ouverture du clavier Android

## Cause racine

Le cadre commun `CadreNavigation` contient le premier `Scaffold`, l’en-tête du profil et un navigateur interne. Les formulaires ouverts dans ce navigateur ont leur propre `Scaffold` et leur propre en-tête. Android transmet la hauteur du clavier à Flutter avec `adjustResize`. Le premier `Scaffold` réserve cette hauteur puis retire `viewInsets.bottom` du `MediaQuery` transmis à son corps.

Depuis l’ajout du menu latéral fixe, le cadre recopiait dans le navigateur le `MediaQuery` lu **au-dessus** du premier `Scaffold`, sur mobile comme sur ordinateur. Cette copie rétablissait la hauteur du clavier. Le `Scaffold` du formulaire déduisait donc une deuxième fois la même hauteur, et pouvait ramener la zone de défilement à zéro. Le focus, le formulaire et ses contrôleurs restaient présents dans l’arbre Flutter. Les deux en-têtes pouvaient encore être peints, et une poignée de texte superposée pouvait rester visible.

Sur Android natif, les éléments pertinents sont l’arbre de widgets, les positions et clips des `RenderObject` et les nœuds d’accessibilité. La recherche de styles DOM suit le chemin web. Le manifeste Android utilise déjà `adjustResize`, `MainActivity` ne modifie pas les marges du clavier et le projet web ne définit pas de gestion personnalisée du `visualViewport`. Les seuils `1000`, `768` et `600` contrôlent des dispositions en fonction de la largeur. Le problème a été reproduit à largeur constante. Le style compact de l’éditeur publicitaire s’appuie sur l’état du clavier pour répartir l’espace entre le formulaire, les articles et les actions.

## Historique Git

| Commit | Effet |
| --- | --- |
| `07f373cf` · 25 décembre 2026 | Introduit la régression en recopiant le `MediaQuery` complet pour tenir compte de la largeur du menu fixe. |
| `18090470` · 26 décembre | Réorganise le cadre et le navigateur imbriqué en conservant cette copie. |
| `b22fd659` · 27 décembre | Ajoute des compensations locales aux formulaires de vente et d’achat. Le redimensionnement explicite correspond au comportement par défaut de `Scaffold`. Le remplissage sous le formulaire ne peut pas agrandir une zone de défilement déjà réduite à zéro. |
| `07f8bb77` · 28 décembre | Ajoute un déplacement automatique du champ actif avec `Scrollable.ensureVisible`. Ce déplacement peut corriger une position de défilement dans une zone existante. Il ne modifie pas les contraintes du parent. |
| `4f144794` · 29 décembre | Retire ce déplacement global et le remplissage supplémentaire des ventes. Le double retrait reste dans le cadre partagé. Les tests précédents ouvraient notamment les ventes et l’éditeur publicitaire en dehors du cadre. |

Les déplacements conservés dans la simulation et les commandes fournisseur servent notamment à ramener l’utilisateur à un élément de l’historique ou à une ligne scannée. La fenêtre modale de recherche fournisseur conserve son propre ajustement. Ces usages sont indépendants du focus automatique retiré en `4f144794`.

## Correctif

- `lib/cadre_navigation.dart` lit le `MediaQuery` transmis au corps du premier `Scaffold`. Il continue d’ajuster la largeur disponible de 260 pixels logiques lorsque le menu est fixe. Les pages peuvent observer l’ouverture du clavier sans réintroduire sa hauteur dans leurs contraintes.
- `lib/commandes_fournisseur.dart` retire la marge de bas de page temporaire qui ajoutait la hauteur du clavier une fois de plus à la liste du nouveau bon.
- `lib/publicites.dart` conserve la disposition compacte existante de l’éditeur, y compris dans le cadre, en utilisant le signal d’ouverture du clavier transmis séparément.
- `test/cadre_clavier_test.dart` reproduit la régression à deux largeurs et vérifie le viewport, le menu latéral, la visibilité du champ et la conservation du texte à la fermeture du clavier.
- `test/clavier_formulaires_test.dart` et `test/support/formulaires_clavier.dart` ouvrent les formulaires réels dans le cadre commun avec des données fictives et un client HTTP de test.

## Mesures du cadre Flutter

Le test comparatif fixe la fenêtre à 800 pixels logiques de haut, la marge système supérieure à 24 et le clavier à 360. Le navigateur occupe `y = 80…440` avec le clavier ouvert, avec et sans correctif. Les mesures sont identiques à 412 et 1 200 pixels de large, avec un décalage horizontal de 260 pour le menu fixe.

| Mesure verticale | Avant correction | Après correction |
| --- | ---: | ---: |
| Hauteur du clavier dans le `MediaQuery` de la page | 360 | 0 |
| Zone défilante sans clavier | `160…800` | `136…800` |
| Zone défilante avec clavier | `160…160` | `136…440` |
| Hauteur de la zone défilante avec clavier | 0 | 304 |

Le champ existe dans les deux arbres. Avant correction, il dépasse le clip d’un viewport de hauteur nulle. Après correction, le champ est visible et reçoit les interactions. L’écart de 24 au-dessus du contenu vient de la marge système supérieure qui était comptée de nouveau par le second en-tête. La suppression de ce doublon ne modifie ni les styles des composants ni leur hauteur propre.

Références techniques [Scaffold.resizeToAvoidBottomInset](https://api.flutter.dev/flutter/material/Scaffold/resizeToAvoidBottomInset.html), [MediaQueryData.viewInsets](https://api.flutter.dev/flutter/widgets/MediaQueryData/viewInsets.html), [gestion du clavier Android](https://developer.android.com/develop/ui/views/layout/sw-keyboard).

## Tests

Les deux scénarios du cadre passent pour mobile et menu fixe. Les cinq formulaires suivants passent aussi dans le cadre réel avec un clavier simulé à 360 pixels et avec la saisie conservée après fermeture du clavier.

| Formulaire | Résultat |
| --- | --- |
| Nouveau bon fournisseur | Réussi |
| Nouvelle commande de vente | Réussi |
| Modification d’une commande de vente | Réussi |
| Modification d’une publicité, écran « Modifier » des captures | Réussi |
| Simulation d’objectif | Réussi |

La suite globale a terminé avec 724 tests réussis, 190 échecs et 19 tests ignorés. Les tests de clavier font partie des tests réussis. Des échecs existent aussi dans la copie utilisant le cadre Git d’origine, y compris un échec d’accès aux modules et plusieurs tests d’articles. Ces échecs ne sont pas comptés comme une validation globale verte.

## Vérification réelle sur Android

Une application de diagnostic distincte a été installée sur le Samsung SM-S916U1 (Android 17, 1 080 × 2 340 pixels, densité 450 dpi, soit 432 × 832 pixels logiques). Son identifiant était `com.divinallc.divina_shopping.diagnostic`; elle n’a pas remplacé l’application DIVINA et utilisait des données synthétiques ainsi qu’un client HTTP fictif. L’application de diagnostic a été désinstallée après la mesure.

Le clavier Samsung était réellement ouvert dans les dix passages (`dumpsys input_method` indiquait `mInputShown=true`) et mesurait 358 pixels logiques. La mesure de chaque formulaire est reproduite ci-dessous; le premier nombre est la hauteur du viewport défilant avec l’ancien cadre, le second avec le cadre corrigé.

| Formulaire | Ancien cadre | Cadre corrigé |
| --- | ---: | ---: |
| Nouveau bon fournisseur | 0 | 328 |
| Nouvelle commande de vente | 0 | 304 |
| Modification d’une commande de vente | 0 | 304 |
| Modification d’une publicité | 0 | 102 |
| Simulation d’objectif | 0 | 328 |

Dans les cinq formulaires corrigés, `insetPage=0` malgré les 358 pixels de clavier natif. Le champ gardait le focus et la saisie de test apparaissait dans les traces; les commandes de vente et la publicité affichaient aussi la valeur après fermeture du clavier. Sur la simulation, le contenu est de nouveau peint au-dessus du clavier. La comparaison réelle confirme donc le défaut et le correctif sur les cinq écrans, pas uniquement en compilation ou dans un viewport simulé.
