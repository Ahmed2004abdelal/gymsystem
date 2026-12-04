import 'package:flutter/material.dart';
import 'package:gymsystem/core/di/dependency_injection.dart';
import 'package:gymsystem/core/offline/offline_store.dart';
import 'package:gymsystem/core/offline/pending_op.dart';
import 'package:gymsystem/core/offline/sync_service.dart';

/// شريط صغير في ركن الشاشة:
/// - "أوفلاين" لما مفيش نت.
/// - عدد العمليات اللي مستنية ترفع.
/// - عدد العمليات اللي السيرفر رفضها (بتتفتح للمراجعة: إعادة / حذف).
class SyncBanner extends StatefulWidget {
  const SyncBanner({super.key});

  @override
  State<SyncBanner> createState() => _SyncBannerState();
}

class _SyncBannerState extends State<SyncBanner> {
  final _store = OfflineStore.instance;
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final sync = getIt<SyncService>();
    return ValueListenableBuilder<bool>(
      valueListenable: sync.isOffline,
      builder: (context, offline, _) => ValueListenableBuilder<int>(
        valueListenable: _store.pendingCount,
        builder: (context, pending, _) => ValueListenableBuilder<int>(
          valueListenable: _store.failedCount,
          builder: (context, failed, _) => ValueListenableBuilder<int>(
            valueListenable: _store.membersCount,
            builder: (context, members, _) {
              final noData = offline && members == 0;
              if (!offline && pending == 0 && failed == 0) {
                return const SizedBox.shrink();
              }
              return _buildCard(context, sync, offline, pending, failed, noData);
            },
          ),
        ),
      ),
    );
  }

  Widget _buildCard(
    BuildContext context,
    SyncService sync,
    bool offline,
    int pending,
    int failed,
    bool noMembersData,
  ) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: Colors.transparent,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: scheme.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: failed > 0
                  ? scheme.error
                  : (offline ? Colors.orange : scheme.primary),
            ),
            boxShadow: const [BoxShadow(blurRadius: 8, color: Colors.black38)],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    offline ? Icons.cloud_off : Icons.cloud_sync,
                    size: 18,
                    color: offline ? Colors.orange : scheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      [
                        if (offline) 'وضع أوفلاين',
                        if (pending > 0) '$pending عملية في انتظار الرفع',
                        if (noMembersData)
                          'بيانات المشتركين لسه ما اتحمّلتش على الجهاز (افتح التطبيق بنت مرة)',
                      ].join(' • '),
                      style: TextStyle(color: scheme.onSurface, fontSize: 13),
                    ),
                  ),
                  if (pending > 0 && !offline) ...[
                    const SizedBox(width: 8),
                    TextButton(
                      onPressed: sync.flush,
                      child: const Text('ارفع الآن'),
                    ),
                  ],
                ],
              ),
              if (failed > 0)
                InkWell(
                  onTap: () => setState(() => _expanded = !_expanded),
                  child: Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.error_outline,
                          size: 18,
                          color: scheme.error,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '$failed عملية رفضها السيرفر (راجعها)',
                          style: TextStyle(color: scheme.error, fontSize: 13),
                        ),
                        Icon(
                          _expanded ? Icons.expand_less : Icons.expand_more,
                          size: 18,
                          color: scheme.error,
                        ),
                      ],
                    ),
                  ),
                ),
              if (failed > 0 && _expanded) _buildFailedList(context, failed),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFailedList(BuildContext context, int failedCount) {
    final scheme = Theme.of(context).colorScheme;
    return FutureBuilder<List<PendingOp>>(
      key: ValueKey(failedCount),
      future: _store.failed(),
      builder: (context, snap) {
        final ops = snap.data ?? const <PendingOp>[];
        return ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 260),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final op in ops)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          op.summary,
                          style: TextStyle(
                            color: scheme.onSurface,
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                          ),
                        ),
                        Text(
                          op.error ?? '',
                          style: TextStyle(
                            color: scheme.onSurface.withValues(alpha: 0.7),
                            fontSize: 12,
                          ),
                        ),
                        Row(
                          children: [
                            TextButton(
                              onPressed: () async {
                                await _store.retryFailed(op.id);
                                getIt<SyncService>().flushSoon();
                              },
                              child: const Text('إعادة المحاولة'),
                            ),
                            TextButton(
                              onPressed: () => _store.dismissFailed(op.id),
                              child: const Text('حذف'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
