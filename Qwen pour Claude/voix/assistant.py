from pathlib import Path
import os,sys,io,json,wave,time,socket,subprocess,threading,queue,re,collections,atexit,ctypes
source=Path(__file__).resolve().parent
root=source.parent.parent
here=root/'Données/AssistantVocal'
here.mkdir(exist_ok=True,parents=True)
runtime=Path(sys.executable).parent
managed=(runtime/'python313._pth').exists() and (runtime/'whisper').is_dir()
if not managed:sys.path.insert(0,str(here/'lib'))
os.environ.update(HF_HUB_OFFLINE='1',TRANSFORMERS_OFFLINE='1',HF_HUB_DISABLE_TELEMETRY='1')
os.environ["PATH"]=str(runtime/"Lib/site-packages/nvidia/cublas/bin" if managed else here/"cuda/nvidia/cublas/bin")+os.pathsep+os.environ["PATH"]
try:
    import numpy as np, requests, webrtcvad, win32job, psutil
    from supertonic import TTS
    import onnxruntime as ort
    from aiohttp import web,WSMsgType
except ImportError as e:
    if '--verifier-voix' in sys.argv:raise
    ctypes.windll.user32.MessageBoxW(0,f"{e}\nVoir {source / 'README.md'} pour préparer les dépendances.",'Hub IA • Voix locale',16)
    raise
ort.disable_telemetry_events()
ai=here.parent/'GodotLocalAI'
shared=Path(os.environ.get('HUB_MODELES_VOIX',str(runtime if managed else Path(root.anchor)/'MODELES_IA_PARTAGES')))
wh=shared/'whisper'
launcher=ai.parent.parent/'Qwen pour Claude/qwen-claude.ps1'
http=requests.Session()
http.trust_env=False
children=[]
quitnow=threading.Event()
job=win32job.CreateJobObject(None,'')
info=win32job.QueryInformationJobObject(job,win32job.JobObjectExtendedLimitInformation)
info['BasicLimitInformation']['LimitFlags'] |= win32job.JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
win32job.SetInformationJobObject(job,win32job.JobObjectExtendedLimitInformation,info)
def close():
    quitnow.set()
    for p in children:
        if p.poll() is None: p.terminate()
atexit.register(close)
def launch(exe,args):
    with socket.socket() as s:
        s.bind(('127.0.0.1',0))
        port=s.getsockname()[1]
    if quitnow.is_set(): raise InterruptedError
    p=subprocess.Popen([exe,'--host','127.0.0.1','--port',str(port),*args],cwd=exe.parent,stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,creationflags=subprocess.CREATE_NO_WINDOW)
    children.append(p)
    win32job.AssignProcessToJobObject(job,int(p._handle))
    return 'http://127.0.0.1:'+str(port)
def check():
    for p in children:
        if p.poll() is not None: raise RuntimeError(Path(p.args[0]).name+' arrêté. Vérifie la mémoire GPU disponible.')
names=[g+str(n) for g in 'FM' for n in range(1,6)]
hub_url='http://127.0.0.1:8080'
def hub_model():
    # Le fichier du Hub identifie le serveur, y compris apres un changement de modele.
    try:
        state=ai/'claude-llama-8080.etat.txt'
        p=psutil.Process(int(state.read_text(encoding='utf-8-sig').splitlines()[0]))
        if not Path(p.exe()).samefile(ai/'llama.cpp/llama-server.exe'):return None
        args=p.cmdline()
        if args[args.index('--host')+1]!='127.0.0.1' or args[args.index('--port')+1]!='8080':return None
        if not any(c.status=='LISTEN' and c.laddr==('127.0.0.1',8080) for c in p.net_connections('tcp')):return None
        return Path(args[args.index('--model')+1]).stem
    except (ValueError,psutil.Error,OSError,IndexError,RuntimeError):return None

def ensure_hub():
    current=hub_model()
    if current:return current
    powershell=Path(os.environ['SystemRoot'])/'System32/WindowsPowerShell/v1.0/powershell.exe'
    # Le moteur appartient au Hub. Seul Whisper est dans le job de cette fenetre.
    with open(here/'demarrage-hub.log','wb') as log:
        proc=subprocess.Popen([powershell,'-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',launcher,'-Action','Voix'],
            cwd=launcher.parent,stdin=subprocess.DEVNULL,stdout=log,stderr=subprocess.STDOUT,creationflags=subprocess.CREATE_NO_WINDOW)
        while proc.poll() is None:
            if quitnow.wait(.15):raise InterruptedError
    current=hub_model()
    if not current:
        raise RuntimeError("Le serveur partagé du Hub n’est pas disponible sur le port 8080. Vérifie le panneau Serveur puis réessaie.")
    return current
def boot():
    global tts,llm,stt,styles,model_name

    if not (wh/'engine/Release/whisper-server.exe').exists() or not (wh/'models/ggml-large-v3-turbo-q5_0.bin').exists():
        raise RuntimeError(f"Whisper absent de {wh}. Voir {source / 'README.md'}.")
    llm=hub_url
    model_name=ensure_hub()
    tts=TTS(model_dir=shared/'supertonic3',auto_download=False,intra_op_num_threads=3)
    styles={n:tts.get_voice_style(n) for n in names}
    for _ in range(600):
        check()
        if quitnow.wait(.15): raise InterruptedError
        try:
            if http.get(llm+'/health',timeout=.5,allow_redirects=False).ok:break
        except requests.RequestException:pass
    else: raise RuntimeError('Chargement trop long. Ferme les autres modèles puis relance.')
    # Le micro reste coupe au demarrage.

stt=None
def release_stt():
    global stt
    for p in list(children):
        if p.poll() is None:
            p.terminate()
            p.wait(timeout=8)
        children.remove(p)
    stt=None

def prepare_stt():
    global stt
    if quitnow.is_set():return
    if stt and children and children[0].poll() is None:return
    release_stt()
    stt=launch(wh/'engine/Release/whisper-server.exe',['-m','../../models/ggml-large-v3-turbo-q5_0.bin','-l','fr','-bs','1','-t','4'])
    try:
        for _ in range(900 if '--verifier-voix' in sys.argv else 250):
            check()
            if quitnow.wait(.04):raise InterruptedError
            try:
                if http.get(stt+'/',timeout=.3,allow_redirects=False).status_code!=503:
                    hear(bytes(32000))
                    return
            except requests.RequestException:pass
        raise RuntimeError("Whisper n’a pas démarré.")
    except Exception:
        release_stt()
        raise

def preheat():
    # Passe par le meme executor que la transcription. Une erreur est retentee a la premiere phrase.
    try:prepare_stt()
    except Exception:pass

def speak(s,voice='F3',steps=5):
    s=re.sub(r'[*_#\x60~]+','',s).strip()
    w,d=tts.synthesize(s,styles[voice],lang='fr',speed=1.035,total_steps=steps)
    data=np.ascontiguousarray(w.flatten()[:int(float(d[0])*tts.sample_rate)],dtype='float32')
    voiced=np.flatnonzero(np.abs(data)>.009)
    if len(voiced):data=data[max(0,voiced[0]-2205):voiced[-1]+6615]
    return data
def hear(raw):
    buf=io.BytesIO()
    with wave.open(buf,'wb') as f:
        f.setparams((1,2,16000,0,'NONE',''))
        f.writeframes(raw)
    r=http.post(stt+'/inference',files={'file':('parole.wav',buf.getvalue(),'audio/wav')},data={'language':'fr','response_format':'json','temperature':'0'},timeout=25,allow_redirects=False)
    r.raise_for_status()
    return r.json()['text'].strip()
system={'role':'system','content':"Tu es l'assistant vocal local du Hub IA. Parle en français de France, tutoie, avec chaleur et naturel. Réponds directement en une ou deux phrases courtes, sauf demande de détails. Donne la réponse utile dès les premiers mots. Pour une question factuelle simple, limite-toi à la réponse demandée, sans fait annexe. Préfère une première phrase courte et complète. Varie le rythme et évite les formules de remplissage. Texte oral uniquement, sans listes ni mise en forme. Écris les nombres en lettres. Réponds aux questions de culture générale sans préambule. Ne prétends jamais avoir effectué une action sur le PC ou consulté le web."}
def answer(chat,limit=180):
    if not hub_model():raise RuntimeError('Le serveur du Hub redémarre. Réessaie dans un instant.')
    with http.post(llm+'/v1/chat/completions',json={'messages':[system]+chat,'temperature':.45,'max_tokens':limit,'stream':True,'chat_template_kwargs':{'enable_thinking':False}},stream=True,timeout=(3,180),allow_redirects=False) as r:
        r.raise_for_status()
        for line in r.iter_lines(chunk_size=1):
            if line.startswith(b'data: ') and b'[DONE]' not in line:
                t=json.loads(line[6:])['choices'][0]['delta'].get('content')
                if t: yield t
def bench():
    from scipy.signal import resample_poly
    start=time.monotonic()
    boot()
    prepare_stt()
    print('Démarrage',time.monotonic()-start,flush=True)
    for v in ['F3','F2','M1']:
        w=speak('Bonjour, quelle est la capitale de la France ?',v)
        raw=(resample_poly(w,160,441).clip(-1,1)*32000).astype('<i2').tobytes()
        a=time.monotonic()
        q=hear(raw)
        b=time.monotonic()
        s=''
        for t in answer([{'role':'user','content':q}]):
            s+=t
            if re.search('[.?!]',s):break
        c=time.monotonic()
        out=speak(s,v)
        d=time.monotonic()
        print(v,q,s,'STT,LLM,TTS,total',*[round(n,3) for n in (b-a,c-b,d-c,d-a)],'audio',len(out)/44100,flush=True)
        assert np.isfinite(out).all() and np.max(np.abs(out))>.01
if __name__=='__main__' and '--verifier-voix' in sys.argv:
    from scipy.signal import resample_poly
    import win32event,win32api
    tts=TTS(model_dir=shared/'supertonic3',auto_download=False,intra_op_num_threads=3)
    styles={n:tts.get_voice_style(n) for n in names}
    audio=speak('Bonjour, comment allez-vous aujourd’hui ?')
    if not audio.size or not np.isfinite(audio).all():raise RuntimeError('Synthèse invalide')
    prepare_stt()
    raw=(resample_poly(audio,16000,tts.sample_rate).clip(-1,1)*32000).astype('<i2').tobytes()
    phrase=hear(raw)
    if not phrase:raise RuntimeError('Transcription vide')
    print(phrase,flush=True)
    release_stt()
    sys.exit()

if __name__=='__main__' and '--test' in sys.argv:
    bench()
    sys.exit()



import asyncio,secrets,concurrent.futures,webbrowser
pool=concurrent.futures.ThreadPoolExecutor(1)
origin='http://127.0.0.1:17843'
secret=secrets.token_urlsafe(24)
url=origin+'/'+secret
done=asyncio.Event()
connected=False
loaded=None
class Detector:
    def __init__(self):
        self.vad=webrtcvad.Vad(2)
        self.pre=collections.deque(maxlen=25)
        self.votes=collections.deque(maxlen=5)
        self.frames=[]
        self.silent=self.voiced=0
    def push(self,x,playing=False):
        yes=self.vad.is_speech(x,16000)
        if yes:
            energy=np.mean(np.abs(np.frombuffer(x,dtype='<i2').astype('f')))
            yes=energy>(130 if playing else 65)
        if not self.frames:
            self.pre.append(x)
            self.votes.append(yes)
            if sum(self.votes)>=3 and yes:
                self.frames=list(self.pre)
                return 'start'
        else:
            self.frames.append(x)
            self.voiced+=int(yes)
            self.silent=0 if yes else self.silent+1
            if self.silent>=26 or len(self.frames)>=2800:
                data=b''.join(self.frames) if self.voiced>=6 else b''
                self.__init__()
                return data
speech_pool=concurrent.futures.ThreadPoolExecutor(1)
def render(part,voice,steps,send,stop):
    if not stop.is_set():
        data=speak(part,voice,steps)
        if not stop.is_set():send(data.tobytes())
def generate(raw,chat,voice,steps,send,stop):
    try:
        if stop.is_set():return
        if raw is None:
            speech_pool.submit(render,"Bonjour, je suis ton assistant local. Qu’est-ce que tu aimerais faire aujourd'hui ?",voice,steps,send,stop).result()
        else:
            prepare_stt()
            current=ensure_hub()
            send({'model':current})
            q=hear(raw)
            if stop.is_set():return
            if not q or re.fullmatch(r'[\[(].*[\])]',q):
                send({'end':True})
                return
            send({'q':q})
            turn={'role':'user','content':q}
            pending=[]
            def enqueue(s):
                if not re.search(r'\w',s) or stop.is_set():return
                # Preserve the shape of the first phrase, refine subsequent phrases during playback.
                n=(4 if not pending else 8) if steps==5 else steps
                pending.append(speech_pool.submit(render,s,voice,n,send,stop))
            part=full=''
            for t in answer(chat[-12:]+[turn]):
                if stop.is_set():return
                send({'t':t})
                full+=t
                part+=t
                if re.search(r'[.!?…\n]\s*$',part) or (len(part)>23 and part.rstrip().endswith(',')) or (len(part)>85 and ' ' in t):
                    enqueue(part)
                    part=''
            enqueue(part)
            for future in pending:
                if stop.is_set():return
                future.result()
            send({'memory':[turn,{'role':'assistant','content':full}]})
        send({'end':True})
    except Exception as e:send({'error':str(e)})
async def socket_handler(request):
    global connected
    if connected or request.headers.get('Origin')!=origin:raise web.HTTPForbidden()
    ws=web.WebSocketResponse(max_msg_size=4096,heartbeat=10)
    await ws.prepare(request)
    connected=True
    loop=asyncio.get_running_loop()
    queue_out=asyncio.Queue()
    chat=[]
    pending_turn=[]
    stop=threading.Event()
    live=playing=False
    voice,steps='F3',5
    detector=Detector()
    def cancel():
        nonlocal stop,playing
        pending_turn.clear()
        stop.set()
        stop=threading.Event()
        playing=False
    def start(raw):
        flag=stop
        def send(data):
            if not flag.is_set():loop.call_soon_threadsafe(queue_out.put_nowait,(flag,data))
        pool.submit(generate,raw,chat[:],voice,steps,send,flag)
    async def pump():
        while True:
            flag,data=await queue_out.get()
            if flag.is_set():continue
            if isinstance(data,bytes):await ws.send_bytes(data)
            elif 'memory' in data:
                pending_turn[:]=data['memory']
            else:await ws.send_json(data)
    task=asyncio.create_task(pump())
    try:
        await loaded
        await ws.send_json({'ready':True,'shared':True,'model':model_name})
        async for m in ws:
            if m.type==WSMsgType.TEXT:
                msg=m.json()
                action=msg.get('action')
                if msg.get('voice') in names:voice=msg['voice']
                if msg.get('steps') in (3,5,8):steps=msg['steps']
                if action=='prepare':pool.submit(preheat)
                if action=='playing':playing=True
                if action=='ended':
                    playing=False
                    chat.extend(pending_turn)
                    del chat[:-12]
                    pending_turn.clear()
                if action in ('pause','cut','clear','live','sample'):
                    cancel()
                    detector=Detector()
                    await ws.send_json({'cut':True})
                    if action=='clear':chat.clear()
                    if action=='live':
                        live=True
                        pool.submit(preheat)
                    if action=='pause':
                        live=False
                        pool.submit(release_stt)
                    if action=='sample':start(None)
            elif m.type==WSMsgType.BINARY and live and len(m.data)==320:
                value=detector.push(m.data,playing)
                if value=='start':
                    cancel()
                    await ws.send_json({'cut':True,'listening':True})
                elif isinstance(value,bytes):
                    if value:
                        await ws.send_json({'thinking':True})
                        start(value)
                    else:await ws.send_json({'end':True})
    except Exception as e:
        if not ws.closed:await ws.send_json({'error':str(e)})
    finally:
        cancel()
        task.cancel()
        connected=False
        done.set()
    return ws
async def page(req):
    if req.host!='127.0.0.1:17843':raise web.HTTPForbidden()
    return web.Response(text=(source/'voix.html').read_text(encoding='utf8'),content_type='text/html',headers={'Cache-Control':'no-store','Referrer-Policy':'no-referrer','Content-Security-Policy':"default-src 'none'; script-src 'unsafe-inline' blob:; style-src 'unsafe-inline'; connect-src ws://127.0.0.1:17843 blob:; worker-src blob:; frame-ancestors 'none'"})
async def main():
    global loaded
    app=web.Application()
    app.router.add_get('/'+secret,page)
    app.router.add_get('/'+secret+'/audio',socket_handler)
    server=web.AppRunner(app,access_log=None)
    await server.setup()
    await web.TCPSite(server,'127.0.0.1',17843).start()
    loaded=asyncio.get_running_loop().run_in_executor(pool,boot)
    if '--debug' in sys.argv:print(url,flush=True)
    else:
        edge=Path('C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe')
        if edge.exists():subprocess.Popen([edge,'--app='+url,'--window-size=620,740','--disable-extensions','--disable-background-networking','--no-first-run','--user-data-dir='+str(here/'EdgeLocal')])
        else:webbrowser.open(url)
    try:
        for i in range(120):
            if connected or done.is_set():break
            await asyncio.sleep(.5)
        if connected:await done.wait()
    finally:
        close()
        await server.cleanup()
if __name__=='__main__':
    import win32event,win32api
    mutex=win32event.CreateMutex(None,False,'Local\\HubIA_Voix_FR_v1')
    if win32api.GetLastError()==183:
        ctypes.windll.user32.MessageBoxW(0,'La fenêtre vocale est déjà ouverte. Utilise Alt + Tab pour la retrouver.','Hub IA',64)
    else:
        # Local TCP sockets only. Avoid Windows Proactor shutdown errors on abrupt browser disconnect.
        try:asyncio.run(main(),loop_factory=asyncio.SelectorEventLoop)
        except Exception as e:
            if '--debug' in sys.argv:raise
            ctypes.windll.user32.MessageBoxW(0,str(e),'Hub IA • Erreur vocale',16)
