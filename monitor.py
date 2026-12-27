import os, re, stat, time
from pathlib import Path

pattern=r'\d{4}/\d\d/\d\d/rollout-\d{4}-\d\d-\d\dT\d\d-\d\d-\d\d-[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\.jsonl'
def open_record(rel,home=Path.home()):
    if not re.fullmatch(pattern,rel):raise ValueError()
    flags=os.O_RDONLY|os.O_NOFOLLOW|os.O_NONBLOCK
    fd=os.open(home,flags|os.O_DIRECTORY)
    try:
        for part in ['.codex','sessions']+rel.split('/'):
            new=os.open(part,flags,dir_fd=fd)
            os.close(fd)
            fd=new
        info=os.fstat(fd)
        if not stat.S_ISREG(info.st_mode) or info.st_nlink!=1 or info.st_uid!=os.getuid():raise ValueError()
        return os.fdopen(fd,'rb')
    except Exception:
        os.close(fd)
        raise

# Structural projection: skip strings as opaque spans. Never deserialize an
# arbitrary envelope, payload, message or tool argument.
_FIELDS = {
    b'timestamp': 'time', b'type': 'event', b'payload': {
        b'type': 'event', b'status': 'status', b'info': {
            b'model_context_window': 'int',
            b'last_token_usage': {b'total_tokens': 'int'}
        }
    }
}
_SPACE = re.compile(rb'[ \t\r\n]*')
_TEXT = re.compile(rb'[^"\\\x00-\x1f]*')
_ESCAPE = re.compile(rb'\\(?:["\\/bfnrt]|u[\da-fA-F]{4})')
_VALUE = re.compile(rb'(?:true|false|null|-?(?:0|[1-9]\d*)(?:\.\d+)?(?:[eE][+-]?\d+)?)')
_TIME = re.compile(rb'[0-9T:.+Z-]{1,48}')
_TYPES = {b'event_msg', b'compacted', b'context_compacted', b'task_started',
          b'task_complete', b'turn_aborted', b'task_failed', b'turn_failed', b'token_count'}
_LIMIT = 1024*1024
_VERSION = 2

def _project(data):
    def space(i):
        return _SPACE.match(data,i).end()
    def end_string(i):
        while True:
            i=_TEXT.match(data,i).end()
            if data[i]==34:return i+1
            m=_ESCAPE.match(data,i)
            if not m:raise ValueError
            i=m.end()
    def value(i,schema,depth):
        if depth>96:raise ValueError
        c=data[i]
        if c==34:
            end=end_string(i+1)
            if schema=='time' and _TIME.fullmatch(data,i+1,end-1):
                return end,data[i+1:end-1].decode('ascii')
            if schema in ('event','status') and end-i<=48:
                name=data[i+1:end-1]
                if schema=='status':return end,name in (b'completed',b'success',b'succeeded')
                if name in _TYPES:return end,name
            return end,None
        if c not in (123,91):
            m=_VALUE.match(data,i)
            if not m:raise ValueError
            n=None
            if schema=='int' and m.end()-i<=16 and m[0].isdigit():n=int(m[0])
            return m.end(),n
        obj=c==123
        stop=125 if obj else 93
        selected=obj and isinstance(schema,dict)
        out={} if selected else None
        i=space(i+1)
        if data[i]==stop:return i+1,out
        while True:
            key=None
            if obj:
                if data[i]!=34:raise ValueError
                end=end_string(i+1)
                if selected and end-i<=64:
                    k=data[i+1:end-1]
                    if k in schema:
                        if k in out:raise ValueError
                        key=k
                i=space(end)
                if data[i]!=58:raise ValueError
                i=space(i+1)
            i,v=value(i,schema[key] if key else None,depth+1)
            if key:out[key]=v
            i=space(i)
            if data[i]==stop:return i+1,out
            if data[i]!=44:raise ValueError
            i=space(i+1)
    end,r=value(space(0),_FIELDS,0)
    if space(end)!=len(data) or not r or not r.get(b'timestamp'):return
    p=r.get(b'payload')
    if not isinstance(p,dict):return
    if r.get(b'type')==b'compacted':return (b'context_compacted',)
    if r.get(b'type')!=b'event_msg':return
    typ=p.get(b'type')
    if typ==b'token_count':
        info=p.get(b'info') or {}
        n=(info.get(b'last_token_usage') or {}).get(b'total_tokens')
        w=info.get(b'model_context_window')
        if n is not None and w:return typ,n,w,r[b'timestamp']
    elif typ==b'task_complete' and not p.get(b'status',True):return (b'turn_aborted',)
    elif typ in (b'task_started',b'task_complete',b'turn_aborted',b'task_failed',b'turn_failed',b'context_compacted'):return (typ,)

def _event(line):
    try:return _project(line)
    except (ValueError,IndexError,RecursionError):return None

def _reverse(f,size):
    # A bounded reverse scan stops once the current turn's state is known.
    # Ignore the unfinished suffix; the forward cursor must revisit it.
    suffix=None
    while size:
        start=max(0,size-65536)
        f.seek(start)
        block=f.read(size-start)
        if len(block)!=size-start:raise OSError
        end=len(block)
        while True:
            j=block.rfind(b'\n',0,end)
            if suffix is not None:
                if len(suffix)<=_LIMIT:suffix=block[j+1:end]+suffix
                if j>=0 or not start:
                    yield start+j+1,_event(suffix) if len(suffix)<=_LIMIT else None
            if j<0:break
            if suffix is None:yield start+j+1,None
            suffix=b''
            end=j
        size=start

def _baseline(f,size,ident):
    r=dict(version=_VERSION,ident=ident,offset=0,used=None,window=None,phase='未知',sample=None,turn=0)
    for pos,event in _reverse(f,size):
        if not r['offset']:r['offset']=pos
        if not event:continue
        tag=event[0]
        if tag==b'token_count':
            _,r['used'],r['window'],r['sample']=event
            if r['phase']=='未知':r['phase']='轮中'
            break
        elif tag in (b'task_started',b'context_compacted'):
            r['turn']=pos
            if r['phase']=='未知':r['phase']='轮中' if tag==b'task_started' else '已压缩'
            break
        elif r['phase']=='未知':
            r['phase']='轮末' if tag==b'task_complete' else '中断'
    return r

def sample(rel,prev,home=Path.home()):
    with open_record(rel,home) as f:
        st=os.fstat(f.fileno())
        ident=(st.st_dev,st.st_ino)
        size=st.st_size
        reset=(prev.get('version')!=_VERSION or prev.get('ident')!=ident or
               size<prev['size'] or (size==prev['size'] and st.st_mtime_ns!=prev['modified']))
        if not reset and size>prev['size'] and prev['offset']:
            f.seek(prev['offset']-1)
            reset=f.read(1)!=b'\n'
        r=_baseline(f,size,ident) if reset else prev.copy()
        r.update(size=size,modified=st.st_mtime_ns,time=time.time(),baseline=reset,completed=False,finished=None)
        if reset or size==prev['size']:return r
        f.seek(r['offset'])
        while f.tell()<size:
            start=f.tell()
            line=f.readline(min(size-start,_LIMIT+1))
            if not line.endswith(b'\n'):
                if len(line)<=_LIMIT:break
                while f.tell()<size and not line.endswith(b'\n'):
                    line=f.readline(min(65536,size-f.tell()))
                if not line.endswith(b'\n'):break
                r['offset']=f.tell()
                continue
            r['offset']=f.tell()
            event=_event(line)
            if not event:continue
            tag=event[0]
            if tag in (b'task_started',b'context_compacted'):
                r.update(phase='轮中' if tag==b'task_started' else '已压缩',
                         used=None,window=None,sample=None,turn=start,completed=False)
            elif tag==b'token_count':
                _,n,w,stamp=event
                if (n,w)==(r['used'],r['window']) and (stamp==r['sample'] or r['phase']=='轮末'):continue
                r.update(used=n,window=w,sample=stamp,completed=False)
                if r['phase']!='中断':r['phase']='轮中'
            elif tag==b'task_complete':
                if r['phase']=='轮中' and r['sample']:
                    r['completed']=True
                    r['finished']=(ident,r['turn'],r['sample'],r['used'],r['window'])
                if r['phase']!='中断':r['phase']='轮末'
            else:r.update(phase='中断',completed=False)
        return r
