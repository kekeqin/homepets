const List<String> selectablePetTypes = <String>[
  'cat',
  'dog',
  'hamster',
  'rabbit',
  'turtle',
];

enum PetGrowthStage { baby, growing, companion }

const _homeBase = 'images/pets/grow/';
const _lyingSittingSleeping = ['lying.webp', 'sitting.webp', 'sleeping.webp'];
const _lyingSittingStage = ['lying.webp', 'sitting.webp', 'stage.webp'];
const _lyingSleepingStage = ['lying.webp', 'sleeping.webp', 'stage.webp'];

// 姿势顺序决定同一只宠物显示的默认头像。
const _artwork = {
  'cat': (
    label: '小猫',
    baby: _lyingSittingStage,
    growing: _lyingSittingSleeping,
    companion: ['sitting.webp', 'stage.webp', 'stretching.webp'],
  ),
  'dog': (
    label: '小狗',
    baby: _lyingSittingSleeping,
    growing: _lyingSittingSleeping,
    companion: _lyingSittingStage,
  ),
  'hamster': (
    label: '仓鼠',
    baby: _lyingSittingSleeping,
    growing: ['standing.webp', 'sitting.webp', 'sleeping.webp'],
    companion: _lyingSleepingStage,
  ),
  'rabbit': (
    label: '小白兔',
    baby: _lyingSleepingStage,
    growing: _lyingSittingSleeping,
    companion: ['lying.webp', 'stage.webp', 'stretching.webp'],
  ),
  'turtle': (
    label: '乌龟',
    baby: ['crawling.webp', 'sleeping.webp', 'stage.webp'],
    growing: ['crawling.webp', 'sitting.webp', 'sleeping.webp'],
    companion: ['crawling.webp', 'sleeping.webp', 'waving.webp'],
  ),
};

final _posesByType = {
  for (final MapEntry(key: type, value: pet) in _artwork.entries)
    type: {
      PetGrowthStage.baby: _PoseSet('$type/baby', pet.baby),
      PetGrowthStage.growing: _PoseSet('$type/growing', pet.growing),
      PetGrowthStage.companion: _PoseSet('$type/companion', pet.companion),
    },
};

class _PoseSet {
  _PoseSet(this.directory, this.files);

  final String directory;
  final List<String> files;

  // 首页和头像按需生成路径，每个品种、阶段只生成一次。
  late final relativePaths = List<String>.unmodifiable(
    files.map((file) => '$directory/$file'),
  );
  late final homePaths = [
    if (files.isEmpty) '${_homeBase}dog/growing/lying.webp',
    for (final path in relativePaths) '$_homeBase$path',
  ];
  late final avatarPaths = [for (final path in homePaths) 'assets/$path'];

  String home(int index) => homePaths[index % homePaths.length];
  String avatar(int index) => avatarPaths[index % avatarPaths.length];

  String homeForPose(String poseName) {
    final file = poseName.trim();
    final index = files.indexOf(file);
    return index < 0 ? '$_homeBase$directory/$file' : homePaths[index];
  }
}

String normalizePetType(String petType, {String fallback = 'dog'}) {
  final normalized = petType.trim().toLowerCase();
  return _artwork.containsKey(normalized) ? normalized : fallback;
}

String petTypeLabel(String petType) =>
    _artwork[normalizePetType(petType)]!.label;

String petDisplayName(String petType) => petTypeLabel(petType);

_PoseSet _poses(
  String petType, [
  PetGrowthStage stage = PetGrowthStage.growing,
]) {
  final stages =
      _posesByType[petType] ?? _posesByType[normalizePetType(petType)]!;
  return stages[stage] ?? stages[PetGrowthStage.growing]!;
}

List<String> petPoseVariantsForType(String petType) =>
    _poses(petType).relativePaths;

List<String> petHomePoseVariantsForType(String petType) =>
    petPoseVariantsForType(petType);

PetGrowthStage petGrowthStageForLevel(int level) {
  if (level <= 1) {
    return PetGrowthStage.baby;
  }
  if (level <= 3) {
    return PetGrowthStage.growing;
  }
  return PetGrowthStage.companion;
}

String petGrowthStageLabel(PetGrowthStage stage) {
  return switch (stage) {
    PetGrowthStage.baby => '幼崽期',
    PetGrowthStage.growing => '成长期',
    PetGrowthStage.companion => '伙伴期',
  };
}

List<String> petGrowthPoseVariantsForType(
  String petType,
  PetGrowthStage stage,
) => _poses(petType, stage).files;

List<String> petGrowthHomePoseVariantsForType(String petType, int level) =>
    petGrowthPoseVariantsForType(petType, petGrowthStageForLevel(level));

int _seededPoseIndex(String petType, int seed, [PetGrowthStage? stage]) {
  final files = _poses(petType, stage ?? PetGrowthStage.growing).files;
  final mixed = (seed ^ petType.hashCode ^ (stage?.index ?? 0)) & 0x7fffffff;
  return files.isEmpty ? 0 : mixed % files.length;
}

int deterministicPetGrowthPoseIndex(String petType, int level, int seed) =>
    _seededPoseIndex(petType, seed, petGrowthStageForLevel(level));

int deterministicPetPoseIndex(String petType, int seed) =>
    _seededPoseIndex(petType, seed);

int deterministicHomePetPoseIndex(String petType, int seed) =>
    deterministicPetPoseIndex(petType, seed);

String petAvatarAssetPath(String petType, int poseIndex) =>
    _poses(petType).avatar(poseIndex);

String petGrowthAvatarAssetPath(String petType, int level, int poseIndex) =>
    _poses(petType, petGrowthStageForLevel(level)).avatar(poseIndex);

String petHomeAssetPath(String petType, int poseIndex) =>
    _poses(petType).home(poseIndex);

String petGrowthHomeAssetPath(String petType, int level, int poseIndex) =>
    _poses(petType, petGrowthStageForLevel(level)).home(poseIndex);

String petGrowthHomeAssetPathForPose(
  String petType,
  int level,
  String poseName,
) => _poses(petType, petGrowthStageForLevel(level)).homeForPose(poseName);

String petDetailAvatarAssetPathForHomeAssetPath(String assetPath) =>
    assetPath.startsWith('images/') ? 'assets/$assetPath' : assetPath;

String defaultHomePetDetailAvatarAssetPath(String petType, int petId) =>
    petAvatarAssetPath(petType, deterministicHomePetPoseIndex(petType, petId));

String defaultGrowthPetDetailAvatarAssetPath(
  String petType,
  int level,
  int petId,
) => petGrowthAvatarAssetPath(
  petType,
  level,
  deterministicPetGrowthPoseIndex(petType, level, petId),
);
