import 'dart:io';

/// General exception handler that converts exceptions to user-friendly messages
class ExceptionHandler {
  /// Returns a user-friendly error message based on the exception type
  static String getErrorMessage(dynamic error) {
    if (error == null) {
      return 'An unexpected error occurred. Please try again.';
    }

    final errorString = error.toString().toLowerCase();

    // Socket/Network connection errors
    if (error is SocketException ||
        errorString.contains('socket') ||
        errorString.contains('failed host lookup') ||
        errorString.contains('network is unreachable') ||
        errorString.contains('no internet connection')) {
      return 'Unable to connect to the server. Please check your internet connection and try again.';
    }

    // Timeout errors
    if (errorString.contains('timeout') ||
        errorString.contains('timed out')) {
      return 'Request timed out. Please check your connection and try again.';
    }

    // HTTP errors
    if (errorString.contains('404')) {
      return 'The requested resource was not found.';
    }
    if (errorString.contains('401') || errorString.contains('unauthorized')) {
      return 'Your session has expired. Please restart the app.';
    }
    if (errorString.contains('403') || errorString.contains('forbidden')) {
      return 'You do not have permission to perform this action.';
    }
    if (errorString.contains('500') ||
        errorString.contains('internal server error')) {
      return 'Server error occurred. Please try again later.';
    }
    if (errorString.contains('502') ||
        errorString.contains('503') ||
        errorString.contains('504')) {
      return 'Service temporarily unavailable. Please try again later.';
    }

    // Format/parsing errors
    if (errorString.contains('format') ||
        errorString.contains('invalid') ||
        errorString.contains('parse')) {
      return 'Invalid response from server. Please try again.';
    }

    // Default fallback
    return 'Something went wrong. Please try again.';
  }
}
