"""LL 141 of 2013 §3 and 2022 DOB Appendix D pp. 23–24."""
from editorial_baseline import LIB, PACK, digest, require

BEFORE = {
    PACK.parent/'chapters/D.html': 'd841a28ce203bfa10a76d6c67acbfc919581eaa1b229447cebd76d98ec82b2fe',
    PACK.parent/'code-sections/building-code/chapters/D.html': '6437a7fe991f0b6a9239d3d6231d99e0cb5338bcf26d9cbee3c94875a42378f6',
    PACK/'sections/6881.json': '80c202324dc507751510cdf2c2801a3058a0a2fadf3df4953da53f858e3c8525',
}
CHAPTERS = [p.relative_to(LIB).as_posix() for p in BEFORE if p.suffix == '.html']


def transpose(path, data, *, back=False):
    quote = bytes([92,34]) if path.suffix == '.json' else b'"'
    ids = (115,114,116) if back else (114,115,116)
    starts = []
    for number in ids:
        marker = b'<div id=' + quote + b'rid-0-0-0-188' + str(number).encode() + quote
        require(data.count(marker)==1, str(path))
        starts.append(data.index(marker))
    a,b,c = starts
    require(a < b < c, str(path))
    result = data[:a] + data[b:c] + data[a:b] + data[c:]
    require(digest(result if back else data)==BEFORE[path], str(path))
    return result
