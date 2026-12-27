import 'package:flutter/material.dart';

import 'home_action_menu.dart';

enum HomeSettingsAction { editProfile, about, logout }

Future<HomeSettingsAction?> showSettingsDialog(
  BuildContext context, {
  bool useRootNavigator = true,
}) => showHomeActionMenu(
  context,
  useRootNavigator: useRootNavigator,
  barrierLabel: 'settings_dialog',
  title: '设置',
  rows: const [
    (
      116.0,
      '编辑资料',
      'contact_notebook_pencil_transparent',
      HomeSettingsAction.editProfile,
    ),
    (229.0, '关于', 'question_bubble_transparent', HomeSettingsAction.about),
    (344.0, '退出登录', 'wooden_door_transparent', HomeSettingsAction.logout),
  ],
);
