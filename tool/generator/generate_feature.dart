import 'dart:io';

void main(List<String> args) {
  if (args.isEmpty || !args.contains('--name')) {
    stdout.writeln(
      'Usage: dart run tool/generator/generate_feature.dart --name <entity_name> [--plural <plural_name>]',
    );
    stdout.writeln(
      'Example: dart run tool/generator/generate_feature.dart --name note --plural notes',
    );
    exit(1);
  }

  final nameIndex = args.indexOf('--name');
  final rawName = args[nameIndex + 1].toLowerCase();
  final pluralIndex = args.indexOf('--plural');
  final rawPlural = pluralIndex != -1
      ? args[pluralIndex + 1].toLowerCase()
      : '${rawName}s';

  final pascalName = _toPascalCase(rawName);
  final pascalPlural = _toPascalCase(rawPlural);

  stdout.writeln(
    'Generating offline-first feature: $pascalName ($pascalPlural)...',
  );

  final entityDir = Directory('lib/features/$rawPlural/domain/entities');
  entityDir.createSync(recursive: true);

  final dbDir = Directory('lib/features/$rawPlural/infrastructure/database');
  dbDir.createSync(recursive: true);

  final dtoDir = Directory('lib/features/$rawPlural/infrastructure/dto');
  dtoDir.createSync(recursive: true);

  // 1. Entity
  final entityFile = File('${entityDir.path}/$rawName.dart');
  entityFile.writeAsStringSync(
    '''import 'package:flutter_offline_first_starter/sync/domain/models/sync_status.dart';
import 'package:meta/meta.dart';

@immutable
class $pascalName {
  const $pascalName({
    required this.id,
    required this.title,
    this.content,
    required this.createdAt,
    required this.updatedAt,
    this.isDeleted = false,
    this.syncStatus = SyncStatus.pending,
    this.localRevision = 1,
    this.remoteRevision,
  });

  final String id;
  final String title;
  final String? content;
  final DateTime createdAt;
  final DateTime updatedAt;
  final bool isDeleted;
  final SyncStatus syncStatus;
  final int localRevision;
  final int? remoteRevision;

  $pascalName copyWith({
    String? id,
    String? title,
    String? content,
    DateTime? createdAt,
    DateTime? updatedAt,
    bool? isDeleted,
    SyncStatus? syncStatus,
    int? localRevision,
    int? remoteRevision,
  }) {
    return $pascalName(
      id: id ?? this.id,
      title: title ?? this.title,
      content: content ?? this.content,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      isDeleted: isDeleted ?? this.isDeleted,
      syncStatus: syncStatus ?? this.syncStatus,
      localRevision: localRevision ?? this.localRevision,
      remoteRevision: remoteRevision ?? this.remoteRevision,
    );
  }
}
''',
  );
  stdout.writeln('✓ Created ${entityFile.path}');

  // 2. Table
  final tableFile = File('${dbDir.path}/${rawPlural}_table.dart');
  tableFile.writeAsStringSync('''import 'package:drift/drift.dart';

@DataClassName('${pascalName}Entry')
class ${pascalPlural}Table extends Table {
  @override
  String get tableName => '$rawPlural';

  TextColumn get id => text()();
  TextColumn get title => text()();
  TextColumn get content => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  BoolColumn get isDeleted => boolean().withDefault(const Constant(false))();
  TextColumn get syncStatus => text().withDefault(const Constant('pending'))();
  IntColumn get localRevision => integer().withDefault(const Constant(1))();
  IntColumn get remoteRevision => integer().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}
''');
  stdout.writeln('✓ Created ${tableFile.path}');

  // 3. DTO
  final dtoFile = File('${dtoDir.path}/${rawName}_dto.dart');
  dtoFile.writeAsStringSync(
    '''import 'package:flutter_offline_first_starter/features/$rawPlural/domain/entities/$rawName.dart';
import 'package:meta/meta.dart';

@immutable
class ${pascalName}Dto {
  const ${pascalName}Dto({
    required this.id,
    required this.title,
    this.content,
    required this.createdAt,
    required this.updatedAt,
    this.isDeleted = false,
    required this.revision,
  });

  factory ${pascalName}Dto.fromJson(Map<String, dynamic> json) {
    return ${pascalName}Dto(
      id: json['id'] as String,
      title: json['title'] as String,
      content: json['content'] as String?,
      createdAt: DateTime.parse(json['created_at'] as String),
      updatedAt: DateTime.parse(json['updated_at'] as String),
      isDeleted: json['is_deleted'] as bool? ?? false,
      revision: json['revision'] as int? ?? 1,
    );
  }

  factory ${pascalName}Dto.fromDomain($pascalName domain) {
    return ${pascalName}Dto(
      id: domain.id,
      title: domain.title,
      content: domain.content,
      createdAt: domain.createdAt,
      updatedAt: domain.updatedAt,
      isDeleted: domain.isDeleted,
      revision: domain.remoteRevision ?? domain.localRevision,
    );
  }

  final String id;
  final String title;
  final String? content;
  final DateTime createdAt;
  final DateTime updatedAt;
  final bool isDeleted;
  final int revision;

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'content': content,
    'created_at': createdAt.toIso8601String(),
    'updated_at': updatedAt.toIso8601String(),
    'is_deleted': isDeleted,
    'revision': revision,
  };
}
''',
  );
  stdout.writeln('✓ Created ${dtoFile.path}');

  stdout.writeln('\n🎉 Feature scaffolding complete!');
  stdout.writeln('Next steps:');
  stdout.writeln(
    '1. Add ${pascalPlural}Table to @DriftDatabase(tables: [...]) in lib/core/database/app_database.dart',
  );
  stdout.writeln(
    '2. Run: dart run build_runner build --delete-conflicting-outputs',
  );
}

String _toPascalCase(String text) {
  if (text.isEmpty) return text;
  return text[0].toUpperCase() + text.substring(1);
}
