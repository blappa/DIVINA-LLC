// Widget pour afficher un calendrier mensuel avec le CA par jour
Widget _buildCalendrierMensuel(Map<DateTime, int> caParJour) {
  final premierJour = dateDebut;
  final dernierJour = dateFin;
  
  if (premierJour.month != dernierJour.month || premierJour.year != dernierJour.year) {
    // Si la période couvre plusieurs mois, afficher simplement une liste
    return _buildListePeriode(caParJour);
  }
  
  // Calendrier pour un seul mois
  final annee = premierJour.year;
  final mois = premierJour.month;
  final premierDuMois = DateTime(annee, mois, 1);
  final dernierDuMois = DateTime(annee, mois + 1, 0);
  
  final nbreJours = dernierDuMois.day;
  final joursAvant = premierDuMois.weekday - 1; // 0 = lundi
  
  return Column(
    children: [
      // En-têtes des jours
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: ['Lun', 'Mar', 'Mer', 'Jeu', 'Ven', 'Sam', 'Dim'].map((j) {
            return Expanded(
              child: Text(
                j,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                ),
              ),
            );
          }).toList(),
        ),
      ),
      // Grille des jours
      GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 7,
          childAspectRatio: 1.2,
        ),
        itemCount: joursAvant + nbreJours,
        itemBuilder: (context, index) {
          if (index < joursAvant) {
            return Container();
          }
          
          final jour = index - joursAvant + 1;
          final dateCell = DateTime(annee, mois, jour);
          final ca = caParJour[dateCell] ?? 0;
          final estAujourdhui = dateCell.year == DateTime.now().year &&
              dateCell.month == DateTime.now().month &&
              dateCell.day == DateTime.now().day;
          
          return Container(
            margin: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: ca > 0 ? bleuNuit.withOpacity(0.1) : Colors.grey.shade100,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: estAujourdhui ? dore : Colors.grey.shade300,
                width: estAujourdhui ? 2 : 1,
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    '$jour',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                      color: estAujourdhui ? dore : Colors.black,
                    ),
                  ),
                  if (ca > 0)
                    Text(
                      '${(ca / 1000).toStringAsFixed(1)}k',
                      style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: bleuNuit,
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    ],
  );
}

// Affichage en liste si période multi-mois
Widget _buildListePeriode(Map<DateTime, int> caParJour) {
  return ListView.builder(
    shrinkWrap: true,
    physics: const NeverScrollableScrollPhysics(),
    itemCount: caParJour.length,
    itemBuilder: (context, index) {
      final entries = caParJour.entries.toList();
      final jour = entries[index].key;
      final ca = entries[index].value;
      
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: ca > 0 ? Colors.blue.shade50 : Colors.grey.shade50,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: Colors.grey.shade200),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '${jour.day}/${jour.month}/${jour.year}',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              Text(
                '$ca FCFA',
                style: TextStyle(
                  fontWeight: FontWeight.w900,
                  color: ca > 0 ? bleuNuit : Colors.grey,
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
