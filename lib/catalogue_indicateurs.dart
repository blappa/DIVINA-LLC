import 'package:flutter/material.dart';

const _bordeaux = Color(0xFF9F2034);
const _encre = Color(0xFF202637);

class IndicateursCatalogue extends StatelessWidget {
  const IndicateursCatalogue({
    super.key,
    required this.total,
    required this.modifies,
    required this.tempsRestant,
  }) : assert(total >= 0),
       assert(modifies >= 0 && modifies <= total);

  final int total;
  final int modifies;
  final String tempsRestant;

  @override
  Widget build(BuildContext context) {
    final progression = total == 0 ? 0.0 : modifies / total;
    final restants = total - modifies;
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 650;
        final padding = compact ? 12.0 : 22.0;
        final ecart = compact ? 10.0 : 16.0;
        final tailleTitre = compact ? 12.0 : 17.0;
        final tailleTexte = compact ? 11.0 : 13.0;

        Widget entete(String titre, IconData icone, {bool inverse = false}) =>
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: EdgeInsets.all(compact ? 5 : 8),
                  decoration: BoxDecoration(
                    color: inverse ? Colors.white : _bordeaux,
                    borderRadius: BorderRadius.circular(compact ? 8 : 11),
                  ),
                  child: Icon(
                    icone,
                    size: compact ? 17 : 23,
                    color: inverse ? _bordeaux : Colors.white,
                  ),
                ),
                SizedBox(width: compact ? 7 : 11),
                Expanded(
                  child: Text(
                    titre,
                    softWrap: true,
                    style: TextStyle(
                      color: inverse ? Colors.white : _encre,
                      fontSize: tailleTitre,
                      fontWeight: FontWeight.w800,
                      height: 1.25,
                    ),
                  ),
                ),
              ],
            );

        Widget compteur(
          int nombre,
          String libelle,
          IconData icone,
          Color couleur,
        ) => Row(
          children: [
            Icon(icone, size: compact ? 15 : 18, color: couleur),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                '$nombre $libelle',
                softWrap: true,
                style: TextStyle(
                  color: couleur,
                  fontSize: compact ? 12 : 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        );

        final compteurModifies = compteur(
          modifies,
          modifies == 1 ? 'modifié' : 'modifiés',
          Icons.check_circle_outline,
          const Color(0xFF16824A),
        );
        final compteurRestants = compteur(
          restants,
          restants == 1 ? 'restant' : 'restants',
          Icons.radio_button_unchecked,
          _bordeaux,
        );

        return IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Container(
                  key: const ValueKey('catalogue-statistiques'),
                  padding: EdgeInsets.all(padding),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    border: Border.all(color: const Color(0xFFE5D8DD)),
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x0B4F1325),
                        blurRadius: 12,
                        offset: Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      entete(
                        'Articles du catalogue',
                        Icons.inventory_2_outlined,
                      ),
                      SizedBox(height: compact ? 12 : 18),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          '$total',
                          style: TextStyle(
                            color: _bordeaux,
                            fontSize: compact ? 38 : 58,
                            height: 1.05,
                            fontWeight: FontWeight.w800,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        total == 1 ? 'article au total' : 'articles au total',
                        style: TextStyle(
                          color: const Color(0xFF697386),
                          fontSize: tailleTexte,
                        ),
                      ),
                      SizedBox(height: compact ? 14 : 20),
                      if (compact)
                        Column(
                          children: [
                            compteurModifies,
                            const SizedBox(height: 9),
                            compteurRestants,
                          ],
                        )
                      else
                        Row(
                          children: [
                            Expanded(child: compteurModifies),
                            const SizedBox(width: 12),
                            Expanded(child: compteurRestants),
                          ],
                        ),
                      SizedBox(height: compact ? 14 : 20),
                      Row(
                        children: [
                          Expanded(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: LinearProgressIndicator(
                                value: progression,
                                minHeight: compact ? 7 : 9,
                                color: _bordeaux,
                                backgroundColor: const Color(0xFFE9E6EC),
                                semanticsLabel: 'Articles modifiés',
                                semanticsValue:
                                    '${(progression * 100).round()} %',
                              ),
                            ),
                          ),
                          const SizedBox(width: 7),
                          Text(
                            '${(progression * 100).round()} %',
                            style: TextStyle(
                              color: _encre,
                              fontSize: tailleTexte,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              SizedBox(width: ecart),
              Expanded(
                child: Container(
                  key: const ValueKey('catalogue-compte-a-rebours'),
                  padding: EdgeInsets.all(padding),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Color(0xFFAF2943), Color(0xFF7C1029)],
                    ),
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x189F2034),
                        blurRadius: 12,
                        offset: Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      entete('Temps restant', Icons.schedule, inverse: true),
                      SizedBox(height: compact ? 16 : 22),
                      Semantics(
                        label: 'Temps restant avant expiration',
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: IntrinsicWidth(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(
                                  tempsRestant,
                                  maxLines: 1,
                                  softWrap: false,
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: compact ? 34 : 72,
                                    height: 1.1,
                                    fontWeight: FontWeight.w800,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 5),
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceAround,
                                  children: [
                                    for (final unite in ['h', 'min', 's'])
                                      Text(
                                        unite,
                                        style: TextStyle(
                                          color: const Color(0xFFF8E7EC),
                                          fontSize: tailleTexte,
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      SizedBox(height: compact ? 18 : 28),
                      Text(
                        '24 h après la dernière activité',
                        textAlign: TextAlign.center,
                        softWrap: true,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: tailleTexte,
                          height: 1.4,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        'Heure du Cameroun',
                        textAlign: TextAlign.center,
                        softWrap: true,
                        style: TextStyle(
                          color: const Color(0xFFF8E7EC),
                          fontSize: tailleTexte,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
