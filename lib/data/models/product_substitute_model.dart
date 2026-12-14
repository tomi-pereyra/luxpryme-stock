import 'product_model.dart';

/// Vínculo de insumo substituto para um insumo principal no Relatório de Necessidade.
/// Ex.: Principal "Resistor 1M 5%" pode utilizar "Resistor 1M 1%" como substituto.
class ProductSubstituteModel {
  final String id;
  final String primaryProductId;
  final String substituteProductId;
  final int priority;
  final String? notes;
  final DateTime? createdAt;

  const ProductSubstituteModel({
    required this.id,
    required this.primaryProductId,
    required this.substituteProductId,
    this.priority = 0,
    this.notes,
    this.createdAt,
  });

  factory ProductSubstituteModel.fromMap(Map<String, dynamic> map) {
    return ProductSubstituteModel(
      id: map['id']?.toString() ?? '',
      primaryProductId: map['primary_product_id']?.toString() ?? '',
      substituteProductId: map['substitute_product_id']?.toString() ?? '',
      priority: (map['priority'] as num?)?.toInt() ?? 0,
      notes: map['notes']?.toString(),
      createdAt: map['created_at'] != null
          ? DateTime.tryParse(map['created_at'].toString())
          : null,
    );
  }

  Map<String, dynamic> toMap({bool forDatabaseInsert = false}) {
    final isValidId = ProductModel.uuidRegex.hasMatch(id);
    return {
      if (!forDatabaseInsert || isValidId) 'id': id,
      'primary_product_id': primaryProductId,
      'substitute_product_id': substituteProductId,
      'priority': priority,
      if (notes != null && notes!.trim().isNotEmpty) 'notes': notes!.trim(),
      if (!forDatabaseInsert && createdAt != null)
        'created_at': createdAt!.toIso8601String(),
    };
  }

  ProductSubstituteModel copyWith({
    String? id,
    String? primaryProductId,
    String? substituteProductId,
    int? priority,
    String? notes,
    bool clearNotes = false,
    DateTime? createdAt,
  }) {
    return ProductSubstituteModel(
      id: id ?? this.id,
      primaryProductId: primaryProductId ?? this.primaryProductId,
      substituteProductId: substituteProductId ?? this.substituteProductId,
      priority: priority ?? this.priority,
      notes: clearNotes ? null : (notes ?? this.notes),
      createdAt: createdAt ?? this.createdAt,
    );
  }
}
