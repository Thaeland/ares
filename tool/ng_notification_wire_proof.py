#!/usr/bin/env python3
"""Bounded notification proofs: source custody and independent JSON counts."""
import collections
import hashlib
import json
import pathlib
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1]
OUT = ROOT / 'build/notification-wire-proof'
SLOTS = '/Users/sam.russell/.hermes/cache/scratch/ares-flutter-slots.py'


def manifest():
    paths = subprocess.check_output(
        ['git', 'ls-files', '-co', '--exclude-standard', '-z'], cwd=ROOT,
    ).decode().split('\0')
    return {p: hashlib.sha256((ROOT / p).read_bytes()).hexdigest()
            for p in sorted(set(paths)) if p and (ROOT / p).is_file()}


def summarize(name):
    path = OUT / f'{name}.jsonl'
    events = []
    invalid = []
    for line in path.read_text().splitlines():
        try:
            event = json.loads(line)
            if isinstance(event, dict):
                events.append(event)
        except ValueError:
            invalid.append(line)
    starts = {e['test']['id']: e['test'] for e in events
              if e.get('type') == 'testStart'}
    dones = [e for e in events if e.get('type') == 'testDone']
    counts = collections.Counter()
    failed = []
    for e in dones:
        if e.get('skipped'):
            counts['skipped'] += 1
        elif e.get('hidden'):
            counts['hidden_' + e['result']] += 1
        else:
            counts[e['result']] += 1
        if e['result'] != 'success':
            failed.append(starts[e['testID']]['name'])
    return {'sha256': hashlib.sha256(path.read_bytes()).hexdigest(),
            'starts': len(starts), 'done': len(dones), 'counts': dict(counts),
            'unfinished': sorted(set(starts) - {e['testID'] for e in dones}),
            'terminal': [e for e in events if e.get('type') == 'done'],
            'failed_names': failed, 'invalid_lines': invalid,
            'errors': [e for e in events if e.get('type') == 'error']}


if __name__ == '__main__':
    OUT.mkdir(parents=True, exist_ok=True)
    name, *args = sys.argv[1:]
    if args == ['--parse']:
        result = summarize(name)
        print(json.dumps(result, indent=2))
    else:
        before = manifest()
        command = ['env', '-u', 'PYTHONPATH', 'python3', SLOTS, '--',
                   'flutter', *args]
        with (OUT / f'{name}.jsonl').open('w') as stdout, \
                (OUT / f'{name}.stderr').open('w') as stderr:
            proc = subprocess.run(command, cwd=ROOT, stdout=stdout,
                                  stderr=stderr, check=False)
        after = manifest()
        result = {'command': command, 'exit': proc.returncode,
                  'source_before': before, 'source_after': after,
                  'source_frozen': before == after}
        if args and args[0] == 'test':
            result.update(summarize(name))
        else:
            result['stdout_sha256'] = hashlib.sha256(
                (OUT / f'{name}.jsonl').read_bytes()).hexdigest()
        (OUT / f'{name}.summary.json').write_text(json.dumps(result, indent=2))
        print(json.dumps({k: v for k, v in result.items()
                          if k not in ('source_before', 'source_after', 'errors')},
                         indent=2))
        sys.exit(proc.returncode if before == after else 125)
