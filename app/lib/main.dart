import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/router.dart';
import 'providers/revenue_cat_provider.dart';
import 'providers/auth_provider.dart';
import 'services/companion_audio.dart';
import 'services/companion_reminders.dart';
import 'services/companion_routine.dart';
import 'services/companion_widget.dart';
import 'providers/subscription_provider.dart';

void main() {
  runApp(const ProviderScope(child: PickStarPetApp()));
}

class PickStarPetApp extends ConsumerWidget {
  const PickStarPetApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen<AuthState>(authProvider, (previous, next) {
      if (!next.isInitialized) return;
      final uid = next.user?.id;
      if (uid != previous?.user?.id && previous?.user != null) {
        CompanionAudio.resetGarden();
        CompanionAudio.prepare(false);
      }
      if (uid != previous?.user?.id ||
          (!next.isAuthenticated && previous?.isInitialized != true)) {
        CompanionWidget.clear();
      }
      if (next.isAuthenticated && uid != null && uid != previous?.user?.id) {
        CompanionReminders.restore(
          uid,
          () => context.mounted && ref.read(authProvider).user?.id == uid,
        );
      } else if (!next.isAuthenticated &&
          (previous?.isAuthenticated == true ||
              previous?.isInitialized != true)) {
        CompanionReminders.suspend(previous?.user?.id);
      }
    });
    final account = ref.watch(authProvider.select((state) => state.user?.id));
    final preferences = companionRoutineProvider(account);
    ref.listen(preferences, (previous, next) {
      final settings = next.valueOrNull;
      if (settings == null || next.isLoading) return;
      if (!settings.music && previous?.valueOrNull?.music == true) {
        CompanionAudio.resetGarden();
      }
      CompanionAudio.prepare(settings.sound || settings.interactions);
    });
    final reduce = ref.watch(
      preferences.select((s) => s.valueOrNull?.reducedMotion == true),
    );
    final router = ref.watch(routerProvider);
    // Start the listeners once. Their state belongs to the screens that use it.
    ref.watch(revenueCatProvider.notifier);
    ref.watch(subscriptionProvider.notifier);

    return MaterialApp.router(
      title: '拾星小宠',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.orange),
        fontFamily: 'PickStarPetFont',
        useMaterial3: true,
      ),
      builder: (context, child) {
        final media = MediaQuery.of(context);
        return MediaQuery(
          data: media.copyWith(
            disableAnimations: media.disableAnimations || reduce,
          ),
          child: child!,
        );
      },
      routerConfig: router,
    );
  }
}
