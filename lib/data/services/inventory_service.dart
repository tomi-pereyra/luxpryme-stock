import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/constants/app_constants.dart';
import '../../core/utils/platform_io.dart';
import '../datasources/default_categories.dart';
import '../models/cart_item_model.dart';
import '../models/category_model.dart';
import '../models/master_category_model.dart';
import '../models/operator_pin_model.dart';
import '../models/product_bom_item_model.dart';
import '../models/product_group_model.dart';
import '../models/product_model.dart';
import '../models/product_substitute_model.dart';
import '../models/stock_conflict_model.dart';
import '../models/stock_movement_model.dart';
import 'local_cache_service.dart';

class InventoryService {
  InventoryService._() {
    _initLocalData();
    OperatorPinModel.customSectorNameResolver = (sectorId) {
      final found = _masterCategories.where(
        (m) => m.id.toLowerCase() == sectorId.toLowerCase(),
      );
      return found.isNotEmpty ? found.first.name : null;
    };
    // Inicia carregamento do cache em disco em segundo plano
    initLocalCache();
  }
  static final InventoryService instance = InventoryService._();

  bool _isLocalMode = true;
  bool get isLocalMode => _isLocalMode;

  SupabaseClient? get _client {
    try {
      return Supabase.instance.client;
    } catch (_) {
      return null;
    }
  }

  bool get isAuthenticated {
    if (_isLocalMode) return true;
    return _client?.auth.currentSession != null;
  }

  User? get currentUser => _isLocalMode ? null : _client?.auth.currentUser;

  Stream<AuthState> get authStateChanges =>
      _client?.auth.onAuthStateChange ?? const Stream.empty();

  // ---------------------------------------------------------------------------
  // ESTADO LOCAL EM MEMÓRIA E CATEGORIAS MESTRES PADRÃO
  // ---------------------------------------------------------------------------
  static const List<MasterCategoryModel> defaultMasterCategories = [
    MasterCategoryModel(
      id: 'eletronica',
      name: 'Eletrônica',
      description: 'Componentes eletrônicos, semicondutores, PCBs e insumos de eletrônica',
      colorHex: '#2563EB',
      iconName: 'memory',
      isSystemDefault: true,
    ),
    MasterCategoryModel(
      id: 'producao',
      name: 'Produção',
      description: 'Componentes e insumos para montagem do produto final',
      colorHex: '#059669',
      iconName: 'precision_manufacturing',
      isSystemDefault: true,
    ),
    MasterCategoryModel(
      id: 'outros',
      name: 'Outros',
      description: 'Insumos gerais, manutenção predial e civil',
      colorHex: '#64748B',
      iconName: 'inventory_2',
      isSystemDefault: true,
    ),
  ];

  late List<CategoryModel> _localCategories;
  late List<ProductModel> _localProducts;
  late List<OperatorPinModel> _localPins;
  late List<StockMovementModel> _localMovements;
  late List<MasterCategoryModel> _masterCategories;
  List<ProductModel> _trashProducts = [];
  List<StockConflictModel> _conflicts = [];
  List<ProductGroupModel> _productGroups = [];
  List<ProductGroupItemModel> _productGroupItems = [];
  List<ProductBomItemModel> _bomItems = [];
  List<ProductSubstituteModel> _productSubstitutes = [];

  final _categoriesStreamController =
      StreamController<List<CategoryModel>>.broadcast();
  final _productsStreamController =
      StreamController<List<ProductModel>>.broadcast();
  final _trashStreamController =
      StreamController<List<ProductModel>>.broadcast();
  final _pinsStreamController =
      StreamController<List<OperatorPinModel>>.broadcast();
  final _movementsStreamController =
      StreamController<List<StockMovementModel>>.broadcast();
  final _masterCategoriesStreamController =
      StreamController<List<MasterCategoryModel>>.broadcast();
  final _conflictsStreamController =
      StreamController<List<StockConflictModel>>.broadcast();
  final _productGroupsStreamController =
      StreamController<List<ProductGroupModel>>.broadcast();
  final _productGroupItemsStreamController =
      StreamController<List<ProductGroupItemModel>>.broadcast();
  final _bomItemsStreamController =
      StreamController<List<ProductBomItemModel>>.broadcast();
  final _productSubstitutesStreamController =
      StreamController<List<ProductSubstituteModel>>.broadcast();

  Map<String, List<ProductGroupModel>>? _groupsByProductIdCache;
  Map<String, List<ProductGroupItemModel>>? _itemsByGroupIdCache;
  Map<String, List<ProductBomItemModel>>? _bomByParentIdCache;
  Map<String, List<ProductSubstituteModel>>? _substitutesByPrimaryIdCache;

  void _invalidateGroupCaches() {
    _groupsByProductIdCache = null;
    _itemsByGroupIdCache = null;
  }

  void _invalidateBomCache() {
    _bomByParentIdCache = null;
  }

  void _invalidateSubstitutesCache() {
    _substitutesByPrimaryIdCache = null;
  }

  /// Resolve nome da categoria por ID (suporta categorias normais e particulares '__local__:')
  String getCategoryNameById(String categoryId) {
    if (ProductModel.isLocalSplitKey(categoryId)) {
      return ProductModel.localSplitName(categoryId);
    }
    for (final c in _localCategories) {
      if (c.id == categoryId) return c.name;
    }
    return 'Categoria';
  }

  // Controle de concorrência por produto para evitar perda de cliques rápidos (+1/-1)
  int _movementSeq = 0;
  final Map<String, int> _productMutationVersion = {};
  final Map<String, int> _inFlightProductSyncCount = {};
  final Map<String, DateTime> _lastLocalMutationCompletedAt = {};
  final Map<String, Future<void>> _productSyncChains = {};

  /// Busca o produto mais recente em memória pelo ID (fonte autoritativa local).
  ProductModel? getProductById(String id) {
    for (final p in _allProducts) {
      if (p.id == id) return p;
    }
    for (final p in _localProducts) {
      if (p.id == id) return p;
    }
    return null;
  }

  int _bumpProductMutationVersion(String productId) {
    final next = (_productMutationVersion[productId] ?? 0) + 1;
    _productMutationVersion[productId] = next;
    return next;
  }

  bool _shouldIgnoreRemoteProductUpdate(String productId, ProductModel remoteProduct) {
    if ((_inFlightProductSyncCount[productId] ?? 0) > 0) {
      return true;
    }
    final completedAt = _lastLocalMutationCompletedAt[productId];
    if (completedAt != null &&
        DateTime.now().difference(completedAt) < const Duration(seconds: 3)) {
      final local = getProductById(productId);
      if (local != null && local.quantity != remoteProduct.quantity) {
        return true;
      }
    }
    return false;
  }

  void _enqueueProductSync(
    String productId,
    int mutationVersion,
    Future<void> Function(bool isLatestVersion) task,
  ) {
    _inFlightProductSyncCount[productId] = (_inFlightProductSyncCount[productId] ?? 0) + 1;
    final prev = _productSyncChains[productId] ?? Future<void>.value();
    final next = prev.catchError((_) {}).then((_) async {
      try {
        final isLatest = _productMutationVersion[productId] == mutationVersion;
        await task(isLatest);
      } finally {
        final remaining = (_inFlightProductSyncCount[productId] ?? 1) - 1;
        if (remaining <= 0) {
          _inFlightProductSyncCount.remove(productId);
          _lastLocalMutationCompletedAt[productId] = DateTime.now();
        } else {
          _inFlightProductSyncCount[productId] = remaining;
        }
      }
    });
    _productSyncChains[productId] = next;
    unawaited(next);
  }

  List<MasterCategoryModel> get masterCategories =>
      List.unmodifiable(_masterCategories);

  Map<String, MasterCategoryModel>? _masterCategoryByIdCache;

  void _invalidateMasterCategoryCache() {
    _masterCategoryByIdCache = null;
  }

  /// Busca O(1) de setor por ID (evita varredura linear em cada card da lista)
  MasterCategoryModel getMasterCategoryById(String id) {
    var cache = _masterCategoryByIdCache;
    if (cache == null) {
      cache = {for (final m in _masterCategories) m.id.toLowerCase(): m};
      _masterCategoryByIdCache = cache;
    }
    final key = id.toLowerCase();
    final found = cache[key];
    if (found != null) return found;
    return MasterCategoryModel(
      id: id,
      name: id
          .split('_')
          .map((w) => w.isEmpty ? '' : '${w[0].toUpperCase()}${w.substring(1)}')
          .join(' '),
    );
  }

  /// Cria um Stream que entrega o valor em memória APENAS ao novo assinante (0ms)
  /// sem disparar eventos no StreamController global (evita rebuilds em cascata ao abrir diálogos).
  Stream<T> _streamWithInitial<T>(T Function() getCurrent, Stream<T> broadcast) {
    return Stream<T>.multi((controller) {
      controller.add(getCurrent());
      final sub = broadcast.listen(
        controller.add,
        onError: controller.addError,
      );
      controller.onCancel = sub.cancel;
    });
  }

  List<ProductModel> get currentTrashProducts =>
      List.unmodifiable(_trashProducts);

  Stream<List<ProductModel>> streamTrashProducts() {
    return _streamWithInitial(
      () => List.unmodifiable(_trashProducts),
      _trashStreamController.stream,
    );
  }

  List<StockConflictModel> get activeConflicts =>
      List.unmodifiable(_conflicts);

  Stream<List<StockConflictModel>> streamStockConflicts() {
    return _streamWithInitial(
      () => List.unmodifiable(_conflicts),
      _conflictsStreamController.stream,
    );
  }

  bool _isCacheLoaded = false;
  bool get isCacheLoaded => _isCacheLoaded;

  Future<void> initLocalCache() async {
    try {
      final cachedProducts = await LocalCacheService.instance.loadProducts();
      if (cachedProducts != null && cachedProducts.isNotEmpty) {
        _allProducts = cachedProducts;
        _localProducts = cachedProducts;
        if (!_productsStreamController.isClosed) {
          _productsStreamController.add(List.unmodifiable(_allProducts));
        }
      }

      final cachedCategories = await LocalCacheService.instance.loadCategories();
      if (cachedCategories != null && cachedCategories.isNotEmpty) {
        _localCategories = cachedCategories;
        if (!_categoriesStreamController.isClosed) {
          _categoriesStreamController.add(List.unmodifiable(_localCategories));
        }
      }

      final cachedMasterCats = await LocalCacheService.instance.loadMasterCategories();
      if (cachedMasterCats != null && cachedMasterCats.isNotEmpty) {
        _masterCategories = cachedMasterCats;
        if (!_masterCategoriesStreamController.isClosed) {
          _masterCategoriesStreamController.add(List.unmodifiable(_masterCategories));
        }
      }

      final cachedPins = await LocalCacheService.instance.loadPins();
      if (cachedPins != null && cachedPins.isNotEmpty) {
        _localPins = cachedPins;
        if (!_pinsStreamController.isClosed) {
          _pinsStreamController.add(List.unmodifiable(_localPins));
        }
      }

      final cachedMovements = await LocalCacheService.instance.loadMovements();
      if (cachedMovements != null && cachedMovements.isNotEmpty) {
        _localMovements = cachedMovements;
        if (!_movementsStreamController.isClosed) {
          _movementsStreamController.add(List.unmodifiable(_localMovements));
        }
      }

      final cachedConflicts = await LocalCacheService.instance.loadConflicts();
      if (cachedConflicts.isNotEmpty) {
        _conflicts = cachedConflicts;
        if (!_conflictsStreamController.isClosed) {
          _conflictsStreamController.add(List.unmodifiable(_conflicts));
        }
      }

      final cachedTrash = await LocalCacheService.instance.loadTrash();
      if (cachedTrash != null && cachedTrash.isNotEmpty) {
        _trashProducts = cachedTrash;
        if (!_trashStreamController.isClosed) {
          _trashStreamController.add(List.unmodifiable(_trashProducts));
        }
      }

      final cachedGroups = await LocalCacheService.instance.loadProductGroups();
      if (cachedGroups != null && cachedGroups.isNotEmpty) {
        _productGroups = cachedGroups;
        _invalidateGroupCaches();
        if (!_productGroupsStreamController.isClosed) {
          _productGroupsStreamController.add(List.unmodifiable(_productGroups));
        }
      }

      final cachedGroupItems = await LocalCacheService.instance.loadProductGroupItems();
      if (cachedGroupItems != null && cachedGroupItems.isNotEmpty) {
        _productGroupItems = cachedGroupItems;
        _invalidateGroupCaches();
        if (!_productGroupItemsStreamController.isClosed) {
          _productGroupItemsStreamController.add(List.unmodifiable(_productGroupItems));
        }
      }

      final cachedBomItems = await LocalCacheService.instance.loadProductBomItems();
      if (cachedBomItems != null && cachedBomItems.isNotEmpty) {
        _bomItems = cachedBomItems;
        _invalidateBomCache();
        if (!_bomItemsStreamController.isClosed) {
          _bomItemsStreamController.add(List.unmodifiable(_bomItems));
        }
      }

      final cachedSubstitutes = await LocalCacheService.instance.loadProductSubstitutes();
      if (cachedSubstitutes != null && cachedSubstitutes.isNotEmpty) {
        _productSubstitutes = cachedSubstitutes;
        _invalidateSubstitutesCache();
        if (!_productSubstitutesStreamController.isClosed) {
          _productSubstitutesStreamController.add(List.unmodifiable(_productSubstitutes));
        }
      }

      _isCacheLoaded = true;
      if (!_isLocalMode && _client != null) {
        unawaited(fetchOperatorPins());
        unawaited(fetchProductGroups());
        unawaited(fetchBomItems());
        unawaited(fetchProductSubstitutes());
      }
    } catch (e) {
      debugPrint('Aviso ao inicializar cache local persistente: $e');
    }
  }

  void _initLocalData() {
    _localCategories = List.from(luxprymeDefaultCategories);
    _localProducts = List.from(luxprymeInitialProducts);

    // Carrega dados locais de produtos se o arquivo local_products.json existir na máquina (ignorado no git)
    try {
      final jsonStr = PlatformIo.readLocalFileSync('local_products.json');
      if (jsonStr != null && jsonStr.isNotEmpty) {
        final List list = jsonDecode(jsonStr);
        final catMap = {for (var c in _localCategories) c.id: c.name};
        _localProducts = list.map((item) {
          final map = Map<String, dynamic>.from(item);
          final catIds = (map['category_ids'] as List?)
                  ?.map((e) => e.toString())
                  .toList() ??
              [];
          final catNames = catIds.map((id) => catMap[id] ?? id).toList();
          return ProductModel.fromMap(map, categoryNames: catNames);
        }).toList();
      }
    } catch (e) {
      debugPrint('Aviso ao carregar produtos locais: $e');
    }
    _localPins = [
      OperatorPinModel(
        id: '687fa9ba-ddcd-4b27-9258-6823c6ea0254',
        name: 'Claumir (Gerente Operacional)',
        pin: '2026',
        masterCategory: 'todas',
        isActive: true,
        createdAt: DateTime.now(),
      ),
      OperatorPinModel(
        id: '64abbd58-9a29-4b6f-8c7b-78d882099e2c',
        name: 'Tomas (Supervisor de Eletrônica)',
        pin: '4464',
        masterCategory: 'todas',
        isActive: true,
        createdAt: DateTime.now(),
      ),
      OperatorPinModel(
        id: '5a77a99d-6d9b-4b3b-b97c-18dc76812917',
        name: 'Roberto (Monitor SMD)',
        pin: '1830',
        masterCategory: 'eletronica',
        isActive: true,
        createdAt: DateTime.now(),
      ),
      OperatorPinModel(
        id: '1c6313e1-811d-4006-8b81-63c7ff2027a3',
        name: 'Novachelande (Monitora PTH)',
        pin: '1206',
        masterCategory: 'eletronica',
        isActive: true,
        createdAt: DateTime.now(),
      ),
      OperatorPinModel(
        id: '3ba49c13-7611-40d8-9287-4ba0fef2fd3d',
        name: 'Julia',
        pin: '4512',
        masterCategory: 'eletronica',
        isActive: true,
        createdAt: DateTime.now(),
      ),
    ];
    _localMovements = [];

    _masterCategories = List.from(defaultMasterCategories);
    try {
      final jsonStr = PlatformIo.readLocalFileSync('local_master_categories.json');
      if (jsonStr != null && jsonStr.isNotEmpty) {
        final List list = jsonDecode(jsonStr);
        final custom = list
            .map((e) => MasterCategoryModel.fromMap(Map<String, dynamic>.from(e)))
            .toList();
        for (final c in custom) {
          if (!_masterCategories.any((m) => m.id.toLowerCase() == c.id.toLowerCase())) {
            _masterCategories.add(c);
          }
        }
      }
    } catch (e) {
      debugPrint('Aviso ao carregar categorias mestres locais: $e');
    }

    _notifyLocal();
  }

  void _notifyLocal() {
    if (!_categoriesStreamController.isClosed) {
      _categoriesStreamController.add(List.unmodifiable(_localCategories));
    }
    if (!_productsStreamController.isClosed) {
      _productsStreamController.add(List.unmodifiable(_localProducts));
    }
    if (!_pinsStreamController.isClosed) {
      _pinsStreamController.add(List.unmodifiable(_localPins));
    }
    if (!_movementsStreamController.isClosed) {
      _movementsStreamController.add(List.unmodifiable(_localMovements));
    }
    if (!_masterCategoriesStreamController.isClosed) {
      _masterCategoriesStreamController.add(List.unmodifiable(_masterCategories));
    }
  }

  void setMode({required bool localMode}) {
    _isLocalMode = localMode;
    if (localMode) {
      _notifyLocal();
    } else if (_client != null) {
      unawaited(fetchOperatorPins());
    }
  }

  // ---------------------------------------------------------------------------
  // AUTENTICAÇÃO E CONTROLE DE ACESSO DO ADMINISTRADOR
  // ---------------------------------------------------------------------------

  static const String adminEmail = 'tomibr20@gmail.com';

  String? get currentUserEmail {
    if (_client != null) {
      return _client!.auth.currentUser?.email;
    }
    return null;
  }

  bool get isAdminUser {
    final email = currentUserEmail?.trim().toLowerCase();
    if (email == adminEmail) return true;
    // Permite em modo local puro (sem conexão Supabase) apenas para testes locais
    if (_isLocalMode && email == null) return true;
    return false;
  }

  Future<AuthResponse?> signIn({
    required String email,
    required String password,
  }) async {
    if (_isLocalMode) return null;

    try {
      final response = await _client!.auth.signInWithPassword(
        email: email.trim(),
        password: password,
      );
      return response;
    } catch (e) {
      debugPrint('Erro de autenticação: $e');
      rethrow;
    }
  }

  Future<void> signOut() async {
    if (!_isLocalMode && _client != null) {
      await _client!.auth.signOut();
    }
  }

  // ---------------------------------------------------------------------------
  // CATEGORIAS (LOCAL-FIRST + SINCRONIZAÇÃO EM SEGUNDO PLANO)
  // ---------------------------------------------------------------------------

  RealtimeChannel? _categoriesRealtimeChannel;
  bool _hasInitialCategoriesFetch = false;

  List<CategoryModel> get currentCategories => List.unmodifiable(_localCategories);

  /// Retorna apenas as categorias cadastradas/vinculadas ao setor informado.
  /// Se [sectorId] for 'todas', retorna todas as categorias ordenadas por nome.
  List<CategoryModel> getCategoriesForSector(
    String sectorId, {
    List<CategoryModel>? allCategories,
    List<ProductModel>? products,
    bool? onlyArchived,
  }) {
    final cats = List<CategoryModel>.from(allCategories ?? _localCategories);
    cats.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

    final cleanSector = sectorId.trim().toLowerCase();
    if (cleanSector.isEmpty || cleanSector == 'todas') {
      return cats;
    }

    final sourceProducts = products ?? currentProducts;
    final usedCatIds = <String>{};
    for (final p in sourceProducts) {
      if (onlyArchived != null && p.isArchived != onlyArchived) continue;
      if (p.masterCategories.any((m) => m.toLowerCase() == cleanSector)) {
        usedCatIds.addAll(p.categoryIds);
      }
    }

    return cats.where((cat) {
      if (usedCatIds.contains(cat.id)) return true;
      if (onlyArchived != true &&
          cat.masterCategories.any((m) => m.toLowerCase() == cleanSector)) {
        return true;
      }
      return false;
    }).toList();
  }

  Stream<List<CategoryModel>> streamCategories() {
    if (!_isLocalMode && _client != null) {
      if (!_hasInitialCategoriesFetch) {
        _hasInitialCategoriesFetch = true;
        unawaited(fetchCategories());
      }
      _subscribeCategoriesRealtime();
    }

    return _streamWithInitial(
      () => List.unmodifiable(_localCategories),
      _categoriesStreamController.stream,
    );
  }

  void _subscribeCategoriesRealtime() {
    if (_categoriesRealtimeChannel != null || _client == null) return;

    _categoriesRealtimeChannel = _client!
        .channel('public:categories_live')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: AppConstants.tableCategories,
          callback: (payload) {
            fetchCategories();
          },
        )
        .subscribe();
  }

  Future<List<CategoryModel>> fetchCategories({bool throwOnError = false}) async {
    if (_isLocalMode || _client == null) {
      return List.unmodifiable(_localCategories);
    }

    try {
      final res = await _client!
          .from(AppConstants.tableCategories)
          .select()
          .order('name', ascending: true);

      final remoteList = (res as List)
          .map((e) => CategoryModel.fromMap(e as Map<String, dynamic>))
          .toList();

      // Preserva metadados locais (ex: subcategorias ou setores locais caso o banco não tenha retornado)
      final existingById = {for (final c in _localCategories) c.id: c};
      final merged = remoteList.map((rc) {
        final prev = existingById[rc.id];
        if (prev == null) return rc;
        return rc.copyWith(
          subcategories: rc.subcategories.isNotEmpty ? rc.subcategories : prev.subcategories,
          masterCategories: rc.masterCategories.isNotEmpty ? rc.masterCategories : prev.masterCategories,
        );
      }).toList();

      // Preserva categorias criadas offline ainda não sincronizadas
      for (final localC in _localCategories) {
        if (localC.id.startsWith('cat-') &&
            !merged.any((m) => m.name.trim().toLowerCase() == localC.name.trim().toLowerCase())) {
          merged.add(localC);
        }
      }

      merged.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      _localCategories = merged;
      await LocalCacheService.instance.saveCategories(_localCategories);
      if (!_categoriesStreamController.isClosed) {
        _categoriesStreamController.add(List.unmodifiable(_localCategories));
      }
      return List.unmodifiable(_localCategories);
    } catch (e) {
      debugPrint('Aviso ao carregar categorias do Supabase: $e');
      if (throwOnError) rethrow;
      return List.unmodifiable(_localCategories);
    }
  }

  Future<CategoryModel> createCategory({
    required String name,
    String? description,
    List<String> masterCategories = const [],
  }) async {
    final cleanName = name.trim();
    if (cleanName.isEmpty) {
      throw Exception('Informe o nome da categoria.');
    }
    if (_localCategories.any((c) => c.name.trim().toLowerCase() == cleanName.toLowerCase())) {
      throw Exception('Já existe uma categoria cadastrada com o nome "$cleanName".');
    }

    final cleanSectors = masterCategories
        .map((s) => s.trim().toLowerCase())
        .where((s) => s.isNotEmpty && s != 'todas')
        .toSet()
        .toList();

    final newCat = CategoryModel(
      id: 'cat-${DateTime.now().millisecondsSinceEpoch}',
      name: cleanName,
      description: description?.trim().isEmpty == true ? null : description?.trim(),
      masterCategories: cleanSectors,
      createdAt: DateTime.now(),
    );

    _localCategories.add(newCat);
    _localCategories.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    await LocalCacheService.instance.saveCategories(_localCategories);
    if (!_categoriesStreamController.isClosed) {
      _categoriesStreamController.add(List.unmodifiable(_localCategories));
    }

    if (_isLocalMode || _client == null) {
      _notifyLocal();
      return newCat;
    }

    unawaited(_backgroundSyncCreateCategory(newCat));
    return newCat;
  }

  Future<void> _backgroundSyncCreateCategory(CategoryModel newCat) async {
    if (_client == null || _isLocalMode) return;
    try {
      final supaDesc = newCat.toSupabaseDescription();
      final res = await _client!
          .from(AppConstants.tableCategories)
          .insert({
            'name': newCat.name,
            'description': ?supaDesc,
          })
          .select()
          .maybeSingle();

      if (res != null) {
        final serverCat = CategoryModel.fromMap(res).copyWith(
          masterCategories: newCat.masterCategories,
        );
        final idx = _localCategories.indexWhere((c) => c.id == newCat.id || c.name.toLowerCase() == serverCat.name.toLowerCase());
        if (idx != -1) {
          _localCategories[idx] = serverCat;
        } else {
          _localCategories.add(serverCat);
        }
        _localCategories.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
        await LocalCacheService.instance.saveCategories(_localCategories);
        if (!_categoriesStreamController.isClosed) {
          _categoriesStreamController.add(List.unmodifiable(_localCategories));
        }

        // Reconcilia produtos locais que já usaram o ID temporário da categoria
        if (serverCat.id != newCat.id) {
          bool changedProds = false;
          for (int i = 0; i < _allProducts.length; i++) {
            if (_allProducts[i].categoryIds.contains(newCat.id)) {
              final updatedIds = _allProducts[i]
                  .categoryIds
                  .map((cid) => cid == newCat.id ? serverCat.id : cid)
                  .toList();
              _allProducts[i] = _allProducts[i].copyWith(categoryIds: updatedIds);
              changedProds = true;
            }
          }
          for (int i = 0; i < _localProducts.length; i++) {
            if (_localProducts[i].categoryIds.contains(newCat.id)) {
              final updatedIds = _localProducts[i]
                  .categoryIds
                  .map((cid) => cid == newCat.id ? serverCat.id : cid)
                  .toList();
              _localProducts[i] = _localProducts[i].copyWith(categoryIds: updatedIds);
              changedProds = true;
            }
          }
          if (changedProds) {
            await LocalCacheService.instance.saveProducts(_allProducts.isNotEmpty ? _allProducts : _localProducts);
            if (!_productsStreamController.isClosed) {
              _productsStreamController.add(List.unmodifiable(_allProducts.isNotEmpty ? _allProducts : _localProducts));
            }
          }
        }
      }
    } catch (e) {
      debugPrint('Aviso ao sincronizar criação de categoria em segundo plano: $e');
      await LocalCacheService.instance.queueSyncAction({
        'action_type': 'create_category',
        'category': newCat.toMap(),
      });
    }
  }

  Future<CategoryModel> updateCategory({
    required String id,
    required String name,
    String? description,
    List<String>? masterCategories,
  }) async {
    final cleanName = name.trim();
    if (cleanName.isEmpty) {
      throw Exception('O nome da categoria não pode ser vazio.');
    }

    final idx = _localCategories.indexWhere((c) => c.id == id);
    if (idx == -1) {
      throw Exception('Categoria não encontrada.');
    }

    final duplicate = _localCategories.any(
      (c) => c.id != id && c.name.trim().toLowerCase() == cleanName.toLowerCase(),
    );
    if (duplicate) {
      throw Exception('Já existe outra categoria com o nome "$cleanName".');
    }

    final existing = _localCategories[idx];
    final cleanDesc = description?.trim();
    final updated = existing.copyWith(
      name: cleanName,
      description: cleanDesc,
      clearDescription: cleanDesc == null || cleanDesc.isEmpty,
      masterCategories: masterCategories != null
          ? masterCategories
              .map((s) => s.trim().toLowerCase())
              .where((s) => s.isNotEmpty && s != 'todas')
              .toSet()
              .toList()
          : existing.masterCategories,
    );

    _localCategories[idx] = updated;
    _localCategories.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    await LocalCacheService.instance.saveCategories(_localCategories);
    if (!_categoriesStreamController.isClosed) {
      _categoriesStreamController.add(List.unmodifiable(_localCategories));
    }

    // Atualiza nomes resolvidos nos produtos em memória imediatamente (0ms)
    final catMap = {for (final c in _localCategories) c.id: c.name};
    bool prodsUpdated = false;
    for (int i = 0; i < _allProducts.length; i++) {
      if (_allProducts[i].categoryIds.contains(id)) {
        final names = _allProducts[i]
            .categoryIds
            .map((cid) => catMap[cid])
            .whereType<String>()
            .toList();
        _allProducts[i] = _allProducts[i].copyWith(categoryNames: names);
        prodsUpdated = true;
      }
    }
    for (int i = 0; i < _localProducts.length; i++) {
      if (_localProducts[i].categoryIds.contains(id)) {
        final names = _localProducts[i]
            .categoryIds
            .map((cid) => catMap[cid])
            .whereType<String>()
            .toList();
        _localProducts[i] = _localProducts[i].copyWith(categoryNames: names);
        prodsUpdated = true;
      }
    }
    if (prodsUpdated) {
      await LocalCacheService.instance.saveProducts(_allProducts.isNotEmpty ? _allProducts : _localProducts);
      if (!_productsStreamController.isClosed) {
        _productsStreamController.add(List.unmodifiable(_allProducts.isNotEmpty ? _allProducts : _localProducts));
      }
    }

    if (_isLocalMode || _client == null) {
      _notifyLocal();
      return updated;
    }

    unawaited(_backgroundSyncUpdateCategory(updated));
    return updated;
  }

  Future<void> _backgroundSyncUpdateCategory(CategoryModel updated) async {
    if (_client == null || _isLocalMode) return;
    try {
      await _client!
          .from(AppConstants.tableCategories)
          .update({
            'name': updated.name,
            'description': updated.toSupabaseDescription(),
          })
          .eq('id', updated.id);
    } catch (e) {
      debugPrint('Aviso ao sincronizar atualização de categoria em segundo plano: $e');
      await LocalCacheService.instance.queueSyncAction({
        'action_type': 'update_category',
        'category': updated.toMap(),
      });
    }
  }

  /// Elimina uma categoria mesmo que existam produtos vinculados a ela,
  /// desvinculando automaticamente esses produtos localmente (0ms) e em segundo plano no Supabase.
  Future<int> deleteCategory(String categoryId) async {
    _localCategories.removeWhere((c) => c.id == categoryId);
    await LocalCacheService.instance.saveCategories(_localCategories);
    if (!_categoriesStreamController.isClosed) {
      _categoriesStreamController.add(List.unmodifiable(_localCategories));
    }

    final catMap = {for (final c in _localCategories) c.id: c.name};
    final List<ProductModel> affectedProducts = [];
    final seenIds = <String>{};

    for (int i = 0; i < _allProducts.length; i++) {
      final p = _allProducts[i];
      if (p.categoryIds.contains(categoryId)) {
        final newIds = p.categoryIds.where((cid) => cid != categoryId).toList();
        final newNames = newIds.map((cid) => catMap[cid]).whereType<String>().toList();
        final updatedP = p.copyWith(
          categoryIds: newIds,
          categoryNames: newNames,
          updatedAt: DateTime.now(),
        );
        _allProducts[i] = updatedP;
        if (seenIds.add(updatedP.id)) {
          affectedProducts.add(updatedP);
        }
      }
    }

    for (int i = 0; i < _localProducts.length; i++) {
      final p = _localProducts[i];
      if (p.categoryIds.contains(categoryId)) {
        final newIds = p.categoryIds.where((cid) => cid != categoryId).toList();
        final newNames = newIds.map((cid) => catMap[cid]).whereType<String>().toList();
        final updatedP = p.copyWith(
          categoryIds: newIds,
          categoryNames: newNames,
          updatedAt: DateTime.now(),
        );
        _localProducts[i] = updatedP;
        if (seenIds.add(updatedP.id)) {
          affectedProducts.add(updatedP);
        }
      }
    }

    bool trashChanged = false;
    for (int i = 0; i < _trashProducts.length; i++) {
      final p = _trashProducts[i];
      if (p.categoryIds.contains(categoryId)) {
        final newIds = p.categoryIds.where((cid) => cid != categoryId).toList();
        final newNames = newIds.map((cid) => catMap[cid]).whereType<String>().toList();
        _trashProducts[i] = p.copyWith(categoryIds: newIds, categoryNames: newNames);
        trashChanged = true;
      }
    }
    if (trashChanged) {
      await LocalCacheService.instance.saveTrash(_trashProducts);
      if (!_trashStreamController.isClosed) {
        _trashStreamController.add(List.unmodifiable(_trashProducts));
      }
    }

    if (affectedProducts.isNotEmpty) {
      await LocalCacheService.instance.saveProducts(_allProducts.isNotEmpty ? _allProducts : _localProducts);
      if (!_productsStreamController.isClosed) {
        _productsStreamController.add(List.unmodifiable(_allProducts.isNotEmpty ? _allProducts : _localProducts));
      }
    }

    if (_isLocalMode || _client == null) {
      _notifyLocal();
      return affectedProducts.length;
    }

    unawaited(_backgroundSyncDeleteCategory(categoryId, affectedProducts));
    return affectedProducts.length;
  }

  Future<String?> _getFallbackCategoryUuid() async {
    for (final c in _localCategories) {
      if (ProductModel.uuidRegex.hasMatch(c.id)) {
        return c.id;
      }
    }
    if (_client != null && !_isLocalMode) {
      try {
        final res = await _client!
            .from(AppConstants.tableCategories)
            .select('id')
            .limit(1)
            .maybeSingle();
        if (res != null && res['id'] != null) {
          return res['id'].toString();
        }
      } catch (_) {}
    }
    return null;
  }

  Future<void> _backgroundSyncDeleteCategory(
    String categoryId,
    List<ProductModel> affectedProducts,
  ) async {
    if (_client == null || _isLocalMode) return;
    try {
      for (final prod in affectedProducts) {
        if (!ProductModel.uuidRegex.hasMatch(prod.id)) continue;
        final validCatIds = prod.categoryIds.where((c) => ProductModel.uuidRegex.hasMatch(c)).toList();
        try {
          await _client!
              .from(AppConstants.tableProducts)
              .update({
                'category_ids': validCatIds,
                'category_id': validCatIds.isNotEmpty ? validCatIds.first : null,
              })
              .eq('id', prod.id);
        } catch (e) {
          if (e.toString().contains('23502') || e.toString().contains('category_id')) {
            final fallbackId = await _getFallbackCategoryUuid();
            await _client!
                .from(AppConstants.tableProducts)
                .update({
                  'category_ids': validCatIds,
                  'category_id': ?fallbackId,
                })
                .eq('id', prod.id);
          } else {
            rethrow;
          }
        }
      }

      if (ProductModel.uuidRegex.hasMatch(categoryId)) {
        await _client!
            .from(AppConstants.tableCategories)
            .delete()
            .eq('id', categoryId);
      }
    } catch (e) {
      debugPrint('Aviso ao sincronizar exclusão de categoria em segundo plano: $e');
      await LocalCacheService.instance.queueSyncAction({
        'action_type': 'delete_category',
        'category_id': categoryId,
        'affected_products': affectedProducts.map((p) => {
          'id': p.id,
          'category_ids': p.categoryIds,
        }).toList(),
      });
    }
  }

  /// Troca a categoria de múltiplos produtos selecionados localmente (0ms) e sincroniza em segundo plano com o Supabase.
  /// Quando o produto possui separação de estoque por categoria ([categoryQuantities]),
  /// atualiza também a separação trocando [sourceCategoryId] por [targetCategoryId] (e eventuais vínculos de grupos).
  Future<int> bulkChangeProductsCategory({
    required List<String> productIds,
    required String? sourceCategoryId,
    required String? targetCategoryId,
  }) async {
    if (productIds.isEmpty) return 0;

    final idSet = productIds.toSet();
    final catMap = {for (final c in _localCategories) c.id: c.name};
    final sourceCatName = sourceCategoryId != null ? catMap[sourceCategoryId] : null;
    final List<ProductModel> affectedProducts = [];
    final seenIds = <String>{};

    List<String> computeNewCatIds(List<String> currentIds) {
      final updated = List<String>.from(currentIds);
      if (sourceCategoryId != null && sourceCategoryId.isNotEmpty) {
        updated.removeWhere((cid) => cid == sourceCategoryId);
      } else {
        updated.clear();
      }
      if (targetCategoryId != null &&
          targetCategoryId.isNotEmpty &&
          !updated.contains(targetCategoryId)) {
        updated.add(targetCategoryId);
      }
      return updated;
    }

    ProductModel applyCategorySwap(ProductModel p) {
      final newIds = computeNewCatIds(p.categoryIds);
      final newNames = newIds.map((cid) => catMap[cid]).whereType<String>().toList();
      final newCatQuantities = ProductModel.remapCategoryQuantities(
        current: p.categoryQuantities,
        sourceCategoryId: sourceCategoryId,
        targetCategoryId: targetCategoryId,
        sourceCategoryName: sourceCatName,
      );
      return p.copyWith(
        categoryIds: newIds,
        categoryNames: newNames,
        categoryQuantities: newCatQuantities,
        updatedAt: DateTime.now(),
      );
    }

    for (int i = 0; i < _allProducts.length; i++) {
      final p = _allProducts[i];
      if (idSet.contains(p.id)) {
        final updatedP = applyCategorySwap(p);
        _allProducts[i] = updatedP;
        if (seenIds.add(updatedP.id)) {
          affectedProducts.add(updatedP);
        }
      }
    }

    for (int i = 0; i < _localProducts.length; i++) {
      final p = _localProducts[i];
      if (idSet.contains(p.id)) {
        final updatedP = applyCategorySwap(p);
        _localProducts[i] = updatedP;
        if (seenIds.add(updatedP.id)) {
          affectedProducts.add(updatedP);
        }
      }
    }

    // Atualiza também vínculos de grupos ligados especificamente à categoria antiga (sourceCategoryId -> targetCategoryId)
    final affectedGroupIds = <String>{};
    if (sourceCategoryId != null && sourceCategoryId.isNotEmpty) {
      final hasTarget = targetCategoryId != null && targetCategoryId.isNotEmpty;
      final existingTargetKeys = <String>{
        for (final link in _productGroupItems)
          if (idSet.contains(link.productId))
            '${link.groupId}|${link.uniqueLinkKey}',
      };
      final nextGroupItems = <ProductGroupItemModel>[];
      for (final link in _productGroupItems) {
        if (idSet.contains(link.productId) &&
            ProductGroupItemModel.normalizeCategoryKey(link.categoryKey) == sourceCategoryId) {
          affectedGroupIds.add(link.groupId);
          final remapped = hasTarget
              ? link.copyWith(categoryKey: targetCategoryId)
              : link.copyWith(clearCategoryKey: true);
          final dedupeKey = '${remapped.groupId}|${remapped.uniqueLinkKey}';
          if (!existingTargetKeys.contains(dedupeKey)) {
            existingTargetKeys.add(dedupeKey);
            nextGroupItems.add(remapped);
          }
        } else {
          nextGroupItems.add(link);
        }
      }
      if (affectedGroupIds.isNotEmpty) {
        _productGroupItems = nextGroupItems;
        _invalidateGroupCaches();
        await LocalCacheService.instance.saveProductGroupItems(_productGroupItems);
        _emitGroupStreams();
      }
    }

    if (affectedProducts.isNotEmpty) {
      await LocalCacheService.instance.saveProducts(
        _allProducts.isNotEmpty ? _allProducts : _localProducts,
      );
      if (!_productsStreamController.isClosed) {
        _productsStreamController.add(
          List.unmodifiable(_allProducts.isNotEmpty ? _allProducts : _localProducts),
        );
      }
    }

    if (_isLocalMode || _client == null) {
      _notifyLocal();
      return affectedProducts.length;
    }

    for (final prod in affectedProducts) {
      unawaited(_backgroundSyncUpdateProduct(prod));
    }
    for (final gid in affectedGroupIds) {
      if (!ProductModel.uuidRegex.hasMatch(gid)) continue;
      final grpItems = _productGroupItems
          .where((l) => l.groupId == gid)
          .toList()
        ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
      unawaited(_syncGroupItemsToSupabase(gid, grpItems));
    }
    return affectedProducts.length;
  }

  // ---------------------------------------------------------------------------
  // CATEGORIAS MESTRES INDUSTRIAIS (SETORES: ELETRÔNICA, PRODUÇÃO, ETC.)
  // ---------------------------------------------------------------------------

  RealtimeChannel? _masterCategoriesRealtimeChannel;
  bool _hasInitialMasterCategoriesFetch = false;

  Stream<List<MasterCategoryModel>> streamMasterCategories() {
    if (!_isLocalMode && _client != null) {
      if (!_hasInitialMasterCategoriesFetch) {
        _hasInitialMasterCategoriesFetch = true;
        unawaited(fetchMasterCategories());
      }
      _subscribeMasterCategoriesRealtime();
    }

    return _streamWithInitial(
      () => List.unmodifiable(_masterCategories),
      _masterCategoriesStreamController.stream,
    );
  }

  Future<List<MasterCategoryModel>> fetchMasterCategories({bool throwOnError = false}) async {
    if (_isLocalMode || _client == null) {
      return List.unmodifiable(_masterCategories);
    }

    try {
      final res = await _client!
          .from(AppConstants.tableMasterCategories)
          .select()
          .order('name', ascending: true);

      final items = (res as List)
          .map((e) => MasterCategoryModel.fromMap(e as Map<String, dynamic>))
          .toList();

      if (items.isNotEmpty) {
        final merged = List<MasterCategoryModel>.from(defaultMasterCategories);
        for (final item in items) {
          final idx = merged.indexWhere((m) => m.id.toLowerCase() == item.id.toLowerCase());
          if (idx != -1) {
            merged[idx] = item;
          } else {
            merged.add(item);
          }
        }
        _masterCategories = merged;
        _invalidateMasterCategoryCache();
      }
      if (!_masterCategoriesStreamController.isClosed) {
        _masterCategoriesStreamController.add(List.unmodifiable(_masterCategories));
      }
      _saveMasterCategoriesLocal();
      return _masterCategories;
    } catch (e) {
      debugPrint('Aviso ao carregar master_categories do Supabase: $e');
      if (throwOnError) rethrow;
      return _masterCategories;
    }
  }

  void _subscribeMasterCategoriesRealtime() {
    if (_masterCategoriesRealtimeChannel != null || _client == null) return;

    _masterCategoriesRealtimeChannel = _client!
        .channel('public:master_categories_live')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: AppConstants.tableMasterCategories,
          callback: (payload) {
            fetchMasterCategories();
          },
        )
        .subscribe();
  }

  String generateMasterCategorySlug(String text) {
    var s = text.toLowerCase().trim();
    s = s.replaceAll(RegExp(r'[áàãâä]'), 'a');
    s = s.replaceAll(RegExp(r'[éèêë]'), 'e');
    s = s.replaceAll(RegExp(r'[íìîï]'), 'i');
    s = s.replaceAll(RegExp(r'[óòõôö]'), 'o');
    s = s.replaceAll(RegExp(r'[úùûü]'), 'u');
    s = s.replaceAll(RegExp(r'[ç]'), 'c');
    s = s.replaceAll(RegExp(r'[^a-z0-9]+'), '_');
    s = s.replaceAll(RegExp(r'^_+|_+$'), '');
    return s.isEmpty ? 'cat_${DateTime.now().millisecondsSinceEpoch}' : s;
  }

  String getMasterCategoryName(String id) {
    return getMasterCategoryById(id).name;
  }

  Future<MasterCategoryModel> createMasterCategory({
    required String name,
    String? description,
    String? colorHex,
    String? iconName,
    required String masterPin,
  }) async {
    final operator = await validatePin(masterPin);
    if (operator == null) {
      throw Exception('PIN incorreto ou não cadastrado no sistema.');
    }
    if (!operator.isMasterPin) {
      throw Exception(
        'Acesso negado: O PIN informado pertence a "${operator.name}". '
        'Apenas operadores com PIN Mestre (ex: Supervisor Geral) têm autorização para adicionar setores.',
      );
    }

    final cleanName = name.trim();
    if (cleanName.isEmpty) {
      throw Exception('Informe o nome do setor.');
    }

    final id = generateMasterCategorySlug(cleanName);
    if (_masterCategories.any((mc) => mc.id.toLowerCase() == id)) {
      throw Exception('Já existe um setor com o identificador "$id".');
    }

    final newMaster = MasterCategoryModel(
      id: id,
      name: cleanName,
      description: description?.trim().isEmpty == true ? null : description?.trim(),
      colorHex: colorHex,
      iconName: iconName,
      createdAt: DateTime.now(),
      isSystemDefault: false,
    );

    // Atualiza memória e persistência local imediatamente (0ms)
    _masterCategories.add(newMaster);
    _saveMasterCategoriesLocal();
    if (!_masterCategoriesStreamController.isClosed) {
      _masterCategoriesStreamController.add(List.unmodifiable(_masterCategories));
    }

    // Sincronização em segundo plano com o Supabase
    if (!_isLocalMode && _client != null) {
      unawaited(_backgroundSyncUpsertMasterCategory(newMaster));
    }

    return newMaster;
  }

  Future<void> _backgroundSyncUpsertMasterCategory(MasterCategoryModel masterCat) async {
    if (_client == null || _isLocalMode) return;
    try {
      await _client!.from(AppConstants.tableMasterCategories).upsert({
        'id': masterCat.id,
        'name': masterCat.name,
        'description': masterCat.description,
        'color': masterCat.colorHex,
        'icon': masterCat.iconName,
      });
    } catch (e) {
      debugPrint('Aviso ao sincronizar master_category no Supabase em segundo plano: $e');
      await LocalCacheService.instance.queueSyncAction({
        'action_type': 'upsert_master_category',
        'master_category': masterCat.toMap(),
      });
    }
  }

  Future<MasterCategoryModel> updateMasterCategory({
    required String id,
    required String name,
    String? description,
    String? colorHex,
    String? iconName,
    required String masterPin,
  }) async {
    final operator = await validatePin(masterPin);
    if (operator == null) {
      throw Exception('PIN incorreto ou não cadastrado no sistema.');
    }
    if (!operator.isMasterPin) {
      throw Exception(
        'Acesso negado: O PIN informado pertence a "${operator.name}". '
        'Apenas operadores com PIN Mestre têm autorização para modificar setores.',
      );
    }

    final index = _masterCategories.indexWhere((mc) => mc.id.toLowerCase() == id.toLowerCase());
    if (index == -1) {
      throw Exception('Setor "$id" não encontrado.');
    }

    final cleanName = name.trim();
    if (cleanName.isEmpty) {
      throw Exception('O nome do setor não pode ser vazio.');
    }

    final existing = _masterCategories[index];
    final updated = existing.copyWith(
      name: cleanName,
      description: description?.trim().isEmpty == true ? null : description?.trim(),
      colorHex: colorHex ?? existing.colorHex,
      iconName: iconName ?? existing.iconName,
    );

    // Atualiza imediatamente localmente (0ms)
    _masterCategories[index] = updated;
    _saveMasterCategoriesLocal();
    if (!_masterCategoriesStreamController.isClosed) {
      _masterCategoriesStreamController.add(List.unmodifiable(_masterCategories));
    }
    if (!_pinsStreamController.isClosed) {
      _pinsStreamController.add(List.unmodifiable(_localPins));
    }

    // Sincronização em segundo plano com o Supabase
    if (!_isLocalMode && _client != null) {
      unawaited(_backgroundSyncUpsertMasterCategory(updated));
    }

    return updated;
  }

  Future<void> deleteMasterCategory({
    required String id,
    required String masterPin,
  }) async {
    final operator = await validatePin(masterPin);
    if (operator == null) {
      throw Exception('PIN incorreto ou não cadastrado no sistema.');
    }
    if (!operator.isMasterPin) {
      throw Exception(
        'Acesso negado: O PIN informado pertence a "${operator.name}". '
        'Apenas operadores com PIN Mestre têm autorização para excluir setores.',
      );
    }

    final lowerId = id.toLowerCase();
    if (lowerId == 'outros') {
      throw Exception('O setor "Outros" é padrão do sistema e não pode ser excluído.');
    }

    // Desvincula dos produtos que tinham essa categoria mestre, movendo para 'outros' se ficarem sem nenhuma
    for (int i = 0; i < _allProducts.length; i++) {
      final p = _allProducts[i];
      if (p.masterCategories.contains(lowerId)) {
        final newCats = List<String>.from(p.masterCategories)..remove(lowerId);
        if (newCats.isEmpty) newCats.add('outros');
        final updatedP = p.copyWith(masterCategories: newCats);
        _allProducts[i] = updatedP;
        if (!_isLocalMode && _client != null) {
          unawaited(_backgroundSyncUpdateProduct(updatedP));
        }
      }
    }
    for (int i = 0; i < _localProducts.length; i++) {
      final p = _localProducts[i];
      if (p.masterCategories.contains(lowerId)) {
        final newCats = List<String>.from(p.masterCategories)..remove(lowerId);
        if (newCats.isEmpty) newCats.add('outros');
        _localProducts[i] = p.copyWith(masterCategories: newCats);
      }
    }
    await LocalCacheService.instance.saveProducts(_allProducts.isNotEmpty ? _allProducts : _localProducts);
    if (!_productsStreamController.isClosed) {
      _productsStreamController.add(List.unmodifiable(_allProducts.isNotEmpty ? _allProducts : _localProducts));
    }

    // Remove o setor excluído dos PINs vinculados; se ficar sem nenhum setor, migra para 'outros'
    final affectedPins = <OperatorPinModel>[];
    for (int i = 0; i < _localPins.length; i++) {
      final currentPin = _localPins[i];
      if (!currentPin.isMasterPin && currentPin.masterCategories.contains(lowerId)) {
        final remaining = List<String>.from(currentPin.masterCategories)..remove(lowerId);
        if (remaining.isEmpty) remaining.add('outros');
        final updatedPin = currentPin.copyWith(masterCategories: remaining);
        _localPins[i] = updatedPin;
        affectedPins.add(updatedPin);
      }
    }
    if (affectedPins.isNotEmpty) {
      await LocalCacheService.instance.savePins(_localPins);
      if (!_pinsStreamController.isClosed) {
        _pinsStreamController.add(List.unmodifiable(_localPins));
      }
      if (!_isLocalMode && _client != null) {
        for (final updatedPin in affectedPins) {
          unawaited(_backgroundSyncUpdateOperatorPin(updatedPin));
        }
      }
    }

    _masterCategories.removeWhere((mc) => mc.id.toLowerCase() == lowerId);
    _saveMasterCategoriesLocal();
    if (!_masterCategoriesStreamController.isClosed) {
      _masterCategoriesStreamController.add(List.unmodifiable(_masterCategories));
    }

    if (!_isLocalMode && _client != null) {
      unawaited(_backgroundSyncDeleteMasterCategory(id, lowerId));
    }
  }

  Future<void> _backgroundSyncDeleteMasterCategory(String id, String lowerId) async {
    if (_client == null || _isLocalMode) return;
    try {
      await _client!
          .from('operator_pins')
          .update({'master_category': 'outros'})
          .eq('master_category', lowerId);
    } catch (_) {}

    try {
      await _client!.from(AppConstants.tableMasterCategories).delete().eq('id', id);
    } catch (e) {
      debugPrint('Aviso ao remover master_category do Supabase em segundo plano: $e');
      await LocalCacheService.instance.queueSyncAction({
        'action_type': 'delete_master_category',
        'id': id,
        'lower_id': lowerId,
      });
    }
  }

  void _saveMasterCategoriesLocal() {
    _invalidateMasterCategoryCache();
    unawaited(LocalCacheService.instance.saveMasterCategories(_masterCategories));
    try {
      final list = _masterCategories.map((mc) => mc.toMap()).toList();
      PlatformIo.writeLocalFileSync('local_master_categories.json', jsonEncode(list));
    } catch (_) {}
  }

  // ---------------------------------------------------------------------------
  // PRODUTOS
  // ---------------------------------------------------------------------------

  bool _isLoadingProducts = false;
  bool _hasInitialProductsFetch = false;
  List<ProductModel> _allProducts = [];
  List<ProductModel> get currentProducts =>
      List.unmodifiable(_isLocalMode || _client == null ? _localProducts : (_allProducts.isNotEmpty ? _allProducts : _localProducts));

  List<ProductModel> get activeProducts =>
      currentProducts.where((p) => !p.isArchived).toList();

  List<ProductModel> get archivedProducts =>
      currentProducts.where((p) => p.isArchived).toList();

  RealtimeChannel? _productsRealtimeChannel;

  Stream<List<ProductModel>> streamProducts() {
    if (!_isLocalMode && _client != null) {
      if (!_hasInitialProductsFetch) {
        _hasInitialProductsFetch = true;
        unawaited(fetchProducts());
      }
      _subscribeProductsRealtime();
    }

    return _streamWithInitial(
      () => currentProducts,
      _productsStreamController.stream,
    );
  }

  bool _isFlushingQueue = false;

  Future<void> _flushPendingSyncQueue({bool rethrowOnError = false}) async {
    if (_isFlushingQueue || _isLocalMode || _client == null) return;
    _isFlushingQueue = true;
    try {
      final queue = await LocalCacheService.instance.loadPendingSyncActions();
      if (queue.isEmpty) return;

      debugPrint('Sincronizando ${queue.length} ações pendentes da fila offline...');
      final List<Map<String, dynamic>> failedActions = [];
      Object? lastError;

      for (final action in queue) {
        final type = action['action_type']?.toString();
        try {
          switch (type) {
            case 'quick_adjust':
              final productId = action['product_id']?.toString();
              final newQty = (action['new_quantity'] as num?)?.toDouble();
              final mCats = (action['master_categories'] as List?)
                  ?.map((e) => e.toString())
                  .toList();
              if (productId != null && newQty != null) {
                await _client!
                    .from(AppConstants.tableProducts)
                    .update({
                      'quantity': newQty.round(),
                      'master_categories': ?mCats,
                    })
                    .eq('id', productId);
              }
              if (action['movement'] != null) {
                final mov = StockMovementModel.fromMap(Map<String, dynamic>.from(action['movement']));
                await _recordMovement(mov);
              }
              break;

            case 'checkout_cart':
              final List items = action['items'] as List? ?? [];
              for (final it in items) {
                final itMap = Map<String, dynamic>.from(it);
                final pId = itMap['product_id']?.toString();
                final nQty = (itMap['new_quantity'] as num?)?.toDouble();
                final mCats = (itMap['master_categories'] as List?)
                    ?.map((e) => e.toString())
                    .toList();
                if (pId != null && nQty != null) {
                  await _client!
                      .from(AppConstants.tableProducts)
                      .update({
                        'quantity': nQty.round(),
                        'master_categories': ?mCats,
                      })
                      .eq('id', pId);
                }
              }
              final List movements = action['movements'] as List? ?? [];
              for (final m in movements) {
                final mov = StockMovementModel.fromMap(Map<String, dynamic>.from(m));
                await _recordMovement(mov);
              }
              break;

            case 'create_product':
              final productMap = Map<String, dynamic>.from(action['product']);
              final prod = ProductModel.fromMap(productMap);
              final cPayload = prod.toMap(forDatabaseInsert: true);
              try {
                await _client!.from(AppConstants.tableProducts).insert(cPayload);
              } catch (e) {
                if (e.toString().contains('23502') || e.toString().contains('category_id')) {
                  final fallbackId = await _getFallbackCategoryUuid();
                  if (fallbackId != null) {
                    cPayload['category_id'] = fallbackId;
                    cPayload['category_ids'] ??= <String>[];
                  }
                  await _client!.from(AppConstants.tableProducts).insert(cPayload);
                } else {
                  rethrow;
                }
              }
              break;

            case 'update_product':
              final productMap = Map<String, dynamic>.from(action['product']);
              final prod = ProductModel.fromMap(productMap);
              if (ProductModel.uuidRegex.hasMatch(prod.id)) {
                final uPayload = prod.toMap(forSupabase: true);
                try {
                  await _client!
                      .from(AppConstants.tableProducts)
                      .update(uPayload)
                      .eq('id', prod.id);
                } catch (e) {
                  if (e.toString().contains('23502') || e.toString().contains('category_id')) {
                    uPayload.remove('category_id');
                    await _client!
                        .from(AppConstants.tableProducts)
                        .update(uPayload)
                        .eq('id', prod.id);
                  } else {
                    rethrow;
                  }
                }
              }
              break;

            case 'delete_product':
              final pId = action['product_id']?.toString();
              if (pId != null && ProductModel.uuidRegex.hasMatch(pId)) {
                await _client!.from(AppConstants.tableProducts).delete().eq('id', pId);
              }
              break;

            case 'restore_product':
              final productMap = Map<String, dynamic>.from(action['product']);
              final prod = ProductModel.fromMap(productMap);
              final rPayload = prod.toMap(forSupabase: true);
              if (ProductModel.uuidRegex.hasMatch(prod.id)) {
                rPayload['id'] = prod.id;
              }
              try {
                await _client!.from(AppConstants.tableProducts).upsert(rPayload);
              } catch (e) {
                if (e.toString().contains('23502') || e.toString().contains('category_id')) {
                  final fallbackId = await _getFallbackCategoryUuid();
                  if (fallbackId != null) {
                    rPayload['category_id'] = fallbackId;
                  }
                  await _client!.from(AppConstants.tableProducts).upsert(rPayload);
                } else {
                  rethrow;
                }
              }
              break;

            case 'bulk_add_master_cat':
            case 'bulk_remove_master_cat':
            case 'move_master_cat':
              final pId = action['product_id']?.toString();
              final mCats = (action['master_categories'] as List?)?.map((e) => e.toString()).toList();
              if (pId != null && mCats != null && ProductModel.uuidRegex.hasMatch(pId)) {
                await _client!
                    .from(AppConstants.tableProducts)
                    .update({'master_categories': mCats})
                    .eq('id', pId);
              }
              break;

            case 'resolve_conflict':
              final pId = action['product_id']?.toString();
              final qty = (action['quantity'] as num?)?.toDouble();
              final mCats = (action['master_categories'] as List?)
                  ?.map((e) => e.toString())
                  .toList();
              if (pId != null && qty != null && ProductModel.uuidRegex.hasMatch(pId)) {
                await _client!
                    .from(AppConstants.tableProducts)
                    .update({
                      'quantity': qty.round(),
                      'master_categories': ?mCats,
                    })
                    .eq('id', pId);
              }
              if (action['movement'] != null) {
                final mov = StockMovementModel.fromMap(Map<String, dynamic>.from(action['movement']));
                await _recordMovement(mov);
              }
              break;

            case 'create_category':
              final catMap = Map<String, dynamic>.from(action['category']);
              final cat = CategoryModel.fromMap(catMap);
              final supaDesc = cat.toSupabaseDescription();
              await _client!.from(AppConstants.tableCategories).insert({
                'name': cat.name,
                'description': ?supaDesc,
              });
              break;

            case 'update_category':
              final catMap = Map<String, dynamic>.from(action['category']);
              final cat = CategoryModel.fromMap(catMap);
              if (ProductModel.uuidRegex.hasMatch(cat.id)) {
                await _client!.from(AppConstants.tableCategories).update({
                  'name': cat.name,
                  'description': cat.toSupabaseDescription(),
                }).eq('id', cat.id);
              }
              break;

            case 'delete_category':
              final catId = action['category_id']?.toString();
              final List affected = action['affected_products'] as List? ?? [];
              for (final item in affected) {
                final m = Map<String, dynamic>.from(item);
                final pId = m['id']?.toString();
                if (pId != null && ProductModel.uuidRegex.hasMatch(pId)) {
                  final cIds = (m['category_ids'] as List? ?? [])
                      .map((e) => e.toString())
                      .where((c) => ProductModel.uuidRegex.hasMatch(c))
                      .toList();
                  try {
                    await _client!.from(AppConstants.tableProducts).update({
                      'category_ids': cIds,
                      'category_id': cIds.isNotEmpty ? cIds.first : null,
                    }).eq('id', pId);
                  } catch (e) {
                    if (e.toString().contains('23502') || e.toString().contains('category_id')) {
                      final fallbackId = await _getFallbackCategoryUuid();
                      await _client!.from(AppConstants.tableProducts).update({
                        'category_ids': cIds,
                        'category_id': ?fallbackId,
                      }).eq('id', pId);
                    } else {
                      rethrow;
                    }
                  }
                }
              }
              if (catId != null && ProductModel.uuidRegex.hasMatch(catId)) {
                await _client!.from(AppConstants.tableCategories).delete().eq('id', catId);
              }
              break;

            case 'upsert_master_category':
              final mcMap = Map<String, dynamic>.from(action['master_category']);
              final mc = MasterCategoryModel.fromMap(mcMap);
              await _client!.from(AppConstants.tableMasterCategories).upsert({
                'id': mc.id,
                'name': mc.name,
                'description': mc.description,
                'color': mc.colorHex,
                'icon': mc.iconName,
              });
              break;

            case 'delete_master_category':
              final mcId = action['id']?.toString();
              final lowerId = action['lower_id']?.toString();
              if (lowerId != null) {
                try {
                  await _client!
                      .from('operator_pins')
                      .update({'master_category': 'outros'})
                      .eq('master_category', lowerId);
                } catch (_) {}
              }
              if (mcId != null) {
                await _client!.from(AppConstants.tableMasterCategories).delete().eq('id', mcId);
              }
              break;

            case 'create_operator_pin':
              final pinMap = Map<String, dynamic>.from(action['pin']);
              await _client!.from('operator_pins').upsert({
                'name': pinMap['name'],
                'pin': pinMap['pin'],
                'master_category': pinMap['master_category'],
                'is_active': true,
              }, onConflict: 'pin');
              break;

            case 'update_operator_pin':
              final pinMap = Map<String, dynamic>.from(action['pin']);
              final pId = pinMap['id']?.toString();
              if (pId != null && ProductModel.uuidRegex.hasMatch(pId)) {
                await _client!.from('operator_pins').update({
                  'name': pinMap['name'],
                  'pin': pinMap['pin'],
                  'master_category': pinMap['master_category'],
                }).eq('id', pId);
              }
              break;

            case 'delete_operator_pin':
              final pId = action['id']?.toString();
              if (pId != null && ProductModel.uuidRegex.hasMatch(pId)) {
                await _client!.from('operator_pins').delete().eq('id', pId);
              }
              break;
          }
        } catch (itemErr) {
          debugPrint('Aviso ao sincronizar item da fila offline ($type): $itemErr');
          lastError = itemErr;
          failedActions.add(action);
        }
      }

      if (failedActions.isEmpty) {
        await LocalCacheService.instance.clearPendingSyncActions();
        debugPrint('Fila offline descarregada com sucesso.');
      } else {
        await LocalCacheService.instance.savePendingSyncActions(failedActions);
        if (rethrowOnError && lastError != null) {
          throw Exception('Falha de rede ao enviar ${failedActions.length} alteração(ões) pendente(s): $lastError');
        }
      }
    } catch (e) {
      debugPrint('Aviso ao descarregar fila offline: $e');
      if (rethrowOnError) rethrow;
    } finally {
      _isFlushingQueue = false;
    }
  }

  /// Sincronização completa e garantida com o Supabase (descarrega fila local e atualiza todas as tabelas).
  /// Lança exceção caso não haja conexão, evitando avisos falsos de sucesso.
  Future<void> syncAllWithSupabase() async {
    if (_isLocalMode || _client == null) {
      throw Exception('Aplicativo em modo offline/local sem conexão com o Supabase.');
    }

    // 1. Aguarda caso já haja um carregamento em andamento para não retornar cache antigo
    int waitCycles = 0;
    while (_isLoadingProducts && waitCycles < 30) {
      await Future.delayed(const Duration(milliseconds: 100));
      waitCycles++;
    }

    // 2. Descarrega fila local pendente primeiro para não sobrescrever edições locais
    await _flushPendingSyncQueue(rethrowOnError: true);

    // 3. Baixa categorias, setores, grupos, insumos (BOM) e PINs atualizados do servidor
    await Future.wait([
      fetchCategories(throwOnError: true),
      fetchMasterCategories(throwOnError: true),
      fetchOperatorPins(),
      fetchProductGroups(),
      fetchBomItems(),
      fetchProductSubstitutes(),
    ]);

    // 4. Baixa o catálogo completo de produtos (ativos e arquivados) com validação real de erro
    await _executeProductsFetch(throwOnError: true);

    // 5. Atualiza movimentações em segundo plano
    unawaited(fetchMovements());
  }

  Future<List<ProductModel>> fetchProducts({bool forceRefresh = false}) async {
    if (_isLocalMode || _client == null) {
      return _allProducts.isNotEmpty ? _allProducts : _localProducts;
    }

    // Se já temos produtos no catálogo local e não é atualização forçada, retorna imediatamente
    // e executa a sincronização em segundo plano para não congelar o app
    if (_allProducts.isNotEmpty && !forceRefresh) {
      scheduleMicrotask(() async {
        try {
          await _executeProductsFetch();
        } catch (e) {
          debugPrint('Sincronização em segundo plano com Supabase: $e');
        }
      });
      return _allProducts;
    }

    return _executeProductsFetch(throwOnError: forceRefresh);
  }

  Future<List<ProductModel>> _executeProductsFetch({bool throwOnError = false}) async {
    if (_isLoadingProducts) return _allProducts;
    _isLoadingProducts = true;

    try {
      // 1. Descarrega qualquer alteração offline pendente
      await _flushPendingSyncQueue(rethrowOnError: throwOnError);

      // 2. Baixa catálogo completo do Supabase superando o limite de 1000
      final List<ProductModel> loaded = [];
      int from = 0;
      const int pageSize = 1000;

      while (true) {
        final res = await _client!
            .from(AppConstants.tableProducts)
            .select()
            .order('name', ascending: true)
            .range(from, from + pageSize - 1);

        final items = (res as List)
            .map((e) => ProductModel.fromMap(e as Map<String, dynamic>))
            .toList();

        loaded.addAll(items);
        if (items.length < pageSize) break;
        from += pageSize;
      }

      // Preserva quaisquer produtos recém-criados localmente ou pendentes de sincronização
      for (final localP in _allProducts) {
        if (localP.id.startsWith('prod-') &&
            !loaded.any((p) => p.name.trim().toLowerCase() == localP.name.trim().toLowerCase())) {
          loaded.insert(0, localP);
        }
      }

      // Garante que produtos que estão na lixeira não reapareçam no estoque ativo
      loaded.removeWhere((p) => _trashProducts.any((t) => t.id == p.id));

      // Preserva produtos com sincronização local em andamento para não sobrescrever cliques recentes
      for (int i = 0; i < loaded.length; i++) {
        final remoteP = loaded[i];
        if (_shouldIgnoreRemoteProductUpdate(remoteP.id, remoteP)) {
          final localP = getProductById(remoteP.id);
          if (localP != null) {
            loaded[i] = localP;
          }
        }
      }

      _allProducts = loaded;
      _localProducts = loaded;

      // 3. Salva no cache local em segundo plano sem travar a UI
      LocalCacheService.instance.scheduleSaveProducts(_allProducts);

      // 4. Detecção de Conflitos: Verifica produtos com saldo negativo
      _detectAndHandleStockConflicts();

      if (!_productsStreamController.isClosed) {
        _productsStreamController.add(List.unmodifiable(_allProducts));
      }
      return _allProducts;
    } catch (e) {
      debugPrint('Aviso ao baixar catálogo do Supabase (mantendo cache local): $e');
      // Se falhou por falta de internet, carrega do cache local se ainda não o tiver
      if (_allProducts.isEmpty) {
        final cached = await LocalCacheService.instance.loadProducts();
        if (cached != null && cached.isNotEmpty) {
          _allProducts = cached;
          _localProducts = cached;
          _detectAndHandleStockConflicts();
          if (!_productsStreamController.isClosed) {
            _productsStreamController.add(List.unmodifiable(_allProducts));
          }
        }
      }
      if (throwOnError) rethrow;
      return _allProducts;
    } finally {
      _isLoadingProducts = false;
    }
  }

  void _detectAndHandleStockConflicts() {
    final List<StockConflictModel> detected = [];
    for (final p in _allProducts) {
      if (p.quantity < 0) {
        detected.add(StockConflictModel(
          id: 'conflict-${p.id}',
          productId: p.id,
          productName: p.name,
          productCode: p.code,
          internalCode: p.internalCode,
          currentQuantity: p.quantity,
          deficitAmount: -p.quantity,
          reason: 'Saldo negativo detectado após saídas simultâneas registradas em múltiplos dispositivos.',
          detectedAt: DateTime.now(),
        ));
      }
    }
    _conflicts = detected;
    LocalCacheService.instance.saveConflicts(_conflicts);
    if (!_conflictsStreamController.isClosed) {
      _conflictsStreamController.add(List.unmodifiable(_conflicts));
    }
  }

  // ---------------------------------------------------------------------------
  // RESOLUÇÃO DE CONFLITOS DE ESTOQUE (SALDO NEGATIVO)
  // ---------------------------------------------------------------------------

  Future<void> resolveConflictSetStock({
    required String conflictId,
    required String productId,
    required num newQuantity,
    required String masterPin,
    String? note,
  }) async {
    final operator = await validatePin(masterPin);
    if (operator == null) {
      throw Exception('PIN incorreto ou não cadastrado.');
    }
    if (!operator.isMasterPin) {
      throw Exception('Apenas operadores com PIN Mestre têm autorização para resolver conflitos de estoque.');
    }
    if (newQuantity < 0) {
      throw Exception('A nova quantidade informada não pode ser negativa.');
    }

    final double cleanNewQty = ((newQuantity.toDouble()) * 1000).roundToDouble() / 1000;
    final pIdx = _allProducts.indexWhere((p) => p.id == productId);
    ProductModel? product;
    ProductModel? updatedProduct;
    double oldQty = 0;
    if (pIdx != -1) {
      product = _allProducts[pIdx];
      oldQty = product.quantity;
      updatedProduct = product.copyWith(
        quantity: cleanNewQty,
        updatedAt: DateTime.now(),
      );
      _allProducts[pIdx] = updatedProduct;
      final lIdx = _localProducts.indexWhere((p) => p.id == productId);
      if (lIdx != -1) {
        _localProducts[lIdx] = updatedProduct;
      }
      if (!_productsStreamController.isClosed) {
        _productsStreamController.add(List.unmodifiable(_allProducts));
      }
      await LocalCacheService.instance.saveProducts(_allProducts);
    }

    final unitSym = product?.unitSymbol ?? 'un';
    final formattedNew = ProductModel.formatQuantity(cleanNewQty);
    final movement = StockMovementModel(
      id: 'mov-resolve-${DateTime.now().microsecondsSinceEpoch}',
      productId: productId,
      productName: product?.name ?? 'Item Conflito',
      productCode: product?.code,
      internalCode: product?.internalCode,
      manufacturerCode: product?.manufacturerCode,
      categoryNames: product?.categoryNames ?? [],
      delta: ((cleanNewQty - oldQty) * 1000).roundToDouble() / 1000,
      previousQuantity: oldQty,
      newQuantity: cleanNewQty,
      type: 'CONFLICT_RESOLUTION_SET',
      operatorName: operator.name,
      pinUsed: '****',
      notes: note ?? 'Resolução de Conflito: Saldo real ajustado para $formattedNew $unitSym.',
      createdAt: DateTime.now(),
    );

    await _recordMovement(movement);

    _conflicts.removeWhere((c) => c.id == conflictId || c.productId == productId);
    await LocalCacheService.instance.saveConflicts(_conflicts);
    if (!_conflictsStreamController.isClosed) {
      _conflictsStreamController.add(List.unmodifiable(_conflicts));
    }

    if (!_isLocalMode && _client != null) {
      final serializedMCats = updatedProduct != null
          ? List<String>.from(updatedProduct.toMap(forSupabase: true)['master_categories'] as List)
          : null;
      unawaited(_backgroundSyncResolveConflict(productId, cleanNewQty, serializedMCats, movement));
    }
  }

  Future<void> _backgroundSyncResolveConflict(
    String productId,
    double newQuantity,
    List<String>? serializedMasterCategories,
    StockMovementModel movement,
  ) async {
    if (_client == null || _isLocalMode) return;
    try {
      await _client!
          .from(AppConstants.tableProducts)
          .update({
            'quantity': newQuantity.round(),
            'master_categories': ?serializedMasterCategories,
          })
          .eq('id', productId);
    } catch (e) {
      await LocalCacheService.instance.queueSyncAction({
        'action_type': 'resolve_conflict',
        'product_id': productId,
        'quantity': newQuantity,
        'master_categories': ?serializedMasterCategories,
        'movement': movement.toMap(),
      });
    }
  }

  Future<void> resolveConflictRevertDeficit({
    required String conflictId,
    required String productId,
    required num deficitAmount,
    required String masterPin,
  }) async {
    final formattedDeficit = ProductModel.formatQuantity(deficitAmount);
    return resolveConflictSetStock(
      conflictId: conflictId,
      productId: productId,
      newQuantity: 0,
      masterPin: masterPin,
      note: 'Resolução de Conflito: Estorno do déficit de $formattedDeficit un (saldo redefinido para 0 un).',
    );
  }

  Future<void> dismissConflict(String conflictId) async {
    _conflicts.removeWhere((c) => c.id == conflictId);
    await LocalCacheService.instance.saveConflicts(_conflicts);
    if (!_conflictsStreamController.isClosed) {
      _conflictsStreamController.add(List.unmodifiable(_conflicts));
    }
  }

  void _subscribeProductsRealtime() {
    if (_productsRealtimeChannel != null || _client == null) return;

    _productsRealtimeChannel = _client!
        .channel('public:products_live')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: AppConstants.tableProducts,
          callback: (payload) {
            final record = payload.newRecord;
            final oldRecord = payload.oldRecord;

            if (payload.eventType == PostgresChangeEvent.insert && record.isNotEmpty) {
              final newP = ProductModel.fromMap(record);
              _allProducts.removeWhere((p) =>
                  p.id == newP.id ||
                  (p.id.startsWith('prod-') &&
                      p.name.trim().toLowerCase() == newP.name.trim().toLowerCase()));
              _allProducts.insert(0, newP);
              _allProducts.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
              if (!_productsStreamController.isClosed) {
                _productsStreamController.add(List.unmodifiable(_allProducts));
              }
            } else if (payload.eventType == PostgresChangeEvent.update && record.isNotEmpty) {
              final updatedP = ProductModel.fromMap(record);
              // Ignora ecos atrasados do Realtime enquanto há ajustes locais em andamento
              if (_shouldIgnoreRemoteProductUpdate(updatedP.id, updatedP)) {
                return;
              }
              final idx = _allProducts.indexWhere((p) => p.id == updatedP.id);
              if (idx != -1) {
                _allProducts[idx] = updatedP;
              } else {
                _allProducts.add(updatedP);
              }
              final localIdx = _localProducts.indexWhere((p) => p.id == updatedP.id);
              if (localIdx != -1) {
                _localProducts[localIdx] = updatedP;
              }
              if (!_productsStreamController.isClosed) {
                _productsStreamController.add(List.unmodifiable(_allProducts));
              }
            } else if (payload.eventType == PostgresChangeEvent.delete && oldRecord.isNotEmpty) {
              final delId = oldRecord['id']?.toString();
              if (delId != null) {
                _allProducts.removeWhere((p) => p.id == delId);
                if (!_productsStreamController.isClosed) {
                  _productsStreamController.add(List.unmodifiable(_allProducts));
                }
              }
            }
          },
        )
        .subscribe();
  }

  Future<void> createProduct(ProductModel product, {String? pin}) async {
    if (product.quantity < 0) {
      throw Exception('A quantidade inicial não pode ser negativa.');
    }

    String operatorName = 'Operador (Sem PIN)';
    if (pin != null && pin.isNotEmpty) {
      final op = await validatePin(pin);
      if (op == null) throw Exception('PIN inválido ou não autorizado.');
      if (!op.canModify(product)) {
        throw Exception(
          'Acesso negado: O PIN "${op.name}" (${op.masterCategoryLabel}) '
          'não possui autorização para cadastrar produtos neste setor.',
        );
      }
      operatorName = op.name;
    }

    final tempId = product.id.isNotEmpty
        ? product.id
        : 'prod-${DateTime.now().millisecondsSinceEpoch}';

    final newProduct = product.copyWith(
      id: tempId,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );

    _allProducts.removeWhere((p) => p.id == newProduct.id);
    _allProducts.insert(0, newProduct);
    _allProducts.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

    _localProducts.removeWhere((p) => p.id == newProduct.id);
    _localProducts.insert(0, newProduct);
    _localProducts.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

    if (!_productsStreamController.isClosed) {
      _productsStreamController.add(List.unmodifiable(_allProducts));
    }
    LocalCacheService.instance.scheduleSaveProducts(_allProducts);

    StockMovementModel? initialMovement;
    if (newProduct.quantity > 0) {
      initialMovement = StockMovementModel(
        id: 'mov-${DateTime.now().microsecondsSinceEpoch}',
        productId: newProduct.id,
        productName: newProduct.name,
        productCode: newProduct.code,
        internalCode: newProduct.internalCode,
        manufacturerCode: newProduct.manufacturerCode,
        categoryNames: newProduct.categoryNames ?? [],
        delta: newProduct.quantity,
        previousQuantity: 0,
        newQuantity: newProduct.quantity,
        type: 'PRODUCT_CREATE',
        operatorName: operatorName,
        pinUsed: pin != null && pin.isNotEmpty ? '****' : null,
        createdAt: DateTime.now(),
      );
      await _recordMovement(initialMovement);
    }

    if (_isLocalMode || _client == null) {
      _notifyLocal();
      return;
    }

    // Dispara a sincronização com o Supabase em segundo plano sem travar a interface
    unawaited(_backgroundSyncCreateProduct(newProduct, initialMovement, operatorName, pin));
  }

  Future<void> _backgroundSyncCreateProduct(
    ProductModel newProduct,
    StockMovementModel? initialMovement,
    String operatorName,
    String? pin,
  ) async {
    if (_client == null || _isLocalMode) return;

    final payload = newProduct.toMap(forDatabaseInsert: true);
    ProductModel savedProduct = newProduct;
    bool inserted = false;

    try {
      final res = await _client!
          .from(AppConstants.tableProducts)
          .insert(payload)
          .select()
          .maybeSingle();

      if (res != null) {
        savedProduct = ProductModel.fromMap(res, categoryNames: newProduct.categoryNames);
        inserted = true;
      }
    } catch (e) {
      debugPrint('Aviso ao inserir produto no Supabase em segundo plano (tentando fallback): $e');
      if (e.toString().contains('category_quantities')) {
        payload.remove('category_quantities');
        try {
          final resCq = await _client!
              .from(AppConstants.tableProducts)
              .insert(payload)
              .select()
              .maybeSingle();
          if (resCq != null) {
            savedProduct = ProductModel.fromMap(resCq, categoryNames: newProduct.categoryNames);
            inserted = true;
          }
        } catch (_) {}
      }
      if (inserted) {
        // já inserido no fallback de category_quantities
      } else if (e.toString().contains('23502') || e.toString().contains('category_id')) {
        final fallbackId = await _getFallbackCategoryUuid();
        if (fallbackId != null) {
          payload['category_id'] = fallbackId;
          payload['category_ids'] ??= <String>[];
        }
        try {
          final resCat = await _client!
              .from(AppConstants.tableProducts)
              .insert(payload)
              .select()
              .maybeSingle();
          if (resCat != null) {
            savedProduct = ProductModel.fromMap(resCat, categoryNames: newProduct.categoryNames);
            inserted = true;
          }
        } catch (eCat) {
          await LocalCacheService.instance.queueSyncAction({
            'action_type': 'create_product',
            'product': newProduct.toMap(),
          });
        }
      } else if (e.toString().contains('subcategories') || e.toString().contains('PGRST204')) {
        payload.remove('subcategories');
        try {
          final res2 = await _client!
              .from(AppConstants.tableProducts)
              .insert(payload)
              .select()
              .maybeSingle();
          if (res2 != null) {
            savedProduct = ProductModel.fromMap(res2, categoryNames: newProduct.categoryNames);
            inserted = true;
          }
        } catch (e2) {
          if (e2.toString().contains('subcategory') || e2.toString().contains('PGRST204')) {
            payload.remove('subcategory');
            final currentNotes = newProduct.notes ?? '';
            final cleanNotes =
                currentNotes.replaceAll(RegExp(r'\s*\[subcats?:[^\]]*\]'), '').trim();
            final tag = newProduct.subcategories.isNotEmpty
                ? ' [subcats:${newProduct.subcategories.join(";;")}]'
                : '';
            payload['notes'] = cleanNotes.isEmpty
                ? (tag.isEmpty ? null : tag.trim())
                : '$cleanNotes$tag';

            try {
              final res3 = await _client!
                  .from(AppConstants.tableProducts)
                  .insert(payload)
                  .select()
                  .maybeSingle();
              if (res3 != null) {
                savedProduct = ProductModel.fromMap(res3, categoryNames: newProduct.categoryNames);
                inserted = true;
              }
            } catch (e3) {
              debugPrint('Aviso: offline ao criar produto, enfileirando: $e3');
              await LocalCacheService.instance.queueSyncAction({
                'action_type': 'create_product',
                'product': newProduct.toMap(),
              });
            }
          } else {
            debugPrint('Aviso: offline ao criar produto, enfileirando: $e2');
            await LocalCacheService.instance.queueSyncAction({
              'action_type': 'create_product',
              'product': newProduct.toMap(),
            });
          }
        }
      } else {
        debugPrint('Aviso: offline ao criar produto, enfileirando: $e');
        await LocalCacheService.instance.queueSyncAction({
          'action_type': 'create_product',
          'product': newProduct.toMap(),
        });
      }
    }

    if (inserted) {
      _allProducts.removeWhere((p) => p.id == newProduct.id || p.id == savedProduct.id);
      _allProducts.insert(0, savedProduct);
      _allProducts.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

      _localProducts.removeWhere((p) => p.id == newProduct.id || p.id == savedProduct.id);
      _localProducts.insert(0, savedProduct);
      _localProducts.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

      await LocalCacheService.instance.saveProducts(_allProducts);
      if (!_productsStreamController.isClosed) {
        _productsStreamController.add(List.unmodifiable(_allProducts));
      }

      if (initialMovement != null && savedProduct.id != newProduct.id) {
        final reconciledMovement = initialMovement.copyWith(productId: savedProduct.id);
        _recordMovement(reconciledMovement);
      }
    }
  }

  Future<void> updateProduct(ProductModel product) async {
    if (product.quantity < 0) {
      throw Exception('A quantidade não pode ser negativa.');
    }

    final updated = product.copyWith(updatedAt: DateTime.now());
    final index = _localProducts.indexWhere((p) => p.id == product.id);
    if (index != -1) {
      _localProducts[index] = updated;
    }
    final allIdx = _allProducts.indexWhere((p) => p.id == product.id);
    if (allIdx != -1) {
      _allProducts[allIdx] = updated;
    }
    LocalCacheService.instance.scheduleSaveProducts(_allProducts.isNotEmpty ? _allProducts : _localProducts);
    if (!_productsStreamController.isClosed) {
      _productsStreamController.add(List.unmodifiable(_allProducts.isNotEmpty ? _allProducts : _localProducts));
    }

    final mutationVersion = _bumpProductMutationVersion(updated.id);

    if (_isLocalMode || _client == null) {
      _notifyLocal();
      return;
    }

    // Executa a atualização no Supabase serializada por produto em segundo plano
    _enqueueProductSync(updated.id, mutationVersion, (isLatest) async {
      await _backgroundSyncUpdateProduct(updated);
    });
  }

  Future<void> _backgroundSyncUpdateProduct(ProductModel updated) async {
    if (_client == null || _isLocalMode) return;
    if (!ProductModel.uuidRegex.hasMatch(updated.id)) return;

    final payload = updated.toMap(forSupabase: true);

    try {
      await _client!
          .from(AppConstants.tableProducts)
          .update(payload)
          .eq('id', updated.id);
    } catch (e) {
      if (e.toString().contains('category_quantities')) {
        payload.remove('category_quantities');
        try {
          await _client!
              .from(AppConstants.tableProducts)
              .update(payload)
              .eq('id', updated.id);
          return;
        } catch (_) {}
      }
      if (e.toString().contains('23502') || e.toString().contains('category_id')) {
        payload.remove('category_id');
        try {
          await _client!
              .from(AppConstants.tableProducts)
              .update(payload)
              .eq('id', updated.id);
        } catch (_) {
          await LocalCacheService.instance.queueSyncAction({
            'action_type': 'update_product',
            'product': updated.toMap(),
          });
        }
      } else if (e.toString().contains('subcategories') || e.toString().contains('PGRST204')) {
        payload.remove('subcategories');
        try {
          await _client!
              .from(AppConstants.tableProducts)
              .update(payload)
              .eq('id', updated.id);
        } catch (e2) {
          if (e2.toString().contains('subcategory') || e2.toString().contains('PGRST204')) {
            payload.remove('subcategory');
            final currentNotes = updated.notes ?? '';
            final cleanNotes =
                currentNotes.replaceAll(RegExp(r'\s*\[subcats?:[^\]]*\]'), '').trim();
            final tag = updated.subcategories.isNotEmpty
                ? ' [subcats:${updated.subcategories.join(";;")}]'
                : '';
            payload['notes'] = cleanNotes.isEmpty
                ? (tag.isEmpty ? null : tag.trim())
                : '$cleanNotes$tag';

            try {
              await _client!
                  .from(AppConstants.tableProducts)
                  .update(payload)
                  .eq('id', updated.id);
            } catch (e3) {
              await LocalCacheService.instance.queueSyncAction({
                'action_type': 'update_product',
                'product': updated.toMap(),
              });
            }
          } else {
            await LocalCacheService.instance.queueSyncAction({
              'action_type': 'update_product',
              'product': updated.toMap(),
            });
          }
        }
      } else {
        await LocalCacheService.instance.queueSyncAction({
          'action_type': 'update_product',
          'product': updated.toMap(),
        });
      }
    }
  }

  /// Arquiva um produto (mantém seu saldo, setor e categorias, retirando da listagem ativa)
  Future<ProductModel> archiveProduct(String productId, {String? pin}) async {
    return _setProductArchivedState(productId, archived: true, pin: pin);
  }

  /// Desarquiva um produto, retornando-o imediatamente ao estoque ativo de seu setor
  Future<ProductModel> unarchiveProduct(String productId, {String? pin}) async {
    return _setProductArchivedState(productId, archived: false, pin: pin);
  }

  Future<ProductModel> _setProductArchivedState(
    String productId, {
    required bool archived,
    String? pin,
  }) async {
    ProductModel? targetProduct;
    if (_allProducts.any((p) => p.id == productId)) {
      targetProduct = _allProducts.firstWhere((p) => p.id == productId);
    } else if (_localProducts.any((p) => p.id == productId)) {
      targetProduct = _localProducts.firstWhere((p) => p.id == productId);
    }
    if (targetProduct == null) {
      throw Exception('Produto não encontrado no catálogo.');
    }

    String operatorName = 'Operador (Sem PIN)';
    if (pin != null && pin.isNotEmpty) {
      final op = await validatePin(pin);
      if (op == null) throw Exception('PIN inválido ou não autorizado.');
      if (!op.canModify(targetProduct)) {
        throw Exception(
          'Acesso negado: O PIN "${op.name}" (${op.masterCategoryLabel}) '
          'não possui autorização para ${archived ? "arquivar" : "desarquivar"} produtos deste setor.',
        );
      }
      operatorName = op.name;
    }

    final updated = targetProduct.copyWith(
      isArchived: archived,
      updatedAt: DateTime.now(),
    );

    final lIdx = _localProducts.indexWhere((p) => p.id == productId);
    if (lIdx != -1) _localProducts[lIdx] = updated;
    final aIdx = _allProducts.indexWhere((p) => p.id == productId);
    if (aIdx != -1) _allProducts[aIdx] = updated;

    await LocalCacheService.instance.saveProducts(_allProducts.isNotEmpty ? _allProducts : _localProducts);
    if (!_productsStreamController.isClosed) {
      _productsStreamController.add(List.unmodifiable(_allProducts.isNotEmpty ? _allProducts : _localProducts));
    }

    final movement = StockMovementModel(
      id: 'mov-${DateTime.now().microsecondsSinceEpoch}',
      productId: updated.id,
      productName: updated.name,
      productCode: updated.code,
      internalCode: updated.internalCode,
      manufacturerCode: updated.manufacturerCode,
      categoryNames: updated.categoryNames ?? [],
      delta: 0,
      previousQuantity: updated.quantity,
      newQuantity: updated.quantity,
      type: archived ? 'PRODUCT_ARCHIVE' : 'PRODUCT_UNARCHIVE',
      operatorName: operatorName,
      pinUsed: pin != null && pin.isNotEmpty ? '****' : null,
      notes: archived
          ? 'Produto movido para Arquivados'
          : 'Produto desarquivado (retornado ao estoque ativo)',
      createdAt: DateTime.now(),
    );
    await _recordMovement(movement);

    if (_isLocalMode || _client == null) {
      _notifyLocal();
      return updated;
    }

    unawaited(_backgroundSyncUpdateProduct(updated));
    return updated;
  }

  Future<void> deleteProduct(String productId, {String? pin}) async {
    // Procura o produto antes de remover para gravar no histórico
    ProductModel? targetProduct;
    if (_localProducts.any((p) => p.id == productId)) {
      targetProduct = _localProducts.firstWhere((p) => p.id == productId);
    } else if (_allProducts.any((p) => p.id == productId)) {
      targetProduct = _allProducts.firstWhere((p) => p.id == productId);
    }

    String operatorName = 'Operador (Sem PIN)';
    if (pin != null && pin.isNotEmpty) {
      final op = await validatePin(pin);
      if (op == null) throw Exception('PIN inválido ou não autorizado.');
      if (targetProduct != null && !op.canModify(targetProduct)) {
        throw Exception(
          'Acesso negado: O PIN "${op.name}" (${op.masterCategoryLabel}) '
          'não possui autorização para excluir produtos deste setor.',
        );
      }
      operatorName = op.name;
    }

    final movement = targetProduct != null
        ? StockMovementModel(
            id: 'mov-${DateTime.now().microsecondsSinceEpoch}',
            productId: targetProduct.id,
            productName: targetProduct.name,
            productCode: targetProduct.code,
            internalCode: targetProduct.internalCode,
            manufacturerCode: targetProduct.manufacturerCode,
            categoryNames: targetProduct.categoryNames ?? [],
            delta: -targetProduct.quantity,
            previousQuantity: targetProduct.quantity,
            newQuantity: 0,
            type: 'PRODUCT_DELETE',
            operatorName: operatorName,
            pinUsed: pin != null && pin.isNotEmpty ? '****' : null,
            createdAt: DateTime.now(),
          )
        : null;

    _localProducts.removeWhere((p) => p.id == productId);
    _allProducts.removeWhere((p) => p.id == productId);

    // Armazena na lixeira local para possibilitar recuperação
    if (targetProduct != null) {
      _trashProducts.removeWhere((p) => p.id == productId);
      _trashProducts.insert(
        0,
        targetProduct.copyWith(
          updatedAt: DateTime.now(),
          notes: 'Excluído por: $operatorName',
        ),
      );
      await LocalCacheService.instance.saveTrash(_trashProducts);
      if (!_trashStreamController.isClosed) {
        _trashStreamController.add(List.unmodifiable(_trashProducts));
      }
    }

    await LocalCacheService.instance.saveProducts(_allProducts.isNotEmpty ? _allProducts : _localProducts);
    if (!_productsStreamController.isClosed) {
      _productsStreamController.add(List.unmodifiable(_allProducts.isNotEmpty ? _allProducts : _localProducts));
    }

    if (movement != null) {
      await _recordMovement(movement);
    }

    if (_isLocalMode || _client == null) {
      _notifyLocal();
      return;
    }

    unawaited(_backgroundSyncDeleteProduct(productId));
  }

  Future<ProductModel> restoreProduct(String productId, {String? pin}) async {
    final trashIndex = _trashProducts.indexWhere((p) => p.id == productId);
    if (trashIndex == -1) {
      throw Exception('Produto não encontrado na lixeira.');
    }
    final targetProduct = _trashProducts[trashIndex];

    String operatorName = 'Operador (Sem PIN)';
    if (pin != null && pin.isNotEmpty) {
      final op = await validatePin(pin);
      if (op == null) throw Exception('PIN inválido ou não autorizado.');
      if (!op.canModify(targetProduct)) {
        throw Exception(
          'Acesso negado: O PIN "${op.name}" (${op.masterCategoryLabel}) '
          'não possui autorização para restaurar produtos deste setor.',
        );
      }
      operatorName = op.name;
    }

    // 1. Remove da lixeira
    _trashProducts.removeAt(trashIndex);
    await LocalCacheService.instance.saveTrash(_trashProducts);
    if (!_trashStreamController.isClosed) {
      _trashStreamController.add(List.unmodifiable(_trashProducts));
    }

    // 2. Adiciona de volta aos produtos ativos
    final restoredProduct = targetProduct.copyWith(
      updatedAt: DateTime.now(),
      notes: null,
    );
    _localProducts.insert(0, restoredProduct);
    _allProducts.insert(0, restoredProduct);
    await LocalCacheService.instance.saveProducts(_allProducts.isNotEmpty ? _allProducts : _localProducts);
    if (!_productsStreamController.isClosed) {
      _productsStreamController.add(List.unmodifiable(_allProducts.isNotEmpty ? _allProducts : _localProducts));
    }

    // 3. Grava movimentação de restauração no histórico
    final movement = StockMovementModel(
      id: 'mov-${DateTime.now().microsecondsSinceEpoch}',
      productId: restoredProduct.id,
      productName: restoredProduct.name,
      productCode: restoredProduct.code,
      internalCode: restoredProduct.internalCode,
      manufacturerCode: restoredProduct.manufacturerCode,
      categoryNames: restoredProduct.categoryNames ?? [],
      delta: restoredProduct.quantity,
      previousQuantity: 0,
      newQuantity: restoredProduct.quantity,
      type: 'PRODUCT_RESTORE',
      operatorName: operatorName,
      pinUsed: pin != null && pin.isNotEmpty ? '****' : null,
      notes: 'Produto recuperado da Lixeira',
      createdAt: DateTime.now(),
    );
    await _recordMovement(movement);

    if (_isLocalMode || _client == null) {
      _notifyLocal();
      return restoredProduct;
    }

    unawaited(_backgroundSyncRestoreProduct(restoredProduct));
    return restoredProduct;
  }

  Future<void> permanentlyDeleteProduct(String productId, {String? pin}) async {
    if (pin != null && pin.isNotEmpty) {
      final op = await validatePin(pin);
      if (op == null) throw Exception('PIN inválido ou não autorizado.');
      if (!op.canAccessAll) {
        throw Exception('Apenas PIN Administrador pode excluir permanentemente da lixeira.');
      }
    }
    _trashProducts.removeWhere((p) => p.id == productId);
    await LocalCacheService.instance.saveTrash(_trashProducts);
    if (!_trashStreamController.isClosed) {
      _trashStreamController.add(List.unmodifiable(_trashProducts));
    }
  }

  Future<void> emptyTrash({String? pin}) async {
    if (pin != null && pin.isNotEmpty) {
      final op = await validatePin(pin);
      if (op == null) throw Exception('PIN inválido ou não autorizado.');
      if (!op.canAccessAll) {
        throw Exception('Apenas PIN Administrador pode esvaziar a lixeira.');
      }
    }
    _trashProducts.clear();
    await LocalCacheService.instance.saveTrash(_trashProducts);
    if (!_trashStreamController.isClosed) {
      _trashStreamController.add(List.unmodifiable(_trashProducts));
    }
  }

  Future<void> _backgroundSyncRestoreProduct(ProductModel product) async {
    if (_client == null || _isLocalMode) return;
    try {
      await _client!
          .from(AppConstants.tableProducts)
          .upsert(product.toMap(forDatabaseInsert: false));
    } catch (e) {
      debugPrint('Aviso: offline ao restaurar produto em segundo plano, enfileirando: $e');
      await LocalCacheService.instance.queueSyncAction({
        'action_type': 'restore_product',
        'product': product.toMap(),
      });
    }
  }

  Future<void> _backgroundSyncDeleteProduct(String productId) async {
    if (_client == null || _isLocalMode) return;
    try {
      await _client!
          .from(AppConstants.tableProducts)
          .delete()
          .eq('id', productId);
    } catch (e) {
      debugPrint('Aviso: offline ao deletar produto em segundo plano, enfileirando: $e');
      await LocalCacheService.instance.queueSyncAction({
        'action_type': 'delete_product',
        'product_id': productId,
      });
    }
  }

  // ---------------------------------------------------------------------------
  // AJUSTE UNITÁRIO (+1 E -1) - DIRETO E RÁPIDO COM REGISTRO NO HISTÓRICO
  // ---------------------------------------------------------------------------

  Future<double> quickAdjustUnit({
    required ProductModel product,
    required num delta, // +1 ou -1 (ou valor decimal)
    String? pin,
    String? categoryId,
    String? categoryName,
  }) async {
    String operatorName = 'Ajuste Direto (+/-)';
    if (pin != null && pin.isNotEmpty) {
      final operatorPin = await validatePin(pin);
      if (operatorPin == null) throw Exception('PIN incorreto ou não autorizado.');
      final authProduct = getProductById(product.id) ?? product;
      if (!operatorPin.canModify(authProduct)) {
        throw Exception(
          'Acesso negado: O PIN "${operatorPin.name}" (${operatorPin.masterCategoryLabel}) '
          'não possui autorização para alterar o item "${authProduct.name}".',
        );
      }
      operatorName = operatorPin.name;
    }

    // Sempre lê a quantidade mais recente em memória (evita condição de corrida em cliques rápidos)
    final ProductModel liveProduct = getProductById(product.id) ?? product;
    final double currentQuantity = liveProduct.quantity;
    final double cleanDelta = ((delta.toDouble()) * 1000).roundToDouble() / 1000;

    Map<String, double>? updatedCatQuantities;
    String? resolvedCatName = categoryName;
    String? movementNote;
    double newQuantity;

    if (liveProduct.hasCategorySplit) {
      final targetCatId = (categoryId != null && categoryId.trim().isNotEmpty)
          ? categoryId.trim()
          : null;
      if (targetCatId == null) {
        throw Exception(
          'Este item possui estoque dividido por categoria. Selecione qual categoria deseja movimentar.',
        );
      }
      resolvedCatName ??= getCategoryNameById(targetCatId);
      final nextMap = Map<String, double>.from(liveProduct.categoryQuantities);
      nextMap.putIfAbsent(targetCatId, () => 0.0);
      final prevCatQty = nextMap[targetCatId] ?? 0.0;
      final nextCatQty = ((prevCatQty + cleanDelta) * 1000).roundToDouble() / 1000;
      if (nextCatQty < 0) {
        throw Exception(
          'Estoque indisponível na categoria "$resolvedCatName": saldo atual é ${ProductModel.formatQuantity(prevCatQty)} ${liveProduct.unitSymbol}.',
        );
      }
      nextMap[targetCatId] = nextCatQty;
      updatedCatQuantities = Map.unmodifiable(nextMap);
      newQuantity = ProductModel.sumCategoryQuantities(nextMap);
      movementNote =
          'Categoria: $resolvedCatName (${ProductModel.formatQuantity(prevCatQty)} → ${ProductModel.formatQuantity(nextCatQty)} ${liveProduct.unitSymbol})';
    } else {
      newQuantity = ((currentQuantity + cleanDelta) * 1000).roundToDouble() / 1000;
      if (newQuantity < 0) {
        throw Exception(
          'Estoque indisponível: O item "${liveProduct.name}" já está com 0 ${liveProduct.unitSymbol}.',
        );
      }
    }

    final now = DateTime.now();
    final movement = StockMovementModel(
      id: 'mov-${now.microsecondsSinceEpoch}-${++_movementSeq}',
      productId: liveProduct.id,
      productName: liveProduct.name,
      productCode: liveProduct.code,
      internalCode: liveProduct.internalCode,
      manufacturerCode: liveProduct.manufacturerCode,
      categoryNames: liveProduct.categoryNames ?? product.categoryNames ?? [],
      delta: cleanDelta,
      previousQuantity: currentQuantity,
      newQuantity: newQuantity,
      type: cleanDelta > 0 ? 'UNIT_ADD' : 'UNIT_REMOVE',
      operatorName: operatorName,
      pinUsed: pin != null && pin.isNotEmpty ? '****' : null,
      notes: movementNote,
      targetCategoryName: resolvedCatName,
      createdAt: now,
    );

    // 1. Sempre atualiza em memória imediatamente (atômico antes de qualquer await)
    ProductModel? updatedProduct;
    final localIdx = _localProducts.indexWhere((p) => p.id == liveProduct.id);
    if (localIdx != -1) {
      updatedProduct = _localProducts[localIdx].copyWith(
        quantity: newQuantity,
        categoryQuantities: updatedCatQuantities,
        updatedAt: now,
      );
      _localProducts[localIdx] = updatedProduct;
    }
    final allIdx = _allProducts.indexWhere((p) => p.id == liveProduct.id);
    if (allIdx != -1) {
      updatedProduct = _allProducts[allIdx].copyWith(
        quantity: newQuantity,
        categoryQuantities: updatedCatQuantities,
        updatedAt: now,
      );
      _allProducts[allIdx] = updatedProduct;
    }

    final mutationVersion = _bumpProductMutationVersion(liveProduct.id);

    await _recordMovement(movement);
    LocalCacheService.instance.scheduleSaveProducts(_allProducts.isNotEmpty ? _allProducts : _localProducts);

    if (!_productsStreamController.isClosed) {
      _productsStreamController.add(List.unmodifiable(_allProducts.isNotEmpty ? _allProducts : _localProducts));
    }

    if (_isLocalMode || _client == null) {
      _notifyLocal();
      return newQuantity;
    }

    final serializedMCats = updatedProduct != null
        ? List<String>.from(updatedProduct.toMap(forSupabase: true)['master_categories'] as List)
        : null;
    final serializedCatQtys = updatedProduct?.categoryQuantities;

    // Sincronização serializada por produto: ignora gravações intermediárias já superadas por cliques mais novos
    _enqueueProductSync(liveProduct.id, mutationVersion, (isLatest) async {
      if (!isLatest) return;
      await _backgroundSyncQuickAdjust(
        liveProduct.id,
        newQuantity,
        serializedMCats,
        movement,
        categoryQuantities: serializedCatQtys,
      );
    });

    return newQuantity;
  }

  /// Transfere quantidade entre duas categorias do MESMO produto mantendo o total inalterado.
  /// Regra de autorização: até 1 unidade (<= 1) é direta sem PIN; acima de 1 exige PIN de 4 dígitos.
  Future<ProductModel> transferBetweenCategories({
    required String productId,
    required String fromCategoryId,
    required String toCategoryId,
    required num amount,
    String? pin,
    String? notes,
  }) async {
    final cleanAmount = ((amount.toDouble()) * 1000).roundToDouble() / 1000;
    if (cleanAmount <= 0) {
      throw Exception('Informe uma quantidade maior que zero para transferir.');
    }
    if (fromCategoryId == toCategoryId) {
      throw Exception('Escolha categorias diferentes para origem e destino.');
    }

    final authTarget = getProductById(productId);
    if (authTarget == null) {
      throw Exception('Produto não encontrado no estoque.');
    }

    String operatorName = 'Transferência Direta';
    if (cleanAmount > 1) {
      if (pin == null || pin.trim().isEmpty) {
        throw Exception('Transferências acima de 1 ${authTarget.unitSymbol} exigem autorização por PIN de 4 dígitos.');
      }
      final operatorPin = await validatePin(pin);
      if (operatorPin == null) {
        throw Exception('PIN incorreto ou não autorizado.');
      }
      if (!operatorPin.canModify(authTarget)) {
        throw Exception(
          'Acesso negado: O PIN "${operatorPin.name}" (${operatorPin.masterCategoryLabel}) '
          'não possui autorização para movimentar "${authTarget.name}".',
        );
      }
      operatorName = operatorPin.name;
    } else if (pin != null && pin.trim().isNotEmpty) {
      final operatorPin = await validatePin(pin);
      if (operatorPin != null) operatorName = operatorPin.name;
    }

    // Relê o estado mais recente em memória após qualquer await de PIN
    final liveProduct = getProductById(productId) ?? authTarget;
    final List<String> updatedCatIds = List<String>.from(liveProduct.categoryIds);
    // Apenas categorias normais (não particulares '__local__:') pertencem a categoryIds
    if (!ProductModel.isLocalSplitKey(fromCategoryId) &&
        !updatedCatIds.contains(fromCategoryId)) {
      updatedCatIds.add(fromCategoryId);
    }
    if (!ProductModel.isLocalSplitKey(toCategoryId) &&
        !updatedCatIds.contains(toCategoryId)) {
      updatedCatIds.add(toCategoryId);
    }

    final Map<String, double> nextMap;
    if (liveProduct.hasCategorySplit) {
      nextMap = Map<String, double>.from(liveProduct.categoryQuantities);
      nextMap.putIfAbsent(fromCategoryId, () => 0.0);
      nextMap.putIfAbsent(toCategoryId, () => 0.0);
    } else {
      // Ativa a divisão por categoria colocando o saldo atual na categoria de origem antes de transferir
      nextMap = {
        for (final cid in updatedCatIds) cid: 0.0,
        fromCategoryId: 0.0,
        toCategoryId: 0.0,
      };
      nextMap[fromCategoryId] = liveProduct.quantity;
    }

    final fromName = getCategoryNameById(fromCategoryId);
    final toName = getCategoryNameById(toCategoryId);
    final prevFrom = nextMap[fromCategoryId] ?? 0.0;
    final prevTo = nextMap[toCategoryId] ?? 0.0;

    if (prevFrom < cleanAmount) {
      throw Exception(
        'Saldo insuficiente em "$fromName": disponível ${ProductModel.formatQuantity(prevFrom)} ${liveProduct.unitSymbol}, solicitado ${ProductModel.formatQuantity(cleanAmount)} ${liveProduct.unitSymbol}.',
      );
    }

    final nextFrom = ((prevFrom - cleanAmount) * 1000).roundToDouble() / 1000;
    final nextTo = ((prevTo + cleanAmount) * 1000).roundToDouble() / 1000;
    nextMap[fromCategoryId] = nextFrom;
    nextMap[toCategoryId] = nextTo;

    final totalQuantity = ProductModel.sumCategoryQuantities(nextMap);
    final now = DateTime.now();
    final updatedProduct = liveProduct.copyWith(
      categoryIds: updatedCatIds,
      categoryQuantities: Map.unmodifiable(nextMap),
      quantity: totalQuantity,
      updatedAt: now,
    );

    final localIdx = _localProducts.indexWhere((p) => p.id == liveProduct.id);
    if (localIdx != -1) _localProducts[localIdx] = updatedProduct;
    final allIdx = _allProducts.indexWhere((p) => p.id == liveProduct.id);
    if (allIdx != -1) _allProducts[allIdx] = updatedProduct;

    final mutationVersion = _bumpProductMutationVersion(liveProduct.id);

    final formattedAmt = ProductModel.formatQuantity(cleanAmount);
    final extraNote = (notes != null && notes.trim().isNotEmpty) ? ' • ${notes.trim()}' : '';
    final movement = StockMovementModel(
      id: 'mov-${now.microsecondsSinceEpoch}-${++_movementSeq}',
      productId: liveProduct.id,
      productName: liveProduct.name,
      productCode: liveProduct.code,
      internalCode: liveProduct.internalCode,
      manufacturerCode: liveProduct.manufacturerCode,
      categoryNames: [fromName, toName],
      delta: 0,
      previousQuantity: totalQuantity,
      newQuantity: totalQuantity,
      type: 'CATEGORY_TRANSFER',
      operatorName: operatorName,
      pinUsed: (pin != null && pin.trim().isNotEmpty) ? '****' : null,
      targetCategoryName: '$fromName → $toName',
      notes:
          'Transferência de $formattedAmt ${liveProduct.unitSymbol}: $fromName (${ProductModel.formatQuantity(prevFrom)} → ${ProductModel.formatQuantity(nextFrom)}) para $toName (${ProductModel.formatQuantity(prevTo)} → ${ProductModel.formatQuantity(nextTo)})$extraNote',
      createdAt: now,
    );

    await _recordMovement(movement);
    LocalCacheService.instance.scheduleSaveProducts(_allProducts.isNotEmpty ? _allProducts : _localProducts);

    if (!_productsStreamController.isClosed) {
      _productsStreamController.add(List.unmodifiable(_allProducts.isNotEmpty ? _allProducts : _localProducts));
    }

    if (_isLocalMode || _client == null) {
      _notifyLocal();
      return updatedProduct;
    }

    _enqueueProductSync(liveProduct.id, mutationVersion, (isLatest) async {
      if (!isLatest) return;
      await _backgroundSyncUpdateProduct(updatedProduct);
    });

    return updatedProduct;
  }

  Future<void> _backgroundSyncQuickAdjust(
    String productId,
    double newQuantity,
    List<String>? serializedMasterCategories,
    StockMovementModel movement, {
    Map<String, double>? categoryQuantities,
  }) async {
    if (_client == null || _isLocalMode) return;
    final payload = <String, dynamic>{
      'quantity': newQuantity.round(),
      'master_categories': ?serializedMasterCategories,
      if (categoryQuantities != null && categoryQuantities.isNotEmpty)
        'category_quantities': categoryQuantities,
    };
    try {
      await _client!
          .from(AppConstants.tableProducts)
          .update(payload)
          .eq('id', productId);
    } catch (e) {
      // Fallback caso a coluna category_quantities ainda não tenha sido migrada no banco
      if (payload.containsKey('category_quantities') &&
          (e.toString().contains('category_quantities') || e.toString().contains('PGRST204'))) {
        payload.remove('category_quantities');
        try {
          await _client!
              .from(AppConstants.tableProducts)
              .update(payload)
              .eq('id', productId);
          return;
        } catch (_) {}
      }
      debugPrint('Aviso: falha de rede no ajuste unitário em segundo plano, enfileirando ação offline: $e');
      await LocalCacheService.instance.queueSyncAction({
        'action_type': 'quick_adjust',
        'product_id': productId,
        'new_quantity': newQuantity,
        'master_categories': ?serializedMasterCategories,
        if (categoryQuantities != null && categoryQuantities.isNotEmpty)
          'category_quantities': categoryQuantities,
        'movement': movement.toMap(),
      });
    }
  }

  /// Método de ajuste direto com registro no histórico e validação de PIN
  Future<double> adjustStock({
    required String productId,
    required num currentQuantity,
    required num delta,
    required String pin,
  }) async {
    final operatorPin = await validatePin(pin);
    if (operatorPin == null) {
      throw Exception('PIN de 4 dígitos incorreto ou não autorizado.');
    }

    final double newQuantity =
        ((currentQuantity.toDouble() + delta.toDouble()) * 1000).roundToDouble() / 1000;
    if (newQuantity < 0) {
      throw Exception('Estoque não pode ficar negativo.');
    }

    final product = _localProducts.firstWhere(
      (p) => p.id == productId,
      orElse: () => ProductModel(
        id: productId,
        name: 'Item',
        categoryIds: [],
        quantity: currentQuantity,
      ),
    );

    return quickAdjustUnit(product: product, delta: delta, pin: pin);
  }

  // ---------------------------------------------------------------------------
  // PROCESSAMENTO DO CARRINHO COM VALIDAÇÃO DE PIN DE 4 DÍGITOS
  // ---------------------------------------------------------------------------

  Future<OperatorPinModel?> validatePin(String pin) async {
    final cleanPin = pin.trim();
    if (cleanPin.length != 4) return null;

    // 1. Sempre verifica o cache em memória local primeiro (resposta instantânea 0ms)
    try {
      final local = _localPins.firstWhere(
        (p) => p.pin == cleanPin && p.isActive,
      );
      return local;
    } catch (_) {}

    if (_isLocalMode || _client == null) {
      return null;
    }

    // 2. Se não encontrou no cache local mas está online, busca no Supabase e atualiza o cache
    try {
      final res = await _client!
          .from('operator_pins')
          .select()
          .eq('pin', cleanPin)
          .eq('is_active', true)
          .maybeSingle();

      if (res == null) return null;
      final op = OperatorPinModel.fromMap(res);
      _localPins.removeWhere((p) => p.id == op.id || p.pin == op.pin);
      _localPins.add(op);
      LocalCacheService.instance.savePins(_localPins);
      return op;
    } catch (_) {
      return null;
    }
  }

  Future<void> checkoutCart({
    required List<CartItemModel> cartItems,
    required String pin,
    String? notes,
  }) async {
    if (cartItems.isEmpty) {
      throw Exception('O carrinho de separação está vazio.');
    }

    final operatorPin = await validatePin(pin);
    if (operatorPin == null) {
      throw Exception('PIN incorreto ou não cadastrado no sistema.');
    }

    // Validação de Escopo de Categoria Mestre
    if (!operatorPin.isMasterPin) {
      for (var item in cartItems) {
        if (!operatorPin.canModify(item.product)) {
          throw Exception(
            'Acesso negado: O PIN "${operatorPin.name}" (${operatorPin.masterCategoryLabel}) '
            'não possui autorização para movimentar o item "${item.product.name}".',
          );
        }
      }
    }

    final now = DateTime.now();
    final List<Map<String, dynamic>> syncItems = [];
    final List<StockMovementModel> movements = [];

    for (var item in cartItems) {
      final ProductModel liveProduct = getProductById(item.product.id) ?? item.product;
      final double currentStock = liveProduct.quantity;
      final double delta = item.delta;

      Map<String, double>? updatedCatQuantities;
      String? resolvedCatName = item.categoryName;
      String? catDetailNote;
      double newStock;

      if (liveProduct.hasCategorySplit) {
        final targetCatId = (item.categoryId != null && item.categoryId!.trim().isNotEmpty)
            ? item.categoryId!.trim()
            : null;
        if (targetCatId == null) {
          throw Exception(
            'O item "${liveProduct.name}" tem estoque dividido por categoria. Remova-o do carrinho e selecione a categoria desejada.',
          );
        }
        resolvedCatName ??= getCategoryNameById(targetCatId);
        final nextMap = Map<String, double>.from(liveProduct.categoryQuantities);
        nextMap.putIfAbsent(targetCatId, () => 0.0);
        final prevCatQty = nextMap[targetCatId] ?? 0.0;
        final nextCatQty = ((prevCatQty + delta) * 1000).roundToDouble() / 1000;
        if (nextCatQty < 0) {
          final u = liveProduct.unitSymbol;
          throw Exception(
            'Saldo insuficiente em "$resolvedCatName" para "${liveProduct.name}". Disponível: ${ProductModel.formatQuantity(prevCatQty)} $u, solicitados: ${ProductModel.formatQuantity(item.quantity)} $u.',
          );
        }
        nextMap[targetCatId] = nextCatQty;
        updatedCatQuantities = Map.unmodifiable(nextMap);
        newStock = ProductModel.sumCategoryQuantities(nextMap);
        catDetailNote =
            'Categoria: $resolvedCatName (${ProductModel.formatQuantity(prevCatQty)} → ${ProductModel.formatQuantity(nextCatQty)} ${liveProduct.unitSymbol})';
      } else {
        newStock = ((currentStock + delta) * 1000).roundToDouble() / 1000;
        if (newStock < 0) {
          final u = liveProduct.unitSymbol;
          throw Exception(
            'Saldo insuficiente para "${liveProduct.name}". Estoque atual: ${ProductModel.formatQuantity(currentStock)} $u, solicitados: ${ProductModel.formatQuantity(item.quantity)} $u.',
          );
        }
      }

      final trimmedNote = (notes != null && notes.trim().isNotEmpty) ? notes.trim() : null;
      final combinedNote = [
        ?catDetailNote,
        ?trimmedNote,
      ].join(' • ');

      final movement = StockMovementModel(
        id: 'mov-${now.microsecondsSinceEpoch}-${++_movementSeq}-${liveProduct.id}',
        productId: liveProduct.id,
        productName: liveProduct.name,
        productCode: liveProduct.code,
        internalCode: liveProduct.internalCode,
        manufacturerCode: liveProduct.manufacturerCode,
        categoryNames: liveProduct.categoryNames ?? item.product.categoryNames ?? [],
        delta: delta,
        previousQuantity: currentStock,
        newQuantity: newStock,
        type: item.isWithdrawal ? 'CART_WITHDRAWAL' : 'CART_DEPOSIT',
        operatorName: operatorPin.name,
        pinUsed: '****',
        targetCategoryName: resolvedCatName,
        notes: combinedNote.isNotEmpty ? combinedNote : null,
        createdAt: now,
      );

      // Atualiza memória local imediatamente
      ProductModel? updatedProduct;
      final idx = _localProducts.indexWhere((p) => p.id == liveProduct.id);
      if (idx != -1) {
        updatedProduct = _localProducts[idx].copyWith(
          quantity: newStock,
          categoryQuantities: updatedCatQuantities,
          updatedAt: now,
        );
        _localProducts[idx] = updatedProduct;
      }
      final allIdx = _allProducts.indexWhere((p) => p.id == liveProduct.id);
      if (allIdx != -1) {
        updatedProduct = _allProducts[allIdx].copyWith(
          quantity: newStock,
          categoryQuantities: updatedCatQuantities,
          updatedAt: now,
        );
        _allProducts[allIdx] = updatedProduct;
      }

      final mutationVersion = _bumpProductMutationVersion(liveProduct.id);

      final serializedMCats = updatedProduct != null
          ? List<String>.from(updatedProduct.toMap(forSupabase: true)['master_categories'] as List)
          : List<String>.from(
              liveProduct.copyWith(quantity: newStock).toMap(forSupabase: true)['master_categories'] as List,
            );

      movements.add(movement);
      syncItems.add({
        'product_id': liveProduct.id,
        'mutation_version': mutationVersion,
        'new_quantity': newStock,
        'master_categories': serializedMCats,
        if (updatedProduct != null && updatedProduct.categoryQuantities.isNotEmpty)
          'category_quantities': updatedProduct.categoryQuantities,
        'movement': movement.toMap(),
      });

      await _recordMovement(movement);
    }

    LocalCacheService.instance.scheduleSaveProducts(_allProducts.isNotEmpty ? _allProducts : _localProducts);

    if (!_productsStreamController.isClosed) {
      _productsStreamController.add(List.unmodifiable(_allProducts.isNotEmpty ? _allProducts : _localProducts));
    }
    if (_isLocalMode || _client == null) {
      _notifyLocal();
      return;
    }

    // Sincronização serializada por produto com Supabase totalmente em segundo plano
    for (final it in syncItems) {
      final productId = it['product_id']?.toString();
      final version = it['mutation_version'] as int?;
      if (productId != null && version != null) {
        _enqueueProductSync(productId, version, (isLatest) async {
          if (!isLatest) return;
          await _backgroundSyncCheckoutCart([it]);
        });
      }
    }
  }

  Future<void> _backgroundSyncCheckoutCart(List<Map<String, dynamic>> syncItems) async {
    if (_client == null || _isLocalMode) return;
    for (final it in syncItems) {
      final productId = it['product_id']?.toString();
      final newQuantity = (it['new_quantity'] as num?)?.toDouble();
      final mCats = (it['master_categories'] as List?)
          ?.map((e) => e.toString())
          .toList();
      final catQtys = it['category_quantities'] is Map
          ? Map<String, dynamic>.from(it['category_quantities'] as Map)
          : null;
      if (productId != null && newQuantity != null) {
        final payload = <String, dynamic>{
          'quantity': newQuantity.round(),
          'master_categories': ?mCats,
          if (catQtys != null && catQtys.isNotEmpty) 'category_quantities': catQtys,
        };
        try {
          await _client!
              .from(AppConstants.tableProducts)
              .update(payload)
              .eq('id', productId);
        } catch (e) {
          if (payload.containsKey('category_quantities') &&
              (e.toString().contains('category_quantities') || e.toString().contains('PGRST204'))) {
            payload.remove('category_quantities');
            try {
              await _client!
                  .from(AppConstants.tableProducts)
                  .update(payload)
                  .eq('id', productId);
              continue;
            } catch (_) {}
          }
          debugPrint('Aviso: falha ao sincronizar item do carrinho em segundo plano ($e), enfileirando offline.');
          await LocalCacheService.instance.queueSyncAction({
            'action_type': 'quick_adjust',
            'product_id': productId,
            'new_quantity': newQuantity,
            'master_categories': ?mCats,
            if (catQtys != null && catQtys.isNotEmpty) 'category_quantities': catQtys,
            if (it['movement'] != null) 'movement': it['movement'],
          });
        }
      }
    }
  }

  // ---------------------------------------------------------------------------
  // GESTÃO DE PINS DE OPERADORES (ADMIN WINDOWS & SINCRONIZAÇÃO EM SEGUNDO PLANO)
  // ---------------------------------------------------------------------------

  Future<List<OperatorPinModel>> fetchOperatorPins() async {
    if (_isLocalMode || _client == null) {
      return List.unmodifiable(_localPins);
    }

    try {
      final records = await _client!
          .from('operator_pins')
          .select()
          .order('name', ascending: true);

      final list = (records as List)
          .map((e) => OperatorPinModel.fromMap(e as Map<String, dynamic>))
          .toList();

      if (list.isNotEmpty) {
        _localPins = list;
        if (!_pinsStreamController.isClosed) {
          _pinsStreamController.add(List.unmodifiable(_localPins));
        }
        await LocalCacheService.instance.savePins(_localPins);
      }
      return List.unmodifiable(_localPins);
    } catch (e) {
      debugPrint('Aviso ao sincronizar operator_pins do Supabase: $e');
      return List.unmodifiable(_localPins);
    }
  }

  StreamSubscription<List<Map<String, dynamic>>>? _pinsRealtimeSub;
  bool _hasInitialPinsFetch = false;

  Stream<List<OperatorPinModel>> streamOperatorPins() {
    if (!_isLocalMode && _client != null) {
      if (!_hasInitialPinsFetch) {
        _hasInitialPinsFetch = true;
        unawaited(fetchOperatorPins());
      }
      if (_pinsRealtimeSub == null) {
        try {
          _pinsRealtimeSub = _client!
              .from('operator_pins')
              .stream(primaryKey: ['id'])
              .order('name', ascending: true)
              .listen(
                (records) {
                  final list = records.map((e) => OperatorPinModel.fromMap(e)).toList();
                  _localPins = list;
                  LocalCacheService.instance.savePins(_localPins);
                  if (!_pinsStreamController.isClosed) {
                    _pinsStreamController.add(List.unmodifiable(_localPins));
                  }
                },
                onError: (err) {
                  debugPrint('Aviso no realtime de operator_pins: $err');
                },
              );
        } catch (_) {}
      }
    }

    return _streamWithInitial(
      () => List.unmodifiable(_localPins),
      _pinsStreamController.stream,
    );
  }

  Future<void> createOperatorPin({
    required String name,
    required String pin,
    String masterCategory = 'eletronica',
    List<String>? masterCategories,
  }) async {
    final cleanName = name.trim();
    final cleanPin = pin.trim();
    if (cleanName.isEmpty) {
      throw Exception('Informe o nome do funcionário ou operador.');
    }
    if (cleanPin.length != 4 || int.tryParse(cleanPin) == null) {
      throw Exception('O PIN deve conter exatamente 4 dígitos numéricos.');
    }
    if (masterCategories != null && masterCategories.isEmpty) {
      throw Exception('Selecione pelo menos um setor autorizado ou o perfil Mestre.');
    }
    if (_localPins.any((p) => p.pin == cleanPin)) {
      throw Exception('Este PIN já está cadastrado para outro operador.');
    }

    final normalizedSectors = masterCategories != null
        ? OperatorPinModel.normalizeMasterCategories(masterCategories)
        : OperatorPinModel.normalizeMasterCategories([masterCategory]);

    final newPin = OperatorPinModel(
      id: 'pin-${DateTime.now().millisecondsSinceEpoch}',
      name: cleanName,
      pin: cleanPin,
      masterCategory: normalizedSectors,
      isActive: true,
      createdAt: DateTime.now(),
    );

    // Local-first (0ms)
    _localPins.add(newPin);
    _localPins.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    await LocalCacheService.instance.savePins(_localPins);
    if (!_pinsStreamController.isClosed) {
      _pinsStreamController.add(List.unmodifiable(_localPins));
    }

    if (_isLocalMode || _client == null) {
      _notifyLocal();
      return;
    }

    unawaited(_backgroundSyncCreateOperatorPin(newPin));
  }

  Future<void> _backgroundSyncCreateOperatorPin(OperatorPinModel newPin) async {
    if (_client == null || _isLocalMode) return;
    try {
      final res = await _client!.from('operator_pins').insert({
        'name': newPin.name,
        'pin': newPin.pin,
        'master_category': newPin.masterCategory,
        'is_active': true,
      }).select().maybeSingle();

      if (res != null) {
        final op = OperatorPinModel.fromMap(res);
        _localPins.removeWhere((p) => p.id == newPin.id || p.id == op.id || p.pin == op.pin);
        _localPins.add(op);
        _localPins.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
        await LocalCacheService.instance.savePins(_localPins);
        if (!_pinsStreamController.isClosed) {
          _pinsStreamController.add(List.unmodifiable(_localPins));
        }
      }
    } catch (e) {
      debugPrint('Aviso ao sincronizar novo PIN em segundo plano: $e');
      await LocalCacheService.instance.queueSyncAction({
        'action_type': 'create_operator_pin',
        'pin': newPin.toMap(),
      });
    }
  }

  /// Atualiza o nome, PIN ou setores de um funcionário localmente (0ms) e sincroniza com o Supabase
  Future<OperatorPinModel> updateOperatorPin({
    required String id,
    required String name,
    required String pin,
    String? masterCategory,
    List<String>? masterCategories,
  }) async {
    final cleanName = name.trim();
    final cleanPin = pin.trim();
    if (cleanName.isEmpty) {
      throw Exception('O nome do funcionário não pode ser vazio.');
    }
    if (cleanPin.length != 4 || int.tryParse(cleanPin) == null) {
      throw Exception('O PIN deve conter exatamente 4 dígitos numéricos.');
    }
    if (masterCategories != null && masterCategories.isEmpty) {
      throw Exception('Selecione pelo menos um setor autorizado ou o perfil Mestre.');
    }
    if (masterCategories == null && (masterCategory == null || masterCategory.trim().isEmpty)) {
      throw Exception('Selecione pelo menos um setor autorizado ou o perfil Mestre.');
    }

    final idx = _localPins.indexWhere((p) => p.id == id);
    if (idx == -1) {
      throw Exception('Funcionário/PIN não encontrado.');
    }

    final duplicatePin = _localPins.any((p) => p.id != id && p.pin == cleanPin);
    if (duplicatePin) {
      throw Exception('Este PIN já está em uso por outro funcionário.');
    }

    final normalizedSectors = masterCategories != null
        ? OperatorPinModel.normalizeMasterCategories(masterCategories)
        : OperatorPinModel.normalizeMasterCategories([masterCategory!]);

    final updated = _localPins[idx].copyWith(
      name: cleanName,
      pin: cleanPin,
      masterCategory: normalizedSectors,
    );

    _localPins[idx] = updated;
    _localPins.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    await LocalCacheService.instance.savePins(_localPins);
    if (!_pinsStreamController.isClosed) {
      _pinsStreamController.add(List.unmodifiable(_localPins));
    }

    if (_isLocalMode || _client == null) {
      _notifyLocal();
      return updated;
    }

    unawaited(_backgroundSyncUpdateOperatorPin(updated));
    return updated;
  }

  Future<void> _backgroundSyncUpdateOperatorPin(OperatorPinModel updated) async {
    if (_client == null || _isLocalMode) return;
    try {
      if (ProductModel.uuidRegex.hasMatch(updated.id)) {
        await _client!.from('operator_pins').update({
          'name': updated.name,
          'pin': updated.pin,
          'master_category': updated.masterCategory,
        }).eq('id', updated.id);
      } else {
        await _client!.from('operator_pins').upsert({
          'name': updated.name,
          'pin': updated.pin,
          'master_category': updated.masterCategory,
          'is_active': true,
        }, onConflict: 'pin');
      }
    } catch (e) {
      debugPrint('Aviso ao sincronizar atualização de PIN em segundo plano: $e');
      await LocalCacheService.instance.queueSyncAction({
        'action_type': 'update_operator_pin',
        'pin': updated.toMap(),
      });
    }
  }

  Future<void> moveProductMasterCategories({
    required String productId,
    required List<String> masterCategories,
  }) async {
    ProductModel? updatedProduct;
    final lIdx = _localProducts.indexWhere((p) => p.id == productId);
    if (lIdx != -1) {
      updatedProduct = _localProducts[lIdx].copyWith(
        masterCategories: masterCategories,
        updatedAt: DateTime.now(),
      );
      _localProducts[lIdx] = updatedProduct;
    }
    final aIdx = _allProducts.indexWhere((p) => p.id == productId);
    if (aIdx != -1) {
      updatedProduct = _allProducts[aIdx].copyWith(
        masterCategories: masterCategories,
        updatedAt: DateTime.now(),
      );
      _allProducts[aIdx] = updatedProduct;
    }

    await LocalCacheService.instance.saveProducts(_allProducts.isNotEmpty ? _allProducts : _localProducts);
    if (!_productsStreamController.isClosed) {
      _productsStreamController.add(List.unmodifiable(_allProducts.isNotEmpty ? _allProducts : _localProducts));
    }

    if (_isLocalMode || _client == null) {
      _notifyLocal();
      return;
    }

    if (updatedProduct != null) {
      unawaited(_backgroundSyncUpdateProduct(updatedProduct));
    }
  }

  /// Duplica o estoque de um produto para outro setor como um registro de estoque separado e independente,
  /// permitindo que cada setor tenha sua própria contagem e que a aba "Todas" exiba a soma dos estoques.
  Future<ProductModel> duplicateProductStockToSector({
    required ProductModel sourceProduct,
    required String targetSectorId,
    required num initialQuantity,
    String? location,
    String? pin,
  }) async {
    final cleanSector = targetSectorId.trim().toLowerCase();
    if (cleanSector.isEmpty || cleanSector == 'todas') {
      throw Exception('Selecione um setor válido para criar o estoque separado.');
    }
    if (initialQuantity < 0) {
      throw Exception('A quantidade inicial não pode ser negativa.');
    }

    // Verifica se já existe um estoque deste mesmo produto vinculado ao setor de destino
    final groupKey = sourceProduct.productGroupKey;
    final alreadyInSector = currentProducts.any((p) =>
        p.isArchived == sourceProduct.isArchived &&
        p.productGroupKey == groupKey &&
        p.masterCategories.any((m) => m.toLowerCase() == cleanSector));

    if (alreadyInSector) {
      final sectorName = getMasterCategoryName(cleanSector);
      throw Exception(
        'O produto "${sourceProduct.name}" já possui um estoque cadastrado no setor "$sectorName".',
      );
    }

    final duplicated = ProductModel(
      id: 'prod-${DateTime.now().microsecondsSinceEpoch}',
      name: sourceProduct.name,
      code: sourceProduct.code,
      internalCode: sourceProduct.internalCode,
      manufacturerCode: sourceProduct.manufacturerCode,
      barcode: sourceProduct.barcode,
      masterCategories: [cleanSector],
      categoryIds: List<String>.from(sourceProduct.categoryIds),
      categoryNames: sourceProduct.categoryNames != null
          ? List<String>.from(sourceProduct.categoryNames!)
          : null,
      subcategories: List<String>.from(sourceProduct.subcategories),
      quantity: initialQuantity,
      minQuantity: sourceProduct.minQuantity,
      unit: sourceProduct.unit,
      location: (location != null && location.trim().isNotEmpty)
          ? location.trim()
          : sourceProduct.location,
      notes: sourceProduct.notes,
      isArchived: sourceProduct.isArchived,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );

    await createProduct(duplicated, pin: pin);
    return currentProducts.firstWhere(
      (p) => p.id == duplicated.id,
      orElse: () => duplicated,
    );
  }

  Future<void> bulkAddProductsToMasterCategory({
    required List<String> productIds,
    required String targetMasterCategoryId,
    required String pin,
    bool createSeparateStock = false,
  }) async {
    if (productIds.isEmpty) return;

    final operatorPin = await validatePin(pin);
    if (operatorPin == null || !operatorPin.isMasterPin) {
      throw Exception('Apenas operadores com PIN Mestre têm permissão para adicionar produtos a setores.');
    }

    final catId = targetMasterCategoryId.toLowerCase().trim();

    if (createSeparateStock) {
      for (final id in productIds) {
        final baseProd = currentProducts.where((p) => p.id == id).firstOrNull;
        if (baseProd == null) continue;
        final alreadyInSector = currentProducts.any((p) =>
            p.isArchived == baseProd.isArchived &&
            p.productGroupKey == baseProd.productGroupKey &&
            p.masterCategories.any((m) => m.toLowerCase() == catId));
        if (alreadyInSector) continue;

        await duplicateProductStockToSector(
          sourceProduct: baseProd,
          targetSectorId: catId,
          initialQuantity: 0,
          pin: pin,
        );
      }
      return;
    }

    final Map<String, List<String>> updatedMap = {};

    for (final id in productIds) {
      final pIdx = _allProducts.indexWhere((p) => p.id == id);
      final lIdx = _localProducts.indexWhere((p) => p.id == id);
      final baseProd = pIdx != -1 ? _allProducts[pIdx] : (lIdx != -1 ? _localProducts[lIdx] : null);
      List<String> current = baseProd != null ? List<String>.from(baseProd.masterCategories) : [];

      if (!current.contains(catId)) {
        current.add(catId);
      }
      if (catId != 'outros' && current.contains('outros')) {
        current.remove('outros');
      }

      ProductModel? updatedP;
      if (pIdx != -1) {
        updatedP = _allProducts[pIdx].copyWith(masterCategories: current);
        _allProducts[pIdx] = updatedP;
      }
      if (lIdx != -1) {
        updatedP = _localProducts[lIdx].copyWith(masterCategories: current);
        _localProducts[lIdx] = updatedP;
      }
      if (updatedP != null) {
        updatedMap[id] = List<String>.from(updatedP.toMap(forSupabase: true)['master_categories'] as List);
      } else {
        updatedMap[id] = current;
      }
    }

    await LocalCacheService.instance.saveProducts(_allProducts.isNotEmpty ? _allProducts : _localProducts);
    if (!_productsStreamController.isClosed) {
      _productsStreamController.add(List.unmodifiable(_allProducts.isNotEmpty ? _allProducts : _localProducts));
    }

    if (_isLocalMode || _client == null) {
      _notifyLocal();
      return;
    }

    // Sincronização com Supabase em segundo plano
    unawaited(_backgroundSyncBulkMasterCategory(updatedMap, 'bulk_add_master_cat'));
  }

  Future<void> bulkRemoveProductsFromMasterCategory({
    required List<String> productIds,
    required String targetMasterCategoryId,
    required String pin,
  }) async {
    if (productIds.isEmpty) return;

    final operatorPin = await validatePin(pin);
    if (operatorPin == null || !operatorPin.isMasterPin) {
      throw Exception('Apenas operadores com PIN Mestre têm permissão para remover produtos de setores.');
    }

    final catId = targetMasterCategoryId.toLowerCase().trim();
    final Map<String, List<String>> updatedMap = {};

    for (final id in productIds) {
      final pIdx = _allProducts.indexWhere((p) => p.id == id);
      final lIdx = _localProducts.indexWhere((p) => p.id == id);
      final baseProd = pIdx != -1 ? _allProducts[pIdx] : (lIdx != -1 ? _localProducts[lIdx] : null);
      List<String> current = baseProd != null ? List<String>.from(baseProd.masterCategories) : [];

      current.remove(catId);
      if (current.isEmpty) {
        current.add('outros');
      }

      ProductModel? updatedP;
      if (pIdx != -1) {
        updatedP = _allProducts[pIdx].copyWith(masterCategories: current);
        _allProducts[pIdx] = updatedP;
      }
      if (lIdx != -1) {
        updatedP = _localProducts[lIdx].copyWith(masterCategories: current);
        _localProducts[lIdx] = updatedP;
      }
      if (updatedP != null) {
        updatedMap[id] = List<String>.from(updatedP.toMap(forSupabase: true)['master_categories'] as List);
      } else {
        updatedMap[id] = current;
      }
    }

    await LocalCacheService.instance.saveProducts(_allProducts.isNotEmpty ? _allProducts : _localProducts);
    if (!_productsStreamController.isClosed) {
      _productsStreamController.add(List.unmodifiable(_allProducts.isNotEmpty ? _allProducts : _localProducts));
    }

    if (_isLocalMode || _client == null) {
      _notifyLocal();
      return;
    }

    // Sincronização com Supabase em segundo plano
    unawaited(_backgroundSyncBulkMasterCategory(updatedMap, 'bulk_remove_master_cat'));
  }

  Future<void> _backgroundSyncBulkMasterCategory(
    Map<String, List<String>> updatedMap,
    String actionType,
  ) async {
    if (_client == null || _isLocalMode) return;
    for (final entry in updatedMap.entries) {
      try {
        await _client!
            .from(AppConstants.tableProducts)
            .update({'master_categories': entry.value})
            .eq('id', entry.key);
      } catch (e) {
        debugPrint('Aviso: falha de rede ao sincronizar setor em lote no Supabase em segundo plano: $e');
        await LocalCacheService.instance.queueSyncAction({
          'action_type': actionType,
          'product_id': entry.key,
          'master_categories': entry.value,
        });
      }
    }
  }

  Future<void> deleteOperatorPin(String id) async {
    _localPins.removeWhere((p) => p.id == id);
    await LocalCacheService.instance.savePins(_localPins);
    if (!_pinsStreamController.isClosed) {
      _pinsStreamController.add(List.unmodifiable(_localPins));
    }
    if (_isLocalMode || _client == null) {
      _notifyLocal();
      return;
    }

    unawaited(_backgroundSyncDeleteOperatorPin(id));
  }

  Future<void> _backgroundSyncDeleteOperatorPin(String id) async {
    if (_client == null || _isLocalMode) return;
    try {
      if (ProductModel.uuidRegex.hasMatch(id)) {
        await _client!.from('operator_pins').delete().eq('id', id);
      }
    } catch (e) {
      debugPrint('Aviso ao sincronizar exclusão de PIN em segundo plano: $e');
      await LocalCacheService.instance.queueSyncAction({
        'action_type': 'delete_operator_pin',
        'id': id,
      });
    }
  }

  // ---------------------------------------------------------------------------
  // HISTÓRICO DE MOVIMENTAÇÕES (GRAVAÇÃO SEGURA & SINCRONIZAÇÃO HÍBRIDA)
  // ---------------------------------------------------------------------------

  Future<void> _recordMovement(StockMovementModel movement) async {
    // 1. Sempre atualiza a memória local imediatamente (resposta instantânea na UI 0ms)
    _localMovements.removeWhere((m) => m.id.isNotEmpty && m.id == movement.id);
    _localMovements.insert(0, movement);
    if (!_movementsStreamController.isClosed) {
      _movementsStreamController.add(List.unmodifiable(_localMovements));
    }

    // 2. Se conectado ao Supabase, grava no banco em segundo plano sem travar a interface
    if (!_isLocalMode && _client != null) {
      unawaited(_backgroundSyncMovement(movement));
    }
  }

  Future<void> _backgroundSyncMovement(StockMovementModel movement) async {
    if (_client == null || _isLocalMode) return;
    try {
      final payload = movement.toMap(forDatabaseInsert: true);
      final res = await _client!
          .from('stock_movements')
          .insert(payload)
          .select()
          .maybeSingle();

      if (res != null) {
        final serverMovement = StockMovementModel.fromMap(res);
        final idx = _localMovements.indexWhere((m) => m.id == movement.id);
        final merged = serverMovement.copyWith(
          notes: serverMovement.notes ?? movement.notes,
        );
        if (idx != -1) {
          _localMovements[idx] = merged;
        } else {
          _localMovements.insert(0, merged);
        }
        if (!_movementsStreamController.isClosed) {
          _movementsStreamController.add(List.unmodifiable(_localMovements));
        }
      }
    } catch (e) {
      debugPrint('Aviso: falha ao gravar stock_movements no Supabase em segundo plano: $e');
      // Fallback defensivo: se falhar com notes, target_category_name ou product_id
      try {
        final fallbackPayload = movement.toMap(forDatabaseInsert: true);
        if (e.toString().contains('target_category_name') ||
            e.toString().contains('42703') ||
            e.toString().contains('PGRST204')) {
          fallbackPayload.remove('target_category_name');
        }
        if (e.toString().contains('notes') ||
            e.toString().contains('42703') ||
            e.toString().contains('PGRST204')) {
          fallbackPayload.remove('notes');
        }
        fallbackPayload['product_id'] = null;
        final res = await _client!
            .from('stock_movements')
            .insert(fallbackPayload)
            .select()
            .maybeSingle();
        if (res != null) {
          final serverMovement = StockMovementModel.fromMap(res);
          final idx = _localMovements.indexWhere((m) => m.id == movement.id);
          final merged = serverMovement.copyWith(
            notes: serverMovement.notes ?? movement.notes,
            targetCategoryName: serverMovement.targetCategoryName ?? movement.targetCategoryName,
          );
          if (idx != -1) {
            _localMovements[idx] = merged;
            if (!_movementsStreamController.isClosed) {
              _movementsStreamController.add(List.unmodifiable(_localMovements));
            }
          }
        }
      } catch (e2) {
        debugPrint('Falha no fallback de gravação de stock_movements em segundo plano: $e2');
      }
    }
  }

  Future<List<StockMovementModel>> fetchMovements() async {
    if (_isLocalMode || _client == null) {
      return List.unmodifiable(_localMovements);
    }

    try {
      final records = await _client!
          .from('stock_movements')
          .select()
          .order('created_at', ascending: false);

      final list = (records as List)
          .map((e) => StockMovementModel.fromMap(e as Map<String, dynamic>))
          .toList();

      // Mescla com itens locais da sessão atual caso ainda não tenham sido lidos
      final serverIds = list.map((m) => m.id).toSet();
      for (final local in _localMovements) {
        if (!serverIds.contains(local.id)) {
          list.insert(0, local);
        }
      }

      _localMovements = list;
      if (!_movementsStreamController.isClosed) {
        _movementsStreamController.add(List.unmodifiable(_localMovements));
      }
      return list;
    } catch (e) {
      debugPrint('Aviso: falha ao buscar movimentações via REST: $e');
      return List.unmodifiable(_localMovements);
    }
  }

  StreamSubscription<List<Map<String, dynamic>>>? _movementsRealtimeSub;
  bool _hasInitialMovementsFetch = false;

  Stream<List<StockMovementModel>> streamMovements() {
    if (!_isLocalMode && _client != null) {
      if (!_hasInitialMovementsFetch) {
        _hasInitialMovementsFetch = true;
        unawaited(fetchMovements());
      }

      // Inicia listener realtime apenas UMA vez (evita vazar conexões a cada rebuild)
      if (_movementsRealtimeSub == null) {
        try {
          _movementsRealtimeSub = _client!
              .from('stock_movements')
              .stream(primaryKey: ['id'])
              .order('created_at', ascending: false)
              .listen(
                (records) {
                  final list = records.map((e) => StockMovementModel.fromMap(e)).toList();
                  final serverIds = list.map((m) => m.id).toSet();
                  for (final local in _localMovements) {
                    if (!serverIds.contains(local.id)) {
                      list.insert(0, local);
                    }
                  }
                  _localMovements = list;
                  if (!_movementsStreamController.isClosed) {
                    _movementsStreamController.add(List.unmodifiable(_localMovements));
                  }
                },
                onError: (err) {
                  debugPrint('Aviso no stream realtime de stock_movements: $err (fallback ativo)');
                },
              );
        } catch (e) {
          debugPrint('Erro ao iniciar realtime de stock_movements: $e');
        }
      }
    }

    return _streamWithInitial(
      () => List.unmodifiable(_localMovements),
      _movementsStreamController.stream,
    );
  }

  // ---------------------------------------------------------------------------
  // GRUPOS DE PLACAS / ITENS (N:N COM SUPORTE A PCIS COMPARTILHADAS)
  // ---------------------------------------------------------------------------

  RealtimeChannel? _productGroupsRealtimeChannel;
  RealtimeChannel? _productGroupItemsRealtimeChannel;
  bool _hasInitialProductGroupsFetch = false;

  List<ProductGroupModel> get currentProductGroups =>
      List.unmodifiable(_productGroups);

  List<ProductGroupItemModel> get currentProductGroupItems =>
      List.unmodifiable(_productGroupItems);

  Stream<List<ProductGroupModel>> streamProductGroups() {
    if (!_isLocalMode && _client != null) {
      if (!_hasInitialProductGroupsFetch) {
        _hasInitialProductGroupsFetch = true;
        unawaited(fetchProductGroups());
      }
      _subscribeProductGroupsRealtime();
    }
    return _streamWithInitial(
      () => List.unmodifiable(_productGroups),
      _productGroupsStreamController.stream,
    );
  }

  Stream<List<ProductGroupItemModel>> streamProductGroupItems() {
    if (!_isLocalMode && _client != null) {
      if (!_hasInitialProductGroupsFetch) {
        _hasInitialProductGroupsFetch = true;
        unawaited(fetchProductGroups());
      }
      _subscribeProductGroupsRealtime();
    }
    return _streamWithInitial(
      () => List.unmodifiable(_productGroupItems),
      _productGroupItemsStreamController.stream,
    );
  }

  void _rebuildGroupCachesIfNeeded() {
    if (_groupsByProductIdCache != null && _itemsByGroupIdCache != null) return;
    final groupById = {for (final g in _productGroups) g.id: g};
    final byProduct = <String, List<ProductGroupModel>>{};
    final byGroup = <String, List<ProductGroupItemModel>>{};

    for (final link in _productGroupItems) {
      final grp = groupById[link.groupId];
      if (grp == null) continue;
      (byGroup[link.groupId] ??= []).add(link);
      final list = byProduct[link.productId] ??= [];
      if (!list.any((g) => g.id == grp.id)) {
        list.add(grp);
      }
    }

    for (final list in byGroup.values) {
      list.sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    }
    for (final list in byProduct.values) {
      list.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    }

    _groupsByProductIdCache = byProduct;
    _itemsByGroupIdCache = byGroup;
  }

  /// Busca O(1) de todos os grupos aos quais [productId] pertence (usado nos cards).
  List<ProductGroupModel> getGroupsForProduct(String productId) {
    _rebuildGroupCachesIfNeeded();
    return List.unmodifiable(_groupsByProductIdCache?[productId] ?? const []);
  }

  /// Retorna os vínculos detalhados (incluindo categoria específica, se houver) de [productId].
  List<({ProductGroupModel group, ProductGroupItemModel link})> getGroupLinksForProduct(
    String productId,
  ) {
    final groupById = {for (final g in _productGroups) g.id: g};
    final result = <({ProductGroupModel group, ProductGroupItemModel link})>[];
    for (final link in _productGroupItems) {
      if (link.productId != productId) continue;
      final grp = groupById[link.groupId];
      if (grp == null) continue;
      result.add((group: grp, link: link));
    }
    result.sort((a, b) => a.group.name.toLowerCase().compareTo(b.group.name.toLowerCase()));
    return result;
  }

  /// Retorna outros grupos que compartilham o MESMO saldo de [productId]
  /// (considerando [categoryKey]: duas categorias diferentes do mesmo item NÃO se sobrepõem).
  List<ProductGroupModel> getSharedGroupsForProduct(
    String productId, {
    String? excludeGroupId,
    String? categoryKey,
  }) {
    final cleanCat = ProductGroupItemModel.normalizeCategoryKey(categoryKey);
    final probe = ProductGroupItemModel(
      id: '',
      groupId: excludeGroupId ?? '',
      productId: productId,
      categoryKey: cleanCat,
    );
    final groupById = {for (final g in _productGroups) g.id: g};
    final result = <ProductGroupModel>[];
    final seen = <String>{};
    for (final link in _productGroupItems) {
      if (excludeGroupId != null && link.groupId == excludeGroupId) continue;
      if (!probe.overlapsStockWith(link)) continue;
      final grp = groupById[link.groupId];
      if (grp != null && seen.add(grp.id)) {
        result.add(grp);
      }
    }
    result.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return result;
  }

  /// Retorna todos os vínculos de itens pertencentes ao grupo [groupId].
  List<ProductGroupItemModel> getItemsForGroup(String groupId) {
    _rebuildGroupCachesIfNeeded();
    return List.unmodifiable(_itemsByGroupIdCache?[groupId] ?? const []);
  }

  ProductGroupModel? getGroupById(String groupId) {
    for (final g in _productGroups) {
      if (g.id == groupId) return g;
    }
    return null;
  }

  /// Calcula o total consolidado de unidades de um grupo (respeitando vínculos por categoria específica).
  double computeGroupTotalQuantity(String groupId) {
    final links = getItemsForGroup(groupId);
    double sum = 0;
    final seen = <String>{};
    for (final link in links) {
      if (!seen.add(link.uniqueLinkKey)) continue;
      final prod = getProductById(link.productId);
      if (prod != null && !prod.isArchived) {
        sum += link.effectiveQuantityFor(prod);
      }
    }
    return (sum * 1000).roundToDouble() / 1000;
  }

  Future<void> fetchProductGroups() async {
    if (_isLocalMode || _client == null) return;
    try {
      final groupsRes = await _client!
          .from(AppConstants.tableProductGroups)
          .select()
          .order('name', ascending: true);
      final itemsRes = await _client!
          .from(AppConstants.tableProductGroupItems)
          .select()
          .order('sort_order', ascending: true);

      _productGroups = (groupsRes as List)
          .map((e) => ProductGroupModel.fromMap(e as Map<String, dynamic>))
          .toList();
      _productGroupItems = (itemsRes as List)
          .map((e) => ProductGroupItemModel.fromMap(e as Map<String, dynamic>))
          .toList();
      _invalidateGroupCaches();

      await LocalCacheService.instance.saveProductGroups(_productGroups);
      await LocalCacheService.instance.saveProductGroupItems(_productGroupItems);

      if (!_productGroupsStreamController.isClosed) {
        _productGroupsStreamController.add(List.unmodifiable(_productGroups));
      }
      if (!_productGroupItemsStreamController.isClosed) {
        _productGroupItemsStreamController.add(List.unmodifiable(_productGroupItems));
      }
    } catch (e) {
      debugPrint('Aviso ao buscar product_groups do Supabase (rode a migração SQL se ainda não rodou): $e');
    }
  }

  void _subscribeProductGroupsRealtime() {
    if (_client == null) return;
    _productGroupsRealtimeChannel ??= _client!
        .channel('public:product_groups_live')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: AppConstants.tableProductGroups,
          callback: (_) => unawaited(fetchProductGroups()),
        )
        .subscribe();

    _productGroupItemsRealtimeChannel ??= _client!
        .channel('public:product_group_items_live')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: AppConstants.tableProductGroupItems,
          callback: (_) => unawaited(fetchProductGroups()),
        )
        .subscribe();
  }

  /// Resolve a cor hexadecimal do setor associado ao grupo.
  String getSectorColorHex(String masterCategory) {
    final clean = masterCategory.trim().toLowerCase();
    if (clean.isEmpty || clean == 'todas') return '#2563EB';
    return getMasterCategoryById(clean).colorHex ?? '#2563EB';
  }

  Future<ProductGroupModel> createProductGroup({
    required String name,
    String? description,
    String masterCategory = 'eletronica',
    String? colorHex,
    num minQuantity = 0,
    num suggestedPurchaseQuantity = 0,
    List<({String productId, String? stageLabel})> initialItems = const [],
    List<GroupItemInput> initialEntries = const [],
  }) async {
    final cleanName = name.trim();
    if (cleanName.isEmpty) {
      throw Exception('Informe um nome para o grupo.');
    }
    if (_productGroups.any((g) => g.name.toLowerCase() == cleanName.toLowerCase())) {
      throw Exception('Já existe um grupo chamado "$cleanName".');
    }
    if (minQuantity < 0 || suggestedPurchaseQuantity < 0) {
      throw Exception('As quantidades mínima e sugerida de compra não podem ser negativas.');
    }

    final cleanSector = masterCategory.trim().toLowerCase();
    final resolvedColorHex = (colorHex != null && colorHex.trim().isNotEmpty)
        ? colorHex.trim()
        : getSectorColorHex(cleanSector);

    final now = DateTime.now();
    final tempId = 'grp-${now.microsecondsSinceEpoch}';
    final newGroup = ProductGroupModel(
      id: tempId,
      name: cleanName,
      description: (description != null && description.trim().isNotEmpty)
          ? description.trim()
          : null,
      masterCategory: cleanSector,
      colorHex: resolvedColorHex,
      minQuantity: (minQuantity.toDouble() * 1000).roundToDouble() / 1000,
      suggestedPurchaseQuantity:
          (suggestedPurchaseQuantity.toDouble() * 1000).roundToDouble() / 1000,
      createdAt: now,
      updatedAt: now,
    );

    _productGroups.add(newGroup);
    _productGroups.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

    final combinedEntries = <GroupItemInput>[
      ...initialEntries,
      ...initialItems.map((e) => GroupItemInput(
            productId: e.productId,
            stageLabel: e.stageLabel,
          )),
    ];

    final List<ProductGroupItemModel> createdLinks = [];
    final seenKeys = <String>{};
    for (int i = 0; i < combinedEntries.length; i++) {
      final entry = combinedEntries[i];
      if (!seenKeys.add(entry.uniqueLinkKey)) continue;
      createdLinks.add(ProductGroupItemModel(
        id: 'grpi-${now.microsecondsSinceEpoch}-$i',
        groupId: newGroup.id,
        productId: entry.productId,
        stageLabel: (entry.stageLabel != null && entry.stageLabel!.trim().isNotEmpty)
            ? entry.stageLabel!.trim()
            : null,
        categoryKey: entry.normalizedCategoryKey,
        excludeFromNeedReport: entry.excludeFromNeedReport,
        sortOrder: createdLinks.length,
        createdAt: now,
      ));
    }
    _productGroupItems.addAll(createdLinks);
    _invalidateGroupCaches();

    await LocalCacheService.instance.saveProductGroups(_productGroups);
    await LocalCacheService.instance.saveProductGroupItems(_productGroupItems);
    _emitGroupStreams();

    if (_isLocalMode || _client == null) {
      return newGroup;
    }

    unawaited(_backgroundSyncCreateProductGroup(newGroup, createdLinks));
    return newGroup;
  }

  Future<void> _backgroundSyncCreateProductGroup(
    ProductGroupModel localGroup,
    List<ProductGroupItemModel> localLinks,
  ) async {
    if (_client == null || _isLocalMode) return;
    final payload = localGroup.toMap(forDatabaseInsert: true);
    Map<String, dynamic>? res;
    try {
      res = await _client!
          .from(AppConstants.tableProductGroups)
          .insert(payload)
          .select()
          .maybeSingle();
    } catch (e) {
      if (e.toString().contains('min_quantity') ||
          e.toString().contains('suggested_purchase_quantity') ||
          e.toString().contains('PGRST204')) {
        payload.remove('min_quantity');
        payload.remove('suggested_purchase_quantity');
        try {
          res = await _client!
              .from(AppConstants.tableProductGroups)
              .insert(payload)
              .select()
              .maybeSingle();
        } catch (e2) {
          debugPrint('Aviso ao sincronizar criação de grupo no Supabase (fallback): $e2');
        }
      } else {
        debugPrint('Aviso ao sincronizar criação de grupo no Supabase: $e');
      }
    }

    if (res != null) {
      final serverGroup = ProductGroupModel.fromMap(res).copyWith(
        minQuantity: res.containsKey('min_quantity') ? null : localGroup.minQuantity,
        suggestedPurchaseQuantity: res.containsKey('suggested_purchase_quantity')
            ? null
            : localGroup.suggestedPurchaseQuantity,
      );
      // Substitui ID temporário pelo UUID real do servidor
      final gIdx = _productGroups.indexWhere((g) => g.id == localGroup.id);
      if (gIdx != -1) {
        _productGroups[gIdx] = serverGroup;
      }
      final updatedLinks = <ProductGroupItemModel>[];
      for (int i = 0; i < _productGroupItems.length; i++) {
        if (_productGroupItems[i].groupId == localGroup.id) {
          final migrated = _productGroupItems[i].copyWith(groupId: serverGroup.id);
          _productGroupItems[i] = migrated;
          updatedLinks.add(migrated);
        }
      }
      _invalidateGroupCaches();
      await LocalCacheService.instance.saveProductGroups(_productGroups);
      await LocalCacheService.instance.saveProductGroupItems(_productGroupItems);
      _emitGroupStreams();

      if (updatedLinks.isNotEmpty) {
        await _syncGroupItemsToSupabase(serverGroup.id, updatedLinks);
      }
    }
  }

  Future<ProductGroupModel> updateProductGroup(ProductGroupModel group) async {
    final cleanName = group.name.trim();
    if (cleanName.isEmpty) {
      throw Exception('O nome do grupo não pode ser vazio.');
    }
    if (_productGroups.any((g) => g.id != group.id && g.name.toLowerCase() == cleanName.toLowerCase())) {
      throw Exception('Já existe outro grupo chamado "$cleanName".');
    }
    if (group.minQuantity < 0 || group.suggestedPurchaseQuantity < 0) {
      throw Exception('As quantidades mínima e sugerida de compra não podem ser negativas.');
    }

    final cleanSector = group.masterCategory.trim().toLowerCase();
    final updated = group.copyWith(
      name: cleanName,
      masterCategory: cleanSector,
      colorHex: getSectorColorHex(cleanSector),
      updatedAt: DateTime.now(),
    );
    final idx = _productGroups.indexWhere((g) => g.id == updated.id);
    if (idx != -1) {
      _productGroups[idx] = updated;
      _productGroups.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    }
    _invalidateGroupCaches();
    await LocalCacheService.instance.saveProductGroups(_productGroups);
    _emitGroupStreams();

    if (!_isLocalMode && _client != null && ProductModel.uuidRegex.hasMatch(updated.id)) {
      unawaited(_backgroundSyncUpdateProductGroup(updated));
    }
    return updated;
  }

  Future<void> _backgroundSyncUpdateProductGroup(ProductGroupModel updated) async {
    if (_client == null || _isLocalMode) return;
    final payload = <String, dynamic>{
      'name': updated.name,
      'description': updated.description,
      'master_category': updated.masterCategory,
      'color': updated.colorHex,
      'min_quantity': updated.minQuantity,
      'suggested_purchase_quantity': updated.suggestedPurchaseQuantity,
    };
    try {
      await _client!
          .from(AppConstants.tableProductGroups)
          .update(payload)
          .eq('id', updated.id);
    } catch (e) {
      if (e.toString().contains('min_quantity') ||
          e.toString().contains('suggested_purchase_quantity') ||
          e.toString().contains('PGRST204')) {
        payload.remove('min_quantity');
        payload.remove('suggested_purchase_quantity');
        try {
          await _client!
              .from(AppConstants.tableProductGroups)
              .update(payload)
              .eq('id', updated.id);
          return;
        } catch (_) {}
      }
      debugPrint('Aviso ao atualizar grupo no Supabase: $e');
    }
  }

  /// Exclui um grupo (os produtos continuam intactos no estoque).
  Future<void> deleteProductGroup(String groupId) async {
    _productGroups.removeWhere((g) => g.id == groupId);
    _productGroupItems.removeWhere((l) => l.groupId == groupId);
    _invalidateGroupCaches();
    await LocalCacheService.instance.saveProductGroups(_productGroups);
    await LocalCacheService.instance.saveProductGroupItems(_productGroupItems);
    _emitGroupStreams();

    if (!_isLocalMode && _client != null && ProductModel.uuidRegex.hasMatch(groupId)) {
      unawaited(_client!
          .from(AppConstants.tableProductGroups)
          .delete()
          .eq('id', groupId)
          .then((_) {})
          .catchError((e) => debugPrint('Aviso ao excluir grupo no Supabase: $e')));
    }
  }

  /// Substitui a lista de itens/estados (ou categorias específicas) vinculados a um grupo.
  Future<void> setGroupItems(
    String groupId,
    List<GroupItemInput> entries,
  ) async {
    final now = DateTime.now();
    _productGroupItems.removeWhere((l) => l.groupId == groupId);

    final List<ProductGroupItemModel> newLinks = [];
    final seen = <String>{};
    for (int i = 0; i < entries.length; i++) {
      final entry = entries[i];
      if (!seen.add(entry.uniqueLinkKey)) continue;
      newLinks.add(ProductGroupItemModel(
        id: 'grpi-${now.microsecondsSinceEpoch}-$i',
        groupId: groupId,
        productId: entry.productId,
        stageLabel: (entry.stageLabel != null && entry.stageLabel!.trim().isNotEmpty)
            ? entry.stageLabel!.trim()
            : null,
        categoryKey: entry.normalizedCategoryKey,
        excludeFromNeedReport: entry.excludeFromNeedReport,
        sortOrder: newLinks.length,
        createdAt: now,
      ));
    }
    _productGroupItems.addAll(newLinks);
    _invalidateGroupCaches();
    await LocalCacheService.instance.saveProductGroupItems(_productGroupItems);
    _emitGroupStreams();

    if (!_isLocalMode && _client != null && ProductModel.uuidRegex.hasMatch(groupId)) {
      unawaited(_syncGroupItemsToSupabase(groupId, newLinks));
    }
  }

  /// Reordena os itens dentro de um mesmo grupo (arrastar e soltar), persistindo `sortOrder`.
  Future<void> reorderGroupItems(
    String groupId,
    List<String> orderedLinkIds,
  ) async {
    final existing = getItemsForGroup(groupId);
    if (existing.length < 2) return;

    final byId = {for (final l in existing) l.id: l};
    final reordered = <ProductGroupItemModel>[];
    final seenIds = <String>{};

    for (final lid in orderedLinkIds) {
      final match = byId[lid];
      if (match != null && seenIds.add(lid)) {
        reordered.add(match.copyWith(sortOrder: reordered.length));
      }
    }
    // Garante que qualquer link que não estava visível (ex: arquivado) seja preservado no final
    for (final l in existing) {
      if (seenIds.add(l.id)) {
        reordered.add(l.copyWith(sortOrder: reordered.length));
      }
    }

    _productGroupItems.removeWhere((l) => l.groupId == groupId);
    _productGroupItems.addAll(reordered);
    _invalidateGroupCaches();
    // Emite imediatamente (síncrono) antes de gravar em disco para o ReorderableListView
    // não voltar à ordem antiga no frame em que o item é solto.
    _emitGroupStreams();
    await LocalCacheService.instance.saveProductGroupItems(_productGroupItems);

    if (!_isLocalMode && _client != null && ProductModel.uuidRegex.hasMatch(groupId)) {
      unawaited(_syncReorderGroupItemsToSupabase(groupId, reordered));
    }
  }

  /// Atualiza apenas `sort_order` no Supabase sem apagar/reinserir linhas (evita flash no Realtime).
  Future<void> _syncReorderGroupItemsToSupabase(
    String groupId,
    List<ProductGroupItemModel> reordered,
  ) async {
    if (_client == null || _isLocalMode) return;
    if (!ProductModel.uuidRegex.hasMatch(groupId)) return;

    final allHaveUuids =
        reordered.isNotEmpty && reordered.every((l) => ProductModel.uuidRegex.hasMatch(l.id));
    if (!allHaveUuids) {
      await _syncGroupItemsToSupabase(groupId, reordered);
      return;
    }

    try {
      for (final link in reordered) {
        await _client!
            .from(AppConstants.tableProductGroupItems)
            .update({'sort_order': link.sortOrder})
            .eq('id', link.id);
      }
    } catch (e) {
      debugPrint('Aviso ao sincronizar reordenação de itens no Supabase: $e');
      await _syncGroupItemsToSupabase(groupId, reordered);
    }
  }

  /// Marca ou desmarca um item dentro de um grupo para ficar fora dos Relatórios de Necessidade.
  Future<void> setGroupItemExcludeFromNeedReport({
    required String groupId,
    required String linkId,
    required bool exclude,
  }) async {
    final idx = _productGroupItems.indexWhere(
      (l) => l.groupId == groupId && l.id == linkId,
    );
    if (idx == -1) return;

    final updated = _productGroupItems[idx].copyWith(excludeFromNeedReport: exclude);
    _productGroupItems[idx] = updated;
    _invalidateGroupCaches();
    _emitGroupStreams();
    await LocalCacheService.instance.saveProductGroupItems(_productGroupItems);

    if (!_isLocalMode && _client != null && ProductModel.uuidRegex.hasMatch(groupId)) {
      unawaited(_syncUpdateGroupItemExcludeNeedToSupabase(groupId, updated));
    }
  }

  Future<void> _syncUpdateGroupItemExcludeNeedToSupabase(
    String groupId,
    ProductGroupItemModel updated,
  ) async {
    if (_client == null || _isLocalMode) return;
    if (!ProductModel.uuidRegex.hasMatch(updated.id)) {
      await _syncGroupItemsToSupabase(groupId, getItemsForGroup(groupId));
      return;
    }
    try {
      await _client!
          .from(AppConstants.tableProductGroupItems)
          .update({'exclude_from_need_report': updated.excludeFromNeedReport})
          .eq('id', updated.id);
    } catch (e) {
      // Fallback caso a coluna `exclude_from_need_report` ainda não exista no Supabase
      if (e.toString().contains('exclude_from_need_report') ||
          e.toString().contains('PGRST204')) {
        try {
          await _client!
              .from(AppConstants.tableProductGroupItems)
              .update({
                'stage_label': updated.encodeStageLabelForFallback(
                  includeCategoryMarker: false,
                  includeExcludeMarker: true,
                ),
              })
              .eq('id', updated.id);
        } catch (e2) {
          debugPrint('Aviso ao sincronizar flag de necessidade (fallback): $e2');
          await _syncGroupItemsToSupabase(groupId, getItemsForGroup(groupId));
        }
      } else {
        debugPrint('Aviso ao sincronizar flag de necessidade no Supabase: $e');
      }
    }
  }

  /// Atualiza todos os grupos aos quais um produto específico pertence (usado no formulário de produto).
  Future<void> setProductGroups(String productId, List<String> targetGroupIds) async {
    final targetSet = targetGroupIds.toSet();
    final existingByGroup = <String, ProductGroupItemModel>{};
    for (final link in _productGroupItems) {
      if (link.productId == productId) {
        existingByGroup[link.groupId] = link;
      }
    }

    final removedGroups = <String>[];
    final addedLinks = <ProductGroupItemModel>[];

    _productGroupItems.removeWhere((link) {
      if (link.productId == productId && !targetSet.contains(link.groupId)) {
        removedGroups.add(link.groupId);
        return true;
      }
      return false;
    });

    final now = DateTime.now();
    int seq = 0;
    for (final gid in targetSet) {
      if (!existingByGroup.containsKey(gid)) {
        final nextOrder = _productGroupItems.where((l) => l.groupId == gid).length;
        final newLink = ProductGroupItemModel(
          id: 'grpi-${now.microsecondsSinceEpoch}-${seq++}',
          groupId: gid,
          productId: productId,
          sortOrder: nextOrder,
          createdAt: now,
        );
        _productGroupItems.add(newLink);
        addedLinks.add(newLink);
      }
    }

    _invalidateGroupCaches();
    await LocalCacheService.instance.saveProductGroupItems(_productGroupItems);
    _emitGroupStreams();

    if (!_isLocalMode && _client != null && ProductModel.uuidRegex.hasMatch(productId)) {
      unawaited(_syncProductGroupsToSupabase(productId, removedGroups, addedLinks));
    }
  }

  Future<void> removeProductFromGroup(
    String groupId,
    String productId, {
    String? linkId,
    String? categoryKey,
  }) async {
    final cleanCat = ProductGroupItemModel.normalizeCategoryKey(categoryKey);
    if (linkId != null && linkId.isNotEmpty) {
      _productGroupItems.removeWhere((l) => l.groupId == groupId && l.id == linkId);
    } else if (cleanCat != null) {
      _productGroupItems.removeWhere(
        (l) =>
            l.groupId == groupId &&
            l.productId == productId &&
            ProductGroupItemModel.normalizeCategoryKey(l.categoryKey) == cleanCat,
      );
    } else {
      _productGroupItems.removeWhere((l) => l.groupId == groupId && l.productId == productId);
    }

    final remainingForGroup = _productGroupItems.where((l) => l.groupId == groupId).toList()
      ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    for (int i = 0; i < remainingForGroup.length; i++) {
      final idx = _productGroupItems.indexWhere((l) => l.id == remainingForGroup[i].id);
      if (idx != -1) {
        _productGroupItems[idx] = remainingForGroup[i].copyWith(sortOrder: i);
      }
    }

    _invalidateGroupCaches();
    await LocalCacheService.instance.saveProductGroupItems(_productGroupItems);
    _emitGroupStreams();

    if (!_isLocalMode && _client != null && ProductModel.uuidRegex.hasMatch(groupId)) {
      final updatedGroupLinks = getItemsForGroup(groupId);
      unawaited(_syncGroupItemsToSupabase(groupId, updatedGroupLinks));
    }
  }

  Future<void> _syncGroupItemsToSupabase(
    String groupId,
    List<ProductGroupItemModel> links,
  ) async {
    if (_client == null || _isLocalMode) return;
    if (!ProductModel.uuidRegex.hasMatch(groupId)) return;
    try {
      await _client!
          .from(AppConstants.tableProductGroupItems)
          .delete()
          .eq('group_id', groupId);

      final validLinks = links.where((l) => ProductModel.uuidRegex.hasMatch(l.productId)).toList();
      if (validLinks.isEmpty) return;

      final rowsFull = validLinks
          .map((l) => {
                'group_id': groupId,
                'product_id': l.productId,
                'category_key': ProductGroupItemModel.normalizeCategoryKey(l.categoryKey) ?? '',
                'exclude_from_need_report': l.excludeFromNeedReport,
                if (l.stageLabel != null && l.stageLabel!.isNotEmpty)
                  'stage_label': l.stageLabel,
                'sort_order': l.sortOrder,
              })
          .toList();

      try {
        await _client!.from(AppConstants.tableProductGroupItems).insert(rowsFull);
      } catch (e) {
        final msg = e.toString();
        final missingExcludeCol = msg.contains('exclude_from_need_report');
        final missingCatCol = msg.contains('category_key');
        // Fallback 1: tem `category_key` mas ainda não tem `exclude_from_need_report`
        if (missingExcludeCol && !missingCatCol) {
          final rowsWithoutExclude = validLinks
              .map((l) {
                final encodedStage = l.encodeStageLabelForFallback(
                  includeCategoryMarker: false,
                  includeExcludeMarker: true,
                );
                return {
                  'group_id': groupId,
                  'product_id': l.productId,
                  'category_key': ProductGroupItemModel.normalizeCategoryKey(l.categoryKey) ?? '',
                  if (encodedStage != null && encodedStage.isNotEmpty)
                    'stage_label': encodedStage,
                  'sort_order': l.sortOrder,
                };
              })
              .toList();
          await _client!.from(AppConstants.tableProductGroupItems).insert(rowsWithoutExclude);
        } else if (missingCatCol || missingExcludeCol || msg.contains('PGRST204')) {
          // Fallback 2: banco ainda sem `category_key` e/ou `exclude_from_need_report`
          final seenFallbackProducts = <String>{};
          final fallbackRows = <Map<String, dynamic>>[];
          for (final l in validLinks) {
            if (!seenFallbackProducts.add(l.productId)) continue;
            final encodedStage = l.encodeStageLabelForFallback(
              includeCategoryMarker: true,
              includeExcludeMarker: true,
            );
            fallbackRows.add({
              'group_id': groupId,
              'product_id': l.productId,
              if (encodedStage != null && encodedStage.isNotEmpty)
                'stage_label': encodedStage,
              'sort_order': l.sortOrder,
            });
          }
          if (fallbackRows.isNotEmpty) {
            await _client!.from(AppConstants.tableProductGroupItems).insert(fallbackRows);
          }
        } else {
          rethrow;
        }
      }
    } catch (e) {
      debugPrint('Aviso ao sincronizar itens do grupo no Supabase: $e');
    }
  }

  Future<void> _syncProductGroupsToSupabase(
    String productId,
    List<String> removedGroupIds,
    List<ProductGroupItemModel> addedLinks,
  ) async {
    if (_client == null || _isLocalMode) return;
    try {
      for (final gid in removedGroupIds) {
        if (!ProductModel.uuidRegex.hasMatch(gid)) continue;
        await _client!
            .from(AppConstants.tableProductGroupItems)
            .delete()
            .eq('group_id', gid)
            .eq('product_id', productId);
      }
      final validAdded = addedLinks.where((l) => ProductModel.uuidRegex.hasMatch(l.groupId)).toList();
      if (validAdded.isNotEmpty) {
        final rowsWithCategory = validAdded
            .map((l) => {
                  'group_id': l.groupId,
                  'product_id': productId,
                  'category_key': ProductGroupItemModel.normalizeCategoryKey(l.categoryKey) ?? '',
                  if (l.stageLabel != null && l.stageLabel!.isNotEmpty)
                    'stage_label': l.stageLabel,
                  'sort_order': l.sortOrder,
                })
            .toList();
        try {
          await _client!
              .from(AppConstants.tableProductGroupItems)
              .upsert(rowsWithCategory, onConflict: 'group_id,product_id,category_key');
        } catch (e) {
          final fallbackRows = validAdded
              .map((l) => {
                    'group_id': l.groupId,
                    'product_id': productId,
                    if (l.stageLabel != null && l.stageLabel!.isNotEmpty)
                      'stage_label': l.stageLabel,
                    'sort_order': l.sortOrder,
                  })
              .toList();
          await _client!
              .from(AppConstants.tableProductGroupItems)
              .upsert(fallbackRows, onConflict: 'group_id,product_id');
        }
      }
    } catch (e) {
      debugPrint('Aviso ao sincronizar grupos do produto no Supabase: $e');
    }
  }

  void _emitGroupStreams() {
    if (!_productGroupsStreamController.isClosed) {
      _productGroupsStreamController.add(List.unmodifiable(_productGroups));
    }
    if (!_productGroupItemsStreamController.isClosed) {
      _productGroupItemsStreamController.add(List.unmodifiable(_productGroupItems));
    }
  }

  // ---------------------------------------------------------------------------
  // INSUMOS / LISTA DE MATERIAIS (BOM INFORMATIVO - SEM MOVIMENTAR ESTOQUE)
  // ---------------------------------------------------------------------------

  RealtimeChannel? _bomRealtimeChannel;
  bool _hasInitialBomFetch = false;

  List<ProductBomItemModel> get currentBomItems => List.unmodifiable(_bomItems);

  Stream<List<ProductBomItemModel>> streamBomItems() {
    if (!_isLocalMode && _client != null) {
      if (!_hasInitialBomFetch) {
        _hasInitialBomFetch = true;
        unawaited(fetchBomItems());
      }
      _subscribeBomItemsRealtime();
    }
    return _streamWithInitial(
      () => List.unmodifiable(_bomItems),
      _bomItemsStreamController.stream,
    );
  }

  void _rebuildBomCacheIfNeeded() {
    if (_bomByParentIdCache != null) return;
    final byParent = <String, List<ProductBomItemModel>>{};
    for (final item in _bomItems) {
      (byParent[item.parentProductId] ??= []).add(item);
    }
    for (final list in byParent.values) {
      list.sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    }
    _bomByParentIdCache = byParent;
  }

  /// Busca O(1) dos insumos cadastrados para o item [parentProductId].
  List<ProductBomItemModel> getBomItemsForProduct(String parentProductId) {
    _rebuildBomCacheIfNeeded();
    return List.unmodifiable(_bomByParentIdCache?[parentProductId] ?? const []);
  }

  bool hasBomItems(String parentProductId) {
    _rebuildBomCacheIfNeeded();
    return (_bomByParentIdCache?[parentProductId]?.isNotEmpty) ?? false;
  }

  Future<void> fetchBomItems() async {
    if (_isLocalMode || _client == null) return;
    try {
      final res = await _client!
          .from(AppConstants.tableProductBomItems)
          .select()
          .order('sort_order', ascending: true);

      _bomItems = (res as List)
          .map((e) => ProductBomItemModel.fromMap(e as Map<String, dynamic>))
          .toList();
      _invalidateBomCache();
      await LocalCacheService.instance.saveProductBomItems(_bomItems);
      if (!_bomItemsStreamController.isClosed) {
        _bomItemsStreamController.add(List.unmodifiable(_bomItems));
      }
    } catch (e) {
      debugPrint('Aviso ao buscar product_bom_items do Supabase (rode a migração SQL de insumos): $e');
    }
  }

  void _subscribeBomItemsRealtime() {
    if (_client == null || _bomRealtimeChannel != null) return;
    _bomRealtimeChannel = _client!
        .channel('public:product_bom_items_live')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: AppConstants.tableProductBomItems,
          callback: (_) => unawaited(fetchBomItems()),
        )
        .subscribe();
  }

  /// Define a lista completa de insumos (opcional/informativa) de um produto,
  /// incluindo os insumos substitutos autorizados especificamente para este produto.
  Future<void> setProductBomItems(
    String parentProductId,
    List<({String componentProductId, double quantityPerUnit, String? notes})> entries, {
    Map<String, List<String>>? substitutesByComponentId,
  }) async {
    final now = DateTime.now();
    _bomItems.removeWhere((b) => b.parentProductId == parentProductId);

    final List<ProductBomItemModel> newRows = [];
    final seenComponents = <String>{};
    for (int i = 0; i < entries.length; i++) {
      final entry = entries[i];
      if (entry.componentProductId == parentProductId) continue;
      if (!seenComponents.add(entry.componentProductId)) continue;
      final cleanQty = (entry.quantityPerUnit * 1000).roundToDouble() / 1000;
      if (cleanQty <= 0) continue;

      final cleanSubs = ProductBomItemModel.sanitizeSubstituteIds(
        substitutesByComponentId?[entry.componentProductId] ?? const [],
        parentProductId: parentProductId,
        componentProductId: entry.componentProductId,
      );

      newRows.add(ProductBomItemModel(
        id: 'bom-${now.microsecondsSinceEpoch}-$i',
        parentProductId: parentProductId,
        componentProductId: entry.componentProductId,
        quantityPerUnit: cleanQty,
        notes: ProductBomItemModel.stripMetadataTags(entry.notes),
        sortOrder: i,
        substituteProductIds: cleanSubs,
        createdAt: now,
      ));
    }

    _bomItems.addAll(newRows);
    _invalidateBomCache();
    await LocalCacheService.instance.saveProductBomItems(_bomItems);
    if (!_bomItemsStreamController.isClosed) {
      _bomItemsStreamController.add(List.unmodifiable(_bomItems));
    }

    if (!_isLocalMode &&
        _client != null &&
        ProductModel.uuidRegex.hasMatch(parentProductId)) {
      unawaited(_syncBomItemsToSupabase(parentProductId, newRows));
    }
  }

  Future<void> _syncBomItemsToSupabase(
    String parentProductId,
    List<ProductBomItemModel> rows,
  ) async {
    if (_client == null || _isLocalMode) return;
    try {
      await _client!
          .from(AppConstants.tableProductBomItems)
          .delete()
          .eq('parent_product_id', parentProductId);

      final validEntries = rows
          .where((r) => ProductModel.uuidRegex.hasMatch(r.componentProductId))
          .toList();

      if (validEntries.isEmpty) return;

      final rowsWithColumn = validEntries.map((r) {
        final validSubs = r.substituteProductIds
            .where((id) => ProductModel.uuidRegex.hasMatch(id))
            .toList();
        return {
          'parent_product_id': parentProductId,
          'component_product_id': r.componentProductId,
          'quantity_per_unit': r.quantityPerUnit,
          if (r.notes != null && r.notes!.isNotEmpty) 'notes': r.notes,
          'sort_order': r.sortOrder,
          'substitute_product_ids': validSubs,
        };
      }).toList();

      try {
        await _client!.from(AppConstants.tableProductBomItems).insert(rowsWithColumn);
      } catch (insertErr) {
        // Fallback automático caso a coluna `substitute_product_ids` ainda não exista
        // no banco do Supabase: preserva os substitutos via metadado em `notes` (zero SQL obrigatório).
        final errText = insertErr.toString().toLowerCase();
        if (errText.contains('substitute_product_ids') ||
            errText.contains('pgrst204') ||
            errText.contains('42703') ||
            errText.contains('column')) {
          final fallbackRows = validEntries.map((r) {
            final validSubs = r.substituteProductIds
                .where((id) => ProductModel.uuidRegex.hasMatch(id))
                .toList();
            final encodedNotes = ProductBomItemModel.encodeNotesWithSubstitutes(
              r.notes,
              validSubs,
            );
            return {
              'parent_product_id': parentProductId,
              'component_product_id': r.componentProductId,
              'quantity_per_unit': r.quantityPerUnit,
              if (encodedNotes != null && encodedNotes.isNotEmpty) 'notes': encodedNotes,
              'sort_order': r.sortOrder,
            };
          }).toList();
          await _client!.from(AppConstants.tableProductBomItems).insert(fallbackRows);
        } else {
          rethrow;
        }
      }
    } catch (e) {
      debugPrint('Aviso ao sincronizar insumos (BOM) no Supabase: $e');
    }
  }

  // ---------------------------------------------------------------------------
  // INSUMOS SUBSTITUTOS (RELATÓRIO DE NECESSIDADE)
  // ---------------------------------------------------------------------------

  RealtimeChannel? _substitutesRealtimeChannel;
  bool _hasInitialSubstitutesFetch = false;

  List<ProductSubstituteModel> get currentProductSubstitutes =>
      List.unmodifiable(_productSubstitutes);

  Stream<List<ProductSubstituteModel>> streamProductSubstitutes() {
    if (!_isLocalMode && _client != null) {
      if (!_hasInitialSubstitutesFetch) {
        _hasInitialSubstitutesFetch = true;
        unawaited(fetchProductSubstitutes());
      }
      _subscribeProductSubstitutesRealtime();
    }
    return _streamWithInitial(
      () => List.unmodifiable(_productSubstitutes),
      _productSubstitutesStreamController.stream,
    );
  }

  void _rebuildSubstitutesCacheIfNeeded() {
    if (_substitutesByPrimaryIdCache != null) return;
    final byPrimary = <String, List<ProductSubstituteModel>>{};
    for (final item in _productSubstitutes) {
      (byPrimary[item.primaryProductId] ??= []).add(item);
    }
    for (final list in byPrimary.values) {
      list.sort((a, b) => a.priority.compareTo(b.priority));
    }
    _substitutesByPrimaryIdCache = byPrimary;
  }

  /// Retorna os substitutos cadastrados (ordenados por prioridade) para [primaryProductId].
  List<ProductSubstituteModel> getSubstitutesForProduct(String primaryProductId) {
    _rebuildSubstitutesCacheIfNeeded();
    return List.unmodifiable(_substitutesByPrimaryIdCache?[primaryProductId] ?? const []);
  }

  Future<void> fetchProductSubstitutes() async {
    if (_isLocalMode || _client == null) return;
    try {
      final res = await _client!
          .from(AppConstants.tableProductSubstitutes)
          .select()
          .order('priority', ascending: true);

      _productSubstitutes = (res as List)
          .map((e) => ProductSubstituteModel.fromMap(e as Map<String, dynamic>))
          .toList();
      _invalidateSubstitutesCache();
      await LocalCacheService.instance.saveProductSubstitutes(_productSubstitutes);
      if (!_productSubstitutesStreamController.isClosed) {
        _productSubstitutesStreamController.add(List.unmodifiable(_productSubstitutes));
      }
    } catch (e) {
      debugPrint(
          'Aviso ao buscar product_substitutes do Supabase (rode a migração SQL se ainda não rodou): $e');
    }
  }

  void _subscribeProductSubstitutesRealtime() {
    if (_client == null || _substitutesRealtimeChannel != null) return;
    _substitutesRealtimeChannel = _client!
        .channel('public:product_substitutes_live')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: AppConstants.tableProductSubstitutes,
          callback: (_) => unawaited(fetchProductSubstitutes()),
        )
        .subscribe();
  }

  /// Define a lista ordenada de insumos substitutos de [primaryProductId].
  Future<void> setProductSubstitutes(
    String primaryProductId,
    List<String> substituteProductIds,
  ) async {
    final now = DateTime.now();
    _productSubstitutes.removeWhere((s) => s.primaryProductId == primaryProductId);

    final newRows = <ProductSubstituteModel>[];
    final seen = <String>{};
    for (int i = 0; i < substituteProductIds.length; i++) {
      final subId = substituteProductIds[i].trim();
      if (subId.isEmpty || subId == primaryProductId) continue;
      if (!seen.add(subId)) continue;
      newRows.add(ProductSubstituteModel(
        id: 'sub-${now.microsecondsSinceEpoch}-$i',
        primaryProductId: primaryProductId,
        substituteProductId: subId,
        priority: newRows.length,
        createdAt: now,
      ));
    }

    _productSubstitutes.addAll(newRows);
    _invalidateSubstitutesCache();
    if (!_productSubstitutesStreamController.isClosed) {
      _productSubstitutesStreamController.add(List.unmodifiable(_productSubstitutes));
    }
    await LocalCacheService.instance.saveProductSubstitutes(_productSubstitutes);

    if (!_isLocalMode &&
        _client != null &&
        ProductModel.uuidRegex.hasMatch(primaryProductId)) {
      unawaited(_syncProductSubstitutesToSupabase(primaryProductId, newRows));
    }
  }

  Future<void> _syncProductSubstitutesToSupabase(
    String primaryProductId,
    List<ProductSubstituteModel> rows,
  ) async {
    if (_client == null || _isLocalMode) return;
    try {
      await _client!
          .from(AppConstants.tableProductSubstitutes)
          .delete()
          .eq('primary_product_id', primaryProductId);

      final validRows = rows
          .where((r) => ProductModel.uuidRegex.hasMatch(r.substituteProductId))
          .map((r) => {
                'primary_product_id': primaryProductId,
                'substitute_product_id': r.substituteProductId,
                'priority': r.priority,
                if (r.notes != null && r.notes!.isNotEmpty) 'notes': r.notes,
              })
          .toList();

      if (validRows.isNotEmpty) {
        await _client!.from(AppConstants.tableProductSubstitutes).insert(validRows);
      }
    } catch (e) {
      debugPrint('Aviso ao sincronizar insumos substitutos no Supabase: $e');
    }
  }
}
