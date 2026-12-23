import csv
import io
import unittest

from editorial_technical_review import REPORT, EDITION, SPAN, build, probe, locate, load, WEB


class TechnicalReview(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.outputs=build()
        cls.rows=list(csv.DictReader(io.StringIO(cls.outputs[REPORT]),delimiter='\t'))
        row=next(r for r in cls.rows if r['Record']=='8938')
        doc=next(d for part in load(WEB/'manifest.json')['parts'] if part['kind']=='documents'
                 for d in load(WEB/part['path'].split('/')[-1]) if str(d['id'])=='8938')
        from editorial_baseline import original
        from editorial_chapter_review import parse_chapter
        cls.fragment=locate(EDITION/row['Chapter'],doc,lambda p:parse_chapter(original(p).decode()))[1]

    def test_inventory(self):
        self.assertEqual(len(self.rows),50)
        self.assertEqual(sum(int(r['Image tags']) for r in self.rows),17)
        self.assertEqual(sum(int(r['Table tags']) for r in self.rows),224)
        for r in self.rows:
            if int(r['Image tags']) or r['Search vs web'] not in ('exact','whitespace'):
                self.assertEqual(r['Review outcome'],'Hold')
        for path,data in self.outputs.items():
            self.assertEqual(path.read_bytes(),data.encode())

    def test_note_outside_tables(self):
        proof,element,left=probe(self.fragment)
        self.assertIn('<table',left.lower())
        self.assertNotIn('<table',element.lower())
        self.assertEqual(proof[1],['2021/126','2023/077'])

    def test_rejects_ambiguous_markup(self):
        for tag in ['table','td','figure','caption','sup','sub']:
            with self.subTest(tag=tag), self.assertRaises(ValueError):
                probe(self.fragment.replace(SPAN,'<'+tag+'>'+SPAN))

    def test_rejects_new_content_inside_note(self):
        for text in ('<img src="figure.png">','<sup>1</sup>',' Additional requirement.'):
            with self.subTest(text=text), self.assertRaises(ValueError):
                probe(self.fragment.replace(SPAN,SPAN+text))

    def test_rejects_mismatched_link(self):
        with self.assertRaises(ValueError):
            probe(self.fragment.replace('#JD_L.L.2021/126','#JD_L.L.2021/127'))
