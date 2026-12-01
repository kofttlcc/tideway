"""Own loopback core and fixed native protobuf/WS transport; no App packaging."""
from __future__ import annotations
import base64,hashlib,http.client,json,os,socket,struct,subprocess,time
from pathlib import Path
from acquire import ROOT,BUILD,EVIDENCE,write

def varint(n):
 out=bytearray()
 while n>127:out.append((n&127)|128);n>>=7
 out.append(n);return bytes(out)
def field(i,value):
 if isinstance(value,str):value=value.encode()
 return varint(i*8+2)+varint(len(value))+value if isinstance(value,bytes) else varint(i*8)+varint(value)
def parse(data):
 pos=0;result={}
 def number():
  nonlocal pos
  n=0;shift=0
  while True:
   v=data[pos];pos+=1;n|=(v&127)<<shift
   if v<128:return n
   shift+=7
   if shift>63:raise ValueError('protobuf overflow')
 while pos<len(data):
  key=number();kind=key&7
  if kind==0:value=number()
  elif kind==2:
   size=number();value=data[pos:pos+size];pos+=size
  else:raise ValueError('unexpected protobuf wire')
  result.setdefault(key>>3,[]).append(value)
 return result
def rpc(port,method,message=b''):
 conn=http.client.HTTPConnection('127.0.0.1',port,timeout=12)
 try:
  conn.request('POST','/daemon.StartedService/'+method,b'\0'+struct.pack('>I',len(message))+message,{'Content-Type':'application/grpc-web+proto','X-Grpc-Web':'1','Authorization':'Bearer owned-fixture-token'})
  response=conn.getresponse()
  if response.status!=200:raise RuntimeError('native HTTP status '+str(response.status))
  rows=[];ack=response.getheader('Grpc-Status')=='0'
  while True:
   header=response.read(5)
   if not header:break
   if len(header)!=5:raise RuntimeError('native frame truncated')
   flag,length=header[0],struct.unpack('>I',header[1:])[0];data=response.read(length)
   if len(data)!=length:raise RuntimeError('native body truncated')
   if flag==0:rows.append(data)
   elif flag==128:
    status=next(line.split(':',1)[1].strip() for line in data.decode().split('\r\n') if line.startswith('grpc-status:'))
    if status!='0':raise RuntimeError('grpc '+status)
    ack=True
  if not ack:raise RuntimeError('native ACK missing')
  return rows
 finally:conn.close()

def read_exact(sock,size):
 output=b''
 while len(output)<size:
  part=sock.recv(size-len(output))
  if not part:raise EOFError('owned transport EOF')
  output+=part
 return output

class WebSocket:
 def __init__(self,port,method,message):
  self.socket=socket.create_connection(('127.0.0.1',port),timeout=5);self.socket.settimeout(10);self.wire=[]
  key=base64.b64encode(os.urandom(16)).decode()
  headers=f'GET /daemon.StartedService/{method} HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: {key}\r\nSec-WebSocket-Protocol: grpc-websockets\r\n\r\n'.encode()
  self.socket.sendall(headers);response=b''
  while not response.endswith(b'\r\n\r\n'):response+=read_exact(self.socket,1)
  if not response.startswith(b'HTTP/1.1 101 '):raise RuntimeError('native websocket upgrade '+repr(response[:80]))
  accepted=base64.b64encode(hashlib.sha1((key+'258EAFA5-E914-47DA-95CA-C5AB0DC85B11').encode()).digest())
  if accepted not in response:raise RuntimeError('websocket accept mismatch')
  self.send(2,b'Content-Type: application/grpc-web+proto\r\nAuthorization: Bearer owned-fixture-token\r\n')
  self.send(2,b'\0'+b'\0'+struct.pack('>I',len(message))+message);self.send(2,b'\x01')
 def send(self,opcode,data):
  mask=os.urandom(4);size=len(data);header=bytes([128|opcode])
  header+=bytes([128|size]) if size<126 else bytes([128|126])+struct.pack('>H',size) if size<65536 else bytes([128|127])+struct.pack('>Q',size)
  self.socket.sendall(header+mask+bytes(x^mask[i%4] for i,x in enumerate(data)));self.wire.append({'direction':'send','opcode':opcode,'payloadHex':data.hex(),'atNS':time.time_ns()})
 def read(self):
  while True:
   header=read_exact(self.socket,2);opcode=header[0]&15;size=header[1]&127
   if size==126:size=struct.unpack('>H',read_exact(self.socket,2))[0]
   elif size==127:size=struct.unpack('>Q',read_exact(self.socket,8))[0]
   if size>4*1024*1024:raise RuntimeError('fixture WS frame bound')
   mask=read_exact(self.socket,4) if header[1]&128 else None;data=read_exact(self.socket,size)
   if mask:data=bytes(x^mask[i%4] for i,x in enumerate(data))
   self.wire.append({'direction':'receive','opcode':opcode,'payloadHex':data.hex(),'atNS':time.time_ns()})
   if opcode==9:self.send(10,data);continue
   if opcode==8:return None
   if opcode==2:return data
 def close(self):
  at=time.time_ns()
  try:self.send(8,struct.pack('>H',1000))
  except OSError:pass
  self.socket.shutdown(socket.SHUT_RDWR);self.socket.close();return at

def available_port(ip='127.0.0.1'):
 with socket.socket(socket.AF_INET6 if ':' in ip else socket.AF_INET,socket.SOCK_STREAM) as sock:sock.bind((ip,0));return sock.getsockname()[1]
def core_binaries():
 rows={'official':ROOT/'Vendor/candidates/sing-box-1.14.2/binary/sing-box'}
 for variant in ['unpatched','corrected']:
  p=EVIDENCE/('latest-build-'+variant+'.json')
  if p.exists():rows[variant]=Path(json.loads(p.read_text())['attempt'])/'sing-box'
 return rows

class Core:
 def __init__(self,binary,config,directory):
  directory.mkdir(parents=True,exist_ok=False);self.directory=directory;self.config=config;self.api=next((x['listen_port'] for x in config.get('services',[]) if x['type']=='api'),None);self.log=(directory/'core.log').open('wb')
  data=json.dumps(config,indent=2).encode()+b'\n';(directory/'config.json').write_bytes(data)
  command=[str(binary),'run','-c',str(directory/'config.json')]
  self.child=subprocess.Popen(command,cwd=directory,stdin=subprocess.DEVNULL,stdout=self.log,stderr=self.log,env={'PATH':'/usr/bin:/bin'},close_fds=True)
  write(directory/'launch.json',{'pid':self.child.pid,'command':command,'binarySHA256':hashlib.sha256(binary.read_bytes()).hexdigest(),'configSHA256':hashlib.sha256(data).hexdigest(),'euid':os.geteuid(),'sameEUID':True})
  try:
   end=time.monotonic()+6
   while True:
    if self.child.poll() is not None:raise RuntimeError('owned core exited '+(directory/'core.log').read_text())
    try:
     if self.api:rpc(self.api,'GetVersion')
     else:
      with socket.create_connection((config['inbounds'][0]['listen'],config['inbounds'][0]['listen_port']),timeout=.1):pass
     break
    except OSError:
     if time.monotonic()>end:raise
     time.sleep(.03)
  except BaseException:self.close();raise
 def healthy(self):
  if self.child.poll() is not None:return False
  raw=rpc(self.api,'GetVersion')[0] if self.api else b''
  if self.api:(self.directory/'live-version.proto').write_bytes(raw)
  return not self.api or parse(raw).get(1,[b''])[-1]==b'1.14.2'
 def close(self):
  if self.child.poll() is None:
   self.child.terminate()
   try:self.child.wait(5)
   except subprocess.TimeoutExpired:self.child.kill();self.child.wait(3)
  self.log.close();write(self.directory/'exit.json',{'pid':self.child.pid,'exit':self.child.returncode,'reaped':True,'atNS':time.time_ns()});return (self.directory/'core.log').read_text(errors='replace')

def network(directory,name):
 rows={}
 for kind in ['proxy','dns']:
  result=subprocess.run(['/usr/sbin/scutil','--'+kind],capture_output=True,timeout=8);(directory/(name+'-'+kind+'.bytes')).write_bytes(result.stdout);rows[kind]={'exit':result.returncode,'bytes':len(result.stdout),'sha256':hashlib.sha256(result.stdout).hexdigest()}
 return rows
