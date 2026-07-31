import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

bool _isNewerVersion(String remote, String local) {
  List<int> parse(String v) =>
      v.split('.').map((p) => int.tryParse(p.trim()) ?? 0).toList();
  final r = parse(remote);
  final l = parse(local);
  for (int i = 0; i < r.length || i < l.length; i++) {
    final rv = i < r.length ? r[i] : 0;
    final lv = i < l.length ? l[i] : 0;
    if (rv != lv) return rv > lv;
  }
  return false;
}

/// Checks the `app_config/version` Firestore doc for a newer app version
/// and, if found, shows a popup linking to the download.
///
/// Expects the doc to have `latestVersion` (e.g. "2.3.0") and `downloadUrl`
/// (a direct link to the new APK) fields. Missing doc/fields = no-op, since
/// there is no backend enforcing this; it's opt-in via manual Firestore edits.
Future<void> checkForUpdate(BuildContext context) async {
  try {
    final doc = await FirebaseFirestore.instance
        .collection('app_config')
        .doc('version')
        .get();
    if (!doc.exists) return;

    final data = doc.data();
    final String? latestVersion = data?['latestVersion'];
    final String? downloadUrl = data?['downloadUrl'];
    if (latestVersion == null || downloadUrl == null) return;

    final packageInfo = await PackageInfo.fromPlatform();
    if (!_isNewerVersion(latestVersion, packageInfo.version)) return;
    if (!context.mounted) return;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text("Update Available"),
        content: Text(
          "A new version ($latestVersion) of Work Log is available.\n\n"
          "You're on ${packageInfo.version}.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text("Later"),
          ),
          ElevatedButton(
            onPressed: () async {
              final uri = Uri.parse(downloadUrl);
              await launchUrl(uri, mode: LaunchMode.externalApplication);
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text("Update Now"),
          ),
        ],
      ),
    );
  } catch (e) {
    debugPrint("Update check failed: $e");
  }
}
