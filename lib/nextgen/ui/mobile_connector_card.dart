import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/services/connection_manager.dart';
import '../../l10n/app_localizations.dart';
import '../theme/nextgen_theme.dart';
import 'widgets.dart';

/// Nous's official `hermes-mobile-app-connector` plugin: push alerts via an
/// APNs/FCM relay when Hermes replies, needs an approval, asks a question or a
/// cron job delivers. This card reads the server's pairing status over the
/// authenticated dashboard session and links to the plugin. It never pairs by
/// itself: pairing needs a push relay URL the official Nous app supplies.
class NgMobileConnectorCard extends StatefulWidget {
  const NgMobileConnectorCard({
    required this.dashboard,
    this.profile,
    super.key,
  });

  final DashboardClient dashboard;
  final String? profile;

  static const pluginName = 'hermes-mobile-app-connector';
  static const pluginUrl =
      'https://github.com/NousResearch/hermes-official-plugins/tree/main/'
      'hermes-mobile-app-connector';
  static const announcementUrl =
      'https://x.com/BkashJosi/status/2129999674946015389';
  static const installCommand = 'hermes plugins install $pluginName';

  @override
  State<NgMobileConnectorCard> createState() => _NgMobileConnectorCardState();
}

enum _ConnectorState { loading, paired, installedNotPaired, missing, error }

class _NgMobileConnectorCardState extends State<NgMobileConnectorCard> {
  _ConnectorState _state = _ConnectorState.loading;
  String? _relay;
  String? _source;
  String? _detail;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  @override
  void didUpdateWidget(NgMobileConnectorCard old) {
    super.didUpdateWidget(old);
    if (!identical(old.dashboard, widget.dashboard) ||
        old.profile != widget.profile) {
      unawaited(_refresh());
    }
  }

  Future<void> _refresh() async {
    final generation = ++_generation;
    if (mounted) setState(() => _state = _ConnectorState.loading);
    try {
      final res = await widget.dashboard.apiRequest(
        'GET',
        'plugins/${NgMobileConnectorCard.pluginName}/pair',
        queryParameters: widget.profile == null
            ? null
            : {'profile': widget.profile!},
        timeout: const Duration(seconds: 8),
      );
      if (!mounted || generation != _generation) return;
      if (res.statusCode == 404) {
        setState(() => _state = _ConnectorState.missing);
        return;
      }
      if (res.statusCode != 200) {
        setState(() {
          _state = _ConnectorState.error;
          _detail = 'HTTP ${res.statusCode}';
        });
        return;
      }
      final body = jsonDecode(res.body);
      if (body is! Map) {
        setState(() {
          _state = _ConnectorState.error;
          _detail = 'Unexpected reply';
        });
        return;
      }
      final paired =
          body['paired'] == true || body['notifications_ready'] == true;
      setState(() {
        _state = paired
            ? _ConnectorState.paired
            : _ConnectorState.installedNotPaired;
        _relay = body['relay_url'] as String?;
        _source = body['source'] as String?;
        _detail = null;
      });
    } catch (e) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _state = _ConnectorState.error;
        _detail = '$e';
      });
    }
  }

  Future<void> _open(String url) async {
    final uri = Uri.parse(url);
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final c = NgColors.of(context);
    final ngL = AppLocalizations.of(context)!;
    final (
      IconData icon,
      NgTone tone,
      String status,
      String hint,
    ) = switch (_state) {
      _ConnectorState.loading => (
        Icons.hourglass_top_rounded,
        NgTone.neutral,
        ngL.ng_connector_checking,
        ngL.ng_connector_hint,
      ),
      _ConnectorState.paired => (
        Icons.notifications_active_rounded,
        NgTone.success,
        ngL.ng_connector_paired,
        _relay == null
            ? ngL.ng_connector_hint
            : ngL.ng_connector_relay(_relay!, _source ?? 'pairing'),
      ),
      _ConnectorState.installedNotPaired => (
        Icons.notifications_paused_rounded,
        NgTone.warning,
        ngL.ng_connector_not_paired,
        ngL.ng_connector_not_paired_hint,
      ),
      _ConnectorState.missing => (
        Icons.extension_off_outlined,
        NgTone.neutral,
        ngL.ng_connector_missing,
        ngL.ng_connector_missing_hint(NgMobileConnectorCard.installCommand),
      ),
      _ConnectorState.error => (
        Icons.error_outline_rounded,
        NgTone.warning,
        ngL.ng_connector_unavailable,
        _detail ?? ngL.ng_connector_hint,
      ),
    };
    return NgCard(
      key: const ValueKey('ng-mobile-connector-card'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: c.accentText),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      ngL.ng_connector_title,
                      style: NgType.heading.copyWith(color: c.text),
                    ),
                    Text(hint, style: NgType.caption.copyWith(color: c.text3)),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              NgPill(
                status,
                key: const ValueKey('ng-mobile-connector-status'),
                tone: tone,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              TextButton.icon(
                key: const ValueKey('ng-mobile-connector-plugin-link'),
                onPressed: () => _open(NgMobileConnectorCard.pluginUrl),
                icon: const Icon(Icons.open_in_new, size: 18),
                label: Text(ngL.ng_connector_plugin_page),
              ),
              TextButton.icon(
                key: const ValueKey('ng-mobile-connector-announcement-link'),
                onPressed: () => _open(NgMobileConnectorCard.announcementUrl),
                icon: const Icon(Icons.campaign_outlined, size: 18),
                label: Text(ngL.ng_connector_announcement),
              ),
              TextButton.icon(
                key: const ValueKey('ng-mobile-connector-refresh'),
                onPressed: _state == _ConnectorState.loading ? null : _refresh,
                icon: const Icon(Icons.refresh, size: 18),
                label: Text(ngL.ng_connector_refresh),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
