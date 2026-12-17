import 'dart:ui' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:luxpryme_stock/core/widgets/horizontal_wheel_scroll.dart';
import 'package:luxpryme_stock/data/models/product_model.dart';
import 'package:luxpryme_stock/screens/history/history_screen.dart';
import 'package:luxpryme_stock/screens/inventory/groups_screen.dart';
import 'package:luxpryme_stock/data/models/category_model.dart';
import 'package:luxpryme_stock/data/models/master_category_model.dart';
import 'package:luxpryme_stock/data/models/operator_pin_model.dart';
import 'package:luxpryme_stock/data/models/stock_conflict_model.dart';
import 'package:luxpryme_stock/data/models/stock_movement_model.dart';
import 'package:luxpryme_stock/data/models/cart_item_model.dart';
import 'package:luxpryme_stock/data/models/product_bom_item_model.dart';
import 'package:luxpryme_stock/data/models/product_group_model.dart';
import 'package:luxpryme_stock/data/models/product_substitute_model.dart';
import 'package:luxpryme_stock/data/services/inventory_service.dart';
import 'package:luxpryme_stock/data/services/local_cache_service.dart';
import 'package:luxpryme_stock/screens/inventory/widgets/bom_report_dialog.dart';
import 'package:luxpryme_stock/screens/inventory/widgets/group_report_dialog.dart';
import 'package:luxpryme_stock/screens/inventory/widgets/sector_report_dialog.dart';

void main() {
  group('Tokenized Unordered Search Tests', () {
    final testProduct = ProductModel(
      id: 'prod_1',
      name: 'MONTAGEM PLACA ELETRONICA FAROL 16 LEDS',
      internalCode: 'MPE-16L',
      manufacturerCode: 'FAROL-LED-16',
      categoryIds: ['cat_1'],
      subcategories: ['Linha Farol', 'Iluminação Automotiva'],
      quantity: 50,
      minQuantity: 10,
    );

    test('Encontra produto com palavras na mesma ordem', () {
      expect(testProduct.matchesSearch('farol 16 leds'), isTrue);
    });

    test('Encontra produto com palavras em ordem invertida/desordenada', () {
      expect(testProduct.matchesSearch('16 leds farol'), isTrue);
      expect(testProduct.matchesSearch('leds montagem farol'), isTrue);
      expect(testProduct.matchesSearch('mpe-16l placa farol'), isTrue);
    });

    test('Encontra produto pelas múltiplas sub-categorias desordenadas', () {
      expect(testProduct.matchesSearch('farol linha'), isTrue);
      expect(testProduct.matchesSearch('automotiva iluminação'), isTrue);
    });

    test('Não encontra quando uma palavra não existe', () {
      expect(testProduct.matchesSearch('farol 32 leds'), isFalse);
      expect(testProduct.matchesSearch('farol resistor'), isFalse);
    });

    test('Busca ignora acentos (diacríticos) de forma bidirecional', () {
      expect(testProduct.matchesSearch('eletronica farol'), isTrue);
      expect(testProduct.matchesSearch('eletrônica farol'), isTrue);
      expect(testProduct.matchesSearch('iluminacao automotiva'), isTrue);
    });

    test('Melhor coincidência de busca: "placa eletronica slim ac" prioriza o produto exato no topo', () {
      const bestMatch = ProductModel(
        id: 'p1',
        name: 'PLACA ELETRONICA SLIM AC 1400 LUMENS (SLIM AC REV01)',
        categoryIds: ['cat_placas'],
        quantity: 82,
      );

      const secondMatch = ProductModel(
        id: 'p2',
        name: 'MONTAGEM PLACA ELETRONICA SLIM 1000 18 LEDS 12/24VCA',
        categoryIds: ['cat_montagem'],
        quantity: 10,
      );

      const thirdMatch = ProductModel(
        id: 'p3',
        name: 'CIRCUITO IMPRESSO SLIM AC (SLIM AC 7.14 REV01)',
        categoryIds: ['cat_pcb'],
        categoryNames: ['Placa Eletrônica'],
        quantity: 5,
      );

      const fourthMatch = ProductModel(
        id: 'p4',
        name: 'INDUTOR PTH SLIM AC (8X8)',
        categoryIds: ['cat_indutores'],
        notes: 'Placa eletronica slim ac',
        quantity: 20,
      );

      const query = 'placa eletronica slim ac';

      final score1 = bestMatch.searchRelevance(query);
      final score2 = secondMatch.searchRelevance(query);
      final score3 = thirdMatch.searchRelevance(query);
      final score4 = fourthMatch.searchRelevance(query);

      // A melhor coincidência deve ter pontuação muito maior que os outros
      expect(score1, greaterThan(score2));
      expect(score1, greaterThan(score3));
      expect(score1, greaterThan(score4));

      // Ordenando lista mista por relevância decrescente
      final list = [fourthMatch, secondMatch, thirdMatch, bestMatch];
      list.sort((a, b) => b.searchRelevance(query).compareTo(a.searchRelevance(query)));

      expect(list.first.id, equals('p1'));
      expect(list.first.name, contains('PLACA ELETRONICA SLIM AC'));
    });
  });

  group('Category and Multiple Subcategories Model Tests', () {
    test('CategoryModel suporta sub-categorias', () {
      final cat = CategoryModel(
        id: 'cat_smd',
        name: 'Componentes SMD',
        subcategories: ['Resistores', 'Capacitores', 'Diodos'],
      );

      final map = cat.toMap();
      final restored = CategoryModel.fromMap(map);

      expect(restored.subcategories, contains('Resistores'));
      expect(restored.subcategories, contains('Capacitores'));
      expect(restored.subcategories.length, equals(3));
    });

    test('ProductModel serializa e deserializa múltiplas sub-categorias', () {
      final p = ProductModel(
        id: 'p1',
        name: 'Resistor 10k SMD 0805',
        categoryIds: ['cat_smd'],
        subcategories: ['Resistores', 'Precisão 1%', 'Passivos SMD'],
        quantity: 1000,
        minQuantity: 200,
      );

      final map = p.toMap();
      final restored = ProductModel.fromMap(map);

      expect(restored.subcategories.length, equals(3));
      expect(restored.subcategories, contains('Resistores'));
      expect(restored.subcategories, contains('Precisão 1%'));
      expect(restored.subcategories, contains('Passivos SMD'));
      expect(restored.subcategory, equals('Resistores'));
    });
  });

  group('StockMovement Model & Origin Tests', () {
    test('Diferencia movimentação de Carrinho vs Ajuste Direto', () {
      final cartMov = StockMovementModel(
        id: 'mov_1',
        productId: 'prod_1',
        productName: 'Resistor 10k',
        categoryNames: ['SMD'],
        type: 'CART_WITHDRAWAL',
        delta: -10,
        previousQuantity: 100,
        newQuantity: 90,
        operatorName: 'Tomas (PIN: 1234)',
        createdAt: DateTime.now(),
      );

      final directMov = StockMovementModel(
        id: 'mov_2',
        productId: 'prod_1',
        productName: 'Resistor 10k',
        categoryNames: ['SMD'],
        type: 'UNIT_REMOVE',
        delta: -1,
        previousQuantity: 90,
        newQuantity: 89,
        operatorName: 'Administrador (Admin)',
        createdAt: DateTime.now(),
      );

      expect(cartMov.type.startsWith('CART_'), isTrue);
      expect(directMov.type.startsWith('CART_'), isFalse);
    });

    test('toMap com forDatabaseInsert filtra IDs não-UUID para evitar erro PostgreSQL 22P02', () {
      final nonUuidMov = StockMovementModel(
        id: 'mov-1731760000000000',
        productId: 'prod-1234',
        productName: 'Capacitor 100nF',
        categoryNames: ['SMD'],
        delta: 5,
        previousQuantity: 10,
        newQuantity: 15,
        type: 'UNIT_ADD',
        operatorName: 'Tomas Pereyra',
        createdAt: DateTime.now(),
      );

      final insertPayload = nonUuidMov.toMap(forDatabaseInsert: true);
      expect(insertPayload.containsKey('id'), isFalse, reason: 'ID não-UUID deve ser omitido para o Postgres gerar');
      expect(insertPayload['product_id'], isNull, reason: 'product_id não-UUID deve ser null para evitar erro de sintaxe');

      final realUuidMov = StockMovementModel(
        id: '123e4567-e89b-12d3-a456-426614174000',
        productId: '987fcdeb-51a2-43f7-9abc-def012345678',
        productName: 'Resistor 10k',
        categoryNames: ['PTH'],
        delta: -1,
        previousQuantity: 20,
        newQuantity: 19,
        type: 'UNIT_REMOVE',
        operatorName: 'Tomas Pereyra',
        createdAt: DateTime.now(),
      );

      final realPayload = realUuidMov.toMap(forDatabaseInsert: true);
      expect(realPayload['id'], equals('123e4567-e89b-12d3-a456-426614174000'));
      expect(realPayload['product_id'], equals('987fcdeb-51a2-43f7-9abc-def012345678'));
    });
  });

  group('Admin Access Control Tests', () {
    test('Validação de e-mail de administrador configurado', () {
      expect(InventoryService.adminEmail, equals('tomibr20@gmail.com'));
    });
  });

  group('Master Category and Operator PIN Scope Tests', () {
    final prodEletronica = ProductModel(
      id: 'prod_elet',
      name: 'Resistor SMD 10k',
      masterCategories: ['eletronica'],
      categoryIds: ['cat_1'],
      quantity: 100,
    );

    final prodProducao = ProductModel(
      id: 'prod_prod',
      name: 'Caixa Plástica Slim 800',
      masterCategories: ['producao'],
      categoryIds: ['cat_2'],
      quantity: 50,
    );

    final prodCompartilhado = ProductModel(
      id: 'prod_comp',
      name: 'Chicote de Interligação Bateria',
      masterCategories: ['eletronica', 'producao'],
      categoryIds: ['cat_1'],
      quantity: 25,
    );

    final prodOutros = ProductModel(
      id: 'prod_outros',
      name: 'Tubo Soldável Tigre 25mm',
      masterCategories: ['outros'],
      categoryIds: ['cat_3'],
      quantity: 10,
    );

    test('PIN de Eletrônica só pode movimentar itens de eletrônica', () {
      final pinElet = OperatorPinModel(
        id: 'pin_elet',
        name: 'Operador SMD',
        pin: '1111',
        masterCategory: 'eletronica',
        createdAt: DateTime.now(),
      );

      expect(pinElet.canModify(prodEletronica), isTrue);
      expect(pinElet.canModify(prodCompartilhado), isTrue);
      expect(pinElet.canModify(prodProducao), isFalse);
      expect(pinElet.canModify(prodOutros), isFalse);
    });

    test('PIN de Produção só pode movimentar itens de produção', () {
      final pinProd = OperatorPinModel(
        id: 'pin_prod',
        name: 'Operador Montagem',
        pin: '2222',
        masterCategory: 'producao',
        createdAt: DateTime.now(),
      );

      expect(pinProd.canModify(prodProducao), isTrue);
      expect(pinProd.canModify(prodCompartilhado), isTrue);
      expect(pinProd.canModify(prodEletronica), isFalse);
      expect(pinProd.canModify(prodOutros), isFalse);
    });

    test('PIN Mestre (todas) pode movimentar qualquer categoria', () {
      final pinMaster = OperatorPinModel(
        id: 'pin_master',
        name: 'Tomas Pereyra',
        pin: '2026',
        masterCategory: 'todas',
        createdAt: DateTime.now(),
      );

      expect(pinMaster.canModify(prodEletronica), isTrue);
      expect(pinMaster.canModify(prodProducao), isTrue);
      expect(pinMaster.canModify(prodCompartilhado), isTrue);
      expect(pinMaster.canModify(prodOutros), isTrue);
    });

    test('Serialização e Deserialização de masterCategories no ProductModel', () {
      final p = ProductModel(
        id: 'p_test',
        name: 'Sensor de Presença IP65',
        masterCategories: ['eletronica', 'producao'],
        categoryIds: ['c1'],
        quantity: 15,
      );

      final map = p.toMap();
      expect(map['master_categories'], equals(['eletronica', 'producao']));

      final restored = ProductModel.fromMap(map);
      expect(restored.masterCategories, equals(['eletronica', 'producao']));
      expect(restored.isEletronica, isTrue);
      expect(restored.isProducao, isTrue);
      expect(restored.isOutros, isFalse);
    });
  });

  group('Dynamic Master Categories Management with Master PIN Tests', () {
    final service = InventoryService.instance;

    test('Serialização e Deserialização do MasterCategoryModel', () {
      final model = MasterCategoryModel(
        id: 'preparacao',
        name: 'Preparação',
        description: 'Setor de corte e preparação de fios e cabos',
        colorHex: '#EA580C',
        iconName: 'build',
      );

      final map = model.toMap();
      expect(map['id'], equals('preparacao'));
      expect(map['name'], equals('Preparação'));
      expect(map['color'], equals('#EA580C'));
      expect(map['icon'], equals('build'));

      final restored = MasterCategoryModel.fromMap(map);
      expect(restored.id, equals('preparacao'));
      expect(restored.name, equals('Preparação'));
      expect(restored.colorHex, equals('#EA580C'));
    });

    test('Criar Categoria Mestre com PIN Mestre (autorizado)', () async {
      final newCat = await service.createMasterCategory(
        name: 'Embalamento e Expedição',
        description: 'Caixas coletivas e embalagens finais',
        colorHex: '#7C3AED',
        iconName: 'all_inbox',
        masterPin: '2026', // PIN Mestre do Tomas
      );

      expect(newCat.id, equals('embalamento_e_expedicao'));
      expect(newCat.name, equals('Embalamento e Expedição'));
      expect(service.masterCategories.any((mc) => mc.id == 'embalamento_e_expedicao'), isTrue);
    });

    test('Rejeitar criação de Categoria Mestre com PIN não-mestre (ex: Eletrônica 1830)', () async {
      expect(
        () => service.createMasterCategory(
          name: 'Pintura',
          masterPin: '1830', // PIN de Eletrônica, não é mestre
        ),
        throwsA(isA<Exception>().having(
          (e) => e.toString(),
          'message',
          contains('Apenas operadores com PIN Mestre'),
        )),
      );
    });

    test('Modificar Categoria Mestre com PIN Mestre', () async {
      final updated = await service.updateMasterCategory(
        id: 'embalamento_e_expedicao',
        name: 'Embalamento Industrial',
        description: 'Nova descrição atualizada',
        masterPin: '2026',
      );

      expect(updated.name, equals('Embalamento Industrial'));
      expect(service.getMasterCategoryName('embalamento_e_expedicao'), equals('Embalamento Industrial'));
    });

    test('Eliminar Categoria Mestre com PIN Mestre e proteger categoria Outros', () async {
      // Tentar eliminar Outros deve falhar
      expect(
        () => service.deleteMasterCategory(id: 'outros', masterPin: '2026'),
        throwsA(isA<Exception>().having(
          (e) => e.toString(),
          'message',
          contains('é padrão do sistema e não pode ser excluído'),
        )),
      );

      // Eliminar categoria criada anteriormente com PIN Mestre
      await service.deleteMasterCategory(id: 'embalamento_e_expedicao', masterPin: '2026');
      expect(service.masterCategories.any((mc) => mc.id == 'embalamento_e_expedicao'), isFalse);
    });
  });

  group('Cart Optional Observation / Notes Tests', () {
    test('StockMovementModel suporta campo opcional notes na serialização e deserialização', () {
      final movWithNote = StockMovementModel(
        id: '123e4567-e89b-12d3-a456-426614174000',
        productId: '987fcdeb-51a2-43f7-9abc-def012345678',
        productName: 'Placa Central Farol',
        categoryNames: ['Eletrônica'],
        delta: -5,
        previousQuantity: 50,
        newQuantity: 45,
        type: 'CART_WITHDRAWAL',
        operatorName: 'Tomas Pereyra',
        notes: 'Lote de produção especial #42',
        createdAt: DateTime.now(),
      );

      final map = movWithNote.toMap();
      expect(map['notes'], equals('Lote de produção especial #42'));

      final restored = StockMovementModel.fromMap(map);
      expect(restored.notes, equals('Lote de produção especial #42'));

      // Sem nota
      final movWithoutNote = StockMovementModel(
        id: '123e4567-e89b-12d3-a456-426614174001',
        productId: '987fcdeb-51a2-43f7-9abc-def012345678',
        productName: 'Placa Central Farol',
        categoryNames: ['Eletrônica'],
        delta: 2,
        previousQuantity: 45,
        newQuantity: 47,
        type: 'CART_DEPOSIT',
        operatorName: 'Tomas Pereyra',
        createdAt: DateTime.now(),
      );

      expect(movWithoutNote.toMap().containsKey('notes'), isFalse);
      expect(StockMovementModel.fromMap(movWithoutNote.toMap()).notes, isNull);
    });

    test('checkoutCart registra observação opcional no histórico de movimentação', () async {
      final service = InventoryService.instance;
      service.setMode(localMode: true);

      final products = await service.fetchProducts();
      final targetProduct = products.first;

      final cartItems = [
        CartItemModel(
          product: targetProduct,
          quantity: 2,
          isWithdrawal: false, // Reposição de 2 unidades
        ),
      ];

      const customNote = 'Entrada emergencial de reposição - OS #99';
      await service.checkoutCart(
        cartItems: cartItems,
        pin: '2026', // PIN Mestre
        notes: customNote,
      );

      final movements = await service.fetchMovements();
      final lastMov = movements.first;

      expect(lastMov.notes, equals(customNote));
      expect(lastMov.delta, equals(2));
      expect(lastMov.type, equals('CART_DEPOSIT'));
    });
  });

  group('Batch Add Products to Master Category (+ Itens) Tests', () {
    test('bulkAddProductsToMasterCategory adiciona múltiplos produtos à categoria mestre com PIN Mestre', () async {
      final service = InventoryService.instance;
      service.setMode(localMode: true);

      // Garante produtos de teste disponíveis
      await service.createProduct(ProductModel(
        id: 'prod_batch_test_1',
        name: 'Item Teste Batch 1',
        categoryIds: ['cat_1'],
        masterCategories: ['eletronica'],
        quantity: 10,
      ));
      await service.createProduct(ProductModel(
        id: 'prod_batch_test_2',
        name: 'Item Teste Batch 2',
        categoryIds: ['cat_1'],
        masterCategories: ['eletronica'],
        quantity: 10,
      ));

      final products = await service.fetchProducts();
      final p1 = products[0];
      final p2 = products[1];

      await service.bulkAddProductsToMasterCategory(
        productIds: [p1.id, p2.id],
        targetMasterCategoryId: 'producao',
        pin: '2026', // PIN Mestre do Tomas
      );

      final updatedProducts = await service.fetchProducts();
      final updatedP1 = updatedProducts.firstWhere((p) => p.id == p1.id);
      final updatedP2 = updatedProducts.firstWhere((p) => p.id == p2.id);

      expect(updatedP1.masterCategories, contains('producao'));
      expect(updatedP2.masterCategories, contains('producao'));
    });

    test('bulkAddProductsToMasterCategory rejeita adição com PIN não-mestre', () async {
      final service = InventoryService.instance;
      service.setMode(localMode: true);

      final products = await service.fetchProducts();
      final p1 = products.first;

      expect(
        () => service.bulkAddProductsToMasterCategory(
          productIds: [p1.id],
          targetMasterCategoryId: 'eletronica',
          pin: '1111', // PIN de Eletrônica (não é PIN mestre)
        ),
        throwsA(isA<Exception>().having(
          (e) => e.toString(),
          'message',
          contains('Apenas operadores com PIN Mestre'),
        )),
      );
    });

    test('bulkRemoveProductsFromMasterCategory remove produto da categoria mestre e atribui a outros se vazia', () async {
      final service = InventoryService.instance;
      service.setMode(localMode: true);

      final products = await service.fetchProducts();
      final p1 = products.first;

      // Primeiro garante que está em producao
      await service.bulkAddProductsToMasterCategory(
        productIds: [p1.id],
        targetMasterCategoryId: 'producao',
        pin: '2026',
      );

      // Agora remove de producao
      await service.bulkRemoveProductsFromMasterCategory(
        productIds: [p1.id],
        targetMasterCategoryId: 'producao',
        pin: '2026',
      );

      final updatedProducts = await service.fetchProducts();
      final updatedP1 = updatedProducts.firstWhere((p) => p.id == p1.id);

      expect(updatedP1.masterCategories.contains('producao'), isFalse);
      expect(updatedP1.masterCategories.isNotEmpty, isTrue);
    });

    test('bulkRemoveProductsFromMasterCategory rejeita remoção com PIN não-mestre', () async {
      final service = InventoryService.instance;
      service.setMode(localMode: true);

      final products = await service.fetchProducts();
      final p1 = products.first;

      expect(
        () => service.bulkRemoveProductsFromMasterCategory(
          productIds: [p1.id],
          targetMasterCategoryId: 'eletronica',
          pin: '1111', // PIN de Eletrônica, não mestre
        ),
        throwsA(isA<Exception>().having(
          (e) => e.toString(),
          'message',
          contains('Apenas operadores com PIN Mestre'),
        )),
      );
    });
  });

  group('Offline-First LocalCacheService & Conflict Resolution Tests', () {
    test('LocalCacheService salva e recupera catálogo local de produtos', () async {
      final cache = LocalCacheService.instance;
      final testProducts = [
        ProductModel(
          id: 'test_offline_1',
          name: 'Produto Teste Offline 1',
          categoryIds: ['cat_1'],
          masterCategories: ['eletronica'],
          quantity: 45,
        ),
        ProductModel(
          id: 'test_offline_2',
          name: 'Produto Teste Offline 2',
          categoryIds: ['cat_2'],
          masterCategories: ['producao'],
          quantity: -3,
        ),
      ];

      await cache.saveProducts(testProducts);
      final loaded = await cache.loadProducts();

      expect(loaded, isNotNull);
      expect(loaded!.length, equals(2));
      expect(loaded.first.id, equals('test_offline_1'));
      expect(loaded.first.quantity, equals(45));
      expect(loaded.last.quantity, equals(-3));
    });

    test('LocalCacheService gerencia fila offline pendente e limpeza', () async {
      final cache = LocalCacheService.instance;
      await cache.clearPendingSyncActions();

      await cache.queueSyncAction({
        'action_type': 'quick_adjust',
        'product_id': 'test_p1',
        'new_quantity': 20,
      });

      final queue = await cache.loadPendingSyncActions();
      expect(queue.length, equals(1));
      expect(queue.first['action_type'], equals('quick_adjust'));
      expect(queue.first['product_id'], equals('test_p1'));

      await cache.clearPendingSyncActions();
      final cleared = await cache.loadPendingSyncActions();
      expect(cleared.isEmpty, isTrue);
    });

    test('StockConflictModel serializa e deserializa conflito de saldo negativo', () {
      final conflict = StockConflictModel(
        id: 'conf_1',
        productId: 'prod_99',
        productName: 'Resistor 10k',
        productCode: 'R10K',
        internalCode: 'INT-99',
        currentQuantity: -4,
        deficitAmount: 4,
        reason: 'Conflito de sincronização simultânea',
        detectedAt: DateTime(2026, 11, 17, 10, 0),
      );

      final map = conflict.toMap();
      final restored = StockConflictModel.fromMap(map);

      expect(restored.id, equals('conf_1'));
      expect(restored.productId, equals('prod_99'));
      expect(restored.currentQuantity, equals(-4));
      expect(restored.deficitAmount, equals(4));
    });

    test('InventoryService resolve conflito redefinindo contagem real com PIN Mestre', () async {
      final service = InventoryService.instance;
      service.setMode(localMode: true);

      // Produto que ficou com saldo negativo após saídas simultâneas
      final pConflict = ProductModel(
        id: 'prod_neg_test',
        name: 'Componente Conflito Teste',
        categoryIds: ['cat_1'],
        masterCategories: ['eletronica'],
        quantity: -5,
      );

      // Salva no cache local como ocorreria após sincronização
      await LocalCacheService.instance.saveProducts([pConflict]);

      // Salva conflito correspondente
      final conflict = StockConflictModel(
        id: 'conflict-prod_neg_test',
        productId: pConflict.id,
        productName: pConflict.name,
        currentQuantity: -5,
        deficitAmount: 5,
        reason: 'Teste de saldo negativo',
        detectedAt: DateTime.now(),
      );
      await LocalCacheService.instance.saveConflicts([conflict]);
      await service.initLocalCache();

      expect(service.activeConflicts.any((c) => c.productId == pConflict.id), isTrue);

      // Resolução 1: Informa saldo real de 12 un com PIN Mestre (2026)
      await service.resolveConflictSetStock(
        conflictId: conflict.id,
        productId: pConflict.id,
        newQuantity: 12,
        masterPin: '2026',
        note: 'Contagem física real realizada',
      );

      // Verifica que o conflito foi removido
      expect(service.activeConflicts.any((c) => c.productId == pConflict.id), isFalse);

      // Verifica que o saldo foi corrigido para 12
      final products = await service.fetchProducts();
      final corrected = products.firstWhere((p) => p.id == pConflict.id);
      expect(corrected.quantity, equals(12));
    });

    test('InventoryService rejeita resolução de conflito com PIN não-mestre', () async {
      final service = InventoryService.instance;
      service.setMode(localMode: true);

      expect(
        () => service.resolveConflictSetStock(
          conflictId: 'fake_conflict',
          productId: 'fake_prod',
          newQuantity: 0,
          masterPin: '1830', // PIN de operador comum, não mestre (Roberto)
        ),
        throwsA(isA<Exception>().having(
          (e) => e.toString(),
          'message',
          contains('Apenas operadores com PIN Mestre'),
        )),
      );
    });

    test('InventoryService permite dispensar notificação de conflito', () async {
      final service = InventoryService.instance;
      service.setMode(localMode: true);

      final conflict = StockConflictModel(
        id: 'conflict-to-dismiss',
        productId: 'prod_disp',
        productName: 'Item para Dispensar',
        currentQuantity: -1,
        deficitAmount: 1,
        reason: 'Teste de descarte',
        detectedAt: DateTime.now(),
      );
      await LocalCacheService.instance.saveConflicts([conflict]);
      await service.initLocalCache();

      expect(service.activeConflicts.any((c) => c.id == 'conflict-to-dismiss'), isTrue);

      await service.dismissConflict('conflict-to-dismiss');
      expect(service.activeConflicts.any((c) => c.id == 'conflict-to-dismiss'), isFalse);
    });
  });

  group('Product Creation and Persistence Bug Fix Tests', () {
    test('ProductModel.toMap(forDatabaseInsert: true) filtra IDs não-UUID para o PostgreSQL gerar UUID nativo e evitar erro 22P02', () {
      final nonUuidProd = ProductModel(
        id: 'prod-1732688000000',
        name: 'Placa Central Farol V2',
        masterCategories: ['eletronica'],
        categoryIds: ['cat-smd'],
        quantity: 10,
      );

      final insertPayload = nonUuidProd.toMap(forDatabaseInsert: true);
      expect(insertPayload.containsKey('id'), isFalse,
          reason: 'ID não-UUID deve ser omitido para o PostgreSQL gerar com uuid_generate_v4()');

      final realUuidProd = ProductModel(
        id: '123e4567-e89b-12d3-a456-426614174000',
        name: 'Placa Central Farol V2',
        masterCategories: ['eletronica'],
        categoryIds: ['cat-smd'],
        quantity: 10,
      );

      final realPayload = realUuidProd.toMap(forDatabaseInsert: true);
      expect(realPayload['id'], equals('123e4567-e89b-12d3-a456-426614174000'));
    });

    test('ProductModel.toMap(forDatabaseInsert: true) filtra category_ids não-UUID para evitar erro de tipo no PostgreSQL', () {
      final prodWithLegacyCats = ProductModel(
        id: '123e4567-e89b-12d3-a456-426614174001',
        name: 'Resistor 1k SMD',
        masterCategories: ['eletronica'],
        categoryIds: ['cat-smd', '987fcdeb-51a2-43f7-9abc-def012345678'],
        quantity: 50,
      );

      final payload = prodWithLegacyCats.toMap(forDatabaseInsert: true);
      final validCatIds = payload['category_ids'] as List;
      expect(validCatIds.length, equals(1));
      expect(validCatIds.first, equals('987fcdeb-51a2-43f7-9abc-def012345678'));
      expect(payload['category_id'], equals('987fcdeb-51a2-43f7-9abc-def012345678'));
    });

    test('createProduct insere produto e mantém no catálogo local sem sumir', () async {
      final service = InventoryService.instance;
      service.setMode(localMode: true);

      final newProd = ProductModel(
        id: '',
        name: 'Novo Sensor Luxpryme 2026',
        internalCode: 'SENS-2026',
        masterCategories: ['eletronica'],
        categoryIds: ['cat-smd'],
        quantity: 25,
      );

      await service.createProduct(newProd, pin: '2026');

      final products = await service.fetchProducts();
      final created = products.where((p) => p.name == 'Novo Sensor Luxpryme 2026');
      expect(created.isNotEmpty, isTrue);
      expect(created.first.quantity, equals(25));
    });

    test('updateProduct e quickAdjustUnit atualizam catálogo local instantaneamente (0ms)', () async {
      final service = InventoryService.instance;
      service.setMode(localMode: true);

      final testProd = ProductModel(
        id: 'prod-local-instant-1',
        name: 'Componente Instantaneo Teste',
        internalCode: 'INST-001',
        masterCategories: ['eletronica'],
        categoryIds: ['cat-smd'],
        quantity: 10,
      );

      await service.createProduct(testProd, pin: '2026');

      // Update product instantâneo
      final updatedProd = testProd.copyWith(name: 'Componente Modificado Instantaneo', quantity: 15);
      await service.updateProduct(updatedProd);

      var products = await service.fetchProducts();
      var found = products.firstWhere((p) => p.id == 'prod-local-instant-1');
      expect(found.name, equals('Componente Modificado Instantaneo'));
      expect(found.quantity, equals(15));

      // Quick adjust unit (+1 / -1)
      await service.quickAdjustUnit(product: found, delta: 1, pin: '2026');
      products = await service.fetchProducts();
      found = products.firstWhere((p) => p.id == 'prod-local-instant-1');
      expect(found.quantity, equals(16));
    });

    test('validatePin valida PIN localmente a partir da memória/cache em 0ms e atribui nomes corretos', () async {
      final service = InventoryService.instance;
      
      // Claumir (PIN: 2026)
      final opClaumir = await service.validatePin('2026');
      expect(opClaumir, isNotNull);
      expect(opClaumir!.name, contains('Claumir'));
      expect(opClaumir.isMasterPin, isTrue);

      // Tomas (PIN: 4464)
      final opTomas = await service.validatePin('4464');
      expect(opTomas, isNotNull);
      expect(opTomas!.name, contains('Tomas'));
      expect(opTomas.isMasterPin, isTrue);

      // PIN inválido
      final invalid = await service.validatePin('9999');
      expect(invalid, isNull);
    });

    test('Ajustes e operações sem PIN não são atribuídos a Tomas Pereyra', () async {
      final service = InventoryService.instance;
      final testProd = const ProductModel(
        id: 'prod-no-pin-test',
        name: 'Item Sem PIN',
        categoryIds: ['cat-1'],
        masterCategories: ['eletronica'],
        quantity: 10,
      );
      await service.createProduct(testProd); // Sem PIN

      final movements = await service.fetchMovements();
      final creationMov = movements.firstWhere((m) => m.productId == 'prod-no-pin-test');
      expect(creationMov.operatorName, isNot(contains('Tomas Pereyra')));
      expect(creationMov.operatorName, equals('Operador (Sem PIN)'));

      // Ajuste unitário sem PIN (+1)
      await service.quickAdjustUnit(product: testProd, delta: 1); // Sem PIN
      final updatedMovements = await service.fetchMovements();
      final unitMov = updatedMovements.firstWhere((m) => m.productId == 'prod-no-pin-test' && m.delta == 1);
      expect(unitMov.operatorName, isNot(contains('Tomas Pereyra')));
      expect(unitMov.operatorName, equals('Ajuste Direto (+/-)'));
    });

    test('Operações com PIN do Claumir (2026) são atribuídas ao Claumir no histórico', () async {
      final service = InventoryService.instance;
      final testProd = const ProductModel(
        id: 'prod-claumir-test',
        name: 'Item Claumir',
        categoryIds: ['cat-1'],
        masterCategories: ['eletronica'],
        quantity: 5,
      );
      await service.createProduct(testProd, pin: '2026');

      final movements = await service.fetchMovements();
      final mov = movements.firstWhere((m) => m.productId == 'prod-claumir-test');
      expect(mov.operatorName, contains('Claumir'));
      expect(mov.operatorName, isNot(contains('Tomas')));
    });
  });

  group('Lixeira de Produtos e Restauração Tests', () {
    test('LocalCacheService salva e carrega lista de lixeira', () async {
      final cache = LocalCacheService.instance;
      final dummyTrash = [
        const ProductModel(
          id: 'trash-prod-1',
          name: 'Item Lixeira 1',
          categoryIds: ['cat-1'],
          masterCategories: ['eletronica'],
          quantity: 12,
        ),
        const ProductModel(
          id: 'trash-prod-2',
          name: 'Item Lixeira 2',
          categoryIds: ['cat-2'],
          masterCategories: ['producao'],
          quantity: 5,
        ),
      ];

      await cache.saveTrash(dummyTrash);
      final loaded = await cache.loadTrash();

      expect(loaded, isNotNull);
      expect(loaded!.length, equals(2));
      expect(loaded.first.name, equals('Item Lixeira 1'));
      expect(loaded.last.name, equals('Item Lixeira 2'));
    });

    test('deleteProduct move produto para a lixeira e restoreProduct recupera o item', () async {
      final service = InventoryService.instance;
      service.setMode(localMode: true);

      final testProd = ProductModel(
        id: 'prod-trash-test-99',
        name: 'Transistor Lixeira Teste',
        internalCode: 'TR-999',
        manufacturerCode: 'PN-999',
        categoryIds: ['cat-smd'],
        masterCategories: ['eletronica'],
        quantity: 30,
      );

      await service.createProduct(testProd, pin: '2026');

      // 1. Exclui o produto (move para a lixeira)
      await service.deleteProduct(testProd.id, pin: '2026');

      // Verifica se sumiu dos produtos ativos
      final activeProducts = await service.fetchProducts();
      expect(activeProducts.any((p) => p.id == testProd.id), isFalse);

      // Verifica se está presente na lixeira
      final trashList = service.currentTrashProducts;
      expect(trashList.any((p) => p.id == testProd.id), isTrue);
      final inTrash = trashList.firstWhere((p) => p.id == testProd.id);
      expect(inTrash.quantity, equals(30));

      // 2. Restaura o produto da lixeira
      final restored = await service.restoreProduct(testProd.id, pin: '2026');
      expect(restored.id, equals(testProd.id));
      expect(restored.name, equals(testProd.name));

      // Verifica se voltou aos produtos ativos e saiu da lixeira
      final activeAfterRestore = await service.fetchProducts();
      expect(activeAfterRestore.any((p) => p.id == testProd.id), isTrue);

      final trashAfterRestore = service.currentTrashProducts;
      expect(trashAfterRestore.any((p) => p.id == testProd.id), isFalse);
    });
  });

  group('Histórico de Movimentações: Agrupamento no Mesmo Momento Tests', () {
    test('Agrupa ajustes unitários (+ e -) consecutivos do mesmo operador em janela curta', () {
      final now = DateTime(2026, 11, 19, 14, 30, 0);

      final List<StockMovementModel> movements = [
        StockMovementModel(
          id: 'mov-1',
          productId: 'p1',
          productName: 'Resistor 10k',
          categoryNames: const ['Eletrônica'],
          delta: 1,
          previousQuantity: 10,
          newQuantity: 11,
          type: 'UNIT_ADD',
          operatorName: 'Tomas Pereyra',
          createdAt: now,
        ),
        StockMovementModel(
          id: 'mov-2',
          productId: 'p1',
          productName: 'Resistor 10k',
          categoryNames: const ['Eletrônica'],
          delta: 1,
          previousQuantity: 11,
          newQuantity: 12,
          type: 'UNIT_ADD',
          operatorName: 'Tomas Pereyra',
          createdAt: now.add(const Duration(seconds: 15)),
        ),
        StockMovementModel(
          id: 'mov-3',
          productId: 'p2',
          productName: 'Capacitor 100uF',
          categoryNames: const ['Eletrônica'],
          delta: -1,
          previousQuantity: 50,
          newQuantity: 49,
          type: 'UNIT_REMOVE',
          operatorName: 'Tomas Pereyra',
          createdAt: now.add(const Duration(seconds: 30)),
        ),
        // Movimentação de carrinho ou outro operador (não deve agrupar)
        StockMovementModel(
          id: 'mov-4',
          productId: 'p3',
          productName: 'LED Verde',
          categoryNames: const ['Eletrônica'],
          delta: -5,
          previousQuantity: 20,
          newQuantity: 15,
          type: 'CART_CHECKOUT',
          operatorName: 'Tomas Pereyra',
          createdAt: now.add(const Duration(seconds: 40)),
        ),
      ];

      // Algoritmo de agrupamento
      List<dynamic> groupMovements(List<StockMovementModel> list) {
        final List<dynamic> entries = [];
        int i = 0;
        while (i < list.length) {
          final current = list[i];
          final isUnit = current.type == 'UNIT_ADD' || current.type == 'UNIT_REMOVE';
          if (!isUnit) {
            entries.add(current);
            i++;
            continue;
          }
          final cluster = <StockMovementModel>[current];
          int j = i + 1;
          while (j < list.length) {
            final next = list[j];
            final nextIsUnit = next.type == 'UNIT_ADD' || next.type == 'UNIT_REMOVE';
            if (!nextIsUnit) break;
            if (next.operatorName.trim().toLowerCase() != current.operatorName.trim().toLowerCase()) break;
            if (next.createdAt.difference(cluster.last.createdAt).inSeconds.abs() > 90) break;
            cluster.add(next);
            j++;
          }
          if (cluster.length > 1) {
            entries.add(cluster);
            i = j;
          } else {
            entries.add(current);
            i++;
          }
        }
        return entries;
      }

      final grouped = groupMovements(movements);

      // Deve resultar em 2 entradas:
      // 1: Grupo dos 3 ajustes unitários (mov-1, mov-2, mov-3)
      // 2: Movimentação única de carrinho (mov-4)
      expect(grouped.length, equals(2));
      expect(grouped.first is List, isTrue);
      expect((grouped.first as List).length, equals(3));
      expect(grouped.last is StockMovementModel, isTrue);
      expect((grouped.last as StockMovementModel).id, equals('mov-4'));
    });
  });

  group('Arquivados, Edição de Categorias/Setores/PINs, Filtro por Setor e Relatórios Tests', () {
    test('Arquivar produto mantém setor, permite modificar quantidade/setor/categorias e desarquivar', () async {
      final service = InventoryService.instance;
      service.setMode(localMode: true);

      final existingCat = service.currentCategories
          .where((c) => c.name == 'Cat Arquivados Teste')
          .toList();
      for (final c in existingCat) {
        await service.deleteCategory(c.id);
      }

      final cat = await service.createCategory(
        name: 'Cat Arquivados Teste',
        masterCategories: ['eletronica'],
      );

      final prod = ProductModel(
        id: 'prod-arch-1',
        name: 'Placa Legada V1',
        internalCode: '9001',
        masterCategories: const ['eletronica'],
        categoryIds: [cat.id],
        quantity: 45,
      );

      await service.createProduct(prod, pin: '2026');
      expect(service.activeProducts.any((p) => p.id == 'prod-arch-1'), isTrue);
      expect(service.archivedProducts.any((p) => p.id == 'prod-arch-1'), isFalse);

      // 1. Arquiva o produto
      final archived = await service.archiveProduct('prod-arch-1', pin: '2026');
      expect(archived.isArchived, isTrue);
      expect(archived.masterCategories, contains('eletronica'));
      expect(service.activeProducts.any((p) => p.id == 'prod-arch-1'), isFalse);
      expect(service.archivedProducts.any((p) => p.id == 'prod-arch-1'), isTrue);

      // Serialização Supabase preserva tag __archived__ e setor real
      final supaMap = archived.toMap(forSupabase: true);
      expect(supaMap['master_categories'], containsAll(['eletronica', '__archived__']));
      final roundTrip = ProductModel.fromMap(supaMap);
      expect(roundTrip.isArchived, isTrue);
      expect(roundTrip.masterCategories, equals(['eletronica']));

      // 2. Modifica produto enquanto arquivado (quantidade, setor e categorias)
      await service.quickAdjustUnit(product: archived, delta: -5);
      await service.moveProductMasterCategories(
        productId: 'prod-arch-1',
        masterCategories: ['producao'],
      );
      final modifiedArch = service.archivedProducts.firstWhere((p) => p.id == 'prod-arch-1');
      expect(modifiedArch.isArchived, isTrue);
      expect(modifiedArch.quantity, equals(40));
      expect(modifiedArch.masterCategories, equals(['producao']));

      // 3. Desarquiva de volta ao estoque ativo
      final unarchived = await service.unarchiveProduct('prod-arch-1', pin: '2026');
      expect(unarchived.isArchived, isFalse);
      expect(service.activeProducts.any((p) => p.id == 'prod-arch-1'), isTrue);
      expect(service.archivedProducts.any((p) => p.id == 'prod-arch-1'), isFalse);
    });

    test('Renomear categoria e excluir categoria mesmo com produtos vinculados', () async {
      final service = InventoryService.instance;
      service.setMode(localMode: true);

      final cat = await service.createCategory(
        name: 'Categoria Temporaria',
        masterCategories: ['producao'],
      );

      final prod = ProductModel(
        id: 'prod-cat-del-1',
        name: 'Parafuso M3 Inox',
        masterCategories: const ['producao'],
        categoryIds: [cat.id],
        categoryNames: [cat.name],
        quantity: 200,
      );
      await service.createProduct(prod, pin: '2026');

      // Renomear categoria atualiza a categoria e propaga nos produtos
      final renamed = await service.updateCategory(
        id: cat.id,
        name: 'Fixadores Industriais M3',
      );
      expect(renamed.name, equals('Fixadores Industriais M3'));
      final prodAfterRename = service.currentProducts.firstWhere((p) => p.id == 'prod-cat-del-1');
      expect(prodAfterRename.categoryNames, contains('Fixadores Industriais M3'));

      // Excluir categoria mesmo tendo produto vinculado: desvincula sem apagar o produto!
      final unlinkedCount = await service.deleteCategory(cat.id);
      expect(unlinkedCount, greaterThanOrEqualTo(1));
      expect(service.currentCategories.any((c) => c.id == cat.id), isFalse);

      final prodAfterCatDelete = service.currentProducts.firstWhere((p) => p.id == 'prod-cat-del-1');
      expect(prodAfterCatDelete.categoryIds, isNot(contains(cat.id)));
      expect(prodAfterCatDelete.quantity, equals(200));
    });

    test('Filtro de categorias por setor retorna apenas categorias cadastradas no setor', () async {
      final service = InventoryService.instance;
      service.setMode(localMode: true);

      final catElet = CategoryModel(
        id: 'c-only-elet',
        name: 'Semicondutores SMD',
        masterCategories: const ['eletronica'],
      );
      final catProd = CategoryModel(
        id: 'c-only-prod',
        name: 'Lentes Acrilicas',
        masterCategories: const ['producao'],
      );
      final catUsedByProd = const CategoryModel(
        id: 'c-used-prod',
        name: 'Difusores',
      );

      final sampleProds = [
        const ProductModel(
          id: 'sp-1',
          name: 'Difusor Slim',
          masterCategories: ['producao'],
          categoryIds: ['c-used-prod'],
          quantity: 10,
        ),
      ];

      final eletCats = service.getCategoriesForSector(
        'eletronica',
        allCategories: [catElet, catProd, catUsedByProd],
        products: sampleProds,
        onlyArchived: false,
      );
      expect(eletCats.map((c) => c.id), equals(['c-only-elet']));

      final prodCats = service.getCategoriesForSector(
        'producao',
        allCategories: [catElet, catProd, catUsedByProd],
        products: sampleProds,
        onlyArchived: false,
      );
      expect(prodCats.map((c) => c.id).toSet(), equals({'c-only-prod', 'c-used-prod'}));
    });

    test('Editar nome de funcionário com PIN e refletir renomeação de setor', () async {
      final service = InventoryService.instance;
      service.setMode(localMode: true);

      final prev7788 = await service.validatePin('7788');
      if (prev7788 != null) await service.deleteOperatorPin(prev7788.id);
      final prev7799 = await service.validatePin('7799');
      if (prev7799 != null) await service.deleteOperatorPin(prev7799.id);

      await service.createOperatorPin(
        name: 'Carlos Antigo',
        pin: '7788',
        masterCategory: 'eletronica',
      );

      final created = (await service.validatePin('7788'))!;
      final updated = await service.updateOperatorPin(
        id: created.id,
        name: 'Carlos Eduardo (Líder PTH)',
        pin: '7799',
        masterCategory: 'eletronica',
      );

      expect(updated.name, equals('Carlos Eduardo (Líder PTH)'));
      expect(await service.validatePin('7788'), isNull);
      final validatedNew = await service.validatePin('7799');
      expect(validatedNew, isNotNull);
      expect(validatedNew!.name, equals('Carlos Eduardo (Líder PTH)'));
    });

    test('Relatório de setor e arquivados ordena por Código Interno (numérico natural) ou Nome', () {
      const items = [
        ProductModel(
          id: 'r1',
          name: 'Zeta Componente',
          internalCode: '100',
          masterCategories: ['eletronica'],
          categoryIds: [],
          quantity: 15,
          isArchived: false,
        ),
        ProductModel(
          id: 'r2',
          name: 'Alfa Componente',
          internalCode: '25',
          masterCategories: ['eletronica'],
          categoryIds: [],
          quantity: 80,
          isArchived: false,
        ),
        ProductModel(
          id: 'r3',
          name: 'Beta Sem Codigo',
          internalCode: null,
          masterCategories: ['eletronica'],
          categoryIds: [],
          quantity: 5,
          isArchived: false,
        ),
        ProductModel(
          id: 'r4',
          name: 'Item Arquivado Antigo',
          internalCode: '10',
          masterCategories: ['eletronica'],
          categoryIds: [],
          quantity: 12,
          isArchived: true,
        ),
      ];

      final byCode = SectorReportDialog.buildSortedReportProducts(
        sourceProducts: items,
        sectorId: 'eletronica',
        isArchived: false,
        sortOrder: SectorReportSortOrder.byInternalCode,
      );
      expect(byCode.map((p) => p.id).toList(), equals(['r2', 'r1', 'r3']));

      final byName = SectorReportDialog.buildSortedReportProducts(
        sourceProducts: items,
        sectorId: 'eletronica',
        isArchived: false,
        sortOrder: SectorReportSortOrder.byName,
      );
      expect(byName.map((p) => p.id).toList(), equals(['r2', 'r3', 'r1']));

      final archivedReport = SectorReportDialog.buildSortedReportProducts(
        sourceProducts: items,
        sectorId: 'eletronica',
        isArchived: true,
        sortOrder: SectorReportSortOrder.byInternalCode,
      );
      expect(archivedReport.map((p) => p.id).toList(), equals(['r4']));
    });

    test('Unidade de medida completa (un, K, M, L) e quantidades com decimais persistem localmente e sincronizam com Supabase', () async {
      final service = InventoryService.instance;
      service.setMode(localMode: true);

      final prodMetro = const ProductModel(
        id: 'prod-unit-metro',
        name: 'Cabo PP 2x1.5mm',
        internalCode: 'CAB-15',
        masterCategories: ['producao'],
        categoryIds: [],
        quantity: 25.5,
        minQuantity: 2.5,
        unit: 'M',
      );
      expect(prodMetro.unitSymbol, equals('M'));
      expect(prodMetro.unitCategory, equals('metro'));
      expect(prodMetro.unitCategoryLabel, equals('Metro (M)'));
      expect(prodMetro.allowsDecimals, isTrue);

      // Verifica serialização para o Supabase via master_categories (__unit:M__, __qty:25.5__, __minqty:2.5__)
      final supaMap = prodMetro.toMap(forSupabase: true);
      expect(supaMap['quantity'], equals(26)); // Coluna INTEGER recebe valor arredondado
      expect(supaMap['min_quantity'], equals(3));
      expect(supaMap['master_categories'], containsAll(['producao', '__unit:M__', '__qty:25.5__', '__minqty:2.5__']));
      final restoredFromSupa = ProductModel.fromMap(supaMap);
      expect(restoredFromSupa.unitSymbol, equals('M'));
      expect(restoredFromSupa.quantity, equals(25.5));
      expect(restoredFromSupa.minQuantity, equals(2.5));
      expect(restoredFromSupa.masterCategories, equals(['producao']));

      // Criação e edição da forma de contagem (Metro M -> Peso K -> Volume L -> Unidade un) com decimais
      await service.createProduct(prodMetro, pin: '2026');
      var stored = service.currentProducts.firstWhere((p) => p.id == 'prod-unit-metro');
      expect(stored.unitSymbol, equals('M'));
      expect(stored.quantity, equals(25.5));

      await service.updateProduct(stored.copyWith(unit: 'K', quantity: 1.75, minQuantity: 0.5));
      stored = service.currentProducts.firstWhere((p) => p.id == 'prod-unit-metro');
      expect(stored.unitSymbol, equals('K'));
      expect(stored.unitCategoryLabel, equals('Quilo (K)'));
      expect(stored.quantity, equals(1.75));
      expect(stored.minQuantity, equals(0.5));

      await service.updateProduct(stored.copyWith(unit: 'L', quantity: 0.25));
      stored = service.currentProducts.firstWhere((p) => p.id == 'prod-unit-metro');
      expect(stored.unitSymbol, equals('L'));
      expect(stored.unitCategoryLabel, equals('Litro (L)'));
      expect(stored.quantity, equals(0.25));
      final supaVolMap = stored.toMap(forSupabase: true);
      final restoredVol = ProductModel.fromMap(supaVolMap);
      expect(restoredVol.unitSymbol, equals('L'));
      expect(restoredVol.quantity, equals(0.25));

      // Teste de formatação e parse de decimais com vírgula ou ponto
      expect(ProductModel.parseQuantity('1,5'), equals(1.5));
      expect(ProductModel.parseQuantity('0.25'), equals(0.25));
      expect(ProductModel.formatQuantity(1.5), equals('1,5'));
      expect(ProductModel.formatQuantity(10.0), equals('10'));

      // Unidades legadas (kg, g, m, cm, ml) são normalizadas para K, M, L
      expect(ProductModel.normalizeUnit('kg'), equals('K'));
      expect(ProductModel.normalizeUnit('g'), equals('K'));
      expect(ProductModel.normalizeUnit('m'), equals('M'));
      expect(ProductModel.normalizeUnit('cm'), equals('M'));
      expect(ProductModel.normalizeUnit('ml'), equals('L'));

      await service.updateProduct(stored.copyWith(unit: 'un', quantity: 100));
      stored = service.currentProducts.firstWhere((p) => p.id == 'prod-unit-metro');
      expect(stored.unitSymbol, equals('un'));
      expect(stored.unitCategoryLabel, equals('Unidade (un)'));
      expect(stored.allowsDecimals, isFalse);
    });

    test('bulkChangeProductsCategory seleciona produtos dentro de uma categoria e troca para outra categoria', () async {
      final service = InventoryService.instance;
      service.setMode(localMode: true);

      for (final cName in ['Cat Origem Lote', 'Cat Destino Lote']) {
        final existing = service.currentCategories.where((c) => c.name == cName).toList();
        for (final c in existing) {
          await service.deleteCategory(c.id);
        }
      }

      final catSource = await service.createCategory(
        name: 'Cat Origem Lote',
        masterCategories: ['eletronica'],
      );
      final catTarget = await service.createCategory(
        name: 'Cat Destino Lote',
        masterCategories: ['eletronica'],
      );

      final p1 = ProductModel(
        id: 'prod-cat-swap-1',
        name: 'Item Troca Cat 1',
        masterCategories: const ['eletronica'],
        categoryIds: [catSource.id],
        categoryNames: [catSource.name],
        quantity: 20,
      );
      final p2 = ProductModel(
        id: 'prod-cat-swap-2',
        name: 'Item Troca Cat 2',
        masterCategories: const ['eletronica'],
        categoryIds: [catSource.id],
        categoryNames: [catSource.name],
        quantity: 35,
      );

      await service.createProduct(p1, pin: '2026');
      await service.createProduct(p2, pin: '2026');

      final changedCount = await service.bulkChangeProductsCategory(
        productIds: ['prod-cat-swap-1', 'prod-cat-swap-2'],
        sourceCategoryId: catSource.id,
        targetCategoryId: catTarget.id,
      );

      expect(changedCount, equals(2));
      final updated1 = service.currentProducts.firstWhere((p) => p.id == 'prod-cat-swap-1');
      final updated2 = service.currentProducts.firstWhere((p) => p.id == 'prod-cat-swap-2');

      expect(updated1.categoryIds, equals([catTarget.id]));
      expect(updated1.categoryNames, contains('Cat Destino Lote'));
      expect(updated2.categoryIds, equals([catTarget.id]));
      expect(updated2.categoryNames, contains('Cat Destino Lote'));
    });

    test('Duplicar estoque cria estoque separado em outro setor e consolida soma na aba Todas', () async {
      final service = InventoryService.instance;
      service.setMode(localMode: true);

      // Remove eventuais produtos anteriores do mesmo teste
      final existing = service.currentProducts
          .where((p) => p.internalCode == 'DUP-8899')
          .toList();
      for (final p in existing) {
        await service.deleteProduct(p.id, pin: '2026');
      }

      // 1. Cria estoque inicial no setor Eletrônica com 25 un
      final stockEletronica = const ProductModel(
        id: 'prod-dup-elet',
        name: 'Chicote Principal 4 Vias',
        internalCode: 'DUP-8899',
        masterCategories: ['eletronica'],
        categoryIds: [],
        quantity: 25,
      );
      await service.createProduct(stockEletronica, pin: '2026');

      // 2. Duplica o estoque para o setor Produção com 15 un separadas
      final stockProducao = await service.duplicateProductStockToSector(
        sourceProduct: stockEletronica,
        targetSectorId: 'producao',
        initialQuantity: 15,
        location: 'Bancada Montagem 2',
        pin: '2026',
      );

      expect(stockProducao.id, isNot(equals(stockEletronica.id)));
      expect(stockProducao.masterCategories, equals(['producao']));
      expect(stockProducao.quantity, equals(15));

      // Não deve permitir duplicar novamente para o mesmo setor onde já possui estoque
      expect(
        () => service.duplicateProductStockToSector(
          sourceProduct: stockEletronica,
          targetSectorId: 'producao',
          initialQuantity: 10,
          pin: '2026',
        ),
        throwsException,
      );

      // 3. Na visão de setores individuais, cada setor tem sua própria quantidade independente
      final allActive = service.activeProducts
          .where((p) => p.internalCode == 'DUP-8899')
          .toList();
      expect(allActive.length, equals(2));

      final inEletronica = allActive.where((p) => p.masterCategories.contains('eletronica')).toList();
      final inProducao = allActive.where((p) => p.masterCategories.contains('producao')).toList();
      expect(inEletronica.single.quantity, equals(25));
      expect(inProducao.single.quantity, equals(15));

      // 4. Na aba "Todas", os estoques separados do mesmo produto são somados em 1 único card consolidado (25 + 15 = 40)
      final consolidated = ProductModel.consolidateForAllSectorsView(allActive);
      expect(consolidated.length, equals(1));
      expect(consolidated.single.quantity, equals(40));
      expect(consolidated.single.hasSeparateSectorStocks, isTrue);
      expect(consolidated.single.splitStocks.length, equals(2));
      expect(consolidated.single.masterCategories, containsAll(['eletronica', 'producao']));
    });
  });

  group('Cliques Rápidos (+1/-1) e Filtro de Categorias no Relatório', () {
    test('quickAdjustUnit preserva todas as unidades em cliques muito rápidos com snapshot antigo', () async {
      final service = InventoryService.instance;
      service.setMode(localMode: true);

      const initialProduct = ProductModel(
        id: 'prod-rapid-click-test',
        name: 'Placa Slim Teste Rápido',
        internalCode: 'RAPID-001',
        masterCategories: ['eletronica'],
        categoryIds: ['cat_smd'],
        quantity: 10,
      );
      await service.createProduct(initialProduct);

      // Dispara 8 cliques +1 simultâneos passando o MESMO snapshot antigo (quantity: 10)
      await Future.wait(
        List.generate(
          8,
          (_) => service.quickAdjustUnit(product: initialProduct, delta: 1),
        ),
      );

      final updated = service.getProductById(initialProduct.id);
      expect(updated, isNotNull);
      expect(updated!.quantity, equals(18));

      // Dispara 3 cliques -1 simultâneos passando o MESMO snapshot antigo
      await Future.wait(
        List.generate(
          3,
          (_) => service.quickAdjustUnit(product: initialProduct, delta: -1),
        ),
      );

      final afterRemove = service.getProductById(initialProduct.id);
      expect(afterRemove!.quantity, equals(15));

      // Verifica que todas as 11 movimentações foram registradas em sequência correta no histórico
      final movs = (await service.fetchMovements())
          .where((m) => m.productId == initialProduct.id && (m.type == 'UNIT_ADD' || m.type == 'UNIT_REMOVE'))
          .toList();
      expect(movs.length, equals(11));
      expect(movs.first.newQuantity, equals(15));
    });

    test('SectorReportDialog.buildSortedReportProducts filtra por uma ou mais categorias e sem categoria', () {
      final products = [
        const ProductModel(
          id: 'r1',
          name: 'Resistor 10k',
          internalCode: '100',
          masterCategories: ['eletronica'],
          categoryIds: ['cat_smd'],
          quantity: 50,
        ),
        const ProductModel(
          id: 'r2',
          name: 'Capacitor 100uF',
          internalCode: '101',
          masterCategories: ['eletronica'],
          categoryIds: ['cat_pth'],
          quantity: 30,
        ),
        const ProductModel(
          id: 'r3',
          name: 'Placa Mista',
          internalCode: '102',
          masterCategories: ['eletronica'],
          categoryIds: ['cat_smd', 'cat_placas'],
          quantity: 12,
        ),
        const ProductModel(
          id: 'r4',
          name: 'Item Avulso Sem Categoria',
          internalCode: '103',
          masterCategories: ['eletronica'],
          categoryIds: [],
          quantity: 5,
        ),
      ];

      // 1 categoria selecionada
      final onlySmd = SectorReportDialog.buildSortedReportProducts(
        sourceProducts: products,
        sectorId: 'eletronica',
        isArchived: false,
        sortOrder: SectorReportSortOrder.byInternalCode,
        categoryIds: {'cat_smd'},
      );
      expect(onlySmd.map((p) => p.id), equals(['r1', 'r3']));

      // Múltiplas categorias selecionadas
      final multiCat = SectorReportDialog.buildSortedReportProducts(
        sourceProducts: products,
        sectorId: 'eletronica',
        isArchived: false,
        sortOrder: SectorReportSortOrder.byInternalCode,
        categoryIds: {'cat_pth', 'cat_placas'},
      );
      expect(multiCat.map((p) => p.id), equals(['r2', 'r3']));

      // Sem categoria
      final uncategorized = SectorReportDialog.buildSortedReportProducts(
        sourceProducts: products,
        sectorId: 'eletronica',
        isArchived: false,
        sortOrder: SectorReportSortOrder.byInternalCode,
        categoryIds: {SectorReportDialog.uncategorizedFilterId},
      );
      expect(uncategorized.map((p) => p.id), equals(['r4']));
    });
  });

  group('Grupos de Placas (N:N com PCIs Compartilhadas) & Divisão por Categoria', () {
    test('Grupos N:N consolidam estados da mesma placa e compartilham PCI sem duplicar saldo', () async {
      final service = InventoryService.instance;
      service.setMode(localMode: true);

      const pciShared = ProductModel(
        id: 'prod-pci-shared-1',
        name: 'PCI Virgem Slim REV02',
        internalCode: 'PCI-02',
        masterCategories: ['eletronica'],
        categoryIds: ['cat_pcb'],
        quantity: 200,
      );
      const slim300Smd = ProductModel(
        id: 'prod-slim300-smd',
        name: 'Placa Slim 300 - Só SMD',
        internalCode: 'S300-SMD',
        masterCategories: ['eletronica'],
        categoryIds: ['cat_smd'],
        quantity: 80,
      );
      const slim300Rev = ProductModel(
        id: 'prod-slim300-rev',
        name: 'Placa Slim 300 - Revisão',
        internalCode: 'S300-REV',
        masterCategories: ['eletronica'],
        categoryIds: ['cat_rev'],
        quantity: 20,
      );
      const slim500Smd = ProductModel(
        id: 'prod-slim500-smd',
        name: 'Placa Slim 500 - Só SMD',
        internalCode: 'S500-SMD',
        masterCategories: ['eletronica'],
        categoryIds: ['cat_smd'],
        quantity: 60,
      );

      await service.createProduct(pciShared);
      await service.createProduct(slim300Smd);
      await service.createProduct(slim300Rev);
      await service.createProduct(slim500Smd);

      final g300 = await service.createProductGroup(
        name: 'Placa Slim 300 Teste',
        masterCategory: 'eletronica',
        initialItems: [
          (productId: pciShared.id, stageLabel: 'PCI Virgem'),
          (productId: slim300Smd.id, stageLabel: 'Só SMD'),
          (productId: slim300Rev.id, stageLabel: 'Revisão'),
        ],
      );
      final g500 = await service.createProductGroup(
        name: 'Placa Slim 500 Teste',
        masterCategory: 'eletronica',
        initialItems: [
          (productId: pciShared.id, stageLabel: 'PCI Virgem'),
          (productId: slim500Smd.id, stageLabel: 'Só SMD'),
        ],
      );

      expect(service.computeGroupTotalQuantity(g300.id), equals(300));
      expect(service.computeGroupTotalQuantity(g500.id), equals(260));

      final sharedWith300 = service.getSharedGroupsForProduct(
        pciShared.id,
        excludeGroupId: g300.id,
      );
      expect(sharedWith300.map((g) => g.id), contains(g500.id));

      // Baixa na PCI compartilhada reflete automaticamente nos dois grupos
      await service.quickAdjustUnit(product: pciShared, delta: -10);
      expect(service.computeGroupTotalQuantity(g300.id), equals(290));
      expect(service.computeGroupTotalQuantity(g500.id), equals(250));

      // Excluir grupo não apaga os produtos do estoque
      await service.deleteProductGroup(g500.id);
      expect(service.getProductById(pciShared.id), isNotNull);
      expect(service.getProductById(slim500Smd.id), isNotNull);
      await service.deleteProductGroup(g300.id);
    });

    test('Estoque dividido por categoria: ajuste +/-, transferência (PIN > 1), carrinho e relatório filtrado', () async {
      final service = InventoryService.instance;
      service.setMode(localMode: true);

      const splitProduct = ProductModel(
        id: 'prod-cat-split-1',
        name: 'Placa Controladora Multi-Categoria',
        internalCode: 'SPLIT-1000',
        masterCategories: ['eletronica'],
        categoryIds: ['cat_revisar', 'cat_pth'],
        categoryQuantities: {'cat_revisar': 500, 'cat_pth': 500},
        quantity: 1000,
      );
      await service.createProduct(splitProduct);

      expect(splitProduct.hasCategorySplit, isTrue);
      expect(splitProduct.quantityForCategory('cat_revisar'), equals(500));
      expect(
        SectorReportDialog.effectiveReportQuantity(splitProduct, {'cat_revisar'}),
        equals(500),
      );
      expect(
        SectorReportDialog.effectiveReportQuantity(splitProduct, {}),
        equals(1000),
      );

      // Ajuste sem informar categoria deve falhar quando item tem divisão
      expect(
        () => service.quickAdjustUnit(product: splitProduct, delta: -1),
        throwsException,
      );

      // Ajuste -1 na categoria 'cat_revisar' (sem PIN)
      final afterQuick = await service.quickAdjustUnit(
        product: splitProduct,
        delta: -1,
        categoryId: 'cat_revisar',
        categoryName: 'Revisar',
      );
      expect(afterQuick, equals(999));
      expect(service.getProductById(splitProduct.id)!.quantityForCategory('cat_revisar'), equals(499));
      expect(service.getProductById(splitProduct.id)!.quantityForCategory('cat_pth'), equals(500));

      // Transferência de 1 un: direta SEM PIN
      final afterSmallTransfer = await service.transferBetweenCategories(
        productId: splitProduct.id,
        fromCategoryId: 'cat_revisar',
        toCategoryId: 'cat_pth',
        amount: 1,
      );
      expect(afterSmallTransfer.quantity, equals(999));
      expect(afterSmallTransfer.quantityForCategory('cat_revisar'), equals(498));
      expect(afterSmallTransfer.quantityForCategory('cat_pth'), equals(501));

      // Transferência grande (> 1) sem PIN deve ser rejeitada
      expect(
        () => service.transferBetweenCategories(
          productId: splitProduct.id,
          fromCategoryId: 'cat_revisar',
          toCategoryId: 'cat_pth',
          amount: 50,
        ),
        throwsException,
      );

      // Transferência grande (> 1) com PIN válido funciona e preserva total
      final afterLargeTransfer = await service.transferBetweenCategories(
        productId: splitProduct.id,
        fromCategoryId: 'cat_revisar',
        toCategoryId: 'cat_pth',
        amount: 50,
        pin: '2026',
      );
      expect(afterLargeTransfer.quantity, equals(999));
      expect(afterLargeTransfer.quantityForCategory('cat_revisar'), equals(448));
      expect(afterLargeTransfer.quantityForCategory('cat_pth'), equals(551));

      // Checkout no carrinho descontando apenas de 'cat_revisar'
      await service.checkoutCart(
        cartItems: [
          CartItemModel(
            product: afterLargeTransfer,
            quantity: 48,
            isWithdrawal: true,
            categoryId: 'cat_revisar',
            categoryName: 'Revisar',
          ),
        ],
        pin: '2026',
      );
      final finalProd = service.getProductById(splitProduct.id)!;
      expect(finalProd.quantityForCategory('cat_revisar'), equals(400));
      expect(finalProd.quantityForCategory('cat_pth'), equals(551));
      expect(finalProd.quantity, equals(951));

      // Não permite retirar mais do que o saldo da categoria específica
      expect(
        () => service.checkoutCart(
          cartItems: [
            CartItemModel(
              product: finalProd,
              quantity: 450, // > 400 em cat_revisar, mesmo sendo < 951 total
              isWithdrawal: true,
              categoryId: 'cat_revisar',
              categoryName: 'Revisar',
            ),
          ],
          pin: '2026',
        ),
        throwsException,
      );
    });

    test('Relatório detalhado de grupos: filtra abaixo do estoque mínimo e expõe itens + compra sugerida', () {
      final groups = [
        const ProductGroupModel(
          id: 'g-low',
          name: 'Placa Slim 300',
          masterCategory: 'eletronica',
          minQuantity: 150,
          suggestedPurchaseQuantity: 400,
        ),
        const ProductGroupModel(
          id: 'g-ok',
          name: 'Placa Slim 500',
          masterCategory: 'eletronica',
          minQuantity: 100,
          suggestedPurchaseQuantity: 300,
        ),
      ];

      final products = [
        const ProductModel(
          id: 'p-pci',
          name: 'PCI Virgem REV02',
          internalCode: '1000',
          masterCategories: ['eletronica'],
          categoryIds: [],
          quantity: 80,
        ),
        const ProductModel(
          id: 'p-smd-300',
          name: 'Slim 300 - Só SMD',
          internalCode: '1001',
          masterCategories: ['eletronica'],
          categoryIds: [],
          quantity: 40,
        ),
        const ProductModel(
          id: 'p-smd-500',
          name: 'Slim 500 - Só SMD',
          internalCode: '1002',
          masterCategories: ['eletronica'],
          categoryIds: [],
          quantity: 60,
        ),
      ];

      final links = [
        const ProductGroupItemModel(
          id: 'l1',
          groupId: 'g-low',
          productId: 'p-pci',
          stageLabel: 'PCI Virgem',
          sortOrder: 0,
        ),
        const ProductGroupItemModel(
          id: 'l2',
          groupId: 'g-low',
          productId: 'p-smd-300',
          stageLabel: 'Só SMD',
          sortOrder: 1,
        ),
        const ProductGroupItemModel(
          id: 'l3',
          groupId: 'g-ok',
          productId: 'p-pci',
          stageLabel: 'PCI Virgem',
          sortOrder: 0,
        ),
        const ProductGroupItemModel(
          id: 'l4',
          groupId: 'g-ok',
          productId: 'p-smd-500',
          stageLabel: 'Só SMD',
          sortOrder: 1,
        ),
      ];

      // Todos os grupos: Slim 300 tem 120 (< 150 -> abaixo), Slim 500 tem 140 (>= 100 -> normal)
      final allEntries = GroupReportDialog.buildReportEntries(
        groups: groups,
        groupItems: links,
        products: products,
        sectorId: 'eletronica',
        onlyBelowMin: false,
      );
      expect(allEntries.length, equals(2));

      // Apenas abaixo do estoque mínimo
      final onlyLow = GroupReportDialog.buildReportEntries(
        groups: groups,
        groupItems: links,
        products: products,
        sectorId: 'eletronica',
        onlyBelowMin: true,
      );
      expect(onlyLow.length, equals(1));
      expect(onlyLow.single.group.id, equals('g-low'));
      expect(onlyLow.single.totalQuantity, equals(120));
      expect(onlyLow.single.deficit, equals(30));
      expect(onlyLow.single.group.suggestedPurchaseQuantity, equals(400));
      expect(onlyLow.single.items.length, equals(2));
      expect(onlyLow.single.items.first.sharedGroupNames, equals(['Placa Slim 500']));
    });

    test('Categorias particulares criadas dentro do item dividem saldo sem poluir categorias globais', () async {
      final service = InventoryService.instance;
      service.setMode(localMode: true);
      final initialGlobalCatCount = service.currentCategories.length;

      final kGravar = ProductModel.localSplitKey('Falta Gravar PIC');
      final kRevisao = ProductModel.localSplitKey('Revisão Final');

      final prod = ProductModel(
        id: 'prod-private-split-1',
        name: 'Placa Slim Especial',
        internalCode: 'PRIV-001',
        masterCategories: ['eletronica'],
        categoryIds: ['cat_placas'], // apenas 1 categoria normal!
        categoryQuantities: {kGravar: 400, kRevisao: 600},
        quantity: 1000,
      );
      await service.createProduct(prod);

      expect(prod.hasCategorySplit, isTrue);
      expect(prod.splitCategoryKeys, equals([kGravar, kRevisao]));
      expect(service.getCategoryNameById(kGravar), equals('Falta Gravar PIC'));
      expect(prod.matchesSearch('falta gravar'), isTrue);

      // Categorias particulares NÃO entram na lista global de categorias
      expect(service.currentCategories.length, equals(initialGlobalCatCount));

      // Filtrar relatório pela categoria normal 'cat_placas' (que não é balde) retorna o total 1000
      expect(
        SectorReportDialog.effectiveReportQuantity(prod, {'cat_placas'}),
        equals(1000),
      );

      // Ajuste -1 na categoria particular
      final afterMinus = await service.quickAdjustUnit(
        product: prod,
        delta: -1,
        categoryId: kGravar,
        categoryName: 'Falta Gravar PIC',
      );
      expect(afterMinus, equals(999));
      expect(service.getProductById(prod.id)!.quantityForCategory(kGravar), equals(399));

      // Transferência de 1 un entre duas categorias particulares (sem PIN)
      final afterDirectTransfer = await service.transferBetweenCategories(
        productId: prod.id,
        fromCategoryId: kGravar,
        toCategoryId: kRevisao,
        amount: 1,
      );
      expect(afterDirectTransfer.quantity, equals(999));
      expect(afterDirectTransfer.quantityForCategory(kGravar), equals(398));
      expect(afterDirectTransfer.quantityForCategory(kRevisao), equals(601));
      // categoryIds continua contendo apenas categorias normais (nunca '__local__:')
      expect(afterDirectTransfer.categoryIds, equals(['cat_placas']));

      // Transferência grande (> 1) com PIN
      final afterPinTransfer = await service.transferBetweenCategories(
        productId: prod.id,
        fromCategoryId: kGravar,
        toCategoryId: kRevisao,
        amount: 98,
        pin: '2026',
      );
      expect(afterPinTransfer.quantityForCategory(kGravar), equals(300));
      expect(afterPinTransfer.quantityForCategory(kRevisao), equals(699));
      expect(afterPinTransfer.quantity, equals(999));
    });

    test('Insumos (BOM informativo): vincula insumos, consolida múltiplos itens e calcula falta/multi-nível sem mexer no estoque', () async {
      final service = InventoryService.instance;
      service.setMode(localMode: true);

      const led = ProductModel(
        id: 'bom-led',
        name: 'LED SMD 2835',
        internalCode: 'LED-01',
        masterCategories: ['eletronica'],
        categoryIds: [],
        quantity: 250,
      );
      const fio = ProductModel(
        id: 'bom-fio',
        name: 'Fio Paralelo 0,5mm',
        internalCode: 'FIO-05',
        masterCategories: ['producao'],
        categoryIds: [],
        unit: 'M',
        quantity: 20,
      );
      const placa = ProductModel(
        id: 'bom-placa',
        name: 'Placa Slim 300',
        internalCode: 'PLC-300',
        masterCategories: ['eletronica'],
        categoryIds: [],
        quantity: 30,
      );
      const lumA = ProductModel(
        id: 'bom-lum-a',
        name: 'Luminária A',
        internalCode: 'LUM-A',
        masterCategories: ['producao'],
        categoryIds: [],
        quantity: 0,
      );
      const lumB = ProductModel(
        id: 'bom-lum-b',
        name: 'Luminária B',
        internalCode: 'LUM-B',
        masterCategories: ['producao'],
        categoryIds: [],
        quantity: 0,
      );

      for (final p in [led, fio, placa, lumA, lumB]) {
        await service.createProduct(p);
      }

      // Placa usa 4 LEDs
      await service.setProductBomItems(placa.id, [
        (componentProductId: led.id, quantityPerUnit: 4, notes: 'D1-D4'),
      ]);
      // Luminária A usa 1 Placa + 0,25 M de fio
      await service.setProductBomItems(lumA.id, [
        (componentProductId: placa.id, quantityPerUnit: 1, notes: null),
        (componentProductId: fio.id, quantityPerUnit: 0.25, notes: 'Rabicho'),
      ]);
      // Luminária B usa 2 Placas + 0,5 M de fio
      await service.setProductBomItems(lumB.id, [
        (componentProductId: placa.id, quantityPerUnit: 2, notes: null),
        (componentProductId: fio.id, quantityPerUnit: 0.5, notes: null),
      ]);

      // 1 nível (direto): 50x Lum A + 20x Lum B -> Placa: 50 + 40 = 90 (estoque 30 -> falta 60); Fio: 12.5 + 10 = 22.5 M (estoque 20 -> falta 2.5 M)
      final directReport = BomReportDialog.calculateRequiredInputs(
        selections: [
          const BomBuildSelection(product: lumA, buildQuantity: 50),
          const BomBuildSelection(product: lumB, buildQuantity: 20),
        ],
        allBomItems: service.currentBomItems,
        allProducts: service.currentProducts,
        recursiveSubAssemblies: false,
      );

      final reqPlaca = directReport.firstWhere((r) => r.component.id == placa.id);
      final reqFio = directReport.firstWhere((r) => r.component.id == fio.id);
      expect(reqPlaca.totalRequired, equals(90));
      expect(reqPlaca.missingQuantity, equals(60));
      expect(reqPlaca.usages.length, equals(2));
      expect(reqFio.totalRequired, equals(22.5));
      expect(reqFio.missingQuantity, equals(2.5));

      // Multi-nível (explodindo sub-insumos): 90 Placas x 4 LEDs = 360 LEDs (estoque 250 -> falta 110)
      final recursiveReport = BomReportDialog.calculateRequiredInputs(
        selections: [
          const BomBuildSelection(product: lumA, buildQuantity: 50),
          const BomBuildSelection(product: lumB, buildQuantity: 20),
        ],
        allBomItems: service.currentBomItems,
        allProducts: service.currentProducts,
        recursiveSubAssemblies: true,
      );
      final reqLed = recursiveReport.firstWhere((r) => r.component.id == led.id);
      expect(reqLed.totalRequired, equals(360));
      expect(reqLed.missingQuantity, equals(110));

      // Garante que o recurso é 100% informativo (nenhum saldo foi alterado)
      expect(service.getProductById(led.id)!.quantity, equals(250));
      expect(service.getProductById(placa.id)!.quantity, equals(30));
      expect(service.getProductById(fio.id)!.quantity, equals(20));
    });
  });

  group('PINs com múltiplos setores autorizados', () {
    test('OperatorPinModel suporta múltiplos setores, normalização, label e canModify', () {
      const prodElet = ProductModel(
        id: 'mp-1',
        name: 'Placa SMD',
        internalCode: 'MP-1',
        masterCategories: ['eletronica'],
        categoryIds: [],
        quantity: 10,
      );
      const prodProd = ProductModel(
        id: 'mp-2',
        name: 'Gabinete Final',
        internalCode: 'MP-2',
        masterCategories: ['producao'],
        categoryIds: [],
        quantity: 10,
      );
      const prodOutros = ProductModel(
        id: 'mp-3',
        name: 'Fita Isolante',
        internalCode: 'MP-3',
        masterCategories: ['outros'],
        categoryIds: [],
        quantity: 10,
      );

      final multiPin = OperatorPinModel.fromMap({
        'id': 'pin-multi-1',
        'name': 'Operador Híbrido',
        'pin': '8181',
        'master_category': 'Eletronica, producao, eletronica ',
        'is_active': true,
        'created_at': DateTime.now().toIso8601String(),
      });

      expect(multiPin.masterCategory, equals('eletronica,producao'));
      expect(multiPin.masterCategories, equals(['eletronica', 'producao']));
      expect(multiPin.isMasterPin, isFalse);
      expect(multiPin.canAccessSector('eletronica'), isTrue);
      expect(multiPin.canAccessSector('producao'), isTrue);
      expect(multiPin.canAccessSector('outros'), isFalse);
      expect(multiPin.canModify(prodElet), isTrue);
      expect(multiPin.canModify(prodProd), isTrue);
      expect(multiPin.canModify(prodOutros), isFalse);
      expect(multiPin.masterCategoryLabel, equals('Eletrônica, Produção'));

      // Round-trip de serialização
      final reparsed = OperatorPinModel.fromMap(multiPin.toMap());
      expect(reparsed.masterCategories, equals(['eletronica', 'producao']));
      expect(reparsed.masterCategory, equals('eletronica,producao'));

      // Se 'todas' estiver presente, normaliza para Mestre
      final masterPin = multiPin.copyWith(masterCategories: ['eletronica', 'todas']);
      expect(masterPin.isMasterPin, isTrue);
      expect(masterPin.masterCategory, equals('todas'));
      expect(masterPin.canModify(prodOutros), isTrue);
    });

    test('createOperatorPin, updateOperatorPin e deleteMasterCategory preservam múltiplos setores', () async {
      final service = InventoryService.instance;
      service.setMode(localMode: true);

      final prev7373 = await service.validatePin('7373');
      if (prev7373 != null) await service.deleteOperatorPin(prev7373.id);

      // Cria setor customizado para testar exclusão parcial
      final createdSector = await service.createMasterCategory(
        name: 'Qualidade Multi',
        description: 'Setor de teste',
        masterPin: '4464',
      );

      await service.createOperatorPin(
        name: 'Técnico Multi Setor',
        pin: '7373',
        masterCategories: ['eletronica', createdSector.id],
      );

      final validated = await service.validatePin('7373');
      expect(validated, isNotNull);
      expect(validated!.isMasterPin, isFalse);
      expect(validated.masterCategories, equals(['eletronica', createdSector.id]));

      // Atualiza adicionando mais um setor
      final updated = await service.updateOperatorPin(
        id: validated.id,
        name: 'Técnico Multi Setor',
        pin: '7373',
        masterCategories: ['eletronica', 'producao', createdSector.id],
      );
      expect(updated.masterCategories, equals(['eletronica', 'producao', createdSector.id]));
      expect(updated.canAccessSector('producao'), isTrue);

      // Exclui o setor customizado -> PIN deve manter 'eletronica' e 'producao' sem perder acesso
      await service.deleteMasterCategory(
        id: createdSector.id,
        masterPin: '4464',
      );

      final afterDelete = await service.validatePin('7373');
      expect(afterDelete, isNotNull);
      expect(afterDelete!.masterCategories, equals(['eletronica', 'producao']));
      expect(afterDelete.masterCategory, equals('eletronica,producao'));

      // Validação contra lista vazia de setores
      await expectLater(
        () => service.createOperatorPin(
          name: 'Sem Setor',
          pin: '7474',
          masterCategories: [],
        ),
        throwsException,
      );

      // Limpeza do PIN criado no teste
      await service.deleteOperatorPin(afterDelete.id);
    });
  });

  group('Grupos: categorias específicas, reordenação e setas horizontais Web/Win7', () {
    test('Categoria específica de item dividido conta apenas seu saldo em cada grupo e sem falso compartilhamento', () async {
      final service = InventoryService.instance;
      service.setMode(localMode: true);

      final suffix = DateTime.now().microsecondsSinceEpoch;
      final catRev = await service.createCategory(
        name: 'Cat Rev Grupo $suffix',
        masterCategories: ['eletronica'],
      );
      final catPth = await service.createCategory(
        name: 'Cat PTH Grupo $suffix',
        masterCategories: ['eletronica'],
      );
      final localKey = ProductModel.localSplitKey('Lote Especial');

      final splitProduct = ProductModel(
        id: 'prod-split-grp',
        name: 'Placa Base Multiuso',
        internalCode: 'PBM-01',
        masterCategories: ['eletronica'],
        categoryIds: [catRev.id, catPth.id],
        quantity: 1000,
        categoryQuantities: {
          catRev.id: 500,
          catPth.id: 300,
          localKey: 200,
        },
      );
      await service.createProduct(splitProduct);

      final grpA = await service.createProductGroup(
        name: 'Grupo Placa A Cat',
        masterCategory: 'eletronica',
        minQuantity: 600,
        suggestedPurchaseQuantity: 200,
        initialEntries: [
          GroupItemInput(
            productId: splitProduct.id,
            categoryKey: catRev.id,
            stageLabel: 'Revisão',
          ),
        ],
      );
      final grpB = await service.createProductGroup(
        name: 'Grupo Placa B Cat',
        masterCategory: 'eletronica',
        minQuantity: 250,
        initialEntries: [
          GroupItemInput(
            productId: splitProduct.id,
            categoryKey: catPth.id,
            stageLabel: 'PTH',
          ),
        ],
      );
      final grpC = await service.createProductGroup(
        name: 'Grupo Placa C Local',
        masterCategory: 'eletronica',
        initialEntries: [
          GroupItemInput(
            productId: splitProduct.id,
            categoryKey: localKey,
          ),
        ],
      );

      // Cada grupo contabiliza SOMENTE a sua categoria (não soma os 1000 totais em cada grupo!)
      expect(service.computeGroupTotalQuantity(grpA.id), equals(500));
      expect(service.computeGroupTotalQuantity(grpB.id), equals(300));
      expect(service.computeGroupTotalQuantity(grpC.id), equals(200));

      // Categorias diferentes do mesmo item NÃO acusam compartilhamento entre si
      expect(
        service.getSharedGroupsForProduct(
          splitProduct.id,
          excludeGroupId: grpA.id,
          categoryKey: catRev.id,
        ),
        isEmpty,
      );

      // Relatório detalhado respeita a contagem por categoria e o filtro de estoque mínimo
      final reportEntries = GroupReportDialog.buildReportEntries(
        groups: [grpA, grpB, grpC],
        groupItems: service.currentProductGroupItems,
        products: service.currentProducts,
        sectorId: 'eletronica',
        onlyBelowMin: false,
      );
      final repA = reportEntries.firstWhere((e) => e.group.id == grpA.id);
      final repB = reportEntries.firstWhere((e) => e.group.id == grpB.id);
      final repC = reportEntries.firstWhere((e) => e.group.id == grpC.id);
      expect(repA.totalQuantity, equals(500));
      expect(repA.isBelowMin, isTrue); // 500 < 600
      expect(repA.items.single.effectiveQuantity, equals(500));
      expect(repA.items.single.categoryLabel, equals(catRev.name));
      expect(repA.items.single.sharedGroupNames, isEmpty);

      expect(repB.totalQuantity, equals(300));
      expect(repB.isBelowMin, isFalse); // 300 >= 250
      expect(repB.items.single.effectiveQuantity, equals(300));

      expect(repC.totalQuantity, equals(200));
      expect(repC.items.single.categoryLabel, equals('Lote Especial'));

      // Fallback de compatibilidade de stage_label (`[[cat:...]]`) faz round-trip perfeito
      final originalLink = service.getItemsForGroup(grpA.id).single;
      final fallbackStage = originalLink.encodeStageLabelForFallback();
      final decodedLink = ProductGroupItemModel.fromMap({
        'id': originalLink.id,
        'group_id': originalLink.groupId,
        'product_id': originalLink.productId,
        'stage_label': fallbackStage,
        'sort_order': 0,
      });
      expect(decodedLink.categoryKey, equals(catRev.id));
      expect(decodedLink.stageLabel, equals('Revisão'));

      await service.deleteProductGroup(grpA.id);
      await service.deleteProductGroup(grpB.id);
      await service.deleteProductGroup(grpC.id);
    });

    test('reorderGroupItems reordena itens dentro do grupo e persiste sortOrder', () async {
      final service = InventoryService.instance;
      service.setMode(localMode: true);

      const p1 = ProductModel(
        id: 'reord-p1',
        name: 'Estado 1 - PCI',
        internalCode: 'R-01',
        masterCategories: ['eletronica'],
        categoryIds: [],
        quantity: 10,
      );
      const p2 = ProductModel(
        id: 'reord-p2',
        name: 'Estado 2 - SMD',
        internalCode: 'R-02',
        masterCategories: ['eletronica'],
        categoryIds: [],
        quantity: 20,
      );
      const p3 = ProductModel(
        id: 'reord-p3',
        name: 'Estado 3 - Pronta',
        internalCode: 'R-03',
        masterCategories: ['eletronica'],
        categoryIds: [],
        quantity: 30,
      );
      await service.createProduct(p1);
      await service.createProduct(p2);
      await service.createProduct(p3);

      final grp = await service.createProductGroup(
        name: 'Grupo Reordenacao Teste',
        masterCategory: 'eletronica',
        initialEntries: [
          GroupItemInput(productId: p1.id, stageLabel: 'PCI'),
          GroupItemInput(productId: p2.id, stageLabel: 'SMD'),
          GroupItemInput(productId: p3.id, stageLabel: 'Pronta'),
        ],
      );

      final before = service.getItemsForGroup(grp.id);
      expect(before.map((l) => l.productId).toList(), equals([p1.id, p2.id, p3.id]));

      // Move o 3º item para a 1ª posição
      await service.reorderGroupItems(grp.id, [before[2].id, before[0].id, before[1].id]);

      final after = service.getItemsForGroup(grp.id);
      expect(after.map((l) => l.productId).toList(), equals([p3.id, p1.id, p2.id]));
      expect(after.map((l) => l.sortOrder).toList(), equals([0, 1, 2]));

      await service.deleteProductGroup(grp.id);
    });

    testWidgets('HorizontalWheelScroll exibe setas direita/esquerda na versão Web/Win7 e desloca ao clicar', (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 300,
              height: 48,
              child: HorizontalWheelScroll(
                controller: controller,
                forceShowArrows: true,
                builder: (context, ctrl) => ListView.builder(
                  controller: ctrl,
                  scrollDirection: Axis.horizontal,
                  itemCount: 20,
                  itemBuilder: (_, i) => Container(
                    width: 80,
                    margin: const EdgeInsets.symmetric(horizontal: 4),
                    child: Center(child: Text('Item $i')),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      // Aguarda callback de métricas pós-frame
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.chevron_left_rounded), findsOneWidget);
      expect(find.byIcon(Icons.chevron_right_rounded), findsOneWidget);
      expect(controller.offset, equals(0.0));

      // Clica na seta direita -> desloca para a direita
      await tester.tap(find.byIcon(Icons.chevron_right_rounded));
      await tester.pumpAndSettle();
      expect(controller.offset, greaterThan(0.0));

      // Clica na seta esquerda -> volta ao início
      await tester.tap(find.byIcon(Icons.chevron_left_rounded));
      await tester.pumpAndSettle();
      expect(controller.offset, equals(0.0));
    });

    testWidgets(
      'Windows desktop: arrastar com mouse (alça, texto e espaço livre) reordena itens dentro do grupo',
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
      (tester) async {
        GoogleFonts.config.allowRuntimeFetching = false;
        final service = InventoryService.instance;
        service.setMode(localMode: true);

        const p1 = ProductModel(
          id: 'win-drag-p1',
          name: 'ITEM ALFA WIN',
          internalCode: 'W-1',
          masterCategories: ['eletronica'],
          categoryIds: [],
          quantity: 10,
        );
        const p2 = ProductModel(
          id: 'win-drag-p2',
          name: 'ITEM BETA WIN',
          internalCode: 'W-2',
          masterCategories: ['eletronica'],
          categoryIds: [],
          quantity: 20,
        );
        const p3 = ProductModel(
          id: 'win-drag-p3',
          name: 'ITEM GAMA WIN',
          internalCode: 'W-3',
          masterCategories: ['eletronica'],
          categoryIds: [],
          quantity: 30,
        );

        late ProductGroupModel grp;
        await tester.runAsync(() async {
          await service.createProduct(p1);
          await service.createProduct(p2);
          await service.createProduct(p3);
          grp = await service.createProductGroup(
            name: 'A00 Grupo Arraste Windows',
            masterCategory: 'eletronica',
            initialEntries: [
              GroupItemInput(productId: p1.id, stageLabel: 'E1'),
              GroupItemInput(productId: p2.id, stageLabel: 'E2'),
              GroupItemInput(productId: p3.id, stageLabel: 'E3'),
            ],
          );
        });

        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            scrollBehavior: const MaterialScrollBehavior().copyWith(
              dragDevices: {
                PointerDeviceKind.touch,
                PointerDeviceKind.mouse,
                PointerDeviceKind.trackpad,
                PointerDeviceKind.stylus,
              },
            ),
            home: const GroupsScreen(),
          ),
        );
        await tester.pump(const Duration(milliseconds: 300));

        // Grupo começa colapsado
        expect(find.text('ITEM ALFA WIN'), findsNothing);

        // Expande o grupo
        await tester.tap(find.text('A00 Grupo Arraste Windows'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.text('ITEM ALFA WIN'), findsOneWidget);

        Future<void> smoothMouseDrag(Offset start, Offset end) async {
          final g = await tester.startGesture(start, kind: PointerDeviceKind.mouse);
          await tester.pump(const Duration(milliseconds: 20));
          const steps = 15;
          for (int i = 1; i <= steps; i++) {
            final t = i / steps;
            await g.moveTo(Offset.lerp(start, end, t)!);
            await tester.pump(const Duration(milliseconds: 16));
          }
          await g.up();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 350));
          await tester.pump();
        }

        // 1. Arrasta pela alça
        final handles = find.byIcon(Icons.drag_indicator_rounded);
        await smoothMouseDrag(
          tester.getCenter(handles.at(1)),
          tester.getCenter(handles.at(3)) + const Offset(0, 20),
        );
        expect(
          service.getItemsForGroup(grp.id).map((l) => l.productId).toList(),
          equals([p2.id, p3.id, p1.id]),
        );

        // 2. Arrasta pelo espaço livre no meio da linha
        final tBeta = tester.getCenter(find.text('ITEM BETA WIN'));
        final tAlfa = tester.getCenter(find.text('ITEM ALFA WIN'));
        await smoothMouseDrag(
          tBeta + const Offset(220, 0),
          Offset(tBeta.dx + 220, tAlfa.dy + 20),
        );
        expect(
          service.getItemsForGroup(grp.id).map((l) => l.productId).toList(),
          equals([p3.id, p1.id, p2.id]),
        );

        await tester.runAsync(() async {
          await service.deleteProductGroup(grp.id);
        });
      },
    );

    test('Relatório de Necessidade nos Grupos: herda saldo da posição anterior (mesmo se anterior estiver fora) e calcula falta de insumos', () async {
      final service = InventoryService.instance;
      service.setMode(localMode: true);

      const insumoSmd = ProductModel(
        id: 'need-insumo-smd',
        name: 'Resistor SMD Necessidade',
        internalCode: 'NS-1',
        masterCategories: ['eletronica'],
        categoryIds: [],
        quantity: 300,
      );
      const insumoLed = ProductModel(
        id: 'need-insumo-led',
        name: 'LED 5050 Necessidade',
        internalCode: 'NL-1',
        masterCategories: ['eletronica'],
        categoryIds: [],
        quantity: 120,
      );
      // Posição 1: PCI Virgem (100 un em estoque)
      const pciVirgem = ProductModel(
        id: 'need-pci-virgem',
        name: 'PCI Virgem Necessidade',
        internalCode: 'NP-0',
        masterCategories: ['eletronica'],
        categoryIds: [],
        quantity: 100,
      );
      // Posição 2: Placa Só SMD (40 un em estoque — será marcada FORA do relatório!)
      const placaSmd = ProductModel(
        id: 'need-placa-smd',
        name: 'Placa Só SMD Necessidade',
        internalCode: 'NP-1',
        masterCategories: ['eletronica'],
        categoryIds: [],
        quantity: 40,
      );
      // Posição 3: Placa Pronta (0 un em estoque — vai montar usando as 40 un da Posição 2!)
      const placaPronta = ProductModel(
        id: 'need-placa-pronta',
        name: 'Placa Pronta Necessidade',
        internalCode: 'NP-2',
        masterCategories: ['eletronica'],
        categoryIds: [],
        quantity: 0,
      );
      // Posição 4: Placa Embalada (0 un — posição anterior (Pos 3) tem 0 un -> não pré-selecionada)
      const placaEmbalada = ProductModel(
        id: 'need-placa-embalada',
        name: 'Placa Embalada Necessidade',
        internalCode: 'NP-3',
        masterCategories: ['eletronica'],
        categoryIds: [],
        quantity: 0,
      );

      for (final p in [insumoSmd, insumoLed, pciVirgem, placaSmd, placaPronta, placaEmbalada]) {
        await service.createProduct(p);
      }

      // Placa Só SMD usa 2 Resistores SMD; Placa Pronta usa 5 LEDs; Placa Embalada usa 10 LEDs
      await service.setProductBomItems(placaSmd.id, [
        (componentProductId: insumoSmd.id, quantityPerUnit: 2, notes: null),
      ]);
      await service.setProductBomItems(placaPronta.id, [
        (componentProductId: insumoLed.id, quantityPerUnit: 5, notes: null),
      ]);
      await service.setProductBomItems(placaEmbalada.id, [
        (componentProductId: insumoLed.id, quantityPerUnit: 10, notes: null),
      ]);

      final grp = await service.createProductGroup(
        name: 'Grupo Pipeline Posicoes Teste',
        masterCategory: 'eletronica',
        initialEntries: [
          GroupItemInput(productId: pciVirgem.id, stageLabel: 'PCI Virgem'), // Pos 1 (100 un)
          GroupItemInput(productId: placaSmd.id, stageLabel: 'Só SMD'),      // Pos 2 (40 un)
          GroupItemInput(productId: placaPronta.id, stageLabel: 'Pronta'),   // Pos 3 (0 un)
          GroupItemInput(productId: placaEmbalada.id, stageLabel: 'Embal.'), // Pos 4 (0 un)
        ],
      );

      // Marca Posição 2 (Placa Só SMD) para ficar FORA dos relatórios de necessidade
      final linksBefore = service.getItemsForGroup(grp.id);
      final linkSmd = linksBefore.firstWhere((l) => l.productId == placaSmd.id);
      await service.setGroupItemExcludeFromNeedReport(
        groupId: grp.id,
        linkId: linkSmd.id,
        exclude: true,
      );

      final updatedLinkSmd =
          service.getItemsForGroup(grp.id).firstWhere((l) => l.id == linkSmd.id);
      expect(updatedLinkSmd.excludeFromNeedReport, isTrue);

      // Fallback [[cat:...]][[no_need]] faz round-trip completo
      final fallbackModel = ProductGroupItemModel.fromMap({
        'id': 'fb-1',
        'group_id': grp.id,
        'product_id': placaSmd.id,
        'stage_label': updatedLinkSmd
            .copyWith(categoryKey: 'cat-x')
            .encodeStageLabelForFallback(),
        'sort_order': 1,
      });
      expect(fallbackModel.categoryKey, equals('cat-x'));
      expect(fallbackModel.excludeFromNeedReport, isTrue);
      expect(fallbackModel.stageLabel, equals('Só SMD'));

      // Gera preset automático a partir do grupo
      final preset = BomReportDialog.buildGroupPreset(
        groups: [grp],
        groupItems: service.currentProductGroupItems,
        products: service.currentProducts,
      );

      // Pos 1 (PCI Virgem): 1ª posição em grupo multi-estágio -> ponto de partida do fluxo
      // Pos 2 (Placa Só SMD): marcada FORA do relatório (40 un) -> não monta agora, passa 40 adiante
      // Pos 3 (Placa Pronta, 0 un): monta 40 un vindas da Pos 2 (mesmo Pos 2 estando fora!)
      // Pos 4 (Placa Embalada, 0 un): fluxo linear! Recebe as 40 un que serão montadas na Pos 3!
      expect(
        preset.autoSelectedQuantities,
        equals({
          placaPronta.id: 40.0,
          placaEmbalada.id: 40.0,
        }),
      );
      expect(
        preset.allGroupProductIds,
        containsAll([pciVirgem.id, placaPronta.id, placaEmbalada.id]),
      );
      expect(preset.allGroupProductIds, isNot(contains(placaSmd.id)));
      expect(preset.excludedLinksCount, equals(1));
      expect(preset.quantityOriginHints[placaPronta.id]?.first, contains('3º ← 2º'));
      expect(preset.quantityOriginHints[placaEmbalada.id]?.first, contains('4º ← 3º'));

      // Cálculo de necessidade automático: 40x Placa Pronta * 5 LEDs = 200 necessários; estoque 120 -> falta 80
      final reqAuto = BomReportDialog.calculateRequiredInputs(
        selections: [
          BomBuildSelection(
            product: placaPronta,
            buildQuantity: preset.autoSelectedQuantities[placaPronta.id]!,
          ),
        ],
        allBomItems: service.currentBomItems,
        allProducts: service.currentProducts,
      );
      expect(reqAuto.length, equals(1));
      expect(reqAuto.single.totalRequired, equals(200));
      expect(reqAuto.single.currentStock, equals(120));
      expect(reqAuto.single.missingQuantity, equals(80));

      // Se desmarcar "Fora do relatório" na Pos 2 (40 un) e marcar Pos 1 (100 un) fora:
      // Fluxo linear cumulativo:
      // Pos 1 (100 un, fora) -> Pos 2 (40 un, incl.) monta 100 -> Pos 3 (0 un, incl.) monta 100 + 40 = 140
      // -> Pos 4 (0 un, incl.) monta 140 + 0 = 140!
      final linkPci = linksBefore.firstWhere((l) => l.productId == pciVirgem.id);
      await service.setGroupItemExcludeFromNeedReport(
        groupId: grp.id,
        linkId: linkPci.id,
        exclude: true,
      );
      await service.setGroupItemExcludeFromNeedReport(
        groupId: grp.id,
        linkId: linkSmd.id,
        exclude: false,
      );
      final presetAll = BomReportDialog.buildGroupPreset(
        groups: [grp],
        groupItems: service.currentProductGroupItems,
        products: service.currentProducts,
      );
      expect(presetAll.autoSelectedQuantities[placaSmd.id], equals(100.0));      // Pos 2 <- Pos 1 (100)
      expect(presetAll.autoSelectedQuantities[placaPronta.id], equals(140.0));   // Pos 3 <- Pos 2 (100 + 40)
      expect(presetAll.autoSelectedQuantities[placaEmbalada.id], equals(140.0)); // Pos 4 <- Pos 3 (140 + 0)
      expect(presetAll.quantityOriginHints[placaPronta.id]?.first, contains('100 + 40 = 140'));

      // Exemplo exato do usuário (100 na Pos 1 [fora], 0 na Pos 2 [incl.], 0 na Pos 3 [incl.]) -> 100 e 100
      final presetZeroMid = BomReportDialog.buildGroupPreset(
        groups: [grp],
        groupItems: service.currentProductGroupItems,
        products: service.currentProducts
            .map((p) => p.id == placaSmd.id ? p.copyWith(quantity: 0) : p)
            .toList(),
      );
      expect(presetZeroMid.autoSelectedQuantities[placaSmd.id], equals(100.0));
      expect(presetZeroMid.autoSelectedQuantities[placaPronta.id], equals(100.0));
      expect(presetZeroMid.autoSelectedQuantities[placaEmbalada.id], equals(100.0));

      // Exemplo exato do usuário (100 na Pos 1 [fora], 50 na Pos 2 [incl.], 0 na Pos 3 [incl.]) -> 100 e 150
      final presetFiftyMid = BomReportDialog.buildGroupPreset(
        groups: [grp],
        groupItems: service.currentProductGroupItems,
        products: service.currentProducts
            .map((p) => p.id == placaSmd.id ? p.copyWith(quantity: 50) : p)
            .toList(),
      );
      expect(presetFiftyMid.autoSelectedQuantities[placaSmd.id], equals(100.0));
      expect(presetFiftyMid.autoSelectedQuantities[placaPronta.id], equals(150.0));
      expect(presetFiftyMid.autoSelectedQuantities[placaEmbalada.id], equals(150.0));

      // Usuário seleciona manualmente item sem saldo anterior (Placa Embalada) com qtd 15 -> +150 LEDs
      final reqWithManualZero = BomReportDialog.calculateRequiredInputs(
        selections: [
          BomBuildSelection(product: placaPronta, buildQuantity: 40),
          BomBuildSelection(product: placaEmbalada, buildQuantity: 15),
        ],
        allBomItems: service.currentBomItems,
        allProducts: service.currentProducts,
      );
      expect(reqWithManualZero.single.totalRequired, equals(350));
      expect(reqWithManualZero.single.currentStock, equals(120));
      expect(reqWithManualZero.single.missingQuantity, equals(230));

      await service.deleteProductGroup(grp.id);
    });

    test('Insumos substitutos por produto: isola por produto, reserva demanda principal primeiro e sinaliza principal insuficiente', () async {
      final service = InventoryService.instance;
      service.setMode(localMode: true);

      // Verifica serialização/fallback em notes (zero SQL obrigatório)
      final bomRoundTrip = ProductBomItemModel.fromMap(
        const ProductBomItemModel(
          id: 'bom-rt',
          parentProductId: 'p-parent',
          componentProductId: 'p-comp',
          quantityPerUnit: 2,
          notes: 'R1-R2',
          substituteProductIds: ['p-sub-1', 'p-sub-2'],
        ).toMap(forDatabaseInsert: true, encodeSubstitutesInNotes: true),
      );
      expect(bomRoundTrip.notes, equals('R1-R2'));
      expect(bomRoundTrip.substituteProductIds, equals(['p-sub-1', 'p-sub-2']));

      const res5 = ProductModel(
        id: 'sub-res-5',
        name: 'Resistor 1M 5%',
        internalCode: 'R1M-5',
        masterCategories: ['eletronica'],
        categoryIds: [],
        quantity: 1000,
      );
      const res1 = ProductModel(
        id: 'sub-res-1',
        name: 'Resistor 1M 1%',
        internalCode: 'R1M-1',
        masterCategories: ['eletronica'],
        categoryIds: [],
        quantity: 1500,
      );
      const resExtra = ProductModel(
        id: 'sub-res-extra',
        name: 'Resistor 1M 5% Outro',
        internalCode: 'R1M-5B',
        masterCategories: ['eletronica'],
        categoryIds: [],
        quantity: 200,
      );
      const placaA = ProductModel(
        id: 'sub-placa-a',
        name: 'Placa A (Aceita Substituto)',
        internalCode: 'PTS-A',
        masterCategories: ['eletronica'],
        categoryIds: [],
        quantity: 0,
      );
      const placaB = ProductModel(
        id: 'sub-placa-b',
        name: 'Placa B (Sem Substituto)',
        internalCode: 'PTS-B',
        masterCategories: ['eletronica'],
        categoryIds: [],
        quantity: 0,
      );

      for (final p in [res5, res1, resExtra, placaA, placaB]) {
        await service.createProduct(p);
      }

      // Placa A: 1 placa usa 20x Resistor 1M 5% (aceita 1M 1% como substituto) e 6x Resistor 1M 1%
      // Montando 100 placas: precisa 2000 do 5% (tem 1000) e 600 do 1% (tem 1500)
      await service.setProductBomItems(
        placaA.id,
        [
          (componentProductId: res5.id, quantityPerUnit: 20, notes: null),
          (componentProductId: res1.id, quantityPerUnit: 6, notes: null),
        ],
        substitutesByComponentId: {
          res5.id: [res5.id, placaA.id, res1.id, res1.id], // sanitiza auto-vínculo, pai e duplicados
        },
      );
      final bomPlacaA = service.getBomItemsForProduct(placaA.id);
      expect(
        bomPlacaA.firstWhere((b) => b.componentProductId == res5.id).substituteProductIds,
        equals([res1.id]),
      );

      // Placa B: usa 10x Resistor 1M 5%, MAS NÃO autoriza 1M 1% como substituto!
      await service.setProductBomItems(
        placaB.id,
        [
          (componentProductId: res5.id, quantityPerUnit: 10, notes: null),
        ],
      );

      // Cenário 1: Exemplo clássico na Placa A (100 placas)
      final report = BomReportDialog.calculateRequiredInputs(
        selections: const [BomBuildSelection(product: placaA, buildQuantity: 100)],
        allBomItems: service.currentBomItems,
        allProducts: service.currentProducts,
      );

      final r5 = report.firstWhere((r) => r.component.id == res5.id);
      final r1 = report.firstWhere((r) => r.component.id == res1.id);

      // 1M 1% separa 600 principais (de 1500) -> sobram 900 como substituto na Placa A
      // 1M 5% tem 1000 principais + 900 substitutos = 1900 -> faltam exatamente 100!
      expect(r5.totalRequired, equals(2000));
      expect(r5.primaryStock, equals(1000));
      expect(r5.primaryMissingQuantity, equals(1000));
      expect(r5.isPrimaryMissing, isTrue);
      expect(r5.substituteStock, equals(900));
      expect(r5.currentStock, equals(1900));
      expect(r5.usedFromSubstitutes, equals(900));
      expect(r5.missingQuantity, equals(100));
      expect(r5.isPrimaryInsufficient, isTrue);
      expect(r5.usesSubstitutes, isTrue);
      expect(r5.substitutes.single.reservedAsPrimary, equals(600));
      expect(r5.substitutes.single.contributedStock, equals(900));
      expect(r5.substitutes.single.allowedForParents, equals([placaA.name]));

      // Verifica tabela do relatório: Estoque e Falta são EXCLUSIVAMENTE do insumo principal,
      // e as quantidades com substituto ficam na coluna separada "Com Substituto"
      final subTable = BomReportDialog.buildReportTableData(
        selections: const [BomBuildSelection(product: placaA, buildQuantity: 100)],
        requiredInputs: report,
        options: const BomReportFieldOptions(showPositionNotes: false),
      );
      expect(
        subTable.headers,
        equals([
          'Cód. Int.',
          'Insumo / Onde é usado / Substitutos',
          'Necessário',
          'Estoque',
          'Falta / Status',
          'Com Substituto',
        ]),
      );
      final r5RowIdx = report.indexWhere((r) => r.component.id == res5.id);
      final r5Row = subTable.rows[r5RowIdx];
      expect(r5Row[3], equals('1.000 un'));           // Somente principal!
      expect(r5Row[4], equals('Falta: 1.000 un'));    // Falta somente do principal!
      expect(r5Row[5], equals('Est: 1.900 un (+900)\nFalta: 100 un')); // Campo separado com substituto!

      // Sem a opção Substitutos: coluna "Com Substituto" não aparece
      final noSubTable = BomReportDialog.buildReportTableData(
        selections: const [BomBuildSelection(product: placaA, buildQuantity: 100)],
        requiredInputs: report,
        options: const BomReportFieldOptions(
          showPositionNotes: false,
          showSubstitutes: false,
        ),
      );
      expect(noSubTable.headers, isNot(contains('Com Substituto')));
      expect(noSubTable.rows[r5RowIdx][3], equals('1.000 un'));
      expect(noSubTable.rows[r5RowIdx][4], equals('Falta: 1.000 un'));

      expect(r1.totalRequired, equals(600));
      expect(r1.primaryStock, equals(1500));
      expect(r1.missingQuantity, equals(0));
      expect(r1.isPrimaryInsufficient, isFalse);
      expect(r1.lentToPrimaries.single.quantity, equals(900));

      // Cenário 2: Relatório SOMENTE para Placa B (que NÃO autorizou substituto!)
      // Precisa 1500 de 1M 5%, tem 1000 -> NÃO pode usar os 1500 de 1M 1%! Faltam 500!
      final reportOnlyB = BomReportDialog.calculateRequiredInputs(
        selections: const [BomBuildSelection(product: placaB, buildQuantity: 150)],
        allBomItems: service.currentBomItems,
        allProducts: service.currentProducts,
      );
      final r5OnlyB = reportOnlyB.single;
      expect(r5OnlyB.totalRequired, equals(1500));
      expect(r5OnlyB.primaryStock, equals(1000));
      expect(r5OnlyB.substituteStock, equals(0));
      expect(r5OnlyB.currentStock, equals(1000));
      expect(r5OnlyB.missingQuantity, equals(500));
      expect(r5OnlyB.hasSubstitutesConfigured, isFalse);
      expect(r5OnlyB.usesSubstitutes, isFalse);

      // Cenário 3: Relatório COMBINADO (Placa A + Placa B)
      // Placa B (sem substituto) precisa 1200 de 1M 5%; Placa A (com substituto 1M 1%) precisa 300 de 1M 5% (15 placas) + 90 de 1M 1%.
      // Estoque de 1M 5% = 1000 -> vai TODO para Placa B (inflexível) -> Placa B ainda fica com falta de 200!
      // Placa A usa 300 da sobra de 1M 1% (1500 - 90 = 1410) -> cobre Placa A, mas NÃO pode cobrir a falta de 200 da Placa B!
      final reportCombined = BomReportDialog.calculateRequiredInputs(
        selections: const [
          BomBuildSelection(product: placaA, buildQuantity: 15),  // 300 de 1M 5% (aceita 1M 1%) + 90 de 1M 1%
          BomBuildSelection(product: placaB, buildQuantity: 120), // 1200 de 1M 5% (NÃO aceita substituto)
        ],
        allBomItems: service.currentBomItems,
        allProducts: service.currentProducts,
      );
      final r5Comb = reportCombined.firstWhere((r) => r.component.id == res5.id);
      expect(r5Comb.totalRequired, equals(1500));
      expect(r5Comb.primaryStock, equals(1000));
      expect(r5Comb.usedFromSubstitutes, equals(300));
      expect(r5Comb.substituteStock, equals(300));
      expect(r5Comb.currentStock, equals(1300));
      expect(r5Comb.missingQuantity, equals(200)); // falta exclusiva da Placa B!
      expect(r5Comb.substitutes.single.allowedForParents, equals([placaA.name]));

      // Cenário 4: Dois insumos em falta na mesma placa compartilhando o MESMO substituto (res1)
      // NÃO podem contar os mesmos 900 sobrantes duas vezes!
      await service.setProductBomItems(
        placaA.id,
        [
          (componentProductId: res5.id, quantityPerUnit: 20, notes: null),    // precisa 2000 (tem 1000 -> consome 900 de res1)
          (componentProductId: res1.id, quantityPerUnit: 6, notes: null),     // precisa 600 (tem 1500 -> sobra 900)
          (componentProductId: resExtra.id, quantityPerUnit: 5, notes: null), // precisa 500 (tem 200 -> res1 já esgotado!)
        ],
        substitutesByComponentId: {
          res5.id: [res1.id],
          resExtra.id: [res1.id],
        },
      );

      final reportNoDouble = BomReportDialog.calculateRequiredInputs(
        selections: const [BomBuildSelection(product: placaA, buildQuantity: 100)],
        allBomItems: service.currentBomItems,
        allProducts: service.currentProducts,
      );
      final rExtra = reportNoDouble.firstWhere((r) => r.component.id == resExtra.id);
      expect(rExtra.primaryStock, equals(200));
      expect(rExtra.substituteStock, equals(0));
      expect(rExtra.currentStock, equals(200));
      expect(rExtra.missingQuantity, equals(300));

      // Cenário 5: Substituto cobre 100% da falta (80x Placa A -> precisa 1600 de 5% e 480 de 1%)
      await service.setProductBomItems(
        placaA.id,
        [
          (componentProductId: res5.id, quantityPerUnit: 20, notes: null),
          (componentProductId: res1.id, quantityPerUnit: 6, notes: null),
        ],
        substitutesByComponentId: {
          res5.id: [res1.id],
        },
      );
      final reportCovered = BomReportDialog.calculateRequiredInputs(
        selections: const [BomBuildSelection(product: placaA, buildQuantity: 80)],
        allBomItems: service.currentBomItems,
        allProducts: service.currentProducts,
      );
      final r5Covered = reportCovered.firstWhere((r) => r.component.id == res5.id);
      expect(r5Covered.totalRequired, equals(1600));
      expect(r5Covered.primaryStock, equals(1000));
      expect(r5Covered.substituteStock, equals(1020));
      expect(r5Covered.currentStock, equals(2020));
      expect(r5Covered.usedFromSubstitutes, equals(600));
      expect(r5Covered.missingQuantity, equals(0));
      expect(r5Covered.isPrimaryInsufficient, isTrue);
      expect(r5Covered.usesSubstitutes, isTrue);
    });

    test('Relatório de Necessidade personalizável: inclui Obs./Posição, limpa 2ª coluna e preserva quebras de linha no PDF', () async {
      final service = InventoryService.instance;
      service.setMode(localMode: true);

      const cap = ProductModel(
        id: 'cust-cap-1',
        name: 'CAPACITOR CERAMICO SMD 0805 - 1NF/25V X7R',
        internalCode: '1587',
        masterCategories: ['eletronica'],
        categoryIds: [],
        quantity: 0,
        location: 'Gaveta SMD-04',
      );
      const placa = ProductModel(
        id: 'cust-placa-1',
        name: 'PLACA ELETRONICA SLIM 800',
        internalCode: '3777',
        masterCategories: ['eletronica'],
        categoryIds: [],
        quantity: 0,
      );

      await service.createProduct(cap);
      await service.createProduct(placa);
      await service.setProductBomItems(placa.id, [
        (componentProductId: cap.id, quantityPerUnit: 2, notes: 'C1, C4'),
      ]);

      final selections = const [BomBuildSelection(product: placa, buildQuantity: 1)];
      final required = BomReportDialog.calculateRequiredInputs(
        selections: selections,
        allBomItems: service.currentBomItems,
        allProducts: service.currentProducts,
      );

      expect(required.single.hasPositionNotes, isTrue);
      expect(required.single.formattedPositionNotes(), equals('C1, C4'));

      // Modo padrão: inclui Obs./Posição e preserva \n entre nome e "Usado em:" no PDF
      final fullTable = BomReportDialog.buildReportTableData(
        selections: selections,
        requiredInputs: required,
        options: const BomReportFieldOptions(),
      );
      expect(fullTable.headers, contains('Obs. / Posição'));
      expect(fullTable.rows.single[1], contains('\nUsado em: '));
      expect(fullTable.rows.single[2], equals('C1, C4'));

      // Modo enxuto para montagem: somente Cód. Int., Insumo (apenas nome!), Obs./Posição e Necessário
      final minimalTable = BomReportDialog.buildReportTableData(
        selections: selections,
        requiredInputs: required,
        options: const BomReportFieldOptions(
          showInternalCode: true,
          showPositionNotes: true,
          showUsedIn: false,
          showSubstitutes: false,
          showLocation: false,
          showStock: false,
          showStatus: false,
        ),
      );
      expect(
        minimalTable.headers,
        equals(['Cód. Int.', 'Insumo', 'Obs. / Posição', 'Necessário']),
      );
      expect(minimalTable.rows.single[0], equals('1587'));
      expect(minimalTable.rows.single[1], equals('CAPACITOR CERAMICO SMD 0805 - 1NF/25V X7R'));
      expect(minimalTable.rows.single[2], equals('C1, C4'));
      expect(minimalTable.rows.single[3], equals('2 un'));

      // Localização opcional ativada
      final withLoc = BomReportDialog.buildReportTableData(
        selections: selections,
        requiredInputs: required,
        options: const BomReportFieldOptions(
          showInternalCode: false,
          showPositionNotes: false,
          showUsedIn: false,
          showSubstitutes: false,
          showLocation: true,
          showStock: false,
          showStatus: false,
        ),
      );
      expect(withLoc.headers, equals(['Insumo', 'Localização', 'Necessário']));
      expect(withLoc.rows.single[1], equals('Gaveta SMD-04'));
    });

    test('Pesquisa por código interno prioriza correspondência exata no topo (inclusive acima de nomes alfabéticos)', () {
      const products = [
        ProductModel(
          id: 'p-name-match',
          name: 'ALUMINIO PERFIL 629 MM',
          internalCode: '9999',
          masterCategories: ['producao'],
          categoryIds: [],
          quantity: 10,
        ),
        ProductModel(
          id: 'p-prefix-code',
          name: 'CAPACITOR 100NF',
          internalCode: '6290',
          masterCategories: ['eletronica'],
          categoryIds: [],
          quantity: 50,
        ),
        ProductModel(
          id: 'p-exact-code',
          name: 'RESISTOR SMD 1206 - 0R 5%',
          internalCode: '629',
          masterCategories: ['eletronica'],
          categoryIds: [],
          quantity: 1000,
        ),
        ProductModel(
          id: 'p-zero-padded',
          name: 'TRANSISTOR SMD',
          internalCode: '0629',
          masterCategories: ['eletronica'],
          categoryIds: [],
          quantity: 20,
        ),
      ];

      final ranked = ProductModel.filterAndSortByRelevance(products, '629');
      expect(ranked.first.id, equals('p-exact-code'));
      expect(ranked[1].id, equals('p-zero-padded'));
      expect(ranked[2].id, equals('p-prefix-code'));
      expect(ranked[3].id, equals('p-name-match'));
    });

    test('Histórico filtra movimentações pelo setor ativo (com fallback por categoria)', () {
      const prodEletr = ProductModel(
        id: 'hist-p-eletr',
        name: 'Resistor 10K',
        internalCode: '101',
        masterCategories: ['eletronica'],
        categoryIds: ['cat-smd'],
        quantity: 50,
      );
      const prodProd = ProductModel(
        id: 'hist-p-prod',
        name: 'Carcaça Plástica',
        internalCode: '202',
        masterCategories: ['producao'],
        categoryIds: ['cat-inj'],
        quantity: 20,
      );
      const cats = [
        CategoryModel(id: 'cat-smd', name: 'SMD', masterCategories: ['eletronica']),
        CategoryModel(id: 'cat-inj', name: 'Injeção', masterCategories: ['producao']),
      ];
      final productsById = {
        prodEletr.id: prodEletr,
        prodProd.id: prodProd,
      };
      final now = DateTime.now();
      final movEletr = StockMovementModel(
        id: 'm1',
        productId: prodEletr.id,
        productName: prodEletr.name,
        categoryNames: const ['SMD'],
        delta: -5,
        previousQuantity: 55,
        newQuantity: 50,
        type: 'UNIT_REMOVE',
        operatorName: 'Operador',
        createdAt: now,
      );
      final movProd = StockMovementModel(
        id: 'm2',
        productId: prodProd.id,
        productName: prodProd.name,
        categoryNames: const ['Injeção'],
        delta: 10,
        previousQuantity: 10,
        newQuantity: 20,
        type: 'UNIT_ADD',
        operatorName: 'Operador',
        createdAt: now,
      );
      final movDeletedEletr = StockMovementModel(
        id: 'm3',
        productId: 'deleted-prod-id',
        productName: 'CI Antigo',
        categoryNames: const ['SMD'],
        delta: -1,
        previousQuantity: 1,
        newQuantity: 0,
        type: 'UNIT_REMOVE',
        operatorName: 'Operador',
        createdAt: now,
      );

      expect(
        HistoryScreen.movementBelongsToSector(
          movement: movEletr,
          sectorId: 'eletronica',
          productsById: productsById,
          categories: cats,
        ),
        isTrue,
      );
      expect(
        HistoryScreen.movementBelongsToSector(
          movement: movProd,
          sectorId: 'eletronica',
          productsById: productsById,
          categories: cats,
        ),
        isFalse,
      );
      // Fallback por categoria quando o produto não existe mais no catálogo
      expect(
        HistoryScreen.movementBelongsToSector(
          movement: movDeletedEletr,
          sectorId: 'eletronica',
          productsById: productsById,
          categories: cats,
        ),
        isTrue,
      );
      // Setor 'todas' sempre mostra tudo
      expect(
        HistoryScreen.movementBelongsToSector(
          movement: movProd,
          sectorId: 'todas',
          productsById: productsById,
          categories: cats,
        ),
        isTrue,
      );
    });

    test('Relatório de Setor: filtro "Somente com estoque (> 0)" oculta itens zerados inclusive em divisão por categoria', () {
      const products = [
        ProductModel(
          id: 'sr-1',
          name: 'Item Com Estoque',
          internalCode: '10',
          masterCategories: ['eletronica'],
          categoryIds: ['cat-a'],
          quantity: 15,
        ),
        ProductModel(
          id: 'sr-2',
          name: 'Item Zerado',
          internalCode: '20',
          masterCategories: ['eletronica'],
          categoryIds: ['cat-a'],
          quantity: 0,
        ),
        ProductModel(
          id: 'sr-3',
          name: 'Item Dividido (Cat A=30, Cat B=0)',
          internalCode: '30',
          masterCategories: ['eletronica'],
          categoryIds: ['cat-a', 'cat-b'],
          categoryQuantities: {'cat-a': 30, 'cat-b': 0},
          quantity: 30,
        ),
      ];

      final allInSector = SectorReportDialog.buildSortedReportProducts(
        sourceProducts: products,
        sectorId: 'eletronica',
        isArchived: false,
        sortOrder: SectorReportSortOrder.byInternalCode,
        onlyWithStock: false,
      );
      expect(allInSector.length, equals(3));

      final onlyNonZero = SectorReportDialog.buildSortedReportProducts(
        sourceProducts: products,
        sectorId: 'eletronica',
        isArchived: false,
        sortOrder: SectorReportSortOrder.byInternalCode,
        onlyWithStock: true,
      );
      expect(onlyNonZero.map((p) => p.id), equals(['sr-1', 'sr-3']));

      // Filtrando especificamente pela cat-b onde sr-3 está zerado -> oculta sr-3 também!
      final onlyCatBNonZero = SectorReportDialog.buildSortedReportProducts(
        sourceProducts: products,
        sectorId: 'eletronica',
        isArchived: false,
        sortOrder: SectorReportSortOrder.byInternalCode,
        categoryIds: const {'cat-b'},
        onlyWithStock: true,
      );
      expect(onlyCatBNonZero, isEmpty);
    });

    test('Trocar categoria de produto com estoque separado atualiza também categoryQuantities e vínculos de grupo', () async {
      // 1. Teste unitário do helper remapCategoryQuantities
      final swapped = ProductModel.remapCategoryQuantities(
        current: const {'cat-x': 100, 'cat-y': 50},
        sourceCategoryId: 'cat-x',
        targetCategoryId: 'cat-z',
      );
      expect(swapped, equals({'cat-z': 100.0, 'cat-y': 50.0}));

      // Caso de fusão quando cat-z já existia na separação
      final merged = ProductModel.remapCategoryQuantities(
        current: const {'cat-x': 30, 'cat-y': 50, 'cat-z': 20},
        sourceCategoryId: 'cat-x',
        targetCategoryId: 'cat-z',
      );
      expect(merged, equals({'cat-z': 50.0, 'cat-y': 50.0}));

      // Caso de colapso para 1 categoria (cat-x + cat-z -> somente cat-z)
      final collapsed = ProductModel.remapCategoryQuantities(
        current: const {'cat-x': 30, 'cat-z': 20},
        sourceCategoryId: 'cat-x',
        targetCategoryId: 'cat-z',
      );
      expect(collapsed, isEmpty);

      // 2. Teste end-to-end em InventoryService.bulkChangeProductsCategory
      final service = InventoryService.instance;
      service.setMode(localMode: true);
      for (final name in const ['Cat Split X', 'Cat Split Y', 'Cat Split Z']) {
        final existing = service.currentCategories
            .where((c) => c.name.toLowerCase() == name.toLowerCase())
            .toList();
        for (final c in existing) {
          await service.deleteCategory(c.id);
        }
      }
      for (final g in service.currentProductGroups
          .where((g) => g.name.toLowerCase() == 'grupo swap split')
          .toList()) {
        await service.deleteProductGroup(g.id);
      }
      if (service.getProductById('prod-swap-split-1') != null) {
        await service.deleteProduct('prod-swap-split-1', pin: '2026');
      }

      final catX = await service.createCategory(name: 'Cat Split X', masterCategories: ['eletronica']);
      final catY = await service.createCategory(name: 'Cat Split Y', masterCategories: ['eletronica']);
      final catZ = await service.createCategory(name: 'Cat Split Z', masterCategories: ['eletronica']);

      final prod = ProductModel(
        id: 'prod-swap-split-1',
        name: 'Placa Teste Swap Split',
        masterCategories: const ['eletronica'],
        categoryIds: [catX.id, catY.id],
        categoryNames: [catX.name, catY.name],
        categoryQuantities: {catX.id: 100.0, catY.id: 50.0},
        quantity: 150,
      );
      await service.createProduct(prod, pin: '2026');

      final grp = await service.createProductGroup(
        name: 'Grupo Swap Split',
        masterCategory: 'eletronica',
        initialEntries: [
          GroupItemInput(productId: prod.id, categoryKey: catX.id, stageLabel: 'Estágio X'),
        ],
      );

      final count = await service.bulkChangeProductsCategory(
        productIds: [prod.id],
        sourceCategoryId: catX.id,
        targetCategoryId: catZ.id,
      );
      expect(count, equals(1));

      final updated = service.currentProducts.firstWhere((p) => p.id == prod.id);
      expect(updated.categoryIds, containsAll([catY.id, catZ.id]));
      expect(updated.categoryIds, isNot(contains(catX.id)));
      expect(updated.hasCategorySplit, isTrue);
      expect(updated.categoryQuantities.containsKey(catX.id), isFalse);
      expect(updated.categoryQuantities[catZ.id], equals(100.0));
      expect(updated.categoryQuantities[catY.id], equals(50.0));
      expect(updated.quantity, equals(150.0));

      final grpLinks = service.getItemsForGroup(grp.id);
      expect(grpLinks.length, equals(1));
      expect(grpLinks.first.categoryKey, equals(catZ.id));
    });

    test('Filtro combinado por categorias na tela inicial retorna apenas categorias co-ocorrentes nos mesmos produtos', () {
      const prods = [
        ProductModel(
          id: 'co-1',
          name: 'Placa A',
          masterCategories: ['eletronica'],
          categoryIds: ['placas', 'smd', 'revisar'],
          quantity: 10,
        ),
        ProductModel(
          id: 'co-2',
          name: 'Placa B',
          masterCategories: ['eletronica'],
          categoryIds: ['placas', 'pth'],
          quantity: 20,
        ),
        ProductModel(
          id: 'co-3',
          name: 'Resistor 10k',
          masterCategories: ['eletronica'],
          categoryIds: ['resistores', 'smd'],
          quantity: 100,
        ),
      ];

      // Selecionando "placas": aparecem "smd", "revisar" e "pth" (NÃO "resistores")
      final afterPlacas = ProductModel.coOccurringCategoryIds(
        products: prods,
        selectedCategoryIds: const ['placas'],
      );
      expect(afterPlacas, equals({'smd', 'revisar', 'pth'}));

      // Combinando "placas" + "smd": resta apenas "revisar" (NÃO "pth", NÃO "resistores")
      final afterPlacasAndSmd = ProductModel.coOccurringCategoryIds(
        products: prods,
        selectedCategoryIds: const ['placas', 'smd'],
      );
      expect(afterPlacasAndSmd, equals({'revisar'}));

      // Combinando "placas" + "smd" + "revisar": nenhuma outra categoria restante
      final afterAllThree = ProductModel.coOccurringCategoryIds(
        products: prods,
        selectedCategoryIds: const ['placas', 'smd', 'revisar'],
      );
      expect(afterAllThree, isEmpty);
    });

    test('Substitutos gerais do componente aplicam-se automaticamente a todos os produtos e coexistem com substitutos específicos', () async {
      final service = InventoryService.instance;
      service.setMode(localMode: true);

      const res5 = ProductModel(
        id: 'gen-res-1m-5',
        name: 'Resistor 1M 5%',
        internalCode: 'R1M5',
        masterCategories: ['eletronica'],
        categoryIds: [],
        quantity: 1000,
      );
      const res1 = ProductModel(
        id: 'gen-res-1m-1',
        name: 'Resistor 1M 1%',
        internalCode: 'R1M1',
        masterCategories: ['eletronica'],
        categoryIds: [],
        quantity: 1500,
      );
      const resAltA = ProductModel(
        id: 'gen-res-1m-alt-a',
        name: 'Resistor 1M 0.5% (Só Placa A)',
        internalCode: 'R1M05',
        masterCategories: ['eletronica'],
        categoryIds: [],
        quantity: 200,
      );
      const placaA = ProductModel(
        id: 'gen-placa-a',
        name: 'Placa Alpha',
        internalCode: 'PA',
        masterCategories: ['eletronica'],
        categoryIds: [],
        quantity: 0,
      );
      const placaB = ProductModel(
        id: 'gen-placa-b',
        name: 'Placa Beta',
        internalCode: 'PB',
        masterCategories: ['eletronica'],
        categoryIds: [],
        quantity: 0,
      );

      // Cadastra substituto GERAL em Resistor 1M 5% -> Resistor 1M 1%
      await service.setProductSubstitutes(res5.id, [res1.id]);
      final savedGeneral = service.getSubstitutesForProduct(res5.id);
      expect(savedGeneral.length, equals(1));
      expect(savedGeneral.first.primaryProductId, equals(res5.id));
      expect(savedGeneral.first.substituteProductId, equals(res1.id));

      // Nenhuma das duas placas precisa cadastrar res1 manualmente: ele entra automaticamente.
      // Placa A exige 1000 de res5 + 600 de res1; Placa B exige 1000 de res5.
      final bomItems = <ProductBomItemModel>[
        ProductBomItemModel(
          id: 'gb-1',
          parentProductId: placaA.id,
          componentProductId: res5.id,
          quantityPerUnit: 10,
        ),
        ProductBomItemModel(
          id: 'gb-2',
          parentProductId: placaA.id,
          componentProductId: res1.id,
          quantityPerUnit: 6,
        ),
        ProductBomItemModel(
          id: 'gb-3',
          parentProductId: placaB.id,
          componentProductId: res5.id,
          quantityPerUnit: 10,
        ),
      ];

      final report = BomReportDialog.calculateRequiredInputs(
        selections: const [
          BomBuildSelection(product: placaA, buildQuantity: 100),
          BomBuildSelection(product: placaB, buildQuantity: 100),
        ],
        allBomItems: bomItems,
        allProducts: const [res5, res1, resAltA, placaA, placaB],
        generalSubstitutes: savedGeneral,
      );

      final r5 = report.firstWhere((r) => r.component.id == res5.id);
      final r1 = report.firstWhere((r) => r.component.id == res1.id);

      // Demanda total de res5 = 2000; estoque principal = 1000 -> falta principal = 1000.
      // res1 tem 1500, reserva 600 como principal para Placa A -> sobra 900 como substituto GERAL.
      // Com substituto: 1000 + 900 = 1900 -> falta com substituto = 100.
      expect(r5.totalRequired, equals(2000));
      expect(r5.primaryStock, equals(1000));
      expect(r5.primaryMissingQuantity, equals(1000));
      expect(r5.substituteStock, equals(900));
      expect(r5.currentStock, equals(1900));
      expect(r5.missingQuantity, equals(100));
      expect(r5.substitutes.length, equals(1));
      expect(r5.substitutes.first.isGeneral, isTrue);
      expect(r5.substitutes.first.reservedAsPrimary, equals(600));
      expect(r1.primaryStock, equals(1500));
      expect(r1.missingQuantity, equals(0));
      expect(r1.lentToPrimaries.fold<double>(0.0, (s, l) => s + l.quantity), equals(900));

      // Verifica marcação [Geral] e separação de colunas na tabela do PDF
      final tableData = BomReportDialog.buildReportTableData(
        selections: const [
          BomBuildSelection(product: placaA, buildQuantity: 100),
          BomBuildSelection(product: placaB, buildQuantity: 100),
        ],
        requiredInputs: report,
        options: const BomReportFieldOptions(),
      );
      final rowRes5 = tableData.rows.firstWhere((row) => row[1].startsWith('Resistor 1M 5%'));
      expect(rowRes5[1], contains('Resistor 1M 1% [Geral]'));
      expect(tableData.headers.last, equals('Com Substituto'));
      expect(rowRes5.last, contains('Falta: 100 un'));

      // Agora mistura substituto GERAL (res1) + substituto ESPECÍFICO (resAltA só na Placa A):
      // Placa A usa 1200 de res5, Placa B usa 1000 de res5; res5=1000, res1=0, resAltA=200.
      // Estoque principal de res5 (1000) vai primeiro para Placa B (que só tem o geral res1 com 0 de sobra -> menos opções),
      // Placa A fica com falta de 1200 e recebe 200 de resAltA -> falta final 1000.
      // Se Placa B precisar de 1500 e Placa A de 100 (res5=0, res1=0, resAltA=200):
      // resAltA cobre APENAS os 100 da Placa A e NUNCA vaza os outros 100 para Placa B!
      final mixedBom = <ProductBomItemModel>[
        ProductBomItemModel(
          id: 'gb-mix-a',
          parentProductId: placaA.id,
          componentProductId: res5.id,
          quantityPerUnit: 1,
          substituteProductIds: [resAltA.id],
        ),
        ProductBomItemModel(
          id: 'gb-mix-b',
          parentProductId: placaB.id,
          componentProductId: res5.id,
          quantityPerUnit: 15,
        ),
      ];
      final mixedReport = BomReportDialog.calculateRequiredInputs(
        selections: const [
          BomBuildSelection(product: placaA, buildQuantity: 100),
          BomBuildSelection(product: placaB, buildQuantity: 100),
        ],
        allBomItems: mixedBom,
        allProducts: [
          res5.copyWith(quantity: 0),
          res1.copyWith(quantity: 0),
          resAltA,
          placaA,
          placaB,
        ],
        generalSubstitutes: [
          ProductSubstituteModel(
            id: 'gs-1',
            primaryProductId: res5.id,
            substituteProductId: res1.id,
          ),
        ],
      );
      final mixedR5 = mixedReport.firstWhere((r) => r.component.id == res5.id);
      expect(mixedR5.totalRequired, equals(1600));
      // Apenas os 100 da Placa A foram cobertos por resAltA; os 1500 da Placa B permanecem em falta
      expect(mixedR5.usedFromSubstitutes, equals(100));
      expect(mixedR5.missingQuantity, equals(1500));
      final subAlt = mixedR5.substitutes.firstWhere((s) => s.substitute.id == resAltA.id);
      final subGen = mixedR5.substitutes.firstWhere((s) => s.substitute.id == res1.id);
      expect(subAlt.isGeneral, isFalse);
      expect(subAlt.allowedForParents, equals([placaA.name]));
      expect(subGen.isGeneral, isTrue);

      // Limpa substituto geral criado no singleton do teste
      await service.setProductSubstitutes(res5.id, []);
    });
  });
}
