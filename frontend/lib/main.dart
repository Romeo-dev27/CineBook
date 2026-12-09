import 'package:flutter/material.dart';
import 'theme/app_theme.dart';
import 'services/theme_controller.dart';
import 'screens/home_screen.dart';

void main() {
  runApp(const CineBookApp());
}

class CineBookApp extends StatefulWidget {
  const CineBookApp({super.key});

  @override
  State<CineBookApp> createState() => _CineBookAppState();
}

class _CineBookAppState extends State<CineBookApp> {
  final ThemeController _themeController = ThemeController();

  @override
  void initState() {
    super.initState();
    _themeController.load();
  }

  @override
  void dispose() {
    _themeController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _themeController,
      builder: (context, _) => MaterialApp(
        title: 'CineBook — Le cinéma, par atmosphère',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.lightTheme,
        darkTheme: AppTheme.darkTheme,
        themeMode: _themeController.themeMode,
        home: HomeScreen(themeController: _themeController),
      ),
    );
  }
}
