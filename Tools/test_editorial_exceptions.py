"""Internal audit only. No exception metadata is read by the application."""
import unittest
from collections import Counter
from pathlib import Path
from PIL import Image
from appendix_refs import source
from editorial_baseline import BASELINE, LIB, REVIEW, WEB, digest
from verify_editorial_final import docs, rows, load


class RetainedExceptions(unittest.TestCase):
    def test_internal_register(self):
        records = rows('internal-exceptions.tsv')
        plumbing = {'PC-'+figure+'-'+copy
                    for figure in ('1101.5.2.1(1)','1101.5.2.1(2)','1101.5.2.1(3)','1114.4(2)')
                    for copy in ('linked','alternate')}
        gas = {'FGC-'+figure+'-'+copy
               for figure in ('304.5.3','304.6.1(1)','304.6.1(2)','304.6.1(3)')
               for copy in ('linked','alternate')}
        self.assertEqual(len(records), 21)
        self.assertEqual({r['id'] for r in records},
                         {'8887', '6719', '7831-1A', '7831-1B', '7831-1C'} | plumbing | gas)

    def test_gas_exceptions(self):
        records = {r['id']:r for r in rows('internal-exceptions.tsv')}
        gas = rows('visual-phase-two/fuel-gas-rights.tsv')
        self.assertEqual(len({r['asset'] for r in gas}), 8)
        for r in gas:
            suffix = 'linked' if r['html_uses']=='1' else 'alternate'
            entry = records['FGC-'+r['figure']+'-'+suffix]
            self.assertEqual(entry['subject'], r['asset'])
            self.assertEqual(entry['sha256'], r['sha256'])
            self.assertEqual(entry['status'], 'internal hold')
            self.assertEqual(digest((LIB/r['asset']).read_bytes()), r['sha256'])

    def test_unlinked_copies(self):
        queue = rows('visual-phase-two/unlinked-25.tsv')
        rights = {r['asset']:r for r in rows('visual-phase-two/rights.tsv')}
        self.assertEqual({r['asset'] for r in queue},
                         {k for k,r in rights.items() if r['web']=='Hold unlinked copy'})
        self.assertEqual(len(queue),25)
        self.assertEqual(Counter(r['comparison'] for r in queue),
                         {'same RGBA':11,'different pixels':14})
        for r in queue:
            a,b = LIB/r['asset'], LIB/r['counterpart']
            self.assertEqual(rights[r['asset']]['html_references'],'0')
            self.assertGreater(int(rights[r['counterpart']]['html_references']),0)
            self.assertEqual(digest(a.read_bytes()),r['sha256'])
            self.assertEqual(digest(b.read_bytes()),r['counterpart_sha256'])
            self.assertNotEqual(r['sha256'],r['counterpart_sha256'])
            with Image.open(a) as x, Image.open(b) as y:
                self.assertEqual(x.size,y.size)
                self.assertEqual(x.convert('RGBA').tobytes()==y.convert('RGBA').tobytes(),
                                 r['comparison']=='same RGBA')

    def test_exception_evidence(self):
        records = rows('internal-exceptions.tsv')
        documents = docs(WEB/'manifest.json')
        baseline = load(BASELINE)['web']
        for row in records:
            self.assertTrue((REVIEW/row['evidence']).is_file())
            if row['subject']=='web plain text':
                key = row['id']
                self.assertEqual(row['sha256'], baseline[key])
                self.assertEqual(digest(documents[key]['plainText'].encode()), baseline[key])

    def test_r102_preservation(self):
        records = {r['id']:r for r in rows('internal-exceptions.tsv')}
        rights = {r['asset']:r for r in rows('visual-phase-two/rights.tsv')}
        evidence = rows('appendix-r-investigation/comparison.tsv')
        self.assertEqual([r['figure'] for r in evidence], ['1A','1B','1C'])
        for n, proof in enumerate(evidence,1):
            row = records['7831-'+proof['figure']]
            path = LIB/row['subject']
            self.assertEqual(digest(path.read_bytes()), proof['local_sha256'])
            self.assertEqual(row['sha256'],proof['local_sha256'])
            with Image.open(path) as im:
                self.assertEqual(digest(im.convert('RGB').tobytes()),proof['shared_rgb_sha256'])
            chapter = path.parents[1]/'code-sections/building-code/chapters/R.html'
            src, _ = source(chapter.read_text(), n)
            self.assertEqual((chapter.parent/src).resolve(), path)
            mirror = path.parents[1]/'chapters/R.html'
            self.assertEqual(source(mirror.read_text(), n)[0],proof['mirror'])
            entry = rights[row['subject']]
            self.assertEqual(entry['sha256'],row['sha256'])
            self.assertIn('2598',entry['adopting_instrument'])
            self.assertEqual(entry['status'],'internal exception / rights pending')

    def test_review_coverage(self):
        prior = rows('visual-phase-two/comparison.tsv')
        expected = {r['asset']:r['sha256'] for r in prior if r['chapter']!='BCR'
                    and r['assessment'] in ('context only','hold for comparison')}
        findings = rows('artwork-followup/findings.tsv')
        self.assertEqual(len(findings),113)
        self.assertEqual({r['asset']:r['sha256'] for r in findings},expected)
        for r in findings:
            self.assertEqual(digest((LIB/r['asset']).read_bytes()),r['sha256'])
            self.assertIn('#page=',r['dob'])

    def test_plumbing_exceptions(self):
        expected = {r['asset']: r for r in rows('artwork-28/review.tsv') if r['code']=='PC11'}
        exceptions = [r for r in rows('internal-exceptions.tsv') if r['id'].startswith('PC-')]
        self.assertEqual(len(expected), 8)
        self.assertEqual({r['subject'] for r in exceptions}, set(expected))
        self.assertEqual(Counter(r['figure'] for r in expected.values()),
                         {'1101.5.2.1(1)':2,'1101.5.2.1(2)':2,'1101.5.2.1(3)':2,'1114.4(2)':2})
        for entry in exceptions:
            asset = entry['subject']
            proof = expected[asset]
            suffix = 'linked' if proof['html_uses']=='1' else 'alternate'
            self.assertEqual(entry['id'], 'PC-'+proof['figure']+'-'+suffix)
            self.assertEqual(entry['sha256'], proof['sha256'])
            self.assertEqual(digest((LIB/asset).read_bytes()), proof['sha256'])
            self.assertEqual(entry['status'], 'internal hold')
            self.assertEqual(entry['reason'], proof['observation'])

    def test_phase_two_redistribution(self):
        files = {r['asset']:r for r in rows('visual-appendix-repairs/assets.tsv')
                 if r['asset'].startswith('2022-construction-codes/')}
        rights = rows('visual-phase-two/rights.tsv')
        sources = rows('visual-phase-two/provenance.tsv')
        self.assertEqual(len(files), 389)
        for data in (rights,sources):
            self.assertEqual(len(data), len(files))
            self.assertEqual({r['asset']:r['sha256'] for r in data},
                             {k:v['sha256'] for k,v in files.items()})
        holds = {r['subject']:r['id'] for r in rows('internal-exceptions.tsv')
                 if r['subject']!='web plain text'}
        self.assertEqual({r['asset']:r['exception'] for r in rights if r['exception']},holds)
        for r in rights:
            self.assertEqual(r['html_references'], files[r['asset']]['references'])
            self.assertIn('#page=',r['official_page'])
            self.assertTrue(r['basis'] and r['evidence'] and r['category'])
            self.assertIn('pending',r['status'])
            if r['exception']:
                self.assertEqual(r['web'],'Hold source and rights')
            for field in ('ios','offline','exports','sharing','marketing','research'):
                self.assertTrue(r[field].startswith('Hold '), (r['asset'],field))
        self.assertEqual(sum(r['html_references']=='0' for r in rights),33)
        self.assertEqual(sum(r['source_support']=='Local source byte match' for r in sources),209)
