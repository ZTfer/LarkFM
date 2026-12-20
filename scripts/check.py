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
DART = 'apps/desktop/'
CONTRACTS = 'packages/contracts/'
PREFS_READ = {'core/services/secure_local_storage.dart', 'data/services/settings_service.dart'}
PREFS_WRITE = {'core/services/' + name + '.dart' for name in (
    'local_account_data_service', 'sync_service', 'sync_tombstone_store')}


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
    if path.startswith(DART + 'lib/') and path.endswith('.dart') and not path.endswith('.g.dart'):
        rel = path[len(DART + 'lib/'):]
        if not re.fullmatch(r'[a-z0-9_]+\.dart', Path(rel).name):
            yield 'expected snake_case.dart'
        if re.search(r'\b(MaterialApp|ThemeData|MaterialColor|ColorScheme|print)\s*[.(]|dart:developer|package:go_router/', code):
            yield 'use the project theme, router and logger'
        for annotation in re.findall(r'@JsonSerializable\s*\((.*?)\)', code, re.S):
            if not re.search(r'fieldRename:\s*FieldRename\.snake\b', annotation):
                yield 'expected snake_case JSON keys'
        if rel.startswith('domain/') and re.search(r'package:(flutter/|larkfm/(data|presentation)/)', code):
            yield 'reverse domain dependency'
        if 'package:shared_preferences/' in code:
            if rel not in PREFS_READ | PREFS_WRITE:
                yield 'unexpected preferences dependency'
            elif rel in PREFS_READ and re.search(r'\.set(String|StringList|Bool|Int|Double)\s*\(', code):
                yield 'legacy settings and session migration are read/remove only'
        if rel.startswith('presentation/') and 'Widget' in code and 'SettingsService.instance' in code:
            yield 'widget bypasses settings provider'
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
        DART + 'lib/main.dart': [r'runApp\(\s*ProviderScope\(', r'\bAppRouter\b'],
        DART + 'lib/data/database/isar_service.dart': [r"_databaseName\s*=\s*'tinycast'"],
        DART + 'lib/core/utils/app_constants.dart': [
            rf"{key}Key\s*=\s*'tinycast_{key}'" for key in ('storage', 'settings', 'cache')
        ],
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
        if not file.is_file() or file.suffix not in {'.swift', '.go', '.dart', '.md', '.json', '.sh', '.py', '.yaml'}:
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
    if touches(DART):
        for command in ['analyze', 'test']:
            yield DART, ['flutter', command]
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
    args = parser.parse_args()
    if args.commit_msg:
        errors = list(commit_errors(args.commit_msg.read_text()))
        if errors:
            print(*errors, sep='\n', file=sys.stderr)
        return int(bool(errors))
    new = paths('ls-files', '--others', '--exclude-standard')
    files = (paths('ls-files') | new) - paths('ls-files', '--deleted')
    errors = list(lint(files))
    if errors:
        print(*errors, sep='\n', file=sys.stderr)
        return 1
    print('Repository lint passed', flush=True)
    result = subprocess.run([sys.executable, 'scripts/test_check.py'], cwd=ROOT)
    if result.returncode:
        return result.returncode
    if not args.lint_only:
        changed = files if args.all else paths('diff', '--name-only', '--no-renames', args.base) | new
        for directory, command in gates(changed, args.ios):
            print(directory, *command, flush=True)
            status = subprocess.run(command, cwd=ROOT / directory).returncode
            if status:
                return status
    return 0


if __name__ == '__main__':
    sys.exit(main())
