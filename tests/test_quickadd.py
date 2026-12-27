"""The one-field form guesses the kind of a connection from what was pasted."""
import unittest
from unittest.mock import patch

import quickadd


def plan(address, key='', username='', password=''):
    return quickadd.plan(address, key, username, password)


class PlanTests(unittest.TestCase):
    def test_usenet_server_by_name_host_or_link(self):
        for address, login in (('Eweka', ('u', 'p')), ('news.eweka.nl', ('u', 'p')),
                               ('nntps://u:p@news.eweka.nl:563', ('', ''))):
            [found] = plan(address, '', *login)
            self.assertEqual((found['type'], found['host'], found['port'], found['username'], found['key']),
                             ('server', 'news.eweka.nl', 563, 'u', 'p'), address)

    def test_usenet_server_needs_its_login(self):
        with self.assertRaises(RuntimeError):
            plan('news.example.org')

    def test_known_provider_needs_only_the_key(self):
        for address in ('NZBgeek', 'api.nzbgeek.info'):
            [found] = plan(address, 'k')
            self.assertEqual((found['type'], found['url']), ('indexer', 'https://api.nzbgeek.info/api'))

    def test_key_inside_a_feed_link(self):
        first = plan('https://indexer.example/api?t=search&apikey=abc')[0]
        self.assertEqual((first['type'], first['url'], first['key']), ('indexer', 'https://indexer.example/api', 'abc'))

    def test_prowlarr_and_hydra_are_told_apart(self):
        self.assertEqual(plan('https://prowlarr.example.org', 'k')[0]['type'], 'prowlarr')
        self.assertEqual(plan('https://nas.example.org:5076', 'k')[0]['type'], 'hydra')
        self.assertEqual([x['type'] for x in plan('nas.example.org', 'k')], ['prowlarr', 'indexer', 'hydra'])

    def test_torbox_key_alone(self):
        key = '12345678-1234-1234-1234-123456789abc'
        self.assertEqual(plan(key), [dict(type='torbox', key=key)])
        self.assertEqual(plan('', key), [dict(type='torbox', key=key)])

    def test_missing_key_is_said_plainly(self):
        with self.assertRaisesRegex(RuntimeError, 'API key'):
            plan('https://indexer.example')

    def test_next_kind_is_tried(self):
        seen = []

        def connect(entry):
            seen.append(entry['type'])
            if entry['type'] == 'prowlarr':
                raise RuntimeError('No')

        found = quickadd.add(dict(address='nas.example.org', key='k'), connect)
        self.assertEqual((seen, found['type']), (['prowlarr', 'indexer'], 'indexer'))

    def test_first_failure_is_reported(self):
        def connect(entry):
            raise RuntimeError(entry['type'])

        with self.assertRaisesRegex(RuntimeError, 'prowlarr'):
            quickadd.add(dict(address='nas.example.org', key='k'), connect)


if __name__ == '__main__':
    unittest.main()
