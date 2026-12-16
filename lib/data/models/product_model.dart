class ProductModel {
  final String id;
  final String name;
  final String? code;
  final String? internalCode;      // Código Interno
  final String? manufacturerCode;  // Código do Fabricante / Part Number
  final String? barcode;           // Código de Barras
  final List<String> masterCategories; // Categorias Mestres: 'eletronica', 'producao', 'outros'
  final List<String> categoryIds;  // Suporte a múltiplas categorias
  final List<String>? categoryNames; // Nomes resolvidos das categorias
  final List<String> subcategories; // Múltiplas sub-categorias do item
  final double quantity;
  final double minQuantity;
  final String unit;               // Unidade de contagem: 'un', 'K', 'M', 'L'
  final String? location;
  final String? notes;
  final bool isArchived;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final List<ProductModel> splitStocks; // Estoques separados por setor quando consolidado na aba "Todas"
  final Map<String, double> categoryQuantities; // Divisão opcional da quantidade por categoria (categoryId -> qty)

  static const String archivedTag = '__archived__';
  static const String unitTagPrefix = '__unit:';
  static const String unitTagSuffix = '__';
  static const String qtyTagPrefix = '__qty:';
  static const String minQtyTagPrefix = '__minqty:';
  static const String localCategoryPrefix = '__local__:';

  static bool isLocalSplitKey(String key) => key.startsWith(localCategoryPrefix);

  static String localSplitKey(String name) => '$localCategoryPrefix${name.trim()}';

  static String localSplitName(String key) =>
      isLocalSplitKey(key) ? key.substring(localCategoryPrefix.length) : key;

  static const List<String> supportedUnits = ['un', 'K', 'M', 'L'];

  static String normalizeUnit(String? raw) {
    final clean = (raw ?? '').trim().toLowerCase();
    switch (clean) {
      case 'un':
      case 'und':
      case 'unid':
      case 'unidade':
        return 'un';
      case 'k':
      case 'kg':
      case 'g':
      case 'gr':
      case 'quilo':
      case 'kilo':
      case 'quilograma':
      case 'grama':
      case 'peso':
        return 'K';
      case 'm':
      case 'mt':
      case 'cm':
      case 'metro':
      case 'centimetro':
        return 'M';
      case 'l':
      case 'lt':
      case 'ml':
      case 'litro':
      case 'mililitro':
      case 'volume':
        return 'L';
      default:
        return 'un';
    }
  }

  /// Faz o parse de uma string numérica aceitando vírgula ou ponto como separador decimal
  static double? parseQuantity(String? raw) {
    if (raw == null) return null;
    var cleaned = raw.trim();
    if (cleaned.isEmpty) return null;
    if (cleaned.contains(',') && cleaned.contains('.')) {
      cleaned = cleaned.replaceAll('.', '').replaceAll(',', '.');
    } else {
      cleaned = cleaned.replaceAll(',', '.');
    }
    final val = double.tryParse(cleaned);
    if (val == null) return null;
    return (val * 1000).roundToDouble() / 1000;
  }

  /// Formata quantidade numérica para exibição (sem casas decimais quando inteiro, ou com vírgula quando decimal)
  static String formatQuantity(num value, {bool useThousandSeparator = false}) {
    final rounded = (value.toDouble() * 1000).roundToDouble() / 1000;
    if (rounded == rounded.roundToDouble()) {
      final intVal = rounded.round();
      if (!useThousandSeparator) return '$intVal';
      final isNeg = intVal < 0;
      final digits = intVal.abs().toString();
      final buf = StringBuffer();
      for (int i = 0; i < digits.length; i++) {
        if (i > 0 && (digits.length - i) % 3 == 0) buf.write('.');
        buf.write(digits[i]);
      }
      return '${isNeg ? "-" : ""}$buf';
    }
    var str = rounded.toStringAsFixed(3);
    str = str.replaceAll(RegExp(r'0+$'), '');
    str = str.replaceAll(RegExp(r'\.$'), '');
    return str.replaceAll('.', ',');
  }

  const ProductModel({
    required this.id,
    required this.name,
    this.code,
    this.internalCode,
    this.manufacturerCode,
    this.barcode,
    this.masterCategories = const ['eletronica'],
    required this.categoryIds,
    this.categoryNames,
    this.subcategories = const [],
    String? subcategory,
    required num quantity,
    num minQuantity = 10,
    this.unit = 'un',
    this.location,
    this.notes,
    this.isArchived = false,
    this.createdAt,
    this.updatedAt,
    this.splitStocks = const [],
    this.categoryQuantities = const {},
  })  : quantity = quantity is double ? quantity : (quantity == 0 ? 0.0 : quantity * 1.0),
        minQuantity = minQuantity is double ? minQuantity : (minQuantity == 10 ? 10.0 : minQuantity * 1.0),
        _legacySubcategory = subcategory;

  bool get allowsDecimals => unitSymbol != 'un';

  /// Indica se este card representa a consolidação (soma) de múltiplos estoques separados do mesmo produto na aba "Todas"
  bool get hasSeparateSectorStocks => splitStocks.length > 1;

  /// Indica se o estoque deste item está dividido entre 2 ou mais categorias
  /// (normais da fábrica, particulares do item, ou uma combinação de ambas).
  bool get hasCategorySplit => categoryQuantities.length >= 2;

  /// Chaves ordenadas da divisão de estoque (categorias normais primeiro na ordem do item,
  /// seguidas das categorias particulares criadas dentro do item).
  List<String> get splitCategoryKeys {
    if (categoryQuantities.isEmpty) return const [];
    final ordered = <String>[];
    for (final cid in categoryIds) {
      if (categoryQuantities.containsKey(cid) && !ordered.contains(cid)) {
        ordered.add(cid);
      }
    }
    for (final k in categoryQuantities.keys) {
      if (!ordered.contains(k)) {
        ordered.add(k);
      }
    }
    return ordered;
  }

  /// Soma arredondada (3 casas) de um mapa de quantidades por categoria.
  static double sumCategoryQuantities(Map<String, double> map) {
    double total = 0;
    for (final v in map.values) {
      total += v;
    }
    return (total * 1000).roundToDouble() / 1000;
  }

  /// Remapeia a separação de estoque [categoryQuantities] ao trocar [sourceCategoryId]
  /// por [targetCategoryId] (ou ao remover [sourceCategoryId] quando [targetCategoryId] é nulo).
  /// - Se [sourceCategoryId] existe na separação e [targetCategoryId] é informado, transfere/soma
  ///   a quantidade de [sourceCategoryId] para [targetCategoryId].
  /// - Se após o remapeamento restar menos de 2 categorias na separação, retorna mapa vazio
  ///   (voltando para estoque unificado sem perder o saldo total).
  static Map<String, double> remapCategoryQuantities({
    required Map<String, double> current,
    required String? sourceCategoryId,
    required String? targetCategoryId,
    String? sourceCategoryName,
  }) {
    if (current.isEmpty || sourceCategoryId == null || sourceCategoryId.isEmpty) {
      return current;
    }
    if (!current.containsKey(sourceCategoryId)) {
      return current;
    }

    final next = <String, double>{};
    final hasTarget = targetCategoryId != null && targetCategoryId.isNotEmpty;

    for (final entry in current.entries) {
      if (entry.key == sourceCategoryId) {
        if (hasTarget) {
          final merged = (next[targetCategoryId] ?? 0.0) + entry.value;
          next[targetCategoryId] = (merged * 1000).roundToDouble() / 1000;
        } else if (entry.value > 0 && current.length >= 3) {
          final fallbackName = (sourceCategoryName ?? '').trim().isNotEmpty
              ? sourceCategoryName!.trim()
              : 'Anterior';
          final localKey = localSplitKey(fallbackName);
          final merged = (next[localKey] ?? 0.0) + entry.value;
          next[localKey] = (merged * 1000).roundToDouble() / 1000;
        }
      } else {
        final merged = (next[entry.key] ?? 0.0) + entry.value;
        next[entry.key] = (merged * 1000).roundToDouble() / 1000;
      }
    }

    if (next.length < 2) {
      return const {};
    }
    return Map.unmodifiable(next);
  }

  /// Retorna os IDs das outras categorias que aparecem junto com todas as
  /// [selectedCategoryIds] nos mesmos produtos de [products] (filtro combinado / interseção).
  static Set<String> coOccurringCategoryIds({
    required Iterable<ProductModel> products,
    required Iterable<String> selectedCategoryIds,
  }) {
    final selectedSet = selectedCategoryIds.where((id) => id.isNotEmpty).toSet();
    if (selectedSet.isEmpty) return const {};
    final result = <String>{};
    for (final p in products) {
      if (selectedSet.every((cid) => p.categoryIds.contains(cid))) {
        for (final cid in p.categoryIds) {
          if (!selectedSet.contains(cid)) {
            result.add(cid);
          }
        }
      }
    }
    return result;
  }

  /// Retorna a quantidade deste item pertencente a [categoryId] (normal ou particular).
  /// Se [categoryId] for uma categoria normal vinculada ao item mas NÃO for um balde da divisão
  /// (ex: item dividido apenas em categorias particulares internas), retorna o saldo total do item.
  double quantityForCategory(String categoryId) {
    if (hasCategorySplit && categoryQuantities.containsKey(categoryId)) {
      final raw = categoryQuantities[categoryId] ?? 0.0;
      return (raw * 1000).roundToDouble() / 1000;
    }
    return categoryIds.contains(categoryId) ? quantity : 0.0;
  }

  /// Retorna a soma das quantidades nas categorias filtradas (para exibição filtrada e Relatório PDF/CSV).
  double quantityForCategories(Iterable<String> filterCategoryIds) {
    if (!hasCategorySplit) return quantity;
    double sum = 0;
    bool matchedSplitBucket = false;
    bool matchedWholeItemCategory = false;
    final seen = <String>{};
    for (final cid in filterCategoryIds) {
      if (!seen.add(cid)) continue;
      if (categoryQuantities.containsKey(cid)) {
        matchedSplitBucket = true;
        sum += categoryQuantities[cid] ?? 0.0;
      } else if (categoryIds.contains(cid)) {
        matchedWholeItemCategory = true;
      }
    }
    if (matchedWholeItemCategory && !matchedSplitBucket) {
      return quantity;
    }
    if (matchedWholeItemCategory && matchedSplitBucket) {
      return quantity;
    }
    return (sum * 1000).roundToDouble() / 1000;
  }

  static final Expando<String> _groupKeyCache = Expando<String>('productGroupKey');

  /// Chave canônica para identificar diferentes estoques do mesmo produto (mesmo Código Interno + Nome normalizado)
  String get productGroupKey {
    final cached = _groupKeyCache[this];
    if (cached != null) return cached;
    final normName = normalizeSearchText(name);
    final normIntCode = normalizeSearchText(internalCode ?? code ?? '');
    final String key;
    if (normIntCode.isNotEmpty) {
      key = 'code:$normIntCode|name:$normName';
    } else {
      final normMfg = normalizeSearchText(manufacturerCode ?? '');
      key = 'name:$normName|mfg:$normMfg';
    }
    _groupKeyCache[this] = key;
    return key;
  }

  /// Consolida estoques separados do mesmo produto em um único item com a soma das quantidades (usado na aba "Todas")
  static List<ProductModel> consolidateForAllSectorsView(
    List<ProductModel> products,
  ) {
    if (products.length <= 1) return products;

    final Map<String, List<ProductModel>> groups = {};
    final List<String> keyOrder = [];

    for (final p in products) {
      final key = '${p.isArchived ? "arch" : "act"}|${p.productGroupKey}';
      if (!groups.containsKey(key)) {
        groups[key] = [p];
        keyOrder.add(key);
      } else {
        groups[key]!.add(p);
      }
    }

    final List<ProductModel> result = [];
    for (final key in keyOrder) {
      final group = groups[key]!;
      if (group.length == 1) {
        result.add(group.first);
        continue;
      }

      // Soma os estoques separados do mesmo produto
      double totalQuantity = 0;
      double maxMinQuantity = 0;
      final List<String> mergedMasterCats = [];
      final List<String> mergedCatIds = [];
      final List<String> mergedCatNames = [];
      final List<String> mergedSubcats = [];
      final List<String> locations = [];
      final Map<String, double> mergedCatQuantities = {};
      bool anyHasCategorySplit = false;
      DateTime? latestUpdated;

      for (final item in group) {
        totalQuantity += item.quantity;
        if (item.hasCategorySplit) {
          anyHasCategorySplit = true;
          for (final entry in item.categoryQuantities.entries) {
            mergedCatQuantities[entry.key] =
                (((mergedCatQuantities[entry.key] ?? 0.0) + entry.value) * 1000)
                    .roundToDouble() /
                1000;
          }
        }
        if (item.minQuantity > maxMinQuantity) {
          maxMinQuantity = item.minQuantity;
        }
        for (final mc in item.masterCategories) {
          if (!mergedMasterCats.contains(mc)) mergedMasterCats.add(mc);
        }
        for (final cid in item.categoryIds) {
          if (!mergedCatIds.contains(cid)) mergedCatIds.add(cid);
        }
        for (final cname in (item.categoryNames ?? const <String>[])) {
          if (!mergedCatNames.contains(cname)) mergedCatNames.add(cname);
        }
        for (final sub in item.subcategories) {
          if (!mergedSubcats.contains(sub)) mergedSubcats.add(sub);
        }
        if (item.location != null &&
            item.location!.trim().isNotEmpty &&
            !locations.contains(item.location!.trim())) {
          locations.add(item.location!.trim());
        }
        if (item.updatedAt != null) {
          if (latestUpdated == null || item.updatedAt!.isAfter(latestUpdated)) {
            latestUpdated = item.updatedAt;
          }
        }
      }

      final primary = group.first;
      result.add(
        primary.copyWith(
          quantity: totalQuantity,
          minQuantity: maxMinQuantity,
          masterCategories: mergedMasterCats,
          categoryIds: mergedCatIds,
          categoryNames: mergedCatNames,
          subcategories: mergedSubcats,
          location: locations.isEmpty ? null : locations.join(' • '),
          updatedAt: latestUpdated ?? primary.updatedAt,
          splitStocks: List.unmodifiable(group),
          categoryQuantities: anyHasCategorySplit
              ? Map.unmodifiable(mergedCatQuantities)
              : const {},
        ),
      );
    }

    return result;
  }

  String get unitSymbol => normalizeUnit(unit);

  String get unitCategory {
    switch (unitSymbol) {
      case 'K':
        return 'peso';
      case 'M':
        return 'metro';
      case 'L':
        return 'volume';
      default:
        return 'unidade';
    }
  }

  String get unitCategoryLabel {
    switch (unitCategory) {
      case 'peso':
        return 'Quilo (K)';
      case 'metro':
        return 'Metro (M)';
      case 'volume':
        return 'Litro (L)';
      default:
        return 'Unidade (un)';
    }
  }

  final String? _legacySubcategory;

  // Getter de compatibilidade com subcategoria singular
  String? get subcategory {
    if (subcategories.isNotEmpty) return subcategories.first;
    return _legacySubcategory;
  }

  // Getter de compatibilidade com código anterior
  String get categoryId => categoryIds.isNotEmpty ? categoryIds.first : '';
  String? get categoryName =>
      (categoryNames != null && categoryNames!.isNotEmpty) ? categoryNames!.first : null;

  bool get isOutOfStock => quantity <= 0;
  bool get isLowStock => quantity > 0 && quantity <= minQuantity;

  bool get isEletronica => masterCategories.contains('eletronica');
  bool get isProducao => masterCategories.contains('producao');
  bool get isOutros => masterCategories.contains('outros');

  static final RegExp _reA = RegExp(r'[áàãâä]');
  static final RegExp _reE = RegExp(r'[éèêë]');
  static final RegExp _reI = RegExp(r'[íìîï]');
  static final RegExp _reO = RegExp(r'[óòõôö]');
  static final RegExp _reU = RegExp(r'[úùûü]');
  static final RegExp _reC = RegExp(r'[ç]');
  static final RegExp _reN = RegExp(r'[ñ]');

  /// Normaliza textos para busca, convertendo para minúsculas e removendo acentos (com fast-path ASCII O(N))
  static String normalizeSearchText(String text) {
    if (text.isEmpty) return '';
    var s = text.toLowerCase().trim();
    bool hasNonAscii = false;
    for (int i = 0; i < s.length; i++) {
      if (s.codeUnitAt(i) >= 128) {
        hasNonAscii = true;
        break;
      }
    }
    if (!hasNonAscii) return s;

    s = s.replaceAll(_reA, 'a');
    s = s.replaceAll(_reE, 'e');
    s = s.replaceAll(_reI, 'i');
    s = s.replaceAll(_reO, 'o');
    s = s.replaceAll(_reU, 'u');
    s = s.replaceAll(_reC, 'c');
    s = s.replaceAll(_reN, 'n');
    return s;
  }

  /// Pesquisa inteligente por palavras desordenadas em Nome, Cód. Interno, P/N, Cód. Barras, Subcategorias e Notas
  bool matchesSearch(String query) {
    if (query.isEmpty) return true;
    final cleanQuery = normalizeSearchText(query);
    final tokens = cleanQuery.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    if (tokens.isEmpty) return true;

    final normName = normalizeSearchText(name);
    final normIntCode = normalizeSearchText(internalCode ?? '');
    final normMfgCode = normalizeSearchText(manufacturerCode ?? '');
    final normCode = normalizeSearchText(code ?? '');
    final normBarcode = normalizeSearchText(barcode ?? '');
    final normSubcats = subcategories.map(normalizeSearchText).join(' ');
    final normSubcat = normalizeSearchText(subcategory ?? '');
    final normLoc = normalizeSearchText(location ?? '');
    final normNotes = normalizeSearchText(notes ?? '');
    final normCatNames = (categoryNames ?? []).map(normalizeSearchText).join(' ');
    final normLocalCats = categoryQuantities.keys
        .where(isLocalSplitKey)
        .map((k) => normalizeSearchText(localSplitName(k)))
        .join(' ');

    final fullText = '$normName $normIntCode $normMfgCode $normCode $normBarcode $normSubcats $normSubcat $normLoc $normNotes $normCatNames $normLocalCats';
    final words = fullText.split(RegExp(r"""[\s\-_/\\,.;:()\[\]"'&]+""")).where((w) => w.isNotEmpty).toList();

    return tokens.every((token) {
      // 1. Coincidência direta como palavra completa ou prefixo de palavra
      if (words.any((w) => w == token || w.startsWith(token))) return true;

      // 2. Coincidência em campos de código (P/N, Código Interno, Código Geral ou de Barras)
      if (normIntCode.contains(token) || normMfgCode.contains(token) || normCode.contains(token) || normBarcode.contains(token)) {
        return true;
      }

      // 3. Para termos com 3 ou mais caracteres, permite busca por substring geral
      if (token.length >= 3 && fullText.contains(token)) {
        return true;
      }

      return false;
    });
  }

  /// Calcula a pontuação de relevância (score) para ordenar primeiro as opções de melhor coincidência
  int searchRelevance(String query) {
    if (query.isEmpty) return 0;
    final cleanQuery = normalizeSearchText(query);
    final tokens = cleanQuery.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    if (tokens.isEmpty) return 0;

    int score = 0;
    final normName = normalizeSearchText(name);
    final normIntCode = normalizeSearchText(internalCode ?? '');
    final normMfgCode = normalizeSearchText(manufacturerCode ?? '');
    final normCode = normalizeSearchText(code ?? '');
    final normBarcode = normalizeSearchText(barcode ?? '');
    final normSubcats = subcategories.map(normalizeSearchText).toList();
    final normSubcat = normalizeSearchText(subcategory ?? '');
    final normNotes = normalizeSearchText(notes ?? '');
    final normLoc = normalizeSearchText(location ?? '');
    final normCatNames = (categoryNames ?? []).map(normalizeSearchText).toList();

    // 1. Coincidência em Código (Código Interno, P/N, Código Geral ou Código de Barras)
    // Prioridade máxima para código exato (incluindo equivalência numérica ex.: "629" == "0629")
    final queryInt = int.tryParse(cleanQuery);
    final exactNumericCodeMatch = queryInt != null &&
        ((normIntCode.isNotEmpty && int.tryParse(normIntCode) == queryInt) ||
            (normCode.isNotEmpty && int.tryParse(normCode) == queryInt));

    if (normIntCode == cleanQuery ||
        normMfgCode == cleanQuery ||
        normCode == cleanQuery ||
        normBarcode == cleanQuery) {
      score += 350000;
    } else if (exactNumericCodeMatch) {
      score += 340000;
    } else if (normIntCode.startsWith(cleanQuery) ||
        normMfgCode.startsWith(cleanQuery) ||
        normCode.startsWith(cleanQuery) ||
        normBarcode.startsWith(cleanQuery)) {
      score += 180000;
    } else if (normIntCode.contains(cleanQuery) ||
        normMfgCode.contains(cleanQuery) ||
        normCode.contains(cleanQuery) ||
        normBarcode.contains(cleanQuery)) {
      score += 95000;
    }

    // 2. Coincidência no Nome do Produto
    if (normName == cleanQuery) {
      score += 250000; // Nome idêntico ao termo pesquisado
    } else if (normName.startsWith(cleanQuery)) {
      score += 150000; // Nome começa exatamente com o termo pesquisado
    } else {
      final phraseIndex = normName.indexOf(cleanQuery);
      if (phraseIndex != -1) {
        // Frase inteira contida no nome (mais perto do início = maior pontuação)
        score += 80000 + (100 - phraseIndex).clamp(0, 100) * 100;
      }
    }

    // 3. Sequência Consecutiva de Palavras no Nome
    if (tokens.length > 1) {
      int consecutivePairs = 0;
      for (int i = 0; i < tokens.length - 1; i++) {
        final pair = '${tokens[i]} ${tokens[i + 1]}';
        if (normName.contains(pair)) {
          consecutivePairs++;
        }
      }
      score += consecutivePairs * 20000;
    }

    // 4. Análise de Palavras Individuais no Nome
    final nameWords = normName.split(RegExp(r"""[\s\-_/\\,.;:()\[\]"'&]+""")).where((w) => w.isNotEmpty).toList();
    int tokensInName = 0;
    for (final token in tokens) {
      if (nameWords.contains(token)) {
        score += 10000;
        tokensInName++;
      } else if (nameWords.any((w) => w.startsWith(token))) {
        score += 7000;
        tokensInName++;
      } else if (normName.contains(token)) {
        score += 3000;
        tokensInName++;
      }
    }

    // Super Bônus: Todos os termos pesquisados estão presentes no NOME do produto
    if (tokensInName == tokens.length) {
      score += 40000;
    }

    // 5. Coincidência nas Sub-categorias
    for (final sub in normSubcats) {
      if (sub == cleanQuery) {
        score += 25000;
      } else if (sub.contains(cleanQuery)) {
        score += 12000;
      } else {
        for (final token in tokens) {
          if (sub.contains(token)) {
            score += 2000;
          }
        }
      }
    }
    if (normSubcat.isNotEmpty) {
      if (normSubcat == cleanQuery) {
        score += 25000;
      } else if (normSubcat.contains(cleanQuery)) {
        score += 12000;
      }
    }

    // 6. Categorias
    for (final cat in normCatNames) {
      if (cat.contains(cleanQuery)) score += 5000;
    }

    // 7. Observações e Localização
    if (normNotes.contains(cleanQuery)) score += 3000;
    if (normLoc.contains(cleanQuery)) score += 2000;

    // 8. Taxa de Cobertura / Densidade do Nome (menor nome com os mesmos termos ganha prioridade)
    if (normName.isNotEmpty) {
      final coverage = (cleanQuery.length / normName.length).clamp(0.0, 1.0);
      score += (coverage * 8000).toInt();
    }

    return score;
  }

  /// Filtra e ordena uma lista de produtos por relevância calculando a pontuação apenas 1 vez por item (O(N))
  static List<ProductModel> filterAndSortByRelevance(
    List<ProductModel> source,
    String query, {
    int Function(ProductModel a, ProductModel b)? tieBreaker,
  }) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return List<ProductModel>.from(source);

    final scored = <({ProductModel product, int score})>[];
    for (final p in source) {
      if (p.matchesSearch(trimmed)) {
        scored.add((product: p, score: p.searchRelevance(trimmed)));
      }
    }

    scored.sort((a, b) {
      final diff = b.score.compareTo(a.score);
      if (diff != 0) return diff;
      if (tieBreaker != null) {
        return tieBreaker(a.product, b.product);
      }
      return a.product.name.toLowerCase().compareTo(b.product.name.toLowerCase());
    });

    return scored.map((e) => e.product).toList();
  }

  /// Comparador inteligente por Código Interno (numérico natural + alfanumérico; itens sem código ficam no final em ordem alfabética)
  static int compareByInternalCode(ProductModel a, ProductModel b) {
    final codeA = (a.internalCode ?? a.code ?? '').trim();
    final codeB = (b.internalCode ?? b.code ?? '').trim();

    if (codeA.isEmpty && codeB.isEmpty) {
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    }
    if (codeA.isEmpty) return 1;
    if (codeB.isEmpty) return -1;

    final intA = int.tryParse(codeA);
    final intB = int.tryParse(codeB);
    if (intA != null && intB != null && intA != intB) {
      return intA.compareTo(intB);
    }

    final partsA = RegExp(r'(\d+|\D+)').allMatches(codeA.toLowerCase()).map((m) => m.group(0)!).toList();
    final partsB = RegExp(r'(\d+|\D+)').allMatches(codeB.toLowerCase()).map((m) => m.group(0)!).toList();
    final minLen = partsA.length < partsB.length ? partsA.length : partsB.length;

    for (int i = 0; i < minLen; i++) {
      final pA = partsA[i];
      final pB = partsB[i];
      if (pA == pB) continue;
      final nA = int.tryParse(pA);
      final nB = int.tryParse(pB);
      if (nA != null && nB != null) {
        if (nA != nB) return nA.compareTo(nB);
      } else {
        return pA.compareTo(pB);
      }
    }

    if (partsA.length != partsB.length) {
      return partsA.length.compareTo(partsB.length);
    }
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
  }

  factory ProductModel.fromMap(Map<String, dynamic> map,
      {List<String>? categoryNames}) {
    // Categorias Mestres + Flag de Arquivamento + Unidade de Contagem + Quantidade Decimal
    bool parsedArchived = map['is_archived'] == true;
    String parsedUnit = map['unit'] != null
        ? normalizeUnit(map['unit'].toString())
        : 'un';
    double? tagQty;
    double? tagMinQty;
    List<String> parsedMasterCats = [];
    if (map['master_categories'] is List) {
      final rawCats = (map['master_categories'] as List)
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toList();
      for (final raw in rawCats) {
        final lower = raw.toLowerCase();
        if (lower == archivedTag) {
          parsedArchived = true;
        } else if (lower.startsWith(unitTagPrefix) &&
            lower.endsWith(unitTagSuffix) &&
            lower.length > unitTagPrefix.length + unitTagSuffix.length) {
          final extracted = lower.substring(
            unitTagPrefix.length,
            lower.length - unitTagSuffix.length,
          );
          parsedUnit = normalizeUnit(extracted);
        } else if (lower.startsWith(qtyTagPrefix) &&
            lower.endsWith(unitTagSuffix) &&
            lower.length > qtyTagPrefix.length + unitTagSuffix.length) {
          final extracted = lower.substring(
            qtyTagPrefix.length,
            lower.length - unitTagSuffix.length,
          );
          tagQty = double.tryParse(extracted);
        } else if (lower.startsWith(minQtyTagPrefix) &&
            lower.endsWith(unitTagSuffix) &&
            lower.length > minQtyTagPrefix.length + unitTagSuffix.length) {
          final extracted = lower.substring(
            minQtyTagPrefix.length,
            lower.length - unitTagSuffix.length,
          );
          tagMinQty = double.tryParse(extracted);
        } else {
          parsedMasterCats.add(lower);
        }
      }
    }
    if (parsedMasterCats.isEmpty) {
      parsedMasterCats = ['eletronica'];
    }

    // Suporte tanto para array category_ids quanto para category_id singular
    List<String> parsedCategoryIds = [];
    if (map['category_ids'] is List) {
      parsedCategoryIds = (map['category_ids'] as List)
          .map((e) => e.toString())
          .toList();
    } else if (map['category_id'] != null &&
        map['category_id'].toString().isNotEmpty) {
      parsedCategoryIds = [map['category_id'].toString()];
    }

    // Suporte para múltiplas sub-categorias e compatibilidade com subcategoria única
    List<String> parsedSubcategories = [];
    if (map['subcategories'] is List) {
      parsedSubcategories = (map['subcategories'] as List)
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toList();
    } else if (map['subcategory'] != null &&
        map['subcategory'].toString().trim().isNotEmpty) {
      parsedSubcategories = [map['subcategory'].toString().trim()];
    }

    // Se o banco ainda não possuir a coluna subcategories, lê do fallback transparente em notes
    String? rawNotes = map['notes']?.toString();
    String? cleanNotes = rawNotes;
    if (parsedSubcategories.isEmpty && rawNotes != null) {
      final match = RegExp(r'\[subcats?:([^\]]+)\]').firstMatch(rawNotes);
      if (match != null) {
        final subsStr = match.group(1);
        if (subsStr != null && subsStr.trim().isNotEmpty) {
          if (subsStr.contains(';;')) {
            parsedSubcategories = subsStr
                .split(';;')
                .map((s) => s.trim())
                .where((s) => s.isNotEmpty)
                .toList();
          } else {
            parsedSubcategories = subsStr
                .split(',')
                .map((s) => s.trim())
                .where((s) => s.isNotEmpty)
                .toList();
          }
        }
        cleanNotes = rawNotes.replaceAll(RegExp(r'\s*\[subcats?:[^\]]*\]'), '').trim();
        if (cleanNotes.isEmpty) cleanNotes = null;
      }
    }

    // Parse do mapa opcional category_quantities (JSONB no Supabase / cache local)
    final Map<String, double> parsedCatQuantities = {};
    final rawCatQty = map['category_quantities'];
    if (rawCatQty is Map) {
      rawCatQty.forEach((key, value) {
        final k = key.toString().trim();
        if (k.isEmpty) return;
        double? numVal;
        if (value is num) {
          numVal = value.toDouble();
        } else if (value != null) {
          numVal = parseQuantity(value.toString());
        }
        if (numVal != null && numVal >= 0) {
          parsedCatQuantities[k] = (numVal * 1000).roundToDouble() / 1000;
        }
      });
    }

    final rawMapQty = (map['quantity'] as num?)?.toDouble() ?? 0.0;
    final rawMapMinQty = (map['min_quantity'] as num?)?.toDouble() ?? 10.0;

    // Se a coluna quantity no Supabase é INTEGER (arredondada) e temos a tag decimal exata em master_categories,
    // restaura o valor decimal exato se ele corresponder ao inteiro arredondado
    var resolvedQty = (tagQty != null && (tagQty.roundToDouble() - rawMapQty).abs() <= 1.0)
        ? tagQty
        : rawMapQty;
    if (parsedCatQuantities.length >= 2) {
      resolvedQty = sumCategoryQuantities(parsedCatQuantities);
    }
    final resolvedMinQty = (tagMinQty != null && (tagMinQty.roundToDouble() - rawMapMinQty).abs() <= 1.0)
        ? tagMinQty
        : rawMapMinQty;

    return ProductModel(
      id: map['id']?.toString() ?? '',
      name: map['name']?.toString() ?? '',
      code: map['code']?.toString(),
      internalCode: map['internal_code']?.toString(),
      manufacturerCode: map['manufacturer_code']?.toString(),
      barcode: map['barcode']?.toString(),
      masterCategories: parsedMasterCats,
      categoryIds: parsedCategoryIds,
      categoryNames: categoryNames,
      subcategories: parsedSubcategories,
      quantity: resolvedQty,
      minQuantity: resolvedMinQty,
      unit: parsedUnit,
      location: map['location']?.toString(),
      notes: cleanNotes,
      isArchived: parsedArchived,
      createdAt: map['created_at'] != null
          ? DateTime.tryParse(map['created_at'].toString())
          : null,
      updatedAt: map['updated_at'] != null
          ? DateTime.tryParse(map['updated_at'].toString())
          : null,
      categoryQuantities: parsedCatQuantities.isEmpty
          ? const {}
          : Map.unmodifiable(parsedCatQuantities),
    );
  }

  static final RegExp uuidRegex = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  Map<String, dynamic> toMap({
    bool forDatabaseInsert = false,
    bool forSupabase = false,
  }) {
    final isValidId = uuidRegex.hasMatch(id);
    final validCategoryIds = categoryIds.where((c) => uuidRegex.hasMatch(c)).toList();
    final validCategoryId = (categoryId.isNotEmpty && uuidRegex.hasMatch(categoryId))
        ? categoryId
        : (validCategoryIds.isNotEmpty ? validCategoryIds.first : null);

    final cleanSectors = masterCategories
        .where((c) {
          final lower = c.toLowerCase();
          return lower != archivedTag &&
              !(lower.startsWith(unitTagPrefix) && lower.endsWith(unitTagSuffix)) &&
              !(lower.startsWith(qtyTagPrefix) && lower.endsWith(unitTagSuffix)) &&
              !(lower.startsWith(minQtyTagPrefix) && lower.endsWith(unitTagSuffix));
        })
        .toList();
    final effectiveSectors = cleanSectors.isEmpty ? <String>['eletronica'] : cleanSectors;
    final normalizedUnit = normalizeUnit(unit);
    final hasDecimalQty = quantity != quantity.roundToDouble();
    final hasDecimalMinQty = minQuantity != minQuantity.roundToDouble();

    final serializedMasterCats = <String>[
      ...effectiveSectors,
      if (isArchived) archivedTag,
      if (normalizedUnit != 'un') '$unitTagPrefix$normalizedUnit$unitTagSuffix',
      if (hasDecimalQty) '$qtyTagPrefix$quantity$unitTagSuffix',
      if (hasDecimalMinQty) '$minQtyTagPrefix$minQuantity$unitTagSuffix',
    ];

    final isForPostgres = forDatabaseInsert || forSupabase;

    final map = <String, dynamic>{
      'name': name,
      if (code != null && code!.isNotEmpty) 'code': code,
      if (internalCode != null && internalCode!.isNotEmpty) 'internal_code': internalCode,
      if (manufacturerCode != null && manufacturerCode!.isNotEmpty) 'manufacturer_code': manufacturerCode,
      if (barcode != null && barcode!.isNotEmpty) 'barcode': barcode,
      'master_categories': serializedMasterCats,
      'subcategories': subcategories,
      if (subcategory != null) 'subcategory': subcategory,
      // No PostgreSQL (coluna INTEGER), envia o inteiro arredondado enquanto o decimal exato vai em master_categories
      'quantity': isForPostgres ? quantity.round() : quantity,
      'min_quantity': isForPostgres ? minQuantity.round() : minQuantity,
      'category_quantities': categoryQuantities,
      if (location != null && location!.isNotEmpty) 'location': location,
      if (notes != null && notes!.isNotEmpty) 'notes': notes,
      if (!isForPostgres) ...{
        'is_archived': isArchived,
        'unit': normalizedUnit,
      },
    };

    if (forDatabaseInsert) {
      if (isValidId) {
        map['id'] = id;
      }
      if (validCategoryId != null) {
        map['category_id'] = validCategoryId;
      }
      if (validCategoryIds.isNotEmpty) {
        map['category_ids'] = validCategoryIds;
      }
    } else if (forSupabase) {
      map['category_ids'] = validCategoryIds;
      map['category_id'] = validCategoryId;
    } else {
      if (id.isNotEmpty) map['id'] = id;
      map['category_ids'] = categoryIds;
      if (categoryIds.isNotEmpty) map['category_id'] = categoryIds.first;
    }

    return map;
  }

  ProductModel copyWith({
    String? id,
    String? name,
    String? code,
    String? internalCode,
    String? manufacturerCode,
    String? barcode,
    List<String>? masterCategories,
    List<String>? categoryIds,
    List<String>? categoryNames,
    List<String>? subcategories,
    String? subcategory,
    num? quantity,
    num? minQuantity,
    String? unit,
    String? location,
    String? notes,
    bool? isArchived,
    DateTime? createdAt,
    DateTime? updatedAt,
    List<ProductModel>? splitStocks,
    Map<String, double>? categoryQuantities,
  }) {
    List<String> finalSubcats = subcategories ?? this.subcategories;
    if (subcategory != null && subcategories == null) {
      finalSubcats = [subcategory];
    }

    return ProductModel(
      id: id ?? this.id,
      name: name ?? this.name,
      code: code ?? this.code,
      internalCode: internalCode ?? this.internalCode,
      manufacturerCode: manufacturerCode ?? this.manufacturerCode,
      barcode: barcode ?? this.barcode,
      masterCategories: masterCategories ?? this.masterCategories,
      categoryIds: categoryIds ?? this.categoryIds,
      categoryNames: categoryNames ?? this.categoryNames,
      subcategories: finalSubcats,
      quantity: quantity ?? this.quantity,
      minQuantity: minQuantity ?? this.minQuantity,
      unit: unit != null ? normalizeUnit(unit) : this.unit,
      location: location ?? this.location,
      notes: notes ?? this.notes,
      isArchived: isArchived ?? this.isArchived,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      splitStocks: splitStocks ?? this.splitStocks,
      categoryQuantities: categoryQuantities ?? this.categoryQuantities,
    );
  }
}
