"""Apply the reviewed December delta without allocating IDs by document position."""
import json, html, re
from pathlib import Path

root = Path(__file__).resolve().parents[1]
content = root / "NYC CC APP/permitext/Resources/CodeContent"
edition = content / "authored/new-york-city/2026-enacted-administrative-code"
pack = edition / "prepared"
def read(path):
    return json.loads(path.read_bytes())
def write(path, obj):
    pretty = path.name in ("source-manifest.json","bundle.json","manifest.json","section-map.json","chapterCatalog.json")
    data = json.dumps(obj, ensure_ascii=False, indent=2 if pretty else None,
                      separators=None if pretty else (",",":")) + "\n"
    path.write_text(data)

entries = read(content / "nyc-supplement.json")
catalog = read(pack/"sectionCatalog.json")
rows = catalog["sections"]
before = {s["id"]:(s["chapterID"],s["sectionNumber"]) for s in rows}
assert len(before)==len(rows)==5299 and max(before)==31005298
compact = read(pack/"chapterCatalog.json")
mapping = read(pack/"section-map.json")
index = read(pack/"searchIndex.json")
manifest = read(pack/"manifest.json")
source = read(edition/"source-manifest.json")
bundle = read(edition/"bundle.json")
sha = "b965a08ce4a7e446c193f9baff4339fad00ebcaabc4a1fc0eeb638ed284a4abe"
label = "NYC Enacted Administrative Code — December 12, 2026 amendments"
manifest["codeVersion"] = source["codeVersion"] = bundle["codes"][0]["name"] = label
source["reviewedAmendments"] = dict(archiveSHA256=sha, through="2026-12-12", sections={})
chapters = {}
pages = {}
changes = {}
for e in entries[:13]:
    if e["section"].startswith("BC "):
        continue
    new = e["section"]=="26-2703"
    anchor = max(e["ids"])
    i = 31005299 if new else anchor
    row, = [r for r in rows if r["id"]==anchor]
    c = row["chapterID"]
    chapter = chapters.setdefault(c,read(pack/f"chapters/{c}.json"))
    page = pages.setdefault(c,(edition/f"chapters/{c}.html").read_text())
    group, = [g for g in chapter["groups"] if any(s["id"]==anchor for s in g["sections"])]
    summary, = [s for s in group["sections"] if s["id"]==anchor]
    cg, = [g for k,groups in compact["chapters"] if k==c for g in groups if g[0]==group["id"]]
    small, = [s for s in cg[5] if s[0]==anchor]
    doc = read(pack/f"sections/{anchor}.json")
    block, = doc["blocks"]
    assert doc["sectionID"]==anchor and "<table" not in block["html"] and "<img" not in block["html"]
    if new:
        assert c==30000045 and group["sections"][-1]["id"]==31000832 and "T26:27:26-2703" not in mapping
        row = dict(row,id=i,sectionNumber=e["section"])
        rows.insert(next(n for n,r in enumerate(rows) if r["id"]==31000832)+1,row)
        summary = dict(summary,id=i,sectionNumber=e["section"])
        group["sections"].append(summary)
        small = [i,e["section"],"",small[3]]
        cg[5].append(small)
        mapping["T26:27:26-2703"]=i
        doc.update(sectionID=i,sectionNumber=e["section"])
        block["id"]=f"enacted-{i}-block-001"
        m, = [x for x in manifest["chapters"] if x["chapterID"]==c]
        for key in ("sectionCount","preparedSectionCount","blockCount"): m[key]+=1
        next(x for x in source["codeSections"] if x["prefix"]=="T26")["sectionCount"]+=1
    assert doc["sectionNumber"]==row["sectionNumber"]==e["section"]
    title,*paras=e["paragraphs"]
    body="\n\n".join(paras)
    markup="\n".join("<p>"+html.escape(p)+"</p>" for p in paras)
    section=f'<section id="section-{i}"><h3>{e["section"]} {html.escape(title)}</h3>{markup}</section>'
    if new:
        end=page.index("</section>",page.index('id="section-31000832"'))+10
        pages[c]=page[:end]+"\n"+section+page[end:]
    else:
        assert "Amendment ·" in doc["officialText"]
        pages[c],count=re.subn(f'<section id="section-{i}">.*?</section>',lambda _:section,page,flags=re.S)
        assert count==1
    row["title"]=summary["title"]=small[2]=title
    doc.update(title=title,officialText=body,previewText=body[:500])
    block.update(html=markup,plainText=body)
    doc["enactedTextSource"].update(sourceURL=e["url"],archiveSHA256=sha,statedCurrency=e["date"])
    source["reviewedAmendments"]["sections"][str(i)]=dict(section=e["section"],citation=e["date"],sourceURL=e["url"])
    changes[i]=doc
    ch=next(x for x in bundle["chapters"] if x["id"]==c)
    terms=set(re.findall(r"[a-z0-9]+(?:[.-][a-z0-9]+)*"," ".join([row["codePrefix"],ch["title"],row["headerLine"] or "",e["section"],title,body]).lower()))
    for token,posting in index["tokens"].items():
        if i in posting: posting.remove(i)
    for token in terms:
        posting=index["tokens"].setdefault(token,[])
        posting.append(i)
        posting.sort()
assert len(changes)==12 and all(before[r["id"]]==(r["chapterID"],r["sectionNumber"]) for r in rows if r["id"] in before)
index["tokens"]={k:v for k,v in sorted(index["tokens"].items()) if v}
for i,d in changes.items(): write(pack/f"sections/{i}.json",d)
for c,d in chapters.items():
    write(pack/f"chapters/{c}.json",d)
    (edition/f"chapters/{c}.html").write_text(pages[c])
for name,d in [("sectionCatalog",catalog),("chapterCatalog",compact),("section-map",mapping),("searchIndex",index),("manifest",manifest)]:
    write(pack/(name+".json"),d)
write(edition/"source-manifest.json",source)
write(edition/"bundle.json",bundle)
