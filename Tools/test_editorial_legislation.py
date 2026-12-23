import csv
import unittest

from editorial_baseline import REVIEW, PACK, digest
from editorial_legislative_cleanup import revise
from editorial_phase_one import load, originals, reconstruct
from editorial_cleanup import PREFIX
from launch_library import previous_digest


class LegislativeCleanup(unittest.TestCase):
    def test_reference_coverage(self):
        decisions = load(REVIEW/'editorial-legislation.json')
        with (REVIEW/'editorial-phase-two.tsv').open() as f:
            reviewed = {r['Record'] for r in csv.DictReader(f, delimiter='\t')
                        if r['Disposition']=='Isolated for later review'}
        self.assertEqual(set(decisions),reviewed)
        self.assertEqual(len(reviewed),85)
        self.assertEqual({k for k,v in decisions.items() if v['decision']=='hold'}, {'10','10171'})
        with (REVIEW/'editorial-legislation.tsv').open() as f:
            evidence = list(csv.DictReader(f,delimiter='\t'))
        self.assertEqual(len(evidence),93)
        self.assertEqual({(r['Record'],r['Cited law']) for r in evidence},
                         {(k,law) for k,v in decisions.items() for law in v['laws']})
        for row in evidence:
            source = decisions[row['Record']]['sources'][row['Cited law']]
            self.assertEqual(source['source'],row['Source page'])
            self.assertEqual(source['application'],row['Commencement clause'])

    def test_preserved_remainders(self):
        proc,get=originals()
        try:
            initial,texts,web=reconstruct(get)
            before=texts.copy()
            out=revise(get,initial,texts,web)
            decisions=load(REVIEW/'editorial-legislation.json')
            approved={k for k,r in decisions.items() if r['decision']=='verified'}
            self.assertEqual({k for k in before if before[k]!=texts[k]},approved)
            for k in approved:
                left,rest=before[k].split(PREFIX)
                self.assertTrue(texts[k].startswith(left.rstrip()), k)
                self.assertNotIn(PREFIX,texts[k])
                for heading in ('Article ', 'Section BC ', 'Section PC ', 'Section MC '):
                    if heading in rest:
                        self.assertTrue(texts[k].endswith(heading+rest.split(heading,1)[1]), k)
            self.assertEqual(len(web),1011)
            initial.update(out)
            prior=texts.copy()
            technical=revise(get,initial,texts,web,technical=True)
            reviewed=load(REVIEW/'technical-legislation.json')
            self.assertEqual({k for k in prior if prior[k]!=texts[k]},set(reviewed))
            self.assertEqual(len(web),1035)
            for key in reviewed:
                self.assertEqual(texts[key], prior[key].split(PREFIX)[0].rstrip())
            with (REVIEW/'editorial-open-after-technical.tsv').open() as f:
                pending=[r['Record'] for r in csv.DictReader(f,delimiter='\t')]
            self.assertEqual(len(pending),95)
            self.assertEqual(set(pending),set(load(REVIEW/'editorial-baseline.json')['web'])-set(web))
            import re
            def tables(data):
                return re.findall(rb'<table\b.*?</table\s*>',data,re.S|re.I)
            for p,content in technical.items():
                if p.suffix=='.html' or p.parent.name=='sections':
                    original=initial[p] if p in initial else get(p)
                    self.assertEqual(tables(original),tables(content),str(p))
            from editorial_structural_cleanup import structural,decisions
            initial.update(technical)
            before=texts.copy()
            final=structural(get,initial,texts,web)
            self.assertEqual({k for k in texts if before[k]!=texts[k]},set(decisions()))
            self.assertEqual(len(web),1055)
            with (REVIEW/'editorial-open-after-structure.tsv').open() as f:
                pending=[r['Record'] for r in csv.DictReader(f,delimiter='\t')]
            self.assertEqual(len(pending),75)
            self.assertEqual(set(pending),set(load(REVIEW/'editorial-baseline.json')['web'])-set(web))
            from editorial_punctuation import revise_punctuation, approvals, historical_web
            initial.update(final)
            previous=texts.copy()
            punctuation=revise_punctuation(get,initial,texts,web)
            self.assertEqual({k for k in texts if previous[k]!=texts[k]},set(approvals()))
            for k,record in approvals().items():
                original_web=historical_web(k,previous[k],record)
                for old,new in [(original_web,web[k]),(previous[k],texts[k])]:
                    self.assertNotIn(PREFIX,new)
                    self.assertTrue(new.startswith(old.partition(PREFIX)[0].rstrip()))
                    self.assertEqual(old.count('–'),new.count('–'))
                    self.assertEqual(old.count("'"),new.count("'")+1)
                    if k in ('7825','7826'):
                        self.assertEqual(old.split('Section BC Q10')[-1],new.split('Section BC Q10')[-1])
            self.assertEqual(len(web),1060)
            with (REVIEW/'editorial-open-after-punctuation.tsv').open() as f:
                remaining=[r['Record'] for r in csv.DictReader(f,delimiter='\t')]
            self.assertEqual(len(remaining),70)
            self.assertEqual(set(remaining),set(load(REVIEW/'editorial-baseline.json')['web'])-set(web))
            from editorial_punctuation import seven
            initial.update(punctuation)
            prior=texts.copy()
            initial.update(revise_punctuation(get,initial,texts,web,hierarchy=True))
            self.assertEqual({k for k in prior if prior[k]!=texts[k]},set(seven()))
            for k,record in seven().items():
                for old,new in [(historical_web(k,prior[k],record),web[k]),(prior[k],texts[k])]:
                    head,note=old.split(PREFIX)
                    suffix=note.split(' .',1)[1]
                    self.assertEqual(new,head.rstrip()+suffix)
            with (REVIEW/'editorial-open-after-seven.tsv').open() as f:
                held=[r['Record'] for r in csv.DictReader(f,delimiter='\t')]
            self.assertEqual(len(held),63)
            self.assertEqual(set(held),set(remaining)-set(seven()))
            self.assertEqual(len(web),1067)
            from editorial_final_technical import revise_final
            old=texts.copy()
            changed=revise_final(get,initial,texts,web)
            final=set(load(REVIEW/'final-technical.json'))
            self.assertEqual({k for k in texts if old[k]!=texts[k]},final|{'11691'})
            self.assertEqual(texts['11691'],old['11691'].partition(PREFIX)[0].rstrip())
            self.assertEqual(len(web),1091)
            self.assertEqual(len(set(held)-final),39)
            for p,data in changed.items():
                if p.suffix=='.html' or p.parent.name=='sections':
                    raw=initial[p] if p in initial else get(p)
                    self.assertEqual(tables(raw),tables(data),str(p))
                    pattern=rb'<(?:img\b[^>]*>|(?:figure|svg|picture)\b.*?</(?:figure|svg|picture)\s*>)'
                    self.assertEqual(re.findall(pattern,raw,re.S|re.I),re.findall(pattern,data,re.S|re.I),str(p))
            initial.update(changed)
            from editorial_official import apply_official
            earlier=texts.copy()
            official=apply_official(get,initial,texts,web)
            keys=set(load(REVIEW/'official-fixes.json'))
            self.assertEqual({k for k in texts if earlier[k]!=texts[k]},keys|{'112','5605'})
            self.assertEqual(len(keys),26)
            self.assertEqual(len(web),1117)
            for p,data in official.items():
                if p.suffix=='.html' or p.parent.name=='sections':
                    raw=initial[p] if p in initial else get(p)
                    self.assertEqual(tables(raw),tables(data),str(p))
                    self.assertEqual(re.findall(pattern,raw,re.S|re.I),re.findall(pattern,data,re.S|re.I),str(p))
            initial.update(official)
            from editorial_reconcile import reconcile
            initial.update(reconcile(get,initial,texts,web))
            self.assertEqual(len(web),1128)
            for path,content in initial.items():
                self.assertEqual(previous_digest(path),digest(content),str(path))
            for key in decisions():
                self.assertNotIn(PREFIX,texts[key])
                self.assertNotIn(PREFIX,web[key])
                for heading in ('Article 314: Reserved','Article 414: Reserved','Section BC 2503: Reserved',
                                'Section FGC 606: Reserved','SECTION 6.12','SECTION 10.1'):
                    self.assertEqual(before[key].count(heading),texts[key].count(heading))
        finally:
            proc.stdin.close()
            proc.wait()
            proc.stdout.close()
