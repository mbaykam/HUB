"""Bounded local extraction. Files are data; macros/HTML/embedded scripts never run.

Default: the short preview (18,000 characters) that chats and citations use;
its output must not change, because saved citations carry its hash.
--full: the whole document for reading page by page and for search.
--speech: what is said in an audio or video file, with times.
"""
import sys,zipfile
from pathlib import Path
path=Path(sys.argv[1]);mode=sys.argv[2] if len(sys.argv)>2 else '';full=mode=='--full'
LIMIT=2_000_000 if full else 18000;parts=[];suffix=path.suffix.lower()
sys.stdout.reconfigure(encoding='utf-8')
if path.stat().st_size>25000000:raise ValueError('File exceeds limit')
if mode=='--speech':
    from media_inspect import _speech,_clock,TRANSCRIBE_SECONDS
    try:cues,note,language=_speech(path.read_bytes(),TRANSCRIBE_SECONDS,'best')
    except (FileNotFoundError,ValueError,RuntimeError):cues,note,language=_speech(path.read_bytes(),TRANSCRIBE_SECONDS)
    print(f'[{note}{", language "+language if language else ""}]')
    for start,text in cues:print(f'[{_clock(start)}] {text}')
    sys.exit(0)
from defusedxml import ElementTree
def local(element):return element.tag.split('}')[-1]
def paragraphs(element):
    return [''.join(e.text or '' for e in p.iter() if local(e)=='t') for p in element.iter() if local(p)=='p']
def order(name):
    digits=''.join(c for c in Path(name).stem if c.isdigit());return int(digits or 0)
if suffix=='.pdf':
    from pypdf import PdfReader
    reader=PdfReader(path,strict=False)
    for number,page in enumerate(reader.pages if full else list(reader.pages)[:30],1):
        text=page.extract_text() or ''
        if full:
            if text.strip():parts.append(f'[Page {number}]\n{text}')
        else:parts.append(text[:12000])
        if sum(map(len,parts))>=LIMIT:break
elif suffix in ('.docx','.xlsx','.pptx'):
    with zipfile.ZipFile(path) as archive:
        if suffix=='.docx':names=['word/document.xml']
        elif suffix=='.pptx':names=sorted((n for n in archive.namelist() if n.startswith('ppt/slides/slide') and n.endswith('.xml')),key=order)
        else:
            names=[n for n in archive.namelist() if n=='xl/sharedStrings.xml' or n.startswith('xl/worksheets/sheet') and n.endswith('.xml')]
            names=sorted(names,key=lambda n:(n!='xl/sharedStrings.xml',order(n))) if full else names[:10]
        for name in names:
            if archive.getinfo(name).file_size>(40000000 if full else 2000000):continue
            element=ElementTree.fromstring(archive.read(name))
            if suffix=='.docx':parts.extend(paragraphs(element))
            elif suffix=='.pptx':parts.append(f'[Slide {order(name)}]');parts.extend(p for p in paragraphs(element) if p.strip())
            elif name=='xl/sharedStrings.xml':
                shared=[''.join(e.text or '' for e in item.iter() if local(e)=='t') for item in element if local(item)=='si']
            else:
                parts.append(name);size=0
                for row in (e for e in element.iter() if local(e)=='row'):
                    cells=[]
                    for cell in row:
                        if local(cell)!='c':continue
                        value=next((e.text or '' for e in cell if local(e)=='v'),'')
                        if cell.attrib.get('t')=='s':
                            try:value=shared[int(value)]
                            except (ValueError,IndexError,NameError):value='[unresolved shared string]'
                        elif cell.attrib.get('t')=='inlineStr':value=''.join(e.text or '' for e in cell.iter() if local(e)=='t')
                        # Cached values only. Never execute spreadsheet formulas.
                        cells.append(cell.attrib.get('r','')+': '+value)
                    parts.append(' | '.join(cells));size+=len(parts[-1])
                    if full and size>=LIMIT:break
            if sum(map(len,parts))>=LIMIT:break
print('\n'.join(parts)[:LIMIT])
