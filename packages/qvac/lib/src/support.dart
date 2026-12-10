import 'client.dart';
import 'errors.dart';
import 'model_catalog.dart';
import 'models.dart' show ModelFit;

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
    final ram = ramBytes == null ? '' : ', ${(ramBytes! / 1e9).round()} GB';
    final hw = isTranslated ? ' (on ${hardwareCpu!.name} hardware)' : '';
    return '${os.name} ${osVersion ?? '?'}${linuxDistro == null ? '' : ' ($linuxDistro)'}, ${cpu.name}$hw$ram';
  }
}

/// QVAC cannot run on this device: thrown by `connectQvac` instead of
/// switching to a server. [support] says why, in plain words, with the
/// device as it was read. Code `UNSUPPORTED_PLATFORM`.
class QvacNotSupportedException extends QvacException {
  QvacNotSupportedException(this.support) : super(support.reason, code: 'UNSUPPORTED_PLATFORM');

  final QvacSupport support;

  @override
  String toString() => 'QvacNotSupportedException(${support.level.name}): ${support.reason}';
}

/// How sure [QvacSupport] is that QVAC runs on a device.
enum QvacSupportLevel {
  /// qvac_sdk has run QVAC on this kind of device and measured it.
  measured,

  /// QVAC's own docs list it; qvac_sdk has not run there yet.
  documented,

  /// Neither: it may work. An app tries it only when it opts in.
  untested,

  /// Below QVAC's minimum, no build of its engine exists for it, or
  /// qvac_sdk cannot start the worker there yet.
  unsupported,
}

/// Whether QVAC can run on this device, and why, in plain words.
///
/// [check] decides from the device alone (OS, version, CPU, memory) before
/// any worker starts; [checkFit] asks the running worker whether given
/// models fit in memory. Everything that is not [onDevice] is not supported
/// here: `connectQvac` throws [QvacNotSupportedException] with [reason], and
/// nothing switches to a server by itself. Each rule and its source is in
/// `docs/SUPPORT.md`; nothing is called supported that was neither measured
/// nor documented by QVAC.
class QvacSupport {
  const QvacSupport({required this.level, required this.reason, this.device});

  final QvacSupportLevel level;

  /// One or two plain sentences: what was found, and whether QVAC runs here.
  final String reason;
  final QvacDevice? device;

  /// On-device is expected to work: measured here, or documented by QVAC.
  bool get onDevice => level == QvacSupportLevel.measured || level == QvacSupportLevel.documented;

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
    if (!platform.onDevice || ram == null) return platform;
    // In GB as devices are sold: a "4 GB" iPhone 11 or Android phone reports
    // less than 4 GiB to apps, and must still count as 4 GB.
    final gb = (ram / 1e9).round();
    if (gb < 2) {
      return QvacSupport(
        level: QvacSupportLevel.unsupported,
        reason: 'On-device AI needs at least 2 GB of memory. This device has $gb GB.',
        device: device,
      );
    }
    if (gb < 4) {
      return QvacSupport(
        level: QvacSupportLevel.untested,
        reason:
            'On-device AI needs about 4 GB of memory. This device has $gb GB, '
            'so it is untested here; small models may still work.',
        device: device,
      );
    }
    return platform;
  }

  /// Asks the running worker whether [models] and [loads] fit in this
  /// device's memory together, before anything is downloaded or loaded. A
  /// model loaded with a config, or made of several files, goes in [loads]
  /// (see [QvacLoad]). When the worker cannot check a load, the answer is
  /// untested, not a refusal.
  static Future<QvacSupport> checkFit(
    QvacClient client,
    List<QvacModel> models, {
    List<QvacLoad> loads = const [],
  }) async {
    final names = [...models.map((m) => m.name), ...loads.map((l) => l.name)].join(', ');
    final ModelFit fit;
    try {
      fit = await client.assessModelFit(models, loads: loads);
    } on QvacException catch (e) {
      // Measured 2026-12-10 (QVAC 0.26.0): the worker answers this for a
      // load it cannot measure, such as an upscaler checked without its
      // upscale mode.
      if (e.code != 'MODEL_FIT_REJECTED') rethrow;
      return QvacSupport(
        level: QvacSupportLevel.untested,
        reason: 'QVAC could not check whether $names fits in memory. Loading it may still work.',
      );
    }
    final why = [
      for (final m in fit.raw['models'] as List? ?? const [])
        if (m is Map && m['reason'] is String) m['reason'] as String,
    ];
    final detail = why.isEmpty ? '' : ' (${why.join('; ')})';
    return switch (fit.verdict) {
      'fits' => QvacSupport(level: QvacSupportLevel.measured, reason: '$names fits in this device\'s memory.'),
      'does-not-fit' => QvacSupport(
        level: QvacSupportLevel.unsupported,
        reason:
            '$names needs more memory than this device has free$detail. Choose a smaller model or close other apps.',
      ),
      _ => QvacSupport(
        level: QvacSupportLevel.untested,
        reason: 'QVAC could not tell whether $names fits in memory$detail. Loading it may still work.',
      ),
    };
  }

  /// Android's name for an API level: `8` for 26, `8.1` for 27, `10` for 29.
  static String androidName(int api) =>
      const {21: '5', 22: '5.1', 23: '6', 24: '7', 25: '7.1', 26: '8', 27: '8.1', 28: '9', 32: '12L'}[api] ??
      (api >= 29 ? '${api - 19}' : 'API $api');

  static QvacSupport _platform(QvacDevice d) {
    QvacSupport say(QvacSupportLevel level, String reason) => QvacSupport(level: level, reason: reason, device: d);
    const no = QvacSupportLevel.unsupported;
    final v = d.majorVersion;

    switch (d.os) {
      case QvacOs.web:
        return say(no, 'On-device AI cannot run in a web browser. Open the app on a phone or computer to use it.');

      case QvacOs.android:
        if (d.isPhysicalDevice == false) {
          return say(
            no,
            'On-device AI runs on real phones only, not on an emulator. Try it on a phone with Android 10 or newer.',
          );
        }
        const needs = 'On-device AI needs Android 10 or newer on a 64-bit phone.';
        if (v != null && v < 29) return say(no, '$needs This phone runs Android ${androidName(v)}.');
        if (d.cpu == QvacCpu.arm) return say(no, '$needs This phone is 32-bit.');
        if (d.cpu != QvacCpu.arm64) return say(no, '$needs This device has a different kind of processor.');
        if (v == null || d.isPhysicalDevice == null) {
          return say(
            QvacSupportLevel.untested,
            'This phone\'s Android version could not be read, so on-device AI is untested here.',
          );
        }
        return say(
          QvacSupportLevel.documented,
          'On-device AI can run on this phone: QVAC supports Android 10 or newer on 64-bit phones. '
          'This app has not been tested on a phone yet.',
        );

      case QvacOs.ios:
        if (v != null && v < 17) return say(no, 'On-device AI needs iOS 17 or newer. This device runs iOS $v.');
        if (d.isPhysicalDevice == false) {
          // QVAC's platform table lists simulators; its Expo guide says a
          // physical device is required.
          return say(
            QvacSupportLevel.untested,
            'On-device AI is untested on the iOS Simulator. Try it on an iPhone or iPad with iOS 17 or newer.',
          );
        }
        if (d.cpu != QvacCpu.arm64) return say(no, 'On-device AI does not run on this device\'s processor.');
        if (v == null || d.isPhysicalDevice == null) {
          return say(
            QvacSupportLevel.untested,
            'This device\'s iOS version could not be read, so on-device AI is untested here.',
          );
        }
        return say(
          QvacSupportLevel.documented,
          'On-device AI can run here: QVAC supports iPhones and iPads with iOS 17 or newer. '
          'This app has not been tested on one yet.',
        );

      case QvacOs.macos:
        if (v != null && v < 13) {
          return say(no, 'On-device AI needs macOS 13 or newer. This Mac runs macOS ${d.osVersion}.');
        }
        if (d.cpu == QvacCpu.arm64) {
          if (v == null) {
            return say(
              QvacSupportLevel.untested,
              'This Mac\'s macOS version could not be read, so on-device AI is untested here.',
            );
          }
          if (v >= 26) {
            return say(QvacSupportLevel.measured, 'On-device AI runs on this Mac. It was tested on macOS 26.');
          }
          if (v >= 14) {
            return say(
              QvacSupportLevel.documented,
              'On-device AI can run on this Mac: QVAC supports macOS 14 or newer.',
            );
          }
          return say(
            QvacSupportLevel.untested,
            'On-device AI may run on macOS 13, but QVAC supports macOS 14 or newer and it was not tested on 13.',
          );
        }
        if (d.cpu == QvacCpu.x64 && d.hardwareCpu == QvacCpu.arm64) {
          // This app is x64 and runs under Rosetta 2: docs/SUPPORT.md, "Intel Macs".
          if (v != null && v >= 26) {
            return say(
              QvacSupportLevel.measured,
              'On-device AI runs on this Mac through Rosetta. It was tested that way on macOS 26; '
              'the first start is slower.',
            );
          }
          return say(
            QvacSupportLevel.untested,
            'This app runs through Rosetta. On-device AI was tested that way on macOS 26 only.',
          );
        }
        if (d.cpu == QvacCpu.x64) {
          return say(
            QvacSupportLevel.untested,
            'On-device AI is untested on Intel Macs: QVAC supports Macs with Apple chips.',
          );
        }
        return say(no, 'On-device AI does not run on this Mac\'s processor.');

      case QvacOs.windows:
        if (d.cpu == QvacCpu.arm64) {
          return say(
            no,
            'On-device AI needs a Windows PC with an Intel or AMD processor. QVAC does not run on Windows on ARM yet.',
          );
        }
        if (d.cpu != QvacCpu.x64) {
          return say(no, 'On-device AI needs a 64-bit Windows PC with an Intel or AMD processor.');
        }
        if (v != null && v < 10) return say(no, 'On-device AI needs Windows 10 or newer.');
        if (d.hardwareCpu == QvacCpu.arm64) {
          return say(
            QvacSupportLevel.untested,
            'This PC has an ARM processor and runs the app through Windows\' emulation. On-device AI is untested that way.',
          );
        }
        return say(
          QvacSupportLevel.documented,
          'On-device AI can run on this PC: QVAC supports Windows 10 or newer. '
          'It starts on Windows; no model has been run there with this app yet.',
        );

      case QvacOs.linux:
        if (d.cpu != QvacCpu.x64 && d.cpu != QvacCpu.arm64) {
          return say(no, 'On-device AI needs a 64-bit processor on Linux.');
        }
        if (d.linuxDistro == 'ubuntu' && v != null) {
          if (v >= 22) {
            return say(
              QvacSupportLevel.documented,
              'On-device AI can run on this computer: QVAC supports Ubuntu 22.04 or newer. '
              'It starts on Linux; no model has been run there with this app yet.',
            );
          }
          return say(no, 'On-device AI needs Ubuntu 22.04 or newer. This computer runs Ubuntu ${d.osVersion}.');
        }
        final name = [d.linuxDistro ?? 'this Linux', ?d.osVersion].join(' ');
        return say(
          QvacSupportLevel.untested,
          'On-device AI is untested on $name: QVAC supports Ubuntu 22.04 or newer.',
        );

      case QvacOs.other:
        return say(no, 'On-device AI does not run on this operating system.');
    }
  }

  @override
  String toString() => 'QvacSupport(${level.name}): $reason';
}
