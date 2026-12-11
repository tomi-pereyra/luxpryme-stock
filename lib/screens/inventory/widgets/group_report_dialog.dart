import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/utils/platform_io.dart';
import '../../../core/widgets/app_snackbar.dart';
import '../../../core/widgets/horizontal_wheel_scroll.dart';
import '../../../data/models/master_category_model.dart';
import '../../../data/models/product_group_model.dart';
import '../../../data/models/product_model.dart';
import '../../../data/services/inventory_service.dart';
import 'sector_report_dialog.dart';

class GroupReportItemRow {
  final ProductGroupItemModel link;
  final ProductModel product;
  final double effectiveQuantity;
  final String? categoryLabel;
  final List<String> sharedGroupNames;

  const GroupReportItemRow({
    required this.link,
    required this.product,
    required this.effectiveQuantity,
    this.categoryLabel,
    required this.sharedGroupNames,
  });
}

class GroupReportEntry {
  final ProductGroupModel group;
  final String sectorName;
  final double totalQuantity;
  final bool isBelowMin;
  final double deficit;
  final List<GroupReportItemRow> items;

  const GroupReportEntry({
    required this.group,
    required this.sectorName,
    required this.totalQuantity,
    required this.isBelowMin,
    required this.deficit,
    required this.items,
  });
}

class GroupReportDialog extends StatefulWidget {
  final String initialSectorId;
  final bool initialOnlyBelowMin;

  const GroupReportDialog({
    super.key,
    this.initialSectorId = 'todas',
    this.initialOnlyBelowMin = false,
  });

  static Future<void> show(
    BuildContext context, {
    String initialSectorId = 'todas',
    bool initialOnlyBelowMin = false,
  }) {
    return showDialog(
      context: context,
      builder: (_) => GroupReportDialog(
        initialSectorId: initialSectorId,
        initialOnlyBelowMin: initialOnlyBelowMin,
      ),
    );
  }

  /// Constrói as entradas detalhadas do relatório de grupos filtradas por setor e estoque mínimo.
  static List<GroupReportEntry> buildReportEntries({
    required List<ProductGroupModel> groups,
    required List<ProductGroupItemModel> groupItems,
    required List<ProductModel> products,
    required String sectorId,
    required bool onlyBelowMin,
  }) {
    final cleanSector = sectorId.trim().toLowerCase();
    final productById = {for (final p in products) p.id: p};
    final groupById = {for (final g in groups) g.id: g};

    final Map<String, List<ProductGroupItemModel>> linksByGroup = {};
    final Map<String, List<ProductGroupItemModel>> linksByProduct = {};
    for (final link in groupItems) {
      final grp = groupById[link.groupId];
      if (grp == null) continue;
      (linksByGroup[link.groupId] ??= []).add(link);
      (linksByProduct[link.productId] ??= []).add(link);
    }
    for (final list in linksByGroup.values) {
      list.sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    }

    final sortedGroups = List<ProductGroupModel>.from(groups)
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

    final List<GroupReportEntry> entries = [];
    for (final group in sortedGroups) {
      if (cleanSector.isNotEmpty &&
          cleanSector != 'todas' &&
          group.masterCategory.toLowerCase() != 'todas' &&
          group.masterCategory.toLowerCase() != cleanSector) {
        continue;
      }

      final links = linksByGroup[group.id] ?? const [];
      double totalQty = 0;
      final List<GroupReportItemRow> itemRows = [];
      final seenKeys = <String>{};

      for (final link in links) {
        if (!seenKeys.add(link.uniqueLinkKey)) continue;
        final prod = productById[link.productId];
        if (prod == null || prod.isArchived) continue;
        final effQty = link.effectiveQuantityFor(prod);
        totalQty += effQty;

        final sharedNames = <String>[];
        final seenShared = <String>{};
        for (final otherLink in (linksByProduct[prod.id] ?? const <ProductGroupItemModel>[])) {
          if (otherLink.groupId == group.id) continue;
          if (!link.overlapsStockWith(otherLink)) continue;
          final otherGrp = groupById[otherLink.groupId];
          if (otherGrp != null && seenShared.add(otherGrp.id)) {
            sharedNames.add(otherGrp.name);
          }
        }

        final String? categoryLabel = link.hasSpecificCategory
            ? (ProductModel.isLocalSplitKey(link.categoryKey!)
                ? ProductModel.localSplitName(link.categoryKey!)
                : InventoryService.instance.getCategoryNameById(link.categoryKey!))
            : null;

        itemRows.add(GroupReportItemRow(
          link: link,
          product: prod,
          effectiveQuantity: effQty,
          categoryLabel: categoryLabel,
          sharedGroupNames: sharedNames,
        ));
      }
      totalQty = (totalQty * 1000).roundToDouble() / 1000;

      final belowMin = group.isBelowMinStock(totalQty);
      if (onlyBelowMin && !belowMin) continue;

      final deficit = group.minQuantity > totalQty
          ? ((group.minQuantity - totalQty) * 1000).roundToDouble() / 1000
          : 0.0;
      final sectorName = group.masterCategory == 'todas'
          ? 'Todos os Setores'
          : InventoryService.instance.getMasterCategoryName(group.masterCategory);

      entries.add(GroupReportEntry(
        group: group,
        sectorName: sectorName,
        totalQuantity: totalQty,
        isBelowMin: belowMin,
        deficit: deficit,
        items: itemRows,
      ));
    }

    return entries;
  }

  @override
  State<GroupReportDialog> createState() => _GroupReportDialogState();
}

class _GroupReportDialogState extends State<GroupReportDialog> {
  late String _selectedSectorId;
  late bool _onlyBelowMin;
  bool _isExporting = false;
  bool _isPrinting = false;

  late final Stream<List<MasterCategoryModel>> _masterCategoriesStream;
  late final Stream<List<ProductGroupModel>> _groupsStream;
  late final Stream<List<ProductGroupItemModel>> _groupItemsStream;
  late final Stream<List<ProductModel>> _productsStream;

  @override
  void initState() {
    super.initState();
    _selectedSectorId = widget.initialSectorId.isEmpty ? 'todas' : widget.initialSectorId;
    _onlyBelowMin = widget.initialOnlyBelowMin;
    _masterCategoriesStream = InventoryService.instance.streamMasterCategories();
    _groupsStream = InventoryService.instance.streamProductGroups();
    _groupItemsStream = InventoryService.instance.streamProductGroupItems();
    _productsStream = InventoryService.instance.streamProducts();
  }

  String _sanitizePdfText(String input) {
    return input
        .replaceAll('–', '-')
        .replaceAll('—', '-')
        .replaceAll('“', '"')
        .replaceAll('”', '"')
        .replaceAll('’', "'")
        .replaceAll('‘', "'")
        .replaceAll('•', '-')
        .replaceAll('→', '->')
        .replaceAll(RegExp(r'[^\x20-\x7E\xA0-\xFF]'), '');
  }

  String _getSectorDisplayName(List<MasterCategoryModel> masterCats) {
    if (_selectedSectorId == 'todas') return 'Todos os Setores';
    final match = masterCats.where(
      (m) => m.id.toLowerCase() == _selectedSectorId.toLowerCase(),
    );
    return match.isNotEmpty ? match.first.name : _selectedSectorId;
  }

  String _formatItemDetailsForPdf(GroupReportItemRow row) {
    final parts = <String>[row.product.name];
    if (row.categoryLabel != null) {
      parts.add('[Categoria: ${row.categoryLabel}]');
    }
    if (row.sharedGroupNames.isNotEmpty) {
      parts.add('[Compartilhada: ${row.sharedGroupNames.join(", ")}]');
    }
    if (!row.link.hasSpecificCategory && row.product.hasCategorySplit) {
      final splits = row.product.splitCategoryKeys.map((cid) {
        final cName = ProductModel.isLocalSplitKey(cid)
            ? ProductModel.localSplitName(cid)
            : InventoryService.instance.getCategoryNameById(cid);
        final cQty = ProductModel.formatQuantity(row.product.quantityForCategory(cid));
        return '$cName: $cQty';
      }).join(' | ');
      parts.add('($splits)');
    }
    return _sanitizePdfText(parts.join(' '));
  }

  Future<({Uint8List bytes, String fileName})> _buildPdfDocument(
    List<GroupReportEntry> entries,
    String sectorName,
  ) async {
    final doc = pw.Document();
    final nowStr = DateFormat('dd/MM/yyyy HH:mm').format(DateTime.now());
    final belowMinCount = entries.where((e) => e.isBelowMin).length;
    final totalSuggestedPurchase = entries.fold<double>(
      0,
      (acc, e) => acc + e.group.suggestedPurchaseQuantity,
    );
    final reportTitle = _onlyBelowMin
        ? 'Relatório de Compra — Grupos Abaixo do Estoque Mínimo ($sectorName)'
        : 'Relatório Detalhado de Grupos ($sectorName)';

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(26),
        header: (ctx) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  _sanitizePdfText('${AppConstants.appName} v${AppConstants.appVersion}'),
                  style: pw.TextStyle(
                    fontSize: 13.5,
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColors.blue900,
                  ),
                ),
                pw.Text(
                  'Gerado em: $nowStr',
                  style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700),
                ),
              ],
            ),
            pw.SizedBox(height: 4),
            pw.Text(
              _sanitizePdfText(reportTitle),
              style: pw.TextStyle(fontSize: 11.5, fontWeight: pw.FontWeight.bold),
            ),
            pw.SizedBox(height: 2),
            pw.Text(
              _sanitizePdfText(
                'Grupos listados: ${entries.length}  |  Abaixo do mínimo: $belowMinCount  |  Compra sugerida total: ${ProductModel.formatQuantity(totalSuggestedPurchase, useThousandSeparator: true)} un',
              ),
              style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey800),
            ),
            pw.SizedBox(height: 6),
            pw.Divider(height: 1, color: PdfColors.grey400),
            pw.SizedBox(height: 6),
          ],
        ),
        footer: (ctx) => pw.Container(
          alignment: pw.Alignment.centerRight,
          margin: const pw.EdgeInsets.only(top: 8),
          child: pw.Text(
            'Página ${ctx.pageNumber} de ${ctx.pagesCount}',
            style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey600),
          ),
        ),
        build: (ctx) {
          final widgets = <pw.Widget>[];
          for (final entry in entries) {
            final g = entry.group;
            final statusText = entry.isBelowMin ? 'ABAIXO DO MÍNIMO' : 'NORMAL';
            final minStr = g.minQuantity > 0
                ? '${ProductModel.formatQuantity(g.minQuantity, useThousandSeparator: true)} un'
                : '-';
            final purchaseStr = g.suggestedPurchaseQuantity > 0
                ? '${ProductModel.formatQuantity(g.suggestedPurchaseQuantity, useThousandSeparator: true)} un'
                : '-';
            final totalStr =
                '${ProductModel.formatQuantity(entry.totalQuantity, useThousandSeparator: true)} un';

            widgets.add(
              pw.Container(
                margin: const pw.EdgeInsets.only(bottom: 12),
                decoration: pw.BoxDecoration(
                  border: pw.Border.all(
                    color: entry.isBelowMin ? PdfColors.red300 : PdfColors.grey400,
                    width: 0.7,
                  ),
                  borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
                ),
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                  children: [
                    // Cabeçalho do Grupo
                    pw.Container(
                      padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                      color: entry.isBelowMin ? PdfColors.red50 : PdfColors.blue50,
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Row(
                            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                            children: [
                              pw.Expanded(
                                child: pw.Text(
                                  _sanitizePdfText('${g.name}  (${entry.sectorName})'),
                                  style: pw.TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: pw.FontWeight.bold,
                                    color: entry.isBelowMin
                                        ? PdfColors.red900
                                        : PdfColors.blue900,
                                  ),
                                ),
                              ),
                              pw.Text(
                                _sanitizePdfText(statusText),
                                style: pw.TextStyle(
                                  fontSize: 8.5,
                                  fontWeight: pw.FontWeight.bold,
                                  color: entry.isBelowMin
                                      ? PdfColors.red800
                                      : PdfColors.green800,
                                ),
                              ),
                            ],
                          ),
                          pw.SizedBox(height: 3),
                          pw.Text(
                            _sanitizePdfText(
                              'Total no Grupo: $totalStr   |   Estoque Mínimo: $minStr   |   Qtd. Compra Sugerida: $purchaseStr'
                              '${entry.isBelowMin ? "   |   Faltam p/ mínimo: ${ProductModel.formatQuantity(entry.deficit, useThousandSeparator: true)} un" : ""}',
                            ),
                            style: pw.TextStyle(
                              fontSize: 8.8,
                              fontWeight: pw.FontWeight.bold,
                              color: PdfColors.grey900,
                            ),
                          ),
                        ],
                      ),
                    ),

                    // Tabela detalhada dos itens componentes do grupo
                    if (entry.items.isEmpty)
                      pw.Padding(
                        padding: const pw.EdgeInsets.all(6),
                        child: pw.Text(
                          'Nenhum item vinculado a este grupo.',
                          style: const pw.TextStyle(fontSize: 8.5, color: PdfColors.grey600),
                        ),
                      )
                    else
                      pw.TableHelper.fromTextArray(
                        headers: ['Estado', 'Cód. Interno', 'Item / Componente', 'Qtd. Atual']
                            .map(_sanitizePdfText)
                            .toList(),
                        data: entry.items.map((row) {
                          final code = (row.product.internalCode ?? row.product.code ?? '').trim();
                          final stage = (row.link.stageLabel ?? '-').trim();
                          return [
                            _sanitizePdfText(stage.isEmpty ? '-' : stage),
                            _sanitizePdfText(code.isEmpty ? '-' : code),
                            _formatItemDetailsForPdf(row),
                            '${ProductModel.formatQuantity(row.effectiveQuantity, useThousandSeparator: true)} ${row.product.unitSymbol}',
                          ];
                        }).toList(),
                        border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.4),
                        headerStyle: pw.TextStyle(
                          fontSize: 8.5,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColors.grey900,
                        ),
                        headerDecoration: const pw.BoxDecoration(color: PdfColors.grey200),
                        cellStyle: const pw.TextStyle(fontSize: 8.3),
                        cellPadding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 3.5),
                        columnWidths: {
                          0: const pw.FixedColumnWidth(72),
                          1: const pw.FixedColumnWidth(68),
                          2: const pw.FlexColumnWidth(4),
                          3: const pw.FixedColumnWidth(65),
                        },
                        cellAlignments: {
                          0: pw.Alignment.centerLeft,
                          1: pw.Alignment.centerLeft,
                          2: pw.Alignment.centerLeft,
                          3: pw.Alignment.centerRight,
                        },
                      ),
                  ],
                ),
              ),
            );
          }
          return widgets;
        },
      ),
    );

    final slug = InventoryService.instance.generateMasterCategorySlug(sectorName);
    final filterTag = _onlyBelowMin ? 'compra_minimo' : 'detalhado';
    final fileName =
        'relatorio_grupos_${filterTag}_${slug}_${DateFormat('yyyyMMdd_HHmm').format(DateTime.now())}.pdf';
    final bytes = await doc.save();
    return (bytes: bytes, fileName: fileName);
  }

  Future<void> _exportPdf(List<GroupReportEntry> entries, String sectorName) async {
    setState(() => _isExporting = true);
    try {
      final pdfData = await _buildPdfDocument(entries, sectorName);
      final savedPath = await SectorReportDialog.saveOrSharePdfFile(
        pdfBytes: pdfData.bytes,
        fileName: pdfData.fileName,
      );
      if (savedPath != null && mounted) {
        AppSnackBar.show(
          context,
          backgroundColor: AppColors.stockNormal,
          message: 'PDF de grupos exportado em: $savedPath',
          duration: const Duration(seconds: 4),
        );
      }
    } catch (e) {
      if (mounted) {
        AppSnackBar.show(
          context,
          backgroundColor: AppColors.stockZero,
          message: 'Erro ao exportar PDF: $e',
          duration: const Duration(seconds: 4),
        );
      }
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  Future<void> _printPdf(List<GroupReportEntry> entries, String sectorName) async {
    setState(() => _isPrinting = true);
    try {
      final pdfData = await _buildPdfDocument(entries, sectorName);
      await Printing.layoutPdf(
        name: pdfData.fileName,
        onLayout: (format) async => pdfData.bytes,
      );
    } catch (e) {
      if (mounted) {
        AppSnackBar.show(
          context,
          backgroundColor: AppColors.stockZero,
          message: 'Erro ao imprimir PDF: $e',
          duration: const Duration(seconds: 4),
        );
      }
    } finally {
      if (mounted) setState(() => _isPrinting = false);
    }
  }

  Future<void> _exportCsv(List<GroupReportEntry> entries, String sectorName) async {
    final buffer = StringBuffer('\uFEFF');
    buffer.writeln(
      'Grupo;Setor;Status;Total_Grupo;Estoque_Minimo;Qtd_Compra_Sugerida;Estado_Item;Codigo_Interno;Nome_Item;Saldo_Item;Observacao',
    );

    for (final entry in entries) {
      final g = entry.group;
      final gName = g.name.replaceAll(';', ',');
      final sName = entry.sectorName.replaceAll(';', ',');
      final status = entry.isBelowMin ? 'ABAIXO DO MINIMO' : 'NORMAL';
      final totalStr = ProductModel.formatQuantity(entry.totalQuantity);
      final minStr = ProductModel.formatQuantity(g.minQuantity);
      final buyStr = ProductModel.formatQuantity(g.suggestedPurchaseQuantity);

      if (entry.items.isEmpty) {
        buffer.writeln('$gName;$sName;$status;$totalStr;$minStr;$buyStr;-;-;Sem itens vinculados;0;');
      } else {
        for (final row in entry.items) {
          final stage = (row.link.stageLabel ?? '-').replaceAll(';', ',');
          final code = (row.product.internalCode ?? row.product.code ?? '-').trim().replaceAll(';', ',');
          final prodName = row.categoryLabel != null
              ? '${row.product.name} [Categoria: ${row.categoryLabel}]'.replaceAll(';', ',')
              : row.product.name.replaceAll(';', ',');
          final prodQty = '${ProductModel.formatQuantity(row.effectiveQuantity)} ${row.product.unitSymbol}';
          final obs = row.sharedGroupNames.isNotEmpty
              ? 'Compartilhada com: ${row.sharedGroupNames.join(", ").replaceAll(";", ",")}'
              : '';
          buffer.writeln(
            '$gName;$sName;$status;$totalStr;$minStr;$buyStr;$stage;$code;$prodName;$prodQty;$obs',
          );
        }
      }
    }

    final csvContent = buffer.toString();
    await Clipboard.setData(ClipboardData(text: csvContent));

    String? savedPath;
    if (!kIsWeb) {
      final slug = InventoryService.instance.generateMasterCategorySlug(sectorName);
      final filterTag = _onlyBelowMin ? 'compra_minimo' : 'detalhado';
      final fileName =
          'relatorio_grupos_${filterTag}_${slug}_${DateFormat('yyyyMMdd_HHmm').format(DateTime.now())}.csv';
      savedPath = await PlatformIo.saveTextToDocuments(fileName, csvContent);
    }

    if (mounted) {
      AppSnackBar.show(
        context,
        backgroundColor: AppColors.stockNormal,
        message: savedPath != null
            ? 'CSV de grupos copiado e salvo em: $savedPath'
            : 'Relatório CSV de grupos copiado para a área de transferência!',
        duration: const Duration(seconds: 3),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<MasterCategoryModel>>(
      stream: _masterCategoriesStream,
      initialData: InventoryService.instance.masterCategories,
      builder: (context, masterSnap) {
        final masterCats = masterSnap.data ?? InventoryService.instance.masterCategories;
        final sectorName = _getSectorDisplayName(masterCats);

        return StreamBuilder<List<ProductGroupModel>>(
          stream: _groupsStream,
          initialData: InventoryService.instance.currentProductGroups,
          builder: (context, groupSnap) {
            final groups = groupSnap.data ?? InventoryService.instance.currentProductGroups;

            return StreamBuilder<List<ProductGroupItemModel>>(
              stream: _groupItemsStream,
              initialData: InventoryService.instance.currentProductGroupItems,
              builder: (context, itemsSnap) {
                final groupItems =
                    itemsSnap.data ?? InventoryService.instance.currentProductGroupItems;

                return StreamBuilder<List<ProductModel>>(
                  stream: _productsStream,
                  initialData: InventoryService.instance.currentProducts,
                  builder: (context, prodSnap) {
                    final products = prodSnap.data ?? InventoryService.instance.currentProducts;

                    final allSectorEntries = GroupReportDialog.buildReportEntries(
                      groups: groups,
                      groupItems: groupItems,
                      products: products,
                      sectorId: _selectedSectorId,
                      onlyBelowMin: false,
                    );
                    final belowMinTotalCount =
                        allSectorEntries.where((e) => e.isBelowMin).length;
                    final entries = _onlyBelowMin
                        ? allSectorEntries.where((e) => e.isBelowMin).toList()
                        : allSectorEntries;
                    final sumSuggestedPurchase = entries.fold<double>(
                      0,
                      (acc, e) => acc + e.group.suggestedPurchaseQuantity,
                    );

                    return Dialog(
                      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 800, maxHeight: 780),
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              // Cabeçalho
                              Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(10),
                                    decoration: BoxDecoration(
                                      color: AppColors.primaryContainer,
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: const Icon(
                                      Icons.workspaces_outlined,
                                      color: AppColors.primary,
                                      size: 24,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Relatório Detalhado de Grupos',
                                          style: GoogleFonts.inter(
                                            fontSize: 17,
                                            fontWeight: FontWeight.w800,
                                            color: AppColors.textPrimary,
                                          ),
                                        ),
                                        Text(
                                          'Lista cada grupo com seus itens/estados, estoque mínimo e quantidade sugerida de compra',
                                          style: GoogleFonts.inter(
                                            fontSize: 12,
                                            color: AppColors.textSecondary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.close),
                                    onPressed: () => Navigator.of(context).pop(),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 14),

                              // Filtros: Setor + Abaixo do Estoque Mínimo
                              Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: AppColors.background,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: AppColors.border),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '1. Filtrar por Setor:',
                                      style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w700),
                                    ),
                                    const SizedBox(height: 8),
                                    HorizontalWheelScroll(
                                      builder: (context, scrollController) => SingleChildScrollView(
                                        controller: scrollController,
                                        scrollDirection: Axis.horizontal,
                                        child: Row(
                                          children: [
                                            Padding(
                                              padding: const EdgeInsets.only(right: 8),
                                              child: ChoiceChip(
                                                label: const Text('Todos os Setores'),
                                                selected: _selectedSectorId == 'todas',
                                                selectedColor: AppColors.primaryContainer,
                                                onSelected: (_) =>
                                                    setState(() => _selectedSectorId = 'todas'),
                                              ),
                                            ),
                                            ...masterCats.map((mc) {
                                              final sel =
                                                  _selectedSectorId.toLowerCase() == mc.id.toLowerCase();
                                              return Padding(
                                                padding: const EdgeInsets.only(right: 8),
                                                child: ChoiceChip(
                                                  avatar: Icon(
                                                    mc.icon,
                                                    size: 15,
                                                    color: sel ? mc.color : AppColors.textSecondary,
                                                  ),
                                                  label: Text(mc.name),
                                                  selected: sel,
                                                  selectedColor: mc.color.withValues(alpha: 0.16),
                                                  onSelected: (_) =>
                                                      setState(() => _selectedSectorId = mc.id),
                                                ),
                                              );
                                            }),
                                          ],
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 12),
                                    Text(
                                      '2. Filtro de Estoque / Compra:',
                                      style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w700),
                                    ),
                                    const SizedBox(height: 8),
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 6,
                                      children: [
                                        ChoiceChip(
                                          avatar: Icon(
                                            Icons.list_alt,
                                            size: 16,
                                            color: !_onlyBelowMin
                                                ? AppColors.primary
                                                : AppColors.textSecondary,
                                          ),
                                          label: Text('Todos os Grupos (${allSectorEntries.length})'),
                                          selected: !_onlyBelowMin,
                                          selectedColor: AppColors.primaryContainer,
                                          onSelected: (_) => setState(() => _onlyBelowMin = false),
                                        ),
                                        ChoiceChip(
                                          avatar: Icon(
                                            Icons.shopping_bag_outlined,
                                            size: 16,
                                            color: _onlyBelowMin
                                                ? AppColors.stockZero
                                                : const Color(0xFFD97706),
                                          ),
                                          label: Text(
                                            'Abaixo do Estoque Mínimo ($belowMinTotalCount)',
                                          ),
                                          selected: _onlyBelowMin,
                                          selectedColor: const Color(0xFFFEE2E2),
                                          labelStyle: GoogleFonts.inter(
                                            fontSize: 12,
                                            fontWeight:
                                                _onlyBelowMin ? FontWeight.w700 : FontWeight.w500,
                                            color: _onlyBelowMin
                                                ? AppColors.stockZero
                                                : AppColors.textPrimary,
                                          ),
                                          onSelected: (_) => setState(() => _onlyBelowMin = true),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 12),

                              // Barra de Resumo
                              Wrap(
                                alignment: WrapAlignment.spaceBetween,
                                spacing: 10,
                                runSpacing: 4,
                                children: [
                                  Text(
                                    '${entries.length} grupo(s) listado(s) • $belowMinTotalCount abaixo do mínimo',
                                    style: GoogleFonts.inter(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.textPrimary,
                                    ),
                                  ),
                                  Text(
                                    'Soma sugerida de compra: ${ProductModel.formatQuantity(sumSuggestedPurchase, useThousandSeparator: true)} un',
                                    style: GoogleFonts.inter(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.primary,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),

                              // Pré-visualização detalhada por grupo
                              Expanded(
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: AppColors.border),
                                  ),
                                  child: entries.isEmpty
                                      ? Center(
                                          child: Padding(
                                            padding: const EdgeInsets.all(24),
                                            child: Text(
                                              _onlyBelowMin
                                                  ? 'Nenhum grupo está abaixo do estoque mínimo neste setor.'
                                                  : 'Nenhum grupo cadastrado neste setor.',
                                              textAlign: TextAlign.center,
                                              style: GoogleFonts.inter(color: AppColors.textMuted),
                                            ),
                                          ),
                                        )
                                      : ListView.separated(
                                          padding: const EdgeInsets.all(12),
                                          itemCount: entries.length,
                                          separatorBuilder: (_, _) => const SizedBox(height: 12),
                                          itemBuilder: (context, idx) {
                                            final entry = entries[idx];
                                            final g = entry.group;
                                            final sectorColor = g.masterCategory == 'todas'
                                                ? AppColors.primary
                                                : InventoryService.instance
                                                    .getMasterCategoryById(g.masterCategory)
                                                    .color;

                                            return Container(
                                              decoration: BoxDecoration(
                                                borderRadius: BorderRadius.circular(10),
                                                border: Border.all(
                                                  color: entry.isBelowMin
                                                      ? AppColors.stockZero.withValues(alpha: 0.45)
                                                      : AppColors.border,
                                                ),
                                              ),
                                              child: Column(
                                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                                children: [
                                                  Container(
                                                    padding: const EdgeInsets.symmetric(
                                                        horizontal: 12, vertical: 9),
                                                    decoration: BoxDecoration(
                                                      color: entry.isBelowMin
                                                          ? const Color(0xFFFEF2F2)
                                                          : sectorColor.withValues(alpha: 0.08),
                                                      borderRadius: const BorderRadius.vertical(
                                                          top: Radius.circular(9)),
                                                    ),
                                                    child: Wrap(
                                                      alignment: WrapAlignment.spaceBetween,
                                                      crossAxisAlignment: WrapCrossAlignment.center,
                                                      spacing: 10,
                                                      runSpacing: 6,
                                                      children: [
                                                        Wrap(
                                                          spacing: 6,
                                                          crossAxisAlignment:
                                                              WrapCrossAlignment.center,
                                                          children: [
                                                            Text(
                                                              g.name,
                                                              style: GoogleFonts.inter(
                                                                fontSize: 13.5,
                                                                fontWeight: FontWeight.w800,
                                                                color: AppColors.textPrimary,
                                                              ),
                                                            ),
                                                            Container(
                                                              padding: const EdgeInsets.symmetric(
                                                                  horizontal: 6, vertical: 2),
                                                              decoration: BoxDecoration(
                                                                color: sectorColor.withValues(
                                                                    alpha: 0.14),
                                                                borderRadius:
                                                                    BorderRadius.circular(5),
                                                              ),
                                                              child: Text(
                                                                entry.sectorName,
                                                                style: GoogleFonts.inter(
                                                                  fontSize: 10,
                                                                  fontWeight: FontWeight.w700,
                                                                  color: sectorColor,
                                                                ),
                                                              ),
                                                            ),
                                                            if (entry.isBelowMin)
                                                              Container(
                                                                padding: const EdgeInsets.symmetric(
                                                                    horizontal: 6, vertical: 2),
                                                                decoration: BoxDecoration(
                                                                  color: AppColors.stockZero,
                                                                  borderRadius:
                                                                      BorderRadius.circular(5),
                                                                ),
                                                                child: Text(
                                                                  'ABAIXO DO MÍNIMO',
                                                                  style: GoogleFonts.inter(
                                                                    fontSize: 9.5,
                                                                    fontWeight: FontWeight.w800,
                                                                    color: Colors.white,
                                                                  ),
                                                                ),
                                                              ),
                                                          ],
                                                        ),
                                                        Wrap(
                                                          spacing: 10,
                                                          runSpacing: 4,
                                                          children: [
                                                            Text(
                                                              'Total: ${ProductModel.formatQuantity(entry.totalQuantity, useThousandSeparator: true)} un',
                                                              style: GoogleFonts.inter(
                                                                fontSize: 12,
                                                                fontWeight: FontWeight.w800,
                                                                color: entry.isBelowMin
                                                                    ? AppColors.stockZero
                                                                    : AppColors.stockNormal,
                                                              ),
                                                            ),
                                                            if (g.minQuantity > 0)
                                                              Text(
                                                                'Mín: ${ProductModel.formatQuantity(g.minQuantity, useThousandSeparator: true)} un',
                                                                style: GoogleFonts.inter(
                                                                  fontSize: 11.5,
                                                                  fontWeight: FontWeight.w600,
                                                                  color: AppColors.textSecondary,
                                                                ),
                                                              ),
                                                            if (g.suggestedPurchaseQuantity > 0)
                                                              Container(
                                                                padding: const EdgeInsets.symmetric(
                                                                    horizontal: 7, vertical: 2),
                                                                decoration: BoxDecoration(
                                                                  color: const Color(0xFFFEF3C7),
                                                                  borderRadius:
                                                                      BorderRadius.circular(5),
                                                                  border: Border.all(
                                                                    color: const Color(0xFFF59E0B)
                                                                        .withValues(alpha: 0.5),
                                                                  ),
                                                                ),
                                                                child: Text(
                                                                  'Comprar: ${ProductModel.formatQuantity(g.suggestedPurchaseQuantity, useThousandSeparator: true)} un',
                                                                  style: GoogleFonts.inter(
                                                                    fontSize: 11,
                                                                    fontWeight: FontWeight.w800,
                                                                    color: const Color(0xFFB45309),
                                                                  ),
                                                                ),
                                                              ),
                                                          ],
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                  if (entry.items.isEmpty)
                                                    Padding(
                                                      padding: const EdgeInsets.all(10),
                                                      child: Text(
                                                        'Nenhum item vinculado a este grupo.',
                                                        style: GoogleFonts.inter(
                                                            fontSize: 11.5,
                                                            color: AppColors.textMuted),
                                                      ),
                                                    )
                                                  else
                                                    ...entry.items.map((row) {
                                                      final code = (row.product.internalCode ??
                                                              row.product.code ??
                                                              '')
                                                          .trim();
                                                      return Container(
                                                        padding: const EdgeInsets.symmetric(
                                                            horizontal: 12, vertical: 7),
                                                        decoration: const BoxDecoration(
                                                          border: Border(
                                                            top: BorderSide(
                                                                color: AppColors.border,
                                                                width: 0.7),
                                                          ),
                                                        ),
                                                        child: Row(
                                                          children: [
                                                            if (row.link.stageLabel != null &&
                                                                row.link.stageLabel!.isNotEmpty) ...[
                                                              Container(
                                                                padding: const EdgeInsets.symmetric(
                                                                    horizontal: 6, vertical: 2),
                                                                decoration: BoxDecoration(
                                                                  color: sectorColor.withValues(
                                                                      alpha: 0.12),
                                                                  borderRadius:
                                                                      BorderRadius.circular(4),
                                                                ),
                                                                child: Text(
                                                                  row.link.stageLabel!,
                                                                  style: GoogleFonts.inter(
                                                                    fontSize: 10,
                                                                    fontWeight: FontWeight.w700,
                                                                    color: sectorColor,
                                                                  ),
                                                                ),
                                                              ),
                                                              const SizedBox(width: 8),
                                                            ],
                                                            if (code.isNotEmpty) ...[
                                                              Text(
                                                                code,
                                                                style: GoogleFonts.robotoMono(
                                                                  fontSize: 11,
                                                                  fontWeight: FontWeight.w600,
                                                                  color: AppColors.primaryDark,
                                                                ),
                                                              ),
                                                              const SizedBox(width: 8),
                                                            ],
                                                            Expanded(
                                                              child: Text(
                                                                [
                                                                  row.product.name,
                                                                  if (row.categoryLabel != null)
                                                                    '[Cat.: ${row.categoryLabel}]',
                                                                  if (row.sharedGroupNames.isNotEmpty)
                                                                    '[Compartilhada: ${row.sharedGroupNames.join(", ")}]',
                                                                ].join(' '),
                                                                style: GoogleFonts.inter(
                                                                  fontSize: 12,
                                                                  color: AppColors.textPrimary,
                                                                ),
                                                              ),
                                                            ),
                                                            const SizedBox(width: 8),
                                                            Text(
                                                              '${ProductModel.formatQuantity(row.effectiveQuantity, useThousandSeparator: true)} ${row.product.unitSymbol}',
                                                              style: GoogleFonts.inter(
                                                                fontSize: 12,
                                                                fontWeight: FontWeight.w700,
                                                                color: row.effectiveQuantity > 0
                                                                    ? AppColors.stockNormal
                                                                    : AppColors.stockZero,
                                                              ),
                                                            ),
                                                          ],
                                                        ),
                                                      );
                                                    }),
                                                ],
                                              ),
                                            );
                                          },
                                        ),
                                ),
                              ),
                              const SizedBox(height: 14),

                              // Botões de Exportação
                              Wrap(
                                alignment: WrapAlignment.end,
                                spacing: 10,
                                runSpacing: 8,
                                children: [
                                  TextButton(
                                    onPressed: () => Navigator.of(context).pop(),
                                    child: const Text('Fechar'),
                                  ),
                                  OutlinedButton.icon(
                                    icon: const Icon(Icons.table_view_outlined, size: 18),
                                    label: const Text('Salvar / Copiar CSV'),
                                    onPressed: entries.isEmpty
                                        ? null
                                        : () => _exportCsv(entries, sectorName),
                                  ),
                                  OutlinedButton.icon(
                                    icon: _isPrinting
                                        ? const SizedBox(
                                            width: 16,
                                            height: 16,
                                            child: CircularProgressIndicator(strokeWidth: 2),
                                          )
                                        : const Icon(Icons.print_outlined, size: 18),
                                    label: Text(_isPrinting ? 'Imprimindo...' : 'Imprimir'),
                                    onPressed: (entries.isEmpty || _isPrinting || _isExporting)
                                        ? null
                                        : () => _printPdf(entries, sectorName),
                                  ),
                                  ElevatedButton.icon(
                                    icon: _isExporting
                                        ? const SizedBox(
                                            width: 16,
                                            height: 16,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              color: Colors.white,
                                            ),
                                          )
                                        : const Icon(Icons.picture_as_pdf_outlined, size: 18),
                                    label: Text(_isExporting ? 'Exportando PDF...' : 'Exportar PDF'),
                                    onPressed: (entries.isEmpty || _isExporting || _isPrinting)
                                        ? null
                                        : () => _exportPdf(entries, sectorName),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                );
              },
            );
          },
        );
      },
    );
  }
}
