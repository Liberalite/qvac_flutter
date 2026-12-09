import 'dart:io';

import 'package:qvac_cli/qvac_cli.dart';

Future<void> main(List<String> args) async {
  exitCode = await runQvacCli(args);
  await Future.wait([stdout.flush(), stderr.flush()]);
}
