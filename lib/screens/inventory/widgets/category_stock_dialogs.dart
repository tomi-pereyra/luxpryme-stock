import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../core/constants/app_colors.dart';
import '../../../core/widgets/app_snackbar.dart';
import '../../../data/models/product_model.dart';
import '../../../data/services/inventory_service.dart';
import 'pin_confirmation_dialog.dart';

class CategoryStockDialogs {
  /// Seletor rápido de categoria quando um item tem estoque dividido entre 2+ categorias.
  /// Retorna `(categoryId, categoryName)` escolhido, ou `null` se cancelado.
  static Future<({String categoryId, String categoryName})?> pickCategory(
    BuildContext context, {
    required ProductModel product,
    required String actionTitle,
    Map<String, String>? categoryNameMap,
    String? preferredCategoryId,
    bool requirePositiveStock = false,
  }) async {
    final ids = product.hasCategorySplit
        ? List<String>.from(product.splitCategoryKeys)
        : List<String>.from(product.categoryIds);
    if (ids.isEmpty) return null;

    // Coloca a categoria atualmente filtrada (se houver) no topo para agilizar
    if (preferredCategoryId != null && ids.contains(preferredCategoryId)) {
      ids.remove(preferredCategoryId);
      ids.insert(0, preferredCategoryId);
    }

    String resolveName(String cid) {
      if (ProductModel.isLocalSplitKey(cid)) {
        return ProductModel.localSplitName(cid);
      }
      return categoryNameMap?[cid] ?? InventoryService.instance.getCategoryNameById(cid);
    }

    return showDialog<({String categoryId, String categoryName})>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: AppColors.primaryContainer,
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(Icons.category_outlined, color: AppColors.primary, size: 20),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                actionTitle,
                style: GoogleFonts.inter(fontSize: 15, fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  product.name,
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Total geral: ${ProductModel.formatQuantity(product.quantity, useThousandSeparator: true)} ${product.unitSymbol} — escolha qual categoria deseja movimentar:',
                  style: GoogleFonts.inter(fontSize: 12, color: AppColors.textSecondary),
                ),
                const SizedBox(height: 12),
                ...ids.map((cid) {
                  final isLocal = ProductModel.isLocalSplitKey(cid);
                  final catName = resolveName(cid);
                  final catQty = product.quantityForCategory(cid);
                  final isPreferred = cid == preferredCategoryId;
                  final disabled = requirePositiveStock && catQty <= 0;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: InkWell(
                      onTap: disabled
                          ? null
                          : () => Navigator.of(ctx).pop((categoryId: cid, categoryName: catName)),
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                        decoration: BoxDecoration(
                          color: disabled
                              ? Colors.grey.shade100
                              : (isPreferred ? AppColors.primaryContainer.withValues(alpha: 0.45) : Colors.white),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: disabled
                                ? AppColors.border
                                : (isPreferred ? AppColors.primary : AppColors.border),
                            width: isPreferred ? 1.5 : 1,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              isLocal ? Icons.bookmark_outline : Icons.label_outline,
                              size: 18,
                              color: disabled
                                  ? AppColors.textMuted
                                  : (isLocal ? const Color(0xFF7C3AED) : AppColors.primary),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Wrap(
                                    spacing: 6,
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    children: [
                                      Text(
                                        catName,
                                        style: GoogleFonts.inter(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w700,
                                          color: disabled ? AppColors.textMuted : AppColors.textPrimary,
                                        ),
                                      ),
                                      if (isLocal)
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFEDE9FE),
                                            borderRadius: BorderRadius.circular(4),
                                          ),
                                          child: Text(
                                            'Particular',
                                            style: GoogleFonts.inter(
                                              fontSize: 9.5,
                                              fontWeight: FontWeight.w700,
                                              color: const Color(0xFF6D28D9),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                  if (isPreferred)
                                    Text(
                                      'Filtro ativo na tela',
                                      style: GoogleFonts.inter(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w600,
                                        color: AppColors.primary,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: catQty > 0
                                    ? AppColors.stockNormal.withValues(alpha: 0.12)
                                    : AppColors.stockZero.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                '${ProductModel.formatQuantity(catQty, useThousandSeparator: true)} ${product.unitSymbol}',
                                style: GoogleFonts.inter(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w800,
                                  color: catQty > 0 ? AppColors.stockNormal : AppColors.stockZero,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(null),
            child: const Text('Cancelar'),
          ),
        ],
      ),
    );
  }

  /// Diálogo para transferir quantidade de uma categoria para outra dentro do MESMO produto.
  /// Regra de PIN: até 1 unidade/medida (<= 1) é direta sem PIN; acima de 1 exige PIN de 4 dígitos.
  static Future<bool> showTransferDialog(
    BuildContext context, {
    required ProductModel product,
    Map<String, String>? categoryNameMap,
  }) async {
    final liveProduct = InventoryService.instance.getProductById(product.id) ?? product;
    final availableKeys = liveProduct.hasCategorySplit
        ? liveProduct.splitCategoryKeys
        : liveProduct.categoryIds;
    if (availableKeys.length < 2) {
      AppSnackBar.show(
        context,
        backgroundColor: AppColors.stockZero,
        message: 'Adicione pelo menos 2 categorias (normais ou particulares) ao item para transferir saldo entre elas.',
      );
      return false;
    }

    final result = await showDialog<bool>(
      context: context,
      builder: (_) => _TransferBetweenCategoriesDialog(
        product: liveProduct,
        categoryNameMap: categoryNameMap,
      ),
    );
    return result == true;
  }
}

class _TransferBetweenCategoriesDialog extends StatefulWidget {
  final ProductModel product;
  final Map<String, String>? categoryNameMap;

  const _TransferBetweenCategoriesDialog({
    required this.product,
    this.categoryNameMap,
  });

  @override
  State<_TransferBetweenCategoriesDialog> createState() =>
      _TransferBetweenCategoriesDialogState();
}

class _TransferBetweenCategoriesDialogState
    extends State<_TransferBetweenCategoriesDialog> {
  late String _fromCategoryId;
  late String _toCategoryId;
  final TextEditingController _amountController = TextEditingController(text: '1');
  final TextEditingController _notesController = TextEditingController();
  bool _isSaving = false;
  String? _errorMessage;

  List<String> get _catIds => widget.product.hasCategorySplit
      ? widget.product.splitCategoryKeys
      : widget.product.categoryIds;

  String _catName(String cid) {
    if (ProductModel.isLocalSplitKey(cid)) {
      return ProductModel.localSplitName(cid);
    }
    return widget.categoryNameMap?[cid] ?? InventoryService.instance.getCategoryNameById(cid);
  }

  double _availableIn(String cid) {
    if (widget.product.hasCategorySplit) {
      return widget.product.quantityForCategory(cid);
    }
    return widget.product.quantity;
  }

  @override
  void initState() {
    super.initState();
    // Escolhe como origem a primeira categoria com saldo > 0 (se já dividido)
    String initialFrom = _catIds.first;
    if (widget.product.hasCategorySplit) {
      for (final cid in _catIds) {
        if (widget.product.quantityForCategory(cid) > 0) {
          initialFrom = cid;
          break;
        }
      }
    }
    _fromCategoryId = initialFrom;
    _toCategoryId = _catIds.firstWhere((c) => c != _fromCategoryId, orElse: () => _catIds.last);
  }

  @override
  void dispose() {
    _amountController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final parsed = ProductModel.parseQuantity(_amountController.text);
    if (parsed == null || parsed <= 0) {
      setState(() => _errorMessage = 'Digite uma quantidade válida maior que zero.');
      return;
    }
    if (!widget.product.allowsDecimals && parsed != parsed.roundToDouble()) {
      setState(() => _errorMessage = 'Para produtos em Unidade (un), informe um número inteiro.');
      return;
    }
    if (_fromCategoryId == _toCategoryId) {
      setState(() => _errorMessage = 'Selecione categorias diferentes para origem e destino.');
      return;
    }

    final available = _availableIn(_fromCategoryId);
    if (parsed > available) {
      setState(() {
        _errorMessage =
            'Saldo insuficiente em "${_catName(_fromCategoryId)}": disponível ${ProductModel.formatQuantity(available)} ${widget.product.unitSymbol}.';
      });
      return;
    }

    // Regra de PIN: <= 1 é direto sem PIN; > 1 exige PIN de 4 dígitos
    String? pin;
    if (parsed > 1) {
      pin = await PinConfirmationDialog.show(
        context,
        title: 'Confirmar Transferência',
        subtitle:
            'Transferências acima de 1 ${widget.product.unitSymbol} exigem autorização por PIN de 4 dígitos:',
        itemName:
            '${widget.product.name}\n${ProductModel.formatQuantity(parsed)} ${widget.product.unitSymbol}: ${_catName(_fromCategoryId)} → ${_catName(_toCategoryId)}',
        actionLabel: 'Transferir',
        actionColor: AppColors.primary,
        actionIcon: Icons.swap_horiz,
      );
      if (pin == null || !mounted) return;
    }

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });

    try {
      await InventoryService.instance.transferBetweenCategories(
        productId: widget.product.id,
        fromCategoryId: _fromCategoryId,
        toCategoryId: _toCategoryId,
        amount: parsed,
        pin: pin,
        notes: _notesController.text.trim().isNotEmpty ? _notesController.text.trim() : null,
      );

      if (mounted) {
        Navigator.of(context).pop(true);
        AppSnackBar.show(
          context,
          backgroundColor: AppColors.stockNormal,
          icon: Icons.swap_horiz,
          message:
              'Transferido ${ProductModel.formatQuantity(parsed)} ${widget.product.unitSymbol}: ${_catName(_fromCategoryId)} → ${_catName(_toCategoryId)}',
          duration: const Duration(milliseconds: 2800),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = e.toString().replaceAll('Exception: ', '');
          _isSaving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final unit = widget.product.unitSymbol;
    final availableFrom = _availableIn(_fromCategoryId);
    final parsedNow = ProductModel.parseQuantity(_amountController.text) ?? 0;
    final requiresPin = parsedNow > 1;

    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: AppColors.primaryContainer,
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Icon(Icons.swap_horiz, color: AppColors.primary, size: 22),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Transferir entre Categorias',
                  style: GoogleFonts.inter(fontSize: 15.5, fontWeight: FontWeight.w800),
                ),
                Text(
                  widget.product.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(fontSize: 12, color: AppColors.textSecondary),
                ),
              ],
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!widget.product.hasCategorySplit)
                Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEFF6FF),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFBFDBFE)),
                  ),
                  child: Text(
                    'Este item ainda está com saldo unificado (${ProductModel.formatQuantity(widget.product.quantity, useThousandSeparator: true)} $unit). Ao transferir, o estoque será separado automaticamente entre as categorias.',
                    style: GoogleFonts.inter(fontSize: 11.5, color: const Color(0xFF1E40AF)),
                  ),
                ),
              Text(
                'Categoria de Origem (Retirar de):',
                style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              DropdownButtonFormField<String>(
                initialValue: _fromCategoryId,
                isExpanded: true,
                decoration: const InputDecoration(
                  isDense: true,
                  contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                ),
                items: _catIds.map((cid) {
                  return DropdownMenuItem(
                    value: cid,
                    child: Text(
                      '${_catName(cid)} (${ProductModel.formatQuantity(_availableIn(cid), useThousandSeparator: true)} $unit)',
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(fontSize: 13),
                    ),
                  );
                }).toList(),
                onChanged: (val) {
                  if (val == null) return;
                  setState(() {
                    _fromCategoryId = val;
                    if (_toCategoryId == val) {
                      _toCategoryId = _catIds.firstWhere((c) => c != val);
                    }
                    _errorMessage = null;
                  });
                },
              ),
              const SizedBox(height: 12),
              Text(
                'Categoria de Destino (Enviar para):',
                style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              DropdownButtonFormField<String>(
                initialValue: _toCategoryId,
                isExpanded: true,
                decoration: const InputDecoration(
                  isDense: true,
                  contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                ),
                items: _catIds.where((c) => c != _fromCategoryId).map((cid) {
                  final destQty = widget.product.hasCategorySplit
                      ? widget.product.quantityForCategory(cid)
                      : 0.0;
                  return DropdownMenuItem(
                    value: cid,
                    child: Text(
                      '${_catName(cid)} (${ProductModel.formatQuantity(destQty, useThousandSeparator: true)} $unit)',
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(fontSize: 13),
                    ),
                  );
                }).toList(),
                onChanged: (val) {
                  if (val == null) return;
                  setState(() {
                    _toCategoryId = val;
                    _errorMessage = null;
                  });
                },
              ),
              const SizedBox(height: 12),
              Text(
                'Quantidade a transferir ($unit):',
                style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: _amountController,
                keyboardType: TextInputType.numberWithOptions(
                  decimal: widget.product.allowsDecimals,
                ),
                inputFormatters: [
                  widget.product.allowsDecimals
                      ? FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))
                      : FilteringTextInputFormatter.digitsOnly,
                ],
                onChanged: (_) => setState(() => _errorMessage = null),
                decoration: InputDecoration(
                  isDense: true,
                  suffixText: unit,
                  helperText:
                      'Disponível na origem: ${ProductModel.formatQuantity(availableFrom, useThousandSeparator: true)} $unit',
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final q in [1, 5, 10, 50])
                    if (q <= availableFrom)
                      ActionChip(
                        visualDensity: VisualDensity.compact,
                        label: Text('$q $unit', style: GoogleFonts.inter(fontSize: 11.5, fontWeight: FontWeight.w600)),
                        onPressed: () {
                          setState(() {
                            _amountController.text = '$q';
                            _errorMessage = null;
                          });
                        },
                      ),
                  if (availableFrom > 0)
                    ActionChip(
                      visualDensity: VisualDensity.compact,
                      label: Text(
                        'Tudo (${ProductModel.formatQuantity(availableFrom)})',
                        style: GoogleFonts.inter(fontSize: 11.5, fontWeight: FontWeight.w700),
                      ),
                      onPressed: () {
                        setState(() {
                          _amountController.text = ProductModel.formatQuantity(availableFrom);
                          _errorMessage = null;
                        });
                      },
                    ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _notesController,
                decoration: const InputDecoration(
                  isDense: true,
                  labelText: 'Observação (opcional)',
                  hintText: 'Ex: Placas revisadas e aprovadas',
                ),
              ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: requiresPin
                      ? const Color(0xFFFEF3C7)
                      : AppColors.stockNormal.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    Icon(
                      requiresPin ? Icons.lock_outline : Icons.bolt,
                      size: 16,
                      color: requiresPin ? const Color(0xFFB45309) : AppColors.stockNormal,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        requiresPin
                            ? 'Quantidade acima de 1 $unit: será solicitado PIN de 4 dígitos.'
                            : 'Até 1 $unit: transferência direta sem PIN.',
                        style: GoogleFonts.inter(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: requiresPin ? const Color(0xFFB45309) : AppColors.stockNormal,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (_errorMessage != null) ...[
                const SizedBox(height: 10),
                Text(
                  _errorMessage!,
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppColors.stockZero,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isSaving ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancelar'),
        ),
        ElevatedButton.icon(
          onPressed: _isSaving ? null : _submit,
          icon: _isSaving
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                )
              : Icon(requiresPin ? Icons.lock_open : Icons.swap_horiz, size: 18),
          label: Text(requiresPin ? 'Transferir (PIN)' : 'Transferir'),
        ),
      ],
    );
  }
}
