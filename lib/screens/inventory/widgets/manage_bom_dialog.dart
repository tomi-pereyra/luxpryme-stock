import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../core/constants/app_colors.dart';
import '../../../core/widgets/app_snackbar.dart';
import '../../../data/models/product_model.dart';
import '../../../data/services/inventory_service.dart';

/// Diálogo para gerenciar os insumos (Lista de Materiais / BOM informativo) de um produto.
/// Permite escolher quaisquer outros itens do estoque, definir quanto de cada insumo é usado
/// para fabricar 1 unidade deste item e configurar insumos substitutos específicos para
/// este produto — apenas informativo, sem movimentar estoque.
class ManageBomDialog extends StatefulWidget {
  final ProductModel product;

  const ManageBomDialog({
    super.key,
    required this.product,
  });

  static Future<bool> show(
    BuildContext context, {
    required ProductModel product,
  }) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (_) => ManageBomDialog(product: product),
    );
    return result == true;
  }

  @override
  State<ManageBomDialog> createState() => _ManageBomDialogState();
}

class _ManageBomDialogState extends State<ManageBomDialog> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  bool _isSaving = false;
  String? _error;

  final List<String> _selectedOrder = [];
  final Map<String, TextEditingController> _qtyControllers = {};
  final Map<String, TextEditingController> _notesControllers = {};
  final Map<String, List<String>> _substitutesByComponent = {};

  @override
  void initState() {
    super.initState();
    final existing = InventoryService.instance.getBomItemsForProduct(widget.product.id);
    for (final item in existing) {
      _selectedOrder.add(item.componentProductId);
      _qtyControllers[item.componentProductId] = TextEditingController(
        text: ProductModel.formatQuantity(item.quantityPerUnit),
      );
      _notesControllers[item.componentProductId] = TextEditingController(
        text: item.notes ?? '',
      );
      _substitutesByComponent[item.componentProductId] =
          List<String>.from(item.substituteProductIds);
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    for (final c in _qtyControllers.values) {
      c.dispose();
    }
    for (final c in _notesControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _toggleComponent(ProductModel component) {
    setState(() {
      _error = null;
      if (_qtyControllers.containsKey(component.id)) {
        _qtyControllers.remove(component.id)?.dispose();
        _notesControllers.remove(component.id)?.dispose();
        _substitutesByComponent.remove(component.id);
        _selectedOrder.remove(component.id);
      } else {
        _selectedOrder.add(component.id);
        _qtyControllers[component.id] = TextEditingController(text: '1');
        _notesControllers[component.id] = TextEditingController();
        _substitutesByComponent[component.id] = [];
      }
    });
  }

  Future<void> _pickSubstitutesForComponent(ProductModel component) async {
    final currentSubs = _substitutesByComponent[component.id] ?? const <String>[];
    final picked = await showDialog<List<String>>(
      context: context,
      builder: (_) => _PickBomSubstitutesDialog(
        parentProduct: widget.product,
        primaryComponent: component,
        initialSubstituteIds: currentSubs,
      ),
    );
    if (picked != null && mounted) {
      setState(() {
        _substitutesByComponent[component.id] = picked;
      });
    }
  }

  void _removeSubstitute(String componentId, String substituteId) {
    setState(() {
      _substitutesByComponent[componentId]?.remove(substituteId);
    });
  }

  Future<void> _save() async {
    final entries = <({String componentProductId, double quantityPerUnit, String? notes})>[];
    for (final cid in _selectedOrder) {
      final rawQty = _qtyControllers[cid]?.text ?? '';
      final parsed = ProductModel.parseQuantity(rawQty);
      if (parsed == null || parsed <= 0) {
        final comp = InventoryService.instance.getProductById(cid);
        setState(() {
          _error =
              'Informe uma quantidade maior que zero para "${comp?.name ?? cid}".';
        });
        return;
      }
      final note = _notesControllers[cid]?.text.trim();
      entries.add((
        componentProductId: cid,
        quantityPerUnit: parsed,
        notes: (note != null && note.isNotEmpty) ? note : null,
      ));
    }

    setState(() {
      _isSaving = true;
      _error = null;
    });

    try {
      await InventoryService.instance.setProductBomItems(
        widget.product.id,
        entries,
        substitutesByComponentId: _substitutesByComponent,
      );
      if (mounted) {
        Navigator.of(context).pop(true);
        AppSnackBar.show(
          context,
          backgroundColor: AppColors.stockNormal,
          icon: Icons.schema_outlined,
          message: entries.isEmpty
              ? 'Lista de insumos removida de "${widget.product.name}".'
              : 'Salvos ${entries.length} insumo(s) em "${widget.product.name}"!',
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceAll('Exception: ', '');
          _isSaving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final allActive = InventoryService.instance.activeProducts
        .where((p) => p.id != widget.product.id)
        .toList();
    final productById = {for (final p in allActive) p.id: p};

    final trimmedQuery = _searchQuery.trim();
    final List<ProductModel> filtered;
    if (trimmedQuery.isNotEmpty) {
      // Ao pesquisar, ordena por relevância (código interno/P/N exato sempre no topo!)
      filtered = ProductModel.filterAndSortByRelevance(
        allActive,
        trimmedQuery,
        tieBreaker: (a, b) {
          final aSel = _qtyControllers.containsKey(a.id);
          final bSel = _qtyControllers.containsKey(b.id);
          if (aSel != bSel) return aSel ? -1 : 1;
          return a.name.toLowerCase().compareTo(b.name.toLowerCase());
        },
      );
    } else {
      // Sem busca: selecionados sempre no topo para facilitar ajuste de quantidades e substitutos
      filtered = List<ProductModel>.from(allActive)
        ..sort((a, b) {
          final aSel = _qtyControllers.containsKey(a.id);
          final bSel = _qtyControllers.containsKey(b.id);
          if (aSel != bSel) return aSel ? -1 : 1;
          return a.name.toLowerCase().compareTo(b.name.toLowerCase());
        });
    }

    final visibleList = _searchQuery.trim().isEmpty && filtered.length > 120
        ? filtered.take(120).toList()
        : filtered;

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 740, maxHeight: 760),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Cabeçalho
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(9),
                    decoration: BoxDecoration(
                      color: const Color(0xFFECFDF5),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.schema_outlined,
                      color: Color(0xFF059669),
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Insumos / Lista de Materiais',
                          style: GoogleFonts.inter(fontSize: 16, fontWeight: FontWeight.w800),
                        ),
                        Text(
                          '${widget.product.name} (${_selectedOrder.length} insumo(s) selecionado(s))',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(fontSize: 12, color: AppColors.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(context).pop(false),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                decoration: BoxDecoration(
                  color: const Color(0xFFEFF6FF),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFBFDBFE)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.info_outline, size: 15, color: Color(0xFF1D4ED8)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Modo informativo: defina quanto de cada insumo é usado para fabricar 1 ${widget.product.unitSymbol} deste item e, se desejar, adicione insumos substitutos válidos especificamente para este produto.',
                        style: GoogleFonts.inter(fontSize: 11.5, color: const Color(0xFF1E40AF)),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),

              // Busca
              TextField(
                controller: _searchController,
                onChanged: (v) => setState(() => _searchQuery = v),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: 'Pesquisar insumo por nome, código interno ou P/N...',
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
              const SizedBox(height: 10),

              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    _error!,
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppColors.stockZero,
                    ),
                  ),
                ),

              // Lista de produtos
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: visibleList.isEmpty
                      ? Center(
                          child: Text(
                            'Nenhum insumo encontrado.',
                            style: GoogleFonts.inter(color: AppColors.textMuted),
                          ),
                        )
                      : ListView.separated(
                          itemCount: visibleList.length,
                          separatorBuilder: (_, _) =>
                              const Divider(height: 1, color: AppColors.border),
                          itemBuilder: (context, idx) {
                            final comp = visibleList[idx];
                            final isSelected = _qtyControllers.containsKey(comp.id);
                            final code = (comp.internalCode ?? comp.code ?? '').trim();
                            final subIds = _substitutesByComponent[comp.id] ?? const <String>[];

                            return Container(
                              color: isSelected
                                  ? const Color(0xFFECFDF5).withValues(alpha: 0.6)
                                  : Colors.white,
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Checkbox(
                                        value: isSelected,
                                        activeColor: const Color(0xFF059669),
                                        onChanged: (_) => _toggleComponent(comp),
                                      ),
                                      Expanded(
                                        child: InkWell(
                                          onTap: () => _toggleComponent(comp),
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                comp.name,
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
                                                    'Em estoque: ${ProductModel.formatQuantity(comp.quantity, useThousandSeparator: true)} ${comp.unitSymbol}',
                                                    style: GoogleFonts.inter(
                                                      fontSize: 11.5,
                                                      fontWeight: FontWeight.w600,
                                                      color: AppColors.textSecondary,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  if (isSelected) ...[
                                    Padding(
                                      padding: const EdgeInsets.only(left: 44, top: 6, right: 8),
                                      child: Row(
                                        children: [
                                          SizedBox(
                                            width: 145,
                                            child: TextField(
                                              controller: _qtyControllers[comp.id],
                                              keyboardType: const TextInputType.numberWithOptions(
                                                  decimal: true),
                                              inputFormatters: [
                                                FilteringTextInputFormatter.allow(
                                                    RegExp(r'[0-9.,]')),
                                              ],
                                              decoration: InputDecoration(
                                                isDense: true,
                                                filled: true,
                                                fillColor: Colors.white,
                                                labelText: 'Qtd. p/ 1 un',
                                                suffixText: comp.unitSymbol,
                                                contentPadding: const EdgeInsets.symmetric(
                                                    horizontal: 10, vertical: 8),
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: TextField(
                                              controller: _notesControllers[comp.id],
                                              decoration: const InputDecoration(
                                                isDense: true,
                                                filled: true,
                                                fillColor: Colors.white,
                                                labelText: 'Obs. / Posição (opcional)',
                                                hintText: 'Ex: R1-R4, Chicote...',
                                                contentPadding: EdgeInsets.symmetric(
                                                    horizontal: 10, vertical: 8),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    // Substitutos específicos deste insumo neste produto
                                    Padding(
                                      padding: const EdgeInsets.only(left: 44, top: 6, right: 8),
                                      child: Wrap(
                                        spacing: 6,
                                        runSpacing: 5,
                                        crossAxisAlignment: WrapCrossAlignment.center,
                                        children: [
                                          InkWell(
                                            borderRadius: BorderRadius.circular(6),
                                            onTap: () => _pickSubstitutesForComponent(comp),
                                            child: Container(
                                              padding: const EdgeInsets.symmetric(
                                                horizontal: 8,
                                                vertical: 4,
                                              ),
                                              decoration: BoxDecoration(
                                                color: subIds.isNotEmpty
                                                    ? const Color(0xFFEDE9FE)
                                                    : Colors.white,
                                                borderRadius: BorderRadius.circular(6),
                                                border: Border.all(
                                                  color: subIds.isNotEmpty
                                                      ? const Color(0xFFC4B5FD)
                                                      : AppColors.border,
                                                ),
                                              ),
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Icon(
                                                    Icons.swap_horiz_rounded,
                                                    size: 13.5,
                                                    color: subIds.isNotEmpty
                                                        ? const Color(0xFF6D28D9)
                                                        : AppColors.textSecondary,
                                                  ),
                                                  const SizedBox(width: 4),
                                                  Text(
                                                    subIds.isNotEmpty
                                                        ? 'Substitutos (${subIds.length})'
                                                        : '+ Substituto neste produto',
                                                    style: GoogleFonts.inter(
                                                      fontSize: 11,
                                                      fontWeight: FontWeight.w700,
                                                      color: subIds.isNotEmpty
                                                          ? const Color(0xFF6D28D9)
                                                          : AppColors.textSecondary,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                          ...subIds.map((subId) {
                                            final subProd = productById[subId] ??
                                                InventoryService.instance.getProductById(subId);
                                            if (subProd == null) {
                                              return const SizedBox.shrink();
                                            }
                                            return Container(
                                              padding: const EdgeInsets.only(
                                                left: 7,
                                                right: 4,
                                                top: 2.5,
                                                bottom: 2.5,
                                              ),
                                              decoration: BoxDecoration(
                                                color: const Color(0xFFF5F3FF),
                                                borderRadius: BorderRadius.circular(6),
                                                border: Border.all(
                                                  color: const Color(0xFFDDD6FE),
                                                ),
                                              ),
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  ConstrainedBox(
                                                    constraints: const BoxConstraints(maxWidth: 260),
                                                    child: Text(
                                                      '${subProd.name} (${ProductModel.formatQuantity(subProd.quantity, useThousandSeparator: true)} ${subProd.unitSymbol})',
                                                      maxLines: 1,
                                                      overflow: TextOverflow.ellipsis,
                                                      style: GoogleFonts.inter(
                                                        fontSize: 10.8,
                                                        fontWeight: FontWeight.w600,
                                                        color: const Color(0xFF5B21B6),
                                                      ),
                                                    ),
                                                  ),
                                                  const SizedBox(width: 3),
                                                  InkWell(
                                                    borderRadius: BorderRadius.circular(10),
                                                    onTap: () => _removeSubstitute(comp.id, subId),
                                                    child: const Padding(
                                                      padding: EdgeInsets.all(2),
                                                      child: Icon(
                                                        Icons.close,
                                                        size: 13,
                                                        color: Color(0xFF6D28D9),
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            );
                                          }),
                                          // Substitutos gerais já cadastrados no próprio componente (informativos)
                                          ...InventoryService.instance
                                              .getSubstitutesForProduct(comp.id)
                                              .where((gs) => !subIds.contains(gs.substituteProductId))
                                              .map((gs) {
                                            final subProd = productById[gs.substituteProductId] ??
                                                InventoryService.instance
                                                    .getProductById(gs.substituteProductId);
                                            if (subProd == null || subProd.isArchived) {
                                              return const SizedBox.shrink();
                                            }
                                            return Tooltip(
                                              message:
                                                  'Substituto geral cadastrado no componente "${comp.name}". Aplica-se automaticamente a todos os produtos.',
                                              child: Container(
                                                padding: const EdgeInsets.symmetric(
                                                  horizontal: 7,
                                                  vertical: 2.5,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: const Color(0xFFEFF6FF),
                                                  borderRadius: BorderRadius.circular(6),
                                                  border: Border.all(
                                                    color: const Color(0xFFBFDBFE),
                                                  ),
                                                ),
                                                child: Row(
                                                  mainAxisSize: MainAxisSize.min,
                                                  children: [
                                                    const Icon(
                                                      Icons.public_rounded,
                                                      size: 11.5,
                                                      color: Color(0xFF1D4ED8),
                                                    ),
                                                    const SizedBox(width: 4),
                                                    ConstrainedBox(
                                                      constraints:
                                                          const BoxConstraints(maxWidth: 260),
                                                      child: Text(
                                                        'Geral: ${subProd.name} (${ProductModel.formatQuantity(subProd.quantity, useThousandSeparator: true)} ${subProd.unitSymbol})',
                                                        maxLines: 1,
                                                        overflow: TextOverflow.ellipsis,
                                                        style: GoogleFonts.inter(
                                                          fontSize: 10.6,
                                                          fontWeight: FontWeight.w600,
                                                          color: const Color(0xFF1D4ED8),
                                                        ),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            );
                                          }),
                                        ],
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            );
                          },
                        ),
                ),
              ),
              if (_searchQuery.trim().isEmpty && filtered.length > 120)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    'Exibindo 120 de ${filtered.length} itens — use a busca acima para localizar qualquer componente.',
                    style: GoogleFonts.inter(fontSize: 11, color: AppColors.textMuted),
                  ),
                ),
              const SizedBox(height: 12),

              // Rodapé
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: _isSaving ? null : () => Navigator.of(context).pop(false),
                    child: const Text('Cancelar'),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton.icon(
                    onPressed: _isSaving ? null : _save,
                    icon: _isSaving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : const Icon(Icons.check, size: 18),
                    label: Text('Salvar Insumos (${_selectedOrder.length})'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Modal para selecionar um ou mais insumos substitutos de [primaryComponent]
/// válidos especificamente dentro do produto [parentProduct].
class _PickBomSubstitutesDialog extends StatefulWidget {
  final ProductModel parentProduct;
  final ProductModel primaryComponent;
  final List<String> initialSubstituteIds;

  const _PickBomSubstitutesDialog({
    required this.parentProduct,
    required this.primaryComponent,
    required this.initialSubstituteIds,
  });

  @override
  State<_PickBomSubstitutesDialog> createState() => _PickBomSubstitutesDialogState();
}

class _PickBomSubstitutesDialogState extends State<_PickBomSubstitutesDialog> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  late final List<String> _selectedIds;

  @override
  void initState() {
    super.initState();
    _selectedIds = List<String>.from(widget.initialSubstituteIds);
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _toggle(String id) {
    setState(() {
      if (_selectedIds.contains(id)) {
        _selectedIds.remove(id);
      } else {
        _selectedIds.add(id);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final allActive = InventoryService.instance.activeProducts
        .where((p) =>
            p.id != widget.parentProduct.id &&
            p.id != widget.primaryComponent.id)
        .toList();

    final trimmedQuery = _searchQuery.trim();
    final List<ProductModel> filtered;
    if (trimmedQuery.isNotEmpty) {
      filtered = ProductModel.filterAndSortByRelevance(
        allActive,
        trimmedQuery,
        tieBreaker: (a, b) {
          final aIdx = _selectedIds.indexOf(a.id);
          final bIdx = _selectedIds.indexOf(b.id);
          final aSel = aIdx != -1;
          final bSel = bIdx != -1;
          if (aSel != bSel) return aSel ? -1 : 1;
          if (aSel && bSel) return aIdx.compareTo(bIdx);
          return a.name.toLowerCase().compareTo(b.name.toLowerCase());
        },
      );
    } else {
      filtered = List<ProductModel>.from(allActive)
        ..sort((a, b) {
          final aIdx = _selectedIds.indexOf(a.id);
          final bIdx = _selectedIds.indexOf(b.id);
          final aSel = aIdx != -1;
          final bSel = bIdx != -1;
          if (aSel != bSel) return aSel ? -1 : 1;
          if (aSel && bSel) return aIdx.compareTo(bIdx);
          return a.name.toLowerCase().compareTo(b.name.toLowerCase());
        });
    }

    final visible = _searchQuery.trim().isEmpty && filtered.length > 150
        ? filtered.take(150).toList()
        : filtered;

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640, maxHeight: 680),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEDE9FE),
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: const Icon(
                      Icons.swap_horiz_rounded,
                      color: Color(0xFF6D28D9),
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Substitutos de: ${widget.primaryComponent.name}',
                          style: GoogleFonts.inter(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          'Específico para o produto: ${widget.parentProduct.name}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: const Color(0xFF6D28D9),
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
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: const Color(0xFFF5F3FF),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFDDD6FE)),
                ),
                child: Text(
                  'Os substitutos marcados aqui só serão usados no Relatório de Necessidade para cobrir a demanda deste produto. Em outros produtos onde não forem marcados, não serão usados como substitutos.',
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    color: const Color(0xFF5B21B6),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _searchController,
                onChanged: (v) => setState(() => _searchQuery = v),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: 'Pesquisar insumo substituto por nome ou código...',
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
              const SizedBox(height: 10),
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: visible.isEmpty
                      ? Center(
                          child: Text(
                            'Nenhum item encontrado.',
                            style: GoogleFonts.inter(color: AppColors.textMuted),
                          ),
                        )
                      : ListView.separated(
                          itemCount: visible.length,
                          separatorBuilder: (_, _) =>
                              const Divider(height: 1, color: AppColors.border),
                          itemBuilder: (context, idx) {
                            final p = visible[idx];
                            final isSel = _selectedIds.contains(p.id);
                            final code = (p.internalCode ?? p.code ?? '').trim();

                            return Container(
                              color: isSel ? const Color(0xFFF5F3FF) : Colors.white,
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                              child: Row(
                                children: [
                                  Checkbox(
                                    activeColor: const Color(0xFF7C3AED),
                                    value: isSel,
                                    onChanged: (_) => _toggle(p.id),
                                  ),
                                  Expanded(
                                    child: InkWell(
                                      onTap: () => _toggle(p.id),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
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
                                                'Estoque: ${ProductModel.formatQuantity(p.quantity, useThousandSeparator: true)} ${p.unitSymbol}',
                                                style: GoogleFonts.inter(
                                                  fontSize: 11.5,
                                                  fontWeight: FontWeight.w700,
                                                  color: p.quantity > 0
                                                      ? AppColors.stockNormal
                                                      : AppColors.stockZero,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ],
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
              if (_searchQuery.trim().isEmpty && filtered.length > 150)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    'Exibindo 150 de ${filtered.length} itens — use a busca acima para localizar qualquer componente.',
                    style: GoogleFonts.inter(fontSize: 11, color: AppColors.textMuted),
                  ),
                ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Cancelar'),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton.icon(
                    onPressed: () => Navigator.of(context).pop(List<String>.from(_selectedIds)),
                    icon: const Icon(Icons.check, size: 18),
                    label: Text('Aplicar (${_selectedIds.length} substituto(s))'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
