import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/widgets/markdown_file_preview.dart';
import '../theme/nextgen_theme.dart';

/// The bundled "phone use on a remote Hermes server" guide, rendered offline
/// from the app's own asset (no network, nothing published needed).
class PhoneUseRemoteGuidePage extends StatefulWidget {
  const PhoneUseRemoteGuidePage({super.key});

  static const assetPath = 'docs/phone-use-remote-setup.md';

  /// Resolves only once the guide is merged to main.
  static final githubUrl = Uri.parse(
    'https://github.com/rusty4444/ares/blob/main/docs/phone-use-remote-setup.md',
  );

  @override
  State<PhoneUseRemoteGuidePage> createState() =>
      _PhoneUseRemoteGuidePageState();
}

class _PhoneUseRemoteGuidePageState extends State<PhoneUseRemoteGuidePage> {
  Future<String>? _text;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Uncached: a tiny file, and never a Future shared across widget lifetimes.
    _text ??= DefaultAssetBundle.of(
      context,
    ).loadString(PhoneUseRemoteGuidePage.assetPath, cache: false);
  }

  Future<void> _openGitHub() async {
    final ok = await launchUrl(
      PhoneUseRemoteGuidePage.githubUrl,
      mode: LaunchMode.externalApplication,
    ).catchError((_) => false);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open the browser.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = NgColors.of(context);
    return Scaffold(
      backgroundColor: c.background,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        title: const Text('Remote server setup'),
        actions: [
          IconButton(
            key: const ValueKey('phone-use-guide-github'),
            tooltip: 'Open on GitHub',
            icon: const Icon(Icons.open_in_new),
            onPressed: () => unawaited(_openGitHub()),
          ),
        ],
      ),
      body: FutureBuilder<String>(
        future: _text,
        builder: (context, snap) {
          if (snap.hasError) {
            return Center(
              child: Text(
                'The setup guide could not be loaded.',
                style: NgType.body.copyWith(color: c.text2),
              ),
            );
          }
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          return MarkdownFilePreview(text: snap.data!);
        },
      ),
    );
  }
}
