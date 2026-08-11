import 'dart:async';

import 'package:flutter/material.dart';

/// Starts a UI-triggered asynchronous operation and contains any failure.
///
/// Gesture callbacks are synchronous by contract, so simply returning a
/// `Future` from them leaves transport and persistence errors unobserved.
void runOperationWithFeedback(
  BuildContext context, {
  required String action,
  required Future<void> Function() operation,
}) {
  unawaited(_runOperation(context, action: action, operation: operation));
}

Future<void> _runOperation(
  BuildContext context, {
  required String action,
  required Future<void> Function() operation,
}) async {
  try {
    await operation();
  } catch (error) {
    if (!context.mounted) return;
    showOperationFailure(context, action: action, error: error);
  }
}

/// Shows a consistent, user-visible failure for an asynchronous UI action.
///
/// Callers should invoke this from their `catch` block before returning so
/// dialogs and sheets remain open when a persistence operation fails.
void showOperationFailure(
  BuildContext context, {
  required String action,
  required Object error,
}) {
  if (!context.mounted) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;

  final detail = _errorDetail(error);
  messenger.showSnackBar(
    SnackBar(content: Text(detail.isEmpty ? action : '$action: $detail')),
  );
}

/// Shows an error already formatted by an application service.
void showOperationMessage(BuildContext context, String message) {
  if (!context.mounted || message.trim().isEmpty) return;
  ScaffoldMessenger.maybeOf(
    context,
  )?.showSnackBar(SnackBar(content: Text(message)));
}

String _errorDetail(Object error) {
  return error.toString().trim().replaceFirst(
    RegExp(r'^(?:Exception|[A-Za-z]\w*(?:Exception|Error)|Bad state):\s*'),
    '',
  );
}
