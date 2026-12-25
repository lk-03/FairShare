import 'package:flutter/material.dart';
import '../../config/theme/app_colors.dart';

/// UserAvatar renders a user profile picture or crisp painted initials.
class UserAvatar extends StatelessWidget {
  final String? avatarUrl;
  final String? name;
  final String? userId;
  final double radius;
  final double borderWidth;
  final Color? borderColor;
  final Color? backgroundColor;
  final VoidCallback? onTap;

  const UserAvatar({
    super.key,
    this.avatarUrl,
    this.name,
    this.userId,
    this.radius = 20,
    this.borderWidth = 0,
    this.borderColor,
    this.backgroundColor,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final size = radius * 2;
    final effectiveUrl = avatarUrl?.trim() ?? '';
    final initial = (name != null && name!.trim().isNotEmpty)
        ? name!.trim()[0].toUpperCase()
        : '?';

    Widget initialBadge() {
      return Center(
        child: Text(
          initial,
          style: TextStyle(
            fontSize: radius * 0.9,
            fontWeight: FontWeight.w700,
            color: colors.cyan,
          ),
        ),
      );
    }

    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.0;
    final cachePx = (size * dpr).round().clamp(48, 256);

    Widget avatarContent = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: backgroundColor ?? colors.accentPill,
        border: borderWidth > 0
            ? Border.all(
                color: borderColor ?? colors.border,
                width: borderWidth,
              )
            : null,
      ),
      clipBehavior: effectiveUrl.isNotEmpty ? Clip.antiAlias : Clip.none,
      child: effectiveUrl.isEmpty
          ? initialBadge()
          : Image.network(
              effectiveUrl,
              width: size,
              height: size,
              cacheWidth: cachePx,
              cacheHeight: cachePx,
              gaplessPlayback: true,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => initialBadge(),
              loadingBuilder: (_, child, loadingProgress) {
                if (loadingProgress == null) return child;
                return initialBadge();
              },
            ),
    );

    if (onTap != null) {
      return GestureDetector(
        onTap: onTap,
        child: avatarContent,
      );
    }

    return avatarContent;
  }
}
