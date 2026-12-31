import 'package:flutter/material.dart';

import 'home_action_menu.dart';

enum HomeSettingsAction { myRecords, editProfile, about, logout }

Future<HomeSettingsAction?> showSettingsDialog(
  BuildContext context, {
  bool useRootNavigator = true,
}) => showHomeActionMenu(
  context,
  useRootNavigator: useRootNavigator,
  barrierLabel: '关闭设置面板',
  title: '设置',
  rows: const [
    (
      108.0,
      '我的记录',
      'assets/images/ui/home/home_task_sticker_add.webp',
      HomeSettingsAction.myRecords,
    ),
    (
      221.0,
      '编辑资料',
      'contact_notebook_pencil_transparent',
      HomeSettingsAction.editProfile,
    ),
    (334.0, '关于', 'question_bubble_transparent', HomeSettingsAction.about),
    (447.0, '退出登录', 'wooden_door_transparent', HomeSettingsAction.logout),
  ],
);
