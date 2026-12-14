import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../../core/utils/platform_io.dart';
import '../models/category_model.dart';
import '../models/master_category_model.dart';
import '../models/operator_pin_model.dart';
import '../models/product_bom_item_model.dart';
import '../models/product_group_model.dart';
import '../models/product_model.dart';
import '../models/product_substitute_model.dart';
import '../models/stock_conflict_model.dart';
import '../models/stock_movement_model.dart';

String _encodeJsonInIsolate(List<Map<String, dynamic>> list) {
  return jsonEncode(list);
}

class LocalCacheService {
  static final LocalCacheService instance = LocalCacheService._();
  LocalCacheService._();

  Timer? _productsSaveDebounce;
  List<ProductModel>? _pendingProductsToSave;

  // ---------------------------------------------------------------------------
  // PRODUTOS
  // ---------------------------------------------------------------------------

  /// Agenda gravação em segundo plano com debounce (0ms de impacto na UI ao clicar +1 / editar)
  void scheduleSaveProducts(List<ProductModel> products) {
    _pendingProductsToSave = List<ProductModel>.from(products);
    _productsSaveDebounce?.cancel();
    _productsSaveDebounce = Timer(const Duration(milliseconds: 600), () {
      final toSave = _pendingProductsToSave;
      _pendingProductsToSave = null;
      if (toSave != null) {
        unawaited(saveProducts(toSave));
      }
    });
  }

  Future<void> saveProducts(List<ProductModel> products) async {
    try {
      final list = products.map((p) => p.toMap()).toList();
      final String encoded = (!kIsWeb && list.length > 200)
          ? await compute(_encodeJsonInIsolate, list)
          : jsonEncode(list);
      await PlatformIo.writeCacheString('cached_products.json', encoded);
    } catch (e) {
      debugPrint('Erro ao salvar cache local de produtos: $e');
    }
  }

  Future<List<ProductModel>?> loadProducts() async {
    try {
      final str = await PlatformIo.readCacheString('cached_products.json');
      if (str == null || str.trim().isEmpty) return null;

      final List list = jsonDecode(str);
      return list
          .map((item) => ProductModel.fromMap(Map<String, dynamic>.from(item)))
          .toList();
    } catch (e) {
      debugPrint('Erro ao carregar cache local de produtos: $e');
      return null;
    }
  }

  // ---------------------------------------------------------------------------
  // CATEGORIAS COMUNS
  // ---------------------------------------------------------------------------

  Future<void> saveCategories(List<CategoryModel> categories) async {
    try {
      final list = categories.map((c) => c.toMap()).toList();
      await PlatformIo.writeCacheString('cached_categories.json', jsonEncode(list));
    } catch (e) {
      debugPrint('Erro ao salvar cache de categorias: $e');
    }
  }

  Future<List<CategoryModel>?> loadCategories() async {
    try {
      final str = await PlatformIo.readCacheString('cached_categories.json');
      if (str == null || str.trim().isEmpty) return null;

      final List list = jsonDecode(str);
      return list
          .map((item) => CategoryModel.fromMap(Map<String, dynamic>.from(item)))
          .toList();
    } catch (e) {
      debugPrint('Erro ao carregar cache de categorias: $e');
      return null;
    }
  }

  // ---------------------------------------------------------------------------
  // CATEGORIAS MESTRES
  // ---------------------------------------------------------------------------

  Future<void> saveMasterCategories(List<MasterCategoryModel> masterCats) async {
    try {
      final list = masterCats.map((mc) => mc.toMap()).toList();
      await PlatformIo.writeCacheString('cached_master_categories.json', jsonEncode(list));
    } catch (e) {
      debugPrint('Erro ao salvar cache de categorias mestres: $e');
    }
  }

  Future<List<MasterCategoryModel>?> loadMasterCategories() async {
    try {
      final str = await PlatformIo.readCacheString('cached_master_categories.json');
      if (str == null || str.trim().isEmpty) return null;

      final List list = jsonDecode(str);
      return list
          .map((item) => MasterCategoryModel.fromMap(Map<String, dynamic>.from(item)))
          .toList();
    } catch (e) {
      debugPrint('Erro ao carregar cache de categorias mestres: $e');
      return null;
    }
  }

  // ---------------------------------------------------------------------------
  // PINS DE OPERADORES
  // ---------------------------------------------------------------------------

  Future<void> savePins(List<OperatorPinModel> pins) async {
    try {
      final list = pins.map((p) => p.toMap()).toList();
      await PlatformIo.writeCacheString('cached_pins.json', jsonEncode(list));
    } catch (e) {
      debugPrint('Erro ao salvar cache de pins: $e');
    }
  }

  Future<List<OperatorPinModel>?> loadPins() async {
    try {
      final str = await PlatformIo.readCacheString('cached_pins.json');
      if (str == null || str.trim().isEmpty) return null;

      final List list = jsonDecode(str);
      return list
          .map((item) => OperatorPinModel.fromMap(Map<String, dynamic>.from(item)))
          .toList();
    } catch (e) {
      debugPrint('Erro ao carregar cache de pins: $e');
      return null;
    }
  }

  // ---------------------------------------------------------------------------
  // HISTÓRICO DE MOVIMENTAÇÕES
  // ---------------------------------------------------------------------------

  Future<void> saveMovements(List<StockMovementModel> movements) async {
    try {
      final list = movements.map((m) => m.toMap()).toList();
      await PlatformIo.writeCacheString('cached_movements.json', jsonEncode(list));
    } catch (e) {
      debugPrint('Erro ao salvar cache de movimentações: $e');
    }
  }

  Future<List<StockMovementModel>?> loadMovements() async {
    try {
      final str = await PlatformIo.readCacheString('cached_movements.json');
      if (str == null || str.trim().isEmpty) return null;

      final List list = jsonDecode(str);
      return list
          .map((item) => StockMovementModel.fromMap(Map<String, dynamic>.from(item)))
          .toList();
    } catch (e) {
      debugPrint('Erro ao carregar cache de movimentações: $e');
      return null;
    }
  }

  // ---------------------------------------------------------------------------
  // LIXEIRA DE PRODUTOS EXCLUÍDOS (TRASH BIN)
  // ---------------------------------------------------------------------------

  Future<void> saveTrash(List<ProductModel> trash) async {
    try {
      final list = trash.map((p) => p.toMap()).toList();
      await PlatformIo.writeCacheString('cached_trash.json', jsonEncode(list));
    } catch (e) {
      debugPrint('Erro ao salvar cache de lixeira: $e');
    }
  }

  Future<List<ProductModel>?> loadTrash() async {
    try {
      final str = await PlatformIo.readCacheString('cached_trash.json');
      if (str == null || str.trim().isEmpty) return null;

      final List list = jsonDecode(str);
      return list
          .map((item) => ProductModel.fromMap(Map<String, dynamic>.from(item)))
          .toList();
    } catch (e) {
      debugPrint('Erro ao carregar cache de lixeira: $e');
      return null;
    }
  }

  // ---------------------------------------------------------------------------
  // FILA DE SINCRONIZAÇÃO OFFLINE (PENDING SYNC QUEUE)
  // ---------------------------------------------------------------------------

  Future<void> queueSyncAction(Map<String, dynamic> action) async {
    try {
      List<dynamic> list = [];
      final existing = await PlatformIo.readCacheString('pending_sync_queue.json');
      if (existing != null && existing.trim().isNotEmpty) {
        list = jsonDecode(existing);
      }
      list.add({
        ...action,
        '_queued_at': DateTime.now().toIso8601String(),
      });
      await PlatformIo.writeCacheString('pending_sync_queue.json', jsonEncode(list));
    } catch (e) {
      debugPrint('Erro ao enfileirar ação de sincronização offline: $e');
    }
  }

  Future<List<Map<String, dynamic>>> loadPendingSyncActions() async {
    try {
      final str = await PlatformIo.readCacheString('pending_sync_queue.json');
      if (str == null || str.trim().isEmpty) return [];

      final List list = jsonDecode(str);
      return list.map((e) => Map<String, dynamic>.from(e)).toList();
    } catch (e) {
      debugPrint('Erro ao ler fila de sincronização pendente: $e');
      return [];
    }
  }

  Future<void> savePendingSyncActions(List<Map<String, dynamic>> actions) async {
    try {
      await PlatformIo.writeCacheString('pending_sync_queue.json', jsonEncode(actions));
    } catch (e) {
      debugPrint('Erro ao atualizar fila de sincronização: $e');
    }
  }

  Future<void> clearPendingSyncActions() async {
    try {
      await PlatformIo.writeCacheString('pending_sync_queue.json', jsonEncode([]));
    } catch (e) {
      debugPrint('Erro ao limpar fila de sincronização: $e');
    }
  }

  // ---------------------------------------------------------------------------
  // CONFLITOS DE ESTOQUE (SALDO NEGATIVO / DIVERGÊNCIAS DETECTADAS)
  // ---------------------------------------------------------------------------

  Future<void> saveConflicts(List<StockConflictModel> conflicts) async {
    try {
      final list = conflicts.map((c) => c.toMap()).toList();
      await PlatformIo.writeCacheString('stock_conflicts.json', jsonEncode(list));
    } catch (e) {
      debugPrint('Erro ao salvar conflitos de estoque: $e');
    }
  }

  Future<List<StockConflictModel>> loadConflicts() async {
    try {
      final str = await PlatformIo.readCacheString('stock_conflicts.json');
      if (str == null || str.trim().isEmpty) return [];

      final List list = jsonDecode(str);
      return list
          .map((e) => StockConflictModel.fromMap(Map<String, dynamic>.from(e)))
          .toList();
    } catch (e) {
      debugPrint('Erro ao carregar conflitos de estoque: $e');
      return [];
    }
  }

  // ---------------------------------------------------------------------------
  // GRUPOS DE PLACAS / ITENS (N:N)
  // ---------------------------------------------------------------------------

  Future<void> saveProductGroups(List<ProductGroupModel> groups) async {
    try {
      final list = groups.map((g) => g.toMap()).toList();
      await PlatformIo.writeCacheString('cached_product_groups.json', jsonEncode(list));
    } catch (e) {
      debugPrint('Erro ao salvar cache de grupos de produtos: $e');
    }
  }

  Future<List<ProductGroupModel>?> loadProductGroups() async {
    try {
      final str = await PlatformIo.readCacheString('cached_product_groups.json');
      if (str == null || str.trim().isEmpty) return null;

      final List list = jsonDecode(str);
      return list
          .map((item) => ProductGroupModel.fromMap(Map<String, dynamic>.from(item)))
          .toList();
    } catch (e) {
      debugPrint('Erro ao carregar cache de grupos de produtos: $e');
      return null;
    }
  }

  Future<void> saveProductGroupItems(List<ProductGroupItemModel> items) async {
    try {
      final list = items.map((i) => i.toMap()).toList();
      await PlatformIo.writeCacheString('cached_product_group_items.json', jsonEncode(list));
    } catch (e) {
      debugPrint('Erro ao salvar cache de vínculos de grupos: $e');
    }
  }

  Future<List<ProductGroupItemModel>?> loadProductGroupItems() async {
    try {
      final str = await PlatformIo.readCacheString('cached_product_group_items.json');
      if (str == null || str.trim().isEmpty) return null;

      final List list = jsonDecode(str);
      return list
          .map((item) => ProductGroupItemModel.fromMap(Map<String, dynamic>.from(item)))
          .toList();
    } catch (e) {
      debugPrint('Erro ao carregar cache de vínculos de grupos: $e');
      return null;
    }
  }

  // ---------------------------------------------------------------------------
  // INSUMOS / LISTA DE MATERIAIS (BOM INFORMATIVO)
  // ---------------------------------------------------------------------------

  Future<void> saveProductBomItems(List<ProductBomItemModel> items) async {
    try {
      final list = items.map((i) => i.toMap()).toList();
      await PlatformIo.writeCacheString('cached_product_bom_items.json', jsonEncode(list));
    } catch (e) {
      debugPrint('Erro ao salvar cache de insumos (BOM): $e');
    }
  }

  Future<List<ProductBomItemModel>?> loadProductBomItems() async {
    try {
      final str = await PlatformIo.readCacheString('cached_product_bom_items.json');
      if (str == null || str.trim().isEmpty) return null;

      final List list = jsonDecode(str);
      return list
          .map((item) => ProductBomItemModel.fromMap(Map<String, dynamic>.from(item)))
          .toList();
    } catch (e) {
      debugPrint('Erro ao carregar cache de insumos (BOM): $e');
      return null;
    }
  }

  // ---------------------------------------------------------------------------
  // INSUMOS SUBSTITUTOS (RELATÓRIO DE NECESSIDADE)
  // ---------------------------------------------------------------------------

  Future<void> saveProductSubstitutes(List<ProductSubstituteModel> items) async {
    try {
      final list = items.map((i) => i.toMap()).toList();
      await PlatformIo.writeCacheString('cached_product_substitutes.json', jsonEncode(list));
    } catch (e) {
      debugPrint('Erro ao salvar cache de insumos substitutos: $e');
    }
  }

  Future<List<ProductSubstituteModel>?> loadProductSubstitutes() async {
    try {
      final str = await PlatformIo.readCacheString('cached_product_substitutes.json');
      if (str == null || str.trim().isEmpty) return null;

      final List list = jsonDecode(str);
      return list
          .map((item) => ProductSubstituteModel.fromMap(Map<String, dynamic>.from(item)))
          .toList();
    } catch (e) {
      debugPrint('Erro ao carregar cache de insumos substitutos: $e');
      return null;
    }
  }
}
