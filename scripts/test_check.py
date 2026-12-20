import unittest

from check import APPLE, CONTRACTS, DART, GO, check_source, commit_errors, gates, portable


class GateTests(unittest.TestCase):
    def test_agent_commit(self):
        valid = ('fix(feed): preserve IPv6 hosts\n\nFeeds lost brackets.\n\n'
                 'Agent-Task: feeds\nAgent-Decision: retain brackets\nAgent-Limitation: none')
        self.assertEqual(list(commit_errors(valid)), [])
        for invalid in ['fix', valid.replace('Task:', 'Other:'), valid.replace('\n\n', '\n'),
                        valid + '\n' + 'x' * 73]:
            self.assertTrue(list(commit_errors(invalid)))

    def test_paths(self):
        for path in ['dir/a:b', 'AUX.txt', 'lib/com1', 'foo.', 'dir/x ', 'x' * 261]:
            with self.subTest(path=path):
                self.assertTrue(list(portable([path])))
        self.assertTrue(list(portable(['A/x', 'a/y'])))
        self.assertTrue(list(portable(['é', 'e\u0301'])))
        self.assertFalse(list(portable(['auxiliary/123.swift', 'app/a_b.go'])))

    def test_gate_selection(self):
        def commands(*paths):
            return [cmd for _, cmd in gates(set(paths))]

        self.assertEqual(commands('README.md'), [])
        self.assertEqual(len(commands(APPLE + 'Features/X.swift')), 3)
        self.assertEqual(len(commands(APPLE + 'Apps/iOS/App.swift')), 4)
        self.assertEqual(len(commands(CONTRACTS + 'feeds/foo.json')), 5)
        self.assertEqual(len(commands(APPLE, GO, DART)), 7)
        self.assertEqual(commands(DART), [['flutter', 'analyze'], ['flutter', 'test']])

    def test_apple_boundaries(self):
        core = APPLE + 'Packages/LarkFMCore/Sources/LarkFMCore/Model.swift'
        feature = APPLE + 'Features/Library/View.swift'
        for path, source in [(core, 'public import struct SwiftUI.Color'),
                             (feature, '@Query var rows: [Row]'),
                             (feature, 'import AppKit'),
                             (APPLE + 'Packages/Infrastructure/Persistence/Store.swift',
                              'try modelContext.save()')]:
            self.assertTrue(list(check_source(path, source)))
        self.assertFalse(list(check_source(core, '// import SwiftUI\nimport Foundation')))

    def test_flutter_boundaries(self):
        lib = DART + 'lib/'
        prefs = "import 'package:shared_preferences/shared_preferences.dart';"
        self.assertTrue(list(check_source(lib + 'view.dart', prefs)))
        for path in ['data/services/settings_service.dart', 'core/services/secure_local_storage.dart']:
            self.assertFalse(list(check_source(lib + path, prefs + "prefs.remove('legacy');")))
            self.assertTrue(list(check_source(lib + path, prefs + "prefs.setString('session', value);")))
        for code in ['MaterialApp()', 'print(1)', "import 'package:go_router/go_router.dart';"]:
            self.assertTrue(list(check_source(lib + 'main.dart', code)))

    def test_go_core(self):
        path = GO + 'internal/core/example.go'
        self.assertFalse(list(check_source(path, 'import "net/url"')))
        self.assertTrue(list(check_source(path, 'import (\n ui "github.com/egoist/mygo/ui"\n)')))
        self.assertTrue(list(check_source(path, 'import "database/sql"')))


if __name__ == '__main__':
    unittest.main()
