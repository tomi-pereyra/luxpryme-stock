import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/utils/platform_io.dart';
import '../../../core/widgets/app_snackbar.dart';
import '../../../data/models/product_bom_item_model.dart';
import '../../../data/models/product_group_model.dart';
import '../../../data/models/product_model.dart';
import '../../../data/models/product_substitute_model.dart';
import '../../../data/services/inventory_service.dart';
import 'sector_report_dialog.dart';

class BomBuildSelection {
  final ProductModel product;
  final double buildQuantity;

  const BomBuildSelection({
    required this.product,
    required this.buildQuantity,
  });
}

class BomSubstituteContribution {
  final ProductModel substitute;
  final double totalSubstituteStock;
  /// Quanto do substituto já foi reservado para atender a sua própria demanda como insumo principal.
  final double reservedAsPrimary;
  /// Sobra disponível do substituto que entra somada no estoque deste insumo principal.
  final double contributedStock;
  /// Quanto dessa sobra foi efetivamente alocado para cobrir falta do insumo principal.
  final double usedToCoverShortfall;
  /// Nomes dos produtos selecionados que autorizam este substituto especificamente.
  final List<String> allowedForParents;
  /// Verdadeiro quando o substituto está cadastrado de forma geral no próprio componente
  /// (aplicando-se automaticamente a todos os produtos que usam o componente principal).
  final bool isGeneral;

  const BomSubstituteContribution({
    required this.substitute,
    required this.totalSubstituteStock,
    required this.reservedAsPrimary,
    required this.contributedStock,
    required this.usedToCoverShortfall,
    this.allowedForParents = const [],
    this.isGeneral = false,
  });
}

class BomReportFieldOptions {
  final bool showInternalCode;
  final bool showPositionNotes;
  final bool showUsedIn;
  final bool showSubstitutes;
  final bool showLocation;
  final bool showStock;
  final bool showStatus;

  const BomReportFieldOptions({
    this.showInternalCode = true,
    this.showPositionNotes = true,
    this.showUsedIn = true,
    this.showSubstitutes = true,
    this.showLocation = false,
    this.showStock = true,
    this.showStatus = true,
  });
}

class BomRequiredComponent {
  final ProductModel component;
  final double totalRequired;
  /// Estoque apenas do insumo principal (sem substitutos).
  final double primaryStock;
  /// Estoque adicional vindo das sobras disponíveis dos insumos substitutos.
  final double substituteStock;
  /// Estoque total somado exibido no relatório (principal + substitutos disponíveis).
  final double currentStock;
  /// Quanto falta considerando principal + substitutos.
  final double missingQuantity;
  /// Quanto foi efetivamente alocado de substitutos porque o principal não bastou.
  final double usedFromSubstitutes;
  final List<BomSubstituteContribution> substitutes;
  final List<({String primaryName, double quantity})> lentToPrimaries;
  final List<({String parentName, double quantity})> usages;
  /// Observações / posições cadastradas nos insumos dos produtos selecionados (ex.: "R1-R4").
  final List<({String parentName, String note})> positionNotes;

  const BomRequiredComponent({
    required this.component,
    required this.totalRequired,
    double? primaryStock,
    this.substituteStock = 0.0,
    required this.currentStock,
    required this.missingQuantity,
    this.usedFromSubstitutes = 0.0,
    this.substitutes = const [],
    this.lentToPrimaries = const [],
    required this.usages,
    this.positionNotes = const [],
  }) : primaryStock = primaryStock ?? currentStock;

  /// Quanto falta considerando principal + substitutos.
  bool get isMissing => missingQuantity > 0;
  /// Quanto falta considerando APENAS o insumo principal (sem substitutos).
  double get primaryMissingQuantity => totalRequired > primaryStock
      ? ((totalRequired - primaryStock) * 1000).roundToDouble() / 1000
      : 0.0;
  /// Verdadeiro quando o estoque do insumo principal sozinho NÃO cobre o necessário.
  bool get isPrimaryMissing => primaryMissingQuantity > 0;
  /// Alias de compatibilidade: verdadeiro quando o principal sozinho não basta.
  bool get isPrimaryInsufficient => isPrimaryMissing;
  /// Verdadeiro quando está recorrendo a substitutos para suprir falta do principal.
  bool get usesSubstitutes => isPrimaryMissing && usedFromSubstitutes > 0;
  bool get hasSubstitutesConfigured => substitutes.isNotEmpty;
  bool get hasPositionNotes => positionNotes.isNotEmpty;

  String formattedPositionNotes({bool includeParentName = false}) {
    if (positionNotes.isEmpty) return '';
    if (!includeParentName) {
      final uniqueNotes = <String>[];
      for (final p in positionNotes) {
        if (!uniqueNotes.contains(p.note)) {
          uniqueNotes.add(p.note);
        }
      }
      return uniqueNotes.join(' | ');
    }
    return positionNotes.map((p) => '${p.parentName}: ${p.note}').join(' | ');
  }
}

class GroupNeedReportPreset {
  /// Produtos nos grupos (não excluídos) pré-selecionados automaticamente com a
  /// quantidade herdada da posição anterior dentro do grupo.
  final Map<String, double> autoSelectedQuantities;

  /// Todos os produtos cadastrados nos grupos (não excluídos), incluindo os sem
  /// quantidade automática (ex.: 1ª posição ou posição anterior zerada).
  final Set<String> allGroupProductIds;

  /// Nomes dos grupos aos quais cada produto pertence (para exibição informativa).
  final Map<String, List<String>> productGroupNames;

  /// Descrição curta da origem da quantidade automática por produto
  /// (ex.: "Placa Slim: 3º ← 2º (80 un)").
  final Map<String, List<String>> quantityOriginHints;

  /// Quantidade de vínculos de grupo marcados como "Fora dos relatórios de necessidade".
  final int excludedLinksCount;

  const GroupNeedReportPreset({
    required this.autoSelectedQuantities,
    required this.allGroupProductIds,
    required this.productGroupNames,
    this.quantityOriginHints = const {},
    required this.excludedLinksCount,
  });
}

class BomReportDialog extends StatefulWidget {
  final bool fromGroups;
  final GroupNeedReportPreset? groupPreset;

  const BomReportDialog({
    super.key,
    this.fromGroups = false,
    this.groupPreset,
  });

  static Future<void> show(
    BuildContext context, {
    bool fromGroups = false,
    GroupNeedReportPreset? groupPreset,
  }) {
    return showDialog(
      context: context,
      builder: (_) => BomReportDialog(
        fromGroups: fromGroups,
        groupPreset: groupPreset,
      ),
    );
  }

  /// Monta a pré-seleção automática para o Relatório de Necessidade a partir de [groups]
  /// seguindo o fluxo linear cumulativo dos estágios (posição 1 = topo -> posição N = final):
  /// - Posição 1 (`idx == 0`) é a matéria-prima / ponto de partida do fluxo (`available = stock[0]`).
  /// - Cada estágio seguinte (`idx >= 1`) INCLUÍDO no relatório monta tudo o que vem
  ///   disponível do estágio anterior (`buildQty = available`) e disponibiliza
  ///   `available + stock[idx]` para o próximo estágio.
  ///   Ex.: Pos 1 = 100 (fora), Pos 2 = 0 (incl.), Pos 3 = 0 (incl.) -> Pos 2 = 100, Pos 3 = 100.
  ///   Ex.: Pos 1 = 100 (fora), Pos 2 = 50 (incl.), Pos 3 = 0 (incl.) -> Pos 2 = 100, Pos 3 = 150.
  /// - Se um estágio intermediário estiver marcado como `excludeFromNeedReport` ("Fora dos
  ///   relatórios"), ele não será montado agora, então passa adiante apenas seu saldo atual (`stock[idx]`).
  /// - Em grupos com apenas 1 item, usa o próprio saldo como fallback.
  static GroupNeedReportPreset buildGroupPreset({
    required List<ProductGroupModel> groups,
    required List<ProductGroupItemModel> groupItems,
    required List<ProductModel> products,
  }) {
    double round3(double v) => (v * 1000).roundToDouble() / 1000;

    final groupById = {for (final g in groups) g.id: g};
    final productById = {for (final p in products) p.id: p};

    // Agrupa e ordena os links ativos de cada grupo pela posição (`sortOrder`)
    final linksByGroup = <String, List<({ProductGroupItemModel link, ProductModel product})>>{};
    for (final link in groupItems) {
      if (!groupById.containsKey(link.groupId)) continue;
      final prod = productById[link.productId];
      if (prod == null || prod.isArchived) continue;
      (linksByGroup[link.groupId] ??= []).add((link: link, product: prod));
    }
    for (final list in linksByGroup.values) {
      list.sort((a, b) => a.link.sortOrder.compareTo(b.link.sortOrder));
    }

    final autoSelected = <String, double>{};
    final allGroupProdIds = <String>{};
    final prodGroupNames = <String, List<String>>{};
    final originHints = <String, List<String>>{};
    final seenTransitions = <String>{};
    int excludedCount = 0;

    for (final group in groups) {
      final rawOrdered = linksByGroup[group.id] ?? const [];
      if (rawOrdered.isEmpty) continue;

      // Deduplica mantendo exatamente a ordem das posições visíveis no grupo
      final ordered = <({ProductGroupItemModel link, ProductModel product})>[];
      final seenInGroup = <String>{};
      for (final item in rawOrdered) {
        if (seenInGroup.add(item.link.uniqueLinkKey)) {
          ordered.add(item);
        }
      }

      double availableAfterPrev = 0.0;
      double prevBuiltQty = 0.0;
      double prevOwnStock = 0.0;

      for (int idx = 0; idx < ordered.length; idx++) {
        final current = ordered[idx];
        final link = current.link;
        final prod = current.product;
        final currentStock = round3(link.effectiveQuantityFor(prod));

        if (link.excludeFromNeedReport) {
          excludedCount++;
          // Estágio fora do relatório não será montado agora: fornece apenas o próprio saldo atual
          availableAfterPrev = currentStock;
          prevBuiltQty = 0.0;
          prevOwnStock = currentStock;
          continue;
        }

        allGroupProdIds.add(prod.id);
        final names = prodGroupNames[prod.id] ??= [];
        if (!names.contains(group.name)) {
          names.add(group.name);
        }

        double inheritedQty = 0.0;
        String? originLabel;
        String transitionKey;

        if (idx == 0) {
          if (ordered.length == 1) {
            // Grupo com apenas 1 item (sem estágio anterior): usa saldo próprio
            inheritedQty = currentStock;
            transitionKey = 'single::${group.id}::${link.uniqueLinkKey}';
            final fmtSelf =
                ProductModel.formatQuantity(inheritedQty, useThousandSeparator: true);
            originLabel = '${group.name}: 1º ($fmtSelf ${prod.unitSymbol})';
          } else {
            // 1ª posição em grupo com múltiplos estágios: ponto de partida do fluxo linear
            availableAfterPrev = currentStock;
            prevBuiltQty = 0.0;
            prevOwnStock = currentStock;
            continue;
          }
        } else {
          final prev = ordered[idx - 1];
          inheritedQty = round3(availableAfterPrev);
          transitionKey = '${group.id}::${prev.link.uniqueLinkKey}->${link.uniqueLinkKey}';
          final u = prev.product.unitSymbol;
          final fmtTotal = ProductModel.formatQuantity(inheritedQty, useThousandSeparator: true);
          if (prevBuiltQty > 0 && prevOwnStock > 0) {
            final fmtBuilt =
                ProductModel.formatQuantity(prevBuiltQty, useThousandSeparator: true);
            final fmtOwn = ProductModel.formatQuantity(prevOwnStock, useThousandSeparator: true);
            originLabel =
                '${group.name}: ${idx + 1}º ← $idxº ($fmtBuilt + $fmtOwn = $fmtTotal $u)';
          } else {
            originLabel = '${group.name}: ${idx + 1}º ← $idxº ($fmtTotal $u)';
          }

          // Atualiza o fluxo linear para o próximo estágio (o que foi montado aqui + saldo já existente aqui)
          prevBuiltQty = inheritedQty;
          prevOwnStock = currentStock;
          availableAfterPrev = round3(inheritedQty + currentStock);
        }

        if (inheritedQty > 0 && seenTransitions.add(transitionKey)) {
          final acc = autoSelected[prod.id] ?? 0.0;
          autoSelected[prod.id] = round3(acc + inheritedQty);
          final hints = originHints[prod.id] ??= [];
          if (!hints.contains(originLabel)) {
            hints.add(originLabel);
          }
        }
      }
    }

    return GroupNeedReportPreset(
      autoSelectedQuantities: autoSelected,
      allGroupProductIds: allGroupProdIds,
      productGroupNames: prodGroupNames,
      quantityOriginHints: originHints,
      excludedLinksCount: excludedCount,
    );
  }

  /// Calcula todos os insumos necessários consolidados para fabricar [selections].
  /// Quando [recursiveSubAssemblies] está ativo, explode também sub-insumos de
  /// componentes que possuam sua própria lista de insumos (com proteção contra ciclos).
  ///
  /// Regras de insumos substitutos (gerais do componente em [generalSubstitutes] +
  /// específicos por produto em [ProductBomItemModel.substituteProductIds]):
  /// 1. Primeiro reserva o estoque de cada insumo para atender à SUA PRÓPRIA demanda principal.
  /// 2. Para cada insumo principal, prioriza o estoque principal para os produtos que NÃO
  ///    aceitam substitutos (inflexíveis), maximizando a cobertura real.
  /// 3. Substitutos específicos de um produto só cobrem a falta daquele produto (nunca vazam
  ///    para outro). Substitutos gerais cadastrados no componente valem automaticamente para
  ///    todos os produtos que usam aquele componente como insumo.
  /// 4. Apenas a sobra livre (`max(0, estoque - demandaPrincipal)`) de um substituto é
  ///    alocada (sem nunca duplicar a mesma sobra).
  static List<BomRequiredComponent> calculateRequiredInputs({
    required List<BomBuildSelection> selections,
    required List<ProductBomItemModel> allBomItems,
    required List<ProductModel> allProducts,
    List<ProductSubstituteModel> generalSubstitutes = const [],
    bool recursiveSubAssemblies = false,
  }) {
    double round3(double v) => (v * 1000).roundToDouble() / 1000;

    final productById = {for (final p in allProducts) p.id: p};
    final bomByParent = <String, List<ProductBomItemModel>>{};
    for (final b in allBomItems) {
      (bomByParent[b.parentProductId] ??= []).add(b);
    }

    // Mapeia substitutos GERAIS cadastrados diretamente em cada componente principal
    final generalSubsByPrimary = <String, List<String>>{};
    final generalSubSetByPrimary = <String, Set<String>>{};
    if (generalSubstitutes.isNotEmpty) {
      final sortedGeneral = List<ProductSubstituteModel>.from(generalSubstitutes)
        ..sort((a, b) => a.priority.compareTo(b.priority));
      for (final gs in sortedGeneral) {
        if (gs.substituteProductId == gs.primaryProductId) continue;
        final subProd = productById[gs.substituteProductId];
        if (subProd == null || subProd.isArchived) continue;
        final set = generalSubSetByPrimary[gs.primaryProductId] ??= <String>{};
        if (set.add(gs.substituteProductId)) {
          (generalSubsByPrimary[gs.primaryProductId] ??= []).add(gs.substituteProductId);
        }
      }
    }

    final Map<String, double> totalByComponent = {};
    final Map<String, Map<String, double>> usagesByComponent = {};
    final Map<String, List<({String parentName, String note})>> notesByComponent = {};
    // Demanda fracionada por produto/regra de substituto para cada insumo principal
    final Map<String, List<_ComponentDemandSlice>> slicesByComponent = {};

    void accumulate({
      required String parentId,
      required String rootParentName,
      required double multiplier,
      required Set<String> visitedPath,
    }) {
      final children = bomByParent[parentId];
      if (children == null || children.isEmpty) return;

      for (final bom in children) {
        final compId = bom.componentProductId;
        if (!productById.containsKey(compId)) continue;
        final needed = round3(bom.quantityPerUnit * multiplier);
        if (needed <= 0) continue;

        final hasSubBom =
            recursiveSubAssemblies && (bomByParent[compId]?.isNotEmpty ?? false);

        if (hasSubBom && !visitedPath.contains(compId)) {
          accumulate(
            parentId: compId,
            rootParentName: rootParentName,
            multiplier: needed,
            visitedPath: {...visitedPath, compId},
          );
        } else {
          totalByComponent[compId] = round3((totalByComponent[compId] ?? 0.0) + needed);
          final usageMap = usagesByComponent[compId] ??= {};
          usageMap[rootParentName] = round3((usageMap[rootParentName] ?? 0.0) + needed);

          final cleanNote = (bom.notes ?? '').trim();
          if (cleanNote.isNotEmpty) {
            final noteList = notesByComponent[compId] ??= [];
            final alreadyExists = noteList.any(
              (n) => n.parentName == rootParentName && n.note == cleanNote,
            );
            if (!alreadyExists) {
              noteList.add((parentName: rootParentName, note: cleanNote));
            }
          }

          final specificSubs = bom.substituteProductIds
              .where((subId) {
                if (subId == compId) return false;
                final subProd = productById[subId];
                return subProd != null && !subProd.isArchived;
              })
              .toList();
          final globalSubs = generalSubsByPrimary[compId] ?? const <String>[];
          final validSubs = <String>[
            ...specificSubs,
            ...globalSubs.where((id) => !specificSubs.contains(id)),
          ];

          final slices = slicesByComponent[compId] ??= [];
          final subsKey = validSubs.join(',');
          final existingIdx = slices.indexWhere(
            (s) => s.parentName == rootParentName && s.subsKey == subsKey,
          );
          if (existingIdx >= 0) {
            slices[existingIdx].needed = round3(slices[existingIdx].needed + needed);
          } else {
            slices.add(_ComponentDemandSlice(
              parentName: rootParentName,
              needed: needed,
              allowedSubstituteIds: validSubs,
              subsKey: subsKey,
            ));
          }
        }
      }
    }

    for (final sel in selections) {
      if (sel.buildQuantity <= 0) continue;
      accumulate(
        parentId: sel.product.id,
        rootParentName: sel.product.name,
        multiplier: sel.buildQuantity,
        visitedPath: {sel.product.id},
      );
    }

    // Ordenação determinística dos insumos principais por nome
    final orderedPrimaryIds = totalByComponent.keys
        .where(productById.containsKey)
        .toList()
      ..sort((a, b) => productById[a]!
          .name
          .toLowerCase()
          .compareTo(productById[b]!.name.toLowerCase()));

    // FASE 1: Separa primeiro a demanda de cada insumo como PRINCIPAL.
    // Só a sobra (`estoque - demandaPrincipal`) pode ser usada como substituto de outro item.
    final surplusPool = <String, double>{};
    final reservedAsPrimaryById = <String, double>{};
    for (final p in allProducts) {
      if (p.isArchived) continue;
      final ownDemand = totalByComponent[p.id] ?? 0.0;
      final reserved = ownDemand > 0 ? (p.quantity < ownDemand ? p.quantity : ownDemand) : 0.0;
      reservedAsPrimaryById[p.id] = round3(reserved);
      final surplus = p.quantity > ownDemand ? round3(p.quantity - ownDemand) : 0.0;
      surplusPool[p.id] = surplus;
    }

    // FASE 2: Para cada insumo principal, aloca primeiro o estoque principal aos produtos
    // sem substitutos (inflexíveis) e depois usa sobras APENAS dos substitutos autorizados
    // naquele produto específico.
    final allocatedFromSub = <String, Map<String, double>>{};
    final missingByComponent = <String, double>{};
    final lentToPrimariesMap = <String, List<({String primaryName, double quantity})>>{};

    for (final compId in orderedPrimaryIds) {
      final comp = productById[compId]!;
      final slices = slicesByComponent[compId] ?? const <_ComponentDemandSlice>[];

      // Produtos com menos opções de substituto (0 primeiro) recebem prioridade do estoque principal
      slices.sort((a, b) {
        final cmp = a.allowedSubstituteIds.length.compareTo(b.allowedSubstituteIds.length);
        if (cmp != 0) return cmp;
        return a.parentName.toLowerCase().compareTo(b.parentName.toLowerCase());
      });

      double remainingPrimary = round3(comp.quantity);
      for (final slice in slices) {
        final takePrimary = remainingPrimary >= slice.needed ? slice.needed : remainingPrimary;
        final cleanTake = round3(takePrimary);
        remainingPrimary = round3(remainingPrimary - cleanTake);
        slice.shortfall = round3(slice.needed - cleanTake);
      }

      // Aloca sobras dos substitutos autorizados especificamente em cada produto em falta
      for (final slice in slices) {
        if (slice.shortfall <= 0 || slice.allowedSubstituteIds.isEmpty) continue;
        for (final subId in slice.allowedSubstituteIds) {
          if (slice.shortfall <= 0) break;
          final avail = surplusPool[subId] ?? 0.0;
          if (avail <= 0) continue;

          final take = avail >= slice.shortfall ? slice.shortfall : avail;
          final cleanTake = round3(take);
          if (cleanTake <= 0) continue;

          surplusPool[subId] = round3(avail - cleanTake);
          slice.shortfall = round3(slice.shortfall - cleanTake);
          (allocatedFromSub[compId] ??= {})[subId] =
              round3(((allocatedFromSub[compId]?[subId]) ?? 0.0) + cleanTake);
          (lentToPrimariesMap[subId] ??= []).add(
            (primaryName: '${comp.name} [${slice.parentName}]', quantity: cleanTake),
          );
        }
      }

      double totalMissing = 0.0;
      for (final slice in slices) {
        if (slice.shortfall > 0) {
          totalMissing = round3(totalMissing + slice.shortfall);
        }
      }
      missingByComponent[compId] = totalMissing;
    }

    // FASE 3: Consolida o resultado final de cada insumo principal
    final results = <BomRequiredComponent>[];
    for (final compId in orderedPrimaryIds) {
      final comp = productById[compId]!;
      final req = totalByComponent[compId]!;
      final primaryStock = round3(comp.quantity);
      final missing = missingByComponent[compId] ?? 0.0;
      final slices = slicesByComponent[compId] ?? const <_ComponentDemandSlice>[];

      // Mapeia todos os substitutos autorizados por pelo menos um produto selecionado
      final orderedSubIds = <String>[];
      final parentsBySubId = <String, List<String>>{};
      final eligibleDemandBySubId = <String, double>{};
      for (final slice in slices) {
        for (final subId in slice.allowedSubstituteIds) {
          if (!parentsBySubId.containsKey(subId)) {
            orderedSubIds.add(subId);
            parentsBySubId[subId] = [];
            eligibleDemandBySubId[subId] = 0.0;
          }
          if (!parentsBySubId[subId]!.contains(slice.parentName)) {
            parentsBySubId[subId]!.add(slice.parentName);
          }
          eligibleDemandBySubId[subId] =
              round3((eligibleDemandBySubId[subId] ?? 0.0) + slice.needed);
        }
      }

      final contributions = <BomSubstituteContribution>[];
      double totalSubStock = 0.0;
      double totalUsedFromSubs = 0.0;

      for (final subId in orderedSubIds) {
        final subProd = productById[subId];
        if (subProd == null || subProd.isArchived) continue;

        final usedForMe = allocatedFromSub[compId]?[subId] ?? 0.0;
        final remainingFreeSurplus = surplusPool[subId] ?? 0.0;
        final eligibleDemand = eligibleDemandBySubId[subId] ?? 0.0;
        final appliesToAllSlices = eligibleDemand >= req - 0.0001;

        final double contributed;
        if (appliesToAllSlices) {
          contributed = round3(usedForMe + remainingFreeSurplus);
        } else if (missing > 0) {
          // Quando há falta em produto(s) que NÃO aceitam este substituto, contabiliza
          // apenas o que efetivamente cobriu os produtos elegíveis para que Estoque + Falta fechem exatamente.
          contributed = usedForMe;
        } else {
          final rawTotal = round3(usedForMe + remainingFreeSurplus);
          contributed = rawTotal > eligibleDemand ? eligibleDemand : rawTotal;
        }

        totalSubStock = round3(totalSubStock + contributed);
        totalUsedFromSubs = round3(totalUsedFromSubs + usedForMe);

        contributions.add(BomSubstituteContribution(
          substitute: subProd,
          totalSubstituteStock: round3(subProd.quantity),
          reservedAsPrimary: reservedAsPrimaryById[subId] ?? 0.0,
          contributedStock: contributed,
          usedToCoverShortfall: usedForMe,
          allowedForParents: List.unmodifiable(parentsBySubId[subId] ?? const []),
          isGeneral: generalSubSetByPrimary[compId]?.contains(subId) ?? false,
        ));
      }

      final combinedStock = round3(primaryStock + totalSubStock);

      final usageMap = usagesByComponent[compId] ?? const {};
      final usages = usageMap.entries
          .map((e) => (parentName: e.key, quantity: e.value))
          .toList()
        ..sort((a, b) => a.parentName.toLowerCase().compareTo(b.parentName.toLowerCase()));

      final posNotes = List<({String parentName, String note})>.from(
        notesByComponent[compId] ?? const [],
      )..sort((a, b) => a.parentName.toLowerCase().compareTo(b.parentName.toLowerCase()));

      results.add(BomRequiredComponent(
        component: comp,
        totalRequired: req,
        primaryStock: primaryStock,
        substituteStock: totalSubStock,
        currentStock: combinedStock,
        missingQuantity: missing,
        usedFromSubstitutes: totalUsedFromSubs,
        substitutes: contributions,
        lentToPrimaries: lentToPrimariesMap[compId] ?? const [],
        usages: usages,
        positionNotes: posNotes,
      ));
    }

    return results;
  }

  /// Sanitiza texto para fontes padrão do PDF preservando quebras de linha (`\n`).
  static String sanitizePdfText(String input) {
    return input
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .replaceAll('–', '-')
        .replaceAll('—', '-')
        .replaceAll('“', '"')
        .replaceAll('”', '"')
        .replaceAll('’', "'")
        .replaceAll('‘', "'")
        .replaceAll('•', '-')
        .replaceAll('→', '->')
        .replaceAll(RegExp(r'[^\n\x20-\x7E\xA0-\xFF]'), '');
  }

  /// Monta cabeçalhos, linhas, larguras e alinhamentos da tabela de insumos do PDF
  /// respeitando exatamente os campos marcados em [options].
  static ({
    List<String> headers,
    List<List<String>> rows,
    Map<int, pw.TableColumnWidth> columnWidths,
    Map<int, pw.Alignment> cellAlignments,
  }) buildReportTableData({
    required List<BomBuildSelection> selections,
    required List<BomRequiredComponent> requiredInputs,
    required BomReportFieldOptions options,
  }) {
    final multipleParents = selections.length > 1;
    final hasAnySubstitutes =
        options.showSubstitutes && requiredInputs.any((r) => r.hasSubstitutesConfigured);
    final col2Parts = <String>['Insumo'];
    if (options.showUsedIn) col2Parts.add('Onde é usado');
    if (hasAnySubstitutes) col2Parts.add('Substitutos');
    final col2Header = col2Parts.join(' / ');

    final headers = <String>[];
    final columnWidths = <int, pw.TableColumnWidth>{};
    final cellAlignments = <int, pw.Alignment>{};

    void addCol(String header, pw.TableColumnWidth width, pw.Alignment align) {
      final idx = headers.length;
      headers.add(sanitizePdfText(header));
      columnWidths[idx] = width;
      cellAlignments[idx] = align;
    }

    if (options.showInternalCode) {
      addCol('Cód. Int.', const pw.FixedColumnWidth(50), pw.Alignment.centerLeft);
    }
    addCol(col2Header, const pw.FlexColumnWidth(4.0), pw.Alignment.centerLeft);
    if (options.showPositionNotes) {
      addCol('Obs. / Posição', const pw.FlexColumnWidth(1.5), pw.Alignment.centerLeft);
    }
    if (options.showLocation) {
      addCol('Localização', const pw.FlexColumnWidth(1.3), pw.Alignment.centerLeft);
    }
    addCol('Necessário', const pw.FixedColumnWidth(56), pw.Alignment.centerRight);
    if (options.showStock) {
      addCol('Estoque', const pw.FixedColumnWidth(62), pw.Alignment.centerRight);
    }
    if (options.showStatus) {
      addCol('Falta / Status', const pw.FixedColumnWidth(66), pw.Alignment.centerRight);
    }
    if (hasAnySubstitutes) {
      addCol('Com Substituto', const pw.FixedColumnWidth(84), pw.Alignment.centerRight);
    }

    final rows = requiredInputs.map((r) {
      final code = (r.component.internalCode ?? r.component.code ?? '').trim();
      final u = r.component.unitSymbol;
      final details = StringBuffer(r.component.name);

      if (options.showUsedIn) {
        final usageSummary = r.usages
            .map((us) => '${us.parentName} (${ProductModel.formatQuantity(us.quantity)} $u)')
            .join(', ');
        details.write('\nUsado em: $usageSummary');
      }

      if (hasAnySubstitutes) {
        if (r.hasSubstitutesConfigured) {
          final subsSummary = r.substitutes.map((s) {
            final resNote = s.reservedAsPrimary > 0
                ? ' (${ProductModel.formatQuantity(s.reservedAsPrimary)} $u res. princ.)'
                : '';
            final parentsNote = s.isGeneral
                ? ' [Geral]'
                : (s.allowedForParents.isNotEmpty
                    ? ' [p/ ${s.allowedForParents.join(", ")}]'
                    : '');
            return '${s.substitute.name}$parentsNote: +${ProductModel.formatQuantity(s.contributedStock)} $u$resNote';
          }).join(' | ');
          details.write('\nSubstitutos: $subsSummary');
        }
        if (r.lentToPrimaries.isNotEmpty) {
          final lentStr = r.lentToPrimaries
              .map((l) => '${l.primaryName} (${ProductModel.formatQuantity(l.quantity)} $u)')
              .join(', ');
          details.write('\nSobra alocada como substituto em: $lentStr');
        }
      }

      final posText = r.formattedPositionNotes(includeParentName: multipleParents);
      final locText = (r.component.location ?? '').trim();

      // Estoque e Falta principais (somente o insumo principal, sem misturar substitutos)
      final stockCell =
          '${ProductModel.formatQuantity(r.primaryStock, useThousandSeparator: true)} $u';
      final statusCell = r.isPrimaryMissing
          ? 'Falta: ${ProductModel.formatQuantity(r.primaryMissingQuantity, useThousandSeparator: true)} $u'
          : 'OK';

      // Coluna separada com o resultado considerando substitutos autorizados
      final String subCell;
      if (!r.hasSubstitutesConfigured) {
        subCell = '-';
      } else {
        final fmtTot = ProductModel.formatQuantity(r.currentStock, useThousandSeparator: true);
        final fmtAdd = ProductModel.formatQuantity(r.substituteStock, useThousandSeparator: true);
        if (r.isMissing) {
          final fmtMiss =
              ProductModel.formatQuantity(r.missingQuantity, useThousandSeparator: true);
          subCell = 'Est: $fmtTot $u (+$fmtAdd)\nFalta: $fmtMiss $u';
        } else if (r.usesSubstitutes) {
          subCell = 'Est: $fmtTot $u (+$fmtAdd)\nOK c/ Subst.';
        } else {
          subCell = 'Est: $fmtTot $u (+$fmtAdd)';
        }
      }

      final row = <String>[];
      if (options.showInternalCode) {
        row.add(sanitizePdfText(code.isEmpty ? '-' : code));
      }
      row.add(sanitizePdfText(details.toString()));
      if (options.showPositionNotes) {
        row.add(sanitizePdfText(posText.isEmpty ? '-' : posText));
      }
      if (options.showLocation) {
        row.add(sanitizePdfText(locText.isEmpty ? '-' : locText));
      }
      row.add('${ProductModel.formatQuantity(r.totalRequired, useThousandSeparator: true)} $u');
      if (options.showStock) {
        row.add(sanitizePdfText(stockCell));
      }
      if (options.showStatus) {
        row.add(sanitizePdfText(statusCell));
      }
      if (hasAnySubstitutes) {
        row.add(sanitizePdfText(subCell));
      }
      return row;
    }).toList();

    return (
      headers: headers,
      rows: rows,
      columnWidths: columnWidths,
      cellAlignments: cellAlignments,
    );
  }

  @override
  State<BomReportDialog> createState() => _BomReportDialogState();
}

class _BomReportDialogState extends State<BomReportDialog>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  late bool _onlyWithBom;
  late bool _onlyFromGroups;
  bool _recursiveSubAssemblies = false;
  bool _onlyMissingInputs = false;
  bool _showInternalCode = true;
  bool _showPositionNotes = true;
  bool _showUsedIn = true;
  bool _showSubstitutes = true;
  bool _showLocation = false;
  bool _showStock = true;
  bool _showStatus = true;
  bool _isExporting = false;
  bool _isPrinting = false;

  BomReportFieldOptions get _fieldOptions => BomReportFieldOptions(
        showInternalCode: _showInternalCode,
        showPositionNotes: _showPositionNotes,
        showUsedIn: _showUsedIn,
        showSubstitutes: _showSubstitutes,
        showLocation: _showLocation,
        showStock: _showStock,
        showStatus: _showStatus,
      );

  final Map<String, TextEditingController> _selectedQtyControllers = {};
  final List<String> _selectedOrder = [];

  late final Stream<List<ProductModel>> _productsStream;
  late final Stream<List<ProductBomItemModel>> _bomItemsStream;
  late final Stream<List<ProductSubstituteModel>> _substitutesStream;

  bool get _hasGroupPreset => widget.fromGroups && widget.groupPreset != null;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _tabController.addListener(() {
      if (mounted) setState(() {});
    });
    _onlyWithBom = !_hasGroupPreset;
    _onlyFromGroups = _hasGroupPreset && (widget.groupPreset!.allGroupProductIds.isNotEmpty);
    _productsStream = InventoryService.instance.streamProducts();
    _bomItemsStream = InventoryService.instance.streamBomItems();
    _substitutesStream = InventoryService.instance.streamProductSubstitutes();

    if (_hasGroupPreset) {
      _applyGroupPreset();
    }
  }

  void _applyGroupPreset() {
    final preset = widget.groupPreset;
    if (preset == null) return;
    for (final c in _selectedQtyControllers.values) {
      c.dispose();
    }
    _selectedQtyControllers.clear();
    _selectedOrder.clear();

    final productsById = {
      for (final p in InventoryService.instance.currentProducts) p.id: p,
    };
    final orderedIds = preset.autoSelectedQuantities.keys.toList()
      ..sort((a, b) {
        final nameA = productsById[a]?.name.toLowerCase() ?? a;
        final nameB = productsById[b]?.name.toLowerCase() ?? b;
        return nameA.compareTo(nameB);
      });

    for (final pid in orderedIds) {
      final qty = preset.autoSelectedQuantities[pid] ?? 0;
      if (qty <= 0) continue;
      _selectedOrder.add(pid);
      _selectedQtyControllers[pid] = TextEditingController(
        text: ProductModel.formatQuantity(qty),
      );
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    _searchController.dispose();
    for (final c in _selectedQtyControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _toggleSelection(ProductModel product) {
    setState(() {
      if (_selectedQtyControllers.containsKey(product.id)) {
        _selectedQtyControllers.remove(product.id)?.dispose();
        _selectedOrder.remove(product.id);
      } else {
        _selectedOrder.add(product.id);
        final presetQty = widget.groupPreset?.autoSelectedQuantities[product.id];
        final double defaultQty;
        if (presetQty != null && presetQty > 0) {
          defaultQty = presetQty;
        } else {
          // Para item sem quantidade herdada (ex.: posição anterior zerada ou 1ª posição):
          // inicia com 1 editável para digitar livremente a quantidade que deseja adicionar.
          defaultQty = 1.0;
        }
        _selectedQtyControllers[product.id] = TextEditingController(
          text: ProductModel.formatQuantity(defaultQty),
        );
      }
    });
  }

  String _sanitizePdfText(String input) => BomReportDialog.sanitizePdfText(input);

  Future<({Uint8List bytes, String fileName})> _buildPdfDocument({
    required List<BomBuildSelection> selections,
    required List<BomRequiredComponent> requiredInputs,
  }) async {
    final doc = pw.Document();
    final nowStr = DateFormat('dd/MM/yyyy HH:mm').format(DateTime.now());
    final primaryMissingCount = requiredInputs.where((r) => r.isPrimaryMissing).length;
    final missingWithSubCount = requiredInputs.where((r) => r.isMissing).length;
    final hasAnySubstitutes =
        _showSubstitutes && requiredInputs.any((r) => r.hasSubstitutesConfigured);
    final tableData = BomReportDialog.buildReportTableData(
      selections: selections,
      requiredInputs: requiredInputs,
      options: _fieldOptions,
    );

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(26),
        header: (ctx) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  _sanitizePdfText('${AppConstants.appName} v${AppConstants.appVersion}'),
                  style: pw.TextStyle(
                    fontSize: 13.5,
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColors.blue900,
                  ),
                ),
                pw.Text(
                  'Gerado em: $nowStr',
                  style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700),
                ),
              ],
            ),
            pw.SizedBox(height: 4),
            pw.Text(
              _sanitizePdfText(
                _onlyMissingInputs
                    ? 'Relatório de Necessidade — Insumos em Falta'
                    : 'Relatório de Necessidade — Insumos para Montagem',
              ),
              style: pw.TextStyle(fontSize: 11.5, fontWeight: pw.FontWeight.bold),
            ),
            pw.SizedBox(height: 2),
            pw.Text(
              _sanitizePdfText(
                'Itens a montar: ${selections.length}  |  Insumos listados: ${requiredInputs.length}  |  Em falta (principal): $primaryMissingCount'
                '${hasAnySubstitutes ? "  |  Em falta c/ subst.: $missingWithSubCount" : ""}'
                '${_recursiveSubAssemblies ? "  |  Explosão multi-nível ativa" : ""}',
              ),
              style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey800),
            ),
            pw.SizedBox(height: 6),
            pw.Divider(height: 1, color: PdfColors.grey400),
            pw.SizedBox(height: 6),
          ],
        ),
        footer: (ctx) => pw.Container(
          alignment: pw.Alignment.centerRight,
          margin: const pw.EdgeInsets.only(top: 8),
          child: pw.Text(
            'Página ${ctx.pageNumber} de ${ctx.pagesCount}',
            style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey600),
          ),
        ),
        build: (ctx) => [
          // Seção 1: Itens Selecionados para Montagem
          pw.Text(
            _sanitizePdfText('1. Itens Selecionados para Montagem (${selections.length})'),
            style: pw.TextStyle(
              fontSize: 10.5,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.blue900,
            ),
          ),
          pw.SizedBox(height: 5),
          pw.TableHelper.fromTextArray(
            headers: ['Cód. Interno', 'Item Selecionado', 'Qtd. a Montar']
                .map(_sanitizePdfText)
                .toList(),
            data: selections.map((s) {
              final code = (s.product.internalCode ?? s.product.code ?? '').trim();
              return [
                _sanitizePdfText(code.isEmpty ? '-' : code),
                _sanitizePdfText(s.product.name),
                '${ProductModel.formatQuantity(s.buildQuantity, useThousandSeparator: true)} ${s.product.unitSymbol}',
              ];
            }).toList(),
            border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
            headerStyle: pw.TextStyle(
              fontSize: 9,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.white,
            ),
            headerDecoration: const pw.BoxDecoration(color: PdfColors.blue800),
            cellStyle: const pw.TextStyle(fontSize: 8.5),
            cellPadding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            columnWidths: {
              0: const pw.FixedColumnWidth(80),
              1: const pw.FlexColumnWidth(4),
              2: const pw.FixedColumnWidth(85),
            },
            cellAlignments: {
              0: pw.Alignment.centerLeft,
              1: pw.Alignment.centerLeft,
              2: pw.Alignment.centerRight,
            },
          ),
          pw.SizedBox(height: 14),

          // Seção 2: Insumos Necessários Consolidados
          pw.Text(
            _sanitizePdfText(
              '2. Insumos Necessários Consolidados (${requiredInputs.length})',
            ),
            style: pw.TextStyle(
              fontSize: 10.5,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.green900,
            ),
          ),
          pw.SizedBox(height: 5),
          if (requiredInputs.isEmpty)
            pw.Text(
              'Nenhum insumo cadastrado ou pendente para os itens selecionados.',
              style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700),
            )
          else
            pw.TableHelper.fromTextArray(
              headers: tableData.headers,
              data: tableData.rows,
              border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
              headerStyle: pw.TextStyle(
                fontSize: 8.4,
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.white,
              ),
              headerDecoration: const pw.BoxDecoration(color: PdfColors.green800),
              cellStyle: const pw.TextStyle(fontSize: 8.0),
              cellPadding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 3.5),
              columnWidths: tableData.columnWidths,
              cellAlignments: tableData.cellAlignments,
            ),
        ],
      ),
    );

    final suffix = _onlyMissingInputs ? 'em_falta' : 'completo';
    final fileName =
        'relatorio_necessidade_${suffix}_${DateFormat('yyyyMMdd_HHmm').format(DateTime.now())}.pdf';
    final bytes = await doc.save();
    return (bytes: bytes, fileName: fileName);
  }

  Future<void> _exportPdf(
    List<BomBuildSelection> selections,
    List<BomRequiredComponent> requiredInputs,
  ) async {
    setState(() => _isExporting = true);
    try {
      final pdfData = await _buildPdfDocument(
        selections: selections,
        requiredInputs: requiredInputs,
      );
      final savedPath = await SectorReportDialog.saveOrSharePdfFile(
        pdfBytes: pdfData.bytes,
        fileName: pdfData.fileName,
      );
      if (savedPath != null && mounted) {
        AppSnackBar.show(
          context,
          backgroundColor: AppColors.stockNormal,
          message: 'PDF de insumos exportado em: $savedPath',
          duration: const Duration(seconds: 4),
        );
      }
    } catch (e) {
      if (mounted) {
        AppSnackBar.show(
          context,
          backgroundColor: AppColors.stockZero,
          message: 'Erro ao exportar PDF: $e',
          duration: const Duration(seconds: 4),
        );
      }
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  Future<void> _printPdf(
    List<BomBuildSelection> selections,
    List<BomRequiredComponent> requiredInputs,
  ) async {
    setState(() => _isPrinting = true);
    try {
      final pdfData = await _buildPdfDocument(
        selections: selections,
        requiredInputs: requiredInputs,
      );
      await Printing.layoutPdf(
        name: pdfData.fileName,
        onLayout: (format) async => pdfData.bytes,
      );
    } catch (e) {
      if (mounted) {
        AppSnackBar.show(
          context,
          backgroundColor: AppColors.stockZero,
          message: 'Erro ao imprimir PDF: $e',
          duration: const Duration(seconds: 4),
        );
      }
    } finally {
      if (mounted) setState(() => _isPrinting = false);
    }
  }

  Future<void> _exportCsv(
    List<BomBuildSelection> selections,
    List<BomRequiredComponent> requiredInputs,
  ) async {
    final buffer = StringBuffer('\uFEFF');
    buffer.writeln('ITENS SELECIONADOS PARA MONTAGEM');
    buffer.writeln('Codigo_Interno;Nome_Item;Quantidade_Montar');
    for (final s in selections) {
      final code = (s.product.internalCode ?? s.product.code ?? '-').trim().replaceAll(';', ',');
      final name = s.product.name.replaceAll(';', ',');
      buffer.writeln('$code;$name;${ProductModel.formatQuantity(s.buildQuantity)} ${s.product.unitSymbol}');
    }
    buffer.writeln('');
    buffer.writeln('INSUMOS NECESSARIOS CONSOLIDADOS');
    final csvHeaders = <String>[
      if (_showInternalCode) 'Codigo_Interno',
      'Nome_Insumo',
      if (_showPositionNotes) 'Obs_Posicao',
      if (_showLocation) 'Localizacao',
      'Qtd_Necessaria',
      if (_showStock) 'Estoque_Principal',
      if (_showStatus) 'Falta_Principal',
      if (_showSubstitutes) ...[
        'Estoque_Substitutos',
        'Estoque_Com_Substituto',
        'Falta_Com_Substituto',
        'Substitutos',
      ],
      if (_showUsedIn) 'Utilizado_Em',
    ];
    buffer.writeln(csvHeaders.join(';'));
    final multipleParents = selections.length > 1;
    for (final r in requiredInputs) {
      final code = (r.component.internalCode ?? r.component.code ?? '-').trim().replaceAll(';', ',');
      final name = r.component.name.replaceAll(';', ',');
      final u = r.component.unitSymbol;
      final posNotes =
          r.formattedPositionNotes(includeParentName: multipleParents).replaceAll(';', ',');
      final loc = (r.component.location ?? '').trim().replaceAll(';', ',');
      final usages = r.usages
          .map((us) => '${us.parentName.replaceAll(";", ",")} (${ProductModel.formatQuantity(us.quantity)} $u)')
          .join(' | ');
      final subsText = r.substitutes
          .map((s) {
            final pNote = s.isGeneral
                ? ' [Geral]'
                : (s.allowedForParents.isNotEmpty
                    ? ' [p/ ${s.allowedForParents.map((n) => n.replaceAll(";", ",")).join(", ")}]'
                    : '');
            return '${s.substitute.name.replaceAll(";", ",")}$pNote (+${ProductModel.formatQuantity(s.contributedStock)} $u)';
          })
          .join(' | ');
      final csvCols = <String>[
        if (_showInternalCode) code,
        name,
        if (_showPositionNotes) posNotes,
        if (_showLocation) loc,
        '${ProductModel.formatQuantity(r.totalRequired)} $u',
        if (_showStock) '${ProductModel.formatQuantity(r.primaryStock)} $u',
        if (_showStatus) '${ProductModel.formatQuantity(r.primaryMissingQuantity)} $u',
        if (_showSubstitutes) ...[
          r.hasSubstitutesConfigured ? '${ProductModel.formatQuantity(r.substituteStock)} $u' : '-',
          r.hasSubstitutesConfigured ? '${ProductModel.formatQuantity(r.currentStock)} $u' : '-',
          r.hasSubstitutesConfigured ? '${ProductModel.formatQuantity(r.missingQuantity)} $u' : '-',
          subsText,
        ],
        if (_showUsedIn) usages,
      ];
      buffer.writeln(csvCols.join(';'));
    }

    final csvContent = buffer.toString();
    await Clipboard.setData(ClipboardData(text: csvContent));

    String? savedPath;
    if (!kIsWeb) {
      final suffix = _onlyMissingInputs ? 'em_falta' : 'completo';
      final fileName =
          'relatorio_necessidade_${suffix}_${DateFormat('yyyyMMdd_HHmm').format(DateTime.now())}.csv';
      savedPath = await PlatformIo.saveTextToDocuments(fileName, csvContent);
    }

    if (mounted) {
      AppSnackBar.show(
        context,
        backgroundColor: AppColors.stockNormal,
        message: savedPath != null
            ? 'CSV de insumos copiado e salvo em: $savedPath'
            : 'Relatório CSV de insumos copiado para a área de transferência!',
        duration: const Duration(seconds: 3),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<ProductModel>>(
      stream: _productsStream,
      initialData: InventoryService.instance.currentProducts,
      builder: (context, prodSnap) {
        final allProducts = prodSnap.data ?? InventoryService.instance.currentProducts;
        final activeProducts = allProducts.where((p) => !p.isArchived).toList();
        final productById = {for (final p in allProducts) p.id: p};

        return StreamBuilder<List<ProductBomItemModel>>(
          stream: _bomItemsStream,
          initialData: InventoryService.instance.currentBomItems,
          builder: (context, bomSnap) {
            final allBomItems = bomSnap.data ?? InventoryService.instance.currentBomItems;
            return StreamBuilder<List<ProductSubstituteModel>>(
              stream: _substitutesStream,
              initialData: InventoryService.instance.currentProductSubstitutes,
              builder: (context, subSnap) {
                final allGeneralSubstitutes =
                    subSnap.data ?? InventoryService.instance.currentProductSubstitutes;
                final bomCountByParent = <String, int>{};
                for (final b in allBomItems) {
                  bomCountByParent[b.parentProductId] =
                      (bomCountByParent[b.parentProductId] ?? 0) + 1;
                }

                // Monta lista de seleções atuais (ignora campos vazios/0 sem desmarcar o item)
                final selections = <BomBuildSelection>[];
                for (final pid in _selectedOrder) {
                  final prod = productById[pid];
                  if (prod == null) continue;
                  final rawText = (_selectedQtyControllers[pid]?.text ?? '').trim();
                  final qty = rawText.isEmpty
                      ? 0.0
                      : (ProductModel.parseQuantity(rawText) ?? 0.0);
                  if (qty > 0) {
                    selections.add(BomBuildSelection(product: prod, buildQuantity: qty));
                  }
                }

                final allRequired = BomReportDialog.calculateRequiredInputs(
                  selections: selections,
                  allBomItems: allBomItems,
                  allProducts: allProducts,
                  generalSubstitutes: allGeneralSubstitutes,
                  recursiveSubAssemblies: _recursiveSubAssemblies,
                );
            final primaryMissingCount = allRequired.where((r) => r.isPrimaryMissing).length;
            final missingWithSubCount = allRequired.where((r) => r.isMissing).length;
            final coveredBySubCount =
                allRequired.where((r) => r.isPrimaryMissing && !r.isMissing).length;
            final sufficientTotalCount =
                allRequired.where((r) => !r.isPrimaryMissing).length;
            final visibleRequired = _onlyMissingInputs
                ? allRequired.where((r) => r.isPrimaryMissing).toList()
                : allRequired;

            final groupCandidateIds = widget.groupPreset?.allGroupProductIds ?? const <String>{};
            final productGroupNames =
                widget.groupPreset?.productGroupNames ?? const <String, List<String>>{};
            final quantityOriginHints =
                widget.groupPreset?.quantityOriginHints ?? const <String, List<String>>{};

            // Lista de seleção filtrada (com ordenação por relevância quando há busca)
            final trimmedSearch = _searchQuery.trim();
            final preFiltered = activeProducts.where((p) {
              final isSel = _selectedQtyControllers.containsKey(p.id);
              final isInGroup = groupCandidateIds.contains(p.id);
              if (isSel) return true;
              if (_onlyFromGroups && !isInGroup) return false;
              if (_onlyWithBom && (bomCountByParent[p.id] ?? 0) == 0) return false;
              return true;
            }).toList();

            final List<ProductModel> selectableList;
            if (trimmedSearch.isNotEmpty) {
              selectableList = ProductModel.filterAndSortByRelevance(
                preFiltered,
                trimmedSearch,
                tieBreaker: (a, b) {
                  final aSel = _selectedQtyControllers.containsKey(a.id);
                  final bSel = _selectedQtyControllers.containsKey(b.id);
                  if (aSel != bSel) return aSel ? -1 : 1;
                  return a.name.toLowerCase().compareTo(b.name.toLowerCase());
                },
              );
            } else {
              selectableList = preFiltered
                ..sort((a, b) {
                  final aSel = _selectedQtyControllers.containsKey(a.id);
                  final bSel = _selectedQtyControllers.containsKey(b.id);
                  if (aSel != bSel) return aSel ? -1 : 1;
                  final aGrp = groupCandidateIds.contains(a.id);
                  final bGrp = groupCandidateIds.contains(b.id);
                  if (aGrp != bGrp) return aGrp ? -1 : 1;
                  return a.name.toLowerCase().compareTo(b.name.toLowerCase());
                });
            }

            final visibleSelectable = _searchQuery.trim().isEmpty && selectableList.length > 150
                ? selectableList.take(150).toList()
                : selectableList;

            return Dialog(
              insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 820, maxHeight: 780),
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Cabeçalho
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: const Color(0xFFECFDF5),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(
                              Icons.schema_outlined,
                              color: Color(0xFF059669),
                              size: 24,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _hasGroupPreset
                                      ? 'Relatório de Necessidade (Grupos)'
                                      : 'Relatório de Necessidade',
                                  style: GoogleFonts.inter(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w800,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                                Text(
                                  _hasGroupPreset
                                      ? 'Fluxo linear dos grupos pré-carregado (acumulando estágios em sequência) • ajuste, desmarque ou adicione itens'
                                      : 'Selecione os produtos e quantidades a produzir para ver insumos necessários, estoque atual e o que falta',
                                  style: GoogleFonts.inter(
                                    fontSize: 12,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.close),
                            onPressed: () => Navigator.of(context).pop(),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),

                      // Abas: 1. Selecionar Itens | 2. Prévia Consolidada
                      Container(
                        decoration: BoxDecoration(
                          color: AppColors.background,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: TabBar(
                          controller: _tabController,
                          labelColor: AppColors.primaryDark,
                          unselectedLabelColor: AppColors.textSecondary,
                          indicatorColor: AppColors.primary,
                          labelStyle: GoogleFonts.inter(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                          ),
                          tabs: [
                            Tab(text: '1. Selecionar Itens (${selections.length})'),
                            Tab(text: '2. Insumos Necessários (${visibleRequired.length})'),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),

                      // Conteúdo das Abas
                      Expanded(
                        child: TabBarView(
                          controller: _tabController,
                          children: [
                            // ABA 1: Seleção de Itens e Quantidade a Montar
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (_hasGroupPreset) ...[
                                  Container(
                                    margin: const EdgeInsets.only(bottom: 8),
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 10, vertical: 7),
                                    decoration: BoxDecoration(
                                      color: AppColors.primaryContainer.withValues(alpha: 0.45),
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(
                                        color: AppColors.primary.withValues(alpha: 0.3),
                                      ),
                                    ),
                                    child: Row(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        const Icon(Icons.workspaces_outlined,
                                            size: 16, color: AppColors.primaryDark),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            'Pré-selecionados ${widget.groupPreset!.autoSelectedQuantities.length} produto(s) dos grupos usando automaticamente a quantidade da posição anterior (ex.: Pos. 3º usa o estoque da Pos. 2º, mesmo que a 2º esteja fora do relatório). '
                                            'Você pode editar quantidades, desmarcar itens ou marcar qualquer item sem saldo anterior para informar quanto deseja montar.'
                                            '${widget.groupPreset!.excludedLinksCount > 0 ? " (${widget.groupPreset!.excludedLinksCount} item(ns) marcado(s) fora do relatório foram ignorados.)" : ""}',
                                            style: GoogleFonts.inter(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w600,
                                              color: AppColors.primaryDark,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    SizedBox(
                                      width: 300,
                                      child: TextField(
                                        controller: _searchController,
                                        onChanged: (v) => setState(() => _searchQuery = v),
                                        decoration: InputDecoration(
                                          isDense: true,
                                          hintText: 'Buscar item a produzir...',
                                          prefixIcon: const Icon(Icons.search, size: 19),
                                          suffixIcon: _searchQuery.isNotEmpty
                                              ? IconButton(
                                                  icon: const Icon(Icons.clear, size: 18),
                                                  onPressed: () {
                                                    _searchController.clear();
                                                    setState(() => _searchQuery = '');
                                                  },
                                                )
                                              : null,
                                        ),
                                      ),
                                    ),
                                    if (_hasGroupPreset && groupCandidateIds.isNotEmpty)
                                      FilterChip(
                                        label: Text(
                                          'Só itens dos grupos (${groupCandidateIds.length})',
                                          style: GoogleFonts.inter(
                                              fontSize: 11.5, fontWeight: FontWeight.w600),
                                        ),
                                        selected: _onlyFromGroups,
                                        selectedColor: AppColors.primaryContainer,
                                        checkmarkColor: AppColors.primaryDark,
                                        onSelected: (v) => setState(() => _onlyFromGroups = v),
                                      ),
                                    FilterChip(
                                      label: Text(
                                        'Só itens com insumos (${bomCountByParent.length})',
                                        style: GoogleFonts.inter(
                                            fontSize: 11.5, fontWeight: FontWeight.w600),
                                      ),
                                      selected: _onlyWithBom,
                                      selectedColor: const Color(0xFFECFDF5),
                                      checkmarkColor: const Color(0xFF059669),
                                      onSelected: (v) => setState(() => _onlyWithBom = v),
                                    ),
                                    if (_hasGroupPreset)
                                      TextButton.icon(
                                        onPressed: () => setState(_applyGroupPreset),
                                        icon: const Icon(Icons.restore, size: 16),
                                        label: const Text('Restaurar dos Grupos'),
                                      ),
                                    if (_selectedOrder.isNotEmpty)
                                      TextButton.icon(
                                        onPressed: () {
                                          setState(() {
                                            for (final c in _selectedQtyControllers.values) {
                                              c.dispose();
                                            }
                                            _selectedQtyControllers.clear();
                                            _selectedOrder.clear();
                                          });
                                        },
                                        icon: const Icon(Icons.clear_all, size: 16),
                                        label: const Text('Limpar seleção'),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                Expanded(
                                  child: Container(
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(color: AppColors.border),
                                    ),
                                    child: visibleSelectable.isEmpty
                                        ? Center(
                                            child: Padding(
                                              padding: const EdgeInsets.all(24),
                                              child: Text(
                                                _onlyWithBom && bomCountByParent.isEmpty
                                                    ? 'Nenhum produto possui insumos cadastrados ainda.\nAbra o menu ⋮ de um item e clique em "Insumos (Lista de Materiais)".'
                                                    : 'Nenhum item encontrado.',
                                                textAlign: TextAlign.center,
                                                style: GoogleFonts.inter(
                                                    color: AppColors.textMuted, fontSize: 13),
                                              ),
                                            ),
                                          )
                                        : ListView.separated(
                                            itemCount: visibleSelectable.length,
                                            separatorBuilder: (_, _) =>
                                                const Divider(height: 1, color: AppColors.border),
                                            itemBuilder: (context, idx) {
                                              final p = visibleSelectable[idx];
                                              final isSel = _selectedQtyControllers.containsKey(p.id);
                                              final bomCount = bomCountByParent[p.id] ?? 0;
                                              final code = (p.internalCode ?? p.code ?? '').trim();
                                              final grpNames = productGroupNames[p.id] ?? const [];
                                              final origins = quantityOriginHints[p.id] ?? const [];

                                              return Container(
                                                color: isSel
                                                    ? AppColors.primaryContainer.withValues(alpha: 0.35)
                                                    : Colors.white,
                                                padding: const EdgeInsets.symmetric(
                                                    horizontal: 10, vertical: 8),
                                                child: Row(
                                                  children: [
                                                    Checkbox(
                                                      value: isSel,
                                                      onChanged: (_) => _toggleSelection(p),
                                                    ),
                                                    Expanded(
                                                      child: InkWell(
                                                        onTap: () => _toggleSelection(p),
                                                        child: Column(
                                                          crossAxisAlignment:
                                                              CrossAxisAlignment.start,
                                                          children: [
                                                            Text(
                                                              p.name,
                                                              style: GoogleFonts.inter(
                                                                fontSize: 13,
                                                                fontWeight: FontWeight.w700,
                                                              ),
                                                            ),
                                                            Wrap(
                                                              spacing: 8,
                                                              runSpacing: 2,
                                                              children: [
                                                                if (code.isNotEmpty)
                                                                  Text(
                                                                    'Cód: $code',
                                                                    style: GoogleFonts.robotoMono(
                                                                      fontSize: 11,
                                                                      color: AppColors.primaryDark,
                                                                    ),
                                                                  ),
                                                                Text(
                                                                  'Estoque: ${ProductModel.formatQuantity(p.quantity, useThousandSeparator: true)} ${p.unitSymbol}',
                                                                  style: GoogleFonts.inter(
                                                                    fontSize: 11,
                                                                    fontWeight: FontWeight.w700,
                                                                    color: p.quantity > 0
                                                                        ? AppColors.stockNormal
                                                                        : AppColors.stockZero,
                                                                  ),
                                                                ),
                                                                Text(
                                                                  bomCount > 0
                                                                      ? '$bomCount insumo(s)'
                                                                      : 'Sem insumos cadastrados',
                                                                  style: GoogleFonts.inter(
                                                                    fontSize: 11,
                                                                    fontWeight: FontWeight.w600,
                                                                    color: bomCount > 0
                                                                        ? const Color(0xFF059669)
                                                                        : AppColors.textMuted,
                                                                  ),
                                                                ),
                                                                if (origins.isNotEmpty)
                                                                  Text(
                                                                    '• ${origins.join(" | ")}',
                                                                    style: GoogleFonts.inter(
                                                                      fontSize: 11,
                                                                      fontWeight: FontWeight.w700,
                                                                      color: AppColors.primaryDark,
                                                                    ),
                                                                  )
                                                                else if (grpNames.isNotEmpty)
                                                                  Text(
                                                                    '• Grupo: ${grpNames.join(", ")}',
                                                                    style: GoogleFonts.inter(
                                                                      fontSize: 11,
                                                                      fontWeight: FontWeight.w600,
                                                                      color: AppColors.primaryDark,
                                                                    ),
                                                                  ),
                                                              ],
                                                            ),
                                                          ],
                                                        ),
                                                      ),
                                                    ),
                                                    if (isSel)
                                                      SizedBox(
                                                        width: 120,
                                                        child: TextField(
                                                          controller: _selectedQtyControllers[p.id],
                                                          keyboardType: TextInputType.numberWithOptions(
                                                            decimal: p.allowsDecimals,
                                                          ),
                                                          inputFormatters: [
                                                            p.allowsDecimals
                                                                ? FilteringTextInputFormatter.allow(
                                                                    RegExp(r'[0-9.,]'))
                                                                : FilteringTextInputFormatter
                                                                    .digitsOnly,
                                                          ],
                                                          onChanged: (_) => setState(() {}),
                                                          decoration: InputDecoration(
                                                            isDense: true,
                                                            filled: true,
                                                            fillColor: Colors.white,
                                                            labelText: 'Qtd. Relatório',
                                                            suffixText: p.unitSymbol,
                                                            contentPadding:
                                                                const EdgeInsets.symmetric(
                                                                    horizontal: 8, vertical: 7),
                                                          ),
                                                        ),
                                                      ),
                                                  ],
                                                ),
                                              );
                                            },
                                          ),
                                  ),
                                ),
                              ],
                            ),

                            // ABA 2: Prévia Consolidada (Itens Selecionados + Insumos Necessários)
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 6,
                                  children: [
                                    FilterChip(
                                      avatar: const Icon(Icons.account_tree_outlined, size: 15),
                                      label: Text(
                                        'Explodir sub-insumos (multi-nível)',
                                        style: GoogleFonts.inter(
                                            fontSize: 11.5, fontWeight: FontWeight.w600),
                                      ),
                                      selected: _recursiveSubAssemblies,
                                      onSelected: (v) =>
                                          setState(() => _recursiveSubAssemblies = v),
                                    ),
                                    FilterChip(
                                      avatar: Icon(
                                        Icons.warning_amber_rounded,
                                        size: 15,
                                        color: _onlyMissingInputs
                                            ? AppColors.stockZero
                                            : const Color(0xFFD97706),
                                      ),
                                      label: Text(
                                        'Apenas em falta ($primaryMissingCount)',
                                        style: GoogleFonts.inter(
                                            fontSize: 11.5, fontWeight: FontWeight.w600),
                                      ),
                                      selected: _onlyMissingInputs,
                                      selectedColor: const Color(0xFFFEE2E2),
                                      onSelected: (v) =>
                                          setState(() => _onlyMissingInputs = v),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                // Barra de personalização de campos/colunas exibidos na prévia, PDF e CSV
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF8FAFC),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: AppColors.border),
                                  ),
                                  child: Wrap(
                                    spacing: 6,
                                    runSpacing: 5,
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    children: [
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(
                                            Icons.tune_rounded,
                                            size: 14,
                                            color: AppColors.primaryDark,
                                          ),
                                          const SizedBox(width: 4),
                                          Text(
                                            'Campos no relatório:',
                                            style: GoogleFonts.inter(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w700,
                                              color: AppColors.textSecondary,
                                            ),
                                          ),
                                        ],
                                      ),
                                      _buildFieldToggleChip(
                                        label: 'Cód. Int.',
                                        selected: _showInternalCode,
                                        onChanged: (v) => setState(() => _showInternalCode = v),
                                      ),
                                      _buildFieldToggleChip(
                                        label: 'Obs. / Posição',
                                        selected: _showPositionNotes,
                                        onChanged: (v) => setState(() => _showPositionNotes = v),
                                      ),
                                      _buildFieldToggleChip(
                                        label: 'Onde é usado',
                                        selected: _showUsedIn,
                                        onChanged: (v) => setState(() => _showUsedIn = v),
                                      ),
                                      _buildFieldToggleChip(
                                        label: 'Substitutos',
                                        selected: _showSubstitutes,
                                        onChanged: (v) => setState(() => _showSubstitutes = v),
                                      ),
                                      _buildFieldToggleChip(
                                        label: 'Localização',
                                        selected: _showLocation,
                                        onChanged: (v) => setState(() => _showLocation = v),
                                      ),
                                      _buildFieldToggleChip(
                                        label: 'Estoque',
                                        selected: _showStock,
                                        onChanged: (v) => setState(() => _showStock = v),
                                      ),
                                      _buildFieldToggleChip(
                                        label: 'Falta / Status',
                                        selected: _showStatus,
                                        onChanged: (v) => setState(() => _showStatus = v),
                                      ),
                                    ],
                                  ),
                                ),
                                if (allRequired.isNotEmpty) ...[
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 6,
                                    children: [
                                      _buildSummaryChip(
                                        label: 'Insumos: ${allRequired.length}',
                                        color: AppColors.primaryDark,
                                        bg: AppColors.primaryContainer.withValues(alpha: 0.6),
                                      ),
                                      _buildSummaryChip(
                                        label: 'Falta no principal: $primaryMissingCount',
                                        color: AppColors.stockZero,
                                        bg: const Color(0xFFFEE2E2),
                                      ),
                                      if (coveredBySubCount > 0)
                                        _buildSummaryChip(
                                          label: 'Cobertos c/ substituto: $coveredBySubCount',
                                          color: const Color(0xFFB45309),
                                          bg: const Color(0xFFFEF3C7),
                                        ),
                                      if (missingWithSubCount != primaryMissingCount)
                                        _buildSummaryChip(
                                          label: 'Falta mesmo c/ subst.: $missingWithSubCount',
                                          color: const Color(0xFF991B1B),
                                          bg: const Color(0xFFFECACA),
                                        ),
                                      _buildSummaryChip(
                                        label: 'Principal OK: $sufficientTotalCount',
                                        color: AppColors.stockNormal,
                                        bg: const Color(0xFFDCFCE7),
                                      ),
                                    ],
                                  ),
                                ],
                                const SizedBox(height: 10),
                                Expanded(
                                  child: selections.isEmpty
                                      ? Center(
                                          child: Text(
                                            'Selecione um ou mais itens na aba "1. Selecionar Itens" para calcular os insumos necessários.',
                                            textAlign: TextAlign.center,
                                            style: GoogleFonts.inter(color: AppColors.textMuted),
                                          ),
                                        )
                                      : ListView(
                                          children: [
                                            // Bloco 1: Itens selecionados
                                            Text(
                                              'Itens Selecionados (${selections.length}):',
                                              style: GoogleFonts.inter(
                                                fontSize: 12.5,
                                                fontWeight: FontWeight.w800,
                                                color: AppColors.primaryDark,
                                              ),
                                            ),
                                            const SizedBox(height: 6),
                                            Wrap(
                                              spacing: 6,
                                              runSpacing: 6,
                                              children: selections.map((s) {
                                                return Container(
                                                  padding: const EdgeInsets.symmetric(
                                                      horizontal: 9, vertical: 5),
                                                  decoration: BoxDecoration(
                                                    color: AppColors.primaryContainer,
                                                    borderRadius: BorderRadius.circular(8),
                                                  ),
                                                  child: Text(
                                                    '${ProductModel.formatQuantity(s.buildQuantity, useThousandSeparator: true)} ${s.product.unitSymbol} × ${s.product.name}',
                                                    style: GoogleFonts.inter(
                                                      fontSize: 11.5,
                                                      fontWeight: FontWeight.w700,
                                                      color: AppColors.primaryDark,
                                                    ),
                                                  ),
                                                );
                                              }).toList(),
                                            ),
                                            const SizedBox(height: 14),

                                            // Bloco 2: Todos os insumos necessários consolidados
                                            Wrap(
                                              alignment: WrapAlignment.spaceBetween,
                                              crossAxisAlignment: WrapCrossAlignment.center,
                                              spacing: 8,
                                              runSpacing: 4,
                                              children: [
                                                Text(
                                                  'Insumos Necessários Consolidados (${visibleRequired.length}):',
                                                  style: GoogleFonts.inter(
                                                    fontSize: 12.5,
                                                    fontWeight: FontWeight.w800,
                                                    color: const Color(0xFF059669),
                                                  ),
                                                ),
                                                Text(
                                                  'Substitutos gerais (no componente) e específicos (no produto)',
                                                  style: GoogleFonts.inter(
                                                    fontSize: 11,
                                                    fontStyle: FontStyle.italic,
                                                    color: AppColors.textSecondary,
                                                  ),
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 6),
                                            if (visibleRequired.isEmpty)
                                              Container(
                                                padding: const EdgeInsets.all(18),
                                                decoration: BoxDecoration(
                                                  borderRadius: BorderRadius.circular(10),
                                                  border: Border.all(color: AppColors.border),
                                                ),
                                                child: Text(
                                                  _onlyMissingInputs
                                                      ? 'Ótimo! Todos os insumos necessários já possuem saldo suficiente em estoque.'
                                                      : 'Os itens selecionados ainda não possuem insumos cadastrados.',
                                                  textAlign: TextAlign.center,
                                                  style: GoogleFonts.inter(
                                                      fontSize: 12.5,
                                                      color: AppColors.textSecondary),
                                                ),
                                              )
                                            else
                                              Container(
                                                decoration: BoxDecoration(
                                                  borderRadius: BorderRadius.circular(10),
                                                  border: Border.all(color: AppColors.border),
                                                ),
                                                child: ListView.separated(
                                                  shrinkWrap: true,
                                                  physics: const NeverScrollableScrollPhysics(),
                                                  itemCount: visibleRequired.length,
                                                  separatorBuilder: (_, _) => const Divider(
                                                      height: 1, color: AppColors.border),
                                                  itemBuilder: (context, idx) {
                                                    final r = visibleRequired[idx];
                                                    final u = r.component.unitSymbol;
                                                    final code = (r.component.internalCode ??
                                                            r.component.code ??
                                                            '')
                                                        .trim();
                                                    final usageStr = r.usages
                                                        .map((us) =>
                                                            '${us.parentName}: ${ProductModel.formatQuantity(us.quantity)} $u')
                                                        .join(' • ');
                                                    final posText = r.formattedPositionNotes(
                                                      includeParentName: selections.length > 1,
                                                    );
                                                    final locText =
                                                        (r.component.location ?? '').trim();

                                                    return Container(
                                                      color: (_showSubstitutes && r.usesSubstitutes)
                                                          ? const Color(0xFFFFFBEB)
                                                          : Colors.white,
                                                      padding: const EdgeInsets.symmetric(
                                                          horizontal: 12, vertical: 9),
                                                      child: Row(
                                                        crossAxisAlignment:
                                                            CrossAxisAlignment.start,
                                                        children: [
                                                          Expanded(
                                                            child: Column(
                                                              crossAxisAlignment:
                                                                  CrossAxisAlignment.start,
                                                              children: [
                                                                Wrap(
                                                                  spacing: 6,
                                                                  runSpacing: 4,
                                                                  crossAxisAlignment:
                                                                      WrapCrossAlignment.center,
                                                                  children: [
                                                                    if (_showInternalCode &&
                                                                        code.isNotEmpty)
                                                                      Text(
                                                                        code,
                                                                        style: GoogleFonts
                                                                            .robotoMono(
                                                                          fontSize: 11,
                                                                          fontWeight:
                                                                              FontWeight.w700,
                                                                          color: AppColors
                                                                              .primaryDark,
                                                                        ),
                                                                      ),
                                                                    Text(
                                                                      r.component.name,
                                                                      style: GoogleFonts.inter(
                                                                        fontSize: 12.5,
                                                                        fontWeight:
                                                                            FontWeight.w700,
                                                                      ),
                                                                    ),
                                                                    if (_showSubstitutes &&
                                                                        r.hasSubstitutesConfigured)
                                                                      Container(
                                                                        padding: const EdgeInsets
                                                                            .symmetric(
                                                                            horizontal: 6,
                                                                            vertical: 1.5),
                                                                        decoration: BoxDecoration(
                                                                          color: const Color(
                                                                              0xFFEDE9FE),
                                                                          borderRadius:
                                                                              BorderRadius.circular(
                                                                                  5),
                                                                          border: Border.all(
                                                                            color: const Color(
                                                                                0xFFC4B5FD),
                                                                          ),
                                                                        ),
                                                                        child: Row(
                                                                          mainAxisSize:
                                                                              MainAxisSize.min,
                                                                          children: [
                                                                            const Icon(
                                                                              Icons
                                                                                  .swap_horiz_rounded,
                                                                              size: 11.5,
                                                                              color:
                                                                                  Color(0xFF6D28D9),
                                                                            ),
                                                                            const SizedBox(
                                                                                width: 3),
                                                                            Text(
                                                                              'Substitutos (${r.substitutes.length})',
                                                                              style:
                                                                                  GoogleFonts.inter(
                                                                                fontSize: 10,
                                                                                fontWeight:
                                                                                    FontWeight.w700,
                                                                                color: const Color(
                                                                                    0xFF6D28D9),
                                                                              ),
                                                                            ),
                                                                          ],
                                                                        ),
                                                                      ),
                                                                  ],
                                                                ),
                                                                if (_showPositionNotes &&
                                                                    posText.isNotEmpty) ...[
                                                                  const SizedBox(height: 3),
                                                                  Container(
                                                                    padding:
                                                                        const EdgeInsets.symmetric(
                                                                            horizontal: 6,
                                                                            vertical: 2),
                                                                    decoration: BoxDecoration(
                                                                      color:
                                                                          const Color(0xFFE0F2FE),
                                                                      borderRadius:
                                                                          BorderRadius.circular(5),
                                                                      border: Border.all(
                                                                        color:
                                                                            const Color(0xFF7DD3FC),
                                                                      ),
                                                                    ),
                                                                    child: Text(
                                                                      'Obs. / Posição: $posText',
                                                                      style: GoogleFonts.inter(
                                                                        fontSize: 10.5,
                                                                        fontWeight: FontWeight.w700,
                                                                        color:
                                                                            const Color(0xFF0369A1),
                                                                      ),
                                                                    ),
                                                                  ),
                                                                ],
                                                                if (_showLocation &&
                                                                    locText.isNotEmpty) ...[
                                                                  const SizedBox(height: 2),
                                                                  Text(
                                                                    'Localização: $locText',
                                                                    style: GoogleFonts.inter(
                                                                      fontSize: 10.8,
                                                                      fontWeight: FontWeight.w600,
                                                                      color:
                                                                          AppColors.textSecondary,
                                                                    ),
                                                                  ),
                                                                ],
                                                                if (_showUsedIn) ...[
                                                                  const SizedBox(height: 2),
                                                                  Text(
                                                                    'Usado em: $usageStr',
                                                                    style: GoogleFonts.inter(
                                                                      fontSize: 11,
                                                                      color:
                                                                          AppColors.textSecondary,
                                                                    ),
                                                                  ),
                                                                ],
                                                                if (_showSubstitutes &&
                                                                    r.hasSubstitutesConfigured) ...[
                                                                  const SizedBox(height: 4),
                                                                  Wrap(
                                                                    spacing: 6,
                                                                    runSpacing: 4,
                                                                    children: r.substitutes
                                                                        .map((sub) {
                                                                      final su = sub
                                                                          .substitute.unitSymbol;
                                                                      final reservedNote = sub
                                                                                  .reservedAsPrimary >
                                                                              0
                                                                          ? ' (res. princ.: ${ProductModel.formatQuantity(sub.reservedAsPrimary, useThousandSeparator: true)} $su)'
                                                                          : '';
                                                                      final parentsPrefix = sub.isGeneral
                                                                          ? 'Subst. (Geral): '
                                                                          : (sub.allowedForParents.isNotEmpty
                                                                              ? 'Subst. (${sub.allowedForParents.join(", ")}): '
                                                                              : 'Subst.: ');
                                                                      return Container(
                                                                        padding: const EdgeInsets
                                                                            .symmetric(
                                                                            horizontal: 6,
                                                                            vertical: 2),
                                                                        decoration: BoxDecoration(
                                                                          color: const Color(
                                                                              0xFFF5F3FF),
                                                                          borderRadius:
                                                                              BorderRadius.circular(
                                                                                  5),
                                                                          border: Border.all(
                                                                              color: const Color(
                                                                                  0xFFDDD6FE)),
                                                                        ),
                                                                        child: Text(
                                                                          '$parentsPrefix${sub.substitute.name} (+${ProductModel.formatQuantity(sub.contributedStock, useThousandSeparator: true)} $su$reservedNote)',
                                                                          style: GoogleFonts.inter(
                                                                            fontSize: 10.2,
                                                                            fontWeight:
                                                                                FontWeight.w700,
                                                                            color: const Color(
                                                                                0xFF5B21B6),
                                                                          ),
                                                                        ),
                                                                      );
                                                                    }).toList(),
                                                                  ),
                                                                ],
                                                                if (_showSubstitutes &&
                                                                    r.lentToPrimaries
                                                                        .isNotEmpty) ...[
                                                                  const SizedBox(height: 3),
                                                                  Text(
                                                                    'Sobra usada como substituto em: ${r.lentToPrimaries.map((l) => "${l.primaryName} (${ProductModel.formatQuantity(l.quantity, useThousandSeparator: true)} $u)").join(", ")}',
                                                                    style: GoogleFonts.inter(
                                                                      fontSize: 10.5,
                                                                      fontWeight: FontWeight.w600,
                                                                      color: AppColors.primaryDark,
                                                                    ),
                                                                  ),
                                                                ],
                                                              ],
                                                            ),
                                                          ),
                                                          const SizedBox(width: 10),
                                                          Column(
                                                            crossAxisAlignment:
                                                                CrossAxisAlignment.end,
                                                            children: [
                                                              Text(
                                                                'Precisa: ${ProductModel.formatQuantity(r.totalRequired, useThousandSeparator: true)} $u',
                                                                style: GoogleFonts.inter(
                                                                  fontSize: 12,
                                                                  fontWeight: FontWeight.w800,
                                                                  color: AppColors.textPrimary,
                                                                ),
                                                              ),
                                                              if (_showStock)
                                                                Text(
                                                                  'Estoque (Princ.): ${ProductModel.formatQuantity(r.primaryStock, useThousandSeparator: true)} $u',
                                                                  style: GoogleFonts.inter(
                                                                    fontSize: 11.5,
                                                                    fontWeight: FontWeight.w600,
                                                                    color: AppColors.textSecondary,
                                                                  ),
                                                                ),
                                                              if (_showStatus) ...[
                                                                if (r.isPrimaryMissing)
                                                                  Container(
                                                                    margin: const EdgeInsets.only(
                                                                        top: 2),
                                                                    padding:
                                                                        const EdgeInsets.symmetric(
                                                                            horizontal: 6,
                                                                            vertical: 1.5),
                                                                    decoration: BoxDecoration(
                                                                      color:
                                                                          const Color(0xFFFEE2E2),
                                                                      borderRadius:
                                                                          BorderRadius.circular(4),
                                                                    ),
                                                                    child: Text(
                                                                      'Falta (Princ.): ${ProductModel.formatQuantity(r.primaryMissingQuantity, useThousandSeparator: true)} $u',
                                                                      style: GoogleFonts.inter(
                                                                        fontSize: 10.5,
                                                                        fontWeight: FontWeight.w800,
                                                                        color: AppColors.stockZero,
                                                                      ),
                                                                    ),
                                                                  )
                                                                else
                                                                  Text(
                                                                    'Principal OK',
                                                                    style: GoogleFonts.inter(
                                                                      fontSize: 10.5,
                                                                      fontWeight: FontWeight.w700,
                                                                      color: AppColors.stockNormal,
                                                                    ),
                                                                  ),
                                                              ],
                                                              if (_showSubstitutes &&
                                                                  r.hasSubstitutesConfigured)
                                                                Container(
                                                                  margin:
                                                                      const EdgeInsets.only(top: 4),
                                                                  padding:
                                                                      const EdgeInsets.symmetric(
                                                                          horizontal: 7,
                                                                          vertical: 3),
                                                                  decoration: BoxDecoration(
                                                                    color: r.usesSubstitutes
                                                                        ? const Color(0xFFFEF3C7)
                                                                        : const Color(0xFFF5F3FF),
                                                                    borderRadius:
                                                                        BorderRadius.circular(5),
                                                                    border: Border.all(
                                                                      color: r.usesSubstitutes
                                                                          ? const Color(0xFFF59E0B)
                                                                              .withValues(
                                                                                  alpha: 0.6)
                                                                          : const Color(0xFFDDD6FE),
                                                                    ),
                                                                  ),
                                                                  child: Column(
                                                                    crossAxisAlignment:
                                                                        CrossAxisAlignment.end,
                                                                    children: [
                                                                      Text(
                                                                        'Com substituto: ${ProductModel.formatQuantity(r.currentStock, useThousandSeparator: true)} $u (+${ProductModel.formatQuantity(r.substituteStock, useThousandSeparator: true)})',
                                                                        style: GoogleFonts.inter(
                                                                          fontSize: 10,
                                                                          fontWeight:
                                                                              FontWeight.w700,
                                                                          color: r.usesSubstitutes
                                                                              ? const Color(
                                                                                  0xFF92400E)
                                                                              : const Color(
                                                                                  0xFF5B21B6),
                                                                        ),
                                                                      ),
                                                                      if (r.isMissing)
                                                                        Text(
                                                                          'Falta c/ subst.: ${ProductModel.formatQuantity(r.missingQuantity, useThousandSeparator: true)} $u',
                                                                          style: GoogleFonts.inter(
                                                                            fontSize: 10,
                                                                            fontWeight:
                                                                                FontWeight.w800,
                                                                            color:
                                                                                AppColors.stockZero,
                                                                          ),
                                                                        )
                                                                      else if (r.usesSubstitutes)
                                                                        Text(
                                                                          'OK c/ substituto',
                                                                          style: GoogleFonts.inter(
                                                                            fontSize: 10,
                                                                            fontWeight:
                                                                                FontWeight.w800,
                                                                            color: const Color(
                                                                                0xFF047857),
                                                                          ),
                                                                        ),
                                                                    ],
                                                                  ),
                                                                ),
                                                            ],
                                                          ),
                                                        ],
                                                      ),
                                                    );
                                                  },
                                                ),
                                              ),
                                          ],
                                        ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                          const SizedBox(height: 14),

                          // Rodapé com botões de exportação
                          Wrap(
                            alignment: WrapAlignment.end,
                            spacing: 10,
                            runSpacing: 8,
                            children: [
                              TextButton(
                                onPressed: () => Navigator.of(context).pop(),
                                child: const Text('Fechar'),
                              ),
                              if (selections.isNotEmpty && _tabController.index == 0)
                                OutlinedButton.icon(
                                  icon: const Icon(Icons.visibility_outlined, size: 18),
                                  label: const Text('Ver Insumos'),
                                  onPressed: () => _tabController.animateTo(1),
                                ),
                              OutlinedButton.icon(
                                icon: const Icon(Icons.table_view_outlined, size: 18),
                                label: const Text('Salvar / Copiar CSV'),
                                onPressed: selections.isEmpty
                                    ? null
                                    : () => _exportCsv(selections, visibleRequired),
                              ),
                              OutlinedButton.icon(
                                icon: _isPrinting
                                    ? const SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(strokeWidth: 2),
                                      )
                                    : const Icon(Icons.print_outlined, size: 18),
                                label: Text(_isPrinting ? 'Imprimindo...' : 'Imprimir'),
                                onPressed: (selections.isEmpty || _isPrinting || _isExporting)
                                    ? null
                                    : () => _printPdf(selections, visibleRequired),
                              ),
                              ElevatedButton.icon(
                                icon: _isExporting
                                    ? const SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Colors.white,
                                        ),
                                      )
                                    : const Icon(Icons.picture_as_pdf_outlined, size: 18),
                                label: Text(_isExporting ? 'Exportando PDF...' : 'Exportar PDF'),
                                onPressed: (selections.isEmpty || _isExporting || _isPrinting)
                                    ? null
                                    : () => _exportPdf(selections, visibleRequired),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            );
              },
            );
          },
        );
      }

  Widget _buildFieldToggleChip({
    required String label,
    required bool selected,
    required ValueChanged<bool> onChanged,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: () => onChanged(!selected),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFFDBEAFE) : Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected ? const Color(0xFF60A5FA) : AppColors.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              selected ? Icons.check_circle_rounded : Icons.add_circle_outline_rounded,
              size: 13,
              color: selected ? AppColors.primaryDark : AppColors.textMuted,
            ),
            const SizedBox(width: 4),
            Text(
              label,
              style: GoogleFonts.inter(
                fontSize: 10.8,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? AppColors.primaryDark : AppColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSummaryChip({
    required String label,
    required Color color,
    required Color bg,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(7),
      ),
      child: Text(
        label,
        style: GoogleFonts.inter(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}

class _ComponentDemandSlice {
  final String parentName;
  double needed;
  final List<String> allowedSubstituteIds;
  final String subsKey;
  double shortfall = 0.0;

  _ComponentDemandSlice({
    required this.parentName,
    required this.needed,
    required this.allowedSubstituteIds,
    required this.subsKey,
  });
}
