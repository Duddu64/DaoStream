import 'package:daostream/presentation/theme/theme_factory.dart';
import 'package:daostream/presentation/widgets/theme_wallpaper_backdrop.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('ThemeWallpaperBackdrop renders child cleanly', (tester) async {
    const config = DaoThemeConfig();

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: config.buildThemeData(brightness: Brightness.dark),
          home: const ThemeWallpaperBackdrop(
            overrideConfig: config,
            child: Scaffold(body: Center(child: Text('DaoStream'))),
          ),
        ),
      ),
    );

    expect(find.text('DaoStream'), findsOneWidget);
  });
}
