import 'currency.dart';

enum AccountType {
  card,
  credit,
  envelope,
  cash,
  crypto;

  static AccountType fromName(String? value) {
    return AccountType.values.firstWhere(
      (t) => t.name == value,
      orElse: () => AccountType.card,
    );
  }
}

class Account {
  const Account({
    required this.id,
    required this.name,
    required this.bank,
    required this.type,
    required this.currency,
    required this.balance,
    this.creditLimit,
    this.goal,
    this.subtitle,
  });

  final String id;
  final String name;
  final String bank;
  final AccountType type;
  final ChampCurrency currency;

  /// Для обычных счетов: текущий баланс.
  /// Для кредитных карт (`type == AccountType.credit`): доступный остаток на карте
  /// (сумма, видимая в банке: `creditLimit - creditUsed + ownFunds`).
  final double balance;
  final double? creditLimit;
  final double? goal;
  final String? subtitle;

  /// Признак кредитной карты (`Monobank Black`, `ПриватБанк Универсальная` и т.п.).
  bool get isCredit => type == AccountType.credit;

  /// Использованный кредитный лимит (долг): `max(0, creditLimit - balance)`.
  double get usedCredit {
    if (!isCredit) return 0;
    final limit = creditLimit ?? 0;
    final diff = limit - balance;
    return diff > 0 ? diff : 0;
  }

  /// Алиас для использованного кредитного лимита (`usedCredit`).
  double get creditUsed => usedCredit;

  /// Личные средства сверх кредитного лимита (для кредиток) или весь баланс (для активов).
  double get ownFunds {
    if (isCredit) {
      final limit = creditLimit ?? 0;
      final diff = balance - limit;
      return diff > 0 ? diff : 0;
    }
    return balance;
  }

  /// Процент использования кредитного лимита `[0..100]`.
  int get creditUtilizationPercent {
    final limit = creditLimit ?? 0;
    if (!isCredit || limit <= 0) return 0;
    return ((usedCredit / limit) * 100).round().clamp(0, 100);
  }

  /// Процент выполнения цели накопления в Конверте `[0..100]`.
  int get goalProgressPercent {
    final target = goal ?? 0;
    if (type != AccountType.envelope || target <= 0) return 0;
    return ((balance / target) * 100).round().clamp(0, 100);
  }

  Account copyWith({
    String? id,
    String? name,
    String? bank,
    AccountType? type,
    ChampCurrency? currency,
    double? balance,
    double? creditLimit,
    double? goal,
    String? subtitle,
  }) {
    return Account(
      id: id ?? this.id,
      name: name ?? this.name,
      bank: bank ?? this.bank,
      type: type ?? this.type,
      currency: currency ?? this.currency,
      balance: balance ?? this.balance,
      creditLimit: creditLimit ?? this.creditLimit,
      goal: goal ?? this.goal,
      subtitle: subtitle ?? this.subtitle,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'bank': bank,
        'type': type.name,
        'currency': currency.code,
        'balance': balance,
        if (creditLimit != null) 'creditLimit': creditLimit,
        if (goal != null) 'goal': goal,
        if (subtitle != null) 'subtitle': subtitle,
      };

  factory Account.fromJson(Map<String, dynamic> json) {
    return Account(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      bank: json['bank'] as String? ?? '',
      type: AccountType.fromName(json['type'] as String?),
      currency: ChampCurrency.fromCode(json['currency'] as String?),
      balance: (json['balance'] as num?)?.toDouble() ?? 0.0,
      creditLimit: (json['creditLimit'] as num?)?.toDouble(),
      goal: (json['goal'] as num?)?.toDouble(),
      subtitle: json['subtitle'] as String?,
    );
  }
}
