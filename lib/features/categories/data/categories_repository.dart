import '../../../core/database/app_database.dart';

class CategoriesRepository {
  const CategoriesRepository(this._database);
  final AppDatabase _database;

  Stream<List<FinancialCategory>> watch({String? kind}) =>
      _database.watchCategories(kind: kind);

  Future<void> create({
    required String name,
    required String kind,
    required String necessityType,
  }) =>
      _database.createCategory(
        name: name,
        kind: kind,
        necessityType: necessityType,
      );

  Future<void> archive(String categoryId) =>
      _database.archiveCategory(categoryId);
}
