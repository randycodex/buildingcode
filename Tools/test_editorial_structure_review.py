import csv
import io
import unittest
from collections import Counter

from editorial_structure_review import build, REPORT, MAP, EDITION, SPAN, inspect_section, parse_note


class StructureReview(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.results=build()
        cls.rows=list(csv.DictReader(io.StringIO(cls.results[REPORT]),delimiter='\t'))
        cls.notes=list(csv.DictReader(io.StringIO(cls.results[MAP]),delimiter='\t'))

    def test_snapshot(self):
        for path,data in self.results.items():
            self.assertEqual(path.read_bytes(),data.encode())
        self.assertEqual(len({r['Record'] for r in self.rows}),32)
        self.assertEqual(len({r['Source drawer'] for r in self.notes}),41)
        self.assertEqual(Counter(r['Record'] for r in self.notes),
                         {r['Record']:int(r['Note count']) for r in self.rows})

    def test_adjacent_headings(self):
        for k,first,second in [('9969','414','415'),('5165','2503','2504'),('8647','606','607')]:
            row=next(r for r in self.rows if r['Record']==k)
            titles=row['Next headings'].split(' | ')
            self.assertIn(first+': Reserved',titles[0])
            self.assertIn(second+':',titles[1])

    def test_repeated_notes(self):
        for key in ('7663','7690','10033'):
            one,two=[r for r in self.notes if r['Record']==key]
            self.assertEqual(one['Laws to check'],two['Laws to check'])
            self.assertNotEqual(one['Position in chapter'],two['Position in chapter'])

    def test_hold_boundaries(self):
        isolated={r['Record'] for r in self.rows if r['Outcome'].startswith('Isolated')}
        self.assertEqual(len(isolated),11)
        self.assertFalse(isolated.intersection({'881','10050','2839','11266','12718'}))
        self.assertTrue(all(r['Note count']=='1' for r in self.rows if r['Record'] in isolated))

    def test_reject_modified_element(self):
        row=next(r for r in self.rows if r['Record']=='9969')
        from editorial_baseline import original
        _,fragment,_=inspect_section(EDITION/row['Source chapter'],row['Section'],1,original)
        for addition in ['<table>', '<img>', 'Extra text']:
            with self.assertRaises(ValueError):
                parse_note(fragment.replace(SPAN,SPAN+addition))
