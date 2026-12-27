import os,sys,json,time,fcntl,re,stat
from pathlib import Path
from projects import catalog,chronological,desktop_index
from progress import Progress,LANGUAGES
from titles import Titles,identity
from monitor import sample,pattern

def recent(home=Path.home(),exclude=(),limit=None):
    flags=os.O_RDONLY|os.O_NOFOLLOW|os.O_DIRECTORY
    found=[]
    def walk(fd,path,depth):
        try:
            if depth<0:
                child=['.codex','sessions'][depth+2]
                walk(os.open(child,flags,dir_fd=fd),'',depth+1)
                return
            for n in os.listdir(fd):
                try:
                    if depth<3:
                        if re.fullmatch(r'\d{4}' if depth==0 else r'\d\d',n):
                            walk(os.open(n,flags,dir_fd=fd),path+n+'/',depth+1)
                    elif re.fullmatch(pattern,path+n):
                        s=os.stat(n,dir_fd=fd,follow_symlinks=False)
                        if stat.S_ISREG(s.st_mode) and s.st_uid==os.getuid() and s.st_nlink==1:
                            found.append((s.st_mtime,path+n))
                except OSError:pass
        finally:os.close(fd)
    try:walk(os.open(home,flags),'',-2)
    except OSError:pass
    seen=set(exclude)
    unique=[]
    for t,n in sorted(found,reverse=True):
        key=n[-42:-6]
        if key not in seen:unique.append((t,n))
        seen.add(key)
        if len(unique)==limit:break
    return [dict(path=n,stamp=int(t*1000),name=time.strftime('%m/%d  %H:%M',time.localtime(t))+'  ·  '+n[-12:-6]) for t,n in unique]

class Watch:
    def __init__(self,home=Path.home()):
        self.home=home
        self.cache={}
        self.seen={}
    def tick(self,target,limit,enabled=True):
        path=target['path']
        try:
            r=self.cache[path]=sample(path,self.cache.get(path,{}),self.home)
            alert=False
            event=r.get('finished')
            if event and self.seen.get(path)!=event:
                self.seen[path]=event
                alert=enabled and event[-2]*100>=limit*event[-1]
            return dict(**target,alert=alert,alertPercent=event[-2]*100/event[-1] if alert else None,
                        **{k:r[k] for k in ('used','window','phase','time')})
        except Exception:return dict(**target,phase='记录不可用')

def main():
    os.umask(0o077)
    data=Path(sys.argv[1])
    data.mkdir(mode=0o700,parents=True,exist_ok=True)
    guard=open(data/'lock','w')
    fcntl.flock(guard,fcntl.LOCK_EX|fcntl.LOCK_NB)
    store=Progress(Path(sys.argv[2]),data.parent)
    prefs=store.prefs
    watch=Watch()
    restored={identity(t) for t in prefs["targets"]}
    initial=True
    lastWatched=[]
    choices=[]
    titles=Titles(watch.home)

    def handle(x):
        nonlocal choices,store,prefs,initial,lastWatched
        # The single backend holds the exclusive runtime lock. Re-read the
        # durable state before each change, including after long picker sessions.
        if x.get('op')!='tick':
            store=Progress(Path(sys.argv[2]),data.parent)
            prefs=store.prefs
        op=x['op']
        if op=='language':
            language=x.get('language')
            if language not in LANGUAGES:raise ValueError()
            # A display-only change must not reset the event cursor or consume alerts.
            if language!=prefs.get('language'):
                store.prefs=dict(prefs,language=language)
                store.write()
                prefs=store.prefs
            return dict(ok=True,language=language)
        language=prefs.get('language','en')
        if op in ('tree','tick','subscribe','switch','rule'):
            subs=prefs.get('subscriptions',[])
            tree=op!='tick' or x.get('picker')
            manual={identity(t) for t in prefs['targets']}
            unavailable=[]
            if tree or subs:
                projects,rows=catalog(watch.home,recent(watch.home),unavailable if tree else None,language)
            elif manual:
                projects,rows=catalog(watch.home,prefs["targets"],language=language)
            else:
                projects,rows=[],[]
            known={p['id'] for p in projects}
            excluded=set(prefs.get('excluded',[]))
            if op=='switch':
                key=x['id']
                targets=list(prefs['targets'])
                if x['kind']=='project':
                    if key in subs:subs=[k for k in subs if k!=key]
                    elif key in known:subs=subs+[key]
                    else:raise ValueError()
                elif x['kind']=='thread':
                    byid={identity(r):r for r in rows}
                    row=byid.get(key)
                    covered=bool(row and set(row.get('projects',[])).intersection(subs))
                    if key in manual or (covered and key not in excluded) or x.get('off'):
                        targets=[t for t in targets if identity(t)!=key]
                        if covered or (not row and subs):excluded.add(key)
                        for t in prefs['targets']:
                            if identity(t)==key:watch.cache.pop(t['path'],None)
                    else:
                        if not row:raise ValueError()
                        excluded.discard(key)
                        if not covered:targets.append(dict(path=row['path'],name=row['name']))
                else:raise ValueError()
                store.prefs=dict(prefs,subscriptions=subs,targets=targets,excluded=sorted(excluded))
                store.write()
                prefs=store.prefs
                return dict(ok=True)
            if op=='subscribe':
                add,drop,keys=map(lambda k:list(dict.fromkeys(x[k])),('add','drop','ids'))
                if not set(add)<=known or not set(drop)<=set(subs)|set(x.get('previous',[])):raise ValueError()
                byid={identity(r):dict(path=r['path'],name=r['name']) for r in rows}
                if not set(keys)<=manual|byid.keys():raise ValueError()
                subs=[k for k in dict.fromkeys(subs+add) if k not in drop]
                prefs=dict(prefs,subscriptions=subs,targets=prefs['targets']+[byid[k] for k in keys if k not in manual])
                store.prefs=prefs
                store.write()
                return dict(ok=True)
            for k in subs:
                if k not in known:projects.append(dict(id=k,name='项目暂不可用' if language=='zh-Hans' else 'Project unavailable'))
            auto={identity(r):r for r in rows if identity(r) not in excluded and set(r.get('projects',[])).intersection(subs)}
            watched=prefs['targets']+[r for k,r in auto.items() if k not in manual]
            monitored=manual.union(auto)
            meta={identity(r):r for r in rows}
            def membership(key):
                row=meta.get(key,{})
                return {k:row.get(k,'') for k in ('scope','groupLabel','kind')}
            rules=prefs.get('rules',{})
            for project in projects:
                project['groupRule']=rules.get('project:local:'+project['id'])
            if op=='rule':
                scope=x['scope']
                allowed={'thread:local:'+k for k in monitored}|{membership(k)['scope'] for k in monitored}
                allowed.update('project:local:'+k for k in subs)
                if not scope or scope not in allowed:raise ValueError()
                updated=rules.copy()
                if x.get('inherit') is True:updated.pop(scope,None)
                else:
                    limit=x['limit']
                    if type(limit) not in (float,int) or not .01<=limit<=100 or type(x['enabled'])!=bool:raise ValueError()
                    updated[scope]=dict(limit=limit,enabled=x['enabled'])
                store.prefs=dict(prefs,rules=updated)
                store.write()
                prefs=store.prefs
                for t in watched:
                    k=identity(t)
                    if scope=='thread:local:'+k or (scope==membership(k)['scope'] and 'thread:local:'+k not in updated):
                        watch.tick(dict(path=t['path']),100,False)
                return dict(ok=True)
            decorated=titles.decorate(watched+([r for r in rows if identity(r) not in monitored] if tree else []),language)
            names={r['id']:r for r in decorated}
            candidates=[]
            if not tree:
                for row in rows:
                    if identity(row) in names:names[identity(row)]['stamp']=row.get('stamp',0)
                for _,key,title,_,activity in desktop_index(watch.home,monitored):
                    if key in names:
                        if isinstance(title,str) and title.strip():names[key]['name']=title
                        if isinstance(activity,(float,int)):names[key]['stamp']=activity*1000
                missing={k for k in monitored if not names[k].get('stamp')}
                if missing and x.get('full'):
                    fallback=[r for r in recent(watch.home) if identity(r) in missing]
                    for r in catalog(watch.home,fallback,language=language)[1]:
                        names[identity(r)]['stamp']=r.get('stamp',0)
            if tree:
                for row in rows:
                    key=identity(row)
                    names[key]['stamp']=row.get('stamp',0)
                    if row.get('desktopTitle'):names[key]['name']=row['desktopTitle']
                    if op=='tree' or x.get('full') or key not in manual:
                        candidates.append(dict(row,**{k:names[key][k] for k in ('id','name','detail')}))
                candidates.extend(unavailable)
                candidates.sort(key=chronological)
            items=[]
            if op=='tick':
                active_paths={t['path'] for t in watched}
                for path in set(watch.cache)-active_paths:
                    watch.cache.pop(path,None)
                    watch.seen.pop(path,None)
                for k in dict.fromkeys(identity(t) for t in watched):
                    info=membership(k)
                    group=rules.get(info['scope'])
                    own=rules.get('thread:local:'+k)
                    active=own or group or dict(limit=prefs['limit'],enabled=True)
                    effective=prefs['enabled'] and active['enabled']
                    source='单条' if own else info['kind'] if group else '全局'
                    target=dict(names[k],manual=k in manual,covered=k in auto,**info,
                                own=own,groupRule=group,source=source,effective=effective,threshold=active['limit'])
                    items.append(watch.tick(target,active['limit'],effective and k not in restored and not (initial and k in auto)))
                    restored.discard(k)
                initial=False
                lastWatched=items
            if x.get('full'):items.sort(key=chronological)
            return dict(language=language,items=items,projects=projects,subscriptions=subs,manual=list(manual),
                        candidates=candidates,
                        limit=prefs['limit'],enabled=prefs['enabled'])
        if op=='recent':
            choices=recent(watch.home,{identity(t) for t in prefs['targets']})
            return dict(items=titles.decorate(choices,language),language=language)
        if op=='enabled' and type(x['enabled']) is bool:
            prefs['enabled']=x['enabled']
        elif op=='limit' and type(x['limit']) in (int,float) and .01<=x['limit']<=100:
            prefs['limit']=x['limit']
        elif op in ('watch','batch'):
            keys=x['ids'] if op=='batch' else [x['id']]
            if type(keys)!=list or not keys or not all(type(k)==str for k in keys):raise ValueError()
            current={identity(t) for t in prefs['targets']}
            offers={identity(t):t for t in choices}
            requested=list(dict.fromkeys(keys))
            if not set(requested)<=current|offers.keys():raise ValueError()
            new=[key for key in requested if key not in current]
            if new:
                latest={identity(t):t for t in recent(watch.home,limit=None) if identity(t) in new}
                if not set(new)<=latest.keys():raise ValueError()
                store.prefs=dict(prefs,targets=prefs['targets']+[latest[k] for k in new])
                store.write()
                prefs=store.prefs
            return dict(items=titles.decorate(prefs['targets'],language),language=language,added=len(new),limit=prefs['limit'],enabled=prefs['enabled'])
        elif op=='remove':
            t=next(t for t in prefs['targets'] if identity(t)==x['id'])
            prefs['targets'].remove(t)
            watch.cache.pop(t['path'],None)
        else:
            raise ValueError()
        store.write()
        if op in ('enabled','limit'):
            # Consume already-completed turns under the old policy. A newly
            # enabled or lower threshold applies to subsequent completions.
            for t in lastWatched:
                if op=='enabled' or t['source']=='全局':watch.tick(dict(path=t['path']),100,False)
        return dict(ok=True)

    for line in sys.stdin:
        try:result=handle(json.loads(line))
        except Exception:
            result=dict(failed=True)
            try:
                store=Progress(Path(sys.argv[2]),data.parent)
                prefs=store.prefs
            except Exception:pass
        print(json.dumps(result),flush=True)

if __name__=='__main__':main()
