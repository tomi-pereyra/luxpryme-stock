import 'package:flutter/material.dart';

/// Grade responsiva multi-colunas com altura dinâmica por linha.
/// Diferente de [GridView] com `mainAxisExtent` fixo, permite que cartões com
/// muitas categorias, sub-categorias ou múltiplos estoques por setor cresçam
/// verticalmente sem jamais vazar para fora da caixa, mantendo virtualização
/// eficiente via [ListView.builder] para catálogos de 5.400+ itens.
class ResponsiveCardGrid extends StatelessWidget {
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final EdgeInsetsGeometry padding;
  final double maxCrossAxisExtent;
  final double crossAxisSpacing;
  final double mainAxisSpacing;
  final double wideBreakpoint;

  const ResponsiveCardGrid({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    this.padding = const EdgeInsets.fromLTRB(16, 12, 16, 80),
    this.maxCrossAxisExtent = 460,
    this.crossAxisSpacing = 14,
    this.mainAxisSpacing = 14,
    this.wideBreakpoint = 900,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= wideBreakpoint;
        if (!isWide) {
          return ListView.builder(
            padding: padding,
            itemCount: itemCount,
            itemBuilder: (context, index) {
              return RepaintBoundary(
                child: Padding(
                  padding: EdgeInsets.only(bottom: mainAxisSpacing - 2),
                  child: itemBuilder(context, index),
                ),
              );
            },
          );
        }

        final horizontalPadding = padding.resolve(Directionality.of(context)).horizontal;
        final usableWidth = (constraints.maxWidth - horizontalPadding).clamp(300.0, double.infinity);
        final crossAxisCount =
            ((usableWidth + crossAxisSpacing) / (maxCrossAxisExtent + crossAxisSpacing))
                .ceil()
                .clamp(2, 6);
        final rowCount = (itemCount / crossAxisCount).ceil();

        return ListView.builder(
          padding: padding,
          itemCount: rowCount,
          itemBuilder: (context, rowIndex) {
            final startIndex = rowIndex * crossAxisCount;
            return Padding(
              padding: EdgeInsets.only(bottom: mainAxisSpacing),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: List.generate(crossAxisCount, (colIndex) {
                  final itemIndex = startIndex + colIndex;
                  final rightGap = colIndex < crossAxisCount - 1 ? crossAxisSpacing : 0.0;
                  if (itemIndex >= itemCount) {
                    return Expanded(
                      child: Padding(
                        padding: EdgeInsets.only(right: rightGap),
                        child: const SizedBox.shrink(),
                      ),
                    );
                  }
                  return Expanded(
                    child: Padding(
                      padding: EdgeInsets.only(right: rightGap),
                      child: RepaintBoundary(
                        child: itemBuilder(context, itemIndex),
                      ),
                    ),
                  );
                }),
              ),
            );
          },
        );
      },
    );
  }
}
