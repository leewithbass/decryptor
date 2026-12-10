import 'package:fluent_ui/fluent_ui.dart';

import 'app_shell.dart';
import 'theme.dart';

class DecryptorApp extends StatelessWidget {
  const DecryptorApp({
    super.key,
    this.useCustomWindowCaption = true,
  });

  final bool useCustomWindowCaption;

  @override
  Widget build(BuildContext context) {
    return FluentApp(
      title: 'Batch CIA CCI Decryptor',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.system,
      theme: buildAppTheme(Brightness.light),
      darkTheme: buildAppTheme(Brightness.dark),
      home: AppShell(useCustomWindowCaption: useCustomWindowCaption),
    );
  }
}
