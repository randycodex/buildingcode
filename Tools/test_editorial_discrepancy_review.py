import csv
import io
import unittest

from editorial_discrepancy_review import REVIEW, build, differences


class DiscrepancyReview(unittest.TestCase):
    def test_frozen_review(self):
        result=build()
        self.assertEqual(result.encode(),(REVIEW/'text-hierarchy-review.tsv').read_bytes())
        records=list(csv.DictReader(io.StringIO(result),delimiter='\t'))
        self.assertEqual(len(records),12)
        self.assertEqual({r['Record'] for r in records if r['Outcome']!='Hold'},
                         {'178','4981','7825','7826','10795'})
        for r in records:
            if int(r['Draft subheadings']) or '&#' in r['Web to native search']:
                self.assertEqual(r['Outcome'],'Hold')

    def test_reject_numeric_or_symbol_drift(self):
        for a,b in [('0.7','0.2'),('×','+'),('Σ','&#215;'),('22 lux','23 lux'),('18°F','18°C')]:
            with self.assertRaises(ValueError):
                differences(a,b)

    def test_entities_are_reported(self):
        self.assertIn('&#215;',differences('A × B','A &#215; B'))
        self.assertIn('&#931;',differences('Σ','&#931;'))
