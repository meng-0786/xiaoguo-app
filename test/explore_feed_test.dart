import 'package:duanju_app/explore_feed.dart';
import 'package:duanju_app/local_store.dart';
import 'package:duanju_app/models.dart';
import 'package:duanju_app/ranking_models.dart';
import 'package:duanju_app/restricted_mode.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';
import 'support/source_fixture.dart';

class _RefreshTrackingRepository extends FakeRepository {
  final categoryForces = <bool>[];

  @override
  Future<List<CatalogCategory>> categories(
    String source, {
    bool force = false,
  }) {
    categoryForces.add(force);
    return super.categories(source, force: force);
  }
}

Future<ExploreFeed> _open(
  FakeRepository repository, [
  Future<void> Function(LocalStore store)? prepare,
]) async {
  final store = await openStore();
  await prepare?.call(store);
  final explore = ExploreFeed(repository, store);
  addTearDown(explore.dispose);
  await pumpEventQueue();
  return explore;
}

List<String> _titles(ExploreFeed explore) => [
  for (final item in explore.items) item.title,
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('hanxiaoquan opens on picks with the first one featured', () async {
    final explore = await _open(FakeRepository());
    expect(explore.source?.id, 'hanxiaoquan');
    expect(
      [for (final tab in explore.tabs) tab.id],
      [recommendTab.id, '', 'short_play', 'local:未分类'],
    );
    expect(explore.recommending, isTrue);
    expect(explore.featured?.title, '推荐剧一');
    expect(_titles(explore), ['推荐剧二', '推荐剧三']);
  });

  test('recent watching takes the lead on the first tab only', () async {
    final explore = await _open(
      FakeRepository(),
      (store) => store.saveWatch(watching(drama('w'), episode: 4)),
    );
    expect(explore.resume?.episode, 4);
    expect(explore.featured, isNull);
    expect(_titles(explore), ['推荐剧一', '推荐剧二', '推荐剧三']);

    explore.select('short_play');
    await pumpEventQueue();
    expect(explore.resume, isNull);
    expect(_titles(explore), ['分类short_play']);
  });

  test('disabling explore banner hides resume and featured cards', () async {
    final explore = await _open(
      FakeRepository(),
      (store) async {
        await store.setExploreBanner(false);
        await store.saveWatch(watching(drama('w'), episode: 4));
      },
    );
    expect(explore.resume, isNull);
    expect(explore.featured, isNull);
    expect(_titles(explore), ['推荐剧一', '推荐剧二', '推荐剧三']);

    await explore.store.setExploreBanner(true);
    expect(explore.resume?.episode, 4);

    await explore.store.clearHistory();
    expect(explore.featured?.title, '推荐剧一');
    expect(_titles(explore), ['推荐剧二', '推荐剧三']);

    await explore.store.setExploreBanner(false);
    expect(explore.featured, isNull);
    expect(_titles(explore), ['推荐剧一', '推荐剧二', '推荐剧三']);
  });

  test(
    'a visited tab comes back with its list, without asking again',
    () async {
      final repository = FakeRepository();
      final explore = await _open(repository);
      final picks = explore.feed;
      final requests = repository.recommendRequests.length;

      explore.select('short_play');
      await pumpEventQueue();
      expect(_titles(explore), ['分类short_play']);

      explore.select(recommendTab.id);
      expect(explore.feed, same(picks));
      expect(_titles(explore), ['推荐剧二', '推荐剧三']);
      await pumpEventQueue();
      expect(repository.recommendRequests.length, requests);
    },
  );

  test('refresh forces the current tab only', () async {
    final repository = FakeRepository();
    final explore = await _open(repository);
    await explore.refresh();
    expect(repository.recommendRequests.last, (more: false, force: true));

    explore.select('short_play');
    await pumpEventQueue();
    await explore.refresh();
    expect(
      repository.catalogRequests.where((request) => request.endsWith('!')),
      ['hanxiaoquan|short_play||1!'],
    );
  });

  test(
    'neighbors of a loaded tab are fetched ahead on their own lane',
    () async {
      final repository = FakeRepository();
      final explore = await _open(repository);
      expect(repository.catalogRequests, [
        'hanxiaoquan|||1',
        'hanxiaoquan|short_play||1',
      ]);

      explore.select('');
      expect(explore.feed!.loading, isFalse);
      expect(_titles(explore), ['分类']);
      await pumpEventQueue();
      expect(repository.catalogRequests, [
        'hanxiaoquan|||1',
        'hanxiaoquan|short_play||1',
        'hanxiaoquan|||1',
      ]);
      expect(repository.catalogLanes, ['ahead', 'ahead', 'ahead']);
    },
  );

  test('ranking boards of this source follow all, with their ranks', () async {
    final repository = FakeRepository()
      ..boardList = const [
        RankingBoard(id: 'hanxiaoquan-hot', source: 'hanxiaoquan', name: '总热播榜'),
        RankingBoard(id: 'huangdou-all', source: 'huangdou', name: '总榜'),
      ];
    final explore = await _open(repository);
    final tabs = explore.tabs;
    expect(
      [for (final tab in tabs) tab.name],
      ['推荐', '全部', '总热播榜', '真人剧', '未分类'],
    );
    expect(explore.resume, isNull);

    explore.select(tabs[2].id);
    await pumpEventQueue();
    expect(explore.featured, isNull);
    expect(_titles(explore), ['hanxiaoquan-hot第1名', 'hanxiaoquan-hot第2名']);
    await explore.feed!.loadMore();
    expect(
      [for (final item in explore.items) explore.rankOf(item)],
      [1, 2, 3, 4],
    );
    await explore.refresh();
    expect(repository.rankingRequests, [
      'hanxiaoquan-hot|1',
      'hanxiaoquan-hot|2',
      'hanxiaoquan-hot|1!',
    ]);

    explore.select('short_play');
    await pumpEventQueue();
    expect(explore.rankOf(explore.items.single), isNull);
  });

  test('turning the source off moves on, then back when it returns', () async {
    late LocalStore store;
    final explore = await _open(FakeRepository(), (value) async {
      store = value;
    });
    await store.setSourceEnabled('hanxiaoquan', false);
    await pumpEventQueue();
    expect(explore.source?.id, allSourcesEnabled ? 'guipian' : null);
    expect(explore.feed == null, !allSourcesEnabled);

    await store.setSourceEnabled('hanxiaoquan', true);
    await pumpEventQueue();
    expect(explore.source?.id, 'hanxiaoquan');
    expect(explore.featured?.title, '推荐剧一');
  });

  test('loaded and updated dramas refresh saved records', () async {
    final repository = FakeRepository();
    late LocalStore store;
    final explore = await _open(repository, (value) async {
      store = value;
      await store.toggleFavorite(drama('r1', title: '旧名'));
    });
    expect(store.favorites.single.title, '推荐剧一');

    repository.catalogUpdates.publish(drama('r2', title: '新名'));
    await pumpEventQueue();
    expect(_titles(explore), ['新名', '推荐剧三']);
  });

  test('switching sources does not reuse cached resume from another source', () async {
    if (!allSourcesEnabled) return;
    late LocalStore store;
    final explore = await _open(FakeRepository(), (value) async {
      store = value;
      await store.setSource('hanxiaoquan');
      await store.saveWatch(watching(drama('h1', source: 'hanxiaoquan'), episode: 3));
    });
    expect(explore.source?.id, 'hanxiaoquan');
    expect(explore.resume?.drama.source, 'hanxiaoquan');

    await store.setSource('guipian');
    await pumpEventQueue();
    expect(explore.source?.id, 'guipian');
    expect(explore.resume, isNull);
  });

  test('updating the active module refreshes categories and first page', () async {
    final repository = _RefreshTrackingRepository();
    final explore = await _open(repository);
    expect(explore.featured?.title, '推荐剧一');
    expect(_titles(explore), ['推荐剧二', '推荐剧三']);

    repository.recommended = [
      drama('r4', title: '更新后的推荐一'),
      drama('r5', title: '更新后的推荐二'),
    ];
    repository.moduleUpdates.publish('hanxiaoquan');
    await pumpEventQueue();

    expect(repository.categoryForces.last, isTrue);
    expect(repository.recommendRequests.last, (more: false, force: true));
    expect(explore.featured?.title, '更新后的推荐一');
    expect(_titles(explore), ['更新后的推荐二']);
  });

  test('updating an inactive module forces a refresh when switching to it', () async {
    if (!allSourcesEnabled) return;
    restrictedEnabled.value = true;
    addTearDown(() => restrictedEnabled.value = false);
    final repository = _RefreshTrackingRepository();
    late LocalStore store;
    final explore = await _open(repository, (value) async {
      store = value;
    });
    final before = repository.catalogRequests.length;

    repository.moduleUpdates.publish('guipian');
    await pumpEventQueue();
    expect(repository.catalogRequests.length, before);

    await store.setSource('guipian');
    await pumpEventQueue();
    expect(explore.source?.id, 'guipian');
    expect(repository.categoryForces.last, isTrue);
    expect(
      repository.catalogRequests.any(
        (request) => request.startsWith('guipian|') && request.endsWith('!'),
      ),
      isTrue,
    );
  });
}
