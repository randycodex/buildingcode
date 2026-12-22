"""Build an iOS-only CodeContent projection. Never edit the authored library."""
import json
import sys
from pathlib import Path
import re
import shutil

from permitext_search_text_pack import CORPUS, check_pack, digest, make_pack

CITY = Path("authored/new-york-city")
EDITION = "2025-specialty-codes"
CHAPTER = "chapters/32000013.html"


def package(source, output):
    if source == output or source in output.parents or output in source.parents:
        raise ValueError("Separate product directory required")
    city = source / CITY
    edition = city / EDITION
    prepared = edition / "prepared"
    index = json.loads((city / "native-reader-index.json").read_bytes())
    entry, = [row for row in index["entries"] if row["relativePath"] == f"{EDITION}/{CHAPTER}"]
    native = prepared / "native-reader-v1/chapters" / (entry["documentID"] + ".json.lzfse")
    html = (edition / CHAPTER).read_bytes()
    if (str(native.relative_to(city)) != entry["documentPath"] or
            digest(native.read_bytes()) != entry["compressedSHA256"] or
            digest(html) != entry["sourceSHA256"] or entry["eligibility"]["state"] != "native"):
        raise ValueError("Unverified ASHRAE document")
    headings = re.findall(r'(<section id="section-(\d+)"><h2>.*?</h2><h3>.*?</h3>)', html.decode(), re.S)
    ids = {int(i) for _, i in headings}
    catalog = json.loads((prepared / "section-map.json").read_bytes())
    if len(headings) != 32 or len(ids) != 32 or ids != {v for k, v in catalog.items() if k.startswith("ECC:ASHRAE:")}:
        raise ValueError("ASHRAE section boundaries changed")

    # Never copy the full document or body-bearing files into the app, even temporarily.
    projected = {native, edition / CHAPTER, prepared / "searchIndex.json"}
    projected.update(prepared / "sections" / f"{i}.json" for i in ids)
    projected.update(prepared / name for name in ("searchText.utf8", "searchTextManifest.json", "searchTextIndex.json"))
    if (output / native.relative_to(source)).exists():
        raise ValueError("Stale offline ASHRAE file in product. Build in a fresh product directory.")
    def skip(folder, names):
        return [name for name in names if Path(folder) / name in projected]
    shutil.copytree(source, output, ignore=skip, dirs_exist_ok=True, copy_function=shutil.copyfile)
    target = output / CITY / EDITION
    dest = target / "prepared"
    hint = "Connect to the internet to read this section in Per Codes."
    (target / CHAPTER).write_text("\n".join(f"{h}<p>{hint}</p></section>" for h, _ in headings))
    titles = {}
    for i in ids:
        path = Path("sections") / f"{i}.json"
        row = json.loads((prepared / path).read_bytes())
        if row["chapterID"] != 32000013 or row["sectionID"] != i:
            raise ValueError(f"Invalid ASHRAE section {i}")
        titles[i] = row["sectionNumber"] + " " + row["title"]
        row.update(officialText="", previewText="", blocks=[])
        (dest / path).write_text(json.dumps(row, ensure_ascii=False))
    search = json.loads((prepared / "searchIndex.json").read_bytes())
    for token, postings in list(search["tokens"].items()):
        kept = [i for i in postings if i not in ids or token.lower() in titles[i].lower()]
        if kept:
            search["tokens"][token] = kept
        else:
            del search["tokens"][token]
    (dest / "searchIndex.json").write_text(json.dumps(search, ensure_ascii=False))
    offsets = json.loads((prepared / "searchTextIndex.json").read_bytes())["sections"]
    data = (prepared / "searchText.utf8").read_bytes()
    texts = {i: titles[int(i)] if int(i) in ids else data[start:start+size].decode()
             for i, (start, size) in offsets.items()}
    for name, payload in make_pack(target, texts).items():
        (dest / name).write_bytes(payload)
    check_pack(target)


if __name__ == "__main__":
    destination = Path(sys.argv[1]).resolve() / "CodeContent"
    if destination.exists():
        raise ValueError("Use a fresh scratch directory")
    package(CORPUS.parents[1].resolve(), destination)
