import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:gymsystem/core/offline/pending_op.dart';
import 'package:gymsystem/features/home/data/models/member_show_card_model.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

/// تخزين محلي (SQLite) للـ:
/// - الأعضاء (كاش كامل بيتسحب من السيرفر ويتحدّث لما النت يرجع)
/// - الباقات والمدربين والأنشطة (lookups)
/// - طابور العمليات اللي اتسجلت أوفلاين
/// - ربط الـ id المؤقت للعضو الجديد بالـ id الحقيقي بعد الرفع
class OfflineStore {
  OfflineStore._();
  static final OfflineStore instance = OfflineStore._();

  Database? _db;
  Future<Database>? _opening;

  /// بيتغيروا كل ما الطابور/قايمة الفاشل/عدد الأعضاء المحفوظين يتغير (للـ UI).
  final ValueNotifier<int> pendingCount = ValueNotifier<int>(0);
  final ValueNotifier<int> failedCount = ValueNotifier<int>(0);
  final ValueNotifier<int> membersCount = ValueNotifier<int>(0);

  /// بيتنادى بعد كل إضافة للطابور (الـ SyncService بيربط نفسه هنا).
  VoidCallback? onEnqueue;

  static const _stateQueued = 'queued';
  static const _stateFailed = 'failed';

  Future<Database> get _database {
    final db = _db;
    if (db != null) return Future.value(db);
    return _opening ??= _open().then((d) => _db = d);
  }

  Future<Database> _open() async {
    final dir = await getApplicationSupportDirectory();
    final path = p.join(dir.path, 'heavy_offline.db');
    return openDatabase(
      path,
      version: 2,
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          // v2: عمود الاسم (للبحث) وعمود row_json (بيانات صف جدول المشتركين).
          await db.execute(
            "ALTER TABLE members ADD COLUMN name TEXT NOT NULL DEFAULT ''",
          );
          await db.execute('ALTER TABLE members ADD COLUMN row_json TEXT');
          final old = await db.query('members', columns: ['code', 'data']);
          final batch = db.batch();
          for (final r in old) {
            try {
              final m = jsonDecode(r['data'] as String) as Map;
              batch.update(
                'members',
                {'name': (m['name'] ?? '').toString()},
                where: 'code = ?',
                whereArgs: [r['code']],
              );
            } catch (_) {}
          }
          await batch.commit(noResult: true);
        }
      },
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE members (
            code TEXT PRIMARY KEY,
            id INTEGER NOT NULL,
            data TEXT NOT NULL,
            gen INTEGER NOT NULL DEFAULT 0,
            name TEXT NOT NULL DEFAULT '',
            row_json TEXT
          )''');
        await db.execute('CREATE INDEX idx_members_id ON members(id)');
        await db.execute('''
          CREATE TABLE lookups (
            name TEXT PRIMARY KEY,
            data TEXT NOT NULL
          )''');
        await db.execute('''
          CREATE TABLE ops (
            seq INTEGER PRIMARY KEY AUTOINCREMENT,
            id TEXT NOT NULL UNIQUE,
            type TEXT NOT NULL,
            payload TEXT NOT NULL,
            created_at TEXT NOT NULL,
            attempts INTEGER NOT NULL DEFAULT 0,
            error TEXT,
            state TEXT NOT NULL DEFAULT 'queued'
          )''');
        await db.execute('''
          CREATE TABLE id_map (
            temp_id INTEGER PRIMARY KEY,
            real_id INTEGER NOT NULL
          )''');
        await db.execute('''
          CREATE TABLE meta (
            key TEXT PRIMARY KEY,
            value TEXT
          )''');
      },
    );
  }

  /// بيفتح قاعدة البيانات ويحمّل العدادات. بيتنادى مرة عند بداية التطبيق.
  Future<void> init() async {
    await _database;
    await _refreshCounts();
  }

  Future<void> _refreshCounts() async {
    final db = await _database;
    pendingCount.value = Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COUNT(*) FROM ops WHERE state = ?',
            [_stateQueued],
          ),
        ) ??
        0;
    failedCount.value = Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COUNT(*) FROM ops WHERE state = ?',
            [_stateFailed],
          ),
        ) ??
        0;
    membersCount.value =
        Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM members')) ??
        0;
  }

  // ───────────────────────── Queue ─────────────────────────

  PendingOp _opFromRow(Map<String, Object?> r) => PendingOp(
    id: r['id'] as String,
    type: r['type'] as String,
    payload: Map<String, dynamic>.from(jsonDecode(r['payload'] as String) as Map),
    createdAt: DateTime.parse(r['created_at'] as String),
    attempts: (r['attempts'] as int?) ?? 0,
    error: r['error'] as String?,
  );

  Future<List<PendingOp>> _opsByState(String state) async {
    final db = await _database;
    final rows = await db.query(
      'ops',
      where: 'state = ?',
      whereArgs: [state],
      orderBy: 'seq ASC',
    );
    return rows.map(_opFromRow).toList();
  }

  Future<List<PendingOp>> queue() => _opsByState(_stateQueued);

  Future<List<PendingOp>> failed() => _opsByState(_stateFailed);

  Future<PendingOp> enqueue(String type, Map<String, dynamic> payload) async {
    final db = await _database;
    final op = PendingOp.create(type, payload);
    await db.insert('ops', {
      'id': op.id,
      'type': op.type,
      'payload': jsonEncode(op.payload),
      'created_at': op.createdAt.toIso8601String(),
      'attempts': 0,
      'state': _stateQueued,
    });
    await _refreshCounts();
    onEnqueue?.call();
    return op;
  }

  /// بيشيل العملية (بعد نجاحها).
  Future<void> removeFromQueue(String id) async {
    final db = await _database;
    await db.delete('ops', where: 'id = ?', whereArgs: [id]);
    await _refreshCounts();
  }

  /// بيحدّث عدد المحاولات لعملية لسه في الطابور.
  Future<void> updateInQueue(PendingOp op) async {
    final db = await _database;
    await db.update(
      'ops',
      {'attempts': op.attempts},
      where: 'id = ? AND state = ?',
      whereArgs: [op.id, _stateQueued],
    );
  }

  /// السيرفر رفضها (مثلاً كود مكرر): بتتنقل لقايمة "فاشل" للمراجعة اليدوية.
  Future<void> moveToFailed(PendingOp op, String error) async {
    final db = await _database;
    await db.update(
      'ops',
      {'state': _stateFailed, 'error': error, 'attempts': op.attempts},
      where: 'id = ?',
      whereArgs: [op.id],
    );
    await _refreshCounts();
  }

  Future<void> dismissFailed(String id) async {
    final db = await _database;
    await db.delete(
      'ops',
      where: 'id = ? AND state = ?',
      whereArgs: [id, _stateFailed],
    );
    await _refreshCounts();
  }

  /// يرجّع عملية فاشلة للطابور تاني.
  Future<void> retryFailed(String id) async {
    final db = await _database;
    await db.update(
      'ops',
      {'state': _stateQueued, 'error': null, 'attempts': 0},
      where: 'id = ? AND state = ?',
      whereArgs: [id, _stateFailed],
    );
    await _refreshCounts();
  }

  /// الأعضاء (بالكود أو بالـ id) اللي عليهم عمليات لسه ما اترفعتش.
  /// بنستخدمها عشان سحب السيرفر ما يمسحش تعديلاتهم المحلية.
  Future<({Set<String> codes, Set<int> ids})> pendingMemberKeys() async {
    final codes = <String>{};
    final ids = <int>{};
    for (final op in await queue()) {
      final code = op.payload['memberCode'];
      if (code is String) codes.add(_norm(code));
      final member = op.payload['member'];
      if (member is Map && member['code'] is String) {
        codes.add(_norm(member['code'] as String));
      }
      final id = op.payload['memberId'];
      if (id is int && id >= 0) ids.add(id);
    }
    return (codes: codes, ids: ids);
  }

  // ───────────────────────── Temp id → real id ─────────────────────────

  /// عضو اتسجل أوفلاين بياخد id مؤقت سالب، وبعد الرفع بنربطه بالـ id الحقيقي.
  Future<void> mapTempId(int tempId, int realId) async {
    final db = await _database;
    await db.insert('id_map', {
      'temp_id': tempId,
      'real_id': realId,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<int?> resolveId(int id) async {
    if (id >= 0) return id;
    final db = await _database;
    final rows = await db.query(
      'id_map',
      where: 'temp_id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['real_id'] as int;
  }

  // ───────────────────────── Members cache ─────────────────────────

  String _norm(String code) => code.trim().toLowerCase();

  Future<int> _currentGen(DatabaseExecutor db) async {
    final rows = await db.query(
      'meta',
      where: 'key = ?',
      whereArgs: ['members_gen'],
      limit: 1,
    );
    if (rows.isEmpty) return 0;
    return int.tryParse(rows.first['value'] as String? ?? '') ?? 0;
  }

  Future<void> cacheMember(
    MemberShowCardModel member, {
    Map<String, dynamic>? row,
  }) => cacheMembers(
    [member],
    rows: row == null ? null : {_norm(member.code): row},
  );

  /// بيحفظ/يحدّث الأعضاء في الكاش (دفعة واحدة).
  /// [gen]: رقم دورة السحب الكاملة (بيستخدمه [purgeMembersBefore]).
  /// [skipCodes]/[skipIds]: أعضاء ما نكتبش فوقهم (عليهم عمليات معلقة).
  Future<void> cacheMembers(
    List<MemberShowCardModel> members, {
    int? gen,
    Set<String>? skipCodes,
    Set<int>? skipIds,
    Map<String, Map<String, dynamic>>? rows,
  }) async {
    if (members.isEmpty) return;
    final db = await _database;
    await db.transaction((txn) async {
      final g = gen ?? await _currentGen(txn);
      final batch = txn.batch();
      for (final m in members) {
        final code = _norm(m.code);
        if (skipCodes != null && skipCodes.contains(code)) continue;
        if (skipIds != null && skipIds.contains(m.id)) continue;
        final row = rows?[code];
        // upsert: لو مفيش row جديد بنحتفظ بالقديم (بيانات صف الجدول).
        batch.rawInsert(
          'INSERT INTO members (code, id, data, gen, name, row_json) '
          'VALUES (?, ?, ?, ?, ?, ?) '
          'ON CONFLICT(code) DO UPDATE SET '
          'id = excluded.id, data = excluded.data, gen = excluded.gen, '
          'name = excluded.name, '
          'row_json = COALESCE(excluded.row_json, members.row_json)',
          [
            code,
            m.id,
            jsonEncode(m.toJson()),
            g,
            m.name,
            row == null ? null : jsonEncode(row),
          ],
        );
      }
      await batch.commit(noResult: true);
    });
    await _refreshCounts();
  }

  /// بيبدأ دورة سحب كاملة ويرجّع رقمها.
  Future<int> beginMembersPull() async {
    final db = await _database;
    final next = (await _currentGen(db)) + 1;
    await db.insert('meta', {
      'key': 'members_gen',
      'value': '$next',
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    return next;
  }

  /// بيمسح الأعضاء اللي مش موجودين على السيرفر (ما ظهروش في آخر سحب كامل).
  /// الاستثناء الوحيد [keepCodes]: أعضاء لسه عملية تسجيلهم في الطابور
  /// (اتسجلوا أوفلاين وما اترفعوش). أي عضو تاني قديم بيتمسح، حتى لو id بتاعه سالب.
  Future<void> purgeMembersBefore(
    int gen, {
    Set<String> keepCodes = const {},
  }) async {
    final db = await _database;
    final stale = await db.query(
      'members',
      columns: ['code'],
      where: 'gen < ?',
      whereArgs: [gen],
    );
    final batch = db.batch();
    var any = false;
    for (final r in stale) {
      final code = r['code'] as String;
      if (keepCodes.contains(code)) continue;
      batch.delete('members', where: 'code = ?', whereArgs: [code]);
      any = true;
    }
    if (!any) return;
    await batch.commit(noResult: true);
    await _refreshCounts();
  }

  /// صفحة من جدول المشتركين (للشاشة وهي أوفلاين). الترتيب من الأقدم للأحدث
  /// زي السيرفر (الشاشة نفسها بتقلبه)، والأعضاء اللي اتسجلوا أوفلاين في الآخر.
  Future<({List<Map<String, dynamic>> items, int total})> membersPage(
    int page,
    int size,
    String? term,
  ) async {
    final db = await _database;
    final t = (term ?? '').trim().toLowerCase();
    final args = <Object?>[];
    var where = '';
    if (t.isNotEmpty) {
      final escaped = t
          .replaceAll('!', '!!')
          .replaceAll('%', '!%')
          .replaceAll('_', '!_');
      final like = '%$escaped%';
      where =
          "WHERE LOWER(name) LIKE ? ESCAPE '!' OR LOWER(code) LIKE ? ESCAPE '!'";
      args
        ..add(like)
        ..add(like);
    }
    const order =
        'ORDER BY (id < 0) ASC, CASE WHEN id >= 0 THEN id ELSE -id END ASC';
    final total =
        Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM members $where', args),
        ) ??
        0;
    final rows = await db.rawQuery(
      'SELECT data, row_json FROM members $where $order LIMIT ? OFFSET ?',
      [...args, size, (page - 1) * size],
    );
    final items = <Map<String, dynamic>>[];
    for (final r in rows) {
      try {
        final card = withFreshStatus(
          MemberShowCardModel.fromJson(
            Map<String, dynamic>.from(jsonDecode(r['data'] as String) as Map),
          ),
        );
        final raw = r['row_json'] as String?;
        final extra = raw == null
            ? <String, dynamic>{}
            : Map<String, dynamic>.from(jsonDecode(raw) as Map);
        items.add({
          'id': card.id,
          'code': card.code,
          'name': card.name,
          'gender': card.gender,
          'phone': card.phone,
          'emergencyPhone': extra['emergencyPhone'],
          'email': extra['email'],
          'dateOfBirth': extra['dateOfBirth'],
          'createdAt': extra['createdAt'],
          'packageName': card.packageName,
          'subscriptionStatus': card.subscriptionStatus,
          'subscriptionEndDate': card.subscriptionEndDate
              ?.toUtc()
              .toIso8601String(),
          'remainingDays': card.remainingDays,
          'totalSessions': card.totalSessions,
          'remainingSessions': card.remainingSessions,
          'trainerName': card.trainerName,
        });
      } catch (e) {
        debugPrint('OfflineStore.membersPage: bad row: $e');
      }
    }
    return (items: items, total: total);
  }

  /// كل الأعضاء المحفوظين على الجهاز (الكود + الـ id) من غير الأعضاء المؤقتين.
  Future<List<({String code, int id})>> allSyncedMembers() async {
    final db = await _database;
    final rows = await db.query(
      'members',
      columns: ['code', 'id'],
      where: 'id >= 0',
    );
    return [
      for (final r in rows) (code: r['code'] as String, id: r['id'] as int),
    ];
  }

  /// أسماء الـ lookups اللي بتبدأ بـ [prefix] (من غير تحميل بياناتها).
  Future<Set<String>> lookupNamesWithPrefix(String prefix) async {
    final db = await _database;
    final rows = await db.query(
      'lookups',
      columns: ['name'],
      where: 'name LIKE ?',
      whereArgs: ['$prefix%'],
    );
    return {for (final r in rows) r['name'] as String};
  }

  Future<MemberShowCardModel?> cachedMember(String code) async {
    final db = await _database;
    final rows = await db.query(
      'members',
      where: 'code = ?',
      whereArgs: [_norm(code)],
      limit: 1,
    );
    return rows.isEmpty ? null : _memberFromRow(rows.first);
  }

  /// بحث بالـ id (مفيد للتجديد والاشتراك لأنهم بيشتغلوا بـ memberId).
  Future<MemberShowCardModel?> cachedMemberById(int id) async {
    final db = await _database;
    final rows = await db.query(
      'members',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : _memberFromRow(rows.first);
  }

  MemberShowCardModel? _memberFromRow(Map<String, Object?> row) {
    try {
      return withFreshStatus(
        MemberShowCardModel.fromJson(
          Map<String, dynamic>.from(jsonDecode(row['data'] as String) as Map),
        ),
      );
    } catch (e) {
      debugPrint('OfflineStore: bad cached member: $e');
      return null;
    }
  }

  // ───────────────────────── Lookups cache (packages/trainers/...) ─────────────────────────

  Future<void> cacheLookup(String name, List<Map<String, dynamic>> items) async {
    final db = await _database;
    await db.insert('lookups', {
      'name': name,
      'data': jsonEncode(items),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<List<Map<String, dynamic>>?> cachedLookup(String name) async {
    final db = await _database;
    final rows = await db.query(
      'lookups',
      where: 'name = ?',
      whereArgs: [name],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    try {
      final raw = jsonDecode(rows.first['data'] as String);
      if (raw is! List) return null;
      return raw.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } catch (_) {
      return null;
    }
  }
}

/// الأيام المتبقية والحالة في الكاش بتبقى قديمة (اتحسبت وقت التخزين).
/// هنا بنعيد حسابها على وقت دلوقتي بنفس منطق السيرفر:
/// - منتهي (Expired): الأيام خلصت، أو الحصص خلصت (إجمالي الحصص أكبر من صفر
///   والمتبقي صفر) حتى لو التاريخ لسه ساري.
/// - على وشك الانتهاء (EndingSoon): باقي 7 أيام أو أقل، أو السيرفر كان
///   قايلها قبل كده (مثلاً حصة واحدة متبقية)، ومش بنشيلها من عندنا.
/// - غير كده بنسيب الحالة زي ما السيرفر بعتها.
MemberShowCardModel withFreshStatus(MemberShowCardModel m) {
  final end = m.subscriptionEndDate;
  if (end == null) return m;
  final hours = end.difference(DateTime.now().toUtc()).inHours;
  final days = hours <= 0 ? 0 : (hours / 24).ceil();
  final total = m.totalSessions ?? 0;
  final left = m.remainingSessions;
  final sessionsDone = total > 0 && left != null && left <= 0;

  String? status = m.subscriptionStatus;
  if (days <= 0 || sessionsDone) {
    status = 'Expired';
  } else if (days <= 7 || status == 'EndingSoon') {
    status = 'EndingSoon';
  } else {
    status = status == null || status == 'Expired' ? 'Active' : status;
  }
  return m.copyWith(remainingDays: days, subscriptionStatus: status);
}
