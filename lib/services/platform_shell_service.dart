import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

/// Opens directories or reveals files using native Win32 Shell APIs without
/// spawning cmd.exe, batch scripts, or external CLI shells.
class PlatformShellService {
  const PlatformShellService();

  Future<bool> openDirectory(String directoryPath) async {
    final dir = Directory(directoryPath);
    if (!await dir.exists()) return false;
    if (!Platform.isWindows) return false;
    return _shellExecuteOpen(dir.path, null);
  }

  Future<bool> revealFile(String filePath) async {
    final file = File(filePath);
    if (!await file.exists()) {
      return openDirectory(p.dirname(filePath));
    }
    if (!Platform.isWindows) return false;
    return _shellExecuteOpen('explorer.exe', '/select,"${file.path}"');
  }

  static bool _shellExecuteOpen(String target, String? parameters) {
    try {
      final shell32 = ffi.DynamicLibrary.open('shell32.dll');
      final shellExecuteW = shell32.lookupFunction<
          ffi.IntPtr Function(
            ffi.IntPtr hwnd,
            ffi.Pointer<Utf16> lpOperation,
            ffi.Pointer<Utf16> lpFile,
            ffi.Pointer<Utf16> lpParameters,
            ffi.Pointer<Utf16> lpDirectory,
            ffi.Int32 nShowCmd,
          ),
          int Function(
            int hwnd,
            ffi.Pointer<Utf16> lpOperation,
            ffi.Pointer<Utf16> lpFile,
            ffi.Pointer<Utf16> lpParameters,
            ffi.Pointer<Utf16> lpDirectory,
            int nShowCmd,
          )>('ShellExecuteW');

      final opPtr = 'open'.toNativeUtf16();
      final filePtr = target.toNativeUtf16();
      final paramsPtr = parameters != null ? parameters.toNativeUtf16() : ffi.nullptr;
      try {
        // SW_SHOWNORMAL = 1; ShellExecuteW returns > 32 on success.
        final hInst = shellExecuteW(0, opPtr, filePtr, paramsPtr, ffi.nullptr, 1);
        return hInst > 32;
      } finally {
        calloc.free(opPtr);
        calloc.free(filePtr);
        if (paramsPtr != ffi.nullptr) calloc.free(paramsPtr);
      }
    } catch (_) {
      return false;
    }
  }
}
