import 'table_bets.dart';

/// Immutable, versioned table rules. A published ruleset never changes; a
/// change of any rule means a new [id].
final class Ruleset {
  /// Creates a ruleset.
  const Ruleset({
    required this.id,
    required this.limits,
    required this.betWindowSeconds,
  });

  /// Id of [standard], used by saves that predate rulesets.
  static const String standardId = 'eu-std-1';

  /// The rules every game is played under today.
  static const Ruleset standard = Ruleset(
    id: standardId,
    limits: TableLimits.standard,
    betWindowSeconds: 20,
  );

  /// The published rulesets by id. Entries are never edited or removed.
  static const Map<String, Ruleset> _published = {standardId: standard};

  /// The published ruleset with this [id], or null if it is unknown (for
  /// example from a newer app version).
  static Ruleset? byId(String id) => _published[id];

  /// Largest balance a save may hold (1e12, exactly representable in JSON).
  static const int maxBalance = 1000000000000;

  /// Stable key, e.g. `eu-std-1`.
  final String id;

  /// Chip limits of the table.
  final TableLimits limits;

  /// Seconds the betting window stays open.
  final int betWindowSeconds;

  /// Plain JSON data for this ruleset.
  Map<String, Object?> toJson() => {
    'id': id,
    'limits': limits.toJson(),
    'betWindowSeconds': betWindowSeconds,
  };

  /// Rebuilds a ruleset from [toJson] output. Throws [FormatException] if
  /// [json] is not a map or any field is missing or invalid.
  static Ruleset fromJson(Object? json) {
    if (json is! Map) throw FormatException('Ruleset must be a map', json);
    final id = json['id'];
    final window = json['betWindowSeconds'];
    if (id is! String || id.isEmpty) {
      throw FormatException('Bad ruleset id', id);
    }
    if (window is! int || window <= 0) {
      throw FormatException('Bad betWindowSeconds', window);
    }
    return Ruleset(
      id: id,
      limits: TableLimits.fromJson(json['limits']),
      betWindowSeconds: window,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is Ruleset &&
      other.id == id &&
      other.limits == limits &&
      other.betWindowSeconds == betWindowSeconds;

  @override
  int get hashCode => Object.hash(id, limits, betWindowSeconds);
}
