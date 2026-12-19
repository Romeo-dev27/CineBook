import 'package:flutter/material.dart';
import 'theme/app_theme.dart';
import 'services/theme_controller.dart';
import 'services/watch_country.dart';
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
  final WatchCountryController _watchCountryController =
      WatchCountryController();

  @override
  void initState() {
    super.initState();
    _themeController.load();
    _watchCountryController.load();
  }

  @override
  void dispose() {
    _themeController.dispose();
    _watchCountryController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Le pays des disponibilités est placé au-dessus de MaterialApp : toutes les pages, y compris celles
    // ouvertes plus tard (bibliothèque, fiche détaillée), le lisent et se redessinent quand il change.
    return WatchCountryScope(
      controller: _watchCountryController,
      child: ListenableBuilder(
        listenable: _themeController,
        builder: (context, _) => MaterialApp(
          title: 'CineBook — Le cinéma, par atmosphère',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.lightTheme,
          darkTheme: AppTheme.darkTheme,
          themeMode: _themeController.themeMode,
          home: HomeScreen(
            themeController: _themeController,
            watchCountryController: _watchCountryController,
          ),
        ),
      ),
    );
  }
}
