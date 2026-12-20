#!/usr/bin/env python3
"""Cold-start A/B for the Arxan start crashes: start, PLAY ONLINE, private lobby, 6 s, quit.

    python tools\\arxan\\start-ab.py <runs per arm> <parallel> <result.jsonl> [off,on]

`off` = -no-table-guard. One JSON line per start (arm, pid, stage, crashed, address from the minidump).
A file <result.jsonl>.stop ends the run after the current starts. See docs/subsystems/arxan.md.
"""
import sys,os,threading,queue,time,subprocess,json,urllib.request,zipfile,glob,re
GD=r'F:\games\Call of Duty Modern Warfare Remastered'; N=int(sys.argv[1]); PAR=int(sys.argv[2]); OUT=sys.argv[3]
ARMS=sys.argv[4].split(',') if len(sys.argv)>4 else ['off','on']
def rpc(port,m,t=8,**p):
    try:
        r=urllib.request.Request('http://127.0.0.1:%d/rpc'%port,json.dumps({'method':m,'params':p}).encode(),{'Content-Type':'application/json'})
        d=json.load(urllib.request.urlopen(r,timeout=t)); return d.get('result',d)
    except Exception as e: return {}
def one(arm,port):
    ex=['-no-table-guard'] if arm=='off' else []
    p=subprocess.Popen([os.path.join(GD,'mwx.exe'),'-mwx-test','+set','mwx_test_mode','1','-debugport',str(port),'+set','net_port',str(port-69),*ex],cwd=GD,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
    t=time.time(); stage='start'
    def dead(): return p.poll() is not None
    def wait(f,s):
        e=time.time()+s
        while time.time()<e and not dead():
            if f(): return True
            time.sleep(1)
        return False
    if wait(lambda:rpc(port,'status',5).get('main_menu'),150):
        stage='menu'
        for label,m in (('PLAY ONLINE','menu_xboxlive'),('PRIVATE MATCH','menu_xboxlive_privatelobby')):
            def f():
                if rpc(port,'ui_snapshot').get('menu')==m: return True
                rpc(port,'ui_click',45,text=label,expect_timeout_ms=15000); return rpc(port,'ui_snapshot').get('menu')==m
            if not wait(f,90): break
            stage=m
        else:
            wait(lambda:False,6); stage='done' if not dead() else stage
    crashed=dead(); rc=p.returncode if crashed else None
    if not crashed:
        rpc(port,'command',command='quit')
        try: p.wait(40)
        except subprocess.TimeoutExpired: p.kill(); stage+='+kill'
        rc=p.returncode
    z=''
    for f in sorted(glob.glob(GD+r'\minidumps\*.zip'),key=os.path.getmtime)[-6:]:
        if os.path.getmtime(f)<t: continue
        try:
            i=zipfile.ZipFile(f).read('info.txt').decode('latin1')
            if re.search(r'Process: %d\b'%p.pid,i): z=re.search(r'Address: (\S+)',i).group(1)
        except Exception: pass
    return dict(arm=arm,pid=p.pid,stage=stage,crashed=crashed or bool(z),rc='%x'%(rc&0xffffffff) if rc is not None else None,addr=z,s=round(time.time()-t))
q=queue.Queue()
for i in range(N):
    for a in ARMS: q.put(a)
lock=threading.Lock(); R=[]
def work(k):
    time.sleep(k*8)
    while True:
        if os.path.exists(OUT+'.stop'): return
        try: a=q.get_nowait()
        except queue.Empty: return
        r=one(a,27200+k*2)
        with lock:
            R.append(r); open(OUT,'a').write(json.dumps(r)+'\n')
        time.sleep(2)
T=[threading.Thread(target=work,args=(k,)) for k in range(PAR)]
[t.start() for t in T]; [t.join() for t in T]
for a in ARMS:
    L=[r for r in R if r['arm']==a]; print(a,len(L),'crashed',sum(r['crashed'] for r in L),[r['addr'] or r['rc'] for r in L if r['crashed']],'done',sum(r['stage']=='done' for r in L))
