import 'dart:io';

/// تسجيل الأخطاء في ملف على الجهاز (نفس ملف بدء التشغيل `bootcamp_log.txt`)
/// عشان نعرف السبب الحقيقي لأي "Default Error" في النسخة المثبّتة.
/// على ويندوز: %LOCALAPPDATA%\bootcamp_log.txt
class AppLog {
  AppLog._();

  static final Map<String, DateTime> _recent = {};

  static File _file() {
    final base =
        Platform.environment['LOCALAPPDATA'] ?? Directory.systemTemp.path;
    return File('$base${Platform.pathSeparator}bootcamp_log.txt');
  }

  /// بيكتب سطر. نفس الرسالة بتتكتب مرة كل دقيقة بس عشان الملف ما يكبرش.
  static void write(String message) {
    try {
      final now = DateTime.now();
      final last = _recent[message];
      if (last != null && now.difference(last) < const Duration(minutes: 1)) {
        return;
      }
      _recent[message] = now;
      _file().writeAsStringSync('$now $message\n', mode: FileMode.append);
    } catch (_) {}
  }
}
