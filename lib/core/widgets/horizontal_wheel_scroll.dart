import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// Permite rolar barras horizontais usando a rodinha vertical do mouse no Windows/Web,
/// além do gesto normal de arrastar ou toque no Android.
class HorizontalWheelScroll extends StatefulWidget {
  final ScrollController? controller;
  final Widget Function(BuildContext context, ScrollController controller) builder;

  const HorizontalWheelScroll({
    super.key,
    this.controller,
    required this.builder,
  });

  @override
  State<HorizontalWheelScroll> createState() => _HorizontalWheelScrollState();
}

class _HorizontalWheelScrollState extends State<HorizontalWheelScroll> {
  ScrollController? _internalController;

  ScrollController get _effectiveController =>
      widget.controller ?? (_internalController ??= ScrollController());

  @override
  void dispose() {
    _internalController?.dispose();
    super.dispose();
  }

  void _handlePointerSignal(PointerSignalEvent event) {
    if (event is PointerScrollEvent) {
      final controller = _effectiveController;
      if (!controller.hasClients) return;
      final position = controller.position;
      if (position.maxScrollExtent <= position.minScrollExtent) return;

      final double delta = event.scrollDelta.dy != 0
          ? event.scrollDelta.dy
          : event.scrollDelta.dx;
      if (delta == 0) return;

      final double targetOffset = (controller.offset + delta)
          .clamp(position.minScrollExtent, position.maxScrollExtent);

      if (targetOffset != controller.offset) {
        GestureBinding.instance.pointerSignalResolver.register(event, (ev) {
          if (controller.hasClients) {
            controller.jumpTo(targetOffset);
          }
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerSignal: _handlePointerSignal,
      child: widget.builder(context, _effectiveController),
    );
  }
}
