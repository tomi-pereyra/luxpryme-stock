class StockMovementModel {
  static final RegExp _uuidRegex = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );
  static final RegExp _decNotesRegex = RegExp(
    r'\s*\[dec:([^|]+)\|([^|]+)\|([^\]]+)\]',
  );

  final String id;
  final String productId;
  final String productName;
  final String? productCode;
  final String? internalCode;
  final String? manufacturerCode;
  final List<String> categoryNames;
  final double delta; // Positivo para entrada, negativo para saída
  final double previousQuantity;
  final double newQuantity;
  final String type; // 'UNIT_QUICK', 'CART_WITHDRAWAL', 'CART_DEPOSIT', 'MANUAL_EDIT'
  final String operatorName;
  final String? pinUsed;
  final String? notes;
  final String? targetCategoryName;
  final DateTime createdAt;

  const StockMovementModel({
    required this.id,
    required this.productId,
    required this.productName,
    this.productCode,
    this.internalCode,
    this.manufacturerCode,
    required this.categoryNames,
    required num delta,
    required num previousQuantity,
    required num newQuantity,
    required this.type,
    required this.operatorName,
    this.pinUsed,
    this.notes,
    this.targetCategoryName,
    required this.createdAt,
  })  : delta = delta is double ? delta : delta * 1.0,
        previousQuantity = previousQuantity is double ? previousQuantity : previousQuantity * 1.0,
        newQuantity = newQuantity is double ? newQuantity : newQuantity * 1.0;

  bool get isEntry => delta > 0;
  bool get isExit => delta < 0;

  factory StockMovementModel.fromMap(Map<String, dynamic> map) {
    List<String> parsedCats = [];
    if (map['category_names'] is List) {
      parsedCats = (map['category_names'] as List)
          .map((e) => e.toString())
          .toList();
    }

    double parsedDelta = (map['delta'] as num?)?.toDouble() ?? 0.0;
    double parsedPrev = (map['previous_quantity'] as num?)?.toDouble() ?? 0.0;
    double parsedNew = (map['new_quantity'] as num?)?.toDouble() ?? 0.0;

    String? rawNotes = map['notes']?.toString();
    String? cleanNotes = rawNotes;
    if (rawNotes != null) {
      final m = _decNotesRegex.firstMatch(rawNotes);
      if (m != null) {
        parsedDelta = double.tryParse(m.group(1) ?? '') ?? parsedDelta;
        parsedPrev = double.tryParse(m.group(2) ?? '') ?? parsedPrev;
        parsedNew = double.tryParse(m.group(3) ?? '') ?? parsedNew;
        cleanNotes = rawNotes.replaceAll(_decNotesRegex, '').trim();
        if (cleanNotes.isEmpty) cleanNotes = null;
      }
    }

    return StockMovementModel(
      id: map['id']?.toString() ?? '',
      productId: map['product_id']?.toString() ?? '',
      productName: map['product_name']?.toString() ?? '',
      productCode: map['product_code']?.toString(),
      internalCode: map['internal_code']?.toString(),
      manufacturerCode: map['manufacturer_code']?.toString(),
      categoryNames: parsedCats,
      delta: parsedDelta,
      previousQuantity: parsedPrev,
      newQuantity: parsedNew,
      type: map['type']?.toString() ?? 'UNIT_QUICK',
      operatorName: map['operator_name']?.toString() ?? 'Operador',
      pinUsed: map['pin_used']?.toString(),
      notes: cleanNotes,
      targetCategoryName: map['target_category_name']?.toString(),
      createdAt: map['created_at'] != null
          ? DateTime.tryParse(map['created_at'].toString())?.toLocal() ?? DateTime.now()
          : DateTime.now(),
    );
  }

  Map<String, dynamic> toMap({bool forDatabaseInsert = false}) {
    final isValidId = _uuidRegex.hasMatch(id);
    final isValidProductId = _uuidRegex.hasMatch(productId);
    final hasDecimal = delta != delta.roundToDouble() ||
        previousQuantity != previousQuantity.roundToDouble() ||
        newQuantity != newQuantity.roundToDouble();

    String? serializedNotes = (notes != null && notes!.trim().isNotEmpty)
        ? notes!.trim()
        : null;
    if (forDatabaseInsert && hasDecimal) {
      final decTag = '[dec:$delta|$previousQuantity|$newQuantity]';
      serializedNotes = serializedNotes == null ? decTag : '$serializedNotes $decTag';
    }

    final map = <String, dynamic>{
      'product_name': productName,
      if (productCode != null && productCode!.isNotEmpty) 'product_code': productCode,
      if (internalCode != null && internalCode!.isNotEmpty) 'internal_code': internalCode,
      if (manufacturerCode != null && manufacturerCode!.isNotEmpty) 'manufacturer_code': manufacturerCode,
      'category_names': categoryNames,
      'delta': forDatabaseInsert ? delta.round() : delta,
      'previous_quantity': forDatabaseInsert ? previousQuantity.round() : previousQuantity,
      'new_quantity': forDatabaseInsert ? newQuantity.round() : newQuantity,
      'type': type,
      'operator_name': operatorName,
      if (pinUsed != null && pinUsed!.isNotEmpty) 'pin_used': pinUsed,
      if (serializedNotes != null && serializedNotes.isNotEmpty) 'notes': serializedNotes,
      if (targetCategoryName != null && targetCategoryName!.trim().isNotEmpty)
        'target_category_name': targetCategoryName!.trim(),
      'created_at': createdAt.toIso8601String(),
    };

    if (forDatabaseInsert) {
      if (isValidId) {
        map['id'] = id;
      }
      map['product_id'] = isValidProductId ? productId : null;
    } else {
      if (id.isNotEmpty) map['id'] = id;
      map['product_id'] = productId;
    }

    return map;
  }

  StockMovementModel copyWith({
    String? id,
    String? productId,
    String? productName,
    String? productCode,
    String? internalCode,
    String? manufacturerCode,
    List<String>? categoryNames,
    num? delta,
    num? previousQuantity,
    num? newQuantity,
    String? type,
    String? operatorName,
    String? pinUsed,
    String? notes,
    String? targetCategoryName,
    DateTime? createdAt,
  }) {
    return StockMovementModel(
      id: id ?? this.id,
      productId: productId ?? this.productId,
      productName: productName ?? this.productName,
      productCode: productCode ?? this.productCode,
      internalCode: internalCode ?? this.internalCode,
      manufacturerCode: manufacturerCode ?? this.manufacturerCode,
      categoryNames: categoryNames ?? this.categoryNames,
      delta: delta ?? this.delta,
      previousQuantity: previousQuantity ?? this.previousQuantity,
      newQuantity: newQuantity ?? this.newQuantity,
      type: type ?? this.type,
      operatorName: operatorName ?? this.operatorName,
      pinUsed: pinUsed ?? this.pinUsed,
      notes: notes ?? this.notes,
      targetCategoryName: targetCategoryName ?? this.targetCategoryName,
      createdAt: createdAt ?? this.createdAt,
    );
  }
}
