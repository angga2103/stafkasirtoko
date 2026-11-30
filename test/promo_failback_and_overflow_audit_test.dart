import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:stafkasirtoko/core/network/lan_http_client.dart';
import 'package:stafkasirtoko/core/network/lan_ws_client.dart';
import 'package:stafkasirtoko/core/promo/staff_promo_engine.dart';
import 'package:stafkasirtoko/core/security/secure_credential_store.dart';
import 'package:stafkasirtoko/core/theme/app_theme.dart';
import 'package:stafkasirtoko/data/local/staff_local_db.dart';
import 'package:stafkasirtoko/data/models/staff_models.dart';
import 'package:stafkasirtoko/providers/staff_session_controller.dart';
import 'package:stafkasirtoko/ui/dialogs/staff_payment_dialog.dart';
import 'package:stafkasirtoko/ui/dialogs/staff_receipt_dialog.dart';
import 'package:stafkasirtoko/ui/screens/connection_and_receipts_screen.dart';
import 'package:stafkasirtoko/ui/screens/pin_login_screen.dart';
import 'package:stafkasirtoko/ui/screens/staff_pos_screen.dart';
import 'package:stafkasirtoko/ui/screens/staff_shift_screen.dart';

class _MemDb implements StaffLocalDb {
  Map<String, dynamic>? _profile;
  List<StaffProduct> _products = [];
  List<StaffPromo> _promos = [];
  List<StaffCustomer> _customers = [];
  ({
    List<StaffCartItem> items,
    int? customerId,
    String customerName,
    String customerPhone,
    int? selectedPromoId,
    bool promoOptOut,
    double manualDiscount,
    String note,
  })? _cart;
  final List<StaffHeldOrder> _held = [];
  final Map<String, PendingCheckoutIntent> _intents = {};
  final List<StaffReceipt> _receipts = [];
  int _syncVer = 1;

  @override
  Future<Database> get database => throw UnimplementedError();

  @override
  Future<Database> openTestDatabase({String path = '', bool deleteIfExists = true}) =>
      throw UnimplementedError();

  @override
  Future<void> close() async {}

  @override
  Future<void> savePairingProfile(Map<String, dynamic> profile) async {
    _profile = Map<String, dynamic>.from(profile);
  }

  @override
  Future<Map<String, dynamic>?> getPairingProfile() async => _profile;

  @override
  Future<int> getLastSyncVersion() async => _syncVer;

  @override
  Future<void> setLastSyncVersion(int version) async => _syncVer = version;

  @override
  Future<void> clearAllLocalData() async {
    _profile = null;
    _products = [];
    _promos = [];
    _customers = [];
    _cart = null;
    _held.clear();
    _intents.clear();
    _receipts.clear();
  }

  @override
  Future<void> upsertProducts(List<StaffProduct> products, {bool replaceAll = false}) async {
    if (replaceAll) {
      _products = List<StaffProduct>.from(products);
    } else {
      for (final p in products) {
        _products.removeWhere((e) => e.id == p.id);
        _products.add(p);
      }
    }
  }

  @override
  Future<List<StaffProduct>> getCachedProducts({String? query, String? category}) async =>
      List<StaffProduct>.from(_products);

  @override
  Future<({StaffProduct product, StaffProductUnit? unit})?> findCachedByBarcode(String barcode) async =>
      null;

  @override
  Future<void> replaceCachedPromos(List<StaffPromo> promos) async {
    _promos = List<StaffPromo>.from(promos);
  }

  @override
  Future<List<StaffPromo>> getCachedPromos() async =>
      _promos.where((p) => p.isRunning).toList();

  @override
  Future<void> replaceCachedCustomers(List<StaffCustomer> customers) async {
    _customers = List<StaffCustomer>.from(customers);
  }

  @override
  Future<List<StaffCustomer>> getCachedCustomers({String? query}) async =>
      List<StaffCustomer>.from(_customers);

  @override
  Future<void> saveActiveCart({
    required List<StaffCartItem> items,
    int? customerId,
    required String customerName,
    String customerPhone = '',
    int? selectedPromoId,
    bool promoOptOut = false,
    double manualDiscount = 0.0,
    String note = '',
  }) async {
    _cart = (
      items: List<StaffCartItem>.from(items),
      customerId: customerId,
      customerName: customerName,
      customerPhone: customerPhone,
      selectedPromoId: selectedPromoId,
      promoOptOut: promoOptOut,
      manualDiscount: manualDiscount,
      note: note,
    );
  }

  @override
  Future<({
    List<StaffCartItem> items,
    int? customerId,
    String customerName,
    String customerPhone,
    int? selectedPromoId,
    bool promoOptOut,
    double manualDiscount,
    String note,
  })?> loadActiveCart() async => _cart;

  @override
  Future<void> saveHeldOrder(StaffHeldOrder order) async {
    _held.removeWhere((h) => h.holdUuid == order.holdUuid);
    _held.insert(0, order);
  }

  @override
  Future<List<StaffHeldOrder>> loadHeldOrders() async => List<StaffHeldOrder>.from(_held);

  @override
  Future<void> deleteHeldOrder(String holdUuid) async {
    _held.removeWhere((h) => h.holdUuid == holdUuid);
  }

  @override
  Future<void> upsertPendingIntent(PendingCheckoutIntent intent) async {
    _intents[intent.idempotencyKey] = intent;
  }

  @override
  Future<List<PendingCheckoutIntent>> getPendingIntents() async =>
      _intents.values.toList();

  @override
  Future<void> deletePendingIntent(String idempotencyKey) async {
    _intents.remove(idempotencyKey);
  }

  @override
  Future<void> cacheRecentReceipt(StaffReceipt receipt) async {
    _receipts.removeWhere((r) => r.id == receipt.id);
    _receipts.insert(0, receipt);
  }

  @override
  Future<List<StaffReceipt>> loadCachedRecentReceipts() async =>
      List<StaffReceipt>.from(_receipts);

  final Map<int, StaffAccountabilitySummary> _acctCache = {};
  final Map<String, PendingStaffAction> _staffActions = {};

  @override
  Future<void> saveCachedAccountabilitySummary(StaffAccountabilitySummary summary) async {
    _acctCache[summary.cashierId] = summary;
  }

  @override
  Future<StaffAccountabilitySummary?> loadCachedAccountabilitySummary(int cashierId) async =>
      _acctCache[cashierId];

  @override
  Future<void> enqueuePendingStaffAction(PendingStaffAction action) async {
    _staffActions[action.idempotencyKey] = action;
  }

  @override
  Future<List<PendingStaffAction>> loadPendingStaffActions() async =>
      _staffActions.values.toList();

  @override
  Future<void> markPendingStaffActionStatus(
    String key,
    String status, {
    String? errorMessage,
    bool incrementRetry = false,
  }) async {
    final cur = _staffActions[key];
    if (cur == null) return;
    _staffActions[key] = PendingStaffAction(
      idempotencyKey: cur.idempotencyKey,
      actionType: cur.actionType,
      endpoint: cur.endpoint,
      payloadJson: cur.payloadJson,
      photoUuid: cur.photoUuid,
      photoLocalPath: cur.photoLocalPath,
      photoSha256: cur.photoSha256,
      linkedType: cur.linkedType,
      accountabilitySessionId: cur.accountabilitySessionId,
      status: status,
      retryCount: incrementRetry ? cur.retryCount + 1 : cur.retryCount,
      errorMessage: errorMessage,
      createdAt: cur.createdAt,
    );
  }

  @override
  Future<void> deletePendingStaffAction(String key) async {
    _staffActions.remove(key);
  }

}

class _SilentWs extends LanWsClient {
  _SilentWs({required super.credentialStore, required super.httpClient});
  @override
  Future<void> connect() async {}
  @override
  Future<void> disconnect() async {}
  @override
  void dispose() {}
}

class _FakePromoAndFailbackHttp extends LanHttpClient {
  List<Map<String, dynamic>> promoPayloads;
  List<Map<String, dynamic>> submittedCheckouts = [];
  bool primaryReachable = false;
  bool primaryWrongServerId = false;
  bool simulateOpenShift = true;
  String activeModeOnHealth = 'primary_router';

  _FakePromoAndFailbackHttp({
    required super.credentialStore,
    required this.promoPayloads,
  });

  List<Map<String, dynamic>> _productsPayload() => [
        {
          'id': 1,
          'code': 'BRS-5KG',
          'name': 'Beras Ramos Super 5Kg',
          'category': 'Sembako',
          'barcode': '899100001',
          'is_service': 0,
          'track_stock': 1,
          'base_unit': 'Karung',
          'selling_price': 60000.0,
          'stock': 20.0,
          'min_stock_alert': 2.0,
          'is_active': 1,
          'units': [],
          'tiered_prices': [],
        },
        {
          'id': 2,
          'code': 'TEH-BTL',
          'name': 'Teh Melati Botol 350ml',
          'category': 'Minuman',
          'barcode': '899100002',
          'is_service': 0,
          'track_stock': 1,
          'base_unit': 'Botol',
          'selling_price': 10000.0,
          'stock': 6.0,
          'min_stock_alert': 1.0,
          'is_active': 1,
          'units': [],
          'tiered_prices': [],
        },
      ];

  @override
  Future<Map<String, dynamic>> checkHealthVerified({
    required String baseUrl,
    String? expectedSha256,
    String? expectedShortPin,
    String? expectedServerId,
  }) async {
    if (baseUrl.contains('192.168.1.10') && !primaryReachable) {
      throw LanNetworkException('Router timeout');
    }
    if (baseUrl.contains('192.168.1.10') && primaryWrongServerId) {
      throw LanNetworkException('Server ID mismatch', isServerIdMismatch: true);
    }
    final mode = baseUrl.contains('192.168.43.1') ? 'backup_hotspot' : activeModeOnHealth;
    return {
      'server_id': expectedServerId ?? 'SRV-STORE-001',
      'store_name': 'TOKO BERKAH JAYA',
      'network_mode': mode,
      'server_time_ms': DateTime.now().millisecondsSinceEpoch,
      'endpoints': [
        {
          'profile_type': 'primary_router',
          'label': 'Router Toko',
          'base_url': 'https://192.168.1.10:8443',
          'is_active': true,
        },
        {
          'profile_type': 'backup_hotspot',
          'label': 'Hotspot HP Admin',
          'base_url': 'https://192.168.43.1:8443',
          'is_active': true,
        },
      ],
    };
  }

  @override
  Future<Map<String, dynamic>> get(
    String path, {
    bool requireSession = true,
    Duration? timeout,
  }) async {
    if (path.startsWith('/api/v1/security/cert-info')) {
      return {'success': true, 'data': {'next_cert_sha256': ''}};
    }
    if (path == '/api/v1/auth/me') {
      return {
        'success': true,
        'data': {
          'cashier': {'id': 2, 'name': 'Kasir 2', 'role': 'cashier', 'role_label': 'Kasir'},
          'drawer_mode': 'SHARED_DRAWER',
          'current_shift': {
            'id': 11,
            'cashier_id': 2,
            'cashier_name': 'Kasir 2',
            'terminal_id': 'TERM-01',
            'cash_register_id': 1,
            'drawer_mode': 'SHARED_DRAWER',
            'start_time': DateTime.now().toIso8601String(),
            'starting_cash': 100000,
            'status': 'open',
          },
        },
      };
    }
    if (path == '/api/v1/auth/cashiers') {
      return {
        'success': true,
        'data': {
          'cashiers': [
            {'id': 2, 'name': 'Kasir 2 (Shift Pagi Counter Utama)', 'role': 'cashier', 'role_label': 'Kasir Utama'},
          ],
        },
      };
    }
    if (path == '/api/v1/store/bootstrap') {
      return {
        'success': true,
        'data': {
          'server_id': 'SRV-STORE-001',
          'store_name': 'TOKO BERKAH JAYA',
          'drawer_mode': 'SHARED_DRAWER',
          'tax_enabled': false,
          'tax_rate': 0.0,
          'currency_symbol': 'Rp ',
        },
      };
    }
    if (path.startsWith('/api/v1/catalog/products')) {
      return {
        'success': true,
        'data': {
          'sync_version': 5,
          'items': _productsPayload(),
          'pagination': {'has_more': false},
        },
      };
    }
    if (path == '/api/v1/catalog/promos') {
      return {'success': true, 'data': {'promos': promoPayloads}};
    }
    if (path.startsWith('/api/v1/customers')) {
      return {
        'success': true,
        'data': {
          'customers': [
            {'id': 7, 'name': 'Pelanggan Setia Nusantara Panjang', 'phone': '0812345678', 'credit_balance': 0},
          ],
        },
      };
    }
    if (path == '/api/v1/cash-registers') {
      return {
        'success': true,
        'data': {
          'authorized_register_id': 1,
          'cash_registers': [
            {
              'id': 1,
              'register_code': 'REG-MAIN',
              'name': 'Laci Kasir Utama (Admin)',
              'is_shared': 1,
              'is_authorized': true,
            },
          ],
        },
      };
    }
    if (path == '/api/v1/shifts/current') {
      return {
        'success': true,
        'data': {
          'drawer_mode': 'SHARED_DRAWER',
          'shift': simulateOpenShift
              ? {
                  'id': 11,
                  'cashier_id': 2,
                  'cashier_name': 'Kasir 2',
                  'terminal_id': 'TERM-01',
                  'cash_register_id': 1,
                  'drawer_mode': 'SHARED_DRAWER',
                  'start_time': DateTime.now().toIso8601String(),
                  'starting_cash': 100000,
                  'status': 'open',
                }
              : null,
        },
      };
    }
    if (path.startsWith('/api/v1/transactions')) {
      return {'success': true, 'data': {'transactions': []}};
    }
    return {'success': true, 'data': {}};
  }

  @override
  Future<Map<String, dynamic>> post(
    String path, {
    Map<String, dynamic>? body,
    bool requireSession = true,
    String? idempotencyKey,
    Duration? timeout,
  }) async {
    if (path == '/api/v1/transactions') {
      final safeBody = body ?? const <String, dynamic>{};
      submittedCheckouts.add(Map<String, dynamic>.from(safeBody));
      return {
        'success': true,
        'data': {
          'transaction': {
            'id': 501,
            'invoice_number': 'INV-20261129-000123',
            'date': DateTime.now().toIso8601String(),
            'cashier_id': 2,
            'cashier_name': 'Kasir 2',
            'terminal_id': 'TERM-01',
            'cash_register_id': 1,
            'shift_id': 11,
            'customer_name': safeBody['customer_name'] ?? 'Pelanggan Umum',
            'subtotal': 20000.0,
            'discount_total': 0.0,
            'tax_amount': 0.0,
            'promo_name': 'Beli 2 Gratis 1 Teh',
            'promo_free_value': 10000.0,
            'promo_snapshot': [
              {
                'promo_name': 'Beli 2 Gratis 1 Teh',
                'discount_amount': 0.0,
                'free_items_qty': 1.0,
                'free_items_value': 10000.0,
              },
            ],
            'grand_total': 20000.0,
            'payment_method': 'tunai',
            'credit_used': 0.0,
            'amount_paid': 20000.0,
            'change_amount': 0.0,
            'qr_code_payload': 'TRX|INV-20261129-000123|20000',
            'items': [
              {
                'product_name': 'Teh Melati Botol 350ml',
                'unit_name': 'Botol',
                'qty': 2.0,
                'unit_price': 10000.0,
                'discount': 0.0,
                'subtotal': 20000.0,
                'is_promo_bonus': false,
              },
              {
                'product_name': 'Teh Melati Botol 350ml',
                'unit_name': 'Botol',
                'qty': 1.0,
                'unit_price': 10000.0,
                'discount': 10000.0,
                'subtotal': 0.0,
                'is_promo_bonus': true,
                'promo_id': 2,
                'promo_name': 'Beli 2 Gratis 1 Teh',
              },
            ],
          },
          'print_job': null,
        },
      };
    }
    return {'success': true, 'data': {}};
  }
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('Bagian 1, 3, 5, 9 — Staff Auto Promo, Receipt, Failback & Physical-Device Overflow', () {
    test('StaffLocalDb v2 migration adds new promo and cart columns non-destructively', () async {
      final db = StaffLocalDb.instance;
      final tmp = Directory.systemTemp.createTempSync('staf_db_v2_');
      addTearDown(() async {
        await db.close();
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      });

      final dbPath = '${tmp.path}/staff_legacy.db';
      final rawV1 = await openDatabase(
        dbPath,
        version: 1,
        onCreate: (d, v) async {
          await d.execute('CREATE TABLE pairing_profile (id INTEGER PRIMARY KEY CHECK (id = 1), server_host TEXT NOT NULL DEFAULT \'\', server_port INTEGER NOT NULL DEFAULT 8443, store_name TEXT NOT NULL DEFAULT \'KasirToko\', store_address TEXT NOT NULL DEFAULT \'\', store_phone TEXT NOT NULL DEFAULT \'\', currency_symbol TEXT NOT NULL DEFAULT \'Rp \', drawer_mode TEXT NOT NULL DEFAULT \'SHARED_DRAWER\', tax_enabled INTEGER NOT NULL DEFAULT 0, tax_rate REAL NOT NULL DEFAULT 0.0, assigned_register_id INTEGER, allow_auto_open_drawer INTEGER NOT NULL DEFAULT 0, allow_manual_open_drawer INTEGER NOT NULL DEFAULT 0, last_sync_version INTEGER NOT NULL DEFAULT 0, last_sync_at TEXT)');
          await d.execute('CREATE TABLE cached_products (id INTEGER PRIMARY KEY, code TEXT NOT NULL, name TEXT NOT NULL, category TEXT NOT NULL, barcode TEXT NOT NULL DEFAULT \'\', is_service INTEGER NOT NULL DEFAULT 0, track_stock INTEGER NOT NULL DEFAULT 1, base_unit TEXT NOT NULL, selling_price REAL NOT NULL, stock REAL NOT NULL DEFAULT 0.0, min_stock_alert REAL NOT NULL DEFAULT 0.0, is_active INTEGER NOT NULL DEFAULT 1, updated_at TEXT NOT NULL DEFAULT \'\', sync_version INTEGER NOT NULL DEFAULT 0)');
          await d.execute('CREATE TABLE cached_product_units (id INTEGER PRIMARY KEY AUTOINCREMENT, product_id INTEGER NOT NULL, unit_name TEXT NOT NULL, conversion_factor REAL NOT NULL, selling_price REAL NOT NULL, barcode TEXT NOT NULL DEFAULT \'\')');
          await d.execute('CREATE TABLE cached_tiered_prices (id INTEGER PRIMARY KEY AUTOINCREMENT, product_id INTEGER NOT NULL, min_qty REAL NOT NULL, price REAL NOT NULL)');
          await d.execute('CREATE TABLE cached_promos (id INTEGER PRIMARY KEY, name TEXT NOT NULL, promo_type TEXT NOT NULL, min_purchase REAL NOT NULL DEFAULT 0.0, discount_value REAL NOT NULL DEFAULT 0.0, buy_qty INTEGER, get_qty INTEGER, target_product_id INTEGER, start_date TEXT NOT NULL, end_date TEXT NOT NULL, is_active INTEGER NOT NULL DEFAULT 1)');
          await d.execute('CREATE TABLE cached_customers (id INTEGER PRIMARY KEY, name TEXT NOT NULL, phone TEXT NOT NULL DEFAULT \'\', address TEXT NOT NULL DEFAULT \'\', points INTEGER NOT NULL DEFAULT 0, credit_balance REAL NOT NULL DEFAULT 0.0)');
          await d.execute('CREATE TABLE active_cart (id INTEGER PRIMARY KEY CHECK (id = 1), customer_id INTEGER, customer_name TEXT NOT NULL DEFAULT \'Pelanggan Umum\', customer_phone TEXT NOT NULL DEFAULT \'\', selected_promo_id INTEGER, manual_discount REAL NOT NULL DEFAULT 0.0, note TEXT NOT NULL DEFAULT \'\', updated_at TEXT NOT NULL)');
          await d.execute('CREATE TABLE active_cart_items (id INTEGER PRIMARY KEY AUTOINCREMENT, product_id INTEGER NOT NULL, product_code TEXT NOT NULL, product_name TEXT NOT NULL, unit_name TEXT NOT NULL, conversion_factor REAL NOT NULL DEFAULT 1.0, qty REAL NOT NULL, unit_price REAL NOT NULL, discount REAL NOT NULL DEFAULT 0.0, is_service INTEGER NOT NULL DEFAULT 0)');
          await d.execute('CREATE TABLE local_held_orders (hold_uuid TEXT PRIMARY KEY, customer_id INTEGER, customer_name TEXT NOT NULL, customer_phone TEXT NOT NULL DEFAULT \'\', manual_discount REAL NOT NULL DEFAULT 0.0, note TEXT NOT NULL DEFAULT \'\', held_at TEXT NOT NULL)');
          await d.execute('CREATE TABLE local_held_order_items (id INTEGER PRIMARY KEY AUTOINCREMENT, hold_uuid TEXT NOT NULL, product_id INTEGER NOT NULL, product_code TEXT NOT NULL, product_name TEXT NOT NULL, unit_name TEXT NOT NULL, conversion_factor REAL NOT NULL DEFAULT 1.0, qty REAL NOT NULL, unit_price REAL NOT NULL, discount REAL NOT NULL DEFAULT 0.0, is_service INTEGER NOT NULL DEFAULT 0)');
          await d.execute('CREATE TABLE pending_checkout_intents (idempotency_key TEXT PRIMARY KEY, request_json TEXT NOT NULL, expected_grand_total REAL NOT NULL, status TEXT NOT NULL, created_at TEXT NOT NULL)');
          await d.execute('CREATE TABLE recent_receipt_cache (server_trx_id INTEGER PRIMARY KEY, invoice_number TEXT NOT NULL UNIQUE, receipt_json TEXT NOT NULL, created_at TEXT NOT NULL)');
          await d.insert('cached_promos', {
            'id': 9,
            'name': 'Promo Lama v1',
            'promo_type': 'diskon_persen',
            'min_purchase': 10000,
            'discount_value': 5,
            'start_date': DateTime.now().subtract(const Duration(days: 1)).toIso8601String(),
            'end_date': DateTime.now().add(const Duration(days: 5)).toIso8601String(),
            'is_active': 1,
          });
        },
      );
      await rawV1.close();

      final upgraded = await db.openTestDatabase(path: dbPath, deleteIfExists: false);
      expect(await upgraded.getVersion(), StaffLocalDb.dbVersion);
      final promos = await db.getCachedPromos();
      expect(promos.length, 1);
      expect(promos.first.name, 'Promo Lama v1');
      expect(promos.first.isAutoApply, isTrue);
    });

    test('StaffPromoEngine handles auto %, nominal, Buy X Get Y (2->1, 4->2, stock cap), time window & quota', () {
      final now = DateTime(2026, 11, 29, 12, 0);
      final pPct = StaffPromo(
        id: 1,
        name: 'Diskon 10% Sembako',
        promoType: 'diskon_persen',
        minPurchase: 100000,
        discountValue: 10,
        targetCategory: 'Sembako',
        priority: 1,
        startDate: '2026-11-28T00:00:00',
        endDate: '2026-12-05T23:59:59',
      );
      final pBogo = StaffPromo(
        id: 2,
        name: 'Beli 2 Gratis 1 Teh',
        promoType: 'beli_x_gratis_y',
        buyQty: 2,
        getQty: 1,
        targetProductId: 2,
        priority: 2,
        isStackable: true,
        startDate: '2026-11-28T00:00:00',
        endDate: '2026-12-05T23:59:59',
        startTime: '09:00',
        endTime: '17:00',
        usageQuota: 5,
        usedCount: 2,
      );

      // 1) Under min_purchase (60k < 100k) -> no % promo
      final r1 = StaffPromoEngine.evaluate(
        paidItems: const [
          StaffCartItem(
            productId: 1,
            productCode: 'BRS',
            productName: 'Beras 5Kg',
            category: 'Sembako',
            unitName: 'Karung',
            qty: 1,
            unitPrice: 60000,
          ),
        ],
        promos: [pPct, pBogo],
        atTime: now,
      );
      expect(r1.totalCartDiscount, 0);

      // 2) Meets >= 100k -> auto applies 10% (120k * 10% = 12k) + duplicate guard
      final r2 = StaffPromoEngine.evaluate(
        paidItems: const [
          StaffCartItem(
            productId: 1,
            productCode: 'BRS',
            productName: 'Beras 5Kg',
            category: 'Sembako',
            unitName: 'Karung',
            qty: 2,
            unitPrice: 60000,
          ),
        ],
        promos: [pPct, pPct],
        atTime: now,
      );
      expect(r2.appliedPromos.length, 1);
      expect(r2.totalCartDiscount, 12000);

      // 3) Buy 2 Get 1: qty 2 => 1 free, qty 4 => 2 free, qty 5 with stock 6 => 1 free!
      const teh2 = [
        StaffCartItem(
          productId: 2,
          productCode: 'TEH',
          productName: 'Teh',
          category: 'Minuman',
          unitName: 'Botol',
          qty: 2,
          unitPrice: 10000,
        ),
      ];
      final b2 = StaffPromoEngine.evaluate(
        paidItems: teh2,
        promos: [pBogo],
        availableStockByProductId: const {2: 10},
        atTime: now,
      );
      expect(b2.bonusItems.length, 1);
      expect(b2.bonusItems.first.qty, 1);
      expect(b2.totalFreeGoodsValue, 10000);

      final b4 = StaffPromoEngine.evaluate(
        paidItems: [teh2.first.copyWith(qty: 4)],
        promos: [pBogo],
        availableStockByProductId: const {2: 10},
        atTime: now,
      );
      expect(b4.bonusItems.first.qty, 2);
      expect(b4.totalFreeGoodsValue, 20000);

      final bCap = StaffPromoEngine.evaluate(
        paidItems: [teh2.first.copyWith(qty: 5)],
        promos: [pBogo],
        availableStockByProductId: const {2: 6},
        atTime: now,
      );
      expect(bCap.bonusItems.first.qty, 1);

      // 4) Outside time window (20:00) -> disabled
      final late = StaffPromoEngine.evaluate(
        paidItems: teh2,
        promos: [pBogo],
        atTime: DateTime(2026, 11, 29, 20, 0),
      );
      expect(late.bonusItems, isEmpty);
    });

    test('StaffSessionController auto-recalculates promos, supports opt-out & auto failback hotspot -> router', () async {
      final db = _MemDb();
      final credStore = InMemoryCredentialStore();
      await credStore.saveCredentials(const StaffCredentials(
        terminalId: 'TERM-01',
        terminalCode: 'T01',
        terminalName: 'Kasir Staff 1',
        deviceUuid: 'uuid-1',
        deviceToken: 'tok-1',
        deviceSecret: 'sec-1',
        tlsCertSha256: 'abc123',
        serverUrl: 'https://192.168.43.1:8443',
        primaryServerUrl: 'https://192.168.1.10:8443',
        backupServerUrl: 'https://192.168.43.1:8443',
        candidateServerUrls: ['https://192.168.43.1:8443', 'https://192.168.1.10:8443'],
        serverId: 'SRV-STORE-001',
        sessionToken: 'sess-1',
      ));

      final now = DateTime.now();
      final http = _FakePromoAndFailbackHttp(
        credentialStore: credStore,
        promoPayloads: [
          {
            'id': 2,
            'promo_code': 'B2G1TEH',
            'name': 'Beli 2 Gratis 1 Teh',
            'promo_type': 'beli_x_gratis_y',
            'min_purchase': 0,
            'discount_value': 0,
            'buy_qty': 2,
            'get_qty': 1,
            'target_product_id': 2,
            'start_date': now.subtract(const Duration(days: 1)).toIso8601String(),
            'end_date': now.add(const Duration(days: 5)).toIso8601String(),
            'is_auto_apply': true,
            'is_stackable': true,
            'is_active': true,
          },
        ],
      );
      final ws = _SilentWs(credentialStore: credStore, httpClient: http);
      final ctrl = StaffSessionController(
        credentialStore: credStore,
        localDb: db,
        httpClient: http,
        wsClient: ws,
        enableLanDiscovery: false,
      );
      addTearDown(ctrl.dispose);

      await ctrl.initialize();
      expect(ctrl.networkStatus, StaffNetworkStatus.hotspotBackup);

      // Add 2 Teh -> automatic +1 gratis bonus item
      final teh = ctrl.products.firstWhere((p) => p.id == 2);
      await ctrl.addToCart(teh, qtyDelta: 2);
      expect(ctrl.cartItems.length, 1);
      expect(ctrl.bonusCartItems.length, 1);
      expect(ctrl.bonusCartItems.first.qty, 1);
      expect(ctrl.displayCartItems.length, 2);
      expect(ctrl.grandTotal, 20000);

      // Tanpa Promo removes bonus, useAutoPromo restores it
      await ctrl.setSelectedPromo(null);
      expect(ctrl.promoOptOut, isTrue);
      expect(ctrl.bonusCartItems, isEmpty);
      await ctrl.useAutoPromo();
      expect(ctrl.promoOptOut, isFalse);
      expect(ctrl.bonusCartItems.length, 1);

      // Auto Failback while primary unreachable -> false, stays on hotspot
      expect(await ctrl.tryFailbackToPrimaryRouter(), isFalse);
      expect(ctrl.networkStatus, StaffNetworkStatus.hotspotBackup);

      // Primary reachable with mismatched server_id -> rejected
      http.primaryReachable = true;
      http.primaryWrongServerId = true;
      expect(await ctrl.tryFailbackToPrimaryRouter(), isFalse);
      expect(ctrl.networkStatus, StaffNetworkStatus.hotspotBackup);

      // Primary healthy with matching server_id -> fails back cleanly while preserving cart!
      http.primaryWrongServerId = false;
      expect(await ctrl.tryFailbackToPrimaryRouter(), isTrue);
      expect(ctrl.networkStatus, StaffNetworkStatus.routerOnline);
      expect(ctrl.credentials!.serverUrl, 'https://192.168.1.10:8443');
      expect(ctrl.cartItems.length, 1);
      expect(ctrl.bonusCartItems.length, 1);

      // Checkout sends promo_opt_out & receives gratis bonus receipt
      ctrl.setAmountPaid(20000);
      final res = await ctrl.submitCheckout();
      expect(res.error, isNull);
      expect(http.submittedCheckouts.single['promo_opt_out'], isFalse);
      expect(res.receipt!.invoiceNumber, 'INV-20261129-000123');
      expect(res.receipt!.items.where((i) => i.isPromoBonus).length, 1);
    });

    testWidgets('Bagian 9 Matrix: POCO F6, 320px, 1.8x font scale — StaffShiftScreen has zero overflow & single-line dropdown', (tester) async {
      final db = _MemDb();
      final credStore = InMemoryCredentialStore();
      await credStore.saveCredentials(const StaffCredentials(
        terminalId: 'TERM-01',
        terminalCode: 'T01',
        terminalName: 'Kasir Staff 1',
        deviceUuid: 'uuid-1',
        deviceToken: 'tok-1',
        deviceSecret: 'sec-1',
        tlsCertSha256: 'abc123',
        serverUrl: 'https://192.168.1.10:8443',
        serverId: 'SRV-STORE-001',
        sessionToken: 'sess-1',
      ));
      final now = DateTime.now();
      final http = _FakePromoAndFailbackHttp(
        credentialStore: credStore,
        promoPayloads: [
          {
            'id': 2,
            'promo_code': 'B2G1TEH',
            'name': 'Beli 2 Gratis 1 Teh',
            'promo_type': 'beli_x_gratis_y',
            'buy_qty': 2,
            'get_qty': 1,
            'target_product_id': 2,
            'start_date': now.subtract(const Duration(days: 1)).toIso8601String(),
            'end_date': now.add(const Duration(days: 5)).toIso8601String(),
            'is_auto_apply': true,
            'is_active': true,
          },
        ],
      )
        ..primaryReachable = true
        ..simulateOpenShift = false;
      final ws = _SilentWs(credentialStore: credStore, httpClient: http);
      final ctrl = StaffSessionController(
        credentialStore: credStore,
        localDb: db,
        httpClient: http,
        wsClient: ws,
        enableLanDiscovery: false,
      );
      addTearDown(() {
        tester.view.reset();
        ctrl.dispose();
      });

      await ctrl.initialize();
      await ctrl.addToCart(ctrl.products.firstWhere((p) => p.id == 2), qtyDelta: 2);

      const viewports = <(String, Size, double)>[
        ('poco_f6_portrait_1.3x', Size(393, 873), 1.3),
        ('poco_f6_portrait_1.8x', Size(393, 873), 1.8),
        ('poco_f6_landscape_1.5x', Size(873, 393), 1.5),
        ('compact_320_1.8x', Size(320, 568), 1.8),
        ('tablet_1280_1.3x', Size(1280, 800), 1.3),
      ];

      for (final (label, size, scale) in viewports) {
        final recordedErrors = <FlutterErrorDetails>[];
        final prevOnError = FlutterError.onError;
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = size;
        FlutterError.onError = recordedErrors.add;
        try {
          await tester.pumpWidget(
            MediaQuery(
              data: MediaQueryData(size: size, textScaler: TextScaler.linear(scale)),
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: AppTheme.lightTheme,
                home: ChangeNotifierProvider<StaffSessionController>.value(
                  value: ctrl,
                  child: const StaffShiftScreen(),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
        } finally {
          FlutterError.onError = prevOnError;
        }

        // Check zero overflow / exception after restoring FlutterError.onError safely
        expect(tester.takeException(), isNull, reason: 'Exception at $label');
        expect(
          recordedErrors.where((e) => e.exceptionAsString().contains('overflow')),
          isEmpty,
          reason: 'Overflow detected on StaffShiftScreen at $label: ${recordedErrors.map((e) => e.exceptionAsString()).join('\n')}',
        );

        // Verify the selected register dropdown text renders on 1 line (never vertical wrap!)
        final regTexts = find.text('REG-MAIN — Laci Kasir Utama (Admin)');
        expect(regTexts, findsWidgets);
        final renderPara = tester.renderObject<RenderParagraph>(regTexts.first);
        final lines = renderPara.getBoxesForSelection(
          const TextSelection(baseOffset: 0, extentOffset: 34),
        );
        // Should occupy single line band without multi-row vertical character wrap
        final uniqueTops = lines.map((b) => b.top.round()).toSet();
        expect(uniqueTops.length, lessThanOrEqualTo(2),
            reason: 'Dropdown text wrapped vertically at $label ($uniqueTops)');
      }

      // Now open shift and verify active shift + POS + Payment + Receipt
      http.simulateOpenShift = true;
      await ctrl.refreshShiftAndRegisters();

      // Verify single-line invoice 'NO: INV-20261129-000123', 'GRATIS PROMO', and Payment breakdown
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(393, 873);
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(size: Size(393, 873), textScaler: TextScaler.linear(1.2)),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.lightTheme,
            home: ChangeNotifierProvider<StaffSessionController>.value(
              value: ctrl,
              child: const Scaffold(body: StaffPosScreen()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // Pump StaffPaymentDialog + StaffReceiptDialog with GRATIS PROMO + NO: INV
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.lightTheme,
          home: ChangeNotifierProvider<StaffSessionController>.value(
            value: ctrl,
            child: const Scaffold(body: StaffPaymentDialog()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.textContaining('Beli 2 Gratis 1 Teh'), findsWidgets);

      final sampleReceipt = await http.post('/api/v1/transactions', body: {'customer_name': 'Umum'});
      final receiptObj = StaffReceipt.fromApiJson(
        Map<String, dynamic>.from((sampleReceipt['data'] as Map)['transaction'] as Map),
      );
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.lightTheme,
          home: ChangeNotifierProvider<StaffSessionController>.value(
            value: ctrl,
            child: Scaffold(body: StaffReceiptDialog(receipt: receiptObj)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('NO: INV-20261129-000123'), findsWidgets);
      expect(find.textContaining('GRATIS PROMO'), findsOneWidget);

      // Verify PinLoginScreen & ConnectionAndReceiptsScreen at 393x873 1.5x
      for (final screen in [const PinLoginScreen(), const ConnectionAndReceiptsScreen()]) {
        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(size: Size(393, 873), textScaler: TextScaler.linear(1.5)),
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: AppTheme.lightTheme,
              home: ChangeNotifierProvider<StaffSessionController>.value(
                value: ctrl,
                child: screen,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
  });
}
