#!/usr/bin/env python3
"""Reparse raw notification proof streams; emit compact review evidence."""
import collections
import hashlib
import json
import pathlib
import subprocess

ROOT = pathlib.Path(__file__).resolve().parents[1]
OUT = ROOT / 'build/notification-wire-proof'
NAMES = ['original-ready', 'native-base-notification-exact',
         'native-final-notification', 'native-base-regression',
         'native-final-regression', 'native-final-analyze', 'native-final-bundle']


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def parse(name):
    path = OUT / f'{name}.jsonl'
    summary_path = OUT / f'{name}.summary.json'
    summary = json.loads(summary_path.read_text()) if summary_path.exists() else {}
    result = {k: summary[k] for k in ('command', 'exit', 'source_frozen')
              if k in summary}
    result.update(stdout_sha256=sha(path), stderr_sha256=sha(OUT / f'{name}.stderr'))
    if summary_path.exists():
        result['full_manifest_summary_sha256'] = sha(summary_path)
        before = summary['source_before']
        result['current_source_drift'] = [
            p for p, digest in before.items()
            if p.startswith(('lib/', 'test/')) or p in ('pubspec.yaml', 'pubspec.lock')
            if (ROOT / p).exists() and sha(ROOT / p) != digest
        ]
        result['source_manifest'] = {
            p: digest for p, digest in before.items()
            if p in ('lib/nextgen/ui/main_page.dart',
                     'lib/nextgen/data/chat_controller.dart',
                     'lib/core/services/ws_client.dart',
                     'test/chat_turn_notification_wiring_test.dart',
                     'test/support/notification_wire_peer.dart',
                     'test/support/notification_fault_gateway.dart',
                     'test/support/live_transcript_wire_peer.dart',
                     'pubspec.yaml', 'pubspec.lock')
        }
    if name == 'original-ready':
        base = '8e87f482999e405fc0ae77a79fa2262d4261ece3'
        result.update(exit=1, source_commit=base,
                      source_custody='git restore of the original test; tracked lib/test unchanged during run; no full before/after manifest captured for this initial direct command',
                      command=['env', '-u', 'PYTHONPATH', 'python3',
                               '/Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py',
                               '--', 'flutter', 'test', 'test/chat_turn_notification_wiring_test.dart',
                               '--reporter', 'json', '--no-pub', '-j1'],
                      original_test_sha256=hashlib.sha256(subprocess.check_output(
                          ['git', 'show', f'{base}:test/chat_turn_notification_wiring_test.dart'],
                          cwd=ROOT)).hexdigest())
    if name.endswith(('analyze', 'bundle')):
        return result
    events = [json.loads(line) for line in path.read_text().splitlines()]
    suites = {e['suite']['id']: e['suite']['path'] for e in events if e['type'] == 'suite'}
    starts = {e['test']['id']: e['test'] for e in events if e['type'] == 'testStart'}
    dones = [e for e in events if e['type'] == 'testDone']
    counts = collections.Counter()
    by_file = collections.defaultdict(collections.Counter)
    failed = []
    for e in dones:
        test = starts[e['testID']]
        suite = str(pathlib.Path(suites[test['suiteID']]).relative_to(ROOT))
        kind = 'skipped' if e.get('skipped') else (
            'hidden_' + e['result'] if e.get('hidden') else e['result'])
        counts[kind] += 1
        by_file[suite][kind] += 1
        if e['result'] != 'success':
            failed.append([suite, test['name']])
    result.update(starts=len(starts), done=len(dones), counts=dict(counts),
                  unfinished=sorted(set(starts) - {e['testID'] for e in dones}),
                  terminal=[e for e in events if e['type'] == 'done'],
                  suites=len(suites), suite_counts=dict(by_file), failed_keys=failed,
                  error_events=sum(e['type'] == 'error' for e in events))
    return result


if __name__ == '__main__':
    proofs = {name: parse(name) for name in NAMES}
    comparisons = {}
    for label, old, new in [
        ('notification', 'native-base-notification-exact', 'native-final-notification'),
        ('regression', 'native-base-regression', 'native-final-regression'),
    ]:
        a = {tuple(k) for k in proofs[old]['failed_keys']}
        b = {tuple(k) for k in proofs[new]['failed_keys']}
        comparisons[label] = {'introduced': sorted(b-a), 'repaired': sorted(a-b),
                              'remaining': sorted(a & b)}
    artifact = ROOT / 'build/flutter_assets/kernel_blob.bin'
    report = {'dependency_base': subprocess.check_output(
        ['git', 'rev-parse', 'HEAD'], cwd=ROOT).decode().strip(),
        'proofs': proofs, 'comparisons': comparisons,
        'bundle': {'path': str(artifact.relative_to(ROOT)),
                   'bytes': artifact.stat().st_size, 'sha256': sha(artifact)}}
    target = ROOT / 'docs/ng-notification-real-wire-evidence.json'
    target.write_text(json.dumps(report, indent=2) + '\n')
    print(json.dumps({'comparison': comparisons, 'bundle': report['bundle'],
                      'evidence': str(target)}, indent=2))
