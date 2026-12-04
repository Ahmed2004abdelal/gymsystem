import 'package:flutter/foundation.dart';
import 'package:gymsystem/core/networking/api_service.dart';
import 'package:gymsystem/core/offline/offline_store.dart';

/// بعد أي عملية نجحت أونلاين (حصة، تجديد، اشتراك) بنحدّث نسخة العضو المحفوظة
/// على الجهاز من السيرفر، عشان لو النت قطع بعدها يلاقي الحصص والحالة الصح
/// (مش الأرقام اللي كانت وقت أول مسح).
///
/// لو التحديث فشل (النت قطع بعد العملية على طول) وكانت العملية حصة،
/// بنخصم حصة واحدة محلياً كحل مؤقت، والسحب الدوري بيصحّح الرقم بعدين.
Future<void> refreshMemberCache(
  ApiService api,
  String memberCode, {
  bool attendanceDone = false,
  Map<String, dynamic>? row,
}) async {
  final store = OfflineStore.instance;
  try {
    final card = await api.memberShowCard(memberCode);
    await store.cacheMember(card, row: row);
  } catch (e) {
    debugPrint('refreshMemberCache($memberCode) failed: $e');
    if (!attendanceDone) return;
    final cached = await store.cachedMember(memberCode);
    final left = cached?.remainingSessions;
    if (cached != null && left != null && left > 0) {
      await store.cacheMember(
        cached.copyWith(
          remainingSessions: left - 1,
          lastAttendanceTime: DateTime.now().toUtc(),
        ),
      );
    }
  }
}
