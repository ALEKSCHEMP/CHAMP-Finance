import 'dart:async';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/champ_theme.dart';
import '../../core/theme/champ_widgets.dart';
import '../../core/utils/money_formatter.dart';
import '../../models/models.dart';
import '../../services/champ_state_provider.dart';
import '../../services/gemini_ai_service.dart';

/// Результат работы диалога анализа чеков и скриншотов банковских выписок.
class ReceiptScanResult {
  const ReceiptScanResult({
    required this.transactions,
    required this.usedGeminiVision,
    required this.statusMessage,
    required this.documentKind,
    this.selectedAccountId,
  });

  final List<GeminiParsedTransaction> transactions;
  final bool usedGeminiVision;
  final String statusMessage;
  final ReceiptDocumentKind documentKind;
  final String? selectedAccountId;
}

/// Внутренняя редактируемая строка предпросмотра распознанной позиции.
class _DraftExpenseRow {
  _DraftExpenseRow({
    required this.id,
    required this.currency,
    required this.category,
    required String? subCategory,
    required String title,
    required double amount,
    required String date,
  })  : titleCtrl = TextEditingController(text: title),
        amountCtrl = TextEditingController(text: amount.toStringAsFixed(2)),
        subCategoryCtrl = TextEditingController(text: subCategory ?? ''),
        dateCtrl = TextEditingController(text: date);

  final int id;
  final ChampCurrency currency;
  String category;
  final TextEditingController titleCtrl;
  final TextEditingController amountCtrl;
  final TextEditingController subCategoryCtrl;
  final TextEditingController dateCtrl;

  double get parsedAmount =>
      double.tryParse(amountCtrl.text.trim().replaceAll(',', '.')) ?? 0.0;

  void dispose() {
    titleCtrl.dispose();
    amountCtrl.dispose();
    subCategoryCtrl.dispose();
    dateCtrl.dispose();
  }
}

/// Монохромный диалог анализа чеков и банковских выписок (`CHAMP VISION // ЧЕКИ И ВЫПИСКИ`).
///
/// Этап 1: выбор фото чека или скриншота выписки (`file_selector`, поддержка iOS PWA / macOS / Android)
///         + анализ через Gemini 2.5 Flash Vision с учётом пользовательских разделов и подразделов.
/// Этап 2: список предпросмотра всех распознанных позиций с выбором счёта списания,
///         редактированием категории/подраздела/суммы, удалением лишних строк и кнопкой «Добавить все (N)».
class ReceiptScannerDialog extends ConsumerStatefulWidget {
  const ReceiptScannerDialog({
    super.key,
    required this.onOpenAiSettings,
    this.initialAccountId,
  });

  final VoidCallback onOpenAiSettings;
  final String? initialAccountId;

  static Future<ReceiptScanResult?> show(
    BuildContext context, {
    required VoidCallback onOpenAiSettings,
    String? initialAccountId,
  }) {
    return showDialog<ReceiptScanResult>(
      context: context,
      barrierColor: Colors.black.withOpacity(0.8),
      builder: (_) => ReceiptScannerDialog(
        onOpenAiSettings: onOpenAiSettings,
        initialAccountId: initialAccountId,
      ),
    );
  }

  @override
  ConsumerState<ReceiptScannerDialog> createState() =>
      _ReceiptScannerDialogState();
}

class _ReceiptScannerDialogState extends ConsumerState<ReceiptScannerDialog>
    with SingleTickerProviderStateMixin {
  late final AnimationController _scanController;
  Uint8List? _selectedBytes;
  String? _selectedFileName;
  bool _isScanning = false;
  bool _usedGemini = false;
  ReceiptDocumentKind _documentKind = ReceiptDocumentKind.unknown;
  String _status =
      'Загрузите фото товарного чека или скриншот банковской выписки';
  Timer? _demoPhaseTimer;
  Timer? _demoFinishTimer;

  // Данные этапа предпросмотра
  final List<_DraftExpenseRow> _draftRows = <_DraftExpenseRow>[];
  late String _selectedAccountId;
  int _rowSeq = 0;

  static const XTypeGroup _imageTypeGroup = XTypeGroup(
    label: 'Фото чеков и скриншоты выписок',
    extensions: <String>['jpg', 'jpeg', 'png', 'webp', 'heic'],
    mimeTypes: <String>[
      'image/jpeg',
      'image/png',
      'image/webp',
      'image/heic',
    ],
  );

  @override
  void initState() {
    super.initState();
    _scanController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    );
    final accounts = ref.read(champStateProvider).accounts;
    _selectedAccountId = widget.initialAccountId ??
        (accounts.isNotEmpty ? accounts.first.id : 'mono_black');
  }

  @override
  void dispose() {
    _demoPhaseTimer?.cancel();
    _demoFinishTimer?.cancel();
    _clearDraftRows();
    _scanController.dispose();
    super.dispose();
  }

  void _clearDraftRows() {
    for (final row in _draftRows) {
      row.dispose();
    }
    _draftRows.clear();
  }

  String _detectMimeType(String fileName, String? providedMime) {
    if (providedMime != null && providedMime.startsWith('image/')) {
      return providedMime;
    }
    final lower = fileName.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.heic')) return 'image/heic';
    return 'image/jpeg';
  }

  void _enterPreviewMode({
    required List<GeminiParsedTransaction> items,
    required bool usedGemini,
    required ReceiptDocumentKind kind,
  }) {
    _clearDraftRows();
    final today = MoneyFormatter.formatIsoDate(DateTime.now());
    for (final tx in items) {
      _rowSeq++;
      _draftRows.add(
        _DraftExpenseRow(
          id: _rowSeq,
          currency: tx.currency,
          category: tx.category,
          subCategory: tx.subCategory,
          title: tx.description,
          amount: tx.amount,
          date: tx.date ?? today,
        ),
      );
    }

    // Если все операции указывают на один распознанный счёт, подставляем его по умолчанию.
    if (widget.initialAccountId == null && items.isNotEmpty) {
      final accounts = ref.read(champStateProvider).accounts;
      final candidateId = items.first.accountId;
      if (accounts.any((a) => a.id == candidateId)) {
        _selectedAccountId = candidateId;
      }
    }

    setState(() {
      _isScanning = false;
      _usedGemini = usedGemini;
      _documentKind = kind;
    });
  }

  Future<void> _pickAndScanRealImage() async {
    final file = await openFile(
      acceptedTypeGroups: const <XTypeGroup>[_imageTypeGroup],
    );
    if (file == null || !mounted) return;

    final bytes = await file.readAsBytes();
    if (!mounted) return;

    final mimeType = _detectMimeType(file.name, file.mimeType);
    setState(() {
      _selectedBytes = bytes;
      _selectedFileName = file.name;
      _isScanning = true;
      _status = 'Gemini 2.5 Flash анализирует чек / выписку и подразделы...';
    });
    _scanController.repeat(reverse: true);

    final appState = ref.read(champStateProvider);
    final gemini = ref.read(geminiAiServiceProvider);
    final result = await gemini.parseReceiptImage(
      bytes,
      mimeType,
      appState.accounts,
      categoryTree: appState.expenseCategories,
    );

    if (!mounted) return;
    _scanController.stop();

    if (result.isNotEmpty) {
      _enterPreviewMode(
        items: result.transactions,
        usedGemini: result.usedGemini,
        kind: result.documentKind,
      );
      return;
    }

    setState(() {
      _isScanning = false;
      _status = result.fallbackReason ??
          'Не удалось распознать позиции. Попробуйте более четкое фото или демо-режим.';
    });
  }

  void _runDemoScan({required bool isStatement}) {
    final today = MoneyFormatter.formatIsoDate(DateTime.now());
    final yesterday = MoneyFormatter.formatIsoDate(
      DateTime.now().subtract(const Duration(days: 1)),
    );

    setState(() {
      _selectedBytes = null;
      _selectedFileName = isStatement
          ? 'monobank_statement_demo.png'
          : 'silpo_receipt_demo.jpg';
      _isScanning = true;
      _status = isStatement
          ? 'Анализ скриншота выписки и распределение по подразделам...'
          : 'Разбивка товарного чека по подразделам «Продукты»...';
    });
    _scanController.repeat(reverse: true);

    _demoPhaseTimer?.cancel();
    _demoFinishTimer?.cancel();

    _demoPhaseTimer = Timer(const Duration(milliseconds: 550), () {
      if (!mounted) return;
      setState(() {
        _status = isStatement
            ? 'Извлечено 3 операции из выписки Monobank'
            : 'Чек Сільпо сгруппирован на 3 подраздела';
      });
    });

    _demoFinishTimer = Timer(const Duration(milliseconds: 1100), () {
      if (!mounted) return;
      _scanController.stop();
      final demoItems = isStatement
          ? <GeminiParsedTransaction>[
              GeminiParsedTransaction(
                type: TransactionType.expense,
                amount: 640.00,
                currency: ChampCurrency.uah,
                accountId: 'mono_black',
                category: 'Продукты',
                subCategory: 'Мясо и птица',
                description: 'Сільпо (выписка)',
                date: today,
              ),
              GeminiParsedTransaction(
                type: TransactionType.expense,
                amount: 215.00,
                currency: ChampCurrency.uah,
                accountId: 'mono_black',
                category: 'Транспорт и такси',
                subCategory: 'Такси',
                description: 'Uklon поездка',
                date: today,
              ),
              GeminiParsedTransaction(
                type: TransactionType.expense,
                amount: 145.00,
                currency: ChampCurrency.uah,
                accountId: 'mono_black',
                category: 'Кафе и рестораны',
                subCategory: 'Кофейня',
                description: 'Aroma Kava',
                date: yesterday,
              ),
            ]
          : <GeminiParsedTransaction>[
              GeminiParsedTransaction(
                type: TransactionType.expense,
                amount: 320.00,
                currency: ChampCurrency.uah,
                accountId: 'mono_black',
                category: 'Продукты',
                subCategory: 'Мясо и птица',
                description: 'Сільпо: филе куриное, индейка',
                date: today,
              ),
              GeminiParsedTransaction(
                type: TransactionType.expense,
                amount: 145.50,
                currency: ChampCurrency.uah,
                accountId: 'mono_black',
                category: 'Продукты',
                subCategory: 'Молочные продукты',
                description: 'Сільпо: сыр Бри 150г, йогурт',
                date: today,
              ),
              GeminiParsedTransaction(
                type: TransactionType.expense,
                amount: 89.00,
                currency: ChampCurrency.uah,
                accountId: 'mono_black',
                category: 'Продукты',
                subCategory: 'Кофе и напитки',
                description: 'Сільпо: кофе арабика в зёрнах',
                date: today,
              ),
            ];

      _enterPreviewMode(
        items: demoItems,
        usedGemini: false,
        kind: isStatement
            ? ReceiptDocumentKind.bankStatement
            : ReceiptDocumentKind.receipt,
      );
    });
  }

  void _removeDraftRow(int rowId) {
    final idx = _draftRows.indexWhere((r) => r.id == rowId);
    if (idx == -1) return;
    setState(() {
      _draftRows[idx].dispose();
      _draftRows.removeAt(idx);
    });
  }

  void _resetToPicker() {
    setState(() {
      _clearDraftRows();
      _documentKind = ReceiptDocumentKind.unknown;
      _status = 'Загрузите фото товарного чека или скриншот банковской выписки';
    });
  }

  void _confirmAddAll() {
    final resultItems = <GeminiParsedTransaction>[];
    for (final row in _draftRows) {
      final amount = row.parsedAmount;
      if (amount <= 0) continue;
      final sub = row.subCategoryCtrl.text.trim();
      final title = row.titleCtrl.text.trim();
      final date = row.dateCtrl.text.trim();
      resultItems.add(
        GeminiParsedTransaction(
          type: TransactionType.expense,
          amount: double.parse(amount.toStringAsFixed(2)),
          currency: row.currency,
          accountId: _selectedAccountId,
          category: row.category,
          subCategory: sub.isEmpty ? null : sub,
          description: title.isEmpty ? row.category : title,
          date: RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date) ? date : null,
        ),
      );
    }

    if (resultItems.isEmpty) return;

    Navigator.of(context).pop(
      ReceiptScanResult(
        transactions: resultItems,
        usedGeminiVision: _usedGemini,
        documentKind: _documentKind,
        selectedAccountId: _selectedAccountId,
        statusMessage:
            'Добавлено расходов (${resultItems.length}) из «${_documentKind.label}»',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    final hasKey = ref.watch(geminiApiKeyProvider).isNotEmpty;
    final isPreview = _draftRows.isNotEmpty;

    return Dialog(
      backgroundColor: c.bgPrimary,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: c.border),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 20),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: isPreview ? 520 : 420,
          maxHeight: MediaQuery.of(context).size.height * 0.88,
        ),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: isPreview
              ? _buildPreviewStep(context, c)
              : _buildUploadStep(context, c, hasKey),
        ),
      ),
    );
  }

  Widget _buildUploadStep(
    BuildContext context,
    ChampColors c,
    bool hasKey,
  ) {
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  'CHAMP VISION // ЧЕКИ И ВЫПИСКИ',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: ChampTypography.mono(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: c.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              ChampBadge(
                label: hasKey ? 'GEMINI VISION' : 'DEMO OCR',
                inverted: hasKey,
              ),
              const SizedBox(width: 4),
              IconButton(
                onPressed:
                    _isScanning ? null : () => Navigator.of(context).pop(),
                icon: Icon(
                  Icons.close_rounded,
                  size: 18,
                  color: c.textSecondary,
                ),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Окно превью и монохромной анимации сканирования
          Container(
            width: double.infinity,
            height: 196,
            clipBehavior: Clip.hardEdge,
            decoration: BoxDecoration(
              color: c.bgSecondary,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: c.border),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                if (_selectedBytes != null)
                  ColorFiltered(
                    // Строго монохромное превью (Zero-Color Policy)
                    colorFilter: const ColorFilter.matrix(<double>[
                      0.2126, 0.7152, 0.0722, 0, 0,
                      0.2126, 0.7152, 0.0722, 0, 0,
                      0.2126, 0.7152, 0.0722, 0, 0,
                      0, 0, 0, 1, 0,
                    ]),
                    child: Image.memory(
                      _selectedBytes!,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => Center(
                        child: Text(
                          _selectedFileName ?? 'Изображение документа',
                          style: ChampTypography.mono(
                            fontSize: 11,
                            color: c.textSecondary,
                          ),
                        ),
                      ),
                    ),
                  )
                else
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(
                            Icons.document_scanner_outlined,
                            size: 28,
                            color: c.textSecondary,
                          ),
                          const SizedBox(height: 10),
                          Text(
                            'ТОВАРНЫЙ ЧЕК  •  СКРИН ВЫПИСКИ',
                            textAlign: TextAlign.center,
                            style: ChampTypography.mono(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: c.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'ИИ автоматически определит тип документа,\n'
                            'сгруппирует товары по подразделам\n'
                            'или извлечёт каждую операцию из выписки.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 11.5,
                              height: 1.4,
                              color: c.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (_isScanning)
                  AnimatedBuilder(
                    animation: _scanController,
                    builder: (context, _) {
                      return Positioned(
                        top: _scanController.value * 192,
                        left: 0,
                        right: 0,
                        child: Container(
                          height: 2,
                          decoration: BoxDecoration(
                            color: c.textPrimary,
                            boxShadow: <BoxShadow>[
                              BoxShadow(
                                color: c.textPrimary.withOpacity(0.7),
                                blurRadius: 8,
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          Text(
            _status,
            textAlign: TextAlign.center,
            style: ChampTypography.mono(
              fontSize: 11,
              color: c.textSecondary,
            ),
          ),
          const SizedBox(height: 16),

          ChampPrimaryButton(
            onPressed: _isScanning ? null : _pickAndScanRealImage,
            minHeight: 44,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                const Icon(Icons.photo_library_outlined, size: 16),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    'Загрузить чек / скрин выписки',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ChampTypography.mono(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: c.accentText,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: ChampOutlineButton(
                  onPressed: _isScanning
                      ? null
                      : () => _runDemoScan(isStatement: false),
                  minHeight: 38,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 6,
                  ),
                  child: Text(
                    'Тест чека',
                    style: ChampTypography.mono(
                      fontSize: 11,
                      color: c.textPrimary,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ChampOutlineButton(
                  onPressed: _isScanning
                      ? null
                      : () => _runDemoScan(isStatement: true),
                  minHeight: 38,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 6,
                  ),
                  child: Text(
                    'Тест выписки',
                    style: ChampTypography.mono(
                      fontSize: 11,
                      color: c.textPrimary,
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (!hasKey) ...[
            const SizedBox(height: 8),
            ChampOutlineButton(
              onPressed: _isScanning
                  ? null
                  : () {
                      Navigator.of(context).pop();
                      widget.onOpenAiSettings();
                    },
              minHeight: 38,
              child: Text(
                'Настроить API-ключ Gemini Vision',
                style: ChampTypography.mono(
                  fontSize: 11,
                  color: c.textSecondary,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPreviewStep(BuildContext context, ChampColors c) {
    final appState = ref.watch(champStateProvider);
    final selectedAcc = appState.accountById(_selectedAccountId) ??
        (appState.accounts.isNotEmpty ? appState.accounts.first : null);
    final totalInSelectedCurrency = _draftRows.fold<double>(0.0, (sum, row) {
      final val = row.parsedAmount;
      if (val <= 0) return sum;
      if (selectedAcc == null || row.currency == selectedAcc.currency) {
        return sum + val;
      }
      return sum +
          appState.rates.convert(val, row.currency, selectedAcc.currency);
    });

    final validCount = _draftRows.where((r) => r.parsedAmount > 0).length;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // Шапка предпросмотра
        Row(
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    'ПРЕДПРОСМОТР РАСХОДОВ (${_draftRows.length})',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ChampTypography.mono(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: c.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: <Widget>[
                      ChampBadge(
                        label: _documentKind == ReceiptDocumentKind.bankStatement
                            ? 'ВЫПИСКА'
                            : 'ЧЕК',
                        inverted: true,
                      ),
                      const SizedBox(width: 6),
                      if (selectedAcc != null)
                        Expanded(
                          child: Text(
                            'Итого: ${MoneyFormatter.format(totalInSelectedCurrency, selectedAcc.currency)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: ChampTypography.mono(
                              fontSize: 11,
                              color: c.textSecondary,
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            IconButton(
              onPressed: () => Navigator.of(context).pop(),
              icon: Icon(
                Icons.close_rounded,
                size: 18,
                color: c.textSecondary,
              ),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
            ),
          ],
        ),
        const SizedBox(height: 12),

        // Выбор счёта списания для всех распознанных позиций
        Text(
          'СЧЁТ СПИСАНИЯ',
          style: ChampTypography.mono(fontSize: 10, color: c.textSecondary),
        ),
        const SizedBox(height: 6),
        DropdownButtonFormField<String>(
          value: _selectedAccountId,
          isExpanded: true,
          dropdownColor: c.bgPrimary,
          style: ChampTypography.mono(fontSize: 12, color: c.textPrimary),
          decoration: const InputDecoration(
            isDense: true,
            contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          ),
          items: appState.accounts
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
            if (v != null) setState(() => _selectedAccountId = v);
          },
        ),
        const SizedBox(height: 12),

        // Прокручиваемый список распознанных строк
        Flexible(
          child: ListView.separated(
            shrinkWrap: true,
            itemCount: _draftRows.length,
            separatorBuilder: (_, __) => const SizedBox(height: 10),
            itemBuilder: (context, index) {
              final row = _draftRows[index];
              return _buildDraftRowCard(c, appState, row);
            },
          ),
        ),
        const SizedBox(height: 14),

        // Нижняя панель действий
        Row(
          children: <Widget>[
            ChampOutlineButton(
              onPressed: _resetToPicker,
              minHeight: 42,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Text(
                'Назад',
                style: ChampTypography.mono(
                  fontSize: 11.5,
                  color: c.textPrimary,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: ChampPrimaryButton(
                onPressed: validCount > 0 ? _confirmAddAll : null,
                minHeight: 42,
                child: Text(
                  'Добавить все ($validCount)',
                  style: ChampTypography.mono(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: c.accentText,
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildDraftRowCard(
    ChampColors c,
    ChampAppState appState,
    _DraftExpenseRow row,
  ) {
    final categoryOptions = <String>{
      ...appState.expenseCategoryNames,
      row.category,
    }.toList();
    final subSuggestions = appState.subCategoriesFor(row.category);

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: c.bgSecondary,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: c.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // Строка 1: Название + удаление
          Row(
            children: <Widget>[
              Expanded(
                child: TextField(
                  controller: row.titleCtrl,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: c.textPrimary,
                  ),
                  decoration: const InputDecoration(
                    hintText: 'Описание расхода',
                    isDense: true,
                    contentPadding:
                        EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              IconButton(
                tooltip: 'Удалить строку',
                onPressed: () => _removeDraftRow(row.id),
                icon: Icon(
                  Icons.close_rounded,
                  size: 16,
                  color: c.textSecondary,
                ),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
              ),
            ],
          ),
          const SizedBox(height: 8),

          // Строка 2: Сумма + Дата
          Row(
            children: <Widget>[
              Expanded(
                flex: 3,
                child: TextField(
                  controller: row.amountCtrl,
                  onChanged: (_) => setState(() {}),
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  style: ChampTypography.mono(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: c.textPrimary,
                  ),
                  decoration: InputDecoration(
                    hintText: '0.00',
                    suffixText: row.currency.symbol,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 3,
                child: TextField(
                  controller: row.dateCtrl,
                  style: ChampTypography.mono(
                    fontSize: 11.5,
                    color: c.textSecondary,
                  ),
                  decoration: const InputDecoration(
                    hintText: 'YYYY-MM-DD',
                    isDense: true,
                    contentPadding:
                        EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),

          // Строка 3: Раздел + Подраздел
          Row(
            children: <Widget>[
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: row.category,
                  isExpanded: true,
                  dropdownColor: c.bgPrimary,
                  style: TextStyle(fontSize: 12, color: c.textPrimary),
                  decoration: const InputDecoration(
                    labelText: 'Раздел',
                    isDense: true,
                    contentPadding:
                        EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  ),
                  items: categoryOptions
                      .map(
                        (cat) => DropdownMenuItem<String>(
                          value: cat,
                          child: Text(cat, overflow: TextOverflow.ellipsis),
                        ),
                      )
                      .toList(),
                  onChanged: (v) {
                    if (v == null) return;
                    setState(() {
                      row.category = v;
                    });
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: row.subCategoryCtrl,
                  style: TextStyle(fontSize: 12, color: c.textPrimary),
                  decoration: const InputDecoration(
                    labelText: 'Подраздел',
                    hintText: 'Например: Мясо',
                    isDense: true,
                    contentPadding:
                        EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  ),
                ),
              ),
            ],
          ),

          // Быстрые чипы существующих подразделов выбранного раздела
          if (subSuggestions.isNotEmpty) ...[
            const SizedBox(height: 6),
            SizedBox(
              height: 24,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: subSuggestions.length,
                separatorBuilder: (_, __) => const SizedBox(width: 5),
                itemBuilder: (context, idx) {
                  final sub = subSuggestions[idx];
                  final isSelected = row.subCategoryCtrl.text.trim().toLowerCase() ==
                      sub.toLowerCase();
                  return InkWell(
                    onTap: () {
                      setState(() {
                        row.subCategoryCtrl.text = sub;
                      });
                    },
                    borderRadius: BorderRadius.circular(4),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: isSelected ? c.accentBg : c.bgPrimary,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(
                          color: isSelected ? c.accentBg : c.border,
                        ),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        sub,
                        style: ChampTypography.mono(
                          fontSize: 10,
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
      ),
    );
  }
}
