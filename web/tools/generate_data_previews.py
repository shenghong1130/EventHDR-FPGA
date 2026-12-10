"""Bounded, lazy browser previews of real delivered binaries; no original writes."""
from pathlib import Path
import array
import hashlib
import json
import struct
import sys

WEB=Path(__file__).resolve().parents[1]
ROOT=WEB.parent
DATA=ROOT/'graduation_project/test_data'
OUT=WEB/'public/generated/previews'

def sha(p):
    h=hashlib.sha256()
    with p.open('rb') as f:
        for b in iter(lambda:f.read(1024*1024),b''):h.update(b)
    return h.hexdigest()

def main():
    OUT.mkdir(parents=True,exist_ok=True)
    groups=[]
    for directory in sorted({p.parent for p in DATA.rglob('*.bin')}):
        rel=directory.relative_to(ROOT).as_posix()
        bins=[{'name':p.name,'path':p.relative_to(ROOT).as_posix(),'size':p.stat().st_size} for p in sorted(directory.glob('*.bin'))]
        groups.append({'id':hashlib.sha256(rel.encode()).hexdigest()[:12],'name':directory.relative_to(DATA).as_posix(),'path':rel,'files':bins})
    # Previews cover all available datasets. Each preview is bounded to 3000
    # events, five 100x75 tensor layers and one 160x90 RGB image.
    audit=[]
    for group in groups:
        directory=ROOT/group['path']; preview={'dataset':group['path'],'events':None,'tensor':None,'aps':None,'manifestChecks':[]}
        ep=directory/'events_event2d.bin'
        if ep.exists() and ep.stat().st_size%16==0:
            n=ep.stat().st_size//16; sample=[]
            with ep.open('rb') as f:
                first=None;last=None;ordered=True;prev=None;pos=neg=0
                for i in range(n):
                    b=f.read(16);x,y,p,t=struct.unpack('<HHB3xQ',b)
                    if first is None:first=t
                    last=t;ordered &= prev is None or t>=prev;prev=t
                    pos+=p>0;neg+=p==0
                    if i%(max(1,n//3000))==0 and len(sample)<3000: sample.append([x,y,p,str(t)])
            preview['events']={'path':ep.relative_to(ROOT).as_posix(),'count':n,'firstTimestamp':str(first),'lastTimestamp':str(last),'ordered':ordered,'positive':pos,'negative':neg,'sample':sample,'sampleMethod':'等间距按记录索引采样，最多 3000；统计为全文件'}
        vp=directory/'voxel_q12_hwc.bin';qp=directory/'event_int8_hwc.bin'
        if vp.exists() and qp.exists() and vp.stat().st_size==9600000 and qp.stat().st_size==2400000:
            values=array.array('i');values.frombytes(vp.read_bytes())
            if sys.byteorder!='little':values.byteswap()
            quant=array.array('b');quant.frombytes(qp.read_bytes())
            vmin=min(values);vmax=max(values);m=max(abs(vmin),abs(vmax))
            # Block-max per channel preserves sparse events and hot spots.
            layers=[];coords=[];qlayers=[]
            for c in range(5):
                layer=[];qlayer=[];xy=[]
                for gy in range(75):
                    for gx in range(100):
                        best=(gy*8*800+gx*8)*5+c
                        for dy in range(8):
                            for dx in range(8):
                                idx=((gy*8+dy)*800+gx*8+dx)*5+c
                                if abs(values[idx])>abs(values[best]):best=idx
                        layer.append(values[best]);qlayer.append(quant[best]);pix=best//5;xy.append([pix%800,pix//800])
                layers.append(layer);qlayers.append(qlayer);coords.append(xy)
            preview['tensor']={'voxelPath':vp.relative_to(ROOT).as_posix(),'eventPath':qp.relative_to(ROOT).as_posix(),'shape':[600,800,5],'width':100,'height':75,'min':vmin,'max':vmax,'absmax':m,'nonzero':sum(v!=0 for v in values),'int8Min':min(quant),'int8Max':max(quant),'int8Nonzero':sum(v!=0 for v in quant),'layers':layers,'quantLayers':qlayers,'coordinates':coords,'sampling':'8×8 区块内绝对值最大元素；Q12、INT8 和坐标来自同一个原始元素。非完整像素图。'}
        candidates=sorted(directory.glob('aps_frame*.bin'))
        if not candidates:candidates=sorted(directory.glob('ldr_golden*.bin'))
        if candidates:
            ap=candidates[0];size=ap.stat().st_size
            shape={24883200:(3840,2160),2764800:(1280,720),1440000:(800,600)}.get(size)
            if shape:
                w,h=shape;raw=ap.read_bytes();rgb=[];bgr=ap.name.startswith('aps_')
                for y in range(90):
                    for x in range(160):
                        off=(min(h-1,y*h//90)*w+min(w-1,x*w//160))*3
                        pixel=list(raw[off:off+3]);rgb+=pixel[::-1] if bgr else pixel
                preview['aps']={'path':ap.relative_to(ROOT).as_posix(),'sourceWidth':w,'sourceHeight':h,'width':160,'height':90,'rgb':rgb,'inputOrder':'BGR' if bgr else 'RGB','sampling':'最近邻缩略图，显示时转 RGB；未代表 RTL resize 结果'}
        mp=directory/'manifest.json'
        if mp.exists():
            manifest=json.loads(mp.read_text(encoding='utf-8-sig'));entries=dict(manifest.get('files',{}))
            if isinstance(manifest.get('events_file'),dict):
                ef=manifest['events_file'];entries.setdefault(ef.get('path','events_event2d.bin'),ef)
            for name,info in entries.items():
                if not isinstance(info,dict):continue
                p=directory/name;actual=p.stat().st_size if p.exists() else None
                preview['manifestChecks'].append({'name':name,'expectedBytes':info.get('bytes'),'actualBytes':actual,'sizeMatch':actual==info.get('bytes') if 'bytes' in info else None,'sha256Match':sha(p)==info['sha256'] if p.exists() and 'sha256' in info else None})
        bad=[c for c in preview['manifestChecks'] if c['sizeMatch'] is False or c['sha256Match'] is False]
        if bad:audit.append({'dataset':group['path'],'mismatches':bad})
        key=group['id']+'.json';(OUT/key).write_text(json.dumps(preview,ensure_ascii=False,separators=(',',':')),encoding='utf-8');group['preview']='previews/'+key
    (OUT.parent/'preview-index.json').write_text(json.dumps(groups,ensure_ascii=False,indent=2),encoding='utf-8')
    (OUT.parent/'dataset-audit.json').write_text(json.dumps(audit,ensure_ascii=False,indent=2),encoding='utf-8')
    project_path=OUT.parent/'project.json'
    if project_path.exists():
        project=json.loads(project_path.read_text(encoding='utf-8'));project['issues']=[i for i in project['issues'] if i['title']!='Golden 清单与文件不一致']
        if audit:project['issues'].append({'title':'Golden 清单与文件不一致','detail':f'{len(audit)} 组数据存在 Manifest 大小/哈希不符或声明资产缺失；frame_w1 的 Q12/INT8 也不符。查看数据浏览器的文件与校验页；未修改原数据。'})
        project_path.write_text(json.dumps(project,ensure_ascii=False,indent=2),encoding='utf-8')
    print(f'Generated bounded previews for {len(groups)} datasets. Binary originals remain in test_data/.')

if __name__=='__main__':
    sys.stdout.reconfigure(encoding='utf-8');main()
