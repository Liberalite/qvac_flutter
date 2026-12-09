import 'client.dart';
import 'model_catalog.dart';

/// The operating systems [QvacSupport] knows.
enum QvacOs { macos, windows, linux, android, ios, web, other }

/// CPU families, as a process or a machine is built for them.
enum QvacCpu { arm64, x64, arm, ia32, riscv64, other }

/// What [QvacSupport] needs to know about a device. On native platforms
/// `detectQvacDevice()` (from `package:qvac/io.dart`) fills it in.
class QvacDevice {
  const QvacDevice({
    required this.os,
    required this.cpu,
    this.osVersion,
    this.hardwareCpu,
    this.ramBytes,
    this.linuxDistro,
    this.isPhysicalDevice,
  });

  /// A web browser: no worker can run there.
  const QvacDevice.web() : this(os: QvacOs.web, cpu: QvacCpu.other);

  final QvacOs os;

  /// The CPU this process is built for: the runtime it starts must match.
  final QvacCpu cpu;

  /// Dotted numbers: macOS `26.7.3`, iOS `17.2`, Windows `10.0.19045`,
  /// Ubuntu `22.04`, and on Android the API level, such as `29`.
  final String? osVersion;

  /// The machine's own CPU when it differs from [cpu]: an x64 app under
  /// Rosetta 2 on Apple silicon, or under Windows' x64 emulation on ARM.
  final QvacCpu? hardwareCpu;

  /// Physical memory, when the platform tells it.
  final int? ramBytes;

  /// Linux only: the `ID` of `/etc/os-release`, such as `ubuntu`.
  final String? linuxDistro;

  /// Android and iOS: false on an emulator or simulator.
  final bool? isPhysicalDevice;

  /// True when the process runs translated to another CPU family.
  bool get isTranslated => hardwareCpu != null && hardwareCpu != cpu;

  /// The first number of [osVersion], or null.
  int? get majorVersion => int.tryParse(RegExp(r'\d+').firstMatch(osVersion ?? '')?.group(0) ?? '');

  @override
  String toString() {
    final ram = ramBytes == null ? '' : ', ${(ramBytes! / _gib).toStringAsFixed(0)} GB';
    final hw = isTranslated ? ' (on ${hardwareCpu!.name} hardware)' : '';
    return '${os.name} ${osVersion ?? '?'}${linuxDistro == null ? '' : ' ($linuxDistro)'}, ${cpu.name}$hw$ram';
  }
}

/// How sure [QvacSupport] is that QVAC runs on a device.
enum QvacSupportLevel {
  /// qvac_flutter has run QVAC on this kind of device and measured it.
  measured,

  /// QVAC's own docs list it; qvac_flutter has not run there yet.
  documented,

  /// Neither: it may work. An app tries it only when it opts in.
  untested,

  /// Below QVAC's minimum, no build of its engine exists for it, or
  /// qvac_flutter cannot start the worker there yet.
  unsupported,
}

const int _gib = 1024 * 1024 * 1024;

/// Whether QVAC can run on this device, and why, in plain words.
///
/// [check] decides from the device alone (OS, version, CPU, memory) before
/// any worker starts; [checkFit] asks the running worker whether given
/// models fit in memory. Everything that is not [onDevice] goes through a
/// QVAC server. Each rule and its source is in `docs/SUPPORT.md`; nothing is
/// called supported that was neither measured nor documented by QVAC.
class QvacSupport {
  const QvacSupport({required this.level, required this.reason, this.device});

  final QvacSupportLevel level;

  /// One or two plain sentences: what was found, and what to do.
  final String reason;
  final QvacDevice? device;

  /// On-device is expected to work: measured here, or documented by QVAC.
  bool get onDevice => level == QvacSupportLevel.measured || level == QvacSupportLevel.documented;

  /// The QVAC server route is the one to take.
  bool get recommendServer => !onDevice;

  /// Whether to start the worker here: when [onDevice], or when untested and
  /// the app opted in with [allowUntested].
  bool allows({bool allowUntested = false}) => onDevice || (allowUntested && level == QvacSupportLevel.untested);

  /// QVAC's minimums, from its docs (read 2026-12-09) and the binaries.
  static const minimums = {
    QvacOs.macos: 'macOS 14 on Apple silicon (QVAC docs); its binaries are linked for macOS 13.0',
    QvacOs.ios: 'iOS 17 on arm64 (QVAC docs)',
    QvacOs.android: 'Android 10 (API 29), arm64, a real phone, not an emulator (QVAC docs)',
    QvacOs.windows: 'Windows 10 on x64 (QVAC docs)',
    QvacOs.linux: 'Ubuntu 22 on x64 or arm64 (QVAC docs)',
  };

  /// Decides from the device alone, before any worker starts.
  static QvacSupport check(QvacDevice device) {
    final platform = _platform(device);
    final ram = device.ramBytes;
    if (platform.onDevice && ram != null && ram < 4 * _gib) {
      return QvacSupport(
        level: QvacSupportLevel.untested,
        reason:
            '${platform.reason} QVAC recommends 4 GB of memory and this device has '
            '${(ram / _gib).toStringAsFixed(1)} GB, so it may not hold a model.',
        device: device,
      );
    }
    return platform;
  }

  /// Asks the running worker whether [models] fit in this device's memory
  /// together, before anything is downloaded or loaded.
  static Future<QvacSupport> checkFit(QvacClient client, List<QvacModel> models) async {
    final fit = await client.assessModelFit(models);
    final names = models.map((m) => m.name).join(', ');
    final why = [
      for (final m in fit.raw['models'] as List? ?? const [])
        if (m is Map && m['reason'] is String) m['reason'] as String,
    ];
    final detail = why.isEmpty ? '' : ' (${why.join('; ')})';
    return switch (fit.verdict) {
      'fits' => QvacSupport(
        level: QvacSupportLevel.measured,
        reason: 'The QVAC worker checked this device: $names fit in memory.',
      ),
      'does-not-fit' => QvacSupport(
        level: QvacSupportLevel.unsupported,
        reason: '$names need more memory than this device has$detail. Pick a smaller model or use a QVAC server.',
      ),
      _ => QvacSupport(
        level: QvacSupportLevel.untested,
        reason: 'The QVAC worker could not tell whether $names fit in memory$detail.',
      ),
    };
  }

  static QvacSupport _platform(QvacDevice d) {
    QvacSupport say(QvacSupportLevel level, String reason) => QvacSupport(level: level, reason: reason, device: d);
    const server = 'Use a QVAC server.';
    final v = d.majorVersion;

    switch (d.os) {
      case QvacOs.web:
        return say(QvacSupportLevel.unsupported, 'A web browser cannot run the QVAC worker. $server');

      case QvacOs.android:
        // The app itself runs from API 24; the worker needs all three of these.
        final gaps = [
          if (v != null && v < 29) 'it runs API $v, below API 29',
          if (d.cpu != QvacCpu.arm64) 'this app runs as ${d.cpu.name}, not arm64',
          if (d.isPhysicalDevice == false) 'it is an emulator',
        ];
        if (gaps.isNotEmpty) {
          return say(
            QvacSupportLevel.unsupported,
            'QVAC needs ${minimums[QvacOs.android]}, and ${gaps.join(', ')}. $server',
          );
        }
        if (v == null || d.isPhysicalDevice == null) {
          return say(
            QvacSupportLevel.untested,
            'The Android version or the emulator check could not be read on this phone, so it is untested.',
          );
        }
        return say(
          QvacSupportLevel.documented,
          'QVAC documents Android 10 (API 29) or later on arm64 phones; qvac_flutter runs the worker inside the '
          'app on Bare Kit, and has not been measured on a phone yet.',
        );

      case QvacOs.ios:
        final gaps = [
          if (v != null && v < 17) 'it runs iOS $v',
          if (d.cpu != QvacCpu.arm64) 'its CPU is ${d.cpu.name}',
        ];
        return say(
          QvacSupportLevel.unsupported,
          'qvac_flutter cannot run QVAC on iOS yet (roadmap phase 3). '
          '${gaps.isEmpty ? 'This device meets QVAC\'s own minimum' : 'QVAC itself needs ${minimums[QvacOs.ios]}, and ${gaps.join(', ')}'}. '
          '$server',
        );

      case QvacOs.macos:
        if (v != null && v < 13) {
          return say(
            QvacSupportLevel.unsupported,
            'QVAC\'s engine is built for macOS 13.0 or later (read from its binaries) and QVAC documents macOS 14; '
            'this Mac runs ${d.osVersion}. $server',
          );
        }
        if (d.cpu == QvacCpu.arm64) {
          if (v == null) return say(QvacSupportLevel.untested, 'The macOS version could not be read.');
          if (v >= 26) {
            return say(QvacSupportLevel.measured, 'Measured by qvac_flutter on Apple silicon with macOS 26.');
          }
          if (v >= 14) {
            return say(
              QvacSupportLevel.documented,
              'QVAC documents macOS 14 or later on Apple silicon; qvac_flutter itself was measured on macOS 26 only.',
            );
          }
          return say(
            QvacSupportLevel.untested,
            'QVAC\'s binaries load on macOS 13, but QVAC documents macOS 14 or later; not tried on 13.',
          );
        }
        if (d.cpu == QvacCpu.x64 && d.hardwareCpu == QvacCpu.arm64) {
          // This app is x64 and runs under Rosetta 2: docs/SUPPORT.md, "Intel Macs".
          if (v != null && v >= 26) {
            return say(
              QvacSupportLevel.measured,
              'This x64 app runs under Rosetta 2. qvac_flutter measured QVAC\'s Intel build that way on Apple '
              'silicon with macOS 26: it still uses the GPU, though its first start is slower.',
            );
          }
          return say(
            QvacSupportLevel.untested,
            'This x64 app runs under Rosetta 2; QVAC\'s Intel build was measured that way on macOS 26 only.',
          );
        }
        if (d.cpu == QvacCpu.x64) {
          return say(
            QvacSupportLevel.untested,
            'QVAC documents Apple silicon only. Its engine has an Intel build (@qvac/fabric-darwin-x64) that '
            'qvac_flutter ran under Rosetta 2 on Apple silicon, never on an Intel Mac or its graphics.',
          );
        }
        return say(QvacSupportLevel.unsupported, 'QVAC has no build for macOS on ${d.cpu.name}. $server');

      case QvacOs.windows:
        if (d.cpu == QvacCpu.arm64) {
          return say(
            QvacSupportLevel.unsupported,
            'QVAC has no Windows on ARM build of its engine (no @qvac/fabric-win32-arm64 on npm). An x64 build of '
            'this app could run under Windows\' x64 emulation, untested. $server',
          );
        }
        if (d.cpu != QvacCpu.x64) {
          return say(QvacSupportLevel.unsupported, 'QVAC has no build for Windows on ${d.cpu.name}. $server');
        }
        if (v != null && v < 10) {
          return say(QvacSupportLevel.unsupported, 'QVAC needs Windows 10 or later. $server');
        }
        if (d.hardwareCpu == QvacCpu.arm64) {
          return say(
            QvacSupportLevel.untested,
            'This is Windows on ARM running the x64 build under Windows\' emulation; QVAC has no ARM build for '
            'Windows and this path is untested.',
          );
        }
        return say(
          QvacSupportLevel.documented,
          'QVAC documents Windows 10 or later on x64 (Vulkan or CUDA); qvac_flutter has not run on Windows yet.',
        );

      case QvacOs.linux:
        if (d.cpu != QvacCpu.x64 && d.cpu != QvacCpu.arm64) {
          return say(QvacSupportLevel.unsupported, 'QVAC has no build for Linux on ${d.cpu.name}. $server');
        }
        if (d.linuxDistro == 'ubuntu' && v != null) {
          if (v >= 22) {
            return say(
              QvacSupportLevel.documented,
              'QVAC documents Ubuntu 22 or later on x64 and arm64 (Vulkan, CUDA, ROCm); qvac_flutter has not run '
              'on Linux yet.',
            );
          }
          return say(
            QvacSupportLevel.unsupported,
            'QVAC documents Ubuntu 22 or later; this is Ubuntu ${d.osVersion}. $server',
          );
        }
        return say(
          QvacSupportLevel.untested,
          'QVAC documents Ubuntu 22 or later; ${d.linuxDistro ?? 'this distribution'} ${d.osVersion ?? ''} is untested.'
              .replaceAll('  ', ' '),
        );

      case QvacOs.other:
        return say(QvacSupportLevel.unsupported, 'QVAC does not run on this operating system. $server');
    }
  }

  @override
  String toString() => 'QvacSupport(${level.name}): $reason';
}
