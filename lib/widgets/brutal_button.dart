import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';

class BrutalButton extends StatefulWidget {
  const BrutalButton({
    super.key,
    required this.icon,
    required this.backgroundColor,
    this.label,
    this.semanticLabel,
    this.onPressed,
    this.foregroundColor = Colors.black,
    this.size,
    this.compact = false,
    this.isActive = false,
  });

  final IconData icon;
  final String? label;
  final String? semanticLabel;
  final VoidCallback? onPressed;
  final Color backgroundColor;
  final Color foregroundColor;

  /// Explicit square/height dimension. Defaults to 48 when compact and 54
  /// otherwise.
  final double? size;
  final bool compact;
  final bool isActive;

  @override
  State<BrutalButton> createState() => _BrutalButtonState();
}

class _BrutalButtonState extends State<BrutalButton> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (widget.onPressed == null) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final hasLabel = widget.label != null && widget.label!.isNotEmpty;
    final height = widget.size ?? (widget.compact ? 48.0 : 54.0);
    final color = widget.onPressed == null
        ? Colors.grey.shade400
        : widget.isActive
        ? widget.backgroundColor
        : widget.backgroundColor;

    return Semantics(
      button: true,
      enabled: widget.onPressed != null,
      label: widget.semanticLabel ?? widget.label,
      child: GestureDetector(
        onTapDown: (_) => _setPressed(true),
        onTapCancel: () => _setPressed(false),
        onTapUp: (_) => _setPressed(false),
        onTap: widget.onPressed == null
            ? null
            : () {
                HapticFeedback.lightImpact();
                widget.onPressed?.call();
              },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 90),
          curve: Curves.easeOut,
          transform: Matrix4.translationValues(
            _pressed ? 4 : 0,
            _pressed ? 4 : 0,
            0,
          ),
          height: height,
          constraints: BoxConstraints(
            minWidth: hasLabel ? 70 : height,
            maxHeight: height,
          ),
          padding: EdgeInsets.symmetric(
            horizontal: hasLabel ? (widget.compact ? 8 : 14) : 0,
          ),
          decoration: BoxDecoration(
            color: color,
            border: Border.all(color: Colors.black, width: 3),
            borderRadius: BorderRadius.circular(widget.compact ? 14 : 16),
            boxShadow: _pressed ? const [] : AppTheme.hardShadow,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                widget.icon,
                color: widget.foregroundColor,
                size: widget.compact ? 22 : 28,
              ),
              if (hasLabel) ...[
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    widget.label!,
                    maxLines: 1,
                    overflow: TextOverflow.fade,
                    softWrap: false,
                    style: TextStyle(
                      color: widget.foregroundColor,
                      fontSize: widget.compact ? 11 : 15,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
