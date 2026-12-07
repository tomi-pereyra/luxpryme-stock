import 'package:flutter/foundation.dart';
import '../models/cart_item_model.dart';
import '../models/product_model.dart';

class CartService extends ChangeNotifier {
  CartService._();
  static final CartService instance = CartService._();

  final List<CartItemModel> _items = [];

  List<CartItemModel> get items => List.unmodifiable(_items);
  int get itemCount => _items.length;
  double get totalPieces =>
      _items.fold(0.0, (sum, item) => sum + item.quantity);
  bool get isEmpty => _items.isEmpty;

  void addItem({
    required ProductModel product,
    required num quantity,
    required bool isWithdrawal,
    String? categoryId,
    String? categoryName,
  }) {
    final qty = quantity.toDouble();
    if (qty <= 0) return;

    final cleanCatId = (categoryId != null && categoryId.trim().isNotEmpty)
        ? categoryId.trim()
        : null;

    final index = _items.indexWhere((item) =>
        item.product.id == product.id &&
        item.isWithdrawal == isWithdrawal &&
        item.categoryId == cleanCatId);

    if (index != -1) {
      _items[index].quantity =
          ((_items[index].quantity + qty) * 1000).roundToDouble() / 1000;
    } else {
      _items.add(CartItemModel(
        product: product,
        quantity: qty,
        isWithdrawal: isWithdrawal,
        categoryId: cleanCatId,
        categoryName: categoryName,
      ));
    }
    notifyListeners();
  }

  void updateQuantity(int index, num newQuantity) {
    final qty = (newQuantity.toDouble() * 1000).roundToDouble() / 1000;
    if (index >= 0 && index < _items.length) {
      if (qty <= 0) {
        _items.removeAt(index);
      } else {
        _items[index].quantity = qty;
      }
      notifyListeners();
    }
  }

  void removeItem(int index) {
    if (index >= 0 && index < _items.length) {
      _items.removeAt(index);
      notifyListeners();
    }
  }

  void clear() {
    _items.clear();
    notifyListeners();
  }
}
