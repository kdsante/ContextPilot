"""Project membership from a single read-only desktop metadata snapshot."""
import sqlite3,contextlib,os
from titles import identity,regular,valid
import json,hashlib

def desktop_index(home,only=None):
    """Use only the two verified catalog host kinds. Never read history tables."""
    folder=home/'.codex/sqlite'
    file=folder/'codex.db'
    if (home/'.codex').is_symlink() or folder.is_symlink() or not regular(file):return []
    wal,shm=[file.with_name(file.name+s) for s in ('-wal','-shm')]
    if any(s.is_symlink() or (s.exists() and not regular(s)) for s in (wal,shm)) or (wal.exists() and not shm.exists()):return []
    try:
        with contextlib.closing(sqlite3.connect(file.as_uri()+'?mode=ro'+('' if wal.exists() else '&immutable=1'),uri=True,timeout=0)) as c:
            c.execute('pragma query_only=on')
            where=""
            params=[]
            if only is not None:
                if not only:return []
                params=list(only)
                if len(params)>450:
                    return [r for n in range(0,len(params),450) for r in desktop_index(home,params[n:n+450])]
                where=" and h.host_kind='local' and t.thread_id in ("+','.join('?'*len(params))+")"
            return list(c.execute("""
                select h.host_kind,t.thread_id,t.display_title,t.project_id,t.source_recency_at
                from local_thread_catalog t join local_thread_catalog_hosts h using(host_id)
                where t.missing_candidate=0 and h.host_kind in ('local','chatgpt')
                and h.host_kind in (select host_kind from local_thread_catalog_hosts
                                     group by host_kind having count(*)=1)
            """+where+" order by t.source_recency_at desc,t.thread_id",params))
    except (sqlite3.Error,OSError):return []

def chronological(r):
    return (-(r.get('stamp') or 0),r.get('id') or identity(r))

def catalog(home,rows,unavailable=None,language="en"):
    zh=language=="zh-Hans"
    projectFallback="未命名项目" if zh else "Untitled project"
    chatFallback="未命名对话" if zh else "Untitled chat"
    sectionFallback="其他分组" if zh else "Other"
    f=home/'.codex/state_5.sqlite'
    if not f.exists() or (home/'.codex').is_symlink():return [],rows
    wal,shm=[f.with_name(f.name+s) for s in ('-wal','-shm')]
    if not regular(f) or any(s.is_symlink() or (s.exists() and not regular(s)) for s in (wal,shm)) or (wal.exists() and not shm.exists()):raise ValueError()
    with contextlib.closing(sqlite3.connect(f.as_uri()+'?mode=ro'+('' if wal.exists() else '&immutable=1'),uri=True,timeout=0)) as c:
        c.execute('BEGIN')
        tables={t for t, in c.execute("select name from sqlite_master where type='table'")}
        if 'projects' not in tables:return [],rows
        projects={k:dict(id=k,name=n or projectFallback) for k,n in c.execute('select id,name from projects order by position,id')}
        links={}
        if 'metadata' in {r[1] for r in c.execute('pragma table_info(projects)')}:
            for k,backing in c.execute("""select id,case when json_valid(metadata) then json_extract(metadata,'$."codex.chatGptBacking"') end from projects"""):
                try:
                    project=json.loads(backing)['projectId']
                    if valid(project):links.setdefault(project,[]).append(k)
                except (TypeError,ValueError,KeyError):pass
        roots=[(os.path.normpath(p),k) for k,p in c.execute('select project_id,path from project_roots') if os.path.isabs(p) and k in projects]
        sections=dict(c.execute('select id,name from thread_sections order by rowid'))
        children={k for k, in c.execute('select child_thread_id from thread_spawn_edges')}
        fields={r[1] for r in c.execute('pragma table_info(threads)')}
        if 'thread_source' in fields:
            children.update(k for k, in c.execute("select id from threads where thread_source='subagent'"))
        external=set()
        if 'originator' in fields:
            external={k for k, in c.execute("select id from threads where lower(originator) glob 'orca*'")}
        meta={k:v for k,*v in c.execute('select id,project_id,cwd,is_pinned,thread_section_id,section_position,coalesce(recency_at_ms,updated_at_ms,created_at_ms,0),archived,attached_thread_parent_id from threads')}
    # A default launch directory is not evidence of project membership.
    broad={'/',os.path.normpath(str(home))}
    for root,key in roots:
        if root in broad:projects[key]['broad']=True
    local={}
    seen=set()
    files={identity(r) for r in rows}
    for host,tid,title,assignment,recency in desktop_index(home):
        if not valid(tid) or (host,tid) in seen:continue
        seen.add((host,tid))
        stamp=recency*1000 if isinstance(recency,(int,float)) and 0<=recency<1e11 else 0
        if host=='local':
            if tid in children or (tid in meta and (meta[tid][-2] or meta[tid][-1])):continue
            if tid in files:
                local[tid]=(assignment,stamp,valid(title))
                continue
        if unavailable is None:continue
        group=links.get(assignment,[])
        if host=='local' and assignment in projects:group=[assignment]
        if len(group)!=1:group=[]
        opaque=hashlib.sha256((host+':'+tid).encode()).hexdigest()
        unavailable.append(dict(id='display:'+opaque,name=valid(title) or chatFallback,
                                projects=group,stamp=stamp,unavailable=True))
    result=[]
    labels={}
    for row in rows:
        key=identity(row)
        if key in children:continue
        pid,cwd,pin,section,pos,stamp,arch,parent=meta.get(key,(None,None,0,None,None,0,0,None))
        if arch or parent:continue
        assigned,activity,label=local.get(key,(None,0,''))
        if activity:stamp=activity
        if not pid and assigned:
            group=links.get(assigned,[])
            pid=group[0] if len(group)==1 else assigned
        ids=[]
        if pid in projects:ids=[pid]
        elif not pid and cwd and os.path.isabs(cwd):
            path=os.path.normpath(cwd)
            matches=[(len(p),k) for p,k in roots
                     if (path==p or path.startswith(p.rstrip('/')+'/'))
                     and (p not in broad or (path==p and key not in external and p!='/'))]
            longest=max((n for n,k in matches),default=0)
            ids=list(dict.fromkeys(k for n,k in matches if n==longest))
        scope=groupLabel=kind=''
        if len(ids)==1:
            scope='project:local:'+ids[0]
            kind='项目'
            groupLabel=projects[ids[0]]['name']
        elif not ids and cwd and os.path.isabs(cwd):
            canonical=os.path.normpath(cwd)
            if canonical not in broad and canonical not in {str(home.parent),str(home/'.orca'),str(home/'.orca/bots'),str(home/'.codex')}:
                scope='workspace:local:'+hashlib.sha256(os.fsencode(canonical)).hexdigest()
                kind='工作区'
                groupLabel=os.path.basename(canonical)
        if scope:labels.setdefault((kind,groupLabel),set()).add(scope)
        result.append(dict(row,scope=scope,groupLabel=groupLabel,kind=kind,desktopTitle=label,projects=ids,pinned=bool(pin),section=section or '',sectionName=sections.get(section) or sectionFallback,position=pos,stamp=stamp or row.get('stamp',0)))
    for r in result:
        if r['scope'] and len(labels[(r['kind'],r['groupLabel'])])>1:
            r['groupLabel']+=' · '+hashlib.sha256(r['scope'].encode()).hexdigest()[:5]
    result.sort(key=chronological)
    return list(projects.values()),result
