import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/services/staff_evidence_photo_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/format_and_scan_helpers.dart';
import '../../data/models/staff_models.dart';
import '../../providers/staff_session_controller.dart';
import '../widgets/staff_evidence_picker_sheet.dart';

class StaffShiftScreen extends StatefulWidget {
  final VoidCallback? onShiftReady;
  const StaffShiftScreen({super.key, this.onShiftReady});

  @override
  State<StaffShiftScreen> createState() => _StaffShiftScreenState();
}

class _StaffShiftScreenState extends State<StaffShiftScreen> {
  final _startingCashCtrl = TextEditingController(text: '0');
  final _actualCashCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();

  // Personal accountability container form
  String _storageType = StaffStorageContainerType.cashBox;
  final _storageLabelCtrl = TextEditingController(text: 'Cash Box Kasir');
  final _acctOpeningCashCtrl = TextEditingController(text: '0');
  final _acctNoteCtrl = TextEditingController();

  int? _selectedRegId;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final ctrl = Provider.of<StaffSessionController>(context, listen: false);
      await ctrl.refreshShiftAndRegisters();
      await ctrl.refreshAccountabilitySummary(silent: true);
      if (mounted) {
        setState(() {
          _selectedRegId = ctrl.assignedRegister?.id ??
              ctrl.registers.where((r) => r.isAuthorized).firstOrNull?.id;
        });
      }
    });
  }

  @override
  void dispose() {
    _startingCashCtrl.dispose();
    _actualCashCtrl.dispose();
    _noteCtrl.dispose();
    _storageLabelCtrl.dispose();
    _acctOpeningCashCtrl.dispose();
    _acctNoteCtrl.dispose();
    super.dispose();
  }

  void _showSnack(String msg, {bool error = false, bool warning = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: error
            ? AppTheme.accentRed
            : (warning ? AppTheme.warning : AppTheme.primaryGreen),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = Provider.of<StaffSessionController>(context);
    final shift = ctrl.currentShift;
    final canOpen = ctrl.registers.any((r) => r.isAuthorized);
    final acctSummary = ctrl.accountabilitySummary;
    final openAcct = ctrl.openAccountabilitySession;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Shift & Laci Kas Terminal'),
        actions: [
          IconButton(
            onPressed: () async {
              await ctrl.refreshShiftAndRegisters();
              await ctrl.refreshAccountabilitySummary(silent: false);
              await ctrl.reconcilePendingStaffActions();
            },
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 500),
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                16,
                16,
                16,
                16 + MediaQuery.viewInsetsOf(context).bottom,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: AppTheme.cardDecoration(),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Mode Operasional: ${ctrl.drawerMode}',
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          ctrl.drawerMode == 'SHARED_DRAWER'
                              ? 'Laci Kas Bersama: beberapa terminal kasir menggunakan satu shift aktif bersama.'
                              : 'Laci Kas Individual: setiap kasir/laci wajib memiliki shift aktif sendiri.',
                          style: const TextStyle(fontSize: 12, color: AppTheme.textMuted),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  if (shift != null && shift.isOpen)
                    _buildActiveShiftCard(ctrl, shift)
                  else
                    _buildOpenShiftCard(ctrl, canOpen),
                  const SizedBox(height: 14),
                  if (ctrl.pendingStaffActions.isNotEmpty) ...[
                    _buildOfflineQueueCard(ctrl),
                    const SizedBox(height: 14),
                  ],
                  if (openAcct != null && openAcct.isOpen)
                    _buildActiveAccountabilityCard(ctrl, openAcct)
                  else
                    _buildOpenAccountabilityCard(ctrl),
                  if (acctSummary != null && acctSummary.discrepancies.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    _buildDiscrepanciesCard(ctrl, acctSummary),
                  ],
                  if (acctSummary != null &&
                      (acctSummary.deposits.isNotEmpty || acctSummary.expenses.isNotEmpty)) ...[
                    const SizedBox(height: 14),
                    _buildRecentHistoryCard(acctSummary),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildActiveShiftCard(StaffSessionController ctrl, dynamic shift) {
    final isMine = shift.cashierId == ctrl.cashier?.id;
    final isIndividual = ctrl.drawerMode == 'INDIVIDUAL_DRAWER';
    final canCloseHere = !isIndividual || isMine;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: AppTheme.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.lock_open_rounded, color: AppTheme.success),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Shift Aktif #${shift.id} Terbuka',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text('Kasir Pembuka : ${shift.cashierName}'),
          Text('Laci Kas       : #${shift.cashRegisterId} (${ctrl.assignedRegister?.name ?? ""})'),
          Text('Modal Awal     : ${CurrencyHelper.format(shift.startingCash)}'),
          const SizedBox(height: 14),
          if (widget.onShiftReady != null)
            ElevatedButton.icon(
              onPressed: widget.onShiftReady,
              icon: const Icon(Icons.point_of_sale_rounded),
              label: const Text('Lanjut ke Layar Kasir'),
            ),
          if (canCloseHere) ...[
            const Divider(height: 28),
            const Text(
              'Tutup Shift (Blind Cash Count)',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _actualCashCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Total Uang Fisik di Laci (Rp)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _noteCtrl,
              decoration: const InputDecoration(
                labelText: 'Catatan Penutupan (wajib jika ada selisih)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            OutlinedButton(
              onPressed: _busy
                  ? null
                  : () async {
                      final actual = double.tryParse(_actualCashCtrl.text.trim());
                      if (actual == null || actual < 0) return;
                      setState(() => _busy = true);
                      final res = await ctrl.closeShift(
                        actualCash: actual,
                        note: _noteCtrl.text,
                      );
                      if (!mounted) return;
                      setState(() => _busy = false);
                      if (res == null && ctrl.lastError != null) {
                        _showSnack(ctrl.lastError!, error: true);
                      } else if (res != null) {
                        _showSnack(
                          'Shift ditutup. Selisih: ${CurrencyHelper.format((res['difference'] as num).toDouble())}',
                        );
                      }
                    },
              child: const Text('Tutup Shift Ini'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildOpenShiftCard(StaffSessionController ctrl, bool canOpen) {
    final authorizedRegs = ctrl.registers.where((r) => r.isAuthorized).toList();
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: AppTheme.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Row(
            children: [
              Icon(Icons.lock_clock_rounded, color: AppTheme.warning),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Belum Ada Shift Terbuka',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (!canOpen)
            const Text(
              'Terminal/kasir Anda belum ditugaskan laci kas yang sah di Admin. Gunakan Sesi Kas Pribadi di bawah atau hubungi Admin.',
              style: TextStyle(color: AppTheme.accentRed, fontSize: 12.5),
            )
          else ...[
            DropdownButtonFormField<int>(
              initialValue: _selectedRegId ?? authorizedRegs.first.id,
              isExpanded: true,
              isDense: false,
              itemHeight: null,
              decoration: const InputDecoration(
                labelText: 'Laci Kas yang Ditugaskan',
                border: OutlineInputBorder(),
                contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              ),
              selectedItemBuilder: (_) => authorizedRegs
                  .map(
                    (r) => Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Text(
                        '${r.registerCode} — ${r.name}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        softWrap: false,
                      ),
                    ),
                  )
                  .toList(),
              items: authorizedRegs
                  .map((r) => DropdownMenuItem<int>(
                        value: r.id,
                        child: Text(
                          '${r.registerCode} — ${r.name}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ))
                  .toList(),
              onChanged: (v) => setState(() => _selectedRegId = v),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _startingCashCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Modal Awal Laci (Rp)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 14),
            ElevatedButton.icon(
              onPressed: _busy
                  ? null
                  : () async {
                      final regId = _selectedRegId ?? authorizedRegs.first.id;
                      final cash = double.tryParse(_startingCashCtrl.text.trim()) ?? -1;
                      if (cash < 0) return;
                      setState(() => _busy = true);
                      final ok = await ctrl.openShift(
                        cashRegisterId: regId,
                        startingCash: cash,
                      );
                      if (!mounted) return;
                      setState(() => _busy = false);
                      if (!ok && ctrl.lastError != null) {
                        _showSnack(ctrl.lastError!, error: true);
                      } else if (ok && widget.onShiftReady != null) {
                        widget.onShiftReady!();
                      }
                    },
              icon: const Icon(Icons.play_arrow_rounded),
              label: const Text('Buka Shift Kasir'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildOfflineQueueCard(StaffSessionController ctrl) {
    final items = ctrl.pendingStaffActions;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.warning.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.warning.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.cloud_upload_rounded, color: AppTheme.warning),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Antrean Sinkronisasi Lokal (${items.length})',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5),
                ),
              ),
              TextButton.icon(
                onPressed: () => ctrl.reconcilePendingStaffActions(),
                icon: const Icon(Icons.sync_rounded, size: 16),
                label: const Text('Kirim'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          for (final item in items)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.actionLabel,
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                        ),
                        if (item.photoSha256.isNotEmpty)
                          Text(
                            'Foto SHA-256: ${item.photoSha256.substring(0, item.photoSha256.length >= 12 ? 12 : item.photoSha256.length)}...',
                            style: const TextStyle(fontSize: 10.5, color: AppTheme.textMuted),
                          ),
                        if (item.errorMessage != null && item.errorMessage!.isNotEmpty)
                          Text(
                            item.errorMessage!,
                            style: const TextStyle(fontSize: 11, color: AppTheme.accentRed),
                          ),
                      ],
                    ),
                  ),
                  if (item.status == 'failed') ...[
                    IconButton(
                      tooltip: 'Coba ulang',
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      onPressed: () => ctrl.retryFailedStaffAction(item.idempotencyKey),
                    ),
                    IconButton(
                      tooltip: 'Hapus',
                      icon: const Icon(Icons.close_rounded, size: 18, color: AppTheme.accentRed),
                      onPressed: () => ctrl.dismissFailedStaffAction(item.idempotencyKey),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildOpenAccountabilityCard(StaffSessionController ctrl) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: AppTheme.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Row(
            children: [
              Icon(Icons.account_balance_wallet_rounded, color: AppTheme.primaryGreen),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Pertanggungjawaban Kas Pribadi (Tanpa Laci Fisik)',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'Kasir tetap dapat bertransaksi & melacak tanggung jawab uang tunainya secara terpisah memakai tas pinggang, dompet kasir, cash box, atau penyimpanan bersama.',
            style: TextStyle(fontSize: 12, color: AppTheme.textMuted),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: _storageType,
            isExpanded: true,
            isDense: false,
            itemHeight: null,
            decoration: const InputDecoration(
              labelText: 'Lokasi / Wadah Penyimpanan Uang',
              border: OutlineInputBorder(),
              contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            ),
            items: StaffStorageContainerType.all
                .map(
                  (t) => DropdownMenuItem<String>(
                    value: t,
                    child: Text(
                      StaffStorageContainerType.label(t),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                )
                .toList(),
            onChanged: (v) {
              if (v == null) return;
              setState(() {
                _storageType = v;
                _storageLabelCtrl.text = StaffStorageContainerType.label(v);
              });
            },
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _storageLabelCtrl,
            decoration: const InputDecoration(
              labelText: 'Nama/Keterangan Wadah (misal: Tas Pinggang Budi)',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _acctOpeningCashCtrl,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'Modal Tunai Awal (Rp)',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _acctNoteCtrl,
            decoration: const InputDecoration(
              labelText: 'Catatan (Opsional)',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          ElevatedButton.icon(
            onPressed: _busy || ctrl.accountabilityBusy
                ? null
                : () async {
                    final openCash = double.tryParse(_acctOpeningCashCtrl.text.trim()) ?? 0.0;
                    if (openCash < 0) return;
                    setState(() => _busy = true);
                    final res = await ctrl.openPersonalAccountabilitySession(
                      storageType: _storageType,
                      storageLabel: _storageLabelCtrl.text,
                      openingCash: openCash,
                      note: _acctNoteCtrl.text,
                    );
                    if (!mounted) return;
                    setState(() => _busy = false);
                    _showSnack(res.message, error: !res.success);
                    if (res.success && widget.onShiftReady != null) {
                      widget.onShiftReady!();
                    }
                  },
            icon: const Icon(Icons.wallet_rounded),
            label: const Text('Buka Sesi Kas Pribadi'),
          ),
        ],
      ),
    );
  }

  Widget _buildActiveAccountabilityCard(
    StaffSessionController ctrl,
    StaffAccountabilitySession sess,
  ) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: AppTheme.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.verified_user_rounded, color: AppTheme.primaryGreen),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Sesi Kasir: ${sess.sessionCode}',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5),
                    ),
                    Text(
                      '${sess.cashierName} • ${sess.storageTypeLabel} (${sess.storageLabel})',
                      style: const TextStyle(fontSize: 12, color: AppTheme.textMuted),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const Divider(height: 20),
          _kv('Modal Awal Tunai', CurrencyHelper.format(sess.openingCash)),
          _kv('Penjualan Tunai Neto', CurrencyHelper.format(sess.cashSalesNet)),
          if (sess.adminCashTopup > 0)
            _kv('Tambahan Modal Admin', CurrencyHelper.format(sess.adminCashTopup)),
          if (sess.cashRefunds > 0)
            _kv('Retur Tunai', '- ${CurrencyHelper.format(sess.cashRefunds)}'),
          _kv('Pengeluaran Disetujui Admin', '- ${CurrencyHelper.format(sess.approvedCashExpenses)}'),
          _kv('Non-Tunai (QRIS/Transfer/Kasbon)', CurrencyHelper.format(sess.nonCashSalesTotal)),
          const Divider(height: 16),
          _kv(
            'Saldo Kas Diakui Sistem',
            CurrencyHelper.format(sess.recognizedExpectedCash),
            bold: true,
          ),
          _kv('Setoran Diterima Admin', CurrencyHelper.format(sess.adminVerifiedDeposit)),
          _kv(
            'Sisa Wajib Disetor (Diakui)',
            CurrencyHelper.format(sess.remainingRecognizedToDeposit),
            bold: true,
            valueColor: AppTheme.primaryGreen,
          ),
          if (sess.unverifiedCashExpenses > 0.001) ...[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppTheme.warning.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppTheme.warning.withValues(alpha: 0.4)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _kv(
                    'Pengeluaran Pending Admin',
                    '- ${CurrencyHelper.format(sess.unverifiedCashExpenses)}',
                    valueColor: AppTheme.warning,
                  ),
                  _kv(
                    'Proyeksi Saldo Sementara',
                    CurrencyHelper.format(sess.provisionalRemainingAfterUnverified),
                    bold: true,
                  ),
                  const SizedBox(height: 2),
                  const Text(
                    'Pengeluaran menunggu persetujuan Admin belum mengurangi kewajiban saldo kas diakui.',
                    style: TextStyle(fontSize: 11, color: AppTheme.textMuted),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ElevatedButton.icon(
                onPressed: () => _openExpenseDialog(ctrl, sess),
                icon: const Icon(Icons.receipt_long_rounded, size: 18),
                label: const Text('Ajukan Pengeluaran'),
              ),
              OutlinedButton.icon(
                onPressed: () => _openDepositDialog(ctrl, sess),
                icon: const Icon(Icons.payments_rounded, size: 18),
                label: const Text('Lapor Setoran'),
              ),
              OutlinedButton.icon(
                onPressed: () => _openCloseAccountabilityDialog(ctrl, sess),
                icon: const Icon(Icons.lock_outline_rounded, size: 18),
                label: const Text('Tutup Sesi Kas'),
              ),
            ],
          ),
          if (widget.onShiftReady != null) ...[
            const SizedBox(height: 10),
            ElevatedButton.icon(
              onPressed: widget.onShiftReady,
              icon: const Icon(Icons.point_of_sale_rounded),
              label: const Text('Lanjut ke Layar Kasir'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildDiscrepanciesCard(
    StaffSessionController ctrl,
    StaffAccountabilitySummary summary,
  ) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: AppTheme.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.gavel_rounded, color: AppTheme.warning),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Pemeriksaan Selisih & Kewajiban Saya',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          _kv('Kewajiban Ditetapkan Belum Lunas', CurrencyHelper.format(summary.totalConfirmedObligation), bold: true),
          _kv('Dalam Pemeriksaan Admin', CurrencyHelper.format(summary.totalUnderInvestigation)),
          const Divider(height: 16),
          for (final c in summary.discrepancies.take(5))
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: c.isPendingInvestigation
                    ? AppTheme.warning.withValues(alpha: 0.08)
                    : (c.canSubmitRepayment
                        ? AppTheme.accentRed.withValues(alpha: 0.07)
                        : AppTheme.success.withValues(alpha: 0.08)),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.black12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _kv('${c.caseCode} (${c.discrepancyType})', CurrencyHelper.format(c.initialDiscrepancyAmount), bold: true),
                  Text(
                    'Keputusan: ${c.liabilityDecisionLabel}',
                    style: const TextStyle(fontSize: 12),
                  ),
                  if (c.liabilityConfirmed) ...[
                    _kv('Sisa Kewajiban', CurrencyHelper.format(c.remainingObligation), bold: true, valueColor: AppTheme.accentRed),
                    if (c.canSubmitRepayment) ...[
                      const SizedBox(height: 6),
                      Align(
                        alignment: Alignment.centerRight,
                        child: ElevatedButton.icon(
                          onPressed: () => _openShortagePaymentDialog(ctrl, c),
                          icon: const Icon(Icons.payments_outlined, size: 16),
                          label: const Text('Cicil / Bayar Kekurangan'),
                        ),
                      ),
                    ],
                  ] else
                    const Text(
                      'Belum ditetapkan sebagai utang kasir. Menunggu pemeriksaan Admin.',
                      style: TextStyle(fontSize: 11.5, color: AppTheme.textMuted),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildRecentHistoryCard(StaffAccountabilitySummary summary) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: AppTheme.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Riwayat Setoran & Pengeluaran Saya',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5),
          ),
          const SizedBox(height: 8),
          for (final d in summary.deposits.take(5))
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: _kv(
                '${d.stageLabel} (${d.statusLabel})',
                CurrencyHelper.format(d.reportedAmount),
              ),
            ),
          for (final e in summary.expenses.take(5))
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _kv(
                    'Keluar: ${e.category} (${e.statusLabel})',
                    CurrencyHelper.format(e.amount),
                  ),
                  if (e.isRejected && e.rejectionReason.isNotEmpty)
                    Text(
                      'Alasan ditolak: ${e.rejectionReason}',
                      style: const TextStyle(fontSize: 11, color: AppTheme.accentRed),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _openExpenseDialog(
    StaffSessionController ctrl,
    StaffAccountabilitySession sess,
  ) async {
    const categories = [
      'Beli Plastik / Kemasan',
      'Beli Galon / Air Minum',
      'Bayar Paket / Kurir',
      'Beli Kertas Struk / ATK',
      'Operasional Lainnya',
    ];
    String selectedCat = categories.first;
    final amountCtrl = TextEditingController();
    final noteCtrl = TextEditingController();
    StaffProcessedEvidence? pickedPhoto;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('Ajukan Pengeluaran Kas'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: SingleChildScrollView(
              padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Pengeluaran fisik akan dicatat sebagai "Menunggu Verifikasi Admin" dan baru mengurangi saldo diakui setelah disetujui Admin.',
                    style: TextStyle(fontSize: 12, color: AppTheme.textMuted),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: selectedCat,
                    isExpanded: true,
                    isDense: false,
                    itemHeight: null,
                    decoration: const InputDecoration(
                      labelText: 'Kategori Pengeluaran',
                      border: OutlineInputBorder(),
                    ),
                    items: categories
                        .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                        .toList(),
                    onChanged: (v) => setDlg(() => selectedCat = v ?? categories.first),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: amountCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Nominal Pengeluaran (Rp)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: noteCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Keterangan Keperluan',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final ev = await StaffEvidencePickerHelper.pickOrCapture(
                        ctx,
                        prefix: 'exp',
                        title: 'Foto Bukti Pengeluaran Kas',
                      );
                      if (ev != null) setDlg(() => pickedPhoto = ev);
                    },
                    icon: const Icon(Icons.camera_alt_rounded),
                    label: Text(
                      pickedPhoto == null
                          ? 'Lampirkan Foto Bukti (Kamera / Galeri)'
                          : 'Foto siap (${(pickedPhoto!.sizeBytes / 1024).toStringAsFixed(0)} KB)',
                    ),
                  ),
                  if (pickedPhoto != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      'SHA-256: ${pickedPhoto!.sha256Hex.substring(0, 16)}...',
                      style: const TextStyle(fontSize: 11, color: AppTheme.primaryGreen),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
            ElevatedButton(
              onPressed: () async {
                final amt = double.tryParse(amountCtrl.text.trim()) ?? 0.0;
                if (amt <= 0) return;
                Navigator.pop(ctx);
                final res = await ctrl.submitCashExpenseWithPhoto(
                  category: selectedCat,
                  amount: amt,
                  note: noteCtrl.text,
                  accountabilitySessionId: sess.id,
                  photo: pickedPhoto,
                );
                _showSnack(res.message, error: !res.success, warning: res.queuedOffline);
              },
              child: const Text('Ajukan'),
            ),
          ],
        ),
      ),
    );
    amountCtrl.dispose();
    noteCtrl.dispose();
  }

  Future<void> _openDepositDialog(
    StaffSessionController ctrl,
    StaffAccountabilitySession sess,
  ) async {
    String stage = 'partial_mid_shift';
    final amtCtrl = TextEditingController(
      text: sess.remainingRecognizedToDeposit > 0
          ? sess.remainingRecognizedToDeposit.toStringAsFixed(0)
          : '',
    );
    final locCtrl = TextEditingController(text: sess.storageLabel);
    final holderCtrl = TextEditingController(text: sess.cashierName);
    final noteCtrl = TextEditingController();
    StaffProcessedEvidence? pickedPhoto;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('Lapor Setoran Kasir'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: SingleChildScrollView(
              padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: stage,
                    isExpanded: true,
                    isDense: false,
                    itemHeight: null,
                    decoration: const InputDecoration(
                      labelText: 'Tahap Setoran',
                      border: OutlineInputBorder(),
                    ),
                    items: const [
                      DropdownMenuItem(value: 'partial_mid_shift', child: Text('Setoran Bertahap')),
                      DropdownMenuItem(value: 'closing', child: Text('Setoran Penutup')),
                      DropdownMenuItem(value: 'follow_up', child: Text('Setoran Susulan')),
                    ],
                    onChanged: (v) => setDlg(() => stage = v ?? 'partial_mid_shift'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: amtCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Nominal Dilaporkan (Rp)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: locCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Lokasi / Wadah Penyimpanan',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: holderCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Pemegang Fisik Saat Ini',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: noteCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Catatan Kasir',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final ev = await StaffEvidencePickerHelper.pickOrCapture(
                        ctx,
                        prefix: 'dep',
                        title: 'Foto Bukti Setoran Kasir',
                      );
                      if (ev != null) setDlg(() => pickedPhoto = ev);
                    },
                    icon: const Icon(Icons.camera_alt_rounded),
                    label: Text(
                      pickedPhoto == null
                          ? 'Lampirkan Foto Setoran (Kamera / Galeri)'
                          : 'Foto siap (${(pickedPhoto!.sizeBytes / 1024).toStringAsFixed(0)} KB)',
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
            ElevatedButton(
              onPressed: () async {
                final amt = double.tryParse(amtCtrl.text.trim()) ?? 0.0;
                if (amt <= 0) return;
                Navigator.pop(ctx);
                final res = await ctrl.reportDepositWithPhoto(
                  reportedAmount: amt,
                  depositStage: stage,
                  storageLocation: locCtrl.text,
                  custodyHolderName: holderCtrl.text,
                  cashierNote: noteCtrl.text,
                  accountabilitySessionId: sess.id,
                  photo: pickedPhoto,
                );
                _showSnack(res.message, error: !res.success, warning: res.queuedOffline);
              },
              child: const Text('Kirim Setoran'),
            ),
          ],
        ),
      ),
    );
    amtCtrl.dispose();
    locCtrl.dispose();
    holderCtrl.dispose();
    noteCtrl.dispose();
  }

  Future<void> _openCloseAccountabilityDialog(
    StaffSessionController ctrl,
    StaffAccountabilitySession sess,
  ) async {
    final countedCtrl = TextEditingController();
    final depositCtrl = TextEditingController();
    final locCtrl = TextEditingController(text: sess.storageLabel);
    final noteCtrl = TextEditingController();
    StaffProcessedEvidence? pickedPhoto;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('Tutup Sesi Kas Mandiri'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: SingleChildScrollView(
              padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Menutup sesi Anda tidak menghalangi kasir lain beroperasi dan dapat dilakukan meski setoran masih menunggu konfirmasi Admin.',
                    style: TextStyle(fontSize: 12, color: AppTheme.textMuted),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: countedCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Total Uang Fisik Dihitung (Rp)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: depositCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Nominal Disetor Penutup (Opsional, Rp)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: locCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Lokasi Penyerahan / Penyimpanan',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: noteCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Catatan Penutupan',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final ev = await StaffEvidencePickerHelper.pickOrCapture(
                        ctx,
                        prefix: 'cls',
                        title: 'Foto Bukti Penutupan Sesi Kas',
                      );
                      if (ev != null) setDlg(() => pickedPhoto = ev);
                    },
                    icon: const Icon(Icons.camera_alt_rounded),
                    label: Text(
                      pickedPhoto == null
                          ? 'Foto Bukti Penutupan (Kamera / Galeri)'
                          : 'Foto siap (${(pickedPhoto!.sizeBytes / 1024).toStringAsFixed(0)} KB)',
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
            ElevatedButton(
              onPressed: () async {
                final counted = double.tryParse(countedCtrl.text.trim());
                if (counted == null || counted < 0) return;
                final repDep = double.tryParse(depositCtrl.text.trim());
                Navigator.pop(ctx);
                final res = await ctrl.closePersonalAccountabilityWithPhoto(
                  countedCash: counted,
                  reportedDepositAmount: repDep,
                  storageLocation: locCtrl.text,
                  note: noteCtrl.text,
                  accountabilitySessionId: sess.id,
                  photo: pickedPhoto,
                );
                _showSnack(res.message, error: !res.success, warning: res.queuedOffline);
              },
              child: const Text('Tutup Sesi Kas'),
            ),
          ],
        ),
      ),
    );
    countedCtrl.dispose();
    depositCtrl.dispose();
    locCtrl.dispose();
    noteCtrl.dispose();
  }

  Future<void> _openShortagePaymentDialog(
    StaffSessionController ctrl,
    StaffDiscrepancyCase disc,
  ) async {
    final amtCtrl = TextEditingController(
      text: disc.remainingObligation.toStringAsFixed(0),
    );
    String method = 'tunai';
    final noteCtrl = TextEditingController();
    StaffProcessedEvidence? pickedPhoto;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: Text('Bayar Kekurangan (${disc.caseCode})'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: SingleChildScrollView(
              padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _kv('Sisa Kewajiban', CurrencyHelper.format(disc.remainingObligation), bold: true),
                  const SizedBox(height: 10),
                  TextField(
                    controller: amtCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Nominal Cicilan / Pelunasan (Rp)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: method,
                    isExpanded: true,
                    isDense: false,
                    itemHeight: null,
                    decoration: const InputDecoration(
                      labelText: 'Metode Pembayaran',
                      border: OutlineInputBorder(),
                    ),
                    items: const [
                      DropdownMenuItem(value: 'tunai', child: Text('Tunai ke Admin')),
                      DropdownMenuItem(value: 'transfer', child: Text('Transfer')),
                      DropdownMenuItem(value: 'qris', child: Text('QRIS')),
                    ],
                    onChanged: (v) => setDlg(() => method = v ?? 'tunai'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: noteCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Catatan Pembayaran',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final ev = await StaffEvidencePickerHelper.pickOrCapture(
                        ctx,
                        prefix: 'shp',
                        title: 'Foto Bukti Pembayaran Kekurangan',
                      );
                      if (ev != null) setDlg(() => pickedPhoto = ev);
                    },
                    icon: const Icon(Icons.camera_alt_rounded),
                    label: Text(
                      pickedPhoto == null
                          ? 'Lampirkan Foto Bukti (Kamera / Galeri)'
                          : 'Foto siap (${(pickedPhoto!.sizeBytes / 1024).toStringAsFixed(0)} KB)',
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
            ElevatedButton(
              onPressed: () async {
                final amt = double.tryParse(amtCtrl.text.trim()) ?? 0.0;
                if (amt <= 0) return;
                Navigator.pop(ctx);
                final res = await ctrl.submitShortagePaymentWithPhoto(
                  discrepancyCaseId: disc.id,
                  amount: amt,
                  paymentMethod: method,
                  note: noteCtrl.text,
                  photo: pickedPhoto,
                );
                _showSnack(res.message, error: !res.success, warning: res.queuedOffline);
              },
              child: const Text('Kirim Pembayaran'),
            ),
          ],
        ),
      ),
    );
    amtCtrl.dispose();
    noteCtrl.dispose();
  }

  Widget _kv(String label, String val, {bool bold = false, Color? valueColor}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                color: bold ? AppTheme.textDark : AppTheme.textMuted,
                fontWeight: bold ? FontWeight.w600 : FontWeight.normal,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              val,
              textAlign: TextAlign.end,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: bold ? FontWeight.bold : FontWeight.w600,
                color: valueColor ?? AppTheme.textDark,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
