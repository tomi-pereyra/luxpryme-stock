import 'product_model.dart';

/// Vínculo informativo de Insumo / Lista de Materiais (BOM):
/// indica que para fabricar 1 unidade de [parentProductId] são necessárias
/// [quantityPerUnit] unidades/medidas de [componentProductId], podendo ainda
/// autorizar [substituteProductIds] específicos para este produto.
class ProductBomItemModel {
  static final RegExp _subsTagRegex = RegExp(r'\s*\[\[subs:([^\]]*)\]\]');

  final String id;
  final String parentProductId;
  final String componentProductId;
  final double quantityPerUnit;
  final String? notes;
  final int sortOrder;
  final List<String> substituteProductIds;
  final DateTime? createdAt;

  const ProductBomItemModel({
    required this.id,
    required this.parentProductId,
    required this.componentProductId,
    required num quantityPerUnit,
    this.notes,
    this.sortOrder = 0,
    this.substituteProductIds = const [],
    this.createdAt,
  }) : quantityPerUnit =
            quantityPerUnit is double ? quantityPerUnit : quantityPerUnit * 1.0;

  bool get hasSubstitutes => substituteProductIds.isNotEmpty;

  static List<String> sanitizeSubstituteIds(
    Iterable<String> rawIds, {
    String? parentProductId,
    String? componentProductId,
  }) {
    final result = <String>[];
    final seen = <String>{};
    for (final raw in rawIds) {
      final id = raw.trim();
      if (id.isEmpty) continue;
      if (parentProductId != null && id == parentProductId) continue;
      if (componentProductId != null && id == componentProductId) continue;
      if (seen.add(id)) {
        result.add(id);
      }
    }
    return result;
  }

  static List<String> parseSubstituteIdsFromNotes(String? rawNotes) {
    if (rawNotes == null || rawNotes.isEmpty) return const [];
    final match = _subsTagRegex.firstMatch(rawNotes);
    if (match == null) return const [];
    final payload = match.group(1)?.trim() ?? '';
    if (payload.isEmpty) return const [];
    return payload
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
  }

  static String? stripMetadataTags(String? rawNotes) {
    if (rawNotes == null) return null;
    final cleaned = rawNotes.replaceAll(_subsTagRegex, '').trim();
    return cleaned.isEmpty ? null : cleaned;
  }

  static String? encodeNotesWithSubstitutes(
    String? userNotes,
    List<String> substituteIds,
  ) {
    final clean = stripMetadataTags(userNotes);
    if (substituteIds.isEmpty) return clean;
    final tag = '[[subs:${substituteIds.join(',')}]]';
    if (clean == null || clean.isEmpty) return tag;
    return '$clean $tag';
  }

  factory ProductBomItemModel.fromMap(Map<String, dynamic> map) {
    final rawQty = (map['quantity_per_unit'] as num?)?.toDouble() ??
        ProductModel.parseQuantity(map['quantity_per_unit']?.toString()) ??
        1.0;
    final cleanQty = rawQty > 0 ? (rawQty * 1000).roundToDouble() / 1000 : 1.0;

    final parentId = map['parent_product_id']?.toString() ?? '';
    final compId = map['component_product_id']?.toString() ?? '';
    final rawNotes = map['notes']?.toString();

    final rawSubList = map['substitute_product_ids'];
    final List<String> parsedSubs;
    if (rawSubList is List && rawSubList.isNotEmpty) {
      parsedSubs = rawSubList.map((e) => e.toString()).toList();
    } else {
      parsedSubs = parseSubstituteIdsFromNotes(rawNotes);
    }

    return ProductBomItemModel(
      id: map['id']?.toString() ?? '',
      parentProductId: parentId,
      componentProductId: compId,
      quantityPerUnit: cleanQty,
      notes: stripMetadataTags(rawNotes),
      sortOrder: (map['sort_order'] as num?)?.toInt() ?? 0,
      substituteProductIds: sanitizeSubstituteIds(
        parsedSubs,
        parentProductId: parentId,
        componentProductId: compId,
      ),
      createdAt: map['created_at'] != null
          ? DateTime.tryParse(map['created_at'].toString())
          : null,
    );
  }

  Map<String, dynamic> toMap({
    bool forDatabaseInsert = false,
    bool encodeSubstitutesInNotes = false,
  }) {
    final isValidId = ProductModel.uuidRegex.hasMatch(id);
    final effectiveNotes = encodeSubstitutesInNotes
        ? encodeNotesWithSubstitutes(notes, substituteProductIds)
        : stripMetadataTags(notes);

    return {
      if (!forDatabaseInsert || isValidId) 'id': id,
      'parent_product_id': parentProductId,
      'component_product_id': componentProductId,
      'quantity_per_unit': quantityPerUnit,
      if (effectiveNotes != null && effectiveNotes.isNotEmpty)
        'notes': effectiveNotes,
      'sort_order': sortOrder,
      if (!encodeSubstitutesInNotes)
        'substitute_product_ids': substituteProductIds,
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
    List<String>? substituteProductIds,
    DateTime? createdAt,
  }) {
    final nextParent = parentProductId ?? this.parentProductId;
    final nextComp = componentProductId ?? this.componentProductId;
    return ProductBomItemModel(
      id: id ?? this.id,
      parentProductId: nextParent,
      componentProductId: nextComp,
      quantityPerUnit: quantityPerUnit ?? this.quantityPerUnit,
      notes: clearNotes ? null : (notes ?? this.notes),
      sortOrder: sortOrder ?? this.sortOrder,
      substituteProductIds: sanitizeSubstituteIds(
        substituteProductIds ?? this.substituteProductIds,
        parentProductId: nextParent,
        componentProductId: nextComp,
      ),
      createdAt: createdAt ?? this.createdAt,
    );
  }
}
