"""Bounded local extraction. Files are data; macros/HTML/embedded scripts never run.

Default: the short preview (18,000 characters) that chats and citations use;
its output must not change, because saved citations carry its hash.
--full: the whole document for reading page by page and for search.
--speech: what is said in an audio or video file, with times.

Exit code 4 means "this file can never be read as it is"; the reason, one plain
sentence for the user, is then the only output.
"""
import io,re,subprocess,sys,zipfile
from pathlib import Path
LIMIT=2_000_000;PREVIEW=18000;MAX_FILE=200_000_000;MAX_XML=60_000_000;OCR_PAGES=300
class Unreadable(Exception):pass
def local(element):return element.tag.split('}')[-1]
def paragraphs(element):
    return [''.join(e.text or '' for e in p.iter() if local(e)=='t') for p in element.iter() if local(p)=='p']
def order(name):
    digits=''.join(c for c in Path(name).stem if c.isdigit());return int(digits or 0)

def preview(path,suffix):
    from defusedxml import ElementTree
    parts=[]
    if suffix=='.pdf':
        from pypdf import PdfReader
        for page in list(PdfReader(path,strict=False).pages)[:30]:
            parts.append((page.extract_text() or '')[:12000])
            if sum(map(len,parts))>=PREVIEW:break
    elif suffix in ('.docx','.xlsx','.pptx'):
        with zipfile.ZipFile(path) as archive:
            if suffix=='.docx':names=['word/document.xml']
            elif suffix=='.pptx':names=sorted((n for n in archive.namelist() if n.startswith('ppt/slides/slide') and n.endswith('.xml')),key=order)
            else:names=[n for n in archive.namelist() if n=='xl/sharedStrings.xml' or n.startswith('xl/worksheets/sheet') and n.endswith('.xml')][:10]
            shared=[]
            for name in names:
                if archive.getinfo(name).file_size>2000000:continue
                element=ElementTree.fromstring(archive.read(name))
                if suffix=='.docx':parts.extend(paragraphs(element))
                elif suffix=='.pptx':parts.append(f'[Slide {order(name)}]');parts.extend(p for p in paragraphs(element) if p.strip())
                elif name=='xl/sharedStrings.xml':
                    shared=[''.join(e.text or '' for e in item.iter() if local(e)=='t') for item in element if local(item)=='si']
                else:
                    parts.append(name)
                    for row in (e for e in element.iter() if local(e)=='row'):
                        cells=[]
                        for cell in row:
                            if local(cell)!='c':continue
                            value=next((e.text or '' for e in cell if local(e)=='v'),'')
                            if cell.attrib.get('t')=='s':
                                try:value=shared[int(value)]
                                except (ValueError,IndexError):value='[unresolved shared string]'
                            elif cell.attrib.get('t')=='inlineStr':value=''.join(e.text or '' for e in cell.iter() if local(e)=='t')
                            # Cached values only. Never execute spreadsheet formulas.
                            cells.append(cell.attrib.get('r','')+': '+value)
                        parts.append(' | '.join(cells))
                if sum(map(len,parts))>=PREVIEW:break
    return '\n'.join(parts)[:PREVIEW]

# ---- The whole document ----

def pdf_pages(path,numbers):
    from pypdf import PdfReader
    reader=PdfReader(path,strict=False)
    if reader.is_encrypted:reader.decrypt('')
    pages={}
    for number in numbers:
        try:pages[number]=reader.pages[number].extract_text() or ''
        except Exception:pages[number]=''  # One broken page does not lose the document.
    return pages

def pdf(path):
    from pypdf import PdfReader
    from pypdf.errors import PyPdfError
    try:
        reader=PdfReader(path,strict=False)
        if reader.is_encrypted and not reader.decrypt(''):raise Unreadable('This PDF is protected with a password. Send a copy without the password.')
        count=len(reader.pages)
    except Unreadable:raise
    except ImportError:raise Unreadable('This PDF is protected in a way that cannot be opened here. Send a copy without protection.')
    except (PyPdfError,ValueError,KeyError,OSError):raise Unreadable('This PDF is damaged and cannot be opened.')
    if count<80:pages=pdf_pages(path,range(count))
    else:
        # Long documents: three processes, each with its own share of the pages.
        from concurrent.futures import ProcessPoolExecutor
        size=max(20,-(-count//24));shares=[range(at,min(at+size,count)) for at in range(0,count,size)];pages={}
        with ProcessPoolExecutor(3) as pool:
            for part in pool.map(pdf_pages,[path]*len(shares),shares):pages.update(part)
    # A page with (almost) no text is usually a scan: read its picture.
    scanned=[n for n in range(count) if len(pages[n].strip())<20]
    seen=pdf_ocr(path,scanned[:OCR_PAGES]) if scanned else {}
    parts=[]
    for number in range(count):
        text=pages[number].strip();read=seen.get(number,'').strip()
        if len(read)>len(text):text=read
        if text:parts.append(f'[Page {number+1}]\n{text}')
    if len(scanned)>OCR_PAGES and parts:parts.append(f'[{len(scanned)-OCR_PAGES} more scanned pages were not read.]')
    return parts

def pdf_ocr(path,numbers):
    """Text of scanned pages with Windows' own PDF renderer and OCR."""
    script=Path(__file__).with_name('knowledge_ocr.ps1')
    if sys.platform!='win32' or not script.is_file():return {}
    try:
        done=subprocess.run(['powershell.exe','-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',str(script),'-Path',str(path),'-Pages',','.join(str(n) for n in numbers)],
            stdin=subprocess.DEVNULL,capture_output=True,timeout=60+4*len(numbers),creationflags=0x08000000)
    except (OSError,subprocess.TimeoutExpired):return {}
    pages={}
    for piece in done.stdout.decode('utf-8','replace').split('\f')[1:]:
        number,_,text=piece.partition('\n')
        if number.strip().isdigit():pages[int(number)]=text.replace('\r','')
    return pages

def xml(archive,name):
    from defusedxml import ElementTree
    if archive.getinfo(name).file_size>MAX_XML:raise Unreadable('This file is too large to read here.')
    return ElementTree.fromstring(archive.read(name))

def run_text(paragraph):
    out=[]
    def walk(element):
        for e in element:
            tag=local(e)
            if tag in ('Fallback','p','del','instrText'):continue
            if tag=='t':out.append(e.text or '')
            elif tag in ('tab',):out.append('\t')
            elif tag in ('br','cr'):out.append('\n')
            else:walk(e)
    walk(paragraph);return ''.join(out)

def text_boxes(element):
    for e in element:
        if local(e)=='txbxContent':yield e
        elif local(e)!='Fallback':yield from text_boxes(e)

def word_blocks(element,out):
    """Paragraphs and tables in reading order; a table row is one line."""
    for e in element:
        tag=local(e)
        if tag=='p':
            text=run_text(e);style=next((a for s in e.iter() if local(s)=='pStyle' for k,a in s.attrib.items() if k.endswith('val')),'')
            level=re.fullmatch(r'(?:Heading|Balk|Ba\u015fl\u0131k|Title)\s?(\d?)',style)
            if text.strip():out.append(('#'*int(level[1] or 1)+' ' if level else '')+text)
            # Text boxes hang inside a paragraph.
            for box in text_boxes(e):word_blocks(box,out)
        elif tag=='tbl':
            for row in (r for r in e if local(r)=='tr'):
                cells=[]
                for cell in (c for c in row if local(c)=='tc'):
                    inner=[];word_blocks(cell,inner);cells.append(' / '.join(inner))
                if any(cells):out.append(' | '.join(cells))
        elif tag in ('body','sdt','sdtContent','hdr','ftr','footnote','endnote','comment','smartTag','customXml'):word_blocks(e,out)

def docx(archive):
    names=archive.namelist();out=[]
    word_blocks(xml(archive,'word/document.xml'),out)
    for title,pattern in (('Header',r'word/header\d*\.xml'),('Footer',r'word/footer\d*\.xml'),('Footnotes',r'word/footnotes\.xml'),('Endnotes',r'word/endnotes\.xml'),('Comments',r'word/comments\.xml')):
        extra=[]
        for name in sorted((n for n in names if re.fullmatch(pattern,n)),key=order):word_blocks_of_root(xml(archive,name),extra)
        extra=list(dict.fromkeys(extra))
        if extra:out.append(f'[{title}]');out.extend(extra)
    return out
def word_blocks_of_root(root,out):
    for child in root:
        if local(child) in ('footnote','endnote','comment'):word_blocks(child,out)
        else:word_blocks([child],out)

def relations(archive,name):
    folder,_,leaf=name.rpartition('/');rels=f'{folder}/_rels/{leaf}.rels'
    if rels not in archive.namelist():return {}
    import posixpath
    return {r.attrib.get('Id'):(r.attrib.get('Type','').rsplit('/',1)[-1],posixpath.normpath(posixpath.join(folder,r.attrib.get('Target','')) if not r.attrib.get('Target','').startswith('/') else r.attrib['Target'][1:])) for r in xml(archive,rels)}

def slide_text(root):
    out=[]
    def walk(element):
        for e in element:
            tag=local(e)
            if tag=='tr':
                cells=[' / '.join(t for t in (run_text(p) for p in cell.iter() if local(p)=='p') if t.strip()) for cell in e if local(cell)=='tc']
                if any(cells):out.append(' | '.join(cells))
            elif tag=='p':
                text=run_text(e)
                if text.strip():out.append(text)
            elif tag!='Fallback':walk(e)
    walk(root);return out

def pptx(archive):
    names=archive.namelist();slides=[]
    links=relations(archive,'ppt/presentation.xml') if 'ppt/presentation.xml' in names else {}
    if links:
        for e in xml(archive,'ppt/presentation.xml').iter():
            if local(e)=='sldId':
                target=next((links[v][1] for k,v in e.attrib.items() if k.endswith('}id') and v in links),None)
                if target in names:slides.append(target)
    slides=slides or sorted((n for n in names if re.fullmatch(r'ppt/slides/slide\d+\.xml',n)),key=order);out=[]
    for number,name in enumerate(slides,1):
        out.append(f'[Slide {number}]');out.extend(slide_text(xml(archive,name)))
        for kind,target in relations(archive,name).values():
            if kind=='notesSlide' and target in names:
                notes=[t for t in slide_text(xml(archive,target)) if not t.strip().isdigit()]
                if notes:out.append('Speaker notes: '+' '.join(notes))
    return out

def xlsx(archive):
    from datetime import datetime,timedelta
    from defusedxml import ElementTree
    names=archive.namelist();out=[];shared=[];dates=set()
    if 'xl/sharedStrings.xml' in names:
        for item in xml(archive,'xl/sharedStrings.xml'):
            # rPh is the reading aid of Asian text, not part of the value.
            if local(item)=='si':shared.append(''.join(t.text or '' for part in item if local(part)!='rPh' for t in part.iter() if local(t)=='t'))
    if 'xl/styles.xml' in names:
        custom={};styles=xml(archive,'xl/styles.xml')
        for e in styles.iter():
            if local(e)=='numFmt':custom[e.attrib.get('numFmtId')]=re.sub(r'"[^"]*"|\[[^\]]*\]|\\.','',e.attrib.get('formatCode',''))
        for e in styles:
            if local(e)=='cellXfs':
                for index,xf in enumerate(e):
                    code=xf.attrib.get('numFmtId','0')
                    if code.isdigit() and (14<=int(code)<=22 or 45<=int(code)<=47) or re.search('[ymdhs]',custom.get(code,''),re.I):dates.add(str(index))
    start=datetime(1899,12,30);sheets=[]
    if 'xl/workbook.xml' in names:
        links=relations(archive,'xl/workbook.xml')
        for e in xml(archive,'xl/workbook.xml').iter():
            if local(e)=='workbookPr' and e.attrib.get('date1904') in ('1','true'):start=datetime(1904,1,1)
            if local(e)=='sheet':
                target=next((links[v][1] for k,v in e.attrib.items() if k.endswith('}id') and v in links),None)
                if target in names:sheets.append((e.attrib.get('name') or target,target))
    sheets=sheets or [(n,n) for n in sorted((n for n in names if re.fullmatch(r'xl/worksheets/sheet\d+\.xml',n)),key=order)]
    size=0
    for title,name in sheets:
        if 'worksheets/' not in name:continue
        out.append(f'[Sheet: {title}]')
        if archive.getinfo(name).file_size>400_000_000:out.append('[This sheet is too large to read here.]');continue
        with archive.open(name) as stream:
            for _,row in ElementTree.iterparse(stream,events=('end',)):
                if local(row)!='row':continue
                cells=[]
                for cell in row:
                    if local(cell)!='c':continue
                    column=0
                    for c in re.sub(r'\d','',cell.attrib.get('r','')):column=column*26+ord(c)-64
                    while 0<len(cells)+1<column<=200:cells.append('')
                    kind=cell.attrib.get('t');value=next((e.text or '' for e in cell if local(e)=='v'),'')
                    if kind=='s':value=shared[int(value)] if value.isdigit() and int(value)<len(shared) else ''
                    elif kind=='inlineStr':value=''.join(e.text or '' for e in cell.iter() if local(e)=='t')
                    elif kind=='b':value='TRUE' if value=='1' else 'FALSE'
                    elif value and cell.attrib.get('s') in dates:
                        try:
                            when=start+timedelta(seconds=round(float(value)*86400));value=when.strftime('%H:%M') if float(value)<1 else when.strftime('%Y-%m-%d' if when.hour==when.minute==0 else '%Y-%m-%d %H:%M')
                        except (ValueError,OverflowError):pass
                    elif value and kind in (None,'n'):
                        # 0.1+0.2 is stored as 0.30000000000000004.
                        try:value=format(float(value),'.15g') if '.' in value or 'E' in value else value
                        except ValueError:pass
                    cells.append(value.replace('\n',' '))
                if any(cells):line=f'{row.attrib.get("r","")}: '+' | '.join(cells).rstrip(' |');out.append(line);size+=len(line)
                row.clear()
                if size>=LIMIT:break
        if size>=LIMIT:break
    return out

def opendocument(archive):
    out=[]
    def text(e):
        parts=[e.text or '']
        for child in e:
            tag=local(child)
            parts.append(' ' if tag=='s' else '\t' if tag=='tab' else '\n' if tag=='line-break' else '' if tag in ('annotation',) else text(child));parts.append(child.tail or '')
        return ''.join(parts)
    def walk(element):
        for e in element:
            tag=local(e)
            if tag in ('p','h'):
                value=text(e)
                if value.strip():out.append(('# ' if tag=='h' else '')+value)
            elif tag=='table-row':
                cells=[]
                for cell in e:
                    if local(cell) not in ('table-cell','covered-table-cell'):continue
                    repeat=next((int(v) for k,v in cell.attrib.items() if k.endswith('number-columns-repeated') and v.isdigit()),1)
                    value=' / '.join(text(p) for p in cell if local(p) in ('p','h'));cells+=[value]*min(repeat,50 if value else 1)
                if any(cells):out.append(' | '.join(cells).rstrip(' |'))
            else:
                name=next((v for k,v in e.attrib.items() if k.endswith('}name')),None) if tag in ('table','page') else None
                if name:out.append(f'[{name}]')
                walk(e)
    walk(xml(archive,'content.xml'));return out

def html_text(data):
    from html.parser import HTMLParser
    class Reader(HTMLParser):
        hidden=0
        def __init__(self):super().__init__();self.out=[]
        def handle_starttag(self,tag,attrs):
            if tag in ('script','style','noscript','template'):self.hidden+=1
            elif tag in ('p','div','br','li','tr','h1','h2','h3','h4','section','article','table'):self.out.append('\n')
            elif tag in ('td','th'):self.out.append(' | ')
        def handle_endtag(self,tag):
            if tag in ('script','style','noscript','template'):self.hidden=max(0,self.hidden-1)
        def handle_data(self,data):
            if not self.hidden:self.out.append(re.sub(r'\s+',' ',data))
    reader=Reader();reader.feed(decode(data));reader.close()
    return re.sub(r'\n\s*\n+','\n',''.join(reader.out)).strip()

def epub(archive):
    names=archive.namelist();book=next((n for n in names if n.endswith('.opf')),None);pages=[]
    if book:
        import posixpath
        root=xml(archive,book);items={e.attrib.get('id'):posixpath.normpath(posixpath.join(posixpath.dirname(book),e.attrib.get('href',''))) for e in root.iter() if local(e)=='item'}
        pages=[items.get(e.attrib.get('idref')) for e in root.iter() if local(e)=='itemref']
    pages=[p for p in pages if p in names] or sorted(n for n in names if n.endswith(('.xhtml','.html','.htm')))
    return [t for t in (html_text(archive.read(p)) for p in pages) if t]

def rtf(data):
    source=data.decode('latin-1');page=(re.search(r'\\ansicpg(\d+)',source) or [0,'1252'])[1]
    out=[];stack=[];skip=False;after=1;pending=0
    token=re.compile(r"\\([a-z]{1,32})(-?\d{1,10})?[ ]?|\\'([0-9a-f]{2})|\\([^a-z])|([{}])|[\r\n]+|(.)",re.I|re.S)
    hidden={'fonttbl','colortbl','stylesheet','info','pict','object','header','footer','listtable','listoverridetable','generator','themedata','datastore','latentstyles','xmlnstbl','rsidtbl','fldinst'}
    raw=bytearray()
    def flush():
        if raw:
            try:out.append(bytes(raw).decode('cp'+page,'replace'))
            except LookupError:out.append(bytes(raw).decode('cp1252','replace'))
            raw.clear()
    for word,number,code,symbol,brace,char in token.findall(source):
        if brace=='{':stack.append((skip,after))
        elif brace=='}':skip,after=stack.pop() if stack else (False,1)
        elif word:
            pending=0 if word!='u' else pending
            if word in hidden:skip=True
            elif word=='uc':after=int(number or 1)
            elif skip:pass
            elif word=='u':flush();out.append(chr(int(number)%65536));pending=after
            elif word in ('par','line','row','sect','page'):flush();out.append('\n')
            elif word=='tab':flush();out.append('\t')
            elif word=='cell':flush();out.append(' | ')
        elif symbol=='*':skip=True
        elif skip:pass
        elif symbol:flush();out.append({'~':'\u00a0','_':'-'}.get(symbol,symbol if symbol in '\\{}' else ''))
        elif code or char:
            if pending:pending-=1
            else:raw+=bytes([int(code,16)]) if code else char.encode('latin-1')
    flush();return ''.join(out).encode('utf-16','surrogatepass').decode('utf-16','replace').strip()

def email_text(data):
    from email import message_from_bytes,policy
    mail=message_from_bytes(data,policy=policy.default);out=[f'{k}: {mail[k]}' for k in ('From','To','Cc','Date','Subject') if mail[k]]
    body=mail.get_body(('plain','html'))
    if body:
        content=body.get_content();out+=['',html_text(content.encode()) if body.get_content_type()=='text/html' else content.strip()]
    files=[p.get_filename() for p in mail.iter_attachments() if p.get_filename()]
    if files:out+=['','Attached to this email: '+', '.join(files)]
    return out

def decode(data):
    """Text in UTF-8 or UTF-16, else the Turkish Windows encoding older programs save."""
    if data[:2] in (b'\xff\xfe',b'\xfe\xff'):return data.decode('utf-16','replace')
    try:return data.decode('utf-8-sig')
    except UnicodeDecodeError:return data.decode('cp1254','replace')

def zip_text(archive,depth):
    entries=[e for e in archive.infolist() if not e.is_dir() and not e.filename.startswith('__MACOSX/')]
    out=[f'[Archive with {len(entries)} files]'];out+=[f'{e.filename} ({e.file_size:,} bytes)' for e in entries[:1000]]
    if len(entries)>1000:out.append(f'[and {len(entries)-1000} more]')
    size=0;total=0
    for e in entries[:300]:
        suffix=Path(e.filename).suffix.lower();total+=e.file_size
        if e.file_size>50_000_000 or total>300_000_000 or size>=LIMIT:break
        if e.flag_bits&1:out.append('[The files in this archive are protected with a password.]');break
        if suffix=='.zip' or not (suffix in READERS or suffix in ('','.txt','.md','.csv','.json','.log','.html','.xml','.py','.js','.ts','.swift','.css','.yml','.yaml')):continue
        data=archive.read(e)
        try:text='\n'.join(read_data(data,suffix,depth+1)) if suffix in READERS else '' if b'\0' in data[:8000] else decode(data)
        except Exception:continue
        if text.strip():text=text[:300_000];out+=['',f'[File: {e.filename}]',text.strip()];size+=len(text)
    return out

OFFICE={'.docx':docx,'.docm':docx,'.dotx':docx,'.pptx':pptx,'.pptm':pptx,'.ppsx':pptx,'.xlsx':xlsx,'.xlsm':xlsx,'.odt':opendocument,'.ods':opendocument,'.odp':opendocument,'.epub':epub}
READERS={*OFFICE,'.pdf','.rtf','.eml','.zip','.html','.htm'}
def read_data(data,suffix,depth=0):
    if suffix=='.rtf':return [rtf(data)]
    if suffix=='.eml':return email_text(data)
    if suffix in ('.html','.htm'):return [html_text(data)]
    if suffix=='.pdf':
        # Only inside an archive; a PDF of its own is read from its path.
        import os,tempfile
        handle,name=tempfile.mkstemp('.pdf')
        try:
            with os.fdopen(handle,'wb') as file:file.write(data)
            return pdf(name)
        finally:os.unlink(name)
    if data[:8]==b'\xd0\xcf\x11\xe0\xa1\xb1\x1a\xe1':raise Unreadable('This file is protected with a password or saved in an old Office format. Save it again as a normal .docx, .xlsx or .pptx without a password.')
    try:archive=zipfile.ZipFile(io.BytesIO(data))
    except zipfile.BadZipFile:raise Unreadable('This file is damaged and cannot be opened.')
    with archive:
        if suffix=='.zip':return zip_text(archive,depth)
        try:return OFFICE[suffix](archive)
        except (KeyError,zipfile.BadZipFile,SyntaxError):raise Unreadable('This file is damaged and cannot be opened.')

def main():
    path=Path(sys.argv[1]);mode=sys.argv[2] if len(sys.argv)>2 else '';suffix=path.suffix.lower()
    sys.stdout.reconfigure(encoding='utf-8')
    if path.stat().st_size>MAX_FILE:raise ValueError('File exceeds limit')
    if mode=='--speech':
        from media_inspect import transcribe_file
        for line in transcribe_file(path):print(line,flush=True)
    elif mode=='--full':
        try:parts=pdf(str(path)) if suffix=='.pdf' else read_data(path.read_bytes(),suffix)
        except Unreadable as reason:print(reason);sys.exit(4)
        text='\n'.join(parts)
        print(text if len(text)<=LIMIT else text[:LIMIT]+f'\n[The file goes on; only its first {LIMIT:,} characters were kept.]')
    else:print(preview(path,suffix))
if __name__=='__main__':main()
