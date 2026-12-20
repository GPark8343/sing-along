import 'package:flutter/material.dart';

import '../../core/platform/notification_bridge.dart';
import '../theme/metal_theme.dart';

/// Status of the one permission this app needs that Android only grants through a system
/// Settings screen, never a normal runtime dialog.
class PermissionStatus {
  final bool notificationAccessGranted;

  const PermissionStatus({required this.notificationAccessGranted});

  bool get allGranted => notificationAccessGranted;

  static Future<PermissionStatus> current() async {
    final granted = await NotificationBridge.isNotificationAccessGranted();
    return PermissionStatus(notificationAccessGranted: granted);
  }
}

/// A single permission indicator ("Notification Access") — a full card (status, description,
/// a "Grant" button deep-linking to the relevant Settings screen) only while it still needs
/// the user's action — the description text and button only matter during onboarding, so once
/// granted it collapses to a single compact line. Since this sits at the top of the home
/// screen above the actually-useful "now playing"/"recent songs" content, and the permission is
/// normally granted once after setup and never touched again, the common case (already
/// granted) is the one worth optimizing for. The caller is responsible for re-checking status
/// on resume, since this is an external Settings screen rather than a blocking dialog.
class PermissionOnboarding extends StatelessWidget {
  final PermissionStatus status;
  final VoidCallback onRequestNotificationAccess;

  const PermissionOnboarding({
    super.key,
    required this.status,
    required this.onRequestNotificationAccess,
  });

  @override
  Widget build(BuildContext context) {
    if (status.allGranted) {
      return const _CompactGrantedRow(label: '알림 접근 권한 허용됨');
    }
    return _PermissionRow(
      title: '알림 접근 권한',
      description: '재생 중인 곡 제목/아티스트를 감지하는 데 필요합니다 (마이크 미사용)',
      granted: status.notificationAccessGranted,
      onGrant: onRequestNotificationAccess,
    );
  }
}

class _CompactGrantedRow extends StatelessWidget {
  const _CompactGrantedRow({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const Icon(Icons.check_circle, color: MetalTheme.steelBright, size: 16),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            label,
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: MetalTheme.textSecondary),
          ),
        ),
      ],
    );
  }
}

class _PermissionRow extends StatelessWidget {
  final String title;
  final String description;
  final bool granted;
  final VoidCallback onGrant;

  const _PermissionRow({
    required this.title,
    required this.description,
    required this.granted,
    required this.onGrant,
  });

  @override
  Widget build(BuildContext context) {
    if (granted) {
      return _CompactGrantedRow(label: title);
    }
    return MetalCard(
      padding: EdgeInsets.zero,
      child: ListTile(
        dense: true,
        visualDensity: VisualDensity.compact,
        leading: const Icon(
          Icons.error_outline,
          color: Colors.orangeAccent,
          size: 20,
        ),
        title: Text(title, style: Theme.of(context).textTheme.bodyMedium),
        subtitle: Text(
          description,
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(color: MetalTheme.textSecondary),
        ),
        trailing: TextButton(
          onPressed: onGrant,
          style: TextButton.styleFrom(foregroundColor: MetalTheme.steelBright),
          child: const Text('허용'),
        ),
      ),
    );
  }
}
