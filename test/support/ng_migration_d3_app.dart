import 'package:flutter/material.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/nextgen_l10n.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Production scope and theme only: callers own the real gateway/controller.
Widget ngD3App({
  required SharedPreferences preferences,
  required NextGenGateway gateway,
  required Widget child,
  List<NavigatorObserver> observers = const [],
  Brightness brightness = Brightness.light,
  ThemeData? theme,
}) => MaterialApp(
  navigatorObservers: observers,
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  theme: theme ?? nextGenTheme(brightness, NextGenLook.instance),
  builder: (_, navigator) => NgLocalizationScope(
    child: NgScope(
      gateway: gateway,
      connManager: ConnectionManager(preferences),
      connections: [gateway.connection],
      switchTo: (_) async {},
      addGateway: () async {},
      signOut: (_) async {},
      reload: () async {},
      signInAgain: () async {},
      child: navigator!,
    ),
  ),
  home: child,
);
