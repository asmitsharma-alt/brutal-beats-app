import 'package:flutter/material.dart';

class AdaptiveChoice<T> {
  const AdaptiveChoice({
    required this.value,
    required this.label,
    required this.color,
  });

  final T value;
  final String label;
  final Color color;
}

/// Keeps every mode visible: two columns on compact windows and one stable row
/// when enough horizontal space is available.
class AdaptiveChoiceGroup<T> extends StatelessWidget {
  const AdaptiveChoiceGroup({
    super.key,
    required this.choices,
    required this.selected,
    required this.onChanged,
    this.breakpoint = 520,
  });

  final List<AdaptiveChoice<T>> choices;
  final T selected;
  final ValueChanged<T> onChanged;
  final double breakpoint;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (choices.isEmpty) return const SizedBox.shrink();
        const spacing = 8.0;
        final compact = constraints.maxWidth < breakpoint;
        final itemWidth = compact
            ? constraints.maxWidth <= spacing
                  ? 0.0
                  : (constraints.maxWidth - spacing) / 2
            : (constraints.maxWidth - spacing * (choices.length - 1)) /
                  choices.length;

        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            for (final choice in choices)
              SizedBox(
                width: itemWidth,
                child: ChoiceChip(
                  selected: selected == choice.value,
                  label: SizedBox(
                    width: double.infinity,
                    child: Text(
                      choice.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                    ),
                  ),
                  onSelected: (_) => onChanged(choice.value),
                  showCheckmark: false,
                  selectedColor: choice.color,
                  backgroundColor: Theme.of(context).colorScheme.surface,
                  side: const BorderSide(color: Colors.black, width: 3),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                  labelStyle: TextStyle(
                    color: selected == choice.value
                        ? Colors.black
                        : Theme.of(context).colorScheme.onSurface,
                    fontWeight: FontWeight.w900,
                    fontSize: 14,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
