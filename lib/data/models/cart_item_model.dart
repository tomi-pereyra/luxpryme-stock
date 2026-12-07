import 'product_model.dart';

class CartItemModel {
  final ProductModel product;
  double quantity;
  final bool isWithdrawal; // true = Retirada (pegar), false = Entrada (repor)
  final String? categoryId; // Preenchido quando o produto tem estoque dividido por categoria
  final String? categoryName;

  CartItemModel({
    required this.product,
    required num quantity,
    this.isWithdrawal = true,
    this.categoryId,
    this.categoryName,
  }) : quantity = quantity.toDouble();

  double get delta => isWithdrawal ? -quantity : quantity;

  /// Saldo disponível para este item (da categoria específica quando dividido, ou saldo total).
  double get availableStock {
    if (categoryId != null && categoryId!.isNotEmpty && product.hasCategorySplit) {
      return product.quantityForCategory(categoryId!);
    }
    return product.quantity;
  }
}
