# Plays the phone: talks to the real helper through the real relay.
import sys,json,time,os,base64,hashlib,threading,uuid,urllib.request
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
code=sys.argv[1]; key=hashlib.sha256(b"botremote-key-"+code.encode()).digest()
topic="br"+hashlib.sha256(b"botremote-topic-"+code.encode()).hexdigest()[:28]
def seal(m): n=os.urandom(12); return base64.b64encode(n+AESGCM(key).encrypt(n,json.dumps(m).encode(),None))
def opn(s): b=base64.b64decode(s); return json.loads(AESGCM(key).decrypt(b[:12],b[12:],None))
got={}
def listen():
    for l in urllib.request.urlopen(f"https://ntfy.sh/{topic}s/json"):
        e=json.loads(l)
        if e["event"]=="message": m=opn(e["message"]); got[m["id"]]=m
threading.Thread(target=listen,daemon=True).start(); time.sleep(3)
def ask(**m):
    m.update(id=str(uuid.uuid4()),ts=time.time()); t=time.time()
    urllib.request.urlopen(urllib.request.Request(f"https://ntfy.sh/{topic}c",data=seal(m),headers={"Cache":"no"}))
    while m["id"] not in got:
        assert time.time()-t<15,"no answer"; time.sleep(.02)
    print(m["t"],m.get("frame"),"->",got[m["id"]],f"{time.time()-t:.2f}s",flush=True); return got[m["id"]]
b=ask(t="ping")["bots"][0]; assert b["battery"]==87 and b["on"] is False
assert ask(t="req",bot=b["id"],frame="570101")["data"]=="01"
assert ask(t="ping")["bots"][0]["on"] is True
assert ask(t="req",bot=b["id"],frame="FF00")["ok"] is False
print("RELAY OK")
