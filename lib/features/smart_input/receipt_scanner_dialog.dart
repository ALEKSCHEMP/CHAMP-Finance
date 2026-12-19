import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/theme/champ_theme.dart';

/// Animated monochrome OCR receipt scanner simulation (`CHAMP VISION // OCR ЧЕКА`).
class ReceiptScannerDialog extends StatefulWidget {
  const ReceiptScannerDialog({super.key});

  /// Shows the receipt scanner dialog and returns `true` when scan completes.
  static Future<bool> show(BuildContext context) async {
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.black.withValues(alpha: 0.8),
      builder: (_) => const ReceiptScannerDialog(),
    );
    return result ?? false;
  }

  @override
  State<ReceiptScannerDialog> createState() => _ReceiptScannerDialogState();
}

class _ReceiptScannerDialogState extends State<ReceiptScannerDialog>
    with SingleTickerProviderStateMixin {
  late final AnimationController _scanController;
  String _status = 'Сканирование QR и позиций чека...';
  Timer? _phaseTimer;
  Timer? _finishTimer;

  @override
  void initState() {
    super.initState();
    _scanController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    )..repeat(reverse: true);

    _phaseTimer = Timer(const Duration(milliseconds: 950), () {
      if (!mounted) return;
      setState(() {
        _status = 'Чек распознан: Сільпо — 276.50 UAH';
      });
    });

    _finishTimer = Timer(const Duration(milliseconds: 1850), () {
      if (!mounted) return;
      Navigator.of(context).pop(true);
    });
  }

  @override
  void dispose() {
    _phaseTimer?.cancel();
    _finishTimer?.cancel();
    _scanController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;

    return Dialog(
      insetPadding: const EdgeInsets.all(20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                'CHAMP VISION // OCR ЧЕКА',
                style: ChampTypography.mono(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: c.textPrimary,
                ),
              ),
              const SizedBox(height: 16),
              Container(
                width: double.infinity,
                height: 190,
                clipBehavior: Clip.hardEdge,
                decoration: BoxDecoration(
                  color: c.bgSecondary,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: c.border),
                ),
                child: Stack(
                  children: <Widget>[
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
                    AnimatedBuilder(
                      animation: _scanController,
                      builder: (context, _) {
                        return Positioned(
                          top: _scanController.value * 186,
                          left: 0,
                          right: 0,
                          child: Container(
                            height: 2,
                            decoration: BoxDecoration(
                              color: c.textPrimary,
                              boxShadow: <BoxShadow>[
                                BoxShadow(
                                  color: c.textPrimary.withValues(alpha: 0.65),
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
              const SizedBox(height: 14),
              Text(
                _status,
                textAlign: TextAlign.center,
                style: ChampTypography.mono(
                  fontSize: 11,
                  color: c.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
