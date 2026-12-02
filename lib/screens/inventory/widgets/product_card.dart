import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../core/constants/app_colors.dart';
import '../../../core/widgets/app_snackbar.dart';
import '../../../data/models/product_model.dart';
import '../../../data/services/inventory_service.dart';
import 'add_to_cart_dialog.dart';
import 'duplicate_stock_dialog.dart';

class ProductCard extends StatelessWidget {
  final ProductModel product;
  final Map<String, String>? categoryNameMap;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback onOpenCart;
  final VoidCallback? onMoveMasterCategory;
  final VoidCallback? onArchiveToggle;
  final VoidCallback? onDuplicateStock;

  const ProductCard({
    super.key,
    required this.product,
    this.categoryNameMap,
    required this.onEdit,
    required this.onDelete,
    required this.onOpenCart,
    this.onMoveMasterCategory,
    this.onArchiveToggle,
    this.onDuplicateStock,
  });

  Color _getStatusColor() {
    if (product.isOutOfStock) return AppColors.stockZero;
    if (product.isLowStock) return AppColors.stockLow;
    return AppColors.stockNormal;
  }

  String _getStatusText() {
    if (product.isOutOfStock) return 'ESGOTADO';
    if (product.isLowStock) return 'ESTOQUE BAIXO';
    return 'NORMAL';
  }

  /// Ajuste rápido unitário instantâneo (+1 e -1 direto, sem pedir PIN)
  Future<void> _quickChangeStock(BuildContext context, num delta) async {
    ProductModel targetProduct = product;
    if (product.hasSeparateSectorStocks) {
      final picked = await DuplicateStockDialog.pickSectorStock(
        context,
        consolidatedProduct: product,
        actionTitle: delta > 0
            ? 'Adicionar +1 ${product.unitSymbol} em qual setor?'
            : 'Retirar -1 ${product.unitSymbol} de qual setor?',
      );
      if (picked == null || !context.mounted) return;
      targetProduct = picked;
    }

    // Sempre consulta o saldo mais recente em memória para suportar cliques muito rápidos sem perder unidades
    targetProduct = InventoryService.instance.getProductById(targetProduct.id) ?? targetProduct;

    if (delta < 0 && targetProduct.quantity <= 0) {
      AppSnackBar.show(
        context,
        backgroundColor: AppColors.stockZero,
        message: 'O estoque deste setor já está com 0 ${targetProduct.unitSymbol}.',
        duration: const Duration(milliseconds: 2000),
      );
      return;
    }

    final num effectiveDelta =
        (delta < 0 && targetProduct.quantity + delta < 0)
            ? -targetProduct.quantity
            : delta;

    try {
      final newQty = await InventoryService.instance.quickAdjustUnit(
        product: targetProduct,
        delta: effectiveDelta,
      );
      if (context.mounted) {
        final formattedDelta = ProductModel.formatQuantity(effectiveDelta.abs());
        final formattedNewQty = ProductModel.formatQuantity(newQty, useThousandSeparator: true);
        AppSnackBar.show(
          context,
          backgroundColor: effectiveDelta > 0 ? AppColors.stockNormal : AppColors.primary,
          icon: effectiveDelta > 0 ? Icons.add_circle_outline : Icons.remove_circle_outline,
          message: effectiveDelta > 0
              ? '+$formattedDelta ${targetProduct.unitSymbol} registrado! Estoque atual: $formattedNewQty ${targetProduct.unitSymbol}'
              : '-$formattedDelta ${targetProduct.unitSymbol} registrado! Estoque atual: $formattedNewQty ${targetProduct.unitSymbol}',
          duration: const Duration(milliseconds: 2200),
        );
      }
    } catch (e) {
      if (context.mounted) {
        AppSnackBar.show(
          context,
          backgroundColor: AppColors.stockZero,
          message: e.toString().replaceAll('Exception: ', ''),
          duration: const Duration(milliseconds: 3000),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final statusColor = _getStatusColor();
    final statusText = _getStatusText();
    final List<String> categoryNames = product.categoryNames ??
        (categoryNameMap != null
            ? product.categoryIds
                .map((cid) => categoryNameMap![cid] ?? 'Outros')
                .toList()
            : const []);

    return Card(
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: AppColors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // Linha Superior: Tags de Categorias Múltiplas, Sub-categoria e Status
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Categorias múltiplas em Wrap
                Expanded(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      if (product.isArchived)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFEF3C7),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: const Color(0xFFF59E0B).withValues(alpha: 0.4)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.archive_outlined, size: 11, color: Color(0xFFB45309)),
                              const SizedBox(width: 3),
                              Text(
                                'ARQUIVADO',
                                style: GoogleFonts.inter(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  color: const Color(0xFFB45309),
                                ),
                              ),
                            ],
                          ),
                        ),
                      // Badges de Categoria Mestre Dinâmicas (busca O(1) via cache)
                      ...product.masterCategories.map((mc) {
                        final found = InventoryService.instance.getMasterCategoryById(mc);
                        final c = found.color;
                        final bg = found.color.withValues(alpha: 0.12);
                        final lbl = found.name;

                        return Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                          decoration: BoxDecoration(
                            color: bg,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: c.withValues(alpha: 0.3)),
                          ),
                          child: Text(
                            lbl,
                            style: GoogleFonts.inter(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: c,
                            ),
                          ),
                        );
                      }),
                      if (categoryNames.isEmpty)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: AppColors.primaryContainer,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            'Sem Categoria',
                            style: GoogleFonts.inter(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: AppColors.primary,
                            ),
                          ),
                        )
                      else
                        ...categoryNames.map((cName) {
                          return Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: AppColors.primaryContainer,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              cName,
                              style: GoogleFonts.inter(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: AppColors.primary,
                              ),
                            ),
                          );
                        }),
                      if (product.subcategories.isNotEmpty)
                        ...product.subcategories.map((sub) {
                          return Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: const Color(0xFFEEF2FF),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: const Color(0xFFC7D2FE)),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.subdirectory_arrow_right, size: 10, color: Color(0xFF4F46E5)),
                                const SizedBox(width: 3),
                                Text(
                                  sub,
                                  style: GoogleFonts.inter(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: const Color(0xFF4338CA),
                                  ),
                                ),
                              ],
                            ),
                          );
                        })
                      else if (product.subcategory != null && product.subcategory!.isNotEmpty)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEEF2FF),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: const Color(0xFFC7D2FE)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.subdirectory_arrow_right, size: 10, color: Color(0xFF4F46E5)),
                              const SizedBox(width: 3),
                              Text(
                                product.subcategory!,
                                style: GoogleFonts.inter(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: const Color(0xFF4338CA),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),

                // Alerta de Estoque
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: statusColor.withValues(alpha: 0.3)),
                  ),
                  child: Text(
                    statusText,
                    style: GoogleFonts.inter(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: statusColor,
                      letterSpacing: 0.5,
                    ),
                  ),
                ),

                // Menu de Ações
                PopupMenuButton<String>(
                  icon: const Icon(Icons.more_vert, size: 20, color: AppColors.textSecondary),
                  padding: EdgeInsets.zero,
                  onSelected: (val) {
                    if (val == 'edit') onEdit();
                    if (val == 'delete') onDelete();
                    if (val == 'move_category') onMoveMasterCategory?.call();
                    if (val == 'archive_toggle') onArchiveToggle?.call();
                    if (val == 'duplicate_stock') {
                      if (onDuplicateStock != null) {
                        onDuplicateStock!();
                      } else {
                        DuplicateStockDialog.show(context, product);
                      }
                    }
                  },
                  itemBuilder: (context) => [
                    const PopupMenuItem(
                      value: 'duplicate_stock',
                      child: Row(
                        children: [
                          Icon(Icons.copy_all_outlined, size: 18, color: Color(0xFF0284C7)),
                          SizedBox(width: 8),
                          Text(
                            'Duplicar estoque',
                            style: TextStyle(fontWeight: FontWeight.w600, color: Color(0xFF0284C7)),
                          ),
                        ],
                      ),
                    ),
                    if (onMoveMasterCategory != null)
                      const PopupMenuItem(
                        value: 'move_category',
                        child: Row(
                          children: [
                            Icon(Icons.drive_file_move_outlined, size: 18, color: Color(0xFF2563EB)),
                            SizedBox(width: 8),
                            Text('Mover Setor'),
                          ],
                        ),
                      ),
                    const PopupMenuItem(
                      value: 'edit',
                      child: Row(
                        children: [
                          Icon(Icons.edit_outlined, size: 18, color: AppColors.primary),
                          SizedBox(width: 8),
                          Text('Editar item'),
                        ],
                      ),
                    ),
                    if (onArchiveToggle != null)
                      PopupMenuItem(
                        value: 'archive_toggle',
                        child: Row(
                          children: [
                            Icon(
                              product.isArchived ? Icons.unarchive_outlined : Icons.archive_outlined,
                              size: 18,
                              color: product.isArchived ? AppColors.stockNormal : const Color(0xFFD97706),
                            ),
                            const SizedBox(width: 8),
                            Text(product.isArchived ? 'Desarquivar item' : 'Arquivar item'),
                          ],
                        ),
                      ),
                    const PopupMenuItem(
                      value: 'delete',
                      child: Row(
                        children: [
                          Icon(Icons.delete_outline, size: 18, color: AppColors.stockZero),
                          SizedBox(width: 8),
                          Text('Excluir item', style: TextStyle(color: AppColors.stockZero)),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),

            const SizedBox(height: 10),

            // Nome do Produto
            Text(
              product.name,
              style: GoogleFonts.inter(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 4),

            // Códigos: Interno e Fabricante / P/N
            Wrap(
              spacing: 12,
              children: [
                if (product.internalCode != null && product.internalCode!.isNotEmpty)
                  Text(
                    'Cód. Int: ${product.internalCode}',
                    style: GoogleFonts.robotoMono(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppColors.primaryDark,
                    ),
                  )
                else if (product.code != null && product.code!.isNotEmpty)
                  Text(
                    'Cód: ${product.code}',
                    style: GoogleFonts.robotoMono(
                      fontSize: 12,
                      color: AppColors.textSecondary,
                    ),
                  ),
                if (product.manufacturerCode != null && product.manufacturerCode!.isNotEmpty)
                  Text(
                    'P/N: ${product.manufacturerCode}',
                    style: GoogleFonts.robotoMono(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textSecondary,
                    ),
                  ),
              ],
            ),

            // Localização
            if (product.location != null && product.location!.isNotEmpty) ...[
              const SizedBox(height: 6),
              Row(
                children: [
                  const Icon(Icons.location_on_outlined, size: 14, color: AppColors.textMuted),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      product.location!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            ],

            // Detalhe de Estoques Separados por Setor (exibido na aba "Todas" quando há mais de 1 estoque do mesmo produto)
            if (product.hasSeparateSectorStocks) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: product.splitStocks.map((stock) {
                  final firstSec = stock.masterCategories.isNotEmpty
                      ? stock.masterCategories.first
                      : 'eletronica';
                  final secModel = InventoryService.instance.getMasterCategoryById(firstSec);
                  final secLabel = stock.masterCategories
                      .map((id) => InventoryService.instance.getMasterCategoryName(id))
                      .join('/');
                  return Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                    decoration: BoxDecoration(
                      color: secModel.color.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: secModel.color.withValues(alpha: 0.35)),
                    ),
                    child: Text(
                      '$secLabel: ${ProductModel.formatQuantity(stock.quantity, useThousandSeparator: true)} ${stock.unitSymbol}',
                      style: GoogleFonts.inter(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: secModel.color,
                      ),
                    ),
                  );
                }).toList(),
              ),
            ],

            const Divider(height: 16, color: AppColors.border),

            // Controles de Estoque Responsivos (com Wrap para evitar overflow em larguras compactas)
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 10,
              runSpacing: 8,
              children: [
                // Saldo em Estoque
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      product.hasSeparateSectorStocks
                          ? 'SOMA TOTAL DOS ESTOQUES'
                          : 'ESTOQUE DISPONÍVEL',
                      style: GoogleFonts.inter(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.8,
                        color: AppColors.textMuted,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Text(
                          ProductModel.formatQuantity(product.quantity, useThousandSeparator: true),
                          style: GoogleFonts.inter(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            color: statusColor,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          product.unitSymbol,
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textSecondary,
                          ),
                        ),
                        if (product.minQuantity > 0) ...[
                          const SizedBox(width: 6),
                          Text(
                            '(Mín: ${ProductModel.formatQuantity(product.minQuantity)} ${product.unitSymbol})',
                            style: GoogleFonts.inter(
                              fontSize: 11,
                              color: AppColors.textMuted,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),

                // Controles Rápidos: [-1] | [Pegar no Carrinho] | [+1]
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Botão Instantâneo -1 (com PIN)
                    InkWell(
                      onTap: product.quantity > 0
                          ? () => _quickChangeStock(context, -1)
                          : null,
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: product.quantity > 0
                              ? Colors.grey.shade100
                              : Colors.grey.shade200,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: Icon(
                          Icons.remove,
                          size: 18,
                          color: product.quantity > 0
                              ? AppColors.textPrimary
                              : AppColors.textMuted,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),

                    // Botão "Pegar / Movimentar" -> Abre diálogo para colocar no Carrinho
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primaryContainer,
                        foregroundColor: AppColors.primaryDark,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        minimumSize: const Size(0, 36),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                          side: const BorderSide(color: AppColors.primaryLight),
                        ),
                      ),
                      onPressed: () async {
                        ProductModel targetProduct = product;
                        if (product.hasSeparateSectorStocks) {
                          final picked = await DuplicateStockDialog.pickSectorStock(
                            context,
                            consolidatedProduct: product,
                            actionTitle: 'Movimentar estoque de qual setor?',
                          );
                          if (picked == null || !context.mounted) return;
                          targetProduct = picked;
                        }
                        if (!context.mounted) return;
                        showDialog(
                          context: context,
                          builder: (_) => AddToCartDialog(
                            product: targetProduct,
                            onOpenCart: onOpenCart,
                          ),
                        );
                      },
                      icon: const Icon(Icons.add_shopping_cart, size: 15),
                      label: Text(
                        'Pegar...',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),

                    // Botão Instantâneo +1 (com PIN)
                    InkWell(
                      onTap: () => _quickChangeStock(context, 1),
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: AppColors.primaryContainer,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: AppColors.primaryLight),
                        ),
                        child: const Icon(
                          Icons.add,
                          size: 18,
                          color: AppColors.primary,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
