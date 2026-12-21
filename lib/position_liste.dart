import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart'
    show
        RenderAbstractViewport,
        RenderObject,
        RenderViewportBase,
        ScrollDirection;

typedef PositionElementListe = ({
  String id,
  double offset,
  double? positionRelative,
  int revision,
});

class PositionListe {
  final controller = ScrollController();
  final _cles = <String, GlobalKey>{};
  List<String> ids = [];
  int _revision = 0;

  GlobalKey cle(String id) => _cles.putIfAbsent(id, GlobalKey.new);

  bool notifierDefilement(UserScrollNotification notification) {
    if (notification.direction != ScrollDirection.idle) _revision++;
    return false;
  }

  RenderAbstractViewport _viewport(RenderObject render) {
    var viewport = RenderAbstractViewport.of(render);
    if (!controller.hasClients) return viewport;
    while (true) {
      if (viewport is RenderViewportBase &&
          identical(viewport.offset, controller.position)) {
        return viewport;
      }
      final parent = RenderAbstractViewport.maybeOf(viewport.parent);
      if (parent == null) return RenderAbstractViewport.of(render);
      viewport = parent;
    }
  }

  PositionElementListe capturer(String id) {
    final render = _cles[id]?.currentContext?.findRenderObject();
    final offset = controller.hasClients ? controller.offset : 0.0;
    return (
      id: id,
      offset: offset,
      positionRelative: render == null
          ? null
          : _viewport(render).getOffsetToReveal(render, 0).offset - offset,
      revision: ++_revision,
    );
  }

  Future<void> restaurer(PositionElementListe sauvegarde) async {
    bool disponible() =>
        controller.hasClients && sauvegarde.revision == _revision;

    await WidgetsBinding.instance.endOfFrame;
    if (!disponible()) return;
    var defilement = controller.position;
    controller.jumpTo(sauvegarde.offset.clamp(0.0, defilement.maxScrollExtent));
    await WidgetsBinding.instance.endOfFrame;
    while (disponible()) {
      final index = ids.indexOf(sauvegarde.id);
      if (index < 0 || sauvegarde.positionRelative == null) return;
      defilement = controller.position;
      final render = _cles[sauvegarde.id]?.currentContext?.findRenderObject();
      if (render != null && render.attached) {
        final destination =
            _viewport(render).getOffsetToReveal(render, 0).offset -
            sauvegarde.positionRelative!;
        controller.jumpTo(destination.clamp(0.0, defilement.maxScrollExtent));
        return;
      }
      int? indexProche;
      for (var i = 0; i < ids.length; i++) {
        if (_cles[ids[i]]?.currentContext == null) continue;
        if (indexProche == null ||
            (i - index).abs() < (indexProche - index).abs()) {
          indexProche = i;
        }
      }
      final direction = indexProche == null
          ? (defilement.pixels >= defilement.maxScrollExtent ? -1 : 1)
          : (index > indexProche ? 1 : -1);
      final prochainePosition =
          (defilement.pixels + direction * defilement.viewportDimension * 0.8)
              .clamp(0.0, defilement.maxScrollExtent);
      if (prochainePosition == defilement.pixels) return;
      controller.jumpTo(prochainePosition);
      await WidgetsBinding.instance.endOfFrame;
    }
  }

  void dispose() {
    _revision++;
    controller.dispose();
  }
}
