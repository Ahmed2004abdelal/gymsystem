/// أنواع العمليات اللي بتتحفظ في الطابور وقت انقطاع النت.
class OpType {
  OpType._();

  /// تسجيل حصة لعضو معاه اشتراك جيم.
  static const memberCheckin = 'member_checkin';

  /// تسجيل زيارة يومية (حصة فردية).
  static const dailySession = 'daily_session';

  /// تسجيل حصة نشاط.
  static const activityCheckin = 'activity_checkin';

  /// إنشاء عضو جديد.
  static const createMember = 'create_member';

  /// اشتراك جيم جديد (باقة + مدرب).
  static const gymSubscription = 'gym_subscription';

  /// اشتراك نشاط.
  static const activitySubscription = 'activity_subscription';

  /// تجديد اشتراك.
  static const renewSubscription = 'renew_subscription';

  static String label(String type) {
    switch (type) {
      case memberCheckin:
        return 'تسجيل حصة';
      case dailySession:
        return 'زيارة يومية';
      case activityCheckin:
        return 'حصة نشاط';
      case createMember:
        return 'عضو جديد';
      case gymSubscription:
        return 'اشتراك جيم';
      case activitySubscription:
        return 'اشتراك نشاط';
      case renewSubscription:
        return 'تجديد اشتراك';
      default:
        return type;
    }
  }
}

/// عملية متخزنة محلياً لسه ما اتبعتتش للسيرفر.
class PendingOp {
  final String id;
  final String type;
  final Map<String, dynamic> payload;

  /// الوقت الحقيقي اللي العملية حصلت فيه (UTC).
  final DateTime createdAt;
  int attempts;
  String? error;

  PendingOp({
    required this.id,
    required this.type,
    required this.payload,
    required this.createdAt,
    this.attempts = 0,
    this.error,
  });

  factory PendingOp.create(String type, Map<String, dynamic> payload) {
    final now = DateTime.now().toUtc();
    return PendingOp(
      id: '${now.microsecondsSinceEpoch}',
      type: type,
      payload: payload,
      createdAt: now,
    );
  }

  /// وصف مختصر للعرض (اسم/كود العضو لو موجود).
  String get summary {
    final who = payload['memberName'] ?? payload['memberCode'] ?? payload['name'];
    return who == null ? OpType.label(type) : '${OpType.label(type)} - $who';
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'type': type,
    'payload': payload,
    'createdAt': createdAt.toIso8601String(),
    'attempts': attempts,
    'error': error,
  };

  factory PendingOp.fromJson(Map<String, dynamic> json) => PendingOp(
    id: json['id'] as String,
    type: json['type'] as String,
    payload: Map<String, dynamic>.from(json['payload'] as Map),
    createdAt: DateTime.parse(json['createdAt'] as String),
    attempts: (json['attempts'] as int?) ?? 0,
    error: json['error'] as String?,
  );
}
