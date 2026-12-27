"""Read local title metadata for an exact set of session UUIDs."""
import json,os,stat,re,sqlite3,datetime,contextlib
from monitor import pattern

def identity(row):
    path=row['path']
    if not re.fullmatch(pattern,path):raise ValueError()
    return path[-42:-6]

def valid(name):
    return name if isinstance(name,str) and name.strip() and '\x00' not in name else ''

def regular(file):
    try:
        st=file.lstat()
        return stat.S_ISREG(st.st_mode) and st.st_uid==os.getuid() and st.st_nlink==1
    except OSError:return False

def index_names(file,ids):
    result={}
    if not regular(file):return result
    wanted=re.compile(rb"[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}")
    with os.fdopen(os.open(file,os.O_RDONLY|os.O_NOFOLLOW),'rb') as f:
        for line in f:
            if not wanted.search(line):continue
            try:
                d=json.loads(line)
                key=d['id']
                if key not in ids:continue
                ts=datetime.datetime.fromisoformat(d['updated_at'].replace('Z','+00:00'))
                if ts.tzinfo is None:continue
                ms=int(ts.timestamp()*1000)
                if key not in result or ms>=result[key][0]:
                    result[key]=(ms,valid(d['thread_name']))
            except (TypeError,KeyError,ValueError,AttributeError,OverflowError):continue
    return result

def database_names(file,ids):
    if not regular(file):return {}
    wal,shm=[file.with_name(file.name+s) for s in ('-wal','-shm')]
    if any(f.is_symlink() or (f.exists() and not regular(f)) for f in (wal,shm)):return {}
    # Include committed WAL changes, never wait for a writer or create sidecars.
    if wal.exists() and not shm.exists():raise sqlite3.OperationalError()
    flags='mode=ro' if wal.exists() else 'mode=ro&immutable=1'
    with contextlib.closing(sqlite3.connect(file.as_uri()+'?'+flags,uri=True,timeout=0)) as conn:
        conn.execute('PRAGMA query_only=ON')
        columns={c[1] for c in conn.execute('PRAGMA table_info(threads)')}
        if not {'id','title'}<=columns:return {}
        name='name' if 'name' in columns else 'NULL'
        stamp='updated_at_ms' if 'updated_at_ms' in columns else 'updated_at*1000' if 'updated_at' in columns else 'NULL'
        sql='SELECT id,'+name+',title,'+stamp+' FROM threads WHERE id IN ('+','.join('?'*len(ids))+')'
        return {key:(valid(n),valid(t),ts) for key,n,t,ts in conn.execute(sql,list(ids))}

class Titles:
    def __init__(self,home):
        self.root=home/'.codex'
        self.last={}

    def resolve(self,ids):
        if not ids or self.root.is_symlink():return {}
        try:idx=index_names(self.root/'session_index.jsonl',ids)
        except OSError:idx={}
        try:
            db={}
            ordered=list(ids)
            for i in range(0,len(ordered),500):db.update(database_names(self.root/'state_5.sqlite',ordered[i:i+500]))
        except (sqlite3.Error,OSError):
            return {key:self.last.get(key) or idx.get(key,(0,''))[1] for key in ids}
        found={}
        for key in ids:
            explicit,title,dbtime=db.get(key,('','',None))
            itime,indexed=idx.get(key,(0,''))
            # Explicit desktop name is authoritative. General activity time
            # alone cannot override it with a different legacy title.
            if explicit:found[key]=explicit
            elif indexed and (not title or not dbtime or itime>=dbtime):found[key]=indexed
            elif title:found[key]=title
        self.last=found
        return found

    def decorate(self,rows,language="en"):
        prefix="对话 · " if language=="zh-Hans" else "Chat · "
        ids={identity(r) for r in rows}
        names=self.resolve(ids)
        result=[]
        for row in rows:
            key=identity(row)
            stamp=row['name'].split('  ·  ')[0]
            result.append(dict(row,id=key,name=names.get(key) or prefix+stamp,detail=stamp))
        groups={}
        for r in result:groups.setdefault((r['name'],r['detail']),[]).append(r)
        for r in result:
            peers=groups[r['name'],r['detail']]
            if len(peers)>1:
                differing=[i for i in range(36) if len({t['id'][i] for t in peers})>1]
                digits=sorted(set(differing+list(range(30,36))))
                r['detail']+='  ·  '+''.join(r['id'][i] for i in digits)
            if r['id'] not in names:
                r['detail']=r['detail'][len(r['detail'].split('  ·  ')[0]):].strip(' ·')
        return result
