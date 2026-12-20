import 'dart:async';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/material.dart';

import '../../core/theme/champ_theme.dart';
import '../../core/theme/champ_widgets.dart';
import '../../models/models.dart';
import '../../services/champ_state_provider.dart';
import '../../services/gemini_ai_service.dart';

/// Результат работы диалога сканера чеков (реальный OCR через Gemini Vision или демо-чек).
class ReceiptScanResult {
  const ReceiptScanResult({
    required this.transactions,
    required this.usedGeminiVision,
    required this.statusMessage,
  });

  final List<GeminiParsedTransaction> transactions;
  final bool usedGeminiVision;
  final String statusMessage;
}

/// Монохромный диалог сканера чеков (`CHAMP VISION // OCR ЧЕКА`).
/// Позволяет выбрать реальное фото чека для распознавания в Gemini 2.5 Flash Vision
/// или запустить демонстрационный тестовый чек с сохранением анимации сканирования.
class ReceiptScannerDialog extends ConsumerStatefulWidget {
  const ReceiptScannerDialog({
    super.key,
    required this.onOpenAiSettings,
  });

  final VoidCallback onOpenAiSettings;

  static Future<ReceiptScanResult?> show(
    BuildContext context, {
    required VoidCallback onOpenAiSettings,
  }) {
    return showDialog<ReceiptScanResult>(
      context: context,
      barrierColor: Colors.black.withOpacity(0.8),
      builder: (_) => ReceiptScannerDialog(
        onOpenAiSettings: onOpenAiSettings,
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
  String _status = 'Выберите изображение чека или запустите тестовый скан';
  Timer? _demoPhaseTimer;
  Timer? _demoFinishTimer;

  static const XTypeGroup _imageTypeGroup = XTypeGroup(
    label: 'Изображения чеков',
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
  }

  @override
  void dispose() {
    _demoPhaseTimer?.cancel();
    _demoFinishTimer?.cancel();
    _scanController.dispose();
    super.dispose();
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
      _status = 'Отправка изображения в Gemini 2.5 Flash Vision...';
    });
    _scanController.repeat(reverse: true);

    final accounts = ref.read(champStateProvider).accounts;
    final gemini = ref.read(geminiAiServiceProvider);
    final result = await gemini.parseReceiptImage(bytes, mimeType, accounts);

    if (!mounted) return;
    _scanController.stop();

    if (result.isNotEmpty) {
      Navigator.of(context).pop(
        ReceiptScanResult(
          transactions: result.transactions,
          usedGeminiVision: result.usedGemini,
          statusMessage: 'Чек распознан через Gemini Vision',
        ),
      );
      return;
    }

    setState(() {
      _isScanning = false;
      _status = result.fallbackReason ??
          'Не удалось распознать чек. Попробуйте более четкое фото или тестовый скан.';
    });
  }

  void _runDemoScan() {
    setState(() {
      _selectedBytes = null;
      _selectedFileName = 'silpo_receipt_demo.txt';
      _isScanning = true;
      _status = 'Сканирование QR и позиций фискального чека...';
    });
    _scanController.repeat(reverse: true);

    _demoPhaseTimer?.cancel();
    _demoFinishTimer?.cancel();

    _demoPhaseTimer = Timer(const Duration(milliseconds: 900), () {
      if (!mounted) return;
      setState(() {
        _status = 'Чек распознан: Сільпо — 276.50 UAH';
      });
    });

    _demoFinishTimer = Timer(const Duration(milliseconds: 1750), () {
      if (!mounted) return;
      _scanController.stop();
      Navigator.of(context).pop(
        const ReceiptScanResult(
          transactions: <GeminiParsedTransaction>[
            GeminiParsedTransaction(
              type: TransactionType.expense,
              amount: 276.50,
              currency: ChampCurrency.uah,
              accountId: 'mono_black',
              category: 'Продукты',
              description: 'Скан чека: Сільпо (Кофе, сыр, хлеб)',
            ),
          ],
          usedGeminiVision: false,
          statusMessage: 'Тестовый чек Сільпо (276,50 ₴) добавлен на Monobank Black',
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    final hasKey = ref.watch(geminiApiKeyProvider).isNotEmpty;

    return Dialog(
      backgroundColor: c.bgPrimary,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: c.border),
      ),
      insetPadding: const EdgeInsets.all(20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  Expanded(
                    child: Text(
                      'CHAMP VISION // OCR ЧЕКА',
                      style: ChampTypography.mono(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: c.textPrimary,
                      ),
                    ),
                  ),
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
                    constraints: const BoxConstraints(
                      minWidth: 30,
                      minHeight: 30,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),

              // Окно превью и монохромной анимации сканирования
              Container(
                width: double.infinity,
                height: 200,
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
                        // Строго монохромное превью чека (Zero-Color Policy)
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
                              _selectedFileName ?? 'Изображение чека',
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
                              Text(
                                'ТОВ "СІЛЬПО-ФУД"',
                                style: ChampTypography.mono(
                                  fontSize: 11,
                                  color: c.textSecondary,
                                ),
                              ),
                              Text(
                                'ФІСКАЛЬНИЙ ЧЕК №84920',
                                style: ChampTypography.mono(
                                  fontSize: 11,
                                  color: c.textSecondary,
                                ),
                              ),
                              Text(
                                '----------------------------',
                                style: ChampTypography.mono(
                                  fontSize: 11,
                                  color: c.textSecondary,
                                ),
                              ),
                              Text(
                                'КАВА АРАБІКА ....... 89.00',
                                style: ChampTypography.mono(
                                  fontSize: 11,
                                  color: c.textSecondary,
                                ),
                              ),
                              Text(
                                'СИР БРІ 150Г ....... 145.50',
                                style: ChampTypography.mono(
                                  fontSize: 11,
                                  color: c.textSecondary,
                                ),
                              ),
                              Text(
                                'ХЛІБ ГРЕЧАНИЙ ...... 42.00',
                                style: ChampTypography.mono(
                                  fontSize: 11,
                                  color: c.textSecondary,
                                ),
                              ),
                              Text(
                                '----------------------------',
                                style: ChampTypography.mono(
                                  fontSize: 11,
                                  color: c.textSecondary,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'СУМА: 276.50 UAH',
                                style: ChampTypography.mono(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: c.textPrimary,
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
                            top: _scanController.value * 196,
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

              // Кнопки выбора реального фото чека и тестового скана
              ChampPrimaryButton(
                onPressed: _isScanning ? null : _pickAndScanRealImage,
                minHeight: 42,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    const Icon(Icons.photo_library_outlined, size: 16),
                    const SizedBox(width: 8),
                    Text(
                      'Выбрать фото чека (Gemini Vision)',
                      style: ChampTypography.mono(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: c.accentText,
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
                      onPressed: _isScanning ? null : _runDemoScan,
                      minHeight: 40,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      child: Text(
                        'Тестовый чек',
                        style: ChampTypography.mono(
                          fontSize: 11,
                          color: c.textPrimary,
                        ),
                      ),
                    ),
                  ),
                  if (!hasKey) ...[
                    const SizedBox(width: 8),
                    Expanded(
                      child: ChampOutlineButton(
                        onPressed: _isScanning
                            ? null
                            : () {
                                Navigator.of(context).pop();
                                widget.onOpenAiSettings();
                              },
                        minHeight: 40,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        child: Text(
                          'Ключ Gemini',
                          style: ChampTypography.mono(
                            fontSize: 11,
                            color: c.textPrimary,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
