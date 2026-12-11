/// Desktop (macOS, Windows, Linux) support: start a QVAC worker in Bare and
/// talk to it directly, or start a `qvac serve` HTTP server.
library;

export 'qvac.dart';
export 'src/io/device.dart';
export 'src/io/install.dart';
export 'src/io/runtime.dart';
export 'src/io/server_process.dart';
export 'src/io/stow.dart';
export 'src/io/worker.dart';
