/// An error from QVAC: one the worker reported in its `{"type": "error"}`
/// envelope, or one this client raised (worker missing, failed to start).
class QvacException implements Exception {
  const QvacException(this.message, {this.code, this.name, this.details = const {}});

  /// Rebuilds the worker's error envelope, keeping every field it sent.
  factory QvacException.fromEnvelope(Map<String, Object?> envelope) {
    final message = envelope['message'];
    final code = envelope['code'];
    final name = envelope['name'];
    return QvacException(
      message is String ? message : 'Worker error',
      code: code is String ? code : code?.toString(),
      name: name is String ? name : null,
      details: envelope,
    );
  }

  final String message;

  /// The worker's error code, as in `contract/<version>/error-codes.json`.
  final String? code;

  /// The worker's error class name, such as `ModelLoadFailedError`.
  final String? name;
  final Map<String, Object?> details;

  @override
  String toString() => 'QvacException(${name ?? code ?? 'error'}): $message';
}

/// The worker could not be started or stopped answering.
class QvacWorkerException extends QvacException {
  const QvacWorkerException(super.message, {super.code, this.exitCode, this.output = ''});

  final int? exitCode;

  /// The last lines the worker printed, for diagnosis.
  final String output;

  @override
  String toString() =>
      'QvacWorkerException(${code ?? 'worker'}${exitCode == null ? '' : ', exit $exitCode'}): $message'
      '${output.isEmpty ? '' : '\n--- worker output ---\n$output'}';
}
