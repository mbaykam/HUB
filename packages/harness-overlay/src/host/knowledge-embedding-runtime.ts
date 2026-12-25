export const knowledgeEmbeddingModel="sentence-transformers/paraphrase-multilingual-MiniLM-L12-v2";
/** Local-only model. Cache identity includes model bytes and text/chunker
 * versions; editable Markdown frontmatter never invalidates original text. */
export const knowledgeEmbeddingScript=String.raw`import os, sys, json, sqlite3, hashlib, re, threading, queue
os.environ['HF_HUB_OFFLINE']='1'
os.environ['HF_HUB_DISABLE_TELEMETRY']='1'
from fastembed import TextEmbedding
import numpy as np
root=sys.argv[1]
model_name='sentence-transformers/paraphrase-multilingual-MiniLM-L12-v2'
cache=sys.argv[2] if len(sys.argv)>2 else os.path.join(root,'models')
signature=hashlib.sha256((model_name+':line-chunks-v5:extractor1').encode())
for directory,dirs,files in os.walk(cache):
 dirs.sort()
 for name in sorted(files):
  if not name.endswith(('.onnx','.json','.txt','.model')):continue
  path=os.path.join(directory,name);signature.update(os.path.relpath(path,cache).replace('\\','/').encode())
  with open(path,'rb') as stream:
   for block in iter(lambda:stream.read(1048576),b''):signature.update(block)
fingerprint=signature.hexdigest()
model=TextEmbedding(model_name=model_name,cache_dir=cache,threads=2,local_files_only=True)
db=sqlite3.connect(os.path.join(root,'embeddings.db'))
db.execute('CREATE TABLE IF NOT EXISTS vectors (id TEXT PRIMARY KEY, hash TEXT, data TEXT)')
print(json.dumps({'ready':True,'fingerprint':fingerprint}),flush=True)
def units(text):return len(text.encode('utf-16-le','surrogatepass'))//2
# Parsed vectors stay in memory: reloading and decoding every stored vector took
# about 0.75 s per search, longer than the search deadline, so answers waited
# for semantic results that then arrived too late to be used.
memo={};cache={}
def loaded(note_id,version,entry):
 m=np.asarray(entry['vectors'],dtype=np.float32);item=(entry['chunks'],m,np.linalg.norm(m,axis=1));cache[note_id]=(version,item);return item
def stored(note_id):
 row=db.execute('SELECT hash,data FROM vectors WHERE id=?',(note_id,)).fetchone()
 return (row[0],json.loads(row[1])) if row else (None,None)
def pieces(n):
 body=n['body'];chunks=[{'id':'title','start':0,'end':0,'kind':'title','text':n['title']}];offset=0;last=0
 for line in re.finditer(r'[^\r\n]+',body):
  offset+=units(body[last:line.start()]);text_line=line.group();position=offset
  for i in range(0,len(text_line),384):
   text=text_line[i:i+480];chunks.append({'id':'body-'+str(position),'start':position,'end':position+units(text),'kind':'body','text':text});position+=units(text_line[i:i+384])
  offset+=units(text_line);last=line.end()
 return chunks
def short(text):return hashlib.sha256(text.encode('utf8','surrogatepass')).hexdigest()[:20]
# Steps of 8 passages. A chat that grew keeps the vectors of its old passages.
def index(n,version):
 chunks=pieces(n);keys=[short(c['text']) for c in chunks];old=stored(n['id'])[1];have={}
 if old:
  for c,v in zip(old['chunks'],old['vectors']):
   if c.get('h'):have[c['h']]=v
 todo=[i for i,k in enumerate(keys) if k not in have]
 for at in range(0,len(todo),8):
  part=todo[at:at+8]
  for i,v in zip(part,model.embed([chunks[i]['text'] or ' ' for i in part])):have[keys[i]]=v.tolist()
  yield
 entry={'chunks':[dict({k:v for k,v in c.items() if k!='text'},h=keys[i]) for i,c in enumerate(chunks)],'vectors':[have[k] for k in keys]}
 db.execute('INSERT OR REPLACE INTO vectors VALUES (?,?,?)',(n['id'],version,json.dumps(entry)));db.commit()
 loaded(n['id'],version,entry)
# Questions are read on their own thread, so indexing can stop for them.
lines=queue.Queue()
def read():
 for line in sys.stdin:lines.put(line)
 lines.put(None)
threading.Thread(target=read,daemon=True).start()
waiting={};step=None;current=None
def work():
 global step,current
 if step is None:
  if not waiting:return False
  current=next(iter(waiting));n,version=waiting.pop(current);step=index(n,version)
 try:next(step)
 except StopIteration:step=None;current=None
 except Exception:step=None;current=None
 return True
while True:
 try:line=lines.get_nowait()
 except queue.Empty:
  if work():continue
  line=lines.get()
 if line is None:break
 r={}
 try:
  r=json.loads(line);notes=r['notes'];total=r.get('total',len(notes));vectors=[];layout=r.get('op')=='layout'
  # Text is sent once per version; ask again for what this process has not seen.
  missing=[n['id'] for n in notes if 'body' not in n and (memo.get(n['id']) or (None,))[0]!=(n.get('hash'),n['title'])]
  if missing:print(json.dumps({'id':r['id'],'missing':missing}),flush=True);continue
  for n in notes:
   key=(n.get('hash'),n['title']);known=memo.get(n['id'])
   if known and known[0]==key and key[0]:version=known[1]
   else:version=hashlib.sha256((n['title']+'\0'+n['body']).encode('utf8','surrogatepass')).hexdigest()+':'+fingerprint;memo[n['id']]=(key,version)
   hit=cache.get(n['id'])
   if hit and hit[0]==version:vectors.append((n['id'],)+hit[1]);continue
   old,entry=stored(n['id'])
   if old==version:vectors.append((n['id'],)+loaded(n['id'],version,entry));continue
   if 'body' not in n:
    # Seen, but its indexing was replaced or failed: have it sent again next time.
    if n['id'] not in waiting and n['id']!=current:memo.pop(n['id'],None)
   elif r.get('op')=='digest':
    for _ in index(n,version):pass
    vectors.append((n['id'],)+cache[n['id']][1]);continue
   else:waiting[n['id']]=(n,version)
   # An older version of a chat still answers while the new one is indexed.
   if not layout and entry and old and old.split(':')[-1]==fingerprint:
    chunks,m,norms=hit[1] if hit else loaded(n['id'],old,entry);vectors.append((n['id'],[{} for _ in chunks],m,norms))
  if r.get('op')=='digest':
   # The whole library in a few numbers, computed here for free: each domain's
   # most typical notes and how tightly they belong together, the nearest
   # domain of every unfiled note, and groups of unfiled notes about the same thing.
   groups=r.get('groups',{});threshold=float(r.get('threshold',0.6));centers={}
   for note_id,chunks,matrix,norms in vectors:
    v=matrix.mean(axis=0);centers[note_id]=v/(np.linalg.norm(v)+1e-9)
   members={}
   for note_id,ids in groups.items():
    if note_id in centers:
     for d in ids:members.setdefault(d,[]).append(note_id)
   domains={};dcenter={}
   for d,ids in members.items():
    m=np.asarray([centers[i] for i in ids]);c=m.mean(axis=0);c=c/(np.linalg.norm(c)+1e-9);dcenter[d]=c
    sims=m@c;order=np.argsort(-sims)
    domains[d]={'typical':[ids[int(k)] for k in order[:5]],'coherence':round(float(sims.mean()),3)}
   loose=[i for i in centers if i not in groups];nearest={}
   for i in loose:
    best=None;score=-1.0
    for d,c in dcenter.items():
     s=float(centers[i]@c)
     if s>score:best=d;score=s
    nearest[i]={'domain':best,'score':round(score,3)}
   clusters=[];left=list(loose)
   while left:
    seed=left.pop(0);group=[seed]
    for j in list(left):
     if float(centers[seed]@centers[j])>=threshold:group.append(j);left.remove(j)
    clusters.append(group)
   print(json.dumps({'id':r['id'],'scores':{'domains':domains,'nearest':nearest,'clusters':clusters}}),flush=True);continue
  if layout:
   centers=[]
   for note_id,chunks,matrix,norms in vectors:
    vector=matrix.mean(axis=0);centers.append(vector/(np.linalg.norm(vector)+1e-9))
   matrix=np.asarray(centers);pairs=[];truncated=False
   if len(vectors)>1:
    # Bounded blocks, thresholded candidates; there is no top-three rule.
    for begin in range(0,len(vectors),64):
     block=matrix[begin:begin+64]@matrix.T
     for local,row in enumerate(block):
      i=begin+local
      for j in np.flatnonzero(row>=.56):
       if j<=i:continue
       pairs.append({'source':vectors[i][0],'target':vectors[int(j)][0],'score':round(float(row[j]),4)})
       if len(pairs)>=6000:truncated=True;break
      if truncated:break
     if truncated:break
   coverage={'indexed':len(vectors),'total':total,'threshold':.56,'complete':len(vectors)==total and not truncated,'fingerprint':fingerprint}
   if truncated:coverage['limitedBy']='edge-budget'
   elif len(notes)<total:coverage['limitedBy']='record-budget'
   elif len(vectors)<len(notes):coverage['limitedBy']='indexing'
   print(json.dumps({'id':r['id'],'scores':pairs,'coverage':coverage}),flush=True);continue
  query=r['query'];queries=[v for v in model.embed([query[i:i+900] for i in range(0,min(len(query),8000),700)] or [' '])]
  scores=[]
  queries=[(np.asarray(q,dtype=np.float32),float(np.linalg.norm(q))) for q in queries]
  for note_id,chunks,matrix,norms in vectors:
   best=-1.;found=0
   for q,qnorm in queries:
    values=matrix@q/(norms*qnorm+1e-9);candidate=int(np.argmax(values))
    if float(values[candidate])>best:best=float(values[candidate]);found=candidate
   chunk={k:v for k,v in chunks[found].items() if k!='h'};scores.append(dict({'id':note_id,'score':best},**({'chunk':chunk} if chunk else {})))
  scores.sort(key=lambda x:(-x['score'],x['id']));print(json.dumps({'id':r['id'],'scores':scores[:r.get('limit',12)]}),flush=True)
 except Exception:
  print(json.dumps({'id':r.get('id'),'error':'embedding-failed'}),flush=True)
`;
