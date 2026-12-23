"""Regression tests for the two representations of BC 1811.6.3.2.2."""
import json
import unittest
from pathlib import Path
from editorial_baseline import WEB, ROOT, digest
from equations_18 import DETAIL, FORMULA, HTML, IMAGE, OLD, SHA


class Chapter18(unittest.TestCase):
    def test_distinct_graphics(self):
        self.assertEqual(digest(IMAGE.read_bytes()),SHA)
        for path,original in zip(HTML,OLD):
            text=path.read_text()
            self.assertEqual(text.count(IMAGE.name),1)
            self.assertEqual(text.count(original),1)
            for number,name in [('18-4',IMAGE.name),('18-5',original)]:
                preceding=text.split('(Equation '+number+')')[0].rsplit('<img ',1)[1]
                self.assertIn(name,preceding)
            self.assertIn(' = 0.021&#160;',text.split('(Equation 18-3)')[0][-350:])

    def test_offline(self):
        manifest=json.loads((WEB/'manifest.json').read_bytes())
        assets=json.loads((ROOT/'permitext-sync-server/generated/code-asset-manifest.json').read_bytes())
        self.assertEqual(manifest['assetRevision'],assets['assetRevision'])
        self.assertEqual(assets['assets'][IMAGE.name]['sha256'],SHA)
        docs={}
        for part in manifest['parts']:
            if part['kind']!='documents':continue
            for record in json.loads((WEB/Path(part['path']).name).read_bytes()):
                if str(record['id']) in ('4118','31003722'):
                    docs[str(record['id'])]=record['plainText']
        self.assertEqual(set(docs),{'4118','31003722'})
        for text in docs.values():
            self.assertIn('0.021 (Equation 18-3)',text)
            self.assertNotIn('0.21 (Equation 18-3)',text)
        self.assertIn(FORMULA+' (Equation 18-4)',docs['31003722'])
        self.assertIn(FORMULA,json.loads(DETAIL.read_bytes())['officialText'])
