#!/usr/bin/env python3
"""Run repository checks, then select local build gates from the working diff."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import unicodedata
from urllib.parse import unquote

ROOT = Path(__file__).resolve().parents[1]
APPLE = 'apps/apple/'
GO = 'apps/linux-mygo/'
CONTRACTS = 'packages/contracts/'

SENSITIVE_FILES = {
    APPLE + 'Packages/LarkFMInfrastructure/Sources/LarkFMInfrastructure/Sync/AuthClient.swift',
    APPLE + 'Packages/LarkFMInfrastructure/Sources/LarkFMInfrastructure/Sync/KeychainSessionStore.swift',
    APPLE + 'Packages/LarkFMInfrastructure/Sources/LarkFMInfrastructure/Sync/InMemoryAuthSessionStore.swift',
    APPLE + 'Packages/LarkFMInfrastructure/Sources/LarkFMInfrastructure/Sync/SupabaseConfig.swift',
    APPLE + 'Packages/LarkFMInfrastructure/Sources/LarkFMInfrastructure/Application/ApplicationServices.swift',
    APPLE + 'Apps/macOS/LarkFMApp.swift',
    APPLE + 'Features/Settings/SettingsView.swift',
    APPLE + 'Apps/macOS/LarkFM.entitlements',
    GO + 'internal/sync/auth.go',
    GO + 'internal/sync/keyring_session.go',
    GO + 'internal/sync/config.go',
    GO + 'internal/platform/keyring.go',
    GO + 'ui/shell.go',
    GO + 'internal/persistence/schema.go',
}
PAYMENT_PATTERNS = (
    ('StoreKit', re.compile(r'\bStoreKit\b')),
    ('Product.purchase', re.compile(r'\bProduct\.purchase\b')),
    ('Transaction.', re.compile(r'\bTransaction\.')),
)
CHECKER_PATHS = {'scripts/check.py', 'scripts/test_check.py'}
CODE_SUFFIXES = {'.swift', '.go', '.py', '.sh', '.json', '.yaml', '.yml', '.plist'}


def paths(*args):
    raw = subprocess.check_output(['git', *args, '-z'], cwd=ROOT)
    return set(os.fsdecode(raw).rstrip('\0').split('\0')) - {''}


def commit_errors(message):
    lines = message.strip().splitlines()
    if not lines or not re.fullmatch(r'[a-z]+(?:\([^)]+\))?: [^A-Z\s].*', lines[0]) or lines[0].endswith(('.', '。')):
        yield 'expected type(scope): summary'
    if len(lines) < 3 or lines[1] or not lines[2].strip() or lines[2].startswith('Agent-'):
        yield 'expected a blank line and motivation'
    for index, line in enumerate(lines[2:], 3):
        if len(line) > 72:
            yield f'line {index} exceeds 72 characters'
    for tag in ('Task', 'Decision', 'Limitation'):
        if not any(re.match(rf'^Agent-{tag}:\s*\S', line) for line in lines[2:]):
            yield f'missing Agent-{tag}'


def outgoing_commit_errors():
    upstream = subprocess.run(
        ['git', 'rev-parse', '--verify', '--quiet', '@{upstream}'],
        cwd=ROOT, capture_output=True, text=True
    )
    if upstream.returncode:
        return
    log = subprocess.check_output(
        ['git', 'log', '--no-merges', '-z', '--format=%h%x00%B', upstream.stdout.strip() + '..HEAD'],
        cwd=ROOT, text=True
    )
    fields = iter(log.rstrip('\0').split('\0'))
    for revision, message in zip(fields, fields):
        for error in commit_errors(message):
            yield f'{revision}: {error}'


def portable(files):
    seen = {}
    for path in sorted(files):
        if len(path.encode('utf-16-le')) > 520:
            yield f'{path}: path exceeds 260 UTF-16 units'
        prefix = ''
        for part in path.split('/'):
            prefix += '/' + part
            folded = unicodedata.normalize('NFC', prefix).casefold()
            if seen.setdefault(folded, prefix) != prefix:
                yield f'{path}: conflicts with {seen[folded]}'
            if (re.search(r'[\\:*?"<>|\x00-\x1f]|[ .]$', part) or
                    re.fullmatch(r'CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9]', part.split('.')[0], re.I)):
                yield f'{path}: invalid Windows component {part!r}'


def check_source(path, source):
    code = re.sub(r'/\*.*?\*/|(?m:^\s*//[^\n]*)', '', source, flags=re.S)
    if path.endswith('.swift') and path.startswith(APPLE) and '/Tests/' not in path:
        imports = set(re.findall(r'\bimport\s+(?:(?:struct|class|enum|func|var|let|protocol|typealias)\s+)?(\w+)', code))
        if '/LarkFMCore/Sources/' in path:
            allowed = {'Foundation'}
            if path.endswith('/Identity/CryptoHashing.swift'):
                allowed.add('CryptoKit')
            for module in sorted(imports - allowed):
                yield f'Core depends on {module}'
        if '/Features/' in path and 'AppKit' in imports:
            yield 'AppKit outside the macOS target'
        if '/Features/' in path or '/Apps/' in path:
            if 'SwiftData' in imports or re.search(r'@(Query|Model)\b|\bAppState\b', code):
                yield 'UI holds persistence or global state'
        if path.endswith('/RootShellView.swift') and re.search(r'\bNavigationSplitView\b|\.toolbar\s*[{(]', code):
            yield 'system navigation in desktop shell'
        if path.endswith('/PersistenceStore.swift'):
            if re.search(r'\b(fatalError|removeItem)\s*\(', code):
                yield 'destructive store recovery'
            if 'migrationPlan:' not in code or 'versionedSchema:' not in code:
                yield 'missing versioned migration'
            configs = re.findall(r'\bModelConfiguration\s*\((.*?)\)', code, re.S)
            if not configs or any(not re.search(r'cloudKitDatabase:\s*\.none\b', v) for v in configs):
                yield 'expected local-only stores'
        if '/Persistence/' in path:
            for match in re.finditer(r'\bmodelContext\s*\.\s*save\s*\(', code):
                block = code[match.end():].split('func ')[0]
                if not re.match(r'\s*\)[^{}]*}\s*catch\s*\{\s*modelContext\.rollback\(\)', block):
                    yield 'unguarded save, use saveOrRollback()'
    if path.startswith(GO + 'internal/core/') and path.endswith('.go') and not path.endswith('_test.go'):
        for block in re.findall(r'(?m)^import\s+(\([^)]*\)|[^\n]+)', code):
            for name in re.findall(r'["\x60]([^"\x60]+)["\x60]', block):
                if '.' in name.split('/')[0] or name in {'net/http', 'database/sql'}:
                    yield f'Linux core depends on {name}'


def check_project():
    project = ROOT / APPLE / 'LarkFM.xcodeproj/project.xcproj'
    config = json.loads(re.sub(r',\s*([}\]])', r'\1', project.read_text()))
    expected = {'Packages/LarkFMCore', 'Packages/LarkFMInfrastructure'}
    if {p.get('path') for p in config['packages']} != expected:
        yield 'unexpected Apple package dependency'
    for package in expected:
        manifest = (ROOT / APPLE / package / 'Package.swift').read_text()
        if '.swiftLanguageMode(.v6)' not in manifest or '.package(' in manifest and package.endswith('Core'):
            yield f'{package}: check Swift mode and dependencies'
    targets = {t['name']: t['build-settings'] for t in config['targets']}
    for platform, key, version in [('macOS', 'MACOSX', '14.6'), ('iOS', 'IPHONEOS', '17.6')]:
        settings = targets['LarkFM-' + platform]
        for k, v in {'SWIFT_VERSION': '6.0', 'SWIFT_STRICT_CONCURRENCY': 'complete',
                     'SUPPORTS_MACCATALYST': 'NO', key + '_DEPLOYMENT_TARGET': version}.items():
            if settings.get(k) != v:
                yield f'{platform}: expected {k}={v}'
    for path, patterns in {
        APPLE + 'Apps/macOS/LarkFMApp.swift': [r'\bWindowGroup\s*\{', r'\bSettings\s*\{', r'cloudAccountsEnabled:\s*false'],
        APPLE + 'Apps/macOS/Sidebar/SidebarView.swift': [r'\bSettingsLink\s*\{'],
    }.items():
        for pattern in patterns:
            if not re.search(pattern, (ROOT / path).read_text()):
                yield f'{path}: missing {pattern}'


def contracts():
    base = ROOT / CONTRACTS / 'feeds/native-v1'
    for key, field in [('feed', 'normalized'), ('episode', 'material')]:
        vectors = json.loads((base / 'vectors' / (key + '-key.json')).read_text())
        cases = vectors['cases']
        if not cases or len({v['id'] for v in cases}) != len(cases) or vectors['version'] != 'native-v1':
            yield f'{key}: invalid vector set'
        for case in cases:
            if hashlib.sha256(case[field].encode()).hexdigest() != case[key + 'Key']:
                yield f"{key}: invalid digest for {case['id']}"
    for folder in (base / 'fixtures').iterdir():
        if not folder.is_dir():
            continue
        meta = json.loads((folder / 'meta.json').read_text())
        if meta['id'] != folder.name or meta['version'] != 'native-v1':
            yield f'{folder.name}: invalid metadata'
        if len(list(folder.glob('input.*'))) != 1 or len(list(folder.glob('expected*.json'))) != 1:
            yield f'{folder.name}: expected one input and one result'


def lint(files):
    yield from portable(files)
    yield from check_project()
    yield from contracts()
    manifests = {p for p in files if p.startswith(APPLE + 'Packages/') and p.endswith('/Package.swift')}
    if manifests != {APPLE + 'Packages/' + p + '/Package.swift' for p in ('LarkFMCore', 'LarkFMInfrastructure')}:
        yield 'unexpected Apple package manifest set'
    for alias in ['CLAUDE.md', 'GEMINI.md', '.windsurfrules']:
        if not (ROOT / alias).is_symlink() or os.readlink(ROOT / alias) != 'AGENTS.md':
            yield f'{alias}: expected symlink to AGENTS.md'
    for path in sorted(files):
        file = ROOT / path
        if file.is_symlink():
            if not file.exists():
                yield f'{path}: broken symlink'
            continue
        if not file.is_file() or file.suffix not in {'.swift', '.go', '.md', '.json', '.sh', '.py', '.yaml'}:
            continue
        source = file.read_bytes().decode()
        if '\r' in source:
            yield f'{path}: expected LF'
        for message in check_source(path, source):
            yield f'{path}: {message}'
        if file.suffix == '.md':
            for link in re.findall(r'\]\(([^)\s]+)\)', re.sub(r'\x60{3}.*?\x60{3}', '', source, flags=re.S)):
                dest = unquote(link.split('#')[0])
                if dest and ':' not in dest and not dest.startswith('/') and not (file.parent / dest).exists():
                    yield f'{path}: missing {dest}'


def is_sensitive_path(path):
    if path in SENSITIVE_FILES or path.startswith('supabase/'):
        return True
    if path.endswith('.entitlements'):
        return True
    name = Path(path).name
    return bool(re.fullmatch(r'SchemaV\d+\.swift', name) and '/Persistence/' in path)


def strip_comments(path, source):
    if path.endswith('.py') or path.endswith('.sh') or path.endswith('.yaml') or path.endswith('.yml'):
        source = re.sub(r'(?m)^\s*#.*$', '', source)
        source = re.sub(r'(?m)(?<=\s)#.*$', '', source)
    if path.endswith(('.swift', '.go', '.json')):
        source = re.sub(r'/\*.*?\*/', '', source, flags=re.S)
        source = re.sub(r'(?m)//.*$', '', source)
    return source


def payment_hits(path, source):
    if path in CHECKER_PATHS or path.endswith('.md') or Path(path).suffix not in CODE_SUFFIXES:
        return
    code = strip_comments(path, source)
    for label, pattern in PAYMENT_PATTERNS:
        if pattern.search(code):
            yield label


def human_approved(messages):
    return any(re.search(r'(?m)^Human-Approved:\s*\S', message or '') for message in messages)


def outgoing_commit_messages(base):
    result = subprocess.run(
        ['git', 'log', '--no-merges', '-z', '--format=%B', base + '..HEAD'],
        cwd=ROOT, capture_output=True, text=True
    )
    if result.returncode:
        return []
    return [part for part in result.stdout.rstrip('\0').split('\0') if part]


def added_sources(base, new_files):
    sources = {}
    diff = subprocess.run(
        ['git', 'diff', '-U0', '--no-renames', '--diff-filter=ACMR', base],
        cwd=ROOT, capture_output=True, text=True
    )
    path = None
    added = []
    for line in diff.stdout.splitlines():
        if line.startswith('+++ b/'):
            if path is not None:
                sources[path] = '\n'.join(added)
            path = line[6:]
            added = []
        elif path is not None and line.startswith('+') and not line.startswith('+++'):
            added.append(line[1:])
    if path is not None:
        sources[path] = '\n'.join(added)
    for path in new_files:
        file = ROOT / path
        if file.is_file() and not file.is_symlink():
            sources[path] = file.read_text(errors='replace')
    return sources


def sensitive_errors(changed, added, approved=False):
    findings = []
    for path in sorted(changed):
        if is_sensitive_path(path):
            findings.append(path)
    payments = []
    for path, source in sorted(added.items()):
        for keyword in payment_hits(path, source):
            payments.append((path, keyword))
    if not findings and not payments:
        return
    if approved:
        return
    for path in findings:
        yield (f'sensitive path requires human approval: {path}. '
               'Add a Human-Approved: trailer to the commit message, '
               'or pass --allow-sensitive after a human confirms.')
    for path, keyword in payments:
        yield (f'payment keyword requires human approval: {path} introduces {keyword}. '
               'Podcast subscription names are allowed. '
               'Add a Human-Approved: trailer, or pass --allow-sensitive after a human confirms.')


def gates(changed, ios=False):
    def touches(*prefixes):
        return any(p.startswith(prefixes) for p in changed)
    if ios or touches(APPLE, CONTRACTS, 'supabase/migrations/'):
        for package in ['LarkFMCore', 'LarkFMInfrastructure']:
            yield '.', ['swift', 'test', '--package-path', APPLE + 'Packages/' + package]
        build = ['xcodebuild', '-project', APPLE + 'LarkFM.xcodeproj', '-scheme']
        yield '.', build + ['LarkFM-macOS', '-destination', 'platform=macOS', 'build']
        if ios or touches(APPLE + 'Apps/iOS/', APPLE + 'LarkFM-iOS',
                          APPLE + 'LarkFM.xcodeproj/xcshareddata/xcschemes/LarkFM-iOS'):
            yield '.', build + ['LarkFM-iOS', '-destination', 'generic/platform=iOS Simulator', 'build']
    if touches(GO, CONTRACTS, 'supabase/migrations/'):
        yield GO, ['env', 'CGO_ENABLED=0', 'go', 'test', './...']
        yield GO, ['go', 'tool', 'mygo', 'vet', '.']


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--base', default='HEAD')
    parser.add_argument('--commit-msg', type=Path)
    parser.add_argument('--ios', action='store_true')
    parser.add_argument('--lint-only', action='store_true')
    parser.add_argument('--all', action='store_true')
    parser.add_argument('--sensitive', action='store_true',
                        help='only inspect sensitive paths and payment keywords')
    parser.add_argument('--allow-sensitive', action='store_true',
                        help='skip the sensitive-path gate after human approval')
    args = parser.parse_args()
    if args.commit_msg:
        errors = list(commit_errors(args.commit_msg.read_text()))
        if errors:
            print(*errors, sep='\n', file=sys.stderr)
        return int(bool(errors))
    new = paths('ls-files', '--others', '--exclude-standard')
    files = (paths('ls-files') | new) - paths('ls-files', '--deleted')
    changed = files if args.all else paths('diff', '--name-only', '--no-renames', args.base) | new
    approved = args.allow_sensitive or human_approved(outgoing_commit_messages(args.base))
    sensitive = list(sensitive_errors(changed, added_sources(args.base, new), approved))
    if args.sensitive:
        if sensitive:
            print(*sensitive, sep='\n', file=sys.stderr)
            return 1
        print('Sensitive-path check passed', flush=True)
        return 0
    errors = list(lint(files)) + list(outgoing_commit_errors()) + sensitive
    if errors:
        print(*errors, sep='\n', file=sys.stderr)
        return 1
    print('Repository lint passed', flush=True)
    result = subprocess.run([sys.executable, 'scripts/test_check.py'], cwd=ROOT)
    if result.returncode:
        return result.returncode
    if not args.lint_only:
        for directory, command in gates(changed, args.ios):
            print(directory, *command, flush=True)
            status = subprocess.run(command, cwd=ROOT / directory).returncode
            if status:
                return status
    return 0


if __name__ == '__main__':
    sys.exit(main())
