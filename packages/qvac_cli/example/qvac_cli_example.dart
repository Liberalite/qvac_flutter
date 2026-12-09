// qvac_cli's commands, called from your own Dart tool. Here: can this
// computer run QVAC, and does a registry model fit in its memory? Downloads
// nothing. Set up once with `dart run qvac:install_runtime` (package qvac).
//
//   dart run example/qvac_cli_example.dart QWEN3_1_7B_INST_Q4
import 'dart:io';

import 'package:qvac_cli/qvac_cli.dart';

Future<void> main(List<String> args) async {
  exitCode = await runQvacCli(['fit', ...args]);
}
