import 'dart:ui' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../core/constants/app_colors.dart';
import '../../core/widgets/app_snackbar.dart';
import '../../core/widgets/horizontal_wheel_scroll.dart';
import '../../data/models/category_model.dart';
import '../../data/models/product_group_model.dart';
import '../../data/models/product_model.dart';
import '../../data/services/inventory_service.dart';
import 'widgets/add_to_cart_dialog.dart';
import 'widgets/bom_report_dialog.dart';
import 'widgets/cart_modal.dart';
import 'widgets/category_stock_dialogs.dart';
import 'widgets/group_report_dialog.dart';

class GroupsScreen extends StatefulWidget {
  final String? initialGroupId;
  final String initialSectorId;

  const GroupsScreen({
    super.key,
    this.initialGroupId,
    this.initialSectorId = 'todas',
  });

  @override
  State<GroupsScreen> createState() => _GroupsScreenState();
}

class _GroupsScreenState extends State<GroupsScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  late String _selectedSectorId;
  bool _onlyBelowMin = false;
  bool _onlyLowStockProducts = false;
  String? _highlightedGroupId;
  // Todos os grupos iniciam sempre colapsados; expandem apenas quando clicados na seta.
  final Set<String> _expandedGroupIds = {};
  List<ProductGroupModel> _latestFilteredGroups = const [];

  bool _isItemLowStock(ProductModel prod, double effectiveQty) {
    return effectiveQty <= 0 || effectiveQty <= prod.minQuantity;
  }

  void _openNeedReportFromGroups() {
    final allGroups = InventoryService.instance.currentProductGroups;
    final targetGroups = _latestFilteredGroups.isNotEmpty ? _latestFilteredGroups : allGroups;
    final preset = BomReportDialog.buildGroupPreset(
      groups: targetGroups,
      groupItems: InventoryService.instance.currentProductGroupItems,
      products: InventoryService.instance.currentProducts,
    );
    BomReportDialog.show(
      context,
      fromGroups: true,
      groupPreset: preset,
    );
  }

  Color _groupSectorColor(ProductGroupModel group) {
    if (group.masterCategory == 'todas') return AppColors.primary;
    return InventoryService.instance.getMasterCategoryById(group.masterCategory).color;
  }

  String _resolveCategoryLabel(String categoryKey, Map<String, String> catMap) {
    if (ProductModel.isLocalSplitKey(categoryKey)) {
      return ProductModel.localSplitName(categoryKey);
    }
    return catMap[categoryKey] ?? InventoryService.instance.getCategoryNameById(categoryKey);
  }

  void _toggleGroupExpanded(String groupId) {
    setState(() {
      if (_expandedGroupIds.contains(groupId)) {
        _expandedGroupIds.remove(groupId);
      } else {
        _expandedGroupIds.add(groupId);
      }
    });
  }
  late final Stream<List<ProductGroupModel>> _groupsStream;
  late final Stream<List<ProductGroupItemModel>> _groupItemsStream;
  late final Stream<List<ProductModel>> _productsStream;
  late final Stream<List<CategoryModel>> _categoriesStream;

  @override
  void initState() {
    super.initState();
    _selectedSectorId = widget.initialSectorId.isEmpty ? 'todas' : widget.initialSectorId;
    _highlightedGroupId = widget.initialGroupId;
    _groupsStream = InventoryService.instance.streamProductGroups();
    _groupItemsStream = InventoryService.instance.streamProductGroupItems();
    _productsStream = InventoryService.instance.streamProducts();
    _categoriesStream = InventoryService.instance.streamCategories();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _openCartModal() {
    showDialog(
      context: context,
      builder: (_) => const CartModal(),
    );
  }

  Future<void> _openCreateOrEditGroupDialog({ProductGroupModel? groupToEdit}) async {
    final result = await showDialog<ProductGroupModel>(
      context: context,
      builder: (_) => _GroupFormDialog(
        groupToEdit: groupToEdit,
        defaultSectorId: _selectedSectorId == 'todas' ? 'eletronica' : _selectedSectorId,
      ),
    );
    if (result != null && mounted) {
      setState(() => _highlightedGroupId = result.id);
      if (groupToEdit == null) {
        // Ao criar novo grupo, já oferece vincular itens/estados imediatamente
        await _openManageGroupItemsDialog(result);
      }
    }
  }

  Future<void> _openManageGroupItemsDialog(ProductGroupModel group) async {
    await showDialog<void>(
      context: context,
      builder: (_) => _ManageGroupItemsDialog(group: group),
    );
  }

  Future<void> _confirmDeleteGroup(ProductGroupModel group) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Excluir Grupo "${group.name}"?',
          style: GoogleFonts.inter(fontWeight: FontWeight.w800, fontSize: 16),
        ),
        content: Text(
          'Os produtos e estoques vinculados NÃO serão excluídos — apenas o agrupamento será desfeito.',
          style: GoogleFonts.inter(fontSize: 13, color: AppColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.stockZero),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Excluir Grupo'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    await InventoryService.instance.deleteProductGroup(group.id);
    if (mounted) {
      AppSnackBar.show(
        context,
        backgroundColor: AppColors.stockNormal,
        message: 'Grupo "${group.name}" excluído (itens preservados no estoque).',
      );
    }
  }

  Future<void> _quickAdjustFromGroup(
    ProductModel product,
    num delta,
    Map<String, String> catMap, {
    String? lockedCategoryKey,
  }) async {
    var target = InventoryService.instance.getProductById(product.id) ?? product;
    String? catId;
    String? catName;
    final cleanLocked = ProductGroupItemModel.normalizeCategoryKey(lockedCategoryKey);
    if (cleanLocked != null && target.hasCategorySplit && target.categoryQuantities.containsKey(cleanLocked)) {
      catId = cleanLocked;
      catName = _resolveCategoryLabel(cleanLocked, catMap);
    } else if (target.hasCategorySplit) {
      final picked = await CategoryStockDialogs.pickCategory(
        context,
        product: target,
        categoryNameMap: catMap,
        requirePositiveStock: delta < 0,
        actionTitle: delta > 0
            ? 'Adicionar +1 ${target.unitSymbol} em qual categoria?'
            : 'Retirar -1 ${target.unitSymbol} de qual categoria?',
      );
      if (picked == null || !mounted) return;
      catId = picked.categoryId;
      catName = picked.categoryName;
      target = InventoryService.instance.getProductById(target.id) ?? target;
    }

    try {
      final newTotal = await InventoryService.instance.quickAdjustUnit(
        product: target,
        delta: delta,
        categoryId: catId,
        categoryName: catName,
      );
      if (mounted) {
        final fmtDelta = ProductModel.formatQuantity(delta.abs());
        final fmtTotal = ProductModel.formatQuantity(newTotal, useThousandSeparator: true);
        final catSuffix = catName != null ? ' [$catName]' : '';
        AppSnackBar.show(
          context,
          backgroundColor: delta > 0 ? AppColors.stockNormal : AppColors.primary,
          icon: delta > 0 ? Icons.add_circle_outline : Icons.remove_circle_outline,
          message:
              '${delta > 0 ? "+" : "-"}$fmtDelta ${target.unitSymbol}$catSuffix em "${target.name}" (Total: $fmtTotal ${target.unitSymbol})',
          duration: const Duration(milliseconds: 2200),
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
    }
  }

  Future<void> _openAddToCartFromGroup(
    ProductModel product,
    Map<String, String> catMap, {
    String? lockedCategoryKey,
  }) async {
    final target = InventoryService.instance.getProductById(product.id) ?? product;
    String? catId;
    String? catName;
    final cleanLocked = ProductGroupItemModel.normalizeCategoryKey(lockedCategoryKey);
    if (cleanLocked != null && target.hasCategorySplit && target.categoryQuantities.containsKey(cleanLocked)) {
      catId = cleanLocked;
      catName = _resolveCategoryLabel(cleanLocked, catMap);
    } else if (target.hasCategorySplit) {
      final picked = await CategoryStockDialogs.pickCategory(
        context,
        product: target,
        categoryNameMap: catMap,
        actionTitle: 'Movimentar qual categoria no carrinho?',
      );
      if (picked == null || !mounted) return;
      catId = picked.categoryId;
      catName = picked.categoryName;
    }
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (_) => AddToCartDialog(
        product: target,
        onOpenCart: _openCartModal,
        categoryId: catId,
        categoryName: catName,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isMobile = MediaQuery.of(context).size.width < 700;
    final masterCats = InventoryService.instance.masterCategories;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Grupos de Placas / Itens',
              style: GoogleFonts.inter(fontSize: 16, fontWeight: FontWeight.w800),
            ),
            if (!isMobile)
              Text(
                'Consolide diferentes estados da mesma placa e PCIs compartilhadas',
                style: GoogleFonts.inter(fontSize: 11, color: AppColors.textSecondary),
              ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Relatório de Necessidade (Insumos dos Grupos)',
            icon: const Icon(Icons.schema_outlined, color: Color(0xFF059669)),
            onPressed: _openNeedReportFromGroups,
          ),
          IconButton(
            tooltip: 'Relatório Detalhado de Grupos (PDF / Compra)',
            icon: const Icon(Icons.assessment_outlined),
            onPressed: () => GroupReportDialog.show(
              context,
              initialSectorId: _selectedSectorId,
              initialOnlyBelowMin: _onlyBelowMin,
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: ElevatedButton.icon(
              onPressed: () => _openCreateOrEditGroupDialog(),
              icon: const Icon(Icons.add, size: 18),
              label: Text(isMobile ? 'Novo' : 'Novo Grupo'),
            ),
          ),
        ],
      ),
      body: StreamBuilder<List<CategoryModel>>(
        stream: _categoriesStream,
        initialData: InventoryService.instance.currentCategories,
        builder: (context, catSnap) {
          final catMap = {
            for (final c in (catSnap.data ?? InventoryService.instance.currentCategories))
              c.id: c.name,
          };

          return StreamBuilder<List<ProductModel>>(
            stream: _productsStream,
            initialData: InventoryService.instance.currentProducts,
            builder: (context, prodSnap) {
              final allProducts = prodSnap.data ?? InventoryService.instance.currentProducts;
              final productById = {for (final p in allProducts) p.id: p};

              return StreamBuilder<List<ProductGroupModel>>(
                stream: _groupsStream,
                initialData: InventoryService.instance.currentProductGroups,
                builder: (context, groupSnap) {
                  final allGroups = groupSnap.data ?? InventoryService.instance.currentProductGroups;

                  return StreamBuilder<List<ProductGroupItemModel>>(
                    stream: _groupItemsStream,
                    initialData: InventoryService.instance.currentProductGroupItems,
                    builder: (context, itemsSnap) {
                      final allLinks = itemsSnap.data ?? InventoryService.instance.currentProductGroupItems;

                      // Mapeia links por grupo e por produto (para detectar sobreposição real de estoque)
                      final Map<String, List<ProductGroupItemModel>> linksByGroup = {};
                      final Map<String, List<ProductGroupItemModel>> linksByProduct = {};
                      final groupById = {for (final g in allGroups) g.id: g};

                      for (final link in allLinks) {
                        final grp = groupById[link.groupId];
                        if (grp == null) continue;
                        (linksByGroup[link.groupId] ??= []).add(link);
                        (linksByProduct[link.productId] ??= []).add(link);
                      }
                      for (final list in linksByGroup.values) {
                        list.sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
                      }

                      // Calcula total por grupo (respeitando vínculos por categoria específica)
                      // e detecta grupos com produtos em estoque baixo/zerado
                      final Map<String, double> groupTotals = {};
                      final Set<String> groupsWithLowStockItems = {};
                      final Set<String> distinctLowStockLinkKeys = {};
                      int belowMinCount = 0;
                      for (final g in allGroups) {
                        double sum = 0;
                        final seen = <String>{};
                        for (final l in (linksByGroup[g.id] ?? const <ProductGroupItemModel>[])) {
                          if (!seen.add(l.uniqueLinkKey)) continue;
                          final p = productById[l.productId];
                          if (p == null || p.isArchived) continue;
                          final effQty = l.effectiveQuantityFor(p);
                          sum += effQty;
                          if (_isItemLowStock(p, effQty)) {
                            groupsWithLowStockItems.add(g.id);
                            distinctLowStockLinkKeys.add(l.uniqueLinkKey);
                          }
                        }
                        sum = (sum * 1000).roundToDouble() / 1000;
                        groupTotals[g.id] = sum;
                        if (g.isBelowMinStock(sum)) belowMinCount++;
                      }
                      final lowStockItemsCount = distinctLowStockLinkKeys.length;

                      // Filtra grupos por setor, estoque mínimo, produtos com estoque baixo e busca
                      final normQuery = ProductModel.normalizeSearchText(_searchQuery);
                      final filteredGroups = allGroups.where((g) {
                        if (_selectedSectorId != 'todas' &&
                            g.masterCategory != 'todas' &&
                            g.masterCategory.toLowerCase() != _selectedSectorId.toLowerCase()) {
                          return false;
                        }
                        if (_onlyBelowMin && !g.isBelowMinStock(groupTotals[g.id] ?? 0)) {
                          return false;
                        }
                        if (_onlyLowStockProducts && !groupsWithLowStockItems.contains(g.id)) {
                          return false;
                        }
                        if (normQuery.isEmpty) return true;
                        if (ProductModel.normalizeSearchText(g.name).contains(normQuery)) {
                          return true;
                        }
                        if (g.description != null &&
                            ProductModel.normalizeSearchText(g.description!).contains(normQuery)) {
                          return true;
                        }
                        final links = linksByGroup[g.id] ?? const [];
                        for (final l in links) {
                          if (l.stageLabel != null &&
                              ProductModel.normalizeSearchText(l.stageLabel!).contains(normQuery)) {
                            return true;
                          }
                          if (l.hasSpecificCategory) {
                            final catLabel = _resolveCategoryLabel(l.categoryKey!, catMap);
                            if (ProductModel.normalizeSearchText(catLabel).contains(normQuery)) {
                              return true;
                            }
                          }
                          final p = productById[l.productId];
                          if (p != null && p.matchesSearch(_searchQuery)) return true;
                        }
                        return false;
                      }).toList();

                      _latestFilteredGroups = filteredGroups;

                      // Coloca o grupo destacado (se aberto via badge do card) no topo
                      if (_highlightedGroupId != null) {
                        final idx = filteredGroups.indexWhere((g) => g.id == _highlightedGroupId);
                        if (idx > 0) {
                          final hit = filteredGroups.removeAt(idx);
                          filteredGroups.insert(0, hit);
                        }
                      }

                      return Column(
                        children: [
                          // Barra de filtros: Setor + Busca
                          Container(
                            color: Colors.white,
                            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                HorizontalWheelScroll(
                                  builder: (context, scrollController) => SingleChildScrollView(
                                    controller: scrollController,
                                    scrollDirection: Axis.horizontal,
                                    child: Row(
                                      children: [
                                        Padding(
                                          padding: const EdgeInsets.only(right: 8),
                                          child: ChoiceChip(
                                            label: Text('Todos (${allGroups.length})'),
                                            selected: _selectedSectorId == 'todas' &&
                                                !_onlyBelowMin &&
                                                !_onlyLowStockProducts,
                                            selectedColor: AppColors.primaryContainer,
                                            onSelected: (_) => setState(() {
                                              _selectedSectorId = 'todas';
                                              _onlyBelowMin = false;
                                              _onlyLowStockProducts = false;
                                            }),
                                          ),
                                        ),
                                        Padding(
                                          padding: const EdgeInsets.only(right: 8),
                                          child: FilterChip(
                                            avatar: Icon(
                                              Icons.warning_amber_rounded,
                                              size: 15,
                                              color: _onlyBelowMin
                                                  ? AppColors.stockZero
                                                  : const Color(0xFFD97706),
                                            ),
                                            label: Text('Grupos Abaixo do Mínimo ($belowMinCount)'),
                                            selected: _onlyBelowMin,
                                            selectedColor: const Color(0xFFFEE2E2),
                                            checkmarkColor: AppColors.stockZero,
                                            labelStyle: GoogleFonts.inter(
                                              fontSize: 12,
                                              fontWeight: _onlyBelowMin
                                                  ? FontWeight.w700
                                                  : FontWeight.w600,
                                              color: _onlyBelowMin
                                                  ? AppColors.stockZero
                                                  : AppColors.textPrimary,
                                            ),
                                            onSelected: (v) =>
                                                setState(() => _onlyBelowMin = v),
                                          ),
                                        ),
                                        Padding(
                                          padding: const EdgeInsets.only(right: 8),
                                          child: FilterChip(
                                            avatar: Icon(
                                              Icons.inventory_2_outlined,
                                              size: 15,
                                              color: _onlyLowStockProducts
                                                  ? const Color(0xFFB45309)
                                                  : const Color(0xFFD97706),
                                            ),
                                            label: Text(
                                                'Produtos Estoque Baixo ($lowStockItemsCount)'),
                                            selected: _onlyLowStockProducts,
                                            selectedColor: const Color(0xFFFEF3C7),
                                            checkmarkColor: const Color(0xFFB45309),
                                            labelStyle: GoogleFonts.inter(
                                              fontSize: 12,
                                              fontWeight: _onlyLowStockProducts
                                                  ? FontWeight.w700
                                                  : FontWeight.w600,
                                              color: _onlyLowStockProducts
                                                  ? const Color(0xFFB45309)
                                                  : AppColors.textPrimary,
                                            ),
                                            onSelected: (v) =>
                                                setState(() => _onlyLowStockProducts = v),
                                          ),
                                        ),
                                        ...masterCats.map((mc) {
                                          final selected =
                                              _selectedSectorId.toLowerCase() == mc.id.toLowerCase();
                                          final count = allGroups
                                              .where((g) =>
                                                  g.masterCategory.toLowerCase() == mc.id.toLowerCase())
                                              .length;
                                          return Padding(
                                            padding: const EdgeInsets.only(right: 8),
                                            child: ChoiceChip(
                                              avatar: Icon(
                                                mc.icon,
                                                size: 15,
                                                color: selected ? mc.color : AppColors.textSecondary,
                                              ),
                                              label: Text('${mc.name} ($count)'),
                                              selected: selected,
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
                                const SizedBox(height: 10),
                                TextField(
                                  controller: _searchController,
                                  onChanged: (v) => setState(() => _searchQuery = v),
                                  decoration: InputDecoration(
                                    isDense: true,
                                    hintText:
                                        'Buscar grupo, nome da placa, código interno ou estado...',
                                    prefixIcon: const Icon(Icons.search, size: 20),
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
                              ],
                            ),
                          ),
                          const Divider(height: 1, color: AppColors.border),

                          // Lista de Grupos
                          Expanded(
                            child: filteredGroups.isEmpty
                                ? Center(
                                    child: SingleChildScrollView(
                                      padding: const EdgeInsets.all(32),
                                      child: Column(
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        children: [
                                          const Icon(
                                            Icons.workspaces_outlined,
                                            size: 56,
                                            color: AppColors.textMuted,
                                          ),
                                          const SizedBox(height: 14),
                                          Text(
                                            allGroups.isEmpty
                                                ? 'Nenhum grupo de placas cadastrado ainda'
                                                : 'Nenhum grupo encontrado para o filtro atual',
                                            textAlign: TextAlign.center,
                                            style: GoogleFonts.inter(
                                              fontSize: 16,
                                              fontWeight: FontWeight.w700,
                                              color: AppColors.textPrimary,
                                            ),
                                          ),
                                          const SizedBox(height: 8),
                                          Text(
                                            'Agrupe os diferentes estados da mesma placa (ex: PCI Virgem, Só SMD, Revisão, Pronta) para ver instantaneamente quantas placas consegue produzir.',
                                            textAlign: TextAlign.center,
                                            style: GoogleFonts.inter(
                                              fontSize: 13,
                                              color: AppColors.textSecondary,
                                            ),
                                          ),
                                          const SizedBox(height: 18),
                                          ElevatedButton.icon(
                                            onPressed: () => _openCreateOrEditGroupDialog(),
                                            icon: const Icon(Icons.add),
                                            label: const Text('Criar Primeiro Grupo'),
                                          ),
                                        ],
                                      ),
                                    ),
                                  )
                                : ScrollConfiguration(
                                    behavior: ScrollConfiguration.of(context).copyWith(
                                      dragDevices: const {
                                        PointerDeviceKind.touch,
                                        PointerDeviceKind.stylus,
                                        PointerDeviceKind.trackpad,
                                      },
                                    ),
                                    child: ListView.separated(
                                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
                                      itemCount: filteredGroups.length,
                                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                                      itemBuilder: (context, index) {
                                        final group = filteredGroups[index];
                                        final links = linksByGroup[group.id] ?? const [];
                                        final isHighlighted = group.id == _highlightedGroupId;
                                        return _buildGroupCard(
                                          group: group,
                                          links: links,
                                          productById: productById,
                                          linksByProduct: linksByProduct,
                                          groupById: groupById,
                                          catMap: catMap,
                                          isHighlighted: isHighlighted,
                                          isMobile: isMobile,
                                        );
                                      },
                                    ),
                                  ),
                          ),
                        ],
                      );
                    },
                  );
                },
              );
            },
          );
        },
      ),
    );
  }

  Widget _buildGroupCard({
    required ProductGroupModel group,
    required List<ProductGroupItemModel> links,
    required Map<String, ProductModel> productById,
    required Map<String, List<ProductGroupItemModel>> linksByProduct,
    required Map<String, ProductGroupModel> groupById,
    required Map<String, String> catMap,
    required bool isHighlighted,
    required bool isMobile,
  }) {
    final isExpanded = _expandedGroupIds.contains(group.id);
    double totalPotential = 0;
    int sharedItemsCount = 0;
    final resolvedRows = <({
      ProductGroupItemModel link,
      ProductModel product,
      double effectiveQty,
      String? categoryLabel,
      List<ProductGroupModel> sharedWith,
    })>[];

    final seenLinkKeys = <String>{};
    for (final link in links) {
      if (!seenLinkKeys.add(link.uniqueLinkKey)) continue;
      final prod = productById[link.productId];
      if (prod == null || prod.isArchived) continue;
      final effectiveQty = link.effectiveQuantityFor(prod);
      totalPotential += effectiveQty;

      final sharedWith = <ProductGroupModel>[];
      final seenSharedGroupIds = <String>{};
      for (final otherLink in (linksByProduct[prod.id] ?? const <ProductGroupItemModel>[])) {
        if (otherLink.groupId == group.id) continue;
        if (!link.overlapsStockWith(otherLink)) continue;
        final otherGrp = groupById[otherLink.groupId];
        if (otherGrp != null && seenSharedGroupIds.add(otherGrp.id)) {
          sharedWith.add(otherGrp);
        }
      }
      if (sharedWith.isNotEmpty) sharedItemsCount++;

      final categoryLabel = link.hasSpecificCategory
          ? _resolveCategoryLabel(link.categoryKey!, catMap)
          : null;

      resolvedRows.add((
        link: link,
        product: prod,
        effectiveQty: effectiveQty,
        categoryLabel: categoryLabel,
        sharedWith: sharedWith,
      ));
    }
    totalPotential = (totalPotential * 1000).roundToDouble() / 1000;

    final sectorName = group.masterCategory == 'todas'
        ? 'Todos os Setores'
        : InventoryService.instance.getMasterCategoryName(group.masterCategory);
    final sectorColor = _groupSectorColor(group);
    final isBelowMin = group.isBelowMinStock(totalPotential);

    return Card(
      margin: EdgeInsets.zero,
      elevation: isHighlighted ? 2 : 0,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: isBelowMin
              ? AppColors.stockZero.withValues(alpha: 0.75)
              : (isHighlighted
                  ? const Color(0xFF60A5FA)
                  : const Color(0xFF93C5FD)),
          width: isBelowMin ? 1.8 : (isHighlighted ? 2.0 : 1.5),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Cabeçalho compacto do Grupo com seta de expandir/recolher à direita
          Material(
            color: isBelowMin
                ? const Color(0xFFFEF2F2)
                : sectorColor.withValues(alpha: 0.06),
            child: InkWell(
              onTap: () => _toggleGroupExpanded(group.id),
              child: Container(
                padding: EdgeInsets.symmetric(
                  horizontal: isMobile ? 10 : 12,
                  vertical: isMobile ? 8 : 9,
                ),
                decoration: BoxDecoration(
                  border: isExpanded
                      ? Border(
                          bottom: BorderSide(
                            color: isBelowMin
                                ? AppColors.stockZero.withValues(alpha: 0.30)
                                : const Color(0xFFBFDBFE),
                          ),
                        )
                      : null,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    // Esquerda + Ações (responsivo com Wrap interno)
                    Expanded(
                      child: Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 10,
                        runSpacing: 6,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                padding: const EdgeInsets.all(7),
                                decoration: BoxDecoration(
                                  color: sectorColor.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Icon(
                                  Icons.workspaces_outlined,
                                  color: sectorColor,
                                  size: 18,
                                ),
                              ),
                              const SizedBox(width: 10),
                              ConstrainedBox(
                                constraints: BoxConstraints(maxWidth: isMobile ? 210 : 440),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Wrap(
                                      spacing: 6,
                                      runSpacing: 3,
                                      crossAxisAlignment: WrapCrossAlignment.center,
                                      children: [
                                        Text(
                                          group.name,
                                          style: GoogleFonts.inter(
                                            fontSize: 14.5,
                                            fontWeight: FontWeight.w800,
                                            color: AppColors.textPrimary,
                                          ),
                                        ),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 6, vertical: 1.5),
                                          decoration: BoxDecoration(
                                            color: sectorColor.withValues(alpha: 0.12),
                                            borderRadius: BorderRadius.circular(5),
                                          ),
                                          child: Text(
                                            sectorName,
                                            style: GoogleFonts.inter(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w700,
                                              color: sectorColor,
                                            ),
                                          ),
                                        ),
                                        if (isBelowMin)
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 6, vertical: 1.5),
                                            decoration: BoxDecoration(
                                              color: AppColors.stockZero,
                                              borderRadius: BorderRadius.circular(5),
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
                                    if (group.description != null && group.description!.isNotEmpty)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 1),
                                        child: Text(
                                          group.description!,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: GoogleFonts.inter(
                                            fontSize: 11.5,
                                            color: AppColors.textSecondary,
                                          ),
                                        ),
                                      ),
                                    if (group.minQuantity > 0 ||
                                        group.suggestedPurchaseQuantity > 0)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 3),
                                        child: Wrap(
                                          spacing: 6,
                                          runSpacing: 3,
                                          children: [
                                            if (group.minQuantity > 0)
                                              Container(
                                                padding: const EdgeInsets.symmetric(
                                                    horizontal: 6, vertical: 1.5),
                                                decoration: BoxDecoration(
                                                  color: Colors.white,
                                                  borderRadius: BorderRadius.circular(5),
                                                  border: Border.all(color: AppColors.border),
                                                ),
                                                child: Text(
                                                  'Mínimo: ${ProductModel.formatQuantity(group.minQuantity, useThousandSeparator: true)} un',
                                                  style: GoogleFonts.inter(
                                                    fontSize: 10.5,
                                                    fontWeight: FontWeight.w700,
                                                    color: isBelowMin
                                                        ? AppColors.stockZero
                                                        : AppColors.textSecondary,
                                                  ),
                                                ),
                                              ),
                                            if (group.suggestedPurchaseQuantity > 0)
                                              Container(
                                                padding: const EdgeInsets.symmetric(
                                                    horizontal: 6, vertical: 1.5),
                                                decoration: BoxDecoration(
                                                  color: isBelowMin
                                                      ? const Color(0xFFFEF3C7)
                                                      : Colors.white,
                                                  borderRadius: BorderRadius.circular(5),
                                                  border: Border.all(
                                                    color: isBelowMin
                                                        ? const Color(0xFFF59E0B)
                                                        : AppColors.border,
                                                  ),
                                                ),
                                                child: Text(
                                                  'Compra sugerida: ${ProductModel.formatQuantity(group.suggestedPurchaseQuantity, useThousandSeparator: true)} un',
                                                  style: GoogleFonts.inter(
                                                    fontSize: 10.5,
                                                    fontWeight: FontWeight.w700,
                                                    color: isBelowMin
                                                        ? const Color(0xFFB45309)
                                                        : AppColors.textPrimary,
                                                  ),
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),

                          // Box Total do Grupo + Ações compactas
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Container(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: isBelowMin
                                        ? AppColors.stockZero.withValues(alpha: 0.5)
                                        : sectorColor.withValues(alpha: 0.4),
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.baseline,
                                  textBaseline: TextBaseline.alphabetic,
                                  children: [
                                    Column(
                                      crossAxisAlignment: CrossAxisAlignment.end,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          '${ProductModel.formatQuantity(totalPotential, useThousandSeparator: true)} un',
                                          style: GoogleFonts.inter(
                                            fontSize: 16.5,
                                            fontWeight: FontWeight.w800,
                                            color: (isBelowMin || totalPotential <= 0)
                                                ? AppColors.stockZero
                                                : AppColors.stockNormal,
                                          ),
                                        ),
                                        Text(
                                          '${resolvedRows.length} item(ns)',
                                          style: GoogleFonts.inter(
                                            fontSize: 10,
                                            color: AppColors.textSecondary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 6),
                                  minimumSize: const Size(0, 32),
                                  visualDensity: VisualDensity.compact,
                                ),
                                onPressed: () => _openManageGroupItemsDialog(group),
                                icon: const Icon(Icons.playlist_add, size: 16),
                                label: Text(
                                  isMobile ? 'Itens' : 'Gerenciar Itens',
                                  style: GoogleFonts.inter(
                                      fontSize: 12, fontWeight: FontWeight.w600),
                                ),
                              ),
                              IconButton(
                                tooltip: 'Editar Grupo',
                                visualDensity: VisualDensity.compact,
                                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                                icon: const Icon(Icons.edit_outlined, size: 18),
                                onPressed: () =>
                                    _openCreateOrEditGroupDialog(groupToEdit: group),
                              ),
                              IconButton(
                                tooltip: 'Excluir Grupo',
                                visualDensity: VisualDensity.compact,
                                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                                icon: const Icon(Icons.delete_outline,
                                    size: 18, color: AppColors.stockZero),
                                onPressed: () => _confirmDeleteGroup(group),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 4),
                    // Seta no lado direito para abrir/fechar o grupo
                    Tooltip(
                      message: isExpanded ? 'Recolher grupo' : 'Abrir itens do grupo',
                      child: InkWell(
                        borderRadius: BorderRadius.circular(20),
                        onTap: () => _toggleGroupExpanded(group.id),
                        child: Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.85),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: sectorColor.withValues(alpha: 0.35),
                            ),
                          ),
                          child: AnimatedRotation(
                            turns: isExpanded ? 0.5 : 0.0,
                            duration: const Duration(milliseconds: 180),
                            child: Icon(
                              Icons.keyboard_arrow_down_rounded,
                              size: 22,
                              color: sectorColor,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

          if (isExpanded) ...[
            if (sharedItemsCount > 0)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                color: const Color(0xFFFFFBEB),
                child: Row(
                  children: [
                    const Icon(Icons.hub_outlined, size: 15, color: Color(0xFFB45309)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '$sharedItemsCount item(ns) deste grupo (ex: PCI compartilhada) também pertence(m) a outro(s) grupo(s). O saldo é único no estoque.',
                        style: GoogleFonts.inter(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: const Color(0xFF92400E),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

            // Lista de Itens / Estados do Grupo com reordenação por arrastar e soltar
            if (resolvedRows.isEmpty)
              Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    const Icon(Icons.info_outline, size: 18, color: AppColors.textMuted),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Nenhum produto vinculado ainda. Clique em "Gerenciar Itens" para adicionar os estados desta placa.',
                        style: GoogleFonts.inter(fontSize: 12.5, color: AppColors.textSecondary),
                      ),
                    ),
                  ],
                ),
              )
            else ...[
              Builder(
                builder: (context) {
                  final displayedRows = _onlyLowStockProducts
                      ? resolvedRows
                          .where((r) => _isItemLowStock(r.product, r.effectiveQty))
                          .toList()
                      : resolvedRows;
                  final canReorderHere = !_onlyLowStockProducts && displayedRows.length > 1;

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_onlyLowStockProducts)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
                          color: const Color(0xFFFEF3C7),
                          child: Row(
                            children: [
                              const Icon(Icons.filter_alt_outlined,
                                  size: 14, color: Color(0xFFB45309)),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  'Filtro ativo: exibindo ${displayedRows.length} de ${resolvedRows.length} item(ns) com estoque baixo/zerado.',
                                  style: GoogleFonts.inter(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: const Color(0xFF92400E),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        )
                      else if (displayedRows.length > 1)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
                          color: AppColors.background,
                          child: Row(
                            children: [
                              const Icon(Icons.drag_indicator_rounded,
                                  size: 14, color: AppColors.textMuted),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  'Arraste os itens para cima ou para baixo para reordenar dentro deste grupo.',
                                  style: GoogleFonts.inter(
                                    fontSize: 11,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ReorderableListView.builder(
                        primary: false,
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        buildDefaultDragHandles: false,
                        itemCount: displayedRows.length,
                        proxyDecorator: (child, index, animation) {
                          return Material(
                            elevation: 6,
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(8),
                            shadowColor: Colors.black26,
                            child: Container(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: sectorColor.withValues(alpha: 0.6),
                                  width: 1.5,
                                ),
                              ),
                              child: child,
                            ),
                          );
                        },
                        onReorderItem: (oldIndex, newIndex) {
                          if (!canReorderHere || oldIndex == newIndex) return;
                          final orderedIds = displayedRows.map((r) => r.link.id).toList();
                          final moved = orderedIds.removeAt(oldIndex);
                          orderedIds.insert(newIndex, moved);
                          InventoryService.instance.reorderGroupItems(group.id, orderedIds);
                        },
                        itemBuilder: (context, idx) {
                          final row = displayedRows[idx];
                          final prod = row.product;
                          final link = row.link;
                          final code = (prod.internalCode ?? prod.code ?? '').trim();
                          final isRowLow = _isItemLowStock(prod, row.effectiveQty);
                          final truePosition =
                              resolvedRows.indexWhere((r) => r.link.id == link.id) + 1;

                  final infoColumn = Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                            decoration: BoxDecoration(
                              color: AppColors.background,
                              borderRadius: BorderRadius.circular(5),
                              border: Border.all(color: AppColors.border),
                            ),
                            child: Text(
                              '${truePosition > 0 ? truePosition : idx + 1}º',
                              style: GoogleFonts.inter(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ),
                          if (link.stageLabel != null && link.stageLabel!.isNotEmpty)
                            Container(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: sectorColor.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: Text(
                                link.stageLabel!,
                                style: GoogleFonts.inter(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w800,
                                  color: sectorColor,
                                ),
                              ),
                            ),
                          if (row.categoryLabel != null)
                            Container(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF5F3FF),
                                borderRadius: BorderRadius.circular(5),
                                border: Border.all(color: const Color(0xFFC4B5FD)),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.label_outline,
                                      size: 11, color: Color(0xFF6D28D9)),
                                  const SizedBox(width: 3),
                                  Text(
                                    'Cat.: ${row.categoryLabel!}',
                                    style: GoogleFonts.inter(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w800,
                                      color: const Color(0xFF6D28D9),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                                  Text(
                                    prod.name,
                                    style: GoogleFonts.inter(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.textPrimary,
                                    ),
                                  ),
                                  if (isRowLow)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 6, vertical: 1.5),
                                      decoration: BoxDecoration(
                                        color: row.effectiveQty <= 0
                                            ? const Color(0xFFFEE2E2)
                                            : const Color(0xFFFEF3C7),
                                        borderRadius: BorderRadius.circular(5),
                                      ),
                                      child: Text(
                                        row.effectiveQty <= 0 ? 'ZERADO' : 'ESTOQUE BAIXO',
                                        style: GoogleFonts.inter(
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w800,
                                          color: row.effectiveQty <= 0
                                              ? AppColors.stockZero
                                              : const Color(0xFFB45309),
                                        ),
                                      ),
                                    ),
                                  if (link.excludeFromNeedReport)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 6, vertical: 1.5),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFF1F5F9),
                                        borderRadius: BorderRadius.circular(5),
                                        border: Border.all(color: const Color(0xFFCBD5E1)),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(Icons.block_outlined,
                                              size: 10.5, color: Color(0xFF64748B)),
                                          const SizedBox(width: 3),
                                          Text(
                                            'Fora do Rel. Necessidade',
                                            style: GoogleFonts.inter(
                                              fontSize: 9.5,
                                              fontWeight: FontWeight.w700,
                                              color: const Color(0xFF475569),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                      const SizedBox(height: 3),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (code.isNotEmpty)
                            Text(
                              'Cód. Int: $code',
                              style: GoogleFonts.robotoMono(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: AppColors.primaryDark,
                              ),
                            ),
                          if (row.categoryLabel != null)
                            Text(
                              '(Contando apenas "${row.categoryLabel}" de ${ProductModel.formatQuantity(prod.quantity, useThousandSeparator: true)} ${prod.unitSymbol} totais)',
                              style: GoogleFonts.inter(
                                fontSize: 10.5,
                                fontStyle: FontStyle.italic,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          if (row.sharedWith.isNotEmpty)
                            Container(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFEF3C7),
                                borderRadius: BorderRadius.circular(5),
                                border: Border.all(
                                  color: const Color(0xFFF59E0B).withValues(alpha: 0.5),
                                ),
                              ),
                              child: Text(
                                'Compartilhada com: ${row.sharedWith.map((g) => g.name).join(", ")}',
                                style: GoogleFonts.inter(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: const Color(0xFFB45309),
                                ),
                              ),
                            ),
                        ],
                      ),
                      if (prod.hasCategorySplit && !link.hasSpecificCategory)
                        Padding(
                          padding: const EdgeInsets.only(top: 5),
                          child: Wrap(
                            spacing: 5,
                            runSpacing: 4,
                            children: prod.splitCategoryKeys.map((cid) {
                              final cName = _resolveCategoryLabel(cid, catMap);
                              final cQty = prod.quantityForCategory(cid);
                              return Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF5F3FF),
                                  borderRadius: BorderRadius.circular(5),
                                  border: Border.all(color: const Color(0xFFDDD6FE)),
                                ),
                                child: Text(
                                  '$cName: ${ProductModel.formatQuantity(cQty, useThousandSeparator: true)} ${prod.unitSymbol}',
                                  style: GoogleFonts.inter(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: const Color(0xFF6D28D9),
                                  ),
                                ),
                              );
                            }).toList(),
                          ),
                        ),
                    ],
                  );

                  final controlsRow = Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '${ProductModel.formatQuantity(row.effectiveQty, useThousandSeparator: true)} ${prod.unitSymbol}',
                        style: GoogleFonts.inter(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w800,
                          color: row.effectiveQty > 0
                              ? AppColors.stockNormal
                              : AppColors.stockZero,
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton(
                        tooltip: '-1 ${prod.unitSymbol}',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.remove_circle_outline, size: 20),
                        onPressed: row.effectiveQty > 0
                            ? () => _quickAdjustFromGroup(
                                  prod,
                                  -1,
                                  catMap,
                                  lockedCategoryKey: link.categoryKey,
                                )
                            : null,
                      ),
                      OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          minimumSize: const Size(0, 32),
                          visualDensity: VisualDensity.compact,
                        ),
                        onPressed: () => _openAddToCartFromGroup(
                          prod,
                          catMap,
                          lockedCategoryKey: link.categoryKey,
                        ),
                        child: Text(
                          'Pegar...',
                          style: GoogleFonts.inter(fontSize: 11.5, fontWeight: FontWeight.w700),
                        ),
                      ),
                      IconButton(
                        tooltip: '+1 ${prod.unitSymbol}',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(
                          Icons.add_circle_outline,
                          size: 20,
                          color: AppColors.primary,
                        ),
                        onPressed: () => _quickAdjustFromGroup(
                          prod,
                          1,
                          catMap,
                          lockedCategoryKey: link.categoryKey,
                        ),
                      ),
                      IconButton(
                        tooltip: link.excludeFromNeedReport
                            ? 'Fora do Relatório de Necessidade — clique para incluir'
                            : 'No Relatório de Necessidade — clique para deixar fora',
                        visualDensity: VisualDensity.compact,
                        icon: Icon(
                          link.excludeFromNeedReport
                              ? Icons.block_outlined
                              : Icons.fact_check_outlined,
                          size: 19,
                          color: link.excludeFromNeedReport
                              ? const Color(0xFFD97706)
                              : const Color(0xFF059669),
                        ),
                        onPressed: () async {
                          final nextExclude = !link.excludeFromNeedReport;
                          await InventoryService.instance.setGroupItemExcludeFromNeedReport(
                            groupId: group.id,
                            linkId: link.id,
                            exclude: nextExclude,
                          );
                          if (context.mounted) {
                            AppSnackBar.show(
                              context,
                              backgroundColor: nextExclude
                                  ? const Color(0xFF475569)
                                  : AppColors.stockNormal,
                              message: nextExclude
                                  ? '"${prod.name}" marcado para ficar FORA dos relatórios de necessidade.'
                                  : '"${prod.name}" incluído novamente nos relatórios de necessidade.',
                              duration: const Duration(milliseconds: 2200),
                            );
                          }
                        },
                      ),
                      IconButton(
                        tooltip: 'Remover do grupo (mantém no estoque)',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.link_off, size: 18, color: AppColors.textMuted),
                        onPressed: () async {
                          await InventoryService.instance.removeProductFromGroup(
                            group.id,
                            prod.id,
                            linkId: link.id,
                            categoryKey: link.categoryKey,
                          );
                        },
                      ),
                    ],
                  );

                  final dragHandle = ReorderableDragStartListener(
                    index: idx,
                    enabled: canReorderHere,
                    child: MouseRegion(
                      cursor: canReorderHere ? SystemMouseCursors.grab : SystemMouseCursors.basic,
                      child: Container(
                        width: 34,
                        height: 38,
                        color: Colors.transparent,
                        alignment: Alignment.center,
                        child: Icon(
                          Icons.drag_indicator_rounded,
                          size: 20,
                          color: canReorderHere
                              ? AppColors.textMuted
                              : AppColors.textMuted.withValues(alpha: 0.3),
                        ),
                      ),
                    ),
                  );

                  void moveItemBy(int delta) {
                    if (!canReorderHere) return;
                    final targetIdx = idx + delta;
                    if (targetIdx < 0 || targetIdx >= displayedRows.length) return;
                    final orderedIds = displayedRows.map((r) => r.link.id).toList();
                    final moved = orderedIds.removeAt(idx);
                    orderedIds.insert(targetIdx, moved);
                    InventoryService.instance.reorderGroupItems(group.id, orderedIds);
                  }

                  final Widget? quickOrderButtons = canReorderHere
                      ? Padding(
                          padding: const EdgeInsets.only(right: 4),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              InkWell(
                                borderRadius: BorderRadius.circular(4),
                                onTap: idx > 0 ? () => moveItemBy(-1) : null,
                                child: Padding(
                                  padding: const EdgeInsets.all(1),
                                  child: Icon(
                                    Icons.keyboard_arrow_up_rounded,
                                    size: 17,
                                    color: idx > 0
                                        ? AppColors.textSecondary
                                        : AppColors.textMuted.withValues(alpha: 0.35),
                                  ),
                                ),
                              ),
                              InkWell(
                                borderRadius: BorderRadius.circular(4),
                                onTap: idx < displayedRows.length - 1 ? () => moveItemBy(1) : null,
                                child: Padding(
                                  padding: const EdgeInsets.all(1),
                                  child: Icon(
                                    Icons.keyboard_arrow_down_rounded,
                                    size: 17,
                                    color: idx < displayedRows.length - 1
                                        ? AppColors.textSecondary
                                        : AppColors.textMuted.withValues(alpha: 0.35),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        )
                      : null;

                  // No Windows/Web, toda a área esquerda (alça + informações + espaço vazio)
                  // aceita clique e arraste imediato com o mouse sem conflito com botões ou Tooltip.
                  // No Android (touch), a alça arrasta na hora e o corpo arrasta por toque longo.
                  final Widget rowContent;
                  if (isMobile) {
                    rowContent = Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        dragHandle,
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              ReorderableDelayedDragStartListener(
                                index: idx,
                                enabled: canReorderHere,
                                child: Container(
                                  width: double.infinity,
                                  color: Colors.transparent,
                                  child: infoColumn,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Align(
                                alignment: Alignment.centerRight,
                                child: controlsRow,
                              ),
                            ],
                          ),
                        ),
                      ],
                    );
                  } else {
                    rowContent = Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        ?quickOrderButtons,
                        Expanded(
                          child: ReorderableDragStartListener(
                            index: idx,
                            enabled: canReorderHere,
                            child: MouseRegion(
                              cursor: canReorderHere
                                  ? SystemMouseCursors.grab
                                  : SystemMouseCursors.basic,
                              child: Container(
                                color: Colors.transparent,
                                padding: const EdgeInsets.symmetric(vertical: 2),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  children: [
                                    if (canReorderHere)
                                      const Padding(
                                        padding: EdgeInsets.only(right: 10, left: 2),
                                        child: Icon(
                                          Icons.drag_indicator_rounded,
                                          size: 20,
                                          color: AppColors.textMuted,
                                        ),
                                      ),
                                    Expanded(child: infoColumn),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        controlsRow,
                      ],
                    );
                  }

                  return Container(
                    key: ValueKey('group-item-${link.id}'),
                    decoration: BoxDecoration(
                      color: link.excludeFromNeedReport
                          ? const Color(0xFFF8FAFC)
                          : Colors.white,
                      border: idx > 0
                          ? const Border(top: BorderSide(color: AppColors.border))
                          : null,
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    child: rowContent,
                  );
                },
              ),
                    ],
                  );
                },
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _GroupFormDialog extends StatefulWidget {
  final ProductGroupModel? groupToEdit;
  final String defaultSectorId;

  const _GroupFormDialog({
    this.groupToEdit,
    required this.defaultSectorId,
  });

  @override
  State<_GroupFormDialog> createState() => _GroupFormDialogState();
}

class _GroupFormDialogState extends State<_GroupFormDialog> {
  late final TextEditingController _nameController;
  late final TextEditingController _descController;
  late final TextEditingController _minQtyController;
  late final TextEditingController _purchaseQtyController;
  late String _selectedSector;
  bool _isSaving = false;
  String? _error;

  bool get _isEditing => widget.groupToEdit != null;

  @override
  void initState() {
    super.initState();
    final g = widget.groupToEdit;
    _nameController = TextEditingController(text: g?.name ?? '');
    _descController = TextEditingController(text: g?.description ?? '');
    _minQtyController = TextEditingController(
      text: g != null && g.minQuantity > 0
          ? ProductModel.formatQuantity(g.minQuantity)
          : '',
    );
    _purchaseQtyController = TextEditingController(
      text: g != null && g.suggestedPurchaseQuantity > 0
          ? ProductModel.formatQuantity(g.suggestedPurchaseQuantity)
          : '',
    );
    _selectedSector = g?.masterCategory ?? widget.defaultSectorId;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _descController.dispose();
    _minQtyController.dispose();
    _purchaseQtyController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Digite um nome para o grupo.');
      return;
    }

    final minText = _minQtyController.text.trim();
    final minQty = minText.isEmpty ? 0.0 : ProductModel.parseQuantity(minText);
    if (minQty == null || minQty < 0) {
      setState(() => _error = 'Quantidade mínima inválida.');
      return;
    }

    final purchaseText = _purchaseQtyController.text.trim();
    final purchaseQty = purchaseText.isEmpty ? 0.0 : ProductModel.parseQuantity(purchaseText);
    if (purchaseQty == null || purchaseQty < 0) {
      setState(() => _error = 'Quantidade sugerida de compra inválida.');
      return;
    }

    setState(() {
      _isSaving = true;
      _error = null;
    });
    try {
      final ProductGroupModel saved;
      if (_isEditing) {
        saved = await InventoryService.instance.updateProductGroup(
          widget.groupToEdit!.copyWith(
            name: name,
            description: _descController.text.trim().isEmpty ? null : _descController.text.trim(),
            clearDescription: _descController.text.trim().isEmpty,
            masterCategory: _selectedSector,
            minQuantity: minQty,
            suggestedPurchaseQuantity: purchaseQty,
          ),
        );
      } else {
        saved = await InventoryService.instance.createProductGroup(
          name: name,
          description: _descController.text.trim().isEmpty ? null : _descController.text.trim(),
          masterCategory: _selectedSector,
          minQuantity: minQty,
          suggestedPurchaseQuantity: purchaseQty,
        );
      }
      if (mounted) {
        Navigator.of(context).pop(saved);
        AppSnackBar.show(
          context,
          backgroundColor: AppColors.stockNormal,
          message: _isEditing
              ? 'Grupo "${saved.name}" atualizado!'
              : 'Grupo "${saved.name}" criado! Agora selecione os itens/estados dele.',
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
    final masterCats = InventoryService.instance.masterCategories;

    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Text(
        _isEditing ? 'Editar Grupo' : 'Novo Grupo de Placas / Itens',
        style: GoogleFonts.inter(fontSize: 16, fontWeight: FontWeight.w800),
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _nameController,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Nome do Grupo *',
                  hintText: 'Ex: Placa Slim 300 Normatizada',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _descController,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Descrição (opcional)',
                  hintText: 'Ex: Reúne PCI virgem, placas só SMD, revisão e prontas',
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _minQtyController,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: const InputDecoration(
                        labelText: 'Estoque Mínimo',
                        hintText: 'Ex: 100',
                        suffixText: 'un',
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: _purchaseQtyController,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: const InputDecoration(
                        labelText: 'Qtd. Sugerida Compra',
                        hintText: 'Ex: 500',
                        suffixText: 'un',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                'Setor (a cor do grupo segue automaticamente a cor do setor):',
                style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  ...masterCats.map((mc) {
                    final sel = _selectedSector.toLowerCase() == mc.id.toLowerCase();
                    return ChoiceChip(
                      avatar: Icon(
                        mc.icon,
                        size: 15,
                        color: sel ? mc.color : AppColors.textSecondary,
                      ),
                      label: Text(mc.name),
                      selected: sel,
                      selectedColor: mc.color.withValues(alpha: 0.16),
                      onSelected: (_) => setState(() => _selectedSector = mc.id),
                    );
                  }),
                  ChoiceChip(
                    label: const Text('Todos'),
                    selected: _selectedSector == 'todas',
                    onSelected: (_) => setState(() => _selectedSector = 'todas'),
                  ),
                ],
              ),
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(
                  _error!,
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
          onPressed: _isSaving ? null : () => Navigator.of(context).pop(null),
          child: const Text('Cancelar'),
        ),
        ElevatedButton(
          onPressed: _isSaving ? null : _save,
          child: Text(_isEditing ? 'Salvar' : 'Criar Grupo'),
        ),
      ],
    );
  }
}

class _ManageGroupItemsDialog extends StatefulWidget {
  final ProductGroupModel group;

  const _ManageGroupItemsDialog({required this.group});

  @override
  State<_ManageGroupItemsDialog> createState() => _ManageGroupItemsDialogState();
}

class _ManageGroupItemsDialogState extends State<_ManageGroupItemsDialog> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  bool _onlyGroupSector = true;
  bool _isSaving = false;

  // uniqueLinkKey ('productId::' ou 'productId::categoryKey') -> stageLabel controller
  final Map<String, TextEditingController> _selectedStageControllers = {};
  final Map<String, ({String productId, String? categoryKey, bool excludeFromNeedReport})>
      _selectedMeta = {};
  final List<String> _selectedOrder = [];

  @override
  void initState() {
    super.initState();
    _onlyGroupSector = widget.group.masterCategory != 'todas';
    final existingLinks = InventoryService.instance.getItemsForGroup(widget.group.id);
    for (final link in existingLinks) {
      final key = link.uniqueLinkKey;
      if (_selectedMeta.containsKey(key)) continue;
      _selectedOrder.add(key);
      _selectedMeta[key] = (
        productId: link.productId,
        categoryKey: link.categoryKey,
        excludeFromNeedReport: link.excludeFromNeedReport,
      );
      _selectedStageControllers[key] =
          TextEditingController(text: link.stageLabel ?? '');
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    for (final c in _selectedStageControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  String _resolveCatName(String categoryKey, Map<String, String> catMap) {
    if (ProductModel.isLocalSplitKey(categoryKey)) {
      return ProductModel.localSplitName(categoryKey);
    }
    return catMap[categoryKey] ?? InventoryService.instance.getCategoryNameById(categoryKey);
  }

  bool _isProductSelectedAny(String productId) {
    return _selectedMeta.values.any((m) => m.productId == productId);
  }

  void _toggleEntry(String productId, {String? categoryKey}) {
    final cleanCat = ProductGroupItemModel.normalizeCategoryKey(categoryKey);
    final key = ProductGroupItemModel.buildUniqueLinkKey(productId, cleanCat);
    setState(() {
      if (_selectedMeta.containsKey(key)) {
        _selectedStageControllers.remove(key)?.dispose();
        _selectedMeta.remove(key);
        _selectedOrder.remove(key);
      } else {
        // Evita contagem duplicada no mesmo grupo:
        // - Marcar "Item completo" desmarca categorias individuais desse mesmo produto
        // - Marcar uma categoria específica desmarca "Item completo" desse mesmo produto
        if (cleanCat == null) {
          final keysToRemove = _selectedMeta.entries
              .where((e) => e.value.productId == productId && e.value.categoryKey != null)
              .map((e) => e.key)
              .toList();
          for (final rk in keysToRemove) {
            _selectedStageControllers.remove(rk)?.dispose();
            _selectedMeta.remove(rk);
            _selectedOrder.remove(rk);
          }
        } else {
          final wholeKey = ProductGroupItemModel.buildUniqueLinkKey(productId, null);
          if (_selectedMeta.containsKey(wholeKey)) {
            _selectedStageControllers.remove(wholeKey)?.dispose();
            _selectedMeta.remove(wholeKey);
            _selectedOrder.remove(wholeKey);
          }
        }

        _selectedOrder.add(key);
        _selectedMeta[key] = (
          productId: productId,
          categoryKey: cleanCat,
          excludeFromNeedReport: false,
        );
        _selectedStageControllers[key] = TextEditingController();
      }
    });
  }

  Future<void> _save() async {
    setState(() => _isSaving = true);
    try {
      final entries = _selectedOrder
          .where(_selectedMeta.containsKey)
          .map((key) {
            final meta = _selectedMeta[key]!;
            return GroupItemInput(
              productId: meta.productId,
              categoryKey: meta.categoryKey,
              stageLabel: _selectedStageControllers[key]?.text.trim(),
              excludeFromNeedReport: meta.excludeFromNeedReport,
            );
          })
          .toList();
      await InventoryService.instance.setGroupItems(widget.group.id, entries);
      if (mounted) {
        Navigator.of(context).pop();
        AppSnackBar.show(
          context,
          backgroundColor: AppColors.stockNormal,
          message:
              'Grupo "${widget.group.name}" atualizado com ${entries.length} vínculo(s)!',
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final allActive = InventoryService.instance.activeProducts;
    final catMap = {
      for (final c in InventoryService.instance.currentCategories) c.id: c.name,
    };

    final trimmedQuery = _searchQuery.trim();
    final preFiltered = allActive.where((p) {
      if (_isProductSelectedAny(p.id)) return true;
      if (_onlyGroupSector &&
          widget.group.masterCategory != 'todas' &&
          !p.masterCategories.any(
              (m) => m.toLowerCase() == widget.group.masterCategory.toLowerCase())) {
        return false;
      }
      return true;
    }).toList();

    final List<ProductModel> filtered;
    if (trimmedQuery.isNotEmpty) {
      filtered = ProductModel.filterAndSortByRelevance(
        preFiltered,
        trimmedQuery,
        tieBreaker: (a, b) {
          final aSel = _isProductSelectedAny(a.id);
          final bSel = _isProductSelectedAny(b.id);
          if (aSel != bSel) return aSel ? -1 : 1;
          return a.name.toLowerCase().compareTo(b.name.toLowerCase());
        },
      );
    } else {
      // Sem busca: selecionados primeiro para facilitar revisão e rótulo do estado
      filtered = preFiltered
        ..sort((a, b) {
          final aSel = _isProductSelectedAny(a.id);
          final bSel = _isProductSelectedAny(b.id);
          if (aSel != bSel) return aSel ? -1 : 1;
          return a.name.toLowerCase().compareTo(b.name.toLowerCase());
        });
    }

    final visibleList = _searchQuery.trim().isEmpty && filtered.length > 150
        ? filtered.take(150).toList()
        : filtered;
    final groupSectorColor = widget.group.masterCategory == 'todas'
        ? AppColors.primary
        : InventoryService.instance.getMasterCategoryById(widget.group.masterCategory).color;

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 700, maxHeight: 740),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.playlist_add, color: groupSectorColor, size: 24),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Itens do Grupo: ${widget.group.name}',
                          style: GoogleFonts.inter(fontSize: 16, fontWeight: FontWeight.w800),
                        ),
                        Text(
                          'Marque os itens inteiros ou categorias específicas de itens divididos (${_selectedOrder.length} selecionado(s))',
                          style: GoogleFonts.inter(fontSize: 12, color: AppColors.textSecondary),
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
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _searchController,
                      onChanged: (v) => setState(() => _searchQuery = v),
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: 'Pesquisar placa, PCI, categoria ou código interno...',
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
                  if (widget.group.masterCategory != 'todas') ...[
                    const SizedBox(width: 8),
                    FilterChip(
                      label: Text(
                        'Só ${InventoryService.instance.getMasterCategoryName(widget.group.masterCategory)}',
                        style: GoogleFonts.inter(fontSize: 11.5, fontWeight: FontWeight.w600),
                      ),
                      selected: _onlyGroupSector,
                      onSelected: (v) => setState(() => _onlyGroupSector = v),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 10),
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: visibleList.isEmpty
                      ? Center(
                          child: Text(
                            'Nenhum item encontrado.',
                            style: GoogleFonts.inter(color: AppColors.textMuted),
                          ),
                        )
                      : ListView.separated(
                          itemCount: visibleList.length,
                          separatorBuilder: (_, _) =>
                              const Divider(height: 1, color: AppColors.border),
                          itemBuilder: (context, idx) {
                            final p = visibleList[idx];
                            final wholeKey =
                                ProductGroupItemModel.buildUniqueLinkKey(p.id, null);
                            final isWholeSelected = _selectedMeta.containsKey(wholeKey);
                            final isAnySelected = _isProductSelectedAny(p.id);
                            final otherGroupsWhole = InventoryService.instance
                                .getSharedGroupsForProduct(
                              p.id,
                              excludeGroupId: widget.group.id,
                            );
                            final code = (p.internalCode ?? p.code ?? '').trim();
                            final sectorLabels = p.masterCategories
                                .map((m) => InventoryService.instance.getMasterCategoryName(m))
                                .join(', ');
                            final catNames = p.categoryIds
                                .map((cid) => _resolveCatName(cid, catMap))
                                .where((n) => n.isNotEmpty)
                                .toList();

                            return Container(
                              color: isAnySelected
                                  ? groupSectorColor.withValues(alpha: 0.05)
                                  : Colors.white,
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Checkbox(
                                        value: isWholeSelected,
                                        onChanged: (_) => _toggleEntry(p.id),
                                      ),
                                      Expanded(
                                        child: InkWell(
                                          onTap: () => _toggleEntry(p.id),
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Row(
                                                children: [
                                                  Expanded(
                                                    child: Text(
                                                      p.hasCategorySplit
                                                          ? '${p.name} (Item completo)'
                                                          : p.name,
                                                      style: GoogleFonts.inter(
                                                        fontSize: 13,
                                                        fontWeight: FontWeight.w700,
                                                      ),
                                                    ),
                                                  ),
                                                ],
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
                                                    'Estoque${p.hasCategorySplit ? " total" : ""}: ${ProductModel.formatQuantity(p.quantity, useThousandSeparator: true)} ${p.unitSymbol}',
                                                    style: GoogleFonts.inter(
                                                      fontSize: 11.5,
                                                      fontWeight: FontWeight.w600,
                                                      color: AppColors.textSecondary,
                                                    ),
                                                  ),
                                                  if (sectorLabels.isNotEmpty)
                                                    Text(
                                                      '• $sectorLabels',
                                                      style: GoogleFonts.inter(
                                                        fontSize: 11,
                                                        color: AppColors.textMuted,
                                                      ),
                                                    ),
                                                  if (!p.hasCategorySplit && catNames.isNotEmpty)
                                                    Text(
                                                      '• Cat: ${catNames.join(", ")}',
                                                      style: GoogleFonts.inter(
                                                        fontSize: 11,
                                                        color: AppColors.primaryDark,
                                                      ),
                                                    ),
                                                  if (!p.hasCategorySplit &&
                                                      otherGroupsWhole.isNotEmpty)
                                                    Text(
                                                      '• Também em: ${otherGroupsWhole.map((g) => g.name).join(", ")}',
                                                      style: GoogleFonts.inter(
                                                        fontSize: 11,
                                                        fontWeight: FontWeight.w600,
                                                        color: const Color(0xFFB45309),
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
                                  if (isWholeSelected)
                                    Padding(
                                      padding: const EdgeInsets.only(left: 44, top: 6, right: 8),
                                      child: TextField(
                                        controller: _selectedStageControllers[wholeKey],
                                        decoration: const InputDecoration(
                                          isDense: true,
                                          labelText: 'Rótulo do estado neste grupo (opcional)',
                                          hintText: 'Ex: PCI Virgem, Só SMD, Revisão, Pronta...',
                                          contentPadding: EdgeInsets.symmetric(
                                              horizontal: 10, vertical: 8),
                                        ),
                                      ),
                                    ),

                                  // Para itens com estoque dividido por categoria: permite escolher cada categoria separadamente!
                                  if (p.hasCategorySplit) ...[
                                    const SizedBox(height: 6),
                                    Container(
                                      margin: const EdgeInsets.only(left: 34, right: 4),
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 8, vertical: 6),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFFAF5FF),
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(color: const Color(0xFFE9D5FF)),
                                      ),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            'Ou vincule apenas categoria(s) específica(s) deste item (conta só o saldo da categoria marcada):',
                                            style: GoogleFonts.inter(
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.w700,
                                              color: const Color(0xFF6D28D9),
                                            ),
                                          ),
                                          const SizedBox(height: 4),
                                          ...p.splitCategoryKeys.map((catKey) {
                                            final catLinkKey =
                                                ProductGroupItemModel.buildUniqueLinkKey(
                                                    p.id, catKey);
                                            final isCatSel =
                                                _selectedMeta.containsKey(catLinkKey);
                                            final catLabel = _resolveCatName(catKey, catMap);
                                            final catQty = p.quantityForCategory(catKey);
                                            final otherGroupsForCat = InventoryService.instance
                                                .getSharedGroupsForProduct(
                                              p.id,
                                              excludeGroupId: widget.group.id,
                                              categoryKey: catKey,
                                            );

                                            return Padding(
                                              padding: const EdgeInsets.only(top: 2),
                                              child: Column(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  Row(
                                                    children: [
                                                      SizedBox(
                                                        width: 30,
                                                        height: 28,
                                                        child: Checkbox(
                                                          visualDensity: VisualDensity.compact,
                                                          activeColor: const Color(0xFF7C3AED),
                                                          value: isCatSel,
                                                          onChanged: (_) => _toggleEntry(
                                                            p.id,
                                                            categoryKey: catKey,
                                                          ),
                                                        ),
                                                      ),
                                                      Expanded(
                                                        child: InkWell(
                                                          onTap: () => _toggleEntry(
                                                            p.id,
                                                            categoryKey: catKey,
                                                          ),
                                                          child: Wrap(
                                                            spacing: 6,
                                                            runSpacing: 2,
                                                            crossAxisAlignment:
                                                                WrapCrossAlignment.center,
                                                            children: [
                                                              Text(
                                                                catLabel,
                                                                style: GoogleFonts.inter(
                                                                  fontSize: 12,
                                                                  fontWeight: FontWeight.w700,
                                                                  color: const Color(0xFF5B21B6),
                                                                ),
                                                              ),
                                                              Container(
                                                                padding:
                                                                    const EdgeInsets.symmetric(
                                                                        horizontal: 6,
                                                                        vertical: 1),
                                                                decoration: BoxDecoration(
                                                                  color: Colors.white,
                                                                  borderRadius:
                                                                      BorderRadius.circular(5),
                                                                  border: Border.all(
                                                                    color:
                                                                        const Color(0xFFDDD6FE),
                                                                  ),
                                                                ),
                                                                child: Text(
                                                                  '${ProductModel.formatQuantity(catQty, useThousandSeparator: true)} ${p.unitSymbol}',
                                                                  style: GoogleFonts.inter(
                                                                    fontSize: 11,
                                                                    fontWeight: FontWeight.w700,
                                                                    color: catQty > 0
                                                                        ? AppColors.stockNormal
                                                                        : AppColors.stockZero,
                                                                  ),
                                                                ),
                                                              ),
                                                              if (otherGroupsForCat.isNotEmpty)
                                                                Text(
                                                                  '• Também em: ${otherGroupsForCat.map((g) => g.name).join(", ")}',
                                                                  style: GoogleFonts.inter(
                                                                    fontSize: 10.5,
                                                                    fontWeight: FontWeight.w600,
                                                                    color:
                                                                        const Color(0xFFB45309),
                                                                  ),
                                                                ),
                                                            ],
                                                          ),
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                  if (isCatSel)
                                                    Padding(
                                                      padding: const EdgeInsets.only(
                                                          left: 30, top: 4, bottom: 4),
                                                      child: TextField(
                                                        controller:
                                                            _selectedStageControllers[catLinkKey],
                                                        decoration: const InputDecoration(
                                                          isDense: true,
                                                          labelText:
                                                              'Rótulo do estado para esta categoria (opcional)',
                                                          hintText:
                                                              'Ex: Revisar, Só SMD, Pronta...',
                                                          contentPadding: EdgeInsets.symmetric(
                                                              horizontal: 10, vertical: 7),
                                                        ),
                                                      ),
                                                    ),
                                                ],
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
              if (_searchQuery.trim().isEmpty && filtered.length > 150)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    'Exibindo 150 de ${filtered.length} itens — use a busca acima para localizar qualquer placa pelo nome ou código.',
                    style: GoogleFonts.inter(fontSize: 11, color: AppColors.textMuted),
                  ),
                ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: _isSaving ? null : () => Navigator.of(context).pop(),
                    child: const Text('Cancelar'),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton.icon(
                    onPressed: _isSaving ? null : _save,
                    icon: const Icon(Icons.check, size: 18),
                    label: Text('Salvar (${_selectedOrder.length} vínculo(s))'),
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
