import 'package:duanju_app/models.dart';
import 'package:duanju_app/ui/app_scope.dart';
import 'package:duanju_app/ui/author/author_page.dart';
import 'package:duanju_app/ui/detail/detail_page.dart';
import 'package:duanju_app/ui/widgets/author_avatar.dart';
import 'package:duanju_app/ui/widgets/cover_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

void main() {
  test('作者字段兼容对象和旧昵称字符串，并在合并时保留', () {
    final drama = Drama.fromJson({
      'id': 'hanxiaoquan:a',
      'title': '帖子',
      'author': {
        'id': 'u1',
        'name': '作者甲',
        'avatar': 'https://example.invalid/avatar.jpg',
        'bio': '简介',
        'stats': [
          {'label': '关注', 'value': 5},
        ],
      },
    });
    expect(drama.author?.id, 'u1');
    expect(drama.author?.stats.single.value, '5');
    final restored = Drama.fromJson(drama.toJson());
    expect(restored.author?.avatar, 'https://example.invalid/avatar.jpg');
    final merged = Drama.fromJson({
      'id': 'hanxiaoquan:a',
      'title': '帖子更新',
    }).merge(drama);
    expect(merged.author?.name, '作者甲');
    final legacy = Drama.fromJson({'id': 'old:a', 'author': '旧作者'});
    expect(legacy.author?.name, '旧作者');
    expect(legacy.author?.hasIdentity, isFalse);
  });

  testWidgets('作者主页显示资料和帖子并可翻页', (tester) async {
    final repository = FakeRepository();
    final store = await openStore();
    await store.setPlaybackPreferences(
      store.playbackPreferences.copyWith(preopen: false),
    );
    const profile = AuthorProfile(
      id: 'u1',
      name: '作者甲',
      bio: '分享日常',
      stats: [AuthorStat('关注', '5'), AuthorStat('粉丝', '12')],
    );
    repository.authorProfiles['hanxiaoquan|u1'] = profile;
    final first = Drama(
      id: 'hanxiaoquan:post-1',
      source: 'hanxiaoquan',
      title: '作者帖子一',
      author: profile,
    );
    final second = Drama(
      id: 'hanxiaoquan:post-2',
      source: 'hanxiaoquan',
      title: '作者帖子二',
      author: profile,
    );
    repository.authorPages['hanxiaoquan|u1|1'] = CatalogPage([
      first,
    ], hasMore: true);
    repository.authorPages['hanxiaoquan|u1|2'] = CatalogPage([second]);
    await tester.pumpWidget(
      AppScope(
        repository: repository,
        formFactor: FormFactor.phone,
        child: MaterialApp(
          home: AuthorPage(
            repository: repository,
            store: store,
            source: SourceSite.byId('hanxiaoquan'),
            initial: profile,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('作者甲'), findsWidgets);
    expect(find.textContaining('ID：u1'), findsOneWidget);
    expect(find.text('分享日常'), findsOneWidget);
    expect(find.textContaining('关注  5'), findsOneWidget);
    expect(find.text('作者帖子一'), findsWidgets);
    expect(
      repository.authorRequests.any((r) => r.startsWith('info|hanxiaoquan|u1')),
      isTrue,
    );
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -700));
    await tester.pumpAndSettle();
    expect(find.text('作者帖子二'), findsWidgets);
    expect(
      repository.authorRequests.any((r) => r.startsWith('page|hanxiaoquan|u1|2')),
      isTrue,
    );
  });

  testWidgets('详情点击作者头像进入作者主页', (tester) async {
    final repository = FakeRepository();
    final store = await openStore();
    const profile = AuthorProfile(id: 'u1', name: '作者甲');
    final initial = Drama(
      id: 'hanxiaoquan:with-author',
      source: 'hanxiaoquan',
      title: '带作者的帖子',
      author: profile,
    );
    repository.authorProfiles['hanxiaoquan|u1'] = profile;
    repository.authorPages['hanxiaoquan|u1'] = CatalogPage([initial]);
    await tester.pumpWidget(
      AppScope(
        repository: repository,
        formFactor: FormFactor.phone,
        child: MaterialApp(
          home: DetailPage(store: store, drama: initial),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(find.byKey(const ValueKey('detail-author')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('detail-author')));
    await tester.pumpAndSettle();
    expect(find.byType(AuthorPage), findsOneWidget);
    expect(find.byKey(const ValueKey('author-profile-header')), findsOneWidget);
    expect(find.textContaining('ID：u1'), findsWidgets);
  });

  testWidgets('作者头像封面请求带站源前缀', (tester) async {
    final repository = FakeRepository();
    await tester.pumpWidget(
      AppScope(
        repository: repository,
        formFactor: FormFactor.phone,
        child: MaterialApp(
          home: AuthorAvatar(
            repository: repository,
            source: 'haijiao',
            author: const AuthorProfile(
              id: 'u1',
              name: '作者甲',
              avatar: 'http://127.0.0.1:8765/cover?u=avatar.txt',
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final cover = tester.widget<CoverImage>(find.byType(CoverImage));
    expect(cover.drama.id, 'haijiao:author-avatar:u1');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
