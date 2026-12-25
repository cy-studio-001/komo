import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/repositories/providers.dart';
import '../../../core/storage/repositories/shelf_repository.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/txt_parser/parse_isolate.dart';
import '../../../core/txt_parser/txt_parser.dart';
import '../../../core/utils/logger.dart';
import '../../../shared/models/book.dart';
import '../data/import_service.dart';
import '../data/library_service.dart';
import 'library_providers.dart';

/// 打开系统选择器并导入所选文件；无书库时自动创建。
Future<void> pickAndImportFiles(
  BuildContext context,
  WidgetRef ref, {
  String? libraryId,
  bool allowMultiple = true,
}) async {
  FilePickerResult? picked;
  try {
    picked = await FilePicker.platform.pickFiles(
      allowMultiple: allowMultiple,
      dialogTitle: '选择 TXT / EPUB 文件',
      type: FileType.custom,
      allowedExtensions: const <String>['txt', 'epub'],
    );
  } catch (e) {
    log.w('import', '打开文件选择器失败', detail: '$e');
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('无法打开文件选择器：$e')));
    }
    return;
  }
  if (picked == null) return;
  final List<String> paths = <String>[
    for (final PlatformFile file in picked.files)
      if (file.path != null && file.path!.isNotEmpty) file.path!,
  ];
  if (paths.isEmpty || !context.mounted) return;
  await importFiles(context, ref, paths, libraryId: libraryId);
}

/// 导入指定路径列表，并显示阻塞式进度面板。
Future<FileImportResult?> importFiles(
  BuildContext context,
  WidgetRef ref,
  List<String> paths, {
  String? libraryId,
}) async {
  if (paths.isEmpty) return null;
  final FileImportService service = ref.read(fileImportServiceProvider);
  final ValueNotifier<_ImportProgress> progress =
      ValueNotifier<_ImportProgress>(_ImportProgress(total: paths.length));
  final CancelToken token = CancelToken();
  final NavigatorState navigator = Navigator.of(context, rootNavigator: true);

  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (BuildContext _) => _ImportDialog(
      progress: progress,
      onCancel: token.cancel,
    ),
  );

  FileImportResult? result;
  Object? failure;
  try {
    result = await service.importPaths(
      paths,
      libraryId: libraryId,
      cancel: token,
      onProgress: (int done, int total, String current) {
        progress.value =
            _ImportProgress(done: done, total: total, current: current);
      },
    );
  } on ParseCancelled {
    failure = '已取消导入';
  } catch (e) {
    failure = e;
    log.e('import', '导入失败', detail: '$e');
  }

  if (navigator.mounted) navigator.pop();
  if (!context.mounted) {
    progress.dispose();
    return result;
  }

  invalidateBookData(ref);

  if (failure != null) {
    _toast(context, '导入失败：$failure');
    progress.dispose();
    return result;
  }
  if (result == null) {
    progress.dispose();
    return null;
  }

  final ImportReport report = result.report;
  final String message = result.describe();
  if (result.books.isEmpty) {
    _toast(
      context,
      report.skipped.isEmpty && report.errors.isEmpty ? '没有可导入的文件' : message,
      action: report.errors.isEmpty
          ? null
          : SnackBarAction(
              label: '详情',
              onPressed: () => _showErrors(context, report),
            ),
    );
    progress.dispose();
    return result;
  }

  _toast(
    context,
    '$message · 已入库，未自动加入书架',
    action: SnackBarAction(
      label: result.books.length == 1 ? '加入书架' : '全部加入书架',
      onPressed: () async {
        final ShelfRepository shelf = ref.read(shelfRepositoryProvider);
        for (final Book b in result!.books) {
          await shelf.addBook(b.id, b.libraryId);
        }
        invalidateBookData(ref);
      },
    ),
  );
  progress.dispose();
  return result;
}

void _toast(BuildContext context, String message, {SnackBarAction? action}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message),
        action: action,
        duration: const Duration(seconds: 5),
      ),
    );
}

Future<void> _showErrors(BuildContext context, ImportReport report) {
  return showDialog<void>(
    context: context,
    builder: (BuildContext context) => AlertDialog(
      title: const Text('导入详情'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (report.errors.isNotEmpty) ...<Widget>[
                Text('失败 ${report.errors.length} 个',
                    style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: Space.xs),
                for (final MapEntry<String, String> error in report.errors)
                  Padding(
                    padding: const EdgeInsets.only(bottom: Space.xs),
                    child: Text(
                      '${error.key}：${error.value}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
              ],
              if (report.skipped.isNotEmpty) ...<Widget>[
                const SizedBox(height: Space.m),
                Text('已存在 ${report.skipped.length} 个',
                    style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: Space.xs),
                for (final String path in report.skipped)
                  Text(
                    path,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
              ],
            ],
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('知道了'),
        ),
      ],
    ),
  );
}

class _ImportProgress {
  const _ImportProgress({this.done = 0, this.total = 0, this.current = ''});

  final int done;
  final int total;
  final String current;

  double? get fraction => total <= 0 ? null : (done / total).clamp(0.0, 1.0);
}

class _ImportDialog extends StatelessWidget {
  const _ImportDialog({required this.progress, required this.onCancel});

  final ValueNotifier<_ImportProgress> progress;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('正在导入'),
      content: SizedBox(
        width: 320,
        child: ValueListenableBuilder<_ImportProgress>(
          valueListenable: progress,
          builder: (BuildContext context, _ImportProgress value, Widget? _) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                ClipRRect(
                  borderRadius: BorderRadius.circular(Radii.pill),
                  child: LinearProgressIndicator(
                      value: value.fraction, minHeight: 3),
                ),
                const SizedBox(height: Space.m),
                Text(
                  value.current.isEmpty ? '准备中…' : value.current,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: Space.xs),
                Text(
                  '${value.done} / ${value.total}',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ],
            );
          },
        ),
      ),
      actions: <Widget>[
        TextButton(onPressed: onCancel, child: const Text('取消')),
      ],
    );
  }
}
