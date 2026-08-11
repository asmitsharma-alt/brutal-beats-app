class PlaylistModel {
  PlaylistModel({
    required this.id,
    required this.name,
    required List<String> songIds,
    required this.createdAt,
  }) : songIds = List<String>.unmodifiable(songIds);

  factory PlaylistModel.fromJson(Map<String, dynamic> json) {
    return PlaylistModel(
      id: json['id'] as String,
      name: json['name'] as String,
      songIds: List<String>.from(json['songIds'] as List),
      createdAt: DateTime.parse(json['createdAt'] as String),
    );
  }

  final String id;
  final String name;
  final List<String> songIds;
  final DateTime createdAt;

  PlaylistModel copyWith({
    String? id,
    String? name,
    List<String>? songIds,
    DateTime? createdAt,
  }) {
    return PlaylistModel(
      id: id ?? this.id,
      name: name ?? this.name,
      songIds: songIds ?? this.songIds,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'songIds': List<String>.of(songIds),
      'createdAt': createdAt.toUtc().toIso8601String(),
    };
  }
}
