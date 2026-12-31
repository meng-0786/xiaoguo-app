import 'package:duanju_app/models.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';
import 'support/source_fixture.dart';

Drama _drama(String id, List<String> tags) => Drama(
  id: 'hanxiaoquan:$id',
  source: 'hanxiaoquan',
  sourceId: id,
  title: id,
  tags: tags,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  installSourceFixture();

  test(
    'visibleDramas applies full-tag matching and signature changes',
    () async {
      final store = await openStore();
      final okay = _drama('okay', ['甜宠']);
      final horror = _drama('horror', ['恐怖']);
      final untagged = _drama('untagged', const []);

      expect(
        store.visibleDramas([okay, horror, untagged]).map((d) => d.title),
        ['okay', 'horror', 'untagged'],
      );

      final before = store.contentFilterSignature;
      await store.setBlockedTags(['恐怖', ' 恐怖 ']);
      expect(store.contentFilterSignature, isNot(before));
      expect(
        store.visibleDramas([okay, horror, untagged]).map((d) => d.title),
        ['okay', 'untagged'],
      );

      await store.setHideUntaggedContent(true);
      expect(
        store.visibleDramas([okay, horror, untagged]).map((d) => d.title),
        ['okay'],
      );

      // 关闭内容屏蔽后，带标签的条目恢复显示；隐藏无标签是独立开关。
      await store.setBlockTaggedContent(false);
      expect(
        store.visibleDramas([okay, horror, untagged]).map((d) => d.title),
        ['okay', 'horror'],
      );

      await store.setHideUntaggedContent(false);
      await store.setBlockedTags(const []);
      expect(
        store.visibleDramas([okay, horror, untagged]).map((d) => d.title),
        ['okay', 'horror', 'untagged'],
      );
    },
  );

  test(
    'blocked favourited and watched dramas stay in the library data',
    () async {
      final store = await openStore();
      final horror = _drama('horror', ['恐怖']);
      await store.setBlockedTags(['恐怖']);
      expect(store.isDramaBlockedByTags(horror), isTrue);

      // 筛选只负责展示；这里确认底层记录仍然保留，收藏/历史不被删除。
      await store.toggleFavorite(horror);
      await store.saveWatch(
        WatchEntry(
          drama: horror,
          episode: 1,
          position: 90,
          duration: 180,
          updatedAt: DateTime.now(),
        ),
      );
      expect(store.favorites.any((d) => d.id == horror.id), isTrue);
      expect(store.history.any((e) => e.drama.id == horror.id), isTrue);
      expect(store.isDramaBlockedByTags(horror), isTrue);
    },
  );
}
