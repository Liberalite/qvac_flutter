/// `qvac_cli`: on-device AI in the terminal with QVAC, Tether's local AI.
/// Unofficial. Run it with `dart pub global activate qvac_cli`, then
/// `qvac_cli --help`; or call [runQvacCli] from your own tool.
library;

export 'src/bench.dart';
export 'src/cli.dart' show runQvacCli;
export 'src/context.dart' show CliContext, startOnThisComputer;
