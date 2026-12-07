import 'product_model.dart';

class OperatorPinModel {
  final String id;
  final String name; // Nome do operador ou setor (ex: "Tomas - Supervisor", "Roberto - Linha")
  final String pin;  // Exatamente 4 dígitos
  /// Setores autorizados em formato canônico: `'todas'` (Mestre) ou lista
  /// separada por vírgula (ex: `'eletronica'` ou `'eletronica,producao'`).
  final String masterCategory;
  final bool isActive;
  final DateTime createdAt;

  const OperatorPinModel({
    required this.id,
    required this.name,
    required this.pin,
    this.masterCategory = 'eletronica',
    this.isActive = true,
    required this.createdAt,
  });

  static String? Function(String sectorId)? customSectorNameResolver;

  /// Faz o parsing de `masterCategory` (ex: `'eletronica,producao'`) para uma
  /// lista normalizada e sem duplicatas de IDs de setores.
  static List<String> parseMasterCategories(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const ['eletronica'];
    final seen = <String>{};
    final result = <String>[];
    for (final part in raw.split(',')) {
      final cleaned = part.trim().toLowerCase();
      if (cleaned.isEmpty) continue;
      if (cleaned == 'todas') return const ['todas'];
      if (seen.add(cleaned)) {
        result.add(cleaned);
      }
    }
    return result.isEmpty ? const ['eletronica'] : List.unmodifiable(result);
  }

  /// Normaliza uma coleção de setores para a string canônica persistida em
  /// `operator_pins.master_category` (sem exigir migração de coluna SQL).
  static String normalizeMasterCategories(Iterable<String> sectors) {
    final seen = <String>{};
    final result = <String>[];
    for (final entry in sectors) {
      for (final part in entry.split(',')) {
        final cleaned = part.trim().toLowerCase();
        if (cleaned.isEmpty) continue;
        if (cleaned == 'todas') return 'todas';
        if (seen.add(cleaned)) {
          result.add(cleaned);
        }
      }
    }
    return result.isEmpty ? 'eletronica' : result.join(',');
  }

  static String resolveSectorLabel(String sectorId) {
    final lower = sectorId.trim().toLowerCase();
    if (lower == 'todas') {
      return 'Mestre (Todos os Setores)';
    }
    final resolved = customSectorNameResolver?.call(lower);
    if (resolved != null && resolved.trim().isNotEmpty) {
      return resolved;
    }
    switch (lower) {
      case 'eletronica':
        return 'Eletrônica';
      case 'producao':
        return 'Produção';
      case 'outros':
        return 'Outros';
      case 'preparacao':
        return 'Preparação';
      case 'embalamento':
        return 'Embalamento';
      default:
        return lower
            .split('_')
            .map((w) => w.isEmpty ? '' : '${w[0].toUpperCase()}${w.substring(1)}')
            .join(' ');
    }
  }

  /// Lista de setores autorizados para este PIN (`['todas']` para Mestre).
  List<String> get masterCategories => parseMasterCategories(masterCategory);

  bool get isMasterPin => masterCategories.contains('todas');
  bool get canAccessAll => isMasterPin;

  /// Verifica se o PIN possui permissão direta para um setor específico.
  bool canAccessSector(String sectorId) {
    if (isMasterPin) return true;
    return masterCategories.contains(sectorId.trim().toLowerCase());
  }

  String get masterCategoryLabel {
    if (isMasterPin) {
      return 'Mestre (Todos os Setores)';
    }
    return masterCategories.map(resolveSectorLabel).join(', ');
  }

  /// Verifica se o operador com este PIN tem permissão para movimentar o produto
  bool canModify(ProductModel product) {
    if (isMasterPin) return true;
    final allowed = masterCategories.toSet();
    return product.masterCategories.any((m) => allowed.contains(m.toLowerCase()));
  }

  factory OperatorPinModel.fromMap(Map<String, dynamic> map) {
    return OperatorPinModel(
      id: map['id']?.toString() ?? '',
      name: map['name']?.toString() ?? '',
      pin: map['pin']?.toString() ?? '',
      masterCategory: normalizeMasterCategories([
        map['master_category']?.toString() ?? 'eletronica',
      ]),
      isActive: map['is_active'] as bool? ?? true,
      createdAt: map['created_at'] != null
          ? DateTime.tryParse(map['created_at'].toString()) ?? DateTime.now()
          : DateTime.now(),
    );
  }

  Map<String, dynamic> toMap() {
    return {
      if (id.isNotEmpty) 'id': id,
      'name': name,
      'pin': pin,
      'master_category': normalizeMasterCategories([masterCategory]),
      'is_active': isActive,
      'created_at': createdAt.toIso8601String(),
    };
  }

  OperatorPinModel copyWith({
    String? id,
    String? name,
    String? pin,
    String? masterCategory,
    List<String>? masterCategories,
    bool? isActive,
    DateTime? createdAt,
  }) {
    final resolvedMasterCategory = masterCategories != null
        ? normalizeMasterCategories(masterCategories)
        : (masterCategory != null
            ? normalizeMasterCategories([masterCategory])
            : this.masterCategory);
    return OperatorPinModel(
      id: id ?? this.id,
      name: name ?? this.name,
      pin: pin ?? this.pin,
      masterCategory: resolvedMasterCategory,
      isActive: isActive ?? this.isActive,
      createdAt: createdAt ?? this.createdAt,
    );
  }
}
