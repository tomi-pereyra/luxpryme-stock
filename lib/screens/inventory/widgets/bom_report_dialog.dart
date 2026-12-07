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

class BomReportDialog extends StatefulWidget {
  const BomReportDialog({super.key});

  static Future<void> show(BuildContext context) {
    return showDialog(
      context: context,
      builder: (_) => const BomReportDialog(),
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
  bool _onlyWithBom = true;
  bool _recursiveSubAssemblies = false;
  bool _onlyMissingInputs = false;
  bool _isExporting = false;
  bool _isPrinting = false;

  final Map<String, TextEditingController> _selectedQtyControllers = {};
  final List<String> _selectedOrder = [];

  late final Stream<List<ProductModel>> _productsStream;
  late final Stream<List<ProductBomItemModel>> _bomItemsStream;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _productsStream = InventoryService.instance.streamProducts();
    _bomItemsStream = InventoryService.instance.streamBomItems();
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
        _selectedQtyControllers[product.id] = TextEditingController(text: '1');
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
                    ? 'Relatório de Insumos em Falta para Montagem'
                    : 'Relatório de Insumos Necessários para Montagem',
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
        'relatorio_insumos_${suffix}_${DateFormat('yyyyMMdd_HHmm').format(DateTime.now())}.pdf';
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
          'relatorio_insumos_${suffix}_${DateFormat('yyyyMMdd_HHmm').format(DateTime.now())}.csv';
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

            // Monta lista de seleções atuais
            final selections = <BomBuildSelection>[];
            for (final pid in _selectedOrder) {
              final prod = productById[pid];
              if (prod == null) continue;
              final qty =
                  ProductModel.parseQuantity(_selectedQtyControllers[pid]?.text ?? '1') ?? 1.0;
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
            final visibleRequired = _onlyMissingInputs
                ? allRequired.where((r) => r.isMissing).toList()
                : allRequired;

            // Lista de seleção filtrada
            final selectableList = activeProducts.where((p) {
              final isSel = _selectedQtyControllers.containsKey(p.id);
              if (isSel) {
                if (_searchQuery.trim().isEmpty) return true;
                return p.matchesSearch(_searchQuery);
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
              return a.name.toLowerCase().compareTo(b.name.toLowerCase());
            });

            final visibleSelectable = _searchQuery.trim().isEmpty && selectableList.length > 120
                ? selectableList.take(120).toList()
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
                                  'Relatório de Insumos para Montagem',
                                  style: GoogleFonts.inter(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w800,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                                Text(
                                  'Selecione os itens e quantidades a montar para listar todos os insumos necessários (informativo)',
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
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    SizedBox(
                                      width: 340,
                                      child: TextField(
                                        controller: _searchController,
                                        onChanged: (v) => setState(() => _searchQuery = v),
                                        decoration: InputDecoration(
                                          isDense: true,
                                          hintText: 'Buscar item a fabricar...',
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
                                                                  bomCount > 0
                                                                      ? '$bomCount insumo(s) cadastrado(s)'
                                                                      : 'Sem insumos cadastrados',
                                                                  style: GoogleFonts.inter(
                                                                    fontSize: 11,
                                                                    fontWeight: FontWeight.w600,
                                                                    color: bomCount > 0
                                                                        ? const Color(0xFF059669)
                                                                        : AppColors.textMuted,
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
                                                        width: 115,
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
                                                            labelText: 'Montar',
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
}
