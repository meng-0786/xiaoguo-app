import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app_language.dart';
import '../settings/source_qr_scan.dart';

typedef SourceImportTextCallback =
    Future<bool> Function(String text, String group);

/// 2026-12-30 晚：按 HGhubX「导入视频源」面板（图5）做的通用导入卡片。
/// 四宫格（局域网互传 / 扫码 / 粘贴 / 文件）+ 分组选择 + 文本框 + 导入 / 取消。
/// 既用于已安装页顶部「导入视频源」弹出的底部窗口，也用于「手动」页签。
class SourceImportPanel extends StatefulWidget {
  const SourceImportPanel({
    super.key,
    required this.groups,
    required this.onImportText,
    required this.onPickFile,
    required this.onLan,
    this.onCancel,
  });
  final List<String> groups;
  final SourceImportTextCallback onImportText;
  final Future<void> Function(String group) onPickFile;
  final Future<void> Function(String group) onLan;
  final VoidCallback? onCancel;

  @override
  State<SourceImportPanel> createState() => _SourceImportPanelState();
}

class _SourceImportPanelState extends State<SourceImportPanel> {
  final _controller = TextEditingController();
  String _group = '';
  bool _busy = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _guard(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(SnackBar(content: Text('$error')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _paste() async {
    String? text;
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      text = data?.text;
    } catch (_) {}
    if (!mounted) return;
    if (text == null || text.trim().isEmpty) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text(tr('剪贴板是空的，请先复制站源分享或链接'))));
      return;
    }
    _controller.text = text.trim();
    setState(() {});
  }

  Future<void> _scan() async {
    if (_busy) return;
    final text = await scanSourceQrText(context);
    if (!mounted || text == null || text.trim().isEmpty) return;
    _controller.text = text.trim();
    setState(() {});
  }

  Future<void> _pickGroup() async {
    final options = <String>['', ...widget.groups];
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      useRootNavigator: true,
      builder: (sheet) => SafeArea(
        top: false,
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
              child: Text(
                tr('选择分组'),
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            for (final group in options)
              ListTile(
                key: ValueKey('import-group-${group.isEmpty ? 'none' : group}'),
                leading: Icon(
                  group == _group
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_unchecked_rounded,
                ),
                title: Text(group.isEmpty ? tr('不指定') : group),
                onTap: () => Navigator.pop(sheet, group),
              ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
    if (picked != null && mounted) setState(() => _group = picked);
  }

  Future<void> _submit() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      final ok = await widget.onImportText(text, _group);
      if (ok && mounted) {
        _controller.clear();
        setState(() {});
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(SnackBar(content: Text('$error')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(18);
    ButtonStyle actionStyle() => OutlinedButton.styleFrom(
      minimumSize: const Size(0, 42),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      shape: const StadiumBorder(),
      side: BorderSide(color: colors.outlineVariant),
      foregroundColor: colors.onSurface,
      textStyle: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
    );
    Widget actionButton({
      required Key key,
      required IconData icon,
      required String label,
      required VoidCallback? onPressed,
    }) => OutlinedButton.icon(
      key: key,
      onPressed: _busy ? null : onPressed,
      style: actionStyle(),
      icon: Icon(icon, size: 16),
      label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.alphaBlend(
              colors.primary.withValues(alpha: 0.08),
              colors.surfaceContainerLow,
            ),
            colors.surfaceContainerLow,
            Color.alphaBlend(
              colors.tertiary.withValues(alpha: 0.06),
              colors.surfaceContainerLow,
            ),
          ],
        ),
        borderRadius: radius,
        border: Border.all(color: colors.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            tr('导入视频源'),
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, constraints) {
              final gap = 8.0;
              final width = (constraints.maxWidth - gap) / 2;
              return Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  SizedBox(
                    width: width,
                    child: actionButton(
                      key: const ValueKey('import-lan-button'),
                      icon: Icons.devices_other_rounded,
                      label: tr('局域网互传'),
                      onPressed: () => _guard(() => widget.onLan(_group)),
                    ),
                  ),
                  SizedBox(
                    width: width,
                    child: actionButton(
                      key: const ValueKey('import-scan-button'),
                      icon: Icons.qr_code_scanner_rounded,
                      label: tr('扫码'),
                      onPressed: _scan,
                    ),
                  ),
                  SizedBox(
                    width: width,
                    child: actionButton(
                      key: const ValueKey('import-paste-button'),
                      icon: Icons.content_paste_rounded,
                      label: tr('粘贴'),
                      onPressed: _busy ? null : _paste,
                    ),
                  ),
                  SizedBox(
                    width: width,
                    child: actionButton(
                      key: const ValueKey('import-file-button'),
                      icon: Icons.description_outlined,
                      label: tr('文件'),
                      onPressed: () => _guard(() => widget.onPickFile(_group)),
                    ),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 6),
          InkWell(
            key: const ValueKey('import-group-picker'),
            borderRadius: BorderRadius.circular(12),
            onTap: _busy ? null : _pickGroup,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
              child: Row(
                children: [
                  Text(
                    tr('分组'),
                    style: TextStyle(fontSize: 13.5, color: colors.onSurface),
                  ),
                  const Spacer(),
                  Text(
                    _group.isEmpty ? tr('不指定') : _group,
                    style: TextStyle(
                      fontSize: 13.5,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    Icons.expand_more_rounded,
                    size: 18,
                    color: colors.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 4),
          TextField(
            key: const ValueKey('import-text-field'),
            controller: _controller,
            minLines: 3,
            maxLines: 5,
            style: TextStyle(fontSize: 14, color: colors.onSurface),
            decoration: InputDecoration(
              hintText: tr('粘贴视频源分享链接、JSON 或订阅地址'),
              hintStyle: TextStyle(
                fontSize: 13.5,
                color: colors.onSurfaceVariant,
              ),
              filled: true,
              fillColor: colors.surfaceContainerHighest,
              contentPadding: const EdgeInsets.all(12),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide.none,
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide.none,
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(color: colors.primary, width: 1.4),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: FilledButton(
                  key: const ValueKey('import-submit'),
                  onPressed: _busy ? null : _submit,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(44),
                    shape: const StadiumBorder(),
                    textStyle: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  child: _busy
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(tr('导入')),
                ),
              ),
              if (widget.onCancel != null) ...[
                const SizedBox(width: 8),
                OutlinedButton(
                  key: const ValueKey('import-cancel'),
                  onPressed: _busy ? null : widget.onCancel,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(64, 44),
                    shape: const StadiumBorder(),
                    side: BorderSide(color: colors.outlineVariant),
                    foregroundColor: colors.onSurface,
                  ),
                  child: Text(tr('取消')),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
