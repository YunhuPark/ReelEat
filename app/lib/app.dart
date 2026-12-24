import 'package:flutter/widgets.dart';

import 'core/api.dart';
import 'core/device.dart';
import 'core/store.dart';
import 'tactile/undo_snackbar.dart';

/// 화면들이 같이 쓰는 것들.
class App {
  App({required this.api, required this.store, this.device = const Device()});

  final ReelApi api;
  final PlaceStore store;
  final Device device;
  final undo = UndoSnackbarController();
}

class AppScope extends InheritedWidget {
  const AppScope({super.key, required this.app, required super.child});

  final App app;

  static App of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AppScope>()!.app;

  @override
  bool updateShouldNotify(AppScope oldWidget) => false;
}
