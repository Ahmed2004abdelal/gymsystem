import 'dart:async';

import 'package:gymsystem/core/offline/offline_store.dart';
import 'package:gymsystem/core/offline/pending_op.dart';
import 'package:gymsystem/features/activities/data/models/member_activity_logedin_model.dart';
import 'package:gymsystem/features/register%20screen/data/models/activities_model.dart';

/// اشتراكات الأنشطة لكل عضو، محفوظة على الجهاز (SQLite) عشان الاستقبال
/// وصفحة الحصص التدريبية يشتغلوا أوفلاين:
/// - بتتحدّث من السيرفر لما نكون أونلاين.
/// - وبتتعدّل محلياً لما نسجّل اشتراك/حضور أوفلاين (لحد ما يترفعوا).
class OfflineActivities {
  OfflineActivities._();

  static final OfflineStore _store = OfflineStore.instance;

  /// طابور بيخلّي التعديلات (قراءة ثم كتابة) تتنفّذ واحدة ورا التانية،
  /// عشان اشتراكين بيتسجلوا في نفس اللحظة ما يمسحوش بعض.
  static Future<void> _tail = Future<void>.value();

  static Future<T> _serial<T>(Future<T> Function() job) {
    final done = Completer<T>();
    _tail = _tail.then((_) async {
      try {
        done.complete(await job());
      } catch (e, st) {
        done.completeError(e, st);
      }
    });
    return done.future;
  }

  static const keyPrefix = 'macts:';
  static String _key(String code) => '$keyPrefix${code.trim().toLowerCase()}';

  static Future<void> save(
    String code,
    List<MemberActivityLogedinModel> items,
  ) => _store.cacheLookup(_key(code), items.map((e) => e.toJson()).toList());

  /// null = ما اتحمّلتش بيانات الأنشطة للعضو ده على الجهاز لسه.
  static Future<List<MemberActivityLogedinModel>?> load(String code) async {
    final raw = await _store.cachedLookup(_key(code));
    if (raw == null) return null;
    final now = DateTime.now();
    final out = <MemberActivityLogedinModel>[];
    for (final j in raw) {
      try {
        out.add(_fresh(MemberActivityLogedinModel.fromJson(j), now));
      } catch (_) {}
    }
    return out;
  }

  /// بنحسب الأيام والحالة من التاريخ الحالي (الاشتراك ممكن ينتهي والتطبيق أوفلاين).
  static MemberActivityLogedinModel _fresh(
    MemberActivityLogedinModel m,
    DateTime now,
  ) {
    final expiredByDate = m.endDate.isBefore(now);
    final exhausted = m.totalSessions > 0 && m.remainingSessions <= 0;
    final days = expiredByDate
        ? 0
        : (m.endDate.difference(now).inHours / 24).ceil();
    final serverExpired = m.status.toLowerCase() == 'expired';
    final String status;
    if (expiredByDate || exhausted || serverExpired) {
      status = 'Expired';
    } else if (days <= 7 || m.status.toLowerCase() == 'endingsoon') {
      status = 'EndingSoon';
    } else {
      status = m.status.isEmpty ? 'Active' : m.status;
    }
    return MemberActivityLogedinModel(
      activityId: m.activityId,
      activityName: m.activityName,
      price: m.price,
      endDate: m.endDate,
      remainingDays: days,
      totalSessions: m.totalSessions,
      remainingSessions: m.remainingSessions,
      status: status,
    );
  }

  /// اشتراك نشاط اتسجل أوفلاين: نضيفه (أو نستبدل القديم لنفس النشاط)
  /// ونحدّث أسماء الأنشطة في بطاقة العضو.
  static Future<void> applySubscription({
    required int memberId,
    required ActivitiesModel activity,
  }) => _serial(() => _applySubscription(memberId, activity));

  static Future<void> _applySubscription(
    int memberId,
    ActivitiesModel activity,
  ) async {
    final member = await _store.cachedMemberById(memberId);
    if (member == null) return;
    final list = await load(member.code) ?? <MemberActivityLogedinModel>[];
    final entry = MemberActivityLogedinModel(
      activityId: activity.id,
      activityName: activity.name,
      price: activity.price,
      endDate: DateTime.now().toUtc().add(Duration(days: activity.durationDays)),
      remainingDays: activity.durationDays,
      totalSessions: activity.maxSessions,
      remainingSessions: activity.maxSessions,
      status: 'Active',
    );
    await save(member.code, [
      ...list.where((e) => e.activityId != activity.id),
      entry,
    ]);
    // ملاحظة: ما بنعدّلش بطاقة العضو هنا. ده كان بيمسح اشتراك الجيم لو اتسجل
    // في نفس اللحظة (كتابة قديمة فوق الجديدة). الأنشطة بتتعرض من الـ cache بتاعها.
  }

  /// حضور نشاط اتسجل أوفلاين: نخصم حصة محلياً.
  static Future<void> applyCheckin(String code, int activityId) =>
      _serial(() => _applyCheckin(code, activityId));

  static Future<void> _applyCheckin(String code, int activityId) async {
    final list = await load(code);
    if (list == null) return;
    await save(code, [
      for (final e in list)
        if (e.activityId == activityId)
          MemberActivityLogedinModel(
            activityId: e.activityId,
            activityName: e.activityName,
            price: e.price,
            endDate: e.endDate,
            remainingDays: e.remainingDays,
            totalSessions: e.totalSessions,
            remainingSessions: e.totalSessions > 0
                ? (e.remainingSessions - 1).clamp(0, e.remainingSessions)
                : e.remainingSessions,
            status: e.status,
          )
        else
          e,
    ]);
  }

  /// سبب يمنع تسجيل حضور نشاط أوفلاين (حسب آخر بيانات محفوظة)، أو null لو مسموح.
  static Future<String?> checkinBlocker(String code, int activityId) async {
    final list = await load(code);
    if (list == null) return null; // مش عارفين: السيرفر هو اللي يحسم بعد الرفع
    for (final e in list) {
      if (e.activityId != activityId) continue;
      if (e.endDate.isBefore(DateTime.now())) {
        return 'اشتراك النشاط منتهي (حسب آخر بيانات محفوظة). جدّده بعد رجوع النت.';
      }
      if (e.totalSessions > 0 && e.remainingSessions <= 0) {
        return 'حصص النشاط خلصت (حسب آخر بيانات محفوظة). جدّد الاشتراك أولاً.';
      }
      return null;
    }
    return 'العضو مش مشترك في النشاط ده (حسب آخر بيانات محفوظة).';
  }

  /// فيه اشتراك في نفس النشاط للعضو ده لسه في الطابور ما اترفعش؟
  static Future<bool> hasPendingSubscription(
    int memberId,
    int activityId,
  ) async {
    for (final op in await _store.queue()) {
      if (op.type == OpType.activitySubscription &&
          op.payload['memberId'] == memberId &&
          op.payload['activityId'] == activityId) {
        return true;
      }
    }
    return false;
  }
}
