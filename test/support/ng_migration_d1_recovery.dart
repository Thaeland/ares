// Exact production companion recovery-v2 advertisement from contract tests.
Map<String, dynamic> ngD1RecoveryReady({
  int version = 2,
  int promptVersion = 2,
  bool shadowOnly = false,
  bool automaticResubmit = false,
  bool attachments = false,
}) {
  final methods = <String>[
    'session.open',
    'turn.reconcile',
    'turn.interrupt',
    if (attachments) 'attachment.detach@2',
  ];
  final appliesTo = <String>[
    'session.open',
    'prompt.submit@2',
    'turn.reconcile',
    'turn.interrupt',
    if (attachments) 'attachment.detach@2',
  ];
  return <String, dynamic>{
    'jsonrpc': '2.0',
    'method': 'event',
    'params': <String, dynamic>{
      'type': 'gateway.ready',
      'payload': <String, dynamic>{
        'protocol': <String, dynamic>{'name': 'hermes-jsonrpc', 'major': 2},
        'capabilities': <String, dynamic>{
          'turn_recovery': <String, dynamic>{
            'version': version,
            'shadow_only': shadowOnly,
            'methods': methods,
            'prompt_submit_version': promptVersion,
            'applies_to': appliesTo,
            'automatic_resubmit': automaticResubmit,
            'execution_route': 'single_process_in_process',
            'event_retention_seconds': 86400,
            'turn_retention_seconds': 604800,
            'max_event_bytes': 65536,
            'max_turn_bytes': 4194304,
            'terminal_event_reserve_bytes': 1024,
            'max_prompt_bytes': 65536,
            'mobile_session_id_format': 'canonical_lowercase_uuid',
            'client_turn_id_format': 'canonical_lowercase_uuid',
            'reconcile_max_events': 256,
            'reconcile_max_page_bytes': 524288,
            if (attachments) ...<String, dynamic>{
              'max_attachments': 10,
              'max_file_attachment_bytes': 16777216,
              'max_image_attachment_bytes': 26214400,
              'max_pdf_attachment_bytes': 52428800,
              'max_attachment_registry_bytes': 67108864,
            },
          },
        },
      },
    },
  };
}
