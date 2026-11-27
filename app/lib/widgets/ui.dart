import 'package:flutter/material.dart';

class QingColors {
  static const ink = Color(0xFF183B39);
  static const teal = Color(0xFF137F74);
  static const muted = Color(0xFF718481);
  static const canvas = Color(0xFFF5F7F3);
  static const mint = Color(0xFFE8F3EE);
  static const line = Color(0xFFE2EAE4);
}

class PageHeader extends StatelessWidget {
  const PageHeader({
    super.key,
    required this.title,
    required this.subtitle,
    this.trailing,
  });
  final String title;
  final String subtitle;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 24),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 27,
                  height: 1.3,
                  fontWeight: FontWeight.w700,
                  color: QingColors.ink,
                ),
              ),
              const SizedBox(height: 7),
              Text(
                subtitle,
                style: const TextStyle(
                  color: QingColors.muted,
                  height: 1.6,
                  fontSize: 13,
                ),
              ),
            ],
          ),
        ),
        if (trailing != null) ...[const SizedBox(width: 12), trailing!],
      ],
    ),
  );
}

class SectionCard extends StatelessWidget {
  const SectionCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(22),
    this.color = Colors.white,
  });
  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color color;
  @override
  Widget build(BuildContext context) => Material(
    color: color,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(22),
      side: const BorderSide(color: QingColors.line),
    ),
    child: Padding(padding: padding, child: child),
  );
}

class ModeBadge extends StatelessWidget {
  const ModeBadge({super.key, required this.mode});
  final String mode;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
    decoration: BoxDecoration(
      color: mode == 'live' ? QingColors.mint : const Color(0xFFFFF2D9),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(
      mode == 'live'
          ? 'AI 服务结果'
          : mode == 'mixed'
          ? '混合来源'
          : '演示数据',
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w600,
        color: mode == 'live' ? QingColors.teal : const Color(0xFF90651A),
      ),
    ),
  );
}

class InlineNotice extends StatelessWidget {
  const InlineNotice({
    super.key,
    required this.text,
    this.error = false,
    this.action,
  });
  final String text;
  final bool error;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(13),
    decoration: BoxDecoration(
      color: error ? const Color(0xFFFFEBE6) : QingColors.mint,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          error ? Icons.error_outline_rounded : Icons.info_outline_rounded,
          size: 18,
          color: error ? const Color(0xFFAC4D35) : QingColors.teal,
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              color: error ? const Color(0xFF9D4934) : QingColors.ink,
              fontSize: 12,
              height: 1.6,
            ),
          ),
        ),
        ?action,
      ],
    ),
  );
}

class EmptyPanel extends StatelessWidget {
  const EmptyPanel({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.action,
  });
  final IconData icon;
  final String title;
  final String message;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 42, horizontal: 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(19),
            decoration: const BoxDecoration(
              color: QingColors.mint,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 33, color: QingColors.teal),
          ),
          const SizedBox(height: 18),
          Text(
            title,
            style: const TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w600,
              color: QingColors.ink,
            ),
          ),
          const SizedBox(height: 9),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: QingColors.muted,
              height: 1.7,
              fontSize: 13,
            ),
          ),
          if (action != null) ...[const SizedBox(height: 20), action!],
        ],
      ),
    ),
  );
}

String formatDate(dynamic value) {
  final date = DateTime.tryParse('$value')?.toLocal();
  if (date == null) return '';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${date.year}.${two(date.month)}.${two(date.day)}  ${two(date.hour)}:${two(date.minute)}';
}

void showNotice(BuildContext context, String text) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(text), behavior: SnackBarBehavior.floating),
  );
}

Future<bool> confirmRemoval(BuildContext context, String subject) async =>
    await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('删除$subject？'),
        content: Text('删除后无法恢复，请确认这条$subject已不再需要。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('保留'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('确认删除'),
          ),
        ],
      ),
    ) ??
    false;

class BusyLabel extends StatelessWidget {
  const BusyLabel(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      const SizedBox(
        width: 15,
        height: 15,
        child: CircularProgressIndicator(strokeWidth: 2),
      ),
      const SizedBox(width: 9),
      Text(text),
    ],
  );
}
