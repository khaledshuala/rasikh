import 'package:cupertino_ui/cupertino_ui.dart' show GlobalCupertinoLocalizations;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_localizations/flutter_localizations.dart' show GlobalWidgetsLocalizations;
import 'package:material_ui/material_ui.dart';

import 'app/app.dart';
import 'l10n/tr.dart';
import 'ui/home_screen.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(['IBM Plex Sans Arabic'], await rootBundle.loadString('assets/fonts/OFL.txt'));
  });
  await App.start();
  runApp(const RasikhApp());
  await App.I.afterStart();
}

class RasikhApp extends StatelessWidget {
  const RasikhApp({super.key});

  @override
  Widget build(BuildContext context) {
    final s = App.I.settings;
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        Tr.lang = Tr.resolve(s.language);
        return MaterialApp(
          key: ValueKey(Tr.lang), // rebuild every screen when the language changes
          title: tr('راسخ'),
          debugShowCheckedModeBanner: false,
          locale: Locale(Tr.lang),
          supportedLocales: const [Locale('ar'), Locale('en'), Locale('de')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          themeMode: s.theme,
          theme: rasikhTheme(Brightness.light),
          darkTheme: rasikhTheme(Brightness.dark),
          builder: (context, child) {
            final m = MediaQuery.of(context);
            // The user's font size multiplies the size set on the phone.
            final scale = (m.textScaler.scale(16) / 16 * s.textScale).clamp(.8, 2.0);
            return MediaQuery(data: m.copyWith(textScaler: TextScaler.linear(scale)), child: child!);
          },
          home: const HomeScreen(),
        );
      },
    );
  }
}
