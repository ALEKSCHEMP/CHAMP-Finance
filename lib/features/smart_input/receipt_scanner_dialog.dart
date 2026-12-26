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

/// Тип элемента, возвращаемого тестовым/кастомным перехватчиком выбора файла.
typedef VisionPickedFileData = ({
  Uint8List bytes,
  String name,
  String? mimeType,
});

/// Результат работы диалога пакетного анализа чеков, скриншотов выписок и балансов счетов.
class ReceiptScanResult {
  const ReceiptScanResult({
    required this.transactions,
    required this.usedGeminiVision,
    required this.statusMessage,
    required this.documentKind,
    this.selectedAccountId,
    this.appliedBalanceSnapshot,
    this.appliedBalanceSnapshots = const <DetectedBalanceSnapshot>[],
  });

  final List<GeminiParsedTransaction> transactions;
  final bool usedGeminiVision;
  final String statusMessage;
  final ReceiptDocumentKind documentKind;

  /// Общий счёт списания (если все операции по одной карте или пользователь выбрал его вручную).
  final String? selectedAccountId;

  /// Первый применённый снимок баланса (сохранено для обратной совместимости).
  final DetectedBalanceSnapshot? appliedBalanceSnapshot;

  /// Все применённые снимки балансов по разным картам из пачки скриншотов.
  final List<DetectedBalanceSnapshot> appliedBalanceSnapshots;

  /// Полный список всех применённых снимков балансов (учитывает оба поля).
  List<DetectedBalanceSnapshot> get effectiveBalanceSnapshots {
    if (appliedBalanceSnapshots.isNotEmpty) return appliedBalanceSnapshots;
    if (appliedBalanceSnapshot != null) {
      return <DetectedBalanceSnapshot>[appliedBalanceSnapshot!];
    }
    return const <DetectedBalanceSnapshot>[];
  }

  bool get hasChanges =>
      transactions.isNotEmpty || effectiveBalanceSnapshots.isNotEmpty;
}

/// Статус обработки отдельного файла в пачке.
enum _PickedFileStatus {
  pending,
  processing,
  done,
  error,
}

/// Файл, выбранный пользователем для пакетного анализа CHAMP Vision.
class _PickedVisionFile {
  _PickedVisionFile({
    required this.name,
    required this.bytes,
    this.mimeType,
  });

  final String name;
  Uint8List bytes;
  final String? mimeType;
  String? normalizedMimeType;
  bool isNormalized = false;
  _PickedFileStatus status = _PickedFileStatus.pending;
  String? warning;
}

/// Редактируемая карточка обнаруженного остатка по конкретному счёту.
class _BalanceDraftEntry {
  _BalanceDraftEntry({
    required this.snapshot,
    required this.selectedAccountId,
  });

  DetectedBalanceSnapshot snapshot;
  String selectedAccountId;
  bool applied = false;
}

/// Внутренняя редактируемая строка предпросмотра распознанной позиции.
class _DraftExpenseRow {
  _DraftExpenseRow({
    required this.id,
    required this.currency,
    required this.accountId,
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
  String accountId;
  String category;
  final TextEditingController titleCtrl;
  final TextEditingController amountCtrl;
  final TextEditingController subCategoryCtrl;
  final TextEditingController dateCtrl;

  double get parsedAmount =>
      double.tryParse(amountCtrl.text.trim().replaceAll(',', '.')) ?? 0.0;

  GeminiParsedTransaction toParsedTransaction({String? overrideAccountId}) {
    final sub = subCategoryCtrl.text.trim();
    final title = titleCtrl.text.trim();
    final date = dateCtrl.text.trim();
    return GeminiParsedTransaction(
      type: TransactionType.expense,
      amount: double.parse(parsedAmount.toStringAsFixed(2)),
      currency: currency,
      accountId: overrideAccountId ?? accountId,
      category: category,
      subCategory: sub.isEmpty ? null : sub,
      description: title.isEmpty ? category : title,
      date: RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date) ? date : null,
    );
  }

  void dispose() {
    titleCtrl.dispose();
    amountCtrl.dispose();
    subCategoryCtrl.dispose();
    dateCtrl.dispose();
  }
}

/// Монохромный диалог пакетного анализа чеков, выписок и балансов (`CHAMP VISION // ЧЕКИ И ВЫПИСКИ`).
///
/// Этап 1: тихий прогрев соединения (`prewarmConnection`), мультивыбор 1..N фото (`openFiles`),
///         нормализация через HTML5 Canvas JPEG (`1200 px / q=0.82` для пачек, `1600 px / q=0.88`
///         для 1 фото), отправка чанками по 4 фото в один запрос с прогресс-баром и отменой.
/// Этап 2: лента миниатюр, кнопка «+ Добавить ещё фото», предупреждения с кнопкой
///         «Повторить нераспознанные (N)», сгруппированные по картам блоки
///         «ОБНАРУЖЕН ОСТАТОК ПО СЧЁТУ» и единый дедуплицированный список операций.
class ReceiptScannerDialog extends ConsumerStatefulWidget {
  const ReceiptScannerDialog({
    super.key,
    required this.onOpenAiSettings,
    this.initialAccountId,
    this.initialPreviewResult,
    this.imagePickerOverride,
    this.multiImagePickerOverride,
    this.interChunkDelay = const Duration(milliseconds: 450),
  });

  final VoidCallback onOpenAiSettings;
  final String? initialAccountId;

  /// Опциональный предзагруженный результат анализа (удобно для прямого предпросмотра и тестов).
  final AiParseResult? initialPreviewResult;

  /// Опциональный перехватчик выбора 1 файла (обратная совместимость тестов).
  final Future<VisionPickedFileData?> Function()? imagePickerOverride;

  /// Опциональный перехватчик мультивыбора 1..N файлов (для тестирования пачек).
  final Future<List<VisionPickedFileData>> Function()? multiImagePickerOverride;

  /// Пауза между пакетными чанками (по умолчанию `450 мс` для защиты от RPM-лимита).
  final Duration interChunkDelay;

  static Future<ReceiptScanResult?> show(
    BuildContext context, {
    required VoidCallback onOpenAiSettings,
    String? initialAccountId,
    AiParseResult? initialPreviewResult,
    Future<VisionPickedFileData?> Function()? imagePickerOverride,
    Future<List<VisionPickedFileData>> Function()? multiImagePickerOverride,
    Duration interChunkDelay = const Duration(milliseconds: 450),
  }) {
    return showDialog<ReceiptScanResult>(
      context: context,
      barrierColor: Colors.black.withOpacity(0.8),
      builder: (_) => ReceiptScannerDialog(
        onOpenAiSettings: onOpenAiSettings,
        initialAccountId: initialAccountId,
        initialPreviewResult: initialPreviewResult,
        imagePickerOverride: imagePickerOverride,
        multiImagePickerOverride: multiImagePickerOverride,
        interChunkDelay: interChunkDelay,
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
  bool _batchCancelled = false;
  int _batchCurrentIndex = 0;
  int _batchTotalCount = 0;

  bool _usedGemini = false;
  ReceiptDocumentKind _documentKind = ReceiptDocumentKind.unknown;
  String _status =
      'Выберите один или несколько чеков, скринов выписок или экранов баланса';
  Timer? _demoPhaseTimer;
  Timer? _demoFinishTimer;

  // Выбранные файлы текущей пачки (для миниатюр, счётчика и повтора нераспознанных)
  final List<_PickedVisionFile> _pickedFiles = <_PickedVisionFile>[];
  final List<String> _batchWarnings = <String>[];
  int _duplicatesRemoved = 0;

  // Данные этапа предпросмотра
  final List<_DraftExpenseRow> _draftRows = <_DraftExpenseRow>[];
  late String _selectedAccountId;
  bool _userChangedBatchAccount = false;
  int _rowSeq = 0;

  // Сгруппированные по картам снимки остатков (`Залишок` / `Баланс`)
  final List<_BalanceDraftEntry> _balanceEntries = <_BalanceDraftEntry>[];

  static const XTypeGroup _imageTypeGroup = XTypeGroup(
    label: 'Фото чеков и скриншоты банка',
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
    final defaultAccId = widget.initialAccountId ??
        (accounts.isNotEmpty ? accounts.first.id : 'mono_black');
    _selectedAccountId = defaultAccId;

    // Тихий фоновый прогрев соединения с Gemini API (DNS/TLS + кэш моделей),
    // пока пользователь выбирает скриншоты в галерее iPhone / macOS.
    unawaited(ref.read(geminiAiServiceProvider).prewarmConnection());

    final initial = widget.initialPreviewResult;
    if (initial != null && initial.hasAnyResult) {
      final initialBalances = <String, DetectedBalanceSnapshot>{
        for (final snap in initial.effectiveBalanceSnapshots)
          snap.balanceAccountId: snap,
      };
      _populatePreviewData(
        items: initial.transactions,
        usedGemini: initial.usedGemini,
        kind: initial.documentKind,
        balanceSnapshots: initialBalances,
      );
    }
  }

  @override
  void dispose() {
    _batchCancelled = true;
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

  String _resolveValidAccountId(String candidateId, List<Account> accounts) {
    if (accounts.any((a) => a.id == candidateId)) return candidateId;
    if (accounts.isNotEmpty) return accounts.first.id;
    return _selectedAccountId;
  }

  void _populatePreviewData({
    required List<GeminiParsedTransaction> items,
    required bool usedGemini,
    required ReceiptDocumentKind kind,
    required Map<String, DetectedBalanceSnapshot> balanceSnapshots,
    List<String> warnings = const <String>[],
    int duplicatesRemoved = 0,
  }) {
    _clearDraftRows();
    final accounts = ref.read(champStateProvider).accounts;
    final today = MoneyFormatter.formatIsoDate(DateTime.now());
    for (final tx in items) {
      _rowSeq++;
      _draftRows.add(
        _DraftExpenseRow(
          id: _rowSeq,
          currency: tx.currency,
          accountId: _resolveValidAccountId(tx.accountId, accounts),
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
      final candidateId = items.first.accountId;
      if (accounts.any((a) => a.id == candidateId)) {
        _selectedAccountId = candidateId;
      }
    }
    _userChangedBatchAccount = false;

    _balanceEntries.clear();
    for (final snap in balanceSnapshots.values) {
      _balanceEntries.add(
        _BalanceDraftEntry(
          snapshot: snap,
          selectedAccountId:
              _resolveValidAccountId(snap.balanceAccountId, accounts),
        ),
      );
    }

    _batchWarnings
      ..clear()
      ..addAll(warnings);
    _duplicatesRemoved = duplicatesRemoved;
    _isScanning = false;
    _usedGemini = usedGemini;
    _documentKind = kind;
  }

  Future<List<VisionPickedFileData>> _selectImagesFromPicker() async {
    if (widget.multiImagePickerOverride != null) {
      return widget.multiImagePickerOverride!();
    }
    if (widget.imagePickerOverride != null) {
      final single = await widget.imagePickerOverride!();
      return single != null
          ? <VisionPickedFileData>[single]
          : const <VisionPickedFileData>[];
    }
    final files = await openFiles(
      acceptedTypeGroups: const <XTypeGroup>[_imageTypeGroup],
    );
    final result = <VisionPickedFileData>[];
    for (final file in files) {
      final bytes = await file.readAsBytes();
      result.add((bytes: bytes, name: file.name, mimeType: file.mimeType));
    }
    return result;
  }

  void _cancelBatchProcessing() {
    if (!_isScanning) return;
    setState(() {
      _batchCancelled = true;
      _status = 'Отмена пакетного анализа...';
    });
  }

  Future<void> _pickAndScanImages({bool appendToCurrent = false}) async {
    final picked = await _selectImagesFromPicker();
    if (picked.isEmpty || !mounted) return;

    final newPickedItems = picked
        .map(
          (f) => _PickedVisionFile(
            name: f.name,
            bytes: f.bytes,
            mimeType: f.mimeType,
          ),
        )
        .toList();

    await _processVisionFiles(
      newPickedItems,
      appendToCurrent: appendToCurrent,
      addToPickedList: true,
      isRetry: false,
    );
  }

  /// Повторно отправляет в Gemini Vision только файлы из текущей пачки, завершившиеся с ошибкой,
  /// используя уже сохранённые нормализованные байты без повторного открытия галереи.
  Future<void> _retryFailedFiles() async {
    if (_isScanning) return;
    final failedItems = _pickedFiles
        .where((f) => f.status == _PickedFileStatus.error)
        .toList();
    if (failedItems.isEmpty || !mounted) return;

    await _processVisionFiles(
      failedItems,
      appendToCurrent: true,
      addToPickedList: false,
      isRetry: true,
    );
  }

  List<String> _buildCurrentFileWarnings({String? cancelNote}) {
    final result = <String>[];
    for (final file in _pickedFiles) {
      if (file.status != _PickedFileStatus.error) continue;
      final reason = (file.warning ?? '').trim();
      result.add(
        reason.isNotEmpty
            ? '«${file.name}»: $reason'
            : '«${file.name}»: не удалось распознать операции или баланс',
      );
    }
    if (cancelNote != null && cancelNote.isNotEmpty) {
      result.add(cancelNote);
    }
    return result;
  }

  Future<void> _processVisionFiles(
    List<_PickedVisionFile> targetItems, {
    required bool appendToCurrent,
    required bool addToPickedList,
    required bool isRetry,
  }) async {
    if (targetItems.isEmpty || !mounted) return;

    // Снимаем текущие отредактированные данные, если докидываем фото или повторяем упавшие файлы.
    final existingTransactions = appendToCurrent
        ? _draftRows
            .where((r) => r.parsedAmount > 0)
            .map((r) => r.toParsedTransaction())
            .toList()
        : const <GeminiParsedTransaction>[];
    final existingBalances = appendToCurrent
        ? <String, DetectedBalanceSnapshot>{
            for (final entry in _balanceEntries)
              entry.selectedAccountId: entry.snapshot,
          }
        : const <String, DetectedBalanceSnapshot>{};
    final priorAppliedAccountIds = appendToCurrent
        ? _balanceEntries
            .where((e) => e.applied)
            .map((e) => e.selectedAccountId)
            .toSet()
        : <String>{};
    final priorDuplicates = appendToCurrent ? _duplicatesRemoved : 0;

    final isMultiBatch = targetItems.length > 1;
    final normMaxSide = isMultiBatch ? 1200 : 1600;
    final normQuality = isMultiBatch ? 0.82 : 0.88;
    const chunkSize = GeminiAiService.maxVisionBatchChunkSize;

    setState(() {
      if (!appendToCurrent) {
        _pickedFiles.clear();
        _clearDraftRows();
        _balanceEntries.clear();
        _batchWarnings.clear();
        _duplicatesRemoved = 0;
      }
      if (addToPickedList) {
        _pickedFiles.addAll(targetItems);
      }
      for (final item in targetItems) {
        item.status = _PickedFileStatus.pending;
        item.warning = null;
      }
      _selectedBytes = targetItems.first.bytes;
      _selectedFileName = targetItems.first.name;
      _isScanning = true;
      _batchCancelled = false;
      _batchCurrentIndex = 0;
      _batchTotalCount = targetItems.length;
      _status = isMultiBatch
          ? 'Оптимизация скриншотов (1–${targetItems.length})...'
          : 'Оптимизация изображения (JPEG ≤ 1600 px)...';
    });
    _scanController.repeat(reverse: true);

    final appState = ref.read(champStateProvider);
    final gemini = ref.read(geminiAiServiceProvider);
    final normalizer = ref.read(imageNormalizerBridgeProvider);
    final outcomes = <VisionBatchFileOutcome>[];
    var processedCount = 0;

    // 1. Нормализуем те файлы, которые ещё не были приведены к компактному JPEG.
    for (var i = 0; i < targetItems.length; i++) {
      if (_batchCancelled || !mounted) break;
      final item = targetItems[i];
      if (item.isNormalized && item.normalizedMimeType != null) continue;

      final rawMimeType = _detectMimeType(item.name, item.mimeType);
      setState(() {
        item.status = _PickedFileStatus.processing;
        _selectedBytes = item.bytes;
        _selectedFileName = item.name;
        if (isMultiBatch) {
          _status =
              'Оптимизация скриншота ${i + 1} из ${targetItems.length} (JPEG ≤ 1200 px)...';
        }
      });

      final normalized = await normalizer.normalizeToJpeg(
        item.bytes,
        rawMimeType,
        maxSide: normMaxSide,
        quality: normQuality,
      );
      if (_batchCancelled || !mounted) break;

      item.bytes = normalized.bytes;
      item.normalizedMimeType = normalized.mimeType;
      item.isNormalized = true;
      setState(() {
        _selectedBytes = normalized.bytes;
      });
    }

    // 2. Отправляем в Gemini Vision:
    //    - 1 файл -> прямой `analyzeReceiptOrStatement`
    //    - > 1 файла -> чанками по 4 изображения (`analyzeReceiptImagesChunk`) с паузой 450 мс между чанками.
    if (!_batchCancelled && mounted) {
      if (!isMultiBatch) {
        final item = targetItems.first;
        setState(() {
          item.status = _PickedFileStatus.processing;
          _batchCurrentIndex = 1;
          _selectedBytes = item.bytes;
          _selectedFileName = item.name;
          _status = isRetry
              ? 'Повторный анализ скриншота...'
              : 'Gemini 3.8 Flash анализирует чек, выписку и остаток счёта...';
        });

        final result = await gemini.analyzeReceiptOrStatement(
          item.bytes,
          item.normalizedMimeType ?? _detectMimeType(item.name, item.mimeType),
          appState.accounts,
          categoryTree: appState.expenseCategories,
        );
        if (!mounted) return;

        processedCount = 1;
        outcomes.add(
          VisionBatchFileOutcome(fileName: item.name, result: result),
        );
        setState(() {
          if (result.hasAnyResult) {
            item.status = _PickedFileStatus.done;
            item.warning = null;
          } else {
            item.status = _PickedFileStatus.error;
            item.warning = result.fallbackReason;
          }
        });
      } else {
        for (var start = 0; start < targetItems.length; start += chunkSize) {
          if (_batchCancelled || !mounted) break;

          // Пауза между чанками (450 мс), чтобы не срабатывал лимит RPM в Google AI Studio.
          if (start > 0 && widget.interChunkDelay > Duration.zero) {
            await Future<void>.delayed(widget.interChunkDelay);
            if (_batchCancelled || !mounted) break;
          }

          final end = (start + chunkSize < targetItems.length)
              ? start + chunkSize
              : targetItems.length;
          final chunkItems = targetItems.sublist(start, end);
          final startNum = start + 1;
          final endNum = end;

          setState(() {
            for (final item in chunkItems) {
              item.status = _PickedFileStatus.processing;
            }
            _batchCurrentIndex = endNum;
            _selectedBytes = chunkItems.first.bytes;
            _selectedFileName = chunkItems.first.name;
            final prefix = isRetry ? 'Повтор: анализирую' : 'Анализирую';
            _status = startNum == endNum
                ? '$prefix скриншот $startNum из ${targetItems.length}...'
                : '$prefix скриншоты $startNum–$endNum из ${targetItems.length}...';
          });

          final chunkImages = chunkItems
              .map<VisionChunkImage>(
                (item) => (
                  fileName: item.name,
                  bytes: item.bytes,
                  mimeType: item.normalizedMimeType ??
                      _detectMimeType(item.name, item.mimeType),
                ),
              )
              .toList();

          final result = await gemini.analyzeReceiptImagesChunk(
            chunkImages,
            appState.accounts,
            categoryTree: appState.expenseCategories,
          );
          if (!mounted) return;

          processedCount = end;
          final chunkLabel = chunkItems.length == 1
              ? chunkItems.first.name
              : chunkItems.map((f) => f.name).join(', ');
          outcomes.add(
            VisionBatchFileOutcome(fileName: chunkLabel, result: result),
          );

          setState(() {
            for (final item in chunkItems) {
              if (result.hasAnyResult) {
                item.status = _PickedFileStatus.done;
                item.warning = null;
              } else {
                item.status = _PickedFileStatus.error;
                item.warning = result.fallbackReason;
              }
            }
          });
        }
      }
    }

    if (!mounted) return;
    _scanController.stop();

    final merged = GeminiAiService.mergeBatchResults(
      outcomes,
      existingTransactions: existingTransactions,
      existingBalances: existingBalances,
    );

    final cancelNote = (_batchCancelled && processedCount < targetItems.length)
        ? 'Обработка остановлена: обработано $processedCount из ${targetItems.length}'
        : null;
    final allWarnings = _buildCurrentFileWarnings(cancelNote: cancelNote);

    if (merged.hasAnyResult) {
      setState(() {
        _populatePreviewData(
          items: merged.transactions,
          usedGemini: merged.usedGemini || _usedGemini,
          kind: merged.documentKind == ReceiptDocumentKind.unknown
              ? _documentKind
              : merged.documentKind,
          balanceSnapshots: merged.balanceSnapshotsByAccount,
          warnings: allWarnings,
          duplicatesRemoved: priorDuplicates + merged.duplicatesRemoved,
        );
        // Восстанавливаем статус уже применённых балансов, если остаток по карте не изменился.
        for (final entry in _balanceEntries) {
          final prevSnap = existingBalances[entry.selectedAccountId];
          if (priorAppliedAccountIds.contains(entry.selectedAccountId) &&
              prevSnap != null &&
              prevSnap.detectedBalance == entry.snapshot.detectedBalance) {
            entry.applied = true;
          }
        }
      });
      return;
    }

    // Если не удалось распознать ни одного файла — остаёмся на шаге загрузки и показываем точную ошибку.
    final singleFallbackReason =
        outcomes.length == 1 ? outcomes.first.result.fallbackReason : null;
    setState(() {
      _isScanning = false;
      _batchWarnings
        ..clear()
        ..addAll(allWarnings);
      _status = _batchCancelled
          ? 'Пакетная обработка отменена.'
          : (singleFallbackReason ??
              (allWarnings.isNotEmpty
                  ? allWarnings.first
                  : 'Не удалось распознать позиции или остаток. Попробуйте более четкие фото или демо-режим.'));
    });
  }

  void _runDemoScan({required bool isStatement}) {
    final today = MoneyFormatter.formatIsoDate(DateTime.now());
    final yesterday = MoneyFormatter.formatIsoDate(
      DateTime.now().subtract(const Duration(days: 1)),
    );

    setState(() {
      _pickedFiles.clear();
      _batchWarnings.clear();
      _duplicatesRemoved = 0;
      _selectedBytes = null;
      _selectedFileName = isStatement
          ? 'monobank_statement_demo.png'
          : 'silpo_receipt_demo.jpg';
      _isScanning = true;
      _batchCurrentIndex = 1;
      _batchTotalCount = 1;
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

      setState(() {
        _populatePreviewData(
          items: demoItems,
          usedGemini: false,
          kind: isStatement
              ? ReceiptDocumentKind.bankStatement
              : ReceiptDocumentKind.receipt,
          balanceSnapshots: const <String, DetectedBalanceSnapshot>{},
        );
      });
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
      _balanceEntries.clear();
      _pickedFiles.clear();
      _batchWarnings.clear();
      _duplicatesRemoved = 0;
      _selectedBytes = null;
      _selectedFileName = null;
      _documentKind = ReceiptDocumentKind.unknown;
      _status =
          'Выберите один или несколько чеков, скринов выписок или экранов баланса';
    });
  }

  /// Применяет найденный остаток по конкретной карте из пачки.
  void _applySingleBalanceEntry(_BalanceDraftEntry entry) {
    final updated = ref.read(champStateProvider.notifier).setAccountBalance(
          accountId: entry.selectedAccountId,
          balance: entry.snapshot.detectedBalance,
        );
    if (updated == null) return;

    final appliedSnap = DetectedBalanceSnapshot(
      detectedBalance: updated.balance,
      balanceCurrency: updated.currency,
      balanceAccountId: updated.id,
    );
    entry.snapshot = appliedSnap;
    entry.applied = true;

    // Если на скриншотах только 1 остаток и 0 транзакций — закрываем диалог в один клик.
    if (_draftRows.isEmpty && _balanceEntries.every((e) => e.applied)) {
      final appliedList = _balanceEntries
          .where((e) => e.applied)
          .map((e) => e.snapshot)
          .toList();
      Navigator.of(context).pop(
        ReceiptScanResult(
          transactions: const <GeminiParsedTransaction>[],
          usedGeminiVision: _usedGemini,
          documentKind: _documentKind,
          selectedAccountId: updated.id,
          appliedBalanceSnapshot: appliedList.first,
          appliedBalanceSnapshots: appliedList,
          statusMessage: appliedList.length == 1
              ? 'Баланс «${updated.name}» обновлён: ${MoneyFormatter.format(updated.balance, updated.currency)}'
              : 'Обновлено балансов счетов: ${appliedList.length}',
        ),
      );
      return;
    }

    setState(() {});
  }

  /// Применяет все ещё не применённые балансы счетов одним нажатием (когда транзакций нет).
  void _applyAllBalancesOnly() {
    final notifier = ref.read(champStateProvider.notifier);
    final appliedList = <DetectedBalanceSnapshot>[];

    for (final entry in _balanceEntries) {
      if (!entry.applied) {
        final updated = notifier.setAccountBalance(
          accountId: entry.selectedAccountId,
          balance: entry.snapshot.detectedBalance,
        );
        if (updated != null) {
          entry.snapshot = DetectedBalanceSnapshot(
            detectedBalance: updated.balance,
            balanceCurrency: updated.currency,
            balanceAccountId: updated.id,
          );
          entry.applied = true;
        }
      }
      if (entry.applied) {
        appliedList.add(entry.snapshot);
      }
    }

    if (appliedList.isEmpty) return;

    Navigator.of(context).pop(
      ReceiptScanResult(
        transactions: const <GeminiParsedTransaction>[],
        usedGeminiVision: _usedGemini,
        documentKind: _documentKind,
        selectedAccountId: appliedList.first.balanceAccountId,
        appliedBalanceSnapshot: appliedList.first,
        appliedBalanceSnapshots: appliedList,
        statusMessage: appliedList.length == 1
            ? 'Баланс обновлён: ${MoneyFormatter.format(appliedList.first.detectedBalance, appliedList.first.balanceCurrency)}'
            : 'Обновлено балансов счетов: ${appliedList.length}',
      ),
    );
  }

  void _closeWithAppliedBalancesOnly() {
    final appliedList = _balanceEntries
        .where((e) => e.applied)
        .map((e) => e.snapshot)
        .toList();
    if (appliedList.isEmpty) {
      Navigator.of(context).pop();
      return;
    }
    final first = appliedList.first;
    final acc = ref.read(champStateProvider).accountById(first.balanceAccountId);
    final accName = acc?.name ?? first.balanceAccountId;
    Navigator.of(context).pop(
      ReceiptScanResult(
        transactions: const <GeminiParsedTransaction>[],
        usedGeminiVision: _usedGemini,
        documentKind: _documentKind,
        selectedAccountId: first.balanceAccountId,
        appliedBalanceSnapshot: first,
        appliedBalanceSnapshots: appliedList,
        statusMessage: appliedList.length == 1
            ? 'Баланс «$accName» обновлён: ${MoneyFormatter.format(first.detectedBalance, first.balanceCurrency)}'
            : 'Обновлено балансов счетов: ${appliedList.length}',
      ),
    );
  }

  void _confirmAddAll({bool alsoApplyBalances = false}) {
    final uniqueRowAccounts = _draftRows.map((r) => r.accountId).toSet();
    final forceSingleAccount = _userChangedBatchAccount ||
        widget.initialAccountId != null ||
        uniqueRowAccounts.length <= 1;

    final resultItems = <GeminiParsedTransaction>[];
    for (final row in _draftRows) {
      if (row.parsedAmount <= 0) continue;
      resultItems.add(
        row.toParsedTransaction(
          overrideAccountId: forceSingleAccount ? _selectedAccountId : null,
        ),
      );
    }

    if (resultItems.isEmpty) return;

    final appState = ref.read(champStateProvider);
    final appliedBalances = <DetectedBalanceSnapshot>[];
    for (final entry in _balanceEntries) {
      if (alsoApplyBalances || entry.applied) {
        final acc = appState.accountById(entry.selectedAccountId);
        appliedBalances.add(
          DetectedBalanceSnapshot(
            detectedBalance: entry.snapshot.detectedBalance,
            balanceCurrency: acc?.currency ?? entry.snapshot.balanceCurrency,
            balanceAccountId: entry.selectedAccountId,
          ),
        );
      }
    }

    Navigator.of(context).pop(
      ReceiptScanResult(
        transactions: resultItems,
        usedGeminiVision: _usedGemini,
        documentKind: _documentKind,
        selectedAccountId: forceSingleAccount ? _selectedAccountId : null,
        appliedBalanceSnapshot:
            appliedBalances.isNotEmpty ? appliedBalances.first : null,
        appliedBalanceSnapshots: appliedBalances,
        statusMessage: appliedBalances.isNotEmpty
            ? 'Добавлено расходов (${resultItems.length}) и обновлено балансов (${appliedBalances.length})'
            : 'Добавлено расходов (${resultItems.length}) из «${_documentKind.label}»',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    final hasKey = ref.watch(geminiApiKeyProvider).isNotEmpty;
    final isCloudConnected = ref.watch(vaultSyncStateProvider).isConnected;
    final isPreview =
        !_isScanning && (_draftRows.isNotEmpty || _balanceEntries.isNotEmpty);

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
              : _buildUploadStep(context, c, hasKey, isCloudConnected),
        ),
      ),
    );
  }

  /// Горизонтальная монохромная лента миниатюр выбранных файлов со счётчиком.
  Widget _buildThumbnailsStrip(ChampColors c) {
    if (_pickedFiles.isEmpty) return const SizedBox.shrink();

    return Column(
      key: const ValueKey<String>('vision_thumbnails_strip'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                'Выбрано файлов: ${_pickedFiles.length}',
                style: ChampTypography.mono(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  color: c.textSecondary,
                ),
              ),
            ),
            if (_duplicatesRemoved > 0)
              Text(
                'Убрано дублей: $_duplicatesRemoved',
                style: ChampTypography.mono(
                  fontSize: 10,
                  color: c.textSecondary,
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: 54,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: _pickedFiles.length,
            separatorBuilder: (_, __) => const SizedBox(width: 6),
            itemBuilder: (context, idx) {
              final item = _pickedFiles[idx];
              final isActive = item.status == _PickedFileStatus.processing;
              final isError = item.status == _PickedFileStatus.error;
              final isDone = item.status == _PickedFileStatus.done;

              return Container(
                width: 54,
                height: 54,
                clipBehavior: Clip.hardEdge,
                decoration: BoxDecoration(
                  color: c.bgSecondary,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: isActive ? c.textPrimary : c.border,
                    width: isActive ? 1.5 : 1,
                  ),
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: <Widget>[
                    ColorFiltered(
                      colorFilter: const ColorFilter.matrix(<double>[
                        0.2126, 0.7152, 0.0722, 0, 0,
                        0.2126, 0.7152, 0.0722, 0, 0,
                        0.2126, 0.7152, 0.0722, 0, 0,
                        0, 0, 0, 1, 0,
                      ]),
                      child: Image.memory(
                        item.bytes,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => Center(
                          child: Text(
                            '${idx + 1}',
                            style: ChampTypography.mono(
                              fontSize: 11,
                              color: c.textSecondary,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      right: 3,
                      bottom: 3,
                      child: Container(
                        width: 16,
                        height: 16,
                        decoration: BoxDecoration(
                          color: c.bgPrimary.withOpacity(0.88),
                          shape: BoxShape.circle,
                          border: Border.all(color: c.border, width: 0.8),
                        ),
                        alignment: Alignment.center,
                        child: isDone
                            ? Icon(
                                Icons.check_rounded,
                                size: 11,
                                color: c.textPrimary,
                              )
                            : isError
                                ? Icon(
                                    Icons.priority_high_rounded,
                                    size: 11,
                                    color: c.textPrimary,
                                  )
                                : Text(
                                    '${idx + 1}',
                                    style: ChampTypography.mono(
                                      fontSize: 8.5,
                                      color: c.textSecondary,
                                    ),
                                  ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildUploadStep(
    BuildContext context,
    ChampColors c,
    bool hasKey,
    bool isCloudConnected,
  ) {
    final hasAiAccess = hasKey || isCloudConnected;
    final badgeLabel = hasKey
        ? 'GEMINI VISION'
        : isCloudConnected
            ? 'CLOUD VISION'
            : 'DEMO OCR';
    final progressValue = (_isScanning && _batchTotalCount > 0)
        ? (_batchCurrentIndex / _batchTotalCount).clamp(0.05, 1.0)
        : null;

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
                label: badgeLabel,
                inverted: hasAiAccess,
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
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(
                            Icons.document_scanner_outlined,
                            size: 26,
                            color: c.textSecondary,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'ЧЕК  •  ВЫПИСКА  •  БАЛАНС',
                            textAlign: TextAlign.center,
                            style: ChampTypography.mono(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: c.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            'Можно выбрать сразу несколько фото и скриншотов выписок — ИИ объединит расходы и остатки по счетам.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 11.5,
                              height: 1.35,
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

          if (_pickedFiles.isNotEmpty) ...[
            const SizedBox(height: 10),
            _buildThumbnailsStrip(c),
          ],

          const SizedBox(height: 12),

          Text(
            _status,
            key: const ValueKey<String>('vision_status_text'),
            textAlign: TextAlign.center,
            style: ChampTypography.mono(
              fontSize: 11,
              color: c.textSecondary,
            ),
          ),

          if (_isScanning) ...[
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                key: const ValueKey<String>('vision_batch_progress_bar'),
                value: progressValue,
                minHeight: 3,
                backgroundColor: c.border,
                valueColor: AlwaysStoppedAnimation<Color>(c.textPrimary),
              ),
            ),
            const SizedBox(height: 10),
            ChampOutlineButton(
              key: const ValueKey<String>('vision_cancel_batch_button'),
              onPressed: _cancelBatchProcessing,
              minHeight: 38,
              child: Text(
                'Отменить обработку',
                style: ChampTypography.mono(
                  fontSize: 11,
                  color: c.textPrimary,
                ),
              ),
            ),
          ] else ...[
            if (_batchWarnings.isNotEmpty) ...[
              const SizedBox(height: 12),
              _buildWarningsBox(c),
            ],
            const SizedBox(height: 16),
            ChampPrimaryButton(
              onPressed: () => _pickAndScanImages(appendToCurrent: false),
              minHeight: 44,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  const Icon(Icons.photo_library_outlined, size: 16),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      'Загрузить чеки / скрины выписок',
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
                    onPressed: () => _runDemoScan(isStatement: false),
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
                    onPressed: () => _runDemoScan(isStatement: true),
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
            if (!hasAiAccess) ...[
              const SizedBox(height: 8),
              ChampOutlineButton(
                onPressed: () {
                  Navigator.of(context).pop();
                  widget.onOpenAiSettings();
                },
                minHeight: 38,
                child: Text(
                  'Войти в облако или указать ключ Gemini',
                  style: ChampTypography.mono(
                    fontSize: 11,
                    color: c.textSecondary,
                  ),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  /// Монохромная карточка «ОБНАРУЖЕН ОСТАТОК ПО СЧЁТУ» с селектором кошелька и кнопкой обновления.
  Widget _buildBalanceSnapshotCard(
    ChampColors c,
    ChampAppState appState,
    _BalanceDraftEntry entry, {
    required bool isPrimarySingle,
  }) {
    final snapshot = entry.snapshot;
    final validBalanceAccountId =
        _resolveValidAccountId(entry.selectedAccountId, appState.accounts);

    return Container(
      key: isPrimarySingle
          ? const ValueKey<String>('vision_balance_snapshot_card')
          : ValueKey<String>(
              'vision_balance_snapshot_card_${entry.selectedAccountId}',
            ),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.bgSecondary,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: entry.applied ? c.border : c.textPrimary,
          width: 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  'ОБНАРУЖЕН ОСТАТОК ПО СЧЁТУ',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: ChampTypography.mono(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: c.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              ChampBadge(
                label: entry.applied
                    ? 'ОБНОВЛЕНО ✓'
                    : snapshot.balanceCurrency.code,
                inverted: entry.applied,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            MoneyFormatter.format(
              snapshot.detectedBalance,
              snapshot.balanceCurrency,
            ),
            key: isPrimarySingle
                ? const ValueKey<String>('vision_detected_balance_amount')
                : ValueKey<String>(
                    'vision_detected_balance_amount_${entry.selectedAccountId}',
                  ),
            style: ChampTypography.mono(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              color: c.textPrimary,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            'КОШЕЛЁК ДЛЯ ОБНОВЛЕНИЯ',
            style: ChampTypography.mono(fontSize: 9.5, color: c.textSecondary),
          ),
          const SizedBox(height: 6),
          DropdownButtonFormField<String>(
            key: isPrimarySingle
                ? const ValueKey<String>('vision_balance_account_dropdown')
                : ValueKey<String>(
                    'vision_balance_account_dropdown_${entry.selectedAccountId}',
                  ),
            value: validBalanceAccountId,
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
            onChanged: entry.applied
                ? null
                : (v) {
                    if (v != null) {
                      setState(() => entry.selectedAccountId = v);
                    }
                  },
          ),
          const SizedBox(height: 10),
          if (entry.applied)
            Row(
              children: <Widget>[
                Icon(Icons.check_circle_outline, size: 15, color: c.textPrimary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Баланс кошелька обновлён и сохранён',
                    style: ChampTypography.mono(
                      fontSize: 11,
                      color: c.textSecondary,
                    ),
                  ),
                ),
              ],
            )
          else
            ChampPrimaryButton(
              key: isPrimarySingle
                  ? const ValueKey<String>('vision_apply_balance_button')
                  : ValueKey<String>(
                      'vision_apply_balance_button_${entry.selectedAccountId}',
                    ),
              onPressed: () => _applySingleBalanceEntry(entry),
              minHeight: 42,
              child: Text(
                'Обновить баланс счёта',
                style: ChampTypography.mono(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: c.accentText,
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// Монохромная плашка предупреждений по проблемным файлам пачки с кнопкой повтора.
  Widget _buildWarningsBox(ChampColors c) {
    if (_batchWarnings.isEmpty) return const SizedBox.shrink();
    final failedCount = _pickedFiles
        .where((f) => f.status == _PickedFileStatus.error)
        .length;

    return Container(
      key: const ValueKey<String>('vision_batch_warnings_box'),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: c.bgSecondary,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: c.borderStrong),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.info_outline_rounded, size: 14, color: c.textPrimary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'ПРЕДУПРЕЖДЕНИЯ ПО ПАЧКЕ (${_batchWarnings.length})',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: ChampTypography.mono(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: c.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          for (final w in _batchWarnings)
            Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Text(
                '• $w',
                style: ChampTypography.mono(
                  fontSize: 10.5,
                  color: c.textSecondary,
                ),
              ),
            ),
          if (failedCount > 0) ...[
            const SizedBox(height: 8),
            ChampOutlineButton(
              key: const ValueKey<String>('vision_retry_failed_button'),
              onPressed: _isScanning ? null : _retryFailedFiles,
              minHeight: 38,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  Icon(Icons.refresh_rounded, size: 15, color: c.textPrimary),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      'Повторить нераспознанные ($failedCount)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: ChampTypography.mono(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: c.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  String _previewBadgeLabel() {
    switch (_documentKind) {
      case ReceiptDocumentKind.bankStatement:
        return 'ВЫПИСКА';
      case ReceiptDocumentKind.balanceScreen:
        return 'БАЛАНС';
      case ReceiptDocumentKind.receipt:
      case ReceiptDocumentKind.unknown:
        return _balanceEntries.isNotEmpty && _draftRows.isEmpty
            ? 'БАЛАНС'
            : 'ЧЕК';
    }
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
    final hasTransactions = _draftRows.isNotEmpty;
    final pendingBalancesCount =
        _balanceEntries.where((e) => !e.applied).length;
    final anyBalanceApplied = _balanceEntries.any((e) => e.applied);
    final canApplyBoth = pendingBalancesCount > 0 && validCount > 0;
    final multiAccountRows =
        !_userChangedBatchAccount &&
        widget.initialAccountId == null &&
        _draftRows.map((r) => r.accountId).toSet().length > 1;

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
                    hasTransactions
                        ? 'ПРЕДПРОСМОТР РАСХОДОВ (${_draftRows.length})'
                        : (_balanceEntries.length > 1
                            ? 'БАЛАНСЫ ПО СКРИНШОТАМ (${_balanceEntries.length})'
                            : 'БАЛАНС ПО СКРИНШОТУ'),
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
                        label: _previewBadgeLabel(),
                        inverted: true,
                      ),
                      const SizedBox(width: 6),
                      if (hasTransactions && selectedAcc != null)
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
                        )
                      else if (_balanceEntries.isNotEmpty)
                        Expanded(
                          child: Text(
                            'Без ложных списаний',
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
              onPressed: anyBalanceApplied
                  ? _closeWithAppliedBalancesOnly
                  : () => Navigator.of(context).pop(),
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
        const SizedBox(height: 10),

        // Кнопка «+ Добавить ещё фото» к текущей пачке
        ChampOutlineButton(
          key: const ValueKey<String>('vision_add_more_photos_button'),
          onPressed: () => _pickAndScanImages(appendToCurrent: true),
          minHeight: 36,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Icon(Icons.add_photo_alternate_outlined,
                  size: 15, color: c.textPrimary),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  '+ Добавить ещё фото',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: ChampTypography.mono(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: c.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // Прокручиваемое содержимое предпросмотра (миниатюры + предупреждения + балансы + операции)
        Flexible(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                if (_pickedFiles.isNotEmpty) ...[
                  _buildThumbnailsStrip(c),
                  const SizedBox(height: 12),
                ],
                if (_batchWarnings.isNotEmpty) ...[
                  _buildWarningsBox(c),
                  const SizedBox(height: 12),
                ],
                if (_balanceEntries.isNotEmpty) ...[
                  for (var i = 0; i < _balanceEntries.length; i++) ...[
                    if (i > 0) const SizedBox(height: 10),
                    _buildBalanceSnapshotCard(
                      c,
                      appState,
                      _balanceEntries[i],
                      isPrimarySingle: i == 0,
                    ),
                  ],
                  if (hasTransactions) const SizedBox(height: 14),
                ],
                if (hasTransactions) ...[
                  // Выбор счёта списания
                  Text(
                    multiAccountRows
                        ? 'СЧЕТА СПИСАНИЯ (ОПРЕДЕЛЕНЫ АВТО ПО КАЖДОЙ КАРТЕ)'
                        : 'СЧЁТ СПИСАНИЯ',
                    style: ChampTypography.mono(
                      fontSize: 10,
                      color: c.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  DropdownButtonFormField<String>(
                    value: _resolveValidAccountId(
                      _selectedAccountId,
                      appState.accounts,
                    ),
                    isExpanded: true,
                    dropdownColor: c.bgPrimary,
                    style: ChampTypography.mono(
                      fontSize: 12,
                      color: c.textPrimary,
                    ),
                    decoration: const InputDecoration(
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 9,
                      ),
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
                      if (v != null) {
                        setState(() {
                          _selectedAccountId = v;
                          _userChangedBatchAccount = true;
                        });
                      }
                    },
                  ),
                  const SizedBox(height: 12),
                  for (var i = 0; i < _draftRows.length; i++) ...[
                    if (i > 0) const SizedBox(height: 10),
                    _buildDraftRowCard(c, appState, _draftRows[i]),
                  ],
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),

        // Нижняя панель действий
        if (canApplyBoth) ...[
          ChampPrimaryButton(
            key: const ValueKey<String>('vision_apply_both_button'),
            onPressed: () => _confirmAddAll(alsoApplyBalances: true),
            minHeight: 42,
            child: Text(
              pendingBalancesCount == 1
                  ? 'Обновить баланс + добавить ($validCount)'
                  : 'Обновить балансы ($pendingBalancesCount) + добавить ($validCount)',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: ChampTypography.mono(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: c.accentText,
              ),
            ),
          ),
          const SizedBox(height: 8),
        ] else if (!hasTransactions && pendingBalancesCount > 1) ...[
          ChampPrimaryButton(
            key: const ValueKey<String>('vision_apply_all_balances_button'),
            onPressed: _applyAllBalancesOnly,
            minHeight: 42,
            child: Text(
              'Обновить все балансы ($pendingBalancesCount)',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: ChampTypography.mono(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: c.accentText,
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
        Row(
          children: <Widget>[
            ChampOutlineButton(
              onPressed: anyBalanceApplied
                  ? _closeWithAppliedBalancesOnly
                  : _resetToPicker,
              minHeight: 42,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Text(
                anyBalanceApplied ? 'Готово' : 'Назад',
                style: ChampTypography.mono(
                  fontSize: 11.5,
                  color: c.textPrimary,
                ),
              ),
            ),
            if (hasTransactions) ...[
              const SizedBox(width: 8),
              Expanded(
                child: canApplyBoth
                    ? ChampOutlineButton(
                        onPressed: validCount > 0 ? _confirmAddAll : null,
                        minHeight: 42,
                        child: Text(
                          'Только операции ($validCount)',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: ChampTypography.mono(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: c.textPrimary,
                          ),
                        ),
                      )
                    : ChampPrimaryButton(
                        onPressed: validCount > 0 ? _confirmAddAll : null,
                        minHeight: 42,
                        child: Text(
                          'Добавить все ($validCount)',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: ChampTypography.mono(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: c.accentText,
                          ),
                        ),
                      ),
              ),
            ],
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
                  final isSelected =
                      row.subCategoryCtrl.text.trim().toLowerCase() ==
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
