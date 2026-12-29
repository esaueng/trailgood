"""Makes App/Resources/MapAssets/surroundings.pmtiles: the land and water around the map of the state, zoom 4 to 9, with
only the tiles that Pack/Trails/overview-*.pmtiles lacks. The app joins the two (TileArchive.join).

Needs a connection and `pip install pmtiles`. Run from the root: python3 scripts/make-surroundings.py
First draft: tidy up before it is merged.
"""
import glob,gzip,os,urllib.request
from pmtiles.reader import MmapSource,Reader,all_tiles
from pmtiles.tile import Compression,TileType,zxy_to_tileid
from pmtiles.writer import Writer

def varint(b,i):
    r=s=0
    while True:
        c=b[i];i+=1;r|=(c&127)<<s;s+=7
        if c<128:return r,i
def fields(b):
    i=0;n=len(b)
    while i<n:
        k,i=varint(b,i);w=k&7
        if w==0:v,i=varint(b,i)
        elif w==2:l,i=varint(b,i);v=b[i:i+l];i+=l
        elif w==5:v=b[i:i+4];i+=4
        elif w==1:v=b[i:i+8];i+=8
        yield k>>3,w,v
def enc(v):
    o=bytearray()
    while v>127:o.append(v&127|128);v>>=7
    o.append(v);return bytes(o)
def put(f,w,v):
    return enc(f<<3|w)+(enc(v) if w==0 else enc(len(v))+v if w==2 else v)
def packed(b):
    i=0;o=[]
    while i<len(b):
        v,i=varint(b,i);o.append(v)
    return o
def strip(tile,keep,props,least={}):
    """keep: {layer: test(kind, type)}; props: names of the properties that stay."""
    out=b''
    for f,w,layer in fields(tile):
        if f!=3:continue
        name=None;keys=[];vals=[];feats=[];rest=b''
        for g,x,v in fields(layer):
            if g==1:name=v.decode()
            elif g==2:feats.append(v)
            elif g==3:keys.append(v.decode())
            elif g==4:vals.append(v)
            else:rest+=put(g,x,v)
        if name not in keep:continue
        nk={};nv={};body=b''
        for ft in feats:
            tags=[];typ=0;other=b''
            for g,x,v in fields(ft):
                if g==2:tags=packed(v) if x==2 else tags+[v]
                else:
                    if g==3:typ=v
                    if g!=1:other+=put(g,x,v)
            t={keys[a]:vals[b] for a,b in zip(tags[::2],tags[1::2])}
            kind=next((v.decode() for g,x,v in fields(t.get('kind',b'')) if g==1),'')
            if not keep[name](kind,typ,t):continue
            if typ==3 and least.get(name):
                g=larger(packed(next(v for a,_,v in fields(ft) if a==4)),least[name])
                if not g:continue
                other=put(3,0,3)+put(4,2,b''.join(map(enc,g)))
            new=[]
            for k,v in t.items():
                if k in props:new+=[nk.setdefault(k,len(nk)),nv.setdefault(v,len(nv))]
            body+=put(2,2,put(2,2,b''.join(map(enc,new)))+other)
        if body:
            out+=put(3,2,put(1,2,name.encode())+body+b''.join(put(3,2,k.encode()) for k in nk)+b''.join(put(4,2,v) for v in nv)+rest)
    return out
def zig(v):return v<<1 if v>=0 else (-v<<1)-1
def zag(v):return (v>>1)^-(v&1)
def larger(g,least):
    """A polygon without the rings smaller than this, in units of the tile, and their holes."""
    i=0;x=y=0;rings=[]
    while i<len(g):
        c=g[i];i+=1;n=c>>3
        if c&7==7:continue
        for _ in range(n):
            x+=zag(g[i]);y+=zag(g[i+1]);i+=2
            if c&7==1:rings.append([(x,y)])
            else:rings[-1].append((x,y))
    out=[];cx=cy=0;ok=False
    for p in rings:
        a=sum(p[j-1][0]*p[j][1]-p[j][0]*p[j-1][1] for j in range(len(p)))/2
        if a>0:ok=a>=least
        elif not ok:continue
        if abs(a)<least:continue
        out+=[9,zig(p[0][0]-cx),zig(p[0][1]-cy),(len(p)-1)<<3|2];cx,cy=p[0]
        for q in p[1:]:out+=[zig(q[0]-cx),zig(q[1]-cy)];cx,cy=q
        out.append(15)
    return out

URL='https://build.protomaps.com/20261228.pmtiles'
def get(o,l):
    d=urllib.request.urlopen(urllib.request.Request(URL,headers={'Range':f'bytes={o}-{o+l-1}','User-Agent':'pmtiles'})).read()
    return d
r=Reader(get)
keep={'landcover':lambda k,t,p:k=='forest','water':lambda k,t,p:t==3 or 'name' in p and k in('lake','water','ocean','bay'),
 'landuse':lambda k,t,p:k in('wood','forest'),
 'places':lambda k,t,p:k=='locality','roads':lambda k,t,p:k in('highway','major_road','medium_road')}
props={'kind','name','name:en','population'}
R={4:(2,5,3,6),5:(6,9,9,13),6:(14,18,21,24),7:(30,35,43,48),8:(62,70,87,96),9:(126,139,176,191)}
top,low,out=9,4,'App/Resources/MapAssets/surroundings.pmtiles'
tiles=[]
LEAST={'landuse':40000,'water':4000,'landcover':700}
inside={k for k,_ in all_tiles(MmapSource(open(glob.glob('Pack/Trails/overview*')[0],'rb')))}
for z in range(low,top+1):
    a,b,c,d=R[z];n=raw=0
    for x in range(a,b+1):
        for y in range(c,d+1):
            if (z,x,y) in inside or z>6 and not any((z,x+i,y+j) in inside for i in(-1,0,1) for j in(-1,0,1)):continue
            t=r.get(z,x,y)
            if not t:continue
            t=gzip.decompress(t)
            k=dict(keep)
            if z<6:k.pop('roads')
            if (z,x,y) in inside:k.pop('places');k['water']=lambda a,t,p:t==3
            s=gzip.compress(strip(t,k,props,{**LEAST,'landuse':{8:12000,9:2500}.get(z,40000)}),9,mtime=0);raw+=len(s);n+=1
            tiles.append((zxy_to_tileid(z,x,y),s))
    print(z,n,raw)
with open(out,'wb') as f:
    w=Writer(f)
    for i,s in sorted(tiles):w.write_tile(i,s)
    w.finalize({'tile_type':TileType.MVT,'tile_compression':Compression.GZIP,'min_zoom':low,'max_zoom':top,'min_lon_e7':-1125000000,'min_lat_e7':219000000,'max_lon_e7':-450000000,'max_lat_e7':660000000,'center_zoom':5,'center_lon_e7':-860000000,'center_lat_e7':450000000},{'attribution':'© OpenStreetMap contributors','vector_layers':[]})
print(os.path.getsize(out))
