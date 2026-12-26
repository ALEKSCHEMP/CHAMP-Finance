import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/champ_theme.dart';
import '../../../core/theme/champ_widgets.dart';
import '../../../core/utils/money_formatter.dart';
import '../../../models/models.dart';
import '../../../services/champ_state_provider.dart';
import '../../security/sync_security_modal.dart';
import '../../smart_input/receipt_scanner_dialog.dart';

Future<T?> _showChampModal<T>(BuildContext context, Widget child) {
  return showDialog<T>(
    context: context,
    barrierColor: Colors.black.withOpacity(0.72),
    builder: (dialogContext) {
      final c = dialogContext.champColors;
      return Dialog(
        backgroundColor: c.bgPrimary,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: c.border),
        ),
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(22),
            child: child,
          ),
        ),
      );
    },
  );
}

class _ModalHeader extends StatelessWidget {
  const _ModalHeader({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: <Widget>[
        Expanded(
          child: Text(
            title.toUpperCase(),
            style: ChampTypography.mono(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: c.textPrimary,
            ),
          ),
        ),
        IconButton(
          onPressed: () => Navigator.of(context).pop(),
          icon: Icon(Icons.close_rounded, size: 18, color: c.textSecondary),
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
        ),
      ],
    );
  }
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        text,
        style: ChampTypography.mono(fontSize: 11, color: c.textSecondary),
      ),
    );
  }
}

/// 1. Модальное окно добавления Расхода или Дохода (с загрузкой чека/выписки и подразделами).
Future<void> showAddTransactionModal(
  BuildContext context, {
  required TransactionType type,
  required ValueChanged<String> onNotify,
  String? initialAccountId,
}) {
  return _showChampModal<void>(
    context,
    _AddTransactionForm(
      type: type,
      onNotify: onNotify,
      initialAccountId: initialAccountId,
    ),
  );
}

class _AddTransactionForm extends ConsumerStatefulWidget {
  const _AddTransactionForm({
    required this.type,
    required this.onNotify,
    this.initialAccountId,
  });

  final TransactionType type;
  final ValueChanged<String> onNotify;
  final String? initialAccountId;

  @override
  ConsumerState<_AddTransactionForm> createState() =>
      _AddTransactionFormState();
}

class _AddTransactionFormState extends ConsumerState<_AddTransactionForm> {
  final _formKey = GlobalKey<FormState>();
  final _amountCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final _subCatCtrl = TextEditingController();
  final _dateCtrl = TextEditingController(
    text: MoneyFormatter.formatIsoDate(DateTime.now()),
  );

  late String _accountId;
  late String _category;

  List<String> _resolveCategories(ChampAppState state) {
    return widget.type == TransactionType.expense
        ? state.expenseCategoryNames
        : kIncomeCategories;
  }

  @override
  void initState() {
    super.initState();
    final state = ref.read(champStateProvider);
    final requested = widget.initialAccountId;
    final hasRequested = requested != null &&
        state.accounts.any((a) => a.id == requested);
    _accountId = hasRequested
        ? requested
        : (state.accounts.isNotEmpty ? state.accounts.first.id : 'mono_black');
    final cats = _resolveCategories(state);
    _category = cats.isNotEmpty ? cats.first : 'Другое';
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _descCtrl.dispose();
    _subCatCtrl.dispose();
    _dateCtrl.dispose();
    super.dispose();
  }

  Future<void> _openReceiptOrStatementScanner() async {
    final scanResult = await ReceiptScannerDialog.show(
      context,
      initialAccountId: _accountId,
      onOpenAiSettings: () => showAiSettingsModal(
        context,
        onNotify: widget.onNotify,
      ),
    );
    if (scanResult == null || !mounted || !scanResult.hasChanges) {
      return;
    }

    final notifier = ref.read(champStateProvider.notifier);
    var added = 0;
    if (scanResult.transactions.isNotEmpty) {
      added = notifier.addBatchTransactions(
        scanResult.transactions,
        overrideAccountId: scanResult.selectedAccountId,
      );
    }

    final balanceSnaps = scanResult.effectiveBalanceSnapshots;
    for (final snap in balanceSnaps) {
      notifier.setAccountBalance(
        accountId: snap.balanceAccountId,
        balance: snap.detectedBalance,
      );
    }

    if (!mounted) return;
    Navigator.of(context).pop();

    final prefix =
        scanResult.usedGeminiVision ? 'Gemini Vision' : 'Скан документа';
    if (added > 0 && balanceSnaps.isNotEmpty) {
      final balanceText = balanceSnaps.length == 1
          ? 'обновлён баланс счёта'
          : 'обновлено балансов (${balanceSnaps.length})';
      widget.onNotify(
        '$prefix: добавлено операций ($added) и $balanceText',
      );
    } else if (balanceSnaps.isNotEmpty) {
      widget.onNotify('$prefix: ${scanResult.statusMessage}');
    } else if (added > 0) {
      widget.onNotify(
        '$prefix: добавлено операций ($added) • ${scanResult.documentKind.label}',
      );
    }
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    final amount =
        double.tryParse(_amountCtrl.text.trim().replaceAll(',', '.')) ?? 0;
    if (amount <= 0) return;

    final rawSub = _subCatCtrl.text.trim();
    final feedback = ref.read(champStateProvider.notifier).addTransaction(
          type: widget.type,
          accountId: _accountId,
          amount: amount,
          category: _category,
          subCategory: (widget.type == TransactionType.expense &&
                  rawSub.isNotEmpty)
              ? rawSub
              : null,
          description: _descCtrl.text.trim(),
          date: _dateCtrl.text.trim(),
        );
    Navigator.of(context).pop();

    final baseMsg = widget.type == TransactionType.expense
        ? 'Расход добавлен'
        : 'Доход зачислен';
    final extra = feedback?.hasPendingGoalSuggestion == true
        ? ' • Можно отложить по целям'
        : '';
    widget.onNotify('$baseMsg$extra');
  }

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    final state = ref.watch(champStateProvider);
    final accounts = state.accounts;
    final isExpense = widget.type == TransactionType.expense;
    final categories = _resolveCategories(state);
    if (!categories.contains(_category)) {
      _category = categories.isNotEmpty ? categories.first : 'Другое';
    }
    final subSuggestions =
        isExpense ? state.subCategoriesFor(_category) : const <String>[];

    if (accounts.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          _ModalHeader(
            title: isExpense ? 'Добавить расход' : 'Добавить доход',
          ),
          const SizedBox(height: 14),
          Text(
            'Сначала добавьте хотя бы один кошелёк, чтобы записывать операции.',
            style: TextStyle(fontSize: 12.5, height: 1.45, color: c.textSecondary),
          ),
          const SizedBox(height: 18),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: <Widget>[
              ChampOutlineButton(
                onPressed: () => Navigator.of(context).pop(),
                minHeight: 40,
                child: Text(
                  'Закрыть',
                  style: ChampTypography.mono(fontSize: 12, color: c.textPrimary),
                ),
              ),
              const SizedBox(width: 8),
              ChampPrimaryButton(
                onPressed: () {
                  Navigator.of(context).pop();
                  showAddAccountModal(context, onNotify: widget.onNotify);
                },
                minHeight: 40,
                child: Text(
                  '+ Добавить кошелёк',
                  style: ChampTypography.mono(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: c.accentText,
                  ),
                ),
              ),
            ],
          ),
        ],
      );
    }

    if (!accounts.any((a) => a.id == _accountId)) {
      _accountId = accounts.first.id;
    }

    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          _ModalHeader(
            title: isExpense ? 'Добавить расход' : 'Добавить доход',
          ),

          // Заметная монохромная кнопка мультимодального сканера чека / выписки
          if (isExpense) ...[
            const SizedBox(height: 12),
            ChampOutlineButton(
              onPressed: _openReceiptOrStatementScanner,
              minHeight: 44,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  Icon(
                    Icons.document_scanner_outlined,
                    size: 16,
                    color: c.textPrimary,
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      'Загрузить чек / скрин выписки',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: ChampTypography.mono(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: c.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],

          const SizedBox(height: 14),
          const _FieldLabel('Счет'),
          DropdownButtonFormField<String>(
            value: _accountId,
            isExpanded: true,
            dropdownColor: c.bgPrimary,
            style: ChampTypography.mono(fontSize: 13, color: c.textPrimary),
            items: accounts
                .map(
                  (a) => DropdownMenuItem<String>(
                    value: a.id,
                    child: Text(
                      '${a.name} (${MoneyFormatter.format(a.balance, a.currency)})',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                )
                .toList(),
            onChanged: (v) {
              if (v != null) setState(() => _accountId = v);
            },
          ),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const _FieldLabel('Сумма'),
                    TextFormField(
                      controller: _amountCtrl,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      style: ChampTypography.mono(
                        fontSize: 14,
                        color: c.textPrimary,
                      ),
                      decoration: const InputDecoration(hintText: '0.00'),
                      validator: (v) {
                        final n = double.tryParse(
                          (v ?? '').trim().replaceAll(',', '.'),
                        );
                        if (n == null || n <= 0) return 'Укажите сумму';
                        return null;
                      },
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const _FieldLabel('Раздел'),
                    DropdownButtonFormField<String>(
                      value: _category,
                      isExpanded: true,
                      dropdownColor: c.bgPrimary,
                      style: TextStyle(fontSize: 13, color: c.textPrimary),
                      items: categories
                          .map(
                            (cat) => DropdownMenuItem<String>(
                              value: cat,
                              child: Text(cat, overflow: TextOverflow.ellipsis),
                            ),
                          )
                          .toList(),
                      onChanged: (v) {
                        if (v != null) {
                          setState(() {
                            _category = v;
                            _subCatCtrl.clear();
                          });
                        }
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),

          // Поле подраздела и компактная горизонтальная лента быстрых чипов
          if (isExpense) ...[
            const SizedBox(height: 14),
            Row(
              children: <Widget>[
                const Expanded(
                  child: _FieldLabel('Подраздел (опционально)'),
                ),
                const SizedBox(width: 8),
                InkWell(
                  onTap: () => showCategoriesManagerModal(
                    context,
                    onNotify: widget.onNotify,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text(
                      'Настроить',
                      style: ChampTypography.mono(
                        fontSize: 10.5,
                        color: c.textPrimary,
                      ).copyWith(
                        decoration: TextDecoration.underline,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            TextFormField(
              controller: _subCatCtrl,
              onChanged: (_) => setState(() {}),
              style: TextStyle(fontSize: 13.5, color: c.textPrimary),
              decoration: const InputDecoration(
                hintText: 'Например: Мясо и птица, Кофе, Такси...',
              ),
            ),
            if (subSuggestions.isNotEmpty) ...[
              const SizedBox(height: 8),
              SizedBox(
                height: 26,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: subSuggestions.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 6),
                  itemBuilder: (context, idx) {
                    final sub = subSuggestions[idx];
                    final isSelected = _subCatCtrl.text.trim().toLowerCase() ==
                        sub.toLowerCase();
                    return InkWell(
                      onTap: () {
                        setState(() {
                          _subCatCtrl.text = sub;
                        });
                      },
                      borderRadius: BorderRadius.circular(5),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: isSelected ? c.accentBg : c.bgSecondary,
                          borderRadius: BorderRadius.circular(5),
                          border: Border.all(
                            color: isSelected ? c.accentBg : c.border,
                          ),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          sub,
                          style: ChampTypography.mono(
                            fontSize: 10.5,
                            color: isSelected ? c.accentText : c.textSecondary,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ],

          const SizedBox(height: 14),
          const _FieldLabel('Описание'),
          TextFormField(
            controller: _descCtrl,
            style: TextStyle(fontSize: 14, color: c.textPrimary),
            decoration: const InputDecoration(
              hintText: 'Например: Кофе и круассан',
            ),
            validator: (v) =>
                (v == null || v.trim().isEmpty) ? 'Введите описание' : null,
          ),
          const SizedBox(height: 14),
          const _FieldLabel('Дата (YYYY-MM-DD)'),
          TextFormField(
            controller: _dateCtrl,
            style: ChampTypography.mono(fontSize: 13, color: c.textPrimary),
            validator: (v) =>
                (v == null || v.trim().isEmpty) ? 'Укажите дату' : null,
          ),
          const SizedBox(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: <Widget>[
              ChampOutlineButton(
                onPressed: () => Navigator.of(context).pop(),
                minHeight: 40,
                child: Text(
                  'Отмена',
                  style: ChampTypography.mono(
                    fontSize: 12,
                    color: c.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              ChampPrimaryButton(
                onPressed: _submit,
                minHeight: 40,
                child: Text(
                  'Сохранить',
                  style: ChampTypography.mono(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: c.accentText,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 2. Modal for Transfer / Currency Exchange with live cross-rate preview.
Future<void> showTransferModal(
  BuildContext context, {
  required ValueChanged<String> onNotify,
  String? initialFromAccountId,
}) {
  return _showChampModal<void>(
    context,
    _TransferForm(
      onNotify: onNotify,
      initialFromAccountId: initialFromAccountId,
    ),
  );
}

class _TransferForm extends ConsumerStatefulWidget {
  const _TransferForm({
    required this.onNotify,
    this.initialFromAccountId,
  });

  final ValueChanged<String> onNotify;
  final String? initialFromAccountId;

  @override
  ConsumerState<_TransferForm> createState() => _TransferFormState();
}

class _TransferFormState extends ConsumerState<_TransferForm> {
  final _amountCtrl = TextEditingController();
  late String _fromId;
  late String _toId;

  @override
  void initState() {
    super.initState();
    final accounts = ref.read(champStateProvider).accounts;
    final requested = widget.initialFromAccountId;
    final hasRequested =
        requested != null && accounts.any((a) => a.id == requested);
    _fromId = hasRequested
        ? requested
        : (accounts.isNotEmpty ? accounts.first.id : 'mono_black');
    final other = accounts.where((a) => a.id != _fromId).toList();
    _toId = other.isNotEmpty ? other.first.id : _fromId;
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    final state = ref.watch(champStateProvider);
    if (state.accounts.length < 2) {
      final hasOne = state.accounts.length == 1;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const _ModalHeader(title: 'Перевод / Обмен валют'),
          const SizedBox(height: 14),
          Text(
            hasOne
                ? 'Для перевода между счетами добавьте хотя бы второй кошелёк.'
                : 'Сначала добавьте хотя бы один кошелёк, чтобы управлять переводами.',
            style: TextStyle(fontSize: 12.5, height: 1.45, color: c.textSecondary),
          ),
          const SizedBox(height: 18),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: <Widget>[
              ChampOutlineButton(
                onPressed: () => Navigator.of(context).pop(),
                minHeight: 40,
                child: Text(
                  'Закрыть',
                  style: ChampTypography.mono(fontSize: 12, color: c.textPrimary),
                ),
              ),
              const SizedBox(width: 8),
              ChampPrimaryButton(
                onPressed: () {
                  Navigator.of(context).pop();
                  showAddAccountModal(context, onNotify: widget.onNotify);
                },
                minHeight: 40,
                child: Text(
                  '+ Добавить кошелёк',
                  style: ChampTypography.mono(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: c.accentText,
                  ),
                ),
              ),
            ],
          ),
        ],
      );
    }

    if (!state.accounts.any((a) => a.id == _fromId)) {
      _fromId = state.accounts.first.id;
    }
    if (!state.accounts.any((a) => a.id == _toId)) {
      _toId = state.accounts.last.id;
    }
    final fromAcc = state.accountById(_fromId) ?? state.accounts.first;
    final toAcc = state.accountById(_toId) ?? state.accounts.last;
    final amount =
        double.tryParse(_amountCtrl.text.trim().replaceAll(',', '.')) ?? 0.0;
    final converted = state.rates.convert(
      amount,
      fromAcc.currency,
      toAcc.currency,
    );
    final crossRate = state.rates.convert(
      1,
      fromAcc.currency,
      toAcc.currency,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        const _ModalHeader(title: 'Перевод / Обмен валют'),
        const SizedBox(height: 16),
        const _FieldLabel('Откуда (Списание)'),
        DropdownButtonFormField<String>(
          value: _fromId,
          isExpanded: true,
          dropdownColor: c.bgPrimary,
          style: ChampTypography.mono(fontSize: 12.5, color: c.textPrimary),
          items: state.accounts
              .map(
                (a) => DropdownMenuItem<String>(
                  value: a.id,
                  child: Text(
                    '${a.name} (${a.currency.code}) — ${MoneyFormatter.format(a.balance, a.currency)}',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              )
              .toList(),
          onChanged: (v) {
            if (v != null) setState(() => _fromId = v);
          },
        ),
        const SizedBox(height: 14),
        const _FieldLabel('Куда (Зачисление)'),
        DropdownButtonFormField<String>(
          value: _toId,
          isExpanded: true,
          dropdownColor: c.bgPrimary,
          style: ChampTypography.mono(fontSize: 12.5, color: c.textPrimary),
          items: state.accounts
              .map(
                (a) => DropdownMenuItem<String>(
                  value: a.id,
                  child: Text(
                    '${a.name} (${a.currency.code}) — ${MoneyFormatter.format(a.balance, a.currency)}',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              )
              .toList(),
          onChanged: (v) {
            if (v != null) setState(() => _toId = v);
          },
        ),
        const SizedBox(height: 14),
        const _FieldLabel('Сумма списания'),
        TextField(
          controller: _amountCtrl,
          onChanged: (_) => setState(() {}),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          style: ChampTypography.mono(fontSize: 14, color: c.textPrimary),
          decoration: const InputDecoration(hintText: '0.00'),
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: c.bgSecondary,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: c.border),
          ),
          child: Column(
            children: <Widget>[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  Text(
                    'К зачислению:',
                    style: ChampTypography.mono(
                      fontSize: 11.5,
                      color: c.textSecondary,
                    ),
                  ),
                  Text(
                    MoneyFormatter.format(converted, toAcc.currency),
                    style: ChampTypography.mono(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: c.textPrimary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  Text(
                    'Кросс-курс:',
                    style: ChampTypography.mono(
                      fontSize: 11.5,
                      color: c.textSecondary,
                    ),
                  ),
                  Text(
                    '1 ${fromAcc.currency.code} = ${crossRate.toStringAsFixed(4)} ${toAcc.currency.code}',
                    style: ChampTypography.mono(
                      fontSize: 11.5,
                      color: c.textPrimary,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: <Widget>[
            ChampOutlineButton(
              onPressed: () => Navigator.of(context).pop(),
              minHeight: 40,
              child: Text(
                'Отмена',
                style: ChampTypography.mono(fontSize: 12, color: c.textPrimary),
              ),
            ),
            const SizedBox(width: 8),
            ChampPrimaryButton(
              onPressed: () {
                if (_fromId == _toId) {
                  widget.onNotify('Выберите разные счета для перевода');
                  return;
                }
                if (amount <= 0) {
                  widget.onNotify('Введите сумму перевода');
                  return;
                }
                ref.read(champStateProvider.notifier).addTransaction(
                      type: TransactionType.transfer,
                      accountId: _fromId,
                      toAccountId: _toId,
                      amount: amount,
                      category: 'Перевод',
                      description: '',
                    );
                Navigator.of(context).pop();
                widget.onNotify('Перевод выполнен успешно');
              },
              minHeight: 40,
              child: Text(
                'Выполнить перевод',
                style: ChampTypography.mono(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: c.accentText,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// 3a. Модальное окно создания нового кастомного кошелька / карты / криптосчёта.
Future<Account?> showAddAccountModal(
  BuildContext context, {
  required ValueChanged<String> onNotify,
}) {
  return _showChampModal<Account>(
    context,
    _AccountEditorForm(account: null, onNotify: onNotify),
  );
}

/// 3b. Модальное окно редактирования существующего счёта (название, банк, тип, валюта, баланс, лимит, цель, удаление).
Future<void> showEditAccountModal(
  BuildContext context, {
  required Account account,
  required ValueChanged<String> onNotify,
}) {
  return _showChampModal<void>(
    context,
    _AccountEditorForm(account: account, onNotify: onNotify),
  );
}

class _AccountEditorForm extends ConsumerStatefulWidget {
  const _AccountEditorForm({
    required this.account,
    required this.onNotify,
  });

  final Account? account;
  final ValueChanged<String> onNotify;

  @override
  ConsumerState<_AccountEditorForm> createState() => _AccountEditorFormState();
}

class _AccountEditorFormState extends ConsumerState<_AccountEditorForm> {
  static const List<String> _quickBanks = <String>[
    'Monobank',
    'ПриватБанк',
    'Wise',
    'Revolut',
    'WhiteBIT',
    'Binance',
    'Наличные',
  ];

  late final TextEditingController _nameCtrl;
  late final TextEditingController _bankCtrl;
  late final TextEditingController _balanceCtrl;
  late final TextEditingController _limitCtrl;
  late final TextEditingController _goalCtrl;
  late final TextEditingController _subtitleCtrl;

  late AccountType _type;
  late ChampCurrency _currency;

  bool get _isEditing => widget.account != null;

  @override
  void initState() {
    super.initState();
    final acc = widget.account;
    _nameCtrl = TextEditingController(text: acc?.name ?? '');
    _bankCtrl = TextEditingController(text: acc?.bank ?? '');
    _balanceCtrl = TextEditingController(
      text: acc != null ? acc.balance.toStringAsFixed(2) : '0',
    );
    _limitCtrl = TextEditingController(
      text: (acc?.creditLimit ?? 0).toStringAsFixed(0),
    );
    _goalCtrl = TextEditingController(
      text: (acc?.goal ?? 50000).toStringAsFixed(0),
    );
    _subtitleCtrl = TextEditingController(text: acc?.subtitle ?? '');
    _type = acc?.type ?? AccountType.card;
    _currency = acc?.currency ?? ChampCurrency.uah;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _bankCtrl.dispose();
    _balanceCtrl.dispose();
    _limitCtrl.dispose();
    _goalCtrl.dispose();
    _subtitleCtrl.dispose();
    super.dispose();
  }

  double _parseNum(TextEditingController ctrl, double fallback) {
    final cleaned = ctrl.text.trim().replaceAll(' ', '').replaceAll(',', '.');
    return double.tryParse(cleaned) ?? fallback;
  }

  String _accountTypeLabel(AccountType type) {
    switch (type) {
      case AccountType.card:
        return 'Дебетовая карта';
      case AccountType.credit:
        return 'Кредитная карта';
      case AccountType.envelope:
        return 'Конверт / Накопления';
      case AccountType.cash:
        return 'Наличные';
      case AccountType.crypto:
        return 'Криптокошелёк';
    }
  }

  void _applyBankPreset(String bank) {
    setState(() {
      _bankCtrl.text = bank;
      if (!_isEditing) {
        if (bank == 'Наличные') {
          _type = AccountType.cash;
        } else if (bank == 'WhiteBIT' || bank == 'Binance') {
          _type = AccountType.crypto;
          _currency = ChampCurrency.usdt;
        } else if (bank == 'Revolut' || bank == 'Wise') {
          _type = AccountType.card;
          if (_currency == ChampCurrency.uah) {
            _currency = ChampCurrency.eur;
          }
        }
      }
    });
  }

  Future<void> _confirmDelete() async {
    final acc = widget.account;
    if (acc == null) return;
    final confirmed = await _showChampModal<bool>(
      context,
      Builder(
        builder: (dialogContext) {
          final c = dialogContext.champColors;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const _ModalHeader(title: 'Удалить кошелёк'),
              const SizedBox(height: 10),
              Text(
                'Удалить кошелёк «${acc.name}»? Это действие уберёт счёт из вашего списка кошельков. История транзакций сохранится.',
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.45,
                  color: c.textSecondary,
                ),
              ),
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: <Widget>[
                  ChampOutlineButton(
                    onPressed: () => Navigator.of(dialogContext).pop(false),
                    minHeight: 40,
                    child: Text(
                      'Отмена',
                      style: ChampTypography.mono(
                        fontSize: 12,
                        color: c.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ChampPrimaryButton(
                    onPressed: () => Navigator.of(dialogContext).pop(true),
                    minHeight: 40,
                    child: Text(
                      'Удалить',
                      style: ChampTypography.mono(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: c.accentText,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );

    if (confirmed == true && mounted) {
      ref.read(champStateProvider.notifier).deleteAccount(acc.id);
      Navigator.of(context).pop();
      widget.onNotify('Кошелёк «${acc.name}» удалён');
    }
  }

  void _submit() {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      widget.onNotify('Введите название кошелька');
      return;
    }
    final bank = _bankCtrl.text.trim().isEmpty
        ? (_type == AccountType.cash ? 'Наличные' : 'Личный')
        : _bankCtrl.text.trim();
    final subtitle = _subtitleCtrl.text.trim();
    final isCredit = _type == AccountType.credit;
    final acc = widget.account;

    final balance = _parseNum(_balanceCtrl, acc?.balance ?? 0.0);
    final limit = isCredit
        ? _parseNum(_limitCtrl, acc?.creditLimit ?? 0.0)
            .clamp(0.0, 1e12)
            .toDouble()
        : null;
    final goal = _type == AccountType.envelope
        ? _parseNum(_goalCtrl, acc?.goal ?? 50000.0)
            .clamp(100.0, 1e12)
            .toDouble()
        : null;

    final notifier = ref.read(champStateProvider.notifier);
    if (acc == null) {
      final created = notifier.addAccount(
        name: name,
        bank: bank,
        type: _type,
        currency: _currency,
        balance: balance,
        creditLimit: limit,
        goal: goal,
        subtitle: subtitle.isEmpty ? null : subtitle,
      );
      Navigator.of(context).pop(created);
      widget.onNotify('Кошелёк «$name» добавлен');
    } else {
      notifier.updateAccount(
        accountId: acc.id,
        name: name,
        bank: bank,
        type: _type,
        currency: _currency,
        balance: balance,
        creditLimit: limit,
        goal: goal,
        subtitle: subtitle,
      );
      Navigator.of(context).pop();
      widget.onNotify('Счет «$name» обновлен');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    final acc = widget.account;
    final isCredit = _type == AccountType.credit;

    // Живой предварительный расчёт параметров кредитной карты.
    final previewLimit = isCredit
        ? _parseNum(_limitCtrl, acc?.creditLimit ?? 0)
            .clamp(0.0, 1e12)
            .toDouble()
        : 0.0;
    final previewAvailable = isCredit
        ? _parseNum(_balanceCtrl, acc?.balance ?? 0)
        : (acc?.balance ?? 0);
    final previewUsed =
        previewLimit > previewAvailable ? (previewLimit - previewAvailable) : 0.0;
    final previewOwn =
        previewAvailable > previewLimit ? (previewAvailable - previewLimit) : 0.0;
    final previewPct = previewLimit > 0
        ? ((previewUsed / previewLimit) * 100).round().clamp(0, 100)
        : 0;
    final initialLimit = acc?.creditLimit ?? 0.0;
    final limitDelta = previewLimit - initialLimit;

    final modalTitle = !_isEditing
        ? 'Новый кошелёк'
        : isCredit
            ? 'Настройка кредитной карты'
            : 'Редактирование счета';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        _ModalHeader(title: modalTitle),
        const SizedBox(height: 14),
        const _FieldLabel('Название кошелька'),
        TextField(
          key: const ValueKey<String>('account_name_field'),
          controller: _nameCtrl,
          style: TextStyle(fontSize: 14, color: c.textPrimary),
          decoration: const InputDecoration(
            hintText: 'Например: Revolut EUR, Monobank Black, Binance USDT',
          ),
        ),
        const SizedBox(height: 12),
        const _FieldLabel('Банк / Платформа'),
        TextField(
          key: const ValueKey<String>('account_bank_field'),
          controller: _bankCtrl,
          onChanged: (_) => setState(() {}),
          style: TextStyle(fontSize: 13.5, color: c.textPrimary),
          decoration: const InputDecoration(
            hintText: 'Monobank, ПриватБанк, Wise, Revolut, Binance...',
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: _quickBanks.map((bank) {
            final active =
                _bankCtrl.text.trim().toLowerCase() == bank.toLowerCase();
            return GestureDetector(
              onTap: () => _applyBankPreset(bank),
              child: ChampBadge(label: bank, inverted: active),
            );
          }).toList(),
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              flex: 5,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const _FieldLabel('Тип счёта'),
                  DropdownButtonFormField<AccountType>(
                    key: const ValueKey<String>('account_type_dropdown'),
                    value: _type,
                    isExpanded: true,
                    dropdownColor: c.bgPrimary,
                    style: ChampTypography.mono(
                      fontSize: 12,
                      color: c.textPrimary,
                    ),
                    items: AccountType.values
                        .map(
                          (t) => DropdownMenuItem<AccountType>(
                            value: t,
                            child: Text(
                              _accountTypeLabel(t),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setState(() => _type = v);
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 4,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const _FieldLabel('Валюта'),
                  DropdownButtonFormField<ChampCurrency>(
                    key: const ValueKey<String>('account_currency_dropdown'),
                    value: _currency,
                    isExpanded: true,
                    dropdownColor: c.bgPrimary,
                    style: ChampTypography.mono(
                      fontSize: 12,
                      color: c.textPrimary,
                    ),
                    items: ChampCurrency.values
                        .map(
                          (curr) => DropdownMenuItem<ChampCurrency>(
                            value: curr,
                            child: Text(
                              '${curr.code} (${curr.symbol})',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setState(() => _currency = v);
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
        if (isCredit) ...[
          const SizedBox(height: 14),
          _FieldLabel(
            'Кредитный лимит (тело кредита, ${_currency.symbol})',
          ),
          TextField(
            controller: _limitCtrl,
            onChanged: (_) => setState(() {}),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            style: ChampTypography.mono(fontSize: 14, color: c.textPrimary),
            decoration: const InputDecoration(
              hintText: 'Например: 70000 или 150000',
            ),
          ),
          if (acc != null && limitDelta != 0 && initialLimit > 0) ...[
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerLeft,
              child: InkWell(
                onTap: () {
                  final shifted = acc.balance + limitDelta;
                  setState(() {
                    _balanceCtrl.text = shifted.toStringAsFixed(2);
                  });
                },
                borderRadius: BorderRadius.circular(4),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text(
                    '↻ Сдвинуть доступный остаток на ${limitDelta > 0 ? '+' : ''}${MoneyFormatter.format(limitDelta, _currency)} (сохранить долг)',
                    style: ChampTypography.mono(
                      fontSize: 10.5,
                      color: c.textSecondary,
                    ),
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(height: 14),
          _FieldLabel('Доступный остаток на карте (${_currency.symbol})'),
          TextField(
            key: const ValueKey<String>('account_balance_field'),
            controller: _balanceCtrl,
            onChanged: (_) => setState(() {}),
            keyboardType: const TextInputType.numberWithOptions(
              decimal: true,
              signed: true,
            ),
            style: ChampTypography.mono(fontSize: 14, color: c.textPrimary),
            decoration: const InputDecoration(
              hintText: 'Сумма, которую вы видите в банке сейчас',
            ),
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: c.bgSecondary,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: c.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        'Использовано (долг):',
                        overflow: TextOverflow.ellipsis,
                        style: ChampTypography.mono(
                          fontSize: 11,
                          color: c.textSecondary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        '${MoneyFormatter.format(previewUsed, _currency)} ($previewPct%)',
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.right,
                        style: ChampTypography.mono(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: c.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        'Личные средства:',
                        overflow: TextOverflow.ellipsis,
                        style: ChampTypography.mono(
                          fontSize: 11,
                          color: c.textSecondary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        previewOwn > 0
                            ? '+${MoneyFormatter.format(previewOwn, _currency)}'
                            : MoneyFormatter.format(0, _currency),
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.right,
                        style: ChampTypography.mono(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: c.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: Container(
                    height: 5,
                    width: double.infinity,
                    color: c.border,
                    alignment: Alignment.centerLeft,
                    child: FractionallySizedBox(
                      widthFactor: (previewPct / 100).clamp(0.0, 1.0),
                      child: Container(color: c.textPrimary),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ] else ...[
          const SizedBox(height: 14),
          _FieldLabel('Текущий баланс (${_currency.code})'),
          TextField(
            key: const ValueKey<String>('account_balance_field'),
            controller: _balanceCtrl,
            keyboardType: const TextInputType.numberWithOptions(
              decimal: true,
              signed: true,
            ),
            style: ChampTypography.mono(fontSize: 14, color: c.textPrimary),
            decoration: const InputDecoration(hintText: '0.00'),
          ),
        ],
        if (_type == AccountType.envelope) ...[
          const SizedBox(height: 14),
          _FieldLabel('Цель накопления (${_currency.code})'),
          TextField(
            controller: _goalCtrl,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            style: ChampTypography.mono(fontSize: 14, color: c.textPrimary),
          ),
        ],
        const SizedBox(height: 12),
        const _FieldLabel('Заметка / тег (опционально)'),
        TextField(
          key: const ValueKey<String>('account_subtitle_field'),
          controller: _subtitleCtrl,
          style: TextStyle(fontSize: 13, color: c.textPrimary),
          decoration: const InputDecoration(
            hintText: 'Например: Основная карта, Зарплата, Стейблкоин',
          ),
        ),
        const SizedBox(height: 18),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            ChampOutlineButton(
              onPressed: () => Navigator.of(context).pop(),
              minHeight: 40,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Text(
                'Отмена',
                style: ChampTypography.mono(fontSize: 12, color: c.textPrimary),
              ),
            ),
            ChampPrimaryButton(
              key: const ValueKey<String>('account_save_button'),
              onPressed: _submit,
              minHeight: 40,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Text(
                _isEditing ? 'Обновить' : 'Создать кошелёк',
                style: ChampTypography.mono(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: c.accentText,
                ),
              ),
            ),
          ],
        ),
        if (_isEditing) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.only(top: 12),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: c.border)),
            ),
            child: ChampOutlineButton(
              key: const ValueKey<String>('account_delete_button'),
              onPressed: _confirmDelete,
              minHeight: 40,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  Icon(
                    Icons.delete_outline_rounded,
                    size: 15,
                    color: c.textSecondary,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    'Удалить кошелёк',
                    style: ChampTypography.mono(
                      fontSize: 11.5,
                      color: c.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// 4. Modal for configuring Currency Rates + Market Simulation + Live NBU/Monobank API fetch.
Future<void> showRatesModal(
  BuildContext context, {
  required ValueChanged<String> onNotify,
}) {
  return _showChampModal<void>(context, _RatesForm(onNotify: onNotify));
}

class _RatesForm extends ConsumerStatefulWidget {
  const _RatesForm({required this.onNotify});

  final ValueChanged<String> onNotify;

  @override
  ConsumerState<_RatesForm> createState() => _RatesFormState();
}

class _RatesFormState extends ConsumerState<_RatesForm> {
  late final TextEditingController _usdCtrl;
  late final TextEditingController _eurCtrl;
  late final TextEditingController _usdtCtrl;
  bool _fetchingLive = false;

  @override
  void initState() {
    super.initState();
    final rates = ref.read(champStateProvider).rates;
    _usdCtrl = TextEditingController(text: rates.usd.toStringAsFixed(2));
    _eurCtrl = TextEditingController(text: rates.eur.toStringAsFixed(2));
    _usdtCtrl = TextEditingController(text: rates.usdt.toStringAsFixed(2));
  }

  @override
  void dispose() {
    _usdCtrl.dispose();
    _eurCtrl.dispose();
    _usdtCtrl.dispose();
    super.dispose();
  }

  void _simulateJitter() {
    final current = CurrencyRatesSnapshot(
      usd: double.tryParse(_usdCtrl.text) ?? 41.50,
      eur: double.tryParse(_eurCtrl.text) ?? 44.80,
      usdt: double.tryParse(_usdtCtrl.text) ?? 41.65,
    );
    final next = ref.read(ratesServiceProvider).simulateMarketJitter(current);
    setState(() {
      _usdCtrl.text = next.usd.toStringAsFixed(2);
      _eurCtrl.text = next.eur.toStringAsFixed(2);
      _usdtCtrl.text = next.usdt.toStringAsFixed(2);
    });
  }

  Future<void> _fetchLiveApi() async {
    setState(() => _fetchingLive = true);
    final outcome = await ref
        .read(champStateProvider.notifier)
        .refreshLiveRates(manual: true);
    if (!mounted) return;
    final latest = ref.read(champStateProvider).rates;
    setState(() {
      _fetchingLive = false;
      _usdCtrl.text = latest.usd.toStringAsFixed(2);
      _eurCtrl.text = latest.eur.toStringAsFixed(2);
      _usdtCtrl.text = latest.usdt.toStringAsFixed(2);
    });
    widget.onNotify(outcome.message);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    final rates = ref.watch(champStateProvider).rates;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        const _ModalHeader(title: 'Курсы валют (к UAH)'),
        const SizedBox(height: 6),
        Text(
          'Статус: ${rates.statusBadgeText}',
          style: ChampTypography.mono(fontSize: 10.5, color: c.textSecondary),
        ),
        if (rates.usdBuy != null ||
            rates.eurBuy != null ||
            rates.nbuUsd != null) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: c.bgSecondary,
              borderRadius: BorderRadius.circular(7),
              border: Border.all(color: c.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                if (rates.usdBuy != null && rates.usdSell != null)
                  Text(
                    'Monobank USD: ${rates.usdBuy!.toStringAsFixed(2)} / ${rates.usdSell!.toStringAsFixed(2)} ₴',
                    style: ChampTypography.mono(
                      fontSize: 10.5,
                      color: c.textPrimary,
                    ),
                  ),
                if (rates.eurBuy != null && rates.eurSell != null)
                  Text(
                    'Monobank EUR: ${rates.eurBuy!.toStringAsFixed(2)} / ${rates.eurSell!.toStringAsFixed(2)} ₴',
                    style: ChampTypography.mono(
                      fontSize: 10.5,
                      color: c.textPrimary,
                    ),
                  ),
                if (rates.nbuUsd != null || rates.nbuEur != null)
                  Text(
                    'НБУ офиц.: USD ${rates.nbuUsd?.toStringAsFixed(2) ?? '—'} • EUR ${rates.nbuEur?.toStringAsFixed(2) ?? '—'} ₴',
                    style: ChampTypography.mono(
                      fontSize: 10.5,
                      color: c.textSecondary,
                    ),
                  ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 14),
        const _FieldLabel('USD / UAH (Monobank / НБУ)'),
        TextField(
          controller: _usdCtrl,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          style: ChampTypography.mono(fontSize: 14, color: c.textPrimary),
        ),
        const SizedBox(height: 12),
        const _FieldLabel('EUR / UAH'),
        TextField(
          controller: _eurCtrl,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          style: ChampTypography.mono(fontSize: 14, color: c.textPrimary),
        ),
        const SizedBox(height: 12),
        const _FieldLabel('USDT / UAH (WhiteBIT / Рынок)'),
        TextField(
          controller: _usdtCtrl,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          style: ChampTypography.mono(fontSize: 14, color: c.textPrimary),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            ChampOutlineButton(
              onPressed: _simulateJitter,
              minHeight: 34,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Text(
                '↻ Симуляция рынка',
                style: ChampTypography.mono(fontSize: 11, color: c.textPrimary),
              ),
            ),
            ChampOutlineButton(
              onPressed: _fetchingLive ? null : _fetchLiveApi,
              minHeight: 34,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Text(
                _fetchingLive ? 'Загрузка API...' : '⚡ НБУ / Monobank API',
                style: ChampTypography.mono(fontSize: 11, color: c.textPrimary),
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: <Widget>[
            ChampOutlineButton(
              onPressed: () => Navigator.of(context).pop(),
              minHeight: 40,
              child: Text(
                'Отмена',
                style: ChampTypography.mono(fontSize: 12, color: c.textPrimary),
              ),
            ),
            const SizedBox(width: 8),
            ChampPrimaryButton(
              onPressed: () {
                final usd = double.tryParse(
                      _usdCtrl.text.trim().replaceAll(',', '.'),
                    ) ??
                    41.50;
                final eur = double.tryParse(
                      _eurCtrl.text.trim().replaceAll(',', '.'),
                    ) ??
                    44.80;
                final usdt = double.tryParse(
                      _usdtCtrl.text.trim().replaceAll(',', '.'),
                    ) ??
                    41.65;
                ref.read(champStateProvider.notifier).updateRates(
                      rates.copyWith(
                        usd: usd,
                        eur: eur,
                        usdt: usdt,
                        source: 'Ручная настройка',
                        isOfflineCache: false,
                        updatedAt: DateTime.now(),
                      ),
                    );
                Navigator.of(context).pop();
                widget.onNotify('Курсы валют обновлены');
              },
              minHeight: 40,
              child: Text(
                'Применить',
                style: ChampTypography.mono(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: c.accentText,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// 5. Модальное окно управления данными (JSON Экспорт / Импорт и очистка к чистому листу).
Future<void> showDataManagementModal(
  BuildContext context, {
  required ValueChanged<String> onNotify,
}) {
  return _showChampModal<void>(context, _JsonBackupForm(onNotify: onNotify));
}

/// Обратно совместимый алиас для showDataManagementModal.
Future<void> showJsonBackupModal(
  BuildContext context, {
  required ValueChanged<String> onNotify,
}) =>
    showDataManagementModal(context, onNotify: onNotify);

/// Публичное диалоговое окно подтверждения очистки к чистому листу («Начать с чистого листа»).
/// Возвращает `true`, если пользователь подтвердил и обнуление выполнено.
Future<bool> showCleanSlateConfirmModal(
  BuildContext context, {
  required ValueChanged<String> onNotify,
}) async {
  final confirmed = await _showChampModal<bool>(
    context,
    Consumer(
      builder: (confirmContext, ref, _) {
        final c = confirmContext.champColors;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const _ModalHeader(title: 'Начать с чистого листа'),
            const SizedBox(height: 10),
            Text(
              'Все текущие кошельки, транзакции и цели будут удалены, профиль откроется с чистого листа, а текущая облачная сессия будет отвязана (вы сможете войти в новый аккаунт или создать свои кошельки).',
              style: TextStyle(
                fontSize: 12.5,
                height: 1.45,
                color: c.textSecondary,
              ),
            ),
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: <Widget>[
                ChampOutlineButton(
                  onPressed: () => Navigator.of(confirmContext).pop(false),
                  minHeight: 40,
                  child: Text(
                    'Отмена',
                    style: ChampTypography.mono(
                      fontSize: 12,
                      color: c.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ChampPrimaryButton(
                  onPressed: () async {
                    await ref
                        .read(champStateProvider.notifier)
                        .resetToCleanSlate();
                    if (!confirmContext.mounted) return;
                    Navigator.of(confirmContext).pop(true);
                  },
                  minHeight: 40,
                  child: Text(
                    'Очистить всё',
                    style: ChampTypography.mono(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: c.accentText,
                    ),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    ),
  );

  if (confirmed == true) {
    onNotify('Профиль очищен. Можно добавлять свои кошельки с чистого листа');
    return true;
  }
  return false;
}

class _JsonBackupForm extends ConsumerStatefulWidget {
  const _JsonBackupForm({required this.onNotify});

  final ValueChanged<String> onNotify;

  @override
  ConsumerState<_JsonBackupForm> createState() => _JsonBackupFormState();
}

class _JsonBackupFormState extends ConsumerState<_JsonBackupForm> {
  late final TextEditingController _jsonCtrl;

  @override
  void initState() {
    super.initState();
    _jsonCtrl = TextEditingController(
      text: ref.read(champStateProvider.notifier).exportBackupJson(),
    );
  }

  @override
  void dispose() {
    _jsonCtrl.dispose();
    super.dispose();
  }

  Future<void> _confirmCleanSlate() async {
    final done = await showCleanSlateConfirmModal(
      context,
      onNotify: widget.onNotify,
    );
    if (done && mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        const _ModalHeader(title: 'Данные и JSON Экспорт / Импорт'),
        const SizedBox(height: 10),
        ChampOutlineButton(
          onPressed: () {
            Navigator.of(context).pop();
            showSyncAndSecurityModal(context, onNotify: widget.onNotify);
          },
          minHeight: 42,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Icon(Icons.cloud_outlined, size: 16, color: c.textPrimary),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  'Сервер DigitalOcean и Face ID',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: ChampTypography.mono(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: c.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Text(
          'Скопируйте JSON для резервного копирования или вставьте сохраненный снимок для восстановления.',
          style: TextStyle(fontSize: 12, color: c.textSecondary),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _jsonCtrl,
          maxLines: 9,
          style: ChampTypography.mono(fontSize: 11, color: c.textPrimary),
        ),
        const SizedBox(height: 16),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            ChampOutlineButton(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: _jsonCtrl.text));
                widget.onNotify('JSON скопирован в буфер обмена');
              },
              minHeight: 40,
              child: Text(
                'Копировать JSON',
                style: ChampTypography.mono(fontSize: 12, color: c.textPrimary),
              ),
            ),
            ChampPrimaryButton(
              onPressed: () {
                try {
                  ref
                      .read(champStateProvider.notifier)
                      .importBackupJson(_jsonCtrl.text);
                  Navigator.of(context).pop();
                  widget.onNotify('Данные успешно импортированы из JSON');
                } catch (e) {
                  widget.onNotify('Ошибка импорта JSON: $e');
                }
              },
              minHeight: 40,
              child: Text(
                'Импортировать',
                style: ChampTypography.mono(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: c.accentText,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        Container(
          padding: const EdgeInsets.only(top: 16),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: c.border)),
          ),
          child: ChampOutlineButton(
            onPressed: _confirmCleanSlate,
            minHeight: 44,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                const Icon(Icons.delete_sweep_outlined, size: 16),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    'Начать с чистого листа (обнулить счета и историю)',
                    textAlign: TextAlign.center,
                    style: ChampTypography.mono(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: c.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// 6. Модальное окно сброса данных к исходным 7 счетам и демо-транзакциям.
Future<void> showResetConfirmModal(
  BuildContext context, {
  required ValueChanged<String> onNotify,
}) {
  return _showChampModal<void>(
    context,
    Consumer(
      builder: (context, ref, _) {
        final c = context.champColors;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const _ModalHeader(title: 'Сброс данных'),
            const SizedBox(height: 10),
            Text(
              'Вы уверены, что хотите сбросить все счета, курсы и транзакции к исходным демонстрационным значениям CHAMP Finance?',
              style: TextStyle(
                fontSize: 12.5,
                height: 1.45,
                color: c.textSecondary,
              ),
            ),
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: <Widget>[
                ChampOutlineButton(
                  onPressed: () => Navigator.of(context).pop(),
                  minHeight: 40,
                  child: Text(
                    'Отмена',
                    style: ChampTypography.mono(
                      fontSize: 12,
                      color: c.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ChampPrimaryButton(
                  onPressed: () async {
                    await ref
                        .read(champStateProvider.notifier)
                        .resetToDefaults();
                    if (!context.mounted) return;
                    Navigator.of(context).pop();
                    onNotify('Данные сброшены к начальным значениям');
                  },
                  minHeight: 40,
                  child: Text(
                    'Сбросить',
                    style: ChampTypography.mono(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: c.accentText,
                    ),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    ),
  );
}

/// 7. Модальное окно настроек CHAMP AI (ввод API-ключа Google AI Studio и проверка подключения).
Future<void> showAiSettingsModal(
  BuildContext context, {
  required ValueChanged<String> onNotify,
}) {
  return _showChampModal<void>(context, _AiSettingsForm(onNotify: onNotify));
}

class _AiSettingsForm extends ConsumerStatefulWidget {
  const _AiSettingsForm({required this.onNotify});

  final ValueChanged<String> onNotify;

  @override
  ConsumerState<_AiSettingsForm> createState() => _AiSettingsFormState();
}

class _AiSettingsFormState extends ConsumerState<_AiSettingsForm> {
  late final TextEditingController _keyCtrl;
  bool _obscureKey = true;
  bool _isTesting = false;
  String? _checkStatusMessage;

  @override
  void initState() {
    super.initState();
    _keyCtrl = TextEditingController(
      text: ref.read(geminiApiKeyProvider),
    );
  }

  @override
  void dispose() {
    _keyCtrl.dispose();
    super.dispose();
  }

  Future<void> _testConnection() async {
    setState(() {
      _isTesting = true;
      _checkStatusMessage = 'Проверка подключения к Gemini 3.8 Flash...';
    });

    final result = await ref
        .read(geminiAiServiceProvider)
        .testConnection(_keyCtrl.text);

    if (!mounted) return;
    setState(() {
      _isTesting = false;
      _checkStatusMessage = result.message;
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    final hasSavedKey = ref.watch(geminiApiKeyProvider).isNotEmpty;
    final isCloudConnected = ref.watch(vaultSyncStateProvider).isConnected;
    final hasServerProxy = !hasSavedKey && isCloudConnected;

    final badgeLabel = hasSavedKey
        ? 'ЛИЧНЫЙ КЛЮЧ GEMINI'
        : hasServerProxy
            ? 'CLOUD AI (СЕРВЕР)'
            : 'ЛОКАЛЬНЫЙ РЕЖИМ';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        const _ModalHeader(title: 'Настройки Gemini AI'),
        const SizedBox(height: 8),
        Row(
          children: <Widget>[
            ChampBadge(
              label: badgeLabel,
              inverted: hasSavedKey || hasServerProxy,
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (hasServerProxy) ...[
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: c.bgSecondary,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: c.borderStrong),
            ),
            child: Text(
              'Встроенный серверный AI активен (личный ключ не требуется)',
              style: ChampTypography.mono(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: c.textPrimary,
              ),
            ),
          ),
          const SizedBox(height: 10),
        ],
        Text(
          hasServerProxy
              ? 'Все запросы (текст, голос и сканер чеков) автоматически идут через ваш облачный сервер. При желании вы можете указать личный ключ Google AI Studio ниже.'
              : 'Войдите в облачный аккаунт для встроенного AI или укажите свой API-ключ из Google AI Studio для распознавания сложных фраз, голоса и фото чеков.',
          style: TextStyle(
            fontSize: 12,
            height: 1.45,
            color: c.textSecondary,
          ),
        ),
        const SizedBox(height: 14),
        const _FieldLabel('Личный Gemini API Key (опционально)'),
        TextField(
          controller: _keyCtrl,
          obscureText: _obscureKey,
          autocorrect: false,
          enableSuggestions: false,
          style: ChampTypography.mono(fontSize: 13, color: c.textPrimary),
          decoration: InputDecoration(
            hintText: 'AIza...',
            suffixIcon: IconButton(
              tooltip: _obscureKey ? 'Показать ключ' : 'Скрыть ключ',
              onPressed: () => setState(() => _obscureKey = !_obscureKey),
              icon: Icon(
                _obscureKey
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
                size: 18,
                color: c.textSecondary,
              ),
            ),
          ),
        ),
        if (_checkStatusMessage != null) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: c.bgSecondary,
              borderRadius: BorderRadius.circular(7),
              border: Border.all(color: c.border),
            ),
            child: Text(
              _checkStatusMessage!,
              style: ChampTypography.mono(
                fontSize: 11,
                color: c.textPrimary,
              ),
            ),
          ),
        ],
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            ChampOutlineButton(
              onPressed: _isTesting ? null : _testConnection,
              minHeight: 36,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              child: Text(
                _isTesting ? 'Проверка...' : '⚡ Проверить подключение',
                style: ChampTypography.mono(fontSize: 11, color: c.textPrimary),
              ),
            ),
            if (hasSavedKey)
              ChampOutlineButton(
                onPressed: _isTesting
                    ? null
                    : () async {
                        _keyCtrl.clear();
                        await ref
                            .read(geminiApiKeyProvider.notifier)
                            .clearApiKey();
                        if (!context.mounted) return;
                        Navigator.of(context).pop();
                        widget.onNotify(
                          isCloudConnected
                              ? 'Личный ключ удалён, активен встроенный серверный AI'
                              : 'Ключ Gemini удален, активен локальный парсер',
                        );
                      },
                minHeight: 36,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                child: Text(
                  'Удалить ключ',
                  style: ChampTypography.mono(
                    fontSize: 11,
                    color: c.textSecondary,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 20),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: <Widget>[
            ChampOutlineButton(
              onPressed: () => Navigator.of(context).pop(),
              minHeight: 40,
              child: Text(
                'Отмена',
                style: ChampTypography.mono(fontSize: 12, color: c.textPrimary),
              ),
            ),
            const SizedBox(width: 8),
            ChampPrimaryButton(
              onPressed: () async {
                final key = _keyCtrl.text.trim();
                await ref.read(geminiApiKeyProvider.notifier).setApiKey(key);
                if (!context.mounted) return;
                Navigator.of(context).pop();
                widget.onNotify(
                  key.isNotEmpty
                      ? 'Личный API-ключ Gemini сохранен'
                      : isCloudConnected
                          ? 'Личный ключ очищен, активен встроенный серверный AI'
                          : 'Ключ очищен, активен локальный парсер',
                );
              },
              minHeight: 40,
              child: Text(
                'Сохранить',
                style: ChampTypography.mono(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: c.accentText,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// 8. Модальное окно создания / редактирования финансовой цели.
Future<void> showGoalFormModal(
  BuildContext context, {
  SavingsGoal? existing,
  required ValueChanged<String> onNotify,
}) {
  return _showChampModal<void>(
    context,
    _GoalForm(existing: existing, onNotify: onNotify),
  );
}

class _GoalForm extends ConsumerStatefulWidget {
  const _GoalForm({
    required this.existing,
    required this.onNotify,
  });

  final SavingsGoal? existing;
  final ValueChanged<String> onNotify;

  @override
  ConsumerState<_GoalForm> createState() => _GoalFormState();
}

class _GoalFormState extends ConsumerState<_GoalForm> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _titleCtrl;
  late final TextEditingController _targetCtrl;
  late final TextEditingController _currentCtrl;
  late final TextEditingController _percentCtrl;

  late ChampCurrency _currency;
  late String _linkedAccountId;

  static const List<double> _quickPercents = <double>[0, 5, 10, 15, 20];

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    final accounts = ref.read(champStateProvider).accounts;

    _titleCtrl = TextEditingController(text: existing?.title ?? '');
    _targetCtrl = TextEditingController(
      text: existing != null ? existing.targetAmount.toStringAsFixed(0) : '',
    );
    _currentCtrl = TextEditingController(
      text: existing != null ? existing.currentAmount.toStringAsFixed(2) : '0',
    );
    _percentCtrl = TextEditingController(
      text: existing != null
          ? (existing.incomePercent % 1 == 0
              ? existing.incomePercent.toStringAsFixed(0)
              : existing.incomePercent.toStringAsFixed(1))
          : '10',
    );

    _currency = existing?.currency ?? ChampCurrency.uah;
    if (existing != null &&
        accounts.any((a) => a.id == existing.linkedAccountId)) {
      _linkedAccountId = existing.linkedAccountId;
    } else if (accounts.any((a) => a.id == 'privat_envelope')) {
      _linkedAccountId = 'privat_envelope';
    } else {
      _linkedAccountId =
          accounts.isNotEmpty ? accounts.first.id : 'privat_envelope';
    }
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _targetCtrl.dispose();
    _currentCtrl.dispose();
    _percentCtrl.dispose();
    super.dispose();
  }

  double _parseNum(String raw, double fallback) {
    final cleaned = raw.trim().replaceAll(' ', '').replaceAll(',', '.');
    return double.tryParse(cleaned) ?? fallback;
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    final title = _titleCtrl.text.trim();
    final target = _parseNum(_targetCtrl.text, 0);
    final current = _parseNum(_currentCtrl.text, 0).clamp(0.0, 1e12).toDouble();
    final percent =
        _parseNum(_percentCtrl.text, 0).clamp(0.0, 100.0).toDouble();

    final notifier = ref.read(champStateProvider.notifier);
    if (widget.existing == null) {
      notifier.addGoal(
        title: title,
        targetAmount: target,
        currentAmount: current,
        currency: _currency,
        incomePercent: percent,
        linkedAccountId: _linkedAccountId,
      );
      Navigator.of(context).pop();
      widget.onNotify('Цель «$title» создана');
    } else {
      notifier.updateGoal(
        widget.existing!.copyWith(
          title: title,
          targetAmount: target,
          currentAmount: current,
          currency: _currency,
          incomePercent: percent,
          linkedAccountId: _linkedAccountId,
        ),
      );
      Navigator.of(context).pop();
      widget.onNotify('Цель «$title» обновлена');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    final accounts = ref.watch(champStateProvider).accounts;
    final isEditing = widget.existing != null;
    final currentPct = _parseNum(_percentCtrl.text, 0);

    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          _ModalHeader(title: isEditing ? 'Редактировать цель' : 'Новая цель'),
          const SizedBox(height: 16),
          const _FieldLabel('Название цели'),
          TextFormField(
            controller: _titleCtrl,
            style: TextStyle(fontSize: 14, color: c.textPrimary),
            decoration: const InputDecoration(
              hintText: 'Например: Резервный фонд, MacBook, Отпуск',
            ),
            validator: (v) =>
                (v == null || v.trim().isEmpty) ? 'Введите название цели' : null,
          ),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                flex: 3,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const _FieldLabel('Целевая сумма'),
                    TextFormField(
                      controller: _targetCtrl,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      style: ChampTypography.mono(
                        fontSize: 14,
                        color: c.textPrimary,
                      ),
                      decoration: const InputDecoration(hintText: '50000'),
                      validator: (v) {
                        final n = _parseNum(v ?? '', 0);
                        if (n <= 0) return 'Укажите сумму';
                        return null;
                      },
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const _FieldLabel('Валюта'),
                    DropdownButtonFormField<ChampCurrency>(
                      value: _currency,
                      isExpanded: true,
                      dropdownColor: c.bgPrimary,
                      style: ChampTypography.mono(
                        fontSize: 13,
                        color: c.textPrimary,
                      ),
                      items: ChampCurrency.values
                          .map(
                            (curr) => DropdownMenuItem<ChampCurrency>(
                              value: curr,
                              child: Text('${curr.code} (${curr.symbol})'),
                            ),
                          )
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setState(() => _currency = v);
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (isEditing) ...[
            const SizedBox(height: 14),
            _FieldLabel('Уже накоплено (${_currency.symbol})'),
            TextFormField(
              controller: _currentCtrl,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              style: ChampTypography.mono(fontSize: 14, color: c.textPrimary),
            ),
          ],
          const SizedBox(height: 14),
          const _FieldLabel('Счёт хранения'),
          if (accounts.isEmpty)
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: c.bgSecondary,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: c.border),
              ),
              child: Text(
                'Кошельки ещё не добавлены — счёт можно привязать позже.',
                style: ChampTypography.mono(
                  fontSize: 11,
                  color: c.textSecondary,
                ),
              ),
            )
          else
            DropdownButtonFormField<String>(
              value: accounts.any((a) => a.id == _linkedAccountId)
                  ? _linkedAccountId
                  : accounts.first.id,
              isExpanded: true,
              dropdownColor: c.bgPrimary,
              style: ChampTypography.mono(fontSize: 12.5, color: c.textPrimary),
              items: accounts
                  .map(
                    (a) => DropdownMenuItem<String>(
                      value: a.id,
                      child: Text(
                        '${a.name} (${a.currency.code})',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  )
                  .toList(),
              onChanged: (v) {
                if (v != null) setState(() => _linkedAccountId = v);
              },
            ),
          const SizedBox(height: 14),
          const _FieldLabel('Процент от дохода (0% — только ручное накопление)'),
          TextFormField(
            controller: _percentCtrl,
            onChanged: (_) => setState(() {}),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            style: ChampTypography.mono(fontSize: 14, color: c.textPrimary),
            decoration: const InputDecoration(
              hintText: 'Например: 10 (или 0 для ручного режима)',
              suffixText: '%',
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: _quickPercents.map((pct) {
              final active = (currentPct - pct).abs() < 0.01;
              return GestureDetector(
                onTap: () {
                  setState(() {
                    _percentCtrl.text = pct.toStringAsFixed(0);
                  });
                },
                child: ChampBadge(
                  label: pct == 0 ? '0% (ручное)' : '${pct.toStringAsFixed(0)}%',
                  inverted: active,
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: <Widget>[
              ChampOutlineButton(
                onPressed: () => Navigator.of(context).pop(),
                minHeight: 40,
                child: Text(
                  'Отмена',
                  style: ChampTypography.mono(
                    fontSize: 12,
                    color: c.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              ChampPrimaryButton(
                onPressed: _submit,
                minHeight: 40,
                child: Text(
                  isEditing ? 'Сохранить' : 'Создать цель',
                  style: ChampTypography.mono(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: c.accentText,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 9. Модальное окно ручного пополнения цели с выбранного счёта.
Future<void> showContributeGoalModal(
  BuildContext context, {
  required SavingsGoal goal,
  required ValueChanged<String> onNotify,
}) {
  return _showChampModal<void>(
    context,
    _ContributeGoalForm(goal: goal, onNotify: onNotify),
  );
}

class _ContributeGoalForm extends ConsumerStatefulWidget {
  const _ContributeGoalForm({
    required this.goal,
    required this.onNotify,
  });

  final SavingsGoal goal;
  final ValueChanged<String> onNotify;

  @override
  ConsumerState<_ContributeGoalForm> createState() =>
      _ContributeGoalFormState();
}

class _ContributeGoalFormState extends ConsumerState<_ContributeGoalForm> {
  final _amountCtrl = TextEditingController();
  late String _fromAccountId;

  @override
  void initState() {
    super.initState();
    final accounts = ref.read(champStateProvider).accounts;
    if (accounts.isEmpty) {
      _fromAccountId = '';
      return;
    }
    // По умолчанию предлагаем счет, отличный от счета хранения цели.
    final preferred = accounts.firstWhere(
      (a) => a.id != widget.goal.linkedAccountId,
      orElse: () => accounts.first,
    );
    _fromAccountId = preferred.id;
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    final state = ref.watch(champStateProvider);
    final goal = widget.goal;
    if (state.accounts.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          _ModalHeader(title: 'Пополнить цель «${goal.title}»'),
          const SizedBox(height: 14),
          Text(
            'Сначала добавьте хотя бы один кошелёк, чтобы пополнять цель.',
            style: TextStyle(fontSize: 12.5, height: 1.45, color: c.textSecondary),
          ),
          const SizedBox(height: 18),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: <Widget>[
              ChampOutlineButton(
                onPressed: () => Navigator.of(context).pop(),
                minHeight: 40,
                child: Text(
                  'Закрыть',
                  style: ChampTypography.mono(fontSize: 12, color: c.textPrimary),
                ),
              ),
              const SizedBox(width: 8),
              ChampPrimaryButton(
                onPressed: () {
                  Navigator.of(context).pop();
                  showAddAccountModal(context, onNotify: widget.onNotify);
                },
                minHeight: 40,
                child: Text(
                  '+ Добавить кошелёк',
                  style: ChampTypography.mono(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: c.accentText,
                  ),
                ),
              ),
            ],
          ),
        ],
      );
    }

    if (!state.accounts.any((a) => a.id == _fromAccountId)) {
      _fromAccountId = state.accounts.first.id;
    }
    final fromAcc = state.accountById(_fromAccountId) ?? state.accounts.first;
    final linkedAcc = state.accountById(goal.linkedAccountId);
    final amount = double.tryParse(
          _amountCtrl.text.trim().replaceAll(' ', '').replaceAll(',', '.'),
        ) ??
        0.0;
    final converted = state.rates.convert(
      amount,
      fromAcc.currency,
      goal.currency,
    );
    final newCurrent = goal.currentAmount + converted;
    final newPct = goal.targetAmount > 0
        ? ((newCurrent / goal.targetAmount) * 100).round().clamp(0, 100)
        : 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        _ModalHeader(title: 'Пополнить цель «${goal.title}»'),
        const SizedBox(height: 6),
        Text(
          'Счёт хранения: ${linkedAcc?.name ?? goal.linkedAccountId}',
          style: ChampTypography.mono(fontSize: 10.5, color: c.textSecondary),
        ),
        const SizedBox(height: 14),
        const _FieldLabel('Списать со счёта'),
        DropdownButtonFormField<String>(
          value: _fromAccountId,
          isExpanded: true,
          dropdownColor: c.bgPrimary,
          style: ChampTypography.mono(fontSize: 12.5, color: c.textPrimary),
          items: state.accounts
              .map(
                (a) => DropdownMenuItem<String>(
                  value: a.id,
                  child: Text(
                    '${a.name} (${MoneyFormatter.format(a.balance, a.currency)})',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              )
              .toList(),
          onChanged: (v) {
            if (v != null) setState(() => _fromAccountId = v);
          },
        ),
        const SizedBox(height: 14),
        _FieldLabel('Сумма пополнения (${fromAcc.currency.code})'),
        TextField(
          controller: _amountCtrl,
          onChanged: (_) => setState(() {}),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          style: ChampTypography.mono(fontSize: 14, color: c.textPrimary),
          decoration: const InputDecoration(hintText: '0.00'),
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: c.bgSecondary,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: c.border),
          ),
          child: Column(
            children: <Widget>[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  Expanded(
                    child: Text(
                      'В цель зачислится:',
                      overflow: TextOverflow.ellipsis,
                      style: ChampTypography.mono(
                        fontSize: 11,
                        color: c.textSecondary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '+${MoneyFormatter.format(converted, goal.currency)}',
                    style: ChampTypography.mono(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: c.textPrimary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  Expanded(
                    child: Text(
                      'Новый прогресс:',
                      overflow: TextOverflow.ellipsis,
                      style: ChampTypography.mono(
                        fontSize: 11,
                        color: c.textSecondary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '$newPct% (${MoneyFormatter.format(newCurrent, goal.currency)})',
                    style: ChampTypography.mono(
                      fontSize: 11,
                      color: c.textPrimary,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: <Widget>[
            ChampOutlineButton(
              onPressed: () => Navigator.of(context).pop(),
              minHeight: 40,
              child: Text(
                'Отмена',
                style: ChampTypography.mono(fontSize: 12, color: c.textPrimary),
              ),
            ),
            const SizedBox(width: 8),
            ChampPrimaryButton(
              onPressed: () {
                if (amount <= 0) {
                  widget.onNotify('Введите сумму пополнения');
                  return;
                }
                ref.read(champStateProvider.notifier).contributeToGoal(
                      goalId: goal.id,
                      fromAccountId: _fromAccountId,
                      amountFromAccount: amount,
                    );
                Navigator.of(context).pop();
                widget.onNotify(
                  'Цель «${goal.title}» пополнена (+${MoneyFormatter.format(converted, goal.currency)})',
                );
              },
              minHeight: 40,
              child: Text(
                'Пополнить',
                style: ChampTypography.mono(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: c.accentText,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// 10. Модальное окно подтверждения удаления цели.
Future<bool?> showDeleteGoalConfirmModal(
  BuildContext context, {
  required SavingsGoal goal,
}) {
  return _showChampModal<bool>(
    context,
    Builder(
      builder: (dialogContext) {
        final c = dialogContext.champColors;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const _ModalHeader(title: 'Удалить цель'),
            const SizedBox(height: 10),
            Text(
              'Удалить цель «${goal.title}»? Средства на привязанном счёте сохранятся без изменений.',
              style: TextStyle(
                fontSize: 12.5,
                height: 1.45,
                color: c.textSecondary,
              ),
            ),
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: <Widget>[
                ChampOutlineButton(
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  minHeight: 40,
                  child: Text(
                    'Отмена',
                    style: ChampTypography.mono(
                      fontSize: 12,
                      color: c.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ChampPrimaryButton(
                  onPressed: () => Navigator.of(dialogContext).pop(true),
                  minHeight: 40,
                  child: Text(
                    'Удалить',
                    style: ChampTypography.mono(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: c.accentText,
                    ),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    ),
  );
}

/// 11. Модальное окно управления двухуровневыми разделами и подразделами расходов.
Future<void> showCategoriesManagerModal(
  BuildContext context, {
  required ValueChanged<String> onNotify,
}) {
  return _showChampModal<void>(
    context,
    _CategoriesManagerForm(onNotify: onNotify),
  );
}

class _CategoriesManagerForm extends ConsumerStatefulWidget {
  const _CategoriesManagerForm({required this.onNotify});

  final ValueChanged<String> onNotify;

  @override
  ConsumerState<_CategoriesManagerForm> createState() =>
      _CategoriesManagerFormState();
}

class _CategoriesManagerFormState
    extends ConsumerState<_CategoriesManagerForm> {
  final _newCategoryCtrl = TextEditingController();
  final _newSubCategoryCtrl = TextEditingController();
  late String _selectedCategory;

  @override
  void initState() {
    super.initState();
    final cats = ref.read(champStateProvider).expenseCategoryNames;
    _selectedCategory = cats.isNotEmpty ? cats.first : 'Продукты';
  }

  @override
  void dispose() {
    _newCategoryCtrl.dispose();
    _newSubCategoryCtrl.dispose();
    super.dispose();
  }

  void _addCategory() {
    final name = _newCategoryCtrl.text.trim();
    if (name.isEmpty) return;
    final ok = ref.read(champStateProvider.notifier).addExpenseCategory(name);
    if (ok) {
      setState(() {
        _selectedCategory = name;
        _newCategoryCtrl.clear();
      });
      widget.onNotify('Раздел «$name» сохранён');
    }
  }

  void _addSubCategory() {
    final sub = _newSubCategoryCtrl.text.trim();
    if (sub.isEmpty) return;
    final ok = ref.read(champStateProvider.notifier).addExpenseSubCategory(
          _selectedCategory,
          sub,
        );
    if (ok) {
      _newSubCategoryCtrl.clear();
      widget.onNotify('Подраздел «$sub» добавлен в «$_selectedCategory»');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    final state = ref.watch(champStateProvider);
    final notifier = ref.read(champStateProvider.notifier);
    final categories = state.expenseCategoryNames;
    if (!categories.contains(_selectedCategory)) {
      _selectedCategory = categories.isNotEmpty ? categories.first : 'Другое';
    }
    final currentSubs = state.subCategoriesFor(_selectedCategory);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        const _ModalHeader(title: 'Разделы и подразделы'),
        const SizedBox(height: 6),
        Text(
          'ИИ при анализе чеков и выписок в первую очередь распределяет траты по вашим разделам и подразделам.',
          style: TextStyle(fontSize: 11.5, height: 1.4, color: c.textSecondary),
        ),
        const SizedBox(height: 14),

        // Создание нового раздела
        const _FieldLabel('НОВЫЙ РАЗДЕЛ'),
        Row(
          children: <Widget>[
            Expanded(
              child: TextField(
                controller: _newCategoryCtrl,
                onSubmitted: (_) => _addCategory(),
                style: TextStyle(fontSize: 13, color: c.textPrimary),
                decoration: const InputDecoration(
                  hintText: 'Например: Питомцы, Обучение...',
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            ChampOutlineButton(
              onPressed: _addCategory,
              minHeight: 40,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Text(
                '+ Раздел',
                style: ChampTypography.mono(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: c.textPrimary,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),

        // Выбор раздела для просмотра и добавления подразделов
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            const _FieldLabel('ВЫБРАННЫЙ РАЗДЕЛ'),
            if (_selectedCategory != 'Другое')
              InkWell(
                onTap: () {
                  final toRemove = _selectedCategory;
                  notifier.deleteExpenseCategory(toRemove);
                  widget.onNotify('Раздел «$toRemove» удалён');
                },
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    'Удалить раздел',
                    style: ChampTypography.mono(
                      fontSize: 10,
                      color: c.textSecondary,
                    ).copyWith(decoration: TextDecoration.underline),
                  ),
                ),
              ),
          ],
        ),
        DropdownButtonFormField<String>(
          value: _selectedCategory,
          isExpanded: true,
          dropdownColor: c.bgPrimary,
          style: TextStyle(fontSize: 13, color: c.textPrimary),
          items: categories
              .map(
                (cat) => DropdownMenuItem<String>(
                  value: cat,
                  child: Text(
                    '$cat (${state.subCategoriesFor(cat).length})',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              )
              .toList(),
          onChanged: (v) {
            if (v != null) setState(() => _selectedCategory = v);
          },
        ),
        const SizedBox(height: 12),

        // Добавление подраздела в выбранный раздел
        const _FieldLabel('НОВЫЙ ПОДРАЗДЕЛ'),
        Row(
          children: <Widget>[
            Expanded(
              child: TextField(
                controller: _newSubCategoryCtrl,
                onSubmitted: (_) => _addSubCategory(),
                style: TextStyle(fontSize: 13, color: c.textPrimary),
                decoration: const InputDecoration(
                  hintText: 'Например: Мясо и птица, Кофе...',
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            ChampPrimaryButton(
              onPressed: _addSubCategory,
              minHeight: 40,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Text(
                '+ Добавить',
                style: ChampTypography.mono(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: c.accentText,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),

        // Список подразделов выбранного раздела
        Text(
          'ПОДРАЗДЕЛЫ «${_selectedCategory.toUpperCase()}» (${currentSubs.length})',
          style: ChampTypography.mono(fontSize: 10, color: c.textSecondary),
        ),
        const SizedBox(height: 8),
        if (currentSubs.isEmpty)
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: c.bgSecondary,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: c.border),
            ),
            child: Text(
              'В этом разделе пока нет подразделов — добавьте свой или позвольте ИИ создать их автоматически при скане чека.',
              style: TextStyle(fontSize: 11.5, color: c.textSecondary),
            ),
          )
        else
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              for (final sub in currentSubs)
                Container(
                  padding: const EdgeInsets.only(
                    left: 9,
                    right: 4,
                    top: 4,
                    bottom: 4,
                  ),
                  decoration: BoxDecoration(
                    color: c.bgSecondary,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: c.border),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        sub,
                        style: ChampTypography.mono(
                          fontSize: 11,
                          color: c.textPrimary,
                        ),
                      ),
                      const SizedBox(width: 4),
                      InkWell(
                        onTap: () {
                          notifier.deleteExpenseSubCategory(
                            _selectedCategory,
                            sub,
                          );
                        },
                        borderRadius: BorderRadius.circular(4),
                        child: Padding(
                          padding: const EdgeInsets.all(2),
                          child: Icon(
                            Icons.close_rounded,
                            size: 13,
                            color: c.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        const SizedBox(height: 18),
        Align(
          alignment: Alignment.centerRight,
          child: ChampOutlineButton(
            onPressed: () => Navigator.of(context).pop(),
            minHeight: 38,
            child: Text(
              'Готово',
              style: ChampTypography.mono(
                fontSize: 11.5,
                color: c.textPrimary,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
