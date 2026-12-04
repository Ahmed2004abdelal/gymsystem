import 'package:flutter/foundation.dart';

/// رقم التبويب الظاهر حالياً في القائمة الجانبية (0 = الاستقبال).
/// الصفحات كلها بتفضل متحمّلة في الذاكرة، فبنستخدمه نعرف الاستقبال ظاهر ولا لأ.
final ValueNotifier<int> activeTab = ValueNotifier<int>(0);

const int receptionTab = 0;
