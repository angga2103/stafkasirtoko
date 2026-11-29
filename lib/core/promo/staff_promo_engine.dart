import 'dart:math' as math;

import '../../data/models/staff_models.dart';

class StaffAppliedPromoDetail {
  final StaffPromo promo;
  final double discountAmount;
  final double freeItemsQty;
  final double freeItemsValue;
  final double percentageApplied;

  const StaffAppliedPromoDetail({
    required this.promo,
    this.discountAmount = 0.0,
    this.freeItemsQty = 0.0,
    this.freeItemsValue = 0.0,
    this.percentageApplied = 0.0,
  });

  String get displaySummary {
    final parts = <String>[promo.name];
    if (percentageApplied > 0) {
      final pctStr = percentageApplied == percentageApplied.truncateToDouble()
          ? percentageApplied.toInt().toString()
          : percentageApplied.toStringAsFixed(1);
      parts.add('$pctStr%');
    }
    if (freeItemsQty > 0) {
      final qStr = freeItemsQty == freeItemsQty.truncateToDouble()
          ? freeItemsQty.toInt().toString()
          : freeItemsQty.toStringAsFixed(1);
      parts.add('+$qStr gratis');
    }
    return parts.join(' • ');
  }
}

class StaffPromoEvaluationResult {
  final List<StaffAppliedPromoDetail> appliedPromos;
  final List<StaffCartItem> bonusItems;
  final double totalCartDiscount;
  final double totalFreeGoodsValue;
  final List<String> warnings;

  const StaffPromoEvaluationResult({
    this.appliedPromos = const [],
    this.bonusItems = const [],
    this.totalCartDiscount = 0.0,
    this.totalFreeGoodsValue = 0.0,
    this.warnings = const [],
  });

  static const empty = StaffPromoEvaluationResult();

  bool get hasAny => appliedPromos.isNotEmpty || bonusItems.isNotEmpty;

  String get primaryPromoName =>
      appliedPromos.map((e) => e.promo.name).join(' + ');

  int? get primaryPromoId =>
      appliedPromos.isNotEmpty ? appliedPromos.first.promo.id : null;
}

/// Client-side preview engine yang identik aturan bisnisnya dengan `PromoEngine`
/// di POS Admin (yang tetap menjadi otoritas final saat checkout).
class StaffPromoEngine {
  static StaffPromoEvaluationResult evaluate({
    required List<StaffCartItem> paidItems,
    required List<StaffPromo> promos,
    Map<int, String> productCategoriesById = const {},
    Map<int, double>? availableStockByProductId,
    StaffPromo? selectedPromo,
    bool promoOptOut = false,
    DateTime? atTime,
  }) {
    final cleanPaid = paidItems.where((i) => !i.isPromoBonus && i.qty > 0).toList();
    if (promoOptOut || cleanPaid.isEmpty || promos.isEmpty) {
      return StaffPromoEvaluationResult.empty;
    }

    final paidSubtotal = cleanPaid.fold(0.0, (s, e) => s + e.subtotal);
    if (paidSubtotal <= 0) {
      return StaffPromoEvaluationResult.empty;
    }

    final evalTime = atTime ?? DateTime.now();

    if (selectedPromo != null) {
      final canonical =
          promos.where((p) => p.id == selectedPromo.id).firstOrNull ?? selectedPromo;
      if (!canonical.isRunningAt(evalTime)) {
        return StaffPromoEvaluationResult.empty;
      }
      return _evaluatePromoList(
        cleanPaid: cleanPaid,
        paidSubtotal: paidSubtotal,
        orderedCandidates: [canonical],
        productCategoriesById: productCategoriesById,
        availableStockByProductId: availableStockByProductId,
        allowMultipleStackable: false,
      );
    }

    final autoCandidates = promos
        .where((p) => p.isAutoApply && p.isRunningAt(evalTime))
        .toList()
      ..sort((a, b) {
        final cmp = a.priority.compareTo(b.priority);
        if (cmp != 0) return cmp;
        return a.id.compareTo(b.id);
      });

    if (autoCandidates.isEmpty) {
      return StaffPromoEvaluationResult.empty;
    }

    return _evaluatePromoList(
      cleanPaid: cleanPaid,
      paidSubtotal: paidSubtotal,
      orderedCandidates: autoCandidates,
      productCategoriesById: productCategoriesById,
      availableStockByProductId: availableStockByProductId,
      allowMultipleStackable: true,
    );
  }

  static StaffPromoEvaluationResult _evaluatePromoList({
    required List<StaffCartItem> cleanPaid,
    required double paidSubtotal,
    required List<StaffPromo> orderedCandidates,
    required Map<int, String> productCategoriesById,
    required Map<int, double>? availableStockByProductId,
    required bool allowMultipleStackable,
  }) {
    final applied = <StaffAppliedPromoDetail>[];
    final bonusItems = <StaffCartItem>[];
    final warnings = <String>[];
    final seenPromoIds = <int>{};

    final paidBaseByProduct = <int, double>{};
    for (final item in cleanPaid) {
      if (!item.isService) {
        paidBaseByProduct[item.productId] =
            (paidBaseByProduct[item.productId] ?? 0.0) + item.baseStockQty;
      }
    }
    final allocatedFreeBaseByProduct = <int, double>{};

    double remainingCartBase = paidSubtotal;
    double totalCartDiscount = 0.0;
    double totalFreeValue = 0.0;
    bool hasAppliedNonStackable = false;

    for (final promo in orderedCandidates) {
      if (!seenPromoIds.add(promo.id)) continue;
      if (hasAppliedNonStackable) break;
      if (applied.isNotEmpty && !allowMultipleStackable) break;
      if (applied.isNotEmpty && !promo.isStackable) continue;

      final matchingItems = _matchingItems(
        promo: promo,
        cleanPaid: cleanPaid,
        productCategoriesById: productCategoriesById,
      );
      if (matchingItems.isEmpty) continue;

      final isScoped =
          promo.targetProductId != null || promo.targetCategory.trim().isNotEmpty;
      final scopeSubtotal = matchingItems.fold(0.0, (s, e) => s + e.subtotal);
      final thresholdSubtotal = isScoped ? scopeSubtotal : paidSubtotal;
      if (thresholdSubtotal + 0.0001 < promo.minPurchase) continue;

      if (promo.promoType == 'diskon_persen' || promo.promoType == 'potongan_nominal') {
        final rawBase =
            isScoped ? math.min(scopeSubtotal, remainingCartBase) : remainingCartBase;
        if (rawBase <= 0) continue;

        double disc = 0.0;
        double pct = 0.0;
        if (promo.promoType == 'diskon_persen') {
          pct = promo.discountValue.clamp(0.0, 100.0);
          disc = (rawBase * (pct / 100.0)).roundToDouble();
        } else {
          disc = promo.discountValue.clamp(0.0, rawBase);
        }
        if (disc <= 0) continue;

        remainingCartBase = math.max(0.0, remainingCartBase - disc);
        totalCartDiscount += disc;
        applied.add(
          StaffAppliedPromoDetail(
            promo: promo,
            discountAmount: disc,
            percentageApplied: pct,
          ),
        );
        if (!promo.isStackable) hasAppliedNonStackable = true;
      } else if (promo.promoType == 'beli_x_gratis_y') {
        final buy = promo.buyQty ?? 0;
        final get = promo.getQty ?? 0;
        if (buy <= 0 || get <= 0) continue;

        final bonusRes = _evaluateBuyXGetY(
          promo: promo,
          matchingItems: matchingItems,
          buyQty: buy,
          getQty: get,
          paidBaseByProduct: paidBaseByProduct,
          alreadyAllocatedFreeBaseByProduct: allocatedFreeBaseByProduct,
          availableStockByProductId: availableStockByProductId,
        );
        warnings.addAll(bonusRes.warnings);
        if (bonusRes.bonusItems.isEmpty) continue;

        for (final b in bonusRes.bonusItems) {
          bonusItems.add(b);
          if (!b.isService) {
            allocatedFreeBaseByProduct[b.productId] =
                (allocatedFreeBaseByProduct[b.productId] ?? 0.0) + b.baseStockQty;
          }
        }
        final promoFreeQty = bonusRes.bonusItems.fold(0.0, (s, b) => s + b.qty);
        final promoFreeVal = bonusRes.bonusItems.fold(0.0, (s, b) => s + b.grossValue);
        totalFreeValue += promoFreeVal;
        applied.add(
          StaffAppliedPromoDetail(
            promo: promo,
            freeItemsQty: promoFreeQty,
            freeItemsValue: promoFreeVal,
          ),
        );
        if (!promo.isStackable) hasAppliedNonStackable = true;
      }
    }

    return StaffPromoEvaluationResult(
      appliedPromos: applied,
      bonusItems: bonusItems,
      totalCartDiscount: totalCartDiscount.clamp(0.0, paidSubtotal),
      totalFreeGoodsValue: totalFreeValue,
      warnings: warnings,
    );
  }

  static List<StaffCartItem> _matchingItems({
    required StaffPromo promo,
    required List<StaffCartItem> cleanPaid,
    required Map<int, String> productCategoriesById,
  }) {
    final targetCat = promo.targetCategory.trim().toLowerCase();
    return cleanPaid.where((item) {
      if (promo.targetProductId != null && item.productId != promo.targetProductId) {
        return false;
      }
      if (targetCat.isNotEmpty) {
        final itemCat = (item.category.isNotEmpty
                ? item.category
                : (productCategoriesById[item.productId] ?? ''))
            .trim()
            .toLowerCase();
        if (itemCat != targetCat) return false;
      }
      return true;
    }).toList();
  }

  static ({List<StaffCartItem> bonusItems, List<String> warnings}) _evaluateBuyXGetY({
    required StaffPromo promo,
    required List<StaffCartItem> matchingItems,
    required int buyQty,
    required int getQty,
    required Map<int, double> paidBaseByProduct,
    required Map<int, double> alreadyAllocatedFreeBaseByProduct,
    required Map<int, double>? availableStockByProductId,
  }) {
    final bonusItems = <StaffCartItem>[];
    final warnings = <String>[];

    final Map<String, List<StaffCartItem>> grouped = {};
    for (final item in matchingItems) {
      final key = '${item.productId}::${item.unitName}';
      grouped.putIfAbsent(key, () => []).add(item);
    }

    for (final group in grouped.values) {
      final t = group.first;
      final paidQty = group.fold(0.0, (s, e) => s + e.qty);
      final sets = (paidQty + 0.0001) ~/ buyQty;
      if (sets <= 0) continue;

      var freeCount = sets * getQty;
      if (freeCount <= 0) continue;

      if (!t.isService &&
          availableStockByProductId != null &&
          availableStockByProductId.containsKey(t.productId)) {
        final stock = availableStockByProductId[t.productId]!;
        final usedPaid = paidBaseByProduct[t.productId] ?? 0.0;
        final usedOtherFree = alreadyAllocatedFreeBaseByProduct[t.productId] ?? 0.0;
        final remainingBase = math.max(0.0, stock - usedPaid - usedOtherFree);
        final conv = t.conversionFactor <= 0 ? 1.0 : t.conversionFactor;
        final maxFreeUnits = (remainingBase + 0.0001) ~/ conv;
        if (maxFreeUnits < freeCount) {
          warnings.add(
            'Stok "${t.productName}" hanya cukup untuk $maxFreeUnits/$freeCount bonus gratis promo "${promo.name}".',
          );
          freeCount = maxFreeUnits;
        }
      }

      if (freeCount <= 0) continue;
      final fairVal = freeCount * t.unitPrice;
      bonusItems.add(
        StaffCartItem(
          productId: t.productId,
          productCode: t.productCode,
          productName: t.productName,
          category: t.category,
          unitName: t.unitName,
          conversionFactor: t.conversionFactor,
          qty: freeCount.toDouble(),
          unitPrice: 0.0,
          discount: 0.0,
          isService: t.isService,
          isPromoBonus: true,
          promoId: promo.id,
          promoName: promo.name,
          grossValue: fairVal,
        ),
      );
    }
    return (bonusItems: bonusItems, warnings: warnings);
  }
}
