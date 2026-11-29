// sync_service.dart - Gestion hors ligne + synchronisation
class SyncService {
  static bool isOnline = false; // true = en ligne, false = hors ligne
  static List<Map<String, dynamic>> fileAttente = [];

  static List<Map<String, dynamic>> appareils = [
    {'nom': 'Téléphone Vendeuse', 'statut': 'à jour', 'enAttente': 0},
    {'nom': 'Téléphone Gestionnaire', 'statut': 'à jour', 'enAttente': 0},
    {'nom': 'Téléphone Propriétaire', 'statut': 'à jour', 'enAttente': 0},
  ];

  static void marquerSynchronise(Map op) {
    op['synced'] = true;
  }

  static Future<void> synchroniserMaintenant() async {
    for (var op in fileAttente) {
      op['synced'] = true;
    }
    fileAttente.clear();
    for (var a in appareils) {
      a['statut'] = 'à jour';
      a['enAttente'] = 0;
    }
  }
}