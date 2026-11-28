import 'product_model.dart';

class CartItemModel {
  final ProductModel product;
  double quantity;
  final bool isWithdrawal; // true = Retirada (pegar), false = Entrada (repor)

  CartItemModel({
    required this.product,
    required num quantity,
    this.isWithdrawal = true,
  }) : quantity = quantity.toDouble();

  double get delta => isWithdrawal ? -quantity : quantity;
}
