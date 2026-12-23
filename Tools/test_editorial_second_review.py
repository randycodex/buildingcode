import json
import unittest

from editorial_baseline import PACK, original
from editorial_second_review import SECOND, VARIANT, parity, variant


class ReviewSafety(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.staged = json.loads(SECOND.read_bytes())

    def setUp(self):
        self.key = next(iter(self.staged))
        self.section = json.loads(original(PACK / 'sections' / (self.key + '.json')))

        self.doc = {'plainText': self.section['blocks'][0]['plainText']}

    def test_exact_variant(self):
        self.assertEqual(variant(self.doc, self.doc['plainText'], self.section), self.staged[self.key])

    def test_diagnostic_equality_never_authorizes(self):
        altered = self.doc['plainText'] + ' '
        self.assertEqual(parity(altered, self.doc['plainText']), 'whitespace')
        self.assertIsNone(variant(self.doc, altered, self.section))

    def test_extra_markup(self):
        block = self.section['blocks'][0]
        original = block['html']
        for change in ('<img>', '<table>', '<sup>2</sup>', '<span hidden></span>', VARIANT):
            block['html'] = original.replace(VARIANT, VARIANT + change)
            self.assertIsNone(variant(self.doc, self.doc['plainText'], self.section))

    def test_boundary_direction(self):
        self.assertEqual(parity('Text Section BC 2', 'Text'), 'search has following section heading')
        self.assertEqual(parity('Text', 'Text Section BC 2'), 'web has following section heading')

    def test_holds(self):
        for key in ('8900', '9011', '10096', '9497', '11909'):
            self.assertNotIn(key, self.staged)


if __name__ == '__main__':
    unittest.main()
