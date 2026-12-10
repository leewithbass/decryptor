import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

import '../domain/batch_models.dart';
import 'native_bindings.dart';

class NativeJobRequest {
  const NativeJobRequest({
    required this.inputPath,
    required this.outputDirectory,
    required this.outputFormat,
    required this.verifyOutput,
    required this.organizeByKind,
    this.seeddbPath,
    this.allowOnlineSeed = true,
  });

  final String inputPath;
  final String outputDirectory;
  final OutputFormat outputFormat;
  final bool verifyOutput;
  final bool organizeByKind;
  final String? seeddbPath;
  final bool allowOnlineSeed;

  Map<String, dynamic> toJson() => {
    'inputPath': inputPath,
    'outputDirectory': outputDirectory,
    'outputFormat': outputFormat.name,
    'verifyOutput': verifyOutput,
    'organizeByKind': organizeByKind,
    if (seeddbPath != null) 'seeddbPath': seeddbPath,
    'allowOnlineSeed': allowOnlineSeed,
  };
}

class NativeJobResult {
  const NativeJobResult({
    required this.code,
    required this.status,
    required this.bytesWritten,
    required this.verified,
    required this.message,
    this.outputPath,
  });

  final int code;
  final String status;
  final String? outputPath;
  final int bytesWritten;
  final bool verified;
  final String message;

  factory NativeJobResult.fromJson(Map<String, dynamic> json) {
    return NativeJobResult(
      code: (json['code'] as num?)?.toInt() ?? -99,
      status: (json['status'] as String?) ?? 'failed',
      outputPath: json['outputPath'] as String?,
      bytesWritten: (json['bytesWritten'] as num?)?.toInt() ?? 0,
      verified: (json['verified'] as bool?) ?? false,
      message: (json['message'] as String?) ?? '未知结果',
    );
  }
}

class ActiveNativeJob {
  ActiveNativeJob._(this._bindings, this._jobPtr, this._completion);

  final NativeCoreBindings _bindings;
  final ffi.Pointer<ffi.Void> _jobPtr;
  final Future<NativeJobResult> _completion;
  bool _destroyed = false;

  Future<NativeJobResult> get completion => _completion;

  ({int done, int total}) pollProgress() {
    if (_destroyed) return const (done: 0, total: 0);
    final donePtr = calloc<ffi.Uint64>();
    final totalPtr = calloc<ffi.Uint64>();
    try {
      final rc = _bindings.coreJobProgress(_jobPtr, donePtr, totalPtr);
      if (rc != 0) return const (done: 0, total: 0);
      return (done: donePtr.value, total: totalPtr.value);
    } finally {
      calloc.free(donePtr);
      calloc.free(totalPtr);
    }
  }

  void cancel() {
    if (_destroyed) return;
    _bindings.coreJobCancel(_jobPtr);
  }

  void _destroy() {
    if (_destroyed) return;
    _destroyed = true;
    _bindings.coreJobDestroy(_jobPtr);
  }
}

int _runJobBlockingInIsolate(String libraryPath, int jobAddress) {
  final bindings = NativeCoreBindings.openAt(libraryPath);
  return bindings.coreJobRun(ffi.Pointer<ffi.Void>.fromAddress(jobAddress));
}

class NativeCoreAdapter {
  NativeCoreAdapter._(this._bindings);

  final NativeCoreBindings _bindings;

  static NativeCoreAdapter? tryCreate() {
    final bindings = NativeCoreBindings.tryOpen();
    if (bindings == null) return null;
    return NativeCoreAdapter._(bindings);
  }

  String get libraryPath => _bindings.libraryPath;

  static String? resolveBundledSeeddbPath() {
    final exeDir = p.dirname(Platform.resolvedExecutable);
    final cwd = Directory.current.path;
    final candidates = [
      p.join(exeDir, 'seeddb.bin'),
      p.join(exeDir, 'assets', 'seeddb.bin'),
      p.join(cwd, 'assets', 'seeddb.bin'),
      p.join(cwd, 'seeddb.bin'),
    ];
    for (final c in candidates) {
      if (File(c).existsSync()) return c;
    }
    return null;
  }

  ProbeResult probeFile(String path) {
    final pathPtr = path.toNativeUtf8();
    final outPtrPtr = calloc<ffi.Pointer<Utf8>>();
    try {
      final rc = _bindings.coreProbe(pathPtr, outPtrPtr);
      final outPtr = outPtrPtr.value;
      if (rc != 0 || outPtr == ffi.nullptr) {
        return ProbeResult(
          isValid: false,
          containerFormat: ContainerFormat.unknown,
          kind: TitleKind.unknown,
          titleId: '未知',
          version: '未知',
          encryption: EncryptionState.unknown,
          sizeBytes: 0,
          errorReason: '原生核心探测失败（错误码 $rc）',
        );
      }
      try {
        final raw = outPtr.toDartString();
        final map = jsonDecode(raw) as Map<String, dynamic>;
        return ProbeResult(
          isValid: (map['isValid'] as bool?) ?? false,
          containerFormat: ContainerFormat.fromName(
            map['containerFormat'] as String?,
          ),
          kind: TitleKind.fromName(map['titleKind'] as String?),
          titleId: (map['titleId'] as String?) ?? '未知',
          version: (map['version'] as String?) ?? '未知',
          encryption: EncryptionState.fromName(map['encryption'] as String?),
          sizeBytes: (map['sizeBytes'] as num?)?.toInt() ?? 0,
          errorReason: map['errorReason'] as String?,
        );
      } finally {
        _bindings.coreFree(outPtr.cast());
      }
    } finally {
      calloc.free(pathPtr);
      calloc.free(outPtrPtr);
    }
  }

  ActiveNativeJob startJob(NativeJobRequest request) {
    final reqJson = jsonEncode(request.toJson());
    final reqPtr = reqJson.toNativeUtf8();
    final jobPtrPtr = calloc<ffi.Pointer<ffi.Void>>();
    try {
      final rc = _bindings.coreJobCreate(reqPtr, jobPtrPtr);
      final jobPtr = jobPtrPtr.value;
      if (rc != 0 || jobPtr == ffi.nullptr) {
        throw StateError('无法创建原生处理任务（错误码 $rc）');
      }

      late final ActiveNativeJob activeJob;
      final completion = _executeAndCollect(
        libraryPath: _bindings.libraryPath,
        jobPtr: jobPtr,
        onFinallyDestroy: () => activeJob._destroy(),
      );
      activeJob = ActiveNativeJob._(_bindings, jobPtr, completion);
      return activeJob;
    } finally {
      calloc.free(reqPtr);
      calloc.free(jobPtrPtr);
    }
  }

  Future<NativeJobResult> _executeAndCollect({
    required String libraryPath,
    required ffi.Pointer<ffi.Void> jobPtr,
    required void Function() onFinallyDestroy,
  }) async {
    final jobAddress = jobPtr.address;
    try {
      final runCode = await Isolate.run(
        () => _runJobBlockingInIsolate(libraryPath, jobAddress),
      );
      final outPtrPtr = calloc<ffi.Pointer<Utf8>>();
      try {
        final resRc = _bindings.coreJobResult(jobPtr, outPtrPtr);
        final outPtr = outPtrPtr.value;
        if (resRc == 0 && outPtr != ffi.nullptr) {
          try {
            final map =
                jsonDecode(outPtr.toDartString()) as Map<String, dynamic>;
            return NativeJobResult.fromJson(map);
          } finally {
            _bindings.coreFree(outPtr.cast());
          }
        }
        return NativeJobResult(
          code: runCode,
          status: runCode == 0 ? 'completed' : 'failed',
          bytesWritten: 0,
          verified: false,
          message: '任务返回状态码 $runCode',
        );
      } finally {
        calloc.free(outPtrPtr);
      }
    } finally {
      onFinallyDestroy();
    }
  }
}
