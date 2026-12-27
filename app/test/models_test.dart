import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/models/pet_artwork.dart';
import 'package:pickstarpet/models/subscription_status.dart';
import 'package:pickstarpet/models/user.dart';
import 'package:pickstarpet/providers/auth_provider.dart';
import 'package:pickstarpet/providers/subscription_provider.dart';

void main() {
  test('User model parses JSON correctly', () {
    final user = User.fromJson({
      'id': 1,
      'public_id': 'A3K9M2',
      'phone': '13800000001',
      'nickname': '爸爸',
      'role': 'admin',
      'avatar_url': null,
      'family_id': 1,
    });

    expect(user.id, 1);
    expect(user.publicId, 'A3K9M2');
    expect(user.phone, '13800000001');
    expect(user.nickname, '爸爸');
    expect(user.role, 'admin');
    expect(user.isAdmin, true);
    expect(user.familyId, 1);
  });

  test('User model child role', () {
    final user = User.fromJson({
      'id': 2,
      'public_id': 'B7N4P8',
      'phone': null,
      'nickname': '小明',
      'role': 'child',
      'avatar_url': null,
      'family_id': 1,
    });

    expect(user.isAdmin, false);
    expect(user.phone, isNull);
    expect(user.publicId, 'B7N4P8');
  });

  test('SubscriptionStatus parses backend entitlement response', () {
    final status = SubscriptionStatus.fromJson({
      'status': 'trial_expiring',
      'access_allowed': true,
      'paywall_required': false,
      'reason': null,
      'scope': 'family',
      'family_id': 12,
      'trial_started_at': '2026-05-16T00:00:00Z',
      'trial_ends_at': '2026-05-23T00:00:00Z',
      'trial_days_remaining': 2,
      'is_premium_active': false,
      'entitlement_id': 'premium',
      'product_id': null,
      'subscription_expires_at': null,
      'will_renew': false,
      'last_verified_at': '2026-05-16T00:00:00Z',
      'revenuecat_app_user_id': 'family_12',
    });

    expect(status.isTrialActive, true);
    expect(status.isTrialExpiring, true);
    expect(status.blocksCoreAccess, false);
    expect(status.trialDaysRemaining, 2);
    expect(status.revenueCatAppUserId, 'family_12');
  });

  test('SubscriptionStatus marks expired trial as blocking', () {
    final status = SubscriptionStatus.fromJson({
      'status': 'trial_expired_unsubscribed',
      'access_allowed': false,
      'paywall_required': true,
      'reason': 'trial_expired',
      'scope': 'family',
      'trial_days_remaining': 0,
      'is_premium_active': false,
      'entitlement_id': 'premium',
      'will_renew': false,
      'revenuecat_app_user_id': 'family_12',
    });

    expect(status.blocksCoreAccess, true);
    expect(status.reason, 'trial_expired');
  });

  test('SubscriptionStatus detects permanent premium without expiry', () {
    final permanent = SubscriptionStatus.fromJson({
      'status': 'subscribed_active',
      'access_allowed': true,
      'paywall_required': false,
      'scope': 'family',
      'family_id': 12,
      'trial_days_remaining': 0,
      'is_premium_active': true,
      'entitlement_id': 'premium',
      'product_id': 'admin_lifetime',
      'subscription_expires_at': null,
      'will_renew': false,
      'revenuecat_app_user_id': 'family_12',
    });
    final renewable = SubscriptionStatus.fromJson({
      'status': 'subscribed_active',
      'access_allowed': true,
      'paywall_required': false,
      'scope': 'family',
      'family_id': 12,
      'trial_days_remaining': 0,
      'is_premium_active': true,
      'entitlement_id': 'premium',
      'product_id': 'monthly',
      'subscription_expires_at': '2027-05-16T00:00:00Z',
      'will_renew': true,
      'revenuecat_app_user_id': 'family_12',
    });

    expect(permanent.isPermanentPremium, isTrue);
    expect(renewable.isPermanentPremium, isFalse);
  });

  test('home guide is blocked in entitlement read-only mode', () {
    expect(homeGuideBlockedByEntitlement(const AuthState()), isFalse);

    expect(
      homeGuideBlockedByEntitlement(const AuthState(viewOnly: true)),
      isTrue,
    );
  });

  test('Pet artwork maps levels to growth stage asset paths', () {
    expect(petGrowthStageForLevel(1), PetGrowthStage.baby);
    expect(petGrowthStageForLevel(2), PetGrowthStage.growing);
    expect(petGrowthStageForLevel(3), PetGrowthStage.growing);
    expect(petGrowthStageForLevel(4), PetGrowthStage.companion);
    expect(petGrowthStageForLevel(5), PetGrowthStage.companion);

    expect(
      petGrowthAvatarAssetPath('dog', 1, 0),
      'assets/images/pets/grow/dog/baby/lying.webp',
    );
    expect(
      petGrowthAvatarAssetPath('dog', 2, 0),
      'assets/images/pets/grow/dog/growing/lying.webp',
    );
    expect(
      petGrowthAvatarAssetPath('dog', 5, 0),
      'assets/images/pets/grow/dog/companion/lying.webp',
    );
    expect(
      petAvatarAssetPath('rabbit', 0),
      'assets/images/pets/grow/rabbit/growing/lying.webp',
    );
    expect(
      petHomeAssetPath('turtle', 0),
      'images/pets/grow/turtle/growing/crawling.webp',
    );
  });

  test('Pet poses keep their order and resolve to bundled artwork', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
    final assets = manifest.listAssets().toSet();
    const rest = 'lying sitting sleeping';
    const poses = {
      'cat': ['lying sitting stage', rest, 'sitting stage stretching'],
      'dog': [rest, rest, 'lying sitting stage'],
      'hamster': [rest, 'standing sitting sleeping', 'lying sleeping stage'],
      'rabbit': ['lying sleeping stage', rest, 'lying stage stretching'],
      'turtle': [
        'crawling sleeping stage',
        'crawling sitting sleeping',
        'crawling sleeping waving',
      ],
    };
    expect(selectablePetTypes, orderedEquals(poses.keys));
    expect(selectablePetTypes.map(petTypeLabel), [
      '小猫',
      '小狗',
      '仓鼠',
      '小白兔',
      '乌龟',
    ]);
    for (final type in selectablePetTypes) {
      final paths = petPoseVariantsForType(type);
      expect(petHomePoseVariantsForType(type), same(paths));
      expect(() => paths[0] = 'changed', throwsUnsupportedError);
      for (final stage in PetGrowthStage.values) {
        final level = const [1, 2, 4][stage.index];
        final files = poses[type]![stage.index]
            .split(' ')
            .map((p) => '$p.webp');
        final variants = petGrowthPoseVariantsForType(type, stage);
        expect(variants, orderedEquals(files), reason: '$type/${stage.name}');
        expect(petGrowthHomePoseVariantsForType(type, level), same(variants));
        expect(() => variants[0] = 'changed', throwsUnsupportedError);
        for (final (index, file) in files.indexed) {
          final relative = '$type/${stage.name}/$file';
          final home = petGrowthHomeAssetPath(type, level, index);
          final avatar = petGrowthAvatarAssetPath(type, level, index);
          expect(home, 'images/pets/grow/$relative');
          expect(avatar, 'assets/$home');
          expect(assets, contains(avatar));
          final named = petGrowthHomeAssetPathForPose(type, level, ' $file ');
          expect(named, same(home));
          if (stage == PetGrowthStage.growing) {
            expect(paths[index], relative);
            expect(petHomeAssetPath(type, index), same(home));
            expect(petAvatarAssetPath(type, index), same(avatar));
          }
        }
      }
    }
  });

  test('Pet artwork handles unknown types and wraps pose indices', () {
    expect(normalizePetType('  RABBIT '), 'rabbit');
    expect(normalizePetType('unknown', fallback: ''), '');
    expect(petTypeLabel('unknown'), '小狗');
    expect(petDisplayName('  HAMSTER '), '仓鼠');
    expect(
      petHomeAssetPath('  CAT ', -1),
      'images/pets/grow/cat/growing/sleeping.webp',
    );
    expect(
      petAvatarAssetPath('?', 4),
      'assets/images/pets/grow/dog/growing/sitting.webp',
    );
    expect(
      petGrowthHomeAssetPath('', -1, -4),
      'images/pets/grow/dog/baby/sleeping.webp',
    );
    expect(
      petGrowthAvatarAssetPath(' TURTLE ', 99, 5),
      'assets/images/pets/grow/turtle/companion/waving.webp',
    );
    expect(
      petGrowthHomeAssetPathForPose('?', 4, ' custom.webp '),
      'images/pets/grow/dog/companion/custom.webp',
    );
    expect(
      petDetailAvatarAssetPathForHomeAssetPath('images/a'),
      'assets/images/a',
    );
    expect(petDetailAvatarAssetPathForHomeAssetPath('assets/a'), 'assets/a');
    expect(petDetailAvatarAssetPathForHomeAssetPath('other/a'), 'other/a');
  });

  test('Default pet avatars use the original type and stage in the seed', () {
    for (final type in ['dog', ' CAT ', 'unknown']) {
      for (final seed in [-1, 0, 42]) {
        final mixed = (seed ^ type.hashCode) & 0x7fffffff;
        expect(deterministicPetPoseIndex(type, seed), mixed % 3);
        expect(deterministicHomePetPoseIndex(type, seed), mixed % 3);
        expect(
          defaultHomePetDetailAvatarAssetPath(type, seed),
          petAvatarAssetPath(type, mixed % 3),
        );
        for (final level in [1, 2, 4]) {
          final index = (mixed ^ petGrowthStageForLevel(level).index) % 3;
          expect(deterministicPetGrowthPoseIndex(type, level, seed), index);
          expect(
            defaultGrowthPetDetailAvatarAssetPath(type, level, seed),
            petGrowthAvatarAssetPath(type, level, index),
          );
        }
      }
    }
  });
}
