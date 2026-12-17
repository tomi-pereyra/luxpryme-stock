import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../core/constants/app_colors.dart';
import '../../../core/widgets/app_snackbar.dart';
import '../../../data/models/product_model.dart';
import '../../../data/services/inventory_service.dart';

/// Diálogo para cadastrar componentes substitutos de forma GERAL para um componente.
/// Todo substituto definido aqui vale automaticamente para TODOS os produtos que tenham
/// [primaryProduct] como insumo no Relatório de Necessidade.
class ManageGeneralSubstitutesDialog extends StatefulWidget {
  final ProductModel primaryProduct;

  const ManageGeneralSubstitutesDialog({
    super.key,
    required this.primaryProduct,
  });

  static Future<bool> show(
    BuildContext context, {
    required ProductModel product,
  }) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (_) => ManageGeneralSubstitutesDialog(primaryProduct: product),
    );
    return result == true;
  }

  @override
  State<ManageGeneralSubstitutesDialog> createState() =>
      _ManageGeneralSubstitutesDialogState();
}

class _ManageGeneralSubstitutesDialogState
    extends State<ManageGeneralSubstitutesDialog> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  bool _isSaving = false;
  late final List<String> _selectedIds;

  @override
  void initState() {
    super.initState();
    _selectedIds = InventoryService.instance
        .getSubstitutesForProduct(widget.primaryProduct.id)
        .map((s) => s.substituteProductId)
        .toList();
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

  Future<void> _save() async {
    setState(() => _isSaving = true);
    try {
      await InventoryService.instance.setProductSubstitutes(
        widget.primaryProduct.id,
        _selectedIds,
      );
      if (mounted) {
        Navigator.of(context).pop(true);
        AppSnackBar.show(
          context,
          backgroundColor: AppColors.stockNormal,
          icon: Icons.swap_horiz_rounded,
          message: _selectedIds.isEmpty
              ? 'Substitutos gerais removidos de "${widget.primaryProduct.name}".'
              : 'Salvos ${_selectedIds.length} substituto(s) geral(is) para "${widget.primaryProduct.name}"!',
        );
      }
    } catch (e) {
      if (mounted) {
        AppSnackBar.show(
          context,
          backgroundColor: AppColors.stockZero,
          message: e.toString().replaceAll('Exception: ', ''),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final allActive = InventoryService.instance.activeProducts
        .where((p) => p.id != widget.primaryProduct.id)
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

    final visible = trimmedQuery.isEmpty && filtered.length > 150
        ? filtered.take(150).toList()
        : filtered;

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 660, maxHeight: 700),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(9),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEDE9FE),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.swap_horiz_rounded,
                      color: Color(0xFF6D28D9),
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Substitutos Gerais do Componente',
                          style: GoogleFonts.inter(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          '${widget.primaryProduct.name} (${_selectedIds.length} substituto(s))',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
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
                    onPressed: () => Navigator.of(context).pop(false),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                decoration: BoxDecoration(
                  color: const Color(0xFFF5F3FF),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFDDD6FE)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.info_outline, size: 15, color: Color(0xFF6D28D9)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Os substitutos marcados aqui valem automaticamente para TODOS os produtos que usam este item como insumo (além dos substitutos específicos cadastrados em cada produto).',
                        style: GoogleFonts.inter(
                          fontSize: 11.3,
                          color: const Color(0xFF5B21B6),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _searchController,
                onChanged: (v) => setState(() => _searchQuery = v),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: 'Pesquisar componente substituto por código interno, nome ou P/N...',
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
              if (trimmedQuery.isEmpty && filtered.length > 150)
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
                    label: Text('Salvar Substitutos (${_selectedIds.length})'),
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
