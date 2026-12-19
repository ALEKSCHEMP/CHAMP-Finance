class SavingsRule {
  const SavingsRule({
    this.roundUpEnabled = true,
    this.roundUpStep = 50,
    this.incomeSaveEnabled = true,
    this.incomeSavePercent = 10,
    this.totalAutoSavedUah = 1420.00,
  });

  final bool roundUpEnabled;

  /// Supported steps: 10, 50, 100 UAH.
  final int roundUpStep;
  final bool incomeSaveEnabled;

  /// Supported percentages: 5, 10, 15, 20 %.
  final int incomeSavePercent;
  final double totalAutoSavedUah;

  static const List<int> allowedRoundUpSteps = <int>[10, 50, 100];
  static const List<int> allowedIncomePercents = <int>[5, 10, 15, 20];

  /// Computes round-up delta for an expense in UAH. Returns `0` when already aligned.
  double calculateRoundUpDelta(double expenseAmountUah) {
    if (!roundUpEnabled || roundUpStep <= 0 || expenseAmountUah <= 0) {
      return 0;
    }
    final remainder = expenseAmountUah % roundUpStep;
    if (remainder == 0) return 0;
    final diff = double.parse((roundUpStep - remainder).toStringAsFixed(2));
    return (diff > 0 && diff < roundUpStep) ? diff : 0;
  }

  /// Computes percentage of income to route into the savings envelope.
  double calculateIncomeSaveAmount(double incomeAmount) {
    if (!incomeSaveEnabled || incomeSavePercent <= 0 || incomeAmount <= 0) {
      return 0;
    }
    return double.parse(
      (incomeAmount * (incomeSavePercent / 100)).toStringAsFixed(2),
    );
  }

  SavingsRule copyWith({
    bool? roundUpEnabled,
    int? roundUpStep,
    bool? incomeSaveEnabled,
    int? incomeSavePercent,
    double? totalAutoSavedUah,
  }) {
    return SavingsRule(
      roundUpEnabled: roundUpEnabled ?? this.roundUpEnabled,
      roundUpStep: roundUpStep ?? this.roundUpStep,
      incomeSaveEnabled: incomeSaveEnabled ?? this.incomeSaveEnabled,
      incomeSavePercent: incomeSavePercent ?? this.incomeSavePercent,
      totalAutoSavedUah: totalAutoSavedUah ?? this.totalAutoSavedUah,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'roundUpEnabled': roundUpEnabled,
        'roundUpStep': roundUpStep,
        'incomeSaveEnabled': incomeSaveEnabled,
        'incomeSavePercent': incomeSavePercent,
        'totalAutoSavedUah': totalAutoSavedUah,
      };

  factory SavingsRule.fromJson(Map<String, dynamic> json) {
    return SavingsRule(
      roundUpEnabled: json['roundUpEnabled'] as bool? ?? true,
      roundUpStep: (json['roundUpStep'] as num?)?.toInt() ?? 50,
      incomeSaveEnabled: json['incomeSaveEnabled'] as bool? ?? true,
      incomeSavePercent: (json['incomeSavePercent'] as num?)?.toInt() ?? 10,
      totalAutoSavedUah:
          (json['totalAutoSavedUah'] as num?)?.toDouble() ?? 0.0,
    );
  }
}
