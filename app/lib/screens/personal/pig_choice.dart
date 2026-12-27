import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/auth_provider.dart';

/// A preview survives failed verification, never logout or a change of owner.
final pigChoiceProvider = StateProvider<String?>((ref) {
  ref.listen(authProvider, (previous, next) {
    if ((previous?.isAuthenticated == true && !next.isAuthenticated) ||
        (previous?.user != null && previous?.user?.id != next.user?.id)) {
      ref.invalidateSelf();
    }
  });
  return null;
});
