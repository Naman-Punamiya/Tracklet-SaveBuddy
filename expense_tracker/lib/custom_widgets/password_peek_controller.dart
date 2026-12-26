import 'dart:async';

import 'package:flutter/material.dart';

/// A [TextEditingController] wrapper for password fields that temporarily
/// reveals only the most recently typed character for 1 second while masking
/// all other characters, without mutating the underlying password text.
class PeekTextEditingController extends TextEditingController {
  TextEditingController _externalController;
  final Duration peekDuration;
  final VoidCallback? onPeekStateChanged;

  Timer? _peekTimer;
  TextEditingValue _previousValue;
  int? _peekIndex;
  bool _isPasswordVisible = false;
  bool _isSyncing = false;

  PeekTextEditingController({
    required TextEditingController externalController,
    this.peekDuration = const Duration(seconds: 1),
    this.onPeekStateChanged,
  })  : _externalController = externalController,
        _previousValue = externalController.value,
        super.fromValue(externalController.value) {
    _externalController.addListener(_onExternalChanged);
    addListener(_onInternalChanged);
  }

  /// Whether the field is currently peeking a single character.
  bool get isPeeking => !_isPasswordVisible && _peekIndex != null;

  /// Whether the user has toggled full plaintext visibility via the eye icon.
  bool get isPasswordVisible => _isPasswordVisible;

  set isPasswordVisible(bool visible) {
    if (_isPasswordVisible == visible) return;
    _isPasswordVisible = visible;
    if (visible) {
      _cancelPeek(notify: false);
    }
    notifyListeners();
    onPeekStateChanged?.call();
  }

  void updateExternalController(TextEditingController next) {
    if (identical(_externalController, next)) return;
    _externalController.removeListener(_onExternalChanged);
    _cancelPeek(notify: false);
    _externalController = next;
    _isSyncing = true;
    value = next.value;
    _previousValue = next.value;
    _isSyncing = false;
    _externalController.addListener(_onExternalChanged);
    onPeekStateChanged?.call();
  }

  void _onExternalChanged() {
    if (_isSyncing) return;
    if (value == _externalController.value) return;

    _isSyncing = true;
    final nextValue = _externalController.value;
    _cancelPeek(notify: false);
    value = nextValue;
    _previousValue = nextValue;
    _isSyncing = false;
    onPeekStateChanged?.call();
  }

  void _onInternalChanged() {
    if (_isSyncing) return;

    final current = value;
    final prev = _previousValue;
    _previousValue = current;

    _isSyncing = true;
    if (_externalController.value != current) {
      _externalController.value = current;
    }
    _isSyncing = false;

    if (_isPasswordVisible) {
      return;
    }

    final oldText = prev.text;
    final newText = current.text;

    if (newText == oldText) {
      // Cursor movement or selection change: hide any active peek immediately.
      if (_peekIndex != null && current.selection != prev.selection) {
        _cancelPeek(notify: true);
      }
      return;
    }

    final delta = newText.length - oldText.length;
    final cursor = current.selection.baseOffset;
    if (delta == 1 &&
        current.selection.isCollapsed &&
        cursor > 0 &&
        cursor <= newText.length) {
      final insertedIndex = cursor - 1;
      final expectedOld =
          newText.substring(0, insertedIndex) + newText.substring(cursor);
      if (expectedOld == oldText) {
        final wasPeeking = _peekIndex != null;
        _peekIndex = insertedIndex;
        _peekTimer?.cancel();
        _peekTimer = Timer(peekDuration, () => _cancelPeek(notify: true));
        if (!wasPeeking) {
          onPeekStateChanged?.call();
        }
        notifyListeners();
        return;
      }
    }

    // Deletion, paste (>1 char), autofill, or replacement: mask immediately.
    if (_peekIndex != null) {
      _cancelPeek(notify: true);
    }
  }

  void _cancelPeek({required bool notify}) {
    _peekTimer?.cancel();
    _peekTimer = null;
    if (_peekIndex == null) return;
    _peekIndex = null;
    if (notify) {
      notifyListeners();
      onPeekStateChanged?.call();
    }
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    if (_isPasswordVisible || _peekIndex == null || text.isEmpty) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }

    final idx = _peekIndex!;
    if (idx < 0 || idx >= text.length) {
      return TextSpan(style: style, text: '•' * text.length);
    }

    final prefix = '•' * idx;
    final peekChar = text[idx];
    final suffix = '•' * (text.length - idx - 1);
    return TextSpan(
      style: style,
      text: '$prefix$peekChar$suffix',
    );
  }

  @override
  void dispose() {
    _peekTimer?.cancel();
    _externalController.removeListener(_onExternalChanged);
    removeListener(_onInternalChanged);
    super.dispose();
  }
}

/// Reusable dialog-styled password [TextField] with temporary 1-second
/// last-character peek and show/hide eye toggle.
class PasswordDialogField extends StatefulWidget {
  final TextEditingController controller;
  final String labelText;
  final IconData prefixIcon;
  final String? errorText;

  const PasswordDialogField({
    super.key,
    required this.controller,
    required this.labelText,
    required this.prefixIcon,
    this.errorText,
  });

  @override
  State<PasswordDialogField> createState() => _PasswordDialogFieldState();
}

class _PasswordDialogFieldState extends State<PasswordDialogField> {
  late PeekTextEditingController _peekController;
  bool _obscureText = true;

  @override
  void initState() {
    super.initState();
    _peekController = PeekTextEditingController(
      externalController: widget.controller,
      onPeekStateChanged: () {
        if (mounted) setState(() {});
      },
    );
  }

  @override
  void didUpdateWidget(covariant PasswordDialogField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.controller, oldWidget.controller)) {
      _peekController.updateExternalController(widget.controller);
    }
  }

  @override
  void dispose() {
    _peekController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: _peekController,
      obscureText: _obscureText && !_peekController.isPeeking,
      autocorrect: false,
      enableSuggestions: false,
      keyboardType: TextInputType.visiblePassword,
      decoration: InputDecoration(
        labelText: widget.labelText,
        errorText: widget.errorText,
        prefixIcon: Icon(widget.prefixIcon, size: 20),
        suffixIcon: IconButton(
          tooltip: _obscureText ? 'Show password' : 'Hide password',
          icon: Icon(
            _obscureText
                ? Icons.visibility_off_outlined
                : Icons.visibility_outlined,
            size: 18,
          ),
          onPressed: () {
            setState(() {
              _obscureText = !_obscureText;
              _peekController.isPasswordVisible = !_obscureText;
            });
          },
        ),
      ),
    );
  }
}
