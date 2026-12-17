// Shared quiet line layer for background status messages.

import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../chat/chat_header.dart';
import '../theme/theme.dart';

/// Where such a line sits in the root overlay, and how it comes and goes.
class BackgroundLineSlot extends StatelessWidget {
  const BackgroundLineSlot({super.key, required this.child});

  /// The line; null: none.
  final Widget? child;

  @override
  Widget build(BuildContext context) => Positioned(
    top: ChatHeader.heightOf(context),
    left: AppSpace.md,
    right: AppSpace.md,
    child: Align(
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: AppMotion.of(context, AppMotion.standard),
        switchInCurve: AppMotion.enter,
        switchOutCurve: AppMotion.exit,
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: SlideTransition(
            position: Tween(begin: const Offset(0, -0.25), end: Offset.zero).animate(animation),
            child: child,
          ),
        ),
        child: child ?? const SizedBox(key: ValueKey('none')),
      ),
    ),
  );
}

/// One line in a glass capsule: glyph, what happened, maybe an action. A tap anywhere else dismisses.
class BackgroundLinePill extends StatelessWidget {
  const BackgroundLinePill({
    super.key,
    required this.icon,
    required this.text,
    required this.onDismiss,
    this.action,
    this.onAction,
  });

  final IconData icon;
  final String text;
  final VoidCallback onDismiss;
  final String? action;
  final VoidCallback? onAction;

  /// Glyph and label sit this far from their ends of the capsule.
  static const inset = 12.0;

  /// The action's own horizontal padding (part of the [inset] on its side).
  static const actionPad = 8.0;

  static const minHeight = 40.0;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final style = theme.textTheme.bodyMedium?.copyWith(height: 1.3);
    return Semantics(
      container: true,
      liveRegion: true,
      onDismiss: onDismiss,
      child: GlassSurface(
        tier: GlassTier.chrome,
        stadium: true,
        onTap: onDismiss,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: minHeight),
          child: Padding(
            padding: EdgeInsets.only(left: inset, right: action == null ? inset : inset - actionPad),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  key: const ValueKey('background-net-glyph'),
                  icon,
                  size: 16,
                  color: colors.textTertiary,
                ),
                const SizedBox(width: AppSpace.sm),
                Flexible(
                  child: Semantics(
                    onTapHint: l10n.commonClose,
                    child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
                  ),
                ),
                if (action case final action?) ...[
                  const SizedBox(width: AppSpace.xs),
                  Semantics(
                    button: true,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: onAction,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: actionPad, vertical: 10),
                        child: Text(
                          action,
                          key: const ValueKey('background-net-action'),
                          style: style?.copyWith(color: theme.colorScheme.primary, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
