import json,os,stat,tempfile,re
from pathlib import Path
LANGUAGES = ("en", "zh-Hans")
from monitor import pattern

def read(file,default):
    try:fd=os.open(file,os.O_RDONLY|os.O_NOFOLLOW|os.O_NONBLOCK)
    except FileNotFoundError:return default
    with os.fdopen(fd,'r') as stream:
        st=os.fstat(fd)
        if not stat.S_ISREG(st.st_mode) or st.st_uid!=os.getuid() or st.st_nlink!=1:raise ValueError()
        return json.load(stream)

def selected(items):
    return [dict(path=t['path'],name=t['name']) for t in items
            if re.fullmatch(pattern,t['path']) and re.fullmatch(r'\d\d/\d\d  \d\d:\d\d  ·  [a-f0-9]{6}',t['name'])]

class Progress:
    def __init__(self,folder,legacy):
        folder.mkdir(mode=0o700,parents=True,exist_ok=True)
        st=folder.lstat()
        if not stat.S_ISDIR(st.st_mode) or st.st_uid!=os.getuid():raise ValueError()
        folder.chmod(0o700)
        self.file=folder/'progress.json'
        data=read(self.file,None)
        if data is None:
            prefs=read(legacy/'settings.json',{})
            self.prefs=dict(enabled=True,limit=prefs.get('limit',85),targets=selected(prefs.get('targets',[])))
            self.notes={}
            self.write()
        else:
            self.file.chmod(0o600)
            self.prefs=dict(enabled=data.get('enabled',True),limit=data['limit'],targets=selected(data['targets']))
            if "subscriptions" in data:self.prefs["subscriptions"]=data["subscriptions"]
            if "excluded" in data:self.prefs["excluded"]=data["excluded"]
            if "rules" in data:self.prefs["rules"]=data["rules"]
            if data.get("language") in LANGUAGES:self.prefs["language"]=data["language"]
            self.notes=data['notes']
    def write(self):
        fd,path=tempfile.mkstemp(dir=self.file.parent)
        try:
            with os.fdopen(fd,'w') as f:
                json.dump(dict(**self.prefs,notes=self.notes),f,ensure_ascii=False)
                f.flush()
                os.fsync(f.fileno())
            os.replace(path,self.file)
        finally:Path(path).unlink(missing_ok=True)
