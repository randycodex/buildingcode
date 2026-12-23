from editorial_baseline import original
import json
import unittest

from editorial_cleanup import PACK, DELTA, apply, classify, digest, PREFIX


class EditorialSafety(unittest.TestCase):
    def setUp(self):
        self.section = json.loads(original(PACK / 'sections/8779.json'))
        self.block = self.section['blocks'][0]
        self.doc = {'plainText': self.block['plainText']}

    def classify(self):
        return classify(self.doc, self.doc['plainText'], self.section)

    def test_exact_removal(self):
        result = self.classify()
        saved = json.loads(DELTA.read_bytes())['8779']
        body, html = apply(self.doc, self.section, result)
        self.assertEqual(body, self.doc['plainText'].split(PREFIX)[0])
        self.assertEqual(result['laws'], ['2009/085', '2024/128'])
        self.assertEqual(digest(body.encode()), saved['cleanText'])
        self.assertEqual(digest(html.encode()), saved['cleanHTML'])
        self.assertNotIn(PREFIX, body)

    def test_markup(self):
        original = self.block['html']
        for tag in ['table', 'img', 'figure', 'svg', 'sup', 'math']:
            with self.subTest(tag=tag):
                self.block['html'] = '<' + tag + '>' + original
                self.assertEqual(self.classify(), 'protected markup')

    def test_unexpected_contents(self):
        for tail in [' Section 4 applies.', ' ' + PREFIX + 'L.L. 2024/128 .',
                     " Editor's note: Correct reference is 101.", ' ²']:
            with self.subTest(tail=tail):
                self.doc['plainText'] = self.block['plainText'] + tail
                self.assertIsInstance(self.classify(), str)

    def test_links(self):
        self.block['html'] = self.block['html'].replace('#JD_L.L.2009/085', '#JD_L.L.2009/086')
        self.assertIsInstance(self.classify(), str)

    def test_drift(self):
        change = self.classify()
        self.block['html'] += 'Changed'
        with self.assertRaises(ValueError):
            apply(self.doc, self.section, change)
        self.assertIsInstance(classify(self.doc, 'Other text', self.section), str)


if __name__ == '__main__':
    unittest.main()
