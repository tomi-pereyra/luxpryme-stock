import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../core/constants/app_colors.dart';
import '../../../core/widgets/horizontal_wheel_scroll.dart';
import '../../../data/models/category_model.dart';

class CategoryFilterBar extends StatelessWidget {
  final List<CategoryModel> categories;
  final List<String> selectedCategoryIds;
  final List<CategoryModel> coOccurringCategories;
  final String? selectedSubcategory;
  final List<String> availableSubcategories;
  final ValueChanged<String> onToggleCategory;
  final VoidCallback onClearCategories;
  final ValueChanged<String?> onSelectSubcategory;
  final VoidCallback onManageCategories;
  final ValueChanged<String>? onAddSubcategory;
  final VoidCallback? onBatchChangeCategory;

  const CategoryFilterBar({
    super.key,
    required this.categories,
    required this.selectedCategoryIds,
    this.coOccurringCategories = const [],
    required this.selectedSubcategory,
    required this.availableSubcategories,
    required this.onToggleCategory,
    required this.onClearCategories,
    required this.onSelectSubcategory,
    required this.onManageCategories,
    this.onAddSubcategory,
    this.onBatchChangeCategory,
  });

  void _showAddSubcategoryDialog(BuildContext context) {
    final controller = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text(
            'Nova Sub-categoria',
            style: GoogleFonts.inter(fontWeight: FontWeight.w700, fontSize: 18),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Digite o nome da sub-categoria para filtrar e categorizar produtos:',
                style: GoogleFonts.inter(fontSize: 13, color: AppColors.textSecondary),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: 'Ex: Resistores, Bornes, Módulos...',
                ),
                onSubmitted: (val) {
                  final text = val.trim();
                  if (text.isNotEmpty) {
                    Navigator.of(ctx).pop();
                    onAddSubcategory?.call(text);
                  }
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancelar'),
            ),
            ElevatedButton(
              onPressed: () {
                final text = controller.text.trim();
                if (text.isNotEmpty) {
                  Navigator.of(ctx).pop();
                  onAddSubcategory?.call(text);
                }
              },
              child: const Text('Adicionar'),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    // -------------------------------------------------------------------------
    // CASO 1: UMA OU MAIS CATEGORIAS SELECIONADAS
    // Exibe as categorias selecionadas (com 'X' para remover individualmente),
    // ao lado as outras categorias que aparecem JUNTAS nos mesmos produtos
    // (permitindo refinar o filtro combinando categorias), e as sub-categorias.
    // -------------------------------------------------------------------------
    if (selectedCategoryIds.isNotEmpty) {
      final catById = {for (final c in categories) c.id: c};

      return SizedBox(
        height: 44,
        child: HorizontalWheelScroll(
          builder: (context, scrollController) => ListView(
            controller: scrollController,
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            children: [
              // Chips das categorias já selecionadas (cada um com 'X' para desmarcar individualmente)
              for (int i = 0; i < selectedCategoryIds.length; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                Builder(
                  builder: (_) {
                    final cid = selectedCategoryIds[i];
                    final cat = catById[cid] ?? CategoryModel(id: cid, name: 'Categoria');
                    return ActionChip(
                      avatar: const Icon(Icons.close, size: 15, color: Colors.white),
                      label: Text(
                        cat.name,
                        style: GoogleFonts.inter(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                      backgroundColor: AppColors.primary,
                      side: const BorderSide(color: AppColors.primary),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                      ),
                      tooltip: 'Clique para remover "${cat.name}" do filtro',
                      onPressed: () => onToggleCategory(cid),
                    );
                  },
                ),
              ],

              // Botão rápido "Limpar" quando há 2 ou mais categorias combinadas
              if (selectedCategoryIds.length >= 2) ...[
                const SizedBox(width: 6),
                ActionChip(
                  avatar: const Icon(Icons.clear_all, size: 15, color: AppColors.textSecondary),
                  label: Text(
                    'Limpar',
                    style: GoogleFonts.inter(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  backgroundColor: AppColors.background,
                  side: const BorderSide(color: AppColors.border),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18),
                  ),
                  onPressed: onClearCategories,
                ),
              ],

              // Outras categorias que aparecem junto com a(s) selecionada(s) nos mesmos produtos
              if (coOccurringCategories.isNotEmpty) ...[
                const SizedBox(width: 10),
                const VerticalDivider(width: 1, indent: 8, endIndent: 8, color: AppColors.border),
                const SizedBox(width: 10),
                for (int i = 0; i < coOccurringCategories.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  ActionChip(
                    avatar: const Icon(Icons.add, size: 14, color: AppColors.primary),
                    label: Text(
                      coOccurringCategories[i].name,
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppColors.primaryDark,
                      ),
                    ),
                    backgroundColor: Colors.white,
                    side: const BorderSide(color: AppColors.primaryLight),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(18),
                    ),
                    tooltip: 'Combinar filtro com "${coOccurringCategories[i].name}"',
                    onPressed: () => onToggleCategory(coOccurringCategories[i].id),
                  ),
                ],
              ],

              // Sub-categorias disponíveis (quando houver)
              if (availableSubcategories.isNotEmpty) ...[
                const SizedBox(width: 10),
                const VerticalDivider(width: 1, indent: 8, endIndent: 8, color: AppColors.border),
                const SizedBox(width: 10),
                ChoiceChip(
                  label: Text(
                    'Todas sub-cats',
                    style: GoogleFonts.inter(
                      fontSize: 11.5,
                      fontWeight: selectedSubcategory == null ? FontWeight.w700 : FontWeight.w500,
                      color: selectedSubcategory == null ? AppColors.primary : AppColors.textSecondary,
                    ),
                  ),
                  selected: selectedSubcategory == null,
                  onSelected: (_) => onSelectSubcategory(null),
                  backgroundColor: Colors.white,
                  selectedColor: AppColors.primaryContainer,
                  side: BorderSide(
                    color: selectedSubcategory == null ? AppColors.primary : AppColors.border,
                    width: selectedSubcategory == null ? 1.5 : 1,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18),
                  ),
                ),
                for (final sub in availableSubcategories) ...[
                  const SizedBox(width: 8),
                  ChoiceChip(
                    label: Text(
                      sub,
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: selectedSubcategory == sub ? FontWeight.w700 : FontWeight.w500,
                        color: selectedSubcategory == sub ? AppColors.primary : AppColors.textSecondary,
                      ),
                    ),
                    selected: selectedSubcategory == sub,
                    onSelected: (selected) {
                      onSelectSubcategory(selected ? sub : null);
                    },
                    backgroundColor: Colors.white,
                    selectedColor: AppColors.primaryContainer,
                    side: BorderSide(
                      color: selectedSubcategory == sub ? AppColors.primary : AppColors.border,
                      width: selectedSubcategory == sub ? 1.5 : 1,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(18),
                    ),
                  ),
                ],
              ],

              const SizedBox(width: 10),
              // Botão para Selecionar Produtos desta Categoria e Trocar de Categoria
              if (onBatchChangeCategory != null) ...[
                ActionChip(
                  avatar: const Icon(Icons.swap_horiz_rounded, size: 15, color: AppColors.primary),
                  label: Text(
                    'Trocar Produtos de Categoria',
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: AppColors.primaryDark,
                    ),
                  ),
                  backgroundColor: AppColors.primaryContainer,
                  side: const BorderSide(color: AppColors.primaryLight),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18),
                  ),
                  onPressed: onBatchChangeCategory,
                ),
                const SizedBox(width: 8),
              ],
              // Botão para Adicionar Nova Sub-categoria
              ActionChip(
                avatar: const Icon(Icons.add, size: 14, color: AppColors.textSecondary),
                label: Text(
                  'Nova Sub-cat',
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textSecondary,
                  ),
                ),
                backgroundColor: AppColors.background,
                side: const BorderSide(color: AppColors.border),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                ),
                onPressed: () => _showAddSubcategoryDialog(context),
              ),
            ],
          ),
        ),
      );
    }

    // -------------------------------------------------------------------------
    // CASO 2: NENHUMA CATEGORIA SELECIONADA
    // Exibe "Todos" e todas as categorias principais lado a lado.
    // -------------------------------------------------------------------------
    return SizedBox(
      height: 44,
      child: HorizontalWheelScroll(
        builder: (context, scrollController) => ListView.separated(
          controller: scrollController,
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          itemCount: categories.length + 2, // 'Todos' + Categorias + Botão Gerenciar (+)
          separatorBuilder: (_, _) => const SizedBox(width: 8),
          itemBuilder: (context, index) {
            // Opção "Todos"
            if (index == 0) {
              return ChoiceChip(
                label: Text(
                  'Todos',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppColors.primary,
                  ),
                ),
                selected: true,
                onSelected: (_) => onClearCategories(),
                backgroundColor: Colors.white,
                selectedColor: AppColors.primaryContainer,
                side: const BorderSide(
                  color: AppColors.primary,
                  width: 1.5,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                ),
              );
            }

            // Botão final para Adicionar/Gerenciar Categorias
            if (index == categories.length + 1) {
              return ActionChip(
                avatar: const Icon(Icons.add, size: 16, color: AppColors.primary),
                label: Text(
                  'Nova Categoria',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppColors.primary,
                  ),
                ),
                backgroundColor: Colors.white,
                side: const BorderSide(color: AppColors.primaryLight, style: BorderStyle.solid),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                ),
                onPressed: onManageCategories,
              );
            }

            // Chips das categorias normais
            final category = categories[index - 1];

            return ChoiceChip(
              label: Text(
                category.name,
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: AppColors.textSecondary,
                ),
              ),
              selected: false,
              onSelected: (_) => onToggleCategory(category.id),
              backgroundColor: Colors.white,
              selectedColor: AppColors.primaryContainer,
              side: const BorderSide(
                color: AppColors.border,
                width: 1,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
              ),
            );
          },
        ),
      ),
    );
  }
}
