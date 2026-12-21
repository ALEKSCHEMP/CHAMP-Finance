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

/// Дефолтное двухуровневое дерево категорий расходов: Раздел -> Подразделы.
const Map<String, List<String>> kDefaultExpenseCategoryTree =
    <String, List<String>>{
  'Продукты': <String>[
    'Мясо и птица',
    'Кофе и напитки',
    'Овощи и фрукты',
    'Молочные продукты',
    'Крупы и бакалея',
    'Выпечка и сладости',
    'Рыба и морепродукты',
    'Бытовые товары',
  ],
  'Кафе и рестораны': <String>[
    'Кофейня',
    'Ресторан',
    'Доставка еды',
    'Фастфуд',
  ],
  'Транспорт и такси': <String>[
    'Такси',
    'Топливо',
    'Общественный транспорт',
    'Парковка и авто',
  ],
  'Коммуналка и связь': <String>[
    'Коммунальные услуги',
    'Интернет и мобильная связь',
    'Аренда',
  ],
  'Здоровье и спорт': <String>[
    'Аптека',
    'Спортзал и тренировки',
    'Врачи и анализы',
  ],
  'Шопинг и техника': <String>[
    'Одежда и обувь',
    'Электроника и гаджеты',
    'Дом и интерьер',
  ],
  'Подписки и сервисы': <String>[
    'Цифровые сервисы',
    'Облако и AI',
    'Медиа и музыка',
  ],
  'Путешествия': <String>[
    'Билеты',
    'Отели и жильё',
    'Страховка и сборы',
  ],
  'Другое': <String>[
    'Подарки',
    'Услуги',
    'Прочее',
  ],
};

/// Создает изменяемую глубокую копию стандартного дерева категорий расходов.
Map<String, List<String>> defaultExpenseCategoryTree() {
  return <String, List<String>>{
    for (final entry in kDefaultExpenseCategoryTree.entries)
      entry.key: List<String>.from(entry.value),
  };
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
      'Цели',
      'Накопления',
      'Перевод',
    }.toList();

/// Алиас модели транзакции для явного обозначения доменной сущности CHAMP Finance.
typedef ChampTransaction = Transaction;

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
    this.subCategory,
    required this.description,
  });

  final String id;

  /// Дата в формате ISO `YYYY-MM-DD`.
  final String date;
  final TransactionType type;
  final String accountId;
  final String? toAccountId;
  final double amount;
  final double? convertedAmount;
  final ChampCurrency currency;
  final ChampCurrency? toCurrency;
  final String category;

  /// Опциональный подраздел внутри категории (например: «Мясо и птица» в «Продукты»).
  final String? subCategory;
  final String description;

  /// Удобное отображение «Раздел • Подраздел» или только «Раздел».
  String get fullCategoryLabel {
    final sub = subCategory?.trim();
    if (sub == null || sub.isEmpty) return category;
    return '$category • $sub';
  }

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
    String? subCategory,
    bool clearSubCategory = false,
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
      subCategory: clearSubCategory ? null : (subCategory ?? this.subCategory),
      description: description ?? this.description,
    );
  }

  Map<String, dynamic> toJson() {
    final normalizedSub = subCategory?.trim();
    return <String, dynamic>{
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
      if (normalizedSub != null && normalizedSub.isNotEmpty)
        'subCategory': normalizedSub,
      'description': description,
    };
  }

  factory Transaction.fromJson(Map<String, dynamic> json) {
    final rawSub = (json['subCategory'] as String?)?.trim();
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
      subCategory: (rawSub != null && rawSub.isNotEmpty) ? rawSub : null,
      description: json['description'] as String? ?? '',
    );
  }
}
