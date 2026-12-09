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
      'iPhone on iOS 17 (phase 3)': (
        const QvacDevice(os: QvacOs.ios, cpu: QvacCpu.arm64, osVersion: '17.4'),
        QvacSupportLevel.unsupported,
      ),
    };
    for (final MapEntry(key: name, value: (device, level)) in cases.entries) {
      test(name, () {
        final s = QvacSupport.check(device);
        expect(s.level, level, reason: s.reason);
        expect(s.onDevice, level == QvacSupportLevel.measured || level == QvacSupportLevel.documented);
        expect(s.recommendServer, !s.onDevice);
        expect(s.reason, isNotEmpty);
        if (s.level == QvacSupportLevel.unsupported) expect(s.reason, contains('QVAC server'));
      });
    }

    test('Android and iOS name what is missing against QVAC\'s own minimum', () {
      final old = QvacSupport.check(
        const QvacDevice(os: QvacOs.android, cpu: QvacCpu.arm, osVersion: '24', isPhysicalDevice: false),
      );
      expect(old.reason, allOf(contains('API 24'), contains('arm'), contains('emulator'), contains('QVAC server')));
      final fine = QvacSupport.check(
        const QvacDevice(os: QvacOs.android, cpu: QvacCpu.arm64, osVersion: '29', isPhysicalDevice: true),
      );
      expect(fine.reason, allOf(contains('Android 10'), contains('Bare Kit')));
      final ios15 = QvacSupport.check(const QvacDevice(os: QvacOs.ios, cpu: QvacCpu.arm64, osVersion: '15.8'));
      expect(ios15.reason, contains('iOS 15'));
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
      expect(s.reason, contains('2.0 GB'));
      expect(s.allows(), isFalse);
      expect(s.allows(allowUntested: true), isTrue);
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
      expect(no.reason, allOf(contains('needs 24 GB'), contains('QVAC server')));

      t.reply = (_) => fit('unknown');
      expect((await QvacSupport.checkFit(client, [QvacModels.QWEN3_600M_INST_Q4])).level, QvacSupportLevel.untested);
    });
  });
}
