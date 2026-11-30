import 'dart:convert';

class StaffProductUnit {
  final int? id;
  final int productId;
  final String unitName;
  final double conversionFactor;
  final double sellingPrice;
  final String barcode;

  const StaffProductUnit({
    this.id,
    required this.productId,
    required this.unitName,
    required this.conversionFactor,
    required this.sellingPrice,
    this.barcode = '',
  });

  factory StaffProductUnit.fromMap(Map<String, dynamic> m) => StaffProductUnit(
        id: (m['id'] as num?)?.toInt(),
        productId: (m['product_id'] as num).toInt(),
        unitName: (m['unit_name'] ?? '').toString(),
        conversionFactor: (m['conversion_factor'] as num?)?.toDouble() ?? 1.0,
        sellingPrice: (m['selling_price'] as num?)?.toDouble() ?? 0.0,
        barcode: (m['barcode'] ?? '').toString(),
      );

  Map<String, dynamic> toDbMap() => {
        if (id != null) 'id': id,
        'product_id': productId,
        'unit_name': unitName,
        'conversion_factor': conversionFactor,
        'selling_price': sellingPrice,
        'barcode': barcode,
      };
}

class StaffTieredPrice {
  final int? id;
  final int productId;
  final double minQty;
  final double price;

  const StaffTieredPrice({
    this.id,
    required this.productId,
    required this.minQty,
    required this.price,
  });

  factory StaffTieredPrice.fromMap(Map<String, dynamic> m) => StaffTieredPrice(
        id: (m['id'] as num?)?.toInt(),
        productId: (m['product_id'] as num).toInt(),
        minQty: (m['min_qty'] as num?)?.toDouble() ?? 1.0,
        price: (m['price'] as num?)?.toDouble() ?? 0.0,
      );

  Map<String, dynamic> toDbMap() => {
        if (id != null) 'id': id,
        'product_id': productId,
        'min_qty': minQty,
        'price': price,
      };
}

/// Public staff catalog model — NEVER includes cost_price or warehouse buckets.
class StaffProduct {
  final int id;
  final String code;
  final String name;
  final String category;
  final String barcode;
  final bool isService;
  final bool trackStock;
  final String baseUnit;
  final double sellingPrice;
  final double stock;
  final double minStockAlert;
  final bool isActive;
  final String updatedAt;
  final int syncVersion;
  final List<StaffProductUnit> units;
  final List<StaffTieredPrice> tieredPrices;

  const StaffProduct({
    required this.id,
    required this.code,
    required this.name,
    required this.category,
    this.barcode = '',
    this.isService = false,
    this.trackStock = true,
    this.baseUnit = 'Pcs',
    required this.sellingPrice,
    required this.stock,
    this.minStockAlert = 5.0,
    this.isActive = true,
    this.updatedAt = '',
    this.syncVersion = 1,
    this.units = const [],
    this.tieredPrices = const [],
  });

  bool get managesStock => !isService && trackStock;
  bool get isOutOfStock => managesStock && stock <= 0.0001;

  double getPriceForQty(double qty) {
    if (tieredPrices.isEmpty) return sellingPrice;
    final sorted = List<StaffTieredPrice>.from(tieredPrices)
      ..sort((a, b) => b.minQty.compareTo(a.minQty));
    for (final t in sorted) {
      if (qty >= t.minQty) return t.price;
    }
    return sellingPrice;
  }

  factory StaffProduct.fromApiJson(Map<String, dynamic> m) {
    final pid = (m['id'] as num).toInt();
    final rawUnits = (m['units'] as List<dynamic>?) ?? const [];
    final rawTiers = (m['tiered_prices'] as List<dynamic>?) ?? const [];
    return StaffProduct(
      id: pid,
      code: (m['code'] ?? '').toString(),
      name: (m['name'] ?? '').toString(),
      category: (m['category'] ?? 'Umum').toString(),
      barcode: (m['barcode'] ?? '').toString(),
      isService: m['is_service'] == true || m['is_service'] == 1,
      trackStock: m['track_stock'] == null || m['track_stock'] == true || m['track_stock'] == 1,
      baseUnit: (m['base_unit'] ?? 'Pcs').toString(),
      sellingPrice: (m['selling_price'] as num?)?.toDouble() ?? 0.0,
      stock: (m['stock'] as num?)?.toDouble() ?? 0.0,
      minStockAlert: (m['min_stock_alert'] as num?)?.toDouble() ?? 5.0,
      isActive: m['is_active'] == null || m['is_active'] == true || m['is_active'] == 1,
      updatedAt: (m['updated_at'] ?? '').toString(),
      syncVersion: (m['sync_version'] as num?)?.toInt() ?? 1,
      units: rawUnits
          .map((e) => StaffProductUnit.fromMap({...Map<String, dynamic>.from(e as Map), 'product_id': pid}))
          .toList(),
      tieredPrices: rawTiers
          .map((e) => StaffTieredPrice.fromMap({...Map<String, dynamic>.from(e as Map), 'product_id': pid}))
          .toList(),
    );
  }
}

class StaffPromo {
  final int id;
  final String promoCode;
  final String name;
  final String promoType;
  final double minPurchase;
  final double discountValue;
  final int? buyQty;
  final int? getQty;
  final int? targetProductId;
  final String? targetProductName;
  final String targetCategory;
  final String startDate;
  final String endDate;
  final String startTime;
  final String endTime;
  final int? usageQuota;
  final int usedCount;
  final int priority;
  final bool isAutoApply;
  final bool isStackable;
  final bool isActive;

  const StaffPromo({
    required this.id,
    this.promoCode = '',
    required this.name,
    required this.promoType,
    this.minPurchase = 0.0,
    this.discountValue = 0.0,
    this.buyQty,
    this.getQty,
    this.targetProductId,
    this.targetProductName,
    this.targetCategory = '',
    required this.startDate,
    required this.endDate,
    this.startTime = '',
    this.endTime = '',
    this.usageQuota,
    this.usedCount = 0,
    this.priority = 10,
    this.isAutoApply = true,
    this.isStackable = false,
    this.isActive = true,
  });

  String get effectiveCode =>
      promoCode.trim().isNotEmpty ? promoCode.trim() : 'PRM-$id';

  bool get hasQuotaRemaining => usageQuota == null || usedCount < usageQuota!;

  bool get isRunning => isRunningAt();

  bool isRunningAt([DateTime? at]) {
    if (!isActive || !hasQuotaRemaining) return false;
    final start = DateTime.tryParse(startDate);
    final end = DateTime.tryParse(endDate);
    if (start == null || end == null) return false;
    final now = at ?? DateTime.now();
    final startDay = DateTime(start.year, start.month, start.day);
    final endDay = DateTime(end.year, end.month, end.day, 23, 59, 59, 999);
    if (now.isBefore(startDay) || now.isAfter(endDay)) return false;

    final st = _parseTimeMinutes(startTime);
    final et = _parseTimeMinutes(endTime);
    if (st != null && et != null) {
      final cur = now.hour * 60 + now.minute;
      if (st <= et) {
        if (cur < st || cur > et) return false;
      } else {
        if (cur < st && cur > et) return false;
      }
    }
    return true;
  }

  static int? _parseTimeMinutes(String raw) {
    final clean = raw.trim();
    if (clean.isEmpty) return null;
    final parts = clean.split(':');
    if (parts.length != 2) return null;
    final h = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (h == null || m == null || h < 0 || h > 23 || m < 0 || m > 59) return null;
    return h * 60 + m;
  }

  factory StaffPromo.fromMap(Map<String, dynamic> m) => StaffPromo(
        id: (m['id'] as num).toInt(),
        promoCode: (m['promo_code'] ?? '').toString(),
        name: (m['name'] ?? '').toString(),
        promoType: (m['promo_type'] ?? '').toString(),
        minPurchase: (m['min_purchase'] as num?)?.toDouble() ?? 0.0,
        discountValue: (m['discount_value'] as num?)?.toDouble() ?? 0.0,
        buyQty: (m['buy_qty'] as num?)?.toInt(),
        getQty: (m['get_qty'] as num?)?.toInt(),
        targetProductId: (m['target_product_id'] as num?)?.toInt(),
        targetProductName: m['target_product_name']?.toString(),
        targetCategory: (m['target_category'] ?? '').toString(),
        startDate: (m['start_date'] ?? '').toString(),
        endDate: (m['end_date'] ?? '').toString(),
        startTime: (m['start_time'] ?? '').toString(),
        endTime: (m['end_time'] ?? '').toString(),
        usageQuota: (m['usage_quota'] as num?)?.toInt(),
        usedCount: (m['used_count'] as num?)?.toInt() ?? 0,
        priority: (m['priority'] as num?)?.toInt() ?? 10,
        isAutoApply: m['is_auto_apply'] == null || m['is_auto_apply'] == true || m['is_auto_apply'] == 1,
        isStackable: m['is_stackable'] == true || m['is_stackable'] == 1,
        isActive: m['is_active'] == true || m['is_active'] == 1,
      );

  Map<String, dynamic> toDbMap() => {
        'id': id,
        'promo_code': promoCode,
        'name': name,
        'promo_type': promoType,
        'min_purchase': minPurchase,
        'discount_value': discountValue,
        'buy_qty': buyQty,
        'get_qty': getQty,
        'target_product_id': targetProductId,
        'target_product_name': targetProductName,
        'target_category': targetCategory,
        'start_date': startDate,
        'end_date': endDate,
        'start_time': startTime,
        'end_time': endTime,
        'usage_quota': usageQuota,
        'used_count': usedCount,
        'priority': priority,
        'is_auto_apply': isAutoApply ? 1 : 0,
        'is_stackable': isStackable ? 1 : 0,
        'is_active': isActive ? 1 : 0,
      };
}

class StaffCustomer {
  final int id;
  final String name;
  final String phone;
  final String address;
  final int points;
  final double creditBalance;

  const StaffCustomer({
    required this.id,
    required this.name,
    this.phone = '',
    this.address = '',
    this.points = 0,
    this.creditBalance = 0.0,
  });

  bool get isWalkIn => name.trim().toLowerCase() == 'pelanggan umum';

  factory StaffCustomer.fromMap(Map<String, dynamic> m) => StaffCustomer(
        id: (m['id'] as num).toInt(),
        name: (m['name'] ?? '').toString(),
        phone: (m['phone'] ?? '').toString(),
        address: (m['address'] ?? '').toString(),
        points: (m['points'] as num?)?.toInt() ?? 0,
        creditBalance: (m['credit_balance'] as num?)?.toDouble() ?? 0.0,
      );

  Map<String, dynamic> toDbMap() => {
        'id': id,
        'name': name,
        'phone': phone,
        'address': address,
        'points': points,
        'credit_balance': creditBalance,
      };
}

class StaffCashier {
  final int id;
  final String name;
  final String username;
  final String role;
  final String roleLabel;
  final Map<String, bool> permissions;

  const StaffCashier({
    required this.id,
    required this.name,
    this.username = '',
    required this.role,
    this.roleLabel = '',
    this.permissions = const {},
  });

  bool hasPermission(String key) => permissions[key] == true || role == 'owner';

  factory StaffCashier.fromMap(Map<String, dynamic> m) {
    final rawPerms = m['permissions'];
    final parsed = <String, bool>{};
    if (rawPerms is Map) {
      rawPerms.forEach((k, v) => parsed[k.toString()] = v == true);
    }
    return StaffCashier(
      id: (m['id'] as num).toInt(),
      name: (m['name'] ?? '').toString(),
      username: (m['username'] ?? '').toString(),
      role: (m['role'] ?? 'cashier').toString(),
      roleLabel: (m['role_label'] ?? '').toString(),
      permissions: parsed,
    );
  }
}

class StaffShift {
  final int id;
  final int cashierId;
  final String cashierName;
  final String terminalId;
  final int cashRegisterId;
  final String drawerMode;
  final String startTime;
  final double startingCash;
  final String status;

  const StaffShift({
    required this.id,
    required this.cashierId,
    required this.cashierName,
    required this.terminalId,
    required this.cashRegisterId,
    required this.drawerMode,
    required this.startTime,
    required this.startingCash,
    required this.status,
  });

  bool get isOpen => status == 'open';

  factory StaffShift.fromMap(Map<String, dynamic> m) => StaffShift(
        id: (m['id'] as num).toInt(),
        cashierId: (m['cashier_id'] as num).toInt(),
        cashierName: (m['cashier_name'] ?? '').toString(),
        terminalId: (m['terminal_id'] ?? '').toString(),
        cashRegisterId: (m['cash_register_id'] as num?)?.toInt() ?? 1,
        drawerMode: (m['drawer_mode'] ?? 'SHARED_DRAWER').toString(),
        startTime: (m['start_time'] ?? '').toString(),
        startingCash: (m['starting_cash'] as num?)?.toDouble() ?? 0.0,
        status: (m['status'] ?? 'closed').toString(),
      );
}

class StaffCashRegister {
  final int id;
  final String registerCode;
  final String name;
  final bool isShared;
  final bool isAuthorized;
  final StaffShift? openShift;

  const StaffCashRegister({
    required this.id,
    required this.registerCode,
    required this.name,
    required this.isShared,
    required this.isAuthorized,
    this.openShift,
  });

  factory StaffCashRegister.fromMap(Map<String, dynamic> m) => StaffCashRegister(
        id: (m['id'] as num).toInt(),
        registerCode: (m['register_code'] ?? '').toString(),
        name: (m['name'] ?? '').toString(),
        isShared: m['is_shared'] == true || m['is_shared'] == 1,
        isAuthorized: m['is_authorized'] == true,
        openShift: m['open_shift'] is Map
            ? StaffShift.fromMap(Map<String, dynamic>.from(m['open_shift'] as Map))
            : null,
      );
}

class StaffCartItem {
  final int productId;
  final String productCode;
  final String productName;
  final String category;
  final String unitName;
  final double conversionFactor;
  final double qty;
  final double unitPrice;
  final double discount;
  final bool isService;
  final bool isPromoBonus;
  final int? promoId;
  final String promoName;
  final double grossValue;

  const StaffCartItem({
    required this.productId,
    required this.productCode,
    required this.productName,
    this.category = '',
    required this.unitName,
    this.conversionFactor = 1.0,
    required this.qty,
    required this.unitPrice,
    this.discount = 0.0,
    this.isService = false,
    this.isPromoBonus = false,
    this.promoId,
    this.promoName = '',
    this.grossValue = 0.0,
  });

  double get baseStockQty => isService ? 0.0 : qty * conversionFactor;
  double get subtotal =>
      isPromoBonus ? 0.0 : ((qty * unitPrice) - discount).clamp(0.0, double.infinity);

  StaffCartItem copyWith({
    String? category,
    double? qty,
    double? unitPrice,
    double? discount,
    bool? isPromoBonus,
    int? promoId,
    String? promoName,
    double? grossValue,
  }) =>
      StaffCartItem(
        productId: productId,
        productCode: productCode,
        productName: productName,
        category: category ?? this.category,
        unitName: unitName,
        conversionFactor: conversionFactor,
        qty: qty ?? this.qty,
        unitPrice: unitPrice ?? this.unitPrice,
        discount: discount ?? this.discount,
        isService: isService,
        isPromoBonus: isPromoBonus ?? this.isPromoBonus,
        promoId: promoId ?? this.promoId,
        promoName: promoName ?? this.promoName,
        grossValue: grossValue ?? this.grossValue,
      );

  Map<String, dynamic> toCheckoutItemPayload() => {
        'product_id': productId,
        'unit_name': unitName,
        'conversion_factor': conversionFactor,
        'qty': qty,
        'item_discount': discount,
      };
}

class StaffHeldOrder {
  final String holdUuid;
  final int? customerId;
  final String customerName;
  final String customerPhone;
  final double manualDiscount;
  final String note;
  final String heldAt;
  final List<StaffCartItem> items;

  const StaffHeldOrder({
    required this.holdUuid,
    this.customerId,
    required this.customerName,
    this.customerPhone = '',
    this.manualDiscount = 0.0,
    this.note = '',
    required this.heldAt,
    required this.items,
  });
}

class StaffReceiptItem {
  final String productName;
  final String unitName;
  final double qty;
  final double unitPrice;
  final double discount;
  final double subtotal;
  final bool isPromoBonus;
  final int? promoId;
  final String promoName;
  final double grossValue;

  const StaffReceiptItem({
    required this.productName,
    required this.unitName,
    required this.qty,
    required this.unitPrice,
    required this.discount,
    required this.subtotal,
    this.isPromoBonus = false,
    this.promoId,
    this.promoName = '',
    this.grossValue = 0.0,
  });

  factory StaffReceiptItem.fromMap(Map<String, dynamic> m) {
    final qty = (m['qty'] as num?)?.toDouble() ?? 1.0;
    final unitPrice = (m['unit_price'] as num?)?.toDouble() ?? 0.0;
    final isBonus = m['is_promo_bonus'] == true || m['is_promo_bonus'] == 1;
    final grossVal = (m['gross_value'] as num?)?.toDouble() ?? (qty * unitPrice);
    return StaffReceiptItem(
      productName: (m['product_name'] ?? '').toString(),
      unitName: (m['unit_name'] ?? 'Pcs').toString(),
      qty: qty,
      unitPrice: isBonus ? 0.0 : unitPrice,
      discount: (m['discount'] as num?)?.toDouble() ?? 0.0,
      subtotal: isBonus ? 0.0 : ((m['subtotal'] as num?)?.toDouble() ?? 0.0),
      isPromoBonus: isBonus,
      promoId: (m['promo_id'] as num?)?.toInt(),
      promoName: (m['promo_name'] ?? '').toString(),
      grossValue: grossVal,
    );
  }
}

class StaffReceipt {
  final int id;
  final String invoiceNumber;
  final String date;
  final int cashierId;
  final String cashierName;
  final String terminalId;
  final int cashRegisterId;
  final int? shiftId;
  final String customerName;
  final double subtotal;
  final double discountTotal;
  final double taxAmount;
  final String promoName;
  final double promoFreeValue;
  final List<Map<String, dynamic>> promoSnapshots;
  final double grandTotal;
  final String paymentMethod;
  final double creditUsed;
  final double amountPaid;
  final double changeAmount;
  final String qrCodePayload;
  final List<StaffReceiptItem> items;
  final Map<String, dynamic>? rawJsonMap;

  const StaffReceipt({
    required this.id,
    required this.invoiceNumber,
    required this.date,
    required this.cashierId,
    required this.cashierName,
    required this.terminalId,
    required this.cashRegisterId,
    this.shiftId,
    required this.customerName,
    required this.subtotal,
    required this.discountTotal,
    required this.taxAmount,
    required this.promoName,
    this.promoFreeValue = 0.0,
    this.promoSnapshots = const [],
    required this.grandTotal,
    required this.paymentMethod,
    required this.creditUsed,
    required this.amountPaid,
    required this.changeAmount,
    required this.qrCodePayload,
    required this.items,
    this.rawJsonMap,
  });

  factory StaffReceipt.fromApiJson(Map<String, dynamic> m) {
    final rawItems = (m['items'] as List<dynamic>?) ?? const [];
    final rawSnaps = m['promo_snapshot'];
    List<Map<String, dynamic>> snaps = const [];
    if (rawSnaps is List) {
      snaps = rawSnaps
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    } else if (rawSnaps is String && rawSnaps.trim().isNotEmpty) {
      try {
        final parsed = jsonDecode(rawSnaps);
        if (parsed is List) {
          snaps = parsed
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
        }
      } catch (_) {}
    }

    return StaffReceipt(
      id: (m['id'] as num?)?.toInt() ?? 0,
      invoiceNumber: (m['invoice_number'] ?? '').toString(),
      date: (m['date'] ?? '').toString(),
      cashierId: (m['cashier_id'] as num?)?.toInt() ?? 0,
      cashierName: (m['cashier_name'] ?? '').toString(),
      terminalId: (m['terminal_id'] ?? '').toString(),
      cashRegisterId: (m['cash_register_id'] as num?)?.toInt() ?? 1,
      shiftId: (m['shift_id'] as num?)?.toInt(),
      customerName: (m['customer_name'] ?? 'Pelanggan Umum').toString(),
      subtotal: (m['subtotal'] as num?)?.toDouble() ?? 0.0,
      discountTotal: (m['discount_total'] as num?)?.toDouble() ?? 0.0,
      taxAmount: (m['tax_amount'] as num?)?.toDouble() ?? 0.0,
      promoName: (m['promo_name'] ?? '').toString(),
      promoFreeValue: (m['promo_free_value'] as num?)?.toDouble() ?? 0.0,
      promoSnapshots: snaps,
      grandTotal: (m['grand_total'] as num?)?.toDouble() ?? 0.0,
      paymentMethod: (m['payment_method'] ?? 'tunai').toString(),
      creditUsed: (m['credit_used'] as num?)?.toDouble() ?? 0.0,
      amountPaid: (m['amount_paid'] as num?)?.toDouble() ?? 0.0,
      changeAmount: (m['change_amount'] as num?)?.toDouble() ?? 0.0,
      qrCodePayload: (m['qr_code_payload'] ?? '').toString(),
      items: rawItems
          .map((e) => StaffReceiptItem.fromMap(Map<String, dynamic>.from(e as Map)))
          .toList(),
      rawJsonMap: m,
    );
  }
  int? get accountabilitySessionId =>
      (rawJsonMap?['accountability_session_id'] as num?)?.toInt();

  double get cashAmount =>
      (rawJsonMap?['cash_amount'] as num?)?.toDouble() ??
      (paymentMethod == 'tunai'
          ? (grandTotal - creditUsed).clamp(0.0, double.infinity)
          : 0.0);

  double get qrisAmount =>
      (rawJsonMap?['qris_amount'] as num?)?.toDouble() ??
      (paymentMethod == 'qris'
          ? (grandTotal - creditUsed).clamp(0.0, double.infinity)
          : 0.0);

  double get transferAmount =>
      (rawJsonMap?['transfer_amount'] as num?)?.toDouble() ??
      (paymentMethod == 'transfer'
          ? (grandTotal - creditUsed).clamp(0.0, double.infinity)
          : 0.0);

  double get kasbonAmount =>
      (rawJsonMap?['kasbon_amount'] as num?)?.toDouble() ??
      (paymentMethod == 'kasbon'
          ? (grandTotal - creditUsed).clamp(0.0, double.infinity)
          : 0.0);

  List<Map<String, dynamic>> get paymentBreakdown {
    final raw = rawJsonMap?['payment_breakdown'];
    if (raw is List) {
      return raw
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    }
    return const [];
  }

}

class StaffPrintJob {
  final String jobUuid;
  final String invoiceNumber;
  final String status;
  final bool drawerOpened;
  final bool drawerPulseSent;
  final String errorMessage;

  const StaffPrintJob({
    required this.jobUuid,
    required this.invoiceNumber,
    required this.status,
    required this.drawerOpened,
    required this.drawerPulseSent,
    this.errorMessage = '',
  });

  factory StaffPrintJob.fromMap(Map<String, dynamic> m) => StaffPrintJob(
        jobUuid: (m['job_uuid'] ?? m['job_id'] ?? '').toString(),
        invoiceNumber: (m['invoice_number'] ?? '').toString(),
        status: (m['status'] ?? 'queued').toString(),
        drawerOpened: m['drawer_opened'] == true || m['drawer_opened'] == 1,
        drawerPulseSent: m['drawer_pulse_sent'] == true || m['drawer_pulse_sent'] == 1,
        errorMessage: (m['error_message'] ?? '').toString(),
      );
}

class PendingCheckoutIntent {
  final String idempotencyKey;
  final String requestJson;
  final double expectedGrandTotal;
  final String status; // 'sending' | 'uncertain_reconciling' | 'failed'
  final String createdAt;

  const PendingCheckoutIntent({
    required this.idempotencyKey,
    required this.requestJson,
    required this.expectedGrandTotal,
    required this.status,
    required this.createdAt,
  });

  Map<String, dynamic> get parsedRequest =>
      jsonDecode(requestJson) as Map<String, dynamic>;
}
class StaffStorageContainerType {
  static const String waistBag = 'waist_bag';
  static const String wallet = 'wallet';
  static const String moneyBag = 'money_bag';
  static const String cashBox = 'cash_box';
  static const String physicalDrawer = 'physical_drawer';
  static const String sharedStorage = 'shared_storage';
  static const String other = 'other';

  static const List<String> all = [
    waistBag,
    wallet,
    moneyBag,
    cashBox,
    physicalDrawer,
    sharedStorage,
    other,
  ];

  static String normalize(String? raw) {
    final clean = (raw ?? '').trim().toLowerCase();
    return all.contains(clean) ? clean : cashBox;
  }

  static String label(String? raw) {
    switch (normalize(raw)) {
      case waistBag:
        return 'Tas Pinggang';
      case wallet:
        return 'Dompet Kasir';
      case moneyBag:
        return 'Tas Penyimpanan Uang';
      case physicalDrawer:
        return 'Laci Kasir Fisik';
      case sharedStorage:
        return 'Penyimpanan Bersama';
      case other:
        return 'Wadah Lainnya';
      case cashBox:
      default:
        return 'Cash Box';
    }
  }
}

class StaffAccountabilitySession {
  final int id;
  final String sessionCode;
  final int cashierId;
  final String cashierName;
  final String terminalId;
  final int? shiftId;
  final int? cashRegisterId;
  final String branchName;
  final String storageType;
  final String storageLabel;
  final DateTime openedAt;
  final DateTime? closedAt;
  final String sessionState;
  final double openingCash;
  final double cashSalesNet;
  final double otherCashIn;
  final double adminCashTopup;
  final double nonCashSalesTotal;
  final double cashRefunds;
  final double approvedCashExpenses;
  final double unverifiedCashExpenses;
  final double recognizedExpectedCash;
  final double provisionalExpectedAfterUnverified;
  final double remainingRecognizedToDeposit;
  final double provisionalRemainingAfterUnverified;
  final double? cashierCountedCash;
  final double cashierReportedDeposit;
  final double adminVerifiedDeposit;
  final double recognizedDifference;
  final String depositStatus;
  final String discrepancyStatus;
  final String settlementStatus;
  final String notes;
  final DateTime updatedAt;

  const StaffAccountabilitySession({
    required this.id,
    required this.sessionCode,
    required this.cashierId,
    required this.cashierName,
    required this.terminalId,
    this.shiftId,
    this.cashRegisterId,
    this.branchName = 'Cabang Utama',
    this.storageType = StaffStorageContainerType.cashBox,
    this.storageLabel = 'Cash Box',
    required this.openedAt,
    this.closedAt,
    this.sessionState = 'open',
    this.openingCash = 0.0,
    this.cashSalesNet = 0.0,
    this.otherCashIn = 0.0,
    this.adminCashTopup = 0.0,
    this.nonCashSalesTotal = 0.0,
    this.cashRefunds = 0.0,
    this.approvedCashExpenses = 0.0,
    this.unverifiedCashExpenses = 0.0,
    this.recognizedExpectedCash = 0.0,
    this.provisionalExpectedAfterUnverified = 0.0,
    this.remainingRecognizedToDeposit = 0.0,
    this.provisionalRemainingAfterUnverified = 0.0,
    this.cashierCountedCash,
    this.cashierReportedDeposit = 0.0,
    this.adminVerifiedDeposit = 0.0,
    this.recognizedDifference = 0.0,
    this.depositStatus = 'unsubmitted',
    this.discrepancyStatus = 'none',
    this.settlementStatus = 'unsettled',
    this.notes = '',
    required this.updatedAt,
  });

  bool get isOpen => sessionState == 'open';
  String get storageTypeLabel => StaffStorageContainerType.label(storageType);

  String get depositStatusLabel {
    switch (depositStatus) {
      case 'partial':
        return 'Disetor Sebagian';
      case 'pending_admin':
        return 'Menunggu Konfirmasi Admin';
      case 'accepted':
        return 'Diterima Admin';
      case 'needs_review':
        return 'Perlu Pemeriksaan';
      case 'unsubmitted':
      default:
        return 'Belum Disetor';
    }
  }

  String get discrepancyStatusLabel {
    switch (discrepancyStatus) {
      case 'shortage':
        return 'Kekurangan';
      case 'surplus':
        return 'Kelebihan';
      case 'under_investigation':
        return 'Dalam Pemeriksaan';
      case 'none':
      default:
        return 'Tidak Ada Selisih';
    }
  }

  String get settlementStatusLabel {
    if (discrepancyStatus == 'none' && settlementStatus == 'settled') {
      return 'Sesuai / Tidak Ada Kewajiban';
    }
    switch (settlementStatus) {
      case 'partial_paid':
        return 'Dibayar Sebagian';
      case 'settled':
        return 'Lunas';
      case 'adjusted_by_admin':
        return 'Penyesuaian Admin';
      case 'unsettled':
      default:
        return 'Belum Diselesaikan';
    }
  }

  factory StaffAccountabilitySession.fromJson(Map<String, dynamic> j) {
    final recExp = (j['recognized_expected_cash'] as num?)?.toDouble() ?? 0.0;
    final unver = (j['unverified_cash_expenses'] as num?)?.toDouble() ?? 0.0;
    final admDep = (j['admin_verified_deposit'] as num?)?.toDouble() ?? 0.0;
    final remRec = (j['remaining_recognized_to_deposit'] as num?)?.toDouble() ??
        (recExp - admDep).clamp(0.0, double.infinity);
    return StaffAccountabilitySession(
      id: (j['id'] as num?)?.toInt() ?? 0,
      sessionCode: (j['session_code'] ?? '').toString(),
      cashierId: (j['cashier_id'] as num?)?.toInt() ?? 0,
      cashierName: (j['cashier_name'] ?? 'Kasir').toString(),
      terminalId: (j['terminal_id'] ?? '').toString(),
      shiftId: (j['shift_id'] as num?)?.toInt(),
      cashRegisterId: (j['cash_register_id'] as num?)?.toInt(),
      branchName: (j['branch_name'] ?? 'Cabang Utama').toString(),
      storageType: (j['storage_type'] ?? StaffStorageContainerType.cashBox).toString(),
      storageLabel: (j['storage_label'] ?? 'Cash Box').toString(),
      openedAt: DateTime.tryParse((j['opened_at'] ?? '').toString()) ?? DateTime.now(),
      closedAt: j['closed_at'] != null ? DateTime.tryParse(j['closed_at'].toString()) : null,
      sessionState: (j['session_state'] ?? 'open').toString(),
      openingCash: (j['opening_cash'] as num?)?.toDouble() ?? 0.0,
      cashSalesNet: (j['cash_sales_net'] as num?)?.toDouble() ?? 0.0,
      otherCashIn: (j['other_cash_in'] as num?)?.toDouble() ?? 0.0,
      adminCashTopup: (j['admin_cash_topup'] as num?)?.toDouble() ?? 0.0,
      nonCashSalesTotal: (j['non_cash_sales_total'] as num?)?.toDouble() ?? 0.0,
      cashRefunds: (j['cash_refunds'] as num?)?.toDouble() ?? 0.0,
      approvedCashExpenses: (j['approved_cash_expenses'] as num?)?.toDouble() ?? 0.0,
      unverifiedCashExpenses: unver,
      recognizedExpectedCash: recExp,
      provisionalExpectedAfterUnverified:
          (j['provisional_expected_after_unverified'] as num?)?.toDouble() ??
              (recExp - unver),
      remainingRecognizedToDeposit: remRec,
      provisionalRemainingAfterUnverified:
          (j['provisional_remaining_after_unverified'] as num?)?.toDouble() ??
              (remRec - unver),
      cashierCountedCash: (j['cashier_counted_cash'] as num?)?.toDouble(),
      cashierReportedDeposit: (j['cashier_reported_deposit'] as num?)?.toDouble() ?? 0.0,
      adminVerifiedDeposit: admDep,
      recognizedDifference: (j['recognized_difference'] as num?)?.toDouble() ?? 0.0,
      depositStatus: (j['deposit_status'] ?? 'unsubmitted').toString(),
      discrepancyStatus: (j['discrepancy_status'] ?? 'none').toString(),
      settlementStatus: (j['settlement_status'] ?? 'unsettled').toString(),
      notes: (j['notes'] ?? '').toString(),
      updatedAt: DateTime.tryParse((j['updated_at'] ?? '').toString()) ?? DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'session_code': sessionCode,
        'cashier_id': cashierId,
        'cashier_name': cashierName,
        'terminal_id': terminalId,
        'shift_id': shiftId,
        'cash_register_id': cashRegisterId,
        'branch_name': branchName,
        'storage_type': storageType,
        'storage_label': storageLabel,
        'opened_at': openedAt.toIso8601String(),
        'closed_at': closedAt?.toIso8601String(),
        'session_state': sessionState,
        'opening_cash': openingCash,
        'cash_sales_net': cashSalesNet,
        'other_cash_in': otherCashIn,
        'admin_cash_topup': adminCashTopup,
        'non_cash_sales_total': nonCashSalesTotal,
        'cash_refunds': cashRefunds,
        'approved_cash_expenses': approvedCashExpenses,
        'unverified_cash_expenses': unverifiedCashExpenses,
        'recognized_expected_cash': recognizedExpectedCash,
        'provisional_expected_after_unverified': provisionalExpectedAfterUnverified,
        'remaining_recognized_to_deposit': remainingRecognizedToDeposit,
        'provisional_remaining_after_unverified': provisionalRemainingAfterUnverified,
        'cashier_counted_cash': cashierCountedCash,
        'cashier_reported_deposit': cashierReportedDeposit,
        'admin_verified_deposit': adminVerifiedDeposit,
        'recognized_difference': recognizedDifference,
        'deposit_status': depositStatus,
        'discrepancy_status': discrepancyStatus,
        'settlement_status': settlementStatus,
        'notes': notes,
        'updated_at': updatedAt.toIso8601String(),
      };
}

class StaffDepositRecord {
  final int id;
  final String depositCode;
  final int accountabilitySessionId;
  final int cashierId;
  final String cashierName;
  final int? shiftId;
  final String terminalId;
  final String depositStage;
  final double reportedAmount;
  final double? verifiedAmount;
  final DateTime reportedAt;
  final DateTime? verifiedAt;
  final int? receivedByAdminId;
  final String receivedByAdminName;
  final String storageLocation;
  final String custodyHolderName;
  final String cashierNote;
  final String adminNote;
  final String evidencePhotoUuid;
  final String evidenceHash;
  final String verificationStatus;
  final DateTime createdAt;

  const StaffDepositRecord({
    required this.id,
    required this.depositCode,
    required this.accountabilitySessionId,
    required this.cashierId,
    required this.cashierName,
    this.shiftId,
    this.terminalId = '',
    this.depositStage = 'closing',
    required this.reportedAmount,
    this.verifiedAmount,
    required this.reportedAt,
    this.verifiedAt,
    this.receivedByAdminId,
    this.receivedByAdminName = '',
    this.storageLocation = '',
    this.custodyHolderName = '',
    this.cashierNote = '',
    this.adminNote = '',
    this.evidencePhotoUuid = '',
    this.evidenceHash = '',
    this.verificationStatus = 'pending_admin',
    required this.createdAt,
  });

  bool get isConfirmed => verificationStatus == 'confirmed';
  bool get isPending => verificationStatus == 'pending_admin';

  String get stageLabel {
    switch (depositStage) {
      case 'partial_mid_shift':
        return 'Setoran Bertahap';
      case 'follow_up':
        return 'Setoran Susulan';
      case 'closing':
      default:
        return 'Setoran Penutup';
    }
  }

  String get statusLabel {
    switch (verificationStatus) {
      case 'confirmed':
        return 'Diterima Admin';
      case 'needs_review':
        return 'Perlu Pemeriksaan';
      case 'rejected':
        return 'Ditolak Admin';
      case 'pending_admin':
      default:
        return 'Menunggu Konfirmasi Admin';
    }
  }

  factory StaffDepositRecord.fromJson(Map<String, dynamic> j) => StaffDepositRecord(
        id: (j['id'] as num?)?.toInt() ?? 0,
        depositCode: (j['deposit_code'] ?? '').toString(),
        accountabilitySessionId: (j['accountability_session_id'] as num?)?.toInt() ?? 0,
        cashierId: (j['cashier_id'] as num?)?.toInt() ?? 0,
        cashierName: (j['cashier_name'] ?? 'Kasir').toString(),
        shiftId: (j['shift_id'] as num?)?.toInt(),
        terminalId: (j['terminal_id'] ?? '').toString(),
        depositStage: (j['deposit_stage'] ?? 'closing').toString(),
        reportedAmount: (j['reported_amount'] as num?)?.toDouble() ?? 0.0,
        verifiedAmount: (j['verified_amount'] as num?)?.toDouble(),
        reportedAt: DateTime.tryParse((j['reported_at'] ?? '').toString()) ?? DateTime.now(),
        verifiedAt: j['verified_at'] != null ? DateTime.tryParse(j['verified_at'].toString()) : null,
        receivedByAdminId: (j['received_by_admin_id'] as num?)?.toInt(),
        receivedByAdminName: (j['received_by_admin_name'] ?? '').toString(),
        storageLocation: (j['storage_location'] ?? '').toString(),
        custodyHolderName: (j['custody_holder_name'] ?? '').toString(),
        cashierNote: (j['cashier_note'] ?? '').toString(),
        adminNote: (j['admin_note'] ?? '').toString(),
        evidencePhotoUuid: (j['evidence_photo_uuid'] ?? '').toString(),
        evidenceHash: (j['evidence_hash'] ?? '').toString(),
        verificationStatus: (j['verification_status'] ?? 'pending_admin').toString(),
        createdAt: DateTime.tryParse((j['created_at'] ?? '').toString()) ?? DateTime.now(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'deposit_code': depositCode,
        'accountability_session_id': accountabilitySessionId,
        'cashier_id': cashierId,
        'cashier_name': cashierName,
        'shift_id': shiftId,
        'terminal_id': terminalId,
        'deposit_stage': depositStage,
        'reported_amount': reportedAmount,
        'verified_amount': verifiedAmount,
        'reported_at': reportedAt.toIso8601String(),
        'verified_at': verifiedAt?.toIso8601String(),
        'received_by_admin_id': receivedByAdminId,
        'received_by_admin_name': receivedByAdminName,
        'storage_location': storageLocation,
        'custody_holder_name': custodyHolderName,
        'cashier_note': cashierNote,
        'admin_note': adminNote,
        'evidence_photo_uuid': evidencePhotoUuid,
        'evidence_hash': evidenceHash,
        'verification_status': verificationStatus,
        'created_at': createdAt.toIso8601String(),
      };
}

class StaffExpenseRecord {
  final int id;
  final int? accountabilitySessionId;
  final String category;
  final double amount;
  final String approvalStatus;
  final String approvedByName;
  final String rejectionReason;
  final String evidencePhotoUuid;
  final String evidenceHash;
  final String note;
  final DateTime date;

  const StaffExpenseRecord({
    required this.id,
    this.accountabilitySessionId,
    required this.category,
    required this.amount,
    this.approvalStatus = 'pending_admin',
    this.approvedByName = '',
    this.rejectionReason = '',
    this.evidencePhotoUuid = '',
    this.evidenceHash = '',
    this.note = '',
    required this.date,
  });

  bool get isApproved => approvalStatus == 'approved';
  bool get isPending => approvalStatus == 'pending_admin';
  bool get isRejected => approvalStatus == 'rejected';

  String get statusLabel {
    switch (approvalStatus) {
      case 'approved':
        return 'Disetujui Admin';
      case 'rejected':
        return 'Ditolak Admin';
      case 'legacy_pre_v9':
        return 'Historis Pra-v9';
      case 'pending_admin':
      default:
        return 'Menunggu Verifikasi Admin';
    }
  }

  factory StaffExpenseRecord.fromJson(Map<String, dynamic> j) => StaffExpenseRecord(
        id: (j['id'] as num?)?.toInt() ?? 0,
        accountabilitySessionId: (j['accountability_session_id'] as num?)?.toInt(),
        category: (j['category'] ?? 'Operasional Lainnya').toString(),
        amount: (j['amount'] as num?)?.toDouble() ?? 0.0,
        approvalStatus: (j['approval_status'] ?? 'pending_admin').toString(),
        approvedByName: (j['approved_by_name'] ?? '').toString(),
        rejectionReason: (j['rejection_reason'] ?? '').toString(),
        evidencePhotoUuid: (j['evidence_photo_uuid'] ?? '').toString(),
        evidenceHash: (j['evidence_hash'] ?? '').toString(),
        note: (j['note'] ?? '').toString(),
        date: DateTime.tryParse((j['date'] ?? '').toString()) ?? DateTime.now(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'accountability_session_id': accountabilitySessionId,
        'category': category,
        'amount': amount,
        'approval_status': approvalStatus,
        'approved_by_name': approvedByName,
        'rejection_reason': rejectionReason,
        'evidence_photo_uuid': evidencePhotoUuid,
        'evidence_hash': evidenceHash,
        'note': note,
        'date': date.toIso8601String(),
      };
}

class StaffDiscrepancyCase {
  final int id;
  final String caseCode;
  final int accountabilitySessionId;
  final int cashierId;
  final String cashierName;
  final String discrepancyType;
  final String discrepancyStatus;
  final String settlementStatus;
  final String liabilityDecision;
  final bool liabilityConfirmed;
  final double initialDiscrepancyAmount;
  final double recognizedLiabilityAmount;
  final double paidAmount;
  final double adjustedAmount;
  final double remainingObligation;
  final String investigationCategory;
  final String investigationNote;
  final String investigatedByName;
  final DateTime? investigatedAt;
  final String adjustmentReason;
  final String adjustedByName;
  final DateTime? adjustedAt;
  final String evidencePhotoUuid;
  final String evidenceHash;
  final DateTime createdAt;
  final DateTime updatedAt;

  const StaffDiscrepancyCase({
    required this.id,
    required this.caseCode,
    required this.accountabilitySessionId,
    required this.cashierId,
    required this.cashierName,
    required this.discrepancyType,
    this.discrepancyStatus = 'under_investigation',
    this.settlementStatus = 'unsettled',
    this.liabilityDecision = 'pending_review',
    this.liabilityConfirmed = false,
    required this.initialDiscrepancyAmount,
    this.recognizedLiabilityAmount = 0.0,
    this.paidAmount = 0.0,
    this.adjustedAmount = 0.0,
    this.remainingObligation = 0.0,
    this.investigationCategory = '',
    this.investigationNote = '',
    this.investigatedByName = '',
    this.investigatedAt,
    this.adjustmentReason = '',
    this.adjustedByName = '',
    this.adjustedAt,
    this.evidencePhotoUuid = '',
    this.evidenceHash = '',
    required this.createdAt,
    required this.updatedAt,
  });

  bool get isPendingInvestigation => liabilityDecision == 'pending_review';
  bool get canSubmitRepayment => liabilityConfirmed && remainingObligation > 0.009;

  String get liabilityDecisionLabel {
    switch (liabilityDecision) {
      case 'cashier_liability':
        return 'Ditetapkan sebagai Kewajiban Kasir';
      case 'store_adjustment':
        return 'Penyesuaian Toko Disetujui Admin';
      case 'surplus_verified':
        return 'Kelebihan Kas Terverifikasi';
      case 'dismissed_system_cause':
        return 'Ditutup (Penyebab Sistem/Administrasi)';
      case 'pending_review':
      default:
        return 'Belum Diputuskan (Dalam Pemeriksaan)';
    }
  }

  String get settlementStatusLabel {
    switch (settlementStatus) {
      case 'partial_paid':
        return 'Dibayar Sebagian';
      case 'settled':
        return 'Lunas';
      case 'adjusted_by_admin':
        return 'Penyesuaian Admin';
      case 'unsettled':
      default:
        return 'Belum Diselesaikan';
    }
  }

  factory StaffDiscrepancyCase.fromJson(Map<String, dynamic> j) {
    final confirmed =
        j['liability_confirmed'] == true || (j['liability_confirmed'] is num && (j['liability_confirmed'] as num).toInt() == 1);
    return StaffDiscrepancyCase(
      id: (j['id'] as num?)?.toInt() ?? 0,
      caseCode: (j['case_code'] ?? '').toString(),
      accountabilitySessionId: (j['accountability_session_id'] as num?)?.toInt() ?? 0,
      cashierId: (j['cashier_id'] as num?)?.toInt() ?? 0,
      cashierName: (j['cashier_name'] ?? 'Kasir').toString(),
      discrepancyType: (j['discrepancy_type'] ?? 'shortage').toString(),
      discrepancyStatus: (j['discrepancy_status'] ?? 'under_investigation').toString(),
      settlementStatus: (j['settlement_status'] ?? 'unsettled').toString(),
      liabilityDecision: (j['liability_decision'] ?? 'pending_review').toString(),
      liabilityConfirmed: confirmed,
      initialDiscrepancyAmount: (j['initial_discrepancy_amount'] as num?)?.toDouble() ?? 0.0,
      recognizedLiabilityAmount: (j['recognized_liability_amount'] as num?)?.toDouble() ?? 0.0,
      paidAmount: (j['paid_amount'] as num?)?.toDouble() ?? 0.0,
      adjustedAmount: (j['adjusted_amount'] as num?)?.toDouble() ?? 0.0,
      remainingObligation: (j['remaining_obligation'] as num?)?.toDouble() ?? 0.0,
      investigationCategory: (j['investigation_category'] ?? '').toString(),
      investigationNote: (j['investigation_note'] ?? '').toString(),
      investigatedByName: (j['investigated_by_name'] ?? '').toString(),
      investigatedAt:
          j['investigated_at'] != null ? DateTime.tryParse(j['investigated_at'].toString()) : null,
      adjustmentReason: (j['adjustment_reason'] ?? '').toString(),
      adjustedByName: (j['adjusted_by_name'] ?? '').toString(),
      adjustedAt:
          j['adjusted_at'] != null ? DateTime.tryParse(j['adjusted_at'].toString()) : null,
      evidencePhotoUuid: (j['evidence_photo_uuid'] ?? '').toString(),
      evidenceHash: (j['evidence_hash'] ?? '').toString(),
      createdAt: DateTime.tryParse((j['created_at'] ?? '').toString()) ?? DateTime.now(),
      updatedAt: DateTime.tryParse((j['updated_at'] ?? '').toString()) ?? DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'case_code': caseCode,
        'accountability_session_id': accountabilitySessionId,
        'cashier_id': cashierId,
        'cashier_name': cashierName,
        'discrepancy_type': discrepancyType,
        'discrepancy_status': discrepancyStatus,
        'settlement_status': settlementStatus,
        'liability_decision': liabilityDecision,
        'liability_confirmed': liabilityConfirmed,
        'initial_discrepancy_amount': initialDiscrepancyAmount,
        'recognized_liability_amount': recognizedLiabilityAmount,
        'paid_amount': paidAmount,
        'adjusted_amount': adjustedAmount,
        'remaining_obligation': remainingObligation,
        'investigation_category': investigationCategory,
        'investigation_note': investigationNote,
        'investigated_by_name': investigatedByName,
        'investigated_at': investigatedAt?.toIso8601String(),
        'adjustment_reason': adjustmentReason,
        'adjusted_by_name': adjustedByName,
        'adjusted_at': adjustedAt?.toIso8601String(),
        'evidence_photo_uuid': evidencePhotoUuid,
        'evidence_hash': evidenceHash,
        'created_at': createdAt.toIso8601String(),
        'updated_at': updatedAt.toIso8601String(),
      };
}

class StaffShortagePaymentRecord {
  final int id;
  final String paymentCode;
  final int discrepancyCaseId;
  final int accountabilitySessionId;
  final int cashierId;
  final String cashierName;
  final double amount;
  final String paymentMethod;
  final String submittedByName;
  final DateTime submittedAt;
  final String confirmationStatus;
  final String confirmedByAdminName;
  final DateTime? confirmedAt;
  final String evidencePhotoUuid;
  final String evidenceHash;
  final String note;

  const StaffShortagePaymentRecord({
    required this.id,
    required this.paymentCode,
    required this.discrepancyCaseId,
    required this.accountabilitySessionId,
    required this.cashierId,
    required this.cashierName,
    required this.amount,
    this.paymentMethod = 'tunai',
    this.submittedByName = '',
    required this.submittedAt,
    this.confirmationStatus = 'pending_admin',
    this.confirmedByAdminName = '',
    this.confirmedAt,
    this.evidencePhotoUuid = '',
    this.evidenceHash = '',
    this.note = '',
  });

  bool get isConfirmed => confirmationStatus == 'confirmed';
  bool get isPending => confirmationStatus == 'pending_admin';

  factory StaffShortagePaymentRecord.fromJson(Map<String, dynamic> j) => StaffShortagePaymentRecord(
        id: (j['id'] as num?)?.toInt() ?? 0,
        paymentCode: (j['payment_code'] ?? '').toString(),
        discrepancyCaseId: (j['discrepancy_case_id'] as num?)?.toInt() ?? 0,
        accountabilitySessionId: (j['accountability_session_id'] as num?)?.toInt() ?? 0,
        cashierId: (j['cashier_id'] as num?)?.toInt() ?? 0,
        cashierName: (j['cashier_name'] ?? 'Kasir').toString(),
        amount: (j['amount'] as num?)?.toDouble() ?? 0.0,
        paymentMethod: (j['payment_method'] ?? 'tunai').toString(),
        submittedByName: (j['submitted_by_name'] ?? '').toString(),
        submittedAt: DateTime.tryParse((j['submitted_at'] ?? '').toString()) ?? DateTime.now(),
        confirmationStatus: (j['confirmation_status'] ?? 'pending_admin').toString(),
        confirmedByAdminName: (j['confirmed_by_admin_name'] ?? '').toString(),
        confirmedAt:
            j['confirmed_at'] != null ? DateTime.tryParse(j['confirmed_at'].toString()) : null,
        evidencePhotoUuid: (j['evidence_photo_uuid'] ?? '').toString(),
        evidenceHash: (j['evidence_hash'] ?? '').toString(),
        note: (j['note'] ?? '').toString(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'payment_code': paymentCode,
        'discrepancy_case_id': discrepancyCaseId,
        'accountability_session_id': accountabilitySessionId,
        'cashier_id': cashierId,
        'cashier_name': cashierName,
        'amount': amount,
        'payment_method': paymentMethod,
        'submitted_by_name': submittedByName,
        'submitted_at': submittedAt.toIso8601String(),
        'confirmation_status': confirmationStatus,
        'confirmed_by_admin_name': confirmedByAdminName,
        'confirmed_at': confirmedAt?.toIso8601String(),
        'evidence_photo_uuid': evidencePhotoUuid,
        'evidence_hash': evidenceHash,
        'note': note,
      };
}

class StaffAccountabilitySummary {
  final int cashierId;
  final String cashierName;
  final StaffAccountabilitySession? openSession;
  final List<StaffAccountabilitySession> sessions;
  final List<StaffDepositRecord> deposits;
  final List<StaffExpenseRecord> expenses;
  final List<StaffDiscrepancyCase> discrepancies;
  final List<StaffShortagePaymentRecord> shortagePayments;
  final double totalConfirmedObligation;
  final double totalUnderInvestigation;

  const StaffAccountabilitySummary({
    required this.cashierId,
    required this.cashierName,
    this.openSession,
    this.sessions = const [],
    this.deposits = const [],
    this.expenses = const [],
    this.discrepancies = const [],
    this.shortagePayments = const [],
    this.totalConfirmedObligation = 0.0,
    this.totalUnderInvestigation = 0.0,
  });

  factory StaffAccountabilitySummary.fromJson(Map<String, dynamic> j) {
    final openRaw = j['open_session'];
    return StaffAccountabilitySummary(
      cashierId: (j['cashier_id'] as num?)?.toInt() ?? 0,
      cashierName: (j['cashier_name'] ?? '').toString(),
      openSession: openRaw is Map
          ? StaffAccountabilitySession.fromJson(Map<String, dynamic>.from(openRaw))
          : null,
      sessions: (j['sessions'] is List ? j['sessions'] as List : const [])
          .whereType<Map>()
          .map((e) => StaffAccountabilitySession.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      deposits: (j['deposits'] is List ? j['deposits'] as List : const [])
          .whereType<Map>()
          .map((e) => StaffDepositRecord.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      expenses: (j['expenses'] is List ? j['expenses'] as List : const [])
          .whereType<Map>()
          .map((e) => StaffExpenseRecord.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      discrepancies: (j['discrepancies'] is List ? j['discrepancies'] as List : const [])
          .whereType<Map>()
          .map((e) => StaffDiscrepancyCase.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      shortagePayments:
          (j['shortage_payments'] is List ? j['shortage_payments'] as List : const [])
              .whereType<Map>()
              .map((e) => StaffShortagePaymentRecord.fromJson(Map<String, dynamic>.from(e)))
              .toList(),
      totalConfirmedObligation: (j['total_confirmed_obligation'] as num?)?.toDouble() ?? 0.0,
      totalUnderInvestigation: (j['total_under_investigation'] as num?)?.toDouble() ?? 0.0,
    );
  }

  Map<String, dynamic> toJson() => {
        'cashier_id': cashierId,
        'cashier_name': cashierName,
        'open_session': openSession?.toJson(),
        'sessions': sessions.map((e) => e.toJson()).toList(),
        'deposits': deposits.map((e) => e.toJson()).toList(),
        'expenses': expenses.map((e) => e.toJson()).toList(),
        'discrepancies': discrepancies.map((e) => e.toJson()).toList(),
        'shortage_payments': shortagePayments.map((e) => e.toJson()).toList(),
        'total_confirmed_obligation': totalConfirmedObligation,
        'total_under_investigation': totalUnderInvestigation,
      };
}

class PendingStaffAction {
  final String idempotencyKey;
  final String actionType; // 'expense' | 'deposit' | 'close_session' | 'shortage_payment' | 'open_session'
  final String endpoint;
  final String payloadJson;
  final String photoUuid;
  final String photoLocalPath;
  final String photoSha256;
  final String linkedType;
  final int? accountabilitySessionId;
  final String status; // 'pending' | 'reconciling' | 'failed'
  final int retryCount;
  final String? errorMessage;
  final DateTime createdAt;

  const PendingStaffAction({
    required this.idempotencyKey,
    required this.actionType,
    required this.endpoint,
    required this.payloadJson,
    this.photoUuid = '',
    this.photoLocalPath = '',
    this.photoSha256 = '',
    this.linkedType = '',
    this.accountabilitySessionId,
    this.status = 'pending',
    this.retryCount = 0,
    this.errorMessage,
    required this.createdAt,
  });

  Map<String, dynamic> get parsedPayload =>
      Map<String, dynamic>.from(jsonDecode(payloadJson) as Map);

  String get actionLabel {
    switch (actionType) {
      case 'expense':
        return 'Pengajuan Pengeluaran Kas';
      case 'deposit':
        return 'Laporan Setoran Kasir';
      case 'close_session':
        return 'Tutup Sesi Kas';
      case 'shortage_payment':
        return 'Pembayaran Kekurangan Kas';
      case 'open_session':
        return 'Buka Sesi Kas Pribadi';
      default:
        return 'Sinkronisasi Kasir';
    }
  }

  Map<String, dynamic> toMap() => {
        'idempotency_key': idempotencyKey,
        'action_type': actionType,
        'endpoint': endpoint,
        'payload_json': payloadJson,
        'photo_uuid': photoUuid,
        'photo_local_path': photoLocalPath,
        'photo_sha256': photoSha256,
        'linked_type': linkedType,
        'accountability_session_id': accountabilitySessionId,
        'status': status,
        'retry_count': retryCount,
        'error_message': errorMessage,
        'created_at': createdAt.toIso8601String(),
      };

  factory PendingStaffAction.fromMap(Map<String, dynamic> m) => PendingStaffAction(
        idempotencyKey: (m['idempotency_key'] ?? '').toString(),
        actionType: (m['action_type'] ?? '').toString(),
        endpoint: (m['endpoint'] ?? '').toString(),
        payloadJson: (m['payload_json'] ?? '{}').toString(),
        photoUuid: (m['photo_uuid'] ?? '').toString(),
        photoLocalPath: (m['photo_local_path'] ?? '').toString(),
        photoSha256: (m['photo_sha256'] ?? '').toString(),
        linkedType: (m['linked_type'] ?? '').toString(),
        accountabilitySessionId: (m['accountability_session_id'] as num?)?.toInt(),
        status: (m['status'] ?? 'pending').toString(),
        retryCount: (m['retry_count'] as num?)?.toInt() ?? 0,
        errorMessage: m['error_message'] as String?,
        createdAt: DateTime.tryParse((m['created_at'] ?? '').toString()) ?? DateTime.now(),
      );
}

