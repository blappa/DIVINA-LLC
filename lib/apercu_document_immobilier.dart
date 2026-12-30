import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:printing/printing.dart';

class ApercuDocumentImmobilier extends StatefulWidget {
  const ApercuDocumentImmobilier({
    super.key,
    required this.chemin,
    required this.charger,
    this.proposerPleinEcran = true,
  });

  final String chemin;
  final Future<Uint8List> Function() charger;
  final bool proposerPleinEcran;

  static Future<void> ouvrir(
    BuildContext context, {
    required String chemin,
    required Future<Uint8List> Function() charger,
  }) => _ouvrirPleinEcran(
    context,
    ApercuDocumentImmobilier(
      chemin: chemin,
      charger: charger,
      proposerPleinEcran: false,
    ),
  );

  @override
  State<ApercuDocumentImmobilier> createState() =>
      _ApercuDocumentImmobilierState();
}

class _ApercuDocumentImmobilierState extends State<ApercuDocumentImmobilier> {
  late Future<Uint8List> _contenu;

  @override
  void initState() {
    super.initState();
    _contenu = widget.charger();
  }

  @override
  void didUpdateWidget(covariant ApercuDocumentImmobilier oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chemin != widget.chemin) _contenu = widget.charger();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
    future: _contenu,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Document impossible à charger.'),
              TextButton.icon(
                onPressed: () => setState(() => _contenu = widget.charger()),
                icon: const Icon(Icons.refresh),
                label: const Text('Réessayer'),
              ),
            ],
          ),
        );
      }
      if (!snapshot.hasData) {
        return const Center(child: CircularProgressIndicator());
      }
      final contenu = snapshot.data!;
      final extension = (Uri.tryParse(widget.chemin)?.path ?? widget.chemin)
          .split('.')
          .last
          .toLowerCase();
      if (const {
        'png',
        'jpg',
        'jpeg',
        'webp',
        'gif',
        'bmp',
      }.contains(extension)) {
        return _PagesDocumentZoomables(
          pages: [MemoryImage(contenu)],
          proposerPleinEcran: widget.proposerPleinEcran,
        );
      }
      return PdfPreview.builder(
        build: (_) async => contenu,
        allowPrinting: false,
        allowSharing: false,
        canChangeOrientation: false,
        canChangePageFormat: false,
        canDebug: false,
        dynamicLayout: false,
        useActions: false,
        dpi: 180,
        onError: (_, _) =>
            const Center(child: Text('PDF impossible à afficher.')),
        pagesBuilder: (context, pages) => _PagesDocumentZoomables(
          pages: pages.map((page) => page.image).toList(growable: false),
          proposerPleinEcran: widget.proposerPleinEcran,
        ),
      );
    },
  );
}

Future<void> _ouvrirPleinEcran(BuildContext context, Widget contenu) async {
  await showDialog<void>(
    context: context,
    useSafeArea: false,
    builder: (dialogContext) => Dialog.fullscreen(
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 16, right: 4),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Document · lecture seule',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Fermer le document',
                    onPressed: () => Navigator.pop(dialogContext),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            Expanded(child: contenu),
          ],
        ),
      ),
    ),
  );
}

class _PagesDocumentZoomables extends StatefulWidget {
  const _PagesDocumentZoomables({
    required this.pages,
    required this.proposerPleinEcran,
    this.pageInitiale = 0,
  });

  final List<ImageProvider> pages;
  final bool proposerPleinEcran;
  final int pageInitiale;

  @override
  State<_PagesDocumentZoomables> createState() =>
      _PagesDocumentZoomablesState();
}

class _PagesDocumentZoomablesState extends State<_PagesDocumentZoomables> {
  final _transformation = TransformationController();
  Size _tailleVue = Size.zero;
  Offset _pointDoubleTap = Offset.zero;
  late int _page;

  @override
  void initState() {
    super.initState();
    _page = widget.pageInitiale;
  }

  @override
  void didUpdateWidget(covariant _PagesDocumentZoomables oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_page >= widget.pages.length) {
      _page = 0;
      _transformation.value = Matrix4.identity();
    }
  }

  @override
  void dispose() {
    _transformation.dispose();
    super.dispose();
  }

  void _zoomer(double facteur, {Offset? point}) {
    final echelle = (_transformation.value.getMaxScaleOnAxis() * facteur)
        .clamp(1.0, 8.0)
        .toDouble();
    if (echelle == 1) {
      _transformation.value = Matrix4.identity();
      return;
    }
    final centre = point ?? _tailleVue.center(Offset.zero);
    final origine = _transformation.toScene(centre);
    _transformation.value = Matrix4.diagonal3Values(echelle, echelle, 1)
      ..setTranslationRaw(
        (centre.dx - origine.dx * echelle)
            .clamp(_tailleVue.width * (1 - echelle), 0.0)
            .toDouble(),
        (centre.dy - origine.dy * echelle)
            .clamp(_tailleVue.height * (1 - echelle), 0.0)
            .toDouble(),
        0,
      );
  }

  void _changerPage(int page) {
    if (page < 0 || page >= widget.pages.length) return;
    setState(() => _page = page);
    _transformation.value = Matrix4.identity();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.pages.isEmpty) {
      return const Center(child: Text('Aucune page à afficher.'));
    }
    return ColoredBox(
      color: const Color(0xFFF1F5F9),
      child: Column(
        children: [
          ValueListenableBuilder<Matrix4>(
            valueListenable: _transformation,
            builder: (context, transformation, _) {
              final echelle = transformation.getMaxScaleOnAxis();
              return Wrap(
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  IconButton(
                    tooltip: 'Réduire le zoom',
                    visualDensity: VisualDensity.compact,
                    onPressed: echelle > 1 ? () => _zoomer(1 / 1.25) : null,
                    icon: const Icon(Icons.zoom_out),
                  ),
                  Text('${(echelle * 100).round()} %'),
                  IconButton(
                    tooltip: 'Agrandir le document',
                    visualDensity: VisualDensity.compact,
                    onPressed: echelle < 8 ? () => _zoomer(1.25) : null,
                    icon: const Icon(Icons.zoom_in),
                  ),
                  IconButton(
                    tooltip: 'Adapter à l’écran',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _transformation.value = Matrix4.identity(),
                    icon: const Icon(Icons.fit_screen_outlined),
                  ),
                  if (widget.proposerPleinEcran)
                    IconButton(
                      tooltip: 'Afficher en plein écran',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => _ouvrirPleinEcran(
                        context,
                        _PagesDocumentZoomables(
                          pages: widget.pages,
                          pageInitiale: _page,
                          proposerPleinEcran: false,
                        ),
                      ),
                      icon: const Icon(Icons.fullscreen),
                    ),
                ],
              );
            },
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                _tailleVue = constraints.biggest;
                return GestureDetector(
                  onDoubleTapDown: (details) {
                    _pointDoubleTap = details.localPosition;
                  },
                  onDoubleTap: () {
                    final echelle = _transformation.value.getMaxScaleOnAxis();
                    _zoomer(
                      echelle > 1 ? 1 / echelle : 2,
                      point: _pointDoubleTap,
                    );
                  },
                  child: InteractiveViewer(
                    transformationController: _transformation,
                    minScale: 1,
                    maxScale: 8,
                    trackpadScrollCausesScale: true,
                    child: SizedBox.expand(
                      child: Image(
                        image: widget.pages[_page],
                        fit: BoxFit.contain,
                        filterQuality: FilterQuality.high,
                        errorBuilder: (_, _, _) => const Center(
                          child: Text('Image impossible à afficher.'),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          if (widget.pages.length > 1)
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  tooltip: 'Page précédente',
                  visualDensity: VisualDensity.compact,
                  onPressed: _page > 0 ? () => _changerPage(_page - 1) : null,
                  icon: const Icon(Icons.chevron_left),
                ),
                Text('Page ${_page + 1} / ${widget.pages.length}'),
                IconButton(
                  tooltip: 'Page suivante',
                  visualDensity: VisualDensity.compact,
                  onPressed: _page + 1 < widget.pages.length
                      ? () => _changerPage(_page + 1)
                      : null,
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
