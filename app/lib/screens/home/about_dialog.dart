import 'package:flutter/material.dart';

import '../../core/support_links.dart';
import 'home_action_menu.dart';

enum HomeAboutAction { privacy, terms, support, deleteAccount }

Future<HomeAboutAction?> showHomeAboutDialog(
  BuildContext context, {
  bool useRootNavigator = true,
}) => showHomeActionMenu(
  context,
  useRootNavigator: useRootNavigator,
  barrierLabel: 'home_about_dialog',
  title: '拾星小宠  ·  版本 ${SupportLinks.appVersionLabel}',
  showBackButton: true,
  rows: const [
    (108.0, '隐私政策', 'about/icon_privacy', HomeAboutAction.privacy),
    (221.0, '用户协议', 'about/icon_terms', HomeAboutAction.terms),
    (334.0, '联系客服', 'about/icon_support', HomeAboutAction.support),
    (447.0, '删除账号', 'about/icon_delete', HomeAboutAction.deleteAccount),
  ],
);
