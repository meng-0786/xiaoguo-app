import 'package:duanju_app/local_store.dart';
import 'package:duanju_app/models.dart';
import 'package:duanju_app/ui/app_scope.dart';
import 'package:duanju_app/ui/explore/category_detail_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

class _SortRepository extends FakeRepository {
  final sorts = <String>[];

  @override
  Future<CatalogPage> catalog(
    String source, {
    int page = 1,
    String query = '',
    String category = '',
    String sort = '',
    String lane = '',
    bool force = false,
  }) async {
    sorts.add(sort);
    return CatalogPage([
      drama(
        '$sort-$page',
        title: switch (sort) {
          'hot' => '热度第一',
          'new' => '最新第一',
          _ => '其他排序',
        },
      ),
    ], hasMore: page == 1);
  }
}

void main() {
  testWidgets('带排序的标签进入二级页并可切换排序', (tester) async {
    final repository = _SortRepository();
    late LocalStore store;
    store = await openStore();
    const category = CatalogCategory(
      '83',
      '丝袜',
      sorts: [CatalogSort('hot', '热度最高'), CatalogSort('new', '最近上架')],
    );
    await tester.pumpWidget(
      AppScope(
        repository: repository,
        formFactor: FormFactor.phone,
        child: MaterialApp(
          home: CategoryDetailPage(
            repository: repository,
            store: store,
            source: const SourceSite('tangxin', '糖心Vlog', ''),
            category: category,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('丝袜'), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('category-detail-count')))
          .data,
      startsWith('已加载 '),
    );
    expect(find.text('热度第一'), findsWidgets);
    expect(repository.sorts.last, 'hot');

    // 2026-12-31：排序改成右上角圆钮 + 弹出菜单（像 X 的图四）。
    expect(find.text('热度最高'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('category-detail-sort')));
    await tester.pumpAndSettle();
    expect(find.text('热度最高'), findsOneWidget);
    expect(find.text('最近上架'), findsOneWidget);
    await tester.tap(find.text('最近上架'));
    await tester.pumpAndSettle();
    expect(find.text('最新第一'), findsWidgets);
    expect(find.text('热度第一'), findsNothing);
    expect(repository.sorts.last, 'new');
  });

  test('分类 JSON 保留 sorts，旧分类默认无排序', () {
    final category = CatalogCategory.fromJson({
      'id': '83',
      'name': '丝袜',
      'sorts': [
        {'id': 'hot', 'name': '热度最高'},
        {'id': 'new', 'name': '最近上架'},
      ],
    });
    expect(category.sorts.map((item) => item.id), ['hot', 'new']);
    expect(
      CatalogCategory.fromJson({'id': 'old', 'name': '旧分类'}).sorts,
      isEmpty,
    );
  });
}
