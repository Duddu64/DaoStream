class GenreEntity {
  final String id;
  final String name;

  const GenreEntity({
    required this.id,
    required this.name,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is GenreEntity && id == other.id && name == other.name;

  @override
  int get hashCode => Object.hash(id, name);
}
