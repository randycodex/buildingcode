import csv
import io
import unittest
from collections import Counter

from editorial_phase_two import build, REPORT, REVIEW, load, EDITION, FOLDERS, isolate
from editorial_cleanup import PREFIX, SPAN


class PhaseTwo(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        result = build()
        cls.rows = list(csv.DictReader(io.StringIO(result), delimiter='\t'))
        cls.result = result

    def test_frozen_report(self):
        self.assertEqual(self.result.encode(), REPORT.read_bytes())
        self.assertEqual(len(self.rows), 202)
        self.assertFalse({r['Record'] for r in self.rows} & set(load(REVIEW/'editorial-applied.json')))

    def test_holds(self):
        with (REVIEW/'editorial-substantive.tsv').open() as f:
            critical = {r['Record'] for r in csv.DictReader(f, delimiter='\t')}
        self.assertEqual(critical,{r['Record'] for r in self.rows if r['Disposition']=='Substantive hold'})
        self.assertEqual(Counter(r['Disposition'] for r in self.rows)['Technical hold'],50)
        for r in self.rows:
            if r['Disposition'].startswith('Isolated'):
                self.assertEqual((r['Technical tags'],r['Heading match'],r['Note count']),('none','exact','1'))
                self.assertNotIn(r['Record'],{'881','10050','9969','5165','8647','5606'})

    def test_reject_technical_markup_or_invalid_link(self):
        from editorial_baseline import original
        from editorial_chapter_review import parse_chapter
        text, index = parse_chapter(original(EDITION/'code-sections'/FOLDERS['AC']/'chapters/Chapter 2.html').decode())
        start, end = index['§ 28-204.6.11 Tax lien reporting.'][0]
        region = text[start:end]
        from editorial_chapter_review import visible
        body = visible(region.split(SPAN)[0])+' '+PREFIX+'L.L. 2021/126 .'
        self.assertIsNotNone(isolate(region, body, body, '')[1])
        for altered in ['<table>'+region, '<img>'+region, region.replace('#JD_L.L.2021/126','#JD_L.L.2021/127')]:
            self.assertIsNone(isolate(altered, body, body, '')[1])
        self.assertIsNone(isolate(region, body+' Article 205', body, '')[1])
