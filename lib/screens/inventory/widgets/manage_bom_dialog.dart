import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../core/constants/app_colors.dart';
import '../../../core/widgets/app_snackbar.dart';
import '../../../data/models/product_model.dart';
import '../../../data/services/inventory_service.dart';

/// Diálogo para gerenciar os insumos (Lista de Materiais / BOM informativo) de um produto.
/// Permite escolher quaisquer outros itens do estoque e definir quanto de cada insumo é usado
/// para fabricar 1 unidade deste item — apenas informativo, sem movimentar estoque.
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
        _selectedOrder.remove(component.id);
      } else {
        _selectedOrder.add(component.id);
        _qtyControllers[component.id] = TextEditingController(text: '1');
        _notesControllers[component.id] = TextEditingController();
      }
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
      await InventoryService.instance.setProductBomItems(widget.product.id, entries);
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

    final filtered = allActive.where((p) {
      if (_qtyControllers.containsKey(p.id)) {
        if (_searchQuery.trim().isEmpty) return true;
        return p.matchesSearch(_searchQuery);
      }
      if (_searchQuery.trim().isEmpty) return true;
      return p.matchesSearch(_searchQuery);
    }).toList();

    // Selecionados sempre no topo para facilitar ajuste de quantidades
    filtered.sort((a, b) {
      final aSel = _qtyControllers.containsKey(a.id);
      final bSel = _qtyControllers.containsKey(b.id);
      if (aSel != bSel) return aSel ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });

    final visibleList = _searchQuery.trim().isEmpty && filtered.length > 120
        ? filtered.take(120).toList()
        : filtered;

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720, maxHeight: 740),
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
                        'Modo informativo: defina quanto de cada insumo é usado para fabricar 1 ${widget.product.unitSymbol} deste item. Nenhuma movimentação de estoque é feita automaticamente.',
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
                                  if (isSelected)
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
