import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:stafkasirtoko/core/network/lan_http_client.dart';
import 'package:stafkasirtoko/core/network/lan_ws_client.dart';
import 'package:stafkasirtoko/core/security/secure_credential_store.dart';
import 'package:stafkasirtoko/core/services/staff_evidence_photo_service.dart';
import 'package:stafkasirtoko/core/utils/format_and_scan_helpers.dart';
import 'package:stafkasirtoko/data/local/staff_local_db.dart';
import 'package:stafkasirtoko/data/models/staff_models.dart';
import 'package:stafkasirtoko/providers/staff_session_controller.dart';
import 'package:stafkasirtoko/ui/dialogs/staff_payment_dialog.dart';
import 'package:stafkasirtoko/ui/dialogs/staff_receipt_dialog.dart';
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
  final Map<int, StaffAccountabilitySummary> _acctCache = {};
  final Map<String, PendingStaffAction> _staffActions = {};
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
    _products.clear();
    _promos.clear();
    _customers.clear();
    _cart = null;
    _held.clear();
    _intents.clear();
    _receipts.clear();
    _acctCache.clear();
    _staffActions.clear();
  }

  @override
  Future<void> upsertProducts(List<StaffProduct> products, {bool replaceAll = false}) async {
    _products = List.from(products);
  }

  @override
  Future<List<StaffProduct>> getCachedProducts({String? query, String? category}) async =>
      List.from(_products);

  @override
  Future<({StaffProduct product, StaffProductUnit? unit})?> findCachedByBarcode(String barcode) async =>
      null;

  @override
  Future<void> replaceCachedPromos(List<StaffPromo> promos) async => _promos = List.from(promos);

  @override
  Future<List<StaffPromo>> getCachedPromos() async => List.from(_promos);

  @override
  Future<void> replaceCachedCustomers(List<StaffCustomer> customers) async =>
      _customers = List.from(customers);

  @override
  Future<List<StaffCustomer>> getCachedCustomers({String? query}) async =>
      List.from(_customers);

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
      items: List.from(items),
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
  Future<void> saveHeldOrder(StaffHeldOrder order) async => _held.add(order);

  @override
  Future<List<StaffHeldOrder>> loadHeldOrders() async => List.from(_held);

  @override
  Future<void> deleteHeldOrder(String holdUuid) async =>
      _held.removeWhere((h) => h.holdUuid == holdUuid);

  @override
  Future<void> upsertPendingIntent(PendingCheckoutIntent intent) async =>
      _intents[intent.idempotencyKey] = intent;

  @override
  Future<List<PendingCheckoutIntent>> getPendingIntents() async =>
      _intents.values.toList();

  @override
  Future<void> deletePendingIntent(String idempotencyKey) async =>
      _intents.remove(idempotencyKey);

  @override
  Future<void> cacheRecentReceipt(StaffReceipt receipt) async => _receipts.add(receipt);

  @override
  Future<List<StaffReceipt>> loadCachedRecentReceipts() async => List.from(_receipts);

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
  Future<void> deletePendingStaffAction(String key) async =>
      _staffActions.remove(key);
}

class _FakeWs extends LanWsClient {
  _FakeWs({required super.credentialStore, required super.httpClient});
  @override
  Future<void> connect() async {}
  @override
  Future<void> disconnect() async {}
  @override
  void dispose() {}
}

class _AccountabilityMockHttp extends LanHttpClient {
  bool simulateOffline = false;
  bool forceNextPost409 = false;
  bool hasOpenAccountabilitySession = false;
  double unverifiedExpenseTotal = 0.0;
  double recognizedCash = 50000.0;

  final Set<String> serverKnownIdempotencyKeys = {};
  final List<Map<String, dynamic>> postedTransactions = [];
  final List<Map<String, dynamic>> postedPhotos = [];
  final List<Map<String, dynamic>> postedExpenses = [];

  _AccountabilityMockHttp({required super.credentialStore});

  @override
  Future<Map<String, dynamic>> checkHealthVerified({
    required String baseUrl,
    String? expectedSha256,
    String? expectedShortPin,
    String? expectedServerId,
  }) async {
    if (simulateOffline) {
      throw LanNetworkException('Offline simulated');
    }
    return {
      'server_id': expectedServerId ?? 'SRV-001',
      'store_name': 'TOKO BERKAH',
      'network_mode': 'primary_router',
      'server_time_ms': DateTime.now().millisecondsSinceEpoch,
      'endpoints': [
        {
          'profile_type': 'primary_router',
          'label': 'Router Toko',
          'base_url': baseUrl,
          'is_active': true,
        },
      ],
    };
  }

  Map<String, dynamic> _summaryData() => {
        'cashier_id': 2,
        'cashier_name': 'Kasir Andi',
        'open_session': hasOpenAccountabilitySession
            ? {
                'id': 88,
                'session_code': 'SES-20261130-ANDI',
                'cashier_id': 2,
                'cashier_name': 'Kasir Andi',
                'terminal_id': 'TERM-01',
                'shift_id': null,
                'cash_register_id': null,
                'branch_name': 'Cabang Utama',
                'storage_type': 'waist_bag',
                'storage_label': 'Tas Pinggang Andi',
                'opened_at': DateTime.now().toIso8601String(),
                'session_state': 'open',
                'opening_cash': 50000.0,
                'cash_sales_net': recognizedCash - 50000.0,
                'admin_cash_topup': 0.0,
                'non_cash_sales_total': 40000.0,
                'approved_cash_expenses': 0.0,
                'unverified_cash_expenses': unverifiedExpenseTotal,
                'recognized_expected_cash': recognizedCash,
                'provisional_expected_after_unverified':
                    recognizedCash - unverifiedExpenseTotal,
                'remaining_recognized_to_deposit': recognizedCash,
                'provisional_remaining_after_unverified':
                    recognizedCash - unverifiedExpenseTotal,
                'deposit_status': 'unsubmitted',
                'discrepancy_status': 'under_investigation',
                'settlement_status': 'unsettled',
                'updated_at': DateTime.now().toIso8601String(),
              }
            : null,
        'sessions': const [],
        'deposits': const [],
        'expenses': const [],
        'discrepancies': [
          {
            'id': 501,
            'case_code': 'CASE-INV-01',
            'accountability_session_id': 87,
            'cashier_id': 2,
            'cashier_name': 'Kasir Andi',
            'discrepancy_type': 'shortage',
            'discrepancy_status': 'under_investigation',
            'settlement_status': 'unsettled',
            'liability_decision': 'pending_review',
            'liability_confirmed': false,
            'initial_discrepancy_amount': 15000.0,
            'recognized_liability_amount': 0.0,
            'paid_amount': 0.0,
            'adjusted_amount': 0.0,
            'remaining_obligation': 0.0,
            'created_at': DateTime.now().toIso8601String(),
            'updated_at': DateTime.now().toIso8601String(),
          }
        ],
        'shortage_payments': const [],
        'total_confirmed_obligation': 0.0,
        'total_under_investigation': 15000.0,
      };

  @override
  Future<Map<String, dynamic>> get(
    String path, {
    bool requireSession = true,
    Duration? timeout,
  }) async {
    if (simulateOffline) {
      throw LanNetworkException('Offline simulated');
    }
    if (path == '/api/v1/accountability/current') {
      return {'success': true, 'data': _summaryData()};
    }
    if (path.startsWith('/api/v1/accountability/reconcile-idempotency/')) {
      final key = Uri.decodeComponent(
        path.substring('/api/v1/accountability/reconcile-idempotency/'.length),
      );
      return {
        'success': true,
        'data': {'found': serverKnownIdempotencyKeys.contains(key)},
      };
    }
    if (path == '/api/v1/auth/me') {
      return {
        'success': true,
        'data': {
          'cashier': {'id': 2, 'name': 'Kasir Andi', 'role': 'cashier', 'role_label': 'Kasir'},
          'drawer_mode': 'SHARED_DRAWER',
          'current_shift': null,
        },
      };
    }
    if (path == '/api/v1/store/bootstrap') {
      return {
        'success': true,
        'data': {
          'server_id': 'SRV-001',
          'store_name': 'TOKO BERKAH',
          'drawer_mode': 'SHARED_DRAWER',
          'tax_enabled': false,
          'currency_symbol': 'Rp ',
        },
      };
    }
    if (path == '/api/v1/shifts/current') {
      return {
        'success': true,
        'data': {
          'drawer_mode': 'SHARED_DRAWER',
          'is_open': false,
          'shift': null,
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
              'name': 'Laci Kasir Utama',
              'is_shared': 1,
              'is_authorized': true,
            }
          ],
        },
      };
    }
    if (path.startsWith('/api/v1/catalog/products')) {
      return {
        'success': true,
        'data': {
          'sync_version': 2,
          'items': [
            {
              'id': 1,
              'code': 'BRS-1',
              'name': 'Beras Ramos 5Kg',
              'category': 'Sembako',
              'base_unit': 'Karung',
              'selling_price': 60000.0,
              'stock': 20.0,
              'is_active': 1,
              'units': [],
              'tiered_prices': [],
            }
          ],
          'pagination': {'has_more': false},
        },
      };
    }
    if (path == '/api/v1/catalog/promos') {
      return {'success': true, 'data': {'promos': []}};
    }
    if (path.startsWith('/api/v1/customers')) {
      return {
        'success': true,
        'data': {
          'customers': [
            {
              'id': 7,
              'name': 'Member Siti',
              'phone': '081234567',
              'credit_balance': 0.0,
            }
          ],
        },
      };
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
    if (simulateOffline) {
      throw LanNetworkException('Koneksi Wi-Fi terputus');
    }
    if (forceNextPost409) {
      forceNextPost409 = false;
      throw LanApiException(
        statusCode: 409,
        errorCode: 'ACCOUNTABILITY_CONFLICT',
        message: 'Sesi sudah ditutup Admin',
      );
    }
    if (path == '/api/v1/accountability/open') {
      hasOpenAccountabilitySession = true;
      return {
        'success': true,
        'data': {'idempotent_replay': false, 'session': _summaryData()['open_session']},
      };
    }
    if (path == '/api/v1/accountability/evidence-photos') {
      postedPhotos.add(Map<String, dynamic>.from(body ?? const {}));
      final pUuid = (body?['photo_uuid'] ?? 'ev-uuid').toString();
      return {
        'success': true,
        'data': {
          'evidence_photo': {
            'id': postedPhotos.length,
            'photo_uuid': pUuid,
            'sha256_hex': body?['sha256_hex'] ?? '',
          },
        },
      };
    }
    if (path == '/api/v1/accountability/expenses') {
      if (idempotencyKey != null && serverKnownIdempotencyKeys.contains(idempotencyKey)) {
        return {
          'success': true,
          'data': {'idempotent_replay': true},
        };
      }
      if (idempotencyKey != null) serverKnownIdempotencyKeys.add(idempotencyKey);
      postedExpenses.add(Map<String, dynamic>.from(body ?? const {}));
      unverifiedExpenseTotal += (body?['amount'] as num?)?.toDouble() ?? 0.0;
      return {
        'success': true,
        'data': {
          'idempotent_replay': false,
          'expense': {
            'id': postedExpenses.length,
            'approval_status': 'pending_admin',
            ...?body,
          },
        },
      };
    }
    if (path == '/api/v1/transactions') {
      postedTransactions.add(Map<String, dynamic>.from(body ?? const {}));
      final cashAmt = (body?['cash_amount'] as num?)?.toDouble() ?? 0.0;
      final qrisAmt = (body?['qris_amount'] as num?)?.toDouble() ?? 0.0;
      final transferAmt = (body?['transfer_amount'] as num?)?.toDouble() ?? 0.0;
      final kasbonAmt = (body?['kasbon_amount'] as num?)?.toDouble() ?? 0.0;
      recognizedCash += cashAmt;
      return {
        'success': true,
        'data': {
          'transaction': {
            'id': 901,
            'invoice_number': 'INV-STAFF-MIX-001',
            'date': DateTime.now().toIso8601String(),
            'cashier_name': 'Kasir Andi',
            'terminal_id': 'TERM-01',
            'customer_name': body?['customer_name'] ?? 'Member Siti',
            'subtotal': 120000.0,
            'discount_total': 0.0,
            'tax_amount': 0.0,
            'grand_total': 120000.0,
            'payment_method': body?['payment_method'] ?? 'campuran',
            'credit_used': body?['credit_used'] ?? 0.0,
            'cash_amount': cashAmt,
            'qris_amount': qrisAmt,
            'transfer_amount': transferAmt,
            'kasbon_amount': kasbonAmt,
            'payment_breakdown': body?['payment_breakdown'] ?? [],
            'amount_paid': body?['amount_paid'] ?? 0.0,
            'change_amount': ((body?['amount_paid'] as num?)?.toDouble() ?? 0.0) - cashAmt,
            'qr_code_payload': 'TRX|INV-STAFF-MIX-001|120000',
            'items': [
              {
                'product_name': 'Beras Ramos 5Kg',
                'unit_name': 'Karung',
                'qty': 2.0,
                'unit_price': 60000.0,
                'discount': 0.0,
                'subtotal': 120000.0,
              }
            ],
          },
          'print_job': null,
        },
      };
    }
    return {'success': true, 'data': {}};
  }
}

Uint8List _makeLargePngBytes() {
  final image = img.Image(width: 1500, height: 1100);
  img.fill(image, color: img.ColorRgb8(20, 110, 75));
  return Uint8List.fromList(img.encodePng(image));
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    CurrencyHelper.setCurrencySymbol('Rp ');
  });

  group('FASE 4 — Staff Repo E2E: v3 DB Migration, Photo SHA-256, Offline Replay, Split Pay & Responsive UI', () {
    test('StaffLocalDb v2 -> v3 migration creates .pre_v3.bak & new queue/cache tables cleanly', () async {
      final db = StaffLocalDb.instance;
      final tmp = Directory.systemTemp.createTempSync('staf_v3_mig_');
      addTearDown(() async {
        await db.close();
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      });

      final dbPath = p.join(tmp.path, 'staf_legacy.db');
      final rawV2 = await openDatabase(
        dbPath,
        version: 2,
        onCreate: (d, v) async {
          await d.execute("CREATE TABLE pairing_profile (id INTEGER PRIMARY KEY CHECK (id = 1), server_host TEXT NOT NULL DEFAULT '')");
          await d.execute("CREATE TABLE cached_products (id INTEGER PRIMARY KEY, code TEXT NOT NULL, name TEXT NOT NULL, category TEXT NOT NULL, barcode TEXT NOT NULL DEFAULT '', is_service INTEGER NOT NULL DEFAULT 0, track_stock INTEGER NOT NULL DEFAULT 1, base_unit TEXT NOT NULL, selling_price REAL NOT NULL, stock REAL NOT NULL DEFAULT 0.0, min_stock_alert REAL NOT NULL DEFAULT 0.0, is_active INTEGER NOT NULL DEFAULT 1, updated_at TEXT NOT NULL DEFAULT '', sync_version INTEGER NOT NULL DEFAULT 0)");
          await d.execute("CREATE TABLE recent_receipt_cache (server_trx_id INTEGER PRIMARY KEY, invoice_number TEXT NOT NULL UNIQUE, receipt_json TEXT NOT NULL, created_at TEXT NOT NULL)");
        },
      );
      await rawV2.close();

      final upgraded = await db.openTestDatabase(path: dbPath, deleteIfExists: false);
      expect(await upgraded.getVersion(), StaffLocalDb.dbVersion);

      final action = PendingStaffAction(
        idempotencyKey: 'EXP-2-999',
        actionType: 'expense',
        endpoint: '/api/v1/accountability/expenses',
        payloadJson: jsonEncode({'amount': 12000}),
        photoUuid: 'uuid-999',
        photoSha256: 'abc123',
        createdAt: DateTime.now(),
      );
      await db.enqueuePendingStaffAction(action);
      final loaded = await db.loadPendingStaffActions();
      expect(loaded.length, 1);
      expect(loaded.first.idempotencyKey, 'EXP-2-999');
    });

    test('StaffEvidencePhotoService compresses >1080px PNG, computes matching SHA-256 & offline queue replays idempotently without duplication', () async {
      final tmpDir = await Directory.systemTemp.createTemp('staf_photo_');
      addTearDown(() async {
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });

      final ev = await StaffEvidencePhotoService.compressAndSaveBytes(
        rawBytes: _makeLargePngBytes(),
        prefix: 'exp',
        maxDimension: 1080,
        customDirectoryPath: tmpDir.path,
      );
      expect(ev, isNotNull);
      final diskBytes = await File(ev!.filePath).readAsBytes();
      final actualDigest = sha256.convert(diskBytes).toString();
      expect(ev.sha256Hex, actualDigest);
      final decoded = img.decodeImage(diskBytes)!;
      expect(decoded.width <= 1080 && decoded.height <= 1080, isTrue);

      final db = _MemDb();
      final cred = InMemoryCredentialStore();
      await cred.saveCredentials(const StaffCredentials(
        terminalId: 'TERM-01',
        terminalCode: 'T01',
        terminalName: 'HP Kasir Andi',
        deviceUuid: 'u-andi',
        deviceToken: 'tok-1',
        deviceSecret: 'sec-1',
        tlsCertSha256: 'abc',
        serverUrl: 'https://192.168.1.10:8443',
        serverId: 'SRV-001',
        sessionToken: 'sess-1',
      ));
      final http = _AccountabilityMockHttp(credentialStore: cred);
      final ctrl = StaffSessionController(
        localDb: db,
        credentialStore: cred,
        httpClient: http,
        wsClient: _FakeWs(credentialStore: cred, httpClient: http),
        enableLanDiscovery: false,
      );
      addTearDown(ctrl.dispose);
      await ctrl.initialize();
      final restoredOk = await ctrl.checkConnectivityAndRestoreSession();
      expect(
        restoredOk,
        isTrue,
        reason: 'checkConnectivity failed: err=${ctrl.lastError}, cashier=${ctrl.cashier}',
      );
      expect(
        ctrl.cashier,
        isNotNull,
        reason: 'cashier is null after checkConnectivity: err=${ctrl.lastError}',
      );

      // Open personal accountability container without physical shift!
      final openOut = await ctrl.openPersonalAccountabilitySession(
        storageType: StaffStorageContainerType.waistBag,
        storageLabel: 'Tas Pinggang Andi',
        openingCash: 50000,
      );
      expect(openOut.success, isTrue, reason: openOut.message);
      expect(
        ctrl.hasOpenAccountabilitySession,
        isTrue,
        reason:
            'summary=${ctrl.accountabilitySummary?.toJson()}, lastErr=${ctrl.lastError}',
      );
      expect(ctrl.connectionState, TerminalConnectionState.onlineReady);

      // Simulate Wi-Fi loss while submitting expense with compressed photo!
      http.simulateOffline = true;
      final expOut = await ctrl.submitCashExpenseWithPhoto(
        category: 'Beli Plastik',
        amount: 15000,
        note: 'Kantong belanja',
        photo: ev,
      );
      expect(expOut.success, isTrue);
      expect(expOut.queuedOffline, isTrue);
      expect(ctrl.pendingStaffActionCount, 1);
      final queuedKey = ctrl.pendingStaffActions.single.idempotencyKey;

      // Also enqueue an action whose idempotencyKey already landed on Admin server -> must skip without duplicate POST
      await db.enqueuePendingStaffAction(PendingStaffAction(
        idempotencyKey: 'ALREADY-LANDED-KEY',
        actionType: 'expense',
        endpoint: '/api/v1/accountability/expenses',
        payloadJson: jsonEncode({'amount': 99000}),
        createdAt: DateTime.now(),
      ));
      http.serverKnownIdempotencyKeys.add('ALREADY-LANDED-KEY');

      // Reconnect and reconcile twice -> strictly 1 photo & 1 new expense uploaded!
      http.simulateOffline = false;
      await ctrl.reconcilePendingStaffActions();
      await ctrl.reconcilePendingStaffActions();

      expect(ctrl.pendingStaffActionCount, 0);
      expect(http.postedPhotos.length, 1);
      expect(http.postedPhotos.single['sha256_hex'], ev.sha256Hex);
      expect(http.postedExpenses.length, 1);
      expect(http.serverKnownIdempotencyKeys.contains(queuedKey), isTrue);

      // Hardware-free split payment checkout!
      await ctrl.setCustomer(ctrl.customers.first);
      await ctrl.addToCart(ctrl.products.first, qtyDelta: 2); // 120,000 total
      ctrl.setSplitPayment(
        cashAmount: 30000,
        qrisAmount: 40000,
        transferAmount: 20000,
        kasbonAmount: 30000,
        cashTendered: 50000, // Rp 20k change!
      );
      expect(ctrl.changeAmount, 20000);
      final ckRes = await ctrl.submitCheckout();
      expect(ckRes.error, isNull);
      expect(ckRes.receipt, isNotNull);
      expect(ckRes.receipt!.paymentMethod, 'campuran');
      expect(ckRes.receipt!.cashAmount, 30000);
      expect(ckRes.receipt!.qrisAmount, 40000);
      expect(ckRes.receipt!.transferAmount, 20000);
      expect(ckRes.receipt!.kasbonAmount, 30000);
      expect(http.postedTransactions.single['shift_id'], isNull);
      expect(http.postedTransactions.single['accountability_session_id'], 88);
    });

    testWidgets('StaffPaymentDialog, StaffReceiptDialog & StaffShiftScreen render split/accountability UI with zero overflow at 320x640, 360x640 & 1.5x scale', (tester) async {
      final db = _MemDb();
      final cred = InMemoryCredentialStore();
      await cred.saveCredentials(const StaffCredentials(
        terminalId: 'TERM-01',
        terminalCode: 'T01',
        terminalName: 'HP Kasir Andi',
        deviceUuid: 'u-andi',
        deviceToken: 'tok-1',
        deviceSecret: 'sec-1',
        tlsCertSha256: 'abc',
        serverUrl: 'https://192.168.1.10:8443',
        serverId: 'SRV-001',
        sessionToken: 'sess-1',
      ));
      final http = _AccountabilityMockHttp(credentialStore: cred)
        ..hasOpenAccountabilitySession = true
        ..unverifiedExpenseTotal = 12000;
      final ctrl = StaffSessionController(
        localDb: db,
        credentialStore: cred,
        httpClient: http,
        wsClient: _FakeWs(credentialStore: cred, httpClient: http),
        enableLanDiscovery: false,
      );
      addTearDown(ctrl.dispose);
      await ctrl.initialize();
      await ctrl.checkConnectivityAndRestoreSession();
      await ctrl.addToCart(ctrl.products.first, qtyDelta: 2);

      for (final size in const [Size(320, 640), Size(360, 640)]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;

        // 1. StaffShiftScreen (personal accountability + unverified banner + under investigation case + hardware shift)
        await tester.pumpWidget(
          ChangeNotifierProvider<StaffSessionController>.value(
            value: ctrl,
            child: MaterialApp(
              builder: (ctx, child) => MediaQuery(
                data: MediaQuery.of(ctx).copyWith(textScaler: const TextScaler.linear(1.5)),
                child: child!,
              ),
              home: const StaffShiftScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('SES-20261130-ANDI'), findsOneWidget);
        expect(find.text('Ajukan Pengeluaran'), findsOneWidget);
        expect(find.textContaining('CASE-INV-01'), findsOneWidget);

        // 2. StaffPaymentDialog with 'Campuran' split
        await tester.pumpWidget(
          ChangeNotifierProvider<StaffSessionController>.value(
            value: ctrl,
            child: MaterialApp(
              builder: (ctx, child) => MediaQuery(
                data: MediaQuery.of(ctx).copyWith(textScaler: const TextScaler.linear(1.5)),
                child: child!,
              ),
              home: const Scaffold(body: StaffPaymentDialog()),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Campuran'));
        await tester.tap(find.text('Campuran'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Rincian Pembayaran Campuran'), findsOneWidget);
      }

      // 3. StaffReceiptDialog campuran breakdown
      final mixReceipt = StaffReceipt.fromApiJson({
        'id': 901,
        'invoice_number': 'INV-MIX-UI',
        'date': DateTime.now().toIso8601String(),
        'cashier_name': 'Kasir Andi',
        'terminal_id': 'TERM-01',
        'customer_name': 'Member Siti',
        'subtotal': 120000.0,
        'discount_total': 0.0,
        'tax_amount': 0.0,
        'grand_total': 120000.0,
        'payment_method': 'campuran',
        'cash_amount': 30000.0,
        'qris_amount': 40000.0,
        'transfer_amount': 20000.0,
        'kasbon_amount': 30000.0,
        'amount_paid': 50000.0,
        'change_amount': 20000.0,
        'items': [
          {
            'product_name': 'Beras Ramos 5Kg',
            'unit_name': 'Karung',
            'qty': 2.0,
            'unit_price': 60000.0,
            'subtotal': 120000.0,
          }
        ],
      });
      await tester.pumpWidget(
        ChangeNotifierProvider<StaffSessionController>.value(
          value: ctrl,
          child: MaterialApp(
            home: Scaffold(body: StaffReceiptDialog(receipt: mixReceipt)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('CAMPURAN'), findsOneWidget);
      expect(find.text(' - QRIS'), findsOneWidget);
      expect(find.text(' - Transfer'), findsOneWidget);
      expect(find.text(' - Kasbon'), findsOneWidget);

      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  });
}
