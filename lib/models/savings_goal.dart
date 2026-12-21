import 'currency.dart';

/// Модель финансовой цели накопления CHAMP Finance.
/// Поддерживает произвольную валюту, счёт хранения и рекомендуемый процент от дохода
/// (без скрытых автосписаний — только по подтверждению пользователя).
class SavingsGoal {
  const SavingsGoal({
    required this.id,
    required this.title,
    required this.targetAmount,
    required this.currentAmount,
    required this.currency,
    required this.incomePercent,
    required this.linkedAccountId,
  });

  final String id;
  final String title;
  final double targetAmount;
  final double currentAmount;
  final ChampCurrency currency;

  /// Рекомендуемый процент от новых доходов (0..100). `0` — только ручное пополнение.
  final double incomePercent;

  /// Идентификатор счёта хранения средств цели (например, `privat_envelope`).
  final String linkedAccountId;

  /// Процент выполнения цели `[0..100]`.
  int get progressPercent {
    if (targetAmount <= 0) return 0;
    return ((currentAmount / targetAmount) * 100).round().clamp(0, 100);
  }

  /// Оставшаяся сумма до достижения цели.
  double get remainingAmount {
    final diff = targetAmount - currentAmount;
    return diff > 0 ? diff : 0.0;
  }

  /// Достигнута ли цель на 100%.
  bool get isCompleted => targetAmount > 0 && currentAmount >= targetAmount;

  /// Рассчитывает рекомендуемую сумму отложения с дохода (в валюте дохода).
  double calculateSuggestedAmount(double incomeAmount) {
    if (incomePercent <= 0 || incomeAmount <= 0) return 0.0;
    return double.parse(
      (incomeAmount * (incomePercent / 100.0)).toStringAsFixed(2),
    );
  }

  SavingsGoal copyWith({
    String? id,
    String? title,
    double? targetAmount,
    double? currentAmount,
    ChampCurrency? currency,
    double? incomePercent,
    String? linkedAccountId,
  }) {
    return SavingsGoal(
      id: id ?? this.id,
      title: title ?? this.title,
      targetAmount: targetAmount ?? this.targetAmount,
      currentAmount: currentAmount ?? this.currentAmount,
      currency: currency ?? this.currency,
      incomePercent: incomePercent ?? this.incomePercent,
      linkedAccountId: linkedAccountId ?? this.linkedAccountId,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'title': title,
        'targetAmount': targetAmount,
        'currentAmount': currentAmount,
        'currency': currency.code,
        'incomePercent': incomePercent,
        'linkedAccountId': linkedAccountId,
      };

  factory SavingsGoal.fromJson(Map<String, dynamic> json) {
    return SavingsGoal(
      id: json['id'] as String? ?? 'goal_reserve',
      title: json['title'] as String? ?? 'Резервный фонд',
      targetAmount: (json['targetAmount'] as num?)?.toDouble() ?? 50000.0,
      currentAmount: (json['currentAmount'] as num?)?.toDouble() ?? 0.0,
      currency: ChampCurrency.fromCode(json['currency'] as String?),
      incomePercent:
          ((json['incomePercent'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 100.0),
      linkedAccountId:
          json['linkedAccountId'] as String? ?? 'privat_envelope',
    );
  }
}
