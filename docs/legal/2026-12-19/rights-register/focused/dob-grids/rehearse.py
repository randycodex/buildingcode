"""Apply eligible DOB coordinates in memory and require a byte-identical result."""
import json, csv, hashlib
from extract import require
from verify import HERE, LIB

def run():
    grids={g['ref']:g for g in map(json.loads,(HERE/'structures.jsonl').read_text().splitlines())}
    with (HERE/'comparison.tsv').open() as f:
        results={r['reference']:r['status'] for r in csv.DictReader(f,delimiter='\t')}
    with (HERE.parent/'tables.tsv').open() as f:
        frozen={r['table']:r['table_sha256'] for r in csv.DictReader(f,delimiter='\t')}
    require(len(grids)==len(frozen)==54 and grids.keys()==results.keys(),'coverage')
    tables=[t for t in json.loads((LIB/'bundle.json').read_bytes())['tables'] if t['id'] in frozen]
    require({t['reference'] for t in tables}==grids.keys(),'references')
    fields=('row','column','rowSpan','columnSpan')
    def digest(t):
        return hashlib.sha256(json.dumps(t,sort_keys=True).encode()).hexdigest()
    used=0
    for table in tables:
        ref=table['reference']
        require(digest(table)==frozen[table['id']],ref)
        if results[ref]=='match':
            positions={(c['row'],c['column']):c for c in table['cells']}
            grid=grids[ref]['cells']
            require(len(positions)==len(grid)==len(table['cells']),ref)
            require({tuple(c[:2]) for c in grid}==positions.keys(),ref)
            for box in grid:
                require(len(box)==4,ref)
                positions[tuple(box[:2])].update(zip(fields,box))
            table['rowCount']=max(r+h for r,c,h,w in grid)
            table['columnCount']=max(c+w for r,c,h,w in grid)
            used+=len(grid)
        require(digest(table)==frozen[table['id']],ref)
    print('Rehearsed',used,'cells across',list(results.values()).count('match'),'tables.')
    print('Unchanged baseline:',len(tables),'tables,',sum(len(t['cells']) for t in tables),
          'cells,',sum(len(t['footnotes']) for t in tables),'footnotes.')

if __name__=='__main__':
    run()
