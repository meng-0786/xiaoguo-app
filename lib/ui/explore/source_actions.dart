import 'package:flutter/material.dart';

import '../../app_language.dart';
import '../../local_store.dart';
import '../../models.dart';
import '../search/search_page.dart';
import '../shell/app_shell.dart';
import 'all_sources_sheet.dart';

Future<void> pickSource(BuildContext anchor, LocalStore store) async {
  final value = await showAllSourcesSheet(anchor, store);
  if (value == null || value == store.source) return;
  try {
    await store.setSource(value);
  } catch (_) {
    if (!anchor.mounted) return;
    ScaffoldMessenger.maybeOf(
      anchor,
    )?.showSnackBar(SnackBar(content: Text(tr('未能切换站源，请重试'))));
  }
}

Future<void> openSearch(
  BuildContext context,
  LocalStore store,
  SourceSite source, {
  String query = '',
  bool currentSourceOnly = false,
}) => openPage<void>(
  context,
  (_) => SearchPage(
    store: store,
    source: source,
    query: query,
    currentSourceOnly: currentSourceOnly,
  ),
);
