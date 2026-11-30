import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/format_and_scan_helpers.dart';
import '../../data/models/staff_models.dart';
import '../../providers/staff_session_controller.dart';
import 'staff_receipt_dialog.dart';

class StaffPaymentDialog extends StatefulWidget {
  const StaffPaymentDialog({super.key});

  @override
  State<StaffPaymentDialog> createState() => _StaffPaymentDialogState();
}

class _StaffPaymentDialogState extends State<StaffPaymentDialog> {
  final _paidCtrl = TextEditingController();
  final _splitCashCtrl = TextEditingController(text: '0');
  final _splitQrisCtrl = TextEditingController(text: '0');
  final _splitTransferCtrl = TextEditingController(text: '0');
  final _splitKasbonCtrl = TextEditingController(text: '0');
  final _noteCtrl = TextEditingController();
  final _paidFocusNode = FocusNode();

  bool _requestPrint = true;
  bool _useCreditBalance = false;
  double _creditBal = 0.0;

  @override
  void initState() {
    super.initState();
    final ctrl = Provider.of<StaffSessionController>(context, listen: false);
    _requestPrint = ctrl.autoPrintStaffTransactions;
    _creditBal = _lookupCustomerCredit(ctrl, ctrl.customerId);
    _paidCtrl.text = ctrl.grandTotal.toStringAsFixed(0);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ctrl.setCreditUsed(0.0);
      ctrl.setAmountPaid(ctrl.grandTotal);
    });
  }

  double _lookupCustomerCredit(StaffSessionController ctrl, int? customerId) {
    if (customerId == null) return 0.0;
    final match = ctrl.customers.where((c) => c.id == customerId).firstOrNull;
    return match?.creditBalance ?? 0.0;
  }

  @override
  void dispose() {
    _paidFocusNode.dispose();
    _paidCtrl.dispose();
    _splitCashCtrl.dispose();
    _splitQrisCtrl.dispose();
    _splitTransferCtrl.dispose();
    _splitKasbonCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  double _parseNum(TextEditingController c) {
    final cleaned = c.text.replaceAll(RegExp(r'[^0-9]'), '');
    return double.tryParse(cleaned) ?? 0.0;
  }

  void _syncSplitFromInputs(StaffSessionController ctrl) {
    final cash = _parseNum(_splitCashCtrl);
    final qris = _parseNum(_splitQrisCtrl);
    final transfer = _parseNum(_splitTransferCtrl);
    final kasbon = ctrl.customerId == null ? 0.0 : _parseNum(_splitKasbonCtrl);
    if (ctrl.customerId == null && _splitKasbonCtrl.text != '0') {
      _splitKasbonCtrl.text = '0';
    }
    var tendered = _parseNum(_paidCtrl);
    if (tendered < cash && cash > 0) {
      tendered = cash;
      _paidCtrl.text = cash.toStringAsFixed(0);
    }
    ctrl.setSplitPayment(
      cashAmount: cash,
      qrisAmount: qris,
      transferAmount: transfer,
      kasbonAmount: kasbon,
      cashTendered: tendered,
    );
  }

  void _resetSplitDefaults(StaffSessionController ctrl, {double? cash, double? qris, double? transfer, double? kasbon}) {
    final due = ctrl.netPayable;
    final c = cash ?? due;
    final q = qris ?? 0.0;
    final t = transfer ?? 0.0;
    final k = ctrl.customerId == null ? 0.0 : (kasbon ?? 0.0);
    _splitCashCtrl.text = c.toStringAsFixed(0);
    _splitQrisCtrl.text = q.toStringAsFixed(0);
    _splitTransferCtrl.text = t.toStringAsFixed(0);
    _splitKasbonCtrl.text = k.toStringAsFixed(0);
    _paidCtrl.text = c.toStringAsFixed(0);
    ctrl.setSplitPayment(
      cashAmount: c,
      qrisAmount: q,
      transferAmount: t,
      kasbonAmount: k,
      cashTendered: c,
    );
  }

  void _applyPaymentMethod(StaffSessionController ctrl, String method) {
    if (method == 'kasbon' && ctrl.customerId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Pilih pelanggan terdaftar terlebih dahulu untuk pembayaran Kasbon.'),
          backgroundColor: AppTheme.accentOrange,
        ),
      );
      return;
    }
    ctrl.setPaymentMethod(method);
    if (method == 'kasbon') {
      _paidCtrl.text = '0';
      ctrl.setAmountPaid(0.0);
    } else if (method == 'campuran') {
      final due = ctrl.netPayable;
      final halfCash = (due / 2).floorToDouble();
      final restQris = (due - halfCash).clamp(0.0, double.infinity);
      _resetSplitDefaults(ctrl, cash: halfCash, qris: restQris);
    } else {
      final due = ctrl.netPayable;
      _paidCtrl.text = due.toStringAsFixed(0);
      ctrl.setAmountPaid(due);
    }
  }

  Future<void> _submit(StaffSessionController ctrl) async {
    final nav = Navigator.of(context);
    final res = await ctrl.submitCheckout(
      note: _noteCtrl.text.trim(),
      requestPrint: _requestPrint,
    );
    if (!mounted) return;
    if (res.receipt != null) {
      nav.pop();
      await showDialog(
        context: nav.context,
        builder: (_) => ChangeNotifierProvider<StaffSessionController>.value(
          value: ctrl,
          child: StaffReceiptDialog(
            receipt: res.receipt!,
            initialPrintJob: res.printJob,
          ),
        ),
      );
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(res.error ?? 'Transaksi gagal disahkan server Admin.'),
        backgroundColor: AppTheme.accentRed,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = Provider.of<StaffSessionController>(context);
    final hasRegisteredCust = ctrl.customerId != null;
    final registeredCustomers = ctrl.customers.where((c) => !c.isWalkIn).toList();
    final netDue = ctrl.netPayable;
    final suggestions = QuickCashHelper.suggestAmounts(netDue);
    final isTunai = ctrl.paymentMethod == 'tunai';
    final isKasbon = ctrl.paymentMethod == 'kasbon';
    final isCampuran = ctrl.paymentMethod == 'campuran';
    final splitSum = ctrl.splitCashAmount +
        ctrl.splitQrisAmount +
        ctrl.splitTransferAmount +
        ctrl.splitKasbonAmount;
    final splitDiff = netDue - splitSum;
    final splitBalanced = !isCampuran || splitDiff.abs() <= 1.0;
    final splitCashShort = isCampuran &&
        ctrl.splitCashAmount > 0.001 &&
        ctrl.amountPaid + 0.01 < ctrl.splitCashAmount;
    final splitNeedsCust =
        isCampuran && (ctrl.splitKasbonAmount > 0.001 || ctrl.creditUsed > 0.001);
    final tunaiInsufficient = isTunai && netDue > 0 && ctrl.amountPaid + 0.01 < netDue;
    final canSubmit = ctrl.canSubmitCheckout &&
        !tunaiInsufficient &&
        (!isKasbon || hasRegisteredCust) &&
        splitBalanced &&
        !splitCashShort &&
        (!splitNeedsCust || hasRegisteredCust);
    final shortfall = (netDue - ctrl.amountPaid).clamp(0.0, double.infinity);

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 460,
          maxHeight: MediaQuery.sizeOf(context).height * 0.92,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Compact Brand Header
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              color: AppTheme.primaryGreen,
              child: Row(
                children: [
                  const Icon(Icons.payments_rounded, color: Colors.white, size: 22),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Pembayaran Transaksi',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                          ),
                        ),
                        Text(
                          'Pengesahan langsung ke POS Admin',
                          style: TextStyle(color: Colors.white70, fontSize: 11.5),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Tutup',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    onPressed: ctrl.isCheckingOut ? null : () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded, color: Colors.white),
                  ),
                ],
              ),
            ),

            // Scrollable Body (keyboard-safe)
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Total Summary Card
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      decoration: BoxDecoration(
                        color: AppTheme.primaryGreenSoft,
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        border: Border.all(color: AppTheme.primaryGreen.withValues(alpha: 0.25)),
                      ),
                      child: Column(
                        children: [
                          const Text(
                            'TOTAL TAGIHAN',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.primaryGreenDark,
                              letterSpacing: 0.6,
                            ),
                          ),
                          const SizedBox(height: 1),
                          Text(
                            CurrencyHelper.format(ctrl.grandTotal),
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 22,
                              color: AppTheme.primaryGreen,
                            ),
                          ),
                          if (ctrl.discountTotal > 0 || ctrl.appliedPromos.isNotEmpty || ctrl.taxAmount > 0) ...[
                            const Divider(height: 12),
                            _summaryRow('Subtotal', CurrencyHelper.format(ctrl.subtotal)),
                            for (final ap in ctrl.appliedPromos) ...[
                              if (ap.discountAmount > 0)
                                _summaryRow(
                                  ap.percentageApplied > 0
                                      ? 'Promo: ${ap.promo.name} (${ap.percentageApplied.toStringAsFixed(0)}%)'
                                      : 'Promo: ${ap.promo.name}',
                                  '-${CurrencyHelper.format(ap.discountAmount)}',
                                  color: Colors.pink,
                                ),
                              if (ap.freeItemsQty > 0)
                                _summaryRow(
                                  'Bonus (${ap.promo.name})',
                                  '+${CurrencyHelper.formatNumber(ap.freeItemsQty)} Gratis (Rp 0)',
                                  color: AppTheme.primaryGreen,
                                ),
                            ],
                            if (ctrl.manualDiscount > 0)
                              _summaryRow(
                                'Diskon Manual',
                                '-${CurrencyHelper.format(ctrl.manualDiscount)}',
                                color: Colors.pink,
                              ),
                            if (ctrl.taxAmount > 0)
                              _summaryRow(
                                'Pajak (${ctrl.taxRate.toStringAsFixed(0)}%)',
                                CurrencyHelper.format(ctrl.taxAmount),
                              ),
                          ],
                          if (ctrl.creditUsed > 0) ...[
                            const Divider(height: 14),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Expanded(
                                  child: Text(
                                    'Potong Saldo Kredit Retur',
                                    style: TextStyle(fontSize: 12, color: AppTheme.accentBlue),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Flexible(
                                  child: Text(
                                    '-${CurrencyHelper.format(ctrl.creditUsed)}',
                                    textAlign: TextAlign.right,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                      color: AppTheme.accentBlue,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Expanded(
                                  child: Text(
                                    'Sisa Harus Dibayar',
                                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Flexible(
                                  child: Text(
                                    CurrencyHelper.format(netDue),
                                    textAlign: TextAlign.right,
                                    style: const TextStyle(
                                      fontSize: 15.5,
                                      fontWeight: FontWeight.bold,
                                      color: AppTheme.primaryGreen,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Customer Selector synced with StaffSessionController
                    DropdownButtonFormField<int?>(
                      initialValue: registeredCustomers.any((c) => c.id == ctrl.customerId)
                          ? ctrl.customerId
                          : null,
                      isExpanded: true,
                      isDense: false,
                      itemHeight: null,
                      decoration: const InputDecoration(
                        labelText: 'Pelanggan',
                        hintText: 'Pelanggan Umum',
                        prefixIcon: Icon(Icons.person_outline_rounded, size: 19),
                        contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      ),
                      selectedItemBuilder: (_) {
                        final labels = [
                          'Pelanggan Umum (Walk-in)',
                          ...registeredCustomers.map(
                            (StaffCustomer c) => c.phone.isNotEmpty ? '${c.name} (${c.phone})' : c.name,
                          ),
                        ];
                        return labels
                            .map(
                              (l) => Align(
                                alignment: AlignmentDirectional.centerStart,
                                child: Text(l, maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false),
                              ),
                            )
                            .toList();
                      },
                      items: [
                        const DropdownMenuItem<int?>(
                          value: null,
                          child: Text(
                            'Pelanggan Umum (Walk-in)',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        ...registeredCustomers.map((StaffCustomer c) => DropdownMenuItem<int?>(
                              value: c.id,
                              child: Text(
                                c.phone.isNotEmpty ? '${c.name} (${c.phone})' : c.name,
                                overflow: TextOverflow.ellipsis,
                              ),
                            )),
                      ],
                      onChanged: (custId) async {
                        final picked = custId == null
                            ? null
                            : registeredCustomers.where((c) => c.id == custId).firstOrNull;
                        await ctrl.setCustomer(picked);
                        if (!mounted) return;
                        setState(() {
                          _creditBal = _lookupCustomerCredit(ctrl, picked?.id);
                          _useCreditBalance = false;
                          ctrl.setCreditUsed(0.0);
                          final due = ctrl.netPayable;
                          if (ctrl.paymentMethod == 'campuran') {
                            final halfCash = (due / 2).floorToDouble();
                            _resetSplitDefaults(
                              ctrl,
                              cash: halfCash,
                              qris: (due - halfCash).clamp(0.0, double.infinity),
                            );
                          } else if (ctrl.paymentMethod != 'kasbon') {
                            _paidCtrl.text = due.toStringAsFixed(0);
                            ctrl.setAmountPaid(due);
                          }
                        });
                      },
                    ),

                    if (hasRegisteredCust && _creditBal > 0) ...[
                      const SizedBox(height: 10),
                      Material(
                        color: AppTheme.accentBlue.withValues(alpha: 0.08),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                          side: BorderSide(color: AppTheme.accentBlue.withValues(alpha: 0.35)),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: CheckboxListTile(
                          dense: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
                          value: _useCreditBalance,
                          title: const Text(
                            'Gunakan Saldo Kredit Retur',
                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold),
                          ),
                          subtitle: Text(
                            'Tersedia: ${CurrencyHelper.format(_creditBal)}',
                            style: const TextStyle(fontSize: 11, color: AppTheme.accentBlue),
                          ),
                          onChanged: (v) {
                            final enable = v ?? false;
                            setState(() {
                              _useCreditBalance = enable;
                              final used =
                                  enable ? (_creditBal > ctrl.grandTotal ? ctrl.grandTotal : _creditBal) : 0.0;
                              ctrl.setCreditUsed(used);
                              final due = ctrl.netPayable;
                              if (ctrl.paymentMethod == 'campuran') {
                                final halfCash = (due / 2).floorToDouble();
                                _resetSplitDefaults(
                                  ctrl,
                                  cash: halfCash,
                                  qris: (due - halfCash).clamp(0.0, double.infinity),
                                );
                              } else {
                                _paidCtrl.text = due.toStringAsFixed(0);
                                ctrl.setAmountPaid(due);
                              }
                            });
                          },
                        ),
                      ),
                    ],

                    const SizedBox(height: 14),
                    const Text(
                      'Metode Pembayaran',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: AppTheme.textDark),
                    ),
                    const SizedBox(height: 8),

                    // Responsive Payment Method Grid/Row matching Admin POS style
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final textScale = MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 1.5);
                        final singleRowFits = (constraints.maxWidth - 24) / 5 >= 58 * textScale;
                        final tunai = _methodTile(
                          ctrl: ctrl,
                          value: 'tunai',
                          label: 'Tunai',
                          icon: Icons.payments_rounded,
                        );
                        final qris = _methodTile(
                          ctrl: ctrl,
                          value: 'qris',
                          label: 'QRIS',
                          icon: Icons.qr_code_2_rounded,
                        );
                        final transfer = _methodTile(
                          ctrl: ctrl,
                          value: 'transfer',
                          label: 'Transfer',
                          icon: Icons.account_balance_rounded,
                        );
                        final kasbon = _methodTile(
                          ctrl: ctrl,
                          value: 'kasbon',
                          label: 'Kasbon',
                          icon: Icons.hourglass_top_rounded,
                          mutedDisabled: !hasRegisteredCust,
                        );
                        final campuran = _methodTile(
                          ctrl: ctrl,
                          value: 'campuran',
                          label: 'Campuran',
                          icon: Icons.call_split_rounded,
                        );
                        if (!singleRowFits) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  Expanded(child: tunai),
                                  const SizedBox(width: 8),
                                  Expanded(child: qris),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  Expanded(child: transfer),
                                  const SizedBox(width: 8),
                                  Expanded(child: kasbon),
                                ],
                              ),
                              const SizedBox(height: 8),
                              campuran,
                            ],
                          );
                        }
                        return Row(
                          children: [
                            Expanded(child: tunai),
                            const SizedBox(width: 6),
                            Expanded(child: qris),
                            const SizedBox(width: 6),
                            Expanded(child: transfer),
                            const SizedBox(width: 6),
                            Expanded(child: kasbon),
                            const SizedBox(width: 6),
                            Expanded(child: campuran),
                          ],
                        );
                      },
                    ),
                    if (!hasRegisteredCust)
                      const Padding(
                        padding: EdgeInsets.only(top: 5),
                        child: Text(
                          'Kasbon hanya aktif jika pelanggan terdaftar dipilih.',
                          style: TextStyle(fontSize: 11, color: AppTheme.textMuted),
                        ),
                      ),

                    const SizedBox(height: 12),

                    // Method-specific sections
                    if (isTunai) ...[
                      TextField(
                        controller: _paidCtrl,
                        focusNode: _paidFocusNode,
                        keyboardType: TextInputType.number,
                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                        decoration: AppTheme.denseInputDecoration(
                          hintText: '0',
                          prefixIcon: Icons.money_rounded,
                        ).copyWith(
                          labelText: 'Uang Diterima',
                          prefixText: 'Rp ',
                          suffixIcon: _paidCtrl.text.isNotEmpty
                              ? IconButton(
                                  icon: const Icon(Icons.clear_rounded, size: 18),
                                  onPressed: () {
                                    _paidCtrl.clear();
                                    ctrl.setAmountPaid(0);
                                  },
                                )
                              : null,
                        ),
                        onChanged: (v) {
                          final cleaned = v.replaceAll(RegExp(r'[^0-9]'), '');
                          ctrl.setAmountPaid(double.tryParse(cleaned) ?? 0.0);
                        },
                      ),
                      if (suggestions.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: suggestions.map((amt) {
                            final isExact = (amt - netDue).abs() < 1;
                            final isSelected = (ctrl.amountPaid - amt).abs() < 1;
                            return ChoiceChip(
                              selected: isSelected,
                              selectedColor: AppTheme.primaryGreenSoft,
                              side: BorderSide(
                                color: isSelected ? AppTheme.primaryGreen : AppTheme.borderLight,
                              ),
                              label: Text(
                                isExact
                                    ? '${CurrencyHelper.format(amt)} (Pas)'
                                    : CurrencyHelper.format(amt),
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                                  color: isSelected ? AppTheme.primaryGreen : AppTheme.textDark,
                                ),
                              ),
                              onSelected: (_) {
                                _paidCtrl.text = amt.toStringAsFixed(0);
                                ctrl.setAmountPaid(amt);
                              },
                            );
                          }).toList(),
                        ),
                      ],
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: tunaiInsufficient ? AppTheme.accentRedSoft : AppTheme.lightGreyBg,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: tunaiInsufficient
                                ? AppTheme.accentRed.withValues(alpha: 0.35)
                                : AppTheme.borderLight,
                          ),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                tunaiInsufficient ? 'Kurang Bayar' : 'Kembalian',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
                                  color: tunaiInsufficient ? AppTheme.accentRed : AppTheme.textDark,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                CurrencyHelper.format(
                                  tunaiInsufficient ? shortfall : ctrl.changeAmount,
                                ),
                                textAlign: TextAlign.right,
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 16,
                                  color: tunaiInsufficient ? AppTheme.accentRed : AppTheme.primaryGreen,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ] else if (ctrl.paymentMethod == 'qris') ...[
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppTheme.accentBlue.withValues(alpha: 0.06),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: AppTheme.accentBlue.withValues(alpha: 0.25)),
                        ),
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(4),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: QrImageView(
                                data: 'KASIRTOKO-QRIS|${netDue.toInt()}',
                                size: 58,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'Pembayaran QRIS',
                                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    'Pastikan pembayaran ${CurrencyHelper.format(netDue)} sudah masuk sebelum menyelesaikan.',
                                    style: const TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ] else if (ctrl.paymentMethod == 'transfer') ...[
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppTheme.lightGreyBg,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: AppTheme.borderLight),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.account_balance_rounded, color: AppTheme.primaryGreen),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'Transfer sebesar ${CurrencyHelper.format(netDue)}. Verifikasi mutasi masuk sebelum mengesahkan.',
                                style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ] else if (isKasbon) ...[
                      TextField(
                        controller: _paidCtrl,
                        keyboardType: TextInputType.number,
                        decoration: AppTheme.denseInputDecoration(
                          hintText: '0',
                          prefixIcon: Icons.hourglass_bottom_rounded,
                        ).copyWith(
                          labelText: 'Uang Muka / DP (Isi 0 jika tempo penuh)',
                          prefixText: 'Rp ',
                        ),
                        onChanged: (v) {
                          final cleaned = v.replaceAll(RegExp(r'[^0-9]'), '');
                          ctrl.setAmountPaid(double.tryParse(cleaned) ?? 0.0);
                        },
                      ),
                    
                    ] else if (isCampuran) ...[
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: AppTheme.primaryGreenSoft.withValues(alpha: 0.4),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: AppTheme.primaryGreen.withValues(alpha: 0.35)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const Text(
                              'Rincian Pembayaran Campuran',
                              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold),
                            ),
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                ActionChip(
                                  label: const Text('Tunai + QRIS', style: TextStyle(fontSize: 11)),
                                  onPressed: () {
                                    final half = (netDue / 2).floorToDouble();
                                    _resetSplitDefaults(
                                      ctrl,
                                      cash: half,
                                      qris: (netDue - half).clamp(0.0, double.infinity),
                                    );
                                  },
                                ),
                                ActionChip(
                                  label: const Text('Tunai + Transfer', style: TextStyle(fontSize: 11)),
                                  onPressed: () {
                                    final half = (netDue / 2).floorToDouble();
                                    _resetSplitDefaults(
                                      ctrl,
                                      cash: half,
                                      transfer: (netDue - half).clamp(0.0, double.infinity),
                                    );
                                  },
                                ),
                                if (hasRegisteredCust)
                                  ActionChip(
                                    label: const Text('DP Tunai + Kasbon', style: TextStyle(fontSize: 11)),
                                    onPressed: () {
                                      final half = (netDue / 2).floorToDouble();
                                      _resetSplitDefaults(
                                        ctrl,
                                        cash: half,
                                        kasbon: (netDue - half).clamp(0.0, double.infinity),
                                      );
                                    },
                                  ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: _splitCashCtrl,
                                    keyboardType: TextInputType.number,
                                    decoration: AppTheme.denseInputDecoration(hintText: '0').copyWith(
                                      labelText: 'Tunai',
                                      prefixText: 'Rp ',
                                    ),
                                    onChanged: (_) => _syncSplitFromInputs(ctrl),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: TextField(
                                    controller: _splitQrisCtrl,
                                    keyboardType: TextInputType.number,
                                    decoration: AppTheme.denseInputDecoration(hintText: '0').copyWith(
                                      labelText: 'QRIS',
                                      prefixText: 'Rp ',
                                    ),
                                    onChanged: (_) => _syncSplitFromInputs(ctrl),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: _splitTransferCtrl,
                                    keyboardType: TextInputType.number,
                                    decoration: AppTheme.denseInputDecoration(hintText: '0').copyWith(
                                      labelText: 'Transfer',
                                      prefixText: 'Rp ',
                                    ),
                                    onChanged: (_) => _syncSplitFromInputs(ctrl),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: TextField(
                                    controller: _splitKasbonCtrl,
                                    enabled: hasRegisteredCust,
                                    keyboardType: TextInputType.number,
                                    decoration: AppTheme.denseInputDecoration(hintText: '0').copyWith(
                                      labelText: 'Kasbon',
                                      prefixText: 'Rp ',
                                    ),
                                    onChanged: (_) => _syncSplitFromInputs(ctrl),
                                  ),
                                ),
                              ],
                            ),
                            if (ctrl.splitCashAmount > 0.001) ...[
                              const SizedBox(height: 8),
                              TextField(
                                controller: _paidCtrl,
                                keyboardType: TextInputType.number,
                                decoration: AppTheme.denseInputDecoration(hintText: '0').copyWith(
                                  labelText: 'Uang Tunai Diterima (Untuk Kembalian)',
                                  prefixText: 'Rp ',
                                ),
                                onChanged: (_) => _syncSplitFromInputs(ctrl),
                              ),
                              if (ctrl.changeAmount > 0)
                                Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Text(
                                    'Kembalian Tunai: ${CurrencyHelper.format(ctrl.changeAmount)}',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                      color: AppTheme.primaryGreen,
                                    ),
                                  ),
                                ),
                            ],
                            const SizedBox(height: 8),
                            Text(
                              splitBalanced
                                  ? 'Rincian campuran pas (${CurrencyHelper.format(splitSum)}) — hanya Tunai neto (${CurrencyHelper.format(ctrl.splitCashAmount)}) yang masuk kas tunai.'
                                  : 'Total rincian ${CurrencyHelper.format(splitSum)} belum sama dengan tagihan ${CurrencyHelper.format(netDue)} (selisih ${CurrencyHelper.format(splitDiff.abs())}).',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: splitBalanced ? AppTheme.primaryGreen : AppTheme.accentRed,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],

                    const SizedBox(height: 12),
                    TextField(
                      controller: _noteCtrl,
                      decoration: AppTheme.denseInputDecoration(
                        hintText: 'Mis. Tanpa kantong plastik / meja 4',
                        prefixIcon: Icons.note_alt_outlined,
                      ).copyWith(labelText: 'Catatan Nota (Opsional)'),
                    ),
                    const SizedBox(height: 4),
                    SwitchListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      activeThumbColor: AppTheme.primaryGreen,
                      title: const Text(
                        'Cetak Struk di Printer Admin',
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                      subtitle: const Text(
                        'Kirim antrean cetak otomatis setelah disahkan',
                        style: TextStyle(fontSize: 11, color: AppTheme.textMuted),
                      ),
                      value: _requestPrint,
                      onChanged: (v) => setState(() => _requestPrint = v),
                    ),
                  ],
                ),
              ),
            ),

            // Sticky Bottom CTA Bar
            Container(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
              decoration: const BoxDecoration(
                color: AppTheme.lightGreyBg,
                border: Border(top: BorderSide(color: AppTheme.borderLight)),
              ),
              child: SafeArea(
                top: false,
                child: Row(
                  children: [
                    OutlinedButton(
                      onPressed: ctrl.isCheckingOut ? null : () => Navigator.pop(context),
                      child: const Text('Batal'),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: canSubmit ? () => _submit(ctrl) : null,
                        icon: ctrl.isCheckingOut
                            ? const SizedBox(
                                height: 16,
                                width: 16,
                                child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                              )
                            : const Icon(Icons.check_circle_outline_rounded, size: 19),
                        label: Text(
                          ctrl.isCheckingOut ? 'Memproses...' : 'Sahkan & Bayar',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _methodTile({
    required StaffSessionController ctrl,
    required String value,
    required String label,
    required IconData icon,
    bool mutedDisabled = false,
  }) {
    final selected = ctrl.paymentMethod == value;
    final fgColor = selected
        ? AppTheme.primaryGreen
        : (mutedDisabled ? AppTheme.textMuted.withValues(alpha: 0.55) : AppTheme.textSecondary);

    return Material(
      color: selected ? AppTheme.primaryGreenSoft : Colors.white,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => _applyPaymentMethod(ctrl, value),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected ? AppTheme.primaryGreen : AppTheme.borderLight,
              width: selected ? 1.5 : 1.0,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 19, color: fgColor),
              const SizedBox(height: 3),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: selected ? FontWeight.bold : FontWeight.w600,
                  color: fgColor,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _summaryRow(String label, String val, {Color? color}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 1.5),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.5, color: color ?? AppTheme.textSecondary),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              val,
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: color ?? AppTheme.textDark),
            ),
          ],
        ),
      );
}
