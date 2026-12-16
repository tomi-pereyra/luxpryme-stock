import 'dart:async';
import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/app_constants.dart';
import '../../core/widgets/app_snackbar.dart';
import '../../core/widgets/horizontal_wheel_scroll.dart';
import '../../core/widgets/lux_logo.dart';
import '../../core/widgets/responsive_card_grid.dart';
import '../../data/models/category_model.dart';
import '../../data/models/master_category_model.dart';
import '../../data/models/product_bom_item_model.dart';
import '../../data/models/product_group_model.dart';
import '../../data/models/product_model.dart';
import '../../data/models/stock_conflict_model.dart';
import '../../data/services/cart_service.dart';
import '../../data/services/inventory_service.dart';
import '../admin/admin_panel_screen.dart';
import '../history/history_screen.dart';
import 'archived_products_screen.dart';
import 'groups_screen.dart';
import 'widgets/cart_modal.dart';
import 'widgets/categories_manage_dialog.dart';
import 'widgets/master_categories_manage_dialog.dart';
import 'widgets/category_filter_bar.dart';
import 'widgets/product_card.dart';
import 'widgets/product_form_dialog.dart';
import 'widgets/pin_confirmation_dialog.dart';
import 'widgets/library_mode_screen.dart';
import 'widgets/batch_add_master_category_dialog.dart';
import 'widgets/batch_add_to_cart_dialog.dart';
import 'widgets/batch_change_category_dialog.dart';
import 'widgets/bom_report_dialog.dart';
import 'widgets/duplicate_stock_dialog.dart';
import 'widgets/sector_report_dialog.dart';
import 'widgets/stock_conflict_dialog.dart';
import 'widgets/trash_bin_dialog.dart';

enum SortOption {
  relevance('Melhor Coincidência'),
  nameAsc('Nome (A - Z)'),
  nameDesc('Nome (Z - A)'),
  quantityAsc('Menor Estoque'),
  quantityDesc('Maior Estoque'),
  recentlyUpdated('Último Modificado');

  final String label;
  const SortOption(this.label);
}

class InventoryScreen extends StatefulWidget {
  const InventoryScreen({super.key});

  @override
  State<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends State<InventoryScreen> {
  final TextEditingController _searchController = TextEditingController();
  Timer? _searchDebounce;

  String _searchQuery = '';
  String _selectedMasterCategory = 'todas';
  final List<String> _selectedCategoryIds = [];
  String? _selectedSubcategory;
  final Set<String> _customSubcategories = {};
  SortOption _selectedSort = SortOption.nameAsc;
  bool _isMobileSearchActive = false;
  bool _isSyncing = false;

  // Streams estáveis criados uma única vez em initState (evita recriar subscriptions a cada setState)
  late final Stream<List<CategoryModel>> _categoriesStream;
  late final Stream<List<ProductModel>> _productsStream;
  late final Stream<List<MasterCategoryModel>> _masterCategoriesStream;
  late final Stream<List<StockConflictModel>> _conflictsStream;
  late final Stream<List<ProductModel>> _trashStream;
  late final Stream<List<ProductGroupItemModel>> _groupItemsStream;
  late final Stream<List<ProductBomItemModel>> _bomItemsStream;

  // Cache / Memoização de processamento dos 5.400+ produtos (0ms em rebuilds sem mudança de filtro/dados)
  List<ProductModel>? _memoAllStreamProducts;
  List<ProductModel> _memoRawProducts = const [];
  List<ProductModel> _memoConsolidatedAll = const [];
  Map<String, int> _memoSectorCounts = const {};

  List<CategoryModel>? _memoCategories;
  String? _memoFilterSector;
  String _memoFilterCategoryKey = '';
  String? _memoFilterSubcategory;
  String? _memoFilterSearch;
  SortOption? _memoFilterSort;
  int _memoCustomSubcatsLen = 0;
  List<CategoryModel> _memoSectorCategories = const [];
  List<CategoryModel> _memoCoOccurringCategories = const [];
  List<ProductModel> _memoFilteredProducts = const [];
  List<String> _memoAvailableSubcategories = const [];

  String? get _primarySelectedCategoryId =>
      _selectedCategoryIds.isNotEmpty ? _selectedCategoryIds.first : null;

  void _toggleCategoryFilter(String categoryId) {
    setState(() {
      if (_selectedCategoryIds.contains(categoryId)) {
        _selectedCategoryIds.remove(categoryId);
      } else {
        _selectedCategoryIds.add(categoryId);
      }
      _selectedSubcategory = null;
    });
  }

  void _clearCategoryFilters() {
    setState(() {
      _selectedCategoryIds.clear();
      _selectedSubcategory = null;
    });
  }

  bool get isWindowsDesktop => defaultTargetPlatform == TargetPlatform.windows;

  @override
  void initState() {
    super.initState();
    _categoriesStream = InventoryService.instance.streamCategories();
    _productsStream = InventoryService.instance.streamProducts();
    _masterCategoriesStream = InventoryService.instance.streamMasterCategories();
    _conflictsStream = InventoryService.instance.streamStockConflicts();
    _trashStream = InventoryService.instance.streamTrashProducts();
    _groupItemsStream = InventoryService.instance.streamProductGroupItems();
    _bomItemsStream = InventoryService.instance.streamBomItems();
    _searchController.addListener(_onSearchChanged);
  }

  void _openGroupsScreen({String? initialGroupId}) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => GroupsScreen(
          initialGroupId: initialGroupId,
          initialSectorId: _selectedMasterCategory,
        ),
      ),
    );
  }

  void _onSearchChanged() {
    _searchDebounce?.cancel();
    final text = _searchController.text.trim();
    // Se o campo foi totalmente limpo, atualiza imediatamente
    if (text.isEmpty) {
      if (_searchQuery.isNotEmpty) {
        setState(() => _searchQuery = '');
      }
      return;
    }
    // Aguarda o usuário terminar de digitar (380ms sem novas teclas) para filtrar e ordenar
    _searchDebounce = Timer(const Duration(milliseconds: 380), () {
      if (!mounted) return;
      if (_searchQuery != text) {
        setState(() => _searchQuery = text);
      }
    });
  }

  void _applySearchImmediately() {
    _searchDebounce?.cancel();
    final text = _searchController.text.trim();
    if (_searchQuery != text) {
      setState(() => _searchQuery = text);
    }
  }

  void _clearSearch() {
    _searchDebounce?.cancel();
    _searchController.clear();
    if (_searchQuery.isNotEmpty) {
      setState(() => _searchQuery = '');
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.removeListener(_onSearchChanged);
    _searchController.dispose();
    super.dispose();
  }

  void _openCartModal() {
    showDialog(
      context: context,
      builder: (_) => const CartModal(),
    );
  }

  Future<void> _handleLogout() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Encerrar Sessão'),
        content: const Text('Deseja realmente sair do sistema Estoque Luxpryme?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Sair'),
          ),
        ],
      ),
    );

    if (confirm == true) {
      await InventoryService.instance.signOut();
    }
  }

  void _openLibraryMode(
      List<CategoryModel> categories, List<ProductModel> products) {
    final sectorProducts = _selectedMasterCategory == 'todas'
        ? products
        : products.where((p) => p.masterCategories.contains(_selectedMasterCategory)).toList();
    final sectorCategories = InventoryService.instance.getCategoriesForSector(
      _selectedMasterCategory,
      allCategories: categories,
      products: products,
      onlyArchived: false,
    );
    LibraryModeScreen.open(
      context,
      categories: sectorCategories,
      products: sectorProducts,
      initialCategoryId: _primarySelectedCategoryId,
      initialSubcategory: _selectedSubcategory,
      onSelect: (categoryId, subcategory) {
        setState(() {
          _selectedCategoryIds.clear();
          if (categoryId != null && categoryId.isNotEmpty) {
            _selectedCategoryIds.add(categoryId);
          }
          _selectedSubcategory = subcategory;
        });
      },
    );
  }

  void _openArchivedScreen() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ArchivedProductsScreen(
          initialSectorId: _selectedMasterCategory,
        ),
      ),
    );
  }

  Future<void> _handleManualSync() async {
    if (_isSyncing) return;
    setState(() => _isSyncing = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await InventoryService.instance.syncAllWithSupabase();
      AppSnackBar.showWithMessenger(
        messenger,
        backgroundColor: AppColors.stockNormal,
        icon: Icons.cloud_done_outlined,
        message: 'Estoque sincronizado com o Supabase com sucesso!',
        duration: const Duration(milliseconds: 2200),
      );
    } catch (e) {
      AppSnackBar.showWithMessenger(
        messenger,
        backgroundColor: AppColors.stockZero,
        message: 'Erro ao sincronizar: ${e.toString().replaceAll("Exception: ", "")}',
        duration: const Duration(milliseconds: 3500),
      );
    } finally {
      if (mounted) setState(() => _isSyncing = false);
    }
  }

  void _openAddProductDialog(List<CategoryModel> categories) {
    showDialog(
      context: context,
      builder: (_) => ProductFormDialog(
        categories: categories,
        initialCategoryId: _primarySelectedCategoryId,
        initialSectorId: _selectedMasterCategory,
      ),
    );
  }

  Future<void> _openEditProductDialog(
      ProductModel product, List<CategoryModel> categories) async {
    ProductModel target = product;
    if (product.hasSeparateSectorStocks) {
      final picked = await DuplicateStockDialog.pickSectorStock(
        context,
        consolidatedProduct: product,
        actionTitle: 'Editar estoque de qual setor?',
      );
      if (picked == null || !mounted) return;
      target = picked;
    }
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (_) => ProductFormDialog(
        productToEdit: target,
        categories: categories,
      ),
    );
  }

  Future<void> _handleArchiveProduct(ProductModel product) async {
    ProductModel target = product;
    if (product.hasSeparateSectorStocks) {
      final picked = await DuplicateStockDialog.pickSectorStock(
        context,
        consolidatedProduct: product,
        actionTitle: 'Arquivar estoque de qual setor?',
      );
      if (picked == null || !mounted) return;
      target = picked;
    }
    if (!mounted) return;

    final pin = await PinConfirmationDialog.show(
      context,
      title: 'Arquivar Produto',
      subtitle: 'O item continuará salvo com seu saldo e setor na seção "Arquivados". Digite seu PIN de 4 dígitos:',
      itemName: target.name,
      actionLabel: 'Arquivar Item',
      actionColor: const Color(0xFFD97706),
      actionIcon: Icons.archive_outlined,
    );

    if (pin == null) return;

    try {
      await InventoryService.instance.archiveProduct(target.id, pin: pin);
      if (mounted) {
        AppSnackBar.show(
          context,
          backgroundColor: AppColors.stockNormal,
          message: 'Item "${target.name}" movido para Arquivados!',
        );
      }
    } catch (e) {
      if (mounted) {
        AppSnackBar.show(
          context,
          backgroundColor: AppColors.stockZero,
          message: e.toString().replaceAll('Exception: ', ''),
          duration: const Duration(milliseconds: 3500),
        );
      }
    }
  }

  Future<void> _handleDeleteProduct(ProductModel product) async {
    ProductModel target = product;
    if (product.hasSeparateSectorStocks) {
      final picked = await DuplicateStockDialog.pickSectorStock(
        context,
        consolidatedProduct: product,
        actionTitle: 'Excluir estoque de qual setor?',
      );
      if (picked == null || !mounted) return;
      target = picked;
    }
    if (!mounted) return;

    // Exige autenticação por PIN de 4 dígitos para eliminar produto
    final pin = await PinConfirmationDialog.show(
      context,
      title: 'Confirmar Exclusão',
      subtitle: 'Para eliminar o item do estoque, digite seu PIN de 4 dígitos:',
      itemName: target.name,
      actionLabel: 'Excluir Produto',
      actionColor: AppColors.stockZero,
      actionIcon: Icons.delete_forever,
    );

    if (pin == null) return; // Cancelado pelo usuário

    try {
      await InventoryService.instance.deleteProduct(target.id, pin: pin);
      if (mounted) {
        AppSnackBar.show(
          context,
          backgroundColor: AppColors.stockNormal,
          message: 'Item "${target.name}" excluído com sucesso.',
        );
      }
    } catch (e) {
      if (mounted) {
        AppSnackBar.show(
          context,
          backgroundColor: AppColors.stockZero,
          message: e.toString().replaceAll('Exception: ', ''),
          duration: const Duration(milliseconds: 3500),
        );
      }
    }
  }

  Future<void> _openMoveMasterCategoryDialog(ProductModel product) async {
    ProductModel target = product;
    if (product.hasSeparateSectorStocks) {
      final picked = await DuplicateStockDialog.pickSectorStock(
        context,
        consolidatedProduct: product,
        actionTitle: 'Gerenciar setores de qual estoque?',
      );
      if (picked == null || !mounted) return;
      target = picked;
    }
    if (!mounted) return;

    final selected = Set<String>.from(target.masterCategories);
    final allMasterCats = InventoryService.instance.masterCategories;

    final result = await showDialog<Set<String>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) {
          return AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Text(
              'Gerenciar Setores',
              style: GoogleFonts.inter(fontWeight: FontWeight.w700, fontSize: 18),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    target.name,
                    style: GoogleFonts.inter(fontWeight: FontWeight.w600, fontSize: 14),
                  ),
                  if (target.internalCode != null && target.internalCode!.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Cód. Int: ${target.internalCode}',
                      style: GoogleFonts.inter(fontSize: 12, color: AppColors.textSecondary),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Text(
                    'Selecione os setores que compartilham este mesmo estoque:',
                    style: GoogleFonts.inter(fontSize: 13, color: AppColors.textSecondary),
                  ),
                  const SizedBox(height: 12),
                  ...allMasterCats.map((mc) {
                    final isChecked = selected.contains(mc.id);
                    return CheckboxListTile(
                      dense: true,
                      secondary: Icon(mc.icon, color: mc.color, size: 20),
                      title: Text(mc.name, style: GoogleFonts.inter(fontWeight: FontWeight.w600)),
                      subtitle: mc.description != null ? Text(mc.description!) : null,
                      value: isChecked,
                      onChanged: (val) {
                        setDialogState(() {
                          if (val == true) {
                            if (mc.id == 'outros') {
                              selected.clear();
                              selected.add('outros');
                            } else {
                              selected.add(mc.id);
                              selected.remove('outros');
                            }
                          } else {
                            selected.remove(mc.id);
                            if (selected.isEmpty) selected.add('outros');
                          }
                        });
                      },
                    );
                  }),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancelar'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.pop(ctx, selected),
                child: const Text('Salvar Alterações'),
              ),
            ],
          );
        },
      ),
    );

    if (result != null && result.isNotEmpty) {
      try {
        await InventoryService.instance.moveProductMasterCategories(
          productId: target.id,
          masterCategories: result.toList(),
        );
        if (mounted) {
          AppSnackBar.show(
            context,
            backgroundColor: AppColors.stockNormal,
            message: 'Setor de "${target.name}" atualizado com sucesso!',
          );
        }
      } catch (e) {
        if (mounted) {
          AppSnackBar.show(
            context,
            backgroundColor: AppColors.stockZero,
            message: e.toString().replaceAll('Exception: ', ''),
            duration: const Duration(milliseconds: 3500),
          );
        }
      }
    }
  }

  Widget _buildMasterCategoryChip(
    String id,
    String label,
    IconData icon,
    int count, {
    Color? activeColor,
    VoidCallback? onLongPress,
  }) {
    final isSelected = _selectedMasterCategory == id;
    final Color chipColor = activeColor ??
        (id == 'eletronica'
            ? const Color(0xFF2563EB)
            : id == 'producao'
                ? const Color(0xFF059669)
                : id == 'outros'
                    ? const Color(0xFF64748B)
                    : AppColors.primary);

    return InkWell(
      onTap: () {
        setState(() {
          _selectedMasterCategory = id;
          if (_selectedCategoryIds.isNotEmpty && id != 'todas') {
            final validCats = InventoryService.instance.getCategoriesForSector(
              id,
              onlyArchived: false,
            );
            final validIds = validCats.map((c) => c.id).toSet();
            _selectedCategoryIds.removeWhere((cid) => !validIds.contains(cid));
            if (_selectedCategoryIds.isEmpty) {
              _selectedSubcategory = null;
            }
          }
        });
      },
      onLongPress: onLongPress,
      borderRadius: BorderRadius.circular(10),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected ? chipColor : Colors.grey.shade100,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isSelected ? chipColor : AppColors.border,
            width: isSelected ? 1.5 : 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: isSelected ? Colors.white : AppColors.textSecondary),
            const SizedBox(width: 8),
            Text(
              label,
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                color: isSelected ? Colors.white : AppColors.textPrimary,
              ),
            ),
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: isSelected ? Colors.white.withValues(alpha: 0.25) : Colors.grey.shade300,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                '$count',
                style: GoogleFonts.inter(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: isSelected ? Colors.white : AppColors.textSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<String> _getAvailableSubcategories(
    List<CategoryModel> categories,
    List<ProductModel> rawProducts,
  ) {
    if (_selectedCategoryIds.isEmpty) return [];
    final set = <String>{};
    for (final cid in _selectedCategoryIds) {
      final selectedCat = categories.where((c) => c.id == cid);
      for (final c in selectedCat) {
        set.addAll(c.subcategories);
      }
    }
    for (final p in rawProducts) {
      if (_selectedMasterCategory != 'todas' &&
          !p.masterCategories.contains(_selectedMasterCategory)) {
        continue;
      }
      if (_selectedCategoryIds.every((cid) => p.categoryIds.contains(cid))) {
        for (final sub in p.subcategories) {
          if (sub.trim().isNotEmpty) set.add(sub.trim());
        }
        if (p.subcategory != null && p.subcategory!.trim().isNotEmpty) {
          set.add(p.subcategory!.trim());
        }
      }
    }
    set.addAll(_customSubcategories);
    final list = set.toList();
    list.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return list;
  }

  /// Atualiza cache base de produtos ativos, lista consolidada de "Todas" e contagem de cada setor em 1 única passada O(N)
  void _ensureBaseProductCache(List<ProductModel> allStreamProducts) {
    if (identical(_memoAllStreamProducts, allStreamProducts)) return;
    _memoAllStreamProducts = allStreamProducts;

    final active = <ProductModel>[];
    final sectorCounts = <String, int>{};

    for (final p in allStreamProducts) {
      if (p.isArchived) continue;
      active.add(p);
      for (final mc in p.masterCategories) {
        sectorCounts[mc] = (sectorCounts[mc] ?? 0) + 1;
      }
    }

    _memoRawProducts = active;
    _memoSectorCounts = sectorCounts;
    _memoConsolidatedAll = ProductModel.consolidateForAllSectorsView(active);
    // Invalida cache derivado
    _memoFilterSector = null;
  }

  /// Memoiza categorias do setor, produtos filtrados/ordenados e subcategorias (só recalcula quando algo realmente muda)
  void _ensureFilteredCache(
    List<ProductModel> allStreamProducts,
    List<CategoryModel> categories,
    Map<String, String> categoryMap,
  ) {
    _ensureBaseProductCache(allStreamProducts);

    final categoryKey = _selectedCategoryIds.join('|');
    final sameInputs = identical(_memoCategories, categories) &&
        _memoFilterSector == _selectedMasterCategory &&
        _memoFilterCategoryKey == categoryKey &&
        _memoFilterSubcategory == _selectedSubcategory &&
        _memoFilterSearch == _searchQuery &&
        _memoFilterSort == _selectedSort &&
        _memoCustomSubcatsLen == _customSubcategories.length;

    if (sameInputs) return;

    _memoCategories = categories;
    _memoFilterSector = _selectedMasterCategory;
    _memoFilterCategoryKey = categoryKey;
    _memoFilterSubcategory = _selectedSubcategory;
    _memoFilterSearch = _searchQuery;
    _memoFilterSort = _selectedSort;
    _memoCustomSubcatsLen = _customSubcategories.length;

    _memoSectorCategories = InventoryService.instance.getCategoriesForSector(
      _selectedMasterCategory,
      allCategories: categories,
      products: allStreamProducts,
      onlyArchived: false,
    );

    final sectorProducts = _selectedMasterCategory == 'todas'
        ? _memoConsolidatedAll
        : _memoRawProducts
            .where((p) => p.masterCategories.contains(_selectedMasterCategory))
            .toList();
    final coIds = ProductModel.coOccurringCategoryIds(
      products: sectorProducts,
      selectedCategoryIds: _selectedCategoryIds,
    );
    _memoCoOccurringCategories = _memoSectorCategories
        .where((c) => coIds.contains(c.id))
        .toList();

    _memoFilteredProducts = _filterAndSortProducts(_memoRawProducts, categoryMap);
    _memoAvailableSubcategories = _getAvailableSubcategories(_memoSectorCategories, _memoRawProducts);
  }

  List<ProductModel> _filterAndSortProducts(
    List<ProductModel> rawProducts,
    Map<String, String> categoryNameMap,
  ) {
    // 0. Filtro por Categoria Mestre (Eletrônica / Produção / Outros / Todas) — SEM copyWith em 5.400 itens!
    List<ProductModel> list;
    if (_selectedMasterCategory != 'todas') {
      list = rawProducts
          .where((p) => p.masterCategories.contains(_selectedMasterCategory))
          .toList();
    } else {
      // Reusa a lista consolidada já memoizada (0ms)
      list = List<ProductModel>.from(_memoConsolidatedAll);
    }

    // 1. Filtro por Categorias Combinadas (Interseção: o produto deve conter TODAS as categorias marcadas)
    if (_selectedCategoryIds.isNotEmpty) {
      list = list
          .where((p) => _selectedCategoryIds.every((cid) => p.categoryIds.contains(cid)))
          .toList();
    }

    // 2. Filtro por Sub-categoria (Suporta múltiplas sub-categorias)
    if (_selectedSubcategory != null && _selectedSubcategory!.isNotEmpty) {
      list = list.where((p) =>
          p.subcategories.contains(_selectedSubcategory) ||
          p.subcategory == _selectedSubcategory).toList();
    }

    // 3. Busca Inteligente com Ranqueamento de Relevância O(N) (Melhor Coincidência no Topo)
    if (_searchQuery.isNotEmpty) {
      return ProductModel.filterAndSortByRelevance(
        list,
        _searchQuery,
        tieBreaker: (a, b) {
          switch (_selectedSort) {
            case SortOption.relevance:
            case SortOption.nameAsc:
              return a.name.toLowerCase().compareTo(b.name.toLowerCase());
            case SortOption.nameDesc:
              return b.name.toLowerCase().compareTo(a.name.toLowerCase());
            case SortOption.quantityAsc:
              return a.quantity.compareTo(b.quantity);
            case SortOption.quantityDesc:
              return b.quantity.compareTo(a.quantity);
            case SortOption.recentlyUpdated:
              final dateA = a.updatedAt ?? DateTime.fromMillisecondsSinceEpoch(0);
              final dateB = b.updatedAt ?? DateTime.fromMillisecondsSinceEpoch(0);
              return dateB.compareTo(dateA);
          }
        },
      );
    }

    // 4. Ordenação Padrão com pré-cálculo de chaves minúsculas (evita ~65.000 chamadas a toLowerCase)
    switch (_selectedSort) {
      case SortOption.relevance:
      case SortOption.nameAsc:
        final keyed = list.map((p) => (p, p.name.toLowerCase())).toList()
          ..sort((a, b) => a.$2.compareTo(b.$2));
        return keyed.map((e) => e.$1).toList();
      case SortOption.nameDesc:
        final keyed = list.map((p) => (p, p.name.toLowerCase())).toList()
          ..sort((a, b) => b.$2.compareTo(a.$2));
        return keyed.map((e) => e.$1).toList();
      case SortOption.quantityAsc:
        list.sort((a, b) => a.quantity.compareTo(b.quantity));
        break;
      case SortOption.quantityDesc:
        list.sort((a, b) => b.quantity.compareTo(a.quantity));
        break;
      case SortOption.recentlyUpdated:
        list.sort((a, b) {
          final dateA = a.updatedAt ?? DateTime.fromMillisecondsSinceEpoch(0);
          final dateB = b.updatedAt ?? DateTime.fromMillisecondsSinceEpoch(0);
          return dateB.compareTo(dateA);
        });
        break;
    }

    return list;
  }

  void _showSubcategoriesBottomSheet(
    List<CategoryModel> categories,
    List<ProductModel> rawProducts,
    String masterCatId,
    String masterCatName,
  ) {
    final prodsInMaster = masterCatId == 'todas'
        ? rawProducts
        : rawProducts.where((p) => p.masterCategories.contains(masterCatId)).toList();

    final sectorCategories = InventoryService.instance.getCategoriesForSector(
      masterCatId,
      allCategories: categories,
      products: rawProducts,
      onlyArchived: false,
    );

    final subcats = <String>{};
    for (final p in prodsInMaster) {
      subcats.addAll(p.subcategories);
      if (p.subcategory != null && p.subcategory!.isNotEmpty) {
        subcats.add(p.subcategory!);
      }
    }
    final sortedSubcats = subcats.toList()..sort();

    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (sheetCtx, setSheetState) {
            final coIds = _selectedCategoryIds.isEmpty
                ? null
                : ProductModel.coOccurringCategoryIds(
                    products: prodsInMaster,
                    selectedCategoryIds: _selectedCategoryIds,
                  );
            final visibleSheetCategories = _selectedCategoryIds.isEmpty
                ? sectorCategories
                : sectorCategories
                    .where((c) => _selectedCategoryIds.contains(c.id) || (coIds?.contains(c.id) ?? false))
                    .toList();

            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(6),
                            decoration: BoxDecoration(
                              color: AppColors.primaryContainer,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: const Icon(Icons.folder_special_outlined,
                                size: 18, color: AppColors.primary),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'Categorias do Setor "$masterCatName"',
                              style: GoogleFonts.inter(
                                  fontSize: 16, fontWeight: FontWeight.w700),
                            ),
                          ),
                          if (_selectedCategoryIds.isNotEmpty)
                            TextButton(
                              onPressed: () => Navigator.pop(ctx),
                              child: const Text('Aplicar'),
                            ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 2),
                      child: Text(
                        _selectedCategoryIds.isEmpty
                            ? 'Selecione uma ou mais categorias para filtrar:'
                            : 'Combine com outras categorias que aparecem juntas nos mesmos produtos:',
                        style: GoogleFonts.inter(
                            fontSize: 12, color: AppColors.textSecondary),
                      ),
                    ),
                    const SizedBox(height: 8),
                    ListTile(
                      leading: Icon(
                        (_selectedCategoryIds.isEmpty && _selectedSubcategory == null)
                            ? Icons.radio_button_checked
                            : Icons.radio_button_off,
                        color: AppColors.primary,
                      ),
                      title: const Text('Todos os itens deste setor'),
                      onTap: () {
                        setState(() {
                          _selectedCategoryIds.clear();
                          _selectedSubcategory = null;
                        });
                        Navigator.pop(ctx);
                      },
                    ),
                    const Divider(height: 1),
                    Expanded(
                      child: ListView(
                        children: [
                          ...visibleSheetCategories.map((cat) {
                            final isSelected = _selectedCategoryIds.contains(cat.id);
                            final count = prodsInMaster.where((p) {
                              if (!p.categoryIds.contains(cat.id)) return false;
                              return _selectedCategoryIds.every((cid) => p.categoryIds.contains(cid));
                            }).length;
                            return ListTile(
                              leading: Icon(
                                isSelected ? Icons.check_box : Icons.check_box_outline_blank,
                                color: isSelected
                                    ? AppColors.primary
                                    : AppColors.textSecondary,
                                size: 20,
                              ),
                              title: Text(cat.name,
                                  style: GoogleFonts.inter(
                                      fontSize: 13,
                                      fontWeight: isSelected
                                          ? FontWeight.w700
                                          : FontWeight.w500)),
                              trailing: count > 0
                                  ? Text('$count un',
                                      style: const TextStyle(
                                          fontSize: 11,
                                          color: AppColors.textSecondary))
                                  : null,
                              onTap: () {
                                setState(() {
                                  if (isSelected) {
                                    _selectedCategoryIds.remove(cat.id);
                                  } else {
                                    _selectedCategoryIds.add(cat.id);
                                  }
                                  _selectedSubcategory = null;
                                });
                                setSheetState(() {});
                              },
                            );
                          }),
                          if (sortedSubcats.isNotEmpty) ...[
                            const Divider(),
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 20, vertical: 4),
                              child: Text(
                                'Sub-categorias:',
                                style: GoogleFonts.inter(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.textSecondary),
                              ),
                            ),
                            ...sortedSubcats.map((sub) {
                              final isSelected = _selectedSubcategory == sub;
                              final count = prodsInMaster
                                  .where((p) =>
                                      p.subcategories.contains(sub) ||
                                      p.subcategory == sub)
                                  .length;
                              return ListTile(
                                leading: Icon(
                                  isSelected
                                      ? Icons.check_circle
                                      : Icons.label_outline,
                                  color: isSelected
                                      ? AppColors.primary
                                      : AppColors.textMuted,
                                  size: 18,
                                ),
                                title: Text(sub,
                                    style: GoogleFonts.inter(fontSize: 13)),
                                trailing: Text('$count un',
                                    style: const TextStyle(
                                        fontSize: 11,
                                        color: AppColors.textSecondary)),
                                onTap: () {
                                  setState(() {
                                    _selectedSubcategory = isSelected ? null : sub;
                                  });
                                  Navigator.pop(ctx);
                                },
                              );
                            }),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _openBottomRightMenu(
    List<CategoryModel> categories,
    List<ProductModel> rawProducts,
    List<MasterCategoryModel> masterCats,
  ) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.85,
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: AppColors.primaryContainer,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(Icons.apps, color: AppColors.primary, size: 20),
                      ),
                      const SizedBox(width: 12),
                      Text(
                        'Menu de Ações',
                        style: GoogleFonts.inter(
                            fontSize: 16, fontWeight: FontWeight.w700),
                      ),
                      const Spacer(),
                      IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                // 0. + Carrinho (Adicionar Produtos em Lote com Quantidade)
                ListTile(
                  leading: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFDBEAFE),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(Icons.add_shopping_cart, color: AppColors.primary),
                  ),
                  title: Text(
                    '+ Carrinho (Adicionar Produtos)',
                    style: GoogleFonts.inter(
                        fontWeight: FontWeight.w700, fontSize: 14),
                  ),
                  subtitle: Text(
                    'Buscar e selecionar vários produtos informando a quantidade ao lado',
                    style: GoogleFonts.inter(
                        fontSize: 12, color: AppColors.textSecondary),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    BatchAddToCartDialog.show(
                      context,
                      initialSectorId: _selectedMasterCategory,
                      onOpenCart: _openCartModal,
                    );
                  },
                ),
                const Divider(height: 1),

                // 1. + Itens
                ListTile(
                  leading: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEFF6FF),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(Icons.playlist_add, color: AppColors.primary),
                  ),
                  title: Text(
                    '+ Itens',
                    style: GoogleFonts.inter(
                        fontWeight: FontWeight.w700, fontSize: 14),
                  ),
                  subtitle: Text(
                    'Buscar e adicionar múltiplos produtos ao setor',
                    style: GoogleFonts.inter(
                        fontSize: 12, color: AppColors.textSecondary),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    BatchAddMasterCategoryDialog.show(
                      context,
                      initialMasterCategoryId: _selectedMasterCategory,
                      masterCategories: masterCats,
                      mode: BatchItemMode.add,
                    );
                  },
                ),
                const Divider(height: 1),

                // 2. - Itens
                ListTile(
                  leading: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEE2E2),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(Icons.playlist_remove, color: AppColors.stockZero),
                  ),
                  title: Text(
                    '- Itens',
                    style: GoogleFonts.inter(
                        fontWeight: FontWeight.w700, fontSize: 14, color: AppColors.stockZero),
                  ),
                  subtitle: Text(
                    'Buscar e desvincular produtos de um setor',
                    style: GoogleFonts.inter(
                        fontSize: 12, color: AppColors.textSecondary),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    BatchAddMasterCategoryDialog.show(
                      context,
                      initialMasterCategoryId: _selectedMasterCategory,
                      masterCategories: masterCats,
                      mode: BatchItemMode.remove,
                    );
                  },
                ),
                const Divider(height: 1),

                // 2. Novo Item
                ListTile(
                  leading: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFDCFCE7),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(Icons.add_box_outlined,
                        color: AppColors.stockNormal),
                  ),
                  title: Text(
                    'Novo Item',
                    style: GoogleFonts.inter(
                        fontWeight: FontWeight.w700, fontSize: 14),
                  ),
                  subtitle: Text(
                    'Cadastrar um novo produto ou componente',
                    style: GoogleFonts.inter(
                        fontSize: 12, color: AppColors.textSecondary),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    _openAddProductDialog(categories);
                  },
                ),
                const Divider(height: 1),

                // 3. Categorias de Estoque
                ListTile(
                  leading: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF3E8FF),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(Icons.category_outlined,
                        color: Color(0xFF7C3AED)),
                  ),
                  title: Text(
                    'Categorias de Estoque',
                    style: GoogleFonts.inter(
                        fontWeight: FontWeight.w700, fontSize: 14),
                  ),
                  subtitle: Text(
                    'Criar, renomear ou excluir categorias deste setor',
                    style: GoogleFonts.inter(
                        fontSize: 12, color: AppColors.textSecondary),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    showDialog(
                      context: context,
                      builder: (_) => CategoriesManageDialog(
                        initialSectorId: _selectedMasterCategory,
                      ),
                    );
                  },
                ),
                const Divider(height: 1),

                // 3a. Trocar Produtos de Categoria em Lote
                ListTile(
                  leading: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEDE9FE),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(Icons.swap_horiz_rounded,
                        color: Color(0xFF6D28D9)),
                  ),
                  title: Text(
                    'Trocar Categoria de Produtos',
                    style: GoogleFonts.inter(
                        fontWeight: FontWeight.w700, fontSize: 14),
                  ),
                  subtitle: Text(
                    'Selecionar produtos dentro de uma categoria e mudar para outra',
                    style: GoogleFonts.inter(
                        fontSize: 12, color: AppColors.textSecondary),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    BatchChangeCategoryDialog.show(
                      context,
                      initialSourceCategoryId: _primarySelectedCategoryId,
                      initialSectorId: _selectedMasterCategory,
                    );
                  },
                ),
                const Divider(height: 1),

                // 3b. Gerenciar Setores
                ListTile(
                  leading: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFE0F2FE),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(Icons.dashboard_customize_outlined,
                        color: Color(0xFF0284C7)),
                  ),
                  title: Text(
                    'Gerenciar Setores',
                    style: GoogleFonts.inter(
                        fontWeight: FontWeight.w700, fontSize: 14),
                  ),
                  subtitle: Text(
                    'Criar, renomear ou remover setores da fábrica',
                    style: GoogleFonts.inter(
                        fontSize: 12, color: AppColors.textSecondary),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    MasterCategoriesManageDialog.show(context);
                  },
                ),
                const Divider(height: 1),

                // 3c. Relatório de Setor Completo
                ListTile(
                  leading: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFDBEAFE),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(Icons.assessment_outlined,
                        color: AppColors.primary),
                  ),
                  title: Text(
                    'Relatório de Setor',
                    style: GoogleFonts.inter(
                        fontWeight: FontWeight.w700, fontSize: 14),
                  ),
                  subtitle: Text(
                    'Gerar relatório completo por Código Interno ou Nome',
                    style: GoogleFonts.inter(
                        fontSize: 12, color: AppColors.textSecondary),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    SectorReportDialog.show(
                      context,
                      initialSectorId: _selectedMasterCategory,
                      isArchived: false,
                    );
                  },
                ),
                const Divider(height: 1),

                // 4. Biblioteca de Modelos
                ListTile(
                  leading: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF3C7),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(Icons.account_tree_outlined,
                        color: Color(0xFFD97706)),
                  ),
                  title: Text(
                    'Biblioteca de Modelos',
                    style: GoogleFonts.inter(
                        fontWeight: FontWeight.w700, fontSize: 14),
                  ),
                  subtitle: Text(
                    'Visualizar catálogo organizado em modelos',
                    style: GoogleFonts.inter(
                        fontSize: 12, color: AppColors.textSecondary),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    _openLibraryMode(
                      categories,
                      rawProducts.where((p) => !p.isArchived).toList(),
                    );
                  },
                ),
                const Divider(height: 1),

                // 4b. Produtos Arquivados
                ListTile(
                  leading: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF3C7),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(Icons.archive_outlined,
                        color: Color(0xFFB45309)),
                  ),
                  title: Text(
                    'Arquivados',
                    style: GoogleFonts.inter(
                        fontWeight: FontWeight.w700, fontSize: 14),
                  ),
                  subtitle: Text(
                    'Produtos fora de uso divididos por setor e editáveis',
                    style: GoogleFonts.inter(
                        fontSize: 12, color: AppColors.textSecondary),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    _openArchivedScreen();
                  },
                ),
                const Divider(height: 1),

                if (InventoryService.instance.isAdminUser) ...[
                  ListTile(
                    leading: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: const Color(0xFFDCFCE7),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(Icons.badge_outlined,
                          color: Color(0xFF15803D)),
                    ),
                    title: Text(
                      'Funcionários e PINs',
                      style: GoogleFonts.inter(
                          fontWeight: FontWeight.w700, fontSize: 14),
                    ),
                    subtitle: Text(
                      'Cadastrar ou editar nomes e PINs de operadores',
                      style: GoogleFonts.inter(
                          fontSize: 12, color: AppColors.textSecondary),
                    ),
                    onTap: () {
                      Navigator.pop(ctx);
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const AdminPanelScreen(),
                        ),
                      );
                    },
                  ),
                  const Divider(height: 1),
                ],

                // 5. Lixeira de Produtos
                ListTile(
                  leading: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF3C7),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(Icons.restore_from_trash,
                        color: Color(0xFFD97706)),
                  ),
                  title: Row(
                    children: [
                      Text(
                        'Lixeira de Produtos',
                        style: GoogleFonts.inter(
                            fontWeight: FontWeight.w700, fontSize: 14),
                      ),
                      const SizedBox(width: 8),
                      StreamBuilder<List<ProductModel>>(
                        stream: InventoryService.instance.streamTrashProducts(),
                        builder: (context, snapshot) {
                          final count = snapshot.data?.length ?? 0;
                          if (count == 0) return const SizedBox.shrink();
                          return Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFFD97706),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              '$count',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                  subtitle: Text(
                    'Visualizar e recuperar produtos excluídos',
                    style: GoogleFonts.inter(
                        fontSize: 12, color: AppColors.textSecondary),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    TrashBinDialog.show(context);
                  },
                ),
                const Divider(height: 1),

                // 6. Sobre o Sistema
                ListTile(
                  leading: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(Icons.info_outline,
                        color: AppColors.textSecondary),
                  ),
                  title: Text(
                    'Sobre o Aplicativo (v${AppConstants.appVersion})',
                    style: GoogleFonts.inter(
                        fontWeight: FontWeight.w700, fontSize: 14),
                  ),
                  subtitle: Text(
                    'Versão ${AppConstants.appVersion} • ${AppConstants.appDeveloperRole}: ${AppConstants.appDeveloper}',
                    style: GoogleFonts.inter(
                        fontSize: 12, color: AppColors.textSecondary),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    _showAboutDialog();
                  },
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

  void _showAboutDialog() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            const LuxLogo(size: 32, variant: LuxLogoVariant.whiteOnBlue, showBrandName: false),
            const SizedBox(width: 12),
            Text(
              AppConstants.appName,
              style: GoogleFonts.inter(fontWeight: FontWeight.w800, fontSize: 18),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              AppConstants.appTagline,
              style: GoogleFonts.inter(fontSize: 13, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 16),
            const Divider(),
            const SizedBox(height: 12),
            Text(
              'Desenvolvedor e Administrador:',
              style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 4),
            Text(
              'Tomas Pereyra',
              style: GoogleFonts.inter(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.primary),
            ),
            const SizedBox(height: 12),
            Text(
              'Versão: ${AppConstants.appVersion}',
              style: GoogleFonts.inter(fontSize: 13, color: AppColors.textPrimary),
            ),
            const SizedBox(height: 4),
            Text(
              'Empresa: Luxpryme Indústria Eletrônica',
              style: GoogleFonts.inter(fontSize: 13, color: AppColors.textSecondary),
            ),
          ],
        ),
        actions: [
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            child: const Text('Fechar'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isMobile = MediaQuery.of(context).size.width < 700;

    return StreamBuilder<List<CategoryModel>>(
      stream: _categoriesStream,
      initialData: InventoryService.instance.currentCategories,
      builder: (context, catSnapshot) {
        final categories = catSnapshot.data ?? [];
        final categoryMap = {for (var c in categories) c.id: c.name};

        return Scaffold(
          appBar: (_isMobileSearchActive && isMobile)
              ? AppBar(
                  leading: IconButton(
                    icon: const Icon(Icons.arrow_back),
                    onPressed: () {
                      _searchDebounce?.cancel();
                      setState(() {
                        _isMobileSearchActive = false;
                        _searchController.clear();
                        _searchQuery = '';
                      });
                    },
                  ),
                  title: ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _searchController,
                    builder: (context, value, _) {
                      return TextField(
                        controller: _searchController,
                        autofocus: true,
                        textInputAction: TextInputAction.search,
                        onSubmitted: (_) => _applySearchImmediately(),
                        style: GoogleFonts.inter(fontSize: 15),
                        decoration: InputDecoration(
                          hintText: 'Buscar por nome, código, P/N...',
                          hintStyle: GoogleFonts.inter(fontSize: 14, color: AppColors.textMuted),
                          border: InputBorder.none,
                          suffixIcon: value.text.isNotEmpty
                              ? IconButton(
                                  icon: const Icon(Icons.clear, size: 20),
                                  onPressed: _clearSearch,
                                )
                              : null,
                        ),
                      );
                    },
                  ),
                )
              : AppBar(
                  leadingWidth: isMobile ? 54 : 56,
                  leading: const Padding(
                    padding: EdgeInsets.only(left: 14),
                    child: Center(
                      child: LuxLogo(
                        size: 34,
                        variant: LuxLogoVariant.whiteOnBlue,
                        showBrandName: false,
                      ),
                    ),
                  ),
                  titleSpacing: isMobile ? 4 : 12,
                  title: isMobile
                      ? Text(
                          'Luxpryme',
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: AppColors.textPrimary,
                          ),
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              AppConstants.appName,
                              style: GoogleFonts.inter(fontSize: 16, fontWeight: FontWeight.w800),
                            ),
                            Text(
                              'v${AppConstants.appVersion} • ${AppConstants.appDeveloperRole}: ${AppConstants.appDeveloper}',
                              style: GoogleFonts.inter(fontSize: 11, color: AppColors.textSecondary),
                            ),
                          ],
                        ),
                  actions: [
                    // Lupa de busca no menu superior para versão mobile
                    if (isMobile)
                      IconButton(
                        icon: const Icon(Icons.search),
                        tooltip: 'Buscar componentes',
                        onPressed: () {
                          setState(() {
                            _isMobileSearchActive = true;
                          });
                        },
                      ),

                    // Botão Carrinho de Separação com Badge
                    AnimatedBuilder(
                      animation: CartService.instance,
                      builder: (context, _) {
                        final count = CartService.instance.itemCount;
                        return Stack(
                          alignment: Alignment.center,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.shopping_cart_outlined),
                              tooltip: 'Carrinho de Separação (Finalizar com PIN)',
                              onPressed: _openCartModal,
                            ),
                            if (count > 0)
                              Positioned(
                                right: 6,
                                top: 8,
                                child: Container(
                                  padding: const EdgeInsets.all(4),
                                  decoration: const BoxDecoration(
                                    color: AppColors.stockZero,
                                    shape: BoxShape.circle,
                                  ),
                                  constraints: const BoxConstraints(
                                    minWidth: 16,
                                    minHeight: 16,
                                  ),
                                  child: Text(
                                    '$count',
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 10,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        );
                      },
                    ),

                    if (!isMobile) ...[
                      // Botão Grupos de Placas / Itens (N:N)
                      IconButton(
                        icon: const Icon(Icons.workspaces_outlined),
                        tooltip: 'Grupos de Placas / Itens (Consolidar Estados e PCIs)',
                        onPressed: () => _openGroupsScreen(),
                      ),

                      // Botão Relatório de Necessidade (Insumos / Lista de Materiais)
                      IconButton(
                        icon: const Icon(Icons.schema_outlined),
                        tooltip: 'Relatório de Necessidade (Insumos para Montagem)',
                        onPressed: () => BomReportDialog.show(context),
                      ),

                      // Botão Relatório de Setor
                      IconButton(
                        icon: const Icon(Icons.assessment_outlined),
                        tooltip: 'Gerar Relatório de Setor',
                        onPressed: () => SectorReportDialog.show(
                          context,
                          initialSectorId: _selectedMasterCategory,
                          isArchived: false,
                        ),
                      ),

                      // Botão Produtos Arquivados (sem badge de quantidade)
                      IconButton(
                        icon: const Icon(Icons.archive_outlined),
                        tooltip: 'Produtos Arquivados',
                        onPressed: _openArchivedScreen,
                      ),

                      // Botão Histórico e Relatórios
                      IconButton(
                        icon: const Icon(Icons.history_outlined),
                        tooltip: 'Histórico & Relatórios de Movimentação',
                        onPressed: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => HistoryScreen(
                                categories: categories,
                                initialSectorId: _selectedMasterCategory,
                              ),
                            ),
                          );
                        },
                      ),

                      // Botão Lixeira de Produtos com Badge
                      StreamBuilder<List<ProductModel>>(
                        stream: _trashStream,
                        initialData: InventoryService.instance.currentTrashProducts,
                        builder: (context, snapshot) {
                          final count = snapshot.data?.length ?? 0;
                          return Stack(
                            alignment: Alignment.center,
                            children: [
                              IconButton(
                                icon: const Icon(Icons.delete_outline),
                                tooltip: 'Lixeira de Produtos Excluídos',
                                onPressed: () => TrashBinDialog.show(context),
                              ),
                              if (count > 0)
                                Positioned(
                                  right: 6,
                                  top: 8,
                                  child: Container(
                                    padding: const EdgeInsets.all(4),
                                    decoration: const BoxDecoration(
                                      color: Color(0xFFD97706),
                                      shape: BoxShape.circle,
                                    ),
                                    constraints: const BoxConstraints(
                                      minWidth: 16,
                                      minHeight: 16,
                                    ),
                                    child: Text(
                                      '$count',
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          );
                        },
                      ),

                      // Botão Painel do Administrador (Exclusivo Windows e restrito para tomibr20@gmail.com)
                      if (isWindowsDesktop && InventoryService.instance.isAdminUser) ...[
                        IconButton(
                          icon: const Icon(Icons.admin_panel_settings_outlined, color: AppColors.primary),
                          tooltip: 'Painel do Administrador (Exclusivo tomibr20@gmail.com)',
                          onPressed: () {
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => const AdminPanelScreen(),
                              ),
                            );
                          },
                        ),
                      ],

                      // Gerenciar Categorias (Apenas no desktop; no mobile fica no menu inferior direito)
                      IconButton(
                        icon: const Icon(Icons.category_outlined),
                        tooltip: 'Gerenciar Categorias',
                        onPressed: () {
                          showDialog(
                            context: context,
                            builder: (_) => CategoriesManageDialog(
                              initialSectorId: _selectedMasterCategory,
                            ),
                          );
                        },
                      ),
                    ],

                    // Sincronizar Estoque
                    IconButton(
                      icon: _isSyncing
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.refresh),
                      tooltip: 'Sincronizar com Supabase',
                      onPressed: _isSyncing ? null : _handleManualSync,
                    ),

                    if (!isMobile)
                      // Logout
                      IconButton(
                        icon: const Icon(Icons.logout_outlined, color: AppColors.stockZero),
                        tooltip: 'Sair da conta',
                        onPressed: _handleLogout,
                      ),

                    // Menu compacto no celular (evita sobreposição de ícones na barra superior)
                    if (isMobile)
                      PopupMenuButton<String>(
                        icon: const Icon(Icons.more_vert),
                        tooltip: 'Mais opções',
                        onSelected: (val) {
                          if (val == 'groups') {
                            _openGroupsScreen();
                          } else if (val == 'bom_report') {
                            BomReportDialog.show(context);
                          } else if (val == 'report') {
                            SectorReportDialog.show(
                              context,
                              initialSectorId: _selectedMasterCategory,
                              isArchived: false,
                            );
                          } else if (val == 'archived') {
                            _openArchivedScreen();
                          } else if (val == 'history') {
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => HistoryScreen(
                                  categories: categories,
                                  initialSectorId: _selectedMasterCategory,
                                ),
                              ),
                            );
                          } else if (val == 'trash') {
                            TrashBinDialog.show(context);
                          } else if (val == 'admin') {
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => const AdminPanelScreen(),
                              ),
                            );
                          } else if (val == 'logout') {
                            _handleLogout();
                          }
                        },
                        itemBuilder: (context) {
                          final trashCount = InventoryService.instance.currentTrashProducts.length;
                          return [
                            const PopupMenuItem(
                              value: 'groups',
                              child: Row(
                                children: [
                                  Icon(Icons.workspaces_outlined, size: 18, color: AppColors.primary),
                                  SizedBox(width: 10),
                                  Text('Grupos de Placas'),
                                ],
                              ),
                            ),
                            const PopupMenuItem(
                              value: 'bom_report',
                              child: Row(
                                children: [
                                  Icon(Icons.schema_outlined, size: 18, color: Color(0xFF059669)),
                                  SizedBox(width: 10),
                                  Text('Relatório de Necessidade'),
                                ],
                              ),
                            ),
                            const PopupMenuItem(
                              value: 'report',
                              child: Row(
                                children: [
                                  Icon(Icons.assessment_outlined, size: 19, color: AppColors.primary),
                                  SizedBox(width: 10),
                                  Text('Relatório de Setor'),
                                ],
                              ),
                            ),
                            const PopupMenuItem(
                              value: 'archived',
                              child: Row(
                                children: [
                                  Icon(Icons.archive_outlined, size: 19, color: Color(0xFFD97706)),
                                  SizedBox(width: 10),
                                  Text('Produtos Arquivados'),
                                ],
                              ),
                            ),
                            const PopupMenuItem(
                              value: 'history',
                              child: Row(
                                children: [
                                  Icon(Icons.history_outlined, size: 19, color: AppColors.textPrimary),
                                  SizedBox(width: 10),
                                  Text('Histórico & Relatórios'),
                                ],
                              ),
                            ),
                            PopupMenuItem(
                              value: 'trash',
                              child: Row(
                                children: [
                                  const Icon(Icons.delete_outline, size: 19, color: Color(0xFFD97706)),
                                  const SizedBox(width: 10),
                                  Text(trashCount > 0 ? 'Lixeira ($trashCount)' : 'Lixeira'),
                                ],
                              ),
                            ),
                            if (InventoryService.instance.isAdminUser)
                              const PopupMenuItem(
                                value: 'admin',
                                child: Row(
                                  children: [
                                    Icon(Icons.admin_panel_settings_outlined, size: 19, color: AppColors.primary),
                                    SizedBox(width: 10),
                                    Text('Painel do Administrador'),
                                  ],
                                ),
                              ),
                            const PopupMenuDivider(),
                            const PopupMenuItem(
                              value: 'logout',
                              child: Row(
                                children: [
                                  Icon(Icons.logout_outlined, size: 19, color: AppColors.stockZero),
                                  SizedBox(width: 10),
                                  Text('Sair da conta', style: TextStyle(color: AppColors.stockZero)),
                                ],
                              ),
                            ),
                          ];
                        },
                      ),
                    SizedBox(width: isMobile ? 4 : 8),
                  ],
                ),
          body: StreamBuilder<List<ProductModel>>(
            stream: _productsStream,
            initialData: InventoryService.instance.currentProducts,
            builder: (context, prodSnapshot) {
              final allStreamProducts = prodSnapshot.data ?? InventoryService.instance.currentProducts;
              _ensureFilteredCache(allStreamProducts, categories, categoryMap);
              final rawProducts = _memoRawProducts;
              final sectorCategories = _memoSectorCategories;

              final validSectorCatIds = sectorCategories.map((c) => c.id).toSet();
              if (_selectedCategoryIds.any((cid) => !validSectorCatIds.contains(cid))) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) {
                    setState(() {
                      _selectedCategoryIds.removeWhere((cid) => !validSectorCatIds.contains(cid));
                      if (_selectedCategoryIds.isEmpty) {
                        _selectedSubcategory = null;
                      }
                    });
                  }
                });
              }

              final effectiveSelectedCategoryIds = _selectedCategoryIds
                  .where((cid) => validSectorCatIds.contains(cid))
                  .toList();
              final coOccurringCategories = _memoCoOccurringCategories;
              final filteredProducts = _memoFilteredProducts;
              final availableSubcategories = _memoAvailableSubcategories;

              return Column(
                children: [
                  // Banner de Alerta para Conflitos de Estoque (Saldo Negativo)
                  StreamBuilder<List<StockConflictModel>>(
                    stream: _conflictsStream,
                    initialData: InventoryService.instance.activeConflicts,
                    builder: (context, conflictSnapshot) {
                      final conflicts =
                          conflictSnapshot.data ?? InventoryService.instance.activeConflicts;
                      if (conflicts.isEmpty) return const SizedBox.shrink();

                      return Container(
                        margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFEF2F2),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFFFCA5A5), width: 1.2),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.warning_amber_rounded,
                                color: AppColors.stockZero, size: 22),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    'Conflito de Estoque: ${conflicts.length} item(ns) com saldo negativo',
                                    style: GoogleFonts.inter(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.stockZero,
                                    ),
                                  ),
                                  Text(
                                    'Retiradas simultâneas geraram déficit. Clique para corrigir.',
                                    style: GoogleFonts.inter(
                                      fontSize: 11,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppColors.stockZero,
                                foregroundColor: Colors.white,
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                visualDensity: VisualDensity.compact,
                              ),
                              onPressed: () => StockConflictDialog.show(context, conflicts),
                              child: Text(
                                'Resolver',
                                style: GoogleFonts.inter(
                                    fontSize: 11, fontWeight: FontWeight.w700),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),

              // Barra de Seleção de Categoria Mestre Dinâmica
              StreamBuilder<List<MasterCategoryModel>>(
                stream: _masterCategoriesStream,
                initialData: InventoryService.instance.masterCategories,
                builder: (context, masterSnapshot) {
                  final masterCats = masterSnapshot.data ?? InventoryService.instance.masterCategories;

                  return Container(
                    color: Colors.white,
                    padding: EdgeInsets.fromLTRB(16, isMobile ? 6 : 10, isMobile ? 12 : 16, 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: HorizontalWheelScroll(
                            builder: (context, scrollController) => SingleChildScrollView(
                              controller: scrollController,
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                children: [
                                _buildMasterCategoryChip(
                                  'todas',
                                  'Todas',
                                  Icons.dashboard_outlined,
                                  _memoConsolidatedAll.length,
                                  onLongPress: isMobile
                                      ? () => _showSubcategoriesBottomSheet(
                                            categories,
                                            rawProducts,
                                            'todas',
                                            'Todas',
                                          )
                                      : null,
                                ),
                                const SizedBox(width: 8),
                                ...masterCats.map((mc) {
                                  final count = _memoSectorCounts[mc.id] ?? 0;
                                  return Padding(
                                    padding: const EdgeInsets.only(right: 8),
                                    child: _buildMasterCategoryChip(
                                      mc.id,
                                      mc.name,
                                      mc.icon,
                                      count,
                                      activeColor: mc.color,
                                      onLongPress: isMobile
                                          ? () => _showSubcategoriesBottomSheet(
                                                categories,
                                                rawProducts,
                                                mc.id,
                                                mc.name,
                                              )
                                          : null,
                                    ),
                                  );
                                }),
                                // Botão Gerenciar Categorias Mestres (PIN Mestre)
                                InkWell(
                                  onTap: () => MasterCategoriesManageDialog.show(context),
                                  borderRadius: BorderRadius.circular(10),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                    decoration: BoxDecoration(
                                      color: AppColors.background,
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(color: AppColors.border),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(Icons.tune, size: 16, color: AppColors.textSecondary),
                                        const SizedBox(width: 6),
                                        Text(
                                          'Gerenciar',
                                          style: GoogleFonts.inter(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                            color: AppColors.textSecondary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                              ),
                            ),
                          ),
                        ),
                        // No celular: botão compacto de ordenação no canto direito da barra de categorias mestres
                        if (isMobile) ...[
                          const SizedBox(width: 6),
                          PopupMenuButton<SortOption>(
                            tooltip: 'Ordenar produtos',
                            initialValue: _selectedSort,
                            onSelected: (option) {
                              setState(() => _selectedSort = option);
                            },
                            itemBuilder: (context) => SortOption.values.map((opt) {
                              return PopupMenuItem<SortOption>(
                                value: opt,
                                child: Row(
                                  children: [
                                    Icon(
                                      _selectedSort == opt
                                          ? Icons.radio_button_checked
                                          : Icons.radio_button_off,
                                      size: 16,
                                      color: _selectedSort == opt
                                          ? AppColors.primary
                                          : AppColors.textMuted,
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      opt.label,
                                      style: GoogleFonts.inter(fontSize: 13),
                                    ),
                                  ],
                                ),
                              );
                            }).toList(),
                            child: Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: AppColors.background,
                                border: Border.all(color: AppColors.border),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: const Icon(Icons.sort, size: 20, color: AppColors.textPrimary),
                            ),
                          ),
                        ],
                      ],
                    ),
                  );
                },
              ),

              // Chips indicando filtros de categoria ativos + categorias co-ocorrentes no mobile
              if (isMobile && (effectiveSelectedCategoryIds.isNotEmpty || _selectedSubcategory != null))
                Container(
                  color: Colors.white,
                  padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final cid in effectiveSelectedCategoryIds) ...[
                          Container(
                            margin: const EdgeInsets.only(right: 6),
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: AppColors.primary,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  categoryMap[cid] ?? '',
                                  style: GoogleFonts.inter(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                  ),
                                ),
                                const SizedBox(width: 5),
                                InkWell(
                                  onTap: () => _toggleCategoryFilter(cid),
                                  child: const Icon(Icons.close, size: 14, color: Colors.white),
                                ),
                              ],
                            ),
                          ),
                        ],
                        if (_selectedSubcategory != null)
                          Container(
                            margin: const EdgeInsets.only(right: 6),
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: AppColors.primaryContainer,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: AppColors.primaryLight),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  _selectedSubcategory!,
                                  style: GoogleFonts.inter(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.primaryDark,
                                  ),
                                ),
                                const SizedBox(width: 5),
                                InkWell(
                                  onTap: () => setState(() => _selectedSubcategory = null),
                                  child: const Icon(Icons.close, size: 14, color: AppColors.primaryDark),
                                ),
                              ],
                            ),
                          ),
                        for (final coCat in coOccurringCategories)
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: InkWell(
                              onTap: () => _toggleCategoryFilter(coCat.id),
                              borderRadius: BorderRadius.circular(8),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: AppColors.primaryLight),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(Icons.add, size: 13, color: AppColors.primary),
                                    const SizedBox(width: 3),
                                    Text(
                                      coCat.name,
                                      style: GoogleFonts.inter(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        color: AppColors.primaryDark,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),

              // 1. Barra de Busca e Ordenação (Apenas versão Desktop)
              if (!isMobile)
                Container(
                  color: Colors.white,
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: Row(
                    children: [
                      // Campo de Busca inteligente (aguarda terminar de digitar)
                      Expanded(
                        child: ValueListenableBuilder<TextEditingValue>(
                          valueListenable: _searchController,
                          builder: (context, value, _) {
                            return TextField(
                              controller: _searchController,
                              textInputAction: TextInputAction.search,
                              onSubmitted: (_) => _applySearchImmediately(),
                              decoration: InputDecoration(
                                hintText: 'Buscar por nome, cód. interno ou part number...',
                                prefixIcon: const Icon(Icons.search, color: AppColors.textSecondary),
                                suffixIcon: value.text.isNotEmpty
                                    ? IconButton(
                                        icon: const Icon(Icons.clear, size: 18),
                                        onPressed: _clearSearch,
                                      )
                                    : null,
                                contentPadding:
                                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                isDense: true,
                              ),
                            );
                          },
                        ),
                      ),
                      const SizedBox(width: 10),

                      // Menu de Ordenação
                      PopupMenuButton<SortOption>(
                        tooltip: 'Ordenar produtos',
                        initialValue: _selectedSort,
                        onSelected: (option) {
                          setState(() => _selectedSort = option);
                        },
                        itemBuilder: (context) => SortOption.values.map((opt) {
                          return PopupMenuItem<SortOption>(
                            value: opt,
                            child: Row(
                              children: [
                                Icon(
                                  _selectedSort == opt
                                      ? Icons.radio_button_checked
                                      : Icons.radio_button_off,
                                  size: 16,
                                  color: _selectedSort == opt
                                      ? AppColors.primary
                                      : AppColors.textMuted,
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  opt.label,
                                  style: GoogleFonts.inter(fontSize: 13),
                                ),
                              ],
                            ),
                          );
                        }).toList(),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          decoration: BoxDecoration(
                            color: AppColors.background,
                            border: Border.all(color: AppColors.border),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.sort, size: 18, color: AppColors.textPrimary),
                              const SizedBox(width: 6),
                              Text(
                                'Ordenar',
                                style: GoogleFonts.inter(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),

                      // Botão Modo Biblioteca (Menu Desdobrável)
                      InkWell(
                        onTap: () => _openLibraryMode(categories, rawProducts),
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          decoration: BoxDecoration(
                            color: AppColors.primaryContainer,
                            border: Border.all(color: AppColors.primaryLight),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.account_tree_outlined, size: 18, color: AppColors.primaryDark),
                              const SizedBox(width: 6),
                              Text(
                                'Biblioteca',
                                style: GoogleFonts.inter(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.primaryDark,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

              // 2. Filtro Horizontal de Categorias do Setor Selecionado (Apenas versão Desktop)
              if (!isMobile)
                Container(
                  color: Colors.white,
                  padding: const EdgeInsets.only(bottom: 12),
                  child: CategoryFilterBar(
                    categories: sectorCategories,
                    selectedCategoryIds: effectiveSelectedCategoryIds,
                    coOccurringCategories: coOccurringCategories,
                    selectedSubcategory: _selectedSubcategory,
                    availableSubcategories: availableSubcategories,
                    onToggleCategory: _toggleCategoryFilter,
                    onClearCategories: _clearCategoryFilters,
                    onSelectSubcategory: (sub) {
                      setState(() => _selectedSubcategory = sub);
                    },
                    onAddSubcategory: (newSub) {
                      setState(() {
                        _customSubcategories.add(newSub);
                        _selectedSubcategory = newSub;
                      });
                    },
                    onManageCategories: () {
                      showDialog(
                        context: context,
                        builder: (_) => CategoriesManageDialog(
                          initialSectorId: _selectedMasterCategory,
                        ),
                      );
                    },
                    onBatchChangeCategory: () {
                      BatchChangeCategoryDialog.show(
                        context,
                        initialSourceCategoryId: effectiveSelectedCategoryIds.isNotEmpty
                            ? effectiveSelectedCategoryIds.first
                            : null,
                        initialSectorId: _selectedMasterCategory,
                      );
                    },
                  ),
                ),

              const Divider(height: 1, color: AppColors.border),

              // 3. Lista em Tempo Real de Produtos
              Expanded(
                child: prodSnapshot.connectionState == ConnectionState.waiting
                    ? const Center(child: CircularProgressIndicator())
                    : RefreshIndicator(
                        onRefresh: _handleManualSync,
                        child: filteredProducts.isEmpty
                        ? Center(
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.all(32),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    _searchQuery.isNotEmpty
                                        ? Icons.search_off_outlined
                                        : Icons.inventory_2_outlined,
                                    size: 56,
                                    color: AppColors.textMuted,
                                  ),
                                  const SizedBox(height: 16),
                                  Text(
                                    _searchQuery.isNotEmpty
                                        ? 'Nenhum item encontrado para "$_searchQuery"'
                                        : 'Nenhum produto ativo neste setor',
                                    textAlign: TextAlign.center,
                                    style: GoogleFonts.inter(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                      color: AppColors.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    'Tente buscar pelo nome, código interno ou part number.',
                                    textAlign: TextAlign.center,
                                    style: GoogleFonts.inter(
                                      fontSize: 13,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          )
                        : StreamBuilder<List<ProductGroupItemModel>>(
                            stream: _groupItemsStream,
                            initialData: InventoryService.instance.currentProductGroupItems,
                            builder: (context, _) => StreamBuilder<List<ProductBomItemModel>>(
                              stream: _bomItemsStream,
                              initialData: InventoryService.instance.currentBomItems,
                              builder: (context, _) => ResponsiveCardGrid(
                              padding: const EdgeInsets.fromLTRB(16, 12, 16, 80),
                              maxCrossAxisExtent: 460,
                              crossAxisSpacing: 14,
                              mainAxisSpacing: 14,
                              itemCount: filteredProducts.length,
                              itemBuilder: (context, index) {
                                final product = filteredProducts[index];
                                return ProductCard(
                                  product: product,
                                  categoryNameMap: categoryMap,
                                  activeCategoryId: effectiveSelectedCategoryIds.isNotEmpty
                                      ? effectiveSelectedCategoryIds.first
                                      : null,
                                  activeCategoryIds: effectiveSelectedCategoryIds,
                                  onEdit: () => _openEditProductDialog(
                                      product, categories),
                                  onDelete: () =>
                                      _handleDeleteProduct(product),
                                  onOpenCart: _openCartModal,
                                  onMoveMasterCategory: () =>
                                      _openMoveMasterCategoryDialog(product),
                                  onArchiveToggle: () =>
                                      _handleArchiveProduct(product),
                                  onOpenGroup: (grp) =>
                                      _openGroupsScreen(initialGroupId: grp.id),
                                );
                              },
                            ),
                            ),
                          ),
                      ),
              ),
            ],
          );
        },
      ),
          floatingActionButton: FloatingActionButton(
            onPressed: () => _openBottomRightMenu(
              categories,
              InventoryService.instance.currentProducts,
              InventoryService.instance.masterCategories,
            ),
            tooltip: 'Menu de Ações (+ Itens, Novo Item, Categorias, Biblioteca)',
            child: const Icon(Icons.menu),
          ),
        );
      },
    );
  }
}
