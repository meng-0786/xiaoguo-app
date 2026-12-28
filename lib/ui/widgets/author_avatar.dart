import 'package:flutter/material.dart';

import '../../core_bridge.dart';
import '../../models.dart';
import 'cover_image.dart';

/// 作者头像沿用海报缓存与解密链路，兼容加密头像和模块声明的请求方式。
class AuthorAvatar extends StatelessWidget {
  const AuthorAvatar({
    super.key,
    required this.repository,
    required this.source,
    required this.author,
    this.size = 40,
  });

  final AppRepository repository;
  final String source;
  final AuthorProfile author;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final name = author.name.trim();
    final initial = name.isEmpty ? '?' : String.fromCharCode(name.runes.first);
    final placeholder = ColoredBox(
      color: colors.secondaryContainer,
      child: Center(
        child: Text(
          initial.toUpperCase(),
          style: TextStyle(
            color: colors.onSecondaryContainer,
            fontSize: size * .4,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
    );
    final Widget child = author.avatar.trim().isEmpty
        ? placeholder
        : CoverImage(
            repository: repository,
            drama: Drama(
              // 封面请求按 source:id 校验站源；缺少 source 前缀会在进入模块前被拒绝。
              id: '$source:author-avatar:${author.id}',
              source: source,
              title: name,
              cover: author.avatar,
            ),
            placeholder: placeholder,
            retryable: false,
            decodeWidth: (size * 3).round(),
          );
    return ClipOval(
      child: SizedBox.square(dimension: size, child: child),
    );
  }
}
