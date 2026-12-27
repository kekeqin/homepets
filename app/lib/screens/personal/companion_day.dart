import '../../services/personal_service.dart';

/// All callbacks on a rendered day keep its identity, even if another device
/// deletes the companion while a choice sheet is open.
class CompanionDay {
  const CompanionDay(this.home);

  final Json home;
  String get name => home['name'] as String? ?? '星芽';
  String get coat => home['coat'] as String? ?? 'rose';
  String? get id => home['companion_id'] as String?;
  String get date => home['day'] as String;
  int get experience => home['experience'] as int? ?? 0;
  int get stars => home['stars'] as int? ?? 0;
  int get energy => home['energy'] as int? ?? 0;
  int get needed => home['needed'] as int? ?? 1;
  bool get paused => home['paused'] == true;
  bool get gentle => home['gentle'] == true;
  bool get supportsProgress => id != null && home.containsKey('coat');
  bool get adopted => home['adopted'] == true;
  DateTime? get birthday =>
      DateTime.tryParse(home['adopted_on'] as String? ?? '');
  List<Json> _list(String key) => (home[key] as List? ?? const []).cast<Json>();
  List<Json> get goals => _list('goals');
  List<Json> get trips => _list('journeys');
  Json? get trip => trips
      .where((item) => item['day'] == date || item['ready'] == false)
      .firstOrNull;
  bool get underway => trip?['ready'] == false;
  bool get departed => trips.any((item) => item['day'] == date);
  bool get canRelax =>
      !paused && !gentle && needsEnergy && (needed > 1 || underway);
  bool get needsEnergy => !departed && energy < needed;
  String get destination => trip?['place'] == '潮汐书屋' ? 'bookshop' : 'courtyard';
  String get place => underway
      ? destination
      : (trip != null || furniture.isNotEmpty ? 'room' : 'courtyard');
  Json? get keepsake => home['keepsake_memory'] as Json?;
  Json? get egg => home['egg'] as Json?;

  List<Json> get worn => _list('shop')
      .where(
        (item) => (home['equipped'] as List? ?? const []).contains(item['id']),
      )
      .toList();

  String slot(String type) =>
      worn.where((item) => item['slot'] == type).firstOrNull?['id']
          as String? ??
      '';

  Map<String, (String, String)> get furniture => {
    for (final item in worn)
      if (const {'window', 'desk', 'keepsake'}.contains(item['slot']))
        item['slot'] as String: (item['id'] as String, item['title'] as String),
  };

  Future<Json> post(PersonalService api, String path, [Json? data]) =>
      id == null
      ? api.postForDay(path, date, data)
      : api.postInSpace(id!, path, data: data, day: date);

  Future<Json> put(PersonalService api, String path, Json data) =>
      api.putInSpace(id!, path, day: date, data: data);
}
