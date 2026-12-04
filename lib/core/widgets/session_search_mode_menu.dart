import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../services/session_search_preferences.dart';

class SessionSearchModeMenu extends StatelessWidget {
  const SessionSearchModeMenu(
    this.access, {
    super.key,
    this.aiModels,
    this.aiUnavailableReason,
    this.maySelect,
  });
  final SessionSearchAccess access;
  final Future<List<AiSearchModel>> Function()? aiModels;
  final String? aiUnavailableReason;
  final bool Function()? maySelect;

  Future<void> _selectAi(BuildContext context) async {
    bool current() =>
        context.mounted && access.isActive && maySelect?.call() != false;
    if (!current()) return;
    final l = context.sharedL10n;
    final choices = await aiModels!();
    if (!context.mounted || !current()) return;
    if (choices.isEmpty) throw StateError(l.release_core_search_no_models);
    final selected = await showModalBottomSheet<AiSearchModel>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(sheet).height * 0.75,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l.ai_search_model,
                      style: Theme.of(sheet).textTheme.titleLarge,
                    ),
                    Text(
                      l.the_model_only_rewrites_your_question_into_a_short_full,
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  children: [
                    for (final choice in choices)
                      ListTile(
                        title: Text(choice.model),
                        subtitle: Text(choice.provider),
                        leading: Icon(
                          choice.isRecommended
                              ? Icons.savings_outlined
                              : Icons.smart_toy_outlined,
                        ),
                        onTap: () => Navigator.pop(sheet, choice),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (selected != null && current()) {
      await access.setAi(selected, maySave: current);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.sharedL10n;
    final local = l.on_device;
    final gateway = l.release_core_search_gateway_mode(l.full_text);
    return PopupMenuButton<SessionSearchMode>(
      tooltip: l.release_core_search_mode_tooltip(
        l.search_mode,
        access.mode == SessionSearchMode.ai
            ? l.ai_full_text
            : access.value
            ? gateway
            : local,
      ),
      icon: Icon(
        access.mode == SessionSearchMode.ai
            ? Icons.auto_awesome
            : access.value
            ? Icons.manage_search
            : Icons.phone_android,
      ),
      itemBuilder: (_) => [
        CheckedPopupMenuItem(
          value: SessionSearchMode.local,
          checked: access.mode == SessionSearchMode.local,
          child: Text(local),
        ),
        CheckedPopupMenuItem(
          value: SessionSearchMode.server,
          checked: access.mode == SessionSearchMode.server,
          child: Text(gateway),
        ),
        if (aiModels != null || aiUnavailableReason != null)
          CheckedPopupMenuItem(
            value: SessionSearchMode.ai,
            enabled: aiModels != null && aiUnavailableReason == null,
            checked: access.mode == SessionSearchMode.ai,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l.ai_full_text),
                if (aiUnavailableReason != null)
                  Text(
                    aiUnavailableReason!,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
              ],
            ),
          ),
      ],
      onSelected: (mode) async {
        try {
          if (maySelect?.call() == false) return;
          if (mode == SessionSearchMode.ai) {
            await _selectAi(context);
          } else {
            await access.setServer(mode == SessionSearchMode.server);
          }
        } catch (error) {
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  mode == SessionSearchMode.ai
                      ? l.could_not_load_ai_search_models(error)
                      : l.release_core_session_search_mode_menu_could_not_save_search_mode,
                ),
              ),
            );
          }
        }
      },
    );
  }
}
