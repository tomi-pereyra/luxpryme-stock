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
import '../../../data/models/product_bom_item_model.dart';
import '../../../data/models/product_group_model.dart';
import '../../../data/models/product_model.dart';
import '../../../data/services/inventory_service.dart';
import 'sector_report_dialog.dart';

class BomBuildSelection {
  final ProductModel product;
  final double buildQuantity;

  const BomBuildSelection({
    required this.product,
    required this.buildQuantity,
  });
}

class BomRequiredComponent {
  final ProductModel component;
  final double totalRequired;
  final double currentStock;
  final double missingQuantity;
  final List<({String parentName, double quantity})> usages;

  const BomRequiredComponent({
    required this.component,
    required this.totalRequired,
    required this.currentStock,
    required this.missingQuantity,
    required this.usages,
  });

  bool get isMissing => missingQuantity > 0;
}

class GroupNeedReportPreset {
  /// Produtos nos grupos (não excluídos) pré-selecionados automaticamente com a
  /// quantidade herdada da posição anterior dentro do grupo.
  final Map<String, double> autoSelectedQuantities;

  /// Todos os produtos cadastrados nos grupos (não excluídos), incluindo os sem
  /// quantidade automática (ex.: 1ª posição ou posição anterior zerada).
  final Set<String> allGroupProductIds;

  /// Nomes dos grupos aos quais cada produto pertence (para exibição informativa).
  final Map<String, List<String>> productGroupNames;

  /// Descrição curta da origem da quantidade automática por produto
  /// (ex.: "Placa Slim: 3º ← 2º (80 un)").
  final Map<String, List<String>> quantityOriginHints;

  /// Quantidade de vínculos de grupo marcados como "Fora dos relatórios de necessidade".
  final int excludedLinksCount;

  const GroupNeedReportPreset({
    required this.autoSelectedQuantities,
    required this.allGroupProductIds,
    required this.productGroupNames,
    this.quantityOriginHints = const {},
    required this.excludedLinksCount,
  });
}

class BomReportDialog extends StatefulWidget {
  final bool fromGroups;
  final GroupNeedReportPreset? groupPreset;

  const BomReportDialog({
    super.key,
    this.fromGroups = false,
    this.groupPreset,
  });

  static Future<void> show(
    BuildContext context, {
    bool fromGroups = false,
    GroupNeedReportPreset? groupPreset,
  }) {
    return showDialog(
      context: context,
      builder: (_) => BomReportDialog(
        fromGroups: fromGroups,
        groupPreset: groupPreset,
      ),
    );
  }

  /// Monta a pré-seleção automática para o Relatório de Necessidade a partir de [groups].
  /// - Respeita rigorosamente a ordem (`sortOrder`) das posições dentro de cada grupo
  ///   (posição 1 = topo, posição N = final).
  /// - Para cada item a partir da 2ª posição (`idx >= 1`) que NÃO esteja marcado como
  ///   `excludeFromNeedReport`, pega automaticamente a quantidade em estoque da
  ///   **posição anterior** (`idx - 1`), mesmo que a posição anterior esteja marcada
  ///   como "Fora dos relatórios de necessidade".
  /// - Para a 1ª posição (`idx == 0`): em grupos com 2+ itens, ela é a origem inicial
  ///   (não há posição anterior), ficando disponível na lista para marcação manual;
  ///   em grupos com apenas 1 item, usa o próprio saldo como fallback.
  static GroupNeedReportPreset buildGroupPreset({
    required List<ProductGroupModel> groups,
    required List<ProductGroupItemModel> groupItems,
    required List<ProductModel> products,
  }) {
    final groupById = {for (final g in groups) g.id: g};
    final productById = {for (final p in products) p.id: p};

    // Agrupa e ordena os links ativos de cada grupo pela posição (`sortOrder`)
    final linksByGroup = <String, List<({ProductGroupItemModel link, ProductModel product})>>{};
    for (final link in groupItems) {
      if (!groupById.containsKey(link.groupId)) continue;
      final prod = productById[link.productId];
      if (prod == null || prod.isArchived) continue;
      (linksByGroup[link.groupId] ??= []).add((link: link, product: prod));
    }
    for (final list in linksByGroup.values) {
      list.sort((a, b) => a.link.sortOrder.compareTo(b.link.sortOrder));
    }

    final autoSelected = <String, double>{};
    final allGroupProdIds = <String>{};
    final prodGroupNames = <String, List<String>>{};
    final originHints = <String, List<String>>{};
    final seenTransitions = <String>{};
    int excludedCount = 0;

    for (final group in groups) {
      final rawOrdered = linksByGroup[group.id] ?? const [];
      if (rawOrdered.isEmpty) continue;

      // Deduplica mantendo exatamente a ordem das posições visíveis no grupo
      final ordered = <({ProductGroupItemModel link, ProductModel product})>[];
      final seenInGroup = <String>{};
      for (final item in rawOrdered) {
        if (seenInGroup.add(item.link.uniqueLinkKey)) {
          ordered.add(item);
        }
      }

      for (int idx = 0; idx < ordered.length; idx++) {
        final current = ordered[idx];
        final link = current.link;
        final prod = current.product;

        if (link.excludeFromNeedReport) {
          excludedCount++;
          continue;
        }

        allGroupProdIds.add(prod.id);
        final names = prodGroupNames[prod.id] ??= [];
        if (!names.contains(group.name)) {
          names.add(group.name);
        }

        double inheritedQty = 0.0;
        String? originLabel;
        String transitionKey;

        if (idx > 0) {
          // Pega a quantidade em estoque da posição imediatamente anterior (idx - 1),
          // mesmo que a posição anterior esteja marcada para ficar fora do relatório.
          final prev = ordered[idx - 1];
          inheritedQty = prev.link.effectiveQuantityFor(prev.product);
          transitionKey = '${prev.link.uniqueLinkKey}->${link.uniqueLinkKey}';
          final fmtPrev = ProductModel.formatQuantity(inheritedQty, useThousandSeparator: true);
          originLabel =
              '${group.name}: ${idx + 1}º ← $idxº ($fmtPrev ${prev.product.unitSymbol})';
        } else if (ordered.length == 1) {
          // Grupo com apenas 1 item (sem estágio anterior): usa saldo próprio
          inheritedQty = link.effectiveQuantityFor(prod);
          transitionKey = 'single::${link.uniqueLinkKey}';
          final fmtSelf = ProductModel.formatQuantity(inheritedQty, useThousandSeparator: true);
          originLabel = '${group.name}: 1º ($fmtSelf ${prod.unitSymbol})';
        } else {
          // 1ª posição em grupo com múltiplos estágios: não há posição anterior
          continue;
        }

        if (inheritedQty > 0 && seenTransitions.add(transitionKey)) {
          final acc = autoSelected[prod.id] ?? 0.0;
          autoSelected[prod.id] = ((acc + inheritedQty) * 1000).roundToDouble() / 1000;
          final hints = originHints[prod.id] ??= [];
          if (!hints.contains(originLabel)) {
            hints.add(originLabel);
          }
        }
      }
    }

    return GroupNeedReportPreset(
      autoSelectedQuantities: autoSelected,
      allGroupProductIds: allGroupProdIds,
      productGroupNames: prodGroupNames,
      quantityOriginHints: originHints,
      excludedLinksCount: excludedCount,
    );
  }

  /// Calcula todos os insumos necessários consolidados para fabricar [selections].
  /// Quando [recursiveSubAssemblies] está ativo, explode também sub-insumos de
  /// componentes que possuam sua própria lista de insumos (com proteção contra ciclos).
  static List<BomRequiredComponent> calculateRequiredInputs({
    required List<BomBuildSelection> selections,
    required List<ProductBomItemModel> allBomItems,
    required List<ProductModel> allProducts,
    bool recursiveSubAssemblies = false,
  }) {
    final productById = {for (final p in allProducts) p.id: p};
    final bomByParent = <String, List<ProductBomItemModel>>{};
    for (final b in allBomItems) {
      (bomByParent[b.parentProductId] ??= []).add(b);
    }

    final Map<String, double> totalByComponent = {};
    final Map<String, Map<String, double>> usagesByComponent = {};

    void accumulate({
      required String parentId,
      required String rootParentName,
      required double multiplier,
      required Set<String> visitedPath,
    }) {
      final children = bomByParent[parentId];
      if (children == null || children.isEmpty) return;

      for (final bom in children) {
        final compId = bom.componentProductId;
        if (!productById.containsKey(compId)) continue;
        final needed = ((bom.quantityPerUnit * multiplier) * 1000).roundToDouble() / 1000;
        if (needed <= 0) continue;

        final hasSubBom =
            recursiveSubAssemblies && (bomByParent[compId]?.isNotEmpty ?? false);

        if (hasSubBom && !visitedPath.contains(compId)) {
          accumulate(
            parentId: compId,
            rootParentName: rootParentName,
            multiplier: needed,
            visitedPath: {...visitedPath, compId},
          );
        } else {
          totalByComponent[compId] =
              (((totalByComponent[compId] ?? 0.0) + needed) * 1000).roundToDouble() / 1000;
          final usageMap = usagesByComponent[compId] ??= {};
          usageMap[rootParentName] =
              (((usageMap[rootParentName] ?? 0.0) + needed) * 1000).roundToDouble() / 1000;
        }
      }
    }

    for (final sel in selections) {
      if (sel.buildQuantity <= 0) continue;
      accumulate(
        parentId: sel.product.id,
        rootParentName: sel.product.name,
        multiplier: sel.buildQuantity,
        visitedPath: {sel.product.id},
      );
    }

    final results = <BomRequiredComponent>[];
    for (final entry in totalByComponent.entries) {
      final comp = productById[entry.key];
      if (comp == null) continue;
      final req = entry.value;
      final stock = comp.quantity;
      final missing = req > stock
          ? (((req - stock) * 1000).roundToDouble() / 1000)
          : 0.0;
      final usageMap = usagesByComponent[entry.key] ?? const {};
      final usages = usageMap.entries
          .map((e) => (parentName: e.key, quantity: e.value))
          .toList()
        ..sort((a, b) => a.parentName.toLowerCase().compareTo(b.parentName.toLowerCase()));

      results.add(BomRequiredComponent(
        component: comp,
        totalRequired: req,
        currentStock: stock,
        missingQuantity: missing,
        usages: usages,
      ));
    }

    results.sort(
      (a, b) => a.component.name.toLowerCase().compareTo(b.component.name.toLowerCase()),
    );
    return results;
  }

  @override
  State<BomReportDialog> createState() => _BomReportDialogState();
}

class _BomReportDialogState extends State<BomReportDialog>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  late bool _onlyWithBom;
  late bool _onlyFromGroups;
  bool _recursiveSubAssemblies = false;
  bool _onlyMissingInputs = false;
  bool _isExporting = false;
  bool _isPrinting = false;

  final Map<String, TextEditingController> _selectedQtyControllers = {};
  final List<String> _selectedOrder = [];

  late final Stream<List<ProductModel>> _productsStream;
  late final Stream<List<ProductBomItemModel>> _bomItemsStream;

  bool get _hasGroupPreset => widget.fromGroups && widget.groupPreset != null;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _tabController.addListener(() {
      if (mounted) setState(() {});
    });
    _onlyWithBom = !_hasGroupPreset;
    _onlyFromGroups = _hasGroupPreset && (widget.groupPreset!.allGroupProductIds.isNotEmpty);
    _productsStream = InventoryService.instance.streamProducts();
    _bomItemsStream = InventoryService.instance.streamBomItems();

    if (_hasGroupPreset) {
      _applyGroupPreset();
    }
  }

  void _applyGroupPreset() {
    final preset = widget.groupPreset;
    if (preset == null) return;
    for (final c in _selectedQtyControllers.values) {
      c.dispose();
    }
    _selectedQtyControllers.clear();
    _selectedOrder.clear();

    final productsById = {
      for (final p in InventoryService.instance.currentProducts) p.id: p,
    };
    final orderedIds = preset.autoSelectedQuantities.keys.toList()
      ..sort((a, b) {
        final nameA = productsById[a]?.name.toLowerCase() ?? a;
        final nameB = productsById[b]?.name.toLowerCase() ?? b;
        return nameA.compareTo(nameB);
      });

    for (final pid in orderedIds) {
      final qty = preset.autoSelectedQuantities[pid] ?? 0;
      if (qty <= 0) continue;
      _selectedOrder.add(pid);
      _selectedQtyControllers[pid] = TextEditingController(
        text: ProductModel.formatQuantity(qty),
      );
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    _searchController.dispose();
    for (final c in _selectedQtyControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _toggleSelection(ProductModel product) {
    setState(() {
      if (_selectedQtyControllers.containsKey(product.id)) {
        _selectedQtyControllers.remove(product.id)?.dispose();
        _selectedOrder.remove(product.id);
      } else {
        _selectedOrder.add(product.id);
        final presetQty = widget.groupPreset?.autoSelectedQuantities[product.id];
        final double defaultQty;
        if (presetQty != null && presetQty > 0) {
          defaultQty = presetQty;
        } else {
          // Para item sem quantidade herdada (ex.: posição anterior zerada ou 1ª posição):
          // inicia com 1 editável para digitar livremente a quantidade que deseja adicionar.
          defaultQty = 1.0;
        }
        _selectedQtyControllers[product.id] = TextEditingController(
          text: ProductModel.formatQuantity(defaultQty),
        );
      }
    });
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

  Future<({Uint8List bytes, String fileName})> _buildPdfDocument({
    required List<BomBuildSelection> selections,
    required List<BomRequiredComponent> requiredInputs,
  }) async {
    final doc = pw.Document();
    final nowStr = DateFormat('dd/MM/yyyy HH:mm').format(DateTime.now());
    final missingCount = requiredInputs.where((r) => r.isMissing).length;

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
              _sanitizePdfText(
                _onlyMissingInputs
                    ? 'Relatório de Necessidade — Insumos em Falta'
                    : 'Relatório de Necessidade — Insumos para Montagem',
              ),
              style: pw.TextStyle(fontSize: 11.5, fontWeight: pw.FontWeight.bold),
            ),
            pw.SizedBox(height: 2),
            pw.Text(
              _sanitizePdfText(
                'Itens a montar: ${selections.length}  |  Insumos listados: ${requiredInputs.length}  |  Em falta: $missingCount'
                '${_recursiveSubAssemblies ? "  |  Explosão multi-nível ativa" : ""}',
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
        build: (ctx) => [
          // Seção 1: Itens Selecionados para Montagem
          pw.Text(
            _sanitizePdfText('1. Itens Selecionados para Montagem (${selections.length})'),
            style: pw.TextStyle(
              fontSize: 10.5,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.blue900,
            ),
          ),
          pw.SizedBox(height: 5),
          pw.TableHelper.fromTextArray(
            headers: ['Cód. Interno', 'Item Selecionado', 'Qtd. a Montar']
                .map(_sanitizePdfText)
                .toList(),
            data: selections.map((s) {
              final code = (s.product.internalCode ?? s.product.code ?? '').trim();
              return [
                _sanitizePdfText(code.isEmpty ? '-' : code),
                _sanitizePdfText(s.product.name),
                '${ProductModel.formatQuantity(s.buildQuantity, useThousandSeparator: true)} ${s.product.unitSymbol}',
              ];
            }).toList(),
            border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
            headerStyle: pw.TextStyle(
              fontSize: 9,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.white,
            ),
            headerDecoration: const pw.BoxDecoration(color: PdfColors.blue800),
            cellStyle: const pw.TextStyle(fontSize: 8.5),
            cellPadding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            columnWidths: {
              0: const pw.FixedColumnWidth(80),
              1: const pw.FlexColumnWidth(4),
              2: const pw.FixedColumnWidth(85),
            },
            cellAlignments: {
              0: pw.Alignment.centerLeft,
              1: pw.Alignment.centerLeft,
              2: pw.Alignment.centerRight,
            },
          ),
          pw.SizedBox(height: 14),

          // Seção 2: Insumos Necessários Consolidados
          pw.Text(
            _sanitizePdfText(
              '2. Insumos Necessários Consolidados (${requiredInputs.length})',
            ),
            style: pw.TextStyle(
              fontSize: 10.5,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.green900,
            ),
          ),
          pw.SizedBox(height: 5),
          if (requiredInputs.isEmpty)
            pw.Text(
              'Nenhum insumo cadastrado ou pendente para os itens selecionados.',
              style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700),
            )
          else
            pw.TableHelper.fromTextArray(
              headers: ['Cód. Int.', 'Insumo / Onde é usado', 'Necessário', 'Estoque', 'Falta']
                  .map(_sanitizePdfText)
                  .toList(),
              data: requiredInputs.map((r) {
                final code = (r.component.internalCode ?? r.component.code ?? '').trim();
                final u = r.component.unitSymbol;
                final usageSummary = r.usages
                    .map((us) => '${us.parentName} (${ProductModel.formatQuantity(us.quantity)} $u)')
                    .join(', ');
                return [
                  _sanitizePdfText(code.isEmpty ? '-' : code),
                  _sanitizePdfText('${r.component.name}\nUsado em: $usageSummary'),
                  '${ProductModel.formatQuantity(r.totalRequired, useThousandSeparator: true)} $u',
                  '${ProductModel.formatQuantity(r.currentStock, useThousandSeparator: true)} $u',
                  r.isMissing
                      ? '${ProductModel.formatQuantity(r.missingQuantity, useThousandSeparator: true)} $u'
                      : 'OK',
                ];
              }).toList(),
              border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
              headerStyle: pw.TextStyle(
                fontSize: 8.8,
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.white,
              ),
              headerDecoration: const pw.BoxDecoration(color: PdfColors.green800),
              cellStyle: const pw.TextStyle(fontSize: 8.2),
              cellPadding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 3.5),
              columnWidths: {
                0: const pw.FixedColumnWidth(62),
                1: const pw.FlexColumnWidth(4),
                2: const pw.FixedColumnWidth(66),
                3: const pw.FixedColumnWidth(64),
                4: const pw.FixedColumnWidth(58),
              },
              cellAlignments: {
                0: pw.Alignment.centerLeft,
                1: pw.Alignment.centerLeft,
                2: pw.Alignment.centerRight,
                3: pw.Alignment.centerRight,
                4: pw.Alignment.centerRight,
              },
            ),
        ],
      ),
    );

    final suffix = _onlyMissingInputs ? 'em_falta' : 'completo';
    final fileName =
        'relatorio_necessidade_${suffix}_${DateFormat('yyyyMMdd_HHmm').format(DateTime.now())}.pdf';
    final bytes = await doc.save();
    return (bytes: bytes, fileName: fileName);
  }

  Future<void> _exportPdf(
    List<BomBuildSelection> selections,
    List<BomRequiredComponent> requiredInputs,
  ) async {
    setState(() => _isExporting = true);
    try {
      final pdfData = await _buildPdfDocument(
        selections: selections,
        requiredInputs: requiredInputs,
      );
      final savedPath = await SectorReportDialog.saveOrSharePdfFile(
        pdfBytes: pdfData.bytes,
        fileName: pdfData.fileName,
      );
      if (savedPath != null && mounted) {
        AppSnackBar.show(
          context,
          backgroundColor: AppColors.stockNormal,
          message: 'PDF de insumos exportado em: $savedPath',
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

  Future<void> _printPdf(
    List<BomBuildSelection> selections,
    List<BomRequiredComponent> requiredInputs,
  ) async {
    setState(() => _isPrinting = true);
    try {
      final pdfData = await _buildPdfDocument(
        selections: selections,
        requiredInputs: requiredInputs,
      );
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

  Future<void> _exportCsv(
    List<BomBuildSelection> selections,
    List<BomRequiredComponent> requiredInputs,
  ) async {
    final buffer = StringBuffer('\uFEFF');
    buffer.writeln('ITENS SELECIONADOS PARA MONTAGEM');
    buffer.writeln('Codigo_Interno;Nome_Item;Quantidade_Montar');
    for (final s in selections) {
      final code = (s.product.internalCode ?? s.product.code ?? '-').trim().replaceAll(';', ',');
      final name = s.product.name.replaceAll(';', ',');
      buffer.writeln('$code;$name;${ProductModel.formatQuantity(s.buildQuantity)} ${s.product.unitSymbol}');
    }
    buffer.writeln('');
    buffer.writeln('INSUMOS NECESSARIOS CONSOLIDADOS');
    buffer.writeln('Codigo_Interno;Nome_Insumo;Qtd_Necessaria;Estoque_Atual;Falta;Utilizado_Em');
    for (final r in requiredInputs) {
      final code = (r.component.internalCode ?? r.component.code ?? '-').trim().replaceAll(';', ',');
      final name = r.component.name.replaceAll(';', ',');
      final u = r.component.unitSymbol;
      final usages = r.usages
          .map((us) => '${us.parentName.replaceAll(";", ",")} (${ProductModel.formatQuantity(us.quantity)} $u)')
          .join(' | ');
      buffer.writeln(
        '$code;$name;${ProductModel.formatQuantity(r.totalRequired)} $u;${ProductModel.formatQuantity(r.currentStock)} $u;${ProductModel.formatQuantity(r.missingQuantity)} $u;$usages',
      );
    }

    final csvContent = buffer.toString();
    await Clipboard.setData(ClipboardData(text: csvContent));

    String? savedPath;
    if (!kIsWeb) {
      final suffix = _onlyMissingInputs ? 'em_falta' : 'completo';
      final fileName =
          'relatorio_necessidade_${suffix}_${DateFormat('yyyyMMdd_HHmm').format(DateTime.now())}.csv';
      savedPath = await PlatformIo.saveTextToDocuments(fileName, csvContent);
    }

    if (mounted) {
      AppSnackBar.show(
        context,
        backgroundColor: AppColors.stockNormal,
        message: savedPath != null
            ? 'CSV de insumos copiado e salvo em: $savedPath'
            : 'Relatório CSV de insumos copiado para a área de transferência!',
        duration: const Duration(seconds: 3),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<ProductModel>>(
      stream: _productsStream,
      initialData: InventoryService.instance.currentProducts,
      builder: (context, prodSnap) {
        final allProducts = prodSnap.data ?? InventoryService.instance.currentProducts;
        final activeProducts = allProducts.where((p) => !p.isArchived).toList();
        final productById = {for (final p in allProducts) p.id: p};

        return StreamBuilder<List<ProductBomItemModel>>(
          stream: _bomItemsStream,
          initialData: InventoryService.instance.currentBomItems,
          builder: (context, bomSnap) {
            final allBomItems = bomSnap.data ?? InventoryService.instance.currentBomItems;
            final bomCountByParent = <String, int>{};
            for (final b in allBomItems) {
              bomCountByParent[b.parentProductId] =
                  (bomCountByParent[b.parentProductId] ?? 0) + 1;
            }

            // Monta lista de seleções atuais (ignora campos vazios/0 sem desmarcar o item)
            final selections = <BomBuildSelection>[];
            for (final pid in _selectedOrder) {
              final prod = productById[pid];
              if (prod == null) continue;
              final rawText = (_selectedQtyControllers[pid]?.text ?? '').trim();
              final qty = rawText.isEmpty
                  ? 0.0
                  : (ProductModel.parseQuantity(rawText) ?? 0.0);
              if (qty > 0) {
                selections.add(BomBuildSelection(product: prod, buildQuantity: qty));
              }
            }

            final allRequired = BomReportDialog.calculateRequiredInputs(
              selections: selections,
              allBomItems: allBomItems,
              allProducts: allProducts,
              recursiveSubAssemblies: _recursiveSubAssemblies,
            );
            final missingTotalCount = allRequired.where((r) => r.isMissing).length;
            final sufficientTotalCount = allRequired.length - missingTotalCount;
            final visibleRequired = _onlyMissingInputs
                ? allRequired.where((r) => r.isMissing).toList()
                : allRequired;

            final groupCandidateIds = widget.groupPreset?.allGroupProductIds ?? const <String>{};
            final productGroupNames =
                widget.groupPreset?.productGroupNames ?? const <String, List<String>>{};
            final quantityOriginHints =
                widget.groupPreset?.quantityOriginHints ?? const <String, List<String>>{};

            // Lista de seleção filtrada
            final selectableList = activeProducts.where((p) {
              final isSel = _selectedQtyControllers.containsKey(p.id);
              final isInGroup = groupCandidateIds.contains(p.id);
              if (isSel) {
                if (_searchQuery.trim().isEmpty) return true;
                return p.matchesSearch(_searchQuery);
              }
              if (_onlyFromGroups && !isInGroup) {
                return false;
              }
              if (_onlyWithBom && (bomCountByParent[p.id] ?? 0) == 0) {
                return false;
              }
              if (_searchQuery.trim().isEmpty) return true;
              return p.matchesSearch(_searchQuery);
            }).toList();

            selectableList.sort((a, b) {
              final aSel = _selectedQtyControllers.containsKey(a.id);
              final bSel = _selectedQtyControllers.containsKey(b.id);
              if (aSel != bSel) return aSel ? -1 : 1;
              final aGrp = groupCandidateIds.contains(a.id);
              final bGrp = groupCandidateIds.contains(b.id);
              if (aGrp != bGrp) return aGrp ? -1 : 1;
              return a.name.toLowerCase().compareTo(b.name.toLowerCase());
            });

            final visibleSelectable = _searchQuery.trim().isEmpty && selectableList.length > 150
                ? selectableList.take(150).toList()
                : selectableList;

            return Dialog(
              insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 820, maxHeight: 780),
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
                              color: const Color(0xFFECFDF5),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(
                              Icons.schema_outlined,
                              color: Color(0xFF059669),
                              size: 24,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _hasGroupPreset
                                      ? 'Relatório de Necessidade (Grupos)'
                                      : 'Relatório de Necessidade',
                                  style: GoogleFonts.inter(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w800,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                                Text(
                                  _hasGroupPreset
                                      ? 'Itens dos grupos pré-carregados pela quantidade da posição anterior • ajuste, desmarque ou adicione itens para ver estoque e falta de cada insumo'
                                      : 'Selecione os produtos e quantidades a produzir para ver insumos necessários, estoque atual e o que falta',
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
                      const SizedBox(height: 12),

                      // Abas: 1. Selecionar Itens | 2. Prévia Consolidada
                      Container(
                        decoration: BoxDecoration(
                          color: AppColors.background,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: TabBar(
                          controller: _tabController,
                          labelColor: AppColors.primaryDark,
                          unselectedLabelColor: AppColors.textSecondary,
                          indicatorColor: AppColors.primary,
                          labelStyle: GoogleFonts.inter(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                          ),
                          tabs: [
                            Tab(text: '1. Selecionar Itens (${selections.length})'),
                            Tab(text: '2. Insumos Necessários (${visibleRequired.length})'),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),

                      // Conteúdo das Abas
                      Expanded(
                        child: TabBarView(
                          controller: _tabController,
                          children: [
                            // ABA 1: Seleção de Itens e Quantidade a Montar
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (_hasGroupPreset) ...[
                                  Container(
                                    margin: const EdgeInsets.only(bottom: 8),
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 10, vertical: 7),
                                    decoration: BoxDecoration(
                                      color: AppColors.primaryContainer.withValues(alpha: 0.45),
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(
                                        color: AppColors.primary.withValues(alpha: 0.3),
                                      ),
                                    ),
                                    child: Row(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        const Icon(Icons.workspaces_outlined,
                                            size: 16, color: AppColors.primaryDark),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            'Pré-selecionados ${widget.groupPreset!.autoSelectedQuantities.length} produto(s) dos grupos usando automaticamente a quantidade da posição anterior (ex.: Pos. 3º usa o estoque da Pos. 2º, mesmo que a 2º esteja fora do relatório). '
                                            'Você pode editar quantidades, desmarcar itens ou marcar qualquer item sem saldo anterior para informar quanto deseja montar.'
                                            '${widget.groupPreset!.excludedLinksCount > 0 ? " (${widget.groupPreset!.excludedLinksCount} item(ns) marcado(s) fora do relatório foram ignorados.)" : ""}',
                                            style: GoogleFonts.inter(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w600,
                                              color: AppColors.primaryDark,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    SizedBox(
                                      width: 300,
                                      child: TextField(
                                        controller: _searchController,
                                        onChanged: (v) => setState(() => _searchQuery = v),
                                        decoration: InputDecoration(
                                          isDense: true,
                                          hintText: 'Buscar item a produzir...',
                                          prefixIcon: const Icon(Icons.search, size: 19),
                                          suffixIcon: _searchQuery.isNotEmpty
                                              ? IconButton(
                                                  icon: const Icon(Icons.clear, size: 18),
                                                  onPressed: () {
                                                    _searchController.clear();
                                                    setState(() => _searchQuery = '');
                                                  },
                                                )
                                              : null,
                                        ),
                                      ),
                                    ),
                                    if (_hasGroupPreset && groupCandidateIds.isNotEmpty)
                                      FilterChip(
                                        label: Text(
                                          'Só itens dos grupos (${groupCandidateIds.length})',
                                          style: GoogleFonts.inter(
                                              fontSize: 11.5, fontWeight: FontWeight.w600),
                                        ),
                                        selected: _onlyFromGroups,
                                        selectedColor: AppColors.primaryContainer,
                                        checkmarkColor: AppColors.primaryDark,
                                        onSelected: (v) => setState(() => _onlyFromGroups = v),
                                      ),
                                    FilterChip(
                                      label: Text(
                                        'Só itens com insumos (${bomCountByParent.length})',
                                        style: GoogleFonts.inter(
                                            fontSize: 11.5, fontWeight: FontWeight.w600),
                                      ),
                                      selected: _onlyWithBom,
                                      selectedColor: const Color(0xFFECFDF5),
                                      checkmarkColor: const Color(0xFF059669),
                                      onSelected: (v) => setState(() => _onlyWithBom = v),
                                    ),
                                    if (_hasGroupPreset)
                                      TextButton.icon(
                                        onPressed: () => setState(_applyGroupPreset),
                                        icon: const Icon(Icons.restore, size: 16),
                                        label: const Text('Restaurar dos Grupos'),
                                      ),
                                    if (_selectedOrder.isNotEmpty)
                                      TextButton.icon(
                                        onPressed: () {
                                          setState(() {
                                            for (final c in _selectedQtyControllers.values) {
                                              c.dispose();
                                            }
                                            _selectedQtyControllers.clear();
                                            _selectedOrder.clear();
                                          });
                                        },
                                        icon: const Icon(Icons.clear_all, size: 16),
                                        label: const Text('Limpar seleção'),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                Expanded(
                                  child: Container(
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(color: AppColors.border),
                                    ),
                                    child: visibleSelectable.isEmpty
                                        ? Center(
                                            child: Padding(
                                              padding: const EdgeInsets.all(24),
                                              child: Text(
                                                _onlyWithBom && bomCountByParent.isEmpty
                                                    ? 'Nenhum produto possui insumos cadastrados ainda.\nAbra o menu ⋮ de um item e clique em "Insumos (Lista de Materiais)".'
                                                    : 'Nenhum item encontrado.',
                                                textAlign: TextAlign.center,
                                                style: GoogleFonts.inter(
                                                    color: AppColors.textMuted, fontSize: 13),
                                              ),
                                            ),
                                          )
                                        : ListView.separated(
                                            itemCount: visibleSelectable.length,
                                            separatorBuilder: (_, _) =>
                                                const Divider(height: 1, color: AppColors.border),
                                            itemBuilder: (context, idx) {
                                              final p = visibleSelectable[idx];
                                              final isSel = _selectedQtyControllers.containsKey(p.id);
                                              final bomCount = bomCountByParent[p.id] ?? 0;
                                              final code = (p.internalCode ?? p.code ?? '').trim();
                                              final grpNames = productGroupNames[p.id] ?? const [];
                                              final origins = quantityOriginHints[p.id] ?? const [];

                                              return Container(
                                                color: isSel
                                                    ? AppColors.primaryContainer.withValues(alpha: 0.35)
                                                    : Colors.white,
                                                padding: const EdgeInsets.symmetric(
                                                    horizontal: 10, vertical: 8),
                                                child: Row(
                                                  children: [
                                                    Checkbox(
                                                      value: isSel,
                                                      onChanged: (_) => _toggleSelection(p),
                                                    ),
                                                    Expanded(
                                                      child: InkWell(
                                                        onTap: () => _toggleSelection(p),
                                                        child: Column(
                                                          crossAxisAlignment:
                                                              CrossAxisAlignment.start,
                                                          children: [
                                                            Text(
                                                              p.name,
                                                              style: GoogleFonts.inter(
                                                                fontSize: 13,
                                                                fontWeight: FontWeight.w700,
                                                              ),
                                                            ),
                                                            Wrap(
                                                              spacing: 8,
                                                              runSpacing: 2,
                                                              children: [
                                                                if (code.isNotEmpty)
                                                                  Text(
                                                                    'Cód: $code',
                                                                    style: GoogleFonts.robotoMono(
                                                                      fontSize: 11,
                                                                      color: AppColors.primaryDark,
                                                                    ),
                                                                  ),
                                                                Text(
                                                                  'Estoque: ${ProductModel.formatQuantity(p.quantity, useThousandSeparator: true)} ${p.unitSymbol}',
                                                                  style: GoogleFonts.inter(
                                                                    fontSize: 11,
                                                                    fontWeight: FontWeight.w700,
                                                                    color: p.quantity > 0
                                                                        ? AppColors.stockNormal
                                                                        : AppColors.stockZero,
                                                                  ),
                                                                ),
                                                                Text(
                                                                  bomCount > 0
                                                                      ? '$bomCount insumo(s)'
                                                                      : 'Sem insumos cadastrados',
                                                                  style: GoogleFonts.inter(
                                                                    fontSize: 11,
                                                                    fontWeight: FontWeight.w600,
                                                                    color: bomCount > 0
                                                                        ? const Color(0xFF059669)
                                                                        : AppColors.textMuted,
                                                                  ),
                                                                ),
                                                                if (origins.isNotEmpty)
                                                                  Text(
                                                                    '• ${origins.join(" | ")}',
                                                                    style: GoogleFonts.inter(
                                                                      fontSize: 11,
                                                                      fontWeight: FontWeight.w700,
                                                                      color: AppColors.primaryDark,
                                                                    ),
                                                                  )
                                                                else if (grpNames.isNotEmpty)
                                                                  Text(
                                                                    '• Grupo: ${grpNames.join(", ")}',
                                                                    style: GoogleFonts.inter(
                                                                      fontSize: 11,
                                                                      fontWeight: FontWeight.w600,
                                                                      color: AppColors.primaryDark,
                                                                    ),
                                                                  ),
                                                              ],
                                                            ),
                                                          ],
                                                        ),
                                                      ),
                                                    ),
                                                    if (isSel)
                                                      SizedBox(
                                                        width: 120,
                                                        child: TextField(
                                                          controller: _selectedQtyControllers[p.id],
                                                          keyboardType: TextInputType.numberWithOptions(
                                                            decimal: p.allowsDecimals,
                                                          ),
                                                          inputFormatters: [
                                                            p.allowsDecimals
                                                                ? FilteringTextInputFormatter.allow(
                                                                    RegExp(r'[0-9.,]'))
                                                                : FilteringTextInputFormatter
                                                                    .digitsOnly,
                                                          ],
                                                          onChanged: (_) => setState(() {}),
                                                          decoration: InputDecoration(
                                                            isDense: true,
                                                            filled: true,
                                                            fillColor: Colors.white,
                                                            labelText: 'Qtd. Relatório',
                                                            suffixText: p.unitSymbol,
                                                            contentPadding:
                                                                const EdgeInsets.symmetric(
                                                                    horizontal: 8, vertical: 7),
                                                          ),
                                                        ),
                                                      ),
                                                  ],
                                                ),
                                              );
                                            },
                                          ),
                                  ),
                                ),
                              ],
                            ),

                            // ABA 2: Prévia Consolidada (Itens Selecionados + Insumos Necessários)
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 6,
                                  children: [
                                    FilterChip(
                                      avatar: const Icon(Icons.account_tree_outlined, size: 15),
                                      label: Text(
                                        'Explodir sub-insumos (multi-nível)',
                                        style: GoogleFonts.inter(
                                            fontSize: 11.5, fontWeight: FontWeight.w600),
                                      ),
                                      selected: _recursiveSubAssemblies,
                                      onSelected: (v) =>
                                          setState(() => _recursiveSubAssemblies = v),
                                    ),
                                    FilterChip(
                                      avatar: Icon(
                                        Icons.warning_amber_rounded,
                                        size: 15,
                                        color: _onlyMissingInputs
                                            ? AppColors.stockZero
                                            : const Color(0xFFD97706),
                                      ),
                                      label: Text(
                                        'Apenas em falta ($missingTotalCount)',
                                        style: GoogleFonts.inter(
                                            fontSize: 11.5, fontWeight: FontWeight.w600),
                                      ),
                                      selected: _onlyMissingInputs,
                                      selectedColor: const Color(0xFFFEE2E2),
                                      onSelected: (v) =>
                                          setState(() => _onlyMissingInputs = v),
                                    ),
                                  ],
                                ),
                                if (allRequired.isNotEmpty) ...[
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 6,
                                    children: [
                                      _buildSummaryChip(
                                        label: 'Insumos: ${allRequired.length}',
                                        color: AppColors.primaryDark,
                                        bg: AppColors.primaryContainer.withValues(alpha: 0.6),
                                      ),
                                      _buildSummaryChip(
                                        label: 'Em falta: $missingTotalCount',
                                        color: AppColors.stockZero,
                                        bg: const Color(0xFFFEE2E2),
                                      ),
                                      _buildSummaryChip(
                                        label: 'Suficientes em estoque: $sufficientTotalCount',
                                        color: AppColors.stockNormal,
                                        bg: const Color(0xFFDCFCE7),
                                      ),
                                    ],
                                  ),
                                ],
                                const SizedBox(height: 10),
                                Expanded(
                                  child: selections.isEmpty
                                      ? Center(
                                          child: Text(
                                            'Selecione um ou mais itens na aba "1. Selecionar Itens" para calcular os insumos necessários.',
                                            textAlign: TextAlign.center,
                                            style: GoogleFonts.inter(color: AppColors.textMuted),
                                          ),
                                        )
                                      : ListView(
                                          children: [
                                            // Bloco 1: Itens selecionados
                                            Text(
                                              'Itens Selecionados (${selections.length}):',
                                              style: GoogleFonts.inter(
                                                fontSize: 12.5,
                                                fontWeight: FontWeight.w800,
                                                color: AppColors.primaryDark,
                                              ),
                                            ),
                                            const SizedBox(height: 6),
                                            Wrap(
                                              spacing: 6,
                                              runSpacing: 6,
                                              children: selections.map((s) {
                                                return Container(
                                                  padding: const EdgeInsets.symmetric(
                                                      horizontal: 9, vertical: 5),
                                                  decoration: BoxDecoration(
                                                    color: AppColors.primaryContainer,
                                                    borderRadius: BorderRadius.circular(8),
                                                  ),
                                                  child: Text(
                                                    '${ProductModel.formatQuantity(s.buildQuantity, useThousandSeparator: true)} ${s.product.unitSymbol} × ${s.product.name}',
                                                    style: GoogleFonts.inter(
                                                      fontSize: 11.5,
                                                      fontWeight: FontWeight.w700,
                                                      color: AppColors.primaryDark,
                                                    ),
                                                  ),
                                                );
                                              }).toList(),
                                            ),
                                            const SizedBox(height: 14),

                                            // Bloco 2: Todos os insumos necessários consolidados
                                            Text(
                                              'Insumos Necessários Consolidados (${visibleRequired.length}):',
                                              style: GoogleFonts.inter(
                                                fontSize: 12.5,
                                                fontWeight: FontWeight.w800,
                                                color: const Color(0xFF059669),
                                              ),
                                            ),
                                            const SizedBox(height: 6),
                                            if (visibleRequired.isEmpty)
                                              Container(
                                                padding: const EdgeInsets.all(18),
                                                decoration: BoxDecoration(
                                                  borderRadius: BorderRadius.circular(10),
                                                  border: Border.all(color: AppColors.border),
                                                ),
                                                child: Text(
                                                  _onlyMissingInputs
                                                      ? 'Ótimo! Todos os insumos necessários já possuem saldo suficiente em estoque.'
                                                      : 'Os itens selecionados ainda não possuem insumos cadastrados.',
                                                  textAlign: TextAlign.center,
                                                  style: GoogleFonts.inter(
                                                      fontSize: 12.5,
                                                      color: AppColors.textSecondary),
                                                ),
                                              )
                                            else
                                              Container(
                                                decoration: BoxDecoration(
                                                  borderRadius: BorderRadius.circular(10),
                                                  border: Border.all(color: AppColors.border),
                                                ),
                                                child: ListView.separated(
                                                  shrinkWrap: true,
                                                  physics: const NeverScrollableScrollPhysics(),
                                                  itemCount: visibleRequired.length,
                                                  separatorBuilder: (_, _) => const Divider(
                                                      height: 1, color: AppColors.border),
                                                  itemBuilder: (context, idx) {
                                                    final r = visibleRequired[idx];
                                                    final u = r.component.unitSymbol;
                                                    final code = (r.component.internalCode ??
                                                            r.component.code ??
                                                            '')
                                                        .trim();
                                                    final usageStr = r.usages
                                                        .map((us) =>
                                                            '${us.parentName}: ${ProductModel.formatQuantity(us.quantity)} $u')
                                                        .join(' • ');

                                                    return Padding(
                                                      padding: const EdgeInsets.symmetric(
                                                          horizontal: 12, vertical: 9),
                                                      child: Row(
                                                        crossAxisAlignment:
                                                            CrossAxisAlignment.start,
                                                        children: [
                                                          Expanded(
                                                            child: Column(
                                                              crossAxisAlignment:
                                                                  CrossAxisAlignment.start,
                                                              children: [
                                                                Wrap(
                                                                  spacing: 6,
                                                                  crossAxisAlignment:
                                                                      WrapCrossAlignment.center,
                                                                  children: [
                                                                    if (code.isNotEmpty)
                                                                      Text(
                                                                        code,
                                                                        style: GoogleFonts.robotoMono(
                                                                          fontSize: 11,
                                                                          fontWeight:
                                                                              FontWeight.w700,
                                                                          color:
                                                                              AppColors.primaryDark,
                                                                        ),
                                                                      ),
                                                                    Text(
                                                                      r.component.name,
                                                                      style: GoogleFonts.inter(
                                                                        fontSize: 12.5,
                                                                        fontWeight: FontWeight.w700,
                                                                      ),
                                                                    ),
                                                                  ],
                                                                ),
                                                                const SizedBox(height: 2),
                                                                Text(
                                                                  'Usado em: $usageStr',
                                                                  style: GoogleFonts.inter(
                                                                    fontSize: 11,
                                                                    color: AppColors.textSecondary,
                                                                  ),
                                                                ),
                                                              ],
                                                            ),
                                                          ),
                                                          const SizedBox(width: 10),
                                                          Column(
                                                            crossAxisAlignment:
                                                                CrossAxisAlignment.end,
                                                            children: [
                                                              Text(
                                                                'Precisa: ${ProductModel.formatQuantity(r.totalRequired, useThousandSeparator: true)} $u',
                                                                style: GoogleFonts.inter(
                                                                  fontSize: 12,
                                                                  fontWeight: FontWeight.w800,
                                                                  color: AppColors.textPrimary,
                                                                ),
                                                              ),
                                                              Text(
                                                                'Estoque: ${ProductModel.formatQuantity(r.currentStock, useThousandSeparator: true)} $u',
                                                                style: GoogleFonts.inter(
                                                                  fontSize: 11,
                                                                  color: AppColors.textSecondary,
                                                                ),
                                                              ),
                                                              if (r.isMissing)
                                                                Container(
                                                                  margin:
                                                                      const EdgeInsets.only(top: 2),
                                                                  padding:
                                                                      const EdgeInsets.symmetric(
                                                                          horizontal: 6,
                                                                          vertical: 1.5),
                                                                  decoration: BoxDecoration(
                                                                    color: const Color(0xFFFEE2E2),
                                                                    borderRadius:
                                                                        BorderRadius.circular(4),
                                                                  ),
                                                                  child: Text(
                                                                    'Falta: ${ProductModel.formatQuantity(r.missingQuantity, useThousandSeparator: true)} $u',
                                                                    style: GoogleFonts.inter(
                                                                      fontSize: 10.5,
                                                                      fontWeight: FontWeight.w800,
                                                                      color: AppColors.stockZero,
                                                                    ),
                                                                  ),
                                                                )
                                                              else
                                                                Text(
                                                                  'Estoque OK',
                                                                  style: GoogleFonts.inter(
                                                                    fontSize: 10.5,
                                                                    fontWeight: FontWeight.w700,
                                                                    color: AppColors.stockNormal,
                                                                  ),
                                                                ),
                                                            ],
                                                          ),
                                                        ],
                                                      ),
                                                    );
                                                  },
                                                ),
                                              ),
                                          ],
                                        ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),

                      // Rodapé com botões de exportação
                      Wrap(
                        alignment: WrapAlignment.end,
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          TextButton(
                            onPressed: () => Navigator.of(context).pop(),
                            child: const Text('Fechar'),
                          ),
                          if (selections.isNotEmpty && _tabController.index == 0)
                            OutlinedButton.icon(
                              icon: const Icon(Icons.visibility_outlined, size: 18),
                              label: const Text('Ver Insumos'),
                              onPressed: () => _tabController.animateTo(1),
                            ),
                          OutlinedButton.icon(
                            icon: const Icon(Icons.table_view_outlined, size: 18),
                            label: const Text('Salvar / Copiar CSV'),
                            onPressed: selections.isEmpty
                                ? null
                                : () => _exportCsv(selections, visibleRequired),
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
                            onPressed: (selections.isEmpty || _isPrinting || _isExporting)
                                ? null
                                : () => _printPdf(selections, visibleRequired),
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
                            onPressed: (selections.isEmpty || _isExporting || _isPrinting)
                                ? null
                                : () => _exportPdf(selections, visibleRequired),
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
  }

  Widget _buildSummaryChip({
    required String label,
    required Color color,
    required Color bg,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(7),
      ),
      child: Text(
        label,
        style: GoogleFonts.inter(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}
