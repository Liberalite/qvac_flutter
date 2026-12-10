// QvacSupport: each row of docs/SUPPORT.md as a device, and the fit check.
import 'package:qvac/qvac.dart';
import 'package:test/test.dart';

import 'scripted_transport.dart';

const _gb = 1024 * 1024 * 1024;

void main() {
  group('check', () {
    final cases = <String, (QvacDevice, QvacSupportLevel)>{
      'web': (const QvacDevice.web(), QvacSupportLevel.unsupported),
      'macOS 26 on Apple silicon (measured here)': (
        const QvacDevice(os: QvacOs.macos, cpu: QvacCpu.arm64, osVersion: '26.7.3', ramBytes: 128 * _gb),
        QvacSupportLevel.measured,
      ),
      'macOS 14 on Apple silicon': (
        const QvacDevice(os: QvacOs.macos, cpu: QvacCpu.arm64, osVersion: '14.5'),
        QvacSupportLevel.documented,
      ),
      'macOS 13 on Apple silicon (binaries load, docs say 14)': (
        const QvacDevice(os: QvacOs.macos, cpu: QvacCpu.arm64, osVersion: '13.6'),
        QvacSupportLevel.untested,
      ),
      'macOS 12 (Flutter\'s minimum, below the binaries\' 13.0)': (
        const QvacDevice(os: QvacOs.macos, cpu: QvacCpu.arm64, osVersion: '12.7'),
        QvacSupportLevel.unsupported,
      ),
      'x64 app under Rosetta 2 on macOS 26 (measured here)': (
        const QvacDevice(os: QvacOs.macos, cpu: QvacCpu.x64, hardwareCpu: QvacCpu.arm64, osVersion: '26.1'),
        QvacSupportLevel.measured,
      ),
      'Intel Mac': (
        const QvacDevice(os: QvacOs.macos, cpu: QvacCpu.x64, hardwareCpu: QvacCpu.x64, osVersion: '14.7'),
        QvacSupportLevel.untested,
      ),
      'Windows 11 x64': (
        const QvacDevice(os: QvacOs.windows, cpu: QvacCpu.x64, osVersion: '10.0.22631'),
        QvacSupportLevel.documented,
      ),
      'Windows on ARM, x64 app under emulation': (
        const QvacDevice(os: QvacOs.windows, cpu: QvacCpu.x64, hardwareCpu: QvacCpu.arm64, osVersion: '10.0.26100'),
        QvacSupportLevel.untested,
      ),
      'Windows on ARM, arm64 app': (
        const QvacDevice(os: QvacOs.windows, cpu: QvacCpu.arm64, osVersion: '10.0.26100'),
        QvacSupportLevel.unsupported,
      ),
      'Ubuntu 22.04 x64': (
        const QvacDevice(os: QvacOs.linux, cpu: QvacCpu.x64, linuxDistro: 'ubuntu', osVersion: '22.04'),
        QvacSupportLevel.documented,
      ),
      'Ubuntu 24.04 arm64': (
        const QvacDevice(os: QvacOs.linux, cpu: QvacCpu.arm64, linuxDistro: 'ubuntu', osVersion: '24.04'),
        QvacSupportLevel.documented,
      ),
      'Ubuntu 20.04': (
        const QvacDevice(os: QvacOs.linux, cpu: QvacCpu.x64, linuxDistro: 'ubuntu', osVersion: '20.04'),
        QvacSupportLevel.unsupported,
      ),
      'Fedora': (
        const QvacDevice(os: QvacOs.linux, cpu: QvacCpu.x64, linuxDistro: 'fedora', osVersion: '41'),
        QvacSupportLevel.untested,
      ),
      'Linux on 32-bit ARM': (
        const QvacDevice(os: QvacOs.linux, cpu: QvacCpu.arm, linuxDistro: 'ubuntu', osVersion: '22.04'),
        QvacSupportLevel.unsupported,
      ),
      'Android 14 arm64 phone (phase 2)': (
        const QvacDevice(os: QvacOs.android, cpu: QvacCpu.arm64, osVersion: '34', isPhysicalDevice: true),
        QvacSupportLevel.documented,
      ),
      'Android 10 arm64 phone, the minimum': (
        const QvacDevice(os: QvacOs.android, cpu: QvacCpu.arm64, osVersion: '29', isPhysicalDevice: true),
        QvacSupportLevel.documented,
      ),
      'Android 9 arm64 phone (API 28)': (
        const QvacDevice(os: QvacOs.android, cpu: QvacCpu.arm64, osVersion: '28', isPhysicalDevice: true),
        QvacSupportLevel.unsupported,
      ),
      'Android 7, Flutter\'s minimum (API 24)': (
        const QvacDevice(os: QvacOs.android, cpu: QvacCpu.arm64, osVersion: '24', isPhysicalDevice: true),
        QvacSupportLevel.unsupported,
      ),
      'Android 12 on a 32-bit phone': (
        const QvacDevice(os: QvacOs.android, cpu: QvacCpu.arm, osVersion: '31', isPhysicalDevice: true),
        QvacSupportLevel.unsupported,
      ),
      'Android emulator, arm64 image on Apple silicon': (
        const QvacDevice(os: QvacOs.android, cpu: QvacCpu.arm64, osVersion: '35', isPhysicalDevice: false),
        QvacSupportLevel.unsupported,
      ),
      'Android emulator, x86_64 image': (
        const QvacDevice(os: QvacOs.android, cpu: QvacCpu.x64, osVersion: '34', isPhysicalDevice: false),
        QvacSupportLevel.unsupported,
      ),
      'Android phone whose version could not be read': (
        const QvacDevice(os: QvacOs.android, cpu: QvacCpu.arm64),
        QvacSupportLevel.untested,
      ),
      'Android 13 arm64 phone with 3 GB': (
        const QvacDevice(
          os: QvacOs.android,
          cpu: QvacCpu.arm64,
          osVersion: '33',
          isPhysicalDevice: true,
          ramBytes: 3 * _gb,
        ),
        QvacSupportLevel.untested,
      ),
      'iPhone on iOS 17': (
        const QvacDevice(os: QvacOs.ios, cpu: QvacCpu.arm64, osVersion: '17.4', isPhysicalDevice: true),
        QvacSupportLevel.documented,
      ),
      'iPhone 11 (sold as 4 GB, reports 3.98 billion bytes)': (
        const QvacDevice(
          os: QvacOs.ios,
          cpu: QvacCpu.arm64,
          osVersion: '18.6',
          isPhysicalDevice: true,
          ramBytes: 3976200192,
        ),
        QvacSupportLevel.documented,
      ),
      'iOS Simulator on Apple silicon': (
        const QvacDevice(os: QvacOs.ios, cpu: QvacCpu.arm64, osVersion: '27.1', isPhysicalDevice: false),
        QvacSupportLevel.untested,
      ),
      'iOS Simulator on an Intel Mac': (
        const QvacDevice(os: QvacOs.ios, cpu: QvacCpu.x64, osVersion: '17.5', isPhysicalDevice: false),
        QvacSupportLevel.untested,
      ),
      'iPhone on iOS 16': (
        const QvacDevice(os: QvacOs.ios, cpu: QvacCpu.arm64, osVersion: '16.7', isPhysicalDevice: true),
        QvacSupportLevel.unsupported,
      ),
      'Android phone with 1.5 GB': (
        const QvacDevice(
          os: QvacOs.android,
          cpu: QvacCpu.arm64,
          osVersion: '33',
          isPhysicalDevice: true,
          ramBytes: 1400000000,
        ),
        QvacSupportLevel.unsupported,
      ),
    };
    for (final MapEntry(key: name, value: (device, level)) in cases.entries) {
      test(name, () {
        final s = QvacSupport.check(device);
        expect(s.level, level, reason: s.reason);
        expect(s.onDevice, level == QvacSupportLevel.measured || level == QvacSupportLevel.documented);
        expect(s.reason, isNotEmpty);
        // Plain words for people: no error codes, no API levels, no server.
        expect(s.reason, isNot(matches(RegExp(r'[A-Z]{2,}_[A-Z]|API \d'))));
        expect(s.reason, isNot(contains('server')));
      });
    }

    group('the exact words people see', () {
      String reasonFor(QvacDevice d) => QvacSupport.check(d).reason;
      final words = <String, (QvacDevice, String)>{
        'Android 8 phone': (
          const QvacDevice(os: QvacOs.android, cpu: QvacCpu.arm64, osVersion: '26', isPhysicalDevice: true),
          'On-device AI needs Android 10 or newer on a 64-bit phone. This phone runs Android 8.',
        ),
        'Android 9 phone': (
          const QvacDevice(os: QvacOs.android, cpu: QvacCpu.arm64, osVersion: '28', isPhysicalDevice: true),
          'On-device AI needs Android 10 or newer on a 64-bit phone. This phone runs Android 9.',
        ),
        '32-bit phone': (
          const QvacDevice(os: QvacOs.android, cpu: QvacCpu.arm, osVersion: '31', isPhysicalDevice: true),
          'On-device AI needs Android 10 or newer on a 64-bit phone. This phone is 32-bit.',
        ),
        'emulator': (
          const QvacDevice(os: QvacOs.android, cpu: QvacCpu.arm64, osVersion: '35', isPhysicalDevice: false),
          'On-device AI runs on real phones only, not on an emulator. Try it on a phone with Android 10 or newer.',
        ),
        'Android 14 phone': (
          const QvacDevice(os: QvacOs.android, cpu: QvacCpu.arm64, osVersion: '34', isPhysicalDevice: true),
          'On-device AI can run on this phone: QVAC supports Android 10 or newer on 64-bit phones. '
              'This app has not been tested on a phone yet.',
        ),
        'iOS 16': (
          const QvacDevice(os: QvacOs.ios, cpu: QvacCpu.arm64, osVersion: '16.7'),
          'On-device AI needs iOS 17 or newer. This device runs iOS 16.',
        ),
        'iPhone on iOS 17': (
          const QvacDevice(os: QvacOs.ios, cpu: QvacCpu.arm64, osVersion: '17.4', isPhysicalDevice: true),
          'On-device AI can run here: QVAC supports iPhones and iPads with iOS 17 or newer. '
              'This app has not been tested on one yet.',
        ),
        'iOS Simulator': (
          const QvacDevice(os: QvacOs.ios, cpu: QvacCpu.arm64, osVersion: '27.1', isPhysicalDevice: false),
          'On-device AI is untested on the iOS Simulator. Try it on an iPhone or iPad with iOS 17 or newer.',
        ),
        'phone with 1.4 GB': (
          const QvacDevice(
            os: QvacOs.android,
            cpu: QvacCpu.arm64,
            osVersion: '33',
            isPhysicalDevice: true,
            ramBytes: 1400000000,
          ),
          'On-device AI needs at least 2 GB of memory. This device has 1 GB.',
        ),
        'web': (
          const QvacDevice.web(),
          'On-device AI cannot run in a web browser. Open the app on a phone or computer to use it.',
        ),
        'macOS 12': (
          const QvacDevice(os: QvacOs.macos, cpu: QvacCpu.arm64, osVersion: '12.7'),
          'On-device AI needs macOS 13 or newer. This Mac runs macOS 12.7.',
        ),
        'phone with 3 GB': (
          const QvacDevice(
            os: QvacOs.android,
            cpu: QvacCpu.arm64,
            osVersion: '33',
            isPhysicalDevice: true,
            ramBytes: 3 * _gb,
          ),
          'On-device AI needs about 4 GB of memory. This device has 3 GB, so it is untested here; '
              'small models may still work.',
        ),
      };
      for (final MapEntry(key: name, value: (device, text)) in words.entries) {
        test(name, () => expect(reasonFor(device), text));
      }

      test('the not-supported exception says the same, and keeps the code apart', () {
        final e = QvacNotSupportedException(QvacSupport.check(words['Android 8 phone']!.$1));
        expect(e.message, 'On-device AI needs Android 10 or newer on a 64-bit phone. This phone runs Android 8.');
        expect(e.code, 'UNSUPPORTED_PLATFORM');
      });
    });

    test('below 4 GB of memory a documented platform becomes untested', () {
      final s = QvacSupport.check(
        const QvacDevice(
          os: QvacOs.linux,
          cpu: QvacCpu.arm64,
          linuxDistro: 'ubuntu',
          osVersion: '22.04',
          ramBytes: 2 * _gb,
        ),
      );
      expect(s.level, QvacSupportLevel.untested);
      expect(s.reason, contains('has 2 GB'));
      expect(s.allows(), isFalse);
      expect(s.allows(allowUntested: true), isTrue);
    });

    test('a device QVAC cannot run on becomes QvacNotSupportedException, with no server in its words', () {
      final s = QvacSupport.check(const QvacDevice(os: QvacOs.ios, cpu: QvacCpu.arm64, osVersion: '16.7'));
      final e = QvacNotSupportedException(s);
      expect(e.code, 'UNSUPPORTED_PLATFORM');
      expect(e.message, s.reason);
      expect(e.support.level, QvacSupportLevel.unsupported);
      expect(e, isA<QvacException>());
    });

    test('allowUntested never opens an unsupported device', () {
      final s = QvacSupport.check(const QvacDevice.web());
      expect(s.allows(allowUntested: true), isFalse);
    });
  });

  group('checkFit', () {
    Map<String, Object?> fit(String verdict, [String? reason]) => {
      'type': 'assessModelFit',
      'verdict': verdict,
      'pools': <Object?>[],
      'models': [
        {'status': verdict, 'devices': <Object?>[], 'stats': <String, Object?>{}, 'reason': ?reason},
      ],
    };

    test('fits, does not fit, unknown', () async {
      final t = ScriptedTransport(reply: (_) => fit('fits'));
      final client = QvacClient(t);
      final ok = await QvacSupport.checkFit(client, [QvacModels.QWEN3_600M_INST_Q4]);
      expect(ok.onDevice, isTrue);
      expect(t.sent.single['type'], 'assessModelFit');

      t.reply = (_) => fit('does-not-fit', 'needs 24 GB, 8 GB free');
      final no = await QvacSupport.checkFit(client, [QvacModels.QWEN3_600M_INST_Q4]);
      expect(no.level, QvacSupportLevel.unsupported);
      expect(no.reason, allOf(contains('needs 24 GB'), contains('smaller model'), isNot(contains('server'))));

      t.reply = (_) => fit('unknown');
      expect((await QvacSupport.checkFit(client, [QvacModels.QWEN3_600M_INST_Q4])).level, QvacSupportLevel.untested);
    });

    test('a load goes out as loadModel takes it: the model, its engine and its config', () async {
      final t = ScriptedTransport(reply: (_) => fit('fits'));
      final upscaler = QvacModels.REALESRGAN_X4PLUS_ANIME_6B;
      const config = {'mode': 'upscale'};
      final ok = await QvacSupport.checkFit(
        QvacClient(t),
        [QvacModels.WHISPER_TINY],
        loads: [
          QvacLoad.of(upscaler, modelConfig: config),
          QvacLoad(
            modelType: 'audiogen-ggml',
            modelConfig: {'vaeModelSrc': QvacModels.AUDIOGEN_VAE_BF16.src},
            label: 'ACE-Step',
          ),
        ],
      );
      final models = t.sent.single['models']! as List;
      expect(models, hasLength(3));
      expect((models[0] as Map)['modelType'], 'whispercpp-transcription');
      expect(models[1], {'modelSrc': upscaler.toDescriptor(), 'modelType': 'sdcpp-generation', 'modelConfig': config});
      expect((models[2] as Map).containsKey('modelSrc'), isFalse);
      expect(ok.reason, contains('WHISPER_TINY, REALESRGAN_X4PLUS_ANIME_6B, ACE-Step fits'));
    });

    test('a load the worker cannot check is untested, not too big', () async {
      // Measured 2026-12-10, QVAC 0.26.0: the upscaler checked without its
      // upscale mode.
      final t = ScriptedTransport(reply: (_) => throw QvacException.plain('MODEL_FIT_REJECTED'));
      final s = await QvacSupport.checkFit(QvacClient(t), [QvacModels.REALESRGAN_X4PLUS_ANIME_6B]);
      expect(s.level, QvacSupportLevel.untested);
      expect(
        s.reason,
        'QVAC could not check whether REALESRGAN_X4PLUS_ANIME_6B fits in memory. Loading it may still work.',
      );
      expect(QvacException.plain('MODEL_FIT_REJECTED').message, isNot(contains('needs more memory')));

      t.reply = (_) => throw QvacException.plain('REQUEST_VALIDATION_FAILED');
      await expectLater(
        QvacSupport.checkFit(QvacClient(t), [QvacModels.REALESRGAN_X4PLUS_ANIME_6B]),
        throwsA(isA<QvacException>().having((e) => e.code, 'code', 'REQUEST_VALIDATION_FAILED')),
      );
    });
  });
}
