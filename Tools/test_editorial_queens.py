import csv
import unittest
from editorial_baseline import LIB, REVIEW, digest
from queens_sheets import BEFORE, CHAPTERS, transpose
from appendix_refs import source


class QueensSheets(unittest.TestCase):
    def test_only_complete_records_moved(self):
        for path, old_hash in BEFORE.items():
            current = path.read_bytes()
            old = transpose(path, current, back=True)
            self.assertEqual(digest(old), old_hash)
            self.assertEqual(transpose(path, old), current)
            self.assertLess(current.index(b'rid-0-0-0-188115'), current.index(b'rid-0-0-0-188114'))

    def test_sheet_identity(self):
        with (REVIEW/'visual-phase-two/provenance.tsv').open() as f:
            sheets = {r['asset']:r for r in csv.DictReader(f, delimiter='\t')
                      if r['legislative_evidence']=='Legislative sheet order only'}
        self.assertEqual(len(sheets), 4)
        for path in CHAPTERS:
            html = (LIB/path).read_text()
            for n, bay, anchor in [(20,'Bowery Bay','188115'), (21,'Flushing Bay','188114')]:
                ref, context = source(html,n)
                key, = [k for k in sheets if (LIB/k).stem == (LIB/ref).stem]
                self.assertEqual(context[0], ['0-0-0-'+anchor])
                self.assertEqual(sheets[key]['ordinal'], str(n))
                self.assertIn(bay, sheets[key]['content_review'])
                self.assertEqual(sheets[key]['sha256'], digest((LIB/key).read_bytes()))
