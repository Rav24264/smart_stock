import 'package:material_ui/material_ui.dart';

class WorkflowSteps extends StatelessWidget {
  const WorkflowSteps({super.key, required this.review});
  final bool review;
  @override
  Widget build(BuildContext context) {
    Widget step(String number, String text, bool active) => Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          color: active
              ? Theme.of(context).colorScheme.primaryContainer
              : Theme.of(context).colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            CircleAvatar(
              radius: 12,
              backgroundColor: active
                  ? Theme.of(context).colorScheme.primary
                  : Theme.of(context).colorScheme.outline,
              child: Text(
                number,
                style: const TextStyle(color: Colors.white, fontSize: 12),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(text, style: Theme.of(context).textTheme.labelLarge),
            ),
          ],
        ),
      ),
    );
    return Row(
      children: [
        step('1', 'اختيار المنتجات', !review),
        const SizedBox(width: 8),
        step('2', 'مراجعة وبيع', review),
      ],
    );
  }
}
