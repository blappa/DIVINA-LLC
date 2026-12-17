import 'package:flutter/material.dart';

class ListeCinqElements extends StatefulWidget {
  const ListeCinqElements({
    super.key,
    required this.elements,
    this.nombreVisible = 5,
  }) : assert(nombreVisible > 0);

  final List<Widget> elements;
  final int nombreVisible;

  @override
  State<ListeCinqElements> createState() => _ListeCinqElementsState();
}

class _ListeCinqElementsState extends State<ListeCinqElements> {
  final _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.elements.length <= widget.nombreVisible) {
      return Column(children: widget.elements);
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Stack(
          children: [
            // Mesure les premières lignes pour conserver leur hauteur naturelle.
            Visibility(
              visible: false,
              maintainSize: true,
              maintainAnimation: true,
              maintainState: true,
              child: Column(
                children: widget.elements.take(widget.nombreVisible).toList(),
              ),
            ),
            Positioned.fill(
              child: Scrollbar(
                controller: _controller,
                thumbVisibility: true,
                child: ListView(
                  controller: _controller,
                  padding: EdgeInsets.zero,
                  children: widget.elements,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
