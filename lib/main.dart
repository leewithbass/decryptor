import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';

import 'app/app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) {
    final window = WindowManager.instance.getCurrent();
    if (window != null) {
      window.title = 'Batch CIA CCI Decryptor';
      window.titleBarStyle = TitleBarStyle.hidden;
      window.setSize(const Size(1200, 800).toNative(), false);
      window.minimumSize = const Size(760, 580).toNative();
      window.center();
      window.show();
    }
  }

  runApp(
    const ProviderScope(
      child: DecryptorApp(),
    ),
  );
}
