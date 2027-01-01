import 'dart:async';

import 'package:duanju_app/models.dart';
import 'package:duanju_app/ranking_models.dart';
import 'package:duanju_app/source_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

class _TopicRepository extends FakeRepository {
  @override
  CatalogPage pageFor(String source, String category, String query, int page) =>
      CatalogPage(
        [drama('p$page', source: source, category: '都市')],
        hasMore: true,
        page: page,
      );
}

class _EarlyFailureRepository extends FakeRepository {
  final cachedCompleter = Completer<CatalogPage>();

  @override
  Future<CatalogPage> cached(
    String source, {
    String category = '',
    String sort = '',
  }) => cachedCompleter.future;

  @override
  Future<List<RankingBoard>> rankingBoards() =>
      Future<List<RankingBoard>>.error(StateError('boards failed'));

  @override
  Future<List<CatalogCategory>> categories(
    String source, {
    bool force = false,
  }) => Future<List<CatalogCategory>>.error(StateError('remote failed'));
}

void main() {
  test('categories normalize remote names and add cached topics', () async {
    final repository = FakeRepository()
      ..categoryList = const [
        CatalogCategory.all,
        CatalogCategory('short_play', '真人剧'),
        CatalogCategory('comic', 'AI成人漫剧'),
        CatalogCategory('comic_again', 'AI漫剧'),
      ]
      ..cachedPages['hanxiaoquan|'] = CatalogPage([
        drama('1', category: '都市'),
        drama('2', category: '成长'),
        drama('3', category: 'AI 漫剧'),
        drama('4', source: 'huangdou', category: '甜宠'),
      ]);
    final catalog = SourceCatalog(repository, SourceSite.byId('hanxiaoquan'));
    await catalog.loadCategories();
    expect(
      [for (final category in catalog.categories) category.id],
      ['', 'short_play', 'comic', 'local:成长', 'local:都市'],
    );
    expect(catalog.categories[2].name, 'AI 漫剧');
  });

  test('server topics replace the cached topics', () async {
    final repository = FakeRepository()
      ..categoryList = const [
        CatalogCategory.all,
        CatalogCategory('short_play', '真人剧'),
        CatalogCategory('tag:cate_96', '甜宠'),
        CatalogCategory('tag:cate_1', '都市'),
      ]
      ..cachedPages['hanxiaoquan|'] = CatalogPage([
        drama('1', category: '都市'),
        drama('2', category: '成长'),
      ]);
    final catalog = SourceCatalog(repository, SourceSite.byId('hanxiaoquan'));
    await catalog.loadCategories();
    expect(
      [for (final category in catalog.categories) category.id],
      ['', 'short_play', 'tag:cate_96', 'tag:cate_1'],
    );
  });

  test('MissAV 的 tag- 标签分类不会再从剧库反推出已删除的日本AV', () async {
    final repository = FakeRepository()
      ..categoryList = const [
        CatalogCategory.all,
        CatalogCategory('tag-0002', '独家'),
        CatalogCategory('tag-0004', '单体作品'),
      ]
      ..cachedPages['hanxiaoquan|'] = CatalogPage([
        drama('1', category: '日本AV'),
        drama('2', category: '旧分类'),
      ]);
    final catalog = SourceCatalog(repository, SourceSite.byId('hanxiaoquan'));
    await catalog.loadCategories();
    expect(
      [for (final category in catalog.categories) category.id],
      ['', 'tag-0002', 'tag-0004'],
    );
    expect(
      catalog.categories.any((category) => category.name == '日本AV'),
      isFalse,
    );
    expect(catalog.categories.any((category) => category.local), isFalse);
  });

  test('a cached topic lists every remembered drama in it', () async {
    final repository = _TopicRepository()
      ..cachedPages['hanxiaoquan|'] = CatalogPage([
        drama('1', category: '都市'),
        drama('2', category: '成长'),
      ]);
    final catalog = SourceCatalog(repository, SourceSite.byId('hanxiaoquan'));
    await catalog.loadCategories();
    final topic = catalog.categories.last;
    expect(topic.local, isTrue);

    final page = await catalog.fetch(topic);
    expect(repository.catalogRequests, ['hanxiaoquan|||1']);
    expect(
      [for (final item in page.items) item.id],
      ['hanxiaoquan:1', 'hanxiaoquan:p1'],
    );
    expect(page.hasMore, isTrue);
  });

  test('search pages only where the source searches by page', () async {
    final repository = _TopicRepository();
    final huangdou = await SourceCatalog(
      repository,
      const SourceSite('huangdou', '黄豆', '精选短剧'),
    ).search('剧名');
    final hanxiaoquan = await SourceCatalog(
      repository,
      SourceSite.byId('hanxiaoquan'),
    ).search('剧名', page: 2);
    expect(huangdou.hasMore, isFalse);
    expect(hanxiaoquan.hasMore, isTrue);
    expect(repository.catalogRequests, ['huangdou||剧名|1', 'hanxiaoquan||剧名|2']);
  });

  test(
    'early concurrent failures do not become unhandled zone errors',
    () async {
      final unhandled = <Object>[];
      final repository = _EarlyFailureRepository();
      final catalog = SourceCatalog(repository, SourceSite.byId('hanxiaoquan'));
      Object? caught;

      await runZonedGuarded(() async {
        final loading = catalog.loadCategories();
        await Future<void>.delayed(Duration.zero);
        repository.cachedCompleter.complete(CatalogPage(const []));
        try {
          await loading;
        } catch (error) {
          caught = error;
        }
      }, (error, _) => unhandled.add(error));

      expect(unhandled, isEmpty);
      expect(caught, isA<StateError>());
    },
  );

  test(
    'search forwards selected search category and parses source metadata',
    () async {
      final site = SourceSite.fromJson({
        'id': 'hanxiaoquan',
        'name': '红果',
        'description': '短剧',
        'available': true,
        'search': true,
        'searchCategories': [
          {'id': 'short_play', 'name': '短剧'},
          {'id': 'listen', 'name': '听书'},
          {'id': 'novel', 'name': '小说'},
          {'id': '', 'name': '忽略'},
        ],
      });
      expect(
        [for (final item in site.searchCategories) '${item.id}:${item.name}'],
        ['short_play:短剧', 'listen:听书', 'novel:小说'],
      );
      final repository = _TopicRepository();
      await SourceCatalog(
        repository,
        site,
      ).search('斗破', page: 2, category: 'novel');
      expect(repository.catalogRequests, ['hanxiaoquan|novel|斗破|2']);
    },
  );
}
