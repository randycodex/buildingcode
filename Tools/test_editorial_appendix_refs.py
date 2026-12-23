"""The supported mirror repairs may change paths only, including in repeated K copies."""
import json
import unittest
from collections import Counter
from pathlib import Path

from appendix_refs import MANIFEST, PRE, approved, source
from editorial_baseline import LIB, PACK, digest


class AppendixReferences(unittest.TestCase):
    def test_paths_only(self):
        pins=json.loads((PRE/'sources.json').read_bytes())
        before={}
        counts=Counter()
        for (path,n),row in approved().items():
            html=(LIB/path).read_text()
            src,context=source(html,n)
            target=LIB/row['candidate']
            self.assertEqual(((LIB/path).parent/src).resolve(),target)
            primary=PACK.parent/'code-sections/building-code/chapters'/(Path(path).stem[0]+'.html')
            original,other=source(primary.read_text(),n)
            self.assertEqual(context,other)
            self.assertEqual((primary.parent/original).resolve(),target)
            attr='src="'+src+'"'
            self.assertEqual(html.count(attr),1)
            before[path]=before.get(path,html).replace(attr,'src="'+row['broken']+'"')
            counts[Path(path).stem]+=1
        self.assertEqual(counts,dict(K=4,K1=4,K2=4,K3=4,R=2,S=15))
        for path,html in before.items():
            self.assertEqual(digest(html.encode()),pins[path],path)

    def test_lookup(self):
        items=json.loads(MANIFEST.read_bytes())['items']
        for row in approved().values():
            image=Path(row['candidate'])
            legacy=Path(row['broken'])
            for key in [legacy.stem,legacy.name,legacy.stem+'.png',image.stem,image.name]:
                self.assertEqual(PACK.parent/items[key],LIB/image)
