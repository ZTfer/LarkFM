import unittest
from unittest.mock import patch

from check import (
    APPLE, CONTRACTS, GO, check_source, commit_errors, gates, human_approved,
    is_sensitive_path, outgoing_commit_errors, payment_hits, portable, sensitive_errors,
)


class GateTests(unittest.TestCase):
    def test_agent_commit(self):
        valid = ('fix(feed): preserve IPv6 hosts\n\nFeeds lost brackets.\n\n'
                 'Agent-Task: feeds\nAgent-Decision: retain brackets\nAgent-Limitation: none')
        self.assertEqual(list(commit_errors(valid)), [])
        for invalid in ['fix', valid.replace('Task:', 'Other:'), valid.replace('\n\n', '\n'),
                        valid + '\n' + 'x' * 73]:
            self.assertTrue(list(commit_errors(invalid)))

    @patch('check.subprocess.check_output')
    @patch('check.subprocess.run')
    def test_outgoing_messages(self, upstream, log):
        upstream.return_value.returncode = 1
        self.assertEqual(list(outgoing_commit_errors()), [])
        log.assert_not_called()
        upstream.return_value.returncode = 0
        upstream.return_value.stdout = 'abc123\n'
        log.return_value = ('abc456\0fix: test\n\nMissing tags\n\0'
                            'abc789\0fix: test\n\n' + 'x' * 73 + '\n\0')
        errors = list(outgoing_commit_errors())
        self.assertIn('abc456: missing Agent-Task', errors)
        self.assertIn('abc789: line 3 exceeds 72 characters', errors)
        self.assertEqual(log.call_args.args[0][-1], 'abc123..HEAD')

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
        self.assertEqual(len(commands(APPLE, GO)), 5)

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

    def test_go_core(self):
        path = GO + 'internal/core/example.go'
        self.assertFalse(list(check_source(path, 'import "net/url"')))
        self.assertTrue(list(check_source(path, 'import (\n ui "github.com/egoist/mygo/ui"\n)')))
        self.assertTrue(list(check_source(path, 'import "database/sql"')))

    def test_normal_diff_passes_sensitive_gate(self):
        changed = {APPLE + 'Features/Downloads/DownloadsView.swift', 'docs/agents/README.md'}
        added = {
            APPLE + 'Features/Downloads/DownloadsView.swift':
                'Button("Refresh") { services.refreshAll() }\n'
                'let subscription = item\n',
        }
        self.assertFalse(list(sensitive_errors(changed, added)))
        self.assertFalse(is_sensitive_path(APPLE + 'Features/Library/LibraryModel.swift'))

    def test_sensitive_path_fails_without_approval(self):
        path = APPLE + 'Packages/LarkFMInfrastructure/Sources/LarkFMInfrastructure/Sync/AuthClient.swift'
        errors = list(sensitive_errors({path}, {path: 'struct AuthClient {}'}))
        self.assertTrue(errors)
        self.assertTrue(any(path in error and 'Human-Approved:' in error for error in errors))
        self.assertTrue(is_sensitive_path('supabase/migrations/20261201093000_native_sync_schema.sql'))
        self.assertTrue(is_sensitive_path(APPLE + 'Packages/LarkFMInfrastructure/Sources/LarkFMInfrastructure/Persistence/SchemaV10.swift'))
        self.assertTrue(is_sensitive_path(GO + 'internal/persistence/schema.go'))
        self.assertTrue(is_sensitive_path(APPLE + 'Apps/macOS/LarkFM.entitlements'))

    def test_sensitive_path_passes_with_approval(self):
        path = APPLE + 'Apps/macOS/LarkFMApp.swift'
        self.assertTrue(list(sensitive_errors({path}, {path: 'struct LarkFMApp {}'})))
        self.assertFalse(list(sensitive_errors({path}, {path: 'struct LarkFMApp {}'}, approved=True)))
        self.assertTrue(human_approved(['fix: x\n\nwhy\n\nHuman-Approved: login copy\n']))
        self.assertFalse(human_approved(['fix: x\n\nwhy\n\nAgent-Task: demo\n']))

    def test_payment_keyword_fails_without_approval(self):
        path = APPLE + 'Features/Library/StoreView.swift'
        source = 'import StoreKit\ntry await Product.purchase()\n_ = Transaction.currentEntitlements\n'
        self.assertEqual(list(payment_hits(path, source)), ['StoreKit', 'Product.purchase', 'Transaction.'])
        errors = list(sensitive_errors({path}, {path: source}))
        self.assertTrue(any('StoreKit' in error for error in errors))
        self.assertFalse(list(sensitive_errors({path}, {path: source}, approved=True)))
        commented = '// import StoreKit\nlet subscription = "podcast"\n'
        self.assertFalse(list(payment_hits(path, commented)))
        self.assertFalse(list(payment_hits('docs/agents/README.md', 'Do not add StoreKit')))
        self.assertFalse(list(payment_hits('scripts/test_check.py', 'source = "import StoreKit"')))

    def test_podcast_subscription_does_not_false_positive(self):
        path = APPLE + 'Features/Library/LibraryModel.swift'
        source = (
            'var activeSubscriptions: [SubscriptionSnapshot] = []\n'
            'func refreshDueSubscriptions() {}\n'
            'Button("Unsubscribe from this podcast?") {}\n'
            'let subscription = item\n'
        )
        self.assertFalse(list(payment_hits(path, source)))
        self.assertFalse(list(sensitive_errors({path}, {path: source})))


if __name__ == '__main__':
    unittest.main()
