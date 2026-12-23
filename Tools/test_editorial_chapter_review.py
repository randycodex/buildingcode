import csv
import json
import unittest

from editorial_baseline import REVIEW, BASELINE, PACK, original, digest
from editorial_chapter_review import DELTA, ROOT, parse_chapter, inspect, norm, verify_ranges
from editorial_cleanup import SPAN


class ChapterSafety(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.docs = json.loads(BASELINE.read_bytes())['web']
        cls.staged = json.loads(DELTA.read_bytes())['records']

    def setUp(self):
        a, n = json.loads(original(PACK/'searchTextIndex.json'))['sections']['10143']
        body = ' '.join(original(PACK/'searchText.utf8')[a:a+n].decode().split())
        self.assertEqual(digest(body.encode()), self.docs['10143'])
        self.doc = dict(plainText=body, title='§ 28-504.1.2.2 Contents of plan.')
        name, self.change = next(iter(self.staged['10143']['ranges'].items()))
        self.text, self.index = parse_chapter(original(ROOT/name).decode())

    def check_hold(self, text, index):
        self.assertIsNone(inspect(text, index, self.doc, self.doc['plainText'])[1])

    def test_heading_collision(self):
        title = norm(self.doc['title'])
        self.check_hold(self.text, {title:self.index[title]*2})

    def test_technical_markup(self):
        offset = self.change['start']
        for tag in ('<img>', '<figure>', '<table>', '<sup>', '<svg>'):
            self.check_hold(self.text[:offset]+tag+self.text[offset:], self.index)

    def test_citation(self):
        start = self.change['start']
        note = self.text[start:start+self.change['length']]
        self.assertTrue(note.startswith(SPAN))
        self.assertIn('#JD_L.L.2021/126', note)
        self.check_hold(self.text[:start]+self.text[start:].replace('#JD_L.L.2021/126',
                                                                   '#JD_L.L.2021/127', 1), self.index)

    def test_overlap_and_drift(self):
        for changes in ([self.change]*2, [dict(self.change, start=self.change['start']+1)]):
            with self.assertRaises(ValueError):
                verify_ranges(self.text, changes)

    def test_complete_partition(self):
        groups = [set(self.staged)]
        for name in ('editorial-candidate.json', 'editorial-second-candidate.json'):
            groups.append(set(json.loads((REVIEW/name).read_bytes())))
        with (REVIEW/'editorial-remaining.tsv').open() as f:
            remaining = [r['Record'] for r in csv.DictReader(f, delimiter='\t')]
        with (REVIEW/'editorial-substantive.tsv').open() as f:
            self.assertTrue(all(r['Record'] in remaining for r in csv.DictReader(f, delimiter='\t')))
        self.assertEqual(set.union(*groups, set(remaining)), set(self.docs))
        self.assertEqual(sum(map(len, groups))+len(remaining), 1130)
