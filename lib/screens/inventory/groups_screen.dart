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
  String? _highlightedGroupId;

  Color _groupSectorColor(ProductGroupModel group) {
    if (group.masterCategory == 'todas') return AppColors.primary;
    return InventoryService.instance.getMasterCategoryById(group.masterCategory).color;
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
    Map<String, String> catMap,
  ) async {
    var target = InventoryService.instance.getProductById(product.id) ?? product;
    String? catId;
    String? catName;
    if (target.hasCategorySplit) {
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
    Map<String, String> catMap,
  ) async {
    final target = InventoryService.instance.getProductById(product.id) ?? product;
    String? catId;
    String? catName;
    if (target.hasCategorySplit) {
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

                      // Mapeia links por grupo e conta quantos grupos usam cada produto
                      final Map<String, List<ProductGroupItemModel>> linksByGroup = {};
                      final Map<String, List<ProductGroupModel>> groupsByProduct = {};
                      final groupById = {for (final g in allGroups) g.id: g};

                      for (final link in allLinks) {
                        final grp = groupById[link.groupId];
                        if (grp == null) continue;
                        (linksByGroup[link.groupId] ??= []).add(link);
                        final list = groupsByProduct[link.productId] ??= [];
                        if (!list.any((g) => g.id == grp.id)) list.add(grp);
                      }
                      for (final list in linksByGroup.values) {
                        list.sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
                      }

                      // Calcula total por grupo para suportar filtro "Abaixo do Mínimo"
                      final Map<String, double> groupTotals = {};
                      int belowMinCount = 0;
                      for (final g in allGroups) {
                        double sum = 0;
                        final seen = <String>{};
                        for (final l in (linksByGroup[g.id] ?? const <ProductGroupItemModel>[])) {
                          if (!seen.add(l.productId)) continue;
                          final p = productById[l.productId];
                          if (p != null && !p.isArchived) sum += p.quantity;
                        }
                        sum = (sum * 1000).roundToDouble() / 1000;
                        groupTotals[g.id] = sum;
                        if (g.isBelowMinStock(sum)) belowMinCount++;
                      }

                      // Filtra grupos por setor, estoque mínimo e busca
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
                          final p = productById[l.productId];
                          if (p != null && p.matchesSearch(_searchQuery)) return true;
                        }
                        return false;
                      }).toList();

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
                                            selected: _selectedSectorId == 'todas' && !_onlyBelowMin,
                                            selectedColor: AppColors.primaryContainer,
                                            onSelected: (_) => setState(() {
                                              _selectedSectorId = 'todas';
                                              _onlyBelowMin = false;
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
                                            label: Text('Abaixo do Mínimo ($belowMinCount)'),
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
                                : ListView.separated(
                                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 40),
                                    itemCount: filteredGroups.length,
                                    separatorBuilder: (_, _) => const SizedBox(height: 14),
                                    itemBuilder: (context, index) {
                                      final group = filteredGroups[index];
                                      final links = linksByGroup[group.id] ?? const [];
                                      final isHighlighted = group.id == _highlightedGroupId;
                                      return _buildGroupCard(
                                        group: group,
                                        links: links,
                                        productById: productById,
                                        groupsByProduct: groupsByProduct,
                                        catMap: catMap,
                                        isHighlighted: isHighlighted,
                                        isMobile: isMobile,
                                      );
                                    },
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
    required Map<String, List<ProductGroupModel>> groupsByProduct,
    required Map<String, String> catMap,
    required bool isHighlighted,
    required bool isMobile,
  }) {
    double totalPotential = 0;
    int sharedItemsCount = 0;
    final resolvedRows = <({ProductGroupItemModel link, ProductModel product, List<ProductGroupModel> sharedWith})>[];

    for (final link in links) {
      final prod = productById[link.productId];
      if (prod == null || prod.isArchived) continue;
      totalPotential += prod.quantity;
      final sharedWith = (groupsByProduct[prod.id] ?? const [])
          .where((g) => g.id != group.id)
          .toList();
      if (sharedWith.isNotEmpty) sharedItemsCount++;
      resolvedRows.add((link: link, product: prod, sharedWith: sharedWith));
    }
    totalPotential = (totalPotential * 1000).roundToDouble() / 1000;

    final sectorName = group.masterCategory == 'todas'
        ? 'Todos os Setores'
        : InventoryService.instance.getMasterCategoryName(group.masterCategory);
    final sectorColor = _groupSectorColor(group);
    final isBelowMin = group.isBelowMinStock(totalPotential);

    return Card(
      elevation: isHighlighted ? 2 : 0,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: isBelowMin
              ? AppColors.stockZero.withValues(alpha: 0.65)
              : (isHighlighted ? sectorColor : AppColors.border),
          width: (isHighlighted || isBelowMin) ? 1.8 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Cabeçalho do Grupo com Total Consolidado
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: isBelowMin
                  ? const Color(0xFFFEF2F2)
                  : sectorColor.withValues(alpha: 0.06),
              border: Border(bottom: BorderSide(color: AppColors.border)),
            ),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 10,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(9),
                      decoration: BoxDecoration(
                        color: sectorColor.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(Icons.workspaces_outlined, color: sectorColor, size: 22),
                    ),
                    const SizedBox(width: 12),
                    ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: isMobile ? 220 : 460),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                group.name,
                                style: GoogleFonts.inter(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                decoration: BoxDecoration(
                                  color: sectorColor.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  sectorName,
                                  style: GoogleFonts.inter(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: sectorColor,
                                  ),
                                ),
                              ),
                              if (isBelowMin)
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: AppColors.stockZero,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    'ABAIXO DO MÍNIMO',
                                    style: GoogleFonts.inter(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          if (group.description != null && group.description!.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Text(
                                group.description!,
                                style: GoogleFonts.inter(
                                  fontSize: 12,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            ),
                          if (group.minQuantity > 0 || group.suggestedPurchaseQuantity > 0)
                            Padding(
                              padding: const EdgeInsets.only(top: 5),
                              child: Wrap(
                                spacing: 8,
                                runSpacing: 4,
                                children: [
                                  if (group.minQuantity > 0)
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: Colors.white,
                                        borderRadius: BorderRadius.circular(5),
                                        border: Border.all(color: AppColors.border),
                                      ),
                                      child: Text(
                                        'Mínimo: ${ProductModel.formatQuantity(group.minQuantity, useThousandSeparator: true)} un',
                                        style: GoogleFonts.inter(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: isBelowMin
                                              ? AppColors.stockZero
                                              : AppColors.textSecondary,
                                        ),
                                      ),
                                    ),
                                  if (group.suggestedPurchaseQuantity > 0)
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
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
                                          fontSize: 11,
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

                // Box Total do Grupo + Ações
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: isBelowMin
                              ? AppColors.stockZero.withValues(alpha: 0.5)
                              : sectorColor.withValues(alpha: 0.4),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            'TOTAL DO GRUPO',
                            style: GoogleFonts.inter(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.6,
                              color: isBelowMin ? AppColors.stockZero : sectorColor,
                            ),
                          ),
                          Text(
                            '${ProductModel.formatQuantity(totalPotential, useThousandSeparator: true)} un',
                            style: GoogleFonts.inter(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              color: (isBelowMin || totalPotential <= 0)
                                  ? AppColors.stockZero
                                  : AppColors.stockNormal,
                            ),
                          ),
                          Text(
                            '${resolvedRows.length} estado(s)/itens',
                            style: GoogleFonts.inter(
                              fontSize: 10.5,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _openManageGroupItemsDialog(group),
                      icon: const Icon(Icons.playlist_add, size: 17),
                      label: Text(isMobile ? 'Itens' : 'Gerenciar Itens'),
                    ),
                    IconButton(
                      tooltip: 'Editar Grupo',
                      icon: const Icon(Icons.edit_outlined, size: 20),
                      onPressed: () => _openCreateOrEditGroupDialog(groupToEdit: group),
                    ),
                    IconButton(
                      tooltip: 'Excluir Grupo',
                      icon: const Icon(Icons.delete_outline, size: 20, color: AppColors.stockZero),
                      onPressed: () => _confirmDeleteGroup(group),
                    ),
                  ],
                ),
              ],
            ),
          ),

          if (sharedItemsCount > 0)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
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

          // Lista de Itens / Estados do Grupo
          if (resolvedRows.isEmpty)
            Padding(
              padding: const EdgeInsets.all(18),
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
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: resolvedRows.length,
              separatorBuilder: (_, _) => const Divider(height: 1, color: AppColors.border),
              itemBuilder: (context, idx) {
                final row = resolvedRows[idx];
                final prod = row.product;
                final link = row.link;
                final code = (prod.internalCode ?? prod.code ?? '').trim();

                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      // Info do estado/produto
                      ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: isMobile ? 320 : 580),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                if (link.stageLabel != null && link.stageLabel!.isNotEmpty)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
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
                                Text(
                                  prod.name,
                                  style: GoogleFonts.inter(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.textPrimary,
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
                                if (row.sharedWith.isNotEmpty)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFFEF3C7),
                                      borderRadius: BorderRadius.circular(5),
                                      border: Border.all(color: const Color(0xFFF59E0B).withValues(alpha: 0.5)),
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
                            if (prod.hasCategorySplit)
                              Padding(
                                padding: const EdgeInsets.only(top: 5),
                                child: Wrap(
                                  spacing: 5,
                                  runSpacing: 4,
                                  children: prod.splitCategoryKeys.map((cid) {
                                    final cName = ProductModel.isLocalSplitKey(cid)
                                        ? ProductModel.localSplitName(cid)
                                        : (catMap[cid] ??
                                            InventoryService.instance.getCategoryNameById(cid));
                                    final cQty = prod.quantityForCategory(cid);
                                    return Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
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
                        ),
                      ),

                      // Saldo individual + controles rápidos
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '${ProductModel.formatQuantity(prod.quantity, useThousandSeparator: true)} ${prod.unitSymbol}',
                            style: GoogleFonts.inter(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: prod.quantity > 0
                                  ? AppColors.stockNormal
                                  : AppColors.stockZero,
                            ),
                          ),
                          const SizedBox(width: 10),
                          IconButton(
                            tooltip: '-1 ${prod.unitSymbol}',
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.remove_circle_outline, size: 20),
                            onPressed: prod.quantity > 0
                                ? () => _quickAdjustFromGroup(prod, -1, catMap)
                                : null,
                          ),
                          OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              minimumSize: const Size(0, 32),
                              visualDensity: VisualDensity.compact,
                            ),
                            onPressed: () => _openAddToCartFromGroup(prod, catMap),
                            child: Text(
                              'Pegar...',
                              style: GoogleFonts.inter(fontSize: 11.5, fontWeight: FontWeight.w700),
                            ),
                          ),
                          IconButton(
                            tooltip: '+1 ${prod.unitSymbol}',
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.add_circle_outline,
                                size: 20, color: AppColors.primary),
                            onPressed: () => _quickAdjustFromGroup(prod, 1, catMap),
                          ),
                          IconButton(
                            tooltip: 'Remover do grupo (mantém no estoque)',
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.link_off, size: 18, color: AppColors.textMuted),
                            onPressed: () async {
                              await InventoryService.instance
                                  .removeProductFromGroup(group.id, prod.id);
                            },
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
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

  // productId -> stageLabel opcional
  final Map<String, TextEditingController> _selectedStageControllers = {};
  final List<String> _selectedOrder = [];

  @override
  void initState() {
    super.initState();
    _onlyGroupSector = widget.group.masterCategory != 'todas';
    final existingLinks = InventoryService.instance.getItemsForGroup(widget.group.id);
    for (final link in existingLinks) {
      _selectedOrder.add(link.productId);
      _selectedStageControllers[link.productId] =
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

  void _toggleProduct(String productId) {
    setState(() {
      if (_selectedStageControllers.containsKey(productId)) {
        _selectedStageControllers.remove(productId)?.dispose();
        _selectedOrder.remove(productId);
      } else {
        _selectedOrder.add(productId);
        _selectedStageControllers[productId] = TextEditingController();
      }
    });
  }

  Future<void> _save() async {
    setState(() => _isSaving = true);
    try {
      final entries = _selectedOrder
          .map((pid) => (
                productId: pid,
                stageLabel: _selectedStageControllers[pid]?.text.trim(),
              ))
          .toList();
      await InventoryService.instance.setGroupItems(widget.group.id, entries);
      if (mounted) {
        Navigator.of(context).pop();
        AppSnackBar.show(
          context,
          backgroundColor: AppColors.stockNormal,
          message:
              'Grupo "${widget.group.name}" atualizado com ${entries.length} item(ns)!',
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final allActive = InventoryService.instance.activeProducts;
    final filtered = allActive.where((p) {
      if (_selectedStageControllers.containsKey(p.id)) {
        if (_searchQuery.trim().isEmpty) return true;
        return p.matchesSearch(_searchQuery);
      }
      if (_onlyGroupSector &&
          widget.group.masterCategory != 'todas' &&
          !p.masterCategories.any(
              (m) => m.toLowerCase() == widget.group.masterCategory.toLowerCase())) {
        return false;
      }
      if (_searchQuery.trim().isEmpty) return true;
      return p.matchesSearch(_searchQuery);
    }).toList();

    // Selecionados primeiro para facilitar revisão e rótulo do estado
    filtered.sort((a, b) {
      final aSel = _selectedStageControllers.containsKey(a.id);
      final bSel = _selectedStageControllers.containsKey(b.id);
      if (aSel != bSel) return aSel ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });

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
        constraints: const BoxConstraints(maxWidth: 680, maxHeight: 720),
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
                          'Marque os estados da placa ou PCIs compartilhadas (${_selectedOrder.length} selecionado(s))',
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
                        hintText: 'Pesquisar placa, PCI, código interno...',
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
                            final isSelected = _selectedStageControllers.containsKey(p.id);
                            final otherGroups = InventoryService.instance
                                .getSharedGroupsForProduct(p.id, excludeGroupId: widget.group.id);
                            final code = (p.internalCode ?? p.code ?? '').trim();

                            return Container(
                              color: isSelected
                                  ? groupSectorColor.withValues(alpha: 0.06)
                                  : Colors.white,
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Checkbox(
                                        value: isSelected,
                                        onChanged: (_) => _toggleProduct(p.id),
                                      ),
                                      Expanded(
                                        child: InkWell(
                                          onTap: () => _toggleProduct(p.id),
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
                                                      fontWeight: FontWeight.w600,
                                                      color: AppColors.textSecondary,
                                                    ),
                                                  ),
                                                  if (otherGroups.isNotEmpty)
                                                    Text(
                                                      '• Também em: ${otherGroups.map((g) => g.name).join(", ")}',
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
                                  if (isSelected)
                                    Padding(
                                      padding: const EdgeInsets.only(left: 44, top: 6, right: 8),
                                      child: TextField(
                                        controller: _selectedStageControllers[p.id],
                                        decoration: const InputDecoration(
                                          isDense: true,
                                          labelText: 'Rótulo do estado neste grupo (opcional)',
                                          hintText: 'Ex: PCI Virgem, Só SMD, Revisão, Pronta...',
                                          contentPadding: EdgeInsets.symmetric(
                                              horizontal: 10, vertical: 8),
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
                    label: Text('Salvar (${_selectedOrder.length} itens)'),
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
