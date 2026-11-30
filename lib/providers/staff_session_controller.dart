import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../../core/network/lan_discovery_client.dart';
import '../../core/network/lan_http_client.dart';
import '../core/services/staff_evidence_photo_service.dart';
import '../../core/network/lan_ws_client.dart';
import '../../core/promo/staff_promo_engine.dart';
import '../../core/security/request_signer.dart';
import '../../core/security/secure_credential_store.dart';
import '../../core/utils/format_and_scan_helpers.dart';
import '../../data/local/staff_local_db.dart';
import '../../data/models/staff_models.dart';

enum TerminalConnectionState {
  unpaired,
  pairedOffline,
  connectedNoSession,
  onlineReady,
  shiftClosed,
  revoked,
}

enum StaffNetworkStatus {
  routerOnline,
  hotspotBackup,
  connecting,
  reconnecting,
  offline,
  serverUnavailable,
}

extension StaffNetworkStatusLabel on StaffNetworkStatus {
  String get displayLabel {
    switch (this) {
      case StaffNetworkStatus.routerOnline:
        return 'Router Online';
      case StaffNetworkStatus.hotspotBackup:
        return 'Hotspot Cadangan';
      case StaffNetworkStatus.connecting:
        return 'Connecting';
      case StaffNetworkStatus.reconnecting:
        return 'Reconnecting';
      case StaffNetworkStatus.offline:
        return 'Offline';
      case StaffNetworkStatus.serverUnavailable:
        return 'Server Tidak Tersedia';
    }
  }
}


class AccountabilityActionOutcome {
  final bool success;
  final bool queuedOffline;
  final String message;

  const AccountabilityActionOutcome({
    required this.success,
    this.queuedOffline = false,
    required this.message,
  });
}

class StaffSessionController extends ChangeNotifier {
  final SecureCredentialStore _credStore;
  final StaffLocalDb _localDb;
  final LanHttpClient httpClient;
  late final LanWsClient wsClient;
  final LanDiscoveryClient _discoveryClient;
  final bool enableLanDiscovery;
  final Uuid _uuid = const Uuid();

  StaffCredentials? _credentials;
  StaffCashier? _cashier;
  StaffShift? _currentShift;
  StaffCashRegister? _assignedRegister;
  List<StaffCashRegister> _registers = [];

  List<StaffProduct> _products = [];
  List<StaffPromo> _promos = [];
  List<StaffCustomer> _customers = [];
  List<StaffCartItem> _cartItems = [];
  List<StaffHeldOrder> _heldOrders = [];
  List<StaffReceipt> _recentReceipts = [];

  String _storeName = 'KasirToko';
  String _storeAddress = '';
  String _storePhone = '';
  String _drawerMode = 'SHARED_DRAWER';
  bool _taxEnabled = false;
  double _taxRate = 0.0;
  bool _allowAutoOpenDrawer = false;
  bool _allowManualOpenDrawer = false;
  bool _autoPrintStaffTransactions = true;
  int _lastSyncVersion = 0;
  String _activeNetworkMode = 'primary_router';
  List<Map<String, dynamic>> _serverEndpoints = const [];

  int? _customerId;
  String _customerName = 'Pelanggan Umum';
  String _customerPhone = '';
  StaffPromo? _selectedPromo;
  bool _promoOptOut = false;
  StaffPromoEvaluationResult _promoEvaluation = StaffPromoEvaluationResult.empty;
  double _manualDiscount = 0.0;
  String _paymentMethod = 'tunai';
  double _creditUsed = 0.0;
  double _amountPaid = 0.0;
  double _splitCashAmount = 0.0;
  double _splitQrisAmount = 0.0;
  double _splitTransferAmount = 0.0;
  double _splitKasbonAmount = 0.0;
  StaffAccountabilitySummary? _accountabilitySummary;
  List<PendingStaffAction> _pendingStaffActions = const [];
  bool _accountabilityBusy = false;
  Timer? _failbackTimer;

  bool _wsConnected = false;
  bool _adminReachable = false;
  bool _isConnecting = false;
  bool _isReconnecting = false;
  bool _serverUnavailableFlag = false;
  bool _isCheckingOut = false;
  bool _isSyncing = false;
  bool _revokedFlag = false;
  String? _statusMessage;
  String? _lastError;

  StreamSubscription<WsServerEvent>? _wsEventSub;
  StreamSubscription<bool>? _wsStateSub;

  StaffSessionController({
    SecureCredentialStore? credentialStore,
    StaffLocalDb? localDb,
    LanHttpClient? httpClient,
    LanWsClient? wsClient,
    LanDiscoveryClient? discoveryClient,
    this.enableLanDiscovery = true,
  })  : _credStore = credentialStore ?? AndroidKeystoreCredentialStore(),
        _localDb = localDb ?? StaffLocalDb.instance,
        _discoveryClient = discoveryClient ?? LanDiscoveryClient(),
        httpClient = httpClient ??
            LanHttpClient(
              credentialStore: credentialStore ?? AndroidKeystoreCredentialStore(),
            ) {
    this.wsClient = wsClient ??
        LanWsClient(
          credentialStore: _credStore,
          httpClient: this.httpClient,
        );
    this.wsClient.onReconnectProbeNeeded = _probeBestEndpointForWsReconnect;
    _attachWsListeners();
  }

  // ==================== GETTERS ====================
  StaffCredentials? get credentials => _credentials;
  StaffCashier? get cashier => _cashier;
  StaffShift? get currentShift => _currentShift;
  StaffCashRegister? get assignedRegister => _assignedRegister;
  List<StaffCashRegister> get registers => _registers;

  List<StaffProduct> get products => _products;
  List<StaffPromo> get promos => _promos;
  List<StaffCustomer> get customers => _customers;
  List<StaffCartItem> get cartItems => _cartItems;
  List<StaffCartItem> get bonusCartItems => _promoEvaluation.bonusItems;
  List<StaffCartItem> get displayCartItems => [..._cartItems, ..._promoEvaluation.bonusItems];
  List<StaffAppliedPromoDetail> get appliedPromos => _promoEvaluation.appliedPromos;
  List<StaffHeldOrder> get heldOrders => _heldOrders;
  List<StaffReceipt> get recentReceipts => _recentReceipts;

  String get storeName => _storeName;
  String get storeAddress => _storeAddress;
  String get storePhone => _storePhone;
  String get drawerMode => _drawerMode;
  bool get taxEnabled => _taxEnabled;
  double get taxRate => _taxRate;
  bool get allowAutoOpenDrawer => _allowAutoOpenDrawer;
  bool get allowManualOpenDrawer => _allowManualOpenDrawer;
  bool get autoPrintStaffTransactions => _autoPrintStaffTransactions;
  int get lastSyncVersion => _lastSyncVersion;
  String get serverId => _credentials?.serverId ?? '';
  String get activeNetworkMode => _activeNetworkMode;
  List<Map<String, dynamic>> get serverEndpoints => _serverEndpoints;

  int? get customerId => _customerId;
  String get customerName => _customerName;
  String get customerPhone => _customerPhone;
  StaffPromo? get selectedPromo => _selectedPromo;
  bool get promoOptOut => _promoOptOut;
  double get promoFreeValue => _promoEvaluation.totalFreeGoodsValue;
  String get appliedPromoLabel => _promoEvaluation.primaryPromoName;
  double get manualDiscount => _manualDiscount;
  String get paymentMethod => _paymentMethod;
  double get creditUsed => _creditUsed;
  double get amountPaid => _amountPaid;

  bool get wsConnected => _wsConnected;
  bool get adminReachable => _adminReachable;
  bool get isConnecting => _isConnecting || wsClient.isConnecting;
  bool get isReconnecting => _isReconnecting || (!_adminReachable && wsClient.isReconnecting);
  bool get serverUnavailable => _serverUnavailableFlag;
  bool get isCheckingOut => _isCheckingOut;
  bool get isSyncing => _isSyncing;
  String? get statusMessage => _statusMessage;
  String? get lastError => _lastError;

  StaffNetworkStatus get networkStatus {
    if (isConnecting) return StaffNetworkStatus.connecting;
    if (_adminReachable || _wsConnected) {
      return _activeNetworkMode == 'backup_hotspot'
          ? StaffNetworkStatus.hotspotBackup
          : StaffNetworkStatus.routerOnline;
    }
    if (isReconnecting) return StaffNetworkStatus.reconnecting;
    return _serverUnavailableFlag
        ? StaffNetworkStatus.serverUnavailable
        : StaffNetworkStatus.offline;
  }

  TerminalConnectionState get connectionState {
    if (_revokedFlag) return TerminalConnectionState.revoked;
    if (_credentials == null || !_credentials!.isPaired) {
      return TerminalConnectionState.unpaired;
    }
    if (!_adminReachable && !_wsConnected) {
      return TerminalConnectionState.pairedOffline;
    }
    if (_cashier == null ||
        _credentials!.sessionToken == null ||
        _credentials!.sessionToken!.isEmpty) {
      return TerminalConnectionState.connectedNoSession;
    }
    if ((_currentShift == null || !_currentShift!.isOpen) &&
        !hasOpenAccountabilitySession) {
      return TerminalConnectionState.shiftClosed;
    }
    return TerminalConnectionState.onlineReady;
  }

  /// HARD RULE: Checkout is STRICTLY allowed ONLY when Admin is reachable, session is valid,
  /// shift is open, and cart is not empty. Never create local offline finalized transactions!
  bool get canSubmitCheckout =>
      connectionState == TerminalConnectionState.onlineReady &&
      _cartItems.isNotEmpty &&
      !_isCheckingOut;

  double get subtotal => _cartItems.fold(0.0, (s, e) => s + e.subtotal);

  double get promoDiscount => _promoEvaluation.totalCartDiscount;

  void _recalculatePromos({DateTime? atTime}) {
    final categories = <int, String>{};
    final stocks = <int, double>{};
    for (final p in _products) {
      if (p.category.isNotEmpty) categories[p.id] = p.category;
      if (p.managesStock) stocks[p.id] = p.stock;
    }
    _promoEvaluation = StaffPromoEngine.evaluate(
      paidItems: _cartItems,
      promos: _promos,
      productCategoriesById: categories,
      availableStockByProductId: stocks,
      selectedPromo: _selectedPromo,
      promoOptOut: _promoOptOut,
      atTime: atTime,
    );
  }

  double get discountTotal => (_manualDiscount + promoDiscount).clamp(0.0, subtotal);
  double get discountedSubtotal => (subtotal - discountTotal).clamp(0.0, subtotal);
  double get taxAmount =>
      (_taxEnabled && _taxRate > 0) ? discountedSubtotal * (_taxRate / 100.0) : 0.0;
  double get grandTotal => discountedSubtotal + taxAmount;
  double get netPayable => (grandTotal - _creditUsed).clamp(0.0, grandTotal);
  double get splitCashAmount => _splitCashAmount;
  double get splitQrisAmount => _splitQrisAmount;
  double get splitTransferAmount => _splitTransferAmount;
  double get splitKasbonAmount => _splitKasbonAmount;
  StaffAccountabilitySummary? get accountabilitySummary => _accountabilitySummary;
  StaffAccountabilitySession? get openAccountabilitySession =>
      _accountabilitySummary?.openSession;
  bool get hasOpenAccountabilitySession =>
      _accountabilitySummary?.openSession?.isOpen ?? false;
  List<PendingStaffAction> get pendingStaffActions => _pendingStaffActions;
  int get pendingStaffActionCount => _pendingStaffActions.length;
  bool get accountabilityBusy => _accountabilityBusy;

  double get changeAmount {
    if (_paymentMethod == 'campuran') {
      if (_splitCashAmount <= 0.001) return 0.0;
      final chg = _amountPaid - _splitCashAmount;
      return chg > 0 ? chg : 0.0;
    }
    if (_paymentMethod != 'tunai') return 0.0;
    final chg = _amountPaid - netPayable;
    return chg > 0 ? chg : 0.0;
  }

  // ==================== LIFECYCLE & INITIALIZATION ====================

  Future<void> initialize() async {
    _credentials = await _credStore.loadCredentials();
    await _loadLocalState();
    if (_credentials != null && _credentials!.isPaired) {
      await checkConnectivityAndRestoreSession();
    }
    notifyListeners();
  }

  Future<void> _loadLocalState() async {
    final prof = await _localDb.getPairingProfile();
    if (prof != null) {
      _storeName = (prof['store_name'] ?? _storeName).toString();
      _storeAddress = (prof['store_address'] ?? '').toString();
      _storePhone = (prof['store_phone'] ?? '').toString();
      _drawerMode = (prof['drawer_mode'] ?? 'SHARED_DRAWER').toString();
      _taxEnabled = (prof['tax_enabled'] ?? 0) == 1;
      _taxRate = (prof['tax_rate'] as num?)?.toDouble() ?? 0.0;
      _allowAutoOpenDrawer = (prof['allow_auto_open_drawer'] ?? 0) == 1;
      _allowManualOpenDrawer = (prof['allow_manual_open_drawer'] ?? 0) == 1;
      _lastSyncVersion = (prof['last_sync_version'] as num?)?.toInt() ?? 0;
      CurrencyHelper.setCurrencySymbol((prof['currency_symbol'] ?? 'Rp ').toString());
    }

    _products = await _localDb.getCachedProducts();
    _promos = await _localDb.getCachedPromos();
    _customers = await _localDb.getCachedCustomers();
    _heldOrders = await _localDb.loadHeldOrders();
    _recentReceipts = await _localDb.loadCachedRecentReceipts();
    _pendingStaffActions = await _localDb.loadPendingStaffActions();
    if (_cashier != null) {
      _accountabilitySummary = await _localDb.loadCachedAccountabilitySummary(_cashier!.id);
    }

    final savedCart = await _localDb.loadActiveCart();
    if (savedCart != null) {
      _cartItems = savedCart.items;
      _customerId = savedCart.customerId;
      _customerName = savedCart.customerName;
      _customerPhone = savedCart.customerPhone;
      _manualDiscount = savedCart.manualDiscount;
      _promoOptOut = savedCart.promoOptOut;
      if (savedCart.selectedPromoId != null) {
        _selectedPromo = _promos.where((p) => p.id == savedCart.selectedPromoId).firstOrNull;
      }
    }
    _recalculatePromos();
  }

  void _attachWsListeners() {
    _wsStateSub = wsClient.connectionStates.listen((connected) {
      final wasConnected = _wsConnected;
      _wsConnected = connected;
      if (connected) {
        _adminReachable = true;
        _isReconnecting = false;
        _serverUnavailableFlag = false;
      } else if (wasConnected) {
        _adminReachable = false;
        _isReconnecting = wsClient.isReconnecting;
        _serverUnavailableFlag = true;
      }
      notifyListeners();
    });

    _wsEventSub = wsClient.events.listen((evt) async {
      switch (evt.type) {
        case 'hello':
          _adminReachable = true;
          _wsConnected = true;
          _isReconnecting = false;
          _serverUnavailableFlag = false;
          unawaited(_absorbServerTopology(evt.data));
          final remoteVer = (evt.data['sync_version'] as num?)?.toInt() ?? 0;
          if (remoteVer > _lastSyncVersion) {
            unawaited(syncCatalogIncremental());
          }
          unawaited(refreshShiftAndRegisters());
          unawaited(reconcilePendingCheckoutIntents());
          unawaited(refreshAccountabilitySummary());
          unawaited(reconcilePendingStaffActions());
          break;
        case 'pong':
          _adminReachable = true;
          unawaited(_absorbServerTopology(evt.data));
          final remoteVer = (evt.data['sync_version'] as num?)?.toInt() ?? 0;
          if (remoteVer > _lastSyncVersion) {
            unawaited(syncCatalogIncremental());
          }
          break;
        case 'stock_updated':
        case 'catalog_changed':
          unawaited(syncCatalogIncremental());
          break;
        case 'promo_changed':
          unawaited(syncPromos());
          break;
        case 'customer_changed':
          unawaited(syncCustomers());
          break;
        case 'settings_changed':
          unawaited(syncBootstrapAndCert());
          break;
        case 'shift_changed':
          unawaited(refreshShiftAndRegisters());
          unawaited(refreshAccountabilitySummary());
          break;
        case 'accountability_updated':
          unawaited(refreshAccountabilitySummary());
          break;
        case 'terminal_policy_updated':
          unawaited(syncBootstrapAndCert());
          break;
        case 'session_revoked':
          await _handleLocalSessionClear(
            message: (evt.data['reason'] ?? 'Sesi berakhir. Silakan login ulang.').toString(),
          );
          break;
        case 'terminal_revoked':
          await _handleRevokedByServer();
          break;
        case 'server_stopping':
          _adminReachable = false;
          _wsConnected = false;
          _serverUnavailableFlag = true;
          _statusMessage = 'Server POS Admin dimatikan.';
          notifyListeners();
          break;
      }
    });
  }

  Future<void> _absorbServerTopology(Map<String, dynamic> payload) async {
    if (_credentials == null) return;
    final srvId = (payload['server_id'] ?? '').toString().trim();
    final mode = (payload['network_mode'] ?? '').toString().trim();
    if (mode.isNotEmpty) {
      _activeNetworkMode = mode;
    }

    String primaryUrl = _credentials!.primaryServerUrl;
    String backupUrl = _credentials!.backupServerUrl;
    final candidates = <String>{
      _credentials!.serverUrl,
      if (primaryUrl.isNotEmpty) primaryUrl,
      if (backupUrl.isNotEmpty) backupUrl,
      ..._credentials!.candidateServerUrls,
    };

    final rawEndpoints = payload['endpoints'];
    if (rawEndpoints is List) {
      final parsed = <Map<String, dynamic>>[];
      for (final raw in rawEndpoints) {
        if (raw is! Map) continue;
        final map = Map<String, dynamic>.from(raw);
        parsed.add(map);
        final url = (map['base_url'] ?? '').toString().trim();
        final pType = (map['profile_type'] ?? '').toString().trim();
        if (url.isNotEmpty) {
          candidates.add(url);
          if (pType == 'primary_router') primaryUrl = url;
          if (pType == 'backup_hotspot') backupUrl = url;
        }
      }
      _serverEndpoints = parsed;
    }

    final cleanCandidates = candidates.where((u) => u.isNotEmpty).toList();
    final changed = (srvId.isNotEmpty && srvId != _credentials!.serverId) ||
        primaryUrl != _credentials!.primaryServerUrl ||
        backupUrl != _credentials!.backupServerUrl ||
        cleanCandidates.length != _credentials!.candidateServerUrls.length;

    if (changed) {
      _credentials = _credentials!.copyWith(
        serverId: srvId.isNotEmpty ? srvId : _credentials!.serverId,
        primaryServerUrl: primaryUrl,
        backupServerUrl: backupUrl,
        candidateServerUrls: cleanCandidates,
      );
      await _credStore.saveCredentials(_credentials!);
    }
    _syncFailbackTimerState();
  }

  void _syncFailbackTimerState() {
    final shouldMonitor = _credentials != null &&
        _credentials!.isPaired &&
        _credentials!.primaryServerUrl.isNotEmpty &&
        _activeNetworkMode == 'backup_hotspot';
    if (!shouldMonitor) {
      _failbackTimer?.cancel();
      _failbackTimer = null;
      return;
    }
    _failbackTimer ??= Timer.periodic(const Duration(seconds: 20), (_) {
      unawaited(tryFailbackToPrimaryRouter());
    });
  }

  /// Otomatis mendeteksi saat Router Toko Utama kembali online ketika terminal
  /// sedang berjalan pada mode `backup_hotspot`, memverifikasi sertifikat TLS &
  /// `server_id`, lalu kembali ke Router Utama tanpa menghapus keranjang/sesi.
  Future<bool> tryFailbackToPrimaryRouter() async {
    final creds = _credentials;
    if (creds == null ||
        !creds.isPaired ||
        _activeNetworkMode != 'backup_hotspot' ||
        _isCheckingOut ||
        _isConnecting) {
      return false;
    }
    final primaryUrl = creds.primaryServerUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (primaryUrl.isEmpty || primaryUrl == creds.serverUrl) {
      return false;
    }

    try {
      httpClient.setPinnedFingerprints(
        primarySha256: creds.tlsCertSha256,
        nextSha256: creds.nextCertSha256,
      );
      final hasRotatedBackupCert =
          creds.nextCertSha256 != null && creds.nextCertSha256!.isNotEmpty;
      final health = await httpClient.checkHealthVerified(
        baseUrl: primaryUrl,
        expectedSha256: hasRotatedBackupCert ? null : creds.tlsCertSha256,
        expectedServerId: creds.serverId.isNotEmpty ? creds.serverId : null,
      );
      final mode = (health['network_mode'] ?? 'primary_router').toString().trim();
      if (mode == 'backup_hotspot') {
        return false;
      }

      await _persistWinningEndpoint(primaryUrl, health);
      _adminReachable = true;
      _serverUnavailableFlag = false;
      _statusMessage = 'Router Utama kembali aktif. Otomatis berpindah ke $primaryUrl.';
      unawaited(wsClient.connect());
      unawaited(reconcilePendingCheckoutIntents());
      unawaited(syncCatalogIncremental());
      unawaited(syncPromos());
      notifyListeners();
      return true;
    } catch (_) {
      return false;
    }
  }

  // ==================== PAIRING & FAILOVER CONNECTIVITY ====================

  Future<bool> pairUsingQrOrManual({
    required String host,
    required int port,
    required String pairingCode,
    required String deviceName,
    String? fullCertSha256,
    String? shortPin,
    List<String> extraCandidateUrls = const [],
    String? expectedServerId,
  }) async {
    _lastError = null;
    _revokedFlag = false;
    notifyListeners();
    final baseUrl = 'https://${host.trim()}:$port';

    try {
      final health = await httpClient.checkHealthVerified(
        baseUrl: baseUrl,
        expectedSha256: fullCertSha256,
        expectedShortPin: shortPin,
        expectedServerId: expectedServerId,
      );
      final deviceUuid = _credentials?.deviceUuid.isNotEmpty == true
          ? _credentials!.deviceUuid
          : _uuid.v4();
      final model = await _credStore.getDeviceModel();

      final data = await httpClient.pairTerminal(
        baseUrl: baseUrl,
        pairingCode: pairingCode,
        deviceName: deviceName,
        deviceModel: model,
        deviceUuid: deviceUuid,
        expectedSha256: fullCertSha256,
        expectedShortPin: shortPin,
      );

      final certSha = (data['cert_sha256'] ?? fullCertSha256 ?? '').toString().toLowerCase();
      final serverIdVal = (data['server_id'] ?? health['server_id'] ?? expectedServerId ?? '').toString().trim();

      String primaryUrl = '';
      String backupUrl = '';
      final candidates = <String>{baseUrl, ...extraCandidateUrls};
      for (final source in [data['endpoints'], health['endpoints']]) {
        if (source is List) {
          for (final e in source) {
            if (e is! Map) continue;
            final u = (e['base_url'] ?? '').toString().trim();
            final pType = (e['profile_type'] ?? '').toString().trim();
            if (u.isNotEmpty) {
              candidates.add(u);
              if (pType == 'primary_router') primaryUrl = u;
              if (pType == 'backup_hotspot') backupUrl = u;
            }
          }
        }
      }

      final nextCreds = StaffCredentials(
        terminalId: (data['terminal_id'] ?? '').toString(),
        terminalCode: (data['terminal_code'] ?? data['terminal_id'] ?? '').toString(),
        terminalName: (data['terminal_name'] ?? deviceName).toString(),
        deviceUuid: deviceUuid,
        deviceToken: (data['device_token'] ?? '').toString(),
        deviceSecret: (data['device_secret'] ?? '').toString(),
        tlsCertSha256: certSha,
        serverUrl: baseUrl,
        serverId: serverIdVal,
        primaryServerUrl: primaryUrl,
        backupServerUrl: backupUrl,
        candidateServerUrls: candidates.where((u) => u.isNotEmpty).toList(),
      );
      await _credStore.saveCredentials(nextCreds);
      _credentials = nextCreds;
      _adminReachable = true;
      _serverUnavailableFlag = false;
      _activeNetworkMode = (data['network_mode'] ?? health['network_mode'] ?? 'primary_router').toString();
      _storeName = (data['store_name'] ?? health['store_name'] ?? _storeName).toString();
      _drawerMode = (data['drawer_mode'] ?? 'SHARED_DRAWER').toString();
      _allowAutoOpenDrawer = data['allow_auto_open_drawer'] == true;
      _allowManualOpenDrawer = data['allow_manual_open_drawer'] == true;

      await _localDb.savePairingProfile({
        'server_host': host.trim(),
        'server_port': port,
        'store_name': _storeName,
        'drawer_mode': _drawerMode,
        'assigned_register_id': data['assigned_cash_register_id'],
        'allow_auto_open_drawer': _allowAutoOpenDrawer ? 1 : 0,
        'allow_manual_open_drawer': _allowManualOpenDrawer ? 1 : 0,
        'last_sync_version': 0,
      });

      await _absorbServerTopology(data);
      notifyListeners();
      return true;
    } catch (e) {
      _lastError = _friendlyError(e);
      notifyListeners();
      return false;
    }
  }

  Future<bool> pairFromQrPayload(String rawQrJson, {required String deviceName}) async {
    try {
      final map = jsonDecode(rawQrJson.trim()) as Map<String, dynamic>;
      final port = (map['port'] as num?)?.toInt() ?? 8443;
      final ips = ((map['ips'] as List<dynamic>?) ?? const ['127.0.0.1'])
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toList();
      final candidateUrls = <String>[
        for (final ip in ips) 'https://$ip:$port',
        if (map['endpoints'] is List)
          for (final e in (map['endpoints'] as List<dynamic>))
            if (e is Map && (e['base_url'] ?? '').toString().trim().isNotEmpty)
              (e['base_url'] ?? '').toString().trim(),
      ];
      final code = (map['pairing_code'] ?? '').toString();
      final certSha = (map['cert_sha256'] ?? '').toString();
      final shortPin = (map['short_pin'] ?? '').toString();
      final expectedServerId = (map['server_id'] ?? '').toString().trim();
      for (final rawUrl in candidateUrls.toSet()) {
        final uri = Uri.tryParse(rawUrl);
        if (uri == null || uri.host.isEmpty) continue;
        final ok = await pairUsingQrOrManual(
          host: uri.host,
          port: uri.hasPort ? uri.port : port,
          pairingCode: code,
          deviceName: deviceName,
          fullCertSha256: certSha.isNotEmpty ? certSha : null,
          shortPin: shortPin.isNotEmpty ? shortPin : null,
          extraCandidateUrls: candidateUrls,
          expectedServerId: expectedServerId.isNotEmpty ? expectedServerId : null,
        );
        if (ok) return true;
      }
      return false;
    } catch (e) {
      _lastError = 'Format QR Pairing tidak valid: $e';
      notifyListeners();
      return false;
    }
  }

  /// Manually updates the Admin IP/Port endpoint without clearing pairing or session,
  /// while still strictly enforcing TLS SHA-256 pinning and persistent `server_id`.
  Future<bool> updateServerEndpointManually({
    required String host,
    int? port,
  }) async {
    if (_credentials == null || !_credentials!.isPaired) return false;
    final cleanHost = host.trim();
    if (cleanHost.isEmpty) {
      _lastError = 'Alamat IP Server Admin wajib diisi.';
      notifyListeners();
      return false;
    }
    return checkConnectivityAndRestoreSession(
      manualHostOverride: cleanHost,
      manualPortOverride: port,
    );
  }

  Future<void> _probeBestEndpointForWsReconnect() async {
    if (_credentials == null || !_credentials!.isPaired) return;
    await _discoverAndSelectReachableEndpoint();
  }

  Future<({String url, Map<String, dynamic> health})?> _discoverAndSelectReachableEndpoint({
    String? manualHostOverride,
    int? manualPortOverride,
  }) async {
    final creds = _credentials;
    if (creds == null || !creds.isPaired) return null;

    httpClient.setPinnedFingerprints(
      primarySha256: creds.tlsCertSha256,
      nextSha256: creds.nextCertSha256,
    );
    final hasRotatedBackupCert =
        creds.nextCertSha256 != null && creds.nextCertSha256!.isNotEmpty;
    final strictPrimarySha = hasRotatedBackupCert ? null : creds.tlsCertSha256;
    final baseUri = Uri.tryParse(creds.serverUrl);
    final defaultPort = baseUri?.hasPort == true ? baseUri!.port : 8443;

    final orderedUrls = <String>[];
    void addCandidate(String u) {
      final clean = u.trim().replaceAll(RegExp(r'/+$'), '');
      if (clean.isNotEmpty && !orderedUrls.contains(clean)) {
        orderedUrls.add(clean);
      }
    }

    if (manualHostOverride != null && manualHostOverride.trim().isNotEmpty) {
      addCandidate('https://${manualHostOverride.trim()}:${manualPortOverride ?? defaultPort}');
    }
    addCandidate(creds.serverUrl);
    addCandidate(creds.primaryServerUrl);
    addCandidate(creds.backupServerUrl);
    for (final c in creds.candidateServerUrls) {
      addCandidate(c);
    }

    var sawUnavailableHint = false;
    Object? lastSecurityOrConnectErr;

    Future<({String url, Map<String, dynamic> health})?> tryUrl(String candidateUrl) async {
      try {
        final health = await httpClient.checkHealthVerified(
          baseUrl: candidateUrl,
          expectedSha256: strictPrimarySha,
          expectedServerId: creds.serverId.isNotEmpty ? creds.serverId : null,
        );
        return (url: candidateUrl, health: health);
      } on LanApiException {
        rethrow;
      } on LanNetworkException catch (e) {
        if (e.isCertificateMismatch || e.isServerIdMismatch) {
          sawUnavailableHint = true;
          lastSecurityOrConnectErr = e;
        } else {
          final lower = e.message.toLowerCase();
          if (lower.contains('refused') ||
              lower.contains('timeout') ||
              lower.contains('ditolak') ||
              lower.contains('111') ||
              lower.contains('10061')) {
            sawUnavailableHint = true;
          }
          lastSecurityOrConnectErr ??= e;
        }
        return null;
      } catch (e) {
        lastSecurityOrConnectErr ??= e;
        return null;
      }
    }

    for (final url in List<String>.from(orderedUrls)) {
      final hit = await tryUrl(url);
      if (hit != null) {
        await _persistWinningEndpoint(hit.url, hit.health);
        return hit;
      }
    }

    final shouldDiscoverLan = enableLanDiscovery &&
        (creds.serverId.isNotEmpty ||
            creds.primaryServerUrl.isNotEmpty ||
            creds.backupServerUrl.isNotEmpty ||
            creds.candidateServerUrls.any((u) => u != creds.serverUrl));

    if (shouldDiscoverLan && (manualHostOverride == null || manualHostOverride.isEmpty)) {
      _isReconnecting = true;
      notifyListeners();

      final udpDiscovered = await _discoveryClient.discover(
        expectedServerId: creds.serverId,
      );
      final dynamicUrls = <String>[];
      for (final d in udpDiscovered) {
        for (final u in d.httpsUrls) {
          if (!orderedUrls.contains(u) && !dynamicUrls.contains(u)) {
            dynamicUrls.add(u);
          }
        }
      }
      final gwUrls = await _discoveryClient.inferSubnetGatewayUrls(port: defaultPort);
      for (final u in gwUrls) {
        if (!orderedUrls.contains(u) && !dynamicUrls.contains(u)) {
          dynamicUrls.add(u);
        }
      }

      for (final url in dynamicUrls) {
        final hit = await tryUrl(url);
        if (hit != null) {
          await _persistWinningEndpoint(hit.url, hit.health);
          return hit;
        }
      }

      if (!sawUnavailableHint) {
        try {
          final intfs = await NetworkInterface.list(
            type: InternetAddressType.IPv4,
            includeLoopback: false,
            includeLinkLocal: false,
          );
          if (intfs.any((i) => i.addresses.isNotEmpty)) {
            sawUnavailableHint = true;
          }
        } catch (_) {}
      }
    }

    _adminReachable = false;
    _wsConnected = false;
    _serverUnavailableFlag = sawUnavailableHint;
    if (lastSecurityOrConnectErr is LanNetworkException &&
        ((lastSecurityOrConnectErr as LanNetworkException).isCertificateMismatch ||
            (lastSecurityOrConnectErr as LanNetworkException).isServerIdMismatch)) {
      _lastError = lastSecurityOrConnectErr.toString();
    }
    return null;
  }

  Future<void> _persistWinningEndpoint(String winningUrl, Map<String, dynamic> health) async {
    if (_credentials == null) return;
    final mode = (health['network_mode'] ?? '').toString().trim();
    if (mode.isNotEmpty) {
      _activeNetworkMode = mode;
    } else if (_credentials!.backupServerUrl.isNotEmpty &&
        winningUrl == _credentials!.backupServerUrl) {
      _activeNetworkMode = 'backup_hotspot';
    } else {
      _activeNetworkMode = 'primary_router';
    }

    final candidates = <String>{
      winningUrl,
      if (_credentials!.primaryServerUrl.isNotEmpty) _credentials!.primaryServerUrl,
      if (_credentials!.backupServerUrl.isNotEmpty) _credentials!.backupServerUrl,
      ..._credentials!.candidateServerUrls,
    }.where((u) => u.isNotEmpty).toList();

    if (winningUrl != _credentials!.serverUrl ||
        candidates.length != _credentials!.candidateServerUrls.length) {
      _credentials = _credentials!.copyWith(
        serverUrl: winningUrl,
        candidateServerUrls: candidates,
      );
      await _credStore.saveCredentials(_credentials!);
    }
    await _absorbServerTopology(health);
    _syncFailbackTimerState();
    _statusMessage = _activeNetworkMode == 'backup_hotspot'
        ? 'Terhubung melalui Hotspot Cadangan ($winningUrl).'
        : 'Terhubung melalui Router Utama ($winningUrl).';
  }

  Future<bool> checkConnectivityAndRestoreSession({
    String? manualHostOverride,
    int? manualPortOverride,
  }) async {
    if (_credentials == null || !_credentials!.isPaired) return false;
    _isConnecting = true;
    _lastError = null;
    notifyListeners();
    try {
      final probe = await _discoverAndSelectReachableEndpoint(
        manualHostOverride: manualHostOverride,
        manualPortOverride: manualPortOverride,
      );
      if (probe == null) {
        return false;
      }

      _adminReachable = true;
      _serverUnavailableFlag = false;
      _isReconnecting = false;

      // Refresh pinned cert rotation info before issuing device calls
      final certRes = await httpClient.get('/api/v1/security/cert-info', requireSession: false);
      final certData = Map<String, dynamic>.from(certRes['data'] as Map);
      final nextSha = certData['next_cert_sha256']?.toString();
      if (nextSha != null && nextSha.isNotEmpty) {
        _credentials = _credentials!.copyWith(nextCertSha256: nextSha);
        await _credStore.saveCredentials(_credentials!);
      }

      if (_credentials!.sessionToken != null && _credentials!.sessionToken!.isNotEmpty) {
        try {
          final meRes = await httpClient.get('/api/v1/auth/me');
          final meData = Map<String, dynamic>.from(meRes['data'] as Map);
          await _absorbServerTopology(meData);
          _cashier = StaffCashier.fromMap(Map<String, dynamic>.from(meData['cashier'] as Map));
          _drawerMode = (meData['drawer_mode'] ?? _drawerMode).toString();
          _currentShift = meData['current_shift'] is Map
              ? StaffShift.fromMap(Map<String, dynamic>.from(meData['current_shift'] as Map))
              : null;
          await _afterSessionAuthenticated();
        } on LanApiException catch (e) {
          if (e.isTerminalRevoked) {
            await _handleRevokedByServer();
            return false;
          }
          if (e.isSessionUnauthorized) {
            await _handleLocalSessionClear(message: e.message);
          }
        }
      }
      notifyListeners();
      return true;
    } on LanApiException catch (e) {
      if (e.isTerminalRevoked) {
        await _handleRevokedByServer();
      }
      return false;
    } catch (_) {
      _adminReachable = false;
      _wsConnected = false;
      notifyListeners();
      return false;
    } finally {
      _isConnecting = false;
      _isReconnecting = false;
      notifyListeners();
    }
  }

  // ==================== AUTHENTICATION & SHIFT ====================

  Future<List<StaffCashier>> fetchAvailableCashiers() async {
    try {
      final res = await httpClient.get('/api/v1/auth/cashiers', requireSession: false);
      final list = (res['data']['cashiers'] as List<dynamic>?) ?? const [];
      return list
          .map((e) => StaffCashier.fromMap(Map<String, dynamic>.from(e as Map)))
          .toList();
    } catch (e) {
      await _inspectFatalAuthError(e);
      rethrow;
    }
  }

  Future<bool> loginWithPin({
    required int userId,
    required String pin,
  }) async {
    _lastError = null;
    notifyListeners();
    try {
      final res = await httpClient.post(
        '/api/v1/auth/pin-login',
        requireSession: false,
        body: {'user_id': userId, 'pin': pin},
      );
      final data = Map<String, dynamic>.from(res['data'] as Map);
      await _absorbServerTopology(data);
      final sessionToken = (data['session_token'] ?? '').toString();
      final expiresAt = (data['expires_at'] ?? '').toString();
      await _credStore.saveSession(sessionToken, expiresAt);
      _credentials = _credentials!.copyWith(
        sessionToken: sessionToken,
        sessionExpiresAt: expiresAt,
      );
      _cashier = StaffCashier.fromMap(Map<String, dynamic>.from(data['cashier'] as Map));
      _drawerMode = (data['drawer_mode'] ?? _drawerMode).toString();
      _currentShift = data['current_shift'] is Map
          ? StaffShift.fromMap(Map<String, dynamic>.from(data['current_shift'] as Map))
          : null;
      _adminReachable = true;
      _serverUnavailableFlag = false;

      await _afterSessionAuthenticated();
      notifyListeners();
      return true;
    } catch (e) {
      await _inspectFatalAuthError(e);
      _lastError = _friendlyError(e);
      notifyListeners();
      return false;
    }
  }

  Future<void> logoutCashier() async {
    try {
      if (_credentials?.sessionToken != null) {
        await httpClient.post('/api/v1/auth/pin-logout', body: {});
      }
    } catch (_) {}
    await _handleLocalSessionClear();
  }

  Future<void> unpairTerminalCleanly() async {
    try {
      if (_credentials != null && _credentials!.isPaired) {
        await httpClient.post('/api/v1/pairing/unpair', body: {}, requireSession: false);
      }
    } catch (_) {}
    await wsClient.disconnect();
    await _credStore.clearAll();
    await _localDb.clearAllLocalData();
    _credentials = null;
    _cashier = null;
    _accountabilitySummary = null;
    _pendingStaffActions = const [];
    _currentShift = null;
    _products = [];
    _promos = [];
    _customers = [];
    _cartItems = [];
    _heldOrders = [];
    _recentReceipts = [];
    _adminReachable = false;
    _wsConnected = false;
    _isReconnecting = false;
    _serverUnavailableFlag = false;
    _revokedFlag = false;
    notifyListeners();
  }

  Future<bool> createCustomerOnAdmin({
    required String name,
    String phone = '',
    String address = '',
  }) async {
    _lastError = null;
    try {
      final res = await httpClient.post('/api/v1/customers', body: {
        'name': name.trim(),
        'phone': phone.trim(),
        'address': address.trim(),
      });
      final created = StaffCustomer.fromMap(
        Map<String, dynamic>.from(res['data']['customer'] as Map),
      );
      await syncCustomers();
      await setCustomer(created);
      return true;
    } catch (e) {
      await _inspectFatalAuthError(e);
      _lastError = _friendlyError(e);
      notifyListeners();
      return false;
    }
  }

  Future<void> _afterSessionAuthenticated() async {
    await syncBootstrapAndCert();
    await syncCatalogFullOrIncremental();
    await syncPromos();
    await syncCustomers();
    await refreshShiftAndRegisters();
    await syncRecentReceiptsFromServer();
    await refreshAccountabilitySummary();
    unawaited(reconcilePendingStaffActions());
    await reconcilePendingCheckoutIntents();
    await wsClient.connect();
  }

  Future<void> syncBootstrapAndCert() async {
    try {
      final res = await httpClient.get('/api/v1/store/bootstrap');
      final d = Map<String, dynamic>.from(res['data'] as Map);
      await _absorbServerTopology(d);
      _storeName = (d['store_name'] ?? _storeName).toString();
      _storeAddress = (d['store_address'] ?? '').toString();
      _storePhone = (d['store_phone'] ?? '').toString();
      _drawerMode = (d['drawer_mode'] ?? _drawerMode).toString();
      _taxEnabled = d['tax_enabled'] == true;
      _taxRate = (d['tax_rate'] as num?)?.toDouble() ?? 0.0;
      _allowAutoOpenDrawer = d['allow_auto_open_drawer'] == true;
      _allowManualOpenDrawer = d['allow_manual_open_drawer'] == true;
      _autoPrintStaffTransactions = d['auto_print_staff_transactions'] != false;
      CurrencyHelper.setCurrencySymbol((d['currency_symbol'] ?? 'Rp ').toString());

      final prof = await _localDb.getPairingProfile() ?? {};
      await _localDb.savePairingProfile({
        ...prof,
        'store_name': _storeName,
        'store_address': _storeAddress,
        'store_phone': _storePhone,
        'drawer_mode': _drawerMode,
        'tax_enabled': _taxEnabled ? 1 : 0,
        'tax_rate': _taxRate,
        'allow_auto_open_drawer': _allowAutoOpenDrawer ? 1 : 0,
        'allow_manual_open_drawer': _allowManualOpenDrawer ? 1 : 0,
      });

      final certRes = await httpClient.get('/api/v1/security/cert-info', requireSession: false);
      final nextSha = certRes['data']['next_cert_sha256']?.toString();
      if (nextSha != null && nextSha.isNotEmpty && _credentials != null) {
        _credentials = _credentials!.copyWith(nextCertSha256: nextSha);
        await _credStore.saveCredentials(_credentials!);
      }
      notifyListeners();
    } catch (e) {
      await _inspectFatalAuthError(e);
    }
  }

  Future<void> syncCatalogFullOrIncremental() async {
    if (_lastSyncVersion <= 0) {
      await syncCatalogFull();
    } else {
      await syncCatalogIncremental();
    }
  }

  Future<void> syncCatalogFull() async {
    if (_isSyncing) return;
    _isSyncing = true;
    notifyListeners();
    try {
      var page = 1;
      var hasMore = true;
      final collected = <StaffProduct>[];
      var serverSyncVer = 1;

      while (hasMore) {
        final res = await httpClient.get('/api/v1/catalog/products?page=$page&limit=200&since_version=0');
        final data = Map<String, dynamic>.from(res['data'] as Map);
        serverSyncVer = (data['sync_version'] as num?)?.toInt() ?? serverSyncVer;
        final rawItems = (data['items'] as List<dynamic>?) ?? const [];
        for (final item in rawItems) {
          collected.add(StaffProduct.fromApiJson(Map<String, dynamic>.from(item as Map)));
        }
        final pag = Map<String, dynamic>.from(data['pagination'] as Map);
        hasMore = pag['has_more'] == true;
        page++;
      }

      await _localDb.upsertProducts(collected, replaceAll: true);
      _lastSyncVersion = serverSyncVer;
      await _localDb.setLastSyncVersion(serverSyncVer);
      _products = await _localDb.getCachedProducts();
      _recalculatePromos();
      notifyListeners();
    } catch (e) {
      await _inspectFatalAuthError(e);
    } finally {
      _isSyncing = false;
      notifyListeners();
    }
  }

  Future<void> syncCatalogIncremental() async {
    try {
      var page = 1;
      var hasMore = true;
      final delta = <StaffProduct>[];
      var nextVer = _lastSyncVersion;

      while (hasMore) {
        final res = await httpClient.get(
          '/api/v1/catalog/products?page=$page&limit=200&since_version=$_lastSyncVersion',
        );
        final data = Map<String, dynamic>.from(res['data'] as Map);
        nextVer = (data['sync_version'] as num?)?.toInt() ?? nextVer;
        final rawItems = (data['items'] as List<dynamic>?) ?? const [];
        for (final item in rawItems) {
          delta.add(StaffProduct.fromApiJson(Map<String, dynamic>.from(item as Map)));
        }
        final pag = Map<String, dynamic>.from(data['pagination'] as Map);
        hasMore = pag['has_more'] == true;
        page++;
      }

      if (delta.isNotEmpty) {
        await _localDb.upsertProducts(delta, replaceAll: false);
        _products = await _localDb.getCachedProducts();
      }
      _lastSyncVersion = nextVer;
      await _localDb.setLastSyncVersion(nextVer);
      _recalculatePromos();
      notifyListeners();
    } catch (e) {
      await _inspectFatalAuthError(e);
    }
  }

  Future<void> syncPromos() async {
    try {
      final res = await httpClient.get('/api/v1/catalog/promos');
      final list = (res['data']['promos'] as List<dynamic>?) ?? const [];
      final promos = list
          .map((e) => StaffPromo.fromMap(Map<String, dynamic>.from(e as Map)))
          .toList();
      await _localDb.replaceCachedPromos(promos);
      _promos = promos.where((p) => p.isRunning).toList();
      if (_selectedPromo != null && !_promos.any((p) => p.id == _selectedPromo!.id)) {
        _selectedPromo = null;
      }
      _recalculatePromos();
      notifyListeners();
    } catch (_) {}
  }

  Future<void> syncCustomers() async {
    try {
      final res = await httpClient.get('/api/v1/customers?page=1&limit=200');
      final list = (res['data']['customers'] as List<dynamic>?) ?? const [];
      final custs = list
          .map((e) => StaffCustomer.fromMap(Map<String, dynamic>.from(e as Map)))
          .toList();
      await _localDb.replaceCachedCustomers(custs);
      _customers = custs;
      notifyListeners();
    } catch (_) {}
  }

  Future<void> refreshShiftAndRegisters() async {
    try {
      final regRes = await httpClient.get('/api/v1/cash-registers');
      final rawRegs = (regRes['data']['cash_registers'] as List<dynamic>?) ?? const [];
      _registers = rawRegs
          .map((e) => StaffCashRegister.fromMap(Map<String, dynamic>.from(e as Map)))
          .toList();
      final authRegId = (regRes['data']['authorized_register_id'] as num?)?.toInt();
      _assignedRegister = authRegId != null
          ? _registers.where((r) => r.id == authRegId).firstOrNull
          : _registers.where((r) => r.isAuthorized).firstOrNull;

      final shRes = await httpClient.get('/api/v1/shifts/current');
      final shData = Map<String, dynamic>.from(shRes['data'] as Map);
      _drawerMode = (shData['drawer_mode'] ?? _drawerMode).toString();
      _currentShift = shData['shift'] is Map
          ? StaffShift.fromMap(Map<String, dynamic>.from(shData['shift'] as Map))
          : null;
      notifyListeners();
    } catch (e) {
      await _inspectFatalAuthError(e);
    }
  }

  Future<bool> openShift({
    required int cashRegisterId,
    required double startingCash,
  }) async {
    _lastError = null;
    notifyListeners();
    try {
      final res = await httpClient.post(
        '/api/v1/shifts/open',
        idempotencyKey: RequestSigner.generateIdempotencyKey(),
        body: {
          'cash_register_id': cashRegisterId,
          'starting_cash': startingCash,
        },
      );
      _currentShift = StaffShift.fromMap(Map<String, dynamic>.from(res['data']['shift'] as Map));
      await refreshShiftAndRegisters();
      unawaited(refreshAccountabilitySummary());
      notifyListeners();
      return true;
    } catch (e) {
      await _inspectFatalAuthError(e);
      _lastError = _friendlyError(e);
      notifyListeners();
      return false;
    }
  }

  Future<Map<String, dynamic>?> closeShift({
    required double actualCash,
    required String note,
  }) async {
    if (_currentShift == null) return null;
    _lastError = null;
    notifyListeners();
    try {
      final res = await httpClient.post(
        '/api/v1/shifts/close',
        body: {
          'shift_id': _currentShift!.id,
          'actual_cash': actualCash,
          'note': note.trim(),
        },
      );
      _currentShift = null;
      await refreshShiftAndRegisters();
      unawaited(refreshAccountabilitySummary());
      notifyListeners();
      return Map<String, dynamic>.from(res['data'] as Map);
    } catch (e) {
      await _inspectFatalAuthError(e);
      _lastError = _friendlyError(e);
      notifyListeners();
      return null;
    }
  }

  // ==================== BARCODE & CART MUTATIONS ====================

  Future<({StaffProduct product, StaffProductUnit? unit})?> lookupBarcodeLiveOrCache(
    String code,
  ) async {
    final clean = code.trim();
    if (clean.isEmpty) return null;
    if (_adminReachable) {
      try {
        final res = await httpClient.get('/api/v1/catalog/barcode/${Uri.encodeComponent(clean)}');
        final data = Map<String, dynamic>.from(res['data'] as Map);
        final prod = StaffProduct.fromApiJson(Map<String, dynamic>.from(data['product'] as Map));
        final unit = data['matched_unit'] is Map
            ? StaffProductUnit.fromMap(Map<String, dynamic>.from(data['matched_unit'] as Map))
            : null;
        await _localDb.upsertProducts([prod], replaceAll: false);
        _products = await _localDb.getCachedProducts();
        notifyListeners();
        return (product: prod, unit: unit);
      } on LanApiException catch (e) {
        if (e.statusCode == 404) return null;
      } catch (_) {}
    }
    return _localDb.findCachedByBarcode(clean);
  }

  double getCartBaseQtyForProduct(int productId) {
    return _cartItems
        .where((i) => i.productId == productId)
        .fold(0.0, (s, e) => s + e.baseStockQty);
  }

  /// Total quantity of a product in cart regardless of isService/trackStock flags.
  double getProductCartDisplayQty(int productId) {
    return _cartItems
        .where((i) => i.productId == productId)
        .fold(0.0, (s, e) => s + (e.qty * e.conversionFactor));
  }

  /// Exact quantity for a specific unit line (defaults to baseUnitName).
  double getUnitCartQty(int productId, String unitName) {
    final match = _cartItems
        .where((i) => i.productId == productId && i.unitName == unitName)
        .firstOrNull;
    return match?.qty ?? 0.0;
  }

  /// Number of distinct cart lines belonging to a product.
  int getProductCartLineCount(int productId) {
    return _cartItems.where((i) => i.productId == productId).length;
  }

  double get totalCartItemsQty => _cartItems.fold(0.0, (s, e) => s + e.qty);

  Future<({bool success, String? message})> decrementProductQty(
    StaffProduct product, {
    StaffProductUnit? unit,
    double qtyDelta = 1.0,
  }) async {
    final unitName = unit?.unitName ?? product.baseUnit;
    var idx = _cartItems.indexWhere(
      (i) => i.productId == product.id && i.unitName == unitName,
    );
    if (idx == -1 && unit == null) {
      idx = _cartItems.lastIndexWhere((i) => i.productId == product.id);
    }
    if (idx == -1) return (success: false, message: null);
    final cur = _cartItems[idx];
    final nextQty = cur.qty - qtyDelta;
    await updateCartItemQty(idx, nextQty <= 0.0001 ? 0.0 : nextQty);
    return (success: true, message: null);
  }

  Future<({bool success, String? message})> setProductQtyDirect(
    StaffProduct product,
    double targetQty, {
    StaffProductUnit? unit,
  }) async {
    final unitName = unit?.unitName ?? product.baseUnit;
    final conv = unit?.conversionFactor ?? 1.0;
    final idx = _cartItems.indexWhere(
      (i) => i.productId == product.id && i.unitName == unitName,
    );
    if (targetQty <= 0.0001) {
      if (idx != -1) {
        await updateCartItemQty(idx, 0.0);
      }
      return (success: true, message: null);
    }
    if (idx == -1) {
      return addToCart(product, unit: unit, qtyDelta: targetQty);
    }
    if (product.managesStock) {
      final otherBase = _cartItems
          .asMap()
          .entries
          .where((e) => e.key != idx && e.value.productId == product.id)
          .fold(0.0, (s, e) => s + e.value.baseStockQty);
      if (otherBase + (targetQty * conv) > product.stock + 0.0001) {
        final msg =
            'Stok "${product.name}" tidak mencukupi (tersedia ${CurrencyHelper.formatNumber(product.stock)} ${product.baseUnit}).';
        _lastError = msg;
        notifyListeners();
        return (success: false, message: msg);
      }
    }
    await updateCartItemQty(idx, targetQty);
    return (success: true, message: null);
  }

  Future<({bool success, String? message})> addToCart(
    StaffProduct product, {
    StaffProductUnit? unit,
    double qtyDelta = 1.0,
  }) async {
    final unitName = unit?.unitName ?? product.baseUnit;
    final conv = unit?.conversionFactor ?? 1.0;

    if (product.managesStock) {
      final used = getCartBaseQtyForProduct(product.id);
      if (used + (qtyDelta * conv) > product.stock + 0.0001) {
        return (
          success: false,
          message:
              'Stok "${product.name}" tidak mencukupi (tersedia ${CurrencyHelper.formatNumber(product.stock)} ${product.baseUnit}).',
        );
      }
    }

    final idx = _cartItems.indexWhere(
      (i) => i.productId == product.id && i.unitName == unitName,
    );
    if (idx != -1) {
      final cur = _cartItems[idx];
      final nextQty = cur.qty + qtyDelta;
      final nextPrice =
          unit == null && product.tieredPrices.isNotEmpty ? product.getPriceForQty(nextQty) : cur.unitPrice;
      _cartItems[idx] = cur.copyWith(qty: nextQty, unitPrice: nextPrice);
    } else {
      final initPrice = unit != null
          ? unit.sellingPrice
          : (product.tieredPrices.isNotEmpty ? product.getPriceForQty(qtyDelta) : product.sellingPrice);
      _cartItems.add(StaffCartItem(
        productId: product.id,
        productCode: product.code,
        productName: product.name,
        category: product.category,
        unitName: unitName,
        conversionFactor: conv,
        qty: qtyDelta,
        unitPrice: initPrice,
        isService: product.isService,
      ));
    }

    _recalculatePromos();
    await _persistCart();
    notifyListeners();
    return (success: true, message: null);
  }

  Future<void> updateCartItemQty(int index, double newQty) async {
    if (index < 0 || index >= _cartItems.length) return;
    if (newQty <= 0) {
      _cartItems.removeAt(index);
    } else {
      final item = _cartItems[index];
      final prod = _products.where((p) => p.id == item.productId).firstOrNull;
      if (prod != null && prod.managesStock) {
        final otherBase = _cartItems
            .asMap()
            .entries
            .where((e) => e.key != index && e.value.productId == prod.id)
            .fold(0.0, (s, e) => s + e.value.baseStockQty);
        if (otherBase + (newQty * item.conversionFactor) > prod.stock + 0.0001) {
          _lastError = 'Stok "${prod.name}" hanya tersedia ${CurrencyHelper.formatNumber(prod.stock)}.';
          notifyListeners();
          return;
        }
      }
      final nextPrice = prod != null && item.unitName == prod.baseUnit && prod.tieredPrices.isNotEmpty
          ? prod.getPriceForQty(newQty)
          : item.unitPrice;
      _cartItems[index] = item.copyWith(qty: newQty, unitPrice: nextPrice);
    }
    _recalculatePromos();
    await _persistCart();
    notifyListeners();
  }

  Future<void> setManualDiscount(double value) async {
    _manualDiscount = value < 0 ? 0.0 : value;
    await _persistCart();
    notifyListeners();
  }

  Future<void> setSelectedPromo(StaffPromo? promo) async {
    _selectedPromo = promo;
    _promoOptOut = promo == null;
    _recalculatePromos();
    await _persistCart();
    notifyListeners();
  }

  Future<void> useAutoPromo() async {
    _selectedPromo = null;
    _promoOptOut = false;
    _recalculatePromos();
    await _persistCart();
    notifyListeners();
  }

  Future<void> setCustomer(StaffCustomer? customer) async {
    if (customer == null || customer.isWalkIn) {
      _customerId = null;
      _customerName = 'Pelanggan Umum';
      _customerPhone = '';
      if (_paymentMethod == 'kasbon' || _paymentMethod == 'saldo_kredit') {
        _paymentMethod = 'tunai';
      }
      _creditUsed = 0.0;
    } else {
      _customerId = customer.id;
      _customerName = customer.name;
      _customerPhone = customer.phone;
    }
    await _persistCart();
    notifyListeners();
  }

  void setPaymentMethod(String method) {
    _paymentMethod = method;
    if (method != 'campuran') {
      _splitCashAmount = 0.0;
      _splitQrisAmount = 0.0;
      _splitTransferAmount = 0.0;
      _splitKasbonAmount = 0.0;
    }
    notifyListeners();
  }

  void setCreditUsed(double val) {
    _creditUsed = val.clamp(0.0, grandTotal);
    notifyListeners();
  }

  void setAmountPaid(double val) {
    _amountPaid = val < 0 ? 0.0 : val;
    notifyListeners();
  }

  void setSplitPayment({
    double cashAmount = 0.0,
    double qrisAmount = 0.0,
    double transferAmount = 0.0,
    double kasbonAmount = 0.0,
    double? cashTendered,
  }) {
    _paymentMethod = 'campuran';
    _splitCashAmount = cashAmount < 0 ? 0.0 : cashAmount;
    _splitQrisAmount = qrisAmount < 0 ? 0.0 : qrisAmount;
    _splitTransferAmount = transferAmount < 0 ? 0.0 : transferAmount;
    _splitKasbonAmount = kasbonAmount < 0 ? 0.0 : kasbonAmount;
    if (cashTendered != null) {
      _amountPaid = cashTendered < 0 ? 0.0 : cashTendered;
    } else {
      _amountPaid = _splitCashAmount;
    }
    notifyListeners();
  }

  Future<void> holdCurrentCart() async {
    if (_cartItems.isEmpty) return;
    final hold = StaffHeldOrder(
      holdUuid: _uuid.v4(),
      customerId: _customerId,
      customerName: _customerName,
      customerPhone: _customerPhone,
      manualDiscount: _manualDiscount,
      heldAt: DateTime.now().toIso8601String(),
      items: List<StaffCartItem>.from(_cartItems),
    );
    await _localDb.saveHeldOrder(hold);
    _heldOrders = await _localDb.loadHeldOrders();
    await clearCart();
  }

  Future<void> resumeHeldOrder(String holdUuid) async {
    final target = _heldOrders.where((h) => h.holdUuid == holdUuid).firstOrNull;
    if (target == null) return;
    if (_cartItems.isNotEmpty) {
      await holdCurrentCart();
    }
    _cartItems = List<StaffCartItem>.from(target.items);
    _customerId = target.customerId;
    _customerName = target.customerName;
    _customerPhone = target.customerPhone;
    _manualDiscount = target.manualDiscount;
    await _localDb.deleteHeldOrder(holdUuid);
    _heldOrders = await _localDb.loadHeldOrders();
    _promoOptOut = false;
    _selectedPromo = null;
    _recalculatePromos();
    await _persistCart();
    notifyListeners();
  }

  Future<void> clearCart() async {
    _cartItems = [];
    _customerId = null;
    _customerName = 'Pelanggan Umum';
    _customerPhone = '';
    _selectedPromo = null;
    _promoOptOut = false;
    _promoEvaluation = StaffPromoEvaluationResult.empty;
    _manualDiscount = 0.0;
    _paymentMethod = 'tunai';
    _creditUsed = 0.0;
    _amountPaid = 0.0;
    _splitCashAmount = 0.0;
    _splitQrisAmount = 0.0;
    _splitTransferAmount = 0.0;
    _splitKasbonAmount = 0.0;
    await _persistCart();
    notifyListeners();
  }

  Future<void> _persistCart() async {
    await _localDb.saveActiveCart(
      items: _cartItems,
      customerId: _customerId,
      customerName: _customerName,
      customerPhone: _customerPhone,
      selectedPromoId: _selectedPromo?.id,
      promoOptOut: _promoOptOut,
      manualDiscount: _manualDiscount,
    );
  }

  // ==================== AUTHORITATIVE CHECKOUT + IDEMPOTENCY RECOVERY ====================

  Future<({StaffReceipt? receipt, StaffPrintJob? printJob, String? error})> submitCheckout({
    String note = '',
    bool requestPrint = true,
    String? overrideIdempotencyKey,
  }) async {
    if (!canSubmitCheckout) {
      return (
        receipt: null,
        printJob: null,
        error: 'Checkout diblokir: pastikan terhubung ke Admin, kasir login, dan shift aktif terbuka.',
      );
    }
    _isCheckingOut = true;
    _lastError = null;
    notifyListeners();

    final idemKey = overrideIdempotencyKey ?? RequestSigner.generateIdempotencyKey();
    final payload = {
      'idempotency_key': idemKey,
      'shift_id': _currentShift?.id,
      'cash_register_id': _currentShift?.cashRegisterId ?? _accountabilitySummary?.openSession?.cashRegisterId,
      'accountability_session_id': _accountabilitySummary?.openSession?.id,
      'customer_id': _customerId,
      'customer_name': _customerName,
      'customer_phone': _customerPhone,
      'promo_id': _selectedPromo?.id,
      'promo_opt_out': _promoOptOut,
      'manual_discount': _manualDiscount,
      'payment_method': _paymentMethod,
      'credit_used': _creditUsed,
      'amount_paid': _amountPaid,
      if (_paymentMethod == 'campuran') ...{
        'cash_amount': _splitCashAmount,
        'qris_amount': _splitQrisAmount,
        'transfer_amount': _splitTransferAmount,
        'kasbon_amount': _splitKasbonAmount,
        'payment_breakdown': [
          if (_creditUsed > 0.001) {'method': 'saldo_kredit', 'amount': _creditUsed},
          if (_splitCashAmount > 0.001) {'method': 'tunai', 'amount': _splitCashAmount},
          if (_splitQrisAmount > 0.001) {'method': 'qris', 'amount': _splitQrisAmount},
          if (_splitTransferAmount > 0.001) {'method': 'transfer', 'amount': _splitTransferAmount},
          if (_splitKasbonAmount > 0.001) {'method': 'kasbon', 'amount': _splitKasbonAmount},
        ],
      },
      'expected_grand_total': grandTotal,
      'note': note.trim(),
      'request_print': requestPrint,
      'items': _cartItems.map((i) => i.toCheckoutItemPayload()).toList(),
    };

    // Persist intent BEFORE sending so Wi-Fi/app interruption enables deterministic reconciliation
    await _localDb.upsertPendingIntent(PendingCheckoutIntent(
      idempotencyKey: idemKey,
      requestJson: jsonEncode(payload),
      expectedGrandTotal: grandTotal,
      status: 'sending',
      createdAt: DateTime.now().toIso8601String(),
    ));

    try {
      final res = await httpClient.post(
        '/api/v1/transactions',
        body: payload,
        idempotencyKey: idemKey,
        timeout: const Duration(seconds: 12),
      );
      final data = Map<String, dynamic>.from(res['data'] as Map);
      final receipt = StaffReceipt.fromApiJson(Map<String, dynamic>.from(data['transaction'] as Map));
      final pJob = data['print_job'] is Map
          ? StaffPrintJob.fromMap(Map<String, dynamic>.from(data['print_job'] as Map))
          : null;

      await _localDb.deletePendingIntent(idemKey);
      await _localDb.cacheRecentReceipt(receipt);
      _recentReceipts = await _localDb.loadCachedRecentReceipts();
      await clearCart();
      unawaited(syncCatalogIncremental());
      unawaited(refreshAccountabilitySummary());
      return (receipt: receipt, printJob: pJob, error: null);
    } on LanNetworkException catch (e) {
      // Network interrupted mid-flight: preserve cart & mark uncertain for reconnect reconciliation
      await _localDb.upsertPendingIntent(PendingCheckoutIntent(
        idempotencyKey: idemKey,
        requestJson: jsonEncode(payload),
        expectedGrandTotal: grandTotal,
        status: 'uncertain_reconciling',
        createdAt: DateTime.now().toIso8601String(),
      ));
      _adminReachable = false;
      _wsConnected = false;
      _serverUnavailableFlag = true;
      _lastError =
          'Koneksi ke Admin terputus saat mengirim transaksi. Keranjang dipertahankan; saat terhubung kembali status transaksi akan direkonsiliasi otomatis (${e.message}).';
      notifyListeners();
      return (receipt: null, printJob: null, error: _lastError);
    } on LanApiException catch (e) {
      await _localDb.deletePendingIntent(idemKey);
      await _inspectFatalAuthError(e);
      if (e.errorCode == 'PRICE_OR_PROMO_CHANGED') {
        unawaited(syncCatalogIncremental());
        unawaited(syncPromos());
      }
      _lastError = e.message;
      notifyListeners();
      return (receipt: null, printJob: null, error: e.message);
    } finally {
      _isCheckingOut = false;
      notifyListeners();
    }
  }

  /// Automatically reconciles any uncertain in-flight checkout intents after reconnect!
  /// If Admin already committed the transaction (`200 OK`), caches receipt and clears cart
  /// cleanly so the cashier NEVER accidentally double-charges via retry.
  Future<StaffReceipt?> reconcilePendingCheckoutIntents() async {
    final pending = await _localDb.getPendingIntents();
    StaffReceipt? recoveredReceipt;
    for (final intent in pending) {
      try {
        final res = await httpClient.get(
          '/api/v1/transactions/by-idempotency/${Uri.encodeComponent(intent.idempotencyKey)}',
        );
        final receipt = StaffReceipt.fromApiJson(
          Map<String, dynamic>.from(res['data']['transaction'] as Map),
        );
        await _localDb.deletePendingIntent(intent.idempotencyKey);
        await _localDb.cacheRecentReceipt(receipt);
        _recentReceipts = await _localDb.loadCachedRecentReceipts();
        recoveredReceipt = receipt;
        _statusMessage = 'Transaksi ${receipt.invoiceNumber} terkonfirmasi tersimpan di Admin.';
        await clearCart();
      } on LanApiException catch (e) {
        if (e.statusCode == 404) {
          // Confirmed NEVER committed by Admin -> delete pending intent and keep user's cart!
          await _localDb.deletePendingIntent(intent.idempotencyKey);
          _statusMessage =
              'Transaksi sebelumnya belum masuk ke Admin. Keranjang tetap utuh; silakan tekan Bayar lagi bila siap.';
        }
      } catch (_) {}
    }
    notifyListeners();
    return recoveredReceipt;
  }

  // ==================== RECEIPTS, PRINT & MANUAL DRAWER ====================

  Future<void> syncRecentReceiptsFromServer() async {
    try {
      final res = await httpClient.get('/api/v1/transactions?scope=terminal&page=1&limit=30');
      final list = (res['data']['transactions'] as List<dynamic>?) ?? const [];
      for (final raw in list) {
        await _localDb.cacheRecentReceipt(
          StaffReceipt.fromApiJson(Map<String, dynamic>.from(raw as Map)),
        );
      }
      _recentReceipts = await _localDb.loadCachedRecentReceipts();
      notifyListeners();
    } catch (_) {}
  }

  Future<({StaffPrintJob? job, String? error})> requestReprint(String invoiceNumber) async {
    try {
      final res = await httpClient.post(
        '/api/v1/print/receipt',
        idempotencyKey: RequestSigner.generateIdempotencyKey(),
        body: {'invoice_number': invoiceNumber, 'is_reprint': true},
      );
      final job = StaffPrintJob.fromMap(
        Map<String, dynamic>.from(res['data']['print_job'] as Map),
      );
      return (job: job, error: null);
    } catch (e) {
      return (job: null, error: _friendlyError(e));
    }
  }

  Future<StaffPrintJob?> getPrintJobStatus(String jobUuid) async {
    try {
      final res = await httpClient.get('/api/v1/print/jobs/${Uri.encodeComponent(jobUuid)}');
      return StaffPrintJob.fromMap(Map<String, dynamic>.from(res['data']['print_job'] as Map));
    } catch (_) {
      return null;
    }
  }

  Future<({bool triggered, String? error})> requestManualDrawerOpen(String reason) async {
    if (!_allowManualOpenDrawer) {
      return (triggered: false, error: 'Pembukaan laci manual dinonaktifkan Admin untuk terminal ini.');
    }
    try {
      final res = await httpClient.post(
        '/api/v1/printers/open-drawer',
        idempotencyKey: RequestSigner.generateIdempotencyKey(),
        body: {
          'reason': reason.trim(),
          if (_currentShift != null) 'cash_register_id': _currentShift!.cashRegisterId,
        },
      );
      return (triggered: res['data']['drawer_triggered'] == true, error: null);
    } catch (e) {
      await _inspectFatalAuthError(e);
      return (triggered: false, error: _friendlyError(e));
    }
  }

  // ==================== ERROR & REVOCATION HELPERS ====================

  Future<void> _inspectFatalAuthError(Object e) async {
    if (e is LanApiException) {
      if (e.isTerminalRevoked) {
        await _handleRevokedByServer();
      } else if (e.isSessionUnauthorized) {
        await _handleLocalSessionClear(message: e.message);
      }
    }
  }

  Future<void> _handleLocalSessionClear({String? message}) async {
    _failbackTimer?.cancel();
    _failbackTimer = null;
    await wsClient.disconnect();
    await _credStore.clearSession();
    _credentials = _credentials?.copyWith(clearSession: true);
    _cashier = null;
    _currentShift = null;
    if (message != null && message.isNotEmpty) {
      _lastError = message;
    }
    notifyListeners();
  }

  Future<void> _handleRevokedByServer() async {
    _revokedFlag = true;
    _failbackTimer?.cancel();
    _failbackTimer = null;
    await wsClient.disconnect();
    await _credStore.clearAll();
    await _localDb.clearAllLocalData();
    _credentials = null;
    _cashier = null;
    _currentShift = null;
    _lastError = 'Akses terminal ini telah dicabut Admin. Lakukan pairing ulang.';
    notifyListeners();
  }

  String _friendlyError(Object e) {
    if (e is LanApiException) return e.message;
    if (e is LanNetworkException) return e.message;
    return e.toString();
  }

  @override
  void dispose() {
    _failbackTimer?.cancel();
    _wsEventSub?.cancel();
    _wsStateSub?.cancel();
    wsClient.dispose();
    super.dispose();
  }
  // ==================== ACCOUNTABILITY & EVIDENCE PHOTO WORKFLOWS ====================

  String _makeActionKey(String prefix) {
    return '$prefix-${_cashier?.id ?? 0}-${_uuid.v4().substring(0, 8)}';
  }

  Future<void> refreshAccountabilitySummary({bool silent = true}) async {
    if (_credentials == null || !_credentials!.isPaired || _cashier == null || (_credentials!.sessionToken ?? '').isEmpty) {
      return;
    }
    try {
      final res = await httpClient.get('/api/v1/accountability/current');
      final data = res['data'] is Map
          ? Map<String, dynamic>.from(res['data'] as Map)
          : res;
      final summary = StaffAccountabilitySummary.fromJson(data);
      _accountabilitySummary = summary;
      await _localDb.saveCachedAccountabilitySummary(summary);
      notifyListeners();
    } on LanNetworkException {
      final cached = await _localDb.loadCachedAccountabilitySummary(_cashier!.id);
      if (cached != null) {
        _accountabilitySummary = cached;
        notifyListeners();
      }
    } on LanApiException catch (e) {
      if (!silent) {
        _lastError = e.message;
        notifyListeners();
      }
    } catch (e) {
      if (!silent) {
        _lastError = e.toString();
        notifyListeners();
      }
    }
  }

  Future<String?> _uploadEvidencePhotoOnline({
    required StaffProcessedEvidence photo,
    required String linkedType,
    int? accountabilitySessionId,
    String caption = '',
    required String photoIdempotencyKey,
  }) async {
    final b64 = await photo.readAsBase64();
    final res = await httpClient.post(
      '/api/v1/accountability/evidence-photos',
      idempotencyKey: photoIdempotencyKey,
      timeout: const Duration(seconds: 20),
      body: {
        'photo_uuid': photo.photoUuid,
        'sha256_hex': photo.sha256Hex,
        'image_base64': b64,
        'accountability_session_id': accountabilitySessionId ?? openAccountabilitySession?.id,
        'linked_type': linkedType,
        'caption': caption,
      },
    );
    final data = res['data'] is Map
        ? Map<String, dynamic>.from(res['data'] as Map)
        : res;
    final ev = data['evidence_photo'];
    if (ev is Map && (ev['photo_uuid'] ?? '').toString().isNotEmpty) {
      return ev['photo_uuid'].toString();
    }
    return photo.photoUuid;
  }

  Future<AccountabilityActionOutcome> openPersonalAccountabilitySession({
    required String storageType,
    String? storageLabel,
    double openingCash = 0.0,
    String note = '',
  }) async {
    _accountabilityBusy = true;
    notifyListeners();
    final key = _makeActionKey('OPEN');
    final body = {
      'storage_type': storageType,
      if (storageLabel != null && storageLabel.trim().isNotEmpty)
        'storage_label': storageLabel.trim(),
      'opening_cash': openingCash < 0 ? 0.0 : openingCash,
      'shift_id': _currentShift?.id,
      'cash_register_id': _currentShift?.cashRegisterId ?? _assignedRegister?.id,
      'note': note.trim(),
    };
    try {
      await httpClient.post(
        '/api/v1/accountability/open',
        idempotencyKey: key,
        body: body,
      );
      await refreshAccountabilitySummary(silent: false);
      return const AccountabilityActionOutcome(
        success: true,
        message: 'Sesi pertanggungjawaban kasir pribadi berhasil dibuka.',
      );
    } on LanApiException catch (e) {
      return AccountabilityActionOutcome(success: false, message: e.message);
    } on LanNetworkException {
      return const AccountabilityActionOutcome(
        success: false,
        message: 'Tidak dapat membuka sesi baru saat koneksi Admin terputus.',
      );
    } catch (e) {
      return AccountabilityActionOutcome(success: false, message: e.toString());
    } finally {
      _accountabilityBusy = false;
      notifyListeners();
    }
  }

  Future<AccountabilityActionOutcome> submitCashExpenseWithPhoto({
    required String category,
    required double amount,
    String note = '',
    int? accountabilitySessionId,
    StaffProcessedEvidence? photo,
  }) async {
    final targetSessId = accountabilitySessionId ?? openAccountabilitySession?.id;
    final key = _makeActionKey('EXP');
    final payload = <String, dynamic>{
      'accountability_session_id': targetSessId,
      'category': category.trim().isEmpty ? 'Operasional Lainnya' : category.trim(),
      'amount': amount,
      'note': note.trim(),
      'evidence_photo_uuid': photo?.photoUuid ?? '',
    };
    return _submitOrQueueAccountabilityAction(
      actionType: 'expense',
      endpoint: '/api/v1/accountability/expenses',
      linkedType: 'expense',
      accountabilitySessionId: targetSessId,
      idempotencyKey: key,
      payload: payload,
      photo: photo,
      photoCaption: 'Bukti pengeluaran: $category',
      successMessage:
          'Pengeluaran kas diajukan ke Admin (status: menunggu verifikasi Admin).',
    );
  }

  Future<AccountabilityActionOutcome> reportDepositWithPhoto({
    required double reportedAmount,
    String depositStage = 'partial_mid_shift',
    String storageLocation = '',
    String custodyHolderName = '',
    String cashierNote = '',
    int? accountabilitySessionId,
    StaffProcessedEvidence? photo,
  }) async {
    final targetSessId = accountabilitySessionId ?? openAccountabilitySession?.id;
    final key = _makeActionKey('DEP');
    final payload = <String, dynamic>{
      'accountability_session_id': targetSessId,
      'reported_amount': reportedAmount,
      'deposit_stage': depositStage,
      'storage_location': storageLocation.trim(),
      'custody_holder_name': custodyHolderName.trim(),
      'cashier_note': cashierNote.trim(),
      'evidence_photo_uuid': photo?.photoUuid ?? '',
    };
    return _submitOrQueueAccountabilityAction(
      actionType: 'deposit',
      endpoint: '/api/v1/accountability/deposits',
      linkedType: 'deposit',
      accountabilitySessionId: targetSessId,
      idempotencyKey: key,
      payload: payload,
      photo: photo,
      photoCaption: 'Bukti setoran ($depositStage)',
      successMessage: 'Laporan setoran tercatat. Menunggu verifikasi Admin.',
    );
  }

  Future<AccountabilityActionOutcome> closePersonalAccountabilityWithPhoto({
    required double countedCash,
    double? reportedDepositAmount,
    String storageLocation = '',
    String note = '',
    int? accountabilitySessionId,
    StaffProcessedEvidence? photo,
  }) async {
    final targetSessId = accountabilitySessionId ?? openAccountabilitySession?.id;
    final key = _makeActionKey('CLS');
    final payload = <String, dynamic>{
      'accountability_session_id': targetSessId,
      'counted_cash': countedCash,
      'reported_deposit_amount': ?reportedDepositAmount,
      'storage_location': storageLocation.trim(),
      'note': note.trim(),
      'evidence_photo_uuid': photo?.photoUuid ?? '',
    };
    return _submitOrQueueAccountabilityAction(
      actionType: 'close_session',
      endpoint: '/api/v1/accountability/close',
      linkedType: 'deposit',
      accountabilitySessionId: targetSessId,
      idempotencyKey: key,
      payload: payload,
      photo: photo,
      photoCaption: 'Bukti penutupan sesi kas',
      successMessage:
          'Sesi kasir berhasil ditutup. Setoran/selisih tetap dipantau hingga diselesaikan Admin.',
    );
  }

  Future<AccountabilityActionOutcome> submitShortagePaymentWithPhoto({
    required int discrepancyCaseId,
    required double amount,
    String paymentMethod = 'tunai',
    String note = '',
    StaffProcessedEvidence? photo,
  }) async {
    final key = _makeActionKey('SHP');
    final payload = <String, dynamic>{
      'discrepancy_case_id': discrepancyCaseId,
      'amount': amount,
      'payment_method': paymentMethod,
      'note': note.trim(),
      'evidence_photo_uuid': photo?.photoUuid ?? '',
    };
    return _submitOrQueueAccountabilityAction(
      actionType: 'shortage_payment',
      endpoint: '/api/v1/accountability/shortage-payments',
      linkedType: 'shortage_payment',
      accountabilitySessionId: openAccountabilitySession?.id,
      idempotencyKey: key,
      payload: payload,
      photo: photo,
      photoCaption: 'Bukti pembayaran kekurangan kas #$discrepancyCaseId',
      successMessage:
          'Pembayaran kekurangan dikirim. Menunggu konfirmasi Admin.',
    );
  }

  Future<AccountabilityActionOutcome> _submitOrQueueAccountabilityAction({
    required String actionType,
    required String endpoint,
    required String linkedType,
    required int? accountabilitySessionId,
    required String idempotencyKey,
    required Map<String, dynamic> payload,
    required StaffProcessedEvidence? photo,
    required String photoCaption,
    required String successMessage,
  }) async {
    _accountabilityBusy = true;
    notifyListeners();
    try {
      if (photo != null) {
        final uploadedUuid = await _uploadEvidencePhotoOnline(
          photo: photo,
          linkedType: linkedType,
          accountabilitySessionId: accountabilitySessionId,
          caption: photoCaption,
          photoIdempotencyKey: 'PHOTO:$idempotencyKey',
        );
        if (uploadedUuid != null && uploadedUuid.isNotEmpty) {
          payload['evidence_photo_uuid'] = uploadedUuid;
        }
      }
      await httpClient.post(
        endpoint,
        idempotencyKey: idempotencyKey,
        body: payload,
      );
      await refreshAccountabilitySummary(silent: true);
      return AccountabilityActionOutcome(success: true, message: successMessage);
    } on LanApiException catch (e) {
      return AccountabilityActionOutcome(success: false, message: e.message);
    } on LanNetworkException catch (e) {
      final action = PendingStaffAction(
        idempotencyKey: idempotencyKey,
        actionType: actionType,
        endpoint: endpoint,
        payloadJson: jsonEncode(payload),
        photoUuid: photo?.photoUuid ?? '',
        photoLocalPath: photo?.filePath ?? '',
        photoSha256: photo?.sha256Hex ?? '',
        linkedType: linkedType,
        accountabilitySessionId: accountabilitySessionId,
        status: 'pending',
        createdAt: DateTime.now(),
      );
      await _localDb.enqueuePendingStaffAction(action);
      _pendingStaffActions = await _localDb.loadPendingStaffActions();
      return AccountabilityActionOutcome(
        success: true,
        queuedOffline: true,
        message:
            'Koneksi ke Admin terputus (${e.message}). Data & foto SHA-256 disimpan di antrean lokal dan akan disinkronkan otomatis tanpa duplikasi.',
      );
    } catch (e) {
      return AccountabilityActionOutcome(success: false, message: e.toString());
    } finally {
      _accountabilityBusy = false;
      notifyListeners();
    }
  }

  Future<void> reconcilePendingStaffActions() async {
    if (_credentials == null || !_credentials!.isPaired || _cashier == null || (_credentials!.sessionToken ?? '').isEmpty) return;
    final items = await _localDb.loadPendingStaffActions();
    if (items.isEmpty) {
      _pendingStaffActions = const [];
      notifyListeners();
      return;
    }

    var changed = false;
    for (final item in items) {
      if (item.status == 'failed') continue;
      try {
        await _localDb.markPendingStaffActionStatus(item.idempotencyKey, 'reconciling');
        final check = await httpClient.get(
          '/api/v1/accountability/reconcile-idempotency/${Uri.encodeComponent(item.idempotencyKey)}',
        );
        final checkData = check['data'] is Map
            ? Map<String, dynamic>.from(check['data'] as Map)
            : check;
        if (checkData['found'] == true) {
          await _localDb.deletePendingStaffAction(item.idempotencyKey);
          changed = true;
          continue;
        }

        final payload = item.parsedPayload;
        if (item.photoLocalPath.isNotEmpty) {
          final file = File(item.photoLocalPath);
          if (await file.exists()) {
            final bytes = await file.readAsBytes();
            final b64 = base64Encode(bytes);
            final resPhoto = await httpClient.post(
              '/api/v1/accountability/evidence-photos',
              idempotencyKey: 'PHOTO:${item.idempotencyKey}',
              timeout: const Duration(seconds: 20),
              body: {
                'photo_uuid': item.photoUuid,
                'sha256_hex': item.photoSha256,
                'image_base64': b64,
                'accountability_session_id': item.accountabilitySessionId ?? openAccountabilitySession?.id,
                'linked_type': item.linkedType.isEmpty ? 'expense' : item.linkedType,
                'caption': '${item.actionLabel} (sinkronisasi offline)',
              },
            );
            final photoData = resPhoto['data'] is Map
                ? Map<String, dynamic>.from(resPhoto['data'] as Map)
                : resPhoto;
            final ev = photoData['evidence_photo'];
            if (ev is Map && (ev['photo_uuid'] ?? '').toString().isNotEmpty) {
              payload['evidence_photo_uuid'] = ev['photo_uuid'].toString();
            }
          }
        }

        await httpClient.post(
          item.endpoint,
          idempotencyKey: item.idempotencyKey,
          body: payload,
        );
        await _localDb.deletePendingStaffAction(item.idempotencyKey);
        changed = true;
      } on LanNetworkException {
        await _localDb.markPendingStaffActionStatus(
          item.idempotencyKey,
          'pending',
          incrementRetry: true,
        );
        break;
      } on LanApiException catch (e) {
        await _localDb.markPendingStaffActionStatus(
          item.idempotencyKey,
          'failed',
          errorMessage: e.message,
          incrementRetry: true,
        );
        changed = true;
      } catch (e) {
        await _localDb.markPendingStaffActionStatus(
          item.idempotencyKey,
          'failed',
          errorMessage: e.toString(),
          incrementRetry: true,
        );
        changed = true;
      }
    }

    _pendingStaffActions = await _localDb.loadPendingStaffActions();
    if (changed) {
      await refreshAccountabilitySummary(silent: true);
    } else {
      notifyListeners();
    }
  }

  Future<void> retryFailedStaffAction(String idempotencyKey) async {
    await _localDb.markPendingStaffActionStatus(idempotencyKey, 'pending', errorMessage: null);
    _pendingStaffActions = await _localDb.loadPendingStaffActions();
    notifyListeners();
    await reconcilePendingStaffActions();
  }

  Future<void> dismissFailedStaffAction(String idempotencyKey) async {
    await _localDb.deletePendingStaffAction(idempotencyKey);
    _pendingStaffActions = await _localDb.loadPendingStaffActions();
    notifyListeners();
  }

}
