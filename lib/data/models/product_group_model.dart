import 'package:flutter/material.dart';
import 'product_model.dart';

/// Grupo de Placas / Itens que consolida diferentes estágios/estados de um mesmo
/// produto (ex: PCI Virgem, Só SMD, Falta Revisão, Pronta) em uma contagem única.
/// Suporta relação N:N: uma mesma PCI virgem pode pertencer a múltiplos grupos.
/// A cor visual segue automaticamente a cor do setor ([masterCategory]) ao qual pertence.
class ProductGroupModel {
  final String id;
  final String name;
  final String? description;
  final String masterCategory; // ex: 'eletronica', 'producao', 'todas'
  final String colorHex; // Mantido por compatibilidade no banco; UI usa cor do setor
  final double minQuantity; // Estoque mínimo consolidado do grupo
  final double suggestedPurchaseQuantity; // Quantidade sugerida de compra quando abaixo do mínimo
  final DateTime? createdAt;
  final DateTime? updatedAt;

  const ProductGroupModel({
    required this.id,
    required this.name,
    this.description,
    this.masterCategory = 'eletronica',
    this.colorHex = '#2563EB',
    num minQuantity = 0,
    num suggestedPurchaseQuantity = 0,
    this.createdAt,
    this.updatedAt,
  })  : minQuantity = minQuantity is double ? minQuantity : minQuantity * 1.0,
        suggestedPurchaseQuantity = suggestedPurchaseQuantity is double
            ? suggestedPurchaseQuantity
            : suggestedPurchaseQuantity * 1.0;

  bool isBelowMinStock(num currentTotal) =>
      minQuantity > 0 && currentTotal.toDouble() < minQuantity;

  /// Fallback de cor baseado em [colorHex] caso não haja resolução de setor disponível.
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
    final parsedMin = (map['min_quantity'] as num?)?.toDouble() ??
        ProductModel.parseQuantity(map['min_quantity']?.toString()) ??
        0.0;
    final parsedPurchase = (map['suggested_purchase_quantity'] as num?)?.toDouble() ??
        ProductModel.parseQuantity(map['suggested_purchase_quantity']?.toString()) ??
        0.0;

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
      minQuantity: parsedMin < 0 ? 0.0 : (parsedMin * 1000).roundToDouble() / 1000,
      suggestedPurchaseQuantity:
          parsedPurchase < 0 ? 0.0 : (parsedPurchase * 1000).roundToDouble() / 1000,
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
      'min_quantity': minQuantity,
      'suggested_purchase_quantity': suggestedPurchaseQuantity,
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
    num? minQuantity,
    num? suggestedPurchaseQuantity,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return ProductGroupModel(
      id: id ?? this.id,
      name: name ?? this.name,
      description: clearDescription ? null : (description ?? this.description),
      masterCategory: masterCategory ?? this.masterCategory,
      colorHex: colorHex ?? this.colorHex,
      minQuantity: minQuantity ?? this.minQuantity,
      suggestedPurchaseQuantity:
          suggestedPurchaseQuantity ?? this.suggestedPurchaseQuantity,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

/// Entrada para vincular um produto (inteiro ou categoria específica da divisão)
/// a um [ProductGroupModel].
class GroupItemInput {
  final String productId;
  final String? stageLabel;
  /// Quando preenchido, vincula apenas o saldo desta categoria específica
  /// (ID de categoria global ou chave particular `__local__:<Nome>`).
  /// Quando nulo/vazio, vincula o saldo total do item.
  final String? categoryKey;

  const GroupItemInput({
    required this.productId,
    this.stageLabel,
    this.categoryKey,
  });

  String? get normalizedCategoryKey {
    final clean = categoryKey?.trim();
    return (clean == null || clean.isEmpty) ? null : clean;
  }

  String get uniqueLinkKey =>
      ProductGroupItemModel.buildUniqueLinkKey(productId, normalizedCategoryKey);
}

/// Vínculo N:N entre um [ProductGroupModel] e um [ProductModel] (ou uma categoria
/// específica de um produto cujo estoque esteja dividido por categorias).
class ProductGroupItemModel {
  static const String _stageCategoryPrefix = '[[cat:';
  static const String _stageCategorySuffix = ']]';

  final String id;
  final String groupId;
  final String productId;
  final String? stageLabel; // Ex: "PCI Virgem", "Só SMD", "Revisão", "Pronta"
  /// Chave da categoria específica dentro de `product.categoryQuantities`
  /// (ID global ou `__local__:<Nome>`). Quando nula, contabiliza o item inteiro.
  final String? categoryKey;
  final int sortOrder;
  final DateTime? createdAt;

  const ProductGroupItemModel({
    required this.id,
    required this.groupId,
    required this.productId,
    this.stageLabel,
    this.categoryKey,
    this.sortOrder = 0,
    this.createdAt,
  });

  static String? normalizeCategoryKey(String? raw) {
    final clean = raw?.trim();
    return (clean == null || clean.isEmpty) ? null : clean;
  }

  static String buildUniqueLinkKey(String productId, String? categoryKey) {
    final cleanCat = normalizeCategoryKey(categoryKey);
    return cleanCat == null ? '$productId::' : '$productId::$cleanCat';
  }

  bool get hasSpecificCategory => normalizeCategoryKey(categoryKey) != null;

  String get uniqueLinkKey => buildUniqueLinkKey(productId, categoryKey);

  /// Verifica se este vínculo sobrepõe o mesmo estoque que outro vínculo do mesmo produto.
  /// Ex.: Grupo A com `Produto X [Cat 1]` e Grupo B com `Produto X [Cat 2]` NÃO se sobrepõem.
  bool overlapsStockWith(ProductGroupItemModel other) {
    if (productId != other.productId) return false;
    final myCat = normalizeCategoryKey(categoryKey);
    final otherCat = normalizeCategoryKey(other.categoryKey);
    if (myCat == null || otherCat == null) return true;
    return myCat == otherCat;
  }

  /// Calcula a quantidade que este vínculo contribui para o total do grupo.
  double effectiveQuantityFor(ProductModel product) {
    final catKey = normalizeCategoryKey(categoryKey);
    if (catKey == null) {
      return (product.quantity * 1000).roundToDouble() / 1000;
    }
    if (product.hasCategorySplit) {
      if (product.categoryQuantities.containsKey(catKey)) {
        return product.quantityForCategory(catKey);
      }
      return 0.0;
    }
    // Se a divisão por categorias foi desativada depois, só contabiliza se a categoria ainda pertencer ao item.
    if (!ProductModel.isLocalSplitKey(catKey) && product.categoryIds.contains(catKey)) {
      return (product.quantity * 1000).roundToDouble() / 1000;
    }
    return 0.0;
  }

  /// Decodifica `category_key` nativo ou fallback legado embutido em `stage_label`
  /// (`[[cat:<chave>]]<rótulo>`), garantindo compatibilidade mesmo antes da migração SQL.
  static ({String? categoryKey, String? stageLabel}) decodeStageAndCategory({
    String? rawCategoryKey,
    String? rawStageLabel,
  }) {
    String? catKey = normalizeCategoryKey(rawCategoryKey);
    String? stage = rawStageLabel?.trim();
    if (stage != null && stage.isEmpty) stage = null;

    if (stage != null && stage.startsWith(_stageCategoryPrefix)) {
      final endIdx = stage.indexOf(_stageCategorySuffix);
      if (endIdx > _stageCategoryPrefix.length) {
        final embeddedCat = stage.substring(_stageCategoryPrefix.length, endIdx).trim();
        catKey ??= normalizeCategoryKey(embeddedCat);
        final remaining = stage.substring(endIdx + _stageCategorySuffix.length).trim();
        stage = remaining.isEmpty ? null : remaining;
      }
    }
    return (categoryKey: catKey, stageLabel: stage);
  }

  /// Gera o valor de `stage_label` embutindo `categoryKey` caso o banco ainda não
  /// possua a coluna `category_key`.
  String? encodeStageLabelForFallback() {
    final cleanCat = normalizeCategoryKey(categoryKey);
    final cleanStage = stageLabel?.trim();
    if (cleanCat == null) {
      return (cleanStage == null || cleanStage.isEmpty) ? null : cleanStage;
    }
    return '$_stageCategoryPrefix$cleanCat$_stageCategorySuffix${cleanStage ?? ''}';
  }

  factory ProductGroupItemModel.fromMap(Map<String, dynamic> map) {
    final decoded = decodeStageAndCategory(
      rawCategoryKey: map['category_key']?.toString(),
      rawStageLabel: map['stage_label']?.toString(),
    );
    return ProductGroupItemModel(
      id: map['id']?.toString() ?? '',
      groupId: map['group_id']?.toString() ?? '',
      productId: map['product_id']?.toString() ?? '',
      stageLabel: decoded.stageLabel,
      categoryKey: decoded.categoryKey,
      sortOrder: (map['sort_order'] as num?)?.toInt() ?? 0,
      createdAt: map['created_at'] != null
          ? DateTime.tryParse(map['created_at'].toString())
          : null,
    );
  }

  Map<String, dynamic> toMap({bool forDatabaseInsert = false}) {
    final isValidId = ProductModel.uuidRegex.hasMatch(id);
    final cleanCat = normalizeCategoryKey(categoryKey);
    return {
      if (!forDatabaseInsert || isValidId) 'id': id,
      'group_id': groupId,
      'product_id': productId,
      if (stageLabel != null && stageLabel!.trim().isNotEmpty)
        'stage_label': stageLabel!.trim(),
      if (forDatabaseInsert)
        'category_key': cleanCat ?? ''
      else
        'category_key': ?cleanCat,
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
    String? categoryKey,
    bool clearCategoryKey = false,
    int? sortOrder,
    DateTime? createdAt,
  }) {
    return ProductGroupItemModel(
      id: id ?? this.id,
      groupId: groupId ?? this.groupId,
      productId: productId ?? this.productId,
      stageLabel: clearStageLabel ? null : (stageLabel ?? this.stageLabel),
      categoryKey: clearCategoryKey
          ? null
          : (categoryKey != null ? normalizeCategoryKey(categoryKey) : this.categoryKey),
      sortOrder: sortOrder ?? this.sortOrder,
      createdAt: createdAt ?? this.createdAt,
    );
  }
}
