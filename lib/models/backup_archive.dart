class BackupArchive {
  const BackupArchive._({
    required this.schemaVersion,
    required this.createdAt,
    required this.data,
  });

  static const currentSchemaVersion = 1;
  static const formatId = 'brutal-beats-backup';

  /// Structural ceilings for untrusted backup JSON. They are intentionally
  /// well above the app schema's real depth and normal library sizes while
  /// preventing small, adversarial documents from expanding into enormous
  /// object graphs or overflowing recursive decoders.
  static const maxJsonDepth = 16;
  static const maxContainerLength = 50000;
  static const maxJsonNodes = 500000;
  static const maxStringLength = 65536;
  static const maxKeyLength = 4096;

  factory BackupArchive.create({
    required Map<String, dynamic> data,
    DateTime? createdAt,
  }) {
    return BackupArchive._(
      schemaVersion: currentSchemaVersion,
      createdAt: (createdAt ?? DateTime.now()).toUtc(),
      data: _freezeJsonMap(
        data,
        path: 'data',
        budget: _JsonFreezeBudget(),
        depth: 0,
      ),
    );
  }

  factory BackupArchive.fromJson(Map<String, dynamic> json) {
    if (json['format'] != formatId) {
      throw const FormatException('This is not a Brutal Beats backup.');
    }
    final schemaVersion = switch (json['schemaVersion']) {
      int value => value,
      _ => throw const FormatException('Backup schema version is invalid.'),
    };
    if (schemaVersion < 1 || schemaVersion > currentSchemaVersion) {
      throw FormatException(
        'Unsupported backup schema version $schemaVersion.',
      );
    }

    final createdAtValue = json['createdAt'];
    final createdAt = createdAtValue is String
        ? DateTime.tryParse(createdAtValue)?.toUtc()
        : null;
    if (createdAt == null) {
      throw const FormatException('Backup creation time is invalid.');
    }

    final rawData = json['data'];
    if (rawData is! Map<Object?, Object?>) {
      throw const FormatException('Backup data is missing.');
    }

    return BackupArchive._(
      schemaVersion: schemaVersion,
      createdAt: createdAt,
      data: _freezeJsonMap(
        rawData,
        path: 'data',
        budget: _JsonFreezeBudget(),
        depth: 0,
      ),
    );
  }

  final int schemaVersion;
  final DateTime createdAt;
  final Map<String, dynamic> data;

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'format': formatId,
      'schemaVersion': schemaVersion,
      'createdAt': createdAt.toUtc().toIso8601String(),
      'data': data,
    };
  }
}

Map<String, dynamic> _freezeJsonMap(
  Map<Object?, Object?> value, {
  required String path,
  required _JsonFreezeBudget budget,
  required int depth,
}) {
  _validateDepth(depth, path);
  budget.consume(path);
  if (value.length > BackupArchive.maxContainerLength) {
    throw FormatException('Backup field "$path" contains too many entries.');
  }
  final result = <String, dynamic>{};
  for (final entry in value.entries) {
    final key = entry.key;
    if (key is! String) {
      throw FormatException('Backup field "$path" has a non-string key.');
    }
    if (key.length > BackupArchive.maxKeyLength) {
      throw FormatException('Backup field "$path" has an oversized key.');
    }
    result[key] = _freezeJsonValue(
      entry.value,
      path: '$path.$key',
      budget: budget,
      depth: depth + 1,
    );
  }
  return Map<String, dynamic>.unmodifiable(result);
}

Object? _freezeJsonValue(
  Object? value, {
  required String path,
  required _JsonFreezeBudget budget,
  required int depth,
}) {
  if (value is Map<Object?, Object?>) {
    return _freezeJsonMap(value, path: path, budget: budget, depth: depth);
  }
  _validateDepth(depth, path);
  budget.consume(path);
  return switch (value) {
    null => null,
    bool scalar => scalar,
    String scalar when scalar.length <= BackupArchive.maxStringLength => scalar,
    String() => throw FormatException(
      'Backup field "$path" contains an oversized string.',
    ),
    int scalar => scalar,
    double number when number.isFinite => number,
    num() => throw FormatException(
      'Backup field "$path" contains a non-finite number.',
    ),
    List<Object?> items when items.length <= BackupArchive.maxContainerLength =>
      List<Object?>.unmodifiable([
        for (var index = 0; index < items.length; index++)
          _freezeJsonValue(
            items[index],
            path: '$path[$index]',
            budget: budget,
            depth: depth + 1,
          ),
      ]),
    List<Object?>() => throw FormatException(
      'Backup field "$path" contains too many entries.',
    ),
    _ => throw FormatException(
      'Backup field "$path" contains an unsupported value.',
    ),
  };
}

void _validateDepth(int depth, String path) {
  if (depth > BackupArchive.maxJsonDepth) {
    throw FormatException('Backup field "$path" is nested too deeply.');
  }
}

final class _JsonFreezeBudget {
  int _nodes = 0;

  void consume(String path) {
    _nodes++;
    if (_nodes > BackupArchive.maxJsonNodes) {
      throw FormatException('Backup field "$path" is too complex.');
    }
  }
}
