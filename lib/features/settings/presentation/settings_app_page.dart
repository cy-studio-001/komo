import 'dart:convert';
import 'dart:io';

import 'package:enough_convert/enough_convert.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/repositories/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/logger.dart';
import '../../../shared/widgets/settings_section.dart';
import '../../bookshelf/presentation/bookshelf_controller.dart';
import '../../library/presentation/library_page.dart';
import '../data/backup_service.dart';
import '../domain/app_settings.dart';
import '../domain/settings_keys.dart';
import 'settings_controller.dart';
import 'settings_page.dart';

class SettingsAppPage extends ConsumerStatefulWidget {
  const SettingsAppPage({super.key});

  @override
  ConsumerState<SettingsAppPage> createState() => _SettingsAppPageState();
}

class _SettingsAppPageState extends ConsumerState<SettingsAppPage> {
  // 缓存大小查询只创建一次，避免 rebuild 重复查库。
  Future<int>? _cacheFuture;

  @override
  void initState() {
    super.initState();
    _cacheFuture = ref.read(appDatabaseProvider).cacheSize();
  }

  void _refreshCache() {
    setState(() {
      _cacheFuture = ref.read(appDatabaseProvider).cacheSize();
    });
  }

  @override
  Widget build(BuildContext context) {
    final AppSettings s = ref.watch(settingsProvider);
    final SettingsNotifier notifier = ref.read(settingsProvider.notifier);
    void set(String key, Object? value) => notifier.set(key, value);

    return SettingsScaffold(
      title: '软件设置',
      actions: <Widget>[
        TextButton(
          onPressed: () => notifier.resetSection(SettingsSections.app),
          child: const Text('恢复默认'),
        ),
      ],
      children: <Widget>[
        SettingsSection(
          title: '启动与书架',
          children: <Widget>[
            SettingsChoiceTile<String>(
              title: '启动页',
              options: const <String, String>{'shelf': '书架', 'last': '上次阅读'},
              value: s.startupPage,
              onChanged: (String v) => set(SettingsKeys.startupPage, v),
            ),
            SettingsChoiceTile<String>(
              title: '书架布局',
              options: const <String, String>{'grid': '网格', 'list': '列表'},
              value: s.shelfLayout,
              onChanged: (String v) => set(SettingsKeys.shelfLayout, v),
            ),
            SettingsSliderTile(
              title: '封面大小',
              value: s.shelfCoverSize,
              min: 88,
              max: 180,
              divisions: 23,
              label: '${s.shelfCoverSize.toStringAsFixed(0)} dp',
              onChanged: (double v) => set(SettingsKeys.shelfCoverSize, v),
            ),
            SettingsChoiceTile<BookSortKey>(
              title: '默认排序',
              options: <BookSortKey, String>{
                for (final BookSortKey k in BookSortKey.values) k: k.label,
              },
              value: s.shelfSort,
              onChanged: (BookSortKey v) {
                set(SettingsKeys.shelfSort, v.id);
                ref.read(shelfFilterProvider.notifier).setSort(v);
              },
            ),
          ],
        ),
        const SettingsSection(
          title: '语言',
          children: <Widget>[
            SettingsValueTile(
              title: '界面语言',
              subtitle: '更多语言支持将在后续版本提供',
              value: '简体中文',
            ),
          ],
        ),
        SettingsSection(
          title: '备份与恢复',
          description: '导出为可读 JSON，包含书库、书籍元数据、书源、阅读进度与全部设置。书籍文件本身不包含在内。',
          children: <Widget>[
            SettingsValueTile(
              title: '导出备份',
              subtitle: '保存到本地文件',
              value: 'JSON',
              onTap: () => _export(context, ref),
            ),
            SettingsValueTile(
              title: '从备份恢复',
              subtitle: '合并导入，不会清空现有数据',
              value: '导入',
              onTap: () => _import(context, ref),
            ),
          ],
        ),
        SettingsSection(
          title: '缓存管理',
          children: <Widget>[
            FutureBuilder<int>(
              future: _cacheFuture,
              builder: (BuildContext context, AsyncSnapshot<int> snapshot) =>
                  SettingsValueTile(
                title: '章节缓存占用',
                value: snapshot.hasData ? formatBytes(snapshot.data!) : '统计中…',
              ),
            ),
            SettingsValueTile(
              title: '清空章节缓存',
              subtitle: '不影响书架、目录与阅读进度',
              value: '清理',
              onTap: () async {
                final ScaffoldMessengerState messenger =
                    ScaffoldMessenger.of(context);
                await ref.read(appDatabaseProvider).clearChapterCache();
                if (!mounted) return;
                _refreshCache();
                messenger.showSnackBar(const SnackBar(content: Text('缓存已清理')));
              },
            ),
          ],
        ),
        SettingsSection(
          title: '日志',
          description: '日志只保存在内存中，最多 500 条，退出应用即清空。',
          children: <Widget>[
            SettingsChoiceTile<String>(
              title: '日志级别',
              options: const <String, String>{
                'debug': '调试',
                'info': '常规',
                'warn': '警告',
                'error': '错误',
              },
              value: s.str(SettingsKeys.logLevel),
              onChanged: (String v) => set(SettingsKeys.logLevel, v),
            ),
            SettingsValueTile(
              title: '导出日志',
              subtitle: '用于反馈问题',
              value: '${log.entries.length} 条',
              onTap: () async {
                final ScaffoldMessengerState messenger =
                    ScaffoldMessenger.of(context);
                final String? path = await FilePicker.platform.saveFile(
                  dialogTitle: '导出日志',
                  fileName:
                      'komo-log-${DateTime.now().millisecondsSinceEpoch}.txt',
                );
                if (path == null) return;
                await File(path).writeAsString(log.export());
                if (!mounted) return;
                messenger.showSnackBar(SnackBar(content: Text('日志已保存到 $path')));
              },
            ),
            SettingsValueTile(
              title: '查看最近日志',
              subtitle: log.entries.isEmpty ? '暂无日志' : log.entries.last.message,
              value: '',
              onTap: () => _showLogs(context),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _export(BuildContext context, WidgetRef ref) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final String json = await ref.read(backupServiceProvider).exportJson();
    // 导出必须用 UTF-8 字节，避免中文被截断。
    final Uint8List bytes = utf8.encode(json);
    final String? path = await FilePicker.platform.saveFile(
      dialogTitle: '导出备份',
      fileName: 'komo-backup-${DateTime.now().millisecondsSinceEpoch}.json',
      bytes: bytes,
    );
    if (path == null) return;
    // Android 的 saveFile 只返回路径、不写内容，需要自行落盘。
    final File file = File(path);
    if (!await file.exists() || await file.length() != bytes.length) {
      await file.writeAsBytes(bytes, flush: true);
    }
    if (!mounted) return;
    messenger.showSnackBar(SnackBar(content: Text('已导出到 $path')));
  }

  Future<void> _import(BuildContext context, WidgetRef ref) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final FilePickerResult? result = await FilePicker.platform.pickFiles(
      dialogTitle: '选择备份文件',
      type: FileType.custom,
      allowedExtensions: <String>['json'],
    );
    final String? path = result?.files.single.path;
    if (path == null) return;
    try {
      final String text = _decodeBackupFile(path);
      final BackupResult summary =
          await ref.read(backupServiceProvider).importJson(text);
      ref.invalidate(librariesProvider);
      ref.invalidate(shelfBooksProvider);
      ref.invalidate(allSourcesProvider);
      if (!context.mounted) return;
      await showDialog<void>(
        context: context,
        builder: (BuildContext dialogContext) => AlertDialog(
          title: const Text('恢复完成'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(summary.describe()),
              if (summary.warnings.isNotEmpty) ...<Widget>[
                const SizedBox(height: Space.m),
                for (final String warning in summary.warnings.take(6))
                  Text('· $warning', style: dialogContext.texts.labelSmall),
              ],
            ],
          ),
          actions: <Widget>[
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('好'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text('恢复失败：$e')));
    }
  }

  String _decodeBackupFile(String path) {
    final Uint8List bytes = File(path).readAsBytesSync();
    if (bytes.length >= 3 &&
        bytes[0] == 0xEF &&
        bytes[1] == 0xBB &&
        bytes[2] == 0xBF) {
      return utf8.decode(bytes.sublist(3), allowMalformed: true);
    }
    try {
      return utf8.decode(bytes);
    } on FormatException {
      try {
        return const GbkCodec().decode(bytes);
      } catch (_) {
        return utf8.decode(bytes, allowMalformed: true);
      }
    }
  }

  void _showLogs(BuildContext context) {
    final List<LogEntry> entries = log.entries.reversed.toList();
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (BuildContext context) => SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.7,
        child: Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.all(Space.l),
              child: Row(
                children: <Widget>[
                  Expanded(
                      child: Text('最近日志', style: context.texts.titleMedium)),
                  TextButton(
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: log.export()));
                      Navigator.of(context).pop();
                      messenger.showSnackBar(
                        const SnackBar(content: Text('日志已复制到剪贴板')),
                      );
                    },
                    child: const Text('复制全部'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: entries.isEmpty
                  ? Center(
                      child: Text(
                        '暂无日志',
                        style: context.texts.bodySmall?.copyWith(
                          color: context.colors.onSurfaceVariant,
                        ),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.symmetric(horizontal: Space.l),
                      itemCount: entries.length,
                      separatorBuilder: (_, __) =>
                          Divider(color: context.extras.hairline),
                      itemBuilder: (BuildContext context, int i) => Padding(
                        padding: const EdgeInsets.symmetric(vertical: Space.s),
                        child: SelectableText(
                          entries[i].line,
                          style: context.texts.labelSmall?.copyWith(
                            fontFamily: 'monospace',
                            height: 1.4,
                            color: entries[i].level == LogLevel.error
                                ? context.colors.error
                                : context.colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
