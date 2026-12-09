import 'dart:ffi' show Abi;
import 'dart:io';

import '../support.dart';

QvacDevice? _cached;

/// This device, as [QvacSupport.check] needs it: OS, version, the CPU this
/// process is built for, the machine's CPU when they differ, and memory.
///
/// Read once and cached. Each probe that fails leaves its field null
/// (unknown) rather than guessing. How each field is read:
///
/// - CPU of this process: `Abi.current()` from `dart:ffi`.
/// - macOS: version from `Platform.operatingSystemVersion`; memory and the
///   machine's CPU from `sysctl hw.memsize` and `hw.optional.arm64` (Apple
///   silicon answers 1, also to an x86_64 process under Rosetta 2: measured
///   2026-12-09).
/// - Linux and Android: memory from `/proc/meminfo`. Linux: distribution and
///   version from `/etc/os-release`. Android: API level and emulator from
///   `getprop` (not yet run on a phone).
/// - Windows: version from `Platform.operatingSystemVersion`; the machine's
///   CPU from `PROCESSOR_IDENTIFIER`, which names ARM on Windows on ARM (not
///   yet run there); memory is not read.
/// - iOS: version from `Platform.operatingSystemVersion`; a simulator sets
///   `SIMULATOR_DEVICE_NAME`; memory is not read.
QvacDevice detectQvacDevice() => _cached ??= _detect();

QvacDevice _detect() {
  final cpu = _cpuOf(Abi.current());
  final env = Platform.environment;
  if (Platform.isMacOS) {
    // Read apart: an Intel Mac may not know the arm64 key, and the memory
    // must not be lost with it.
    final memory = _run('/usr/sbin/sysctl', ['-n', 'hw.memsize'])?.trim();
    final arm64 = _run('/usr/sbin/sysctl', ['-n', 'hw.optional.arm64'])?.trim();
    return QvacDevice(
      os: QvacOs.macos,
      cpu: cpu,
      osVersion: _dotted(Platform.operatingSystemVersion),
      ramBytes: memory == null ? null : int.tryParse(memory),
      hardwareCpu: arm64 == '1'
          ? QvacCpu.arm64
          : memory !=
                null // sysctl ran, and this Mac has no arm64 CPU
          ? QvacCpu.x64
          : null,
    );
  }
  if (Platform.isLinux) {
    final release = _osRelease();
    return QvacDevice(
      os: QvacOs.linux,
      cpu: cpu,
      osVersion: release['VERSION_ID'],
      linuxDistro: release['ID'],
      ramBytes: _memTotal(),
    );
  }
  if (Platform.isAndroid) {
    final sdk = _run('getprop', ['ro.build.version.sdk'])?.trim();
    final qemu = _run('getprop', ['ro.kernel.qemu'])?.trim();
    final hardware = _run('getprop', ['ro.hardware'])?.trim() ?? '';
    final emulator = qemu == '1' || hardware.contains('goldfish') || hardware.contains('ranchu');
    return QvacDevice(
      os: QvacOs.android,
      cpu: cpu,
      osVersion: sdk == null || sdk.isEmpty ? null : sdk,
      ramBytes: _memTotal(),
      isPhysicalDevice: sdk == null ? null : !emulator,
    );
  }
  if (Platform.isWindows) {
    final id = env['PROCESSOR_IDENTIFIER'];
    return QvacDevice(
      os: QvacOs.windows,
      cpu: cpu,
      osVersion: _windowsVersion(Platform.operatingSystemVersion),
      hardwareCpu: id == null
          ? null
          : id.toUpperCase().contains('ARM')
          ? QvacCpu.arm64
          : cpu,
    );
  }
  if (Platform.isIOS) {
    return QvacDevice(
      os: QvacOs.ios,
      cpu: cpu,
      osVersion: _dotted(Platform.operatingSystemVersion),
      isPhysicalDevice: !env.containsKey('SIMULATOR_DEVICE_NAME'),
    );
  }
  return QvacDevice(os: QvacOs.other, cpu: cpu, osVersion: Platform.operatingSystemVersion);
}

QvacCpu _cpuOf(Abi abi) {
  final name = abi.toString(); // such as 'macos_arm64' or 'windows_x64'
  if (name.endsWith('_arm64')) return QvacCpu.arm64;
  if (name.endsWith('_x64')) return QvacCpu.x64;
  if (name.endsWith('_arm')) return QvacCpu.arm;
  if (name.endsWith('_ia32')) return QvacCpu.ia32;
  if (name.endsWith('_riscv64')) return QvacCpu.riscv64;
  return QvacCpu.other;
}

/// The first dotted number, such as `26.7.3` in `Version 26.7.3 (Build ...)`.
String? _dotted(String text) => RegExp(r'\d+(\.\d+)*').firstMatch(text)?.group(0);

/// `10.0.19045` from `"Windows 10 Pro" 10.0 (Build 19045)`.
String? _windowsVersion(String text) {
  final m = RegExp(r'(\d+\.\d+)\s*\(Build (\d+)\)').firstMatch(text);
  return m == null ? _dotted(text) : '${m.group(1)}.${m.group(2)}';
}

Map<String, String> _osRelease() {
  try {
    return {
      for (final line in File('/etc/os-release').readAsLinesSync())
        if (line.contains('='))
          line.substring(0, line.indexOf('=')): line.substring(line.indexOf('=') + 1).replaceAll('"', ''),
    };
  } on FileSystemException {
    return const {};
  }
}

int? _memTotal() {
  try {
    final line = File('/proc/meminfo').readAsLinesSync().firstWhere((l) => l.startsWith('MemTotal:'));
    final kb = int.tryParse(RegExp(r'\d+').firstMatch(line)?.group(0) ?? '');
    return kb == null ? null : kb * 1024;
  } on Object {
    return null;
  }
}

String? _run(String exe, List<String> args) {
  try {
    final r = Process.runSync(exe, args);
    return r.exitCode == 0 ? r.stdout as String : null;
  } on Object {
    return null;
  }
}
