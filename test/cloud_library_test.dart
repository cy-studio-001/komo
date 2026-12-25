import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komo/core/storage/database.dart';
import 'package:komo/core/storage/repositories/book_repository.dart';
import 'package:komo/core/storage/repositories/library_repository.dart';
import 'package:komo/core/storage/repositories/shelf_repository.dart';
import 'package:komo/shared/models/book.dart';
import 'package:komo/shared/models/library.dart';

Book _book(String id, String libraryId, BookOrigin origin) => Book(
      id: id,
      libraryId: libraryId,
      title: '书 $id',
      author: '作者',
      origin: origin,
      format: 'txt',
      encoding: 'utf8',
      addedAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );

void main() {
  late Directory tempDir;
  late LibraryRepository libraries;
  late BookRepository books;
  late ShelfRepository shelf;

  setUpAll(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    tempDir = await Directory.systemTemp.createTemp('komo_cloud_lib_');
    await AppDatabase.instance.open(overridePath: '${tempDir.path}/test.db');
    libraries = LibraryRepository(AppDatabase.instance);
    books = BookRepository(AppDatabase.instance);
    shelf = ShelfRepository(AppDatabase.instance);
  });

  tearDownAll(() async {
    await AppDatabase.instance.close();
    await tempDir.delete(recursive: true);
    debugDefaultTargetPlatformOverride = null;
  });

  test('source books are moved into the dedicated cloud library', () async {
    final DateTime now = DateTime(2026);
    await libraries.insert(
      Library(
        id: 'lib_local',
        name: '本地书库',
        type: LibraryType.local,
        createdAt: now,
        updatedAt: now,
        isDefault: true,
      ),
    );
    await books.insert(_book('bk_source', 'lib_local', BookOrigin.source));
    await books.insert(_book('bk_local', 'lib_local', BookOrigin.local));
    await shelf.addBook('bk_source', 'lib_local');
    await shelf.addBook('bk_local', 'lib_local');

    final Library cloud = await libraries.ensureCloudLibrary();
    expect(cloud.id, LibraryRepository.cloudLibraryId);
    expect(cloud.name, '云端书库');
    expect(cloud.isDefault, isFalse);
    expect((await libraries.ensureCloudLibrary()).id, cloud.id);
    expect((await libraries.all()).length, 2);

    final int moved = await libraries.moveSourceBooksTo(cloud);
    expect(moved, 1);
    expect((await books.byId('bk_source'))!.libraryId, cloud.id);
    expect((await books.byId('bk_local'))!.libraryId, 'lib_local');

    final List<Map<String, Object?>> shelfRows = await AppDatabase.instance.db
        .query('shelf_items', columns: <String>['bookId', 'libraryId']);
    final Map<String, String> shelfLib = <String, String>{
      for (final Map<String, Object?> row in shelfRows)
        row['bookId']! as String: row['libraryId']! as String,
    };
    expect(shelfLib['bk_source'], cloud.id);
    expect(shelfLib['bk_local'], 'lib_local');
    expect(await libraries.moveSourceBooksTo(cloud), 0);
  });
}
