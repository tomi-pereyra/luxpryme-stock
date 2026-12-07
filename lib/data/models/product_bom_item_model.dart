import 'product_model.dart';

/// Vínculo informativo de Insumo / Lista de Materiais (BOM):
/// indica que para fabricar 1 unidade de [parentProductId] são necessárias
/// [quantityPerUnit] unidades/medidas de [componentProductId].
class ProductBomItemModel {
  final String id;
  final String parentProductId;
  final String componentProductId;
  final double quantityPerUnit;
  final String? notes;
  final int sortOrder;
  final DateTime? createdAt;

  const ProductBomItemModel({
    required this.id,
    required this.parentProductId,
    required this.componentProductId,
    required num quantityPerUnit,
    this.notes,
    this.sortOrder = 0,
    this.createdAt,
  }) : quantityPerUnit =
            quantityPerUnit is double ? quantityPerUnit : quantityPerUnit * 1.0;

  factory ProductBomItemModel.fromMap(Map<String, dynamic> map) {
    final rawQty = (map['quantity_per_unit'] as num?)?.toDouble() ??
        ProductModel.parseQuantity(map['quantity_per_unit']?.toString()) ??
        1.0;
    final cleanQty = rawQty > 0 ? (rawQty * 1000).roundToDouble() / 1000 : 1.0;

    return ProductBomItemModel(
      id: map['id']?.toString() ?? '',
      parentProductId: map['parent_product_id']?.toString() ?? '',
      componentProductId: map['component_product_id']?.toString() ?? '',
      quantityPerUnit: cleanQty,
      notes: map['notes']?.toString(),
      sortOrder: (map['sort_order'] as num?)?.toInt() ?? 0,
      createdAt: map['created_at'] != null
          ? DateTime.tryParse(map['created_at'].toString())
          : null,
    );
  }

  Map<String, dynamic> toMap({bool forDatabaseInsert = false}) {
    final isValidId = ProductModel.uuidRegex.hasMatch(id);
    return {
      if (!forDatabaseInsert || isValidId) 'id': id,
      'parent_product_id': parentProductId,
      'component_product_id': componentProductId,
      'quantity_per_unit': quantityPerUnit,
      if (notes != null && notes!.trim().isNotEmpty) 'notes': notes!.trim(),
      'sort_order': sortOrder,
      if (!forDatabaseInsert && createdAt != null)
        'created_at': createdAt!.toIso8601String(),
    };
  }

  ProductBomItemModel copyWith({
    String? id,
    String? parentProductId,
    String? componentProductId,
    num? quantityPerUnit,
    String? notes,
    bool clearNotes = false,
    int? sortOrder,
    DateTime? createdAt,
  }) {
    return ProductBomItemModel(
      id: id ?? this.id,
      parentProductId: parentProductId ?? this.parentProductId,
      componentProductId: componentProductId ?? this.componentProductId,
      quantityPerUnit: quantityPerUnit ?? this.quantityPerUnit,
      notes: clearNotes ? null : (notes ?? this.notes),
      sortOrder: sortOrder ?? this.sortOrder,
      createdAt: createdAt ?? this.createdAt,
    );
  }
}
