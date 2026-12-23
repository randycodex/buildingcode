"""Check the internal Phase 2 assessment against live files and prior evidence."""
from collections import Counter
from urllib.parse import urldefrag
import unittest

from editorial_baseline import LIB, REVIEW, ROOT, digest
from verify_editorial_final import rows, load


def register(name):
    return rows('visual-phase-two/' + name + '.tsv')


class VisualCloseout(unittest.TestCase):
    def test_file_and_decision_coverage(self):
        data = register('final-assessment')
        rights = {r['asset']:r for r in register('rights')}
        source = {r['asset']:r for r in register('provenance')}
        known = {r['subject']:r['id'] for r in rows('internal-exceptions.tsv')}
        web = load(ROOT/'permitext-sync-server/generated/code-asset-manifest.json')['assets']
        native = load(ROOT/'NYC CC APP/docs/native-reader/corpus-inventory.json')
        counts = Counter(i.get('resolvedAssetPath') for c in native['chapters'] for i in c['images'])
        actual = {r['asset']:r for r in data}
        self.assertEqual(len(data),389)
        self.assertEqual(len(actual),389)
        self.assertEqual(set(actual),set(rights))
        self.assertEqual(set(actual),set(source))
        self.assertEqual(Counter(r['scope'] for r in data), {
            'Review exact enacted use':84, 'Verify panel and rights':257,
            'Hold source and rights':19, 'Hold cartographic rights':4, 'Hold unlinked copy':25})
        self.assertEqual(sum(r['other_file']!='none' for r in data),358)
        for k,r in actual.items():
            with self.subTest(asset=k):
                self.assertTrue(all(v and v.strip() for v in r.values()))
                self.assertEqual(r['sha256'],digest((LIB/k).read_bytes()))
                self.assertEqual(r['sha256'],web[(LIB/k).name]['sha256'])
                self.assertEqual(r['sha256'],rights[k]['sha256'])
                self.assertEqual(r['official'],rights[k]['official_page'])
                self.assertEqual(r['scope'],rights[k]['web'])
                self.assertEqual(int(r['uses']),counts[k])
                self.assertEqual(r['exception'],known.get(k,'none'))
                self.assertEqual(r['source_record'],source[k]['export_lead_or_source'])
                self.assertEqual(r['ordinal'],source[k]['ordinal'])
                for use in ('web','ios','offline','exports','sharing','marketing','research'):
                    self.assertEqual(r[use],'Hold')
                if r['other_file']!='none':
                    other=actual[r['other_file']]
                    self.assertNotEqual(other['asset'],k)
                    self.assertEqual(other['other_file'],k)
                    self.assertEqual(other['law_context'],r['law_context'])
                    self.assertEqual(other['official'],r['official'])

    def test_official_sources(self):
        references = register('final-sources')
        sources = {r['url']:r for r in references}
        earlier = {r['url']:r['sha256'] for r in register('sources')+rows('artwork-28/sources.tsv')}
        self.assertEqual(len(sources),29)
        used=set()
        for r in register('final-assessment'):
            for column in ('official','law_context'):
                url,fragment=urldefrag(r[column])
                used.add(url)
                self.assertTrue(url.startswith('https://home4.nyc.gov/assets/buildings/'))
                self.assertEqual(earlier[url],sources[url]['sha256'])
                self.assertRegex(fragment,r'^page=[1-9][0-9]*$')
                self.assertLessEqual(int(fragment[5:]),int(sources[url]['pages']))
                if column=='official':
                    self.assertEqual(r['source_sha256'],sources[url]['sha256'])
                    self.assertEqual(r['chapter'],sources[url]['key'])
        self.assertEqual(used,set(sources))
        for line in (REVIEW/'visual-phase-two/SHA256SUMS').read_text().splitlines():
            sha,name=line.split('  ')
            self.assertEqual(sha,digest((REVIEW/'visual-phase-two'/name).read_bytes()))
