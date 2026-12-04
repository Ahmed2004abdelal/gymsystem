import 'package:gymsystem/core/di/dependency_injection.dart';
import 'package:gymsystem/core/networking/api_error_handler.dart';
import 'package:gymsystem/core/networking/api_result.dart';
import 'package:gymsystem/core/networking/api_service.dart';
import 'package:gymsystem/core/offline/offline_helper.dart';
import 'package:gymsystem/core/offline/offline_store.dart';
import 'package:gymsystem/core/offline/sync_service.dart';
import 'package:gymsystem/features/register%20screen/data/models/member_details_model.dart';
import 'package:gymsystem/features/register%20screen/data/models/clients%20table/clients_table_model.dart';

class ClientsTableRepo {
  final ApiService _apiService;

  ClientsTableRepo(this._apiService);

  Future<ApiResult<ClientsTableModel>> getClientsTable(
    int pageNumber,
    int pageSize, {
    String? searchTerm,
  }) async {
    try {
      final response = await _apiService.getClientsTable(
        pageNumber,
        pageSize,
        (searchTerm == null || searchTerm.isEmpty) ? null : searchTerm,
      );
      // فتح/تحديث شاشة المشتركين أونلاين = فرصة نزامن الجهاز مع السيرفر
      // (بيمسح الأعضاء اللي اتحذفوا هناك).
      getIt<SyncService>().pullNow();
      return ApiResult.success(response);
    } catch (error) {
      final handler = ErrorHandler.handle(error);
      // أوفلاين: نعرض المشتركين المحفوظين على الجهاز (SQLite).
      final store = OfflineStore.instance;
      if (isOfflineFailure(handler) && store.membersCount.value > 0) {
        try {
          final res = await store.membersPage(
            pageNumber,
            pageSize,
            searchTerm,
          );
          final pages = res.total == 0 ? 1 : (res.total / pageSize).ceil();
          return ApiResult.success(
            ClientsTableModel(
              totalCount: res.total,
              pageNumber: pageNumber,
              pageSize: pageSize,
              totalPages: pages,
              items: res.items.map(MemberDetailsModel.fromJson).toList(),
            ),
          );
        } catch (_) {}
      }
      return ApiResult.failure(handler);
    }
  }
}
