import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../core/constants/app_colors.dart';
import '../../../core/widgets/app_snackbar.dart';
import '../../../data/models/category_model.dart';
import '../../../data/models/product_group_model.dart';
import '../../../data/models/product_model.dart';
import '../../../data/services/inventory_service.dart';
import 'categories_manage_dialog.dart';
import 'manage_bom_dialog.dart';
import 'manage_general_substitutes_dialog.dart';
import 'pin_confirmation_dialog.dart';

class ProductFormDialog extends StatefulWidget {
  final ProductModel? productToEdit;
  final List<CategoryModel> categories;
  final String? initialCategoryId;
  final String? initialSectorId;

  const ProductFormDialog({
    super.key,
    this.productToEdit,
    required this.categories,
    this.initialCategoryId,
    this.initialSectorId,
  });

  @override
  State<ProductFormDialog> createState() => _ProductFormDialogState();
}

class _ProductFormDialogState extends State<ProductFormDialog> {
  final _formKey = GlobalKey<FormState>();

  late TextEditingController _nameController;
  late TextEditingController _internalCodeController;
  late TextEditingController _manufacturerCodeController;
  late TextEditingController _quantityController;
  late TextEditingController _minQuantityController;
  late TextEditingController _locationController;
  late TextEditingController _notesController;

  late Set<String> _selectedMasterCategories;
  late Set<String> _selectedCategoryIds;
  late Set<String> _selectedSubcategories;
  late Set<String> _selectedGroupIds;
  late String _selectedUnit;
  bool _splitByCategory = false;
  final List<String> _splitKeys = [];
  final Map<String, TextEditingController> _catQtyControllers = {};
  final TextEditingController _newLocalCategoryController = TextEditingController();
  final Set<String> _extraAvailableSubcategories = {};
  bool _showAllSectorCategories = false;
  bool _isLoading = false;
  String? _errorMessage;
  late final Stream<List<CategoryModel>> _categoriesStream;
  late final Stream<List<ProductGroupModel>> _groupsStream;

  bool get isEditing => widget.productToEdit != null;

  bool get _isCategorySplitActive => _splitByCategory && _splitKeys.length >= 2;

  TextEditingController _controllerForCategory(String key, {double initial = 0}) {
    return _catQtyControllers.putIfAbsent(
      key,
      () => TextEditingController(text: ProductModel.formatQuantity(initial)),
    );
  }

  double _computeSplitTotal() {
    double sum = 0;
    for (final key in _splitKeys) {
      final ctrl = _catQtyControllers[key];
      final val = ctrl != null ? (ProductModel.parseQuantity(ctrl.text) ?? 0.0) : 0.0;
      if (val > 0) sum += val;
    }
    return (sum * 1000).roundToDouble() / 1000;
  }

  void _syncTotalFromSplit() {
    if (!_isCategorySplitActive) return;
    final total = _computeSplitTotal();
    _quantityController.text = ProductModel.formatQuantity(total);
  }

  void _addLocalSplitCategory() {
    final rawName = _newLocalCategoryController.text.trim();
    if (rawName.isEmpty) return;
    final normNew = ProductModel.normalizeSearchText(rawName);
    final alreadyExists = _splitKeys.any((k) {
      final existingName = InventoryService.instance.getCategoryNameById(k);
      return ProductModel.normalizeSearchText(existingName) == normNew;
    });
    if (alreadyExists) {
      setState(() {
        _errorMessage = 'Já existe uma categoria "$rawName" na divisão deste item.';
      });
      return;
    }

    final key = ProductModel.localSplitKey(rawName);
    setState(() {
      final double initialVal;
      if (_splitKeys.isEmpty) {
        initialVal = ProductModel.parseQuantity(_quantityController.text) ?? 0.0;
      } else {
        initialVal = 0.0;
      }
      _splitKeys.add(key);
      _controllerForCategory(key, initial: initialVal);
      _newLocalCategoryController.clear();
      _errorMessage = null;
      _syncTotalFromSplit();
    });
  }

  void _removeSplitKey(String key) {
    final val = ProductModel.parseQuantity(_catQtyControllers[key]?.text ?? '0') ?? 0.0;
    if (val > 0) {
      final name = InventoryService.instance.getCategoryNameById(key);
      setState(() {
        _errorMessage =
            'Zere ou transfira o saldo (${ProductModel.formatQuantity(val)} $_selectedUnit) de "$name" antes de remover da divisão.';
      });
      return;
    }
    setState(() {
      _splitKeys.remove(key);
      _errorMessage = null;
      _syncTotalFromSplit();
    });
  }

  /// Troca a categoria [oldKey] por [newCatId] mantendo (ou somando) o saldo na separação
  /// e atualizando também as categorias principais selecionadas do produto.
  void _swapSplitCategory(String oldKey, String newCatId) {
    final oldVal = ProductModel.parseQuantity(_catQtyControllers[oldKey]?.text ?? '0') ?? 0.0;
    final oldIdx = _splitKeys.indexOf(oldKey);
    if (oldIdx == -1) return;

    setState(() {
      // Atualiza categorias principais (remove oldKey se não for particular e garante newCatId)
      if (!ProductModel.isLocalSplitKey(oldKey)) {
        _selectedCategoryIds.remove(oldKey);
      }
      _selectedCategoryIds.add(newCatId);

      // Atualiza separação de estoque
      if (_splitKeys.contains(newCatId)) {
        final existingTarget =
            ProductModel.parseQuantity(_catQtyControllers[newCatId]?.text ?? '0') ?? 0.0;
        final merged = ((existingTarget + oldVal) * 1000).roundToDouble() / 1000;
        _controllerForCategory(newCatId).text = ProductModel.formatQuantity(merged);
        _splitKeys.removeAt(oldIdx);
      } else {
        _splitKeys[oldIdx] = newCatId;
        _controllerForCategory(newCatId).text = ProductModel.formatQuantity(oldVal);
      }
      _catQtyControllers[oldKey]?.text = '0';
      _errorMessage = null;
      _syncTotalFromSplit();
    });
  }

  Future<void> _openSwapSplitCategoryDialog(
    String oldKey,
    List<CategoryModel> availableCategories,
  ) async {
    final oldName = ProductModel.isLocalSplitKey(oldKey)
        ? ProductModel.localSplitName(oldKey)
        : InventoryService.instance.getCategoryNameById(oldKey);
    final oldVal = ProductModel.parseQuantity(_catQtyControllers[oldKey]?.text ?? '0') ?? 0.0;

    // Prioriza categorias já marcadas no produto com saldo 0 (ex.: recém-adicionada para substituir)
    final candidates = availableCategories.where((c) => c.id != oldKey).toList()
      ..sort((a, b) {
        final aInSelected = _selectedCategoryIds.contains(a.id) ? 0 : 1;
        final bInSelected = _selectedCategoryIds.contains(b.id) ? 0 : 1;
        if (aInSelected != bInSelected) return aInSelected.compareTo(bInSelected);
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });

    if (candidates.isEmpty) {
      setState(() {
        _errorMessage = 'Cadastre outra categoria antes de trocar "$oldName".';
      });
      return;
    }

    final pickedId = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            const Icon(Icons.swap_horiz_rounded, color: AppColors.primary, size: 22),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Trocar "$oldName"',
                style: GoogleFonts.inter(fontWeight: FontWeight.w700, fontSize: 16),
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 360,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 360),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Escolha a nova categoria para receber o saldo de ${ProductModel.formatQuantity(oldVal)} $_selectedUnit (atualiza tanto a categoria principal quanto a separação):',
                  style: GoogleFonts.inter(fontSize: 12.5, color: AppColors.textSecondary),
                ),
                const SizedBox(height: 10),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: candidates.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, i) {
                      final c = candidates[i];
                      final alreadyInSplit = _splitKeys.contains(c.id);
                      final existingQty = alreadyInSplit
                          ? (ProductModel.parseQuantity(_catQtyControllers[c.id]?.text ?? '0') ?? 0.0)
                          : null;
                      return ListTile(
                        dense: true,
                        leading: Icon(
                          alreadyInSplit ? Icons.merge_type : Icons.label_outline,
                          size: 18,
                          color: alreadyInSplit ? const Color(0xFF7C3AED) : AppColors.primary,
                        ),
                        title: Text(
                          c.name,
                          style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600),
                        ),
                        subtitle: alreadyInSplit
                            ? Text(
                                'Já está na separação (${ProductModel.formatQuantity(existingQty ?? 0)} $_selectedUnit) — soma o saldo',
                                style: GoogleFonts.inter(fontSize: 11, color: AppColors.textSecondary),
                              )
                            : null,
                        onTap: () => Navigator.of(ctx).pop(c.id),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancelar'),
          ),
        ],
      ),
    );

    if (pickedId != null && mounted) {
      _swapSplitCategory(oldKey, pickedId);
    }
  }

  @override
  void initState() {
    super.initState();
    _categoriesStream = InventoryService.instance.streamCategories();
    _groupsStream = InventoryService.instance.streamProductGroups();
    final p = widget.productToEdit;

    _nameController = TextEditingController(text: p?.name ?? '');
    _internalCodeController =
        TextEditingController(text: p?.internalCode ?? p?.code ?? '');
    _manufacturerCodeController =
        TextEditingController(text: p?.manufacturerCode ?? '');
    _quantityController =
        TextEditingController(text: ProductModel.formatQuantity(p?.quantity ?? 0));
    _minQuantityController =
        TextEditingController(text: ProductModel.formatQuantity(p?.minQuantity ?? 10));
    _locationController = TextEditingController(text: p?.location ?? '');
    _notesController = TextEditingController(text: p?.notes ?? '');
    _selectedUnit = ProductModel.normalizeUnit(p?.unit ?? 'un');

    // Inicializa categorias mestres (setores)
    if (p != null && p.masterCategories.isNotEmpty) {
      _selectedMasterCategories = Set.from(p.masterCategories);
    } else if (widget.initialSectorId != null &&
        widget.initialSectorId!.isNotEmpty &&
        widget.initialSectorId != 'todas') {
      _selectedMasterCategories = {widget.initialSectorId!};
    } else {
      _selectedMasterCategories = {'eletronica'};
    }
    if (_selectedMasterCategories.isEmpty) _selectedMasterCategories = {'eletronica'};

    // Inicializa categorias selecionadas (permite vazio caso categoria tenha sido excluída)
    if (p != null) {
      _selectedCategoryIds = Set.from(p.categoryIds);
    } else if (widget.initialCategoryId != null) {
      _selectedCategoryIds = {widget.initialCategoryId!};
    } else {
      _selectedCategoryIds = {};
    }

    // Inicializa divisão por categoria se já estiver ativa no produto
    if (p != null && p.hasCategorySplit) {
      _splitByCategory = true;
      for (final key in p.splitCategoryKeys) {
        _splitKeys.add(key);
        _controllerForCategory(key, initial: p.quantityForCategory(key));
      }
      _syncTotalFromSplit();
    }

    // Inicializa grupos aos quais o produto pertence
    if (p != null && p.id.isNotEmpty) {
      _selectedGroupIds = InventoryService.instance
          .getGroupsForProduct(p.id)
          .map((g) => g.id)
          .toSet();
    } else {
      _selectedGroupIds = {};
    }

    // Inicializa sub-categorias selecionadas (suporta múltiplas)
    final initialSubs = <String>{};
    if (p != null) {
      initialSubs.addAll(p.subcategories);
      if (p.subcategory != null && p.subcategory!.trim().isNotEmpty) {
        initialSubs.add(p.subcategory!.trim());
      }
    }
    _selectedSubcategories = initialSubs;
    _extraAvailableSubcategories.addAll(initialSubs);
  }

  @override
  void dispose() {
    _nameController.dispose();
    _internalCodeController.dispose();
    _manufacturerCodeController.dispose();
    _quantityController.dispose();
    _minQuantityController.dispose();
    _locationController.dispose();
    _notesController.dispose();
    _newLocalCategoryController.dispose();
    for (final ctrl in _catQtyControllers.values) {
      ctrl.dispose();
    }
    super.dispose();
  }

  void _openNewSubcategoryDialog() {
    final subController = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Nova Sub-categoria',
          style: GoogleFonts.inter(fontWeight: FontWeight.w700, fontSize: 18),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Digite o nome da sub-categoria para associar ao item:',
              style: GoogleFonts.inter(fontSize: 13, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: subController,
              autofocus: true,
              decoration: const InputDecoration(
                hintText: 'Ex: Resistores, Bornes, Controladoras...',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            onPressed: () {
              final text = subController.text.trim();
              if (text.isNotEmpty) {
                setState(() {
                  _extraAvailableSubcategories.add(text);
                  _selectedSubcategories.add(text);
                });
                Navigator.pop(ctx);
              }
            },
            child: const Text('Adicionar'),
          ),
        ],
      ),
    );
  }

  Future<void> _handleSave() async {
    if (!_formKey.currentState!.validate()) return;

    final bool allowsDec = _selectedUnit != 'un';
    final double? parsedMinQty = ProductModel.parseQuantity(_minQuantityController.text);
    final double minQty = parsedMinQty != null
        ? (allowsDec ? parsedMinQty : parsedMinQty.roundToDouble())
        : 10;

    final liveCategories = InventoryService.instance.currentCategories.isNotEmpty
        ? InventoryService.instance.currentCategories
        : widget.categories;
    final validSelectedIds = _selectedCategoryIds
        .where((cid) => liveCategories.any((c) => c.id == cid))
        .toList();

    Map<String, double> finalCategoryQuantities = const {};
    double qty;

    if (_splitByCategory) {
      // Filtra apenas chaves válidas (particulares '__local__:' ou categorias normais selecionadas)
      final effectiveSplitKeys = _splitKeys.where((k) {
        if (ProductModel.isLocalSplitKey(k)) return true;
        return validSelectedIds.contains(k);
      }).toList();

      if (effectiveSplitKeys.length < 2) {
        setState(() {
          _errorMessage =
              'Para separar o estoque, inclua pelo menos 2 categorias (normais ou particulares) ou desative "Separar estoque por categoria".';
        });
        return;
      }

      final map = <String, double>{};
      for (final key in effectiveSplitKeys) {
        final rawText = _catQtyControllers[key]?.text ?? '0';
        final parsed = ProductModel.parseQuantity(rawText);
        if (parsed == null || parsed < 0) {
          final catName = InventoryService.instance.getCategoryNameById(key);
          setState(() {
            _errorMessage = 'Quantidade inválida na categoria "$catName".';
          });
          return;
        }
        map[key] = allowsDec ? parsed : parsed.roundToDouble();
      }
      finalCategoryQuantities = Map.unmodifiable(map);
      qty = ProductModel.sumCategoryQuantities(finalCategoryQuantities);
    } else {
      final double? parsedQty = ProductModel.parseQuantity(_quantityController.text);
      qty = parsedQty != null
          ? (allowsDec ? parsedQty : parsedQty.roundToDouble())
          : 0;
    }

    if (qty < 0) {
      setState(() {
        _errorMessage = 'A quantidade não pode ser negativa.';
      });
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final categoryNameList = liveCategories
          .where((c) => validSelectedIds.contains(c.id))
          .map((c) => c.name)
          .toList();

      final internalCode = _internalCodeController.text.trim().isEmpty
          ? null
          : _internalCodeController.text.trim();
      final manufacturerCode = _manufacturerCodeController.text.trim().isEmpty
          ? null
          : _manufacturerCodeController.text.trim();

      final subcategoriesList = _selectedSubcategories.toList();
      final subcategory = subcategoriesList.isNotEmpty ? subcategoriesList.first : null;

      final productId = isEditing
          ? widget.productToEdit!.id
          : 'prod-${DateTime.now().millisecondsSinceEpoch}';

      final product = ProductModel(
        id: productId,
        name: _nameController.text.trim(),
        code: internalCode ?? manufacturerCode,
        internalCode: internalCode,
        manufacturerCode: manufacturerCode,
        barcode: widget.productToEdit?.barcode,
        masterCategories: _selectedMasterCategories.toList(),
        categoryIds: validSelectedIds,
        categoryNames: categoryNameList,
        subcategories: subcategoriesList,
        subcategory: subcategory,
        quantity: qty,
        minQuantity: minQty,
        unit: _selectedUnit,
        location: _locationController.text.trim().isEmpty
            ? null
            : _locationController.text.trim(),
        notes: _notesController.text.trim().isEmpty
            ? null
            : _notesController.text.trim(),
        isArchived: widget.productToEdit?.isArchived ?? false,
        createdAt: widget.productToEdit?.createdAt,
        categoryQuantities: finalCategoryQuantities,
      );

      if (isEditing) {
        await InventoryService.instance.updateProduct(product);
        await InventoryService.instance.setProductGroups(
          product.id,
          _selectedGroupIds.toList(),
        );
      } else {
        // Exige autenticação por PIN de 4 dígitos para cadastrar novo produto
        final pin = await PinConfirmationDialog.show(
          context,
          title: 'Confirmar Cadastro',
          subtitle: 'Digite seu PIN de 4 dígitos para autorizar a adição do novo produto:',
          itemName: product.name,
          actionLabel: 'Cadastrar',
          actionColor: AppColors.primary,
          actionIcon: Icons.add_box_outlined,
        );

        if (pin == null) {
          // Cancelado pelo usuário
          setState(() => _isLoading = false);
          return;
        }

        await InventoryService.instance.createProduct(product, pin: pin);
        if (_selectedGroupIds.isNotEmpty) {
          await InventoryService.instance.setProductGroups(
            product.id,
            _selectedGroupIds.toList(),
          );
        }
      }

      if (mounted) {
        Navigator.of(context).pop(true);
        AppSnackBar.show(
          context,
          backgroundColor: AppColors.stockNormal,
          icon: Icons.check_circle_outline,
          message: isEditing ? 'Item atualizado com sucesso!' : 'Novo item adicionado ao estoque!',
          duration: const Duration(milliseconds: 2400),
        );
      }
    } catch (e) {
      setState(() {
        _errorMessage = e.toString().replaceAll('Exception: ', '');
      });
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Widget _buildUnitCategoryChip({
    required String label,
    required IconData icon,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected ? AppColors.primaryContainer : Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isSelected ? AppColors.primary : AppColors.border,
            width: isSelected ? 1.5 : 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 16,
              color: isSelected ? AppColors.primaryDark : AppColors.textSecondary,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: GoogleFonts.inter(
                fontSize: 12,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                color: isSelected ? AppColors.primaryDark : AppColors.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isMobile = MediaQuery.of(context).size.width < 600;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 20),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 580, maxHeight: 760),
        child: Column(
          children: [
            // Header
            Padding(
              padding: EdgeInsets.fromLTRB(isMobile ? 16 : 24, 16, 12, 12),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: AppColors.primaryContainer,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(
                      isEditing ? Icons.edit_note : Icons.add_box_outlined,
                      color: AppColors.primary,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      isEditing ? 'Editar Produto' : 'Cadastrar Novo Produto',
                      style: GoogleFonts.inter(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: AppColors.textSecondary),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: AppColors.border),

            // Form Body
            Expanded(
              child: SingleChildScrollView(
                padding: EdgeInsets.all(isMobile ? 16 : 24),
                child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_errorMessage != null) ...[
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFEE2E2),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFFFCA5A5)),
                          ),
                          child: Text(
                            _errorMessage!,
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              color: const Color(0xFF991B1B),
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],

                      // Nome do Produto
                      Text(
                        'Nome do Componente ou Placa *',
                        style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 6),
                      TextFormField(
                        controller: _nameController,
                        decoration: const InputDecoration(
                          hintText: 'Ex: Resistor 10k 1% 0805 ou PCB Controladora V2',
                        ),
                        validator: (val) {
                          if (val == null || val.trim().isEmpty) {
                            return 'Informe o nome do item';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 16),

                      // Códigos (Interno e Fabricante)
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Código Interno (Cód. Int)',
                                  style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600),
                                ),
                                const SizedBox(height: 6),
                                TextFormField(
                                  controller: _internalCodeController,
                                  decoration: const InputDecoration(
                                    hintText: 'Ex: 1001, 1002',
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Código Fabricante / P/N',
                                  style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600),
                                ),
                                const SizedBox(height: 6),
                                TextFormField(
                                  controller: _manufacturerCodeController,
                                  decoration: const InputDecoration(
                                    hintText: 'Ex: PN-1001, COMP-A',
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 18),

                      // Setor / Setores
                      Text(
                        'Setor (Pode marcar mais de um) *',
                        style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppColors.background,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: InventoryService.instance.masterCategories.map((mc) {
                            final isSelected = _selectedMasterCategories.contains(mc.id);
                            return FilterChip(
                              avatar: Icon(mc.icon, size: 16, color: isSelected ? mc.color : AppColors.textSecondary),
                              label: Text(mc.name),
                              selected: isSelected,
                              selectedColor: mc.color.withValues(alpha: 0.15),
                              checkmarkColor: mc.color,
                              labelStyle: GoogleFonts.inter(
                                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                                color: isSelected ? mc.color : AppColors.textPrimary,
                              ),
                              onSelected: (val) {
                                setState(() {
                                  if (val) {
                                    if (mc.id == 'outros') {
                                      _selectedMasterCategories.clear();
                                      _selectedMasterCategories.add('outros');
                                    } else {
                                      _selectedMasterCategories.add(mc.id);
                                      _selectedMasterCategories.remove('outros');
                                    }
                                  } else {
                                    if (_selectedMasterCategories.length > 1) {
                                      _selectedMasterCategories.remove(mc.id);
                                    }
                                  }
                                });
                              },
                            );
                          }).toList(),
                        ),
                      ),
                      const SizedBox(height: 18),

                      // Múltiplas Categorias (Sincronizadas em Tempo Real e Filtradas por Setor)
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          Text(
                            'Categorias (Opcional / Múltiplas)',
                            style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600),
                          ),
                          Wrap(
                            spacing: 12,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              InkWell(
                                onTap: () {
                                  setState(() {
                                    _showAllSectorCategories = !_showAllSectorCategories;
                                  });
                                },
                                child: Text(
                                  _showAllSectorCategories ? 'Só deste setor' : 'Ver todas',
                                  style: GoogleFonts.inter(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ),
                              InkWell(
                                onTap: () async {
                                  final firstSector = _selectedMasterCategories.isNotEmpty
                                      ? _selectedMasterCategories.first
                                      : null;
                                  await showDialog(
                                    context: context,
                                    builder: (_) => CategoriesManageDialog(
                                      initialSectorId: firstSector,
                                    ),
                                  );
                                  if (mounted) setState(() {});
                                },
                                child: Text(
                                  '+ Gerenciar categorias',
                                  style: GoogleFonts.inter(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.primary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),

                      StreamBuilder<List<CategoryModel>>(
                        stream: _categoriesStream,
                        initialData: InventoryService.instance.currentCategories.isNotEmpty
                            ? InventoryService.instance.currentCategories
                            : widget.categories,
                        builder: (context, catSnap) {
                          final liveCats = catSnap.data ??
                              (InventoryService.instance.currentCategories.isNotEmpty
                                  ? InventoryService.instance.currentCategories
                                  : widget.categories);

                          List<CategoryModel> visibleCats;
                          if (_showAllSectorCategories) {
                            visibleCats = liveCats;
                          } else {
                            final sectorSet = <CategoryModel>{};
                            for (final sId in _selectedMasterCategories) {
                              sectorSet.addAll(
                                InventoryService.instance.getCategoriesForSector(
                                  sId,
                                  allCategories: liveCats,
                                ),
                              );
                            }
                            for (final c in liveCats) {
                              if (_selectedCategoryIds.contains(c.id)) {
                                sectorSet.add(c);
                              }
                            }
                            visibleCats = sectorSet.isNotEmpty ? sectorSet.toList() : liveCats;
                            visibleCats.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
                          }

                          if (visibleCats.isEmpty) {
                            return Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: AppColors.background,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: AppColors.border),
                              ),
                              child: Text(
                                'Nenhuma categoria neste setor. Clique em "+ Gerenciar categorias" para criar.',
                                style: GoogleFonts.inter(fontSize: 12, color: AppColors.textSecondary),
                              ),
                            );
                          }

                          return Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: AppColors.background,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: AppColors.border),
                            ),
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: visibleCats.map((cat) {
                                final isSelected = _selectedCategoryIds.contains(cat.id);
                                return FilterChip(
                                  label: Text(
                                    cat.name,
                                    style: GoogleFonts.inter(
                                      fontSize: 12,
                                      fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                                      color: isSelected ? AppColors.primaryDark : AppColors.textPrimary,
                                    ),
                                  ),
                                  selected: isSelected,
                                  selectedColor: AppColors.primaryContainer,
                                  checkmarkColor: AppColors.primary,
                                  side: BorderSide(
                                    color: isSelected ? AppColors.primary : AppColors.border,
                                  ),
                                  onSelected: (selected) {
                                    if (selected) {
                                      setState(() {
                                        _selectedCategoryIds.add(cat.id);
                                        if (_splitByCategory && !_splitKeys.contains(cat.id)) {
                                          _splitKeys.add(cat.id);
                                          _controllerForCategory(cat.id, initial: 0);
                                          _syncTotalFromSplit();
                                        }
                                        _errorMessage = null;
                                      });
                                    } else {
                                      if (_splitByCategory && _splitKeys.contains(cat.id)) {
                                        final catVal = ProductModel.parseQuantity(
                                                _catQtyControllers[cat.id]?.text ?? '0') ??
                                            0;
                                        if (catVal > 0) {
                                          // Em vez de apenas travar, abre o seletor para trocar a categoria
                                          // mantendo o saldo também na separação de estoque!
                                          _openSwapSplitCategoryDialog(cat.id, visibleCats);
                                          return;
                                        }
                                      }
                                      setState(() {
                                        if (_splitByCategory) {
                                          _splitKeys.remove(cat.id);
                                        }
                                        _selectedCategoryIds.remove(cat.id);
                                        if (_splitByCategory) {
                                          _syncTotalFromSplit();
                                        }
                                        _errorMessage = null;
                                      });
                                    }
                                  },
                                );
                              }).toList(),
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 16),

                      // Múltiplas Sub-categorias
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          Text(
                            'Sub-categorias (Pode marcar mais de uma)',
                            style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600),
                          ),
                          InkWell(
                            onTap: _openNewSubcategoryDialog,
                            child: Text(
                              '+ Nova sub-categoria',
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: AppColors.primary,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),

                      Builder(builder: (context) {
                        final available = <String>{};
                        for (final catId in _selectedCategoryIds) {
                          final match = widget.categories.where((c) => c.id == catId);
                          if (match.isNotEmpty) {
                            available.addAll(match.first.subcategories);
                          }
                        }
                        available.addAll(_extraAvailableSubcategories);
                        available.addAll(_selectedSubcategories);

                        final sortedList = available.toList()
                          ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

                        if (sortedList.isEmpty) {
                          return Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: AppColors.background,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: AppColors.border),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.info_outline, size: 16, color: AppColors.textMuted),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'Nenhuma sub-categoria ainda. Clique em "+ Nova sub-categoria" para criar.',
                                    style: GoogleFonts.inter(fontSize: 12, color: AppColors.textSecondary),
                                  ),
                                ),
                              ],
                            ),
                          );
                        }

                        return Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AppColors.background,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: AppColors.border),
                          ),
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: sortedList.map((sub) {
                              final isSelected = _selectedSubcategories.contains(sub);
                              return FilterChip(
                                label: Text(
                                  sub,
                                  style: GoogleFonts.inter(
                                    fontSize: 12,
                                    fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                                    color: isSelected ? const Color(0xFF4338CA) : AppColors.textPrimary,
                                  ),
                                ),
                                selected: isSelected,
                                selectedColor: const Color(0xFFEEF2FF),
                                checkmarkColor: const Color(0xFF4F46E5),
                                side: BorderSide(
                                  color: isSelected ? const Color(0xFF4F46E5) : AppColors.border,
                                ),
                                onSelected: (selected) {
                                  setState(() {
                                    if (selected) {
                                      _selectedSubcategories.add(sub);
                                    } else {
                                      _selectedSubcategories.remove(sub);
                                    }
                                  });
                                },
                              );
                            }).toList(),
                          ),
                        );
                      }),
                      const SizedBox(height: 18),

                      // Forma de Contagem / Unidade de Medida
                      Text(
                        'Como Contar este Produto (Unidade de Medida Completa) *',
                        style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppColors.background,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                _buildUnitCategoryChip(
                                  label: 'Unidade (un)',
                                  icon: Icons.widgets_outlined,
                                  isSelected: _selectedUnit == 'un',
                                  onTap: () => setState(() => _selectedUnit = 'un'),
                                ),
                                _buildUnitCategoryChip(
                                  label: 'Quilo (K)',
                                  icon: Icons.scale_outlined,
                                  isSelected: _selectedUnit == 'K',
                                  onTap: () => setState(() => _selectedUnit = 'K'),
                                ),
                                _buildUnitCategoryChip(
                                  label: 'Metro (M)',
                                  icon: Icons.straighten_outlined,
                                  isSelected: _selectedUnit == 'M',
                                  onTap: () => setState(() => _selectedUnit = 'M'),
                                ),
                                _buildUnitCategoryChip(
                                  label: 'Litro (L)',
                                  icon: Icons.water_drop_outlined,
                                  isSelected: _selectedUnit == 'L',
                                  onTap: () => setState(() => _selectedUnit = 'L'),
                                ),
                              ],
                            ),
                            if (_selectedUnit != 'un') ...[
                              const SizedBox(height: 8),
                              Text(
                                'Medida completa ($_selectedUnit): você pode informar números com decimais (ex: 1,5 $_selectedUnit ou 0,25 $_selectedUnit).',
                                style: GoogleFonts.inter(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w500,
                                  color: AppColors.primaryDark,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Divisão opcional de estoque por categoria (categorias normais e/ou particulares deste item)
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: _splitByCategory
                              ? const Color(0xFFEFF6FF)
                              : AppColors.background,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: _splitByCategory
                                ? AppColors.primaryLight
                                : AppColors.border,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Icon(Icons.call_split, size: 18, color: AppColors.primary),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Separar estoque por categoria',
                                        style: GoogleFonts.inter(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w700,
                                          color: AppColors.textPrimary,
                                        ),
                                      ),
                                      Text(
                                        'Use categorias normais e/ou crie categorias particulares só para este item.',
                                        style: GoogleFonts.inter(
                                          fontSize: 11,
                                          color: AppColors.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Switch(
                                  value: _splitByCategory,
                                  onChanged: (val) {
                                    setState(() {
                                      _splitByCategory = val;
                                      if (val) {
                                        final currentTotal =
                                            ProductModel.parseQuantity(_quantityController.text) ?? 0.0;
                                        if (_splitKeys.isEmpty) {
                                          _splitKeys.addAll(_selectedCategoryIds);
                                        }
                                        bool anyExistingNonZero = false;
                                        for (final key in _splitKeys) {
                                          final v = ProductModel.parseQuantity(
                                                  _catQtyControllers[key]?.text ?? '') ??
                                              0.0;
                                          if (v > 0) anyExistingNonZero = true;
                                        }
                                        for (int i = 0; i < _splitKeys.length; i++) {
                                          final key = _splitKeys[i];
                                          if (!anyExistingNonZero) {
                                            final ctrl = _controllerForCategory(key);
                                            ctrl.text = ProductModel.formatQuantity(
                                              i == 0 ? currentTotal : 0,
                                            );
                                          } else {
                                            _controllerForCategory(key, initial: 0);
                                          }
                                        }
                                        _syncTotalFromSplit();
                                      } else {
                                        if (_splitKeys.isNotEmpty) {
                                          final total = _computeSplitTotal();
                                          _quantityController.text =
                                              ProductModel.formatQuantity(total);
                                        }
                                      }
                                    });
                                  },
                                ),
                              ],
                            ),
                            if (_splitByCategory) ...[
                              const SizedBox(height: 10),
                              const Divider(height: 1, color: AppColors.border),
                              const SizedBox(height: 10),

                              // Adicionar categoria particular (exclusiva deste item)
                              Row(
                                children: [
                                  Expanded(
                                    child: TextField(
                                      controller: _newLocalCategoryController,
                                      textInputAction: TextInputAction.done,
                                      onSubmitted: (_) => _addLocalSplitCategory(),
                                      decoration: InputDecoration(
                                        isDense: true,
                                        filled: true,
                                        fillColor: Colors.white,
                                        hintText: 'Nova categoria particular (ex: Falta Gravar, Lote B...)',
                                        hintStyle: GoogleFonts.inter(fontSize: 12),
                                        contentPadding: const EdgeInsets.symmetric(
                                            horizontal: 10, vertical: 9),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  ElevatedButton.icon(
                                    style: ElevatedButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 10, vertical: 9),
                                      minimumSize: const Size(0, 36),
                                    ),
                                    onPressed: _addLocalSplitCategory,
                                    icon: const Icon(Icons.add, size: 16),
                                    label: Text(
                                      'Criar',
                                      style: GoogleFonts.inter(
                                          fontSize: 12, fontWeight: FontWeight.w700),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Categorias particulares existem somente dentro deste item e não aparecem na barra geral de categorias.',
                                style: GoogleFonts.inter(
                                  fontSize: 10.5,
                                  color: AppColors.textSecondary,
                                ),
                              ),

                              // Caso o usuário tenha desvinculado uma categoria normal da divisão, permite reincluir com 1 clique
                              if (_selectedCategoryIds.any((cid) => !_splitKeys.contains(cid))) ...[
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 4,
                                  children: _selectedCategoryIds
                                      .where((cid) => !_splitKeys.contains(cid))
                                      .map((cid) {
                                    final cName =
                                        InventoryService.instance.getCategoryNameById(cid);
                                    return ActionChip(
                                      visualDensity: VisualDensity.compact,
                                      avatar: const Icon(Icons.add, size: 14),
                                      label: Text(
                                        'Incluir "$cName"',
                                        style: GoogleFonts.inter(fontSize: 11),
                                      ),
                                      onPressed: () {
                                        setState(() {
                                          _splitKeys.add(cid);
                                          _controllerForCategory(cid, initial: 0);
                                          _syncTotalFromSplit();
                                        });
                                      },
                                    );
                                  }).toList(),
                                ),
                              ],

                              const SizedBox(height: 10),
                              if (_splitKeys.length < 2)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: Text(
                                    'Inclua pelo menos 2 categorias (normais ou particulares) para ativar a divisão.',
                                    style: GoogleFonts.inter(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: const Color(0xFFB45309),
                                    ),
                                  ),
                                ),

                              ..._splitKeys.map((key) {
                                final isLocal = ProductModel.isLocalSplitKey(key);
                                final catName =
                                    InventoryService.instance.getCategoryNameById(key);
                                final ctrl = _controllerForCategory(key, initial: 0);
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        flex: 3,
                                        child: Wrap(
                                          spacing: 6,
                                          crossAxisAlignment: WrapCrossAlignment.center,
                                          children: [
                                            Text(
                                              catName,
                                              style: GoogleFonts.inter(
                                                fontSize: 12.5,
                                                fontWeight: FontWeight.w600,
                                                color: AppColors.textPrimary,
                                              ),
                                            ),
                                            if (isLocal)
                                              Container(
                                                padding: const EdgeInsets.symmetric(
                                                    horizontal: 5, vertical: 1.5),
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
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        flex: 2,
                                        child: TextFormField(
                                          controller: ctrl,
                                          keyboardType: TextInputType.numberWithOptions(
                                            decimal: _selectedUnit != 'un',
                                          ),
                                          inputFormatters: [
                                            _selectedUnit == 'un'
                                                ? FilteringTextInputFormatter.digitsOnly
                                                : FilteringTextInputFormatter.allow(
                                                    RegExp(r'[0-9.,]')),
                                          ],
                                          onChanged: (_) {
                                            setState(() {
                                              _syncTotalFromSplit();
                                            });
                                          },
                                          decoration: InputDecoration(
                                            isDense: true,
                                            filled: true,
                                            fillColor: Colors.white,
                                            hintText: '0',
                                            suffixText: _selectedUnit,
                                            contentPadding: const EdgeInsets.symmetric(
                                                horizontal: 10, vertical: 9),
                                          ),
                                        ),
                                      ),
                                      IconButton(
                                        tooltip: 'Trocar categoria (mantém o saldo na separação)',
                                        visualDensity: VisualDensity.compact,
                                        icon: const Icon(Icons.swap_horiz_rounded,
                                            size: 17, color: AppColors.primary),
                                        onPressed: () {
                                          final liveCats = InventoryService.instance.currentCategories.isNotEmpty
                                              ? InventoryService.instance.currentCategories
                                              : widget.categories;
                                          final targetCats = _showAllSectorCategories
                                              ? liveCats
                                              : (() {
                                                  final s = <CategoryModel>{};
                                                  for (final sId in _selectedMasterCategories) {
                                                    s.addAll(
                                                      InventoryService.instance.getCategoriesForSector(
                                                        sId,
                                                        allCategories: liveCats,
                                                      ),
                                                    );
                                                  }
                                                  return s.isNotEmpty ? s.toList() : liveCats;
                                                })();
                                          _openSwapSplitCategoryDialog(key, targetCats);
                                        },
                                      ),
                                      IconButton(
                                        tooltip: isLocal
                                            ? 'Remover categoria particular'
                                            : 'Remover da divisão (mantém no item)',
                                        visualDensity: VisualDensity.compact,
                                        icon: const Icon(Icons.close,
                                            size: 16, color: AppColors.textMuted),
                                        onPressed: () => _removeSplitKey(key),
                                      ),
                                    ],
                                  ),
                                );
                              }),
                              if (_splitKeys.length >= 2)
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: Text(
                                    'Total somado: ${ProductModel.formatQuantity(_computeSplitTotal(), useThousandSeparator: true)} $_selectedUnit',
                                    style: GoogleFonts.inter(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w800,
                                      color: AppColors.primaryDark,
                                    ),
                                  ),
                                ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Quantidade e Estoque Mínimo
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _isCategorySplitActive
                                      ? 'Total Automático ($_selectedUnit)'
                                      : (isEditing
                                          ? 'Estoque Atual ($_selectedUnit) *'
                                          : 'Quantidade Inicial ($_selectedUnit) *'),
                                  style: GoogleFonts.inter(
                                      fontSize: 13, fontWeight: FontWeight.w600),
                                ),
                                const SizedBox(height: 6),
                                TextFormField(
                                  controller: _quantityController,
                                  readOnly: _isCategorySplitActive,
                                  keyboardType: TextInputType.numberWithOptions(
                                    decimal: _selectedUnit != 'un',
                                  ),
                                  inputFormatters: [
                                    _selectedUnit == 'un'
                                        ? FilteringTextInputFormatter.digitsOnly
                                        : FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                                  ],
                                  decoration: InputDecoration(
                                    hintText: _selectedUnit == 'un' ? '0' : 'Ex: 1,5',
                                    suffixText: _selectedUnit,
                                    filled: _isCategorySplitActive,
                                    fillColor: _isCategorySplitActive ? Colors.grey.shade100 : null,
                                  ),
                                  validator: (val) {
                                    if (_isCategorySplitActive) return null;
                                    if (val == null || val.trim().isEmpty) {
                                      return 'Informe a quantidade';
                                    }
                                    final n = ProductModel.parseQuantity(val);
                                    if (n == null || n < 0) {
                                      return 'Valor inválido';
                                    }
                                    return null;
                                  },
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Estoque Mínimo ($_selectedUnit)',
                                  style: GoogleFonts.inter(
                                      fontSize: 13, fontWeight: FontWeight.w600),
                                ),
                                const SizedBox(height: 6),
                                TextFormField(
                                  controller: _minQuantityController,
                                  keyboardType: TextInputType.numberWithOptions(
                                    decimal: _selectedUnit != 'un',
                                  ),
                                  inputFormatters: [
                                    _selectedUnit == 'un'
                                        ? FilteringTextInputFormatter.digitsOnly
                                        : FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                                  ],
                                  decoration: InputDecoration(
                                    hintText: _selectedUnit == 'un' ? '10' : 'Ex: 2,5',
                                    suffixText: _selectedUnit,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),

                      // Grupos de Placas / Itens (N:N - Opcional)
                      StreamBuilder<List<ProductGroupModel>>(
                        stream: _groupsStream,
                        initialData: InventoryService.instance.currentProductGroups,
                        builder: (context, groupSnap) {
                          final groups = groupSnap.data ?? InventoryService.instance.currentProductGroups;
                          if (groups.isEmpty) return const SizedBox.shrink();
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Grupos de Placas / Itens (Opcional — pode marcar vários)',
                                style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600),
                              ),
                              const SizedBox(height: 8),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: AppColors.background,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: AppColors.border),
                                ),
                                child: Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: groups.map((grp) {
                                    final isSelected = _selectedGroupIds.contains(grp.id);
                                    final grpColor = grp.masterCategory == 'todas'
                                        ? AppColors.primary
                                        : InventoryService.instance
                                            .getMasterCategoryById(grp.masterCategory)
                                            .color;
                                    return FilterChip(
                                      avatar: Icon(
                                        Icons.workspaces_outlined,
                                        size: 15,
                                        color: isSelected ? grpColor : AppColors.textSecondary,
                                      ),
                                      label: Text(
                                        grp.name,
                                        style: GoogleFonts.inter(
                                          fontSize: 12,
                                          fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                                          color: isSelected ? grpColor : AppColors.textPrimary,
                                        ),
                                      ),
                                      selected: isSelected,
                                      selectedColor: grpColor.withValues(alpha: 0.14),
                                      checkmarkColor: grpColor,
                                      side: BorderSide(
                                        color: isSelected ? grpColor : AppColors.border,
                                      ),
                                      onSelected: (checked) {
                                        setState(() {
                                          if (checked) {
                                            _selectedGroupIds.add(grp.id);
                                          } else {
                                            _selectedGroupIds.remove(grp.id);
                                          }
                                        });
                                      },
                                    );
                                  }).toList(),
                                ),
                              ),
                              const SizedBox(height: 16),
                            ],
                          );
                        },
                      ),

                      // Insumos / Lista de Materiais (Opcional - Informativo)
                      if (isEditing && widget.productToEdit != null) ...[
                        Builder(
                          builder: (context) {
                            final bomList = InventoryService.instance
                                .getBomItemsForProduct(widget.productToEdit!.id);
                            return Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: const Color(0xFFECFDF5).withValues(alpha: 0.55),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: const Color(0xFF059669).withValues(alpha: 0.35),
                                ),
                              ),
                              child: Row(
                                children: [
                                  const Icon(Icons.schema_outlined,
                                      size: 20, color: Color(0xFF059669)),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Insumos / Lista de Materiais (Opcional)',
                                          style: GoogleFonts.inter(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                        Text(
                                          bomList.isEmpty
                                              ? 'Nenhum insumo vinculado (apenas informativo).'
                                              : '${bomList.length} insumo(s) cadastrado(s) para fabricar este item.',
                                          style: GoogleFonts.inter(
                                            fontSize: 11.5,
                                            color: AppColors.textSecondary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  OutlinedButton(
                                    onPressed: () async {
                                      final changed = await ManageBomDialog.show(
                                        context,
                                        product: widget.productToEdit!,
                                      );
                                      if (changed && mounted) setState(() {});
                                    },
                                    child: Text(bomList.isEmpty ? 'Adicionar' : 'Gerenciar'),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                        const SizedBox(height: 12),

                        // Substitutos Gerais deste Componente (Opcional — vale em todos os produtos que o usam como insumo)
                        Builder(
                          builder: (context) {
                            final genSubs = InventoryService.instance
                                .getSubstitutesForProduct(widget.productToEdit!.id);
                            return Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF5F3FF).withValues(alpha: 0.7),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: const Color(0xFF6D28D9).withValues(alpha: 0.35),
                                ),
                              ),
                              child: Row(
                                children: [
                                  const Icon(Icons.swap_horiz_rounded,
                                      size: 20, color: Color(0xFF6D28D9)),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Substitutos Gerais deste Componente (Opcional)',
                                          style: GoogleFonts.inter(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                        Text(
                                          genSubs.isEmpty
                                              ? 'Nenhum substituto geral (quando definido, vale para todos os produtos que usam este item como insumo).'
                                              : '${genSubs.length} substituto(s) geral(is) — aplicado automaticamente em todos os produtos.',
                                          style: GoogleFonts.inter(
                                            fontSize: 11.5,
                                            color: AppColors.textSecondary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  OutlinedButton(
                                    onPressed: () async {
                                      final changed =
                                          await ManageGeneralSubstitutesDialog.show(
                                        context,
                                        product: widget.productToEdit!,
                                      );
                                      if (changed && mounted) setState(() {});
                                    },
                                    child: Text(genSubs.isEmpty ? 'Adicionar' : 'Gerenciar'),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                        const SizedBox(height: 16),
                      ],

                      // Localização Física
                      Text(
                        'Localização Física (Opcional)',
                        style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 6),
                      TextFormField(
                        controller: _locationController,
                        decoration: const InputDecoration(
                          hintText: 'Ex: Gaveteiro A4, Prateleira 2, Rack SMD',
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Observações
                      Text(
                        'Observações Técnicas (Opcional)',
                        style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 6),
                      TextFormField(
                        controller: _notesController,
                        maxLines: 2,
                        decoration: const InputDecoration(
                          hintText: 'Ex: Lote recebido em 10/11, encapsulamento QFP-48',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

            // Footer
            const Divider(height: 1, color: AppColors.border),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: _isLoading ? null : () => Navigator.of(context).pop(),
                    child: Text(
                      'Cancelar',
                      style: GoogleFonts.inter(color: AppColors.textSecondary),
                    ),
                  ),
                  const SizedBox(width: 12),
                  ElevatedButton(
                    onPressed: _isLoading ? null : _handleSave,
                    child: _isLoading
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : Text(
                            isEditing ? 'Salvar Alterações' : 'Cadastrar Item',
                            style: GoogleFonts.inter(fontWeight: FontWeight.w700),
                          ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
