"""Independent checks for the DOB review, including the native resolver's overlaps."""
import unittest
from editorial_baseline import BASELINE, REVIEW, PACK, WEB, digest
from editorial_phase_one import load
from editorial_cleanup import MARKER
from launch_library import original_notice_text, comparison
from verify_editorial_final import docs, rows
from editorial_official import TITLES, markup


class OfficialReview(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.documents=docs(WEB/'manifest.json')
        cls.records=load(REVIEW/'official-fixes.json')
        blob=(PACK/'searchText.utf8').read_bytes()
        cls.native={k:blob[a:a+n].decode() for k,(a,n) in load(PACK/'searchTextIndex.json')['sections'].items()}

    def test_scope(self):
        before={r['Record'] for r in rows('editorial-open-final.tsv')}
        report=rows('official-comparison.tsv')
        held={r['Record'] for r in rows('official-holds.tsv')}
        self.assertEqual(len(report),39)
        self.assertEqual({r['Record'] for r in report},before)
        self.assertEqual(held,before-self.records.keys())
        self.assertEqual({r['Record'] for r in report if r['Decision']=='Updated'},set(self.records))
        self.assertEqual(len(held),13)
        self.assertEqual(sum(len(r['notes']) for r in self.records.values()),40)
        for k in self.records:
            self.assertNotRegex(self.documents[k]['plainText'],MARKER)
            self.assertNotRegex(self.native[k],MARKER)
        for k in ('112','5605'):
            self.assertNotRegex(self.native[k],MARKER)

    def test_current_register(self):
        register=rows('editorial-reconciled-register.tsv')
        baseline=load(BASELINE)['web']
        self.assertEqual(len(register),1130)
        self.assertEqual({r['Record'] for r in register},set(baseline))
        for r in register:
            k=r['Record']
            self.assertEqual(baseline[k],r['Original web SHA256'])
            body=self.documents[k]['plainText']
            actual=digest(original_notice_text(k,body).encode())
            if k in comparison()['webText']:
                self.assertEqual(comparison()['webText'][k], [actual,digest(body.encode())])
            self.assertEqual(actual,r['Current web SHA256'],k)
            self.assertEqual(actual==baseline[k],r['Outcome']=='Hold',k)

    def test_published_words(self):
        for k,values in {
            '9497':['between 6 to 12 years','in the eighth year','exterior wall or appurtenances','October 1, 2026'],
            '1877':['at levels above 15 pounds'],
            '10':['apply to all matters'],
            '3166':['area limitations of Chapter 5‡','or 40 feet'],
            '4151':['Table 1810.2.13.‡'],
            '2261':['186.9 mm'],
            '5044':['3.2 mm'],
            '11914':['two-family or assisted-use'],
            '7843':['Groups I and I','Groups I and II'],
            '10171':['27-2093.1','Article 506'],
        }.items():
            for phrase in values:
                for body in (self.native[k],self.documents[k]['plainText']):
                    self.assertIn(phrase,body,k)

    def test_titles(self):
        for k,title in TITLES.items():
            self.assertEqual(self.documents[k]['title'],title)
        self.assertEqual(self.documents['3930']['sectionNumber'],'1803.3')
        for k in ['9731','5606']:
            self.assertEqual(self.documents[k]['plainText'],'')
            self.assertTrue(self.native[k].strip())
        self.assertEqual(self.documents['5607']['sectionNumber'],'3105.1')

    def test_deny_unreviewed_note(self):
        with self.assertRaises(ValueError):
            markup('10',"""<div class="EdNoteSm">Editor's note: new words</div>""",self.records['10'])
