import 'dart:convert';

enum LibraryType {
  local('local', '本地书库'),
  source('source', '书源书库');

  const LibraryType(this.id, this.label);
  final String id;
  final String label;

  static LibraryType fromId(String? id) => LibraryType.values.firstWhere(
        (LibraryType t) => t.id == id,
        orElse: () => LibraryType.local,
      );
}

/// 书库是容器，不是扫描结果。
class Library {
  const Library({
    required this.id,
    required this.name,
    required this.type,
    required this.createdAt,
    required this.updatedAt,
    this.localPath,
    this.sourceIds = const <String>[],
    this.sortOrder = 0,
    this.isDefault = false,
    this.recursiveScan = true,
    this.extensions = const <String>['.txt', '.epub'],
    this.bookCount = 0,
  });

  final String id;
  final String name;
  final LibraryType type;
  final String? localPath;

  /// 仅 [LibraryType.source] 有意义。
  final List<String> sourceIds;

  final DateTime createdAt;
  final DateTime updatedAt;
  final int sortOrder;
  final bool isDefault;
  final bool recursiveScan;
  final List<String> extensions;

  /// 仓储填充的冗余计数（不落库）。
  final int bookCount;

  bool get isLocal => type == LibraryType.local;

  Library copyWith({
    String? name,
    String? localPath,
    List<String>? sourceIds,
    int? sortOrder,
    bool? isDefault,
    bool? recursiveScan,
    List<String>? extensions,
    int? bookCount,
    DateTime? updatedAt,
  }) {
    return Library(
      id: id,
      name: name ?? this.name,
      type: type,
      localPath: localPath ?? this.localPath,
      sourceIds: sourceIds ?? this.sourceIds,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      sortOrder: sortOrder ?? this.sortOrder,
      isDefault: isDefault ?? this.isDefault,
      recursiveScan: recursiveScan ?? this.recursiveScan,
      extensions: extensions ?? this.extensions,
      bookCount: bookCount ?? this.bookCount,
    );
  }

  Map<String, Object?> toMap() => <String, Object?>{
        'id': id,
        'name': name,
        'type': type.id,
        'localPath': localPath,
        'sourceIds': jsonEncode(sourceIds),
        'createdAt': createdAt.millisecondsSinceEpoch,
        'updatedAt': updatedAt.millisecondsSinceEpoch,
        'sortOrder': sortOrder,
        'isDefault': isDefault ? 1 : 0,
        'recursiveScan': recursiveScan ? 1 : 0,
        'extensions': jsonEncode(extensions),
      };

  factory Library.fromMap(Map<String, Object?> m) => Library(
        id: m['id'] as String,
        name: m['name'] as String,
        type: LibraryType.fromId(m['type'] as String?),
        localPath: m['localPath'] as String?,
        sourceIds: _stringList(m['sourceIds']),
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          (m['createdAt'] as int?) ?? 0,
        ),
        updatedAt: DateTime.fromMillisecondsSinceEpoch(
          (m['updatedAt'] as int?) ?? 0,
        ),
        sortOrder: (m['sortOrder'] as int?) ?? 0,
        isDefault: (m['isDefault'] as int?) == 1,
        recursiveScan: (m['recursiveScan'] as int?) != 0,
        extensions: _stringList(m['extensions']),
      );
}

List<String> _stringList(Object? raw) {
  if (raw is! String || raw.isEmpty) return const <String>[];
  try {
    final Object? decoded = jsonDecode(raw);
    if (decoded is List) return decoded.map((Object? e) => '$e').toList();
  } catch (_) {}
  return const <String>[];
}
