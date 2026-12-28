import 'package:duanju_app/ui/app_scope.dart';
import 'package:duanju_app/ui/widgets/drama_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

Widget _poster({
  required String tag,
  required String badge,
  required double width,
}) => AppScope(
  repository: FakeRepository(),
  formFactor: FormFactor.phone,
  child: MaterialApp(
    home: Scaffold(
      body: Center(
        child: SizedBox(
          width: width,
          child: ProgressPoster(
            drama: drama('badge', title: '对齐测试'),
            progress: null,
            caption: '未观看',
            tag: tag,
            badge: badge,
            onTap: () {},
          ),
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets('追剧卡片站源标题与集数更新角标同排居中对齐', (tester) async {
    await tester.pumpWidget(
      _poster(tag: '野果', badge: '1 集更新', width: 112),
    );
    await tester.pump();

    final tag = tester.getRect(
      find.byKey(const ValueKey('poster-source-tag')),
    );
    final badge = tester.getRect(
      find.byKey(const ValueKey('poster-update-badge')),
    );
    expect(tag.center.dy, closeTo(badge.center.dy, 0.01));
    expect(tag.left, lessThan(badge.left));
    expect(tag.right, lessThanOrEqualTo(badge.left));
    expect(tester.takeException(), isNull);
  });

  testWidgets('窄卡片和长角标也保持同一行且不溢出', (tester) async {
    await tester.pumpWidget(
      _poster(tag: '很长的站源名', badge: '12 集更新 · 第2季已上线', width: 88),
    );
    await tester.pump();

    final tag = tester.getRect(
      find.byKey(const ValueKey('poster-source-tag')),
    );
    final badge = tester.getRect(
      find.byKey(const ValueKey('poster-update-badge')),
    );
    expect(tag.center.dy, closeTo(badge.center.dy, 0.01));
    expect(tag.right, lessThanOrEqualTo(badge.left));
    expect(tester.takeException(), isNull);
  });
}
