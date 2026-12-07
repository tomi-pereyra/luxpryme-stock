import 'package:flutter/material.dart';
import 'product_model.dart';

/// Grupo de Placas / Itens que consolida diferentes estágios/estados de um mesmo
/// produto (ex: PCI Virgem, Só SMD, Falta Revisão, Pronta) em uma contagem única.
/// Suporta relação N:N: uma mesma PCI virgem pode pertencer a múltiplos grupos.
class ProductGroupModel {
  final String id;
  final String name;
  final String? description;
  final String masterCategory; // ex: 'eletronica', 'producao', 'todas'
  final String colorHex;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  const ProductGroupModel({
    required this.id,
    required this.name,
    this.description,
    this.masterCategory = 'eletronica',
    this.colorHex = '#2563EB',
    this.createdAt,
    this.updatedAt,
  });

  Color get color {
    try {
      final hex = colorHex.replaceFirst('#', '');
      if (hex.length == 6) {
        return Color(int.parse('FF$hex', radix: 16));
      } else if (hex.length == 8) {
        return Color(int.parse(hex, radix: 16));
      }
    } catch (_) {}
    return const Color(0xFF2563EB);
  }

  factory ProductGroupModel.fromMap(Map<String, dynamic> map) {
    return ProductGroupModel(
      id: map['id']?.toString() ?? '',
      name: map['name']?.toString().trim() ?? '',
      description: map['description']?.toString(),
      masterCategory: (map['master_category']?.toString().trim().toLowerCase().isNotEmpty == true)
          ? map['master_category'].toString().trim().toLowerCase()
          : 'eletronica',
      colorHex: (map['color']?.toString().trim().isNotEmpty == true)
          ? map['color'].toString().trim()
          : '#2563EB',
      createdAt: map['created_at'] != null
          ? DateTime.tryParse(map['created_at'].toString())
          : null,
      updatedAt: map['updated_at'] != null
          ? DateTime.tryParse(map['updated_at'].toString())
          : null,
    );
  }

  Map<String, dynamic> toMap({bool forDatabaseInsert = false}) {
    final isValidId = ProductModel.uuidRegex.hasMatch(id);
    return {
      if (!forDatabaseInsert || isValidId) 'id': id,
      'name': name.trim(),
      if (description != null && description!.trim().isNotEmpty)
        'description': description!.trim(),
      'master_category': masterCategory.trim().toLowerCase(),
      'color': colorHex,
      if (!forDatabaseInsert && createdAt != null)
        'created_at': createdAt!.toIso8601String(),
      if (!forDatabaseInsert && updatedAt != null)
        'updated_at': updatedAt!.toIso8601String(),
    };
  }

  ProductGroupModel copyWith({
    String? id,
    String? name,
    String? description,
    bool clearDescription = false,
    String? masterCategory,
    String? colorHex,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return ProductGroupModel(
      id: id ?? this.id,
      name: name ?? this.name,
      description: clearDescription ? null : (description ?? this.description),
      masterCategory: masterCategory ?? this.masterCategory,
      colorHex: colorHex ?? this.colorHex,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

/// Vínculo N:N entre um [ProductGroupModel] e um [ProductModel].
class ProductGroupItemModel {
  final String id;
  final String groupId;
  final String productId;
  final String? stageLabel; // Ex: "PCI Virgem", "Só SMD", "Revisão", "Pronta"
  final int sortOrder;
  final DateTime? createdAt;

  const ProductGroupItemModel({
    required this.id,
    required this.groupId,
    required this.productId,
    this.stageLabel,
    this.sortOrder = 0,
    this.createdAt,
  });

  factory ProductGroupItemModel.fromMap(Map<String, dynamic> map) {
    return ProductGroupItemModel(
      id: map['id']?.toString() ?? '',
      groupId: map['group_id']?.toString() ?? '',
      productId: map['product_id']?.toString() ?? '',
      stageLabel: map['stage_label']?.toString(),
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
      'group_id': groupId,
      'product_id': productId,
      if (stageLabel != null && stageLabel!.trim().isNotEmpty)
        'stage_label': stageLabel!.trim(),
      'sort_order': sortOrder,
      if (!forDatabaseInsert && createdAt != null)
        'created_at': createdAt!.toIso8601String(),
    };
  }

  ProductGroupItemModel copyWith({
    String? id,
    String? groupId,
    String? productId,
    String? stageLabel,
    bool clearStageLabel = false,
    int? sortOrder,
    DateTime? createdAt,
  }) {
    return ProductGroupItemModel(
      id: id ?? this.id,
      groupId: groupId ?? this.groupId,
      productId: productId ?? this.productId,
      stageLabel: clearStageLabel ? null : (stageLabel ?? this.stageLabel),
      sortOrder: sortOrder ?? this.sortOrder,
      createdAt: createdAt ?? this.createdAt,
    );
  }
}
