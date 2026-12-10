import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

typedef _CoreProbeNative = ffi.Int32 Function(
  ffi.Pointer<Utf8> path,
  ffi.Pointer<ffi.Pointer<Utf8>> resultJson,
);
typedef CoreProbeDart = int Function(
  ffi.Pointer<Utf8> path,
  ffi.Pointer<ffi.Pointer<Utf8>> resultJson,
);

typedef _CoreJobCreateNative = ffi.Int32 Function(
  ffi.Pointer<Utf8> requestJson,
  ffi.Pointer<ffi.Pointer<ffi.Void>> job,
);
typedef CoreJobCreateDart = int Function(
  ffi.Pointer<Utf8> requestJson,
  ffi.Pointer<ffi.Pointer<ffi.Void>> job,
);

typedef _CoreJobRunNative = ffi.Int32 Function(ffi.Pointer<ffi.Void> job);
typedef CoreJobRunDart = int Function(ffi.Pointer<ffi.Void> job);

typedef _CoreJobProgressNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void> job,
  ffi.Pointer<ffi.Uint64> done,
  ffi.Pointer<ffi.Uint64> total,
);
typedef CoreJobProgressDart = int Function(
  ffi.Pointer<ffi.Void> job,
  ffi.Pointer<ffi.Uint64> done,
  ffi.Pointer<ffi.Uint64> total,
);

typedef _CoreJobResultNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void> job,
  ffi.Pointer<ffi.Pointer<Utf8>> resultJson,
);
typedef CoreJobResultDart = int Function(
  ffi.Pointer<ffi.Void> job,
  ffi.Pointer<ffi.Pointer<Utf8>> resultJson,
);

typedef _CoreJobCancelNative = ffi.Void Function(ffi.Pointer<ffi.Void> job);
typedef CoreJobCancelDart = void Function(ffi.Pointer<ffi.Void> job);

typedef _CoreJobDestroyNative = ffi.Void Function(ffi.Pointer<ffi.Void> job);
typedef CoreJobDestroyDart = void Function(ffi.Pointer<ffi.Void> job);

typedef _CoreFreeNative = ffi.Void Function(ffi.Pointer<ffi.Void> ptr);
typedef CoreFreeDart = void Function(ffi.Pointer<ffi.Void> ptr);

class NativeCoreBindings {
  NativeCoreBindings._(this.libraryPath, this.library)
    : coreProbe = library.lookupFunction<_CoreProbeNative, CoreProbeDart>(
        'core_probe',
      ),
      coreJobCreate =
          library.lookupFunction<_CoreJobCreateNative, CoreJobCreateDart>(
            'core_job_create',
          ),
      coreJobRun = library.lookupFunction<_CoreJobRunNative, CoreJobRunDart>(
        'core_job_run',
      ),
      coreJobProgress = library
          .lookupFunction<_CoreJobProgressNative, CoreJobProgressDart>(
            'core_job_progress',
          ),
      coreJobResult =
          library.lookupFunction<_CoreJobResultNative, CoreJobResultDart>(
            'core_job_result',
          ),
      coreJobCancel =
          library.lookupFunction<_CoreJobCancelNative, CoreJobCancelDart>(
            'core_job_cancel',
          ),
      coreJobDestroy =
          library.lookupFunction<_CoreJobDestroyNative, CoreJobDestroyDart>(
            'core_job_destroy',
          ),
      coreFree = library.lookupFunction<_CoreFreeNative, CoreFreeDart>(
        'core_free',
      );

  final String libraryPath;
  final ffi.DynamicLibrary library;

  final CoreProbeDart coreProbe;
  final CoreJobCreateDart coreJobCreate;
  final CoreJobRunDart coreJobRun;
  final CoreJobProgressDart coreJobProgress;
  final CoreJobResultDart coreJobResult;
  final CoreJobCancelDart coreJobCancel;
  final CoreJobDestroyDart coreJobDestroy;
  final CoreFreeDart coreFree;

  static String get _libFileName {
    if (Platform.isWindows) return 'decryptor_core.dll';
    if (Platform.isMacOS) return 'libdecryptor_core.dylib';
    return 'libdecryptor_core.so';
  }

  static List<String> candidateLibraryPaths() {
    final name = _libFileName;
    final exeDir = p.dirname(Platform.resolvedExecutable);
    final cwd = Directory.current.path;
    return [
      p.join(exeDir, name),
      p.join(cwd, 'native', 'target', 'release', name),
      p.join(cwd, 'native', 'target', 'debug', name),
      p.join(cwd, name),
    ];
  }

  static NativeCoreBindings? tryOpen() {
    for (final candidate in candidateLibraryPaths()) {
      if (File(candidate).existsSync()) {
        try {
          return NativeCoreBindings._(
            candidate,
            ffi.DynamicLibrary.open(candidate),
          );
        } catch (_) {
          // Try next candidate.
        }
      }
    }
    try {
      return NativeCoreBindings._(
        _libFileName,
        ffi.DynamicLibrary.open(_libFileName),
      );
    } catch (_) {
      return null;
    }
  }

  static NativeCoreBindings openAt(String path) {
    return NativeCoreBindings._(path, ffi.DynamicLibrary.open(path));
  }
}
