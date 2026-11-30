import 'package:flutter/material.dart';

import 'app_state.dart';
import 'ui/home_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final state = ShowState();
  await state.restore();
  runApp(SbShowBuilderApp(state: state));
}

class SbShowBuilderApp extends StatelessWidget {
  const SbShowBuilderApp({super.key, required this.state});
  final ShowState state;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'SB Show Builder',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      brightness: Brightness.dark,
      colorSchemeSeed: Colors.amber,
      useMaterial3: true,
    ),
    home: HomePage(state: state),
  );
}
