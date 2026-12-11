import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import '../constants/app_colors.dart';

/// Permite rolar barras horizontais usando a rodinha vertical do mouse no Windows/Web,
/// além do gesto normal de arrastar ou toque no Android.
///
/// Na versão Web (usada no Windows 7), exibe automaticamente setas manuais na esquerda
/// e na direita sempre que o conteúdo ultrapassar a largura visível da barra, além de
/// habilitar arraste com o mouse como alternativa.
class HorizontalWheelScroll extends StatefulWidget {
  final ScrollController? controller;
  final Widget Function(BuildContext context, ScrollController controller) builder;
  final bool showArrowsOnWeb;
  @visibleForTesting
  final bool forceShowArrows;

  const HorizontalWheelScroll({
    super.key,
    this.controller,
    required this.builder,
    this.showArrowsOnWeb = true,
    this.forceShowArrows = false,
  });

  @override
  State<HorizontalWheelScroll> createState() => _HorizontalWheelScrollState();
}

class _HorizontalWheelScrollState extends State<HorizontalWheelScroll> {
  ScrollController? _internalController;
  bool _hasOverflow = false;
  bool _canScrollLeft = false;
  bool _canScrollRight = false;
  double? _lastMaxWidth;
  bool _metricsScheduled = false;

  ScrollController get _effectiveController =>
      widget.controller ?? (_internalController ??= ScrollController());

  bool get _arrowsEnabled => widget.forceShowArrows || (kIsWeb && widget.showArrowsOnWeb);

  @override
  void initState() {
    super.initState();
    _effectiveController.addListener(_updateScrollState);
    _scheduleMetricsCheck();
  }

  @override
  void didUpdateWidget(covariant HorizontalWheelScroll oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      (oldWidget.controller ?? _internalController)?.removeListener(_updateScrollState);
      _effectiveController.addListener(_updateScrollState);
    }
    _scheduleMetricsCheck();
  }

  @override
  void dispose() {
    _effectiveController.removeListener(_updateScrollState);
    _internalController?.dispose();
    super.dispose();
  }

  void _scheduleMetricsCheck() {
    if (!_arrowsEnabled || _metricsScheduled) return;
    _metricsScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _metricsScheduled = false;
      if (mounted) _updateScrollState();
    });
  }

  void _updateScrollState() {
    if (!_arrowsEnabled || !mounted) return;
    final controller = _effectiveController;
    if (!controller.hasClients) return;
    final position = controller.position;
    if (!position.hasContentDimensions || !position.hasViewportDimension) return;

    final maxExtent = position.maxScrollExtent;
    final minExtent = position.minScrollExtent;
    final offset = position.pixels;

    final hasOverflow = (maxExtent - minExtent) > 1.5;
    final canLeft = hasOverflow && offset > (minExtent + 1.5);
    final canRight = hasOverflow && offset < (maxExtent - 1.5);

    if (hasOverflow != _hasOverflow ||
        canLeft != _canScrollLeft ||
        canRight != _canScrollRight) {
      setState(() {
        _hasOverflow = hasOverflow;
        _canScrollLeft = canLeft;
        _canScrollRight = canRight;
      });
    }
  }

  void _scrollByDirection(int direction) {
    final controller = _effectiveController;
    if (!controller.hasClients) return;
    final position = controller.position;
    if (!position.hasContentDimensions || !position.hasViewportDimension) return;

    final step = (position.viewportDimension * 0.65).clamp(160.0, 320.0);
    final target = (controller.offset + (step * direction))
        .clamp(position.minScrollExtent, position.maxScrollExtent);

    if ((target - controller.offset).abs() < 0.5) return;
    controller.animateTo(
      target,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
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

  Widget _buildArrowButton({
    required IconData icon,
    required String tooltip,
    required bool enabled,
    required VoidCallback onPressed,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Tooltip(
        message: tooltip,
        child: Material(
          color: enabled ? Colors.white : AppColors.background,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(
              color: enabled ? AppColors.primary.withValues(alpha: 0.45) : AppColors.border,
            ),
          ),
          elevation: enabled ? 1 : 0,
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: enabled ? onPressed : null,
            child: SizedBox(
              width: 28,
              height: 32,
              child: Icon(
                icon,
                size: 20,
                color: enabled ? AppColors.primaryDark : AppColors.textMuted.withValues(alpha: 0.45),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scrollable = Listener(
      onPointerSignal: _handlePointerSignal,
      child: _arrowsEnabled
          ? ScrollConfiguration(
              behavior: ScrollConfiguration.of(context).copyWith(
                dragDevices: const {
                  PointerDeviceKind.touch,
                  PointerDeviceKind.mouse,
                  PointerDeviceKind.trackpad,
                  PointerDeviceKind.stylus,
                  PointerDeviceKind.unknown,
                },
              ),
              child: widget.builder(context, _effectiveController),
            )
          : widget.builder(context, _effectiveController),
    );

    if (!_arrowsEnabled) {
      return scrollable;
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        if (_lastMaxWidth != constraints.maxWidth) {
          _lastMaxWidth = constraints.maxWidth;
          _scheduleMetricsCheck();
        }

        final trackedScrollable = NotificationListener<ScrollMetricsNotification>(
          onNotification: (notification) {
            _scheduleMetricsCheck();
            return false;
          },
          child: scrollable,
        );

        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            if (_hasOverflow)
              _buildArrowButton(
                icon: Icons.chevron_left_rounded,
                tooltip: 'Deslocar para a esquerda',
                enabled: _canScrollLeft,
                onPressed: () => _scrollByDirection(-1),
              ),
            Expanded(child: trackedScrollable),
            if (_hasOverflow)
              _buildArrowButton(
                icon: Icons.chevron_right_rounded,
                tooltip: 'Deslocar para a direita',
                enabled: _canScrollRight,
                onPressed: () => _scrollByDirection(1),
              ),
          ],
        );
      },
    );
  }
}
