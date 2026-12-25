import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'look.dart';
import 'pages/question.dart';
import 'pages/shell.dart';
import 'state.dart';
import 'words.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(HusnexaApp(state: await AppState.start()));
}

class HusnexaApp extends StatelessWidget {
  final AppState state;

  const HusnexaApp({super.key, required this.state});

  @override
  Widget build(BuildContext context) => AppScope(
    state: state,
    child: Builder(
      builder: (context) {
        final state = AppScope.of(context);
        return MaterialApp(
          title: 'Husnexa Send',
          debugShowCheckedModeBanner: false,
          theme: look(Brightness.light),
          darkTheme: look(Brightness.dark),
          themeMode: state.theme,
          locale: state.lang.locale,
          supportedLocales: [for (final lang in Lang.values) lang.locale],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          builder: (context, pages) => QuestionLayer(pages: pages!),
          home: const Shell(),
        );
      },
    ),
  );
}
