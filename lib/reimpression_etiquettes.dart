import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'app.dart';
import 'article_image.dart';
import 'notifications_employes.dart';
import 'supabase_service.dart';

class ReimpressionEtiquettesPage extends StatefulWidget {
  const ReimpressionEtiquettesPage({super.key, required this.role});

  final String role;

  @override
  State<ReimpressionEtiquettesPage> createState() =>
      _ReimpressionEtiquettesPageState();
}

class _ReimpressionEtiquettesPageState
    extends State<ReimpressionEtiquettesPage> {
  List<Map<String, dynamic>> demandes = [];
  List<Employe> gestionnaires = [];
  bool chargement = true;
  String? erreur;
  String? impressionEnCours;

  bool get _proprietaire => widget.role == 'PROPRIETAIRE';

  @override
  void initState() {
    super.initState();
    _charger();
  }

  Future<void> _charger() async {
    setState(() {
      chargement = true;
      erreur = null;
    });
    try {
      final liste = await Supa.getDemandesReimpressionEtiquette();
      final employes = _proprietaire ? await Supa.getEmployes() : <Employe>[];
      if (!mounted) return;
      setState(() {
        demandes = liste;
        gestionnaires = employes
            .where((e) => e.actif && e.role == 'GESTIONNAIRE')
            .toList();
        chargement = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        erreur = error.toString();
        chargement = false;
      });
    }
  }

  Future<String?> _choisirGestionnaire() async {
    if (gestionnaires.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Aucun gestionnaire actif à affecter.')),
      );
      return null;
    }
    return showDialog<String>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: const Text('Choisir le gestionnaire'),
        children: [
          for (final gestionnaire in gestionnaires)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialogContext, gestionnaire.id),
              child: Text('${gestionnaire.prenom} ${gestionnaire.nom}'),
            ),
        ],
      ),
    );
  }

  Future<void> _demander(Produit produit) async {
    final destinataire = _proprietaire ? await _choisirGestionnaire() : null;
    if (_proprietaire && destinataire == null) return;
    try {
      final demande = await Supa.demanderReimpressionEtiquette(
        code: produit.code,
        destinataireId: destinataire,
      );
      if (!mounted) return;
      if (_proprietaire) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Demande de réimpression ${demande['id']} envoyée au gestionnaire.',
            ),
          ),
        );
        await _charger();
        return;
      }
      await _imprimer(
        code: produit.code,
        nom: produit.nom,
        demandeId: demande['id'].toString(),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Impossible de demander l’impression : $error')),
      );
    }
  }

  Future<Uint8List> _genererEtiquette(String nom, String code) async {
    final document = pw.Document();
    document.addPage(
      pw.Page(
        pageFormat: const PdfPageFormat(
          60 * PdfPageFormat.mm,
          40 * PdfPageFormat.mm,
        ),
        build: (_) => pw.Center(
          child: pw.Column(
            mainAxisAlignment: pw.MainAxisAlignment.center,
            children: [
              pw.Text(
                nom,
                textAlign: pw.TextAlign.center,
                style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
              ),
              pw.SizedBox(height: 4),
              pw.BarcodeWidget(
                barcode: pw.Barcode.code128(),
                data: code,
                width: 48 * PdfPageFormat.mm,
                height: 18 * PdfPageFormat.mm,
              ),
              pw.Text(code),
            ],
          ),
        ),
      ),
    );
    return document.save();
  }

  Future<void> _imprimer({
    required String code,
    required String nom,
    required String demandeId,
  }) async {
    setState(() => impressionEnCours = demandeId);
    try {
      final pdf = await _genererEtiquette(nom, code);
      await Printing.layoutPdf(
        name: 'etiquette-$code.pdf',
        onLayout: (_) async => pdf,
      );
      await Supa.terminerDemandeReimpression(demandeId);
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Étiquette réimprimée.')));
      await _charger();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Impossible d’imprimer l’étiquette : $error')),
      );
    } finally {
      if (mounted) setState(() => impressionEnCours = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final demandesAImprimer = demandes
        .where((demande) => demande['statut'] == 'A_IMPRIMER')
        .toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Réimprimer étiquette'),
        backgroundColor: bleuNuit,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            tooltip: 'Notifications de codes-barres',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => NotificationsEmployePage(role: widget.role),
              ),
            ),
            icon: const Icon(Icons.notifications_outlined),
          ),
        ],
      ),
      body: chargement
          ? const Center(child: CircularProgressIndicator())
          : erreur != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text('Impossible de charger les articles : $erreur'),
              ),
            )
          : RefreshIndicator(
              onRefresh: _charger,
              child: ListView(
                padding: const EdgeInsets.all(12),
                children: [
                  if (demandesAImprimer.isNotEmpty) ...[
                    const Padding(
                      padding: EdgeInsets.all(8),
                      child: Text(
                        'DEMANDES À IMPRIMER',
                        style: TextStyle(fontWeight: FontWeight.w900),
                      ),
                    ),
                    SizedBox(
                      height: demandesAImprimer.length > 10 ? 620 : null,
                      child: Scrollbar(
                        thumbVisibility: demandesAImprimer.length > 10,
                        child: ListView.builder(
                          shrinkWrap: demandesAImprimer.length <= 10,
                          physics: demandesAImprimer.length > 10
                              ? const ClampingScrollPhysics()
                              : const NeverScrollableScrollPhysics(),
                          itemCount: demandesAImprimer.length,
                          itemBuilder: (context, index) {
                            final demande = demandesAImprimer[index];
                            final id = demande['id'].toString();
                            return Card(
                              child: ListTile(
                                leading: ArticleImage(
                                  chemin: demande['image_url']?.toString(),
                                ),
                                title: Text(demande['produit'].toString()),
                                subtitle: Text(
                                  'Code-barres : ${demande['code']}',
                                ),
                                trailing: _proprietaire
                                    ? const Text('En attente')
                                    : IconButton(
                                        tooltip: 'Imprimer',
                                        onPressed: impressionEnCours == null
                                            ? () => _imprimer(
                                                code: demande['code']
                                                    .toString(),
                                                nom: demande['produit']
                                                    .toString(),
                                                demandeId: id,
                                              )
                                            : null,
                                        icon: impressionEnCours == id
                                            ? const CircularProgressIndicator()
                                            : const Icon(Icons.print),
                                      ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ],
                  const Padding(
                    padding: EdgeInsets.all(8),
                    child: Text(
                      'ARTICLES EN STOCK',
                      style: TextStyle(fontWeight: FontWeight.w900),
                    ),
                  ),
                  if (Donnees.produits.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'Aucun article disponible.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  SizedBox(
                    height: Donnees.produits.length > 10 ? 620 : null,
                    child: Scrollbar(
                      thumbVisibility: Donnees.produits.length > 10,
                      child: ListView.builder(
                        shrinkWrap: Donnees.produits.length <= 10,
                        physics: Donnees.produits.length > 10
                            ? const ClampingScrollPhysics()
                            : const NeverScrollableScrollPhysics(),
                        itemCount: Donnees.produits.length,
                        itemBuilder: (context, index) {
                          final produit = Donnees.produits[index];
                          return Card(
                            child: ListTile(
                              leading: ArticleImage(chemin: produit.imageUrl),
                              title: Text(produit.nom),
                              subtitle: Text('Code-barres : ${produit.code}'),
                              trailing: FilledButton.tonal(
                                onPressed: () => _demander(produit),
                                child: Text(
                                  _proprietaire ? 'DEMANDER' : 'RÉIMPRIMER',
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}
