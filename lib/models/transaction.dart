import 'currency.dart';

enum TransactionType {
  expense,
  income,
  transfer;

  static TransactionType fromName(String? value) {
    return TransactionType.values.firstWhere(
      (t) => t.name == value,
      orElse: () => TransactionType.expense,
    );
  }
}

const List<String> kExpenseCategories = <String>[
  'Продукты',
  'Кафе и рестораны',
  'Транспорт и такси',
  'Коммуналка и связь',
  'Здоровье и спорт',
  'Шопинг и техника',
  'Подписки и сервисы',
  'Путешествия',
  'Другое',
];

const List<String> kIncomeCategories = <String>[
  'Зарплата / Фриланс',
  'Крипто / Инвестиции',
  'Кэшбэк и проценты',
  'Подарки / Переводы',
  'Другое',
];

List<String> get kAllFilterCategories => <String>{
      ...kExpenseCategories,
      ...kIncomeCategories,
      'Накопления',
      'Автонакопление',
      'Перевод',
    }.toList();

class Transaction {
  const Transaction({
    required this.id,
    required this.date,
    required this.type,
    required this.accountId,
    this.toAccountId,
    required this.amount,
    this.convertedAmount,
    required this.currency,
    this.toCurrency,
    required this.category,
    required this.description,
  });

  final String id;

  /// ISO date string `YYYY-MM-DD`.
  final String date;
  final TransactionType type;
  final String accountId;
  final String? toAccountId;
  final double amount;
  final double? convertedAmount;
  final ChampCurrency currency;
  final ChampCurrency? toCurrency;
  final String category;
  final String description;

  Transaction copyWith({
    String? id,
    String? date,
    TransactionType? type,
    String? accountId,
    String? toAccountId,
    double? amount,
    double? convertedAmount,
    ChampCurrency? currency,
    ChampCurrency? toCurrency,
    String? category,
    String? description,
  }) {
    return Transaction(
      id: id ?? this.id,
      date: date ?? this.date,
      type: type ?? this.type,
      accountId: accountId ?? this.accountId,
      toAccountId: toAccountId ?? this.toAccountId,
      amount: amount ?? this.amount,
      convertedAmount: convertedAmount ?? this.convertedAmount,
      currency: currency ?? this.currency,
      toCurrency: toCurrency ?? this.toCurrency,
      category: category ?? this.category,
      description: description ?? this.description,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'date': date,
        'type': type.name,
        'accountId': accountId,
        if (toAccountId != null) 'toAccountId': toAccountId,
        'amount': amount,
        if (convertedAmount != null) 'convertedAmount': convertedAmount,
        'currency': currency.code,
        if (toCurrency != null) 'toCurrency': toCurrency!.code,
        'category': category,
        'description': description,
      };

  factory Transaction.fromJson(Map<String, dynamic> json) {
    return Transaction(
      id: json['id'] as String? ?? '',
      date: json['date'] as String? ?? '',
      type: TransactionType.fromName(json['type'] as String?),
      accountId: json['accountId'] as String? ?? '',
      toAccountId: json['toAccountId'] as String?,
      amount: (json['amount'] as num?)?.toDouble() ?? 0.0,
      convertedAmount: (json['convertedAmount'] as num?)?.toDouble(),
      currency: ChampCurrency.fromCode(json['currency'] as String?),
      toCurrency: json['toCurrency'] != null
          ? ChampCurrency.fromCode(json['toCurrency'] as String?)
          : null,
      category: json['category'] as String? ?? 'Другое',
      description: json['description'] as String? ?? '',
    );
  }
}
